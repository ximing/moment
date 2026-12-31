import { backgroundTaskManager } from '@kit.BackgroundTasksKit'
import { api, errorText, Nav, toast } from '../core/Core'
import { network } from '../core/Network'
import { RequestError } from '../core/Session'
import { Asset } from './Capture'
import { Original, Payload } from './Draft'
import { notifyDraftLockChanged, removeDraft, setLockedSlotCheck } from './Local'
import { PosterUpload, Slots, uploadQueue } from './Multipart'
import { upload } from './Upload'

export interface OutboxJob {
  id: string
  owner: string
  epoch: number
  chainId: string
  chainName: string
  body: Payload
  files: Asset[]
  poster?: Asset
  draftSlot: string
  state: 'queued' | 'uploading' | 'publishing' | 'failed'
  percent: number
  error: string
  networkFailure: boolean
  autoRetried: boolean
  uploadedMedia: Record<string, string>
  posterCache: PosterUpload
}

export interface OutboxBanner {
  id: string
  chainName: string
  state: 'uploading' | 'publishing' | 'failed'
  percent: number
  error: string
  queued: number
  draftSlot: string
}

let seq = 0

class PublishOutbox {
  private jobs: OutboxJob[] = []
  private running: boolean = false
  private delayId: number = -1
  private inForeground: boolean = true
  private backgroundPaused: boolean = false

  constructor() {
    setLockedSlotCheck((owner: string, slot: string) => this.ownsSlot(owner, slot))
    network.onReconnect(() => {
      if (!this.inForeground || !api.userId) return
      let resumed = false
      for (const job of this.jobs) {
        if (job.owner === api.userId && job.state === 'failed' && job.networkFailure && !job.autoRetried) {
          job.autoRetried = true
          job.epoch = api.epoch
          job.state = 'queued'
          job.error = ''
          job.networkFailure = false
          resumed = true
        }
      }
      if (resumed) {
        this.emit()
        this.pump()
      }
    })
  }

  private hasActiveWork(): boolean {
    return this.running || this.jobs.some((j: OutboxJob) => j.state === 'queued' && j.owner === api.userId)
  }

  onForeground(): void {
    this.inForeground = true
    this.backgroundPaused = false
    // Release transient suspend-delay immediately on foreground return to preserve daily quota.
    this.endTransientDelay()
    if (api.userId) this.pump()
  }

  onBackground(): void {
    this.inForeground = false
    // Per HarmonyOS transient-task guide, request suspend delay inside onBackground
    // only when active or queued uploads need brief background completion time.
    if (this.hasActiveWork()) {
      this.beginTransientDelay()
    }
  }

  private emit(): void {
    const active = this.jobs.find((j: OutboxJob) => j.owner === api.userId)
    if (!active) {
      AppStorage.setOrCreate('outboxBanner', '')
      return
    }
    const banner: OutboxBanner = {
      id: active.id,
      chainName: active.chainName || '时光链',
      state: active.state === 'failed' ? 'failed' : active.state === 'publishing' ? 'publishing' : 'uploading',
      percent: active.percent,
      error: active.error,
      queued: this.jobs.filter((j: OutboxJob) => j.owner === api.userId).length,
      draftSlot: active.draftSlot
    }
    AppStorage.setOrCreate('outboxBanner', JSON.stringify(banner))
  }

  private beginTransientDelay(): void {
    if (this.delayId !== -1 || !canIUse('SystemCapability.ResourceSchedule.BackgroundTaskManager.TransientTask')) return
    try {
      const info = backgroundTaskManager.requestSuspendDelay('Moment background upload', () => {
        // Fired ~6 seconds before suspension: stop starting new jobs and cancel promptly.
        this.backgroundPaused = true
        this.endTransientDelay()
      })
      this.delayId = info.requestId
    } catch {
      this.delayId = -1
    }
  }

  private endTransientDelay(): void {
    if (this.delayId === -1 || !canIUse('SystemCapability.ResourceSchedule.BackgroundTaskManager.TransientTask')) return
    const id = this.delayId
    this.delayId = -1
    try { backgroundTaskManager.cancelSuspendDelay(id) } catch {}
  }

  private async hasBackgroundBudget(): Promise<boolean> {
    if (this.inForeground) return true
    if (this.backgroundPaused || this.delayId === -1) return false
    if (!canIUse('SystemCapability.ResourceSchedule.BackgroundTaskManager.TransientTask')) return true
    try {
      const remainingMs = await backgroundTaskManager.getRemainingDelayTime(this.delayId)
      if (remainingMs < 15000) {
        this.backgroundPaused = true
        this.endTransientDelay()
        return false
      }
      return true
    } catch {
      return true
    }
  }

  enqueue(
    owner: string,
    epoch: number,
    chainId: string,
    chainName: string,
    body: Payload,
    files: Asset[],
    poster: Asset | undefined,
    draftSlot: string
  ): string {
    const id = 'job-' + (++seq)
    this.jobs.push({
      id: id,
      owner: owner,
      epoch: epoch,
      chainId: chainId,
      chainName: chainName,
      body: body,
      files: files,
      poster: poster,
      draftSlot: draftSlot,
      state: 'queued',
      percent: 0,
      error: '',
      networkFailure: false,
      autoRetried: false,
      uploadedMedia: {},
      posterCache: new PosterUpload()
    })
    notifyDraftLockChanged()
    this.emit()
    this.pump()
    return id
  }

  retry(id: string): void {
    const job = this.jobs.find((item: OutboxJob) => item.id === id && item.owner === api.userId)
    if (!job || job.state !== 'failed') return
    job.epoch = api.epoch
    job.state = 'queued'
    job.error = ''
    job.networkFailure = false
    job.autoRetried = false
    this.backgroundPaused = false
    this.emit()
    this.pump()
  }

  discard(id: string, removeSavedDraft: boolean = true): string {
    const index = this.jobs.findIndex((item: OutboxJob) => item.id === id)
    if (index < 0) return ''
    const job = this.jobs[index]
    if (job.state === 'uploading' || job.state === 'publishing') return ''
    this.jobs.splice(index, 1)
    notifyDraftLockChanged()
    if (removeSavedDraft) {
      try { removeDraft(job.owner, job.draftSlot) } catch {}
    }
    this.emit()
    this.pump()
    return job.draftSlot
  }

  clear(owner?: string): void {
    if (owner) {
      this.jobs = this.jobs.filter((job: OutboxJob) => job.owner !== owner)
    } else {
      this.jobs = []
    }
    if (!this.jobs.length) this.endTransientDelay()
    notifyDraftLockChanged()
    this.emit()
  }

  ownsSlot(owner: string, slot: string): boolean {
    return this.jobs.some((job: OutboxJob) => job.owner === owner && job.draftSlot === slot)
  }

  hasSlot(slot: string): boolean {
    return this.ownsSlot(api.userId, slot)
  }

  private async pump(): Promise<void> {
    if (this.running) return
    const next = this.jobs.find((job: OutboxJob) => job.state === 'queued' && job.owner === api.userId)
    if (!next) {
      this.endTransientDelay()
      return
    }
    if (!this.inForeground) {
      if (!await this.hasBackgroundBudget()) return
    }
    this.running = true
    try {
      await this.runJob(next)
    } finally {
      this.running = false
      const more = this.jobs.some((job: OutboxJob) => job.state === 'queued' && job.owner === api.userId)
      if (more && !this.backgroundPaused) this.pump()
      else this.endTransientDelay()
    }
  }

  private async runJob(job: OutboxJob): Promise<void> {
    job.state = 'uploading'
    job.error = ''
    job.networkFailure = false
    this.emit()
    try {
      const payload: Payload = {}
      for (const key of Object.keys(job.body)) payload[key] = job.body[key]
      if (job.files.length) {
        payload['mediaIds'] = await uploadQueue<Asset>(
          job.files,
          [],
          async (item: Asset, order: number, progress: (bytes: number) => void): Promise<string> => {
            if (api.epoch !== job.epoch || api.userId !== job.owner) throw new Error('已取消发布')
            return upload(item, order, progress)
          },
          (_slots: Slots, percent: number) => {
            if (api.epoch !== job.epoch) return
            if (job.percent !== percent) {
              job.percent = percent
              this.emit()
            }
          },
          3,
          job.uploadedMedia,
          (uri: string, mediaId: string) => {
            if (api.epoch === job.epoch && api.userId === job.owner) {
              job.uploadedMedia[uri] = mediaId
            }
          }
        )
      }
      if (job.poster && api.epoch === job.epoch && api.userId === job.owner) {
        try {
          payload['posterMediaId'] = await job.posterCache.get(
            job.chainId,
            job.poster.path,
            () => upload(job.poster!, 0, () => {})
          )
        } catch {
          // Server accepts video moments without a poster.
        }
      }
      if (api.epoch !== job.epoch || api.userId !== job.owner) return
      job.state = 'publishing'
      job.percent = 100
      this.emit()
      try {
        await api.post<Original>('/api/chains/' + job.chainId + '/moments', payload)
      } catch (e) {
        const status = e instanceof RequestError ? e.status : 0
        const code = (e as Error).message
        job.posterCache.rejected(status, code)
        // If server rejected media IDs or result is ambiguous, do not reuse stale mediaIds.
        if (status < 400 || status >= 500 || status === 408 || code === 'MEDIA_INVALID') {
          job.uploadedMedia = {}
        }
        throw e as Error
      }
      if (api.epoch !== job.epoch || api.userId !== job.owner) return
      const idx = this.jobs.indexOf(job)
      if (idx >= 0) this.jobs.splice(idx, 1)
      notifyDraftLockChanged()
      try { removeDraft(job.owner, job.draftSlot) } catch {}
      this.emit()
      Nav.changed()
      toast('已发布')
    } catch (e) {
      if (api.epoch !== job.epoch || api.userId !== job.owner) return
      const err = e as Error
      job.state = 'failed'
      job.networkFailure = err.message === 'NETWORK_ERROR'
      job.error = errorText(err)
      this.emit()
      toast('发布失败：' + job.error)
    }
  }
}

export const outbox = new PublishOutbox()

import { backgroundTaskManager } from '@kit.BackgroundTasksKit'
import { api, errorText, Nav, toast } from '../core/Core'
import { RequestError } from '../core/Session'
import { Asset } from './Capture'
import { Original, Payload } from './Draft'
import { removeDraft } from './Local'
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
      posterCache: new PosterUpload()
    })
    this.emit()
    this.pump()
    return id
  }

  retry(id: string): void {
    const job = this.jobs.find((item: OutboxJob) => item.id === id && item.owner === api.userId)
    if (!job || job.state !== 'failed') return
    job.epoch = api.epoch
    job.state = 'queued'
    job.percent = 0
    job.error = ''
    this.emit()
    this.pump()
  }

  discard(id: string, removeSavedDraft: boolean = true): string {
    const index = this.jobs.findIndex((item: OutboxJob) => item.id === id)
    if (index < 0) return ''
    const job = this.jobs[index]
    if (job.state === 'uploading' || job.state === 'publishing') return ''
    this.jobs.splice(index, 1)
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
    this.emit()
  }

  hasSlot(slot: string): boolean {
    return this.jobs.some((job: OutboxJob) => job.owner === api.userId && job.draftSlot === slot)
  }

  private async pump(): Promise<void> {
    if (this.running) return
    const next = this.jobs.find((job: OutboxJob) => job.state === 'queued' && job.owner === api.userId)
    if (!next) {
      this.endTransientDelay()
      return
    }
    this.running = true
    this.beginTransientDelay()
    try {
      await this.runJob(next)
    } finally {
      this.running = false
      const more = this.jobs.some((job: OutboxJob) => job.state === 'queued' && job.owner === api.userId)
      if (more) this.pump()
      else this.endTransientDelay()
    }
  }

  private async runJob(job: OutboxJob): Promise<void> {
    job.state = 'uploading'
    job.percent = 0
    job.error = ''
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
          3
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
        job.posterCache.rejected(e instanceof RequestError ? e.status : 0, (e as Error).message)
        throw e as Error
      }
      if (api.epoch !== job.epoch || api.userId !== job.owner) return
      const idx = this.jobs.indexOf(job)
      if (idx >= 0) this.jobs.splice(idx, 1)
      try { removeDraft(job.owner, job.draftSlot) } catch {}
      this.emit()
      Nav.changed()
      toast('已发布')
    } catch (e) {
      if (api.epoch !== job.epoch || api.userId !== job.owner) return
      job.state = 'failed'
      job.error = errorText(e as Error)
      this.emit()
      toast('发布失败：' + job.error)
    }
  }
}

export const outbox = new PublishOutbox()

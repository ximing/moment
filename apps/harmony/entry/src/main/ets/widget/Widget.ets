import { formProvider } from '@kit.FormKit'
import { preferences } from '@kit.ArkData'
import { fileIo } from '@kit.CoreFileKit'
import { image } from '@kit.ImageKit'
import { rcp } from '@kit.RemoteCommunicationKit'
import { api, context, toast } from '../core/Core'
import { transientFailure } from '../core/Session'
import { Moment, resolveMedia } from '../timeline/TimelineModel'
import { buildCardBinding, cacheCard, clearCover, closeCardBinding, coverPath, hasCover } from './CardCache'
import { cardMediaUrl, cardSnapshot, emptyCard, today, TodayData } from './Today'

interface Recent { moments: Moment[] }
interface Group { moments: Moment[] }
interface Past { years: Group[] }

const MAX_CARD_IMAGE_BYTES = 1536 * 1024

async function shrinkCover(sourcePath: string, destPath: string): Promise<boolean> {
  let source: image.ImageSource | undefined = undefined
  let pixels: image.PixelMap | undefined = undefined
  let packer: image.ImagePacker | undefined = undefined
  let out: fileIo.File | undefined = undefined
  try {
    source = image.createImageSource(sourcePath)
    const info = await source.getImageInfo()
    const w = info.size.width || 480
    const h = info.size.height || 480
    const scale = Math.min(1, 560 / Math.max(w, h))
    pixels = await source.createPixelMap({
      desiredSize: { width: Math.max(1, Math.round(w * scale)), height: Math.max(1, Math.round(h * scale)) }
    })
    packer = image.createImagePacker()
    out = await fileIo.open(destPath, fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC | fileIo.OpenMode.READ_WRITE)
    await packer.packToFile(pixels, out.fd, { format: 'image/jpeg', quality: 80 })
    const size = (await fileIo.stat(out.fd)).size
    return size > 0 && size <= MAX_CARD_IMAGE_BYTES
  } catch {
    return false
  } finally {
    if (out) await fileIo.close(out).catch(() => {})
    if (packer) await packer.release().catch(() => {})
    if (pixels) await pixels.release().catch(() => {})
    if (source) await source.release().catch(() => {})
  }
}

class Cards {
  private serial: number = 0
  private time: number = 0
  private day: string = ''
  private cachedCoverOwner: string = ''
  private cachedCoverUrl: string = ''
  private writing: Promise<void> = Promise.resolve()

  preview(): boolean {
    try {
      const store = preferences.getPreferencesSync(context(), { name: 'moment-card' })
      return !!api.userId && store.getSync('hidePreviewFor', '') !== api.userId
    } catch { return !!api.userId }
  }

  setPreview(enabled: boolean): boolean {
    try {
      const store = preferences.getPreferencesSync(context(), { name: 'moment-card' })
      store.putSync('hidePreviewFor', enabled ? '' : api.userId)
      store.flush().catch(() => {})
      if (!enabled) {
        this.cachedCoverOwner = ''
        this.cachedCoverUrl = ''
      }
      if (api.userId) this.refresh(true)
      else this.clear()
      return true
    } catch {
      toast('暂时无法更新卡片设置')
      return false
    }
  }

  private async prepareCover(owner: string, version: number, url: string): Promise<string> {
    const dir = context().filesDir
    if (!url) {
      this.cachedCoverOwner = ''
      this.cachedCoverUrl = ''
      clearCover(dir)
      return ''
    }
    if (this.cachedCoverOwner === owner && this.cachedCoverUrl === url && hasCover(dir)) {
      return 'cover_' + Date.now() + '_' + version
    }
    const target = coverPath(dir)
    const rawTmp = target + '.dl'
    const packedTmp = target + '.new'
    let session: rcp.Session | undefined = undefined
    try {
      session = rcp.createSession()
      const request = new rcp.Request(url, 'GET')
      request.configuration = {
        transfer: { autoRedirect: false, timeout: { connectMs: 10000, transferMs: 15000 } }
      }
      const dest: rcp.DownloadToFile = { kind: 'file', file: rawTmp }
      request.destination = dest
      const res = await session.fetch(request)
      if (res.statusCode !== 200 || owner !== api.userId || version !== this.serial) return ''
      const size = fileIo.statSync(rawTmp).size
      if (size <= 0) return ''
      if (size <= MAX_CARD_IMAGE_BYTES) {
        fileIo.renameSync(rawTmp, target)
      } else {
        const ok = await shrinkCover(rawTmp, packedTmp)
        if (!ok || owner !== api.userId || version !== this.serial) return ''
        fileIo.renameSync(packedTmp, target)
      }
      this.cachedCoverOwner = owner
      this.cachedCoverUrl = url
      return 'cover_' + Date.now() + '_' + version
    } catch {
      return ''
    } finally {
      session?.close()
      try { if (fileIo.accessSync(rawTmp)) fileIo.unlinkSync(rawTmp) } catch {}
      try { if (fileIo.accessSync(packedTmp)) fileIo.unlinkSync(packedTmp) } catch {}
    }
  }

  // Never let a late fetch or a queued update publish the previous account's snapshot.
  private publish(version: number, data?: TodayData): void {
    if (version !== this.serial) return
    const dir = context().filesDir
    try { cacheCard(dir, data) } catch {}
    const value = data || emptyCard()
    this.writing = this.writing.then(async () => {
      const forms = await formProvider.getPublishedRunningFormInfos()
      if (data && version !== this.serial) return
      await Promise.all(forms.map(async form => {
        const built = buildCardBinding(dir, value, form.dimension === 3)
        try {
          await formProvider.updateForm(form.formId, built.binding)
        } catch {
          // Form may have been removed concurrently.
        } finally {
          closeCardBinding(built)
        }
      }))
    }).catch(() => {})
  }

  clear(): void {
    this.time = 0
    this.cachedCoverOwner = ''
    this.cachedCoverUrl = ''
    this.publish(++this.serial)
  }

  async refresh(force: boolean = false): Promise<void> {
    if (!api.userId) return
    const day = today()
    if (!force && this.day === day && Date.now() - this.time < 300000) return
    this.time = Date.now()
    this.day = day
    const version = ++this.serial
    const owner = api.userId
    try {
      if (!(await formProvider.getPublishedRunningFormInfos()).length || version !== this.serial) return
      const feed = await api.get<Recent>('/api/feed?limit=1&order=created_at')
      if (owner !== api.userId || version !== this.serial) return
      const past = await api.get<Past>('/api/memories/today?date=' + day)
      if (owner !== api.userId || version !== this.serial || day !== today()) return
      const show = this.preview()
      const first = feed.moments[0]
      let imageKey = ''
      if (show && first && Array.isArray(first.media) && first.media.length > 0) {
        if (!cardMediaUrl(first)) {
          await resolveMedia(first.media, false, (path: string) => api.get<string>(path))
          if (owner !== api.userId || version !== this.serial) return
        }
        imageKey = await this.prepareCover(owner, version, cardMediaUrl(first))
        if (owner !== api.userId || version !== this.serial) return
      } else {
        this.cachedCoverOwner = ''
        this.cachedCoverUrl = ''
        clearCover(context().filesDir)
      }
      this.publish(
        version,
        cardSnapshot(day, feed.moments, past.years.map((g: Group) => g.moments.length), show, imageKey)
      )
    } catch (e) {
      if (version === this.serial && !transientFailure(e as Error)) this.clear()
    }
  }
}
export const cards = new Cards()

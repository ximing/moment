import { fileIo } from '@kit.CoreFileKit'
import { rcp } from '@kit.RemoteCommunicationKit'
import { api } from '../core/Core'
import { network } from '../core/Network'
import { RequestError } from '../core/Session'
import { AsyncSemaphore, Ticket, PartBatch, PartRequest, CompletedPart, retryTransfer, uploadParts } from './Multipart'
import { Asset, choose, photo, removeAsset } from './Capture'

interface Complete { mediaId: string }
interface Presign {
  mime: string
  size: number
  kind: string
  durationSeconds?: number
  sortOrder: number
}
interface CompleteRequest { parts: CompletedPart[] }

type Progress = (bytes: number) => void

// Global cap on concurrent object-storage chunk buffers + PUT transfers so
// multi-video queues never multiply 3 files x 3 parts into 9 chunk buffers.
const transferSlots = new AsyncSemaphore(3)

// Dedicated unauthenticated RCP session for object storage PUTs so TLS
// connections are reused across files/parts without ever sharing API auth state.
class ManagedUploadSession {
  session: rcp.Session
  inFlight: number = 0
  closing: boolean = false

  constructor() {
    this.session = rcp.createSession({
      connectionConfiguration: {
        maxConnectionsPerHost: 4,
        maxTotalConnections: 8
      }
    })
  }

  release(): void {
    this.inFlight = Math.max(0, this.inFlight - 1)
    if (this.closing && this.inFlight === 0) {
      try { this.session.close() } catch {}
    }
  }

  retire(): void {
    this.closing = true
    if (this.inFlight === 0) {
      try { this.session.close() } catch {}
    }
  }
}

let uploadPool: ManagedUploadSession | undefined = undefined

function uploadSession(): ManagedUploadSession {
  if (!uploadPool) uploadPool = new ManagedUploadSession()
  return uploadPool
}

export function resetUploadSession(): void {
  const current = uploadPool
  uploadPool = undefined
  if (current) current.retire()
}

// Rotate object-storage TLS pool gracefully on Wi-Fi <-> Cellular handoff.
network.onNetworkChange(() => { resetUploadSession() })

function headerEtag(headers: rcp.ResponseHeaders): string {
  const raw = headers['etag'] ?? headers['ETag'] ?? headers['Etag']
  if (typeof raw === 'string') return raw
  if (Array.isArray(raw) && raw.length > 0 && typeof raw[0] === 'string') return raw[0]
  return ''
}

// Use a fresh descriptor for each range. FileIO offsets are relative to the
// descriptor's current position. Retry the same bounded buffer, never a whole video.
async function readPart(asset: Asset, start: number, length: number): Promise<ArrayBuffer> {
  let file: fileIo.File | undefined
  try {
    file = await fileIo.open(asset.path, fileIo.OpenMode.READ_ONLY)
    const data = new ArrayBuffer(length)
    const read = await fileIo.read(file.fd, data, { offset: start, length: length })
    if (read !== length) throw new Error('媒体读取不完整，请重新选择')
    return data
  } catch {
    throw new Error('无法读取媒体，请重新选择')
  } finally {
    if (file) await fileIo.close(file).catch(() => {})
  }
}

// Signed object-store URLs must never receive the Moment authorization header.
async function put(url: string, asset: Asset, offset: number, length: number, progress: Progress, attempts: number = 3): Promise<string> {
  if (!url.startsWith('https://')) throw new Error('上传地址无效')
  const epoch = api.epoch
  return transferSlots.run(async (): Promise<string> => {
    if (epoch !== api.epoch) throw new Error('已取消上传')
    if (!network.isOnline()) throw new Error('NETWORK_ERROR')
    const data = await readPart(asset, offset, length)
    let high = 0
    for (let attempt = 0; attempt < attempts; attempt++) {
      if (epoch !== api.epoch) throw new Error('已取消上传')
      if (!network.isOnline()) throw new Error('NETWORK_ERROR')
      const managed = uploadSession()
      managed.inFlight++
      try {
        const req = new rcp.Request(url, 'PUT', { 'content-type': asset.mime }, data)
        req.configuration = {
          transfer: { autoRedirect: false, timeout: { connectMs: 15000, transferMs: 120000 } },
          tracing: {
            httpEventsHandler: {
              onUploadProgress: (_totalSize: number, transferredSize: number) => {
                if (transferredSize > high) {
                  high = Math.min(transferredSize, length)
                  progress(offset + high)
                }
              }
            }
          }
        }
        const res = await managed.session.fetch(req)
        const status = res.statusCode
        if (status >= 200 && status < 300) {
          progress(offset + length)
          return headerEtag(res.headers)
        }
        if (status < 500) throw new RequestError(status, '媒体上传失败，请重新选择')
      } catch (e) {
        if (e instanceof RequestError) throw e
        if (!network.isOnline()) throw new Error('NETWORK_ERROR')
        // Network failures and 5xx may be retried with the same presigned URL.
      } finally {
        managed.release()
      }
    }
    throw new Error('NETWORK_ERROR')
  })
}

async function transfer(asset: Asset, order: number, progress: Progress, epoch: number): Promise<string> {
  if (!network.isOnline()) throw new Error('NETWORK_ERROR')
  const input: Presign = { mime: asset.mime, kind: asset.kind, size: asset.size, sortOrder: order,
    durationSeconds: asset.seconds }
  const ticket = await api.post<Ticket>('/api/media/presign', input)
  const path = '/api/media/' + ticket.mediaId
  try {
    const body: CompleteRequest = { parts: [] }
    if (ticket.method === 'put' && ticket.url && asset.size <= 5 * 1024 * 1024) {
      await put(ticket.url, asset, 0, asset.size, progress, 1)
    } else if (ticket.method === 'multipart') {
      const partBytes = new Map<number, number>()
      const reportPart = (partStart: number, sent: number): void => {
        partBytes.set(partStart, Math.max(partBytes.get(partStart) ?? 0, sent))
        let totalSent = 0
        partBytes.forEach((value: number) => { totalSent += value })
        progress(totalSent)
      }
      body.parts = await uploadParts(ticket, asset.size, async (batch: PartRequest) => {
        if (api.epoch !== epoch) throw new Error('已取消上传')
        return api.post<PartBatch>(path + '/parts', batch)
      }, async (url: string, start: number, length: number) => {
        if (api.epoch !== epoch) throw new Error('已取消上传')
        return put(url, asset, start, length, (loaded: number) => {
          reportPart(start, Math.max(0, loaded - start))
        })
      }, 3)
    } else {
      throw new Error('媒体上传方式无效')
    }
    if (api.epoch !== epoch) throw new Error('已取消上传')
    const result = await api.post<Complete>(path + '/complete', body)
    return result.mediaId
  } catch (e) {
    if (api.epoch === epoch) api.delete<void>(path).catch(() => {})
    throw e as Error
  }
}

// After the same signed URL has exhausted its retries, request a fresh
// ticket for temporary failures only. Never repeat a moment POST here.
export async function upload(asset: Asset, order: number, progress: Progress): Promise<string> {
  const epoch = api.epoch
  return retryTransfer(() => {
    progress(0)
    return transfer(asset, order, progress, epoch)
  }, () => epoch === api.epoch && network.isOnline(), (error: Error) => error instanceof RequestError ? error.status : 0)
}

// Shared by profile and chain appearance. The picker grants access only to
// selected items. Re-encode pixels without including EXIF metadata in the JPEG.
export async function pickImage(): Promise<string> {
  const uid = api.userId
  const images = await choose(false, false, 1)
  if (!images.length) return ''
  const image = await photo(images[0], false)
  try {
    if (uid !== api.userId) throw new Error('账号已切换，请重试')
    return await upload(image, 0, () => {})
  } finally {
    removeAsset(image)
  }
}

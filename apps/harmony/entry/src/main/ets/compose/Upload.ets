import { fileIo } from '@kit.CoreFileKit'
import { http } from '@kit.NetworkKit'
import { api } from '../core/Core'
import { RequestError } from '../core/Session'
import { Ticket, PartBatch, PartRequest, CompletedPart, retryTransfer, uploadParts } from './Multipart'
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
  const data = await readPart(asset, offset, length)
  let high = 0
  for (let attempt = 0; attempt < attempts; attempt++) {
    if (epoch !== api.epoch) throw new Error('已取消上传')
    const request = http.createHttp()
    try {
      request.on('dataSendProgress', (info: http.DataSendProgressInfo) => {
        if (info.sendSize > high) {
          high = Math.min(info.sendSize, length)
          progress(offset + high)
        }
      })
      const headers: Record<string, string> = { 'Content-Type': asset.mime }
      const response = await request.request(url, {
        method: http.RequestMethod.PUT, header: headers, extraData: data, usingCache: false,
        connectTimeout: 15000, readTimeout: 120000
      })
      const status = response.responseCode
      if (status >= 200 && status < 300) {
        progress(offset + length)
        const fields = response.header as Record<string, string>
        return fields['etag'] || fields['ETag'] || fields['Etag'] || ''
      }
      if (status < 500) throw new RequestError(status, '媒体上传失败，请重新选择')
    } catch (e) {
      if (e instanceof RequestError) throw e
      // Network failures and 5xx may be retried with the same presigned URL.
    } finally {
      request.destroy()
    }
  }
  throw new Error('NETWORK_ERROR')
}

async function transfer(asset: Asset, order: number, progress: Progress, epoch: number): Promise<string> {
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
  }, () => epoch === api.epoch, (error: Error) => error instanceof RequestError ? error.status : 0)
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

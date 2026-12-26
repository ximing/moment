import { fileIo, fileUri, picker } from '@kit.CoreFileKit'
import { photoAccessHelper } from '@kit.MediaLibraryKit'
import { rcp } from '@kit.RemoteCommunicationKit'
import { api, context } from '../core/Core'
import { MediaItem } from './TimelineModel'

function suffix(mime: string): string {
  if (/^image\/(gif|png|webp|heic|heif)$/.test(mime)) return mime.slice(6)
  return 'jpg'
}

async function saveTarget(path: string, basename: string, ext: string, album: boolean): Promise<string> {
  if (!album) {
    const options = new picker.DocumentSaveOptions()
    options.newFileNames = [basename + '.' + ext]
    const selected = await new picker.DocumentViewPicker(context()).save(options)
    return selected[0] ?? ''
  }
  const library = photoAccessHelper.getPhotoAccessHelper(context())
  try {
    const config: photoAccessHelper.PhotoCreationConfig = {
      title: basename, fileNameExtension: ext, photoType: photoAccessHelper.PhotoType.IMAGE
    }
    const uris = await library.showAssetsCreationDialog([fileUri.getUriFromPath(path)], [config])
    return uris[0] ?? ''
  } catch {
    throw new Error('未能保存到相册，请检查系统授权')
  } finally {
    await library.release().catch(() => {})
  }
}

// No Moment credentials are sent to storage. Keep the partial file private
// until the original has downloaded, then write only to a user-selected URI.
export async function exportPicture(item: MediaItem, album: boolean): Promise<boolean> {
  if (!/^https?:\/\//i.test(item.url)) throw new Error('图片地址无效')
  const epoch = api.epoch
  const name = 'Moment-' + Date.now()
  const ext = suffix(item.mime)
  const path = context().cacheDir + '/' + name + '.' + ext
  let session: rcp.Session | undefined = undefined
  let destination: fileIo.File | undefined = undefined
  try {
    session = rcp.createSession()
    const request = new rcp.Request(item.url, 'GET')
    request.configuration = { transfer: { autoRedirect: false, timeout: { connectMs: 12000, transferMs: 90000 } } }
    const file: rcp.DownloadToFile = { kind: 'file', file: path }
    request.destination = file
    const response = await session.fetch(request)
    if (response.statusCode !== 200) throw new Error('图片下载失败')
    if (epoch !== api.epoch) return false
    const uri = await saveTarget(path, name, ext, album)
    if (!uri || epoch !== api.epoch) return false
    destination = await fileIo.open(uri, fileIo.OpenMode.WRITE_ONLY)
    await fileIo.copyFile(path, destination.fd)
    await fileIo.close(destination)
    destination = undefined
    return true
  } catch (e) {
    if (e instanceof Error && e.message === '未能保存到相册，请检查系统授权') throw e
    throw new Error('原图保存失败，请检查网络或可用空间')
  } finally {
    session?.close()
    if (destination) await fileIo.close(destination).catch(() => {})
    await fileIo.unlink(path).catch(() => {})
  }
}

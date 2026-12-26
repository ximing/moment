import { abilityAccessCtrl } from '@kit.AbilityKit'
import { util } from '@kit.ArkTS'
import { camera, cameraPicker } from '@kit.CameraKit'
import { fileIo, fileUri } from '@kit.CoreFileKit'
import { image } from '@kit.ImageKit'
import { geoLocationManager } from '@kit.LocationKit'
import { media } from '@kit.MediaKit'
import { photoAccessHelper } from '@kit.MediaLibraryKit'
import { context } from '../core/Core'
import { coordinate, Coords, ExifInfo, exifWall } from './Draft'

const MB = 1024 * 1024

export interface Asset {
  kind: string
  path: string
  uri: string
  mime: string
  size: number
  seconds?: number
  wall?: number
  coords?: Coords
  poster?: Asset
  stored?: boolean
}

export function removeAsset(item?: Asset): void {
  // Local.ets releases persisted files only after committing a new draft index.
  if (!item || item.stored) return
  // Videos are borrowed picker URIs. We own the JPEG, optional poster and recording.
  if (item.kind !== 'video') fileIo.unlink(item.path).catch(() => {})
  removeAsset(item.poster)
}

function cacheFile(ext: string): string {
  return context().cacheDir + '/moment-' + util.generateRandomUUID() + ext
}

export async function choose(isVideo: boolean, capture: boolean, limit: number): Promise<string[]> {
  try {
    if (capture) {
      const modes = [isVideo ? cameraPicker.PickerMediaType.VIDEO : cameraPicker.PickerMediaType.PHOTO]
      const result = await cameraPicker.pick(context(), modes, {
        cameraPosition: camera.CameraPosition.CAMERA_POSITION_BACK, videoDuration: 300
      })
      return result.resultCode === 0 && result.resultUri ? [result.resultUri] : []
    }
    const result = await new photoAccessHelper.PhotoViewPicker().select({
      MIMEType: isVideo ? photoAccessHelper.PhotoViewMIMETypes.VIDEO_TYPE : photoAccessHelper.PhotoViewMIMETypes.IMAGE_TYPE,
      maxSelectNumber: limit
    })
    return result.photoUris.slice(0, limit)
  } catch (e) {
    if (/cancel/i.test((e as Error).message || '')) return []
    throw new Error(capture ? '无法打开相机' : '无法读取相册')
  }
}

async function jpeg(pixels: image.PixelMap): Promise<Asset> {
  const path = cacheFile('.jpg')
  const packer = image.createImagePacker()
  let file: fileIo.File | undefined
  let keep = false
  try {
    file = await fileIo.open(path, fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE)
    await packer.packToFile(pixels, file.fd, { format: 'image/jpeg', quality: 85 })
    const size = (await fileIo.stat(file.fd)).size
    if (size < 1 || size > 10 * MB) throw new Error('压缩后的图片仍超过 10 MB')
    keep = true
    return { kind: 'image', path: path, uri: fileUri.getUriFromPath(path), mime: 'image/jpeg', size: size }
  } catch {
    throw new Error('无法压缩图片，请检查图片大小与可用空间')
  } finally {
    if (file) await fileIo.close(file).catch(() => {})
    await packer.release().catch(() => {})
    if (!keep) await fileIo.unlink(path).catch(() => {})
  }
}

async function property(source: image.ImageSource, key: image.PropertyKey): Promise<string> {
  try {
    return (await source.getImageProperty(key)) || ''
  } catch {
    return ''
  }
}

async function metadata(source: image.ImageSource, item: ExifInfo): Promise<void> {
  item.wall = exifWall(await property(source, image.PropertyKey.DATE_TIME_ORIGINAL)) ??
    exifWall(await property(source, image.PropertyKey.DATE_TIME_DIGITIZED)) ??
    exifWall(await property(source, image.PropertyKey.DATE_TIME))
  const lat = coordinate(await property(source, image.PropertyKey.GPS_LATITUDE),
    await property(source, image.PropertyKey.GPS_LATITUDE_REF))
  const lng = coordinate(await property(source, image.PropertyKey.GPS_LONGITUDE),
    await property(source, image.PropertyKey.GPS_LONGITUDE_REF))
  if (Math.abs(lat) <= 90 && Math.abs(lng) <= 180 && (lat !== 0 || lng !== 0)) {
    item.coords = { lat: lat, lng: lng }
  }
}

export async function photo(uri: string, readExif: boolean, info: ExifInfo = {}): Promise<Asset> {
  let file: fileIo.File | undefined
  let src: image.ImageSource | undefined
  let pixels: image.PixelMap | undefined
  try {
    file = await fileIo.open(uri, fileIo.OpenMode.READ_ONLY)
    src = image.createImageSource(file.fd)
    if (readExif) await metadata(src, info)
    const size = (await src.getImageInfo()).size
    const ratio = Math.min(1, 2048 / Math.max(size.width, size.height))
    pixels = await src.createPixelMap({ editable: true, desiredSize: {
      width: Math.max(1, Math.round(size.width * ratio)), height: Math.max(1, Math.round(size.height * ratio))
    } })
    const orientation = await property(src, image.PropertyKey.ORIENTATION)
    if (['6', '5', '7', 'Right-top', 'Left-top', 'Right-bottom'].includes(orientation)) await pixels.rotate(90)
    if (['3', 'Bottom-right'].includes(orientation)) await pixels.rotate(180)
    if (['8', 'Left-bottom'].includes(orientation)) await pixels.rotate(270)
    if (['2', '5', 'Top-right', 'Left-top'].includes(orientation)) await pixels.flip(true, false)
    if (['4', '7', 'Bottom-left', 'Right-bottom'].includes(orientation)) await pixels.flip(false, true)
    const asset = await jpeg(pixels)
    asset.wall = info.wall
    asset.coords = info.coords
    return asset
  } catch {
    throw new Error('无法处理这张图片，请换一张重试')
  } finally {
    await pixels?.release().catch(() => {})
    await src?.release().catch(() => {})
    if (file) await fileIo.close(file).catch(() => {})
  }
}

export async function video(uri: string): Promise<Asset> {
  let file: fileIo.File | undefined
  let reader: media.AVMetadataExtractor | undefined
  let frame: image.PixelMap | undefined
  try {
    file = await fileIo.open(uri, fileIo.OpenMode.READ_ONLY)
    const size = (await fileIo.stat(file.fd)).size
    if (size < 1 || size > 500 * MB) throw new Error('视频不能超过 500 MB，请先压缩')
    reader = await media.createAVMetadataExtractor()
    reader.fdSrc = { fd: file.fd, offset: 0, length: size }
    const info = await reader.fetchMetadata()
    const duration = Number(info.duration) / 1000
    if (!(duration > 0 && duration <= 300)) throw new Error('请选择不超过 5 分钟的视频')
    const mime = info.mimeType || 'video/mp4'
    if (!['video/mp4', 'video/quicktime', 'video/webm'].includes(mime)) throw new Error('请选择 MP4、MOV 或 WebM 视频')
    const result: Asset = { kind: 'video', path: uri, uri: uri, mime: mime, size: size,
      seconds: Math.max(1, Math.round(duration)) }
    try {
      const width = Number(info.videoWidth)
      const height = Number(info.videoHeight)
      const ratio = Math.min(1, 1280 / Math.max(width, height))
      frame = await reader.fetchFrameByTime(0, media.AVImageQueryOptions.AV_IMAGE_QUERY_CLOSEST_SYNC,
        { width: Math.round(width * ratio), height: Math.round(height * ratio) })
      result.poster = await jpeg(frame)
    } catch {
      // Some codecs cannot provide a poster. Publishing the original still works.
    }
    return result
  } catch (e) {
    if (e instanceof Error && e.message.startsWith('视频')) throw e
    throw new Error('请选择可读取且不超过 5 分钟的 MP4、MOV 或 WebM 视频')
  } finally {
    await frame?.release().catch(() => {})
    await reader?.release().catch(() => {})
    if (file) await fileIo.close(file).catch(() => {})
  }
}

export async function locate(ask: boolean): Promise<Coords> {
  try {
    const manager = abilityAccessCtrl.createAtManager()
    if (ask) await manager.requestPermissionsFromUser(context(),
      ['ohos.permission.APPROXIMATELY_LOCATION', 'ohos.permission.LOCATION'])
    if (manager.checkAccessTokenSync(context().applicationInfo.accessTokenId,
      'ohos.permission.APPROXIMATELY_LOCATION') !== 0) throw new Error('LOCATION_DENIED')
  } catch {
    throw new Error('请在系统设置中允许时刻获取位置')
  }
  try {
    const position = await geoLocationManager.getCurrentLocation({
      locatingPriority: geoLocationManager.LocatingPriority.PRIORITY_LOCATING_SPEED, locatingTimeoutMs: 10000
    })
    return { lat: position.latitude, lng: position.longitude }
  } catch {
    throw new Error('未获取到位置，请检查定位服务或手动填写')
  }
}

export class VoiceRecorder {
  private recorder?: media.AVRecorder
  private file?: fileIo.File
  private path: string = ''
  private started: number = 0

  async begin(active: () => boolean, interrupted: () => void): Promise<void> {
    try {
      const grant = await abilityAccessCtrl.createAtManager()
        .requestPermissionsFromUser(context(), ['ohos.permission.MICROPHONE'])
      if (grant.authResults[0] !== 0) throw new Error('MICROPHONE_DENIED')
    } catch {
      throw new Error('请在系统设置中允许时刻使用麦克风')
    }
    if (!active()) return
    this.path = cacheFile('.m4a')
    try {
      this.file = await fileIo.open(this.path, fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE)
      const recorder = await media.createAVRecorder()
      this.recorder = recorder
      recorder.on('error', () => { if (this.recorder === recorder) interrupted() })
      recorder.on('stateChange', (s: media.AVRecorderState) => {
        if (this.recorder === recorder && ['error', 'paused', 'stopped'].includes(s)) interrupted()
      })
      await recorder.prepare({
        audioSourceType: media.AudioSourceType.AUDIO_SOURCE_TYPE_MIC,
        profile: { audioBitrate: 64000, audioChannels: 1, audioSampleRate: 44100,
          audioCodec: media.CodecMimeType.AUDIO_AAC, fileFormat: media.ContainerFormatType.CFT_MPEG_4A },
        url: 'fd://' + this.file.fd
      })
      if (!active()) throw new Error('已取消录音')
      await recorder.start()
      this.started = Date.now()
    } catch {
      await this.finish(false)
      throw new Error('无法开始录音，请检查麦克风和存储空间')
    }
  }

  async finish(keep: boolean): Promise<Asset | undefined> {
    const file = this.file
    const path = this.path
    const recorder = this.recorder
    this.file = undefined
    this.recorder = undefined
    this.path = ''
    let saved = false
    try {
      if (!file || !recorder) return undefined
      const seconds = Math.min(300, Math.max(1, Math.round((Date.now() - this.started) / 1000)))
      if (recorder.state === 'started' || recorder.state === 'paused') await recorder.stop()
      if (!keep) return undefined
      const size = (await fileIo.stat(file.fd)).size
      if (size < 1 || size > 25 * MB) throw new Error('语音大小不符合要求')
      saved = true
      return { kind: 'audio', path: path, uri: fileUri.getUriFromPath(path), mime: 'audio/mp4', size: size,
        seconds: seconds }
    } catch {
      if (keep) throw new Error('录音未能保存，请重试')
      return undefined
    } finally {
      if (recorder) await recorder.release().catch(() => {})
      if (file) await fileIo.close(file).catch(() => {})
      if (path && !saved) await fileIo.unlink(path).catch(() => {})
    }
  }
}

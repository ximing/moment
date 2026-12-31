import { abilityAccessCtrl } from '@kit.AbilityKit'
import { dataSharePredicates } from '@kit.ArkData'
import { util } from '@kit.ArkTS'
import { BusinessError } from '@kit.BasicServicesKit'
import { camera, cameraPicker } from '@kit.CameraKit'
import { fileIo, fileUri } from '@kit.CoreFileKit'
import { image } from '@kit.ImageKit'
import { geoLocationManager } from '@kit.LocationKit'
import { map, mapCommon, sceneMap } from '@kit.MapKit'
import { media } from '@kit.MediaKit'
import { photoAccessHelper } from '@kit.MediaLibraryKit'
import { baseContext, context } from '../core/Core'
import { coordinate, Coords, ExifInfo, exifWall, invertCoordinate, needsGcj02Inverse, normalizeVideoMime,
  PickedPlace, pickedPlaceName, shareKindFromPath } from './Draft'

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

export interface PickedMedia {
  uri: string
  isVideo: boolean
  movingPhoto?: boolean
  temporary?: boolean
}

function cacheFile(ext: string): string {
  return baseContext().cacheDir + '/moment-' + util.generateRandomUUID() + ext
}

// Sweep orphaned temporary capture/share files older than maxAgeMs from cacheDir.
export async function sweepStaleCache(maxAgeMs: number = 60 * 60 * 1000): Promise<void> {
  try {
    const dir = baseContext().cacheDir
    const files = await fileIo.listFile(dir)
    const now = Date.now()
    for (const name of files) {
      if (!/^(?:moment-|Moment-)/.test(name)) continue
      const full = dir + '/' + name
      try {
        const stat = await fileIo.stat(full)
        if (!stat.isDirectory() && stat.mtime > 0 && now - stat.mtime * 1000 >= maxAgeMs) {
          await fileIo.unlink(full).catch(() => {})
        }
      } catch {}
    }
  } catch {}
}

// Attempt to extract the short video stream of a picker-selected Moving Photo
// when the user kept the moving-photo badge enabled. Falls back cleanly to the
// static JPEG image if unavailable on the current OS/permission level.
async function extractMovingPhotoVideo(photoUri: string): Promise<string> {
  const ctx = baseContext()
  const helper = photoAccessHelper.getPhotoAccessHelper(ctx)
  let fetchResult: photoAccessHelper.FetchResult<photoAccessHelper.PhotoAsset> | undefined = undefined
  let destPath = ''
  let keep = false
  try {
    const predicates = new dataSharePredicates.DataSharePredicates()
    predicates.equalTo(photoAccessHelper.PhotoKeys.URI, photoUri)
    fetchResult = await helper.getAssets({ fetchColumns: [], predicates: predicates })
    const asset = await fetchResult.getFirstObject()
    if (!asset) return ''
    const moving = await new Promise<photoAccessHelper.MovingPhoto | undefined>((resolve) => {
      let settled = false
      const done = (value?: photoAccessHelper.MovingPhoto): void => {
        if (settled) return
        settled = true
        resolve(value)
      }
      const timer = setTimeout(() => done(undefined), 4000)
      photoAccessHelper.MediaAssetManager.requestMovingPhoto(ctx, asset, {
        deliveryMode: photoAccessHelper.DeliveryMode.FAST_MODE
      }, {
        onDataPrepared: (mp: photoAccessHelper.MovingPhoto): void => {
          clearTimeout(timer)
          done(mp)
        }
      }).catch(() => {
        clearTimeout(timer)
        done(undefined)
      })
    })
    if (!moving) return ''
    destPath = cacheFile('.mp4')
    const placeholder = await fileIo.open(destPath, fileIo.OpenMode.CREATE | fileIo.OpenMode.WRITE_ONLY)
    await fileIo.close(placeholder).catch(() => {})
    const destUri = fileUri.getUriFromPath(destPath)
    await moving.requestContent(photoAccessHelper.ResourceType.VIDEO_RESOURCE, destUri)
    if (fileIo.accessSync(destPath) && fileIo.statSync(destPath).size > 0) {
      keep = true
      return destPath
    }
    return ''
  } catch {
    return ''
  } finally {
    if (destPath && !keep) await fileIo.unlink(destPath).catch(() => {})
    try { fetchResult?.close() } catch {}
    await helper.release().catch(() => {})
  }
}

export async function chooseMedia(mode: 'image' | 'video' | 'mixed', capture: boolean, limit: number): Promise<PickedMedia[]> {
  try {
    if (capture) {
      const isVideo = mode === 'video'
      const modes = [isVideo ? cameraPicker.PickerMediaType.VIDEO : cameraPicker.PickerMediaType.PHOTO]
      const result = await cameraPicker.pick(context(), modes, {
        cameraPosition: camera.CameraPosition.CAMERA_POSITION_BACK, videoDuration: 300
      })
      return result.resultCode === 0 && result.resultUri ? [{ uri: result.resultUri, isVideo: isVideo }] : []
    }
    const options = new photoAccessHelper.PhotoSelectOptions()
    options.MIMEType = mode === 'video'
      ? photoAccessHelper.PhotoViewMIMETypes.VIDEO_TYPE
      : mode === 'mixed'
        ? photoAccessHelper.PhotoViewMIMETypes.IMAGE_VIDEO_TYPE
        : photoAccessHelper.PhotoViewMIMETypes.IMAGE_TYPE
    options.maxSelectNumber = limit
    if (mode === 'mixed') options.isMovingPhotoBadgeShown = true
    const result = await new photoAccessHelper.PhotoViewPicker().select(options)
    const uris = result.photoUris.slice(0, limit)
    const badgeStates = result.movingPhotoBadgeStates
    const picked: PickedMedia[] = []
    for (let i = 0; i < uris.length; i++) {
      const uri = uris[i]
      const isVid = mode === 'video' || (mode === 'mixed' && shareKindFromPath(uri) === 'video')
      if (!isVid && mode === 'mixed' && badgeStates &&
        badgeStates[i] === photoAccessHelper.MovingPhotoBadgeStateType.MOVING_PHOTO_ENABLED) {
        const clipPath = await extractMovingPhotoVideo(uri)
        if (clipPath) {
          picked.push({ uri: clipPath, isVideo: true, movingPhoto: true, temporary: true })
          continue
        }
      }
      picked.push({ uri: uri, isVideo: isVid })
    }
    return picked
  } catch (e) {
    if (/cancel/i.test((e as Error).message || '')) return []
    throw new Error(capture ? '无法打开相机' : '无法读取相册')
  }
}

export async function choose(isVideo: boolean, capture: boolean, limit: number): Promise<string[]> {
  const picked = await chooseMedia(isVideo ? 'video' : 'image', capture, limit)
  return picked.map((item: PickedMedia) => item.uri)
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
    const orientation = await property(src, image.PropertyKey.ORIENTATION)
    const flipH = ['2', '5', 'Top-right', 'Left-top'].includes(orientation)
    const flipV = ['4', '7', 'Bottom-left', 'Right-bottom'].includes(orientation)
    const rotateDeg = ['6', '5', '7', 'Right-top', 'Left-top', 'Right-bottom'].includes(orientation) ? 90
      : ['3', 'Bottom-right'].includes(orientation) ? 180
      : ['8', 'Left-bottom'].includes(orientation) ? 270 : 0
    // Per Image Kit DecodingOptions docs, editable=false improves decode/pack
    // performance when no post-decode flip is required; apply rotation during decode.
    const needsFlip = flipH || flipV
    pixels = await src.createPixelMap({
      editable: needsFlip,
      rotate: needsFlip ? 0 : rotateDeg,
      desiredSize: {
        width: Math.max(1, Math.round(size.width * ratio)),
        height: Math.max(1, Math.round(size.height * ratio))
      }
    })
    if (needsFlip) {
      if (rotateDeg) await pixels.rotate(rotateDeg)
      if (flipH) await pixels.flip(true, false)
      if (flipV) await pixels.flip(false, true)
    }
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
    const mime = normalizeVideoMime(info.mimeType, uri)
    if (!mime) throw new Error('请选择 MP4、MOV 或 WebM 视频')
    const result: Asset = { kind: 'video', path: uri, uri: uri, mime: mime, size: size,
      seconds: Math.max(1, Math.round(duration)) }
    try {
      const width = Number(info.videoWidth)
      const height = Number(info.videoHeight)
      if (width > 0 && height > 0) {
        const ratio = Math.min(1, 1280 / Math.max(width, height))
        frame = await reader.fetchFrameByTime(0, media.AVImageQueryOptions.AV_IMAGE_QUERY_CLOSEST_SYNC,
          { width: Math.max(1, Math.round(width * ratio)), height: Math.max(1, Math.round(height * ratio)) })
        result.poster = await jpeg(frame)
      }
    } catch {
      // Some codecs cannot provide a poster. Publishing the original still works.
    }
    return result
  } catch (e) {
    if (e instanceof Error && (e.message.startsWith('视频') || e.message.startsWith('请选择'))) throw e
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

export function supportsMapPicker(): boolean {
  return canIUse('SystemCapability.Map.Core')
}

function wgs84ToGcj02(point: Coords): Coords {
  const wgs84: mapCommon.LatLng = { latitude: point.lat, longitude: point.lng }
  try {
    const converted = map.convertCoordinateSync(mapCommon.CoordinateType.WGS84, mapCommon.CoordinateType.GCJ02, wgs84)
    return { lat: converted.latitude, lng: converted.longitude }
  } catch {
    return point
  }
}

async function toMapCoords(point: Coords): Promise<mapCommon.LatLng> {
  const wgs84: mapCommon.LatLng = { latitude: point.lat, longitude: point.lng }
  try {
    const rectified = await map.rectifyCoordinate(context(), [{
      coordinateType: mapCommon.CoordinateType.WGS84,
      location: wgs84
    }])
    if (rectified.length > 0 && rectified[0].location) return rectified[0].location
  } catch {
    // Fall back to local coordinate conversion when routing lookup is unavailable.
  }
  if (!needsGcj02Inverse(point)) return wgs84
  const converted = wgs84ToGcj02(point)
  return { latitude: converted.lat, longitude: converted.lng }
}

async function fromMapCoords(point: mapCommon.LatLng, countryCode?: string): Promise<Coords> {
  const raw: Coords = { lat: point.latitude, lng: point.longitude }
  let useGcj02 = needsGcj02Inverse(raw, countryCode)
  try {
    const rectified = await map.rectifyCoordinate(context(), [{
      coordinateType: mapCommon.CoordinateType.WGS84,
      location: point
    }])
    if (rectified.length > 0) useGcj02 = rectified[0].coordinateType === mapCommon.CoordinateType.GCJ02
  } catch {
    // Keep region-based fallback.
  }
  return useGcj02 ? invertCoordinate(raw, wgs84ToGcj02) : raw
}

export async function pickMapPlace(initial?: Coords): Promise<PickedPlace | undefined> {
  if (!supportsMapPicker()) throw new Error('当前设备暂不支持地图选点')
  const ctx = context()
  const options: sceneMap.LocationChoosingOptions = {
    searchEnabled: true,
    showNearbyPoi: true
  }
  if (initial) options.location = await toMapCoords(initial)
  return await new Promise<PickedPlace | undefined>((resolve, reject) => {
    let settled = false
    options.cancelCallback = () => {
      if (settled) return
      settled = true
      resolve(undefined)
    }
    sceneMap.chooseLocation(ctx, options).then((result: sceneMap.LocationChoosingResult) => {
      if (settled) return
      settled = true
      if (!result || !result.location) {
        resolve(undefined)
        return
      }
      const countryCode = result.addressComponent?.countryCode
      fromMapCoords(result.location, countryCode).then((coords: Coords) => {
        resolve({ coords: coords, name: pickedPlaceName(result.name, result.address) })
      }).catch(() => {
        resolve({ coords: { lat: result.location.latitude, lng: result.location.longitude },
          name: pickedPlaceName(result.name, result.address) })
      })
    }).catch((err: BusinessError) => {
      if (settled) return
      settled = true
      const code = typeof err?.code === 'number' ? err.code : 0
      const msg = typeof err?.message === 'string' ? err.message : ''
      if (/cancel/i.test(msg)) {
        resolve(undefined)
        return
      }
      if (code === 801) reject(new Error('当前设备暂不支持地图选点'))
      else if (code === 1002600002) reject(new Error('无法连接地图服务，请检查网络'))
      else if (code === 1002600003 || code === 1002600004) {
        reject(new Error('地图服务未开通或签名未生效，可先使用定位或手填'))
      } else reject(new Error('无法打开地图选点，请改用定位或手动填写'))
    })
  })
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

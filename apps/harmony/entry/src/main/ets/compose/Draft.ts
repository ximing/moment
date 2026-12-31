import type { MediaItem } from '../timeline/TimelineModel'

// Wire shapes are the subset of packages/dto used in the editor. Keep omitted fields
// distinct from null in PATCH so we don't convert AI people or EXIF places to manual.
export interface Chain { id: string; name: string; template: string; myRole: string }
export interface Tag { id: string; name: string }
export interface Person extends Tag { userId?: string | null; source?: string }
export interface Member { userId: string; nickname: string }
export interface Coords { lat: number; lng: number }
export interface PickedPlace { coords: Coords; name: string }
export interface Place { lat?: number | null; lng?: number | null; name?: string | null }
export type MediaRow = MediaItem
export interface Field { key: string; label: string; type: string; options?: string[] }
export interface Property { type?: string; enum?: string[] }
interface Schema { properties?: Record<string, Property> }
interface Publisher { label?: string }
export interface Kind { key: string; label: string; publisher?: Publisher; payloadSchema: Schema }
export interface Milestone { key: string; label: string; icon?: string }
export interface Manifest { momentFields?: Field[]; kinds?: Kind[]; milestoneCatalog?: Milestone[] }
export interface ChainDetail { templateManifest: Manifest }
export type Payload = Record<string, Object | null>
export interface Original {
  id: string
  chainId: string
  type: string
  content: string
  kind: string
  payload: Payload | null
  happenedAt: string
  happenedTzOffset: number
  isBackfill: boolean
  tags: Tag[]
  persons: Person[]
  place: Place | null
  media: MediaRow[]
}

export function chainChoices(all: Chain[], origin: string): Chain[] {
  return all.filter((c: Chain) => c.myRole === 'editor' || c.myRole === 'owner' || c.id === origin)
}

export class ChainDraft {
  kind: string = 'standard'
  payload: Payload = {}
  people: Person[] = []
  peopleTouched: boolean = false
  tags: string[] = []

  static from(m: Original): ChainDraft {
    const d = new ChainDraft()
    d.kind = m.kind
    d.payload = m.payload ?? {}
    d.people = m.persons
    d.tags = m.tags.map((t: Tag) => t.id)
    return d
  }

  unavailableTags(options: Tag[]): string[] {
    return this.tags.filter((id: string) => !options.some((tag: Tag) => tag.id === id))
  }

  compatibleCopy(): ChainDraft {
    const d = new ChainDraft()
    d.kind = this.kind
    d.payload = this.payload
    return d
  }
}

// Store wall-clock fields as UTC during editing, independent of the device's
// current offset. This also preserves the original offset across DST changes.
export function wallTime(m: Original): number {
  return Date.parse(m.happenedAt) - m.happenedTzOffset * 60000
}

export function asWall(local: Date): number {
  return local.getTime() - local.getTimezoneOffset() * 60000
}

export function asLocal(wall: number): Date {
  const d = new Date(wall)
  return new Date(d.getUTCFullYear(), d.getUTCMonth(), d.getUTCDate(),
    d.getUTCHours(), d.getUTCMinutes(), d.getUTCSeconds(), d.getUTCMilliseconds())
}

export function exifWall(value: string): number | undefined {
  const p = value.trim().match(/^(\d{4})[:-](\d\d)[:-](\d\d)[ T](\d\d):(\d\d)/)
  if (!p) return undefined
  const result = Date.UTC(Number(p[1]), Number(p[2]) - 1, Number(p[3]), Number(p[4]), Number(p[5]))
  const expected = p[1] + '-' + p[2] + '-' + p[3] + 'T' + p[4] + ':' + p[5]
  return new Date(result).toISOString().slice(0, 16) === expected ? result : undefined
}

// Harmony EXIF properties can contain rational DMS or decimal coordinates.
export function coordinate(value: string, ref: string): number {
  const parts = value.trim().split(/[,°'"\s]+/).filter((s: string) => s !== '')
  if (parts.length < 1 || parts.length > 3) return NaN
  let degrees = 0
  for (let i = 0; i < parts.length; i++) {
    const pair = parts[i].split('/')
    const n = Number(pair[0]) / (pair.length === 1 ? 1 : Number(pair[1]))
    if (!Number.isFinite(n) || (i > 0 && (n < 0 || n >= 60))) return NaN
    degrees += n / Math.pow(60, i)
  }
  return ['S', 'W'].includes(ref.trim().toUpperCase()) ? -Math.abs(degrees) : degrees
}

export function pickedPlaceName(name?: string, address?: string): string {
  const poi = (name ?? '').trim()
  if (poi && poi !== '标记点') return poi.slice(0, 255)
  const detail = (address ?? '').trim()
  return detail ? detail.slice(0, 255) : ''
}

export function needsGcj02Inverse(point: Coords, countryCode?: string): boolean {
  const code = (countryCode ?? '').trim().toUpperCase()
  if (code) return code === 'CN' || code === 'HK' || code === 'MO'
  const lat = point.lat
  const lng = point.lng
  if (lat < 0.8293 || lat > 55.8271 || lng < 72.004 || lng > 137.8347) return false
  if (lat >= 21.8 && lat <= 25.4 && lng >= 119.9 && lng <= 122.1) return false
  return true
}

export function invertCoordinate(target: Coords, forward: (point: Coords) => Coords): Coords {
  let guess: Coords = { lat: target.lat, lng: target.lng }
  for (let i = 0; i < 6; i++) {
    const mapped = forward(guess)
    if (!Number.isFinite(mapped.lat) || !Number.isFinite(mapped.lng)) return target
    const dLat = mapped.lat - target.lat
    const dLng = mapped.lng - target.lng
    guess = { lat: guess.lat - dLat, lng: guess.lng - dLng }
    if (Math.abs(dLat) < 1e-8 && Math.abs(dLng) < 1e-8) break
  }
  return guess
}

export function fieldLabel(key: string): string {
  const labels: Record<string, string> = {
    'metric': '测量项目', 'height': '身高', 'weight': '体重', 'boy': '男宝', 'girl': '女宝', 'unknown': '未知',
    'unit': '单位', 'value': '数值', 'catalog_key': '里程碑', 'custom_label': '自定义里程碑',
    'note': '随手记一句', 'topic': '主题', 'decision': '决定', 'next_step': '下一步'
  }
  return labels[key] || key
}

export function fieldsFor(manifest: Manifest, kind: string): Field[] {
  if (kind === 'standard') return manifest.momentFields ?? []
  const definition = manifest.kinds?.find((k: Kind) => k.key === kind)
  const props: Record<string, Property> = definition?.payloadSchema.properties ?? {}
  const fields: Field[] = []
  for (const key of Object.keys(props)) {
    const prop = props[key]
    if (key === 'catalog_key' && manifest.milestoneCatalog?.length) {
      fields.push({ key: key, label: fieldLabel(key), type: 'catalog' })
    } else {
      fields.push({ key: key, label: fieldLabel(key), type: prop.enum ? 'enum' : (prop.type ?? 'text'),
        options: prop.enum })
    }
  }
  return fields
}

export function setValue(data: Payload, key: string, value?: Object): Payload {
  const result: Payload = {}
  for (const name of Object.keys(data)) {
    if (name === key) continue
    result[name] = data[name]
  }
  if (value !== undefined) result[key] = value
  return result
}

function summary(data: Payload, manifest: Manifest): string {
  if (data['catalog_key']) {
    const hit = manifest.milestoneCatalog?.find((m: Milestone) => m.key === data['catalog_key'])
    return hit?.label || String(data['custom_label'] || data['catalog_key'])
  }
  if (data['custom_label'] || data['topic']) return String(data['custom_label'] || data['topic'])
  if (data['metric'] && typeof data['value'] === 'number') {
    return fieldLabel(String(data['metric'])) + ' ' + data['value'] + (data['unit'] || '')
  }
  return ''
}

export function matchesPerson(name: string, query: string): boolean {
  return name.toLowerCase().includes(query.trim().toLowerCase())
}

export function recordingItem(uri: string, mime: string, seconds: number): MediaRow {
  return { id: uri, url: uri, mime: mime, duration: seconds, width: null, height: null,
    posterUrl: null, posterMediaId: null, derivedUrl: null, posterDerivedUrl: null }
}

// The existing file is kept until a complete replacement is available. A late
// finish after leaving the editor owns only its newly created file.
export function settleRecording<T>(previous: T | undefined, next: T | undefined, active: boolean,
  discard: (take: T) => void): T | undefined {
  if (!next) return previous
  if (!active) {
    discard(next)
    return previous
  }
  if (previous && previous !== next) discard(previous)
  return next
}

export interface ExifInfo { wall?: number; coords?: Coords }

export function firstExif(batch: ExifInfo[]): ExifInfo {
  return { wall: batch.find((item: ExifInfo) => item.wall !== undefined)?.wall,
    coords: batch.find((item: ExifInfo) => !!item.coords)?.coords }
}

export interface ImportItem { kind: string; value: string }
export interface ImportMedia { kind: 'image' | 'video'; uri: string }
export interface ImportSelection {
  content: string
  type: string
  uris: string[]
  media: ImportMedia[]
  trimmed: number
}

const IMAGE_EXTS: string[] = ['.jpg', '.jpeg', '.png', '.webp', '.gif', '.heic', '.heif', '.bmp', '.dng', '.avif']
const VIDEO_EXTS: string[] = ['.mp4', '.mov', '.m4v', '.webm', '.3gp', '.3g2', '.mkv', '.mpeg', '.mpg']
const UNSUPPORTED_VIDEO_EXTS: string[] = ['.avi', '.flv', '.wmv', '.mkv', '.ts', '.3gp', '.3g2', '.mpeg', '.mpg']

function uriExtension(value: string): string {
  const clean = value.split(/[?#]/)[0]
  const slash = clean.lastIndexOf('/')
  const name = slash >= 0 ? clean.slice(slash + 1) : clean
  const dot = name.lastIndexOf('.')
  return dot >= 0 ? name.slice(dot).toLowerCase() : ''
}

export function shareKindFromPath(value: string): string {
  const ext = uriExtension(value)
  if (!ext) return ''
  if (IMAGE_EXTS.includes(ext)) return 'image'
  if (VIDEO_EXTS.includes(ext)) return 'video'
  return ''
}

export function normalizeVideoMime(rawMime?: string, uri?: string): string {
  const mime = (rawMime || '').trim().toLowerCase()
  if (mime === 'video/mp4' || mime === 'video/quicktime' || mime === 'video/webm') return mime
  const ext = uri ? uriExtension(uri) : ''
  if (ext === '.mov') return 'video/quicktime'
  if (ext === '.webm') return 'video/webm'
  if (ext === '.mp4' || ext === '.m4v') return 'video/mp4'
  if (ext && UNSUPPORTED_VIDEO_EXTS.includes(ext)) return ''
  if (!mime || ['video/avc', 'video/hevc', 'video/h264', 'video/h265', 'video/mp4v-es'].includes(mime)) {
    return 'video/mp4'
  }
  return ''
}

export function validShareUri(value: string): boolean {
  const match = /^file:\/\/([a-zA-Z0-9_.-]+)(\/[^\\\x00-\x1f]+)$/.exec(value)
  if (!match) return false
  if (/(?:^|\/)(?:\.|%2e){2}(?:\/|$)|%2f|%5c|%00/i.test(value)) return false
  const authority = match[1].toLowerCase()
  if (authority === 'media' || authority === 'docs') return true
  // External HarmonyOS Share Kit sandbox URIs use reverse-domain bundle authorities under /data/storage/.
  return authority !== 'plus.aimo.moment' && authority.includes('.') && match[2].startsWith('/data/storage/')
}

export function describeImport(selection: ImportSelection): string {
  let images = 0
  let videos = 0
  for (const item of selection.media) {
    if (item.kind === 'video') videos++
    else images++
  }
  if (images && videos) return images + ' 张照片和 ' + videos + ' 个视频'
  if (images) return images + ' 张照片'
  if (videos) return videos + ' 个视频'
  return '分享的文字'
}

export function importSelection(records: ImportItem[]): ImportSelection {
  const text: string[] = []
  const allMedia: ImportMedia[] = []
  for (const item of records) {
    if (item.kind === 'text') {
      if (item.value.trim()) text.push(item.value)
      continue
    }
    if (item.kind !== 'image' && item.kind !== 'video') throw new Error('不支持此分享格式')
    // Only public media/document grants or external HarmonyOS app sandbox grants.
    // A raw file:/// path or this app's own bundle URI must never be accepted.
    if (!validShareUri(item.value)) throw new Error('分享文件不可用，请从系统相册重新选择')
    allMedia.push({ kind: item.kind === 'video' ? 'video' : 'image', uri: item.value })
  }
  const content = text.join('\n')
  if (!content && !allMedia.length) throw new Error('没有可导入的内容')
  if (content.length > 5000) throw new Error('分享文字不能超过 5000 字')
  const media = allMedia.slice(0, 9)
  const trimmed = Math.max(0, allMedia.length - media.length)
  const uris = media.map((item: ImportMedia) => item.uri)
  const type = media.length === 1 && media[0].kind === 'video' ? 'video' : media.length ? 'media' : 'text'
  return { type: type, content: content, uris: uris, media: media, trimmed: trimmed }
}

export interface DraftFile {
  name: string
  kind: string
  mime: string
  size: number
  seconds?: number
  poster?: DraftFile
}

interface Selection {
  kind: string
  payload: Payload
  tags: string[]
  people: Person[]
  peopleTouched: boolean
}
interface SavedChain { id: string; fields: Selection }
interface EditSource {
  id: string
  chainId: string
  kind: string
  happenedAt: string
  happenedTzOffset: number
  isBackfill: boolean
}

export interface Snapshot {
  version: number
  owner: string
  original?: EditSource
  retained: MediaRow[]
  files: DraftFile[]
  missing: number
  choices: Chain[]
  manifest: Manifest
  tags: Tag[]
  content: string
  type: string
  chainId: string
  fields: Selection
  other: SavedChain[]
  templateDropped: boolean
  mediaTouched: boolean
  timeTouched: boolean
  wall: number
  timeOffset: number
  backdated: boolean
  placeTouched: boolean
  placeName: string
  placeSource: string
  coords?: Coords
}

export function draftId(id: string): boolean {
  return typeof id === 'string' && /^[a-zA-Z0-9_-]{1,128}$/.test(id)
}

function safeFile(item: DraftFile, cover: boolean): boolean {
  if (!/^moment-[a-f0-9-]{36}\.(jpg|m4a|mp4|mov|webm)$/i.test(item.name) ||
    !Number.isInteger(item.size) || item.size < 1) return false
  if (item.kind === 'image') return !item.poster && item.mime === 'image/jpeg' && item.size <= 10485760
  if (cover || !item.seconds || item.seconds < 1 || item.seconds > 300) return false
  if (item.kind === 'audio') return !item.poster && item.mime === 'audio/mp4' && item.size <= 26214400
  return item.kind === 'video' && ['video/quicktime', 'video/mp4', 'video/webm'].includes(item.mime) &&
    item.size <= 524288000 && (!item.poster || safeFile(item.poster, true))
}

function validPoint(p: Coords): boolean {
  return Number.isFinite(p.lat) && Number.isFinite(p.lng) && Math.abs(p.lat) <= 90 && Math.abs(p.lng) <= 180
}

function validSelection(item: Selection): boolean {
  return !!item && typeof item.kind === 'string' && !!item.payload && typeof item.payload === 'object' &&
    !Array.isArray(item.payload) && (!item.payload['geo'] || validPoint(item.payload['geo'] as Coords)) &&
    Array.isArray(item.people) && item.people.length <= 20 && item.people.every((p: Person) => draftId(p.id) &&
      typeof p.name === 'string') && Array.isArray(item.tags) && item.tags.length <= 20 && item.tags.every(draftId)
}

function safeMedia(row: MediaRow): MediaRow {
  return { id: row.id, mime: row.mime, url: '', posterUrl: null, posterDerivedUrl: null, posterMediaId: null,
    derivedUrl: null, duration: row.duration ?? null, width: row.width ?? null, height: row.height ?? null }
}

function safeChain(chain: Chain): Chain {
  return { id: chain.id, name: chain.name, myRole: chain.myRole, template: chain.template }
}

// Cross-device payloads are accepted only on an OS continuation launch. Never
// accept filesystem handles, trust cached privileges or replay signed URLs.
export function decodeDraft(raw: string, owner: string, remote: boolean = false): Snapshot {
  if (!raw || raw.length > 2097152 || !draftId(owner)) throw new Error('草稿内容不可用')
  const data = JSON.parse(raw) as Snapshot
  if (data.owner !== owner) throw new Error('请使用原时刻账号接续编辑')
  const edit = data.original
  if (data.version !== 1 || (data.chainId !== '' && !draftId(data.chainId)) ||
    !['text', 'media', 'video', 'voice'].includes(data.type) ||
    !Number.isFinite(data.wall) || Math.abs(data.wall) > 8640000000000000 ||
    !Number.isFinite(data.timeOffset) || Math.abs(data.timeOffset) > 840 ||
    typeof data.content !== 'string' || data.content.length > 5000 || typeof data.placeName !== 'string' ||
    (data.coords && !validPoint(data.coords)) ||
    !validSelection(data.fields) || !Array.isArray(data.other) ||
    data.other.some((item: SavedChain) => !draftId(item.id) || !validSelection(item.fields)) ||
    !Array.isArray(data.tags) || data.tags.some((tag: Tag) => !draftId(tag.id) || typeof tag.name !== 'string') ||
    !Array.isArray(data.choices) || data.choices.some((chain: Chain) => !draftId(chain.id)) ||
    (edit && (!draftId(edit.id) || !draftId(edit.chainId) || !Number.isFinite(Date.parse(edit.happenedAt)) ||
      !Number.isFinite(edit.happenedTzOffset) || Math.abs(edit.happenedTzOffset) > 840)) ||
    !Array.isArray(data.retained) || data.retained.length > 9 || data.retained.some((row: MediaRow) =>
      !draftId(row.id) || typeof row.mime !== 'string') ||
    !Number.isInteger(data.missing) || data.missing < 0 || data.missing > 9 ||
    !Array.isArray(data.files) || (remote && data.files.length > 0) ||
    data.files.length + data.retained.length + data.missing > 9 || data.files.some((item: DraftFile) => !safeFile(item, false))) {
    throw new Error('草稿已损坏，请重新编辑')
  }
  data.retained = data.retained.map(safeMedia)
  data.choices = data.choices.map(safeChain)
  if (remote) {
    checkTransfer(JSON.stringify(data))
    data.choices = []
    data.manifest = {}
    data.other = []
  }
  return data
}

function checkTransfer(raw: string): void {
  const privatePath = /(?:file|content|datashare):\/\/|\/data\/storage\/el\d+\//i
  const signedUrl = /[?&](?:x-(?:amz|oss|goog)-(?:signature|credential|security-token)|signature|ossaccesskeyid|access_token|sig)=/i
  const secret = /"(?:accessToken|refreshToken|authorization|permissions|myRole)"\s*:/i
  if (privatePath.test(raw) || signedUrl.test(raw) || secret.test(raw)) {
    throw new Error('草稿含有本机路径或临时访问链接，请先移除后再接续')
  }
}

export function exportDraft(raw: string, owner: string): string {
  const data = decodeDraft(raw, owner)
  // Build a fresh object, not a copy of the disk record: omit all chain
  // permissions, unselected dictionaries, inactive drafts and file identities.
  const current = new Draft()
  current.restore(data)
  current.chain.people = current.chain.people.map((p: Person): Person => {
    return { id: p.id, name: p.name, userId: p.userId, source: p.source }
  })
  if (data.coords) current.coords = { lat: data.coords.lat, lng: data.coords.lng }
  const tags = data.tags.filter((tag: Tag) => current.chain.tags.includes(tag.id))
    .map((tag: Tag): Tag => { return { id: tag.id, name: tag.name } })
  const output = current.snapshot(owner, [], {}, [], data.missing + data.files.length, tags)
  output.other = []
  const result = JSON.stringify(output)
  checkTransfer(result)
  return result
}

function restoreFields(data: Selection): ChainDraft {
  const result = new ChainDraft()
  result.kind = data.kind
  result.payload = data.payload
  result.people = data.people
  result.peopleTouched = data.peopleTouched
  result.tags = data.tags
  return result
}


export class Draft {
  original?: Original
  chainId: string = ''
  type: string = 'text'
  content: string = ''
  wall: number = asWall(new Date())
  private timeTouched: boolean = false
  private backdated: boolean = false
  private locationVersion: number = 0
  private placeSource: string = ''
  positionBusy: boolean = false
  placeName: string = ''
  coords?: Coords
  placeTouched: boolean = false
  mediaTouched: boolean = false
  templateDropped: boolean = false
  retained: MediaRow[] = []
  chain: ChainDraft = new ChainDraft()
  private saved = new Map<string, ChainDraft>()

  private creationOffset?: number

  snapshot(owner: string, choices: Chain[], manifest: Manifest, files: DraftFile[], missing: number, tags: Tag[] = []): Snapshot {
    const other: SavedChain[] = []
    this.saved.forEach((fields: ChainDraft, id: string) => {
      if (id !== this.chainId) other.push({ id: id, fields: fields })
    })
    const m = this.original
    const original: EditSource | undefined = m ? { id: m.id, chainId: m.chainId, kind: m.kind, happenedAt: m.happenedAt,
      happenedTzOffset: m.happenedTzOffset, isBackfill: m.isBackfill } : undefined
    return { version: 1, owner: owner, original: original, files: files, missing: missing,
      choices: choices.map(safeChain), manifest: manifest, tags: tags, content: this.content, type: this.type,
      retained: this.retained.map(safeMedia), chainId: this.chainId, fields: this.chain, other: other,
      templateDropped: this.templateDropped, mediaTouched: this.mediaTouched, timeTouched: this.timeTouched,
      wall: this.wall, timeOffset: this.offset(), backdated: this.backdated, placeTouched: this.placeTouched,
      placeName: this.placeName, placeSource: this.placeSource, coords: this.coords }
  }

  restore(data: Snapshot): void {
    const m = data.original
    if (m) {
      this.original = { id: m.id, chainId: m.chainId, type: data.type, kind: m.kind, happenedAt: m.happenedAt,
        happenedTzOffset: m.happenedTzOffset, isBackfill: m.isBackfill, media: data.retained,
        place: null, content: '', payload: null, tags: [], persons: [] }
    }
    this.chainId = data.chainId
    this.chain = restoreFields(data.fields)
    for (const entry of data.other) this.saved.set(entry.id, restoreFields(entry.fields))
    this.type = data.type
    this.content = data.content
    this.wall = data.wall
    this.creationOffset = data.timeOffset
    this.timeTouched = data.timeTouched
    this.backdated = data.backdated
    this.placeTouched = data.placeTouched
    this.placeName = data.placeName
    this.coords = data.coords
    this.placeSource = data.placeSource
    this.mediaTouched = data.mediaTouched
    this.retained = data.retained
    this.templateDropped = data.templateDropped
  }

  load(m: Original): void {
    this.original = m
    this.type = m.type
    this.chainId = m.chainId
    this.chain = ChainDraft.from(m)
    this.content = m.content
    this.wall = wallTime(m)
    this.placeName = m.place?.name ?? ''
    this.placeSource = this.placeName.trim() ? 'manual' : ''
    this.coords = undefined
    if (m.place && m.place.lat != null && m.place.lng != null) this.coords = { lat: m.place.lat, lng: m.place.lng }
    this.retained = m.type === 'voice'
      ? m.media.filter((item: MediaRow) => item.mime.startsWith('audio/'))
        .concat(m.media.filter((item: MediaRow) => item.mime.startsWith('image/')))
      : m.media
  }

  // A retained draft may outlive a membership change. Never silently retarget
  // it to the first writable chain when the chosen one becomes unavailable.
  accessIssue(choices: Chain[]): string {
    const origin = this.original?.chainId
    if (origin && !choices.some((c: Chain) => c.id === origin)) return '无法访问原时光链，请检查成员权限'
    if (!choices.some((c: Chain) => c.id === this.chainId)) return '当前时光链已不可用，请重新选择'
    return ''
  }

  // A handoff carries only the active selection. Fetch the source chain's
  // original fields locally if the user later switches back to it.
  rememberOrigin(edit: Original): void {
    if (this.original?.id === edit.id && edit.chainId !== this.chainId && !this.saved.has(edit.chainId)) {
      this.saved.set(edit.chainId, ChainDraft.from(edit))
    }
  }

  switchChain(id: string, choices: Chain[]): void {
    if (this.chainId === id) return
    if (this.chainId) this.saved.set(this.chainId, this.chain)
    this.chainId = id
    const origin = this.original?.chainId ?? ''
    const template = choices.find((c: Chain) => c.id === id)?.template
    const same = template && template === choices.find((c: Chain) => c.id === origin)?.template
    this.templateDropped = !!origin && id !== origin && !same
    this.chain = this.saved.get(id) ?? (same ? this.saved.get(origin)?.compatibleCopy() : undefined) ?? new ChainDraft()
  }

  offset(): number {
    return this.original?.happenedTzOffset ?? this.creationOffset ?? asLocal(this.wall).getTimezoneOffset()
  }

  // Creation classifies the time when selected. Leaving a draft open or waiting
  // for an upload must not turn an ordinary moment into a backfill.
  setWall(wall: number, manual: boolean): void {
    if (!manual && (this.original || this.timeTouched)) return
    this.wall = wall
    this.creationOffset = undefined
    if (manual) this.timeTouched = true
    if (!this.original) this.backdated = Date.now() - asLocal(wall).getTime() > 600000
  }

  backfill(): boolean {
    if (!this.original) return this.backdated
    if (this.original && this.wall === wallTime(this.original)) return this.original.isBackfill
    const delta = Date.now() - this.wall - this.offset() * 60000
    return Math.abs(delta) > 300000
  }

  setPlaceName(name: string): void {
    this.locationVersion++
    this.positionBusy = false
    this.placeName = name
    this.placeSource = name.trim() ? 'manual' : ''
    this.placeTouched = true
  }

  removeCoords(): void {
    this.setPlaceName(this.placeName)
    this.coords = undefined
  }

  // Text and coordinates are independent. A tapped location may change the
  // coordinates of a named place, but only generated names can be overwritten.
  async position(source: string, acquire: () => Promise<Coords>,
    reverse: (coords: Coords) => Promise<string | null>): Promise<boolean> {
    if (source !== 'tap') {
      if (this.placeTouched || this.placeSource === 'manual') return false
      if ((this.coords || this.placeName.trim()) && !(source === 'photo' && this.placeSource === 'auto')) return false
    }
    const version = ++this.locationVersion
    this.positionBusy = true
    try {
      const point = await acquire()
      if (version !== this.locationVersion) return false
      this.coords = point
      if (source === 'tap') this.placeTouched = true
      if (this.placeSource !== 'manual') {
        this.placeSource = source
        this.placeName = ''
        try {
          const name = await reverse(point)
          if (version === this.locationVersion && name) this.placeName = name
        } catch {
          // Coordinates remain useful if reverse geocoding is unavailable.
        }
      }
      return true
    } finally {
      if (version === this.locationVersion) this.positionBusy = false
    }
  }

  async pickPlace(acquire: () => Promise<PickedPlace | undefined>,
    reverse?: (coords: Coords) => Promise<string | null>): Promise<boolean> {
    const version = ++this.locationVersion
    this.positionBusy = true
    try {
      const picked = await acquire()
      if (version !== this.locationVersion || !picked) return false
      this.coords = picked.coords
      this.placeTouched = true
      const label = picked.name.trim().slice(0, 255)
      if (label) {
        this.placeName = label
        this.placeSource = 'manual'
      } else if (this.placeSource !== 'manual') {
        this.placeSource = 'map'
        this.placeName = ''
        if (reverse) {
          try {
            const name = await reverse(picked.coords)
            if (version === this.locationVersion && name) this.placeName = name.trim().slice(0, 255)
          } catch {
            // Coordinates remain useful if reverse geocoding is unavailable.
          }
        }
      }
      return true
    } finally {
      if (version === this.locationVersion) this.positionBusy = false
    }
  }

  place(): Place | null {
    const name = this.placeName.trim()
    if (this.coords) return { name: name || undefined, lat: this.coords.lat, lng: this.coords.lng }
    if (name) return { name: name }
    return null
  }

  body(manifest: Manifest, photoCount: number, hasClip: boolean): Payload {
    const edit = this.original
    const chain = this.chain
    const moved = edit && edit.chainId !== this.chainId
    let content = this.content
    if (!edit && chain.kind !== 'standard' && !content.trim()) content = summary(chain.payload, manifest)
    if (!this.chainId) throw new Error('请选择可编辑的时光链')
    if (content.length > 5000) throw new Error('正文最多 5000 字')
    if (chain.people.length > 20 || chain.tags.length > 20) throw new Error('人物和标签分别最多可选 20 个')
    if (this.type === 'text' && photoCount === 0 && !content.trim() && (!edit || edit.kind === 'standard' || this.templateDropped)) {
      throw new Error('选一项或写一句，再发布')
    }
    if (this.type === 'media' && photoCount === 0) throw new Error('图文时刻至少保留一张照片')
    if (photoCount > (this.type === 'voice' ? 8 : 9)) throw new Error('附图数量超出限制')
    if (!edit && this.type === 'video' && !hasClip) throw new Error('请先选择视频')
    if (!edit && this.type === 'voice' && !hasClip) throw new Error('请先录音')
    if (edit && this.type === 'voice' && !this.retained.some((item: MediaRow) => item.mime.startsWith('audio/'))) {
      throw new Error('录音不能换')
    }
    if (edit && this.mediaTouched && this.retained.some((item: MediaRow) => item.mime.startsWith('video/'))) {
      throw new Error('改图片前请先移除宫格里的视频')
    }
    const body: Payload = { 'content': content, 'kind': chain.kind, 'tagIds': chain.tags,
      'payload': Object.keys(chain.payload).length ? chain.payload : null }
    if (!edit) {
      body['type'] = this.type
      body['happenedTzOffset'] = this.offset()
    }
    if (!edit || this.wall !== wallTime(edit)) {
      body['happenedAt'] = new Date(this.wall + this.offset() * 60000).toISOString()
      body['isBackfill'] = this.backfill()
    }
    if (moved) body['chainId'] = this.chainId
    if (moved || chain.peopleTouched || !edit) body['personIds'] = chain.people.map((p: Person) => p.id)
    if (this.placeTouched || (!edit && this.coords)) body['place'] = this.place()
    return body
  }
}

import type { MediaItem } from '../timeline/TimelineModel'

// Wire shapes are the subset of packages/dto used in the editor. Keep omitted fields
// distinct from null in PATCH so we don't convert AI people or EXIF places to manual.
export interface Chain { id: string; name: string; template: string; myRole: string }
export interface Tag { id: string; name: string }
export interface Person extends Tag { userId?: string | null; source?: string }
export interface Member { userId: string; nickname: string }
export interface Coords { lat: number; lng: number }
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
    return this.original?.happenedTzOffset ?? asLocal(this.wall).getTimezoneOffset()
  }

  // Creation classifies the time when selected. Leaving a draft open or waiting
  // for an upload must not turn an ordinary moment into a backfill.
  setWall(wall: number, manual: boolean): void {
    if (!manual && (this.original || this.timeTouched)) return
    this.wall = wall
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

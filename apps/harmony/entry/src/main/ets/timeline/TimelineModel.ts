import type { Chain as ChainDto } from '../chains/ChainModel'

// Wire types mirror packages/dto/src. The chain list endpoint accepts "items"
// on older servers while the unified feed always responds with "moments".
export interface Author { id: string; nickname: string; avatarUrl: string | null }
export interface Named { id: string; name: string; source?: string }
export interface Reaction { emoji: string; count: number }
export interface MediaItem {
  id: string
  mime: string
  url: string
  derivedUrl: string | null
  posterMediaId: string | null
  posterDerivedUrl: string | null
  posterUrl: string | null
  width: number | null
  height: number | null
  duration: number | null
}
interface LocationName { name?: string; place_name?: string }
interface StructuredFields {
  geo?: LocationName
  mood?: string
  catalog_key?: string
  custom_label?: string
  topic?: string
  metric?: string
  value?: number
  unit?: string
}
export interface Moment {
  id: string
  chainId: string
  author: Author
  type: string
  kind: string
  payload: StructuredFields | null
  happenedAt: string
  happenedTzOffset: number
  isBackfill: boolean
  content: string
  transcript: string | null
  transcriptionStatus: string | null
  persons: Named[]
  place: LocationName | null
  tags: Named[]
  media: MediaItem[]
  myReaction: string | null
  reactions: Reaction[]
  commentCount: number
}
export interface CommentRow { id: string; author: Author; createdAt: string; content: string }
export interface Comments { comments: CommentRow[]; nextCursor: string | null }
export interface MemoryGroup { year: number; moments: Moment[] }
export interface Memories { years: MemoryGroup[] }
export interface Recap { chainId: string; period: string; status: string; content: string; highlights: string[] }
export interface Recaps { recaps: Recap[] }

export interface Trip { name: string; start: string; end: string }
export interface TripSection { trip: Trip; moments: Moment[] }
interface Profile { trips?: Trip[]; birthdate?: string }
interface Source { kind?: string; field?: string }
export interface ViewDef { label: string; type: string; source?: Source; groupBy?: string }
interface Milestone { label: string; key: string; icon?: string }
interface Manifest { views?: ViewDef[]; milestoneCatalog?: Milestone[] }
export interface Chain extends ChainDto {
  payload: Profile | null
  templateManifest?: Manifest
}
export interface TagList { tags: Named[] }
interface SearchTime { kind: string; year?: number; month?: number; day?: number; from?: string; to?: string }
export interface Parsed { personNames: string[]; place: string | null; time: SearchTime | null; text: string }
export interface MomentList { items?: Moment[]; moments?: Moment[]; nextCursor: string | null; parsed?: Parsed }
export interface SearchBody {
  q: string
  tzOffset: number
  limit: number
  chainIds?: string[]
  cursor?: string
  tagId?: string
  personId?: string
  place?: string
}

export const EMOJIS: string[] = ['👍', '❤️', '😂', '😮', '😢', '🎉', '🥰', '👏', '💪', '🙏']

export function filterParam(name: string, value?: string): string {
  return value ? '&' + name + '=' + encodeURIComponent(value) : ''
}

export function retainContent(transient: boolean, loaded: string | undefined, requested: string): boolean {
  return transient && loaded === requested
}

export function previousResults(query: string, loading: boolean): string {
  const chars = Array.from(query)
  const phrase = chars.slice(0, 16).join('') + (chars.length > 16 ? '…' : '')
  const previous = '显示上次「' + phrase + '」的结果'
  return loading ? '搜索中，' + previous : '搜索失败，' + previous + ' · 重试'
}

// Keep only chain references for the anniversary badge, never cached moment bodies.
interface Anniversary { year: number; chainIds: string[] }
export class MemoryIndex {
  private years: Anniversary[] = []

  update(years: MemoryGroup[]): void {
    this.years = years.map((group: MemoryGroup): Anniversary => {
      return { year: group.year, chainIds: group.moments.map((m: Moment) => m.chainId) }
    })
  }

  removeChain(id: string): void {
    for (const group of this.years) {
      group.chainIds = group.chainIds.filter((chainId: string) => chainId !== id)
    }
  }

  label(date: string, allowed?: Set<string>): string {
    let count = 0
    let nearest = 0
    for (const group of this.years) {
      for (const id of group.chainIds) {
        if (allowed && !allowed.has(id)) continue
        if (!count) nearest = group.year
        count++
      }
    }
    return count ? (Number(date.slice(0, 4)) - nearest) + ' 年前的今天有 ' + count + ' 条时刻' : ''
  }
}

export function compactPane(width: number, height: number): boolean {
  return width < 352 || height < 420
}

export function headerCompose(mode: string, width: number, height: number): boolean {
  return mode === 'feed' || (mode === 'chain' && height < 420 && width >= 320)
}

export function mediaColumns(count: number, width: number): number {
  if (count <= 2) return count
  if (width >= 560 && count % 4 === 0) return 4
  return count === 4 ? 2 : 3
}

export function chunkMedia(items: MediaItem[], columns: number): MediaItem[][] {
  const cols = Math.max(1, Math.floor(columns) || 1)
  const rows: MediaItem[][] = []
  for (let i = 0; i < items.length; i += cols) {
    rows.push(items.slice(i, i + cols))
  }
  return rows
}

export function writableChain(chain: Chain): boolean {
  return chain.myRole === 'owner' || chain.myRole === 'editor'
}

// LazyForEach keys and outstanding reads are tracked per moment. A page append
// cannot supersede an independent reaction refresh or replace an existing row.
export class TimelineRows {
  items: Moment[] = []
  private indexes: Map<string, number> = new Map()
  private keys: Map<string, number> = new Map()
  private pending: Map<string, number> = new Map()
  private sequence: number = 0
  private withdrawn: Set<string> = new Set()
  private removedChains: Set<string> = new Set()

  // Don't let an older page reintroduce a deleted or inaccessible moment.
  // The next request starts with up-to-date server permissions.
  startPage(): void {
    this.withdrawn.clear()
    this.removedChains.clear()
  }

  withdraw(id: string): void {
    this.withdrawn.add(id)
  }

  key(id: string): string {
    return id + ':' + this.keys.get(id)
  }

  replace(rows: Moment[]): void {
    this.pending.clear()
    this.indexes.clear()
    this.keys.clear()
    this.items = []
    this.append(rows)
  }

  append(rows: Moment[]): void {
    for (const row of rows) {
      if (this.withdrawn.has(row.id) || this.removedChains.has(row.chainId) || this.indexes.has(row.id)) continue
      this.indexes.set(row.id, this.items.length)
      this.keys.set(row.id, ++this.sequence)
      this.items.push(row)
    }
  }

  restrictTo(chains: Chain[]): boolean {
    const allowed = new Set(chains.map((c: Chain) => c.id))
    return this.retain((row: Moment) => allowed.has(row.chainId))
  }

  removeChain(id: string): boolean {
    this.removedChains.add(id)
    return this.retain((row: Moment) => row.chainId !== id)
  }

  private retain(keep: (row: Moment) => boolean): boolean {
    const previous = this.items.length
    let index = 0
    for (const row of this.items) {
      if (!keep(row)) {
        this.indexes.delete(row.id)
        this.keys.delete(row.id)
        this.pending.delete(row.id)
      } else {
        this.items[index] = row
        this.indexes.set(row.id, index++)
      }
    }
    this.items.length = index
    return previous !== index
  }

  begin(id: string): number {
    if (!this.indexes.has(id)) return -1
    const ticket = ++this.sequence
    this.pending.set(id, ticket)
    return ticket
  }

  complete(id: string, ticket: number, row?: Moment): number {
    const index = this.indexes.get(id)
    if (index === undefined || this.pending.get(id) !== ticket) return -1
    this.pending.delete(id)
    if (row) {
      if (row.id !== id) return -1
      this.items[index] = row
      this.keys.set(id, ++this.sequence)
    } else {
      this.withdraw(id)
      this.items.splice(index, 1)
      this.indexes.delete(id)
      this.keys.delete(id)
      for (let i = index; i < this.items.length; i++) this.indexes.set(this.items[i].id, i)
    }
    return index
  }
}

export class Filter {
  chainId: string = ''
  tagId: string = ''
  personId: string = ''
  place: string = ''
  published: boolean = false
  cursor: string = ''

  clear(keepChain: boolean): void {
    if (!keepChain) this.chainId = ''
    this.tagId = ''
    this.personId = ''
    this.place = ''
    this.cursor = ''
  }

  listPath(single: boolean): string {
    const path = single ? '/api/chains/' + this.chainId + '/moments?limit=20' :
      '/api/feed?limit=20&order=' + (this.published ? 'created_at' : 'happened_at') +
        filterParam('chain_ids', this.chainId) + filterParam('tag_id', this.tagId)
    return path + filterParam('place', this.place) + filterParam('person_id', this.personId) +
      filterParam('cursor', this.cursor)
  }

  searchBody(q: string): SearchBody {
    const body: SearchBody = { q: q.trim().slice(0, 500), limit: 20, tzOffset: new Date().getTimezoneOffset() }
    if (this.chainId) body.chainIds = [this.chainId]
    if (this.personId) body.personId = this.personId
    if (this.place) body.place = this.place
    if (this.tagId) body.tagId = this.tagId
    if (this.cursor) body.cursor = this.cursor
    return body
  }
}

export function describeSearch(parsed?: Parsed): string {
  if (!parsed) return ''
  const bits: string[] = []
  if (parsed.personNames.length) bits.push(parsed.personNames.join('、'))
  if (parsed.place) bits.push(parsed.place)
  const t = parsed.time
  if (t && t.kind === 'range') bits.push((t.from ?? '').slice(0, 10) + ' – ' + (t.to ?? '').slice(0, 10))
  if (t && t.kind === 'wall_date') bits.push(t.year + '年' + t.month + '月' + t.day + '日')
  if (parsed.text) bits.push(parsed.text)
  return bits.join(' · ')
}

export function localTime(iso: string, offset?: number): string {
  const time = new Date(iso)
  if (!Number.isFinite(time.getTime())) return ''
  return new Date(time.getTime() - (offset ?? time.getTimezoneOffset()) * 60000)
    .toISOString().slice(0, 16).replace('T', ' ')
}

export function wallTime(m: Moment): string {
  return localTime(m.happenedAt, m.happenedTzOffset)
}

export function babyAge(birthday: string, date: string): string {
  if (!birthday || !date || date < birthday) return ''
  const start = birthday.split('-').map((n: string) => Number(n))
  const end = date.slice(0, 10).split('-').map((n: string) => Number(n))
  const months = (end[0] - start[0]) * 12 + end[1] - start[1] - (end[2] < start[2] ? 1 : 0)
  if (!(months >= 0)) return ''
  if (months < 12) return months + ' 个月'
  return Math.floor(months / 12) + ' 岁' + (months % 12 ? ' ' + (months % 12) + ' 个月' : '')
}

export function timeLabel(m: Moment, shortDate: string, chain?: Chain): string {
  const age = babyAge(chain?.payload?.birthdate ?? '', wallTime(m))
  return shortDate + (m.isBackfill ? ' · 补发' : '') + (age ? ' · ' + age : '')
}

export function groupTrips(trips: Trip[], moments: Moment[]): TripSection[] {
  const sections: TripSection[] = []
  trips.slice().sort((a: Trip, b: Trip) => b.start.localeCompare(a.start)).forEach((t: Trip) => {
    sections.push({ trip: t, moments: [] })
  })
  const outside: TripSection = { trip: { name: '行程之外', start: '', end: '' }, moments: [] }
  moments.forEach((m: Moment) => {
    const day = wallTime(m).slice(0, 10)
    const section = sections.find((s: TripSection) => s.trip.start <= day && day <= s.trip.end)
    const destination = section ?? outside
    destination.moments.push(m)
  })
  if (outside.moments.length > 0) sections.push(outside)
  return sections
}

export function metricTitle(name: string): string {
  return name === 'height' ? '身高' : name === 'weight' ? '体重' : name
}

function milestone(m: Moment, chain?: Chain): Milestone | undefined {
  const key = m.payload?.catalog_key
  return key ? chain?.templateManifest?.milestoneCatalog?.find((e: Milestone) => e.key === key) : undefined
}

export function summary(m: Moment, chain?: Chain): string {
  const p = m.payload
  if (!p || m.kind === 'standard') return ''
  const entry = milestone(m, chain)
  let label = entry?.label ?? p.custom_label ?? p.topic ?? ''
  if (p.metric && typeof p.value === 'number') label = metricTitle(p.metric) + ' ' + p.value + (p.unit ?? '')
  return label === m.content.trim() ? '' : label
}

export function summaryIcon(m: Moment, chain?: Chain): string {
  return summary(m, chain) ? (milestone(m, chain)?.icon ?? '') : ''
}

// A list request may already contain the comment returned by a concurrent POST.
export function commentRows(current: CommentRow[], incoming: CommentRow[], append: boolean): CommentRow[] {
  if (!append) return incoming
  const byId = new Map<string, CommentRow>()
  current.forEach((row: CommentRow) => byId.set(row.id, row))
  incoming.forEach((row: CommentRow) => byId.set(row.id, row))
  return Array.from(byId.values())
}

export function canEditMoment(m: Moment | undefined, userId: string): boolean {
  return !!userId && m?.author.id === userId
}

export function reactionTotal(m: Moment): number {
  return m.reactions.reduce((sum: number, r: Reaction) => sum + r.count, 0)
}

export function reactionLabel(m: Moment, emoji: string): string {
  const r = m.reactions.find((r: Reaction) => r.emoji === emoji)
  return r ? emoji + ' ' + r.count : emoji
}

export function reactions(m: Moment): string {
  return m.reactions.map((r: Reaction) => r.emoji + ' ' + r.count).join('   ')
}

// Older attachments may have just one dimension. Use a complete pair from the same source.
export function photoRatio(item: MediaItem, width: number = 0, height: number = 0): number {
  if (item.width && item.height && item.width > 0 && item.height > 0) return item.width / item.height
  return width > 0 && height > 0 ? width / height : 1
}

export function gallery(m: Moment): MediaItem[] {
  return m.media.filter((item: MediaItem) => item.mime.startsWith('image/'))
}

export function visuals(m: Moment): MediaItem[] {
  return m.media.filter((item: MediaItem) => !item.mime.startsWith('audio/'))
}

export function preview(item: MediaItem): string {
  return item.mime.startsWith('video/') ? item.posterDerivedUrl || item.posterUrl || '' : item.derivedUrl || item.url
}

type MediaLookup = (path: string) => Promise<string>

function remote(value?: string | null): string {
  return value && /^https?:\/\/[^\s]+$/i.test(value) ? value : ''
}

async function signed(id: string, derived: boolean, lookup: MediaLookup): Promise<string> {
  // Only request a known API route. Never resolve an arbitrary URL supplied by a record.
  if (!/^[a-zA-Z0-9_-]{1,128}$/.test(id)) return ''
  try {
    const location = await lookup('/api/media/' + id + (derived ? '?variant=derived' : ''))
    return /^https:\/\/[^\s]+$/i.test(location) ? location : ''
  } catch {
    return ''
  }
}

// Process the response before it enters UI state. Current replies are already
// signed. For older rows only resolve the variant actually needed in this view.
export async function resolveMedia(items: MediaItem[], detail: boolean, lookup: MediaLookup): Promise<void> {
  for (const item of items) {
    const image = item.mime.startsWith('image/')
    const video = item.mime.startsWith('video/')
    const hadPreview = !!item.derivedUrl
    item.url = remote(item.url)
    item.derivedUrl = remote(item.derivedUrl) || null
    if (image && !detail && !item.derivedUrl && hadPreview) {
      item.derivedUrl = await signed(item.id, true, lookup) || null
    }
    if (!item.url && (detail || item.mime.startsWith('audio/') || (image && !item.derivedUrl))) {
      item.url = await signed(item.id, false, lookup)
    }
    if (video) {
      const hadPosterPreview = !!item.posterDerivedUrl
      item.posterDerivedUrl = remote(item.posterDerivedUrl) || null
      item.posterUrl = remote(item.posterUrl) || null
      if (!item.posterMediaId || item.posterDerivedUrl) continue
      if (hadPosterPreview) item.posterDerivedUrl = await signed(item.posterMediaId, true, lookup) || null
      if (!item.posterDerivedUrl && !item.posterUrl) item.posterUrl = await signed(item.posterMediaId, false, lookup) || null
    }
  }
}

export function searchSummary(previous: string, more: boolean, parsed?: Parsed): string {
  if (more) return previous
  if (!parsed) return ''
  const description = describeSearch(parsed)
  return description ? '找到：' + description : '搜索结果'
}

export function templatePlace(item: Moment): string {
  const label = item.payload?.geo?.place_name?.trim() ?? ''
  return label === item.place?.name?.trim() ? '' : label
}

export function memoryDate(date: string, today: string): string {
  return /^\d{4}-\d{2}-\d{2}$/.test(date) ? date : today
}

export function matchesRecap(data: Recap, chainId: string, period: string): boolean {
  return data.chainId === chainId && data.period === period
}

export function recapLabel(recap?: Recap): string {
  if (!recap || (recap.status !== 'ready' && recap.status !== 'degraded')) return ''
  return Number(recap.period.slice(5)) + ' 月回顾' + (recap.status === 'degraded' ? '（简版）' : '')
}

export function audioLength(playerMs: number, declaredSeconds: number | null): number {
  return playerMs > 0 ? playerMs : Math.max(0, (declaredSeconds ?? 0) * 1000)
}

export function audioPosition(ms: number, lengthMs: number): number {
  return Math.max(0, Math.min(Math.round(ms), lengthMs - 1))
}

export interface MediaWallItem {
  momentId: string
  media: MediaItem
  happenedAt: string
}

export interface MediaWallMonth {
  key: string
  label: string
  items: MediaWallItem[]
}

export function groupMediaWall(moments: Moment[]): MediaWallMonth[] {
  const byMonth = new Map<string, MediaWallMonth>()
  for (const moment of moments) {
    const mediaList = visuals(moment)
    if (!mediaList.length) continue
    const local = wallTime(moment)
    const key = local.length >= 7 ? local.slice(0, 7) : 'unknown'
    const label = key === 'unknown' ? '未知日期' : Number(key.slice(0, 4)) + '年' + Number(key.slice(5, 7)) + '月'
    let group = byMonth.get(key)
    if (!group) {
      group = { key: key, label: label, items: [] }
      byMonth.set(key, group)
    }
    for (const item of mediaList) {
      group.items.push({ momentId: moment.id, media: item, happenedAt: local })
    }
  }
  return Array.from(byMonth.values()).sort((a: MediaWallMonth, b: MediaWallMonth) => b.key.localeCompare(a.key))
}

export interface MediaWallRow {
  key: string
  kind: 'header' | 'row'
  label: string
  count: number
  items: MediaWallItem[]
}

export function buildMediaWallRows(moments: Moment[], columns: number): MediaWallRow[] {
  const cols = Math.max(1, Math.floor(columns) || 3)
  const months = groupMediaWall(moments)
  const rows: MediaWallRow[] = []
  for (const month of months) {
    rows.push({
      key: 'h:' + month.key + ':' + month.items.length,
      kind: 'header',
      label: month.label,
      count: month.items.length,
      items: []
    })
    for (let i = 0; i < month.items.length; i += cols) {
      const slice = month.items.slice(i, i + cols)
      const ids = slice.map((entry: MediaWallItem) => entry.media.id).join(',')
      rows.push({
        key: 'r:' + month.key + ':' + cols + ':' + ids,
        kind: 'row',
        label: '',
        count: cols,
        items: slice
      })
    }
  }
  return rows
}

export function momentReuseId(post: Moment, userId: string): string {
  const editable = canEditMoment(post, userId) ? 'e' : 'r'
  let audio = 0
  let visual = 0
  for (const item of post.media) {
    if (item.mime.startsWith('audio/')) audio++
    else visual++
  }
  const mediaShape = visual === 0 ? '0' : visual === 1 ? '1' : 'n'
  const audioShape = audio > 0 ? 'a' : 'n'
  return editable + '-' + mediaShape + '-' + audioShape
}

export interface GeoBounds {
  swLat: number
  swLng: number
  neLat: number
  neLng: number
}

export interface GeoPoint {
  lat: number
  lng: number
}

export function mapBoundsOf(points: GeoPoint[]): GeoBounds | undefined {
  if (points.length < 2) return undefined
  let swLat = points[0].lat
  let neLat = points[0].lat
  let swLng = points[0].lng
  let neLng = points[0].lng
  for (const p of points) {
    if (p.lat < swLat) swLat = p.lat
    if (p.lat > neLat) neLat = p.lat
    if (p.lng < swLng) swLng = p.lng
    if (p.lng > neLng) neLng = p.lng
  }
  if (neLat - swLat < 0.0005 && neLng - swLng < 0.0005) return undefined
  return { swLat: swLat, swLng: swLng, neLat: neLat, neLng: neLng }
}

export function sanitizeCachedMoments(items: Moment[], limit: number = 40): Moment[] {
  return items.slice(0, Math.max(1, limit))
}

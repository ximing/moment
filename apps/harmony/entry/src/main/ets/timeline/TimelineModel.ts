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
  let label = entry?.label ?? p.custom_label ?? p.topic ?? p.catalog_key ?? ''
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

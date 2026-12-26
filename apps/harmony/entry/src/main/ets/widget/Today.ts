export interface RecordAuthor {
  nickname?: string
}

export interface RecordPlace {
  name?: string
  place_name?: string
}

export interface RecordMedia {
  mime: string
  url: string
  derivedUrl?: string | null
  posterDerivedUrl?: string | null
  posterUrl?: string | null
}

export interface RecordPreview {
  id: string
  type: string
  content: string
  transcript?: string | null
  happenedAt?: string
  happenedTzOffset?: number
  author?: RecordAuthor | null
  place?: RecordPlace | null
  media?: RecordMedia[]
}

export interface CardMediaInfo {
  kind: string
  count: number
  url: string
}

export interface TodayData {
  day: string
  memories: string
  latest: string
  meta: string
  target: string
  imageKey: string
  mediaKind: string
  mediaCount: number
}

export function today(now: Date = new Date()): string {
  return now.getFullYear() + '-' + String(now.getMonth() + 1).padStart(2, '0') + '-' + String(now.getDate()).padStart(2, '0')
}

function safeId(id: string): boolean {
  return /^[a-zA-Z0-9_-]{1,128}$/.test(id)
}

function safeKey(key: string): boolean {
  return /^[a-zA-Z0-9_-]{1,64}$/.test(key)
}

function safeUrl(value?: string | null): string {
  return typeof value === 'string' && /^https?:\/\/[^\s]+$/i.test(value) ? value : ''
}

function cleanText(text: string, limit: number): string {
  return Array.from(text.replace(/\s+/g, ' ').trim()).slice(0, limit).join('')
}

function kindLabel(post?: RecordPreview): string {
  if (!post) return '文字'
  if (post.type === 'video') return '视频'
  if (post.type === 'voice') return '语音'
  if (post.type === 'image' || post.type === 'photo') return '照片'
  const media = cardMediaInfo(post)
  if (media.kind === 'video') return '视频'
  if (media.kind === 'image') return '照片'
  if (media.kind === 'voice') return '语音'
  return '文字'
}

export function cardMediaInfo(post?: RecordPreview): CardMediaInfo {
  if (!post) return { kind: '', count: 0, url: '' }
  const items = Array.isArray(post.media) ? post.media : []
  let count = 0
  let kind = ''
  let url = ''
  for (let i = 0; i < items.length; i++) {
    const item = items[i]
    if (!item || typeof item.mime !== 'string') continue
    if (item.mime.startsWith('image/')) {
      count++
      if (!kind) {
        kind = 'image'
        url = safeUrl(item.derivedUrl) || safeUrl(item.url)
      }
    } else if (item.mime.startsWith('video/')) {
      count++
      if (!kind) {
        kind = 'video'
        url = safeUrl(item.posterDerivedUrl) || safeUrl(item.posterUrl)
      }
    }
  }
  if (!kind && (post.type === 'voice' || items.some((m: RecordMedia) => typeof m?.mime === 'string' && m.mime.startsWith('audio/')))) {
    kind = 'voice'
  }
  return { kind: kind, count: count, url: url }
}

export function cardMediaUrl(post?: RecordPreview): string {
  return cardMediaInfo(post).url
}

function formatDateTag(day: string, happenedAt?: string, tzOffset?: number): string {
  if (!happenedAt) return ''
  const ms = Date.parse(happenedAt)
  if (!Number.isFinite(ms)) return ''
  let datePart = ''
  let clock = ''
  if (typeof tzOffset === 'number' && Number.isFinite(tzOffset)) {
    const shifted = new Date(ms - tzOffset * 60000)
    datePart = shifted.toISOString().slice(0, 10)
    clock = shifted.toISOString().slice(11, 16)
  } else {
    const local = new Date(ms)
    datePart = today(local)
    clock = String(local.getHours()).padStart(2, '0') + ':' + String(local.getMinutes()).padStart(2, '0')
  }
  if (datePart === day) return clock ? '今天 ' + clock : '今天'
  return datePart.slice(5).replace('-', '/')
}

function buildMeta(day: string, post: RecordPreview): string {
  const parts: string[] = []
  const dateTag = formatDateTag(day, post.happenedAt, post.happenedTzOffset)
  if (dateTag) parts.push(dateTag)
  const place = cleanText(post.place?.name || post.place?.place_name || '', 12)
  const author = cleanText(post.author?.nickname || '', 10)
  if (place) parts.push(place)
  else if (author) parts.push(author)
  return parts.join(' · ')
}

export function widgetLink(action: string, id: string): string {
  if (action === 'memories') return 'moment://memories/today'
  if (action === 'latest') return safeId(id) ? 'moment://moments/' + id : 'moment://feed'
  if (action === 'compose') return 'moment://compose'
  return ''
}

export function widgetLinkFromWant(parameters?: Record<string, Object>): string {
  if (!parameters) return ''
  const nested = parameters['params']
  let parsed: Record<string, Object> | undefined = undefined
  if (typeof nested === 'string') {
    try {
      const value = JSON.parse(nested) as Record<string, Object>
      if (value && typeof value === 'object') parsed = value
    } catch {}
  } else if (nested && typeof nested === 'object') {
    parsed = nested as Record<string, Object>
  }
  const source: Record<string, Object> = parsed && typeof parsed['momentCard'] === 'string' ? parsed : parameters
  const card = source['momentCard']
  if (typeof card !== 'string') return ''
  const record = source['recordId']
  return widgetLink(card, typeof record === 'string' ? record : '')
}

export function cardSnapshot(
  day: string,
  posts: RecordPreview[],
  counts: number[],
  preview: boolean = true,
  imageKey: string = ''
): TodayData {
  const count = counts.reduce((sum: number, n: number) => sum + n, 0)
  const memories = count ? '那年今日 · ' + count + ' 条' : '那年今日'
  const first = posts[0]
  const label = kindLabel(first)
  if (!preview) {
    return {
      day: day,
      memories: memories,
      latest: first ? '最近发布了' + label + '时刻' : '记录今天的小事',
      meta: '',
      target: '',
      imageKey: '',
      mediaKind: '',
      mediaCount: 0
    }
  }
  const media = cardMediaInfo(first)
  const rawText = first ? (first.content || (media.kind === 'voice' && first.transcript ? first.transcript : '')) : ''
  const brief = cleanText(rawText, 72)
  const safeImage = imageKey && safeKey(imageKey) && (media.kind === 'image' || media.kind === 'video') ? imageKey : ''
  return {
    day: day,
    memories: memories,
    latest: brief || (safeImage ? '' : (first ? '最近发布了' + label + '时刻' : '记录今天的小事')),
    meta: first ? buildMeta(day, first) : '',
    target: first && safeId(first.id) ? first.id : '',
    imageKey: safeImage,
    mediaKind: media.kind,
    mediaCount: media.count
  }
}

export function emptyCard(day: string = today()): TodayData {
  return {
    day: day,
    memories: '那年今日',
    latest: '打开时刻流',
    meta: '',
    target: '',
    imageKey: '',
    mediaKind: '',
    mediaCount: 0
  }
}

export function readCard(raw: string, day: string = today()): TodayData {
  try {
    const data = JSON.parse(raw) as TodayData
    if (
      data &&
      data.day === day &&
      typeof data.latest === 'string' &&
      typeof data.memories === 'string' &&
      typeof data.target === 'string' &&
      (!data.target || safeId(data.target))
    ) {
      const meta = typeof data.meta === 'string' ? cleanText(data.meta, 32) : ''
      const imageKey = typeof data.imageKey === 'string' && safeKey(data.imageKey) ? data.imageKey : ''
      const mediaKind = data.mediaKind === 'image' || data.mediaKind === 'video' || data.mediaKind === 'voice'
        ? data.mediaKind : ''
      const mediaCount = typeof data.mediaCount === 'number' && Number.isInteger(data.mediaCount) && data.mediaCount >= 0
        ? Math.min(data.mediaCount, 99) : 0
      return {
        day: data.day,
        memories: data.memories,
        latest: data.latest,
        meta: meta,
        target: data.target,
        imageKey: imageKey,
        mediaKind: mediaKind,
        mediaCount: mediaCount
      }
    }
  } catch {}
  return emptyCard(day)
}

export interface RecordPreview { id: string; type: string; content: string }
export interface TodayData { day: string; memories: string; latest: string; target: string }
export function today(now: Date = new Date()): string {
  return now.getFullYear() + '-' + String(now.getMonth()+1).padStart(2,'0') + '-' + String(now.getDate()).padStart(2,'0')
}

function safeId(id: string): boolean { return /^[a-zA-Z0-9_-]{1,128}$/.test(id) }

export function widgetLink(action: string, id: string): string {
  if (action === 'memories') return 'moment://memories/today'
  if (action === 'latest') return safeId(id) ? 'moment://moments/' + id : 'moment://feed'
  if (action === 'compose') return 'moment://compose'
  return ''
}

export function cardSnapshot(day: string, posts: RecordPreview[], counts: number[], preview: boolean): TodayData {
  const count = counts.reduce((sum: number,n: number) => sum + n,0)
  const first = posts[0]
  const kind = first?.type === 'video' ? '视频' : first?.type === 'voice' ? '语音' :
    first?.type === 'image' || first?.type === 'photo' ? '照片' : '文字'
  const brief = preview && first ? Array.from(first.content.replace(/\s+/g,' ').trim()).slice(0,48).join('') : ''
  return {
    day: day, memories: count ? '那年今日 · ' + count + ' 条' : '那年今日',
    latest: brief || (first ? '最近发布了' + kind + '时刻' : '记录今天的小事'),
    target: preview && first && safeId(first.id) ? first.id : ''
  }
}

export function readCard(raw: string, day: string = today()): TodayData {
  try {
    const data = JSON.parse(raw) as TodayData
    if (data.day === day && typeof data.latest === 'string' && typeof data.memories === 'string' &&
      typeof data.target === 'string' && (!data.target || safeId(data.target))) return data
  } catch {}
  return {day: day, latest: '打开时刻流', memories: '那年今日', target: ''}
}

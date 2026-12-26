function pad(value: number): string { return String(value).padStart(2, '0') }

// A moment keeps the wall date of its original time zone, even on another device.
export function shortTime(iso: string, offset: number, now: number = Date.now()): string {
  const date = new Date(Date.parse(iso) - offset * 60000)
  if (!Number.isFinite(date.getTime())) return ''
  const today = new Date(now - offset * 60000)
  const day = date.toISOString().slice(0,10)
  const clock = date.toISOString().slice(11,16)
  if (day === today.toISOString().slice(0,10)) return '今天 ' + clock
  if (day === new Date(today.getTime()-86400000).toISOString().slice(0,10)) return '昨天 ' + clock
  const label = (date.getUTCMonth()+1) + '月' + date.getUTCDate() + '日'
  return today.getUTCFullYear() === date.getUTCFullYear() ? label + ' ' + clock : date.getUTCFullYear() + '年' + label
}

export function relativeTime(iso: string, now: number = Date.now()): string {
  const date = new Date(iso)
  const minutes = Math.floor((now - date.getTime()) / 60000)
  if (!Number.isFinite(minutes)) return ''
  if (minutes < 1) return '刚刚'
  if (minutes < 60) return minutes + ' 分钟前'
  if (minutes < 1440) return Math.floor(minutes/60) + ' 小时前'
  if (minutes < 10080) return Math.floor(minutes/1440) + ' 天前'
  return date.getFullYear() + '-' + pad(date.getMonth()+1) + '-' + pad(date.getDate())
}

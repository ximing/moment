let seq = 0

export class Page {
  page: string
  id: string
  extra: string
  key: number = ++seq
  constructor(page: string, id: string = '', extra: string = '') {
    this.page = page
    this.id = id
    this.extra = extra
  }
}

export const tabs: string[] = ['feed', 'chains', 'notifications', 'me']

// Keep only visited tab roots mounted. Detail and edit pages belong to the active stack.
export class TabPages {
  private roots: Page[] = []

  root(tab: string): Page {
    const found = this.roots.find((p: Page) => p.page === tab)
    if (found) return found
    const page = new Page(tab)
    this.roots.push(page)
    return page
  }

  mounted(stack: Page[]): Page[] {
    return this.roots.concat(stack.slice(1))
  }

  reset(): void { this.roots = [] }
}

export function pushPage(stack: Page[], next: Page): Page[] {
  // A link back to the source of a draft must open above the editor.
  // Reusing an older entry would unmount the editor and delete its local files.
  const editor = stack.findIndex((p: Page) => p.page === 'compose')
  const existing = stack.findIndex((p: Page, i: number) =>
    i > editor && p.page === next.page && p.id === next.id && p.extra === next.extra)
  if (existing >= 0) return stack.slice(0, existing + 1)
  const last = stack[stack.length - 1]
  const sibling = last && next.page === last.page && ['chain', 'moment', 'recap'].includes(next.page)
  return (sibling ? stack.slice(0,-1) : stack).concat(next)
}

export class Crease {
  x: number
  size: number
  width: number
  horizontal: boolean
  constructor(x: number = 0, size: number = 0, width: number = 0, horizontal: boolean = false) {
    this.horizontal = horizontal
    this.x = x
    this.size = size
    this.width = width
  }
}

// All values in vp, relative to the current application window, not the display.
export class Layout {
  rail: number = 0
  left: number
  right: number = 0
  gap: number = 0
  upper: number = 0
  lower: number = 0

  constructor(width: number, details: boolean, crease: Crease = new Crease(), height: number = 0) {
    const w = Math.floor(width) || 360
    this.rail = w >= 1200 ? 180 : w >= 840 ? 80 : 0
    this.left = w - this.rail
    // Only the tabletop posture supplies a horizontal crease.
    // Reserve 64 vp below the panes for the tab bar.
    if (crease.horizontal && Math.abs(crease.width - w) <= 1) {
      const upper = Math.floor(crease.x) - 6
      const bottom = Math.ceil(crease.x + crease.size) + 6
      const lower = Math.floor(height) - 64 - bottom
      if (upper >= 264 && lower >= 264) {
        this.rail = 0
        this.left = w
        this.right = w
        this.upper = upper
        this.lower = lower
        this.gap = bottom - upper
        return
      }
    }
    if (w < 640) return
    const start = Math.floor(crease.x) - 4
    const end = Math.ceil(crease.x + crease.size) + 4
    if (!crease.horizontal && Math.abs(crease.width - w) <= 1 && start >= 320 && w - end >= 320 && end > start) {
      if (start - this.rail < 320) this.rail = 0
      this.left = start - this.rail
      this.gap = end - start
      this.right = w - end
      return
    }
    this.gap = this.left === 640 ? 0 : 1
    const content = this.left - this.gap
    this.right = details ? Math.min(content - 320, Math.max(Math.round(content * 0.55), content - 540)) :
      Math.max(320, Math.min(420, Math.round(content * 0.37)))
    this.left = content - this.right
  }

  contentWidth(page: string): number {
    if (['profile','password','theme','invite','me','newChain','drafts'].includes(page)) return 560
    if (page === 'compose' || page === 'settings') return 780
    return 860
  }

  widthFor(stack: Page[], page: Page): number {
    if (stack[stack.length - 1].key === page.key) return stack.length > 1 && this.right ? this.right : this.left
    if (this.right && stack.length > 1 && stack[stack.length - 2].key === page.key) return this.left
    return 0
  }
}

export function deepLink(url: string): Page | null {
  if (url === 'moment://feed') return new Page('feed')
  if (url === 'moment://compose') return new Page('compose')
  const composeMode = /^moment:\/\/compose\?type=(text|media|video|voice)$/.exec(url)
  if (composeMode) return new Page('compose', '', composeMode[1])
  if (url === 'moment://assistant') return new Page('assistant')
  if (url === 'moment://drafts') return new Page('drafts')
  const draftRoute = /^moment:\/\/drafts\/([a-zA-Z0-9_-]{1,128})$/.exec(url)
  if (draftRoute) return new Page('drafts', draftRoute[1])
  if (url === 'moment://memories/today') return new Page('memories')
  const sub = /^moment:\/\/\/?chains\/([a-zA-Z0-9_-]{1,256})\/(settings|recaps\/(\d{4}-(?:0[1-9]|1[0-2])))\/?(?:[?#].*)?$/.exec(url)
  if (sub) return sub[2] === 'settings' ? new Page('settings',sub[1]) : new Page('recap',sub[1],sub[3])
  const match = /^(?:moment:\/\/\/?|https:\/\/moment\.aimo\.plus\/)(invites|moments|chains)\/([a-zA-Z0-9_-]{1,256})\/?(?:[?#].*)?$/.exec(url)
  if (!match) return null
  return new Page(match[1] === 'invites' ? 'invite' : match[1] === 'moments' ? 'moment' : 'chain',match[2])
}

interface Target {
  momentId?: string
  chainId?: string
  inviteToken?: string
}

interface Payload extends Target {
  title?: string
  body?: string
  content?: string
  momentContent?: string
  chainName?: string
  data?: Target
}

export interface Notice {
  id: string
  type: string
  payload: Payload
  readAt: string | null
  createdAt: string
}

export interface Notices {
  notifications: Notice[]
  nextCursor: string | null
}

const noticeLabels: Record<string,string> = {
  'moment.created': '新时刻', 'comment.created': '新评论', 'reaction.created': '新表情', 'invite.created': '新邀请'
}

export function noticeTitle(n: Notice): string {
  const p = n.payload
  for (const value of [p.title,p.momentContent,p.content,p.chainName]) {
    if (typeof value === 'string' && value.trim()) return value
  }
  return noticeLabels[n.type] || '时刻'
}

function targetId(value?: string): string {
  return typeof value === 'string' && /^[a-zA-Z0-9_-]{1,256}$/.test(value) ? value : ''
}

export function noticeTarget(n: Notice): Page | null {
  const p = n.payload
  const token = targetId(p.inviteToken) || targetId(p.data?.inviteToken)
  const moment = targetId(p.momentId) || targetId(p.data?.momentId)
  const chain = targetId(p.chainId) || targetId(p.data?.chainId)
  if (n.type === 'invite.created' && token) return new Page('invite', token)
  return moment ? new Page('moment', moment) : chain ? new Page('chain', chain) : null
}

export class NoticeList {
  items: Notice[] = []
  cursor: string = ''
  merge(result: Notices, mode: string): void {
    const older = mode === 'first' ? [] as Notice[] : this.items
    const key = new Set<string>()
    const rows = mode === 'more' ? older.concat(result.notifications) : result.notifications.concat(older)
    this.items = rows.filter((n: Notice) => {
      if (key.has(n.id)) return false
      key.add(n.id)
      return true
    })
    if (mode !== 'poll') this.cursor = result.nextCursor || ''
  }
  unread(): number {
    return this.items.filter((n: Notice) => !n.readAt).length
  }
}

export interface Thread {
  id: string
  title: string
}

interface Question {
  text: string
  remaining: string
}

export function questionDraft(draft: string, suggestion: string = ''): Question {
  const text = (suggestion || draft).trim()
  return { text: text, remaining: text === draft.trim() ? '' : draft }
}

export interface Reference {
  author?: { id: string; nickname: string; avatarUrl: string | null }
  happenedTzOffset?: number
  id: string
  content: string
  happenedAt: string
}

export interface Message {
  id: string
  role: string
  content: string
  moments: Reference[]
}

interface Conversation {
  threads: Thread[]
  selected: string
  messages: Message[]
}

// Only publish a complete, current snapshot. A newer send, selection or logout
// invalidates both the thread list and any detail request already in flight.
export async function readConversation(selected: string, list: () => Promise<Thread[]>,
  detail: (key: string) => Promise<Message[]>, current: () => boolean): Promise<Conversation | undefined> {
  const threads = await list()
  if (!current()) return undefined
  const key = selected && threads.some((t: Thread) => t.id === selected) ? selected : ''
  const messages: Message[] = key ? await detail(key) : []
  if (!current()) return undefined
  return { threads: threads, selected: key, messages: messages }
}

export interface EventData {
  phase?: string
  text?: string
  moments?: Reference[]
  target?: string
  chainId?: string
  momentId?: string
  period?: string
  thread?: Thread
  message?: Message
}

export interface Frame {
  event: string
  data: EventData
}

export class Events {
  private buffer: string = ''
  push(chunk: string): Frame[] {
    this.buffer += chunk
    const frames: Frame[] = []
    const parts = this.buffer.split(/\r?\n\r?\n/)
    this.buffer = parts.pop() || ''
    for (const block of parts) {
      let name = ''
      const data: string[] = []
      for (const line of block.split(/\r?\n/)) {
        if (line.startsWith('event:')) name = line.slice(6).trim()
        if (line.startsWith('data:')) data.push(line.slice(5).trimStart())
      }
      if (!['status','token','moments','navigate','error','done'].includes(name)) continue
      try {
        const payload = JSON.parse(data.join('\n')) as EventData
        if (payload) frames.push({ event: name, data: payload })
      } catch { /* A malformed frame must not corrupt subsequent frames. */ }
    }
    return frames
  }
}

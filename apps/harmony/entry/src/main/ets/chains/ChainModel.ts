// Fields consumed by the ArkUI chain screens, mirroring packages/dto.
export interface Member {
  userId: string
  nickname: string
  avatarUrl: string | null
  role: string
}

export interface Trip {
  name: string
  start: string
  end: string
  cover_media_id?: string
}

export interface ChainPayload {
  baby_name?: string
  birthdate?: string
  gender?: string
  trips?: Trip[]
}

export function validDay(value: string): boolean {
  if (!/^\d{4}-\d{2}-\d{2}$/.test(value)) return false
  const day = new Date(value + 'T00:00:00Z')
  return Number.isFinite(day.getTime()) && day.toISOString().slice(0,10) === value
}

export interface Chain {
  payload?: ChainPayload | null
  id: string
  name: string
  description: string | null
  avatarUrl: string | null
  coverUrl: string | null
  color: string | null
  icon: string | null
  template: string
  myRole: string
  memberCount: number
  membersPreview: Member[]
}

export interface Template {
  key: string
  icon: string
  name: string
  description: string | null
}

export interface Invitation {
  id: string
  token: string
  email: string | null
  role: string
  createdAt: string
  expiresAt: string
  acceptedAt: string | null
}

export interface Joined {
  chainId: string
  alreadyMember: boolean
  role: string
}

export interface PublicLink {
  id: string
  token: string
  expiresAt: string | null
  createdAt: string
  revokedAt: string | null
}

export interface Tag {
  id: string
  name: string
  momentCount: number
}

export interface Person {
  id: string
  name: string
}

export interface Job {
  id: string
  type: string
  momentId: string
  status: string
  attempts: number
  createdAt: string
  lastError: string | null
}

export interface InviteBody {
  role: string
  email?: string
}

export interface ShareBody {
  expiresAt?: string
}

export interface NewChain {
  name: string
  description: string | null
  template: string
  visibility: string
}

export interface Profile {
  payload?: ChainPayload
  name?: string
  description?: string | null
  color?: string
  icon?: string
  avatarMediaId?: string | null
  coverMediaId?: string | null
}

export interface OrderBody { chainIds: string[] }
export interface MemberRole { role: string }
export interface Transfer { userId: string }
export interface NewName { name: string }
export interface Tags { tags: Tag[] }
export interface Persons { persons: Person[] }
export interface Links { items: PublicLink[] }
export interface Jobs { jobs: Job[] }

export const COLORS: string[] = ['coral', 'orange', 'pink', 'mint', 'sky', 'purple', 'cocoa', 'gold']
export const ICONS: string[] = ['🌱', '👶', '✈️', '🏠', '💛', '📷', '🐾', '🎓', '🎵', '⭐']

export function fallbackColor(id: string): string {
  let hash = 0x811c9dc5
  for (let i = 0; i < id.length; i++) {
    hash = Math.imul(hash ^ id.charCodeAt(i), 0x01000193)
  }
  return COLORS[(hash >>> 0) % COLORS.length]
}

export function roleTitle(role: string): string {
  if (role === 'owner') return '主理人'
  if (role === 'editor') return '编辑'
  return '只读'
}

export function sections(role: string): string[] {
  if (role === 'owner') return ['share', 'members', 'people', 'tags', 'profile', 'jobs']
  if (role === 'editor') return ['members', 'people', 'tags', 'profile']
  return ['members', 'profile']
}

export function sectionTitle(key: string): string {
  switch (key) {
    case 'share': return '分享'
    case 'members': return '成员'
    case 'people': return '人物'
    case 'tags': return '标签'
    case 'profile': return '设置'
    case 'jobs': return '处理中'
    default: return '这条链'
  }
}

export function settingsSection(role: string, requested: string): string {
  const allowed = sections(role)
  return allowed.includes(requested) ? requested : allowed[0]
}

// A paused poll uses no timer. Resume by fetching immediately, then wait between requests.
export function jobsDelay(role: string, visible: boolean, resumed: boolean): number {
  if (role !== 'owner' || !visible) return -1
  return resumed ? 0 : 10000
}

export function keepJobsOnFailure(role: string, code: string): boolean {
  return role === 'owner' && !['CHAIN_ROLE_INSUFFICIENT', 'CHAIN_NOT_FOUND', 'UNAUTHORIZED',
    'HTTP_401', 'HTTP_403', 'HTTP_404'].includes(code)
}

export function renamedPerson(people: Person[], id: string, draft: string): string {
  const person = people.find((p: Person) => p.id === id)
  const name = draft.trim()
  return person && name !== person.name ? name : ''
}

export function inviteTerminal(code: string): boolean {
  return ['INVITE_EXPIRED', 'INVITE_ALREADY_ACCEPTED', 'INVITE_EMAIL_MISMATCH'].includes(code)
}

export function invitationToken(value: string): string {
  const plain = value.trim()
  if (/^[a-zA-Z0-9_-]{64}$/.test(plain)) return plain
  // Accept a pasted invitation message, the Web link or a Moment deep link.
  const match = plain.match(/(?:^|[\s：:])(?:https:\/\/moment\.aimo\.plus\/invites\/|moment:\/\/\/?invites\/)([a-zA-Z0-9_-]{64})\/?(?=$|[?#\s，。])/)
  return match ? match[1] : ''
}

export function shareBody(days: number, now: number): ShareBody {
  const body: ShareBody = {}
  if (days === 7 || days === 30) body.expiresAt = new Date(now + days * 86400000).toISOString()
  return body
}

// Expiry ends anonymous read access. The owner still controls an unrevoked link.
export function canManageLink(role: string, link: PublicLink): boolean {
  return role === 'owner' && link.revokedAt === null
}

export function linkStatus(link: PublicLink, now: number): string {
  if (link.revokedAt !== null) return '已吊销'
  if (link.expiresAt === null) return '永不过期'
  const end = new Date(link.expiresAt)
  if (end.getTime() <= now) return '已过期，发送后仍无法访问'
  return '至 ' + end.toLocaleString()
}

export function moveChain(items: Chain[], from: number, to: number): Chain[] {
  if (from < 0 || from >= items.length || to < 0 || to >= items.length || to === from) return items
  const sorted = items.slice()
  sorted.splice(to, 0, sorted.splice(from, 1)[0])
  return sorted
}

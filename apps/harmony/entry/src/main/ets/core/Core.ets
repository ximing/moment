import { common } from '@kit.AbilityKit'
import { rcp } from '@kit.RemoteCommunicationKit'
import { UIContext } from '@kit.ArkUI'
import { Session, Profile, response, RequestError } from './Session'
import { network } from './Network'
import { SecureStore } from './Vault'
import { Page, pushPage, tabs, TabPages } from './Model'
import { COPY, validationHint } from './Errors'
import { C } from './Colors'

export { C }
export const WEB = 'https://moment.aimo.plus'
let ui: UIContext
let hostContext: common.Context | undefined = undefined

class ManagedSession {
  session: rcp.Session
  inFlight: number = 0
  closing: boolean = false

  constructor() {
    this.session = rcp.createSession({
      connectionConfiguration: {
        maxConnectionsPerHost: 6,
        maxTotalConnections: 24
      }
    })
  }

  release(): void {
    this.inFlight = Math.max(0, this.inFlight - 1)
    if (this.closing && this.inFlight === 0) {
      try { this.session.close() } catch {}
    }
  }

  retire(): void {
    this.closing = true
    if (this.inFlight === 0) {
      try { this.session.close() } catch {}
    }
  }
}

let sharedSession: ManagedSession | undefined = undefined
const inFlightGets: Map<string, Promise<string>> = new Map()

export function mount(value: UIContext): void {
  ui = value
  try { hostContext = value.getHostContext() } catch {}
}
export function bindContext(value: common.Context): void { hostContext = value }
export function baseContext(): common.Context {
  if (hostContext) return hostContext
  return ui.getHostContext() as common.Context
}
export function context(): common.UIAbilityContext { return baseContext() as common.UIAbilityContext }
export function resetHttpSession(): void {
  inFlightGets.clear()
  const current = sharedSession
  sharedSession = undefined
  if (current) current.retire()
}
function httpSession(): ManagedSession {
  if (!sharedSession) sharedSession = new ManagedSession()
  return sharedSession
}
// On Wi-Fi <-> Cellular handoff, retire the old pool gracefully (in-flight
// requests finish, new requests immediately bind to the new network interface).
network.onNetworkChange(() => { resetHttpSession() })
export function toast(message: string): void {
  try { ui.getPromptAction().showToast({ message: message, duration: 2200 }) } catch {}
}

export async function confirmAction(title: string, message: string, action: string = '删除'): Promise<boolean> {
  try {
    const answer = await ui.getPromptAction().showDialog({
      title: title, message: message,
      buttons: [{ text: '取消', color: C.muted }, { text: action, color: C.danger }]
    })
    return answer.index === 1
  } catch { return false }
}

export function errorText(e: Error): string {
  const code = e.message || ''
  if (e instanceof RequestError && code === 'VALIDATION_ERROR') return validationHint(e.details)
  if (typeof COPY[code] === 'string') return COPY[code]
  if (code === 'HTTP_401') return COPY.UNAUTHORIZED
  if (code === 'HTTP_403') return COPY.CHAIN_ROLE_INSUFFICIENT
  if (/[\u4e00-\u9fa5]/.test(code) && code.length < 80) return code
  return '操作未完成，请稍后重试'
}

async function executeSend(method: string, path: string, token: string, body?: Object): Promise<string> {
  const headers: rcp.RequestHeaders = { 'accept': 'application/json' }
  if (token) headers.authorization = 'Bearer ' + token
  if (body !== undefined) headers['content-type'] = 'application/json'
  const managed = httpSession()
  managed.inFlight++
  try {
    const req = new rcp.Request(WEB + path, method, headers, body === undefined ? undefined : JSON.stringify(body))
    req.configuration = {
      transfer: { autoRedirect: false, timeout: { connectMs: 12000, transferMs: 90000 } }
    }
    const res = await managed.session.fetch(req)
    // Resolve legacy relative media without forwarding the API bearer to object storage.
    if (res.statusCode === 302 && method === 'GET' && /^\/api\/media\/[a-zA-Z0-9_-]+(?:\?variant=derived)?$/.test(path)
      && res.headers.location?.startsWith('https://')) return JSON.stringify(res.headers.location)
    return response(res.statusCode, res.toString() || '')
  } catch (e) {
    if (e instanceof RequestError) throw e
    // Never close the shared session on a single request error — closing kills
    // unrelated concurrent requests in flight on the same connection pool.
    throw new Error('NETWORK_ERROR')
  } finally {
    managed.release()
  }
}

async function send(method: string, path: string, token: string, body?: Object): Promise<string> {
  // Coalesce simultaneous identical GET /api/chains reads triggered across
  // Timeline, Side, Chains, and Compose on startup or revision bumps.
  if (method === 'GET' && path === '/api/chains') {
    const dedupKey = token + '|' + path
    const existing = inFlightGets.get(dedupKey)
    if (existing) return existing
    const pending = executeSend(method, path, token, body).finally(() => {
      if (inFlightGets.get(dedupKey) === pending) inFlightGets.delete(dedupKey)
    })
    inFlightGets.set(dedupKey, pending)
    return pending
  }
  if (method !== 'GET') inFlightGets.clear()
  return executeSend(method, path, token, body)
}

export const api: Session = new Session(new SecureStore(),send,(user: Profile | null) => {
  if (user) AppStorage.setOrCreate('profile',user)
  else {
    resetHttpSession()
    const empty: Profile = { id: '', nickname: '', email: '', avatarUrl: null }
    AppStorage.setOrCreate('profile',empty)
    Nav.reset()
  }
  AppStorage.setOrCreate('loggedIn',!!user)
})

class NavigationState {
  guard?: (retaining?: boolean) => boolean
  roots: TabPages = new TabPages()
  stack: Page[] = [this.roots.root('feed')]
  render: (pages: Page[]) => void = () => {}

  assistant: (chain: string,moment: string) => void = () => {}
  closeAssistant: () => boolean = () => false

  private apply(pages: Page[]): void {
    this.closeAssistant()
    this.stack = pages
    AppStorage.setOrCreate('topPage',pages[pages.length - 1].page)
    this.render(pages)
  }

  reset(): void {
    this.guard = undefined
    this.roots.reset()
    this.apply([this.roots.root('feed')])
  }

  changed(): void {
    AppStorage.setOrCreate('revision',(AppStorage.get<number>('revision') || 0) + 1)
  }

  home(tab: string = 'feed', changed: boolean = false): void {
    if (!changed && this.guard?.()) return
    const editor = this.stack.findIndex((p: Page) => p.page === 'compose')
    if (this.guard && editor >= 0 && editor < this.stack.length - 1) {
      this.apply(this.stack.slice(0,editor + 1))
      if (changed) this.changed()
      toast('已回到草稿，请先完成这次编辑')
      return
    }
    this.apply([this.roots.root(tab)])
    if (changed) this.changed()
  }

  open(page: string, id: string = '', extra: string = ''): void {
    if (page === 'assistant') { this.assistant(id,extra); return }
    if (tabs.includes(page)) { this.home(page); return }
    if (page === 'compose') {
      const editor = this.stack.findIndex((p: Page) => p.page === 'compose')
      if (editor >= 0) {
        this.apply(this.stack.slice(0,editor + 1))
        toast('已回到草稿，请先完成这次编辑')
        return
      }
    }
    if (this.guard?.()) return
    this.apply(pushPage(this.stack,new Page(page,id,extra)))
  }

  openRelated(page: string, id: string, extra: string = ''): void {
    if (!['chain','moment','recap'].includes(page) || !id) return
    this.follow(new Page(page,id,extra))
  }

  follow(target: Page): boolean {
    if (this.guard?.(true)) return false
    this.apply(pushPage(this.stack,target))
    return true
  }

  replace(page: string, id: string = '', extra: string = ''): void {
    if (tabs.includes(page)) { this.home(page); return }
    this.apply(pushPage(this.stack.length > 1 ? this.stack.slice(0,-1) : this.stack,new Page(page,id,extra)))
  }

  back(changed: boolean = false): boolean {
    if (!changed && this.closeAssistant()) return true
    if (this.stack.length < 2) return false
    if (!changed && this.guard?.()) return true
    this.apply(this.stack.slice(0,-1))
    if (changed) this.changed()
    return true
  }
}

export const Nav = new NavigationState()

@Component
export struct Header {
  @Prop title: string = ''
  @Prop back: boolean = true
  @Prop showAssistant: boolean = true
  @Prop momentId: string = ''
  @Prop secondary: string = ''
  onSecondary: () => void = () => {}
  @StorageProp('topPage') currentPage: string = 'feed'

  private ask(): void {
    if (this.momentId) { Nav.open('assistant','',this.momentId); return }
    const top = Nav.stack[Nav.stack.length - 1]
    const chain = ['chain','settings','recap','search'].includes(top.page) ? top.id : ''
    Nav.open('assistant',chain,top.page === 'moment' ? top.id : '')
  }
  @Prop close: boolean = false
  @Prop primary: boolean = false
  @Prop action: string = ''
  onAction: () => void = () => {}

  build() {
    Row({space: 2}) {
      if (this.back) {
        Button({type: ButtonType.Circle}) {
          SymbolGlyph(this.close ? $r('sys.symbol.xmark') : $r('sys.symbol.arrow_left'))
            .fontSize(21).fontColor([C.ink])
        }.width(44).height(44).backgroundColor(Color.Transparent).accessibilityText(this.close ? '关闭' : '返回')
          .onClick(() => { Nav.back() })
      }
      Text(this.title).fontSize(this.back ? 19 : 23).fontWeight(FontWeight.Bold).fontColor(C.ink)
        .maxLines(1).textOverflow({overflow: TextOverflow.Ellipsis}).layoutWeight(1)
      if (this.showAssistant && this.currentPage !== 'invite' && (this.momentId || !['chain','moment'].includes(this.currentPage))) {
        Button({type: ButtonType.Circle}) {
          SymbolGlyph($r('sys.symbol.wand_and_stars')).fontSize(20).fontColor([C.ink])
        }.width(44).height(44).backgroundColor(Color.Transparent).accessibilityText('问问时刻').onClick(() => this.ask())
      }
      if (this.secondary) {
        Button(this.secondary).fontSize(14).fontColor(C.muted).height(44).padding({left: 8,right: 8})
          .backgroundColor(Color.Transparent).onClick(() => this.onSecondary())
      }
      if (this.action === '更多') {
        Button({type: ButtonType.Circle}) {
          SymbolGlyph($r('sys.symbol.ellipsis_circle')).fontSize(21).fontColor([C.ink])
        }.width(44).height(44).backgroundColor(Color.Transparent).accessibilityText(this.action)
          .onClick(() => this.onAction())
      } else if (this.action) {
        Button({type: ButtonType.Normal}) {
          Text(this.action).fontSize(14).fontWeight(FontWeight.Medium).maxLines(1)
            .fontColor(this.primary ? C.actionFg : C.accent)
            .height(32).padding({left: this.primary ? 16 : 8,right: this.primary ? 16 : 8})
            .backgroundColor(this.primary ? C.action : Color.Transparent).borderRadius(16)
        }.height(44).padding(0).backgroundColor(Color.Transparent).borderRadius(20)
          .accessibilityText(this.action).onClick(() => this.onAction())
      }
    }.width('100%').height(56).padding({left: this.back ? 4 : 16,right: this.primary ? 14 : 8}).backgroundColor(C.bg)
  }
}

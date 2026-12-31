import { C, api, mount, Nav, errorText } from '../core/Core'
import { network } from '../core/Network'
import { Page, Layout, deepLink, tabs, Crease } from '../core/Model'
import { Account, Login, theme, checkUpdate, market } from './Account'
import { Inbox, inbox } from './Inbox'
import { Side } from './Side'
import { FeedPage, SearchPage, ChainPage, MomentPage, MemoriesPage, RecapPage } from '../timeline/Timeline'
import { ChainsPage, NewChainPage, InvitePage, SettingsPage } from '../chains/Chains'
import { ComposePage } from '../compose/Compose'
import { sweepStaleCache } from '../compose/Capture'
import { DraftsPage } from '../compose/Drafts'
import { DROP_TYPES, extractDropItems } from '../compose/Drop'
import { outbox, OutboxBanner } from '../compose/Outbox'
import { resetUploadSession } from '../compose/Upload'
import { clearFeedCache } from '../timeline/FeedCache'
import { Assistant } from './Assistant'
import { push } from '../push/Push'
import { cards } from '../widget/Widget'
import { Chain } from '../chains/ChainModel'
import { deliverCompose, dismissCompose, draftCount, endEditing, invalidateDraftCountCache, isDirectSharePending,
  openComposeMode, openDraft, receiveDroppedItems } from '../compose/Bridge'

const labels: string[] = ['时刻流','我的链','通知','我']
const icons: Resource[] = [
  $r('sys.symbol.house'), $r('sys.symbol.rectangle_on_rectangle'), $r('sys.symbol.bell'), $r('sys.symbol.person')
]
const activeIcons: Resource[] = [
  $r('sys.symbol.house_fill'), $r('sys.symbol.rectangle_on_rectangle_fill'), $r('sys.symbol.bell_fill'), $r('sys.symbol.person_fill')
]

@Entry
@Component
struct Index {
  @StorageProp('loggedIn') @Watch('authChanged') loggedIn: boolean = false
  @StorageProp('foreground') @Watch('onForegroundChanged') foreground: boolean = true
  @StorageProp('online') @Watch('onNetworkChanged') online: boolean = true
  @StorageProp('incoming') @Watch('receive') incoming: string = ''
  @StorageProp('keyboard') @Watch('resize') keyboard: boolean = false
  @StorageProp('crease') @Watch('resize') crease: Crease = new Crease()
  @StorageProp('unread') unread: number = 0
  @StorageProp('updateState') updateState: string = 'idle'
  @State stack: Page[] = Nav.stack
  @State mountedPages: Page[] = Nav.roots.mounted(Nav.stack)
  @State pendingLink: boolean = false
  @State registering: boolean = false
  @State loginBusy: boolean = false
  @StorageProp('composeIncoming') @Watch('receiveCompose') composeRequest: number = 0
  @StorageProp('draftRevision') @Watch('checkDraft') draftRevision: number = 0
  @StorageProp('outboxBanner') @Watch('syncOutbox') outboxRaw: string = ''
  @StorageProp('revision') @Watch('refreshCards') revision: number = 0
  @State draftTotal: number = 0
  @State pendingCompose: boolean = false
  @State outboxItem: OutboxBanner | undefined = undefined
  @State dragActive: boolean = false
  @StorageProp('removedChain') @Watch('refreshCards') removedChain: string = ''
  @StorageProp('chainList') @Watch('refreshCards') syncedChains: Chain[] = []
  private cardTimer: number = -1
  @State layout: Layout = new Layout(360,false)
  @State showAssistant: boolean = false
  @State assistantVisit: number = 0
  @State chainContext: string = ''
  @State momentContext: string = ''
  @State failure: string = ''
  @State ready: boolean = false
  private widthVp: number = 360
  private heightVp: number = 0
  private timer: number = -1
  private shareTimer: number = -1
  private sweepTimer: number = -1

  aboutToAppear(): void {
    mount(this.getUIContext())
    theme()
    Nav.assistant = (chain: string,moment: string) => {
      this.chainContext = chain
      this.momentContext = moment
      this.assistantVisit++
      this.showAssistant = true
    }
    Nav.closeAssistant = () => {
      if (!this.showAssistant) return false
      this.showAssistant = false
      return true
    }
    Nav.render = (pages: Page[]) => {
      this.stack = pages
      this.mountedPages = Nav.roots.mounted(pages)
      this.resize()
    }
    this.start()
  }

  private start(): void {
    this.failure = ''
    try {
      api.beforeClear = (owner: string, explicit: boolean) => {
        endEditing(owner, explicit)
        if (explicit) {
          outbox.clear(owner)
          clearFeedCache(owner)
          resetUploadSession()
        }
      }
      if (!api.userId) api.restore()
      this.ready = true
      this.checkDraft()
      this.syncOutbox()
      this.receiveCompose()
      this.poll()
      this.receive()
      clearTimeout(this.sweepTimer)
      this.sweepTimer = setTimeout(() => { sweepStaleCache().catch(() => {}) }, 3000)
    } catch (e) { this.failure = errorText(e as Error) }
  }

  aboutToDisappear(): void {
    clearInterval(this.timer)
    clearTimeout(this.cardTimer)
    clearTimeout(this.shareTimer)
    clearTimeout(this.sweepTimer)
    Nav.render = () => {}
    Nav.assistant = () => {}
    Nav.closeAssistant = () => false
  }

  private checkDraft(): void {
    this.draftTotal = draftCount()
  }

  private syncOutbox(): void {
    if (!this.outboxRaw) {
      this.outboxItem = undefined
      return
    }
    try {
      this.outboxItem = JSON.parse(this.outboxRaw) as OutboxBanner
    } catch {
      this.outboxItem = undefined
    }
  }

  private refreshCards(): void {
    if (!api.userId) return
    clearTimeout(this.cardTimer)
    this.cardTimer = setTimeout(() => { cards.refresh(true) },120)
  }

  private receiveCompose(): void {
    clearTimeout(this.shareTimer)
    const active = !!this.composeRequest && this.ready && this.loggedIn
    this.pendingCompose = active
    if (!active || !isDirectSharePending()) return
    // Directly open Compose on system share. If a confirmation dialog may be
    // shown (existing draft or open editor), wait briefly for the share sheet
    // to finish dismissing so the dialog is not clipped.
    const needsDialog = this.stack.some((p: Page) => p.page === 'compose')
    if (!needsDialog) {
      this.acceptCompose()
    } else if (this.foreground) {
      this.shareTimer = setTimeout(() => { this.acceptCompose() }, 180)
    }
  }

  private async acceptCompose(manual: boolean = false): Promise<void> {
    if (manual && !isDirectSharePending() && Nav.guard) {
      if (this.stack[this.stack.length-1].page === 'compose') Nav.back()
      else Nav.open('compose')
      return
    }
    const request = this.composeRequest
    const handled = await deliverCompose()
    if (request === this.composeRequest) this.pendingCompose = !handled
    else if (this.composeRequest) this.receiveCompose()
  }

  private authChanged(): void {
    this.registering = false
    this.loginBusy = false
    if (!this.loggedIn) {
      clearTimeout(this.cardTimer)
      cards.clear()
      const empty: Chain[] = []
      AppStorage.setOrCreate('chainList',empty)
      AppStorage.setOrCreate('removedChain','')
      this.pendingCompose = false
      this.assistantVisit = 0
      if (this.pendingLink) this.dismissLink()
      this.showAssistant = false
      inbox.reset()
    }
    this.checkDraft()
    this.receiveCompose()
    this.poll()
    this.receive()
  }

  private onForegroundChanged(): void {
    if (this.foreground) {
      // Refresh draft count from disk on foreground return so drafts written by
      // sibling extension processes (e.g. QuickShareAbility) appear immediately.
      invalidateDraftCountCache()
      this.checkDraft()
    }
    this.poll()
  }

  private onNetworkChanged(): void {
    if (this.online && this.foreground && this.ready && this.loggedIn) {
      inbox.fetch('poll').catch(() => {})
      cards.refresh()
    }
  }

  private poll(): void {
    clearInterval(this.timer)
    if (!this.foreground) return
    if (!this.ready) return
    if (network.isOnline()) {
      checkUpdate(false)
      push.sync()
    }
    if (!this.loggedIn) return
    if (this.pendingCompose && isDirectSharePending()) this.receiveCompose()
    if (network.isOnline()) {
      cards.refresh(true)
      inbox.fetch('poll').catch(() => {})
    }
    const pushOn = AppStorage.get<boolean>('pushEnabled') === true
    const intervalMs = pushOn && this.stack[0].page !== 'notifications' ? 60000 : 30000
    this.timer = setInterval(() => {
      if (!network.isOnline()) return
      inbox.fetch('poll').catch(() => {})
      cards.refresh()
    }, intervalMs)
  }

  private receive(): void {
    if (!this.loggedIn || !this.incoming) return
    const p = deepLink(this.incoming)
    if (p?.page === 'feed' || p?.page === 'compose' || p?.page === 'assistant' || p?.page === 'drafts') {
      if (Nav.guard && (p.page === 'feed' || p.page === 'drafts')) {
        this.pendingLink = true
        return
      }
      if (p.page === 'feed') Nav.home()
      else if (p.page === 'assistant') Nav.open('assistant')
      else if (p.page === 'drafts') {
        if (p.id) openDraft(p.id)
        else Nav.open('drafts')
      } else if (p.extra && ['text', 'media', 'video', 'voice'].includes(p.extra)) openComposeMode(p.extra)
      else Nav.open('compose')
    } else if (p && !Nav.follow(p)) {
      this.pendingLink = true
      return
    }
    this.dismissLink(!!p)
  }

  private dismissLink(opened: boolean = false): void {
    push.settled(this.incoming,opened)
    this.pendingLink = false
    AppStorage.setOrCreate('incoming','')
  }

  private resize(): void {
    this.layout = new Layout(this.widthVp,this.stack.length > 1,this.crease,this.keyboard ? 0 : this.heightVp)
  }

  onBackPress(): boolean {
    if (this.loggedIn) return Nav.back()
    if (!this.registering) return false
    if (!this.loginBusy) this.registering = false
    return true
  }

  @Builder
  page(p: Page) {
    Column() {
      if (this.pendingCompose && p.key === this.stack[this.stack.length-1].key) {
        Row({space: 4}) {
          Text(this.stack.some((page: Page) => page.page === 'compose') ? '请先保留或放弃当前草稿' : '收到待导入的内容').fontSize(14).fontColor(C.ink).layoutWeight(1)
          Button('忽略').height(44).fontSize(14).fontColor(C.muted).backgroundColor(Color.Transparent)
            .onClick(() => dismissCompose())
          Button(p.page === 'compose' ? (isDirectSharePending() ? '导入' : '处理草稿') :
            this.stack.some((page: Page) => page.page === 'compose') ? '回到编辑' : '打开')
            .height(44).fontSize(14).fontColor(C.accent).backgroundColor(C.surface)
            .onClick(() => { this.acceptCompose(true) })
        }.width('100%').padding(8).backgroundColor(C.date)
      } else if (this.pendingLink && p.key === this.stack[this.stack.length-1].key) {
        Row({space: 6}) {
          Text('收到时刻链接').fontSize(14).fontColor(C.ink).layoutWeight(1)
          Button('忽略').height(44).fontSize(14).fontColor(C.muted).backgroundColor(Color.Transparent)
            .onClick(() => this.dismissLink())
          Button('打开').height(44).fontSize(14).fontColor(C.accent).backgroundColor(C.surface)
            .onClick(() => this.receive())
        }.width('100%').padding({left: 16,right: 10,top: 6,bottom: 6}).backgroundColor(C.date)
      } else if (this.updateState === 'available' && this.stack.length === 1 && !this.keyboard && !this.layout.upper) {
        Row({space: 6}) {
          Text('时刻有新版本').fontSize(14).fontColor(C.ink).layoutWeight(1)
            .maxLines(1).textOverflow({overflow: TextOverflow.Ellipsis})
          Button('稍后').height(44).fontSize(14).fontColor(C.muted).backgroundColor(Color.Transparent)
            .onClick(() => market.later())
          Button('查看更新').height(44).fontSize(14).fontColor(C.accent).backgroundColor(C.surface)
            .onClick(() => { checkUpdate(true) })
        }.width('100%').padding({left: 16,right: 10,top: 6,bottom: 6}).backgroundColor(C.date)
      }
      if (this.outboxItem && p.key === this.stack[this.stack.length-1].key && p.page !== 'compose') {
        Column({ space: 4 }) {
          Row({ space: 6 }) {
            if (this.outboxItem.state === 'failed') {
              Text('发布失败：' + (this.outboxItem.error || '请重试')).fontSize(13).fontColor(C.danger)
                .layoutWeight(1).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
              Button('重试').height(36).fontSize(13).fontColor(C.accent).backgroundColor(C.surface)
                .onClick(() => { if (this.outboxItem) outbox.retry(this.outboxItem.id) })
              Button('编辑').height(36).fontSize(13).fontColor(C.ink).backgroundColor(C.surface)
                .onClick(() => {
                  if (!this.outboxItem) return
                  const slot = outbox.discard(this.outboxItem.id, false)
                  openDraft(slot)
                })
              Button('放弃').height(36).fontSize(13).fontColor(C.muted).backgroundColor(Color.Transparent)
                .onClick(() => { if (this.outboxItem) outbox.discard(this.outboxItem.id, true) })
            } else {
              Text((this.outboxItem.state === 'publishing' ? '正在提交到「' : '正在发布到「') +
                this.outboxItem.chainName + '」' +
                (this.outboxItem.state === 'uploading' ? ' ' + this.outboxItem.percent + '%' : '…') +
                (this.outboxItem.queued > 1 ? '（共 ' + this.outboxItem.queued + ' 条）' : ''))
                .fontSize(13).fontColor(C.ink).layoutWeight(1).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
            }
          }.width('100%')
          if (this.outboxItem.state !== 'failed') {
            Progress({ type: ProgressType.Linear, value: this.outboxItem.percent, total: 100 })
              .width('100%').color(C.action).backgroundColor(C.line)
          }
        }.width('100%').padding({ left: 16, right: 10, top: 8, bottom: 8 })
          .backgroundColor(this.outboxItem.state === 'failed' ? C.dangerSoft : C.date)
      }
      if (p.page === 'feed' && this.draftTotal > 0 && this.stack.length === 1 && !this.keyboard) {
        Row({space: 8}) {
          Text(this.draftTotal > 1 ? '本机有 ' + this.draftTotal + ' 份未发布的草稿' : '本机有一份未发布的草稿')
            .fontSize(14).fontColor(C.ink).layoutWeight(1)
          Text(this.draftTotal > 1 ? '草稿箱' : '继续编辑').fontColor(C.accent).fontSize(14).height(44)
        }.padding({ left: 16, right: 16 }).width('100%').backgroundColor(C.date)
          .onClick(() => {
            if (this.draftTotal > 1) Nav.open('drafts')
            else openDraft()
          })
      }
      Column() {
        if (p.page === 'feed') {
          FeedPage()
        } else if (p.page === 'chains') {
          ChainsPage()
        } else if (p.page === 'notifications') {
          Inbox()
        } else if (p.page === 'chain') {
          ChainPage({routeId: p.id})
        } else if (p.page === 'search') {
          SearchPage({routeId: p.id})
        } else if (p.page === 'moment') {
          MomentPage({routeId: p.id})
        } else if (p.page === 'memories') {
          MemoriesPage({routeId: p.id})
        } else if (p.page === 'recap') {
          RecapPage({routeId: p.id,extra: p.extra})
        } else if (p.page === 'settings') {
          SettingsPage({routeId: p.id,section: p.extra})
        } else if (p.page === 'newChain') {
          NewChainPage()
        } else if (p.page === 'invite') {
          InvitePage({routeId: p.id})
        } else if (p.page === 'compose') {
          ComposePage({routeId: p.id,extra: p.extra})
        } else if (p.page === 'drafts') {
          DraftsPage()
        } else {
          Account({page: p.page})
        }
      }.width('100%').constraintSize({maxWidth: this.layout.contentWidth(p.page)}).layoutWeight(1)
    }.width(this.layout.widthFor(this.stack,p)).clip(true).backgroundColor(C.bg)
      .height(this.layout.upper ? (p.key === this.stack[0].key || p.key !== this.stack[this.stack.length-1].key ?
        this.layout.upper : this.layout.lower) : '100%')
      .visibility(this.layout.widthFor(this.stack,p) > 0 ? Visibility.Visible : Visibility.None)
      .margin({
        right: !this.layout.upper && p.key !== this.stack[this.stack.length-1].key ? this.layout.gap : 0,
        bottom: this.layout.upper && p.key !== this.stack[this.stack.length-1].key ? this.layout.gap : 0
      })
      .enabled(p.key === this.stack[this.stack.length-1].key ||
        (p.page !== 'compose' && !['compose','newChain','settings','profile','password'].includes(this.stack[this.stack.length-1].page)))
  }

  @Builder
  tabIcon(i: number) {
    Stack({alignContent: Alignment.TopEnd}) {
      SymbolGlyph(this.stack[0].page === tabs[i] ? activeIcons[i] : icons[i]).fontSize(21)
        .fontColor([this.stack[0].page === tabs[i] ? C.accent : C.muted])
      if (i === 2 && this.unread) {
        Text(this.unread > 99 ? '99+' : String(this.unread)).fontSize(10).fontColor(C.surface).fontWeight(FontWeight.Medium)
          .padding({left: 4,right: 4}).height(16).constraintSize({minWidth: 16}).borderRadius(8)
          .textAlign(TextAlign.Center).backgroundColor(C.danger).translate({x: 10,y: -5})
      }
    }.margin({right: this.layout.rail > 80 ? 12 : 0})
  }

  @Builder
  tab(i: number) {
    if (this.layout.rail > 80) {
      Row() {
        this.tabIcon(i)
        Text(labels[i]).fontColor(this.stack[0].page === tabs[i] ? C.accent : C.muted)
          .fontWeight(this.stack[0].page === tabs[i] ? FontWeight.Medium : FontWeight.Normal)
          .fontSize(15)
      }.width('100%').height(46).borderRadius(16).justifyContent(FlexAlign.Center).alignItems(VerticalAlign.Center)
        .backgroundColor(this.stack[0].page === tabs[i] ? C.wash : Color.Transparent)
        .accessibilityText(i === 2 && this.unread ? labels[i] + '，' + this.unread + ' 条未读' : labels[i]).accessibilityGroup(true)
        .onClick(() => Nav.home(tabs[i]))
    } else {
      Column() {
        this.tabIcon(i)
        Text(labels[i]).fontColor(this.stack[0].page === tabs[i] ? C.accent : C.muted)
          .fontWeight(this.stack[0].page === tabs[i] ? FontWeight.Medium : FontWeight.Normal)
          .fontSize(11).margin({top: 4})
      }.width('100%').height(56).borderRadius(16).justifyContent(FlexAlign.Center).alignItems(HorizontalAlign.Center)
        .backgroundColor(this.layout.rail && this.stack[0].page === tabs[i] ? C.wash : Color.Transparent)
        .accessibilityText(i === 2 && this.unread ? labels[i] + '，' + this.unread + ' 条未读' : labels[i]).accessibilityGroup(true)
        .onClick(() => Nav.home(tabs[i]))
    }
  }

  @Builder
  rail() {
    Scroll() {
      Column({space: 10}) {
        Row({space: 10}) {
          Image($r('app.media.logo')).width(32).height(32).borderRadius(10)
          if (this.layout.rail > 80) {
            Text('时刻').fontSize(19).letterSpacing(1).fontWeight(FontWeight.Bold).fontColor(C.ink)
          }
        }.margin({top: 16,bottom: 18})
        ForEach(tabs,(tab: string,i: number) => {
          this.tab(i)
        })
      }.width('100%').padding(8)
    }.width(this.layout.rail).height('100%').backgroundColor(C.surface).align(Alignment.Top)
  }

  @Builder
  pair(start: number) {
    Row() {
      Column() { this.tab(start) }.layoutWeight(1)
      Column() { this.tab(start + 1) }.layoutWeight(1)
    }.width(!this.layout.upper && this.layout.gap > 1 ? (start === 0 ? this.layout.left : this.layout.right) : '50%')
  }

  @Builder
  workspace() {
    Column() {
      // Keep a single Flex container so switching between side-by-side and
      // tabletop (half-folded) orientation never unmounts live editor instances.
      Flex({direction: this.layout.upper ? FlexDirection.Column : FlexDirection.Row}) {
        if (this.layout.rail) { this.rail() }
        ForEach(this.mountedPages,(p: Page) => {
          this.page(p)
        },(p: Page) => String(p.key))
        if (this.layout.right && this.stack.length === 1) {
          Column() { Side({tab: this.stack[0].page}) }.height(this.layout.lower || '100%').width(this.layout.right)
            .margin({left: this.layout.upper ? 0 : this.layout.gap,top: this.layout.upper ? this.layout.gap : 0})
        }
      }.layoutWeight(1).width('100%').backgroundColor(this.layout.gap > 1 ? C.quiet : C.line)
      if (!this.layout.rail && (this.stack.length === 1 || this.layout.right) && !this.keyboard) {
        Row() {
          this.pair(0)
          this.pair(2)
        }.width('100%').padding({top: 3,bottom: 4}).border({width: {top: 1},color: C.line})
          .backgroundColor(C.surface).justifyContent(FlexAlign.SpaceBetween)
      }
    }.width('100%').height('100%')
  }

  build() {
    Stack() {
      if (this.failure) {
        Column({space: 16}) {
          Text(this.failure).fontSize(16).fontColor(C.ink)
          Button('重试').fontColor(C.actionFg).backgroundColor(C.action).onClick(() => this.start())
        }
      } else if (!this.ready) {
        LoadingProgress().color(C.action).width(44)
      } else if (!this.loggedIn) {
        Login({registering: $registering, busy: $loginBusy, layout: this.layout})
      } else {
        this.workspace()
        if (this.dragActive) {
          Column({ space: 10 }) {
            SymbolGlyph($r('sys.symbol.picture')).fontSize(34).fontColor([C.accent])
            Text('松开导入照片或视频到新时刻').fontSize(16).fontWeight(FontWeight.Medium).fontColor(C.ink)
          }.padding({ left: 24, right: 24, top: 18, bottom: 18 })
            .backgroundColor(C.surface).border({ width: 2, color: C.action, radius: 18 })
            .hitTestBehavior(HitTestMode.None)
        }
        if (this.assistantVisit > 0) {
          Stack({alignContent: Alignment.BottomEnd}) {
            Column().width('100%').height('100%').backgroundColor('#52000000')
              .onClick(() => { Nav.closeAssistant() })
            Column() {
              Assistant({routeId: this.chainContext, extra: this.momentContext, visit: this.assistantVisit})
            }.width(this.layout.right ? Math.min(this.layout.right,560) : '100%')
              .height(this.layout.lower ? this.layout.lower + 64 : this.keyboard ? '100%' : '88%').backgroundColor(C.bg)
              .borderRadius({topLeft: 24,topRight: 24}).clip(true)
          }.width('100%').height('100%').visibility(this.showAssistant ? Visibility.Visible : Visibility.None)
        }
      }
    }.width('100%').height('100%').backgroundColor(C.bg)
      .allowDrop(DROP_TYPES)
      .onDragEnter(() => { if (this.loggedIn) this.dragActive = true })
      .onDragLeave(() => { this.dragActive = false })
      .onDrop((event: DragEvent) => {
        this.dragActive = false
        if (!this.loggedIn) return
        const dropped = extractDropItems(event)
        if (!dropped.length) return
        event.setResult(DragResult.DRAG_SUCCESSFUL)
        receiveDroppedItems(dropped)
      })
      .onAreaChange((_old: Area,area: Area) => {
        this.heightVp = Number(area.height)
        this.widthVp = Number(area.width)
        this.resize()
      })
  }
}

import { C, api, Header, errorText, toast, Nav } from '../core/Core'
import { Notice, NoticeList, Notices, noticeTarget, noticeTitle } from '../core/Model'
import { relativeTime } from '../core/Time'

function load(cursor: string): Promise<Notices> {
  return api.get<Notices>('/api/notifications?limit=50' + (cursor ? '&cursor=' + encodeURIComponent(cursor) : ''))
}

class InboxService {
  list: NoticeList = new NoticeList()
  private sequence: number = 0

  reset(): void {
    this.sequence++
    this.list = new NoticeList()
    this.publish()
  }

  private publish(): void {
    AppStorage.setOrCreate('unread',this.list.unread())
    AppStorage.setOrCreate('notices',this.list.items.slice())
    AppStorage.setOrCreate('hasMore',this.list.cursor !== '')
  }

  async fetch(mode: string): Promise<void> {
    if (mode === 'more' && !this.list.cursor) return
    const gen = ++this.sequence
    const data = await load(mode === 'more' ? this.list.cursor : '')
    if (gen !== this.sequence) return
    this.list.merge(data,mode === 'poll' && !this.list.items.length ? 'first' : mode)
    this.publish()
  }

  async read(id: string = ''): Promise<void> {
    const epoch = api.epoch
    const ids: string[] = []
    if (id) ids.push(id)
    else {
      let cursor = ''
      do {
        if (epoch !== api.epoch) return
        const result = await load(cursor)
        for (const n of result.notifications) {
          if (!n.readAt) ids.push(n.id)
        }
        cursor = result.nextCursor || ''
      } while (cursor)
    }
    for (let i = 0; i < ids.length; i += 100) {
      if (epoch !== api.epoch) return
      const body: Record<string,string[]> = { 'ids': ids.slice(i,i+100) }
      await api.post<void>('/api/notifications/read',body)
      if (epoch !== api.epoch) return
      this.sequence++
      const marked = new Set<string>(body.ids)
      for (const n of this.list.items) {
        if (marked.has(n.id)) n.readAt = new Date().toISOString()
      }
      this.publish()
    }
    // Read state is already committed. Merge concurrent arrivals without losing older pages.
    if (epoch === api.epoch) await this.fetch('poll').catch(() => {})
  }
}

export const inbox = new InboxService()

function noticeIcon(type: string): Resource {
  switch (type) {
    case 'comment.created': return $r('sys.symbol.message')
    case 'invite.created': return $r('sys.symbol.link')
    case 'moment.created': return $r('sys.symbol.picture')
    case 'recap.ready': return $r('sys.symbol.calendar')
    default: return $r('sys.symbol.bell')
  }
}

@Component
export struct Inbox {
  @State narrow: boolean = false
  @StorageProp('notices') rows: Notice[] = []
  @StorageProp('unread') unread: number = 0
  @StorageProp('hasMore') more: boolean = false
  @State busy: boolean = false
  @State error: string = ''
  @State operation: string = ''

  aboutToAppear(): void { this.run('poll') }

  private async run(mode: string): Promise<void> {
    if (this.busy) return
    this.busy = true
    this.operation = mode
    this.error = ''
    try {
      if (mode === 'read') await inbox.read()
      else await inbox.fetch(mode)
    } catch (e) { this.error = errorText(e as Error) }
    finally { this.busy = false }
  }

  private open(n: Notice): void {
    if (!n.readAt) inbox.read(n.id).catch((e: Error) => toast(errorText(e)))
    const to = noticeTarget(n)
    if (to) Nav.open(to.page,to.id)
  }

  @Builder
  private message(n: Notice) {
    Row({ space: 12 }) {
      Stack() {
        SymbolGlyph(noticeIcon(n.type)).fontSize(20).fontColor([n.readAt ? C.muted : C.accent])
      }.width(36).height(36).borderRadius(12).backgroundColor(n.readAt ? C.quiet : C.wash)
      Column({ space: 4 }) {
        Row({ space: 10 }) {
          Text(noticeTitle(n)).fontColor(C.ink).fontWeight(n.readAt ? FontWeight.Regular : FontWeight.Medium)
            .fontSize(16).lineHeight(24).layoutWeight(1)
          if (!n.readAt) {
            Circle().width(8).height(8).fill(C.action).accessibilityText('未读')
          }
        }.width('100%')
        if (typeof n.payload.body === 'string' && n.payload.body && n.payload.body !== noticeTitle(n)) {
          Text(n.payload.body).fontSize(15).lineHeight(23).fontColor(C.muted)
        }
        Row() {
          Text(relativeTime(n.createdAt)).fontSize(12).lineHeight(18).fontColor(C.muted).layoutWeight(1)
          if (noticeTarget(n)) {
            SymbolGlyph($r('sys.symbol.chevron_right')).fontSize(13).fontColor([C.subtle])
          }
        }.width('100%').margin({ top: 2 })
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
    }.width('100%').alignItems(VerticalAlign.Top).borderRadius(16)
      .padding({ left: this.narrow ? 12 : 16, right: this.narrow ? 12 : 16, top: 12, bottom: 12 })
      .backgroundColor(C.surface).border({ color: C.line, width: 1 }).onClick(() => this.open(n))
  }

  build() {
    Column() {
      Header({ title: '通知', back: false,
        action: this.busy && this.operation === 'read' ? '标记中…' : this.unread ? '全部已读' : '刷新',
        onAction: () => this.run(this.unread ? 'read' : 'first') })
      if (this.error) {
        Row({ space: 12 }) {
          Text(this.error).fontColor(C.danger).fontSize(14).lineHeight(21).layoutWeight(1)
          Button('重试', { type: ButtonType.Normal }).height(44).borderRadius(12).fontSize(14)
            .backgroundColor(C.dangerSoft).fontColor(C.danger).onClick(() => this.run('first'))
        }.padding({ left: 16, right: 16, bottom: 8 }).width('100%')
      }
      Refresh({ refreshing: this.busy && this.operation === 'first' }) {
        List({ space: 12 }) {
          ForEach(this.rows, (n: Notice) => {
            ListItem() { this.message(n) }
          }, (n: Notice) => [n.id, n.type, n.readAt, noticeTitle(n), n.payload.body, relativeTime(n.createdAt)].join('|'))
          if (this.busy && (this.operation === 'more' || !this.rows.length)) {
            ListItem() {
              Row() {
                LoadingProgress().width(28).height(28).color(C.action).accessibilityText('加载通知')
              }.height(64).width('100%').justifyContent(FlexAlign.Center)
            }
          }
          if (!this.rows.length && !this.error && !this.busy) {
            ListItem() {
              Column({ space: 12 }) {
                Stack() {
                  SymbolGlyph($r('sys.symbol.bell')).fontSize(21).fontColor([C.accent])
                }.width(44).height(44).borderRadius(14).backgroundColor(C.wash)
                Text('还没有通知').fontSize(19).fontWeight(FontWeight.Medium).fontColor(C.ink)
                Text('收到邀请、评论或回应时，你会在这里看到。')
                  .textAlign(TextAlign.Center).fontSize(15).lineHeight(23).fontColor(C.muted)
              }.width('100%').padding({ top: 56, left: 16, right: 16 })
            }
          }
          if (this.more && !this.busy) {
            ListItem() {
              Button('查看更多', { type: ButtonType.Normal }).width('100%').height(44)
                .fontSize(15).fontColor(C.accent).backgroundColor(Color.Transparent).borderRadius(12)
                .onClick(() => this.run('more'))
            }
          }
        }.width('100%').height('100%')
          .padding({ left: this.narrow ? 12 : 16, right: this.narrow ? 12 : 16, top: 8, bottom: 24 })
          .onReachEnd(() => {
            if (this.more) this.run('more')
          })
      }.layoutWeight(1).onRefreshing(() => this.run('first'))
    }.width('100%').height('100%').backgroundColor(C.bg)
      .onAreaChange((_old: Area, area: Area) => {
        if (Number(area.width) > 0) this.narrow = Number(area.width) < 330
      })
  }
}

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

@Component
export struct Inbox {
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

  build() {
    Column() {
      Header({title: '通知',back: false,action: this.busy && this.operation === 'read' ? '标记中…' : this.unread ? '全部已读' : '刷新',
        onAction: () => this.run(this.unread ? 'read' : 'first')})
      if (this.error) {
        Text(this.error + ' · 重试').fontColor(C.danger).padding(16).onClick(() => this.run('first'))
      }
      Refresh({refreshing: this.busy && this.operation === 'first'}) {
        List({space: 10}) {
          ForEach(this.rows,(n: Notice) => {
            ListItem() {
              Row({space: 12}) {
                Circle().width(9).height(9).fill(n.readAt ? C.line : C.action)
                Column({space: 6}) {
                  Text(noticeTitle(n)).fontColor(C.ink).fontWeight(FontWeight.Bold).fontSize(16)
                  if (typeof n.payload.body === 'string' && n.payload.body) { Text(n.payload.body).fontSize(15).fontColor(C.ink) }
                  Text(relativeTime(n.createdAt)).fontSize(12).fontColor(C.muted)
                }.layoutWeight(1).alignItems(HorizontalAlign.Start)
              }.width('100%').padding(16).borderRadius(16).backgroundColor(n.readAt ? C.surface : C.date)
                .onClick(() => this.open(n))
            }
          },(n: Notice) => [n.id,n.readAt,noticeTitle(n),n.payload.body,relativeTime(n.createdAt)].join('|'))
          if (this.busy && (this.operation === 'more' || !this.rows.length)) {
            ListItem() {
              Text('加载中…').width('100%').textAlign(TextAlign.Center).fontSize(15).fontColor(C.muted).padding(16)
            }
          }
          if (!this.rows.length && !this.error && !this.busy) {
            ListItem() {
              Text('还没有新消息').width('100%').textAlign(TextAlign.Center).fontSize(17).fontColor(C.muted).padding(36)
            }
          }
          if (this.more && !this.busy) {
            ListItem() {
              Button('查看更多').width('100%').height(46).backgroundColor(C.surface).fontColor(C.tag)
                .onClick(() => this.run('more'))
            }
          }
        }.width('100%').height('100%').padding({left: 14,right: 14}).onReachEnd(() => {
          if (this.more) this.run('more')
        })
      }.layoutWeight(1).onRefreshing(() => this.run('first'))
    }.width('100%').height('100%')
  }
}

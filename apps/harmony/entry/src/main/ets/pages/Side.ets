import { api, C, Nav, errorText } from '../core/Core'
import { transientFailure } from '../core/Session'

interface Shortcut {
  id: string
  icon?: string
  name: string
  memberCount: number
  avatarUrl?: string
}

@Component
export struct Side {
  @StorageProp('revision') @Watch('refresh') revision: number = 0
  @StorageProp('chainList') @Watch('syncChains') synced: Shortcut[] = []
  @StorageProp('removedChain') @Watch('removeChain') removedChain: string = ''
  @State chains: Shortcut[] = []
  @State error: string = ''
  @State busy: boolean = true
  @Prop tab: string = ''
  private generation: number = 0

  aboutToAppear(): void {
    this.chains = this.synced.slice()
    this.refresh()
  }
  aboutToDisappear(): void { this.generation++ }

  private removeChain(): void {
    const id = this.removedChain.split(':')[0]
    if (!id) return
    this.generation++
    this.busy = false
    this.chains = this.chains.filter((item: Shortcut) => item.id !== id)
  }

  private syncChains(): void {
    this.generation++
    this.busy = false
    this.error = ''
    this.chains = this.synced
  }

  private async refresh(): Promise<void> {
    const n = ++this.generation
    this.error = ''
    try {
      const chains = await api.get<Shortcut[]>('/api/chains')
      if (n === this.generation) this.chains = chains
    } catch (e) {
      if (n === this.generation) {
        if (!transientFailure(e as Error)) this.chains = []
        this.error = errorText(e as Error)
      }
    } finally { if (n === this.generation) this.busy = false }
  }

  @Builder
  link(label: string, icon: Resource, page: string) {
    Row({space: 12}) {
      Image(icon).width(22).height(22)
      Text(label).fontColor(C.ink).fontSize(16).layoutWeight(1)
      Image($r('app.media.nav_chevron_left')).rotate({angle: 180}).width(18).height(18)
    }.width('100%').height(52).padding({left: 14,right: 14}).borderRadius(16).backgroundColor(C.surface)
      .onClick(() => Nav.open(page))
  }

  build() {
    Scroll() {
      Column({ space: 12 }) {
        Row({space: 12}) {
          Image($r('app.media.logo')).width(46).height(46).borderRadius(14)
          Column({space: 4}) {
            Text('时刻').fontSize(23).fontWeight(FontWeight.Bold).fontColor(C.ink)
            Text(new Date().toLocaleDateString()).fontSize(14).fontColor(C.muted)
          }.alignItems(HorizontalAlign.Start)
        }.width('100%').margin({bottom: 8})
        Button('＋  记一条时刻').width('100%').height(50).fontColor(C.actionFg).backgroundColor(C.action)
          .onClick(() => Nav.open('compose'))
        this.link('那年今日',$r('app.media.nav_calendar'),'memories')
        this.link('问问助手',$r('app.media.nav_message_circle'),'assistant')
        if (this.tab !== 'chains') {
          Text('我的链').fontSize(18).fontWeight(FontWeight.Bold).fontColor(C.ink).width('100%').margin({top: 14})
          if (this.error) {
            Text(this.error.includes('重试') ? this.error : this.error + ' · 重试').fontColor(C.danger).padding(12).onClick(() => this.refresh())
          } else if (!this.busy && !this.chains.length) {
            this.link('创建第一条链',$r('app.media.nav_plus'),'newChain')
          }
          ForEach(this.chains,(c: Shortcut) => {
            Row({space: 12}) {
              if (c.avatarUrl) {
                Image(c.avatarUrl).width(40).height(40).borderRadius(14).objectFit(ImageFit.Cover)
              } else {
                Text(c.icon || Array.from(c.name)[0]).fontSize(20).fontColor(C.ink).width(40).height(40)
                  .textAlign(TextAlign.Center).borderRadius(14).backgroundColor(C.date)
              }
              Text(c.name).fontColor(C.ink).fontSize(16).layoutWeight(1).maxLines(2).textOverflow({overflow: TextOverflow.Ellipsis})
              Text(c.memberCount + ' 人').fontColor(C.muted).fontSize(13)
            }.height(54).width('100%').onClick(() => Nav.open('chain',c.id))
          },(c: Shortcut) => [c.id,c.name,c.icon,c.avatarUrl,c.memberCount].join('|'))
        } else {
          this.link('搜索时刻',$r('app.media.nav_search'),'search')
          this.link('接受邀请',$r('app.media.nav_link_2'),'invite')
        }
      }.padding(22).width('100%').constraintSize({maxWidth: 500})
    }.width('100%').height('100%').align(Alignment.Top).backgroundColor(C.bg)
  }
}

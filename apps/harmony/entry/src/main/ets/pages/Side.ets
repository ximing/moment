import { api, C, Nav, errorText } from '../core/Core'
import { draftCount } from '../compose/Bridge'
import { transientFailure } from '../core/Session'
import { ChainMark } from '../chains/Identity'

interface Shortcut {
  color?: string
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
  @StorageProp('draftRevision') @Watch('syncDrafts') draftRevision: number = 0
  @State draftTotal: number = draftCount()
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

  private syncDrafts(): void { this.draftTotal = draftCount() }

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
      SymbolGlyph(icon).fontSize(19).fontColor([C.ink])
      Text(label).fontColor(C.ink).fontSize(15).layoutWeight(1)
      SymbolGlyph($r('sys.symbol.chevron_right')).fontSize(13).fontColor([C.subtle])
    }.width('100%').height(52).padding({left: 16,right: 16})
      .accessibilityGroup(true).onClick(() => Nav.open(page))
  }

  @Builder
  separator(inset: number) {
    Row() { Divider().color(C.line).strokeWidth(0.5) }.width('100%').padding({left: inset,right: 16})
  }

  build() {
    Scroll() {
      Column() {
        Text('快捷入口').fontSize(18).fontWeight(FontWeight.Bold).fontColor(C.ink).width('100%').height(56)
        Column() {
          if (this.tab !== 'feed') {
            this.link('记一条时刻',$r('sys.symbol.square_and_pencil'),'compose')
            this.separator(47)
          }
          this.link('那年今日',$r('sys.symbol.calendar'),'memories')
          this.separator(47)
          this.link('问问时刻',$r('sys.symbol.wand_and_stars'),'assistant')
          this.separator(47)
          this.link('搜索时刻',$r('sys.symbol.magnifyingglass'),'search')
          if (this.draftTotal > 0) {
            this.separator(47)
            this.link('草稿箱（' + this.draftTotal + '）',$r('sys.symbol.notepad'),'drafts')
          }
          if (this.tab === 'chains') {
            this.separator(47)
            this.link('接受邀请',$r('sys.symbol.link'),'invite')
          }
        }.width('100%').backgroundColor(C.surface).borderRadius(16).clip(true)
        if (this.tab !== 'chains') {
          Row() {
            Text('我的链').fontSize(18).fontWeight(FontWeight.Bold).fontColor(C.ink).layoutWeight(1)
            Button('全部').fontSize(14).padding({left: 12,right: 4}).height(44).backgroundColor(Color.Transparent)
              .fontColor(C.accent).onClick(() => Nav.home('chains'))
          }.height(52).width('100%').margin({top: 10})
          Column() {
            if (this.error) {
              Text(this.error.includes('重试') ? this.error : this.error + ' · 重试').fontColor(C.danger)
                .fontSize(14).padding(16).onClick(() => this.refresh())
            } else if (this.busy && !this.chains.length) {
              LoadingProgress().color(C.muted).width(24).height(24).margin(16)
            } else if (!this.chains.length) {
              this.link('创建第一条链',$r('sys.symbol.plus'),'newChain')
            }
            ForEach(this.chains,(c: Shortcut,i: number) => {
              if (i > 0) { this.separator(60) }
              Row({space: 12}) {
                ChainMark({ chainId: c.id, color: c.color || '', icon: c.icon || '', avatarUrl: c.avatarUrl || '', diameter: 32 })
                Text(c.name).fontColor(C.ink).fontSize(15).layoutWeight(1).maxLines(2).textOverflow({overflow: TextOverflow.Ellipsis})
                Text(c.memberCount + ' 人').fontColor(C.muted).fontSize(13)
                SymbolGlyph($r('sys.symbol.chevron_right')).fontSize(13).fontColor([C.subtle])
              }.constraintSize({minHeight: 56}).padding({left: 16,right: 16,top: 8,bottom: 8}).width('100%')
                .accessibilityGroup(true).onClick(() => Nav.open('chain',c.id))
            },(c: Shortcut,i: number) => [i,c.id,c.name,c.icon,c.color,c.avatarUrl,c.memberCount].join('|'))
          }.width('100%').backgroundColor(C.surface).borderRadius(16).clip(true)
        }
      }.padding({left: 16,right: 16,bottom: 24}).width('100%').constraintSize({maxWidth: 480})
    }.width('100%').height('100%').align(Alignment.Top).backgroundColor(C.bg)
  }
}

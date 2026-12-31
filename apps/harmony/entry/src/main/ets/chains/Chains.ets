import { api, C, errorText, Header, Nav, toast } from '../core/Core'
import { iconFile, iconLabel } from '../core/Icons'
import { Chain, invitationToken, inviteTerminal, Joined, Member, moveChain, NewChain, OrderBody, roleTitle, Template } from './ChainModel'
import { ChainMark, MemberMark } from './Identity'

export { SettingsPage } from './Settings'

@Component
export struct ChainsPage {
  @StorageProp('revision') @Watch('reload') revision: number = 0
  @StorageProp('removedChain') @Watch('removeChain') removedChain: string = ''
  @State narrow: boolean = false
  @State wide: boolean = false
  @State items: Chain[] = []
  @State loading: boolean = false
  @State failure: string = ''
  @State sorting: boolean = false
  @State saving: boolean = false
  private original: Chain[] = []
  private serial: number = 0

  aboutToAppear(): void {
    this.reload()
  }

  aboutToDisappear(): void {
    this.serial++
  }

  private removeChain(): void {
    const id = this.removedChain.split(':')[0]
    if (!id) return
    this.serial++
    this.items = this.items.filter((item: Chain) => item.id !== id)
    this.original = this.original.filter((item: Chain) => item.id !== id)
    this.loading = false
    this.sorting = false
  }

  private async reload(): Promise<void> {
    const serial = ++this.serial
    this.sorting = false
    this.loading = true
    this.failure = ''
    try {
      const result = await api.get<Chain[]>('/api/chains')
      if (serial === this.serial) {
        this.items = result
        AppStorage.setOrCreate('chainList',result)
      }
    } catch (e) {
      if (serial === this.serial) this.failure = errorText(e as Error)
    } finally {
      if (serial === this.serial) this.loading = false
    }
  }

  private async saveOrder(): Promise<void> {
    if (this.saving || !this.sorting) return
    this.saving = true
    const order: OrderBody = { chainIds: this.items.map((item: Chain) => item.id) }
    try {
      await api.put<void>('/api/chains/order', order)
      Nav.changed()
    } catch (e) {
      this.items = this.original
      toast(errorText(e as Error))
      this.reload()
    } finally {
      this.saving = false
    }
  }

  @Builder
  private album(item: Chain) {
    if (item.coverUrl) {
      Stack({ alignContent: Alignment.BottomEnd }) {
        Image(item.coverUrl).width('100%').height('100%').objectFit(ImageFit.Cover)
          .backgroundColor(C.quiet).borderRadius(12)
        Stack() {
          ChainMark({ chainId: item.id, color: item.color ?? '', icon: item.icon ?? '',
            avatarUrl: item.avatarUrl ?? '', diameter: 23 })
        }.padding(2).borderRadius(8).backgroundColor(C.surface).margin(3)
      }.width(this.narrow ? 44 : 52).height(this.narrow ? 44 : 52)
    } else {
      ChainMark({ chainId: item.id, color: item.color ?? '', icon: item.icon ?? '',
        avatarUrl: item.avatarUrl ?? '', diameter: this.narrow ? 44 : 48 })
    }
  }

  @Builder
  private itemRow(item: Chain, index: number) {
    Row({ space: this.narrow ? 10 : 12 }) {
      if (!this.sorting) {
        this.album(item)
      }
      Column({ space: 3 }) {
        Text(item.name).fontColor(C.ink).fontSize(16).lineHeight(22).fontWeight(FontWeight.Medium)
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        if (item.description && !this.sorting && !this.narrow) {
          Text(item.description).fontColor(C.muted).fontSize(13).lineHeight(19)
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        Row({ space: 7 }) {
          Text(roleTitle(item.myRole)).fontColor(C.muted).fontSize(12)
          Circle().width(3).height(3).fill(C.subtle)
          Text(item.memberCount + ' 位成员').fontColor(C.muted).fontSize(12)
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
          if (!this.narrow && !this.sorting && item.membersPreview.length) {
            Row() {
              ForEach(item.membersPreview.slice(0, 3), (member: Member, i: number) => {
                MemberMark({ member: member, diameter: 23 }).margin({ left: i > 0 ? -6 : 0 }).zIndex(3 - i)
              }, (member: Member) => member.userId)
            }
          }
        }.width('100%').constraintSize({ minHeight: 20 })
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      if (this.sorting) {
        Row({ space: 4 }) {
          ForEach([-1, 1], (delta: number) => {
            Button({ type: ButtonType.Normal }) {
              SymbolGlyph($r('sys.symbol.chevron_down')).fontSize(13).fontColor([C.ink])
                .rotate({ angle: delta < 0 ? 180 : 0 })
            }.width(40).height(44).borderRadius(12).backgroundColor(C.quiet)
              .enabled(!this.saving && index + delta >= 0 && index + delta < this.items.length)
              .accessibilityText((delta < 0 ? '上移' : '下移') + item.name)
              .onClick(() => { this.items = moveChain(this.items, index, index + delta) })
          })
        }
      } else {
        SymbolGlyph($r('sys.symbol.chevron_right')).fontSize(13).fontColor([C.subtle])
      }
    }.padding({ top: 12, bottom: 12, left: this.narrow ? 12 : 16, right: 12 }).width('100%')
      .backgroundColor(C.surface).borderRadius(16)
      .border({ width: 1, color: C.line }).onClick(() => { if (!this.sorting) Nav.open('chain', item.id) })
  }

  build() {
    Column() {
      Header({
        title: '我的链', back: false, action: this.sorting ? (this.saving ? '保存中' : '保存') : '新建',
        onAction: () => {
          if (this.sorting) this.saveOrder()
          else Nav.open('newChain')
        }
      })
      Row({ space: 4 }) {
        Text(this.sorting ? '调整显示顺序' : this.items.length + ' 条时光链').layoutWeight(1)
          .fontSize(13).fontColor(C.muted)
        if (!this.sorting) {
          Button({ type: ButtonType.Normal }) {
            Row({ space: 5 }) {
              SymbolGlyph($r('sys.symbol.link')).fontSize(18).fontColor([C.accent])
              Text('接受邀请').fontSize(14).fontColor(C.accent).fontWeight(FontWeight.Medium)
            }
          }.height(44).borderRadius(10).padding({ left: 6, right: 6 }).backgroundColor(Color.Transparent)
            .onClick(() => Nav.open('invite'))
        }
        if (this.items.length > 1) {
          if (!this.sorting) {
            Divider().vertical(true).height(14).color(C.line)
          }
          Button(this.sorting ? '取消' : '排序', { type: ButtonType.Normal }).fontColor(C.ink).fontSize(14)
            .height(44).padding({ left: 6, right: 6 }).borderRadius(10).backgroundColor(Color.Transparent)
            .enabled(!this.loading && !this.saving)
            .onClick(() => {
              if (this.sorting) this.items = this.original
              else this.original = this.items.slice()
              this.sorting = !this.sorting
            })
        }
      }.width('100%').padding({ left: this.narrow ? 12 : 16, right: this.narrow ? 6 : 10 })
      if (this.failure) {
        Row({ space: 12 }) {
          Text(this.failure).fontColor(C.danger).fontSize(14).lineHeight(21).layoutWeight(1)
          Button('重试', { type: ButtonType.Normal }).height(44).borderRadius(12).fontSize(14)
            .backgroundColor(C.dangerSoft).fontColor(C.danger).onClick(() => this.reload())
        }.padding({ left: 16, right: 16, bottom: 8 })
      }
      Refresh({ refreshing: $$this.loading }) {
        List({ space: 12 }) {
          if (!this.loading && !this.failure && this.items.length === 0) {
            ListItem() {
              Column({ space: 12 }) {
                Image($rawfile('icons/tpl-daily.svg')).width(52).height(52).objectFit(ImageFit.Contain)
                Text('还没有时光链').fontSize(19).fontWeight(FontWeight.Medium).fontColor(C.ink)
                Text('你可以创建一条链，也可以接受家人的邀请。')
                  .fontSize(15).lineHeight(23).fontColor(C.muted).textAlign(TextAlign.Center)
                Button('创建时光链', { type: ButtonType.Normal }).height(46).borderRadius(12).fontSize(15)
                  .padding({ left: 24, right: 24 }).backgroundColor(C.action).fontColor(C.actionFg)
                  .margin({ top: 8 }).onClick(() => Nav.open('newChain'))
              }.padding({ top: 48, left: 16, right: 16 }).width('100%')
            }
          }
          ForEach(this.items, (item: Chain, index: number) => {
            ListItem() { this.itemRow(item, index) }
          }, (item: Chain, index: number) => [index, item.id, item.name, item.description ?? '', item.myRole,
            item.memberCount, item.color ?? '', item.icon ?? '', item.avatarUrl ?? '', item.coverUrl ?? '',
            item.membersPreview.length].join('|'))
        }.padding({ top: 4, left: this.narrow ? 12 : 16, right: this.narrow ? 12 : 16, bottom: 24 })
          .lanes(this.wide && this.items.length > 1 && !this.sorting ? 2 : 1, 12).width('100%').height('100%')
      }.layoutWeight(1).pullToRefresh(!this.sorting).onRefreshing(() => this.reload())
    }.width('100%').height('100%').backgroundColor(C.bg)
      .onAreaChange((_old: Area, area: Area) => {
        if (Number(area.width) <= 0) return
        this.narrow = Number(area.width) < 330
        this.wide = Number(area.width) >= 720
      })
  }
}

@Component
export struct NewChainPage {
  @State name: string = ''
  @State description: string = ''
  @State templates: Template[] = []
  @State selected: string = 'daily'
  @State saving: boolean = false
  @State loading: boolean = true
  private active: boolean = false

  aboutToAppear(): void {
    this.active = true
    this.loadTemplates()
  }

  aboutToDisappear(): void {
    this.active = false
  }

  private async loadTemplates(): Promise<void> {
    this.loading = true
    try {
      this.templates = await api.get<Template[]>('/api/templates?scope=official')
    } catch (_) {
      this.templates = []
    } finally {
      this.loading = false
    }
  }

  private async create(): Promise<void> {
    if (this.saving) return
    const name = this.name.trim()
    if (!name || name.length > 100) {
      toast('名称请填写 1 到 100 个字')
      return
    }
    const input: NewChain = {
      name: name, description: this.description.trim() || null, visibility: 'private', template: this.selected
    }
    this.saving = true
    try {
      await api.post<Chain>('/api/chains', input)
      toast('已开一条新的链')
      if (this.active && Nav.stack[Nav.stack.length - 1].page === 'newChain') Nav.back(true)
      else Nav.changed()
    } catch (e) {
      toast(errorText(e as Error))
    } finally {
      this.saving = false
    }
  }

  build() {
    Column() {
      Header({ primary: true, title: '新建时光链', action: this.saving ? '创建中' : '创建', onAction: () => this.create() })
      Scroll() {
        Column({ space: 12 }) {
          Text('名称').fontSize(15).fontColor(C.ink).fontWeight(FontWeight.Medium)
          TextInput({ text: this.name, placeholder: '比如，宝宝成长' }).maxLength(100).height(44)
            .fontSize(16).fontColor(C.ink).placeholderColor(C.subtle).backgroundColor(C.surface)
            .border({ color: C.line, width: 1 }).borderRadius(12).onChange((value: string) => { this.name = value })
          Text('描述（选填）').fontSize(15).fontColor(C.ink).fontWeight(FontWeight.Medium).margin({ top: 4 })
          TextArea({ text: this.description, placeholder: '想在这里记下什么？' }).maxLength(2000)
            .fontSize(16).fontColor(C.ink).placeholderColor(C.subtle).backgroundColor(C.surface)
            .height(80).padding(14).borderRadius(12).border({ color: C.line, width: 1 })
            .onChange((value: string) => { this.description = value })
          Column({ space: 4 }) {
            Text('选择模板').fontSize(19).fontWeight(FontWeight.Medium).fontColor(C.ink)
            Text('创建后无法更换模板。').fontSize(13).lineHeight(20).fontColor(C.muted)
          }.alignItems(HorizontalAlign.Start).margin({ top: 12 })
          if (this.loading) {
            LoadingProgress().width(28).height(28).color(C.action).alignSelf(ItemAlign.Center)
          } else if (this.templates.length === 0) {
            Row({ space: 12 }) {
              Text('暂未加载模板，默认使用日常生活。').layoutWeight(1).fontSize(14).lineHeight(21).fontColor(C.ink)
              Button('重试', { type: ButtonType.Normal }).height(44).borderRadius(12).fontSize(14)
                .backgroundColor(C.wash).fontColor(C.accent).onClick(() => this.loadTemplates())
            }.width('100%')
          } else {
            Column() {
              ForEach(this.templates, (item: Template, index: number) => {
                if (index > 0) {
                  Divider().color(C.line)
                }
                Row({ space: 12 }) {
                  if (iconFile(item.icon)) {
                    Image($rawfile('icons/' + iconFile(item.icon))).width(34).height(34).objectFit(ImageFit.Contain)
                      .accessibilityText(iconLabel(item.icon))
                  } else {
                    Text(item.icon).fontColor(C.ink).fontSize(20).width(40).textAlign(TextAlign.Center)
                  }
                  Column({ space: 3 }) {
                    Text(item.name).fontSize(16).fontWeight(FontWeight.Medium).fontColor(C.ink)
                    if (item.description) {
                      Text(item.description).fontSize(13).lineHeight(20).fontColor(C.muted)
                    }
                  }.layoutWeight(1).alignItems(HorizontalAlign.Start)
                  if (this.selected === item.key) {
                    SymbolGlyph($r('sys.symbol.checkmark')).fontSize(20).fontColor([C.accent])
                  } else {
                    Circle().width(18).height(18).fill(Color.Transparent).stroke(C.line).strokeWidth(1.5)
                  }
                }.width('100%').padding({ left: 16, right: 16, top: 12, bottom: 12 }).backgroundColor(this.selected === item.key ? C.wash : C.surface)
                  .accessibilityText(item.name + (this.selected === item.key ? '，已选择' : ''))
                  .onClick(() => { this.selected = item.key })
              }, (item: Template) => item.key)
            }.width('100%').backgroundColor(C.surface).borderRadius(16).clip(true)
              .border({ color: C.line, width: 1 })
          }
        }.width('100%').constraintSize({ maxWidth: 640 }).padding(16).alignItems(HorizontalAlign.Start).enabled(!this.saving)
      }.layoutWeight(1).width('100%').align(Alignment.Top)
    }.height('100%').width('100%').backgroundColor(C.bg)
  }
}

@Component
export struct InvitePage {
  @Prop @Watch('reset') routeId: string
  @State input: string = ''
  @State joining: boolean = false
  @State failure: string = ''
  @State terminal: boolean = false
  @State result: Joined | undefined = undefined

  aboutToAppear(): void {
    this.reset()
  }

  private reset(): void {
    this.input = this.routeId
    this.terminal = false
    this.failure = ''
    this.result = undefined
  }

  private async accept(): Promise<void> {
    const token = invitationToken(this.input)
    if (!token) {
      this.failure = '请粘贴完整的邀请链接'
      return
    }
    if (this.joining || this.terminal) return
    this.joining = true
    this.failure = ''
    try {
      const joined = await api.post<Joined>('/api/invites/' + token + '/accept')
      if (token === invitationToken(this.input)) this.result = joined
      Nav.changed()
    } catch (e) {
      if (token !== invitationToken(this.input)) return
      const error = e as Error
      this.terminal = inviteTerminal(error.message)
      this.failure = errorText(error)
    } finally {
      this.joining = false
    }
  }

  build() {
    Column() {
      Header({ title: '加入时光链' })
      Scroll() {
        Column({ space: 12 }) {
          Stack() {
            SymbolGlyph(this.result ? $r('sys.symbol.checkmark') : $r('sys.symbol.link')).fontSize(21).fontColor([C.accent])
          }.width(44).height(44).borderRadius(14).backgroundColor(C.wash).margin({ top: 20, bottom: 4 })
          if (this.result) {
            Text(this.result.alreadyMember ? '你已经是这条链的成员' : '已加入时光链')
              .fontColor(C.ink).fontWeight(FontWeight.Medium).fontSize(19).textAlign(TextAlign.Center)
            Text('你在这条链的身份是' + roleTitle(this.result.role)).fontColor(C.muted).fontSize(15).lineHeight(23)
            Button('打开这条链', { type: ButtonType.Normal }).width('100%').height(44).fontSize(16)
              .backgroundColor(C.action).fontColor(C.actionFg).borderRadius(12).margin({ top: 8 })
              .onClick(() => {
                const id = this.result?.chainId
                if (!id) return
                Nav.replace('chain', id)
              })
          } else {
            Text(this.routeId ? '收到一份邀请' : '通过邀请链接加入').fontColor(C.ink).fontWeight(FontWeight.Medium)
              .fontSize(19).textAlign(TextAlign.Center)
            Text('接受邀请后，你可以在「我的链」里找到它。').fontSize(15).lineHeight(23)
              .textAlign(TextAlign.Center).fontColor(C.muted)
            if (!this.routeId) {
              TextInput({ text: this.input, placeholder: '粘贴家人发来的邀请链接' })
                .fontSize(15).fontColor(C.ink).placeholderColor(C.subtle).backgroundColor(C.surface)
                .border({ color: C.line, width: 1 }).height(44).borderRadius(12).margin({ top: 8 })
                .enabled(!this.joining)
                .onChange((text: string) => {
                  this.input = text
                  this.failure = ''
                  this.terminal = false
                })
            }
            if (this.failure) {
              Text(this.failure).width('100%').fontSize(14).lineHeight(21).fontColor(C.danger)
                .backgroundColor(C.dangerSoft).padding(12).borderRadius(12)
            }
            Button(this.joining ? '加入中…' : '接受邀请', { type: ButtonType.Normal })
              .enabled(!this.joining && !this.terminal).fontSize(16).borderRadius(12)
              .backgroundColor(C.action).fontColor(C.actionFg).height(44).width('100%')
              .onClick(() => this.accept())
          }
        }.width('100%').constraintSize({ maxWidth: 520 }).padding(16)
      }.layoutWeight(1).width('100%').align(Alignment.Top)
    }.height('100%').width('100%').backgroundColor(C.bg)
  }
}

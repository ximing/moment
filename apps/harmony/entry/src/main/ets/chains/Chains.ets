import { api, C, errorText, Header, Nav, toast } from '../core/Core'
import { iconFile, iconLabel } from '../core/Icons'
import { Chain, invitationToken, inviteTerminal, Joined, Member, moveChain, NewChain, OrderBody, roleTitle, Template } from './ChainModel'
import { ChainMark, MemberMark } from './Identity'

export { SettingsPage } from './Settings'

@Component
export struct ChainsPage {
  @StorageProp('revision') @Watch('reload') revision: number = 0
  @StorageProp('removedChain') @Watch('removeChain') removedChain: string = ''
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
  private itemRow(item: Chain, index: number) {
    Row({ space: 12 }) {
      ChainMark({ chainId: item.id, color: item.color ?? '', icon: item.icon ?? '', avatarUrl: item.avatarUrl ?? '' })
      Column({ space: 4 }) {
        Text(item.name).fontColor(C.ink).fontSize(17).fontWeight(FontWeight.Medium)
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(roleTitle(item.myRole) + ' · ' + item.memberCount + ' 人').fontColor(C.muted).fontSize(13)
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      if (this.sorting) {
        Row() {
          ForEach([-1, 1], (delta: number) => {
            Button(delta < 0 ? '↑' : '↓').fontSize(20).fontColor(C.ink).backgroundColor(C.secondaryBg)
              .width(44).height(44).enabled(!this.saving && index + delta >= 0 && index + delta < this.items.length)
              .accessibilityText((delta < 0 ? '上移' : '下移') + item.name)
              .onClick(() => { this.items = moveChain(this.items, index, index + delta) })
          })
        }
      } else {
        Row() {
          ForEach(item.membersPreview.slice(0, 3), (member: Member, i: number) => {
            MemberMark({ member: member, diameter: 28 }).margin({ left: i > 0 ? -8 : 0 }).zIndex(3 - i)
          }, (member: Member) => member.userId)
        }
      }
    }.padding(12).width('100%').backgroundColor(C.surface).borderRadius(16)
    .onClick(() => { if (!this.sorting) Nav.open('chain', item.id) })
  }

  build() {
    Column() {
      Header({
        title: '我的链', back: false, action: this.sorting ? (this.saving ? '保存中' : '保存') : '＋ 新建',
        onAction: () => {
          if (this.sorting) this.saveOrder()
          else Nav.open('newChain')
        }
      })
      Row({ space: 8 }) {
        Text(this.sorting ? '调整显示顺序' : this.items.length + ' 条时光链').layoutWeight(1)
          .fontSize(13).fontColor(C.muted)
        if (!this.sorting) {
          Button('接受邀请').fontColor(C.tag).fontSize(14).backgroundColor(Color.Transparent)
            .height(44).padding({ left: 6, right: 6 }).onClick(() => Nav.open('invite'))
        }
        if (this.items.length > 1) {
          Button(this.sorting ? '取消' : '排序').fontColor(C.ink).fontSize(14).backgroundColor(Color.Transparent)
            .height(44).padding({ left: 6, right: 6 }).enabled(!this.loading && !this.saving)
            .onClick(() => {
              if (this.sorting) this.items = this.original
              else this.original = this.items.slice()
              this.sorting = !this.sorting
            })
        }
      }.width('100%').padding({ left: 18, right: 12 })
      if (this.failure) {
        Row() {
          Text(this.failure).fontColor(C.danger).fontSize(14).layoutWeight(1)
          Button('重试').height(44).fontSize(14).backgroundColor(C.secondaryBg).fontColor(C.ink)
            .onClick(() => this.reload())
        }.padding(16)
      }
      Refresh({ refreshing: $$this.loading }) {
        List({ space: 10 }) {
          if (!this.loading && !this.failure && this.items.length === 0) {
            ListItem() {
              Column({ space: 12 }) {
                Text('还没有时光链').fontSize(19).fontWeight(FontWeight.Medium).fontColor(C.ink)
                Text('开一条新的链，或通过家人发来的邀请加入。')
                  .fontSize(14).fontColor(C.muted).textAlign(TextAlign.Center)
                Button('开一条新的链').height(44).backgroundColor(C.action).fontColor(C.actionFg)
                  .onClick(() => Nav.open('newChain'))
              }.padding({ top: 64, left: 16, right: 16 }).width('100%')
            }
          }
          ForEach(this.items, (item: Chain, index: number) => {
            ListItem() { this.itemRow(item, index) }
          }, (item: Chain, index: number) => index + ':' + JSON.stringify(item))
        }.padding({ top: 6, left: 14, right: 14, bottom: 24 }).width('100%').height('100%')
      }.layoutWeight(1).pullToRefresh(!this.sorting).onRefreshing(() => this.reload())
    }.width('100%').height('100%').backgroundColor(C.bg)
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
      Header({ title: '新的链', action: this.saving ? '创建中' : '创建', onAction: () => this.create() })
      Scroll() {
        Column({ space: 12 }) {
          Text('模板选定后不可更改').fontSize(13).fontColor(C.muted)
          if (this.loading) {
            LoadingProgress().width(28).height(28).color(C.action)
          } else if (this.templates.length === 0) {
            Row() {
              Text('暂未加载模板，默认使用日常生活').layoutWeight(1).fontSize(14).fontColor(C.ink)
              Button('重试').height(44).backgroundColor(C.secondaryBg).fontColor(C.ink)
                .onClick(() => this.loadTemplates())
            }
          } else {
            ForEach(this.templates, (item: Template) => {
              Row({ space: 14 }) {
                if (iconFile(item.icon)) {
                  Image($rawfile('icons/' + iconFile(item.icon))).width(36).height(36).objectFit(ImageFit.Contain)
                    .accessibilityText(iconLabel(item.icon))
                } else {
                  Text(item.icon).fontColor(C.ink).fontSize(20).constraintSize({ maxWidth: 60 })
                }
                Column({ space: 4 }) {
                  Text(item.name).fontSize(16).fontWeight(FontWeight.Medium).fontColor(C.ink)
                  if (item.description) {
                    Text(item.description).fontSize(13).fontColor(C.muted)
                  }
                }.layoutWeight(1).alignItems(HorizontalAlign.Start)
                if (this.selected === item.key) {
                  Text('✓').fontSize(18).fontWeight(FontWeight.Bold).fontColor(C.selectFg)
                    .width(26).height(26).textAlign(TextAlign.Center).borderRadius(13).backgroundColor(C.select)
                }
              }.width('100%').padding(14).backgroundColor(C.surface).borderRadius(14)
              .border({ color: this.selected === item.key ? C.action : Color.Transparent, width: 1.5 })
              .accessibilityText(item.name + (this.selected === item.key ? '，已选择' : ''))
              .onClick(() => { this.selected = item.key })
            }, (item: Template) => item.key)
          }
          Text('名称').fontSize(15).fontColor(C.ink).fontWeight(FontWeight.Medium).margin({ top: 8 })
          TextInput({ text: this.name, placeholder: '比如，宝宝成长' }).maxLength(100).height(48)
            .fontColor(C.ink).backgroundColor(C.surface).borderRadius(12).onChange((value: string) => { this.name = value })
          Text('描述（可选）').fontSize(15).fontColor(C.ink).fontWeight(FontWeight.Medium)
          TextArea({ text: this.description, placeholder: '一句话介绍这条链' }).maxLength(2000)
            .fontColor(C.ink).backgroundColor(C.surface).borderRadius(12).height(100)
            .onChange((value: string) => { this.description = value })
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
        Column({ space: 16 }) {
          if (this.result) {
            Text(this.result.alreadyMember ? '你已经是这条链的成员' : '已成功加入！')
              .fontColor(C.tag).fontWeight(FontWeight.Medium).fontSize(22)
            Text('你在这条链的身份是' + roleTitle(this.result.role)).fontColor(C.muted).fontSize(15)
            Button('打开这条链').width('100%').height(48).backgroundColor(C.action).fontColor(C.actionFg)
              .onClick(() => {
                const id = this.result?.chainId
                if (!id) return
                Nav.replace('chain', id)
              })
          } else {
            Text('接受邀请后，这条链将出现在「我的链」中。').fontSize(15).fontColor(C.muted)
            if (!this.routeId) {
              TextInput({ text: this.input, placeholder: '粘贴家人发来的邀请链接' })
                .fontColor(C.ink).backgroundColor(C.surface).height(48).borderRadius(12)
                .enabled(!this.joining)
                .onChange((text: string) => {
                  this.input = text
                  this.failure = ''
                  this.terminal = false
                })
            }
            if (this.failure) {
              Text(this.failure).fontSize(14).fontColor(C.danger)
            }
            Button(this.joining ? '加入中…' : '接受邀请').enabled(!this.joining && !this.terminal)
              .backgroundColor(C.action).fontColor(C.actionFg).height(48).width('100%')
              .onClick(() => this.accept())
          }
        }.width('100%').constraintSize({ maxWidth: 520 }).padding(24)
      }.layoutWeight(1).width('100%').align(Alignment.Top)
    }.height('100%').width('100%').backgroundColor(C.bg)
  }
}

import { common } from '@kit.AbilityKit'
import { cancelSignIn, openSignIn, pendingVerifier } from '../core/UnifiedLogin'
import { browserCode } from '../core/LoginAttempt'
import { StoreUpdate } from '../core/Update'
import { bundleManager, ConfigurationConstant } from '@kit.AbilityKit'
import { preferences } from '@kit.ArkData'
import { updateManager } from '@kit.StoreKit'
import { api, C, confirmAction, context, errorText, Header, Nav, toast } from '../core/Core'
import { Layout } from '../core/Model'
import { Profile } from '../core/Session'
import { pickImage } from '../compose/Upload'
import { cards } from '../widget/Widget'
import { push, PushSetting } from '../push/Push'
import { draftCount, hasDraft } from '../compose/Bridge'

const modes: string[] = ['跟随系统','浅色','深色']
const themeChoices: ConfigurationConstant.ColorMode[] = [
  ConfigurationConstant.ColorMode.COLOR_MODE_NOT_SET,
  ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT,
  ConfigurationConstant.ColorMode.COLOR_MODE_DARK
]

export function theme(choice?: number): void {
  try {
    const pref = preferences.getPreferencesSync(context(),{ name: 'appearance' })
    const selected = choice === undefined ? Number(pref.getSync('mode',0)) : choice
    context().getApplicationContext().setColorMode(themeChoices[selected])
    AppStorage.setOrCreate('theme',selected)
    if (choice !== undefined) {
      pref.putSync('mode',choice)
      pref.flush().catch(() => toast('主题偏好未保存'))
    }
  } catch { if (choice !== undefined) toast('暂时无法切换主题') }
}

function version(): string {
  try {
    return bundleManager.getBundleInfoForSelfSync(bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT).versionName
  } catch { return '' }
}

export const market = new StoreUpdate(async (): Promise<boolean> => {
  const info = await updateManager.checkAppUpdate(context())
  return info.updateAvailable === updateManager.UpdateAvailableCode.LATER_VERSION_EXIST
},async (): Promise<boolean> => {
  if (AppStorage.get<boolean>('foreground') === false) return false
  const result = await updateManager.showUpdateDialog(context())
  return result === updateManager.ShowUpdateResultCode.SHOW_DIALOG_SUCCESS
},(state: string) => { AppStorage.setOrCreate('updateState',state) })

export async function checkUpdate(manual: boolean): Promise<void> {
  try {
    await market.check(manual)
    if (manual && market.phase === 'idle') toast('已是最新版本')
  } catch { if (manual) toast('暂时无法通过应用市场检查更新') }
}

@Component
struct Field {
  @Prop label: string = ''
  @Link value: string
  @Prop password: boolean = false
  @Prop mail: boolean = false
  @State focused: boolean = false

  build() {
    Column({space: 7}) {
      Text(this.label).fontSize(14).fontWeight(FontWeight.Medium).fontColor(C.ink).width('100%')
      Row({space: 9}) {
        SymbolGlyph(this.password ? $r('sys.symbol.lock') : this.mail ? $r('sys.symbol.envelope') : $r('sys.symbol.person'))
          .fontSize(18).fontColor([this.focused ? C.accent : C.muted])
        TextInput({ text: this.value, placeholder: this.mail ? '请输入邮箱地址' :
          this.password ? '请输入密码' : '请输入昵称' }).height(44).layoutWeight(1)
          .fontColor(C.ink).fontSize(15).placeholderColor(C.muted)
          .type(this.password ? InputType.Password : this.mail ? InputType.Email : InputType.Normal)
          .backgroundColor(Color.Transparent).padding({left: 0,right: 12}).caretColor(C.action)
          .maxLength(this.password ? 72 : this.mail ? 255 : 50).accessibilityText(this.label)
          .onFocus(() => { this.focused = true }).onBlur(() => { this.focused = false })
          .onChange((v: string) => { this.value = v })
      }.width('100%').height(46).padding({left: 14}).borderRadius(14).backgroundColor(C.fieldBg)
        .border({width: 1,color: this.focused ? C.action : Color.Transparent})
    }.width('100%')
  }
}

@Component
export struct Login {
  @Prop layout: Layout = new Layout(360,false)
  @State email: string = ''
  @State nickname: string = ''
  @State password: string = ''
  @Link @Watch('switchMode') registering: boolean
  @Link busy: boolean
  @StorageProp('composeIncoming') composeRequest: number = 0
  private switchMode(): void {
    this.password = ''
    this.problem = ''
  }
  @State problem: string = ''
  @StorageProp('incoming') incoming: string = ''

  @StorageLink('oidc.return') @Watch('receiveSignIn') callback: string = ''
  @State private pending: boolean = false
  @State private pin: string = ''
  @State private linking: boolean = false
  @State private linkPassword: string = ''

  aboutToAppear(): void {
    try {
      this.pending = !!pendingVerifier()
      this.receiveSignIn()
    } catch (err) { this.problem = (err as Error).message }
  }

  private resetSignIn(): void {
    if (this.busy) return
    try { cancelSignIn() } catch (err) { this.problem = (err as Error).message; return }
    this.pin = ''
    this.pending = false
    this.problem = ''
    this.linking = false
    this.linkPassword = ''
  }

  private enterPin(value: string): void {
    if (this.busy || !this.pending) return
    this.pin = value.replace(/[^0-9]/g, '')
    if (this.pin.length === 8) this.unified(this.pin)
  }

  private receiveSignIn(): void {
    if (!this.callback || this.busy) return
    const code = browserCode(this.callback)
    this.callback = ''
    // Only the user's confirmation button may submit the existing account password.
    if (!this.pending || this.linking) return
    if (!code) {
      this.resetSignIn()
      this.problem = '统一登录未完成，请重试'
      return
    }
    this.pin = code
    this.unified(code)
  }

  private async unified(code: string): Promise<void> {
    if (this.busy || this.registering) return
    this.busy = true
    this.problem = ''
    this.password = ''
    try {
      if (!code) {
        await openSignIn(this.getUIContext().getHostContext() as common.UIAbilityContext)
        this.pending = true
      } else {
        const verifier = pendingVerifier()
        if (!verifier) {
          this.pending = false
          this.problem = '登录请求已过期，请重新登录'
          return
        }
        await api.exchangeSignIn(code, verifier, this.linking ? this.linkPassword : '')
        try { cancelSignIn() } catch { /* The server has already consumed this code. */ }
        this.pending = false
        this.pin = ''
      }
    } catch (err) {
      if ((err as Error).message === 'OIDC_LINK_REQUIRED') {
        this.linking = true
        return
      }
      if (this.linking) {
        this.linkPassword = ''
        this.linking = false
        this.pending = false
        try { cancelSignIn() } catch {}
        this.problem = '未能确认原账号，请重新登录并核对原时刻密码'
        return
      }
      this.problem = code ? '登录码无效、已过期或连接失败，请重新登录' : (err as Error).message
    } finally {
      this.busy = false
      this.receiveSignIn()
    }
  }

  private async submit(): Promise<void> {
    if (this.busy) return
    if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(this.email.trim())) { this.problem = '请输入有效的邮箱'; return }
    if (!this.password) { this.problem = '请输入密码'; return }
    if (this.registering && !this.nickname.trim()) { this.problem = '请输入昵称'; return }
    if (this.registering && this.password.length < 8) { this.problem = '密码至少需要 8 位'; return }
    this.busy = true
    this.problem = ''
    try { await api.login(this.email,this.password,this.registering ? this.nickname : undefined) }
    catch (e) { this.problem = errorText(e as Error) }
    finally { this.busy = false }
  }

  @Builder
  brand(tall: boolean) {
    Stack({alignContent: Alignment.TopStart}) {
      Image(tall ? $r('app.media.cover_lake') : $r('app.media.landscape'))
        .width('100%').height('100%').objectFit(ImageFit.Cover)
      Column({space: 4}) {
        Text('时刻').fontColor(C.ink).fontSize(tall ? 32 : 25).letterSpacing(2).fontWeight(FontWeight.Bold)
        Text('MOMENT').fontColor(C.accent).fontSize(tall ? 12 : 10).letterSpacing(tall ? 3 : 2)
          .fontWeight(FontWeight.Medium)
      }.alignItems(HorizontalAlign.Start).margin({left: tall ? 32 : 20,top: tall ? 36 : 21})
    }.width('100%').height('100%').backgroundColor(C.wash)
  }

  @Builder
  form() {
    Column({space: 16}) {
      Text(this.registering ? '注册时刻' : '欢迎回来').fontSize(23).fontWeight(FontWeight.Bold)
        .fontColor(C.ink).width('100%').margin({bottom: 4})
      if (this.composeRequest || this.incoming) {
        Text(this.composeRequest ? '登录后将自动打开新建页面，内容不会自动发布' : '登录后继续打开链接')
          .fontSize(13).fontColor(C.accent).width('100%')
      }
      if (this.pending) {
        if (this.linking) {
          Text('已有同邮箱的时刻账号。首次关联需确认原时刻密码，之后可直接使用统一账号登录。')
            .fontSize(14).fontColor(C.muted)
          Field({label: '原时刻密码',value: $linkPassword,password: true})
        } else {
          Text('登录后请从浏览器返回时刻。无法跳转时，请在 90 秒内输入登录码。').fontSize(14).fontColor(C.muted)
          TextInput({ text: this.pin, placeholder: '8 位登录码' }).type(InputType.Number).maxLength(8)
            .height(46).fontSize(15).backgroundColor(C.fieldBg).fontColor(C.ink)
            .enabled(!this.busy).onChange((value: string) => this.enterPin(value))
        }
        if (this.problem) { Text(this.problem).fontSize(13).fontColor(C.danger).width('100%') }
        Button(this.linking ? '确认关联并登录' : '完成登录').width('100%').height(46)
          .backgroundColor(C.action).fontColor(C.actionFg).enabled(this.pin.length === 8 && (!this.linking || !!this.linkPassword))
          .onClick(() => this.unified(this.pin))
        Button('返回登录页').fontColor(C.accent).backgroundColor(Color.Transparent).onClick(() => this.resetSignIn())
      } else {
        if (!this.registering) {
          Button('使用统一账号登录').width('100%').height(46).fontSize(16).fontWeight(FontWeight.Medium)
            .backgroundColor(C.action).fontColor(C.actionFg).onClick(() => this.unified(''))
        }
        if (this.registering) { Field({label: '昵称',value: $nickname}) }
        Field({label: '邮箱',value: $email,mail: true})
        Field({label: this.registering ? '密码（8–72 位）' : '密码',value: $password,password: true})
        if (this.problem) { Text(this.problem).fontSize(13).fontColor(C.danger).width('100%') }
        Column({space: 4}) {
          Button(this.busy ? '请稍候…' : this.registering ? '注册' : '邮箱登录')
            .width('100%').height(46).fontSize(16).fontWeight(FontWeight.Medium)
            .backgroundColor(this.registering ? C.action : C.fieldBg).fontColor(this.registering ? C.actionFg : C.accent).onClick(() => this.submit())
          Button(this.registering ? '已有账号？登录' : '没有账号？注册').fontSize(14).height(44)
            .backgroundColor(Color.Transparent).fontColor(C.accent)
            .onClick(() => { this.registering = !this.registering })
        }.margin({top: 6})
      }
    }.width('100%').constraintSize({maxWidth: 336}).enabled(!this.busy)
  }

  build() {
    if (this.layout.upper > 0) {
      Column() {
        Stack() { this.brand(false) }.height(this.layout.upper).width('100%')
        Scroll() {
          Column() { this.form() }.width('100%').padding(20)
        }.layoutWeight(1).width('100%').margin({top: this.layout.gap})
      }.width('100%').height('100%').backgroundColor(C.surface)
    } else if (this.layout.gap > 1 || this.layout.left + this.layout.right + this.layout.rail >= 760) {
      Row() {
        Stack() { this.brand(true) }.height('100%')
          .width(this.layout.gap > 1 ? this.layout.left + this.layout.rail : '44%')
        Scroll() {
          Column() { this.form() }.width('100%').padding({left: 24,right: 24,top: 28,bottom: 16})
        }.height('100%').layoutWeight(1).margin({left: this.layout.gap > 1 ? this.layout.gap : 0})
          .scrollBar(BarState.Off)
      }.width(this.layout.gap > 1 ? '100%' : '90%').height('90%')
        .constraintSize({maxWidth: this.layout.gap > 1 ? '100%' : 880,maxHeight: 546})
        .backgroundColor(C.surface).borderRadius(this.layout.gap > 1 ? 0 : 24).clip(true)
    } else {
      Scroll() {
        Column({space: 26}) {
          Stack() { this.brand(false) }.width('100%').aspectRatio(2.45).borderRadius(18).clip(true)
          this.form()
        }.width('100%').constraintSize({maxWidth: 384}).padding({left: 24,right: 24,top: 24,bottom: 12})
      }.height('100%').width('100%').backgroundColor(C.surface).scrollBar(BarState.Off)
    }
  }
}

@Component
export struct Account {
  @Prop page: string = 'me'
  @State previews: boolean = cards.preview()
  @StorageProp('draftRevision') @Watch('syncDraft') draftRevision: number = 0
  @State draftTotal: number = draftCount()
  private syncDraft(): void { this.draftTotal = draftCount() }

  private async togglePreview(): Promise<void> {
    if (this.previews && !await confirmAction('在桌面隐藏卡片内容？',
      '隐藏后桌面卡片只显示记录类型，不再直接展示正文、图片或直达详情。可随时在这里重新开启。','隐藏')) return
    if (cards.setPreview(!this.previews)) this.previews = !this.previews
  }

  @StorageProp('profile') user: Profile = { id: '', nickname: '', email: '', avatarUrl: null }
  @StorageProp('theme') mode: number = 0
  @StorageProp('updateState') updateState: string = 'idle'
  private installed: string = version()

  private updateLabel(): string {
    if (this.updateState === 'checking') return '正在检查…'
    if (this.updateState === 'opening') return '正在打开应用市场…'
    return this.updateState === 'idle' ? this.installed : '有新版本'
  }
  @State nickname: string = ''
  @State profileProblem: string = ''
  @State old: string = ''
  @State next: string = ''
  @State again: string = ''
  @State busy: boolean = false

  aboutToAppear(): void { this.nickname = this.user.nickname }

  private async save(kind: string): Promise<void> {
    if (this.busy) return
    this.busy = true
    this.profileProblem = ''
    const version = api.epoch
    try {
      const body: Record<string,string | null> = {}
      if (kind === 'pick') {
        const id = await pickImage()
        if (!id || version !== api.epoch) return
        body.avatarMediaId = id
      } else if (kind === 'clear') {
        if (!await confirmAction('去掉头像','将改用昵称的首字。','去掉')) return
        body.avatarMediaId = null
      } else {
        if (!this.nickname.trim()) { toast('请输入昵称'); return }
        body.nickname = this.nickname.trim()
      }
      if (version !== api.epoch) return
      api.update(await api.patch<Profile>('/api/auth/me',body))
      Nav.changed()
      toast('资料已更新')
    } catch (e) {
      if (version === api.epoch) this.profileProblem = errorText(e as Error)
    }
    finally { this.busy = false }
  }

  private async password(): Promise<void> {
    if (!this.old) { toast('请输入旧密码'); return }
    if (this.next.length < 8) { toast('新密码至少需要 8 位'); return }
    if (this.next !== this.again) { toast('两次输入的新密码不一致'); return }
    if (hasDraft(undefined, true) && !await confirmAction('修改密码并退出？','这台设备上的草稿将清除，请先保存需要的内容。','继续')) return
    this.busy = true
    try {
      const body: Record<string,string> = { 'oldPassword': this.old, 'newPassword': this.next }
      await api.post<void>('/api/auth/change-password',body)
      const prompt = this.getUIContext().getPromptAction()
      api.clear(true)
      await prompt.showDialog({
        title: '密码已修改', message: '所有设备已退出登录，请用新密码重新登录。',
        buttons: [{ text: '好', color: C.tag }]
      }).catch(() => toast('密码已修改，请重新登录'))
    } catch (e) { toast(errorText(e as Error)) }
    finally { this.busy = false }
  }

  private async signOut(): Promise<void> {
    if (await confirmAction('退出登录',hasDraft(undefined, true) ? '退出后将清除这台设备上的未发布草稿。' : '下次使用时刻时需要重新登录。','退出')) {
      const epoch = api.epoch
      await push.disable()
      try { if (epoch === api.epoch) api.logout() } catch (e) { toast(errorText(e as Error)) }
    }
  }

  @Builder
  avatar(size: number) {
    if (this.user.avatarUrl) {
      Image(this.user.avatarUrl).objectFit(ImageFit.Cover).width(size).height(size).borderRadius(size/2)
    } else {
      Text(Array.from(this.user.nickname)[0] || '我').fontSize(size * 0.4).fontWeight(FontWeight.Bold)
        .fontColor(C.accent).backgroundColor(C.wash).textAlign(TextAlign.Center)
        .width(size).height(size).borderRadius(size/2)
    }
  }

  @Builder
  setting(icon: Resource, label: string, note: string, action: () => void) {
    Row({space: 10}) {
      SymbolGlyph(icon).fontSize(19).fontColor([C.muted])
      Text(label).fontColor(C.ink).fontSize(15).layoutWeight(1)
      if (this.page === 'theme') {
        if (note) {
          SymbolGlyph($r('sys.symbol.checkmark')).fontSize(18).fontWeight(FontWeight.Medium).fontColor([C.accent])
        }
      } else {
        if (note) {
          Text(note).fontColor(C.muted).fontSize(13).constraintSize({maxWidth: '42%'})
            .maxLines(2).textOverflow({overflow: TextOverflow.Ellipsis})
        }
        SymbolGlyph($r('sys.symbol.chevron_right')).fontSize(13).fontColor([C.subtle])
      }
    }.padding({left: 16,right: 14,top: 8,bottom: 8}).constraintSize({minHeight: 52}).width('100%')
      .accessibilityGroup(true).accessibilityText(label + ' ' + note).onClick(action)
  }

  @Builder
  rule() {
    Row() { Divider().strokeWidth(0.5).color(C.line) }.padding({left: 45,right: 16}).width('100%')
  }

  build() {
    Column() {
      Header({title: this.page === 'me' ? '我' : this.page === 'profile' ? '资料' : this.page === 'theme' ? '主题' : '修改密码',
        back: this.page !== 'me'})
      Scroll() {
        Column({space: this.page === 'me' ? 12 : 18}) {
          if (this.page === 'me') {
            Row({space: 14}) {
              this.avatar(52)
              Column({space: 5}) {
                Text(this.user.nickname).fontSize(19).fontWeight(FontWeight.Bold).fontColor(C.ink)
                  .maxLines(2).textOverflow({overflow: TextOverflow.Ellipsis})
                Text(this.user.email).fontSize(13).fontColor(C.muted).maxLines(1).textOverflow({overflow: TextOverflow.Ellipsis})
              }.alignItems(HorizontalAlign.Start).layoutWeight(1)
              SymbolGlyph($r('sys.symbol.chevron_right')).fontSize(14).fontColor([C.subtle])
            }.width('100%').padding(16).borderRadius(16).backgroundColor(C.surface)
              .accessibilityGroup(true).accessibilityText('编辑资料，' + this.user.nickname)
              .onClick(() => Nav.open('profile'))
            if (this.draftTotal > 0) {
              Column() {
                this.setting($r('sys.symbol.notepad'),'草稿箱',this.draftTotal + ' 份草稿',() => Nav.open('drafts'))
              }.width('100%').borderRadius(16).backgroundColor(C.surface)
            }
            Column() {
              this.setting($r('sys.symbol.circle_lefthalf_inset_filled'),'主题',modes[this.mode],() => Nav.open('theme'))
              this.rule()
              this.setting($r('sys.symbol.lock'),'修改密码','',() => Nav.open('password'))
              this.rule()
              this.setting($r('sys.symbol.arrow_down_circle'),'检查更新',this.updateLabel(),() => { checkUpdate(true) })
            }.width('100%').borderRadius(16).backgroundColor(C.surface)
            Column() {
              this.setting($r('sys.symbol.rectangle_grid_2x1'),'桌面卡片内容',this.previews ? '显示' : '隐藏',() => { this.togglePreview() })
              this.rule()
              PushSetting()
            }.width('100%').borderRadius(16).backgroundColor(C.surface)
            Button('退出登录').height(48).width('100%').fontSize(15).borderRadius(16)
              .backgroundColor(C.surface).fontColor(C.danger).onClick(() => this.signOut())
          } else if (this.page === 'theme') {
            Column() {
              ForEach(modes,(name: string,i: number) => {
                if (i > 0) { this.rule() }
                this.setting(i === 0 ? $r('sys.symbol.circle_lefthalf_inset_filled') :
                  i === 1 ? $r('sys.symbol.sun_max') : $r('sys.symbol.moon'),name,this.mode === i ? '已选择' : '',() => theme(i))
              })
            }.width('100%').backgroundColor(C.surface).borderRadius(16)
          } else if (this.page === 'profile') {
            Column() {
              Stack() { this.avatar(74) }.accessibilityText('更换头像').onClick(() => this.save('pick'))
              Button('更换头像').height(44).backgroundColor(Color.Transparent).fontColor(C.accent).onClick(() => this.save('pick'))
              if (this.user.avatarUrl) {
                Button('去掉头像').height(44).backgroundColor(Color.Transparent).fontColor(C.danger).onClick(() => this.save('clear'))
              }
            }
            if (this.profileProblem) {
              Text(this.profileProblem).width('100%').fontColor(C.danger).fontSize(14).padding(12)
                .backgroundColor(C.dangerSoft).borderRadius(12)
            }
            Field({ label: '昵称', value: $nickname })
            Button(this.busy ? '保存中…' : '保存昵称').width('100%').height(46).fontSize(16).backgroundColor(C.action)
              .fontColor(C.actionFg).onClick(() => this.save('nickname'))
          } else {
            Field({ label: '旧密码', value: $old, password: true })
            Field({ label: '新密码（8–72 位）', value: $next, password: true })
            Field({ label: '确认新密码', value: $again, password: true })
            Text('修改后所有设备都需要重新登录。').fontSize(14).fontColor(C.muted)
            Button(this.busy ? '保存中…' : '修改密码').width('100%').height(46).fontSize(16).backgroundColor(C.action)
              .fontColor(C.actionFg).onClick(() => this.password())
          }
        }.padding({left: 16,right: 16,top: this.page === 'me' ? 4 : 16,bottom: 18}).width('100%').constraintSize({maxWidth: 520}).enabled(!this.busy)
      }.align(Alignment.Top).width('100%').layoutWeight(1)
    }.width('100%').height('100%')
  }
}

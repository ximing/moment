import { StoreUpdate } from '../core/Update'
import { bundleManager, ConfigurationConstant } from '@kit.AbilityKit'
import { preferences } from '@kit.ArkData'
import { updateManager } from '@kit.StoreKit'
import { api, C, confirmAction, context, errorText, Header, Nav, toast } from '../core/Core'
import { Profile } from '../core/Session'
import { pickImage } from '../compose/Upload'
import { cards } from '../widget/Widget'
import { push, PushSetting } from '../push/Push'
import { hasDraft, openDraft } from '../compose/Bridge'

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
  build() {
    Column({space: 7}) {
      Text(this.label).fontSize(14).fontColor(C.muted).width('100%')
      TextInput({ text: this.value }).height(50).fontColor(C.ink).fontSize(17)
        .type(this.password ? InputType.Password : this.mail ? InputType.Email : InputType.Normal)
        .backgroundColor(C.fieldBg).borderRadius(14).caretColor(C.action)
        .border({width: 1,color: C.line}).maxLength(this.password ? 72 : this.mail ? 255 : 50)
        .onChange((v: string) => { this.value = v })
    }.width('100%')
  }
}

@Component
export struct Login {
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

  build() {
    Scroll() {
      Column({space: 18}) {
        Image($r('app.media.logo')).width(74).height(74).borderRadius(20)
        Text(this.registering ? '注册时刻' : '时刻').fontSize(32).fontWeight(FontWeight.Bold).fontColor(C.ink)
        if (this.composeRequest) {
          Text('登录后确认导入，内容不会自动发布').fontSize(14).fontColor(C.tag)
        } else if (this.incoming) {
          Text('登录后继续打开链接').fontSize(14).fontColor(C.tag)
        }
        Column({space: 18}) {
          if (this.registering) { Field({label: '昵称',value: $nickname}) }
          Field({label: '邮箱',value: $email,mail: true})
          Field({label: this.registering ? '密码（8–72 位）' : '密码',value: $password,password: true})
          if (this.problem) { Text(this.problem).fontSize(14).fontColor(C.danger).width('100%') }
          Button(this.busy ? '请稍候…' : this.registering ? '注册' : '登录')
            .width('100%').height(50).backgroundColor(C.action).fontColor(C.actionFg)
            .margin({top: 6}).onClick(() => this.submit())
        }.padding(22).width('100%').borderRadius(26).backgroundColor(C.surface)
        Button(this.registering ? '已有账号？登录' : '没有账号？注册').fontSize(15).height(44)
          .backgroundColor(Color.Transparent).fontColor(C.tag).onClick(() => {
            this.registering = !this.registering
          })
      }.width('100%').constraintSize({maxWidth: 464}).padding({left: 18,right: 18,top: 32,bottom: 20})
        .enabled(!this.busy)
    }.height('100%').width('100%').backgroundColor(C.bg).scrollBar(BarState.Off)
  }
}

@Component
export struct Account {
  @Prop page: string = 'me'
  @State previews: boolean = cards.preview()
  @StorageProp('draftRevision') @Watch('syncDraft') draftRevision: number = 0
  @State draftAvailable: boolean = hasDraft()
  private syncDraft(): void { this.draftAvailable = hasDraft() }

  private async togglePreview(): Promise<void> {
    if (!this.previews && !await confirmAction('在桌面显示正文？',
      '同一设备上的其他人可能看到家庭最新时刻的前 48 个字。可随时在这里关闭。','显示')) return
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
    if (hasDraft() && !await confirmAction('修改密码并退出？','这台设备上的草稿将清除，请先保存需要的内容。','继续')) return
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
    if (await confirmAction('退出登录',hasDraft() ? '退出后将清除这台设备上的未发布草稿。' : '下次使用时刻时需要重新登录。','退出')) {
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
        .fontColor(C.selectFg).backgroundColor(C.select).textAlign(TextAlign.Center)
        .width(size).height(size).borderRadius(size/2)
    }
  }

  @Builder
  setting(label: string, note: () => string, action: () => void) {
    Row({space: 8}) {
      Text(label).fontColor(C.ink).fontSize(16).layoutWeight(1)
      Text(note()).fontColor(C.muted).fontSize(14)
      Image($r('app.media.nav_chevron_left')).rotate({angle: 180}).height(18).width(18)
    }.padding({left: 16,right: 14}).height(56).width('100%').onClick(action)
  }

  build() {
    Column() {
      Header({title: this.page === 'me' ? '我' : this.page === 'profile' ? '资料' : this.page === 'theme' ? '主题' : '修改密码',
        back: this.page !== 'me'})
      Scroll() {
        Column({space: 18}) {
          if (this.page === 'me') {
            Row({space: 16}) {
              this.avatar(66)
              Column({space: 5}) {
                Text(this.user.nickname).fontSize(22).fontWeight(FontWeight.Bold).fontColor(C.ink).maxLines(2)
                Text(this.user.email).fontSize(14).fontColor(C.muted)
              }.alignItems(HorizontalAlign.Start).layoutWeight(1)
            }.padding(10).width('100%').onClick(() => Nav.open('profile'))
            Column() {
              if (this.draftAvailable) { this.setting('本机草稿',() => '继续编辑',() => openDraft()) }
              this.setting('资料',() => '',() => Nav.open('profile'))
              this.setting('主题',() => modes[this.mode],() => Nav.open('theme'))
              this.setting('修改密码',() => '',() => Nav.open('password'))
              this.setting('检查更新',() => this.updateLabel(),() => { checkUpdate(true) })
            }.width('100%').borderRadius(18).backgroundColor(C.surface)
            Column() {
              this.setting('桌面卡片正文',() => this.previews ? '显示' : '隐藏',() => { this.togglePreview() })
              PushSetting()
            }.width('100%').borderRadius(18).backgroundColor(C.surface)
            Button('退出登录').height(48).backgroundColor(Color.Transparent).fontColor(C.danger).onClick(() => this.signOut())
          } else if (this.page === 'theme') {
            Column() {
              ForEach(modes,(name: string,i: number) => {
                this.setting(name,() => this.mode === i ? '已选择' : '',() => theme(i))
              })
            }.backgroundColor(C.surface).borderRadius(18)
          } else if (this.page === 'profile') {
            Column() {
              Stack() { this.avatar(90) }.accessibilityText('更换头像').onClick(() => this.save('pick'))
              Button('更换头像').height(44).backgroundColor(Color.Transparent).fontColor(C.tag).onClick(() => this.save('pick'))
              if (this.user.avatarUrl) {
                Button('去掉头像').height(44).backgroundColor(Color.Transparent).fontColor(C.danger).onClick(() => this.save('clear'))
              }
            }
            if (this.profileProblem) {
              Text(this.profileProblem).width('100%').fontColor(C.danger).fontSize(14).padding(12)
                .backgroundColor(C.dangerSoft).borderRadius(12)
            }
            Field({ label: '昵称', value: $nickname })
            Button(this.busy ? '保存中…' : '保存昵称').width('100%').height(48).backgroundColor(C.action)
              .fontColor(C.actionFg).onClick(() => this.save('nickname'))
          } else {
            Field({ label: '旧密码', value: $old, password: true })
            Field({ label: '新密码（8–72 位）', value: $next, password: true })
            Field({ label: '确认新密码', value: $again, password: true })
            Text('修改后所有设备都需要重新登录。').fontSize(14).fontColor(C.muted)
            Button(this.busy ? '保存中…' : '修改密码').width('100%').height(48).backgroundColor(C.action)
              .fontColor(C.actionFg).onClick(() => this.password())
          }
        }.padding(16).width('100%').constraintSize({maxWidth: 570}).enabled(!this.busy)
      }.align(Alignment.Top).width('100%').layoutWeight(1)
    }.width('100%').height('100%')
  }
}

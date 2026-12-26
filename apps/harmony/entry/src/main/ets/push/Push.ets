import { UIAbility, Want } from '@kit.AbilityKit'
import { preferences } from '@kit.ArkData'
import { util } from '@kit.ArkTS'
import { notificationManager } from '@kit.NotificationKit'
import { pushService } from '@kit.PushKit'
import { api, C, context, toast } from '../core/Core'
import { Notice, noticeTarget } from '../core/Model'
import { inbox } from '../pages/Inbox'
import { clickableId, deviceAction, notificationLink, PushNavigation, PushQueue } from './PushModel'

interface Availability { enabled: boolean }
interface Registration { installationId: string; token: string }
interface RecapPayload { period?: string }

const endpoint = '/api/devices/harmony-push'

class Push {
  private queue: PushQueue = new PushQueue()
  private ready: boolean = false
  private navigation: PushNavigation = new PushNavigation()
  private click: number = 0
  private pendingNotice: string = ''
  private opening: boolean = false
  private generation: number = 0
  private readonly rotated = (token: string): void => {
    if (this.ready && token) this.refresh(false, token)
  }

  start(ability: UIAbility): void {
    try { pushService.on('tokenUpdate', ability, this.rotated) } catch {
      // getToken() also reconciles on cold start and foreground.
    }
  }

  stop(): void {
    this.ready = false
    this.clearClick()
    try { pushService.off('tokenUpdate', this.rotated) } catch {}
  }

  capture(want: Want): boolean {
    const id = clickableId(want.parameters?.['momentNoticeId'])
    if (!id || (want.action && want.action !== 'plus.aimo.moment.PUSH_OPEN')) return false
    this.clearClick()
    this.pendingNotice = id
    if (this.ready) this.open()
    return true
  }

  private clearClick(): void {
    this.click++
    this.pendingNotice = ''
    this.navigation.clear()
  }

  settled(link: string, opened: boolean): void {
    const id = this.navigation.settle(link, opened, api.epoch)
    if (id && api.userId) inbox.read(id).catch(() => {})
  }

  private async open(): Promise<void> {
    if (!this.pendingNotice || this.opening || !api.userId) return
    const request = this.click
    const id = this.pendingNotice
    const epoch = api.epoch
    this.opening = true
    try {
      const n = await api.get<Notice>('/api/notifications/' + id)
      if (epoch !== api.epoch || request !== this.click || n.id !== id) return
      const target = noticeTarget(n)
      const period = n.type === 'recap.ready' ? (n.payload as RecapPayload).period ?? '' : ''
      const link = target ? notificationLink(target.page, target.id, period) : ''
      if (link) {
        if (!n.readAt) this.navigation.track(link, id, epoch)
        AppStorage.setOrCreate('incoming', link)
      } else toast('请在通知页查看这条消息')
    } catch {
      if (request === this.click && epoch === api.epoch) toast('未能打开这条通知，请在通知页查看')
    } finally {
      this.opening = false
      if (request === this.click) this.pendingNotice = ''
      else this.open()
    }
  }

  private prefs(): preferences.Preferences {
    try {
      return preferences.getPreferencesSync(context(), { name: 'moment_push' })
    } catch {
      throw new Error('无法读取本机通知设置')
    }
  }

  private state(enabled: boolean, hint: string = ''): void {
    AppStorage.setOrCreate('pushEnabled', enabled)
    AppStorage.setOrCreate('pushHint', hint)
  }

  sync(): void {
    this.ready = true
    this.open()
    this.refresh(false)
  }

  enable(): void { this.refresh(true) }

  private refresh(interactive: boolean, token: string = ''): void {
    const request = this.generation
    const epoch = api.epoch
    const userId = api.userId
    this.queue.run(async () => {
      if (request !== this.generation || epoch !== api.epoch) return
      const pref = this.prefs()
      const owner = String(pref.getSync('owner', ''))
      const action = deviceAction(userId, owner, pref.getSync('pendingDelete', false) === true)
      const desired = action === 'renew'
      if (action === 'remove') {
        this.state(false)
        await this.remove()
      }
      if (!userId || (!interactive && !desired)) {
        this.state(false)
        return
      }
      if (desired) this.state(true)
      if (interactive) AppStorage.setOrCreate('pushBusy', true)
      const valid = (): boolean => request === this.generation && epoch === api.epoch
      try {
        if (!valid()) return
        if (!token && !interactive && AppStorage.get<boolean>('foreground') === false) return
        const config = await api.get<Availability>(endpoint)
        if (!valid()) return
        if (!config.enabled) {
          this.state(desired, '服务端暂未启用系统推送，仍可查看站内通知')
          return
        }
        if (!await notificationManager.isNotificationEnabled()) {
          if (interactive && valid()) {
            await notificationManager.requestEnableNotification(context()).catch(() => {})
          }
          if (!await notificationManager.isNotificationEnabled()) {
            if (valid()) this.state(desired, '请在系统设置中允许时刻发送通知')
            return
          }
        }
        if (!valid()) return
        const current = token || await pushService.getToken()
        if (!current || !valid()) return
        const installation = String(pref.getSync('installation', '')) || util.generateRandomUUID()
        // Persist only the opt-in owner + random installation id. The SDK owns the token.
        if (!desired) {
          // If interrupted between server registration and local confirmation,
          // the next launch revokes this tentative registration.
          pref.putSync('installation', installation)
          pref.putSync('owner', userId)
          pref.putSync('pendingDelete', true)
          await pref.flush()
        }
        if (!valid()) return
        const body: Registration = { installationId: installation, token: current }
        await api.post<void>(endpoint, body)
        if (!valid()) return
        pref.putSync('owner', userId)
        pref.putSync('pendingDelete', false)
        await pref.flush()
        if (valid()) this.state(true)
      } catch {
        if (valid()) {
          if (!desired && pref.getSync('pendingDelete', false) === true) {
            await this.remove()
          }
          if (valid()) this.state(desired, '推送未连接，请检查网络、系统授权和推送服务配置')
        }
      } finally {
        if (interactive) AppStorage.setOrCreate('pushBusy', false)
      }
    }).catch(() => this.state(false, '推送设置未同步，联网后将重试'))
  }

  private async deleteToken(): Promise<boolean> {
    try {
      await pushService.deleteToken()
      return true
    } catch {
      return false
    }
  }

  private async remove(): Promise<void> {
    try {
      const pref = this.prefs()
      const installation = String(pref.getSync('installation', ''))
      const owner = String(pref.getSync('owner', ''))
      if (!owner && !pref.getSync('pendingDelete', false)) return
      pref.putSync('pendingDelete', true)
      await pref.flush()
      // A new account's successful no-op DELETE cannot revoke the old account's binding.
      const remote = !!installation && !!owner && api.userId === owner
      const unbind = remote ? api.delete<void>(endpoint + '/' + installation).then(() => true).catch(() => false) :
        Promise.resolve(false)
      const results = await Promise.all([unbind, this.deleteToken()])
      if (results[0] || results[1]) {
        pref.putSync('owner', '')
        pref.putSync('pendingDelete', false)
        await pref.flush()
        return
      }
    } catch {
      // Leave the removal intent available to the next foreground reconciliation.
    }
    throw new Error('PUSH_REMOVAL_PENDING')
  }

  async disable(): Promise<void> {
    this.clearClick()
    this.generation++
    this.state(false)
    AppStorage.setOrCreate('pushBusy', true)
    try {
      const pref = this.prefs()
      if (pref.getSync('owner', '')) {
        pref.putSync('pendingDelete', true)
        pref.flush().catch(() => {})
      }
    } catch {
      // Still attempt cleanup below even if preferences were temporarily unavailable.
    }
    const stop = this.queue.run(() => this.remove()).catch(() => this.state(false, '联网后将再次尝试取消推送'))
    // A device unable to reach the provider must still be able to log out.
    await Promise.race([stop, new Promise<void>((resolve) => { setTimeout(resolve, 3500) })])
    AppStorage.setOrCreate('pushBusy', false)
  }
}

export const push = new Push()

@Component
export struct PushSetting {
  @StorageProp('pushEnabled') enabledHere: boolean = false
  @StorageProp('pushHint') hint: string = ''
  @StorageProp('pushBusy') busy: boolean = false

  build() {
    Column({ space: 4 }) {
      Row({ space: 10 }) {
        SymbolGlyph($r('sys.symbol.bell')).fontSize(19).fontColor([C.muted])
        Text('系统通知').fontSize(15).fontColor(C.ink).layoutWeight(1)
          .maxLines(2).minFontSize(13).maxFontSize(15)
        Button(this.busy ? '处理中…' : this.enabledHere ? '关闭' : '开启').height(44)
          .padding({ left: 12, right: 12 }).constraintSize({ minWidth: 64, maxWidth: 104 })
          .backgroundColor(Color.Transparent).fontColor(C.accent).fontSize(14).enabled(!this.busy)
          .accessibilityText(this.enabledHere ? '关闭本机系统通知' : '开启本机系统通知')
          .onClick(() => {
            if (this.enabledHere) push.disable()
            else push.enable()
          })
      }.width('100%')
      Text(this.hint || (this.enabledHere ? '已为当前账号开启，锁屏不展示消息内容' : '开启后，时刻会向服务器登记本机推送标识'))
        .fontColor(C.muted).fontSize(13).lineHeight(19).margin({left: 29})
      if (this.hint) {
        Button('系统通知设置').height(44).fontSize(14).fontColor(C.tag).backgroundColor(Color.Transparent)
          .onClick(() => {
            try {
              notificationManager.openNotificationSettings(context()).catch(() => toast('请在系统设置中查看通知权限'))
            } catch { toast('请在系统设置中查看通知权限') }
          })
      }
    }.padding({ left: 16, right: 16, top: 6, bottom: 12 }).width('100%').alignItems(HorizontalAlign.Start)
  }
}

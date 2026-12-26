import { callbackPrefix } from '../core/LoginAttempt'
import { UIAbility, Want, AbilityConstant, wantConstant } from '@kit.AbilityKit'
import { push } from '../push/Push'
import { receiveCompose, exportCompose } from '../compose/Bridge'
import { widgetLinkFromWant } from '../widget/Today'
import { display, window } from '@kit.ArkUI'
import { Crease, deepLink } from '../core/Model'

export default class EntryAbility extends UIAbility {
  private main?: window.Window

  onCreate(want: Want, launch: AbilityConstant.LaunchParam): void {
    push.start(this)
    this.receive(want, launch)
  }
  onNewWant(want: Want, launch: AbilityConstant.LaunchParam): void { this.receive(want, launch) }
  onDestroy(): void { push.stop() }

  onContinue(params: Record<string,Object>): AbilityConstant.OnContinueResult {
    // Never migrate ArkUI state, local file paths or the login session.
    params[wantConstant.Params.SUPPORT_CONTINUE_PAGE_STACK_KEY] = false
    return exportCompose(params) ? AbilityConstant.OnContinueResult.AGREE : AbilityConstant.OnContinueResult.REJECT
  }
  onForeground(): void { AppStorage.setOrCreate('foreground',true) }
  onBackground(): void { AppStorage.setOrCreate('foreground',false) }

  private receive(want: Want, launch: AbilityConstant.LaunchParam): void {
    if (want.uri?.startsWith(callbackPrefix)) {
      AppStorage.setOrCreate('oidc.return', want.uri)
      return
    }
    if (receiveCompose(want, launch.launchReason === AbilityConstant.LaunchReason.CONTINUATION)) return
    if (push.capture(want)) return
    const link = widgetLinkFromWant(want.parameters as Record<string, Object> | undefined) || want.uri
    if (link && deepLink(link)) AppStorage.setOrCreate('incoming',link)
  }

  private readonly keyboard = (height: number): void => {
    AppStorage.setOrCreate('keyboard',height > 0)
  }

  private readonly measure = (): void => {
    let gap = new Crease()
    try {
      if (!this.main) return
      const info = this.main.getWindowProperties()
      const rect = info.windowRect
      const ui = this.main.getUIContext()
      const region = display.getCurrentFoldCreaseRegion()
      if (region && region.displayId === info.displayId) {
        for (const crease of region.creaseRects) {
          if (crease.width > crease.height && display.getFoldStatus() === display.FoldStatus.FOLD_STATUS_HALF_FOLDED &&
            crease.left < rect.left + rect.width && crease.left + crease.width > rect.left) {
            const top = this.main.getWindowAvoidArea(window.AvoidAreaType.TYPE_SYSTEM).topRect.height
            gap = new Crease(ui.px2vp(crease.top - rect.top - top),ui.px2vp(crease.height),ui.px2vp(rect.width),true)
            break
          }
          if (crease.width >= crease.height || crease.top >= rect.top + rect.height ||
            crease.top + crease.height <= rect.top) continue
          const x = ui.px2vp(crease.left - rect.left)
          const width = ui.px2vp(rect.width)
          if (x <= 0 || x >= width) continue
          if (!gap.width || Math.abs(x - width / 2) < Math.abs(gap.x - width / 2)) {
            gap = new Crease(x,ui.px2vp(crease.width),width)
          }
        }
      }
    } catch { /* Width-based layout is available during display transitions. */ }
    AppStorage.setOrCreate('crease',gap)
  }

  async onWindowStageCreate(stage: window.WindowStage): Promise<void> {
    try {
      this.main = stage.getMainWindowSync()
      await this.main.setWindowLayoutFullScreen(false)
    } catch {}
    try { this.main?.on('keyboardHeightChange',this.keyboard) } catch {}
    try { await stage.loadContent('pages/Index') } catch {
      console.error('Moment could not load the main page')
      return
    }
    try {
      if (!display.isFoldable()) return
      this.measure()
      try { display.on('foldDisplayModeChange',this.measure) } catch {}
      try { display.on('foldStatusChange',this.measure) } catch {}
      try { this.main?.on('windowRectChange',this.measure) } catch {}
    } catch {}
  }

  onWindowStageDestroy(): void {
    try { display.off('foldDisplayModeChange',this.measure) } catch {}
    try { display.off('foldStatusChange',this.measure) } catch {}
    try { this.main?.off('windowRectChange',this.measure) } catch {}
    try { this.main?.off('keyboardHeightChange',this.keyboard) } catch {}
    this.main = undefined
    AppStorage.setOrCreate('keyboard',false)
    AppStorage.setOrCreate('crease',new Crease())
  }
}

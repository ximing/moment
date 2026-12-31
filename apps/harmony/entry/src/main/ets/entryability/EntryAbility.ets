import { callbackPrefix } from '../core/LoginAttempt'
import { UIAbility, Want, AbilityConstant, wantConstant, Configuration } from '@kit.AbilityKit'
import { resetHttpSession } from '../core/Core'
import { network } from '../core/Network'
import { push } from '../push/Push'
import { receiveCompose, exportCompose, invalidateDraftCountCache } from '../compose/Bridge'
import { outbox } from '../compose/Outbox'
import { resetUploadSession } from '../compose/Upload'
import { widgetLinkFromWant } from '../widget/Today'
import { display, window } from '@kit.ArkUI'
import { Crease, deepLink } from '../core/Model'

export default class EntryAbility extends UIAbility {
  private main?: window.Window

  onCreate(want: Want, launch: AbilityConstant.LaunchParam): void {
    network.start()
    push.start(this)
    this.receive(want, launch)
  }
  onNewWant(want: Want, launch: AbilityConstant.LaunchParam): void { this.receive(want, launch) }
  onDestroy(): void {
    network.stop()
    push.stop()
  }

  onContinue(params: Record<string,Object>): AbilityConstant.OnContinueResult {
    // Never migrate ArkUI state, local file paths or the login session.
    params[wantConstant.Params.SUPPORT_CONTINUE_PAGE_STACK_KEY] = false
    return exportCompose(params) ? AbilityConstant.OnContinueResult.AGREE : AbilityConstant.OnContinueResult.REJECT
  }
  onForeground(): void {
    AppStorage.setOrCreate('foreground', true)
    outbox.onForeground()
  }
  onBackground(): void {
    AppStorage.setOrCreate('foreground', false)
    outbox.onBackground()
  }

  onMemoryLevel(level: AbilityConstant.MemoryLevel): void {
    // Per HarmonyOS memory optimization guide, release caches and idle pools
    // under LOW / CRITICAL memory pressure to avoid Pss Kill.
    if (level === AbilityConstant.MemoryLevel.MEMORY_LEVEL_LOW ||
      level === AbilityConstant.MemoryLevel.MEMORY_LEVEL_CRITICAL) {
      AppStorage.setOrCreate('memoryPressure', Date.now())
      invalidateDraftCountCache()
      resetHttpSession()
      resetUploadSession()
    }
    if (level === AbilityConstant.MemoryLevel.MEMORY_LEVEL_CRITICAL) {
      AppStorage.setOrCreate('activeAudio', 0)
      AppStorage.setOrCreate('activeVideo', 0)
    }
  }

  private receive(want: Want, launch: AbilityConstant.LaunchParam): void {
    if (want.uri?.startsWith(callbackPrefix)) {
      AppStorage.setOrCreate('oidc.return', want.uri)
      return
    }
    if (receiveCompose(
      want,
      launch.launchReason === AbilityConstant.LaunchReason.CONTINUATION,
      launch.launchReasonMessage === 'ReasonMessage_SystemShare'
    )) return
    if (push.capture(want)) return
    const shortcut = want.parameters?.['momentShortcut']
    if (typeof shortcut === 'string') {
      const target = shortcut === 'assistant'
        ? 'moment://assistant'
        : ['text', 'media', 'video', 'voice'].includes(shortcut)
          ? 'moment://compose?type=' + shortcut
          : ''
      if (target) {
        AppStorage.setOrCreate('incoming', target)
        return
      }
    }
    const link = widgetLinkFromWant(want.parameters as Record<string, Object> | undefined) || want.uri
    if (link && deepLink(link)) AppStorage.setOrCreate('incoming',link)
  }

  private readonly keyboard = (height: number): void => {
    AppStorage.setOrCreate('keyboard',height > 0)
  }

  // The page background is app.color.bg. The system status bar does not follow it on its own.
  private async paintStatusBar(): Promise<void> {
    const main = this.main
    if (!main) return
    try {
      const colors = this.context.resourceManager
      const bg = colors.getColorByNameSync('bg')
      const ink = colors.getColorByNameSync('ink')
      await main.setWindowSystemBarProperties({
        statusBarColor: this.argb(bg),
        statusBarContentColor: this.argb(ink),
        isStatusBarLightIcon: this.dim(bg)
      })
    } catch {}
  }

  private argb(value: number): string {
    return '#' + (value >>> 0).toString(16).padStart(8,'0')
  }

  private dim(value: number): boolean {
    const red = (value >>> 16) & 0xff
    const green = (value >>> 8) & 0xff
    const blue = value & 0xff
    return red * 299 + green * 587 + blue * 114 < 128000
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
    await this.paintStatusBar()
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

  onConfigurationUpdate(config: Configuration): void {
    if (config.colorMode !== undefined) this.paintStatusBar()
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

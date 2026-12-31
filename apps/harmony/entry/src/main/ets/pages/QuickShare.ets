import { common, UIExtensionContentSession } from '@kit.AbilityKit'
import { systemShare } from '@kit.ShareKit'
import { api, bindContext, C, errorText, mount, toast } from '../core/Core'
import { Asset, photo, removeAsset, video } from '../compose/Capture'
import { Chain, chainChoices, describeImport, Draft, ExifInfo, firstExif, ImportMedia, ImportSelection,
  Original } from '../compose/Draft'
import { createDraftSlot, descriptor, discardStaged, persistAsset, removeDraft, writeDraft } from '../compose/Local'
import { AsyncSemaphore, Slots, uploadQueue } from '../compose/Multipart'
import { upload } from '../compose/Upload'
import { QUICK_SHARE_ERROR_KEY, QUICK_SHARE_SELECTION_KEY, QUICK_SHARE_SESSION_KEY } from '../share/QuickShareAbility'

@Entry
@Component
struct QuickShare {
  @State loading: boolean = true
  @State loggedIn: boolean = false
  @State error: string = ''
  @State busy: string = ''
  @State progress: number = 0
  @State content: string = ''
  @State chains: Chain[] = []
  @State chainId: string = ''
  @State items: ImportMedia[] = []
  @State summary: string = ''
  private session?: UIExtensionContentSession
  private selection?: ImportSelection

  aboutToAppear(): void {
    mount(this.getUIContext())
    const host = this.getUIContext().getHostContext()
    if (host) bindContext(host)
    this.init()
  }

  private close(resultCode: number = systemShare.ShareAbilityResultCode.CLOSE): void {
    try {
      this.session?.terminateSelfWithResult({ resultCode: resultCode })
    } catch {}
  }

  private async init(): Promise<void> {
    this.loading = true
    this.error = ''
    const storage = this.getUIContext().getSharedLocalStorage()
    this.session = storage?.get<UIExtensionContentSession>(QUICK_SHARE_SESSION_KEY)
    const initialError = storage?.get<string>(QUICK_SHARE_ERROR_KEY)
    if (initialError) {
      this.error = initialError
      this.loading = false
      return
    }
    this.selection = storage?.get<ImportSelection>(QUICK_SHARE_SELECTION_KEY)
    if (!this.selection) {
      this.error = '没有可导入的分享内容'
      this.loading = false
      return
    }
    this.content = this.selection.content
    this.items = this.selection.media
    this.summary = describeImport(this.selection)
    try {
      if (!api.userId) api.restore()
      this.loggedIn = !!api.userId
      if (!this.loggedIn) {
        this.loading = false
        return
      }
      const all = await api.get<Chain[]>('/api/chains')
      this.chains = chainChoices(all, '')
      if (this.chains.length) this.chainId = this.chains[0].id
      else this.error = '还没有可发布的时光链'
    } catch (e) {
      this.error = errorText(e as Error)
    } finally {
      this.loading = false
    }
  }

  private async openInMoment(): Promise<void> {
    if (this.busy) return
    const host = this.getUIContext().getHostContext() as common.UIExtensionContext
    if (!this.loggedIn) {
      try {
        await host.startAbility({ bundleName: 'plus.aimo.moment', abilityName: 'EntryAbility' })
        this.close()
      } catch {
        toast('无法打开时刻')
      }
      return
    }
    const sel = this.selection
    if (!sel) return
    const slot = createDraftSlot()
    const owner = api.userId
    const epoch = api.epoch
    this.busy = '正在准备编辑器…'
    const staged: Asset[] = []
    const exif: ExifInfo[] = []
    try {
      const results: Array<Asset | undefined> = new Array<Asset | undefined>(this.items.length)
      const exifSlots: Array<ExifInfo | undefined> = new Array<ExifInfo | undefined>(this.items.length)
      const limiter = new AsyncSemaphore(2)
      let done = 0
      await Promise.all(this.items.map((item: ImportMedia, i: number) => limiter.run(async (): Promise<void> => {
        const info: ExifInfo = {}
        const source = item.kind === 'video' ? await video(item.uri) : await photo(item.uri, true, info)
        results[i] = await persistAsset(owner, epoch, source, slot)
        exifSlots[i] = info
        done++
        this.busy = '准备 ' + done + '/' + this.items.length
      })))
      for (let i = 0; i < this.items.length; i++) {
        if (results[i]) {
          staged.push(results[i]!)
          exif.push(exifSlots[i] ?? {})
        }
      }
      const draft = new Draft()
      if (this.chainId) draft.switchChain(this.chainId, this.chains)
      draft.content = this.content
      draft.type = staged.length === 1 && staged[0].kind === 'video'
        ? 'video' : staged.length > 0 ? 'media' : 'text'
      const first = firstExif(exif)
      if (first.wall !== undefined) draft.setWall(first.wall, false)
      if (first.coords) draft.coords = first.coords
      const files = staged.map((a: Asset) => descriptor(owner, a, slot))
      writeDraft(draft.snapshot(owner, this.chains, {}, files, 0, []), true, slot)
      await host.startAbility({
        bundleName: 'plus.aimo.moment',
        abilityName: 'EntryAbility',
        uri: 'moment://drafts/' + slot
      })
      this.close()
    } catch (e) {
      staged.forEach((a: Asset) => discardStaged(owner, a, slot))
      try { removeDraft(owner, slot) } catch {}
      toast(errorText(e as Error))
    } finally {
      this.busy = ''
    }
  }

  private async publishNow(): Promise<void> {
    if (this.busy || !this.chainId || !this.loggedIn) return
    this.busy = '准备媒体…'
    this.progress = 0
    const assets: Asset[] = []
    const exif: ExifInfo[] = []
    const results: Array<Asset | undefined> = new Array<Asset | undefined>(this.items.length)
    try {
      const exifSlots: Array<ExifInfo | undefined> = new Array<ExifInfo | undefined>(this.items.length)
      const limiter = new AsyncSemaphore(2)
      let done = 0
      await Promise.all(this.items.map((entry: ImportMedia, i: number) => limiter.run(async (): Promise<void> => {
        const info: ExifInfo = {}
        results[i] = entry.kind === 'video' ? await video(entry.uri) : await photo(entry.uri, true, info)
        exifSlots[i] = info
        done++
        this.busy = '处理 ' + done + '/' + this.items.length
      })))
      for (let i = 0; i < this.items.length; i++) {
        if (results[i]) {
          assets.push(results[i]!)
          exif.push(exifSlots[i] ?? {})
        }
      }
      const draft = new Draft()
      draft.switchChain(this.chainId, this.chains)
      draft.content = this.content
      const singleVideo = assets.length === 1 && assets[0].kind === 'video'
      draft.type = singleVideo ? 'video' : assets.length > 0 ? 'media' : 'text'
      const first = firstExif(exif)
      if (first.wall !== undefined) draft.setWall(first.wall, false)
      if (first.coords) draft.coords = first.coords
      const body = draft.body({}, singleVideo ? 0 : assets.length, singleVideo)
      if (assets.length) {
        this.busy = '上传中 0%'
        body['mediaIds'] = await uploadQueue<Asset>(
          assets,
          [],
          (item: Asset, order: number, cb: (bytes: number) => void) => upload(item, order, cb),
          (_slots: Slots, percent: number) => {
            this.progress = percent
            this.busy = '上传中 ' + percent + '%'
          },
          3
        )
      }
      if (singleVideo && assets[0].poster) {
        try {
          this.busy = '上传封面…'
          body['posterMediaId'] = await upload(assets[0].poster, 0, () => {})
        } catch {}
      }
      this.busy = '正在发布…'
      await api.post<Original>('/api/chains/' + this.chainId + '/moments', body)
      const chainName = this.chains.find((c: Chain) => c.id === this.chainId)?.name || '时刻'
      toast('已发布到「' + chainName + '」')
      this.close(systemShare.ShareAbilityResultCode.CLOSE)
    } catch (e) {
      toast(errorText(e as Error))
    } finally {
      results.forEach((a: Asset | undefined) => { if (a) removeAsset(a) })
      this.busy = ''
    }
  }

  build() {
    Column({ space: 12 }) {
      Row({ space: 8 }) {
        Image($r('app.media.logo')).width(28).height(28).borderRadius(8)
        Text('时刻速记').fontSize(18).fontWeight(FontWeight.Bold).fontColor(C.ink).layoutWeight(1)
        Button({ type: ButtonType.Circle }) {
          SymbolGlyph($r('sys.symbol.xmark')).fontSize(18).fontColor([C.ink])
        }.width(40).height(40).backgroundColor(Color.Transparent)
          .enabled(!this.busy).onClick(() => this.close())
      }.width('100%')

      if (this.loading) {
        Column() {
          LoadingProgress().width(36).height(36).color(C.action)
        }.layoutWeight(1).width('100%').justifyContent(FlexAlign.Center)
      } else if (!this.loggedIn) {
        Column({ space: 14 }) {
          Text('请先登录时刻账号').fontSize(16).fontWeight(FontWeight.Medium).fontColor(C.ink)
          Text('已准备好 ' + this.summary + '，打开时刻登录后即可保存。').fontSize(14).fontColor(C.muted)
          Button('打开时刻登录', { type: ButtonType.Normal }).height(44).width('100%').borderRadius(12)
            .fontSize(15).fontWeight(FontWeight.Medium).fontColor(C.actionFg).backgroundColor(C.action)
            .onClick(() => { this.openInMoment() })
        }.layoutWeight(1).width('100%').justifyContent(FlexAlign.Center)
      } else if (this.error) {
        Column({ space: 14 }) {
          Text(this.error).fontSize(15).fontColor(C.danger).textAlign(TextAlign.Center)
          Button('关闭', { type: ButtonType.Normal }).height(44).padding({ left: 24, right: 24 }).borderRadius(12)
            .fontColor(C.ink).backgroundColor(C.quiet).onClick(() => this.close())
        }.layoutWeight(1).width('100%').justifyContent(FlexAlign.Center)
      } else {
        Scroll() {
          Column({ space: 12 }) {
            if (this.items.length) {
              Row({ space: 6 }) {
                Text('已选 ' + this.summary).fontSize(13).fontColor(C.muted).layoutWeight(1)
                if (this.selection && this.selection.trimmed > 0) {
                  Text('仅导入前 9 项').fontSize(12).fontColor(C.accent)
                }
              }.width('100%')
              Scroll() {
                Row({ space: 8 }) {
                  ForEach(this.items, (item: ImportMedia) => {
                    Stack({ alignContent: Alignment.BottomStart }) {
                      if (item.kind === 'image') {
                        Image(item.uri).width(72).height(72).objectFit(ImageFit.Cover)
                          .syncLoad(false).sourceSize({ width: 240, height: 240 })
                      } else {
                        Column() {
                          SymbolGlyph($r('sys.symbol.video')).fontSize(24).fontColor([C.accent])
                        }.width(72).height(72).justifyContent(FlexAlign.Center).backgroundColor(C.wash)
                      }
                      if (item.kind === 'video') {
                        Text('视频').fontSize(10).fontColor(Color.White)
                          .padding({ left: 5, right: 5, top: 2, bottom: 2 })
                          .backgroundColor('#80000000').borderRadius(4).margin(4)
                      }
                    }.width(72).height(72).borderRadius(10).clip(true).backgroundColor(C.quiet)
                  }, (item: ImportMedia) => item.uri)
                }
              }.scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off).width('100%')
            }

            TextArea({ text: this.content, placeholder: '写一句话（选填）' })
              .width('100%').constraintSize({ minHeight: 84, maxHeight: 160 })
              .fontSize(15).lineHeight(22).fontColor(C.ink).placeholderColor(C.muted)
              .backgroundColor(C.surface).border({ width: 1, color: C.line, radius: 12 })
              .padding(12).maxLength(5000).enabled(!this.busy)
              .onChange((text: string) => { this.content = text })

            Column({ space: 8 }) {
              Text('发布到时光链').fontSize(13).fontColor(C.muted).width('100%')
              Scroll() {
                Row({ space: 8 }) {
                  ForEach(this.chains, (c: Chain) => {
                    Button(c.name, { type: ButtonType.Normal })
                      .height(36).padding({ left: 12, right: 12 }).borderRadius(10)
                      .fontSize(14)
                      .fontWeight(c.id === this.chainId ? FontWeight.Medium : FontWeight.Normal)
                      .fontColor(c.id === this.chainId ? C.accent : C.ink)
                      .backgroundColor(c.id === this.chainId ? C.wash : C.surface)
                      .border({ width: 1, color: c.id === this.chainId ? C.action : C.line })
                      .enabled(!this.busy)
                      .onClick(() => { this.chainId = c.id })
                  }, (c: Chain) => c.id)
                }
              }.scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off).width('100%')
            }.width('100%')

            if (this.busy) {
              Column({ space: 6 }) {
                Text(this.busy).fontSize(13).fontColor(C.accent).width('100%')
                if (this.progress > 0) {
                  Progress({ type: ProgressType.Linear, value: this.progress, total: 100 })
                    .width('100%').color(C.action).backgroundColor(C.line)
                }
              }.width('100%')
            }
          }.width('100%')
        }.layoutWeight(1).width('100%').align(Alignment.Top)

        Row({ space: 10 }) {
          Button('在时刻中编辑', { type: ButtonType.Normal })
            .height(44).layoutWeight(1).borderRadius(12)
            .fontSize(14).fontColor(C.ink).backgroundColor(C.surface)
            .border({ width: 1, color: C.line })
            .enabled(!this.busy).onClick(() => { this.openInMoment() })
          Button(this.busy ? '发布中…' : '立即发布', { type: ButtonType.Normal })
            .height(44).layoutWeight(1).borderRadius(12)
            .fontSize(15).fontWeight(FontWeight.Medium).fontColor(C.actionFg).backgroundColor(C.action)
            .enabled(!this.busy && !!this.chainId).onClick(() => { this.publishNow() })
        }.width('100%')
      }
    }.width('100%').height('100%').padding(16).backgroundColor(C.bg)
  }
}

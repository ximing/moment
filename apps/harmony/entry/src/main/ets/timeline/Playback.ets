import { audio } from '@kit.AudioKit'
import { fileIo } from '@kit.CoreFileKit'
import { media } from '@kit.MediaKit'
import { exportMedia, exportPicture, ExportTarget } from './Export'
import { C, toast } from '../core/Core'
import { MediaItem, audioLength, audioPosition, preview } from './TimelineModel'

function duration(ms: number): string {
  return Math.floor(ms / 60000) + ':' + String(Math.floor(ms / 1000) % 60).padStart(2, '0')
}

// Only allocate a decoder when a user taps a recording. Stop on navigation,
// backgrounding, audio-focus interruption, or a second recording starting.
let nextAudioId = 0
let nextVideoId = 0

@Component
export struct Recording {
  @Prop item: MediaItem
  @Prop localPath: string = ''
  @State playing: boolean = false
  @State loading: boolean = false
  @State elapsed: number = 0
  @State total: number = 0
  @StorageProp('topPage') @Watch('stop') topPage: string = 'feed'
  @StorageProp('foreground') @Watch('stop') foreground: boolean = true
  @StorageLink('activeAudio') @Watch('checkActive') activeAudio: number = 0
  private ownId: number = ++nextAudioId
  private player?: media.AVPlayer
  private file?: fileIo.File
  private dragging: boolean = false
  private waitingForSeek: boolean = false
  private generation: number = 0

  private checkActive(): void {
    if (this.activeAudio !== this.ownId) this.stop()
  }

  private lengthMs(): number {
    return audioLength(this.total, this.item.duration)
  }

  private seek(value: number, mode: SliderChangeMode): void {
    if (this.loading) return
    this.elapsed = audioPosition(value, this.lengthMs())
    this.dragging = mode !== SliderChangeMode.End && mode !== SliderChangeMode.Click
    if (!this.dragging && this.player && ['prepared', 'playing', 'paused', 'completed'].includes(this.player.state)) {
      try {
        this.player.seek(this.elapsed)
      } catch {
        this.fail(this.generation)
      }
    }
  }

  private async stop(): Promise<void> {
    this.generation++
    const player = this.player
    const file = this.file
    this.player = undefined
    this.file = undefined
    this.playing = false
    this.loading = false
    this.dragging = false
    this.waitingForSeek = false
    this.elapsed = 0
    if (player) {
      try { player.off('audioInterrupt') } catch {}
      try { player.off('audioOutputDeviceChangeWithInfo') } catch {}
      try { player.off('error') } catch {}
      try { player.off('timeUpdate') } catch {}
      try { player.off('seekDone') } catch {}
      try { player.off('stateChange') } catch {}
      await player.release().catch(() => {})
    }
    if (file) await fileIo.close(file).catch(() => {})
  }

  aboutToRecycle(): void {
    this.stop()
    this.total = 0
  }

  aboutToReuse(): void {
    this.stop()
    this.total = 0
  }

  aboutToDisappear(): void {
    this.stop()
  }

  private fail(gen: number): void {
    if (this.generation !== gen) return
    this.stop()
    toast('语音播放失败，请刷新后重试')
  }

  private async toggle(): Promise<void> {
    if (this.loading) return
    this.activeAudio = this.ownId
    const gen = this.generation
    try {
      if (this.player) {
        if (this.playing && this.player.state === 'playing') {
          await this.player.pause()
        } else if (!this.playing && ['prepared', 'paused', 'completed'].includes(this.player.state)) {
          await this.player.play()
        }
        return
      }
      this.loading = true
      const player = await media.createAVPlayer()
      if (gen !== this.generation) {
        await player.release()
        return
      }
      this.player = player
      // Per @correctness/audio-interrupt-check, handle audio focus loss and
      // output device disconnect (e.g. Bluetooth headphones removed).
      player.on('audioInterrupt', (event: audio.InterruptEvent) => {
        if (gen !== this.generation) return
        if (event.forceType === audio.InterruptForceType.INTERRUPT_FORCE) {
          if (event.hintType === audio.InterruptHint.INTERRUPT_HINT_PAUSE) {
            this.playing = false
          } else if (event.hintType === audio.InterruptHint.INTERRUPT_HINT_STOP) {
            this.stop()
          }
        } else if (event.forceType === audio.InterruptForceType.INTERRUPT_SHARE &&
          event.hintType === audio.InterruptHint.INTERRUPT_HINT_RESUME &&
          this.foreground && this.activeAudio === this.ownId && player.state === 'paused') {
          player.play().catch(() => {})
        }
      })
      player.on('audioOutputDeviceChangeWithInfo', (info: audio.AudioStreamDeviceChangeInfo) => {
        if (gen !== this.generation) return
        if (info.changeReason === audio.AudioStreamDeviceChangeReason.REASON_OLD_DEVICE_UNAVAILABLE &&
          this.playing && player.state === 'playing') {
          player.pause().catch(() => {})
        }
      })
      player.on('error', () => this.fail(gen))
      player.on('timeUpdate', (time: number) => {
        if (gen === this.generation && !this.dragging && !this.loading) this.elapsed = time
      })
      player.on('seekDone', () => {
        if (gen === this.generation && this.waitingForSeek) {
          this.waitingForSeek = false
          if (['prepared', 'paused', 'completed'].includes(player.state)) {
            player.play().catch(() => this.fail(gen))
          }
        }
      })
      player.on('stateChange', (state: media.AVPlayerState) => {
        if (gen !== this.generation) return
        this.playing = state === 'playing'
        if (state === 'initialized') {
          player.prepare().catch(() => this.fail(gen))
        } else if (state === 'prepared') {
          this.total = player.duration
          const initial = audioPosition(this.elapsed, this.lengthMs())
          if (initial > 0) {
            this.waitingForSeek = true
            try { player.seek(initial) } catch { this.fail(gen) }
          } else {
            player.play().catch(() => this.fail(gen))
          }
        } else if (state === 'playing') {
          this.loading = false
        } else if (state === 'completed') {
          this.stop()
        }
      })
      if (this.localPath) {
        const file = await fileIo.open(this.localPath, fileIo.OpenMode.READ_ONLY)
        if (gen !== this.generation) {
          await fileIo.close(file)
          return
        }
        this.file = file
        player.fdSrc = { fd: file.fd }
      } else {
        player.url = this.item.url
      }
    } catch {
      this.fail(gen)
    }
  }

  build() {
    Row({ space: 8 }) {
      Button({ type: ButtonType.Circle }) {
        if (this.loading) {
          LoadingProgress().width(19).height(19).color(C.accent)
        } else if (this.playing) {
          Row({ space: 4 }) {
            Rect({ width: 4, height: 16 }).radius(1).fill(C.accent)
            Rect({ width: 4, height: 16 }).radius(1).fill(C.accent)
          }
        } else {
          Polygon({ width: 13, height: 16 }).points([[0, 0], [13, 8], [0, 16]])
            .fill(C.accent).margin({ left: 2 })
        }
      }.width(44).height(44).backgroundColor(Color.Transparent)
        .accessibilityText(this.playing ? '暂停语音' : '播放语音').onClick(() => this.toggle())
      Slider({ value: this.elapsed, min: 0, max: Math.max(this.lengthMs(), 1) })
        .layoutWeight(1).selectedColor(C.action).trackColor(C.stroke).blockColor(C.action)
        .blockSize({ width: 14, height: 14 }).trackThickness(3)
        .enabled(this.lengthMs() > 0 && !this.loading).accessibilityText('语音播放进度')
        .onChange((value: number, mode: SliderChangeMode) => this.seek(value, mode))
      Text(duration(this.elapsed) + ' / ' + duration(this.lengthMs()))
        .fontSize(12).fontColor(C.muted).padding({ right: 12 })
    }.width('100%').backgroundColor(C.fieldBg).borderRadius(12)
  }
}

@Component
export struct Movie {
  @Prop item: MediaItem
  @Prop lazy: boolean = false
  @State failed: boolean = false
  @State exporting: boolean = false
  @State mounted: boolean = false
  @StorageProp('topPage') @Watch('pause') topPage: string = 'feed'
  @StorageProp('foreground') @Watch('pause') foreground: boolean = true
  @StorageLink('activeVideo') @Watch('checkActiveVideo') activeVideo: number = 0
  private ownVideoId: number = ++nextVideoId
  private controller: VideoController = new VideoController()

  aboutToAppear(): void {
    this.mounted = !this.lazy
  }

  private checkActiveVideo(): void {
    if (this.activeVideo !== this.ownVideoId) {
      if (this.mounted && !this.failed) {
        try { this.controller.pause() } catch {}
      }
      if (this.lazy && this.mounted) this.mounted = false
    }
  }

  private pause(): void {
    if (this.mounted && !this.failed) {
      try { this.controller.pause() } catch {}
    }
  }

  private activate(): void {
    AppStorage.setOrCreate('activeAudio', 0)
    this.activeVideo = this.ownVideoId
    this.failed = false
    this.mounted = true
  }

  private async save(target: ExportTarget): Promise<void> {
    if (this.exporting || !this.item.url.startsWith('http')) return
    this.exporting = true
    try {
      if (await exportMedia(this.item, target) && target !== 'share') {
        toast(target === 'album' ? '视频已保存到相册' : '视频已保存到文件')
      }
    } catch {
      toast(target === 'share' ? '视频分享失败，请刷新后重试' : '视频保存失败，请刷新后重试')
    } finally {
      this.exporting = false
    }
  }

  build() {
    Column({ space: 6 }) {
      if (this.failed) {
        Text('视频加载失败，点此重试').fontColor(C.danger).padding(16).onClick(() => this.activate())
      } else if (!this.mounted) {
        // Defer native Video/MediaPlayer allocation until tapped when multiple videos appear on one page.
        Stack() {
          if (preview(this.item)) {
            Image(preview(this.item)).width('100%').height('100%').objectFit(ImageFit.Cover)
              .syncLoad(false).sourceSize({ width: 1080, height: 1080 })
          }
          Stack() {
            Polygon({ width: 18, height: 22 }).points([[0, 0], [18, 11], [0, 22]])
              .fill(Color.White).margin({ left: 4 })
          }.width(56).height(56).borderRadius(28).backgroundColor('#80000000')
          if (this.item.duration) {
            Column() {
              Text(Math.floor(this.item.duration / 60) + ':' +
                String(Math.floor(this.item.duration % 60)).padStart(2, '0'))
                .fontSize(12).fontColor(Color.White).backgroundColor('#80000000').borderRadius(6)
                .padding({ left: 7, right: 7, top: 3, bottom: 3 })
            }.width('100%').height('100%').padding(10).alignItems(HorizontalAlign.End).justifyContent(FlexAlign.End)
          }
        }.width('100%').aspectRatio(1.5).borderRadius(16).clip(true).backgroundColor(C.fieldBg)
          .accessibilityText('播放视频').onClick(() => this.activate())
      } else {
        Video({ src: this.item.url, previewUri: preview(this.item), controller: this.controller })
          .width('100%').aspectRatio(1.5).objectFit(ImageFit.Contain).controls(true)
          .autoPlay(this.lazy)
          .borderRadius(16).clip(true)
          .onStart(() => {
            AppStorage.setOrCreate('activeAudio', 0)
            this.activeVideo = this.ownVideoId
          })
          .onError(() => { this.failed = true })
      }
      if (this.item.url.startsWith('http')) {
        Row({ space: 12 }) {
          Blank()
          if (this.exporting) {
            Text('正在下载视频…').fontSize(13).fontColor(C.muted).height(36)
          } else {
            Text('存相册').fontSize(13).fontColor(C.tag).height(36).padding({ left: 6, right: 6 })
              .accessibilityText('保存视频到相册').onClick(() => this.save('album'))
            Text('存文件').fontSize(13).fontColor(C.tag).height(36).padding({ left: 6, right: 6 })
              .accessibilityText('保存视频到文件').onClick(() => this.save('file'))
            Text('分享').fontSize(13).fontColor(C.accent).height(36).padding({ left: 6, right: 6 })
              .accessibilityText('分享视频').onClick(() => this.save('share'))
          }
        }.width('100%').padding({ right: 4 })
      }
    }.width('100%')
  }
}

class PictureSource implements IDataSource {
  items: MediaItem[] = []
  private listeners: Set<DataChangeListener> = new Set()

  totalCount(): number { return this.items.length }
  getData(index: number): MediaItem { return this.items[index] }
  registerDataChangeListener(listener: DataChangeListener): void { this.listeners.add(listener) }
  unregisterDataChangeListener(listener: DataChangeListener): void { this.listeners.delete(listener) }

  replace(next: MediaItem[]): void {
    this.items = next
    this.listeners.forEach((l: DataChangeListener) => l.onDataReloaded())
  }
}

@Component
struct ZoomImage {
  @Prop url: string
  @State zoom: number = 1
  @State dx: number = 0
  @State dy: number = 0
  private scaleAtStart: number = 1
  private startX: number = 0
  private startY: number = 0

  private reset(): void {
    this.zoom = 1
    this.dx = 0
    this.dy = 0
  }

  build() {
    Image(this.url).width('100%').height('100%').objectFit(ImageFit.Contain).syncLoad(false)
      .scale({ x: this.zoom, y: this.zoom }).translate({ x: this.dx, y: this.dy })
      .gesture(GestureGroup(GestureMode.Exclusive,
        PinchGesture().onActionStart(() => { this.scaleAtStart = this.zoom })
          .onActionUpdate((event: GestureEvent) => {
            this.zoom = Math.max(1, Math.min(5, this.scaleAtStart * event.scale))
            if (this.zoom === 1) this.reset()
          }),
        TapGesture({ count: 2 }).onAction(() => {
          if (this.zoom > 1) this.reset()
          else this.zoom = 2
        }),
        PanGesture().onActionStart(() => {
          this.startX = this.dx
          this.startY = this.dy
        }).onActionUpdate((event: GestureEvent) => {
          if (this.zoom <= 1) return
          this.dx = this.startX + event.offsetX / this.zoom
          this.dy = this.startY + event.offsetY / this.zoom
        })
      ))
      .onGestureJudgeBegin((info: GestureInfo) => {
        if (info.type === GestureControl.GestureType.PAN_GESTURE && this.zoom <= 1) {
          return GestureJudgeResult.REJECT
        }
        return GestureJudgeResult.CONTINUE
      })
  }
}

@Component
export struct Gallery {
  @Prop @Watch('syncPictures') pictures: MediaItem[]
  @Link visible: boolean
  @Prop index: number
  @State saving: boolean = false
  private source: PictureSource = new PictureSource()

  aboutToAppear(): void {
    this.syncPictures()
  }

  private syncPictures(): void {
    this.source.replace(this.pictures.slice())
  }

  private async save(target: ExportTarget): Promise<void> {
    if (this.saving || !this.pictures[this.index]) return
    this.saving = true
    try {
      if (await exportPicture(this.pictures[this.index], target) && target !== 'share') {
        toast(target === 'album' ? '已保存到相册' : '已保存到文件')
      }
    } catch {
      toast(target === 'share' ? '分享失败，请刷新原图后重试' : '保存失败，请刷新原图后重试')
    } finally {
      this.saving = false
    }
  }

  build() {
    Column() {
      Row() {
        Text((this.index + 1) + ' / ' + this.pictures.length)
          .fontColor(C.ink).fontWeight(FontWeight.Medium).layoutWeight(1)
        if (this.saving) {
          Text('正在处理…').fontColor(C.muted).fontSize(14).padding({ right: 12 })
        } else {
          Text('存相册').height(44).fontSize(14).fontColor(C.tag).padding({ right: 12 })
            .accessibilityText('保存原图到相册').onClick(() => this.save('album'))
          Text('存文件').height(44).fontSize(14).fontColor(C.tag).padding({ right: 12 })
            .accessibilityText('保存原图到文件').onClick(() => this.save('file'))
        }
        Button({ type: ButtonType.Circle }) {
          SymbolGlyph($r('sys.symbol.xmark')).fontSize(20).fontColor([C.ink])
        }.width(44).height(44).backgroundColor(Color.Transparent).accessibilityText('关闭')
          .onClick(() => this.visible = false)
      }.width('100%').padding({ left: 16, right: 6, top: 6, bottom: 6 })
      // Per HarmonyOS Swiper high-performance guide, use LazyForEach + cachedCount(1)
      // so full-resolution gallery images are decoded on demand instead of all 9 at once.
      Swiper() {
        LazyForEach(this.source, (picture: MediaItem) => {
          Stack() {
            ZoomImage({ url: picture.url })
          }.width('100%').height('100%').clip(true)
        }, (picture: MediaItem) => picture.id + ':' + picture.url)
      }.index(this.index).cachedCount(1).loop(this.pictures.length > 1).indicator(false)
        .layoutWeight(1).width('100%')
        .onChange((i: number) => this.index = i)
      Row({ space: 8 }) {
        Button('分享', { type: ButtonType.Normal }).height(44).borderRadius(12).fontSize(14)
          .layoutWeight(1).padding(0).fontColor(C.actionFg).backgroundColor(C.action)
          .enabled(!this.saving).accessibilityText('分享原图').onClick(() => this.save('share'))
        Button('上一张', { type: ButtonType.Normal }).height(44).borderRadius(12).fontSize(14)
          .layoutWeight(1).padding(0).fontColor(C.ink).backgroundColor(C.quiet)
          .enabled(this.pictures.length > 1)
          .onClick(() => this.index = (this.index + this.pictures.length - 1) % this.pictures.length)
        Button('下一张', { type: ButtonType.Normal }).height(44).borderRadius(12).fontSize(14)
          .layoutWeight(1).padding(0).fontColor(C.ink).backgroundColor(C.quiet)
          .enabled(this.pictures.length > 1)
          .onClick(() => this.index = (this.index + 1) % this.pictures.length)
      }.padding(16).width('100%').constraintSize({ maxWidth: 420 })
    }.width('100%').height('100%').backgroundColor(C.bg)
  }
}

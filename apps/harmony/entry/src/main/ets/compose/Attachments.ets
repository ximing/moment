import { fileIo } from '@kit.CoreFileKit'
import { LengthMetrics } from '@kit.ArkUI'
import { Recording, Movie } from '../timeline/Playback'
import { preview } from '../timeline/TimelineModel'
import { api, C, errorText, toast } from '../core/Core'
import { Asset, chooseMedia, photo, PickedMedia, removeAsset, video, VoiceRecorder } from './Capture'
import { persistAsset } from './Local'
import { ExifInfo, MediaRow, recordingItem, settleRecording } from './Draft'
import { AsyncSemaphore, Slots } from './Multipart'

function clock(seconds: number): string {
  return Math.floor(seconds / 60) + ':' + String(seconds % 60).padStart(2, '0')
}

@Component
export struct Attachments {
  @Prop editing: boolean = false
  @Prop type: string = 'text'
  @Prop draftSlot: string = ''
  @Prop kept: MediaRow[] = []
  @Link photos: Asset[]
  @Link recordingOrVideo: Asset | undefined
  @Link processing: string
  @Link recording: boolean
  @Prop progress: Slots = {}
  @State private available: number = 280
  @State elapsed: number = 0
  @State private previewOpen: boolean = false
  @State private previewIndex: number = 0
  onRemove: (id: string) => void = () => {}
  onChange: (items: ExifInfo[], added: number) => void = () => {}
  private owner: string = ''
  private epoch: number = 0
  @StorageProp('foreground') @Watch('focusChanged') foreground: boolean = true
  @StorageProp('topPage') @Watch('focusChanged') topPage: string = 'compose'
  private active: boolean = false
  private videoController: VideoController = new VideoController()
  private previewVideoController: VideoController = new VideoController()

  private focusChanged(): void {
    if (this.foreground && this.topPage === 'compose') return
    if (this.recording) this.stop(!this.recordingOrVideo)
    if (this.type === 'video' && this.recordingOrVideo) this.videoController.pause()
    if (this.previewOpen) this.previewVideoController.pause()
  }
  private recorder: VoiceRecorder = new VoiceRecorder()
  private timer: number = -1

  aboutToAppear(): void {
    this.active = true
    this.owner = api.userId
    this.epoch = api.epoch
  }

  aboutToDisappear(): void {
    this.active = false
    clearInterval(this.timer)
    if (this.recording) this.recorder.finish(false).catch(() => {})
  }

  private slots(): number {
    const count = this.kept.filter((m: MediaRow) => !m.mime.startsWith('audio/')).length
    return (this.type === 'voice' ? 8 : 9) - count - this.photos.length
  }

  private async pick(camera: boolean): Promise<void> {
    if (this.processing || this.recording || (this.type !== 'video' && this.slots() <= 0)) return
    const movie = this.type === 'video'
    const mixed = !movie && !camera && !this.editing && this.type === 'media'
    this.processing = '选择中…'
    const batch: Asset[] = []
    const exif: ExifInfo[] = []
    try {
      const picked: PickedMedia[] = await chooseMedia(movie ? 'video' : mixed ? 'mixed' : 'image', camera, movie ? 1 : this.slots())
      if (!picked.length || !this.active) return
      if (movie) {
        this.processing = '读取视频…'
        const next = await persistAsset(this.owner, this.epoch, await video(picked[0].uri), this.draftSlot)
        if (picked[0].temporary) fileIo.unlink(picked[0].uri).catch(() => {})
        if (!this.active) {
          removeAsset(next)
          return
        }
        removeAsset(this.recordingOrVideo)
        this.recordingOrVideo = next
      } else {
        const results: Array<Asset | undefined> = new Array<Asset | undefined>(picked.length)
        const exifSlots: Array<ExifInfo | undefined> = new Array<ExifInfo | undefined>(picked.length)
        const limiter = new AsyncSemaphore(2)
        let done = 0
        await Promise.all(picked.map((entry: PickedMedia, i: number) => limiter.run(async (): Promise<void> => {
          if (!this.active) {
            if (entry.temporary) fileIo.unlink(entry.uri).catch(() => {})
            return
          }
          try {
            const info: ExifInfo = {}
            const source = entry.isVideo ? await video(entry.uri) : await photo(entry.uri, true, info)
            const persisted = await persistAsset(this.owner, this.epoch, source, this.draftSlot)
            if (!this.active) {
              removeAsset(persisted)
              return
            }
            results[i] = persisted
            exifSlots[i] = info
          } catch {
            // Retain successful selections if one item was corrupt or inaccessible.
          } finally {
            if (entry.temporary) fileIo.unlink(entry.uri).catch(() => {})
            done++
            if (this.active) this.processing = '处理 ' + done + '/' + picked.length
          }
        })))
        for (let i = 0; i < picked.length; i++) {
          if (results[i]) {
            batch.push(results[i]!)
            exif.push(exifSlots[i] ?? {})
          }
        }
        if (!this.active) {
          batch.forEach((item: Asset) => removeAsset(item))
          return
        }
        if (picked.length !== batch.length) toast('已跳过 ' + (picked.length - batch.length) + ' 个超限或无法读取的文件')
        if (!batch.length) {
          this.onChange(exif, 0)
          return
        }
        this.photos = this.photos.concat(batch)
      }
      this.onChange(exif, movie ? 1 : batch.length)
    } catch (e) {
      if (this.active) toast(errorText(e as Error))
    } finally {
      if (this.active) this.processing = ''
    }
  }

  private async start(): Promise<void> {
    if (this.processing || this.recording) return
    this.processing = '启动录音…'
    AppStorage.set('activeAudio', 0)
    try {
      await this.recorder.begin(() => this.active && this.foreground, () => { this.stop(false) })
      if (!this.active || !this.foreground) {
        await this.recorder.finish(false)
        return
      }
      this.elapsed = 0
      this.recording = true
      const start = Date.now()
      this.timer = setInterval(() => {
        this.elapsed = Math.floor((Date.now() - start) / 1000)
        if (this.elapsed >= 300) this.stop(true)
      }, 250)
    } catch (e) {
      if (this.active) toast(errorText(e as Error))
    } finally {
      if (this.active) this.processing = ''
    }
  }

  private async stop(keep: boolean, cancelled: boolean = false): Promise<void> {
    if (!this.recording) return
    clearInterval(this.timer)
    this.recording = false
    this.processing = '录音处理中…'
    try {
      const previous = this.recordingOrVideo
      const take = await this.recorder.finish(keep)
      const clip = take ? await persistAsset(this.owner, this.epoch, take, this.draftSlot) : undefined
      const next = settleRecording<Asset>(previous, clip, this.active, removeAsset)
      if (!this.active) return
      if (clip) {
        this.recordingOrVideo = next
        this.onChange([], 1)
      } else if (!cancelled) {
        toast(this.recordingOrVideo ? '录音中断，保留了原录音' : '录音已中断，请重新录制')
      }
    } catch {
      if (this.active) toast(this.recordingOrVideo ? '重录未成功，保留了原录音' : '录音未能保存，请重试')
    } finally {
      if (this.active) this.processing = ''
    }
  }

  private removeClip(): void {
    if (this.processing || this.recording) return
    removeAsset(this.recordingOrVideo)
    this.recordingOrVideo = undefined
    this.onChange([], 0)
  }

  private tileSide(): number {
    const columns = Math.min(6, Math.max(2, Math.floor((this.available + 8) / 84)))
    return Math.max(1, Math.floor((this.available - (columns - 1) * 8) / columns))
  }

  private movePhoto(from: number, to: number): void {
    if (this.processing || from < 0 || to < 0 || from >= this.photos.length || to >= this.photos.length || from === to) return
    const next = this.photos.slice()
    const moved = next.splice(from, 1)[0]
    next.splice(to, 0, moved)
    this.photos = next
    if (this.previewOpen) this.previewIndex = to
    this.onChange([], 0)
  }

  private removeLocalPhoto(uri: string): void {
    if (this.processing) return
    const idx = this.photos.findIndex((p: Asset) => p.uri === uri)
    if (idx < 0) return
    removeAsset(this.photos[idx])
    this.photos = this.photos.filter((p: Asset) => p.uri !== uri)
    if (this.previewOpen) {
      if (!this.photos.length) this.previewOpen = false
      else if (this.previewIndex >= this.photos.length) this.previewIndex = this.photos.length - 1
    }
    this.onChange([], 0)
  }

  @Builder
  tileMenu(index: number, uri: string) {
    Menu() {
      MenuItem({ content: '预览' }).onClick(() => {
        this.previewIndex = index
        this.previewOpen = true
      })
      if (index > 0) {
        MenuItem({ content: '设为首图' }).onClick(() => this.movePhoto(index, 0))
        MenuItem({ content: '前移一位' }).onClick(() => this.movePhoto(index, index - 1))
      }
      if (index < this.photos.length - 1) {
        MenuItem({ content: '后移一位' }).onClick(() => this.movePhoto(index, index + 1))
      }
      MenuItem({ content: '移除' }).contentFontColor(C.danger).onClick(() => this.removeLocalPhoto(uri))
    }
  }

  @Builder
  localPreviewModal() {
    Column() {
      if (this.photos[this.previewIndex]) {
        Row() {
          Text((this.previewIndex + 1) + ' / ' + this.photos.length)
            .fontColor(C.ink).fontSize(16).fontWeight(FontWeight.Medium).layoutWeight(1)
          if (this.previewIndex > 0) {
            Text('设为首图').fontColor(C.accent).fontSize(14).height(44).padding({ left: 8, right: 8 })
              .onClick(() => this.movePhoto(this.previewIndex, 0))
          }
          Text('移除').fontColor(C.danger).fontSize(14).height(44).padding({ left: 8, right: 8 })
            .onClick(() => this.removeLocalPhoto(this.photos[this.previewIndex].uri))
          Button({ type: ButtonType.Circle }) {
            SymbolGlyph($r('sys.symbol.xmark')).fontSize(20).fontColor([C.ink])
          }.width(44).height(44).backgroundColor(Color.Transparent).accessibilityText('关闭预览')
            .onClick(() => {
              this.previewVideoController.pause()
              this.previewOpen = false
            })
        }.width('100%').padding({ left: 16, right: 8, top: 8, bottom: 8 })
        Stack() {
          ForEach([this.photos[this.previewIndex]], (current: Asset) => {
            if (current.kind === 'video') {
              Video({
                src: current.uri,
                previewUri: current.poster?.uri,
                controller: this.previewVideoController
              }).width('100%').height('100%').objectFit(ImageFit.Contain).controls(true)
            } else {
              Image(current.uri).width('100%').height('100%').objectFit(ImageFit.Contain)
            }
          }, (current: Asset) => current.uri)
        }.layoutWeight(1).width('100%').padding({ left: 12, right: 12 })
        if (this.photos.length > 1) {
          Row({ space: 8 }) {
            Button('上一项', { type: ButtonType.Normal }).height(44).layoutWeight(1).borderRadius(12)
              .fontSize(14).fontColor(C.ink).backgroundColor(C.quiet)
              .enabled(this.previewIndex > 0)
              .onClick(() => {
                this.previewVideoController.pause()
                this.previewIndex--
              })
            Button('前移', { type: ButtonType.Normal }).height(44).layoutWeight(1).borderRadius(12)
              .fontSize(14).fontColor(C.accent).backgroundColor(C.wash)
              .enabled(this.previewIndex > 0)
              .onClick(() => this.movePhoto(this.previewIndex, this.previewIndex - 1))
            Button('后移', { type: ButtonType.Normal }).height(44).layoutWeight(1).borderRadius(12)
              .fontSize(14).fontColor(C.accent).backgroundColor(C.wash)
              .enabled(this.previewIndex < this.photos.length - 1)
              .onClick(() => this.movePhoto(this.previewIndex, this.previewIndex + 1))
            Button('下一项', { type: ButtonType.Normal }).height(44).layoutWeight(1).borderRadius(12)
              .fontSize(14).fontColor(C.ink).backgroundColor(C.quiet)
              .enabled(this.previewIndex < this.photos.length - 1)
              .onClick(() => {
                this.previewVideoController.pause()
                this.previewIndex++
              })
          }.width('100%').padding(16).constraintSize({ maxWidth: 520 })
        }
      }
    }.width('100%').height('100%').backgroundColor(C.bg)
  }

  @Builder
  tile(uri: string, id: string, videoItem: boolean, assetUri: string = '', seconds: number = 0, localIndex: number = -1) {
    Stack({ alignContent: Alignment.TopEnd }) {
      if (uri) {
        Image(uri).width('100%').height('100%').objectFit(ImageFit.Cover)
          .syncLoad(false).sourceSize({ width: 320, height: 320 })
      } else {
        Text(videoItem ? '视频' : '原图片').fontSize(13).fontColor(C.muted)
          .width('100%').height('100%').textAlign(TextAlign.Center)
      }
      if (videoItem) {
        Column() {
          Row({ space: 4 }) {
            SymbolGlyph($r('sys.symbol.video')).fontSize(14).fontColor([Color.White])
            if (seconds > 0) {
              Text(clock(seconds)).fontSize(11).fontColor(Color.White)
            }
          }.padding({ left: 6, right: 6, top: 3, bottom: 3 }).backgroundColor('#80000000').borderRadius(6)
        }.width('100%').height('100%').padding(5).alignItems(HorizontalAlign.Start).justifyContent(FlexAlign.End)
      }
      if (!id && this.progress[assetUri || uri] !== undefined) {
        Stack() {
          Progress({ type: ProgressType.Ring, value: this.progress[assetUri || uri], total: 100 })
            .width(44).height(44).color(C.action).backgroundColor(C.line)
          Text(this.progress[assetUri || uri] + '%').fontSize(11).fontColor(C.ink)
        }.width(48).height(48).backgroundColor(C.surface).borderRadius(24).align(Alignment.Center)
      } else if (!this.processing) {
        Button({ type: ButtonType.Circle }) {
          SymbolGlyph($r('sys.symbol.xmark')).fontSize(16).fontColor([C.ink])
        }.width(24).height(24).padding(0).backgroundColor(C.surface).margin(5)
        .accessibilityText('移除附件').responseRegion({ x: -15, y: -5, width: 44, height: 44 })
        .onClick(() => {
          if (this.processing) return
          if (id) {
            this.onRemove(id)
          } else {
            this.removeLocalPhoto(assetUri || uri)
          }
        })
      }
    }.width(this.tileSide()).height(this.tileSide()).backgroundColor(C.quiet).borderRadius(10).clip(true)
      .onClick(() => {
        if (!this.processing && localIndex >= 0 && localIndex < this.photos.length) {
          this.previewIndex = localIndex
          this.previewOpen = true
        }
      })
      .bindContextMenu(localIndex >= 0 && !this.processing ? this.tileMenu(localIndex, assetUri || uri) : undefined, ResponseType.LongPress)
  }

  @Builder
  voice() {
    if (!this.recording && this.recordingOrVideo) {
      ForEach([this.recordingOrVideo], (take: Asset) => {
        Recording({ item: recordingItem(take.uri, take.mime, take.seconds || 0), localPath: take.path })
      }, (take: Asset) => take.path)
    }
    if (this.recording) {
      Column({ space: 6 }) {
        Row({ space: 8 }) {
          Row().width(8).height(8).borderRadius(4).backgroundColor(C.danger)
          Text('正在录音').fontColor(C.ink).fontWeight(FontWeight.Medium).fontSize(15)
          Blank()
          Text(clock(this.elapsed) + ' / 5:00').fontColor(C.muted).fontSize(14)
        }.width('100%')
        Progress({ type: ProgressType.Linear, value: this.elapsed, total: 300 })
          .width('100%').color(C.danger).backgroundColor(C.line).margin({ bottom: 6 })
        Row({ space: 8 }) {
          if (this.recordingOrVideo) {
            Button('取消重录', { type: ButtonType.Normal }).fontSize(14).height(44).layoutWeight(1)
              .fontColor(C.ink).padding(0).backgroundColor(C.surface).borderRadius(10)
              .onClick(() => { this.stop(false, true) })
          }
          Button({ type: ButtonType.Normal }) {
            Row({ space: 6 }) {
              Row().width(11).height(11).borderRadius(2).backgroundColor(C.danger)
              Text('停止录音').fontSize(14).fontWeight(FontWeight.Medium).fontColor(C.danger)
            }
          }.height(44).layoutWeight(1).padding(0).backgroundColor(C.dangerSoft).borderRadius(10)
          .onClick(() => { this.stop(true) })
        }.width('100%')
      }.width('100%').padding(12).backgroundColor(C.quiet).borderRadius(12)
    } else if (this.recordingOrVideo) {
      if (!this.processing) {
        Row({ space: 12 }) {
          Button({ type: ButtonType.Normal }) {
            Row({ space: 6 }) {
              SymbolGlyph($r('sys.symbol.mic')).fontSize(18).fontColor([C.accent])
              Text('重录').fontSize(14).fontWeight(FontWeight.Medium).fontColor(C.accent)
            }
          }.padding(0).height(44).width(84).backgroundColor(C.wash).borderRadius(10).onClick(() => { this.start() })
          Blank()
          this.removeButton('移除录音')
        }.width('100%')
      }
    } else {
      Row({ space: 10 }) {
        SymbolGlyph($r('sys.symbol.mic')).fontSize(21).fontColor([C.accent])
        Text('开始录音').fontSize(15).fontWeight(FontWeight.Medium).fontColor(C.accent)
        Blank()
        Text('最长 5 分钟').fontSize(12).fontColor(C.muted)
      }.width('100%').constraintSize({ minHeight: 48 }).padding({ left: 14, right: 14 })
      .backgroundColor(C.wash).borderRadius(12).onClick(() => { this.start() })
    }
  }

  @Builder
  removeButton(label: string) {
    Button(label, { type: ButtonType.Normal }).fontSize(14).height(44).padding({ left: 6, right: 6 })
      .fontColor(C.danger).backgroundColor(Color.Transparent).borderRadius(8)
      .onClick(() => { this.removeClip() })
  }

  @Builder
  movie() {
    if (this.editing && this.kept.length) {
      if (this.kept[0].url) {
        Movie({ item: this.kept[0] })
      } else {
        Text('原视频暂时无法播放，保存时将保留').fontSize(13).lineHeight(20).fontColor(C.muted)
      }
    } else if (this.recordingOrVideo) {
      Column() {
        Video({ controller: this.videoController, src: this.recordingOrVideo.uri, previewUri: this.recordingOrVideo.poster?.uri })
          .width('100%').aspectRatio(1.78).objectFit(ImageFit.Contain).controls(true).borderRadius(12).clip(true)
        Row({ space: 8 }) {
          Text(clock(this.recordingOrVideo.seconds || 0) + '   ' + (this.recordingOrVideo.size / 1048576).toFixed(1) + ' MB')
            .fontColor(C.muted).fontSize(13).layoutWeight(1)
          if (!this.processing) {
            this.removeButton('移除视频')
          }
        }.width('100%').constraintSize({ minHeight: 40 })
      }.width('100%')
    }
  }

  @Builder
  picker() {
    Row({ space: 8 }) {
      Button({ type: ButtonType.Normal }) {
        Row({ space: 6 }) {
          SymbolGlyph(this.type === 'video' ? $r('sys.symbol.video') : $r('sys.symbol.picture')).fontSize(19).fontColor([C.accent])
          Text(this.type === 'video' ? '选视频' : (!this.editing && this.type === 'media' ? (this.available < 320 ? '选媒体' : '照片/视频') : '选照片')).fontSize(14)
            .fontWeight(FontWeight.Medium).fontColor(C.accent)
        }
      }.height(44).layoutWeight(1).padding(0).borderRadius(10).backgroundColor(C.wash)
      .onClick(() => { this.pick(false) })
      Button({ type: ButtonType.Normal }) {
        Row({ space: 6 }) {
          SymbolGlyph($r('sys.symbol.camera')).fontSize(19).fontColor([C.ink])
          Text(this.type === 'video' ? '拍视频' : '拍照').fontSize(14).fontColor(C.ink)
        }
      }.height(44).layoutWeight(1).padding(0).borderRadius(10).backgroundColor(C.quiet)
      .onClick(() => { this.pick(true) })
      if (this.available >= 320) {
        Text(this.limit()).fontColor(C.muted).fontSize(12)
      }
    }.width('100%')
    if (this.available < 320) {
      Text(this.limit()).fontColor(C.muted).fontSize(12)
    }
  }

  private limit(): string {
    if (this.type === 'video') return '5 分钟内，最大 500 MB'
    return this.slots() === (this.type === 'voice' ? 8 : 9) ? '最多 ' + this.slots() + ' 张' : '还可选 ' + this.slots() + ' 张'
  }

  build() {
    Column({ space: 10 }) {
      if (!this.editing && this.type === 'voice') {
        this.voice()
      }
      if (this.editing && this.type === 'voice') {
        ForEach(this.kept.filter((item: MediaRow) => item.mime.startsWith('audio/')), (row: MediaRow) => {
          if (row.url) {
            Recording({ item: row })
          } else {
            Text('原录音暂时无法播放，保存时将保留').fontSize(13).lineHeight(20).fontColor(C.muted)
          }
        }, (row: MediaRow) => row.id)
      }
      if (this.type === 'video') {
        this.movie()
      } else if (this.photos.length || this.kept.some((m: MediaRow) => !m.mime.startsWith('audio/'))) {
        Flex({ wrap: FlexWrap.Wrap, space: { main: LengthMetrics.vp(8), cross: LengthMetrics.vp(8) } }) {
          ForEach(this.kept.filter((m: MediaRow) => !m.mime.startsWith('audio/')), (row: MediaRow) => {
            this.tile(preview(row), row.id, row.mime.startsWith('video/'), '', row.duration || 0, -1)
          }, (row: MediaRow) => row.id)
          ForEach(this.photos, (item: Asset, idx: number) => {
            this.tile(item.kind === 'video' ? (item.poster?.uri || '') : item.uri, '', item.kind === 'video', item.uri, item.seconds || 0, idx)
          }, (item: Asset, idx: number) => idx + ':' + item.uri)
        }.width('100%')
        if (this.photos.length > 1 && !this.processing) {
          Text('点击预览，长按可调整顺序').fontSize(12).fontColor(C.muted)
        }
      }
      if (this.recordingOrVideo && this.progress[this.recordingOrVideo.uri] !== undefined) {
        Row({ space: 8 }) {
          Text((this.type === 'voice' ? '语音 ' : '视频 ') + this.progress[this.recordingOrVideo.uri] + '%')
            .fontSize(13).fontColor(C.muted)
          Progress({ type: ProgressType.Linear, value: this.progress[this.recordingOrVideo.uri], total: 100 }).layoutWeight(1)
            .color(C.action).backgroundColor(C.line)
        }.width('100%')
      }
      if (!this.recording && (this.type === 'video' ? !this.editing : this.slots() > 0)) {
        this.picker()
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
    .onAreaChange((_old: Area, area: Area) => { this.available = Number(area.width) })
    .bindContentCover($$this.previewOpen, this.localPreviewModal)
  }
}

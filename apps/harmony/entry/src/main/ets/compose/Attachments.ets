import { LengthMetrics } from '@kit.ArkUI'
import { Recording, Movie } from '../timeline/Playback'
import { preview } from '../timeline/TimelineModel'
import { api, C, errorText, toast } from '../core/Core'
import { Asset, choose, photo, removeAsset, video, VoiceRecorder } from './Capture'
import { persistAsset } from './Local'
import { ExifInfo, MediaRow, recordingItem, settleRecording } from './Draft'
import { Slots } from './Multipart'

function clock(seconds: number): string {
  return Math.floor(seconds / 60) + ':' + String(seconds % 60).padStart(2, '0')
}

@Component
export struct Attachments {
  @Prop editing: boolean = false
  @Prop type: string = 'text'
  @Prop kept: MediaRow[] = []
  @Link photos: Asset[]
  @Link recordingOrVideo: Asset | undefined
  @Link processing: string
  @Link recording: boolean
  @Prop progress: Slots = {}
  @State private available: number = 280
  @State elapsed: number = 0
  onRemove: (id: string) => void = () => {}
  onChange: (items: ExifInfo[], added: number) => void = () => {}
  private owner: string = ''
  private epoch: number = 0
  @StorageProp('foreground') @Watch('focusChanged') foreground: boolean = true
  @StorageProp('topPage') @Watch('focusChanged') topPage: string = 'compose'
  private active: boolean = false
  private videoController: VideoController = new VideoController()

  private focusChanged(): void {
    if (this.foreground && this.topPage === 'compose') return
    if (this.recording) this.stop(!this.recordingOrVideo)
    if (this.type === 'video' && this.recordingOrVideo) this.videoController.pause()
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
    this.processing = '选择中…'
    const batch: Asset[] = []
    const exif: ExifInfo[] = []
    try {
      const uris = await choose(movie, camera, movie ? 1 : this.slots())
      if (!uris.length || !this.active) return
      if (movie) {
        this.processing = '读取视频…'
        const next = await persistAsset(this.owner, this.epoch, await video(uris[0]))
        if (!this.active) {
          removeAsset(next)
          return
        }
        removeAsset(this.recordingOrVideo)
        this.recordingOrVideo = next
      } else {
        for (let i = 0; i < uris.length && this.active; i++) {
          this.processing = '压缩 ' + (i + 1) + '/' + uris.length
          try {
            const info: ExifInfo = {}
            exif.push(info)
            batch.push(await persistAsset(this.owner, this.epoch, await photo(uris[i], true, info)))
          } catch {
            // Retain successful selections if one photo was corrupt or inaccessible.
          }
        }
        if (!this.active) {
          batch.forEach((item: Asset) => removeAsset(item))
          return
        }
        if (uris.length !== batch.length) toast('已跳过 ' + (uris.length - batch.length) + ' 张超限或无法读取的图片')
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
      const clip = take ? await persistAsset(this.owner, this.epoch, take) : undefined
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

  @Builder
  tile(uri: string, id: string, videoItem: boolean, assetUri: string = '', seconds: number = 0) {
    Stack({ alignContent: Alignment.TopEnd }) {
      if (uri) {
        Image(uri).width('100%').height('100%').objectFit(ImageFit.Cover)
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
            const target = assetUri || uri
            removeAsset(this.photos.find((p: Asset) => p.uri === target))
            this.photos = this.photos.filter((p: Asset) => p.uri !== target)
            this.onChange([], 0)
          }
        })
      }
    }.width(this.tileSide()).height(this.tileSide()).backgroundColor(C.quiet).borderRadius(10).clip(true)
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
          Text(this.type === 'video' ? '选视频' : '选照片').fontSize(14)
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
            this.tile(preview(row), row.id, row.mime.startsWith('video/'), '', row.duration || 0)
          }, (row: MediaRow) => row.id)
          ForEach(this.photos, (item: Asset) => {
            this.tile(item.kind === 'video' ? (item.poster?.uri || '') : item.uri, '', item.kind === 'video', item.uri, item.seconds || 0)
          }, (item: Asset) => item.uri)
        }.width('100%')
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
  }
}

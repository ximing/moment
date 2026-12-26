import { LengthMetrics } from '@kit.ArkUI'
import { Recording, Movie } from '../timeline/Playback'
import { preview } from '../timeline/TimelineModel'
import { api, C, errorText, toast } from '../core/Core'
import { Asset, choose, photo, removeAsset, video, VoiceRecorder } from './Capture'
import { persistAsset } from './Local'
import { ExifInfo, MediaRow, recordingItem, settleRecording } from './Draft'
import { Slots } from './Multipart'
import { FormChip } from './Fields'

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

  @Builder
  tile(uri: string, id: string, videoItem: boolean) {
    Stack({ alignContent: Alignment.TopEnd }) {
      if (uri) {
        Image(uri).width(84).height(84).objectFit(ImageFit.Cover).borderRadius(12)
      } else {
        Text(videoItem ? '原视频' : '原图片').fontSize(13).fontColor(C.muted).backgroundColor(C.fieldBg)
          .width(84).height(84).borderRadius(12).textAlign(TextAlign.Center)
      }
      if (videoItem) {
        Text('视频').fontColor(C.bg).backgroundColor(C.ink).fontSize(12).padding(4)
          .borderRadius(6).align(Alignment.BottomStart)
      }
      if (!id && this.progress[uri] !== undefined) {
        Progress({ type: ProgressType.Ring, value: this.progress[uri], total: 100 })
          .width(38).height(38).color(C.action).backgroundColor(C.surface).borderRadius(20)
      } else if (!this.processing) {
        Button('×').width(26).height(26).fontSize(18).padding(0).fontColor(C.bg)
          .backgroundColor(C.ink).margin(4).accessibilityText('移除附件')
          .responseRegion({ x: -14, y: -4, width: 44, height: 44 })
          .onClick(() => {
            if (this.processing) return
            if (id) {
              this.onRemove(id)
            } else {
              removeAsset(this.photos.find((p: Asset) => p.uri === uri))
              this.photos = this.photos.filter((p: Asset) => p.uri !== uri)
              this.onChange([], 0)
            }
          })
      }
    }.width(84).height(84)
  }

  @Builder
  voice() {
    if (!this.recording && this.recordingOrVideo) {
      ForEach([this.recordingOrVideo], (take: Asset) => {
        Recording({ item: recordingItem(take.uri, take.mime, take.seconds || 0), localPath: take.path })
      }, (take: Asset) => take.path)
    }
    Flex({ wrap: FlexWrap.Wrap, alignItems: ItemAlign.Center,
      space: { main: LengthMetrics.vp(8), cross: LengthMetrics.vp(8) } }) {
      if (this.recording) {
        FormChip({ label: '停止录音', selected: true, tap: () => { this.stop(true) } })
        if (this.recordingOrVideo) {
          FormChip({ label: '取消重录', tap: () => { this.stop(false, true) } })
        }
        Text(clock(this.elapsed) + ' / 5:00').fontColor(C.danger).fontSize(16)
      } else if (this.recordingOrVideo) {
        if (!this.processing) {
          FormChip({ label: '重录', tap: () => { this.start() } })
          FormChip({ label: '移除', tap: () => { this.removeClip() } })
        }
      } else {
        FormChip({ label: '开始录音', selected: true, tap: () => { this.start() } })
        Text('限 5 分钟').fontSize(13).fontColor(C.muted)
      }
    }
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
            Text('原录音暂时无法播放，保存时将保留').fontSize(13).fontColor(C.muted)
          }
        }, (row: MediaRow) => row.id)
      }
      if (this.type === 'video') {
        if (this.editing && this.kept.length) {
          if (this.kept[0].url) {
            Movie({ item: this.kept[0] })
          } else {
            Text('原视频暂时无法播放，保存时将保留').fontSize(13).fontColor(C.muted)
          }
        } else if (this.recordingOrVideo) {
          Video({ controller: this.videoController, src: this.recordingOrVideo.uri, previewUri: this.recordingOrVideo.poster?.uri })
            .width('100%').aspectRatio(1.78).controls(true).borderRadius(14)
          Row({ space: 10 }) {
            Text(clock(this.recordingOrVideo.seconds || 0) + ' · ' + (this.recordingOrVideo.size / 1048576).toFixed(1) + ' MB')
              .fontColor(C.muted).fontSize(14)
            if (!this.processing) {
              FormChip({ label: '移除视频', tap: () => { this.removeClip() } })
            }
          }
        }
      } else if (this.photos.length || this.kept.length) {
        Flex({ wrap: FlexWrap.Wrap, space: { main: LengthMetrics.vp(8), cross: LengthMetrics.vp(8) } }) {
          ForEach(this.kept.filter((m: MediaRow) => !m.mime.startsWith('audio/')), (row: MediaRow) => {
            this.tile(preview(row), row.id, row.mime.startsWith('video/'))
          }, (row: MediaRow) => row.id)
          ForEach(this.photos, (item: Asset) => {
            this.tile(item.uri, '', false)
          }, (item: Asset) => item.uri)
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
        Flex({ wrap: FlexWrap.Wrap, alignItems: ItemAlign.Center,
          space: { main: LengthMetrics.vp(8), cross: LengthMetrics.vp(8) } }) {
          FormChip({ label: this.type === 'video' ? '选视频' : '选照片', tap: () => { this.pick(false) } })
          FormChip({ label: this.type === 'video' ? '拍视频' : '拍照', tap: () => { this.pick(true) } })
          Text(this.type === 'video' ? '限 5 分钟 · 500 MB' : '还可选 ' + this.slots() + ' 张')
            .fontColor(C.muted).fontSize(13)
        }
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
  }
}

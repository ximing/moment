import { LengthMetrics } from '@kit.ArkUI'
import { fileIo } from '@kit.CoreFileKit'
import { media } from '@kit.MediaKit'
import { C, errorText, toast } from '../core/Core'
import { Asset, choose, photo, removeAsset, video, VoiceRecorder } from './Capture'
import { MediaRow } from './Draft'
import { FormChip } from './Fields'

function clock(seconds: number): string {
  return Math.floor(seconds / 60) + ':' + String(seconds % 60).padStart(2, '0')
}

@Component
struct Replay {
  @Prop url: string = ''
  @Prop path: string = ''
  @State playing: boolean = false
  @StorageProp('foreground') @Watch('stop') foreground: boolean = true
  private player?: media.AVPlayer
  private file?: fileIo.File
  private version: number = 0

  aboutToDisappear(): void {
    this.stop()
  }

  private async stop(): Promise<void> {
    this.version++
    const player = this.player
    const file = this.file
    this.playing = false
    this.player = undefined
    this.file = undefined
    if (player) await player.release().catch(() => {})
    if (file) await fileIo.close(file).catch(() => {})
  }

  private async toggle(): Promise<void> {
    if (this.playing) {
      await this.stop()
      return
    }
    const version = ++this.version
    this.playing = true
    const failed = () => {
      if (version === this.version) {
        this.stop()
        toast('语音暂时无法播放')
      }
    }
    try {
      const player = await media.createAVPlayer()
      if (version !== this.version) {
        await player.release()
        return
      }
      this.player = player
      player.on('error', failed)
      player.on('stateChange', (state: media.AVPlayerState) => {
        if (version !== this.version) return
        if (state === 'initialized') player.prepare().catch(failed)
        if (state === 'prepared') player.play().catch(failed)
        if (state === 'completed') this.stop()
      })
      if (this.path) {
        const file = await fileIo.open(this.path, fileIo.OpenMode.READ_ONLY)
        if (version !== this.version) {
          await fileIo.close(file)
          return
        }
        this.file = file
        player.fdSrc = { fd: file.fd }
      } else {
        player.url = this.url
      }
    } catch {
      failed()
    }
  }

  build() {
    FormChip({ label: this.playing ? '停止回听' : '回听', tap: () => { this.toggle() } })
  }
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
  @Prop percent: number = -1
  @Prop current: string = ''
  @State elapsed: number = 0
  onRemove: (id: string) => void = () => {}
  onChange: (images: Asset[]) => void = () => {}
  @StorageProp('foreground') @Watch('focusChanged') foreground: boolean = true
  private active: boolean = false
  private videoController: VideoController = new VideoController()

  private focusChanged(): void {
    if (this.foreground) return
    if (this.recording) this.stop(true)
    if (this.type === 'video' && (this.kept.length || this.recordingOrVideo)) this.videoController.pause()
  }
  private recorder: VoiceRecorder = new VoiceRecorder()
  private timer: number = -1

  aboutToAppear(): void {
    this.active = true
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
    if (this.processing || this.recording) return
    const movie = this.type === 'video'
    this.processing = '选择中…'
    const batch: Asset[] = []
    try {
      const uris = await choose(movie, camera, movie ? 1 : this.slots())
      if (!uris.length || !this.active) return
      if (movie) {
        this.processing = '读取视频…'
        const next = await video(uris[0])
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
            batch.push(await photo(uris[i], true))
          } catch {
            // Retain successful selections if one photo was corrupt or inaccessible.
          }
        }
        if (!this.active) {
          batch.forEach((item: Asset) => removeAsset(item))
          return
        }
        if (uris.length !== batch.length) toast('已跳过 ' + (uris.length - batch.length) + ' 张超限或无法读取的图片')
        if (!batch.length) return
        this.photos = this.photos.concat(batch)
      }
      this.onChange(batch)
    } catch (e) {
      if (this.active) toast(errorText(e as Error))
    } finally {
      if (this.active) this.processing = ''
    }
  }

  private async start(): Promise<void> {
    if (this.processing || this.recording) return
    this.processing = '启动录音…'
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

  private async stop(keep: boolean): Promise<void> {
    if (!this.recording) return
    clearInterval(this.timer)
    this.recording = false
    this.processing = '录音处理中…'
    try {
      const clip = await this.recorder.finish(keep)
      if (!this.active) {
        removeAsset(clip)
        return
      }
      if (clip) {
        this.recordingOrVideo = clip
        this.onChange([])
      } else {
        toast('录音已中断，请重新录制')
      }
    } catch {
      toast('录音未能保存，请重试')
    } finally {
      if (this.active) this.processing = ''
    }
  }

  @Builder
  tile(uri: string, id: string, videoItem: boolean) {
    Stack({ alignContent: Alignment.TopEnd }) {
      Image(uri).width(84).height(84).objectFit(ImageFit.Cover).borderRadius(12)
      if (videoItem) {
        Text('视频').fontColor(C.bg).backgroundColor(C.ink).fontSize(12).padding(4)
          .borderRadius(6).align(Alignment.BottomStart)
      }
      if (this.current === uri) {
        Progress({ type: ProgressType.Ring, value: this.percent, total: 100 })
          .width(38).height(38).color(C.action).backgroundColor(C.surface).borderRadius(20)
      } else {
        Button('×').width(26).height(26).fontSize(18).padding(0).fontColor(C.bg)
          .backgroundColor(C.ink).margin(4).accessibilityText('移除附件')
          .responseRegion({ x: -14, y: -4, width: 44, height: 44 })
          .onClick(() => {
            if (id) {
              this.onRemove(id)
            } else {
              removeAsset(this.photos.find((p: Asset) => p.uri === uri))
              this.photos = this.photos.filter((p: Asset) => p.uri !== uri)
              this.onChange([])
            }
          })
      }
    }.width(84).height(84)
  }

  @Builder
  voice() {
    Flex({ wrap: FlexWrap.Wrap, alignItems: ItemAlign.Center,
      space: { main: LengthMetrics.vp(8), cross: LengthMetrics.vp(8) } }) {
      if (this.recording) {
        FormChip({ label: '停止录音', selected: true, tap: () => { this.stop(true) } })
        Text(clock(this.elapsed) + ' / 5:00').fontColor(C.danger).fontSize(16)
      } else if (this.recordingOrVideo) {
        Text(clock(this.recordingOrVideo.seconds || 0)).fontSize(16).fontColor(C.ink)
        Replay({ path: this.recordingOrVideo.path })
        FormChip({ label: '移除', tap: () => {
          removeAsset(this.recordingOrVideo)
          this.recordingOrVideo = undefined
          this.onChange([])
        } })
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
          Row({ space: 8 }) {
            Replay({ url: row.url })
            Text('保留原录音').fontSize(13).fontColor(C.muted)
          }
        }, (row: MediaRow) => row.id)
      }
      if (this.type === 'video') {
        if (this.editing && this.kept.length) {
          Video({ controller: this.videoController, src: this.kept[0].url, previewUri: this.kept[0].posterUrl })
            .width('100%').aspectRatio(1.78).controls(true).borderRadius(14)
        } else if (this.recordingOrVideo) {
          Video({ controller: this.videoController, src: this.recordingOrVideo.uri, previewUri: this.recordingOrVideo.poster?.uri })
            .width('100%').aspectRatio(1.78).controls(true).borderRadius(14)
          Row({ space: 10 }) {
            Text(clock(this.recordingOrVideo.seconds || 0) + ' · ' + (this.recordingOrVideo.size / 1048576).toFixed(1) + ' MB')
              .fontColor(C.muted).fontSize(14)
            FormChip({ label: '移除视频', tap: () => {
              removeAsset(this.recordingOrVideo)
              this.recordingOrVideo = undefined
              this.onChange([])
            } })
          }
        }
      } else if (this.photos.length || this.kept.length) {
        Flex({ wrap: FlexWrap.Wrap, space: { main: LengthMetrics.vp(8), cross: LengthMetrics.vp(8) } }) {
          ForEach(this.kept.filter((m: MediaRow) => !m.mime.startsWith('audio/')), (row: MediaRow) => {
            this.tile(row.posterUrl || row.derivedUrl || row.url, row.id, row.mime.startsWith('video/'))
          }, (row: MediaRow) => row.id)
          ForEach(this.photos, (item: Asset) => {
            this.tile(item.uri, '', false)
          }, (item: Asset) => item.uri)
        }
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

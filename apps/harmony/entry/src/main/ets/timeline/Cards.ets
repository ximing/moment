import { api, C, Nav, toast, errorText, confirmAction } from '../core/Core'
import { iconFile, iconLabel } from '../core/Icons'
import { shortTime } from '../core/Time'
import {
  Author, canEditMoment, Chain, chunkMedia, MediaItem, Moment, Named, preview, Reaction, reactionTotal, resolveMedia,
  summary, summaryIcon, templatePlace, timeLabel, visuals, mediaColumns
} from './TimelineModel'
import { Recording } from './Playback'

// Legacy rows are resolved before handing them to Image, Video or AVPlayer.
// Never attach Authorization to those components or forward it to object storage.
export async function resolveCards(posts: Moment[], detail: boolean = false): Promise<void> {
  const epoch = api.epoch
  const lookup = async (path: string): Promise<string> => {
    if (api.epoch !== epoch) return ''
    return api.get<string>(path)
  }
  await Promise.all(posts.map((post: Moment) => resolveMedia(post.media, detail, lookup)))
}

export async function removeMoment(id: string, detail: boolean): Promise<void> {
  if (!(await confirmAction('删除这条时刻？', '删除后不可恢复。'))) return
  try {
    await api.delete<void>('/api/moments/' + id)
  } catch (err) {
    const failure = err as Error
    if (failure.message !== 'MOMENT_DELETED' && failure.message !== 'MOMENT_NOT_FOUND') {
      toast(errorText(failure))
      return
    }
  }
  const current = Nav.stack[Nav.stack.length - 1]
  if (detail && current.page === 'moment' && current.id === id) Nav.back(true)
  else Nav.changed()
}

@Component
export struct TimelineIcon {
  @Prop value: string
  @Prop iconSize: number = 20

  build() {
    if (iconFile(this.value)) {
      Image($rawfile('icons/' + iconFile(this.value))).width(this.iconSize).height(this.iconSize)
        .accessibilityText(iconLabel(this.value))
    } else {
      Text(this.value).fontSize(this.iconSize).fontColor(C.ink)
    }
  }
}

// Re-resolve a single media item's signed URL after a load error (e.g. an
// expired URL restored from SWR cache or left open across signing expiry).
export async function refreshMediaUrl(item: MediaItem, original: boolean = false): Promise<string> {
  const epoch = api.epoch
  if (!api.userId) return ''
  const isVideo = item.mime.startsWith('video/')
  const targetId = isVideo ? (item.posterMediaId || '') : item.id
  if (!/^[a-zA-Z0-9_-]{1,128}$/.test(targetId)) return ''
  const query = original ? '' : '?variant=derived'
  try {
    const url = await api.get<string>('/api/media/' + targetId + query)
    if (api.epoch === epoch && /^https:\/\/[^\s]+$/i.test(url)) return url
  } catch {}
  if (!original) {
    try {
      const url = await api.get<string>('/api/media/' + targetId)
      if (api.epoch === epoch && /^https:\/\/[^\s]+$/i.test(url)) return url
    } catch {}
  }
  return ''
}

@Component
export struct Avatar {
  @Prop person: Author
  @Prop diameter: number = 36
  @State failedUrl: string = ''

  aboutToReuse(): void {
    this.failedUrl = ''
  }

  build() {
    Stack() {
      Text(Array.from(this.person.nickname.trim())[0] || '时').fontSize(this.diameter * 0.42)
        .fontWeight(FontWeight.Medium).fontColor(C.accent)
      if (this.person.avatarUrl && this.person.avatarUrl !== this.failedUrl) {
        Image(this.person.avatarUrl).width('100%').height('100%').objectFit(ImageFit.Cover)
          .syncLoad(false).sourceSize({ width: 128, height: 128 })
          .onError(() => { this.failedUrl = this.person.avatarUrl ?? '' })
      }
    }.width(this.diameter).height(this.diameter).borderRadius(this.diameter / 2).backgroundColor(C.wash)
      .clip(true).accessibilityLevel('no')
  }
}

@Component
export struct Feedback {
  @Prop message: string
  @Prop button: string = ''
  action: () => void = () => {}
  build() {
    Column({ space: 12 }) {
      Text(this.message).fontSize(15).lineHeight(23).textAlign(TextAlign.Center).fontColor(C.muted)
      if (this.button) {
        Button(this.button, { type: ButtonType.Normal }).borderRadius(12).fontSize(15)
          .backgroundColor(C.wash).fontColor(C.accent).height(44).onClick(() => this.action())
      }
    }.width('100%').padding(16)
  }
}

@Component
export struct Thumbnail {
  @Prop item: MediaItem
  @Prop decodeSize: number = 720
  @State failed: boolean = false
  @State freshUrl: string = ''
  private refreshed: boolean = false

  aboutToReuse(): void {
    this.failed = false
    this.freshUrl = ''
    this.refreshed = false
  }

  private currentSrc(): string {
    if (this.freshUrl) return this.freshUrl
    if (this.failed && this.item.mime.startsWith('image/')) return this.item.url
    return preview(this.item)
  }

  private handleError(): void {
    if (!this.failed && this.item.mime.startsWith('image/') && this.item.url && this.item.url !== preview(this.item)) {
      this.failed = true
      return
    }
    if (this.refreshed) return
    this.refreshed = true
    const id = this.item.id
    refreshMediaUrl(this.item, false).then((url: string) => {
      if (url && this.item.id === id) this.freshUrl = url
    }).catch(() => {})
  }

  build() {
    Stack() {
      if (this.currentSrc()) {
        Image(this.currentSrc())
          .width('100%').height('100%').objectFit(ImageFit.Cover)
          .syncLoad(false).sourceSize({ width: this.decodeSize, height: this.decodeSize })
          .onError(() => { this.handleError() })
      }
      if (this.item.mime.startsWith('video/')) {
        Stack() {
          Polygon({ width: 15, height: 18 }).points([[0, 0], [15, 9], [0, 18]])
            .fill(Color.White).margin({ left: 3 })
        }.width(44).height(44).borderRadius(22).backgroundColor('#70000000').accessibilityText('播放视频')
        if (this.item.duration) {
          Column() {
            Text(Math.floor(this.item.duration / 60) + ':' + String(Math.floor(this.item.duration % 60)).padStart(2, '0'))
              .fontSize(12).fontColor(Color.White).backgroundColor('#70000000').borderRadius(6)
              .padding({ left: 6, right: 6, top: 2, bottom: 2 })
          }.width('100%').height('100%').padding(6).alignItems(HorizontalAlign.End).justifyContent(FlexAlign.End)
        }
      }
    }.width('100%').height('100%').borderRadius(10).clip(true).backgroundColor(C.fieldBg)
  }
}

@Component
export struct MomentBody {
  @Prop item: Moment
  @Prop chain: Chain | undefined = undefined
  @Prop detail: boolean = false
  @Prop originName: string = ''
  @Prop paneWidth: number = 360
  onPerson: (p: Named) => void = () => {}
  onPlace: (label: string) => void = () => {}

  @Builder
  attachments(items: MediaItem[]) {
    if (items.length === 1) {
      Stack() {
        Thumbnail({ item: items[0] })
      }.width('100%').aspectRatio(Math.max(0.85, Math.min(2, (items[0].width || 4) / (items[0].height || 3))))
    } else if (items.length > 1) {
      Column() {
        ForEach(chunkMedia(items, mediaColumns(items.length, this.paneWidth)), (row: MediaItem[]) => {
          Row() {
            ForEach(row, (entry: MediaItem) => {
              Stack() {
                Thumbnail({ item: entry })
              }.width((100 / mediaColumns(items.length, this.paneWidth)).toFixed(2) + '%').aspectRatio(1).padding(2)
            }, (entry: MediaItem) => entry.id)
          }.width('100%')
        }, (row: MediaItem[]) => row.map((entry: MediaItem) => entry.id).join(','))
      }.width('100%')
    }
  }

  @Builder
  labels() {
    Flex({ wrap: FlexWrap.Wrap, alignItems: ItemAlign.Center }) {
      ForEach(this.item.persons, (p: Named) => {
        Text('@' + p.name + (p.source === 'ai' ? ' · AI' : '')).fontSize(13).fontColor(C.accent)
          .constraintSize({ minHeight: this.detail ? 22 : 40 }).padding({ right: 12 })
          .onClick(() => this.onPerson(p))
      }, (p: Named) => p.id + p.name)
      if (this.item.place?.name) {
        Row({ space: 4 }) {
          SymbolGlyph($r('sys.symbol.local')).fontSize(15).fontColor([C.subtle])
          Text(this.item.place!.name).fontSize(13).fontColor(C.muted).lineHeight(19).flexShrink(1)
        }.constraintSize({ minHeight: this.detail ? 22 : 40, maxWidth: '100%' }).padding({ right: 12 })
          .onClick(() => this.onPlace(this.item.place!.name!))
      }
      if (templatePlace(this.item)) {
        Row({ space: 4 }) {
          SymbolGlyph($r('sys.symbol.local')).fontSize(15).fontColor([C.subtle])
          Text(templatePlace(this.item)).fontSize(13).fontColor(C.muted).lineHeight(19).flexShrink(1)
        }.constraintSize({ minHeight: 22, maxWidth: '100%' }).padding({ right: 12 })
      }
      ForEach(this.item.tags, (tag: Named) => {
        Text('#' + tag.name).fontSize(13).lineHeight(22).fontColor(C.muted).padding({ right: 12 })
      }, (tag: Named) => tag.id + tag.name)
    }.width('100%')
      .margin({
        top: !this.detail && (this.item.persons.length || this.item.place?.name) ? -7 : 0,
        bottom: !this.detail && (this.item.persons.length || this.item.place?.name) ? -7 : 0
      })
  }

  @Builder
  interactions() {
    Row({ space: 10 }) {
      Flex({ wrap: FlexWrap.Wrap, alignItems: ItemAlign.Center }) {
        ForEach(this.item.reactions, (r: Reaction) => {
          Row({ space: 4 }) {
            TimelineIcon({ value: r.emoji, iconSize: 18 })
            Text(String(r.count) + (this.item.reactions.length === 1 ? ' 次回应' : ''))
              .fontSize(13).fontColor(this.item.myReaction === r.emoji ? C.accent : C.muted)
          }.height(22).margin({ right: 8 })
        }, (r: Reaction) => r.emoji + r.count)
        if (this.item.reactions.length > 1) {
          Text(reactionTotal(this.item) + ' 次回应').fontSize(13).fontColor(C.muted).height(22)
        }
      }.layoutWeight(1)
      Row({ space: 5 }) {
        SymbolGlyph($r('sys.symbol.message')).fontSize(17).fontColor([C.subtle])
        Text(this.item.commentCount ? this.item.commentCount + ' 条评论' : '写评论')
          .fontSize(13).fontColor(C.muted)
      }
    }.width('100%').padding({ top: 8 }).border({ width: { top: 1 }, color: C.line })
  }

  build() {
    Column({ space: 10 }) {
      Row({ space: 10 }) {
        Avatar({ person: this.item.author })
        Column({ space: 3 }) {
          Text(this.item.author.nickname).fontWeight(FontWeight.Medium).fontSize(15).fontColor(C.ink)
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(timeLabel(this.item, shortTime(this.item.happenedAt, this.item.happenedTzOffset), this.chain))
            .fontColor(C.muted).fontSize(12).lineHeight(17)
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        if (this.originName && !this.item.payload?.mood) {
          Row({ space: 4 }) {
            SymbolGlyph($r('sys.symbol.link')).fontSize(15).fontColor([C.subtle])
            Text(this.originName).fontSize(13).fontColor(C.muted).flexShrink(1)
              .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          }.constraintSize({ maxWidth: '39%' })
        }
        if (this.item.payload?.mood) {
          TimelineIcon({ value: this.item.payload!.mood!, iconSize: 21 })
        }
      }.width('100%')
      ForEach(this.item.media.filter((entry: MediaItem) => entry.mime.startsWith('audio/')), (entry: MediaItem) => {
        Recording({ item: entry })
      }, (entry: MediaItem) => entry.url)
      if (this.item.transcriptionStatus === 'pending') {
        Text('语音转写中…').fontSize(12).fontColor(C.muted)
      }
      if (this.item.content) {
        Text(this.item.content).fontSize(16).lineHeight(25).fontColor(C.ink).width('100%')
          .copyOption(this.detail ? CopyOptions.LocalDevice : CopyOptions.None)
      }
      if (this.item.transcript && this.item.transcript !== this.item.content) {
        Text('原始转写 · ' + this.item.transcript).fontSize(14).lineHeight(22).fontColor(C.muted)
      }
      if (!this.detail) {
        this.attachments(visuals(this.item))
      }
      if (summary(this.item, this.chain)) {
        Row({ space: 6 }) {
          if (summaryIcon(this.item, this.chain)) {
            TimelineIcon({ value: summaryIcon(this.item, this.chain), iconSize: 18 })
          }
          Text(summary(this.item, this.chain)).fontSize(14).fontColor(C.focus).layoutWeight(1)
        }.width('100%')
      }
      if (this.item.persons.length || this.item.tags.length || this.item.place?.name || this.item.payload?.geo?.place_name) {
        this.labels()
      }
      if (!this.detail) {
        this.interactions()
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
  }
}

// Per @performance/hp-arkui-replace-nested-reusable-component-by-builder and
// @performance/hp-arkui-use-object-link-to-replace-prop, render card body via
// @Builder directly inside @Reusable MomentCard to eliminate one full custom
// component layer and redundant @Prop deep copies on every scrolled card.
@Reusable
@Component
export struct MomentCard {
  @Prop post: Moment
  @Prop originName: string = ''
  @Prop chain: Chain | undefined = undefined
  @Prop filterable: boolean = false
  @Prop paneWidth: number = 360
  personAction: (person: Named) => void = () => {}
  placeAction: (label: string) => void = () => {}

  aboutToReuse(params: Record<string, Object>): void {
    if (params['post']) this.post = params['post'] as Moment
    this.originName = typeof params['originName'] === 'string' ? params['originName'] as string : ''
    this.chain = params['chain'] as Chain | undefined
    this.filterable = params['filterable'] === true
    if (typeof params['paneWidth'] === 'number') this.paneWidth = params['paneWidth'] as number
  }

  @Builder
  menu() {
    Menu() {
      MenuItem({ content: '编辑时刻' }).onClick(() => Nav.open('compose', this.post.chainId, this.post.id))
      MenuItem({ content: '删除时刻' }).contentFontColor(C.danger).onClick(() => removeMoment(this.post.id, false))
    }
  }

  private open(): void {
    Nav.open('moment', this.post.id)
  }

  @Builder
  cardAttachments(items: MediaItem[]) {
    if (items.length === 1) {
      Stack() {
        Thumbnail({ item: items[0] })
      }.width('100%').aspectRatio(Math.max(0.85, Math.min(2, (items[0].width || 4) / (items[0].height || 3))))
    } else if (items.length > 1) {
      Column() {
        ForEach(chunkMedia(items, mediaColumns(items.length, this.paneWidth)), (row: MediaItem[]) => {
          Row() {
            ForEach(row, (entry: MediaItem) => {
              Stack() {
                Thumbnail({ item: entry })
              }.width((100 / mediaColumns(items.length, this.paneWidth)).toFixed(2) + '%').aspectRatio(1).padding(2)
            }, (entry: MediaItem) => entry.id)
          }.width('100%')
        }, (row: MediaItem[]) => row.map((entry: MediaItem) => entry.id).join(','))
      }.width('100%')
    }
  }

  @Builder
  cardLabels() {
    Flex({ wrap: FlexWrap.Wrap, alignItems: ItemAlign.Center }) {
      ForEach(this.post.persons, (p: Named) => {
        Text('@' + p.name + (p.source === 'ai' ? ' · AI' : '')).fontSize(13).fontColor(C.accent)
          .constraintSize({ minHeight: 40 }).padding({ right: 12 })
          .onClick(() => this.filterable ? this.personAction(p) : this.open())
      }, (p: Named) => p.id + p.name)
      if (this.post.place?.name) {
        Row({ space: 4 }) {
          SymbolGlyph($r('sys.symbol.local')).fontSize(15).fontColor([C.subtle])
          Text(this.post.place!.name).fontSize(13).fontColor(C.muted).lineHeight(19).flexShrink(1)
        }.constraintSize({ minHeight: 40, maxWidth: '100%' }).padding({ right: 12 })
          .onClick(() => this.filterable ? this.placeAction(this.post.place!.name!) : this.open())
      }
      if (templatePlace(this.post)) {
        Row({ space: 4 }) {
          SymbolGlyph($r('sys.symbol.local')).fontSize(15).fontColor([C.subtle])
          Text(templatePlace(this.post)).fontSize(13).fontColor(C.muted).lineHeight(19).flexShrink(1)
        }.constraintSize({ minHeight: 22, maxWidth: '100%' }).padding({ right: 12 })
      }
      ForEach(this.post.tags, (tag: Named) => {
        Text('#' + tag.name).fontSize(13).lineHeight(22).fontColor(C.muted).padding({ right: 12 })
      }, (tag: Named) => tag.id + tag.name)
    }.width('100%')
      .margin({
        top: this.post.persons.length || this.post.place?.name ? -7 : 0,
        bottom: this.post.persons.length || this.post.place?.name ? -7 : 0
      })
  }

  @Builder
  cardInteractions() {
    Row({ space: 10 }) {
      Flex({ wrap: FlexWrap.Wrap, alignItems: ItemAlign.Center }) {
        ForEach(this.post.reactions, (r: Reaction) => {
          Row({ space: 4 }) {
            TimelineIcon({ value: r.emoji, iconSize: 18 })
            Text(String(r.count) + (this.post.reactions.length === 1 ? ' 次回应' : ''))
              .fontSize(13).fontColor(this.post.myReaction === r.emoji ? C.accent : C.muted)
          }.height(22).margin({ right: 8 })
        }, (r: Reaction) => r.emoji + r.count)
        if (this.post.reactions.length > 1) {
          Text(reactionTotal(this.post) + ' 次回应').fontSize(13).fontColor(C.muted).height(22)
        }
      }.layoutWeight(1)
      Row({ space: 5 }) {
        SymbolGlyph($r('sys.symbol.message')).fontSize(17).fontColor([C.subtle])
        Text(this.post.commentCount ? this.post.commentCount + ' 条评论' : '写评论')
          .fontSize(13).fontColor(C.muted)
      }
    }.width('100%').padding({ top: 8 }).border({ width: { top: 1 }, color: C.line })
  }

  @Builder
  content() {
    Column({ space: 10 }) {
      Row({ space: 10 }) {
        Avatar({ person: this.post.author })
        Column({ space: 3 }) {
          Text(this.post.author.nickname).fontWeight(FontWeight.Medium).fontSize(15).fontColor(C.ink)
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(timeLabel(this.post, shortTime(this.post.happenedAt, this.post.happenedTzOffset), this.chain))
            .fontColor(C.muted).fontSize(12).lineHeight(17)
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        if (this.originName && !this.post.payload?.mood) {
          Row({ space: 4 }) {
            SymbolGlyph($r('sys.symbol.link')).fontSize(15).fontColor([C.subtle])
            Text(this.originName).fontSize(13).fontColor(C.muted).flexShrink(1)
              .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          }.constraintSize({ maxWidth: '39%' })
        }
        if (this.post.payload?.mood) {
          TimelineIcon({ value: this.post.payload!.mood!, iconSize: 21 })
        }
      }.width('100%')
      ForEach(this.post.media.filter((entry: MediaItem) => entry.mime.startsWith('audio/')), (entry: MediaItem) => {
        Recording({ item: entry })
      }, (entry: MediaItem) => entry.url)
      if (this.post.transcriptionStatus === 'pending') {
        Text('语音转写中…').fontSize(12).fontColor(C.muted)
      }
      if (this.post.content) {
        Text(this.post.content).fontSize(16).lineHeight(25).fontColor(C.ink).width('100%')
          .copyOption(CopyOptions.None)
      }
      if (this.post.transcript && this.post.transcript !== this.post.content) {
        Text('原始转写 · ' + this.post.transcript).fontSize(14).lineHeight(22).fontColor(C.muted)
      }
      this.cardAttachments(visuals(this.post))
      if (summary(this.post, this.chain)) {
        Row({ space: 6 }) {
          if (summaryIcon(this.post, this.chain)) {
            TimelineIcon({ value: summaryIcon(this.post, this.chain), iconSize: 18 })
          }
          Text(summary(this.post, this.chain)).fontSize(14).fontColor(C.focus).layoutWeight(1)
        }.width('100%')
      }
      if (this.post.persons.length || this.post.tags.length || this.post.place?.name || this.post.payload?.geo?.place_name) {
        this.cardLabels()
      }
      this.cardInteractions()
    }.width('100%').alignItems(HorizontalAlign.Start)
      .padding({ left: 16, right: 16, top: 14, bottom: 12 }).borderRadius(16).backgroundColor(C.surface)
      .border({ width: 1, color: C.line })
      .onClick(() => this.open())
  }

  build() {
    if (canEditMoment(this.post, api.userId)) {
      Column() {
        this.content()
      }.width('100%').bindContextMenu(this.menu, ResponseType.LongPress)
    } else {
      this.content()
    }
  }
}

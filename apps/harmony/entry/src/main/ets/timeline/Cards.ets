import { api, C, Nav, toast, errorText, confirmAction } from '../core/Core'
import { iconFile, iconLabel } from '../core/Icons'
import { shortTime } from '../core/Time'
import {
  Author, canEditMoment, Chain, MediaItem, Moment, Named, preview, reactions, reactionTotal, resolveMedia, summary,
  summaryIcon, templatePlace, timeLabel, visuals, mediaColumns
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

@Component
export struct Avatar {
  @Prop person: Author
  build() {
    Stack() {
      Text(Array.from(this.person.nickname)[0] ?? '').fontSize(15).fontColor(C.focus)
      if (this.person.avatarUrl) {
        Image(this.person.avatarUrl).width(36).height(36).objectFit(ImageFit.Cover)
      }
    }.width(36).height(36).borderRadius(18).backgroundColor(C.date).clip(true)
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
        Button(this.button).backgroundColor(C.secondaryBg).fontColor(C.ink).height(44).onClick(() => this.action())
      }
    }.width('100%').padding(24)
  }
}

@Component
struct Thumbnail {
  @Prop item: MediaItem
  @State failed: boolean = false
  build() {
    Stack() {
      if (preview(this.item)) {
        Image(this.failed && this.item.mime.startsWith('image/') ? this.item.url : preview(this.item))
          .width('100%').height('100%').objectFit(ImageFit.Cover).onError(() => this.failed = true)
      }
      if (this.item.mime.startsWith('video/')) {
        Text('▶').fontSize(18).width(44).height(44).textAlign(TextAlign.Center)
          .backgroundColor(C.ink).fontColor(C.bg).borderRadius(22).accessibilityText('播放视频')
        if (this.item.duration) {
          Column() {
            Text(Math.floor(this.item.duration / 60) + ':' + String(Math.floor(this.item.duration % 60)).padStart(2, '0'))
              .fontSize(12).fontColor(C.bg).backgroundColor(C.ink).borderRadius(8)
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
  @State mediaWidth: number = 0
  onPerson: (p: Named) => void = () => {}
  onPlace: (label: string) => void = () => {}

  @Builder
  attachments(items: MediaItem[]) {
    if (items.length === 1) {
      Stack() {
        Thumbnail({ item: items[0] })
      }.width('100%').aspectRatio(Math.max(0.85, Math.min(2, (items[0].width || 4) / (items[0].height || 3))))
    } else if (items.length > 1) {
      Flex({ wrap: FlexWrap.Wrap }) {
        ForEach(items, (entry: MediaItem) => {
          Stack() {
            Thumbnail({ item: entry })
          }.width((100 / mediaColumns(items.length, this.mediaWidth)).toFixed(2) + '%').aspectRatio(1).padding(2)
        }, (entry: MediaItem) => entry.id)
      }.width('100%').onAreaChange((_old: Area, area: Area) => { this.mediaWidth = Number(area.width) })
    }
  }

  @Builder
  labels() {
    Flex({ wrap: FlexWrap.Wrap, alignItems: ItemAlign.Center }) {
      ForEach(this.item.persons, (p: Named) => {
        Text('@' + p.name + (p.source === 'ai' ? ' · AI' : '')).fontSize(13).fontColor(C.focus)
          .constraintSize({ minHeight: this.detail ? 24 : 44 }).padding({ right: 12 })
          .onClick(() => this.onPerson(p))
      }, (p: Named) => p.id + p.name)
      if (this.item.place?.name) {
        Text('⌖ ' + this.item.place!.name).fontSize(13).fontColor(C.focus)
          .constraintSize({ minHeight: this.detail ? 24 : 44 }).padding({ right: 12 })
          .onClick(() => this.onPlace(this.item.place!.name!))
      }
      if (templatePlace(this.item)) {
        Text('⌖ ' + templatePlace(this.item)).fontSize(13).fontColor(C.muted).padding({ right: 12 })
      }
      ForEach(this.item.tags, (tag: Named) => {
        Text('#' + tag.name).fontSize(13).fontColor(C.tag).padding({ right: 12, top: 4, bottom: 4 })
      }, (tag: Named) => tag.id + tag.name)
    }.width('100%')
  }

  build() {
    Column({ space: 10 }) {
      Row({ space: 10 }) {
        Avatar({ person: this.item.author })
        Column({ space: 3 }) {
          Text(this.item.author.nickname).fontWeight(FontWeight.Medium).fontSize(16).fontColor(C.ink)
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(timeLabel(this.item, shortTime(this.item.happenedAt, this.item.happenedTzOffset), this.chain))
            .fontColor(C.muted).fontSize(12)
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        if (this.item.payload?.mood) {
          TimelineIcon({ value: this.item.payload!.mood!, iconSize: 22 })
        }
      }.width('100%')
      ForEach(this.item.media.filter((entry: MediaItem) => entry.mime.startsWith('audio/')), (entry: MediaItem) => {
        Recording({ item: entry })
      }, (entry: MediaItem) => entry.url)
      if (this.item.transcriptionStatus === 'pending') {
        Text('语音转写中…').fontSize(12).fontColor(C.muted)
      }
      if (this.item.content) {
        Text(this.item.content).fontSize(16).lineHeight(25).fontColor(C.ink)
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
        Row({ space: 8 }) {
          Text(reactions(this.item)).fontSize(13).fontColor(C.muted).layoutWeight(1)
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          if (reactionTotal(this.item) > 0) {
            Text(reactionTotal(this.item) + ' 次回应').fontSize(13).fontColor(C.muted)
          }
          Text(this.item.commentCount ? this.item.commentCount + ' 条评论  ›' : '写评论  ›').fontSize(13).fontColor(C.muted)
        }.width('100%')
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
  }
}

@Component
export struct MomentCard {
  @Prop post: Moment
  @Prop chain: Chain | undefined = undefined
  @Prop filterable: boolean = false
  personAction: (person: Named) => void = () => {}
  placeAction: (label: string) => void = () => {}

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
  content() {
    Column() {
      MomentBody({ item: this.post, chain: this.chain,
        onPerson: (person: Named) => this.filterable ? this.personAction(person) : this.open(),
        onPlace: (label: string) => this.filterable ? this.placeAction(label) : this.open() })
    }.width('100%').padding(16).borderRadius(20).backgroundColor(C.surface)
      .onClick(() => this.open())
  }

  build() {
    Column() {
      if (canEditMoment(this.post, api.userId)) {
        Column() {
          this.content()
        }.width('100%').bindContextMenu(this.menu, ResponseType.LongPress)
      } else {
        this.content()
      }
    }.width('100%')
  }
}

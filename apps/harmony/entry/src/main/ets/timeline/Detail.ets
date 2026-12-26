import { api, C, Nav, Header, confirmAction, toast, errorText } from '../core/Core'
import { Avatar, Feedback, MomentBody, removeMoment, resolveCards } from './Cards'
import { Movie, Gallery } from './Playback'
import {
  Moment, MediaItem, CommentRow, Comments, EMOJIS, gallery, localTime, reactionLabel, filterParam
} from './TimelineModel'

interface CommentInput { content: string }
interface ReactionInput { emoji: string }

const reactionIcons: string[] = ['reaction-like', 'reaction-love', 'reaction-laugh', 'reaction-wow',
  'reaction-sad', 'reaction-celebrate', 'mood-love', 'reaction-clap', 'reaction-strong', 'reaction-thanks']

@Component
export struct MomentPage {
  @Prop routeId: string
  @StorageProp('revision') @Watch('reload') revision: number = 0
  @State post: Moment | undefined = undefined
  @State comments: CommentRow[] = []
  @State cursor: string = ''
  @State commentError: string = ''
  @State error: string = ''
  @State draft: string = ''
  @State sending: boolean = false
  @State fetching: boolean = false
  @State galleryOpen: boolean = false
  @State photoIndex: number = 0
  private gen: number = 0
  private commentGen: number = 0

  aboutToAppear(): void {
    this.reload()
  }

  aboutToDisappear(): void {
    this.gen++
    this.commentGen++
  }

  private reload(): void {
    this.fetchPost()
    this.fetchComments()
  }

  private async fetchPost(): Promise<void> {
    const gen = ++this.gen
    this.error = ''
    try {
      const item = await api.get<Moment>('/api/moments/' + this.routeId)
      await resolveCards([item], true)
      if (gen === this.gen) this.post = item
    } catch (err) {
      if (gen === this.gen) {
        this.error = errorText(err as Error)
        this.post = undefined
      }
    }
  }

  private async fetchComments(more: boolean = false): Promise<void> {
    if (more && (this.fetching || !this.cursor)) return
    const gen = ++this.commentGen
    this.fetching = true
    this.commentError = ''
    try {
      const path = '/api/moments/' + this.routeId + '/comments?limit=50' + filterParam('cursor', more ? this.cursor : '')
      const page = await api.get<Comments>(path)
      if (gen !== this.commentGen) return
      this.comments = more ? this.comments.concat(page.comments) : page.comments
      this.cursor = page.nextCursor ?? ''
    } catch (err) {
      if (gen === this.commentGen) this.commentError = errorText(err as Error)
    } finally {
      if (gen === this.commentGen) this.fetching = false
    }
  }

  private async react(emoji: string): Promise<void> {
    if (this.sending) return
    this.sending = true
    const endpoint = '/api/moments/' + this.routeId + '/reaction'
    try {
      if (this.post?.myReaction === emoji) {
        await api.delete<void>(endpoint)
      } else {
        const body: ReactionInput = { emoji: emoji }
        await api.put<void>(endpoint, body)
      }
      await this.syncCard()
    } catch (err) {
      toast(errorText(err as Error))
    } finally {
      this.sending = false
    }
  }

  private async syncCard(): Promise<void> {
    await this.fetchPost()
    if (this.post) AppStorage.setOrCreate('timelineTouched', this.routeId + ':' + Date.now())
  }

  private async comment(deleteId: string = ''): Promise<void> {
    if (this.sending) return
    const content = this.draft.trim()
    if (deleteId) {
      if (!(await confirmAction('删除这条评论？', '删除后不可恢复。'))) return
    } else if (!content) return
    this.sending = true
    try {
      if (deleteId) {
        await api.delete<void>('/api/comments/' + deleteId)
        this.comments = this.comments.filter((item: CommentRow) => item.id !== deleteId)
      } else {
        const body: CommentInput = { content: content }
        const created = await api.post<CommentRow>('/api/moments/' + this.routeId + '/comments', body)
        if (content === this.draft.trim()) this.draft = ''
        if (this.cursor || this.fetching || this.commentError) {
          toast('评论已发送')
          if (this.fetching || this.commentError) this.fetchComments()
        } else {
          this.comments = this.comments.concat([created])
        }
      }
      await this.syncCard()
    } catch (err) {
      toast(errorText(err as Error))
    } finally {
      this.sending = false
    }
  }

  @Builder
  fullGallery() {
    if (this.post) {
      Gallery({ pictures: gallery(this.post!), index: this.photoIndex, visible: $galleryOpen })
    }
  }

  @Builder
  mediaView() {
    ForEach(this.post!.media, (item: MediaItem) => {
      if (item.mime.startsWith('image/')) {
        Image(item.url).objectFit(ImageFit.Contain).width('100%')
          .aspectRatio((item.width || 1) / (item.height || 1)).borderRadius(14)
          .backgroundColor(C.fieldBg).accessibilityText('查看大图')
          .onClick(() => {
            this.photoIndex = gallery(this.post!).findIndex((p: MediaItem) => p.id === item.id)
            this.galleryOpen = true
          })
      } else if (item.mime.startsWith('video/')) {
        Movie({ item: item })
      }
    }, (item: MediaItem) => item.id + item.url)
  }

  @Builder
  reactionBar() {
    Flex({ wrap: FlexWrap.Wrap }) {
      ForEach(EMOJIS, (emoji: string, i: number) => {
        Row({ space: 3 }) {
          Image($rawfile('icons/' + reactionIcons[i] + '.svg')).width(22).height(22)
          Text(reactionLabel(this.post!, emoji).slice(emoji.length).trim()).fontSize(12)
            .fontColor(this.post!.myReaction === emoji ? C.selectFg : C.ink)
        }.height(44).constraintSize({ minWidth: 44 }).justifyContent(FlexAlign.Center).padding({ left: 6, right: 6 })
          .borderRadius(22).backgroundColor(this.post!.myReaction === emoji ? C.select : C.surface)
          .margin({ right: 4, bottom: 4 }).enabled(!this.sending).accessibilityText(reactionLabel(this.post!, emoji))
          .onClick(() => this.react(emoji))
      }, (emoji: string) => emoji + reactionLabel(this.post!, emoji) + (this.post!.myReaction === emoji ? 'y' : 'n'))
    }.width('100%')
  }

  @Builder
  commentList() {
    Text('评论 · ' + this.post!.commentCount).fontSize(17).fontWeight(FontWeight.Medium).fontColor(C.ink)
    ForEach(this.comments, (item: CommentRow) => {
      Row({ space: 10 }) {
        Avatar({ person: item.author })
        Column({ space: 4 }) {
          Text(item.author.nickname).fontSize(15).fontWeight(FontWeight.Medium).fontColor(C.ink)
          Text(localTime(item.createdAt)).fontSize(12).fontColor(C.muted)
          Text(item.content).fontSize(15).fontColor(C.ink).lineHeight(22).copyOption(CopyOptions.LocalDevice)
        }.alignItems(HorizontalAlign.Start).layoutWeight(1)
        if (item.author.id === api.userId) {
          Text('删除').fontSize(13).fontColor(C.danger).height(44).width(44).textAlign(TextAlign.Center)
            .enabled(!this.sending).onClick(() => this.comment(item.id))
        }
      }.width('100%').alignItems(VerticalAlign.Top)
    }, (item: CommentRow) => item.id + item.author.nickname)
    if (this.fetching) {
      LoadingProgress().width(28).height(28).color(C.action)
    } else if (this.commentError) {
      Feedback({ message: this.commentError, button: '重试', action: () => this.fetchComments(this.cursor !== '') })
    } else if (this.cursor) {
      Button('加载更多评论').fontColor(C.ink).backgroundColor(C.secondaryBg).height(44)
        .onClick(() => this.fetchComments(true))
    } else if (this.comments.length === 0) {
      Feedback({ message: '还没有评论，写下第一句回应。' })
    }
  }

  @Builder
  body() {
    Column({ space: 16 }) {
      MomentBody({ item: this.post!, detail: true })
      this.mediaView()
      this.reactionBar()
      Row({ space: 12 }) {
        Button('问助手').height(44).fontColor(C.focus).backgroundColor(C.date)
          .onClick(() => Nav.open('assistant', this.post!.chainId, this.post!.id))
        Blank()
        if (this.post!.author.id === api.userId) {
          Text('编辑').fontSize(14).fontColor(C.ink).width(44).height(44).textAlign(TextAlign.Center)
            .onClick(() => Nav.open('compose', this.post!.chainId, this.post!.id))
          Text('删除').fontSize(14).fontColor(C.danger).width(44).height(44).textAlign(TextAlign.Center)
            .onClick(() => removeMoment(this.post!.id, true))
        }
      }.width('100%')
      Divider().color(C.line)
      this.commentList()
    }.width('100%').alignItems(HorizontalAlign.Start).padding(16)
  }

  build() {
    Column() {
      Header({ title: '时刻详情', showAssistant: false, action: '刷新', onAction: () => this.reload() })
      if (this.error) {
        Feedback({ message: this.error, button: '重试', action: () => this.reload() })
      } else if (this.post) {
        Scroll() {
          this.body()
        }.align(Alignment.Top).width('100%').layoutWeight(1)
        Row({ space: 8 }) {
          TextArea({ text: this.draft, placeholder: '写评论…' }).fontSize(16).fontColor(C.ink)
            .backgroundColor(C.fieldBg).placeholderColor(C.muted).maxLines(4).maxLength(1000)
            .constraintSize({ minHeight: 44 }).layoutWeight(1).onChange((value: string) => this.draft = value)
          Button('发送').height(44).fontColor(C.actionFg).backgroundColor(C.action)
            .enabled(!this.sending && !!this.draft.trim()).onClick(() => this.comment())
        }.width('100%').padding(12).backgroundColor(C.surface)
      } else {
        LoadingProgress().color(C.action).width(32).height(32)
      }
    }.width('100%').height('100%').backgroundColor(C.bg)
      .bindContentCover($$this.galleryOpen, this.fullGallery)
  }
}

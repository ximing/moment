import { api, C, Nav, Header, confirmAction, toast, errorText } from '../core/Core'
import { RequestError, transientFailure } from '../core/Session'
import { relativeTime } from '../core/Time'
import { iconLabel } from '../core/Icons'
import { Avatar, Feedback, MomentBody, refreshMediaUrl, removeMoment, resolveCards, TimelineIcon } from './Cards'
import { Movie, Gallery } from './Playback'
import {
  Moment, MediaItem, CommentRow, commentRows, Comments, EMOJIS, gallery, canEditMoment, photoRatio, reactionLabel, reactionTotal, filterParam, retainContent
} from './TimelineModel'

interface CommentInput { content: string }
interface ReactionInput { emoji: string }

@Component
struct DetailPhoto {
  @Prop item: MediaItem
  @State ratio: number = 1
  @State freshUrl: string = ''
  private refreshed: boolean = false
  open: () => void = () => {}

  aboutToAppear(): void {
    this.ratio = photoRatio(this.item)
  }

  private handleError(): void {
    if (this.refreshed) return
    this.refreshed = true
    const id = this.item.id
    refreshMediaUrl(this.item, true).then((url: string) => {
      if (url && this.item.id === id) this.freshUrl = url
    }).catch(() => {})
  }

  build() {
    Image(this.freshUrl || this.item.url).objectFit(ImageFit.Contain).width('100%').aspectRatio(this.ratio)
      .syncLoad(false).sourceSize({ width: 1600, height: 1600 })
      .borderRadius(14).backgroundColor(C.fieldBg).accessibilityText('查看大图')
      .onComplete((event) => {
        if (event) this.ratio = photoRatio(this.item, event.width, event.height)
      })
      .onError(() => { this.handleError() })
      .onClick(this.open)
  }
}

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
  @State widthVp: number = 360
  private gen: number = 0
  private commentGen: number = 0
  private retryCommentsPage: boolean = false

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

  private async actions(): Promise<void> {
    const post = this.post
    if (!post || !canEditMoment(post, api.userId)) {
      this.reload()
      return
    }
    try {
      const action = await this.getUIContext().getPromptAction().showActionMenu({
        buttons: [{ text: '编辑', color: C.ink }, { text: '删除', color: C.danger }, { text: '刷新', color: C.ink }]
      })
      if (post.id !== this.post?.id || !canEditMoment(this.post, api.userId)) return
      if (action.index === 0) Nav.open('compose', post.chainId, post.id)
      if (action.index === 1) await removeMoment(post.id, true)
      if (action.index === 2) this.reload()
    } catch { /* The native action menu rejects on cancel. */ }
  }

  private clearDetail(reason: string, inaccessible: boolean): void {
    if (inaccessible) AppStorage.setOrCreate('timelineTouched', this.routeId + ':removed:' + Date.now())
    this.gen++
    this.commentGen++
    this.error = reason
    this.galleryOpen = false
    this.post = undefined
    this.comments = []
    this.cursor = ''
    this.fetching = false
  }

  private accessLost(err: Error): boolean {
    const reason = errorText(err)
    if (!(err instanceof RequestError) || ![401, 403, 404, 410].includes(err.status)) return false
    // A concurrently deleted comment doesn't imply that the entire moment is gone.
    if (err.message === 'COMMENT_NOT_FOUND' || err.message === 'NOT_COMMENT_AUTHOR') return false
    this.clearDetail(reason, true)
    return true
  }

  private async fetchPost(): Promise<void> {
    const gen = ++this.gen
    this.error = ''
    try {
      const item = await api.get<Moment>('/api/moments/' + this.routeId)
      await resolveCards([item], true)
      if (gen === this.gen) this.post = item
    } catch (err) {
      if (gen !== this.gen) return
      const failure = err as Error
      if (retainContent(transientFailure(failure), this.post?.id, this.routeId)) {
        this.error = errorText(failure)
      } else {
        this.clearDetail(errorText(failure), !transientFailure(failure))
      }
    }
  }

  private async fetchComments(more: boolean = false): Promise<void> {
    if (more && (this.fetching || !this.cursor)) return
    const gen = ++this.commentGen
    this.retryCommentsPage = more
    this.fetching = true
    this.commentError = ''
    try {
      const path = '/api/moments/' + this.routeId + '/comments?limit=50' + filterParam('cursor', more ? this.cursor : '')
      const page = await api.get<Comments>(path)
      if (gen !== this.commentGen) return
      this.comments = commentRows(this.comments, page.comments, more)
      this.cursor = page.nextCursor ?? ''
    } catch (err) {
      if (gen === this.commentGen && !this.accessLost(err as Error)) this.commentError = errorText(err as Error)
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
      if (!this.accessLost(err as Error)) toast(errorText(err as Error))
    } finally {
      this.sending = false
    }
  }

  private async syncCard(): Promise<void> {
    // A successful write must also update the feed if the detail reload fails.
    AppStorage.setOrCreate('timelineTouched', this.routeId + ':' + Date.now())
    await this.fetchPost()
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
        } else {
          this.comments = commentRows(this.comments, [created], true)
        }
      }
      // Re-read the first page on both writes, including comments posted by other members.
      // fetchComments invalidates any older page still in flight before the write.
      await Promise.all([this.syncCard(), this.fetchComments()])
    } catch (err) {
      if (!this.accessLost(err as Error)) toast(errorText(err as Error))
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

  private videoCount(): number {
    if (!this.post) return 0
    let count = 0
    for (const item of this.post.media) {
      if (item.mime.startsWith('video/')) count++
    }
    return count
  }

  @Builder
  mediaView() {
    ForEach(this.post!.media, (item: MediaItem) => {
      if (item.mime.startsWith('image/')) {
        DetailPhoto({ item: item, open: () => {
          this.photoIndex = gallery(this.post!).findIndex((p: MediaItem) => p.id === item.id)
          this.galleryOpen = true
        } })
      } else if (item.mime.startsWith('video/')) {
        Movie({ item: item, lazy: this.videoCount() > 1 })
      }
    }, (item: MediaItem) => item.id + item.url)
  }

  private inset(): number {
    return this.widthVp < 330 ? 12 : 16
  }

  @Builder
  reactionBar() {
    Column({ space: 4 }) {
      Row({ space: 6 }) {
        Text('回应').fontSize(15).fontWeight(FontWeight.Medium).fontColor(C.ink)
        if (reactionTotal(this.post!)) {
          Text(String(reactionTotal(this.post!))).fontSize(13).fontColor(C.muted)
        }
      }.width('100%')
      Flex({ wrap: FlexWrap.Wrap }) {
        ForEach(EMOJIS, (emoji: string) => {
          Row({ space: 3 }) {
            TimelineIcon({ value: emoji, iconSize: 21 })
            if (reactionLabel(this.post!, emoji) !== emoji) {
              Text(reactionLabel(this.post!, emoji).slice(emoji.length).trim()).fontSize(12).flexShrink(1)
                .minFontSize(10).maxFontSize(12).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                .fontColor(this.post!.myReaction === emoji ? C.accent : C.muted)
            }
          }.height(42).width(this.widthVp >= 560 ? '10%' : '20%').justifyContent(FlexAlign.Center)
            .borderRadius(12).backgroundColor(this.post!.myReaction === emoji ? C.wash : Color.Transparent)
            .enabled(!this.sending).accessibilityGroup(true)
            .accessibilityText((this.post!.myReaction === emoji ? '已选中，' : '') +
              reactionLabel(this.post!, emoji).replace(emoji, iconLabel(emoji)))
            .onClick(() => this.react(emoji))
        }, (emoji: string) => emoji + reactionLabel(this.post!, emoji) + (this.post!.myReaction === emoji ? 'y' : 'n'))
      }.width('100%')
    }.alignItems(HorizontalAlign.Start).width('100%')
  }

  @Builder
  commentList() {
    Row({ space: 6 }) {
      Text('评论').fontSize(16).fontWeight(FontWeight.Medium).fontColor(C.ink)
      Text(String(this.post!.commentCount)).fontSize(13).fontColor(C.muted)
    }.width('100%')
    ForEach(this.comments, (item: CommentRow, i: number) => {
      if (i > 0) {
        Divider().color(C.line)
      }
      Row({ space: 10 }) {
        Avatar({ person: item.author, diameter: 34 })
        Column({ space: 5 }) {
          Row({ space: 6 }) {
            Column({ space: 2 }) {
              Text(item.author.nickname).fontSize(15).fontWeight(FontWeight.Medium).fontColor(C.ink)
                .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
              Text(relativeTime(item.createdAt)).fontSize(12).lineHeight(16).fontColor(C.muted)
            }.layoutWeight(1).alignItems(HorizontalAlign.Start)
            if (item.author.id === api.userId) {
              Text('删除').fontSize(13).fontColor(C.muted).height(44).width(44).textAlign(TextAlign.End)
                .enabled(!this.sending).onClick(() => this.comment(item.id))
            }
          }.width('100%')
          Text(item.content).fontSize(16).fontColor(C.ink).lineHeight(25).copyOption(CopyOptions.LocalDevice)
        }.alignItems(HorizontalAlign.Start).layoutWeight(1)
      }.width('100%').alignItems(VerticalAlign.Top)
    }, (item: CommentRow) => item.id + ':' + item.author.nickname + ':' + (item.author.avatarUrl ?? ''))
    if (this.fetching) {
      LoadingProgress().width(28).height(28).color(C.action)
    } else if (this.commentError) {
      Feedback({ message: this.commentError, button: '重试', action: () => this.fetchComments(this.retryCommentsPage) })
    } else if (this.cursor) {
      Button('加载更多评论').fontSize(14).fontColor(C.accent).backgroundColor(Color.Transparent).height(44)
        .onClick(() => this.fetchComments(true))
    } else if (this.comments.length === 0) {
      Feedback({ message: '还没有评论，写下第一句回应。' })
    }
  }

  @Builder
  body() {
    Column({ space: 12 }) {
      Column({ space: 12 }) {
        MomentBody({ item: this.post!, detail: true })
        this.mediaView()
        Divider().color(C.line)
        this.reactionBar()
      }.width('100%').alignItems(HorizontalAlign.Start).padding({ left: this.inset(), right: this.inset(), top: 14, bottom: 10 })
        .borderRadius(16).backgroundColor(C.surface).border({ width: 1, color: C.line })
      Column({ space: 12 }) {
        this.commentList()
      }.width('100%').padding(this.inset()).borderRadius(16).backgroundColor(C.surface)
        .border({ width: 1, color: C.line })
    }.width('100%').padding({ left: this.inset(), right: this.inset(), top: 4, bottom: 20 })
  }

  build() {
    Column() {
      Header({ title: '时刻详情', momentId: this.routeId,
        action: canEditMoment(this.post, api.userId) ? '更多' : '刷新', onAction: () => this.actions() })
      if (this.post) {
        if (this.error) {
          Text('更新失败，显示上次内容 · 重试').fontSize(14).fontColor(C.danger).backgroundColor(C.dangerSoft)
            .width('100%').constraintSize({ minHeight: 44 }).padding({ left: 12, right: 12 })
            .onClick(() => this.reload())
        }
        Scroll() {
          this.body()
        }.align(Alignment.Top).width('100%').layoutWeight(1)
        Row({ space: 8 }) {
          TextArea({ text: this.draft, placeholder: '写评论…' }).fontSize(16).fontColor(C.ink)
            .backgroundColor(C.quiet).placeholderColor(C.muted).maxLines(4).maxLength(1000)
            .borderRadius(12).padding({ left: 14, right: 14, top: 11, bottom: 11 })
            .constraintSize({ minHeight: 44 }).layoutWeight(1).onChange((value: string) => this.draft = value)
          Button('发送', { type: ButtonType.Normal }).height(44).width(68).borderRadius(12)
            .fontSize(15).fontWeight(FontWeight.Medium).padding(0)
            .fontColor(this.draft.trim() ? C.actionFg : C.muted)
            .backgroundColor(this.draft.trim() ? C.action : C.quiet)
            .enabled(!this.sending && !!this.draft.trim()).onClick(() => this.comment())
        }.width('100%').padding({ left: this.inset(), right: this.inset(), top: 10, bottom: 10 })
          .alignItems(VerticalAlign.Bottom).backgroundColor(C.surface).border({ width: { top: 1 }, color: C.line })
      } else if (this.error) {
        Feedback({ message: this.error, button: '重试', action: () => this.reload() })
      } else {
        LoadingProgress().color(C.action).width(32).height(32)
      }
    }.width('100%').height('100%').backgroundColor(C.bg)
      .onAreaChange((_old: Area, area: Area) => { this.widthVp = Number(area.width) })
      .bindContentCover($$this.galleryOpen, this.fullGallery)
  }
}

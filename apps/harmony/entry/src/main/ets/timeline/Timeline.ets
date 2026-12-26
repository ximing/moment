import { C, api, Nav, Header, errorText } from '../core/Core'
import {
  Chain, describeSearch, Filter, localTime, Memories, MemoryGroup, Moment, MomentList, Named,
  Recap, Recaps, TagList, ViewDef
} from './TimelineModel'
import { Feedback, MomentCard, resolveCards } from './Cards'
import { ChainMark } from '../chains/Identity'
import { AggregatePane } from './Views'
export { MomentPage } from './Detail'
export { MemoriesPage, RecapPage } from './Review'

@Component
export struct FeedPage {
  build() {
    Timeline({ mode: 'feed' })
  }
}

@Component
export struct SearchPage {
  @Prop routeId: string = ''
  build() {
    Timeline({ mode: 'search', routeId: this.routeId })
  }
}

@Component
export struct ChainPage {
  @Prop routeId: string
  build() {
    Timeline({ mode: 'chain', routeId: this.routeId })
  }
}

function writable(c: Chain): boolean {
  return c.myRole === 'owner' || c.myRole === 'editor'
}

function tabKey(tab: ViewDef): string {
  return tab.type === 'timeline' && tab.groupBy === 'trips' ? 'trips' : tab.type
}


@Component
struct FilterPill {
  @Prop label: string
  @Prop selected: boolean
  tap: () => void = () => {}

  build() {
    Button(this.label).height(44).constraintSize({ maxWidth: 216 }).fontSize(14)
      .fontColor(this.selected ? C.bg : C.ink).backgroundColor(this.selected ? C.ink : C.surface)
      .border({ width: 1, color: this.selected ? C.ink : C.line }).onClick(() => this.tap())
  }
}

@Component
struct Timeline {
  @Prop mode: string
  @Prop routeId: string = ''
  @StorageProp('revision') @Watch('reload') revision: number = 0
  @StorageProp('timelineTouched') @Watch('updateCard') touched: string = ''
  @State chain: Chain | undefined = undefined
  @State chains: Chain[] = []
  @State tags: Named[] = []
  @State views: ViewDef[] = []
  @State view: string = 'timeline'
  @State posts: Moment[] = []
  @State pageVersion: number = 0
  @State cursor: string = ''
  @State loading: boolean = true
  @State refreshing: boolean = false
  @State loadingMore: boolean = false
  @State error: string = ''
  @State metadataError: string = ''
  @State chainId: string = ''
  @State tagId: string = ''
  @State person: Named | undefined = undefined
  @State place: string = ''
  @State published: boolean = false
  @State draft: string = ''
  @State query: string = ''
  @State parsed: string = ''
  @State memoryLabel: string = ''
  @State latest: string = ''
  private today: string = localTime(new Date().toISOString()).slice(0, 10)
  private gen: number = 0
  private metaGen: number = 0
  private tagGen: number = 0
  private scroller: Scroller = new Scroller()

  aboutToAppear(): void {
    this.chainId = this.routeId
    this.reload()
  }

  aboutToDisappear(): void {
    this.gen++
    this.metaGen++
    this.tagGen++
  }

  private reload(): void {
    this.loadMetadata()
    this.loadPage()
    if (this.mode === 'feed') this.loadTags()
  }

  private async updateCard(): Promise<void> {
    const current = this.touched
    const id = current.split(':')[0]
    if (!id || !this.posts.some((m: Moment) => m.id === id)) return
    const gen = this.gen
    try {
      const updated = await api.get<Moment>('/api/moments/' + id)
      await resolveCards([updated])
      if (current === this.touched && gen === this.gen) {
        this.posts = this.posts.map((m: Moment) => m.id === id ? updated : m)
      }
    } catch {
      // A failed isolated refresh must not discard the other records.
    }
  }

  private async loadMetadata(): Promise<void> {
    const gen = ++this.metaGen
    this.metadataError = ''
    if (this.mode === 'feed') {
      api.get<Memories>('/api/memories/today?date=' + this.today).then((data: Memories) => {
        if (gen !== this.metaGen) return
        const count = data.years.reduce((n: number, year: MemoryGroup) => n + year.moments.length, 0)
        this.memoryLabel = count ? (Number(this.today.slice(0, 4)) - data.years[0].year) +
          ' 年前的今天有 ' + count + ' 条时刻' : ''
      }).catch(() => {})
    } else if (this.mode === 'chain') {
      api.get<Recaps>('/api/chains/' + this.routeId + '/recaps').then((data: Recaps) => {
        if (gen === this.metaGen) {
          this.latest = data.recaps.find((r: Recap) => r.status === 'ready' || r.status === 'degraded')?.period ?? ''
        }
      }).catch(() => {})
    }
    try {
      if (this.routeId) {
        const detail = await api.get<Chain>('/api/chains/' + this.routeId)
        if (gen !== this.metaGen) return
        this.chain = detail
        this.views = (detail.templateManifest?.views ?? []).filter((v: ViewDef) => tabKey(v) !== 'timeline')
      } else if (this.mode === 'feed') {
        const all = await api.get<Chain[]>('/api/chains')
        if (gen !== this.metaGen) return
        this.chains = all
        if (this.chainId && !all.some((c: Chain) => c.id === this.chainId)) this.selectChain('')
      }
    } catch (err) {
      if (gen === this.metaGen) {
        this.metadataError = errorText(err as Error)
        this.chain = undefined
      }
    }
  }

  private async loadTags(): Promise<void> {
    const gen = ++this.tagGen
    this.tags = []
    if (!this.chainId) return
    try {
      const data = await api.get<TagList>('/api/chains/' + this.chainId + '/tags')
      if (gen !== this.tagGen) return
      this.tags = data.tags
      if (this.tagId && !this.tags.some((tag: Named) => tag.id === this.tagId)) {
        this.tagId = ''
        this.loadPage()
      }
    } catch (err) {
      if (gen === this.tagGen) this.metadataError = errorText(err as Error)
    }
  }

  private async loadPage(more: boolean = false): Promise<void> {
    if (more && (!this.cursor || this.loading || this.loadingMore)) return
    const gen = ++this.gen
    this.loading = !more
    this.loadingMore = more
    this.error = ''
    if (!more) {
      this.cursor = ''
      this.parsed = ''
    }
    const filter = new Filter()
    filter.chainId = this.chainId
    filter.tagId = this.tagId
    filter.published = this.published
    filter.personId = this.person?.id ?? ''
    filter.place = this.place
    filter.cursor = this.cursor
    try {
      if (this.mode === 'search' && !this.query) {
        this.posts = []
        return
      }
      const page = this.mode === 'search'
        ? await api.post<MomentList>('/api/search', filter.searchBody(this.query))
        : await api.get<MomentList>(filter.listPath(this.mode === 'chain'))
      if (gen !== this.gen) return
      const batch = page.moments ?? page.items ?? []
      await resolveCards(batch)
      if (gen !== this.gen) return
      if (!more) this.pageVersion++
      this.posts = more ? this.posts.concat(batch) : batch
      this.cursor = page.nextCursor ?? ''
      this.parsed = describeSearch(page.parsed)
    } catch (err) {
      if (gen === this.gen) {
        this.error = errorText(err as Error)
        if (!more) this.posts = []
      }
    } finally {
      if (gen === this.gen) {
        this.loading = false
        this.loadingMore = false
        this.refreshing = false
      }
    }
  }

  private selectChain(id: string): void {
    this.chainId = id
    this.tagId = ''
    this.person = undefined
    this.loadTags()
    this.restart()
  }

  private restart(): void {
    this.scroller.scrollToIndex(0)
    this.posts = []
    this.loadPage()
  }

  private search(): void {
    this.query = this.draft.trim().slice(0, 500)
    this.restart()
  }

  private resetFilters(): void {
    this.place = ''
    this.person = undefined
    if (this.mode === 'feed') {
      this.published = false
      this.selectChain('')
    } else {
      this.restart()
    }
  }

  private writeTarget(): string {
    if (!this.chainId || this.mode === 'chain') return this.chainId
    return this.chains.some((c: Chain) => c.id === this.chainId && writable(c)) ? this.chainId : ''
  }

  private canWrite(): boolean {
    if (this.mode === 'chain') return this.chain !== undefined && writable(this.chain)
    return this.mode === 'feed' && this.chains.some((c: Chain) => writable(c))
  }

  @Builder
  banner(label: () => string, tap: () => void) {
    Row({ space: 8 }) {
      Text(label()).fontSize(14).fontColor(C.focus).layoutWeight(1)
      Text('›').fontSize(22).fontColor(C.focus)
    }.width('100%').padding(14).backgroundColor(C.date).borderRadius(16).onClick(() => tap())
  }

  @Builder
  selectTags() {
    Scroll() {
      Row({ space: 8 }) {
        FilterPill({ label: '全部标签', selected: !this.tagId, tap: () => {
          this.tagId = ''
          this.restart()
        } })
        ForEach(this.tags, (tag: Named) => {
          FilterPill({ label: '#' + tag.name, selected: tag.id === this.tagId, tap: () => {
            this.tagId = tag.id
            this.restart()
          } })
        }, (tag: Named) => tag.id + tag.name)
      }
    }.scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off).width('100%').align(Alignment.Start)
  }

  @Builder
  feedFilters() {
    Scroll() {
      Row({ space: 8 }) {
        FilterPill({ label: '全部', selected: !this.chainId, tap: () => this.selectChain('') })
        ForEach(this.chains, (c: Chain) => {
          FilterPill({ label: (c.icon ? c.icon + ' ' : '') + c.name, selected: this.chainId === c.id, tap: () => this.selectChain(c.id) })
        }, (c: Chain) => c.id + c.name + c.icon)
      }
    }.scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off).width('100%').align(Alignment.Start)
    if (this.memoryLabel) {
      this.banner(() => this.memoryLabel, () => Nav.open('memories', this.today))
    }
    if (this.tags.length) {
      this.selectTags()
    }
  }

  @Builder
  chainIntro() {
    if (this.chain!.coverUrl) {
      Image(this.chain!.coverUrl).objectFit(ImageFit.Cover).width('100%').aspectRatio(2.4).borderRadius(20)
    }
    Row({ space: 10 }) {
      ChainMark({ chainId: this.chain!.id, color: this.chain!.color ?? '', icon: this.chain!.icon ?? '',
        avatarUrl: this.chain!.avatarUrl ?? '' })
      Column({ space: 4 }) {
        Text(this.chain!.description || this.chain!.name).fontSize(15).fontColor(C.ink).maxLines(3)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(this.chain!.memberCount + ' 位成员  ›').fontSize(13).fontColor(C.muted)
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      Text('助手').fontColor(C.focus).fontSize(14).height(44).width(44).textAlign(TextAlign.Center)
        .onClick(() => Nav.open('assistant', this.chain!.id))
      Button('搜索').height(44).fontSize(14).fontColor(C.ink).backgroundColor(C.surface)
        .onClick(() => Nav.open('search', this.chain!.id))
    }.width('100%').onClick(() => Nav.open('settings', this.chain!.id, 'members'))
    if (this.latest) {
      this.banner(() => this.latest + '  月度回顾', () => Nav.open('recap', this.routeId, this.latest))
    }
    if (this.views.length) {
      Scroll() {
        Row({ space: 8 }) {
          FilterPill({ label: '时间线', selected: this.view === 'timeline', tap: () => this.view = 'timeline' })
          ForEach(this.views, (v: ViewDef) => {
            FilterPill({ label: v.label, selected: this.view === tabKey(v), tap: () => this.view = tabKey(v) })
          }, (v: ViewDef) => tabKey(v))
        }
      }.scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off).width('100%').align(Alignment.Start)
    }
  }

  @Builder
  filters() {
    Column({ space: 10 }) {
      if (this.mode === 'feed') {
        this.feedFilters()
      } else if (this.mode === 'chain' && this.chain) {
        this.chainIntro()
      }
      if (this.metadataError) {
        Feedback({ message: this.metadataError, button: '重新加载', action: () => this.reload() })
      }
      if (this.parsed) {
        Text(this.parsed).fontSize(14).fontColor(C.muted)
      }
      if ((this.person || this.place) && (this.view === 'timeline' || this.view === 'trips')) {
        Flex({ wrap: FlexWrap.Wrap }) {
          if (this.person) {
            FilterPill({ label: this.person!.name + ' ×', selected: true, tap: () => {
              this.person = undefined
              this.restart()
            } })
          }
          if (this.place) {
            FilterPill({ label: this.place + ' ×', selected: true, tap: () => {
              this.place = ''
              this.restart()
            } })
          }
        }.width('100%')
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
  }

  @Builder
  empty() {
    if (this.mode === 'search' && !this.query) {
      Feedback({ message: '试试输入人物、地点或日期\n比如「去年夏天在海边」' })
    } else if (this.person || this.place || this.tagId || (this.mode === 'feed' && !!this.chainId)) {
      Feedback({ message: '没有符合条件的时刻', button: '清除筛选', action: () => this.resetFilters() })
    } else if (this.mode === 'feed' && !this.chains.length && !this.metadataError) {
      Feedback({ message: '建第一条时光链，比如「宝宝成长」', button: '开一条新的链',
        action: () => Nav.open('newChain') })
    } else {
      Feedback({ message: this.mode === 'search' ? '没有找到相关时刻，换个词试试。' : '还没有记下任何一刻' })
    }
  }

  @Builder
  navigation() {
    if (this.mode === 'feed') {
      Row({ space: 8 }) {
        Text('时刻流').fontSize(22).fontWeight(FontWeight.Bold).fontColor(C.ink)
          .layoutWeight(1).maxLines(1).minFontSize(15).maxFontSize(22)
        Text(this.published ? '按发布时间 ⇅' : '按发生时间 ⇅').fontColor(C.muted).fontSize(13).height(44)
          .onClick(() => {
            this.published = !this.published
            this.restart()
          })
        Text('助手').fontColor(C.focus).fontSize(14).height(44).width(44).textAlign(TextAlign.Center)
          .onClick(() => Nav.open('assistant', this.chainId))
        Button({ type: ButtonType.Circle }) {
          Image($r('app.media.nav_search')).width(21).height(21)
        }.width(44).height(44).backgroundColor(C.surface).accessibilityText('搜索时刻').onClick(() => Nav.open('search'))
      }.width('100%').padding({ left: 16, right: 12, top: 6, bottom: 6 })
    } else if (this.mode === 'search') {
      Header({ title: this.chain?.name ?? '搜索' })
      Row({ space: 8 }) {
        TextInput({ text: this.draft, placeholder: this.routeId ? '搜索这条链的时刻' : '搜索全部时刻' })
          .backgroundColor(C.surface).fontColor(C.ink).placeholderColor(C.muted).layoutWeight(1).height(44)
          .maxLength(500).enterKeyType(EnterKeyType.Search).cancelButton({ style: CancelButtonStyle.INPUT })
          .onChange((s: string) => {
            this.draft = s
            if (!s) this.search()
          }).onSubmit(() => this.search())
        Button('搜索').height(44).fontColor(C.actionFg).backgroundColor(C.action)
          .enabled(!!this.draft.trim()).onClick(() => this.search())
      }.width('100%').padding({ left: 12, right: 12, bottom: 8 })
    } else {
      Header({ title: this.chain?.name ?? '时光链', showAssistant: false, action: '设置', onAction: () => Nav.open('settings', this.routeId) })
    }
  }

  build() {
    Column() {
      this.navigation()
      Stack({ alignContent: Alignment.BottomEnd }) {
        Refresh({ refreshing: $$this.refreshing }) {
          List({ space: 12, scroller: this.scroller }) {
            ListItem() {
              this.filters()
            }
            if (this.view === 'timeline') {
              ForEach(this.posts, (m: Moment) => {
                ListItem() {
                  MomentCard({ post: m, chain: this.chain, filterable: true,
                    personAction: (person: Named) => {
                      this.person = this.person?.id === person.id ? undefined : person
                      this.restart()
                    },
                    placeAction: (place: string) => {
                      this.place = this.place === place ? '' : place
                      this.restart()
                    } })
                }
              }, (m: Moment) => m.id + ':' + this.pageVersion + ':' +
                JSON.stringify(m.reactions) + ':' + m.commentCount + ':' + m.myReaction)
            } else if (this.chain) {
              ListItem() {
                AggregatePane({ view: this.view, chain: this.chain!, posts: this.posts, hasMore: !!this.cursor })
              }
            }
            if (this.view === 'timeline' || this.view === 'trips') {
              ListItem() {
                Column() {
                  if (this.loading || this.loadingMore) {
                    LoadingProgress().color(C.action).width(30).height(30)
                  } else if (this.error) {
                    Feedback({ message: this.error, button: '重新加载', action: () => this.loadPage(!!this.cursor) })
                  } else if (!this.posts.length && this.view === 'timeline') {
                    this.empty()
                  } else if (this.cursor) {
                    Button('加载更多').fontColor(C.ink).backgroundColor(C.secondaryBg).height(44)
                      .onClick(() => this.loadPage(true))
                  }
                }.width('100%')
              }
            }
          }.width('100%').height('100%').padding({ left: 12, right: 12 })
            .contentEndOffset(92).onReachEnd(() => {
              if (this.view === 'timeline' && !this.error) this.loadPage(true)
            })
        }.onRefreshing(() => this.reload()).width('100%').height('100%')
        if (this.canWrite()) {
          Button({ type: ButtonType.Circle }) {
            Image($r('app.media.nav_plus')).width(25).height(25)
          }.backgroundColor(C.action).width(56).height(56)
            .margin({ right: 18, bottom: 18 }).accessibilityText('记下此刻')
            .onClick(() => Nav.open('compose', this.writeTarget()))
        }
      }.width('100%').layoutWeight(1)
    }.width('100%').height('100%').backgroundColor(C.bg)
  }
}

import { LengthMetrics } from '@kit.ArkUI'
import { C, api, Nav, Header, errorText } from '../core/Core'
import { transientFailure } from '../core/Session'
import {
  buildMediaWallRows, Chain, Filter, localTime, MediaWallItem, MediaWallRow, Memories, MemoryIndex, Moment,
  MomentList, momentReuseId, Named, Recap, Recaps, recapLabel, searchSummary, TagList, ViewDef, TimelineRows,
  writableChain, previousResults, retainContent, compactPane, headerCompose
} from './TimelineModel'
import { Feedback, MomentCard, resolveCards, Thumbnail, TimelineIcon } from './Cards'
import { readCachedChainsAsync, readCachedMomentsAsync, writeCachedChains, writeCachedMoments } from './FeedCache'
import { ChainMark, MemberMark, swatch } from '../chains/Identity'
import { fallbackColor, Member } from '../chains/ChainModel'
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

// The backing list owns stable keys and sends targeted changes to ArkUI. Only
// visible cards (and the native prefetch window) mount media or audio controls.
class MomentSource extends TimelineRows implements IDataSource {
  private listeners: Set<DataChangeListener> = new Set()

  totalCount(): number { return this.items.length }
  getData(index: number): Moment { return this.items[index] }
  registerDataChangeListener(listener: DataChangeListener): void { this.listeners.add(listener) }
  unregisterDataChangeListener(listener: DataChangeListener): void { this.listeners.delete(listener) }

  resetView(): void {
    this.listeners.forEach((l: DataChangeListener) => l.onDataReloaded())
  }

  extend(batch: Moment[]): void {
    const first = this.items.length
    this.append(batch)
    for (let i = first; i < this.items.length; i++) {
      this.listeners.forEach((l: DataChangeListener) => l.onDataAdd(i))
    }
  }

  finish(id: string, ticket: number, post?: Moment): void {
    const index = this.complete(id, ticket, post)
    if (index < 0) return
    this.listeners.forEach((l: DataChangeListener) => {
      if (post) l.onDataChange(index)
      else l.onDataDelete(index)
    })
  }
}

class WallRowSource implements IDataSource {
  items: MediaWallRow[] = []
  private listeners: Set<DataChangeListener> = new Set()

  totalCount(): number { return this.items.length }
  getData(index: number): MediaWallRow { return this.items[index] }
  registerDataChangeListener(listener: DataChangeListener): void { this.listeners.add(listener) }
  unregisterDataChangeListener(listener: DataChangeListener): void { this.listeners.delete(listener) }

  replace(next: MediaWallRow[]): void {
    this.items = next
    this.listeners.forEach((l: DataChangeListener) => l.onDataReloaded())
  }
}

function tabKey(tab: ViewDef): string {
  return tab.type === 'timeline' && tab.groupBy === 'trips' ? 'trips' : tab.type
}


@Component
struct FilterPill {
  @Prop label: string
  @Prop selected: boolean
  @Prop removable: boolean = false
  tap: () => void = () => {}

  build() {
    Stack() {
      Row({ space: 5 }) {
        Text(this.label).fontSize(14).fontWeight(this.selected ? FontWeight.Medium : FontWeight.Normal)
          .fontColor(this.selected ? C.accent : C.muted).constraintSize({ maxWidth: 174 })
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        if (this.removable) {
          SymbolGlyph($r('sys.symbol.xmark')).fontSize(15).fontColor([C.accent])
        }
      }.height(32).padding({ left: 12, right: 12 }).borderRadius(10)
        .backgroundColor(this.selected ? C.wash : Color.Transparent)
    }.height(44).onClick(() => this.tap())
      .accessibilityText((this.removable ? '清除筛选，' : '') + this.label + (this.selected ? '，已选中' : ''))
  }
}

@Component
struct ChainFilter {
  @Prop item: Chain
  @Prop selected: boolean
  tap: () => void = () => {}

  build() {
    Stack() {
      Row({ space: 6 }) {
        if (this.item.avatarUrl) {
          Image(this.item.avatarUrl).width(22).height(22).borderRadius(11).objectFit(ImageFit.Cover)
        } else {
          Stack() {
            Circle().width('100%').height('100%').fill(swatch(this.item.color || fallbackColor(this.item.id)))
              .opacity(this.item.icon ? 0.15 : 1)
            if (this.item.icon) {
              TimelineIcon({ value: this.item.icon, iconSize: 14 })
            }
          }.width(this.item.icon ? 22 : 9).height(this.item.icon ? 22 : 9).borderRadius(11)
            .clip(true)
        }
        Text(this.item.name).fontSize(14).fontColor(this.selected ? C.accent : C.ink)
          .fontWeight(this.selected ? FontWeight.Medium : FontWeight.Normal)
          .constraintSize({ maxWidth: 132 }).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      }.height(32).padding({ left: 8, right: 10 }).borderRadius(10)
        .backgroundColor(this.selected ? C.wash : Color.Transparent)
    }.height(44).onClick(() => this.tap())
      .accessibilityText(this.item.name + (this.selected ? '，已选中' : ''))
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
  private rows: MomentSource = new MomentSource()
  private wallRows: WallRowSource = new WallRowSource()
  private chainNames: Map<string, string> = new Map()
  @State rowCount: number = 0
  @State wallCount: number = 0
  @State wallColumns: number = 3
  @State paneWidth: number = 360
  @State tripRows: Moment[] = []
  @State compact: boolean = false
  @State filterMenu: boolean = true
  @State inset: number = 16
  @State writeInHeader: boolean = false
  @State displayedQuery: string = ''
  private readonly handlePersonFilter = (person: Named): void => {
    this.person = this.person?.id === person.id ? undefined : person
    this.restart()
  }
  private readonly handlePlaceFilter = (place: string): void => {
    this.criteria.place = this.criteria.place === place ? '' : place
    this.restart()
  }
  @StorageProp('chainList') @Watch('sharedChainsChanged') sharedChains: Chain[] = []
  @StorageProp('removedChain') @Watch('removeChain') removedChain: string = ''
  private chainVersion: number = 0
  private allowedChains?: Set<string>
  private loadedScope?: string
  @State cursor: string = ''
  @State loading: boolean = true
  @State refreshing: boolean = false
  @State loadingMore: boolean = false
  @State retryMore: boolean = false
  @StorageProp('foreground') @Watch('checkDate') foreground: boolean = true
  @StorageProp('topPage') @Watch('checkDate') topPage: string = 'feed'
  @State error: string = ''
  @State metadataError: string = ''
  @State criteria: Filter = new Filter()
  @State person: Named | undefined = undefined
  @State draft: string = ''
  @State query: string = ''
  @State parsed: string = ''
  @State memoryLabel: string = ''
  @State latest: Recap | undefined = undefined
  @State failedCover: string = ''
  private memories: MemoryIndex = new MemoryIndex()
  private today: string = localTime(new Date().toISOString()).slice(0, 10)
  private gen: number = 0
  private metaGen: number = 0
  private tagGen: number = 0
  private scroller: Scroller = new Scroller()
  private focused: boolean = false

  aboutToAppear(): void {
    this.criteria.chainId = this.routeId
    if (this.mode === 'feed') {
      if (this.sharedChains.length) this.acceptChains(this.sharedChains.slice())
      else this.hydrateChains()
    }
    this.hydrateCache()
    this.reload()
  }

  private cacheKey(): string {
    if (this.mode === 'feed' && !this.criteria.chainId && !this.criteria.tagId &&
      !this.criteria.place && !this.person && !this.criteria.published) return 'feed'
    if (this.mode === 'chain' && this.routeId && !this.criteria.tagId &&
      !this.criteria.place && !this.person) return 'chain-' + this.routeId
    return ''
  }

  private hydrateChains(): void {
    const owner = api.userId
    if (!owner) return
    const version = this.chainVersion
    readCachedChainsAsync(owner).then((cached: Chain[]) => {
      if (!cached.length || owner !== api.userId || version !== this.chainVersion || this.chains.length) return
      this.acceptChains(cached)
    }).catch(() => {})
  }

  private hydrateCache(): void {
    const key = this.cacheKey()
    const owner = api.userId
    if (!key || !owner) return
    const expectedScope = this.mode + ':' + this.criteria.chainId
    readCachedMomentsAsync(owner, key).then((cached: Moment[]) => {
      // Only hydrate if no live response has populated this view yet.
      if (!cached.length || owner !== api.userId || this.loadedScope || this.rows.items.length ||
        this.cacheKey() !== key) return
      this.rows.replace(cached)
      this.rows.resetView()
      this.loadedScope = expectedScope
      this.syncRows()
      this.loading = false
    }).catch(() => {})
  }

  aboutToDisappear(): void {
    this.gen++
    this.metaGen++
    this.tagGen++
    this.rows.replace([])
    this.wallRows.replace([])
  }

  private rebuildMediaWall(): void {
    if (this.view !== 'media-wall') return
    const next = buildMediaWallRows(this.rows.items, this.wallColumns)
    this.wallRows.replace(next)
    this.wallCount = next.length
  }

  private syncRows(): void {
    this.rowCount = this.rows.items.length
    if (this.view === 'trips') this.tripRows = this.rows.items.slice()
    if (this.view === 'media-wall') this.rebuildMediaWall()
  }

  private changeView(key: string): void {
    if (key === this.view) return
    this.view = key
    this.tripRows = key === 'trips' ? this.rows.items.slice() : []
    if (key === 'media-wall') {
      this.rebuildMediaWall()
    } else if (this.wallCount) {
      this.wallRows.replace([])
      this.wallCount = 0
    }
    this.scroller.scrollToIndex(0)
  }

  private discardRows(): void {
    this.rows.replace([])
    this.rows.resetView()
    this.syncRows()
    this.cursor = ''
    this.parsed = ''
    this.displayedQuery = ''
    this.loadedScope = undefined
    this.retryMore = false
  }

  private invalidatePage(message: string): void {
    this.gen++
    this.discardRows()
    this.loading = false
    this.loadingMore = false
    this.refreshing = false
    this.error = message
  }

  private removeChain(): void {
    const id = this.removedChain.split(':')[0]
    if (!id || (this.routeId && this.routeId !== id)) return
    this.metaGen++
    this.memories.removeChain(id)
    this.allowedChains?.delete(id)
    this.memoryLabel = this.memories.label(this.today, this.allowedChains)
    this.chains = this.chains.filter((item: Chain) => item.id !== id)
    if (this.criteria.chainId === id) {
      this.chain = undefined
      this.views = []
      this.latest = undefined
      this.view = 'timeline'
      this.tripRows = []
      this.clearChainFilter()
    } else if (this.rows.removeChain(id)) {
      this.rows.resetView()
      this.syncRows()
    }
  }

  private clearChainFilter(): void {
    this.tagGen++
    this.tags = []
    this.person = undefined
    this.criteria.clear(this.mode !== 'feed')
    this.invalidatePage('已离开所选时光链，刷新后查看其他时刻')
  }

  private sharedChainsChanged(): void {
    if (this.mode !== 'feed') return
    this.chainVersion++
    this.metadataError = ''
    this.acceptChains(this.sharedChains.slice())
  }

  private acceptChains(chains: Chain[]): void {
    const allowed = new Set(chains.map((c: Chain) => c.id))
    const removed = !this.allowedChains || this.chains.some((c: Chain) => !allowed.has(c.id))
    this.allowedChains = allowed
    this.chains = chains
    this.chainNames = new Map<string, string>()
    for (const c of chains) this.chainNames.set(c.id, c.name)
    this.memoryLabel = this.memories.label(this.today, allowed)
    if (this.criteria.chainId && !this.allowedChains.has(this.criteria.chainId)) {
      this.clearChainFilter()
    } else if (removed && this.rows.restrictTo(chains)) {
      this.rows.resetView()
      this.syncRows()
    }
  }

  private checkDate(): void {
    if (!this.foreground || this.topPage !== 'feed' || this.mode !== 'feed') return
    const today = localTime(new Date().toISOString()).slice(0,10)
    if (today !== this.today) this.loadMetadata()
  }

  private reload(): void {
    this.loadMetadata()
    this.loadPage()
    if (this.mode === 'feed') this.loadTags()
  }

  private async updateCard(): Promise<void> {
    const parts = this.touched.split(':')
    const id = parts[0]
    const ticket = this.rows.begin(id)
    if (parts[1] === 'removed') {
      if (ticket < 0) this.rows.withdraw(id)
      else this.rows.finish(id, ticket)
      this.syncRows()
      return
    }
    if (ticket < 0) return
    try {
      const updated = await api.get<Moment>('/api/moments/' + id)
      if (this.allowedChains && !this.allowedChains.has(updated.chainId)) {
        this.rows.finish(id, ticket)
      } else {
        await resolveCards([updated])
        this.rows.finish(id, ticket, updated)
      }
    } catch (err) {
      if (!transientFailure(err as Error)) this.rows.finish(id, ticket)
    }
    this.syncRows()
  }

  private async loadMetadata(): Promise<void> {
    const gen = ++this.metaGen
    const version = this.chainVersion
    this.metadataError = ''
    if (this.mode === 'feed') {
      const today = localTime(new Date().toISOString()).slice(0,10)
      if (today !== this.today) {
        this.memories.update([])
        this.memoryLabel = ''
      }
      this.today = today
      api.get<Memories>('/api/memories/today?date=' + this.today).then((data: Memories) => {
        if (gen !== this.metaGen) return
        this.memories.update(data.years)
        this.memoryLabel = this.memories.label(this.today, this.allowedChains)
      }).catch((err: Error) => {
        if (gen !== this.metaGen || transientFailure(err)) return
        this.memories.update([])
        this.memoryLabel = ''
      })
    } else if (this.mode === 'chain') {
      api.get<Recaps>('/api/chains/' + this.routeId + '/recaps').then((data: Recaps) => {
        if (gen === this.metaGen) {
          this.latest = data.recaps[0]
        }
      }).catch(() => {})
    }
    try {
      if (this.routeId) {
        const detail = await api.get<Chain>('/api/chains/' + this.routeId)
        if (gen !== this.metaGen) return
        this.failedCover = ''
        this.chain = detail
        const mediaWallTab: ViewDef = { label: '媒体墙', type: 'media-wall' }
        const templateViews = (detail.templateManifest?.views ?? []).filter((v: ViewDef) => tabKey(v) !== 'timeline')
        this.views = [mediaWallTab].concat(templateViews)
      } else if (this.mode === 'feed') {
        const all = await api.get<Chain[]>('/api/chains')
        if (gen !== this.metaGen || version !== this.chainVersion) return
        this.acceptChains(all)
        if (api.userId) writeCachedChains(api.userId, all)
      }
    } catch (err) {
      if (gen === this.metaGen && version === this.chainVersion) {
        this.metadataError = errorText(err as Error)
        if (!transientFailure(err as Error)) {
          this.chain = undefined
          this.views = []
          this.view = 'timeline'
          this.latest = undefined
          if (this.mode === 'feed') this.acceptChains([])
          this.invalidatePage(this.metadataError)
        }
      }
    }
  }

  private async loadTags(): Promise<void> {
    const gen = ++this.tagGen
    if (!this.criteria.chainId) {
      this.tags = []
      return
    }
    try {
      const data = await api.get<TagList>('/api/chains/' + this.criteria.chainId + '/tags')
      if (gen !== this.tagGen) return
      this.tags = data.tags
      if (this.criteria.tagId && !this.tags.some((tag: Named) => tag.id === this.criteria.tagId)) {
        this.criteria.tagId = ''
        this.restart()
      }
    } catch (err) {
      if (gen === this.tagGen) {
        if (!transientFailure(err as Error)) this.tags = []
        this.metadataError = errorText(err as Error)
      }
    }
  }

  private async loadPage(more: boolean = false): Promise<void> {
    if (more && (!this.cursor || this.loading || this.loadingMore)) return
    const gen = ++this.gen
    this.rows.startPage()
    this.loading = !more
    this.loadingMore = more
    this.error = ''
    this.retryMore = more
    const scope = this.mode + ':' + this.criteria.chainId
    const membership = this.allowedChains
    const filter = this.criteria
    filter.personId = this.person?.id ?? ''
    filter.cursor = more ? this.cursor : ''
    try {
      if (this.mode === 'search' && !this.query) {
        this.discardRows()
        return
      }
      const page = this.mode === 'search'
        ? await api.post<MomentList>('/api/search', filter.searchBody(this.query))
        : await api.get<MomentList>(filter.listPath(this.mode === 'chain'))
      if (gen !== this.gen) return
      const batch = page.moments ?? page.items ?? []
      await resolveCards(batch)
      if (gen !== this.gen) return
      // A newer membership response revokes rows in flight. A previously
      // cached list must not hide moments from a chain that was just joined.
      const available = this.allowedChains && this.allowedChains !== membership ?
        batch.filter((m: Moment) => this.allowedChains!.has(m.chainId)) : batch
      if (more) {
        this.rows.extend(available)
      } else {
        this.rows.replace(available)
        this.rows.resetView()
        this.loadedScope = scope
        this.displayedQuery = this.query
        const key = this.cacheKey()
        if (key && api.userId) writeCachedMoments(api.userId, key, available)
      }
      this.syncRows()
      this.cursor = page.nextCursor ?? ''
      if (this.mode === 'search') this.parsed = searchSummary(this.parsed, more, page.parsed)
    } catch (err) {
      if (gen === this.gen) {
        this.error = errorText(err as Error)
        if (!retainContent(transientFailure(err as Error), this.loadedScope, scope)) this.discardRows()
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
    this.criteria.chainId = id
    this.tags = []
    this.criteria.tagId = ''
    this.person = undefined
    this.loadTags()
    this.restart()
  }

  private restart(): void {
    this.scroller.scrollToIndex(0)
    // A replacement search keeps its previous cards visible, but the old
    // pagination cursor must never be submitted with the new query or filters.
    if (this.mode === 'search' && this.query) {
      this.cursor = ''
      this.parsed = ''
    } else {
      this.discardRows()
    }
    this.loadPage()
  }

  private search(): void {
    this.query = this.draft.trim().slice(0, 500)
    this.restart()
  }

  private resetFilters(): void {
    this.criteria.clear(this.mode !== 'feed')
    this.person = undefined
    if (this.mode === 'feed') this.loadTags()
    this.restart()
  }

  private writeTarget(): string {
    if (!this.criteria.chainId || this.mode === 'chain') return this.criteria.chainId
    return this.chains.some((c: Chain) => c.id === this.criteria.chainId && writableChain(c)) ? this.criteria.chainId : ''
  }

  private canWrite(): boolean {
    if (this.mode === 'chain') return this.chain !== undefined && writableChain(this.chain)
    return this.mode === 'feed' && this.chains.some((c: Chain) => writableChain(c))
  }

  @Builder
  memoryBanner() {
    Stack({ alignContent: Alignment.End }) {
      Image($r('app.media.landscape')).objectFit(ImageFit.Cover).width('50%').height(66)
        .constraintSize({ maxWidth: 158 }).accessibilityLevel('no')
      Column({ space: 5 }) {
        Row({ space: 4 }) {
          Text('那年今日').fontSize(16).fontWeight(FontWeight.Medium).fontColor(C.accent)
          SymbolGlyph($r('sys.symbol.chevron_right')).fontSize(13).fontColor([C.accent])
        }
        Text(this.memoryLabel).fontSize(12).lineHeight(17).fontColor(C.ink)
          .maxLines(2).constraintSize({ maxWidth: '62%' }).textOverflow({ overflow: TextOverflow.Ellipsis })
      }.width('100%').alignItems(HorizontalAlign.Start).padding({ left: this.inset })
    }.width('100%').height(66).backgroundColor(C.wash).borderRadius(16).clip(true)
      .accessibilityGroup(true).accessibilityText('那年今日，' + this.memoryLabel)
      .onClick(() => Nav.open('memories', this.today))
  }

  @Builder
  selectTags() {
    Scroll() {
      Row({ space: 8 }) {
        FilterPill({ label: '全部标签', selected: !this.criteria.tagId, tap: () => {
          this.criteria.tagId = ''
          this.restart()
        } })
        ForEach(this.tags, (tag: Named) => {
          FilterPill({ label: '#' + tag.name, selected: tag.id === this.criteria.tagId, tap: () => {
            this.criteria.tagId = tag.id
            this.restart()
          } })
        }, (tag: Named) => tag.id + tag.name)
      }
    }.scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off).width('100%').align(Alignment.Start)
  }

  @Builder
  chainMenu() {
    Menu() {
      MenuItem({ content: '全部时光链' }).selected(!this.criteria.chainId).selectIcon(true)
        .onClick(() => this.selectChain(''))
      ForEach(this.chains, (chain: Chain) => {
        MenuItem({ content: chain.name }).selected(this.criteria.chainId === chain.id).selectIcon(true)
          .onClick(() => this.selectChain(chain.id))
      }, (chain: Chain) => chain.id + chain.name)
    }
  }

  @Builder
  feedFilters() {
    Row({ space: 8 }) {
      if (this.filterMenu) {
        Row() {
          Button({ type: ButtonType.Normal }) {
            Row({ space: 6 }) {
              SymbolGlyph($r('sys.symbol.rectangle_on_rectangle')).fontSize(16).fontColor([C.muted])
              Text(this.chains.find((c: Chain) => c.id === this.criteria.chainId)?.name || '全部时光链')
                .fontSize(14).fontWeight(FontWeight.Medium).fontColor(this.criteria.chainId ? C.accent : C.ink)
                .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).flexShrink(1)
              SymbolGlyph($r('sys.symbol.chevron_down')).fontSize(12).fontColor([C.muted])
            }.height(32).padding({left: 12,right: 12}).borderRadius(16).backgroundColor(C.surface)
          }.height(44).borderRadius(18).padding(0).backgroundColor(Color.Transparent)
            .bindMenu(this.chainMenu)
        }.layoutWeight(1)
      } else {
        Scroll() {
          Row({ space: 2 }) {
            FilterPill({ label: '全部', selected: !this.criteria.chainId, tap: () => this.selectChain('') })
            ForEach(this.chains, (c: Chain) => {
              ChainFilter({ item: c, selected: this.criteria.chainId === c.id, tap: () => this.selectChain(c.id) })
            }, (c: Chain) => c.id + c.name + c.icon + c.color + c.avatarUrl)
          }
        }.scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off).layoutWeight(1).align(Alignment.Start)
          .fadingEdge(true,{ fadingEdgeLength: LengthMetrics.vp(14) })
        Divider().vertical(true).height(16).color(C.line)
      }
      Row({ space: 4 }) {
        SymbolGlyph($r('sys.symbol.sort')).fontSize(16).fontColor([C.subtle])
        Text(this.criteria.published ? '发布时间' : '发生时间').fontColor(C.muted).fontSize(13)
      }.height(44).accessibilityGroup(true)
        .accessibilityText(this.criteria.published ? '按发布时间排序，点击切换' : '按发生时间排序，点击切换')
        .onClick(() => {
          this.criteria.published = !this.criteria.published
          this.restart()
        })
    }.width('100%')
    if (this.tags.length) {
      this.selectTags()
    }
    if (this.memoryLabel) {
      this.memoryBanner()
    }
  }

  @Builder
  chainIntro() {
    if (this.chain!.coverUrl && this.chain!.coverUrl !== this.failedCover) {
      ForEach([this.chain!.coverUrl!], (url: string) => {
        Image(url).objectFit(ImageFit.Cover).width('100%').aspectRatio(2.4).borderRadius(16)
          .onError(() => { this.failedCover = url })
      }, (url: string) => url)
    }
    Row({ space: 10 }) {
      ChainMark({ chainId: this.chain!.id, color: this.chain!.color ?? '', icon: this.chain!.icon ?? '',
        avatarUrl: this.chain!.avatarUrl ?? '' })
      Column({ space: 4 }) {
        Text(this.chain!.description || this.chain!.name).fontSize(15).fontColor(C.ink).maxLines(3)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(this.chain!.memberCount + ' 位成员').fontSize(13).fontColor(C.muted)
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      Row() {
        ForEach((this.chain!.membersPreview ?? []).slice(0, this.compact ? 2 : 4), (member: Member, i: number) => {
          MemberMark({ member: member, diameter: 28 })
            .margin({ left: i === 0 ? 0 : -8 }).zIndex(4 - i)
        }, (member: Member) => member.userId + member.nickname + member.avatarUrl)
      }.height(44).accessibilityText(this.chain!.memberCount + ' 位协作人')
      SymbolGlyph($r('sys.symbol.chevron_right')).fontSize(13).fontColor([C.subtle])
    }.width('100%').padding({ top: 4, bottom: 4 }).onClick(() => Nav.open('settings', this.chain!.id, 'members'))
    if (recapLabel(this.latest)) {
      Row({ space: 10 }) {
        SymbolGlyph($r('sys.symbol.calendar')).fontSize(19).fontColor([C.accent])
        Text(recapLabel(this.latest)).layoutWeight(1).fontSize(15).fontColor(C.ink).fontWeight(FontWeight.Medium)
        SymbolGlyph($r('sys.symbol.chevron_right')).fontSize(13).fontColor([C.subtle])
      }.width('100%').constraintSize({ minHeight: 52 }).padding({ left: 16, right: 12 })
        .backgroundColor(C.wash).borderRadius(16).onClick(() => {
          if (this.latest) Nav.open('recap', this.routeId, this.latest.period)
        })
    }
  }

  @Builder
  templateTabs() {
    if (this.views.length) {
      Scroll() {
        Row({ space: 8 }) {
          FilterPill({ label: '时间线', selected: this.view === 'timeline', tap: () => this.changeView('timeline') })
          ForEach(this.views, (v: ViewDef) => {
            FilterPill({ label: v.label, selected: this.view === tabKey(v), tap: () => this.changeView(tabKey(v)) })
          }, (v: ViewDef) => tabKey(v))
        }
      }.scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off).width('100%').align(Alignment.Start)
        .backgroundColor(C.bg).padding({ top: 2, bottom: 6 })
    }
  }

  @Builder
  filters() {
    Column({ space: 6 }) {
      if (this.mode === 'feed' && (this.chains.length || this.criteria.chainId || this.rowCount)) {
        this.feedFilters()
      } else if (this.mode === 'chain' && this.chain) {
        this.chainIntro()
      }
      if (this.metadataError && this.metadataError !== this.error) {
        Feedback({ message: this.metadataError, button: '重新加载', action: () => this.reload() })
      }
      if (this.parsed) {
        Text(this.parsed).fontSize(13).lineHeight(20).fontColor(C.muted)
      }
      if ((this.person || this.criteria.place) && (this.view === 'timeline' || this.view === 'trips')) {
        Flex({ wrap: FlexWrap.Wrap }) {
          if (this.person) {
            FilterPill({ label: this.person!.name, removable: true, selected: true, tap: () => {
              this.person = undefined
              this.restart()
            } })
          }
          if (this.criteria.place) {
            FilterPill({ label: this.criteria.place, removable: true, selected: true, tap: () => {
              this.criteria.place = ''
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
      Column({ space: 8 }) {
        Stack() {
          SymbolGlyph($r('sys.symbol.magnifyingglass')).fontSize(21).fontColor([C.accent])
        }.width(40).height(40).borderRadius(12).backgroundColor(C.surface).margin({ bottom: 4 })
        Text('试试输入人物、地点或日期').fontSize(16).fontColor(C.ink).fontWeight(FontWeight.Medium)
        Text('比如「去年夏天在海边」').fontSize(14).fontColor(C.muted)
      }.width('100%').padding({ top: 24, bottom: 16 })
    } else if (this.person || this.criteria.place || this.criteria.tagId || (this.mode === 'feed' && !!this.criteria.chainId)) {
      Feedback({ message: '没有符合条件的时刻', button: '清除筛选', action: () => this.resetFilters() })
    } else if (this.mode === 'feed' && !this.chains.length && !this.metadataError) {
      Column({space: 10}) {
        Image($r('app.media.landscape')).width(168).height(70).borderRadius(16).accessibilityLevel('no')
          .margin({bottom: 8})
        Text('创建第一条时光链').fontSize(18).fontWeight(FontWeight.Medium).fontColor(C.ink)
        Text('把旅行、成长或日常的点滴收在一起。').fontSize(14).lineHeight(21)
          .fontColor(C.muted).textAlign(TextAlign.Center)
        Button('新建时光链').fontSize(15).fontColor(C.actionFg).backgroundColor(C.action)
          .height(44).padding({left: 24,right: 24}).margin({top: 10}).onClick(() => Nav.open('newChain'))
        Button('接受邀请').height(44).fontSize(14).fontColor(C.accent).backgroundColor(Color.Transparent)
          .onClick(() => Nav.open('invite'))
      }.width('100%').padding({top: this.compact ? 12 : 44,bottom: 16})
    } else if (this.canWrite()) {
      Feedback({ message: '还没有记下任何一刻', button: '记下此刻', action: () => Nav.open('compose',this.writeTarget()) })
    } else {
      Feedback({ message: this.mode === 'search' ? '没有找到相关时刻，换个词试试。' : '还没有记下任何一刻' })
    }
  }

  @Builder
  navButton(resource: Resource, label: string, action: () => void) {
    Button({ type: ButtonType.Circle }) {
      SymbolGlyph(resource).fontSize(21).fontColor([C.ink])
    }.width(44).height(44).backgroundColor(Color.Transparent).accessibilityText(label).onClick(() => action())
  }

  @Builder
  composeAction() {
    Button({ type: ButtonType.Circle }) {
      Row() {
        SymbolGlyph($r('sys.symbol.plus')).fontSize(this.writeInHeader ? 18 : 21).fontColor([C.actionFg])
      }.width(this.writeInHeader ? 34 : 46).aspectRatio(1).backgroundColor(C.action).borderRadius(23).justifyContent(FlexAlign.Center)
    }.backgroundColor(Color.Transparent).width(this.writeInHeader ? 44 : 46).aspectRatio(1)
      .accessibilityText('记下此刻').onClick(() => Nav.open('compose', this.writeTarget()))
  }

  @Builder
  navigation() {
    if (this.mode === 'feed') {
      Row({ space: 4 }) {
        Text('时刻流').fontSize(24).fontWeight(FontWeight.Bold).fontColor(C.ink)
          .layoutWeight(1).maxLines(1).minFontSize(18).maxFontSize(23)
        this.navButton($r('sys.symbol.wand_and_stars'), '问问时刻', () => Nav.open('assistant', this.criteria.chainId))
        this.navButton($r('sys.symbol.magnifyingglass'), '搜索时刻', () => Nav.open('search'))
        if (this.writeInHeader && this.canWrite()) {
          this.composeAction()
        }
      }.width('100%').height(56)
        .padding({ left: this.inset, right: this.writeInHeader && this.canWrite() ? this.inset : 6 })
    } else if (this.mode === 'search') {
      Header({ title: this.chain?.name ?? '搜索' })
      Row({ space: 8 }) {
        Row({ space: 8 }) {
          SymbolGlyph($r('sys.symbol.magnifyingglass')).fontSize(18).fontColor([C.subtle])
          TextInput({ text: this.draft, placeholder: this.routeId ? '搜索这条链的时刻' : '搜索全部时刻' })
            .backgroundColor(Color.Transparent).fontColor(C.ink).placeholderColor(C.muted).layoutWeight(1).height(44)
            .fontSize(15).padding({ left: 0, right: 4 })
            .id('moment-search-' + this.routeId).defaultFocus(true).enableKeyboardOnFocus(true)
            .onAreaChange((_old: Area, area: Area) => {
              if (this.focused || Number(area.width) <= 0) return
              this.focused = true
              try { this.getUIContext().getFocusController().requestFocus('moment-search-' + this.routeId) } catch {}
            })
            .maxLength(500).enterKeyType(EnterKeyType.Search).cancelButton({ style: CancelButtonStyle.INPUT })
            .onChange((s: string) => {
              this.draft = s
              if (!s) this.search()
            }).onSubmit(() => this.search())
        }.layoutWeight(1).height(46).padding({ left: 12, right: 4 }).backgroundColor(C.surface)
          .borderRadius(13).border({ width: 1, color: C.line })
        Button('搜索').height(44).width(48).padding(0).fontColor(C.accent).fontSize(15).backgroundColor(Color.Transparent)
          .enabled(!!this.draft.trim()).onClick(() => this.search())
      }.width('100%').padding({ left: this.inset, right: this.inset, bottom: 8 })
    } else {
      Row({ space: 4 }) {
        this.navButton($r('sys.symbol.arrow_left'), '返回', () => { Nav.back() })
        Text(this.chain?.name ?? '时光链').fontWeight(FontWeight.Bold).fontSize(19).fontColor(C.ink)
          .layoutWeight(1).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        this.navButton($r('sys.symbol.wand_and_stars'), '问问时刻', () => Nav.open('assistant', this.routeId))
        this.navButton($r('sys.symbol.magnifyingglass'), '搜索这条链', () => Nav.open('search', this.routeId))
        this.navButton($r('sys.symbol.gearshape'), '链设置', () => Nav.open('settings', this.routeId))
        if (this.writeInHeader && this.canWrite()) {
          this.composeAction()
        }
      }.width('100%').height(this.compact ? 48 : 56).padding({ left: 6, right: 8 })
    }
  }

  @Builder
  results() {
    if (this.view === 'timeline') {
      LazyForEach(this.rows, (m: Moment) => {
        ListItem() {
          MomentCard({ post: m, chain: this.chain, filterable: true,
            originName: this.chainNames.get(m.chainId) ?? '',
            paneWidth: this.paneWidth,
            personAction: this.handlePersonFilter,
            placeAction: this.handlePlaceFilter })
            .reuseId(momentReuseId(m, api.userId))
        }
      }, (m: Moment) => this.rows.key(m.id))
    } else if (this.view === 'media-wall') {
      if (this.wallCount === 0 && !this.loading) {
        ListItem() {
          Feedback({ message: this.cursor ? '当前已加载的时刻还没有照片或视频，可在下方加载更多' : '这条链还没有照片或视频' })
        }
      } else {
        LazyForEach(this.wallRows, (row: MediaWallRow) => {
          ListItem() {
            if (row.kind === 'header') {
              Row() {
                Text(row.label).fontSize(15).fontWeight(FontWeight.Medium).fontColor(C.ink).layoutWeight(1)
                Text(row.count + ' 项').fontSize(12).fontColor(C.muted)
              }.width('100%').padding({ top: 6, bottom: 2 })
            } else {
              Row() {
                ForEach(row.items, (entry: MediaWallItem) => {
                  Stack() {
                    Thumbnail({ item: entry.media, decodeSize: 360 })
                  }.width((100 / row.count).toFixed(2) + '%').aspectRatio(1).padding(2)
                    .accessibilityText((entry.media.mime.startsWith('video/') ? '视频，' : '照片，') + entry.happenedAt)
                    .onClick(() => Nav.open('moment', entry.momentId))
                }, (entry: MediaWallItem) => entry.momentId + ':' + entry.media.id)
              }.width('100%')
            }
          }
        }, (row: MediaWallRow) => row.key)
      }
    } else if (this.chain) {
      ListItem() {
        AggregatePane({ view: this.view, chain: this.chain!, posts: this.tripRows, hasMore: !!this.cursor })
      }
    }
    if (this.view === 'timeline' || this.view === 'trips' || this.view === 'media-wall') {
      ListItem() {
        Column() {
          if (this.loading || this.loadingMore) {
            LoadingProgress().color(C.action).width(30).height(30)
          } else if (this.error && (!this.rowCount || this.retryMore)) {
            Feedback({ message: this.error, button: '重新加载', action: () => this.retryMore ? this.loadPage(true) : this.reload() })
          } else if (!this.rowCount && this.view === 'timeline') {
            this.empty()
          } else if (this.cursor) {
            Button('加载更多').fontSize(14).fontColor(C.accent).backgroundColor(Color.Transparent).height(44)
              .onClick(() => this.loadPage(true))
          }
        }.width('100%')
      }
    }
  }

  build() {
    Column() {
      this.navigation()
      if (this.mode === 'search' && this.loading && this.rowCount) {
        Text(previousResults(this.displayedQuery, true)).width('100%').fontColor(C.muted).fontSize(14).padding(12)
      } else if (this.error && this.rowCount && !this.retryMore) {
        Text(this.mode === 'search' ? previousResults(this.displayedQuery, false) : '刷新失败，已保留上次内容 · 重试')
          .width('100%').fontColor(C.danger).fontSize(14).constraintSize({ minHeight: 44 })
          .padding(12).backgroundColor(C.dangerSoft).onClick(() => this.reload())
      }
      Stack({ alignContent: Alignment.BottomEnd }) {
        Refresh({ refreshing: $$this.refreshing }) {
          List({ space: 12, scroller: this.scroller }) {
            ListItem() {
              this.filters()
            }
            if (this.mode === 'chain' && this.views.length > 0) {
              ListItemGroup({ header: this.templateTabs, space: 12 }) {
                this.results()
              }
            } else {
              this.results()
            }
          }.width('100%').height('100%').padding({ left: this.inset, right: this.inset })
            .cachedCount(4)
            .sticky(StickyStyle.Header).contentEndOffset(this.writeInHeader || !this.canWrite() ? 20 : 92).onReachEnd(() => {
              if ((this.view === 'timeline' || this.view === 'media-wall') && !this.error) this.loadPage(true)
            })
        }.onRefreshing(() => this.reload()).width('100%').height('100%')
        if (this.canWrite() && !this.writeInHeader) {
          Row() {
            this.composeAction()
          }.margin({ right: this.inset, bottom: this.inset })
        }
      }.width('100%').layoutWeight(1)
    }.width('100%').height('100%').backgroundColor(C.bg)
      .onAreaChange((_old: Area, area: Area) => {
        const width = Number(area.width)
        const height = Number(area.height)
        if (width <= 0 || height <= 0) return
        const nextInset = width < 330 ? 12 : 16
        this.inset = nextInset
        const innerWidth = Math.max(200, Math.round(width - nextInset * 2 - 32))
        if (Math.abs(innerWidth - this.paneWidth) >= 24) this.paneWidth = innerWidth
        this.compact = compactPane(width, height)
        this.filterMenu = width < 480
        this.writeInHeader = headerCompose(this.mode, width, height)
        const nextCols = width >= 720 ? 5 : width >= 520 ? 4 : 3
        if (nextCols !== this.wallColumns) {
          this.wallColumns = nextCols
          if (this.view === 'media-wall') this.rebuildMediaWall()
        }
      })
  }
}

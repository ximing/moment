import { api, C, Header, errorText } from '../core/Core'
import { Feedback, MomentCard, resolveCards } from './Cards'
import { localTime, matchesRecap, Memories, memoryDate, MemoryGroup, Moment, momentReuseId, Recap } from './TimelineModel'

@Component
export struct MemoriesPage {
  @Prop routeId: string = ''
  @StorageProp('revision') @Watch('reload') revision: number = 0
  @StorageProp('timelineTouched') @Watch('reload') touched: string = ''
  @State groups: MemoryGroup[] = []
  @State loading: boolean = true
  @State error: string = ''
  @State inset: number = 16
  @State paneWidth: number = 360
  private date: string = ''
  private gen: number = 0

  aboutToDisappear(): void {
    this.gen++
  }

  aboutToAppear(): void {
    this.date = memoryDate(this.routeId, localTime(new Date().toISOString()).slice(0, 10))
    this.reload()
  }

  private async reload(): Promise<void> {
    const gen = ++this.gen
    this.loading = true
    this.error = ''
    try {
      const data = await api.get<Memories>('/api/memories/today?date=' + encodeURIComponent(this.date))
      if (gen !== this.gen) return
      await Promise.all(data.years.map((group: MemoryGroup) => resolveCards(group.moments)))
      if (gen === this.gen) this.groups = data.years
    } catch (err) {
      if (gen === this.gen) this.error = errorText(err as Error)
    } finally {
      if (gen === this.gen) this.loading = false
    }
  }

  build() {
    Column() {
      Header({ title: '那年今日 · ' + this.date.slice(5) })
      if (this.error) {
        Feedback({ message: this.error, button: '重试', action: () => this.reload() })
      } else if (this.loading) {
        LoadingProgress().width(32).height(32).color(C.action)
      } else if (!this.groups.length) {
        Feedback({ message: '往年的今天还没有记录。' })
      } else {
        List({ space: 12 }) {
          ForEach(this.groups, (group: MemoryGroup) => {
            ListItem() {
              Row({ space: 8 }) {
                Text(group.year + ' 年').fontSize(18).fontWeight(FontWeight.Medium).fontColor(C.ink)
                Text(group.moments.length + ' 条时刻').fontSize(13).fontColor(C.muted)
              }.width('100%').padding({ top: 8 })
            }
            ForEach(group.moments, (item: Moment) => {
              ListItem() {
                MomentCard({ post: item, paneWidth: this.paneWidth })
                  .reuseId(momentReuseId(item, api.userId))
              }
            }, (item: Moment) => item.id)
          }, (group: MemoryGroup) => String(group.year))
        }.layoutWeight(1).width('100%').padding({ left: this.inset, right: this.inset })
          .cachedCount(4).contentEndOffset(24)
      }
    }.width('100%').height('100%').backgroundColor(C.bg)
      .onAreaChange((_old: Area, area: Area) => {
        const w = Number(area.width)
        if (w <= 0) return
        this.inset = w < 330 ? 12 : 16
        const inner = Math.max(200, Math.round(w - this.inset * 2 - 32))
        if (Math.abs(inner - this.paneWidth) >= 24) this.paneWidth = inner
      })
  }
}

function markdownLine(line: string): string {
  return line.replace(/^#{1,3} /, '').replace(/^- /, '· ').replace(/\*\*([^*]+)\*\*/g, '$1')
}

@Component
export struct RecapPage {
  @Prop routeId: string
  @Prop extra: string
  @StorageProp('revision') @Watch('reload') revision: number = 0
  @StorageProp('timelineTouched') @Watch('reload') touched: string = ''
  @State recap: Recap | undefined = undefined
  @State highlights: Moment[] = []
  @State highlightVersion: number = 0
  @State error: string = ''
  @State inset: number = 16
  @State paneWidth: number = 360
  private gen: number = 0

  aboutToDisappear(): void {
    this.gen++
  }

  aboutToAppear(): void {
    this.reload()
  }

  private async highlight(id: string): Promise<Moment | null> {
    try {
      return await api.get<Moment>('/api/moments/' + id)
    } catch {
      return null
    }
  }

  private async reload(): Promise<void> {
    const gen = ++this.gen
    this.error = ''
    try {
      const data = await api.get<Recap>('/api/chains/' + this.routeId + '/recaps/' + this.extra)
      if (gen !== this.gen) return
      if (!matchesRecap(data, this.routeId, this.extra)) {
        this.error = '回顾加载失败，请重试'
        return
      }
      this.recap = data
      const items = await Promise.all(data.highlights.map((id: string) => this.highlight(id)))
      if (gen !== this.gen) return
      const available = items.filter((m: Moment | null) => m !== null) as Moment[]
      await resolveCards(available)
      if (gen === this.gen) {
        this.highlights = available
        this.highlightVersion = gen
      }
    } catch (err) {
      if (gen === this.gen) this.error = errorText(err as Error)
    }
  }

  build() {
    Column() {
      Header({ title: this.extra + ' 回顾' + (this.recap?.status === 'degraded' ? '（简版）' : '') })
      if (this.error) {
        Feedback({ message: this.error, button: '重试', action: () => this.reload() })
      } else if (this.recap) {
        List({ space: 12 }) {
          ListItem() {
            Column({ space: 8 }) {
              ForEach(this.recap.content.split('\n'), (line: string) => {
                if (line.trim()) {
                  Text(markdownLine(line)).fontSize(line.startsWith('#') ? 18 : 16).fontColor(C.ink).lineHeight(25)
                    .fontWeight(line.startsWith('#') ? FontWeight.Medium : FontWeight.Normal)
                    .copyOption(CopyOptions.LocalDevice)
                }
              }, (line: string, i: number) => i + ':' + line)
            }.width('100%').alignItems(HorizontalAlign.Start).padding(this.inset).backgroundColor(C.surface).borderRadius(16)
              .border({ width: 1, color: C.line })
          }
          if (this.highlights.length > 0) {
            ListItem() {
              Text('高光时刻').fontSize(17).fontColor(C.ink).fontWeight(FontWeight.Medium).padding({ top: 8 })
            }
            ForEach(this.highlights, (post: Moment) => {
              ListItem() {
                MomentCard({ post: post, paneWidth: this.paneWidth })
                  .reuseId(momentReuseId(post, api.userId))
              }
            }, (post: Moment) => post.id + ':' + this.highlightVersion)
          }
        }.layoutWeight(1).width('100%').padding({ left: this.inset, right: this.inset })
          .cachedCount(4).contentEndOffset(24)
      } else {
        LoadingProgress().width(32).height(32).color(C.action)
      }
    }.width('100%').height('100%').backgroundColor(C.bg)
      .onAreaChange((_old: Area, area: Area) => {
        const w = Number(area.width)
        if (w <= 0) return
        this.inset = w < 330 ? 12 : 16
        const inner = Math.max(200, Math.round(w - this.inset * 2 - 32))
        if (Math.abs(inner - this.paneWidth) >= 24) this.paneWidth = inner
      })
  }
}

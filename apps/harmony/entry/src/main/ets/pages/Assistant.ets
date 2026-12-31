import { C, Header, Nav, api, toast, errorText, confirmAction, context } from '../core/Core'
import { Message, Thread, Reference, Frame, readConversation, questionDraft } from '../core/Model'
import { shortTime } from '../core/Time'
import { Avatar } from '../timeline/Cards'
import { Turn } from '../core/Stream'
import { pieces, Piece } from '../core/MessageText'
import { RequestError } from '../core/Session'

interface ListResult { threads: Thread[] }
interface Detail { thread: Thread; messages: Message[] }
interface Input { content: string; context?: Scope }
interface Scope { chainId?: string; momentId?: string }

const path = '/api/agent/threads'

@Component
export struct Assistant {
  @Prop @Watch('reopen') visit: number = 0
  @Prop routeId: string = ''
  @Prop extra: string = ''
  @StorageProp('memoryPressure') @Watch('trimMemory') memoryPressure: number = 0
  @State threads: Thread[] = []
  @State messages: Message[] = []
  @State history: boolean = false
  @State selected: string = ''
  @State draft: string = ''
  @State busy: boolean = false
  @State problem: string = ''
  @State unavailable: boolean = false
  @State loading: boolean = false
  @State phase: string = ''
  @State streamingId: string = ''
  @State streamingContent: string = ''
  @State streamingPieces: Piece[] = []
  @State streamingMoments: Reference[] = []
  private scroller: Scroller = new Scroller()
  private turn?: Turn
  private generation: number = 0
  private serial: number = 0
  private scrollTimer: number = -1
  private flushTimer: number = -1
  private bufferedText: string = ''
  private bufferedMoments: Reference[] = []
  private parsedCache: Map<string, Piece[]> = new Map()
  private autoFollow: boolean = true

  aboutToAppear(): void { this.reopen() }

  private trimMemory(): void {
    this.parsedCache.clear()
  }

  private reopen(): void {
    this.history = false
    this.autoFollow = true
    if (this.messages.length || this.streamingId) this.bottom(true)
    // A turn continues while the sheet is hidden. Do not invalidate its callbacks.
    if (!this.busy) this.load()
  }

  aboutToDisappear(): void {
    this.generation++
    clearTimeout(this.scrollTimer)
    clearTimeout(this.flushTimer)
    this.turn?.cancel()
  }

  private bottom(force: boolean = false): void {
    if (!force && !this.autoFollow) return
    const gen = this.generation
    clearTimeout(this.scrollTimer)
    this.scrollTimer = setTimeout(() => {
      if (this.generation === gen && !this.history && (force || this.autoFollow)) {
        this.scroller.scrollEdge(Edge.Bottom)
      }
    }, 30)
  }

  private cachedPieces(content: string): Piece[] {
    const cached = this.parsedCache.get(content)
    if (cached) return cached
    const parsed = pieces(content)
    if (this.parsedCache.size >= 100) this.parsedCache.clear()
    this.parsedCache.set(content, parsed)
    return parsed
  }

  private flushStream(): void {
    clearTimeout(this.flushTimer)
    this.flushTimer = -1
    if (!this.streamingId) return
    if (this.streamingContent !== this.bufferedText) {
      this.streamingContent = this.bufferedText
      this.streamingPieces = pieces(this.bufferedText)
    }
    if (this.streamingMoments.length !== this.bufferedMoments.length) {
      this.streamingMoments = this.bufferedMoments.slice()
    }
    this.bottom()
  }

  private scheduleStreamFlush(): void {
    if (this.flushTimer !== -1) return
    // Slightly widen throttle once a long reply grows large to keep frame times smooth.
    const delay = this.bufferedText.length > 1200 ? 100 : 50
    this.flushTimer = setTimeout(() => { this.flushStream() }, delay)
  }

  private clearStream(): void {
    clearTimeout(this.flushTimer)
    this.flushTimer = -1
    this.streamingId = ''
    this.streamingContent = ''
    this.streamingPieces = []
    this.streamingMoments = []
    this.bufferedText = ''
    this.bufferedMoments = []
  }

  private fail(e: Error): void {
    if (e instanceof RequestError && e.status === 503) {
      this.unavailable = true
      this.problem = '助手还没接上'
    }
    else if (e instanceof RequestError && e.status === 409) this.problem = '这条对话正在回答'
    else this.problem = errorText(e)
  }

  private async load(): Promise<void> {
    if (this.busy) return
    const gen = ++this.generation
    this.loading = true
    const current = (): boolean => gen === this.generation
    this.problem = ''
    try {
      const data = await readConversation(this.selected,
        async (): Promise<Thread[]> => (await api.get<ListResult>(path)).threads,
        async (key: string): Promise<Message[]> => (await api.get<Detail>(path + '/' + key)).messages, current)
      if (!data || !current()) return
      this.threads = data.threads
      this.selected = data.selected
      this.messages = data.messages
      if (!this.history && data.messages.length) this.bottom()
    } catch (e) { if (current()) this.fail(e as Error) }
    finally { if (current()) this.loading = false }
  }

  private async select(key: string): Promise<void> {
    if (this.busy) return
    const gen = ++this.generation
    this.problem = ''
    this.selected = key
    this.loading = !!key
    this.messages = []
    this.history = false
    if (!key) return
    try {
      const data = await api.get<Detail>(path + '/' + key)
      if (gen === this.generation) {
        this.messages = data.messages
        this.bottom()
      }
    } catch (e) { if (gen === this.generation) this.fail(e as Error) }
    finally { if (gen === this.generation) this.loading = false }
  }

  private async remove(key: string): Promise<void> {
    if (this.busy || !await confirmAction('删除对话','这条对话将无法恢复。')) return
    try {
      await api.delete<void>(path + '/' + key)
      if (this.history && !this.busy) { this.generation++; this.loading = false }
      this.threads = this.threads.filter((t: Thread) => t.id !== key)
      if (this.selected === key) this.select('')
    } catch (e) { this.fail(e as Error) }
  }

  private async link(part: Piece): Promise<void> {
    if (!part.kind || !part.target) return
    if (part.kind !== 'http') {
      Nav.openRelated(part.kind,part.target,part.period || '')
      return
    }
    try { await context().openLink(part.target) } catch { toast('无法打开这个链接') }
  }

  private applyFrame(frame: Frame): void {
    const d = frame.data
    if (frame.event === 'status') {
      this.phase = d.phase === 'thinking' ? '正在想…' : '正在检索…'
    } else if (frame.event === 'navigate') {
      if (d.target === 'moment' && d.momentId) Nav.openRelated('moment',d.momentId)
      if (d.target === 'chain' && d.chainId) Nav.openRelated('chain',d.chainId)
      if (d.target === 'recap' && d.chainId && d.period) Nav.openRelated('recap',d.chainId,d.period)
    } else if (frame.event === 'error') {
      this.problem = '助手暂时没有回答，请稍后重试'
    } else {
      if (d.thread) this.threads = [d.thread].concat(this.threads.filter((t: Thread) => t.id !== d.thread?.id))
      for (const m of d.moments || []) {
        if (!this.bufferedMoments.some((r: Reference) => r.id === m.id)) this.bufferedMoments.push(m)
      }
      if (d.message) {
        this.bufferedText = d.message.content
        if (d.message.moments?.length) this.bufferedMoments = d.message.moments.slice()
        this.flushStream()
      } else {
        if (d.text) this.bufferedText += d.text
        if (d.moments?.length) this.flushStream()
        else this.scheduleStreamFlush()
      }
    }
  }

  private async send(suggestion: string = ''): Promise<void> {
    const input = questionDraft(this.draft,suggestion)
    const text = input.text
    const restore = this.draft.trim() === text
    if (this.busy || !text) return
    const gen = ++this.generation
    this.busy = true
    this.history = false
    this.autoFollow = true
    this.phase = '正在想…'
    this.draft = input.remaining
    this.loading = false
    this.problem = ''
    const job = new Turn()
    this.turn = job
    const before = this.messages
    let answered = false
    let finalMessage: Message | undefined = undefined
    try {
      if (!this.selected) {
        const empty: Record<string,string> = {}
        const created = await api.post<Detail>(path,empty)
        if (gen !== this.generation || job.stopped) return
        this.selected = created.thread.id
        this.threads = [created.thread].concat(this.threads)
      }
      const request: Input = { content: text }
      if (this.extra) request.context = { momentId: this.extra }
      else if (this.routeId) request.context = { chainId: this.routeId }
      const question: Message = { id: 'user' + ++this.serial,role: 'user',content: text,moments: [] }
      this.messages = before.concat(question)
      this.streamingId = 'assistant' + ++this.serial
      this.streamingContent = ''
      this.streamingPieces = []
      this.streamingMoments = []
      this.bufferedText = ''
      this.bufferedMoments = []
      this.bottom(true)
      await job.run(this.selected,request,(frame: Frame) => {
        if (gen !== this.generation || job.stopped) return
        if (frame.event === 'token' || frame.event === 'done' || frame.event === 'moments') answered = true
        if (frame.data.message) finalMessage = frame.data.message
        this.applyFrame(frame)
      })
      if (gen === this.generation && !job.stopped) this.unavailable = false
    } catch (e) {
      if (!job.stopped && gen === this.generation) this.fail(e as Error)
    } finally {
      if (gen === this.generation) {
        this.flushStream()
        if (!answered) {
          this.messages = before
          if (restore && !this.draft) this.draft = text
        } else if (this.bufferedText || this.bufferedMoments.length || finalMessage) {
          const committed: Message = finalMessage || {
            id: this.streamingId || ('assistant' + ++this.serial),
            role: 'assistant',
            content: this.bufferedText,
            moments: this.bufferedMoments.slice()
          }
          this.messages = this.messages.concat(committed)
        }
        this.clearStream()
        this.busy = false
        this.phase = ''
        this.turn = undefined
      }
    }
  }

  @Builder
  bubble(m: Message, precomputed?: Piece[]) {
    Column({space: 8}) {
      if (m.role === 'assistant') {
        Text() {
          ForEach(precomputed ?? this.cachedPieces(m.content),(part: Piece) => {
            Span(part.text).fontColor(part.kind ? C.tag : part.code ? C.focus : C.ink)
              .fontWeight(part.bold ? FontWeight.Bold : FontWeight.Normal)
              .decoration({type: part.kind ? TextDecorationType.Underline : TextDecorationType.None})
              .onClick(() => this.link(part))
          })
        }.fontSize(16).lineHeight(25).copyOption(CopyOptions.InApp)
        ForEach(m.moments,(r: Reference) => {
          Row({space: 10}) {
            if (r.author) { Avatar({person: r.author!}) }
            Column({space: 4}) {
              Text((r.author ? r.author.nickname + ' · ' : '') + shortTime(r.happenedAt,r.happenedTzOffset ?? 0))
                .fontSize(13).fontColor(C.muted).maxLines(2).textOverflow({overflow: TextOverflow.Ellipsis})
              Text(r.content || '查看时刻').fontSize(15).fontColor(C.ink).lineHeight(22)
                .maxLines(3).textOverflow({overflow: TextOverflow.Ellipsis})
            }.layoutWeight(1).alignItems(HorizontalAlign.Start)
          }.padding(12).backgroundColor(C.fieldBg).borderRadius(12).width('100%')
            .accessibilityText('打开时刻，' + (r.author?.nickname || '') + ' ' + r.content)
            .onClick(() => Nav.openRelated('moment',r.id))
        })
      } else {
        Text(m.content).fontSize(16).lineHeight(24).fontColor(C.ink).copyOption(CopyOptions.InApp)
      }
    }.padding({left: 14,right: 14,top: 11,bottom: 11}).backgroundColor(m.role === 'assistant' ? C.surface : C.wash)
      .width(m.role === 'assistant' && m.moments.length ? '92%' : 'auto')
      .alignItems(HorizontalAlign.Start).constraintSize({maxWidth: '92%'}).borderRadius(16)
      .alignSelf(m.role === 'assistant' ? ItemAlign.Start : ItemAlign.End)
  }

  @Builder
  suggestion(label: string) {
    Row({space: 12}) {
      SymbolGlyph($r('sys.symbol.message')).fontSize(17).fontColor([C.muted])
      Text(label).layoutWeight(1).fontSize(15).fontColor(C.ink)
      SymbolGlyph($r('sys.symbol.chevron_right')).fontSize(13).fontColor([C.subtle])
    }.padding({left: 16,right: 16,top: 10,bottom: 10}).constraintSize({minHeight: 52,maxWidth: 360})
      .width('100%').backgroundColor(C.surface).borderRadius(14)
      .accessibilityGroup(true).enabled(!this.busy).onClick(() => { this.send(label) })
  }

  private title(): string {
    if (this.history) return '历史对话'
    if (!this.selected) return '问问时刻'
    return this.threads.find((t: Thread) => t.id === this.selected)?.title || '新的对话'
  }

  build() {
    Column({space: 8}) {
      Header({title: this.title(),close: true,showAssistant: false,secondary: this.busy || this.history || !this.selected ? '' : '新对话',
        onSecondary: () => { this.select('') },action: this.history ? '返回对话' : '历史',onAction: () => {
          this.history = !this.history
          if (this.history) this.load()
          else this.bottom()
        }})
      if (this.problem) { Text(this.problem).fontColor(C.danger).fontSize(14).padding(8) }
      if (this.history) {
        Button('新对话').enabled(!this.busy).fontSize(15).height(44).fontColor(C.actionFg).backgroundColor(C.action).onClick(() => this.select(''))
        List({space: 6}) {
          if (!this.threads.length && !this.problem) {
            ListItem() {
              Text(this.loading ? '正在读取历史…' : '还没有对话').width('100%')
                .textAlign(TextAlign.Center).padding(24).fontColor(C.muted).fontSize(15)
            }
          }
          ForEach(this.threads,(t: Thread) => {
            ListItem() {
              Row() {
                Text(t.title || '新对话').maxLines(2).textOverflow({overflow: TextOverflow.Ellipsis}).layoutWeight(1)
                  .fontColor(C.ink).padding(14).onClick(() => this.select(t.id))
                Button('删除').backgroundColor(Color.Transparent).fontSize(14).height(44).fontColor(C.danger)
                  .onClick(() => this.remove(t.id))
              }.width('100%').enabled(!this.busy).backgroundColor(t.id === this.selected ? C.date : C.surface).borderRadius(14)
            }
          })
        }.layoutWeight(1).padding(12)
      } else {
        Scroll(this.scroller) {
          Column({space: 12}) {
            if (this.loading && this.selected && !this.messages.length) {
              LoadingProgress().width(32).height(32).color(C.action)
            } else if (!this.messages.length) {
              Row() {
                SymbolGlyph($r('sys.symbol.wand_and_stars')).fontSize(26).fontColor([C.accent])
              }.width(52).height(52).justifyContent(FlexAlign.Center).borderRadius(18).backgroundColor(C.wash)
                .margin({top: 24})
              Text('想找哪段回忆？').fontSize(19).fontColor(C.ink).fontWeight(FontWeight.Bold).margin({bottom: 12})
              if (this.extra) { this.suggestion('和这条时刻相关的还有哪些') }
              else if (this.routeId) {
                this.suggestion('这条链最近在记什么')
                this.suggestion('这条链最近的回顾说了什么')
              } else {
                this.suggestion('最近家里发生了什么')
                this.suggestion('我加入了哪些链')
              }
            }
            ForEach(this.messages,(message: Message) => {
              if (message.content || message.moments.length) { this.bubble(message) }
            },(message: Message) => message.id)
            if (this.streamingId && (this.streamingContent || this.streamingMoments.length)) {
              this.bubble({ id: this.streamingId, role: 'assistant', content: this.streamingContent, moments: this.streamingMoments }, this.streamingPieces)
            }
            if (this.phase) { Text(this.phase).fontSize(14).fontColor(C.muted) }
          }.width('100%').constraintSize({maxWidth: 620}).padding(16)
        }.width('100%').align(Alignment.Top).layoutWeight(1)
          .onScrollFrameBegin((offset: number) => {
            if (offset < -4) this.autoFollow = false
            return { offsetRemain: offset }
          })
          .onScrollEdge((edge: Edge) => {
            if (edge === Edge.Bottom) this.autoFollow = true
          })
        Row({space: 8}) {
          TextArea({text: this.draft,placeholder: this.unavailable ? '助手还没接上' : '问问家里的事'}).layoutWeight(1).fontColor(C.ink)
            .backgroundColor(C.surface).placeholderColor(C.muted).maxLength(2000).maxLines(5)
            .fontSize(15).borderRadius(18).padding({left: 14,right: 14,top: 12,bottom: 12})
            .constraintSize({minHeight: 48,maxHeight: 144}).onChange((value: string) => { this.draft = value })
          Button({type: ButtonType.Circle}) {
            SymbolGlyph(this.busy ? $r('sys.symbol.xmark') : $r('sys.symbol.arrow_up'))
              .fontSize(20).fontColor([this.busy || this.draft.trim() ? C.actionFg : C.muted])
          }.width(44).height(44).backgroundColor(this.busy ? C.danger : this.draft.trim() ? C.action : C.quiet)
            .accessibilityText(this.busy ? '停止' : '发送').enabled(this.busy || !!this.draft.trim()).onClick(() => {
              if (this.busy) this.turn?.cancel()
              else this.send()
            })
        }.padding(12).width('100%')
      }
    }.height('100%').width('100%')
  }
}

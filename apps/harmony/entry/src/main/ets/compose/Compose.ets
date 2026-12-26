import { LengthMetrics } from '@kit.ArkUI'
import { api, C, confirmAction, errorText, Header, Nav, toast } from '../core/Core'
import { Page } from '../core/Model'
import { RequestError } from '../core/Session'
import { PosterUpload, Slots, uploadQueue } from './Multipart'
import { Attachments } from './Attachments'
import { Asset, locate, removeAsset } from './Capture'
import { asLocal, Chain, ChainDetail, ChainDraft, Coords, Draft, Manifest, MediaRow, Member, Original,
  chainChoices, matchesPerson, Payload, Person, Tag } from './Draft'
import { FormChip, TemplateForm } from './Fields'
import { upload } from './Upload'
import { resolveMedia } from '../timeline/TimelineModel'

interface Tags { tags: Tag[] }
interface Persons { persons: Person[] }
interface PersonInput { name: string; userId?: string }
interface Address { name: string | null }

const TYPES: string[] = ['text', 'media', 'video', 'voice']
const LABELS: string[] = ['文字', '照片', '视频', '语音']

@Component
export struct ComposePage {
  @Prop routeId: string = ''
  @Prop extra: string = ''
  @State private draft: Draft = new Draft()
  @State private selection: ChainDraft = new ChainDraft()
  @State private choices: Chain[] = []
  @State private manifest: Manifest = {}
  @State private tags: Tag[] = []
  @State private tagsReady: boolean = false
  @State private persons: Person[] = []
  @State private members: Member[] = []
  @State private search: string = ''
  @State private photos: Asset[] = []
  @State private recordingOrVideo: Asset | undefined = undefined
  @State private recording: boolean = false
  @State private loading: boolean = true
  @State private problem: string = ''
  @State private dictionaryError: boolean = false
  @State private busy: string = ''
  @State private progress: Slots = {}
  @State private refreshing: boolean = false
  @State private refreshFailed: boolean = false
  @StorageProp('revision') @Watch('refreshChoices') revision: number = 0
  private choiceVersion: number = 0
  private poster: PosterUpload = new PosterUpload()
  @State private open: string = ''
  private alive: boolean = false
  private dirty: boolean = false
  private prompting: boolean = false
  private optionsVersion: number = 0
  private session: number = 0
  private guard: (retaining?: boolean) => boolean = (retaining?: boolean) => this.intercept(retaining)

  aboutToAppear(): void {
    this.alive = true
    this.session = api.epoch
    Nav.guard = this.guard
    this.load()
  }

  aboutToDisappear(): void {
    this.alive = false
    if (Nav.guard === this.guard) Nav.guard = undefined
    this.photos.forEach((p: Asset) => removeAsset(p))
    removeAsset(this.recordingOrVideo)
  }

  private clearMedia(): void {
    this.poster = new PosterUpload()
    this.photos.forEach((p: Asset) => removeAsset(p))
    this.photos = []
    removeAsset(this.recordingOrVideo)
    this.recordingOrVideo = undefined
  }

  private intercept(retaining: boolean = false): boolean {
    if (this.busy || this.recording) {
      toast(this.recording ? '请先结束录音' : this.busy)
      return true
    }
    if (this.prompting) return true
    if (retaining || (!this.dirty && !this.draft.placeTouched) || Nav.stack[Nav.stack.length - 1].page !== 'compose') return false
    this.prompting = true
    confirmAction('放弃这次编辑？', '尚未保存的文字和附件会一起移除。', '放弃').then((leave: boolean) => {
      this.prompting = false
      if (!leave || !this.alive || Nav.guard !== this.guard) return
      // The discard was confirmed. Rechecking placeTouched would reopen the dialog.
      Nav.guard = undefined
      Nav.back()
    })
    return true
  }

  private async load(): Promise<void> {
    this.loading = true
    this.problem = ''
    try {
      const all = await api.get<Chain[]>('/api/chains')
      const edit = this.extra ? await api.get<Original>('/api/moments/' + this.extra) : undefined
      if (edit) {
        await resolveMedia(edit.media, edit.type === 'video', async (path: string) => {
          if (!this.alive || this.session !== api.epoch) return ''
          return api.get<string>(path)
        })
      }
      if (!this.alive || this.session !== api.epoch) return
      this.choices = chainChoices(all, edit?.chainId ?? '')
      if (!this.choices.length) return
      if (edit) this.draft.load(edit)
      else this.draft.switchChain(this.choices.find((c: Chain) => c.id === this.routeId)?.id || this.choices[0].id, this.choices)
      this.selection = this.draft.chain
      this.loadOptions(this.draft.chainId)
      if (!edit) this.devicePlace(false)
    } catch (e) {
      this.problem = errorText(e as Error)
    } finally {
      this.loading = false
    }
  }

  // The assistant can open membership/settings screens above this draft.
  // Refresh permissions without reloading the moment or discarding local edits.
  private async refreshChoices(): Promise<void> {
    if (!this.alive || this.loading || this.problem || !this.draft.chainId ||
      !Nav.stack.some((p: Page) => p.page === 'compose')) return
    const request = ++this.choiceVersion
    this.refreshing = true
    try {
      const all = await api.get<Chain[]>('/api/chains')
      if (!this.alive || this.session !== api.epoch || request !== this.choiceVersion) return
      this.choices = chainChoices(all, this.draft.original?.chainId ?? '')
      this.refreshFailed = false
      if (!this.draft.accessIssue(this.choices)) this.loadOptions(this.draft.chainId)
    } catch {
      if (this.alive && request === this.choiceVersion) this.refreshFailed = true
    } finally {
      if (this.alive && request === this.choiceVersion) this.refreshing = false
    }
  }

  private accessIssue(): string {
    if (this.refreshFailed) return '时光链列表刷新失败，点击重试'
    return this.draft.accessIssue(this.choices)
  }

  private loadOptions(id: string): void {
    const path = '/api/chains/' + id
    const request = ++this.optionsVersion
    const active = (): boolean => this.alive && this.draft.chainId === id && this.optionsVersion === request
    const failed = () => { if (active()) this.dictionaryError = true }
    this.dictionaryError = false
    api.get<ChainDetail>(path).then((result: ChainDetail) => {
      if (active()) this.manifest = result.templateManifest ?? {}
    }).catch(failed)
    api.get<Tags>(path + '/tags').then((result: Tags) => {
      if (active()) {
        this.tags = result.tags
        this.tagsReady = true
      }
    }).catch(failed)
    api.get<Persons>(path + '/persons').then((result: Persons) => {
      if (active()) this.persons = result.persons
    }).catch(failed)
    api.get<Member[]>(path + '/members').then((result: Member[]) => {
      if (active()) this.members = result
    }).catch(failed)
  }

  private changeChain(id: string): void {
    this.open = ''
    if (id === this.draft.chainId || this.busy) return
    this.dirty = true
    this.draft.chain = this.selection
    this.poster = new PosterUpload()
    this.draft.switchChain(id, this.choices)
    this.selection = this.draft.chain
    this.manifest = {}
    this.members = []
    this.tagsReady = false
    this.tags = []
    this.persons = []
    this.search = ''
    this.loadOptions(id)
  }

  private async changeType(next: string): Promise<void> {
    if (this.busy || this.recording || this.prompting || this.extra || this.draft.type === next) return
    if (this.photos.length || this.recordingOrVideo) {
      this.prompting = true
      const discard = await confirmAction('切换记录类型？', '文字会保留，已选的附件将被移除。', '切换')
      this.prompting = false
      if (!discard || !this.alive) return
    }
    this.clearMedia()
    this.draft.type = next
  }

  private toggleTag(id: string): void {
    const list = this.selection.tags
    if (!list.includes(id) && list.length >= 20) {
      toast('每条时刻最多选 20 个标签')
      return
    }
    this.dirty = true
    this.selection.tags = list.includes(id) ? list.filter((item: string) => item !== id) : list.concat(id)
  }

  private selected(id: string): boolean {
    return this.selection.people.some((p: Person) => p.id === id)
  }

  private togglePerson(person: Person): void {
    const list = this.selection.people
    if (!this.selected(person.id) && list.length >= 20) {
      toast('每条时刻最多关联 20 位人物')
      return
    }
    this.dirty = true
    this.selection.peopleTouched = true
    this.selection.people = this.selected(person.id) ? list.filter((p: Person) => p.id !== person.id) : list.concat(person)
  }

  private async addPerson(name: string, uid?: string): Promise<void> {
    if (this.busy || !name) return
    const list = this.persons.concat(this.selection.people)
    let match = list.find((p: Person) => uid ? p.userId === uid : p.name.toLowerCase() === name.toLowerCase())
    if (!match && this.selection.people.length >= 20) {
      toast('每条时刻最多关联 20 位人物')
      return
    }
    this.busy = '添加中…'
    try {
      if (!match) {
        const body: PersonInput = { name: name, userId: uid }
        match = await api.post<Person>('/api/chains/' + this.draft.chainId + '/persons', body)
        const id = match.id
        if (!this.persons.some((p: Person) => p.id === id)) this.persons = this.persons.concat(match)
      }
      this.togglePerson(match)
      this.search = ''
    } catch (e) {
      toast(errorText(e as Error))
    } finally {
      this.busy = ''
    }
  }

  private async address(coords: Coords): Promise<string | null> {
    if (!this.alive || this.session !== api.epoch) return null
    return (await api.post<Address>('/api/geocode/reverse', coords)).name
  }

  private async devicePlace(ask: boolean): Promise<void> {
    try {
      const changed = await this.draft.position(ask ? 'tap' : 'auto', () => locate(ask),
        (point: Coords) => this.address(point))
      if (ask && changed && this.alive) this.dirty = true
    } catch (e) {
      if (ask && this.alive) toast(errorText(e as Error))
    }
  }

  private mediaChanged(items: Asset[]): void {
    this.dirty = true
    this.draft.mediaTouched = true
    this.poster = new PosterUpload()
    const wall = items.find((item: Asset) => item.wall !== undefined)?.wall
    if (wall !== undefined) this.draft.setWall(wall, false)
    const point = items.find((item: Asset) => !!item.coords)?.coords
    if (point) {
      this.draft.position('photo', () => Promise.resolve(point), (coords: Coords) => this.address(coords))
    }
  }

  private setWall(wall: number): void {
    this.draft.setWall(wall, true)
    this.dirty = true
  }

  private pickDate(): void {
    this.getUIContext().showDatePickerDialog({
      selected: asLocal(this.draft.wall), start: new Date(1900, 0, 1), end: new Date(2100, 11, 31),
      onDateAccept: (d: Date) => {
        const old = new Date(this.draft.wall)
        this.setWall(old.setUTCFullYear(d.getFullYear(), d.getMonth(), d.getDate()))
      }
    })
  }

  private pickTime(): void {
    this.getUIContext().showTimePickerDialog({
      selected: asLocal(this.draft.wall), useMilitaryTime: true,
      onAccept: (time: TimePickerResult) => {
        const old = new Date(this.draft.wall)
        this.setWall(old.setUTCHours(time.hour ?? 0, time.minute ?? 0, 0, 0))
      }
    })
  }

  private async sendFiles(body: Payload): Promise<void> {
    if (this.extra && !this.draft.mediaTouched) return
    const ids = this.draft.retained.map((m: MediaRow) => m.id)
    const queue: Asset[] = []
    if (this.recordingOrVideo) queue.push(this.recordingOrVideo)
    queue.push(...this.photos)
    body['mediaIds'] = await uploadQueue<Asset>(queue, ids, async (item: Asset, order: number,
      progress: (bytes: number) => void) => {
      if (!this.alive || api.epoch !== this.session) throw new Error('已取消发布')
      return upload(item, order, progress)
    }, (slots: Slots, percent: number) => {
      if (!this.alive || api.epoch !== this.session) return
      this.progress = slots
      this.busy = '上传 ' + percent + '%'
    })
    const poster = this.recordingOrVideo?.poster
    if (poster && this.alive && api.epoch === this.session) {
      try {
        this.busy = '上传封面…'
        body['posterMediaId'] = await this.poster.get(this.draft.chainId, poster.path, () => upload(poster, 0, () => {}))
      } catch {
        // The server accepts a video without a poster.
      }
    }
  }

  private async save(): Promise<void> {
    if (this.busy || this.recording || this.loading || this.problem || !this.choices.length) return
    if (this.refreshing || this.accessIssue()) {
      toast(this.refreshing ? '正在刷新时光链' : this.accessIssue())
      return
    }
    if (this.tagsReady && this.selection.unavailableTags(this.tags).length) {
      this.open = 'tags'
      toast('有标签已被删除，请先在标签栏移除')
      return
    }
    this.busy = '准备中…'
    try {
      this.draft.chain = this.selection
      const count = this.photos.length + this.draft.retained.filter((m: MediaRow) => !m.mime.startsWith('audio/')).length
      const body = this.draft.body(this.manifest, count, !!this.recordingOrVideo)
      await this.sendFiles(body)
      if (!this.alive || api.epoch !== this.session) return
      this.busy = this.extra ? '保存中…' : '发布中…'
      if (this.extra) await api.patch<Original>('/api/moments/' + this.extra, body)
      else {
        try {
          await api.post<Original>('/api/chains/' + this.draft.chainId + '/moments', body)
        } catch (e) {
          this.poster.rejected(e instanceof RequestError ? e.status : 0, (e as Error).message)
          throw e as Error
        }
      }
      if (!this.alive) return
      this.dirty = false
      toast(this.extra ? '已保存' : '已发布')
      Nav.back(true)
    } catch (e) {
      if (!this.alive || this.session !== api.epoch) return
      toast(errorText(e as Error))
      const code = (e as Error).message
      if (code === 'TAG_NOT_IN_CHAIN' || code === 'PERSON_NOT_IN_CHAIN') {
        this.open = code === 'TAG_NOT_IN_CHAIN' ? 'tags' : 'people'
        this.loadOptions(this.draft.chainId)
      } else if (code === 'CHAIN_ROLE_INSUFFICIENT' || code === 'CHAIN_NOT_FOUND') {
        this.refreshChoices()
      }
    } finally {
      this.busy = ''
      this.progress = {}
    }
  }

  private sectionText(key: string): string {
    if (key === 'chain') return this.choices.find((c: Chain) => c.id === this.draft.chainId)?.name || '重新选择'
    if (key === 'people') return this.selection.people.map((p: Person) => p.name).join('、') || '选择或添加'
    return this.tags.filter((t: Tag) => this.selection.tags.includes(t.id))
      .map((t: Tag) => '#' + t.name).join('  ') || '选择标签'
  }

  @Builder
  section(key: string, title: string) {
    Row({ space: 10 }) {
      Text(title).fontSize(15).fontColor(C.ink).fontWeight(FontWeight.Medium)
      Text(this.sectionText(key)).fontSize(14).fontColor(C.muted).layoutWeight(1).maxLines(2).textAlign(TextAlign.End)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      Text(this.open === key ? '−' : '+').fontColor(C.tag).fontSize(20)
    }
    .width('100%').constraintSize({ minHeight: 48 }).onClick(() => { this.open = this.open === key ? '' : key })
  }

  @Builder
  chainPicker() {
    this.section('chain', this.extra ? '时光链' : '发布到')
    if (this.accessIssue()) {
      Button(this.accessIssue()).fontSize(14).height(44).fontColor(C.danger).backgroundColor(C.dangerSoft)
        .enabled(!this.refreshing).onClick(() => { this.refreshChoices() })
    }
    if (this.open === 'chain') {
      if (this.extra && this.choices.length > 1) {
        Text('换链会清除原链的标签和人物。模板不同的链也会清空结构化内容，评论会保留。')
          .fontSize(13).fontColor(C.muted)
      }
      Flex({ wrap: FlexWrap.Wrap, space: { main: LengthMetrics.vp(8), cross: LengthMetrics.vp(8) } }) {
        ForEach(this.choices, (c: Chain) => {
          FormChip({ label: c.name, selected: c.id === this.draft.chainId, tap: () => { this.changeChain(c.id) } })
        }, (c: Chain) => c.id + ':' + c.name)
      }
    }
  }

  @Builder
  personPicker() {
    this.section('people', '和谁在一起')
    if (this.open === 'people') {
      if (this.selection.people.length) {
        Flex({ wrap: FlexWrap.Wrap, space: { main: LengthMetrics.vp(8), cross: LengthMetrics.vp(8) } }) {
          ForEach(this.selection.people, (p: Person) => {
            FormChip({ label: p.name + (p.source === 'ai' ? ' · AI' : '') + ' ×', selected: true,
              tap: () => { this.togglePerson(p) } })
          }, (p: Person) => p.id + ':' + p.name)
        }
      }
      Row({ space: 6 }) {
        TextInput({ text: this.search, placeholder: '搜索或输入姓名' }).layoutWeight(1).height(46)
          .maxLength(50).fontColor(C.ink).placeholderColor(C.muted).backgroundColor(C.fieldBg)
          .onChange((text: string) => { this.search = text }).onSubmit(() => { this.addPerson(this.search.trim()) })
        Button('添加').fontSize(14).fontColor(C.tag).backgroundColor(Color.Transparent).height(44)
          .enabled(!!this.search.trim()).onClick(() => { this.addPerson(this.search.trim()) })
      }
      Flex({ wrap: FlexWrap.Wrap, space: { main: LengthMetrics.vp(8), cross: LengthMetrics.vp(8) } }) {
        ForEach(this.members.filter((m: Member) => matchesPerson(m.nickname, this.search)), (m: Member) => {
          FormChip({ label: m.nickname + ' · 成员', selected: this.selection.people.some((p: Person) => p.userId === m.userId),
            tap: () => { this.addPerson(m.nickname, m.userId) } })
        }, (m: Member) => m.userId + ':' + m.nickname)
        ForEach(this.persons.filter((p: Person) => matchesPerson(p.name, this.search) &&
          !this.members.some((m: Member) => m.userId === p.userId)), (p: Person) => {
          FormChip({ label: p.name, selected: this.selected(p.id), tap: () => { this.togglePerson(p) } })
        }, (p: Person) => p.id + ':' + p.name)
      }
    }
  }

  @Builder
  tagsPicker() {
    this.section('tags', '标签')
    if (this.tagsReady && this.selection.unavailableTags(this.tags).length) {
      Button('移除已失效的标签（' + this.selection.unavailableTags(this.tags).length + '）')
        .fontSize(14).height(44).fontColor(C.danger).backgroundColor(C.dangerSoft)
        .onClick(() => {
          this.dirty = true
          const invalid = this.selection.unavailableTags(this.tags)
          this.selection.tags = this.selection.tags.filter((id: string) => !invalid.includes(id))
        })
    }
    if (this.open === 'tags') {
      if (!this.tags.length) {
        Text('这条链还没有标签，可在链设置中创建。').fontSize(14).fontColor(C.muted)
      }
      Flex({ wrap: FlexWrap.Wrap, space: { main: LengthMetrics.vp(8), cross: LengthMetrics.vp(8) } }) {
        ForEach(this.tags, (t: Tag) => {
          FormChip({ label: '#' + t.name, selected: this.selection.tags.includes(t.id),
            tap: () => { this.toggleTag(t.id) } })
        }, (t: Tag) => t.id + ':' + t.name)
      }
    }
  }

  @Builder
  metadata() {
    Flex({ wrap: FlexWrap.Wrap, alignItems: ItemAlign.Center,
      space: { main: LengthMetrics.vp(8), cross: LengthMetrics.vp(6) } }) {
      FormChip({ label: new Date(this.draft.wall).toISOString().slice(0, 10), tap: () => { this.pickDate() } })
      FormChip({ label: new Date(this.draft.wall).toISOString().slice(11, 16), tap: () => { this.pickTime() } })
      if (this.draft.backfill()) {
        Text('补记').fontSize(13).fontColor(C.focus).backgroundColor(C.date).padding(6).borderRadius(8)
      }
    }
    Row({ space: 6 }) {
      TextInput({ text: this.draft.placeName, placeholder: '在哪里' }).layoutWeight(1).height(46)
        .backgroundColor(C.fieldBg).maxLength(255).fontColor(C.ink).placeholderColor(C.muted)
        .onChange((text: string) => { this.dirty = true; this.draft.setPlaceName(text) })
      FormChip({ label: this.draft.positionBusy ? '定位中…' : '定位', tap: () => {
        if (!this.draft.positionBusy) this.devicePlace(true)
      } })
    }
    if (this.draft.coords) {
      FormChip({ label: this.draft.coords.lat.toFixed(4) + ', ' + this.draft.coords.lng.toFixed(4) + '  ×',
        tap: () => { this.dirty = true; this.draft.removeCoords() } })
    }
    this.personPicker()
    Divider().color(C.line)
    this.tagsPicker()
  }

  @Builder
  compose() {
    Scroll() {
      Column({ space: 12 }) {
        this.chainPicker()
        if (!this.extra) {
          Row({ space: 4 }) {
            ForEach(TYPES, (kind: string, i: number) => {
              Button(LABELS[i], { type: ButtonType.Normal }).fontSize(15).height(44).layoutWeight(1)
                .fontColor(this.draft.type === kind ? C.bg : C.muted)
                .backgroundColor(this.draft.type === kind ? C.ink : Color.Transparent)
                .borderRadius(12).padding(0).onClick(() => { this.changeType(kind) })
            }, (kind: string) => kind)
          }.backgroundColor(C.secondaryBg).borderRadius(16).padding(4)
        }
        TextArea({ text: this.draft.content, placeholder: this.draft.type === 'text' ? '这一刻…' : '配一句（可选）' })
          .width('100%').constraintSize({ minHeight: 144, maxHeight: 320 }).fontSize(17).lineHeight(26)
          .fontColor(C.ink).placeholderColor(C.muted).backgroundColor(C.surface).borderRadius(16).padding(14)
          .maxLength(5000).onChange((text: string) => { this.dirty = true; this.draft.content = text })
        if (this.extra || this.draft.type !== 'text') {
          Attachments({ editing: !!this.extra, type: this.draft.type, kept: this.draft.retained,
            photos: $photos, recordingOrVideo: $recordingOrVideo, recording: $recording, processing: $busy,
            progress: this.progress,
            onChange: (items: Asset[]) => { this.mediaChanged(items) },
            onRemove: (id: string) => {
              this.draft.retained = this.draft.retained.filter((m: MediaRow) => m.id !== id)
              this.mediaChanged([])
            } })
        }
        if (this.dictionaryError) {
          Button('部分选项加载失败，点此重试').fontColor(C.danger).backgroundColor(C.dangerSoft).height(44)
            .fontSize(14).onClick(() => { this.loadOptions(this.draft.chainId) })
        }
        if (this.draft.templateDropped) {
          Text('目标链的模板不同，保存后将转成普通时刻。原模板字段不会保留。').fontSize(14).fontColor(C.muted)
        } else if (this.manifest.kinds?.length || this.manifest.momentFields?.length) {
          TemplateForm({ manifest: this.manifest, locked: !!this.extra, kind: this.selection.kind, chain: this.draft.chainId,
            data: this.selection.payload, changeKind: (kind: string) => {
              this.dirty = true
              this.selection.kind = kind
              this.selection.payload = {}
            }, changeData: (data: Payload) => { this.dirty = true; this.selection.payload = data } })
        }
        Column({ space: 10 }) {
          this.metadata()
        }.width('100%').backgroundColor(C.surface).padding(14).alignItems(HorizontalAlign.Start).borderRadius(18)
      }
      .width('100%').constraintSize({ maxWidth: 720 }).alignItems(HorizontalAlign.Start)
      .padding({ left: 16, right: 16, bottom: 32 }).enabled(!this.busy)
    }.layoutWeight(1).width('100%').align(Alignment.Top)
  }

  build() {
    Column() {
      Header({ title: this.extra ? '编辑时刻' : '记下此刻',
        action: this.loading || this.problem || !this.choices.length || this.recording ? '' :
          this.busy || (this.extra ? '保存' : '发布'), onAction: () => { this.save() } })
      if (this.loading) {
        LoadingProgress().width(38).height(38).color(C.action).margin(32)
      } else if (this.problem || !this.draft.chainId) {
        Text(this.problem || '还没有可以发布的时光链').fontSize(16).fontColor(C.muted).padding(32)
        Button(this.problem ? '重新加载' : '新建时光链').height(46).fontColor(C.actionFg).backgroundColor(C.action)
          .onClick(() => {
            if (this.problem) this.load()
            else Nav.replace('newChain')
          })
      } else {
        this.compose()
      }
    }.width('100%').height('100%').backgroundColor(C.bg)
  }
}

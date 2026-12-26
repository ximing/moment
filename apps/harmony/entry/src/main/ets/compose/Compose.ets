import { LengthMetrics } from '@kit.ArkUI'
import { api, C, confirmAction, errorText, Header, Nav, toast } from '../core/Core'
import { Attachments } from './Attachments'
import { Asset, locate, removeAsset } from './Capture'
import { asLocal, Chain, ChainDetail, ChainDraft, Coords, Draft, Manifest, MediaRow, Member, Original,
  Payload, Person, Tag } from './Draft'
import { FormChip, TemplateForm } from './Fields'
import { upload } from './Upload'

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
  @State private positionBusy: boolean = false
  @State private current: string = ''
  @State private percent: number = -1
  @State private open: string = ''
  private alive: boolean = false
  private dirty: boolean = false
  private prompting: boolean = false
  private locationVersion: number = 0
  private fromDevice: boolean = false
  private optionsVersion: number = 0
  private session: number = 0
  private guard: () => boolean = () => this.intercept()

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
    this.photos.forEach((p: Asset) => removeAsset(p))
    this.photos = []
    removeAsset(this.recordingOrVideo)
    this.recordingOrVideo = undefined
  }

  private intercept(): boolean {
    if (this.busy || this.recording) {
      toast(this.recording ? '请先结束录音' : this.busy)
      return true
    }
    if (!this.dirty || Nav.stack[Nav.stack.length - 1].page !== 'compose') return false
    if (!this.prompting) {
      this.prompting = true
      confirmAction('放弃这次编辑？', '尚未保存的文字和附件会一起移除。', '放弃').then((leave: boolean) => {
        this.prompting = false
        if (!leave || !this.alive) return
        this.dirty = false
        Nav.back()
      })
    }
    return true
  }

  private async load(): Promise<void> {
    this.loading = true
    this.problem = ''
    try {
      const all = await api.get<Chain[]>('/api/chains')
      const edit = this.extra ? await api.get<Original>('/api/moments/' + this.extra) : undefined
      if (!this.alive) return
      this.choices = all.filter((c: Chain) => c.myRole === 'editor' || c.myRole === 'owner' || c.id === edit?.chainId)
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
      if (active()) this.tags = result.tags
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
    this.draft.switchChain(id, this.choices)
    this.selection = this.draft.chain
    this.manifest = {}
    this.members = []
    this.tags = []
    this.persons = []
    this.search = ''
    this.loadOptions(id)
  }

  private async changeType(next: string): Promise<void> {
    if (this.busy || this.recording || this.extra || this.draft.type === next) return
    if ((this.photos.length || this.recordingOrVideo) &&
      !await confirmAction('切换记录类型？', '文字会保留，已选的附件将被移除。', '切换')) return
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
    let match = list.find((p: Person) => uid ? p.userId === uid : p.name === name)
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

  private async setPosition(coords: Coords, device: boolean): Promise<void> {
    const version = ++this.locationVersion
    this.draft.coords = coords
    this.draft.placeName = ''
    this.fromDevice = device
    this.positionBusy = true
    try {
      const result = await api.post<Address>('/api/geocode/reverse', coords)
      if (this.alive && this.locationVersion === version && result.name) this.draft.placeName = result.name
    } catch {
      // Keep coordinates even if reverse geocoding is unavailable.
    } finally {
      if (this.locationVersion === version) this.positionBusy = false
    }
  }

  private async devicePlace(ask: boolean): Promise<void> {
    const version = ++this.locationVersion
    this.positionBusy = true
    try {
      const coords = await locate(ask)
      if (this.alive && this.locationVersion === version) {
        if (ask) {
          this.dirty = true
          this.draft.placeTouched = true
        }
        await this.setPosition(coords, true)
      }
    } catch (e) {
      if (ask && this.alive) toast(errorText(e as Error))
    } finally {
      if (this.locationVersion === version) this.positionBusy = false
    }
  }

  private touchPlace(): void {
    this.dirty = true
    this.draft.placeTouched = true
    this.locationVersion++
    this.positionBusy = false
    this.fromDevice = false
  }

  private mediaChanged(items: Asset[]): void {
    this.dirty = true
    this.draft.mediaTouched = true
    if (!this.extra && !this.draft.timeTouched) {
      const wall = items.find((item: Asset) => item.wall !== undefined)?.wall
      if (wall !== undefined) this.draft.wall = wall
    }
    if (this.draft.placeTouched || (!this.fromDevice && (this.draft.coords || this.draft.placeName))) return
    const point = items.find((item: Asset) => !!item.coords)?.coords
    if (point) this.setPosition(point, false)
  }

  private setWall(wall: number): void {
    this.draft.wall = wall
    this.draft.timeTouched = true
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
    const total = queue.reduce((sum: number, item: Asset) => sum + item.size, 0)
    let done = 0
    for (const item of queue) {
      if (!this.alive || api.epoch !== this.session) throw new Error('已取消发布')
      this.current = item.uri
      this.percent = 0
      ids.push(await upload(item, ids.length, (loaded: number) => {
        this.percent = Math.floor(loaded * 100 / item.size)
        this.busy = '上传 ' + Math.floor((done + loaded) * 100 / total) + '%'
      }))
      done += item.size
    }
    body['mediaIds'] = ids
    if (this.recordingOrVideo?.poster && this.alive && api.epoch === this.session) {
      try {
        this.busy = '上传封面…'
        body['posterMediaId'] = await upload(this.recordingOrVideo.poster, 0, () => {})
      } catch {
        // The server accepts a video without a poster.
      }
    }
  }

  private async save(): Promise<void> {
    if (this.busy || this.recording || this.loading || this.problem || !this.choices.length) return
    this.busy = '准备中…'
    try {
      this.draft.chain = this.selection
      const count = this.photos.length + this.draft.retained.filter((m: MediaRow) => !m.mime.startsWith('audio/')).length
      const body = this.draft.body(this.manifest, count, !!this.recordingOrVideo)
      await this.sendFiles(body)
      if (!this.alive || api.epoch !== this.session) return
      this.busy = this.extra ? '保存中…' : '发布中…'
      if (this.extra) await api.patch<Original>('/api/moments/' + this.extra, body)
      else await api.post<Original>('/api/chains/' + this.draft.chainId + '/moments', body)
      if (!this.alive) return
      this.dirty = false
      toast(this.extra ? '已保存' : '已发布')
      Nav.back(true)
    } catch (e) {
      if (this.alive) toast(errorText(e as Error))
    } finally {
      this.busy = ''
      this.current = ''
      this.percent = -1
    }
  }

  private sectionText(key: string): string {
    if (key === 'chain') return this.choices.find((c: Chain) => c.id === this.draft.chainId)?.name || ''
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
    if (this.open === 'chain') {
      if (this.extra && this.choices.length > 1) {
        Text('换链会清除原链的标签和人物。模板不同的链也会清空结构化内容，评论会保留。')
          .fontSize(13).fontColor(C.muted)
      }
      Flex({ wrap: FlexWrap.Wrap, space: { main: LengthMetrics.vp(8), cross: LengthMetrics.vp(8) } }) {
        ForEach(this.choices, (c: Chain) => {
          FormChip({ label: c.name, selected: c.id === this.draft.chainId, tap: () => { this.changeChain(c.id) } })
        }, (c: Chain) => c.id)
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
          }, (p: Person) => p.id)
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
        ForEach(this.members.filter((m: Member) => m.nickname.includes(this.search.trim())), (m: Member) => {
          FormChip({ label: m.nickname + ' · 成员', selected: this.selection.people.some((p: Person) => p.userId === m.userId),
            tap: () => { this.addPerson(m.nickname, m.userId) } })
        }, (m: Member) => m.userId)
        ForEach(this.persons.filter((p: Person) => p.name.includes(this.search.trim()) &&
          !this.members.some((m: Member) => m.userId === p.userId)), (p: Person) => {
          FormChip({ label: p.name, selected: this.selected(p.id), tap: () => { this.togglePerson(p) } })
        }, (p: Person) => p.id)
      }
    }
  }

  @Builder
  tagsPicker() {
    this.section('tags', '标签')
    if (this.open === 'tags') {
      if (!this.tags.length) {
        Text('这条链还没有标签，可在链设置中创建。').fontSize(14).fontColor(C.muted)
      }
      Flex({ wrap: FlexWrap.Wrap, space: { main: LengthMetrics.vp(8), cross: LengthMetrics.vp(8) } }) {
        ForEach(this.tags, (t: Tag) => {
          FormChip({ label: '#' + t.name, selected: this.selection.tags.includes(t.id),
            tap: () => { this.toggleTag(t.id) } })
        }, (t: Tag) => t.id)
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
        .onChange((text: string) => { this.touchPlace(); this.draft.placeName = text })
      FormChip({ label: this.positionBusy ? '定位中…' : '定位', tap: () => {
        if (!this.positionBusy) this.devicePlace(true)
      } })
    }
    if (this.draft.coords) {
      FormChip({ label: this.draft.coords.lat.toFixed(4) + ', ' + this.draft.coords.lng.toFixed(4) + '  ×',
        tap: () => { this.touchPlace(); this.draft.coords = undefined } })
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
            percent: this.percent, current: this.current,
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
        if (this.manifest.kinds?.length || this.manifest.momentFields?.length) {
          TemplateForm({ manifest: this.manifest, locked: !!this.extra, kind: this.selection.kind,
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
      } else if (this.problem || !this.choices.length) {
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

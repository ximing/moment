import { LengthMetrics } from '@kit.ArkUI'
import { api, C, confirmAction, errorText, Header, Nav, toast } from '../core/Core'
import { Page } from '../core/Model'
import { AsyncSemaphore, PosterUpload, Slots, uploadQueue } from './Multipart'
import { Attachments } from './Attachments'
import { Asset, locate, photo, pickMapPlace, supportsMapPicker, video } from './Capture'
import { ComposeLifecycle, takeLaunch } from './Bridge'
import { createDraftSlot, descriptor, discardStaged, hasDraft, listDrafts, persistAsset, readDraft, removeDraft,
  reopen, writeDraft, writeDraftAsync } from './Local'
import { outbox } from './Outbox'
import { asLocal, Chain, ChainDetail, ChainDraft, Coords, describeImport, Draft, ImportMedia, Manifest, MediaRow,
  Member, Original, chainChoices, ExifInfo, firstExif, ImportSelection, matchesPerson, Payload, Person, Snapshot,
  Tag } from './Draft'
import { FormChip, TemplateForm } from './Fields'
import { upload } from './Upload'
import { resolveMedia } from '../timeline/TimelineModel'

interface Tags { tags: Tag[] }
interface Persons { persons: Person[] }
interface PersonInput { name: string; userId?: string }
interface Address { name: string | null }

const MODE_ICONS: Resource[] = [$r('sys.symbol.textformat'), $r('sys.symbol.picture'),
  $r('sys.symbol.video'), $r('sys.symbol.mic')]
const TYPES: string[] = ['text', 'media', 'video', 'voice']
const LABELS: string[] = ['文字', '照片', '视频', '语音']

@Component
export struct ComposePage {
  @Prop routeId: string = ''
  @Prop extra: string = ''
  @State private compact: boolean = false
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
  @State private importHint: string = ''
  @State private progress: Slots = {}
  @State private refreshing: boolean = false
  @State private refreshFailed: boolean = false
  @State private reconnectHint: string = ''
  @StorageProp('revision') @Watch('refreshChoices') revision: number = 0
  private choiceVersion: number = 0
  private poster: PosterUpload = new PosterUpload()
  @State private open: string = ''
  private alive: boolean = false
  private finished: boolean = false
  private prompting: boolean = false
  @State private pickingMap: boolean = false
  private optionsVersion: number = 0
  private session: number = 0
  private guard: (retaining?: boolean) => boolean = (retaining?: boolean) => this.intercept(retaining)

  @State private editing: string = ''
  @State private draftSlot: string = ''
  @State private dirty: boolean = false
  @State private draftHint: string = ''
  @State private missing: number = 0
  @StorageProp('foreground') @Watch('lifecycle') foreground: boolean = true
  private verifyOriginal: boolean = false
  private owner: string = ''
  private saveTimer: number = -1
  private prepareExport: () => boolean = () => !this.busy && !this.recording && !this.prompting &&
    this.dirty && this.flush(true)
  private currentSlot: () => string = () => this.draftSlot
  private receiveLiveShare: (selection: ImportSelection) => Promise<boolean> = (selection: ImportSelection) =>
    this.handleLiveShare(selection)

  aboutToAppear(): void {
    this.alive = true
    this.session = api.epoch
    this.owner = api.userId
    this.editing = this.extra === '__new__' ? '' : this.extra
    Nav.guard = this.guard
    ComposeLifecycle.flush = this.prepareExport
    ComposeLifecycle.activeSlot = this.currentSlot
    ComposeLifecycle.receiveShare = this.receiveLiveShare
    this.start()
  }

  aboutToDisappear(): void {
    if (this.dirty) this.flush(false)
    this.alive = false
    clearTimeout(this.saveTimer)
    if (Nav.guard === this.guard) Nav.guard = undefined
    if (ComposeLifecycle.flush === this.prepareExport) ComposeLifecycle.flush = undefined
    if (ComposeLifecycle.activeSlot === this.currentSlot) ComposeLifecycle.activeSlot = undefined
    if (ComposeLifecycle.receiveShare === this.receiveLiveShare) ComposeLifecycle.receiveShare = undefined
  }

  private active(): boolean {
    return this.alive && !this.finished && this.session === api.epoch && this.owner === api.userId
  }

  private lifecycle(): void {
    if (!this.foreground && this.dirty) this.flush(false)
    if (this.foreground && this.refreshFailed) this.refreshChoices()
  }

  private mark(): void {
    if (!this.active()) return
    this.dirty = true
    this.draftHint = '正在保存草稿…'
    clearTimeout(this.saveTimer)
    this.saveTimer = setTimeout(() => { this.flushAsync(false) }, 250)
  }

  private buildSnapshot(): Snapshot {
    this.draft.chain = this.selection
    const files = this.photos.map((p: Asset) => descriptor(this.owner, p, this.draftSlot))
    if (this.recordingOrVideo) files.push(descriptor(this.owner, this.recordingOrVideo, this.draftSlot))
    return this.draft.snapshot(this.owner, this.choices, this.manifest, files, this.missing, this.tags)
  }

  private flushAsync(prune: boolean): void {
    clearTimeout(this.saveTimer)
    if (!this.active() || !this.dirty) return
    try {
      const snap = this.buildSnapshot()
      const slot = this.draftSlot
      writeDraftAsync(snap, prune, slot).then(() => {
        if (this.active() && this.draftSlot === slot && this.dirty) this.draftHint = '草稿已保存在本机'
      }).catch(() => {
        if (this.active() && this.draftSlot === slot) this.draftHint = '本机保存失败，请检查存储空间后重试'
      })
    } catch {
      this.draftHint = '本机保存失败，请检查存储空间后重试'
    }
  }

  private flush(prune: boolean): boolean {
    clearTimeout(this.saveTimer)
    if (!this.active() || !this.dirty) return false
    try {
      writeDraft(this.buildSnapshot(), prune, this.draftSlot)
      this.draftHint = '草稿已保存在本机'
      return true
    } catch {
      this.draftHint = '本机保存失败，请检查存储空间后重试'
      return false
    }
  }

  private discard(): void {
    removeDraft(this.owner, this.draftSlot)
    this.dirty = false
    clearTimeout(this.saveTimer)
  }

  private async choose(title: string, message: string, first: string, second: string): Promise<number> {
    this.prompting = true
    try {
      const choice = await this.getUIContext().getPromptAction().showDialog({
        title: title, message: message,
        buttons: [{ text: '取消', color: C.muted }, { text: first, color: C.action }, { text: second, color: C.danger }]
      })
      return choice.index
    } catch {
      return 0
    } finally {
      this.prompting = false
    }
  }

  private async confirmDiscard(): Promise<boolean> {
    this.prompting = true
    const ok = await confirmAction('放弃这份草稿？', '未发布的文字和本机附件将一起删除，无法恢复。', '放弃')
    this.prompting = false
    if (!this.active() || !ok) return false
    try {
      this.discard()
      return true
    } catch {
      toast('未能删除草稿，请重试')
      return false
    }
  }

  private keepAndLeave(): void {
    if (!this.active() || this.recording || this.busy || this.prompting) return
    if (!this.flush(true)) {
      toast('保存失败，请检查存储空间')
      return
    }
    this.dirty = false
    this.finished = true
    Nav.back()
  }

  private async closeEditor(): Promise<void> {
    const choice = await this.choose('还没完成编辑', '草稿仅保存在本机，退出账号时清除。', '保留草稿', '放弃')
    if (!this.active() || !choice) return
    if (choice === 1) {
      this.keepAndLeave()
    } else if (await this.confirmDiscard()) {
      this.finished = true
      Nav.back()
    }
  }

  private async start(): Promise<void> {
    const entry = takeLaunch()
    if (entry?.draftSlot !== undefined) this.draftSlot = entry.draftSlot
    if (entry?.resume) {
      this.restore(entry.resume, !!entry.remote)
      return
    }
    if (entry?.share) {
      await this.importShare(entry.share)
      return
    }
    if (entry?.initialType) {
      this.draft.type = entry.initialType
      if (!this.draftSlot && hasDraft('', true)) this.draftSlot = createDraftSlot()
      this.load()
      return
    }
    if (this.extra === '__new__') {
      this.draftSlot = hasDraft(undefined, true) ? createDraftSlot() : ''
      this.load()
      return
    }
    if (!this.editing && hasDraft()) {
      const drafts = listDrafts(this.owner)
      const latest = drafts[0]
      let data: Snapshot | undefined = undefined
      if (latest) {
        try { data = readDraft(this.owner, latest.id) } catch {}
      }
      if (data && latest) {
        const answer = await this.choose(
          drafts.length > 1 ? '草稿箱有 ' + drafts.length + ' 份草稿' : '有一份未完成的草稿',
          '继续上次编辑，或新建一条时刻（已有草稿会保留在草稿箱中）。',
          '恢复最近草稿',
          '新建一条'
        )
        if (!this.active()) return
        if (answer === 1) {
          this.draftSlot = latest.id
          this.restore(data, false)
          return
        }
        if (!answer) {
          Nav.back()
          return
        }
        this.draftSlot = createDraftSlot()
        this.load()
        return
      }
      toast('草稿已损坏，无法直接恢复')
      if (!await this.confirmDiscard()) {
        if (this.active()) Nav.back()
        return
      }
    } else if (hasDraft(undefined, true)) {
      this.draftSlot = createDraftSlot()
    }
    this.load()
  }

  private restore(data: Snapshot, remote: boolean): void {
    if (!this.active() || data.owner !== this.owner) return
    this.draft.restore(data)
    this.selection = this.draft.chain
    this.editing = data.original?.id || ''
    this.verifyOriginal = !!this.editing
    this.choices = data.choices
    this.manifest = data.manifest
    this.tags = data.tags
    this.missing = data.missing
    for (const file of data.files) {
      const asset = reopen(this.owner, file, this.draftSlot)
      if (!asset) this.missing++
      else if (asset.kind === 'image' || this.draft.type === 'media') this.photos = this.photos.concat(asset)
      else this.recordingOrVideo = asset
    }
    this.loading = false
    this.dirty = true
    this.draftHint = '已恢复本机草稿'
    if (remote) this.flush(true)
    this.refreshChoices()
  }

  private async handleLiveShare(selection: ImportSelection): Promise<boolean> {
    if (!this.active() || this.busy || this.recording || this.prompting || this.loading) return false
    if (!this.editing && !this.dirty) {
      await this.importShare(selection, false)
      return true
    }
    const summary = describeImport(selection)
    if (this.editing) {
      this.prompting = true
      const ok = await confirmAction('放弃当前编辑并新建？',
        '已收到' + summary + '，将放弃对原时刻的修改并新建一条时刻。', '新建时刻')
      this.prompting = false
      if (this.active() && ok) {
        this.discard()
        await this.importShare(selection, false)
      }
      return true
    }
    const currentMedia = this.photos.length + (this.recordingOrVideo ? 1 : 0)
    const canAppend = this.draft.type !== 'voice' && (currentMedia + selection.media.length <= 9)
    if (canAppend) {
      const choice = await this.choose('收到分享内容',
        '已收到' + summary + '，追加到当前草稿还是替换？', '追加到当前', '替换草稿')
      if (!this.active()) return true
      if (choice === 1) await this.importShare(selection, true)
      else if (choice === 2) await this.importShare(selection, false)
      return true
    }
    this.prompting = true
    const ok = await confirmAction('替换当前草稿？',
      '已收到' + summary + '，将替换当前未发布的草稿。', '替换并导入')
    this.prompting = false
    if (this.active() && ok) await this.importShare(selection, false)
    return true
  }

  private async importShare(selection: ImportSelection, append: boolean = false): Promise<void> {
    const items: ImportMedia[] = selection.media.length
      ? selection.media
      : selection.uris.map((uri: string): ImportMedia => {
        return { kind: selection.type === 'video' ? 'video' : 'image', uri: uri }
      })
    this.busy = items.length === 1 && items[0].kind === 'video' ? '正在导入视频…' : '正在导入…'
    this.importHint = items.length > 1 ? '正在导入 1/' + items.length + '…' : this.busy
    const staged: Asset[] = []
    const exif: ExifInfo[] = []
    let skipped = 0
    let lastError = ''
    try {
      const existingCount = append ? this.photos.length + (this.recordingOrVideo ? 1 : 0) : 0
      const capacity = append ? Math.max(0, 9 - existingCount) : 9
      const batch = items.slice(0, capacity)
      const extraTrimmed = selection.trimmed + Math.max(0, items.length - batch.length)
      const results: Array<Asset | undefined> = new Array<Asset | undefined>(batch.length)
      const exifSlots: Array<ExifInfo | undefined> = new Array<ExifInfo | undefined>(batch.length)
      const limiter = new AsyncSemaphore(2)
      let completed = 0
      await Promise.all(batch.map((entry: ImportMedia, i: number) => limiter.run(async (): Promise<void> => {
        if (!this.active()) return
        try {
          const info: ExifInfo = {}
          const source = entry.kind === 'video' ? await video(entry.uri) : await photo(entry.uri, true, info)
          const persisted = await persistAsset(this.owner, this.session, source, this.draftSlot)
          if (!this.active()) {
            discardStaged(this.owner, persisted, this.draftSlot)
            return
          }
          results[i] = persisted
          exifSlots[i] = info
        } catch (e) {
          skipped++
          lastError = errorText(e as Error)
        } finally {
          completed++
          if (this.active() && batch.length > 1) {
            this.busy = '导入 ' + completed + '/' + batch.length
            this.importHint = this.busy
          }
        }
      })))
      for (let i = 0; i < batch.length; i++) {
        if (results[i]) {
          staged.push(results[i]!)
          exif.push(exifSlots[i] ?? {})
        }
      }
      if (!this.active()) {
        staged.forEach((asset: Asset) => discardStaged(this.owner, asset, this.draftSlot))
        return
      }
      if (batch.length > 0 && staged.length === 0) {
        this.busy = ''
        this.importHint = ''
        if (!append && !selection.content) {
          this.loading = false
          toast(lastError || '无法导入分享的照片或视频')
          Nav.back()
          return
        }
        toast(lastError || '无法导入分享的文件')
        if (!append) {
          this.draft = new Draft()
          this.selection = this.draft.chain
          this.editing = ''
          this.verifyOriginal = false
          this.clearMedia()
          this.draft.type = 'text'
          this.draft.content = selection.content
          this.loading = false
          this.mediaChanged([], 0)
          this.refreshChoices()
        }
        return
      }
      if (!append) {
        const previousChain = this.draft.chainId
        this.editing = ''
        this.verifyOriginal = false
        this.draft = new Draft()
        this.selection = this.draft.chain
        this.clearMedia()
        if (previousChain && this.choices.some((c: Chain) => c.id === previousChain)) {
          this.draft.switchChain(previousChain, this.choices)
          this.selection = this.draft.chain
        }
        this.draft.content = selection.content
        if (staged.length === 1 && staged[0].kind === 'video') {
          this.draft.type = 'video'
          this.recordingOrVideo = staged[0]
        } else if (staged.length > 0) {
          this.draft.type = 'media'
          this.photos = staged
        } else {
          this.draft.type = 'text'
        }
      } else {
        if (selection.content.trim()) {
          this.draft.content = this.draft.content.trim()
            ? (this.draft.content + '\n' + selection.content).slice(0, 5000)
            : selection.content
        }
        if (staged.length > 0) {
          if (this.draft.type === 'video' && this.recordingOrVideo) {
            this.photos = [this.recordingOrVideo].concat(staged)
            this.recordingOrVideo = undefined
            this.draft.type = 'media'
          } else if (this.draft.type === 'text' || (this.draft.type === 'video' && !this.recordingOrVideo)) {
            if (staged.length === 1 && staged[0].kind === 'video' && this.photos.length === 0) {
              this.draft.type = 'video'
              this.recordingOrVideo = staged[0]
            } else {
              this.draft.type = 'media'
              this.photos = this.photos.concat(staged)
            }
          } else {
            this.photos = this.photos.concat(staged)
          }
        }
      }
      this.loading = false
      this.busy = ''
      this.importHint = ''
      if (extraTrimmed > 0) {
        toast('每条时刻最多 9 个照片或视频，已导入前 9 个')
      } else if (skipped > 0) {
        toast(skipped === 1 && lastError ? lastError : '已跳过 ' + skipped + ' 个超限或无法读取的文件')
      }
      this.mediaChanged(exif, staged.length)
      if (!append && !firstExif(exif).coords) this.devicePlace(false)
      this.refreshChoices()
    } catch (e) {
      if (!this.active()) return
      this.busy = ''
      this.importHint = ''
      staged.forEach((item: Asset) => discardStaged(this.owner, item, this.draftSlot))
      toast(errorText(e as Error))
      if (!append) Nav.back()
    }
  }

  private clearMedia(): void {
    this.poster = new PosterUpload()
    this.photos = []
    this.recordingOrVideo = undefined
    this.missing = 0
  }

  private intercept(retaining: boolean = false): boolean {
    if (this.busy || this.recording) {
      toast(this.recording ? '请先结束录音' : this.busy)
      return true
    }
    if (this.prompting) return true
    if (retaining || !this.dirty || Nav.stack[Nav.stack.length - 1].page !== 'compose') return false
    this.closeEditor()
    return true
  }

  private async load(): Promise<void> {
    this.loading = true
    this.problem = ''
    try {
      const edit = this.editing ? await api.get<Original>('/api/moments/' + this.editing) : undefined
      if (edit) {
        if (!this.active()) return
        this.draft.load(edit)
        this.tags = edit.tags
        this.selection = this.draft.chain
        await this.resolve(edit)
      }
      if (!edit) this.devicePlace(false)
      this.loading = false
      this.refreshChoices()
    } catch (e) {
      this.problem = errorText(e as Error)
      this.loading = false
    }
  }

  private async refreshOriginal(): Promise<void> {
    const initial = this.draft.original
    if (!initial) return
    const edit = await api.get<Original>('/api/moments/' + initial.id)
    if (edit.chainId !== initial.chainId || edit.type !== this.draft.type) throw new Error('原时刻已经变更，请重新打开')
    this.draft.rememberOrigin(edit)
    await this.resolve(edit)
  }

  private async resolve(edit: Original): Promise<void> {
    await resolveMedia(edit.media, edit.type === 'video', async (path: string) => {
      if (!this.active()) return ''
      return api.get<string>(path)
    })
    if (!this.active()) return
    const rows: MediaRow[] = []
    for (const kept of this.draft.retained) {
      const match = edit.media.find((row: MediaRow) => row.id === kept.id)
      if (!match) throw new Error('原时刻的附件已经变更，请重新打开')
      rows.push(match)
    }
    this.draft.retained = rows
    this.verifyOriginal = false
  }

  // The assistant can open membership/settings screens above this draft.
  // Refresh permissions without reloading the moment or discarding local edits.
  private async refreshChoices(): Promise<void> {
    if (!this.alive || this.loading || this.problem ||
      !Nav.stack.some((p: Page) => p.page === 'compose')) return
    const request = ++this.choiceVersion
    this.refreshing = true
    try {
      if (this.verifyOriginal) await this.refreshOriginal()
      if (!this.active()) return
      const all = await api.get<Chain[]>('/api/chains')
      if (!this.alive || this.session !== api.epoch || request !== this.choiceVersion) return
      this.choices = chainChoices(all, this.draft.original?.chainId ?? '')
      if (!this.draft.chainId && this.choices.length) {
        const initial = this.choices.find((c: Chain) => c.id === this.routeId) ?? this.choices[0]
        this.draft.switchChain(initial.id, this.choices)
        this.selection = this.draft.chain
        if (this.dirty) this.mark()
      }
      this.refreshFailed = false
      if (!this.draft.accessIssue(this.choices)) this.loadOptions(this.draft.chainId)
    } catch (e) {
      if (this.active() && request === this.choiceVersion) {
        this.refreshFailed = true
        this.reconnectHint = (e as Error).message === 'NETWORK_ERROR' ? '离线编辑中，点击重新连接' :
          errorText(e as Error) + '，点击重试'
      }
    } finally {
      if (this.alive && request === this.choiceVersion) this.refreshing = false
    }
  }

  private accessIssue(): string {
    if (this.refreshFailed) return this.reconnectHint
    if (this.refreshing) return ''
    if (!this.choices.length) return '暂无可发布的时光链，点击刷新'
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
    this.mark()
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
    if (this.busy || this.recording || this.prompting || this.editing || this.draft.type === next) return
    if (this.photos.length || this.recordingOrVideo) {
      this.prompting = true
      const discard = await confirmAction('切换记录类型？', '文字会保留，已选的附件将被移除。', '切换')
      this.prompting = false
      if (!discard || !this.alive) return
    }
    this.clearMedia()
    this.draft.type = next
    this.mark()
    this.flush(true)
  }

  private toggleTag(id: string): void {
    const list = this.selection.tags
    if (!list.includes(id) && list.length >= 20) {
      toast('每条时刻最多选 20 个标签')
      return
    }
    this.mark()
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
    this.mark()
    this.selection.peopleTouched = true
    this.selection.people = this.selected(person.id) ? list.filter((p: Person) => p.id !== person.id) : list.concat(person)
  }

  private async addPerson(name: string, uid?: string): Promise<void> {
    if (this.busy || !name) return
    if (!this.draft.chainId || this.accessIssue()) {
      toast('请先连接网络并选择时光链')
      return
    }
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
      const changed = await this.draft.position(ask ? 'tap' : 'auto', () => locate(true),
        (point: Coords) => this.address(point))
      if ((ask || this.dirty) && changed && this.active()) this.mark()
    } catch (e) {
      if (ask && this.alive) toast(errorText(e as Error))
    }
  }

  private async mapPlace(): Promise<void> {
    if (this.pickingMap) return
    this.pickingMap = true
    try {
      const changed = await this.draft.pickPlace(() => pickMapPlace(this.draft.coords),
        (point: Coords) => this.address(point))
      if (changed && this.active()) this.mark()
    } catch (e) {
      if (this.alive) toast(errorText(e as Error))
    } finally {
      this.pickingMap = false
    }
  }

  private mediaChanged(items: ExifInfo[], added: number = 0): void {
    this.mark()
    if (added || !items.length) this.draft.mediaTouched = true
    this.poster = new PosterUpload()
    this.missing = Math.max(0, this.missing - added)
    const info = firstExif(items)
    if (info.wall !== undefined) this.draft.setWall(info.wall, false)
    const point = info.coords
    if (point) {
      this.draft.position('photo', () => Promise.resolve(point), (coords: Coords) => this.address(coords))
        .then((changed: boolean) => { if (changed && this.dirty) this.mark() })
    }
    this.flush(true)
  }

  private async skipMissing(): Promise<void> {
    if (this.prompting || this.busy) return
    this.prompting = true
    const skip = await confirmAction('忽略缺失的附件？', '只保留当前设备上能看到的附件，原设备文件不受影响。', '忽略')
    this.prompting = false
    if (!skip || !this.active()) return
    this.missing = 0
    this.mark()
  }

  private setWall(wall: number): void {
    this.draft.setWall(wall, true)
    this.mark()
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
    if (this.editing && !this.draft.mediaTouched) return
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
    }, 3)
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
    if (this.missing) {
      toast('请先重选缺失的附件，或确认忽略')
      return
    }
    if (this.refreshing || this.accessIssue()) {
      toast(this.refreshing ? '正在刷新时光链' : this.accessIssue())
      return
    }
    if (this.tagsReady && this.selection.unavailableTags(this.tags).length) {
      this.open = 'tags'
      toast('有标签已被删除，请先在标签栏移除')
      return
    }
    if (!this.editing) {
      try {
        this.draft.chain = this.selection
        const count = this.photos.length
        const body = this.draft.body(this.manifest, count, !!this.recordingOrVideo)
        const queue: Asset[] = []
        if (this.recordingOrVideo) queue.push(this.recordingOrVideo)
        queue.push(...this.photos)
        // Flush once before handing ownership to background outbox so failed
        // publishes can be retried or reopened in Compose.
        this.dirty = true
        this.flush(true)
        const chainName = this.choices.find((c: Chain) => c.id === this.draft.chainId)?.name || '时光链'
        outbox.enqueue(this.owner, this.session, this.draft.chainId, chainName, body, queue,
          this.recordingOrVideo?.poster, this.draftSlot)
        this.finished = true
        this.dirty = false
        Nav.back()
      } catch (e) {
        if (this.alive && this.session === api.epoch) toast(errorText(e as Error))
      }
      return
    }
    if (this.dirty) this.flush(true)
    this.busy = '准备中…'
    try {
      this.draft.chain = this.selection
      const count = this.photos.length + this.draft.retained.filter((m: MediaRow) => !m.mime.startsWith('audio/')).length
      const body = this.draft.body(this.manifest, count, !!this.recordingOrVideo)
      await this.sendFiles(body)
      if (!this.alive || api.epoch !== this.session) return
      this.busy = '保存中…'
      await api.patch<Original>('/api/moments/' + this.editing, body)
      if (!this.active()) return
      this.finished = true
      this.dirty = false
      try {
        this.discard()
        toast('已保存')
      } catch {
        toast('已提交，本机临时文件未能完全清除')
      }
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
    if (key === 'chain') return this.choices.find((c: Chain) => c.id === this.draft.chainId)?.name || '选择时光链'
    if (key === 'people') return this.selection.people.map((p: Person) => p.name).join('、') || '选择或添加'
    return this.tags.filter((t: Tag) => this.selection.tags.includes(t.id))
      .map((t: Tag) => t.name).join('、') || '选择标签'
  }

  private dateCaption(): string {
    const date = new Date(this.draft.wall)
    return date.getUTCFullYear() + '年' + (date.getUTCMonth() + 1) + '月'
  }

  private weekday(): string {
    return '星期' + '日一二三四五六'.charAt(new Date(this.draft.wall).getUTCDay())
  }

  private hasTemplate(): boolean {
    return !!this.manifest.momentFields?.length || (!!this.manifest.kinds?.length &&
      (!this.editing || this.selection.kind !== 'standard'))
  }

  @Builder
  modes() {
    Row() {
      ForEach(TYPES, (kind: string, i: number) => {
        Button({ type: ButtonType.Normal }) {
          Column() {
            Row({ space: this.compact ? 4 : 6 }) {
              SymbolGlyph(MODE_ICONS[i]).fontSize(19).fontColor([this.draft.type === kind ? C.accent : C.muted])
              Text(LABELS[i]).fontSize(this.compact ? 14 : 15).maxLines(1)
                .fontWeight(this.draft.type === kind ? FontWeight.Medium : FontWeight.Normal)
                .fontColor(this.draft.type === kind ? C.accent : C.muted)
            }.height(42)
            Row().height(3).width(24).borderRadius(2)
              .backgroundColor(this.draft.type === kind ? C.action : Color.Transparent)
          }.width('100%')
        }
        .layoutWeight(1).height(45).padding(0).borderRadius(10).backgroundColor(Color.Transparent)
        .accessibilityText((this.draft.type === kind ? '已选中，' : '') + LABELS[i])
        .onClick(() => { this.changeType(kind) })
      }, (kind: string) => kind)
    }.width('100%')
  }

  @Builder
  dateLine() {
    Row({ space: 8 }) {
      Row({ space: 10 }) {
        Text(new Date(this.draft.wall).toISOString().slice(8, 10))
          .fontSize(24).fontColor(C.ink).fontWeight(FontWeight.Medium)
        Column({ space: 1 }) {
          Text(this.dateCaption()).fontSize(12).fontColor(C.ink)
          Row({ space: 8 }) {
            Text(this.weekday()).fontSize(12).fontColor(C.muted)
            if (this.draft.backfill()) {
              Text('补记').fontSize(12).fontColor(C.accent)
            }
          }
        }.alignItems(HorizontalAlign.Start)
      }
      .layoutWeight(1).constraintSize({ minHeight: 44 })
      .accessibilityText('修改日期，' + this.dateCaption() + new Date(this.draft.wall).getUTCDate() + '日，' +
        this.weekday() + (this.draft.backfill() ? '，补记' : ''))
      .onClick(() => { this.pickDate() })
      Row({ space: 6 }) {
        SymbolGlyph($r('sys.symbol.clock')).fontSize(18).fontColor([C.subtle])
        Text(new Date(this.draft.wall).toISOString().slice(11, 16))
          .fontSize(15).fontColor(C.muted).fontWeight(FontWeight.Medium)
      }
      .constraintSize({ minHeight: 44 })
      .accessibilityText('修改时间，' + new Date(this.draft.wall).toISOString().slice(11, 16))
      .onClick(() => { this.pickTime() })
    }.width('100%')
  }

  @Builder
  note() {
    Column() {
      this.dateLine()
      Divider().color(C.line).margin({ top: 8, bottom: 14 })
      TextArea({ text: this.draft.content, placeholder: this.draft.type === 'text' ? '这一刻，想记下什么？' : '写一句话（选填）' })
        .width('100%').constraintSize({ minHeight: this.draft.type === 'text' ? 124 : 76, maxHeight: 320 })
        .fontSize(16).lineHeight(25).fontColor(C.ink).placeholderColor(C.muted)
        .backgroundColor(Color.Transparent).borderRadius(0).padding(0)
        .maxLength(5000).onChange((text: string) => { this.mark(); this.draft.content = text })
      if (this.missing) {
        Column({ space: 4 }) {
          Text('有 ' + this.missing + ' 个本地附件不可用，请重新选择。').fontSize(14).lineHeight(21).fontColor(C.danger)
          Button('忽略缺失附件', { type: ButtonType.Normal }).fontSize(14).fontColor(C.danger).height(44)
            .padding(0).backgroundColor(Color.Transparent).onClick(() => { this.skipMissing() })
        }.alignItems(HorizontalAlign.Start).width('100%').padding(12).backgroundColor(C.dangerSoft)
        .borderRadius(12).margin({ bottom: 12 })
      }
      if (this.editing || this.draft.type !== 'text') {
        Attachments({ editing: !!this.editing, type: this.draft.type, draftSlot: this.draftSlot, kept: this.draft.retained,
          photos: $photos, recordingOrVideo: $recordingOrVideo, recording: $recording, processing: $busy,
          progress: this.progress,
          onChange: (items: ExifInfo[], added: number) => { this.mediaChanged(items, added) },
          onRemove: (id: string) => {
            this.draft.retained = this.draft.retained.filter((m: MediaRow) => m.id !== id)
            this.mediaChanged([])
          } })
      }
      Row({ space: 8 }) {
        if (this.dirty) {
          Row({ space: 5 }) {
            if (this.draftHint === '草稿已保存在本机' || this.draftHint === '已恢复本机草稿') {
              SymbolGlyph($r('sys.symbol.checkmark')).fontSize(15).fontColor([C.muted])
            }
            Text(this.draftHint).fontSize(12).lineHeight(18)
              .fontColor(this.draftHint.includes('失败') ? C.danger : C.muted)
          }.layoutWeight(1).constraintSize({ minHeight: 40 }).onClick(() => { this.flush(!this.busy) })
        } else {
          Blank()
        }
        Text(this.draft.content.length + ' / 5000').fontSize(12)
          .fontColor(this.draft.content.length === 5000 ? C.accent : C.muted)
      }.width('100%').constraintSize({ minHeight: 40 }).margin({ top: 4 })
    }
    .width('100%').padding({ left: 16, right: 16, top: 10, bottom: 4 })
    .backgroundColor(C.surface).border({ width: 1, color: C.line, radius: 16 })
  }

  @Builder
  section(key: string, title: string, symbol: Resource) {
    Row({ space: 10 }) {
      SymbolGlyph(symbol).fontSize(19).fontColor([this.open === key ? C.accent : C.subtle])
      Text(title).fontSize(15).fontColor(C.ink).fontWeight(FontWeight.Medium)
      Text(this.sectionText(key)).fontSize(14)
        .fontColor(key === 'chain' && this.draft.chainId ? C.accent : C.muted)
        .layoutWeight(1).maxLines(2).textAlign(TextAlign.End).textOverflow({ overflow: TextOverflow.Ellipsis })
      SymbolGlyph(this.open === key ? $r('sys.symbol.chevron_down') : $r('sys.symbol.chevron_right')).fontSize(13).fontColor([C.subtle])
    }
    .width('100%').constraintSize({ minHeight: 50 }).onClick(() => { this.open = this.open === key ? '' : key })
  }

  @Builder
  chainPicker() {
    this.section('chain', this.editing ? '时光链' : '发布到', $r('sys.symbol.link'))
    if (this.open === 'chain' && this.choices.length) {
      Column({ space: 4 }) {
        if (this.editing && this.choices.length > 1) {
          Text('换链会清除原链的标签和人物。模板不同的链也会清空结构化内容，评论会保留。')
            .fontSize(13).lineHeight(20).fontColor(C.muted).margin({ bottom: 6 })
        }
        ForEach(this.choices, (c: Chain) => {
          Row({ space: 8 }) {
            Text(c.name).fontSize(15).fontColor(c.id === this.draft.chainId ? C.accent : C.ink)
              .layoutWeight(1).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
            if (c.id === this.draft.chainId) {
              SymbolGlyph($r('sys.symbol.checkmark')).fontSize(18).fontColor([C.accent])
            }
          }.width('100%').constraintSize({ minHeight: 44 }).padding({ left: 12, right: 12 })
          .backgroundColor(c.id === this.draft.chainId ? C.wash : C.quiet).borderRadius(10)
          .onClick(() => { this.changeChain(c.id) })
        }, (c: Chain) => c.id + ':' + c.name)
      }.width('100%').alignItems(HorizontalAlign.Start).margin({ bottom: 12 })
    }
  }

  @Builder
  place() {
    Row({ space: 8 }) {
      SymbolGlyph($r('sys.symbol.local')).fontSize(19).fontColor([C.subtle])
      TextInput({ text: this.draft.placeName, placeholder: '添加地点' }).layoutWeight(1).height(44)
        .padding(0).borderRadius(0).backgroundColor(Color.Transparent)
        .fontColor(C.ink).fontSize(15).placeholderColor(C.muted).maxLength(255)
        .onChange((text: string) => {
          if (text === this.draft.placeName) return
          this.mark()
          this.draft.setPlaceName(text)
        })
      if (supportsMapPicker()) {
        Button('选点', { type: ButtonType.Normal })
          .fontColor(C.accent).height(44).constraintSize({ minWidth: 44 }).fontSize(14)
          .padding({ left: 6, right: 6 }).backgroundColor(Color.Transparent).borderRadius(8)
          .accessibilityText('在地图上选择地点')
          .onClick(() => { if (!this.pickingMap) this.mapPlace() })
      }
      Button(this.draft.positionBusy && !this.pickingMap ? '定位中…' : '定位', { type: ButtonType.Normal })
        .fontColor(C.accent).height(44).constraintSize({ minWidth: 44 }).fontSize(14)
        .padding({ left: 6, right: 6 }).backgroundColor(Color.Transparent).borderRadius(8)
        .onClick(() => { if (!this.draft.positionBusy && !this.pickingMap) this.devicePlace(true) })
    }.width('100%').constraintSize({ minHeight: 50 })
    if (this.draft.coords) {
      Row({ space: 8 }) {
        Text(this.draft.coords.lat.toFixed(4) + ', ' + this.draft.coords.lng.toFixed(4))
          .fontSize(13).fontColor(C.muted)
        SymbolGlyph($r('sys.symbol.xmark')).fontSize(16).fontColor([C.muted])
      }
      .padding({ left: 12, right: 12 }).constraintSize({ minHeight: 40 })
      .backgroundColor(C.quiet).borderRadius(10).margin({ bottom: 12 })
      .accessibilityText('移除定位坐标').onClick(() => { this.mark(); this.draft.removeCoords() })
    }
  }

  @Builder
  personPicker() {
    this.section('people', '人物', $r('sys.symbol.person'))
    if (this.open === 'people') {
      Column({ space: 10 }) {
        if (this.selection.people.length) {
          Flex({ wrap: FlexWrap.Wrap, space: { main: LengthMetrics.vp(8), cross: LengthMetrics.vp(8) } }) {
            ForEach(this.selection.people, (p: Person) => {
              FormChip({ label: p.name + (p.source === 'ai' ? ' · AI' : ''), selected: true, removable: true,
                tap: () => { this.togglePerson(p) } })
            }, (p: Person) => p.id + ':' + p.name)
          }
        }
        Row({ space: 8 }) {
          Row({ space: 8 }) {
            SymbolGlyph($r('sys.symbol.magnifyingglass')).fontSize(18).fontColor([C.subtle])
            TextInput({ text: this.search, placeholder: '搜索或输入姓名' }).layoutWeight(1).height(44)
              .maxLength(50).fontColor(C.ink).fontSize(15).padding(0).borderRadius(0)
              .placeholderColor(C.muted).backgroundColor(Color.Transparent)
              .onChange((text: string) => { this.search = text }).onSubmit(() => { this.addPerson(this.search.trim()) })
          }.layoutWeight(1).padding({ left: 12, right: 8 }).backgroundColor(C.quiet).borderRadius(10)
          Button('添加', { type: ButtonType.Normal }).fontSize(14).fontColor(C.accent)
            .padding(0).width(44).height(44).backgroundColor(Color.Transparent).borderRadius(8)
            .enabled(!!this.search.trim()).onClick(() => { this.addPerson(this.search.trim()) })
        }.width('100%')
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
      }.width('100%').alignItems(HorizontalAlign.Start).margin({ bottom: 12 })
    }
  }

  @Builder
  tagsPicker() {
    this.section('tags', '标签', $r('sys.symbol.bookmark'))
    if (this.tagsReady && this.selection.unavailableTags(this.tags).length) {
      Button('移除已失效的标签（' + this.selection.unavailableTags(this.tags).length + '）', { type: ButtonType.Normal })
        .fontSize(14).height(44).fontColor(C.danger).backgroundColor(C.dangerSoft).borderRadius(10)
        .margin({ bottom: 12 }).onClick(() => {
          this.mark()
          const invalid = this.selection.unavailableTags(this.tags)
          this.selection.tags = this.selection.tags.filter((id: string) => !invalid.includes(id))
        })
    }
    if (this.open === 'tags') {
      if (!this.tags.length) {
        Text('这条链还没有标签，可在链设置中创建。').fontSize(14).lineHeight(21).fontColor(C.muted)
          .margin({ bottom: 12 })
      } else {
        Flex({ wrap: FlexWrap.Wrap, space: { main: LengthMetrics.vp(8), cross: LengthMetrics.vp(8) } }) {
          ForEach(this.tags, (t: Tag) => {
            FormChip({ label: t.name, selected: this.selection.tags.includes(t.id),
              tap: () => { this.toggleTag(t.id) } })
          }, (t: Tag) => t.id + ':' + t.name)
        }.margin({ bottom: 12 })
      }
    }
  }

  @Builder
  metadata() {
    Column() {
      this.chainPicker()
      Divider().color(C.line).margin({ left: 29 })
      this.place()
      Divider().color(C.line).margin({ left: 29 })
      this.personPicker()
      Divider().color(C.line).margin({ left: 29 })
      this.tagsPicker()
    }.width('100%').backgroundColor(C.surface).padding({ left: 16, right: 16 })
    .alignItems(HorizontalAlign.Start).border({ width: 1, color: C.line, radius: 16 })
  }

  @Builder
  compose() {
    Scroll() {
      Column({ space: 12 }) {
        if (!this.editing) {
          this.modes()
        }
        if (this.accessIssue()) {
          Text(this.accessIssue()).fontSize(14).lineHeight(21).fontColor(C.danger)
            .constraintSize({ minHeight: 44 }).width('100%').padding(12).backgroundColor(C.dangerSoft)
            .borderRadius(12).enabled(!this.refreshing).onClick(() => { this.refreshChoices() })
        }
        this.note()
        if (this.dictionaryError) {
          Button('部分选项加载失败，点此重试', { type: ButtonType.Normal })
            .fontColor(C.danger).backgroundColor(C.dangerSoft).height(44).borderRadius(12).width('100%')
            .fontSize(14).onClick(() => { this.loadOptions(this.draft.chainId) })
        }
        this.metadata()
        if (this.draft.templateDropped) {
          Text('目标链的模板不同，保存后将转成普通时刻。原模板字段不会保留。')
            .fontSize(14).lineHeight(21).fontColor(C.muted)
        } else if (this.hasTemplate()) {
          TemplateForm({ manifest: this.manifest, locked: !!this.editing, kind: this.selection.kind, chain: this.draft.chainId,
            data: this.selection.payload, changeKind: (kind: string) => {
              this.mark()
              this.selection.kind = kind
              this.selection.payload = {}
            }, changeData: (data: Payload) => { this.mark(); this.selection.payload = data } })
        }
      }
      .width('100%').constraintSize({ maxWidth: 720 }).alignItems(HorizontalAlign.Start)
      .padding({ left: this.compact ? 12 : 16, right: this.compact ? 12 : 16, top: this.editing ? 12 : 0, bottom: 32 })
      .enabled(!this.busy)
    }.layoutWeight(1).width('100%').align(Alignment.Top)
    .onAreaChange((_old: Area, area: Area) => { this.compact = Number(area.width) < 330 })
  }

  build() {
    Column() {
      Header({ primary: true, title: this.editing ? '编辑时刻' : '记下此刻',
        action: this.loading || this.problem || this.recording ? '' : this.busy ||
          (this.refreshFailed || !this.choices.length ? (this.dirty ? '存草稿' : '') : this.editing ? '保存' : '发布'),
        onAction: () => {
          if (this.refreshFailed || !this.choices.length) this.keepAndLeave()
          else this.save()
        } })
      if (this.loading) {
        Column({ space: 12 }) {
          LoadingProgress().width(38).height(38).color(C.action)
          if (this.importHint) {
            Text(this.importHint).fontSize(14).fontColor(C.muted)
          }
        }.layoutWeight(1).width('100%').justifyContent(FlexAlign.Center)
      } else if (this.problem || (!this.refreshing && !this.refreshFailed && !this.draft.chainId && !this.dirty)) {
        Column({ space: 16 }) {
          SymbolGlyph($r('sys.symbol.link')).fontSize(28).fontColor([C.subtle])
          Text(this.problem || '还没有可以发布的时光链')
            .fontSize(16).lineHeight(25).textAlign(TextAlign.Center).fontColor(C.muted)
          Button(this.problem ? '重新加载' : '新建时光链', { type: ButtonType.Normal })
            .height(44).fontSize(15).fontWeight(FontWeight.Medium).borderRadius(12)
            .fontColor(C.actionFg).backgroundColor(C.action).onClick(() => {
              if (this.problem) this.load()
              else Nav.replace('newChain')
            })
        }.layoutWeight(1).justifyContent(FlexAlign.Center).padding(24).width('100%')
      } else {
        this.compose()
      }
    }.width('100%').height('100%').backgroundColor(C.bg)
  }
}

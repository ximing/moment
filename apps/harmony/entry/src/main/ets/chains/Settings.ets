import { systemShare } from '@kit.ShareKit'
import { uniformTypeDescriptor } from '@kit.ArkData'
import { api, C, confirmAction, context, errorText, Header, Nav, toast, WEB } from '../core/Core'
import { relativeTime } from '../core/Time'
import { pickImage } from '../compose/Upload'
import { ChainMark, MemberMark, swatch } from './Identity'
import {
  Chain, ChainPayload, Trip, validDay, COLORS, ICONS, Invitation, InviteBody, Job, Jobs, Links, Member, MemberRole, NewName,
  settingsSection, jobsDelay, keepJobsOnFailure, renamedPerson,
  Person, Persons, Profile, PublicLink, canManageLink, linkStatus, roleTitle, sections, sectionTitle, shareBody, Tag, Tags, Transfer
} from './ChainModel'

function expired(expiresAt: string | null): boolean {
  return expiresAt !== null && Date.parse(expiresAt) <= Date.now()
}

@Component
struct Choice {
  @Prop label: string
  @Prop selected: boolean
  tap: () => void = () => {}

  build() {
    Button(this.label).height(44).fontSize(14).padding({ left: 14, right: 14 })
      .fontColor(this.selected ? C.selectFg : C.ink).backgroundColor(this.selected ? C.select : C.surface)
      .accessibilityText((this.selected ? '已选择，' : '') + this.label)
      .onClick(() => this.tap())
  }
}

/** Preserve unsaved profile, invite and dictionary drafts when switching sections or resizing. */
@Component
export struct SettingsPage {
  @Prop @Watch('reset') routeId: string
  @Prop section: string = ''
  @StorageProp('revision') @Watch('reload') revision: number = 0
  @State chain: Chain | undefined = undefined
  @StorageProp('foreground') @Watch('visibilityChanged') foreground: boolean = true
  @State current: string = ''
  @State loading: boolean = true
  @State saving: boolean = false
  @State failure: string = ''
  @State dictionaryProblem: string = ''
  @State members: Member[] = []
  @State invitations: Invitation[] = []
  @State generated: string = ''
  @State email: string = ''
  @State inviteRole: string = 'editor'
  @State links: PublicLink[] = []
  @State linkTime: number = Date.now()
  @State days: number = 0
  @State tags: Tag[] = []
  @State persons: Person[] = []
  @State personName: string = ''
  @State tagName: string = ''
  @State editingId: string = ''
  @State rename: string = ''
  @State jobs: Job[] = []
  @State birthday: string = ''
  @State babyName: string = ''
  @State trips: Trip[] = []
  @State tripName: string = ''
  @State startDate: string = ''
  @State endDate: string = ''
  @State tripIndex: number = -1
  @State datesChanged: boolean = false
  @State name: string = ''
  @State description: string = ''
  @State color: string = ''
  @State icon: string = ''
  private serial: number = 0
  private timer: number = -1
  private active: boolean = false
  private visible: boolean = false
  private scroller: Scroller = new Scroller()

  aboutToAppear(): void {
    this.active = true
    this.reset()
  }

  aboutToDisappear(): void {
    this.active = false
    this.serial++
    this.stopPolling()
  }

  private reset(): void {
    this.chain = undefined
    this.current = this.section
    this.members = []
    this.invitations = []
    this.links = []
    this.tags = []
    this.persons = []
    this.jobs = []
    this.email = ''
    this.inviteRole = 'editor'
    this.generated = ''
    this.tagName = ''
    this.personName = ''
    this.editingId = ''
    this.rename = ''
    this.days = 0
    this.reload()
  }

  private owner(): boolean {
    return this.chain?.myRole === 'owner'
  }

  private path(): string {
    return '/api/chains/' + this.routeId
  }

  private stageProfile(chain: Chain): void {
    this.birthday = chain.payload?.birthdate || ''
    this.babyName = chain.payload?.baby_name || ''
    this.trips = chain.payload?.trips?.slice() || []
    this.datesChanged = false
    this.editTrip(-1)
    this.name = chain.name
    this.description = chain.description ?? ''
    this.color = chain.color ?? ''
    this.icon = chain.icon ?? ''
  }

  private syncChain(chain: Chain): void {
    // A former owner's unsaved draft must not become the read-only profile.
    const roleChanged = this.chain?.myRole !== chain.myRole
    if (roleChanged || chain.myRole !== 'owner') this.stageProfile(chain)
    if (roleChanged) {
      this.generated = ''
      this.email = ''
      this.editingId = ''
    }
    this.chain = chain
    this.current = settingsSection(chain.myRole, this.current)
    if (!this.owner()) {
      this.invitations = []
      this.links = []
      this.jobs = []
    }
  }

  private async reload(): Promise<void> {
    if (!this.active) return
    const serial = ++this.serial
    this.stopPolling()
    this.loading = true
    this.failure = ''
    try {
      const chain = await api.get<Chain>(this.path())
      if (serial !== this.serial) return
      this.syncChain(chain)
      await this.loadSection()
    } catch (e) {
      if (serial !== this.serial) return
      this.chain = undefined
      this.failure = errorText(e as Error)
      this.loading = false
    }
  }

  private stopPolling(): void {
    if (this.timer !== -1) clearTimeout(this.timer)
    this.timer = -1
  }

  private visibilityChanged(): void {
    this.schedulePoll(true)
  }

  private schedulePoll(resumed: boolean = false): void {
    this.stopPolling()
    const visible = this.active && this.foreground && this.visible && !this.loading
    if (this.current === 'jobs') {
      const delay = jobsDelay(this.chain?.myRole ?? '', visible, resumed)
      if (delay >= 0) this.timer = setTimeout(() => { this.loadSection(true) }, delay)
    } else if (visible && this.owner() && this.current === 'share') {
      // Refresh the on-screen label at the next expiry without polling the API.
      this.linkTime = Date.now()
      let next = Infinity
      for (const link of this.links) {
        if (link.revokedAt || !link.expiresAt) continue
        const end = Date.parse(link.expiresAt)
        if (end > this.linkTime) next = Math.min(next, end)
      }
      if (Number.isFinite(next)) {
        this.timer = setTimeout(() => this.schedulePoll(), Math.min(next - this.linkTime, 86400000))
      }
    }
  }

  private async loadSection(quiet: boolean = false): Promise<void> {
    if (!this.active || !this.chain) return
    const serial = ++this.serial
    const path = this.path()
    this.stopPolling()
    if (!quiet) {
      this.loading = true
      this.failure = ''
    }
    try {
      switch (this.current) {
        case 'members': {
          const members = await api.get<Member[]>(path + '/members')
          if (serial !== this.serial) return
          this.members = members
          if (this.owner()) {
            const invites = await api.get<Invitation[]>(path + '/invites')
            if (serial === this.serial) this.invitations = invites
          }
          break
        }
        case 'share': {
          const links = await api.get<Links>(path + '/share-links')
          if (serial === this.serial) this.links = links.items
          break
        }
        case 'jobs': {
          const jobs = await api.get<Jobs>(path + '/jobs')
          if (serial === this.serial) {
            this.jobs = jobs.jobs
            this.failure = ''
          }
          break
        }
        case 'tags': {
          const tags = await api.get<Tags>(path + '/tags')
          if (serial === this.serial) this.tags = tags.tags
          break
        }
        case 'people': {
          const people = await api.get<Persons>(path + '/persons')
          if (serial === this.serial) this.persons = people.persons
          break
        }
      }
    } catch (e) {
      if (serial !== this.serial) return
      const error = e as Error
      if (this.current === 'jobs' && !keepJobsOnFailure(this.chain.myRole, error.message)) {
        this.jobs = []
        // Refresh membership once after a background poll loses access.
        if (quiet) {
          this.reload()
          return
        }
        this.chain = undefined
      }
      this.failure = errorText(error)
    } finally {
      if (serial === this.serial) {
        this.loading = false
        this.schedulePoll()
      }
    }
  }

  private select(key: string): void {
    if (this.saving || this.current === key || !sections(this.chain?.myRole ?? '').includes(key)) return
    this.current = key
    this.dictionaryProblem = ''
    this.scroller.scrollTo({ xOffset: 0, yOffset: 0 })
    this.loadSection()
  }

  private async apply(task: () => Promise<void>, broadcast: boolean = false): Promise<void> {
    if (this.saving) return
    this.saving = true
    this.dictionaryProblem = ''
    try {
      await task()
      if (broadcast) Nav.changed()
      else await this.loadSection()
    } catch (e) {
      if (this.current === 'tags' || this.current === 'people') {
        this.dictionaryProblem = errorText(e as Error)
      } else toast(errorText(e as Error))
      if ((e as Error).message === 'CHAIN_ROLE_INSUFFICIENT') this.reload()
    } finally {
      this.saving = false
    }
  }

  private editTrip(index: number): void {
    this.tripIndex = index
    this.tripName = this.trips[index]?.name ?? ''
    this.startDate = this.trips[index]?.start ?? ''
    this.endDate = this.trips[index]?.end ?? ''
  }

  private putTrip(): void {
    if (!this.tripName.trim()) { toast('请填写行程名称'); return }
    if (!validDay(this.startDate) || !validDay(this.endDate) || this.endDate < this.startDate) {
      toast('请检查行程日期，结束日不能早于开始日')
      return
    }
    const trip: Trip = { name: this.tripName.trim(), start: this.startDate, end: this.endDate }
    if (this.tripIndex >= 0) {
      trip.cover_media_id = this.trips[this.tripIndex].cover_media_id
      this.trips.splice(this.tripIndex,1,trip)
    } else {
      if (this.trips.length >= 50) { toast('最多添加 50 段行程'); return }
      this.trips.push(trip)
    }
    this.datesChanged = true
    this.editTrip(-1)
  }

  private async save(): Promise<void> {
    if (!this.name.trim()) {
      toast('请填写时光链的名称')
      return
    }
    const body: Profile = { name: this.name.trim(), description: this.description.trim() || null }
    if (this.chain?.template === 'travel') {
      if (this.tripName || this.startDate || this.endDate) { toast('请先添加或取消正在编辑的行程'); return }
      if (this.datesChanged) body.payload = { trips: this.trips }
    } else if (this.chain?.template === 'baby' && this.datesChanged) {
      if (this.birthday && !validDay(this.birthday)) { toast('请按 YYYY-MM-DD 填写有效生日'); return }
      const data: ChainPayload = { gender: this.chain.payload?.gender }
      if (this.birthday) data.birthdate = this.birthday
      if (this.babyName.trim()) data.baby_name = this.babyName.trim()
      body.payload = data
    }
    // Send only changed selectors. Omitting them keeps an existing photo and its focus intact.
    if (this.icon && this.icon !== this.chain?.icon) body.icon = this.icon
    else if (!this.icon && this.color && this.color !== this.chain?.color) body.color = this.color
    await this.apply(async () => {
      const updated = await api.patch<Chain>(this.path(), body)
      this.chain = updated
      this.stageProfile(updated)
      toast('资料已保存')
    }, true)
  }

  private async changePicture(avatar: boolean, remove: boolean): Promise<void> {
    if (this.saving) return
    const label = avatar ? '头像' : '封面'
    if (remove && !await confirmAction('移除' + label, '要移除这条链的' + label + '吗？', '移除')) return
    const id = this.routeId
    await this.apply(async () => {
      const mediaId = remove ? null : await pickImage()
      if (mediaId === '') return
      const patch: Profile = {}
      if (avatar) patch.avatarMediaId = mediaId
      else patch.coverMediaId = mediaId
      try {
        if (!this.active || id !== this.routeId) throw new Error('已离开这条链')
        const updated = await api.patch<Chain>(this.path(), patch)
        this.chain = updated
        if (avatar) {
          this.color = updated.color ?? ''
          this.icon = updated.icon ?? ''
        }
        toast(label + '已更新')
      } catch (e) {
        if (mediaId) api.delete<void>('/api/media/' + mediaId).catch(() => {})
        throw e as Error
      }
    }, true)
  }

  private async removeOrLeave(): Promise<void> {
    const owner = this.owner()
    const id = this.routeId
    const epoch = api.epoch
    const prompt = owner ? '删除后所有成员都无法访问这条链和其中的时刻。此操作不可撤销。' :
      '退出后将无法继续查看或记录，除非再次被邀请。'
    if (this.saving || !await confirmAction((owner ? '删除' : '退出') + '「' + this.chain?.name + '」',
      prompt, owner ? '删除' : '退出')) return
    if (!this.active || this.saving || id !== this.routeId || epoch !== api.epoch || owner !== this.owner()) return
    this.saving = true
    try {
      await api.delete<void>(owner ? this.path() : this.path() + '/members/' + api.userId)
      if (epoch !== api.epoch) return
      // DELETE is authoritative even if the next GET fails. Notify mounted lists
      // before navigation and also prune the snapshot used by newly mounted tabs.
      AppStorage.setOrCreate('removedChain', id + ':' + Date.now())
      const cached = AppStorage.get<Chain[]>('chainList')
      if (cached?.some((item: Chain) => item.id === id)) {
        AppStorage.setOrCreate('chainList', cached.filter((item: Chain) => item.id !== id))
      }
      if (this.active && id === this.routeId) Nav.home('chains', true)
      else Nav.changed()
    } catch (e) {
      toast(errorText(e as Error))
    } finally {
      this.saving = false
    }
  }

  private async changeMember(member: Member, operation: string): Promise<void> {
    if (!this.owner() || member.role === 'owner' || member.userId === api.userId) return
    const path = this.path() + '/members/' + member.userId
    if (operation === 'transfer') {
      if (!await confirmAction('转让时光链', '把主理人转让给「' + member.nickname + '」？转让后你将成为编辑。', '转让')) return
      await this.apply(async () => {
        const body: Transfer = { userId: member.userId }
        this.syncChain(await api.post<Chain>(this.path() + '/transfer', body))
      }, true)
    } else if (operation === 'remove') {
      if (!await confirmAction('移出成员', '将「' + member.nickname + '」移出这条链？', '移出')) return
      await this.apply(async () => { await api.delete<void>(path) }, true)
    } else {
      const role = member.role === 'editor' ? 'viewer' : 'editor'
      if (!await confirmAction('修改角色', '将「' + member.nickname + '」改为' + roleTitle(role) + '？', '确定')) return
      await this.apply(async () => {
        const body: MemberRole = { role: role }
        await api.patch<Member>(path, body)
      }, true)
    }
  }

  private async send(token: string, invite: boolean): Promise<void> {
    const url = WEB + (invite ? '/invites/' : '/share/') + token
    const content = invite ? '邀请你加入「' + this.chain?.name + '」时光链 ' + url : url
    try {
      const data = new systemShare.SharedData({ utd: uniformTypeDescriptor.UniformDataType.PLAIN_TEXT, content: content })
      await new systemShare.ShareController(data).show(context(), {})
    } catch (_) {
      toast('无法打开分享面板，请稍后重试')
    }
  }

  private async invite(): Promise<void> {
    const body: InviteBody = { role: this.inviteRole }
    const email = this.email.trim()
    if (email && !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) {
      toast('请填写有效的邮箱')
      return
    }
    if (email) body.email = email
    await this.apply(async () => {
      const invitation = await api.post<Invitation>(this.path() + '/invites', body)
      this.email = ''
      if (email) toast('已发出邀请。对方若已注册，会在通知里看到。')
      else {
        this.generated = invitation.token
        if (this.active) this.send(invitation.token, true)
      }
    })
  }

  private async createLink(): Promise<void> {
    if (!await confirmAction('创建分享链接', '拿到链接的人无需登录就能浏览这条链。请仅发给你信任的人。', '创建')) return
    await this.apply(async () => {
      await api.post<PublicLink>(this.path() + '/share-links', shareBody(this.days, Date.now()))
      toast('已创建分享链接')
    })
  }

  private async revoke(id: string, invite: boolean): Promise<void> {
    if (!this.owner()) return
    if (!await confirmAction(invite ? '吊销邀请' : '吊销分享链接', '吊销后将无法再使用这条链接。', '吊销')) return
    if (!this.active || !this.owner()) return
    await this.apply(async () => {
      await api.delete<void>((invite ? '/api/invites/' : '/api/share-links/') + id)
      if (invite) this.generated = ''
    })
  }

  private async saveName(person: boolean, edit: boolean): Promise<void> {
    if (!this.active || this.saving || this.loading) return
    const name = edit ? renamedPerson(this.persons, this.editingId, this.rename) :
      (person ? this.personName : this.tagName).trim()
    if (!name) {
      if (edit) this.editingId = ''
      return
    }
    const body: NewName = { name: name }
    await this.apply(async () => {
      if (edit) {
        await api.patch<Object>(this.path() + '/persons/' + this.editingId, body)
        this.editingId = ''
      } else {
        await api.post<Object>(this.path() + (person ? '/persons' : '/tags'), body)
        if (person) this.personName = ''
        else this.tagName = ''
      }
    }, true)
  }

  private editPerson(person: Person): void {
    if (this.saving) return
    this.rename = person.name
    this.editingId = person.id
  }

  private async deleteName(id: string, name: string, person: boolean): Promise<void> {
    if (!await confirmAction('去掉「' + name + '」', '相关时刻上的' + (person ? '人物' : '标签') + '关联也会移除，时刻本身会保留。', '去掉')) return
    await this.apply(async () => {
      await api.delete<void>((person ? this.path() + '/persons/' : '/api/tags/') + id)
      if (this.editingId === id) this.editingId = ''
    }, true)
  }

  @Builder
  private title(value: string) {
    Text(value).fontSize(17).fontWeight(FontWeight.Medium).fontColor(C.ink).margin({ top: 8 })
  }

  @Builder
  private hint(value: string) {
    Text(value).fontSize(13).fontColor(C.muted).lineHeight(20)
  }

  @Builder
  private action(value: string, danger: boolean, run: () => void) {
    Button(value).height(44).fontSize(14).constraintSize({ minWidth: 44 }).padding({ left: 8, right: 8 })
      .fontColor(danger ? C.danger : C.tag).backgroundColor(Color.Transparent).onClick(run)
  }

  @Builder
  private profile() {
    if (this.chain?.coverUrl) {
      Image(this.chain?.coverUrl ?? '').objectFit(ImageFit.Cover)
        .width('100%').aspectRatio(2.8).borderRadius(16)
    }
    Row({ space: 12 }) {
      ChainMark({ chainId: this.routeId, color: this.color, icon: this.icon,
        avatarUrl: (this.icon || this.color) ? '' : (this.chain?.avatarUrl ?? '') })
      Column({ space: 4 }) {
        Text(this.name || '时光链').fontColor(C.ink).fontSize(19).fontWeight(FontWeight.Medium)
        Text(roleTitle(this.chain?.myRole ?? '') + ' · ' + this.chain?.memberCount + ' 人')
          .fontSize(13).fontColor(C.muted).lineHeight(20)
      }.alignItems(HorizontalAlign.Start).layoutWeight(1)
    }.width('100%')
    if (this.owner()) {
      Flex({ wrap: FlexWrap.Wrap }) {
        this.action('更换头像', false, () => this.changePicture(true, false))
        this.action('更换封面', false, () => this.changePicture(false, false))
        if (this.chain?.avatarUrl) {
          this.action('移除头像', true, () => this.changePicture(true, true))
        }
        if (this.chain?.coverUrl) {
          this.action('移除封面', true, () => this.changePicture(false, true))
        }
      }
      this.hint('更换图片会立即保存。也可以用下面的色点或表情替代头像。')
      TextInput({ text: this.name, placeholder: '链名（1–100 字）' }).height(48).maxLength(100)
        .fontColor(C.ink).backgroundColor(C.surface).borderRadius(12)
        .onChange((value: string) => { this.name = value })
      TextArea({ text: this.description, placeholder: '描述（可选）' }).height(92).maxLength(2000)
        .fontColor(C.ink).backgroundColor(C.surface).borderRadius(12)
        .onChange((value: string) => { this.description = value })
      Flex({ wrap: FlexWrap.Wrap }) {
        ForEach(COLORS, (color: string) => {
          Stack() {
            Circle().width(30).height(30).fill(swatch(color))
            if (this.color === color && !this.icon) {
              Text('✓').fontColor(C.actionFg).fontSize(16).fontWeight(FontWeight.Bold)
            }
          }.width(44).height(44).accessibilityText('选择颜色 ' + color)
          .onClick(() => {
            this.color = color
            this.icon = ''
          })
        })
      }
      Flex({ wrap: FlexWrap.Wrap }) {
        ForEach(ICONS, (icon: string) => {
          Text(icon).fontSize(23).width(44).height(44).textAlign(TextAlign.Center)
            .borderRadius(22).backgroundColor(this.icon === icon ? C.select : Color.Transparent)
            .onClick(() => {
              this.icon = icon
              this.color = ''
            })
        })
      }
      if (this.chain?.template === 'baby') {
        this.title('宝宝资料')
        TextInput({text: this.babyName, placeholder: '宝宝昵称'}).height(46).maxLength(50)
          .backgroundColor(C.surface).fontColor(C.ink).onChange((v: string) => { this.babyName = v; this.datesChanged = true })
        TextInput({text: this.birthday, placeholder: '生日 YYYY-MM-DD'}).height(46).maxLength(10)
          .backgroundColor(C.surface).fontColor(C.ink).onChange((v: string) => { this.birthday = v; this.datesChanged = true })
        this.hint('设置生日后，时间线会显示记录当天的年龄。')
      } else if (this.chain?.template === 'travel') {
        this.title('行程')
        ForEach(this.trips,(trip: Trip,i: number) => {
          Row() {
            Column({space: 4}) {
              Text(trip.name).fontColor(C.ink).fontSize(15)
              Text(trip.start + ' 至 ' + trip.end).fontColor(C.muted).fontSize(12)
            }.alignItems(HorizontalAlign.Start).layoutWeight(1)
            this.action('编辑',false,() => this.editTrip(i))
            this.action('移除',true,() => {
              this.trips.splice(i,1)
              this.datesChanged = true
              if (this.tripIndex === i) this.editTrip(-1)
              else if (this.tripIndex > i) this.tripIndex--
            })
          }.width('100%')
        },(trip: Trip,i: number) => String(i) + JSON.stringify(trip))
        TextInput({text: this.tripName,placeholder: '行程名称'}).maxLength(100).height(46)
          .backgroundColor(C.surface).fontColor(C.ink).onChange((s: string) => { this.tripName = s })
        TextInput({text: this.startDate,placeholder: '开始日 YYYY-MM-DD'}).maxLength(10).height(46)
          .backgroundColor(C.surface).fontColor(C.ink).onChange((s: string) => { this.startDate = s })
        TextInput({text: this.endDate,placeholder: '结束日 YYYY-MM-DD'}).maxLength(10).height(46)
          .backgroundColor(C.surface).fontColor(C.ink).onChange((s: string) => { this.endDate = s })
        Row() {
          Button(this.tripIndex < 0 ? '添加行程' : '更新行程').height(44).fontColor(C.tag).backgroundColor(C.secondaryBg)
            .onClick(() => this.putTrip())
          this.action('取消',false,() => this.editTrip(-1))
        }
        this.hint('点「保存资料」后，时间线会按行程日期分组。')
      }
      Button('保存资料').height(48).width('100%').fontColor(C.actionFg).backgroundColor(C.action)
        .enabled(this.name.trim().length > 0).onClick(() => this.save())
    } else {
      if (this.description) {
        Text(this.description).fontColor(C.ink).fontSize(16).lineHeight(24)
      }
      this.hint('只有主理人可以修改资料。')
    }
    Divider().color(C.line).margin({ top: 12 })
    if (this.owner()) {
      this.action('删除这条链', true, () => this.removeOrLeave())
    } else {
      this.action('退出这条链', true, () => this.removeOrLeave())
    }
  }

  @Builder
  private memberList() {
    Text('成员（' + this.members.length + '）').fontSize(17).fontWeight(FontWeight.Medium).fontColor(C.ink).margin({ top: 8 })
    ForEach(this.members, (member: Member) => {
      Column() {
        Row({ space: 10 }) {
          MemberMark({ member: member })
          Text(member.nickname + (member.userId === api.userId ? '（我）' : '')).fontSize(16)
            .fontColor(C.ink).layoutWeight(1)
          this.hint(roleTitle(member.role))
        }.width('100%')
        if (this.owner() && member.role !== 'owner' && member.userId !== api.userId) {
          Flex({ justifyContent: FlexAlign.End, wrap: FlexWrap.Wrap }) {
            this.action(member.role === 'editor' ? '改为只读' : '改为编辑', false, () => this.changeMember(member, 'role'))
            this.action('转让', false, () => this.changeMember(member, 'transfer'))
            this.action('移出', true, () => this.changeMember(member, 'remove'))
          }
        }
      }.width('100%').padding(12).backgroundColor(C.surface).borderRadius(14)
    }, (member: Member) => JSON.stringify(member))
    if (this.owner() || this.chain?.myRole === 'editor') {
      this.title('邀请家人')
      this.hint('填对方注册邮箱，对方会在通知里看到邀请。也可以只生成链接。')
      Row({ space: 8 }) {
        Choice({ label: '编辑', selected: this.inviteRole === 'editor', tap: () => { this.inviteRole = 'editor' } })
        Choice({ label: '只读', selected: this.inviteRole === 'viewer', tap: () => { this.inviteRole = 'viewer' } })
      }
      TextInput({ text: this.email, placeholder: '注册邮箱（可选）' }).type(InputType.Email).maxLength(255)
        .fontColor(C.ink).backgroundColor(C.surface).height(48).borderRadius(12)
        .onChange((value: string) => { this.email = value })
      Button(this.email.trim().length ? '发出邀请' : '生成邀请链接').height(48).width('100%')
        .fontColor(C.actionFg).backgroundColor(C.action).onClick(() => this.invite())
      if (!this.owner() && this.generated) {
        this.action('再次分享刚生成的邀请', false, () => this.send(this.generated, true))
      }
    }
    if (this.owner() && this.invitations.length) {
      this.title('邀请记录')
      ForEach(this.invitations, (invite: Invitation) => {
        Column({ space: 4 }) {
          Text((invite.email || '链接邀请') + ' · ' + roleTitle(invite.role)).fontSize(16).fontColor(C.ink)
          this.hint(relativeTime(invite.createdAt) + ' · ' +
            (invite.acceptedAt ? '已接受' : expired(invite.expiresAt) ? '已过期' : '待接受'))
          if (!invite.acceptedAt) {
            Row() {
              if (!expired(invite.expiresAt)) {
                this.action('发送', false, () => this.send(invite.token, true))
              }
              this.action('吊销', true, () => this.revoke(invite.id, true))
            }.width('100%').justifyContent(FlexAlign.End)
          }
        }.alignItems(HorizontalAlign.Start).width('100%').padding(12).backgroundColor(C.surface).borderRadius(14)
      }, (invite: Invitation) => invite.id + (invite.acceptedAt ?? ''))
    }
  }

  @Builder
  private sharing() {
    this.title('给长辈看这条链')
    this.hint('收到分享链接的人可以直接在浏览器里查看，不需要成为成员。')
    Flex({ wrap: FlexWrap.Wrap }) {
      ForEach([0, 7, 30], (days: number) => {
        Row() {
          Choice({ label: days === 0 ? '永不过期' : days + ' 天', selected: this.days === days, tap: () => { this.days = days } })
        }.margin({ right: 6, bottom: 4 })
      })
    }
    Button('创建分享链接').width('100%').height(48).fontColor(C.actionFg).backgroundColor(C.action)
      .onClick(() => this.createLink())
    ForEach(this.links, (link: PublicLink) => {
      Column({ space: 4 }) {
        Text(WEB + '/share/' + link.token.slice(0, 8) + '…').fontSize(15).fontColor(C.ink)
        Text(relativeTime(link.createdAt) + ' · ' + linkStatus(link, this.linkTime))
          .fontSize(13).fontColor(C.muted).lineHeight(20)
        if (canManageLink(this.chain?.myRole ?? '', link)) {
          Row() {
            this.action('发送', false, () => this.send(link.token, false))
            this.action('吊销', true, () => this.revoke(link.id, false))
          }.width('100%').justifyContent(FlexAlign.End)
        }
      }.alignItems(HorizontalAlign.Start).width('100%').padding(12).backgroundColor(C.surface).borderRadius(14)
    }, (link: PublicLink) => link.id + (link.revokedAt ?? ''))
  }

  @Builder
  private dictionary(person: boolean) {
    if (this.dictionaryProblem) {
      Text(this.dictionaryProblem).fontSize(14).lineHeight(20).fontColor(C.danger)
        .backgroundColor(C.dangerSoft).borderRadius(12).padding(12).width('100%')
    }
    this.hint(person ? '记下时刻时可以从这份名单里勾选和谁在一起。' : '给这条链的时刻加上标签，方便以后翻找。')
    Row({ space: 8 }) {
      TextInput({ text: person ? this.personName : this.tagName, placeholder: person ? '新人物' : '新标签' })
        .layoutWeight(1).height(48).borderRadius(12).maxLength(50).fontColor(C.ink).backgroundColor(C.surface)
        .onChange((value: string) => {
          if (person) this.personName = value
          else this.tagName = value
        })
      Button('添加').height(44).fontColor(C.actionFg).backgroundColor(C.action)
        .enabled((person ? this.personName : this.tagName).trim().length > 0)
        .onClick(() => this.saveName(person, false))
    }.width('100%')
    if (person && this.persons.length === 0) {
      this.hint('还没有人物。先加上外婆、妈妈这些常用的名字。')
    } else if (!person && this.tags.length === 0) {
      this.hint('还没有标签。')
    } else if (person) {
      ForEach(this.persons, (item: Person) => {
        Row() {
          if (this.editingId === item.id) {
            TextInput({ text: this.rename }).layoutWeight(1).height(44).fontColor(C.ink).backgroundColor(C.fieldBg)
              .maxLength(50).defaultFocus(true).enableKeyboardOnFocus(true).enterKeyType(EnterKeyType.Done)
              .id('rename-person-' + item.id)
              .onAreaChange((old: Area, area: Area) => {
                if (Number(old.width) > 0 || Number(area.width) <= 0 || this.editingId !== item.id) return
                try { this.getUIContext().getFocusController().requestFocus('rename-person-' + item.id) } catch {}
              })
              .onChange((value: string) => { this.rename = value }).onSubmit(() => this.saveName(true, true))
            Button('保存').height(44).fontSize(14).padding({ left: 8, right: 8 }).focusOnTouch(true)
              .fontColor(C.tag).backgroundColor(Color.Transparent).onClick(() => this.saveName(true, true))
            Button('取消').height(44).fontSize(14).padding({ left: 8, right: 8 }).focusOnTouch(true)
              .fontColor(C.tag).backgroundColor(Color.Transparent).onClick(() => { this.editingId = '' })
          } else {
            Text(item.name).fontSize(16).fontColor(C.ink).layoutWeight(1)
              .onClick(() => this.editPerson(item))
            this.action('改名', false, () => this.editPerson(item))
            this.action('去掉', true, () => this.deleteName(item.id, item.name, true))
          }
        }.width('100%').padding(10).backgroundColor(C.surface).borderRadius(12)
          // Save when focus leaves the row, allowing Cancel to take focus within the group first.
          .focusScopeId('person-row-' + item.id, true)
          .onBlur(() => {
            if (this.editingId === item.id && this.current === 'people' && this.foreground && this.visible) {
              this.saveName(true, true)
            }
          })
      }, (item: Person) => item.id + item.name)
    } else {
      ForEach(this.tags, (tag: Tag) => {
        Row() {
          Text('#' + tag.name + '（' + tag.momentCount + ' 条）').fontSize(16).fontColor(C.tag).layoutWeight(1)
          this.action('删除', true, () => this.deleteName(tag.id, tag.name, false))
        }.width('100%').padding(10).backgroundColor(C.surface).borderRadius(12)
      }, (item: Tag) => item.id + ':' + item.momentCount)
    }
  }

  @Builder
  private processing() {
    this.hint('压缩图和检索索引的后台任务，每 10 秒更新一次。')
    if (!this.jobs.length) {
      this.hint('没有处理中的任务。发布新照片后，压缩和索引会排在这里。')
    }
    ForEach(this.jobs, (job: Job) => {
      Column({ space: 6 }) {
        Row() {
          Text(job.type === 'moment.compress' ? '压缩图' : '索引').fontSize(16).fontColor(C.ink)
            .fontWeight(FontWeight.Medium).layoutWeight(1)
          Text(job.status === 'pending' ? '处理中' : job.status === 'failed' ? '失败' : '完成')
            .fontSize(14).fontColor(job.status === 'failed' ? C.danger : C.tag)
        }
        this.hint(job.momentId.slice(0, 8) + ' · ' + job.attempts + ' 次 · ' + new Date(job.createdAt).toLocaleString())
        if (job.lastError) {
          Text(job.lastError).fontColor(C.danger).fontSize(13)
        }
      }.alignItems(HorizontalAlign.Start).width('100%').padding(12).backgroundColor(C.surface).borderRadius(14)
    }, (job: Job) => JSON.stringify(job))
  }

  build() {
    Column() {
      Header({ title: this.chain?.name ?? '这条链' })
      if (this.chain) {
        Scroll() {
          Row({ space: 8 }) {
            ForEach(sections(this.chain?.myRole ?? ''), (key: string) => {
              Choice({ label: sectionTitle(key), selected: this.current === key, tap: () => this.select(key) })
            }, (key: string) => key)
          }.padding({ left: 16, right: 16 })
        }.width('100%').scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off).align(Alignment.Start)
      }
      Scroll(this.scroller) {
        Column({ space: 12 }) {
          if (this.failure) {
            Text(this.failure).fontColor(C.danger).fontSize(15)
            Button('重试').height(44).fontColor(C.ink).backgroundColor(C.secondaryBg).onClick(() => this.reload())
          }
          if (this.loading) {
            LoadingProgress().color(C.action).width(32).height(32).alignSelf(ItemAlign.Center)
          } else if (this.chain && (!this.failure || (this.current === 'jobs' && this.jobs.length > 0))) {
            if (this.current === 'profile') {
              this.profile()
            } else if (this.current === 'members') {
              this.memberList()
            } else if (this.current === 'share' && this.owner()) {
              this.sharing()
            } else if (this.current === 'tags') {
              this.dictionary(false)
            } else if (this.current === 'people') {
              this.dictionary(true)
            } else if (this.current === 'jobs' && this.owner()) {
              this.processing()
            }
          }
        }.width('100%').constraintSize({ maxWidth: 680 }).padding(16).alignItems(HorizontalAlign.Start).enabled(!this.saving)
      }.width('100%').layoutWeight(1).align(Alignment.Top)
      if (this.saving) {
        Row({ space: 8 }) {
          LoadingProgress().color(C.action).width(24).height(24)
          this.hint('正在处理，请稍候…')
        }.height(44)
      }
    }.width('100%').height('100%').backgroundColor(C.bg)
    .onVisibleAreaChange([0], (visible: boolean) => {
      this.visible = visible
      this.visibilityChanged()
    })
  }
}

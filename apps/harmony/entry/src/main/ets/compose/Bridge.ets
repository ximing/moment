import { Want } from '@kit.AbilityKit'
import { uniformTypeDescriptor } from '@kit.ArkData'
import { systemShare } from '@kit.ShareKit'
import { api, confirmAction, errorText, Nav, toast } from '../core/Core'
import { Page } from '../core/Model'
import { decodeDraft, exportDraft, ImportItem, importSelection, ImportSelection, shareKindFromPath, Snapshot } from './Draft'
import { createDraftSlot, draftCount, hasDraft, invalidateDraftCountCache, isDraftSlotLocked, listDrafts, readDraft, removeDraft } from './Local'

export { draftCount, hasDraft, invalidateDraftCountCache, listDrafts }

const KEY = 'moment.editor.v1'
interface PreparedShare { selection?: ImportSelection; error?: Error }
interface Incoming {
  want: Want
  continuation: boolean
  owner: string
  prepared?: Promise<PreparedShare>
}
export interface Launch {
  owner: string
  resume?: Snapshot
  share?: ImportSelection
  remote?: boolean
  draftSlot?: string
  initialType?: string
}

let pending: Incoming | undefined = undefined
let launch: Launch | undefined = undefined
let delivering = false
let version = 0

export class ComposeLifecycle {
  static flush?: () => boolean
  static activeSlot?: () => string
  static receiveShare?: (selection: ImportSelection) => Promise<boolean>
}

function isShareWant(want: Want, systemShareLaunch: boolean): boolean {
  return systemShareLaunch || want.action === 'ohos.want.action.sendData' ||
    want.action === 'ohos.want.action.sendMultipleData'
}

export function isDirectSharePending(): boolean {
  return !!pending && !pending.continuation
}

function classifyRecord(record: systemShare.SharedRecord): ImportItem | undefined {
  const utdId = (record.utd || '').trim()
  let desc: uniformTypeDescriptor.TypeDescriptor | null = null
  if (utdId) {
    try { desc = uniformTypeDescriptor.getTypeDescriptor(utdId) } catch {}
  }
  const plainText = uniformTypeDescriptor.UniformDataType.PLAIN_TEXT
  const textType = uniformTypeDescriptor.UniformDataType.TEXT
  const hyperlink = uniformTypeDescriptor.UniformDataType.HYPERLINK
  const imageType = uniformTypeDescriptor.UniformDataType.IMAGE
  const videoType = uniformTypeDescriptor.UniformDataType.VIDEO

  if (utdId === imageType || (!!desc && desc.belongsTo(imageType))) {
    return { kind: 'image', value: record.uri || '' }
  }
  if (utdId === videoType || (!!desc && desc.belongsTo(videoType))) {
    return { kind: 'video', value: record.uri || '' }
  }
  if (utdId === plainText || (!!textType && utdId === textType) || (!!hyperlink && utdId === hyperlink) ||
    (!!desc && (desc.belongsTo(plainText) || (!!textType && desc.belongsTo(textType))))) {
    const text = (record.content || '').trim()
    if (text) return { kind: 'text', value: record.content || '' }
    if (record.uri && /^https?:\/\//i.test(record.uri)) return { kind: 'text', value: record.uri }
    return { kind: 'text', value: '' }
  }
  const uri = (record.uri || '').trim()
  if (uri) {
    const label = (record.label || '').toUpperCase()
    const inferred = label === 'IMAGE' ? 'image' : label === 'VIDEO' ? 'video' :
      shareKindFromPath(uri) || shareKindFromPath(record.title || '')
    if (inferred === 'image' || inferred === 'video') return { kind: inferred, value: uri }
  }
  if ((record.content || '').trim()) {
    return { kind: 'text', value: record.content || '' }
  }
  return undefined
}

function fallbackItems(want: Want): ImportItem[] {
  const items: ImportItem[] = []
  const stream = want.parameters?.['ability.params.stream']
  const uris: string[] = []
  if (Array.isArray(stream)) {
    for (const entry of stream as Object[]) {
      if (typeof entry === 'string' && entry.trim()) uris.push(entry.trim())
    }
  } else if (typeof stream === 'string' && stream.trim()) {
    uris.push(stream.trim())
  }
  if (!uris.length && typeof want.uri === 'string' && want.uri.trim()) {
    uris.push(want.uri.trim())
  }
  for (const uri of uris) {
    const kind = shareKindFromPath(uri)
    if (kind === 'image' || kind === 'video') items.push({ kind: kind, value: uri })
  }
  const extraText = want.parameters?.['ohos.extra.param.key.content']
  if (typeof extraText === 'string' && extraText.trim()) {
    items.push({ kind: 'text', value: extraText })
  }
  return items
}

async function gallery(want: Want): Promise<ImportSelection> {
  let records: systemShare.SharedRecord[] = []
  let shareReadError = false
  try {
    records = (await systemShare.getSharedData(want)).getRecords()
  } catch {
    shareReadError = true
  }
  const items: ImportItem[] = []
  for (const record of records) {
    const classified = classifyRecord(record)
    if (!classified) throw new Error('不支持此分享格式')
    items.push(classified)
  }
  if (!items.length) {
    const extra = fallbackItems(want)
    if (extra.length) return importSelection(extra)
    if (shareReadError) throw new Error('无法读取分享内容，请重新分享')
  }
  return importSelection(items)
}

function prepareShare(want: Want): Promise<PreparedShare> {
  return gallery(want).then((selection: ImportSelection): PreparedShare => {
    return { selection: selection }
  }).catch((e: Object): PreparedShare => {
    return { error: e instanceof Error ? e : new Error('无法读取分享内容，请重新分享') }
  })
}

export function receiveCompose(want: Want, continuing: boolean = false, systemShareLaunch: boolean = false): boolean {
  if (continuing) {
    if (typeof want.parameters?.[KEY] !== 'string') return false
  } else if (!isShareWant(want, systemShareLaunch)) {
    return false
  }
  pending = {
    want: want,
    continuation: continuing,
    owner: api.userId,
    prepared: continuing ? undefined : prepareShare(want)
  }
  AppStorage.setOrCreate('composeIncoming', ++version)
  return true
}

export function receiveDroppedItems(items: ImportItem[]): boolean {
  if (!items.length) return false
  const prepared: Promise<PreparedShare> = new Promise<PreparedShare>((resolve) => {
    try {
      resolve({ selection: importSelection(items) })
    } catch (e) {
      resolve({ error: e instanceof Error ? e : new Error('不支持拖拽的文件格式') })
    }
  })
  pending = {
    want: {},
    continuation: false,
    owner: api.userId,
    prepared: prepared
  }
  AppStorage.setOrCreate('composeIncoming', ++version)
  return true
}

export function dismissCompose(): void {
  pending = undefined
  AppStorage.setOrCreate('composeIncoming', 0)
}

export function endEditing(owner: string, explicit: boolean): void {
  if (!explicit) {
    dismissCompose()
    launch = undefined
    ComposeLifecycle.flush?.()
    return
  }
  clearDraft(owner)
}

export function clearDraft(owner: string): void {
  dismissCompose()
  launch = undefined
  try { removeDraft(owner) } catch { toast('本地草稿未能完全清理') }
}

export function takeLaunch(): Launch | undefined {
  const entry = launch
  launch = undefined
  return entry?.owner === api.userId ? entry : undefined
}

function open(entry: Launch): void {
  launch = entry
  const data = entry.resume
  Nav.open('compose', data?.chainId || '', data?.original?.id || '')
}

export function openDraft(slot?: string): void {
  if (!api.userId) return
  if (Nav.stack.some((p: Page) => p.page === 'compose')) {
    Nav.open('compose')
    return
  }
  try {
    const targetSlot = slot !== undefined ? slot : (listDrafts(api.userId)[0]?.id ?? '')
    if (isDraftSlotLocked(api.userId, targetSlot)) {
      toast('这条时刻正在后台发布中')
      return
    }
    const data = readDraft(api.userId, targetSlot)
    if (data) open({ owner: api.userId, resume: data, draftSlot: targetSlot })
    else toast('没有待编辑的草稿')
  } catch {
    // Compose offers explicit discard for a damaged index.
    Nav.open('compose')
  }
}

export function openComposeMode(mode: string): void {
  if (!api.userId) return
  if (Nav.stack.some((p: Page) => p.page === 'compose')) {
    Nav.open('compose')
    return
  }
  const kind = ['text', 'media', 'video', 'voice'].includes(mode) ? mode : 'text'
  open({ owner: api.userId, initialType: kind, draftSlot: hasDraft(undefined, true) ? createDraftSlot() : '' })
}

export async function deliverCompose(): Promise<boolean> {
  const incoming = pending
  if (!incoming) return true
  const owner = api.userId
  const composeOpen = Nav.stack.some((p: Page) => p.page === 'compose')
  if (!owner || delivering) return false
  if (incoming.continuation && (Nav.guard || composeOpen)) return false
  if (!incoming.continuation && !composeOpen && Nav.guard) return false
  const epoch = api.epoch
  delivering = true
  try {
    if (incoming.owner && incoming.owner !== owner) throw new Error('账号已切换，请重新分享')
    const entry: Launch = { owner: owner }
    if (incoming.continuation) {
      const raw = incoming.want.parameters?.[KEY] as string
      entry.resume = decodeDraft(raw, owner, true)
      entry.remote = true
      if (incoming !== pending || epoch !== api.epoch || Nav.guard) return false
      const replace = hasDraft() ? '将替换当前账号保存在本机的草稿。' : ''
      const attachments = entry.resume?.missing ? '原设备的本地附件需要重新选择。' : ''
      const confirmed = await confirmAction('继续在这台设备编辑？', replace + attachments + '确认发布前不会发送给链成员。', '继续')
      if (incoming !== pending || epoch !== api.epoch || Nav.guard) return false
      dismissCompose()
      if (confirmed) open(entry)
      return true
    }

    const result = incoming.prepared ? await incoming.prepared : await prepareShare(incoming.want)
    if (result.error) throw result.error
    const share = result.selection
    if (!share) throw new Error('没有可导入的内容')
    entry.share = share
    if (incoming !== pending || epoch !== api.epoch) return false

    if (Nav.stack.some((p: Page) => p.page === 'compose')) {
      if (!ComposeLifecycle.receiveShare) return false
      if (Nav.stack[Nav.stack.length - 1]?.page !== 'compose') Nav.open('compose')
      const handled = await ComposeLifecycle.receiveShare(share)
      if (handled && incoming === pending) dismissCompose()
      return handled
    }

    if (Nav.guard) return false
    dismissCompose()
    // Multi-draft storage lets every incoming share open straight into its own
    // new draft slot without overwriting existing saved or uploading drafts.
    entry.draftSlot = hasDraft(undefined, true) ? createDraftSlot() : ''
    open(entry)
    return true
  } catch (e) {
    if (incoming !== pending || epoch !== api.epoch) return false
    dismissCompose()
    toast(e instanceof Error && /[\u4e00-\u9fa5]/.test(e.message) ? errorText(e) : '无法导入，请重新分享')
    return true
  } finally {
    delivering = false
  }
}

export function exportCompose(wantParam: Record<string, Object>): boolean {
  if (Nav.stack[Nav.stack.length - 1]?.page !== 'compose' || !api.userId) return false
  try {
    if (!ComposeLifecycle.flush?.()) {
      toast('请先完成录音或上传并保存草稿，再接续编辑')
      return false
    }
    const slot = ComposeLifecycle.activeSlot?.()
    const data = readDraft(api.userId, slot)
    if (!data) throw new Error('本机草稿不可用')
    const raw = exportDraft(JSON.stringify(data), api.userId)
    if (raw.length > 60000) {
      toast('草稿内容过长，已保留在本机')
      return false
    }
    if (data.files.length) toast('本地附件不会同步，接续后请重新选择')
    wantParam[KEY] = raw
    return true
  } catch (e) {
    toast(e instanceof Error && /[一-龥]/.test(e.message) ? errorText(e) : '无法接续，请检查本机草稿')
    return false
  }
}

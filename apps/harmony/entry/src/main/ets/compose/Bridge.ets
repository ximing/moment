import { Want } from '@kit.AbilityKit'
import { uniformTypeDescriptor } from '@kit.ArkData'
import { systemShare } from '@kit.ShareKit'
import { api, confirmAction, errorText, Nav, toast } from '../core/Core'
import { Page } from '../core/Model'
import { decodeDraft, exportDraft, ImportItem, importSelection, ImportSelection, Snapshot } from './Draft'
import { hasDraft, readDraft, removeDraft } from './Local'

export { hasDraft }

const KEY = 'moment.editor.v1'
interface Incoming { want: Want; continuation: boolean; owner: string }
export interface Launch { owner: string; resume?: Snapshot; share?: ImportSelection; remote?: boolean }

let pending: Incoming | undefined = undefined
let launch: Launch | undefined = undefined
let delivering = false
let version = 0

export class ComposeLifecycle {
  static flush?: () => boolean
}

export function receiveCompose(want: Want, continuing: boolean = false): boolean {
  if (continuing) {
    if (typeof want.parameters?.[KEY] !== 'string') return false
  } else if (want.action !== 'ohos.want.action.sendData') {
    return false
  }
  pending = { want: want, continuation: continuing, owner: api.userId }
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

export function openDraft(): void {
  if (!api.userId) return
  if (Nav.stack.some((p: Page) => p.page === 'compose')) {
    Nav.open('compose')
    return
  }
  try {
    const data = readDraft(api.userId)
    if (data) open({ owner: api.userId, resume: data })
    else toast('没有待编辑的草稿')
  } catch {
    // Compose offers explicit discard for a damaged index.
    Nav.open('compose')
  }
}

async function gallery(want: Want): Promise<ImportSelection> {
  let records: systemShare.SharedRecord[] = []
  try {
    records = (await systemShare.getSharedData(want)).getRecords()
  } catch {
    throw new Error('无法读取分享内容，请重新分享')
  }
  const items: ImportItem[] = []
  for (const record of records) {
    try {
      const utd = uniformTypeDescriptor.getTypeDescriptor(record.utd)
      if (record.utd === uniformTypeDescriptor.UniformDataType.PLAIN_TEXT ||
        utd.belongsTo(uniformTypeDescriptor.UniformDataType.PLAIN_TEXT)) {
        items.push({ kind: 'text', value: record.content || '' })
      } else if (record.utd === uniformTypeDescriptor.UniformDataType.IMAGE ||
        utd.belongsTo(uniformTypeDescriptor.UniformDataType.IMAGE)) {
        items.push({ kind: 'image', value: record.uri || '' })
      } else if (record.utd === uniformTypeDescriptor.UniformDataType.VIDEO ||
        utd.belongsTo(uniformTypeDescriptor.UniformDataType.VIDEO)) {
        items.push({ kind: 'video', value: record.uri || '' })
      }
    } catch {
      throw new Error('不支持此分享格式')
    }
  }
  return importSelection(items)
}

export async function deliverCompose(): Promise<boolean> {
  const incoming = pending
  if (!incoming) return true
  const owner = api.userId
  if (!owner || delivering || Nav.guard || Nav.stack.some((p: Page) => p.page === 'compose')) return false
  const epoch = api.epoch
  delivering = true
  try {
    if (incoming.owner && incoming.owner !== owner) throw new Error('账号已切换，请重新分享')
    const entry: Launch = { owner: owner }
    if (incoming.continuation) {
      const raw = incoming.want.parameters?.[KEY] as string
      entry.resume = decodeDraft(raw, owner, true)
      entry.remote = true
    } else {
      entry.share = await gallery(incoming.want)
    }
    if (incoming !== pending || epoch !== api.epoch || Nav.guard) return false
    const title = entry.remote ? '继续在这台设备编辑？' : '将分享的内容导入时刻？'
    const replace = hasDraft() ? '将替换当前账号保存在本机的草稿。' : ''
    const attachments = entry.resume?.missing ? '原设备的本地附件需要重新选择。' : ''
    const confirmed = await confirmAction(title, replace + attachments + '确认发布前不会发送给链成员。', '继续')
    if (incoming !== pending || epoch !== api.epoch || Nav.guard) return false
    dismissCompose()
    if (confirmed) open(entry)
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
    const data = readDraft(api.userId)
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

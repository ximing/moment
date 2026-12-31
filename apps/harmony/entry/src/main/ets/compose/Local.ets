import { util } from '@kit.ArkTS'
import { fileIo, fileUri } from '@kit.CoreFileKit'
import { api, context } from '../core/Core'
import { Asset, removeAsset } from './Capture'
import { Chain, decodeDraft, DraftFile, draftId, Snapshot } from './Draft'

export interface DraftSummary {
  id: string
  type: string
  content: string
  chainId: string
  chainName: string
  mediaCount: number
  editing: boolean
  updatedAt: number
}

// Track draft count in memory per owner so frequent draftRevision bumps
// (e.g. interactive typing) never force Index/Side/Account to rescan disk synchronously.
const countCache = new Map<string, number>()
let lockedSlotCheck: ((owner: string, slot: string) => boolean) | undefined = undefined

// Sequence tickets guarantee sync writeDraft / removeDraft always supersede
// any in-flight writeDraftAsync for the same slot or owner.
let asyncChain: Promise<void> = Promise.resolve()
const slotSeq = new Map<string, number>()
const ownerEpoch = new Map<string, number>()

function bumpSlot(owner: string, slot: string): number {
  const key = owner + ':' + slot
  const next = (slotSeq.get(key) ?? 0) + 1
  slotSeq.set(key, next)
  return next
}

function currentOwnerEpoch(owner: string): number {
  return ownerEpoch.get(owner) ?? 0
}

function bumpOwnerEpoch(owner: string): void {
  ownerEpoch.set(owner, currentOwnerEpoch(owner) + 1)
}

export function setLockedSlotCheck(fn?: (owner: string, slot: string) => boolean): void {
  lockedSlotCheck = fn
  countCache.clear()
}

export function isDraftSlotLocked(owner: string, slot: string): boolean {
  return !!lockedSlotCheck && lockedSlotCheck(owner, slot)
}

export function invalidateDraftCountCache(): void {
  countCache.clear()
}

export function notifyDraftLockChanged(): void {
  countCache.clear()
  changed()
}

// Files live under the account's private ability sandbox. The index contains
// basenames only. Picker grants and signed network URLs never go into it.
function root(owner: string): string {
  if (!draftId(owner)) throw new Error('请先登录')
  return context().filesDir + '/compose-v1/' + owner
}

function slotPath(owner: string, slot: string = ''): string {
  if (!slot) return root(owner)
  if (!draftId(slot)) throw new Error('草稿标识无效')
  return root(owner) + '/drafts/' + slot
}

function prepare(owner: string, slot: string = ''): string {
  try {
    if (api.userId !== owner) throw new Error('账号已切换')
    const path = slotPath(owner, slot)
    if (!fileIo.accessSync(path)) fileIo.mkdirSync(path, true)
    return path
  } catch {
    throw new Error('无法创建草稿目录')
  }
}

function changed(): void {
  AppStorage.setOrCreate('draftRevision', (AppStorage.get<number>('draftRevision') ?? 0) + 1)
}

export function createDraftSlot(): string {
  return 'd-' + util.generateRandomUUID()
}

function remove(path: string): void {
  try { fileIo.unlinkSync(path) } catch {}
}

function removeDirRecursive(dir: string): void {
  try {
    if (!fileIo.accessSync(dir)) return
    for (const name of fileIo.listFileSync(dir)) {
      const full = dir + '/' + name
      try {
        if (fileIo.statSync(full).isDirectory()) removeDirRecursive(full)
        else remove(full)
      } catch {
        remove(full)
      }
    }
    fileIo.rmdirSync(dir)
  } catch {}
}

function readSlotSummary(owner: string, slot: string): DraftSummary | undefined {
  try {
    const path = slotPath(owner, slot) + '/draft.json'
    if (!fileIo.accessSync(path)) return undefined
    const stat = fileIo.statSync(path)
    const data = decodeDraft(fileIo.readTextSync(path), owner)
    const chainName = data.choices.find((c: Chain) => c.id === data.chainId)?.name || ''
    return {
      id: slot,
      type: data.type,
      content: data.content.trim(),
      chainId: data.chainId,
      chainName: chainName,
      mediaCount: data.files.length + data.retained.length,
      editing: !!data.original,
      updatedAt: stat.mtime ? stat.mtime * 1000 : Date.now()
    }
  } catch {
    return undefined
  }
}

export function listDrafts(owner: string = api.userId, includeLocked: boolean = false): DraftSummary[] {
  if (!owner || api.userId !== owner || !draftId(owner)) return []
  const items: DraftSummary[] = []
  try {
    if (includeLocked || !isDraftSlotLocked(owner, '')) {
      const legacy = readSlotSummary(owner, '')
      if (legacy) items.push(legacy)
    }
    const draftsRoot = root(owner) + '/drafts'
    if (fileIo.accessSync(draftsRoot)) {
      for (const name of fileIo.listFileSync(draftsRoot)) {
        if (!draftId(name)) continue
        if (!includeLocked && isDraftSlotLocked(owner, name)) continue
        const summary = readSlotSummary(owner, name)
        if (summary) items.push(summary)
      }
    }
  } catch {}
  return items.sort((a: DraftSummary, b: DraftSummary) => b.updatedAt - a.updatedAt)
}

export function draftCount(owner: string = api.userId, includeLocked: boolean = false): number {
  if (!owner || api.userId !== owner || !draftId(owner)) return 0
  if (!includeLocked) {
    const cached = countCache.get(owner)
    if (cached !== undefined) return cached
  }
  let count = 0
  try {
    if ((includeLocked || !isDraftSlotLocked(owner, '')) && fileIo.accessSync(root(owner) + '/draft.json')) count++
    const draftsRoot = root(owner) + '/drafts'
    if (fileIo.accessSync(draftsRoot)) {
      for (const name of fileIo.listFileSync(draftsRoot)) {
        if (!draftId(name)) continue
        if (!includeLocked && isDraftSlotLocked(owner, name)) continue
        if (fileIo.accessSync(draftsRoot + '/' + name + '/draft.json')) count++
      }
    }
  } catch {}
  if (!includeLocked) countCache.set(owner, count)
  return count
}

export function hasDraft(slot?: string, includeLocked: boolean = false): boolean {
  try {
    if (!api.userId) return false
    if (slot !== undefined) {
      if (!includeLocked && isDraftSlotLocked(api.userId, slot)) return false
      return fileIo.accessSync(slotPath(api.userId, slot) + '/draft.json')
    }
    return draftCount(api.userId, includeLocked) > 0
  } catch {
    return false
  }
}

export function readDraft(owner: string, slot?: string): Snapshot | undefined {
  try {
    if (api.userId !== owner) return undefined
    if (slot !== undefined) {
      const target = slotPath(owner, slot) + '/draft.json'
      if (!fileIo.accessSync(target)) return undefined
      return decodeDraft(fileIo.readTextSync(target), owner)
    }
    if (!isDraftSlotLocked(owner, '') && fileIo.accessSync(root(owner) + '/draft.json')) {
      return decodeDraft(fileIo.readTextSync(root(owner) + '/draft.json'), owner)
    }
    const latest = listDrafts(owner)[0]
    if (!latest) return undefined
    return decodeDraft(fileIo.readTextSync(slotPath(owner, latest.id) + '/draft.json'), owner)
  } catch {
    throw new Error('无法读取本机草稿')
  }
}

export function removeDraft(owner: string, slot?: string): void {
  try {
    if (!draftId(owner)) return
    if (slot === undefined) bumpOwnerEpoch(owner)
    else bumpSlot(owner, slot)
    try {
      if (slot === undefined) {
        removeDirRecursive(root(owner))
        return
      }
      const dir = slotPath(owner, slot)
      if (!fileIo.accessSync(dir)) return
      if (slot === '') {
        remove(dir + '/draft.json')
        remove(dir + '/pending')
        remove(dir + '/pending.sync')
        for (const name of fileIo.listFileSync(dir)) {
          if (name === 'drafts') continue
          remove(dir + '/' + name)
        }
        try {
          if (fileIo.listFileSync(dir).length === 0) fileIo.rmdirSync(dir)
        } catch {}
      } else {
        removeDirRecursive(dir)
      }
    } finally {
      countCache.delete(owner)
      changed()
    }
  } catch {
    throw new Error('无法删除本机草稿')
  }
}

function keepFilesFor(data: Snapshot): string[] {
  const keep: string[] = ['draft.json', 'drafts']
  for (const item of data.files) {
    keep.push(item.name)
    if (item.poster) keep.push(item.poster.name)
  }
  return keep
}

export function writeDraft(data: Snapshot, prune: boolean, slot: string = ''): void {
  // Supersede any queued or in-flight writeDraftAsync for this slot before writing.
  bumpSlot(data.owner, slot)
  try {
    const dir = prepare(data.owner, slot)
    const raw = JSON.stringify(data)
    decodeDraft(raw, data.owner)
    const bytes = new util.TextEncoder().encodeInto(raw)
    const tmp = dir + '/pending.sync'
    const file = fileIo.openSync(tmp, fileIo.OpenMode.CREATE | fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.TRUNC)
    try {
      if (fileIo.writeSync(file.fd, bytes.buffer) !== bytes.byteLength) throw new Error('写入草稿失败')
      fileIo.fsyncSync(file.fd)
    } finally {
      fileIo.closeSync(file)
    }
    fileIo.renameSync(tmp, dir + '/draft.json')
    if (fileIo.readTextSync(dir + '/draft.json') !== raw) throw new Error('无法核对草稿内容')
    // Prune only after publishing the new index and when no imports are in flight.
    if (prune) {
      const keep = keepFilesFor(data)
      for (const name of fileIo.listFileSync(dir)) {
        if (!keep.includes(name)) remove(dir + '/' + name)
      }
    }
    countCache.delete(data.owner)
    changed()
  } catch {
    throw new Error('未能保存草稿，请检查存储空间')
  }
}

// Non-blocking async draft writer used during interactive typing so UI frames
// never stall on synchronous fsyncSync. Writes use unique per-ticket temp files
// and abort cleanly if superseded by a newer async write, sync writeDraft, or delete.
export function writeDraftAsync(data: Snapshot, prune: boolean, slot: string = ''): Promise<void> {
  const key = data.owner + ':' + slot
  const ticket = bumpSlot(data.owner, slot)
  const epochSnap = currentOwnerEpoch(data.owner)
  const raw = JSON.stringify(data)
  decodeDraft(raw, data.owner)
  const run = asyncChain.catch(() => {}).then(async (): Promise<void> => {
    const stillCurrent = (): boolean =>
      slotSeq.get(key) === ticket && currentOwnerEpoch(data.owner) === epochSnap && api.userId === data.owner
    if (!stillCurrent()) return
    let file: fileIo.File | undefined = undefined
    let tmp = ''
    let renamed = false
    try {
      const dir = prepare(data.owner, slot)
      const target = dir + '/draft.json'
      const existedBefore = fileIo.accessSync(target)
      tmp = dir + '/pending.async.' + ticket
      const bytes = new util.TextEncoder().encodeInto(raw)
      file = await fileIo.open(tmp, fileIo.OpenMode.CREATE | fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.TRUNC)
      const written = await fileIo.write(file.fd, bytes.buffer)
      if (written !== bytes.byteLength) throw new Error('写入草稿失败')
      await fileIo.fsync(file.fd)
      await fileIo.close(file)
      file = undefined
      if (!stillCurrent()) return
      await fileIo.rename(tmp, target)
      renamed = true
      if (prune && stillCurrent()) {
        const keep = keepFilesFor(data)
        const files = await fileIo.listFile(dir)
        for (const name of files) {
          if (!keep.includes(name) && !name.startsWith('pending.')) {
            await fileIo.unlink(dir + '/' + name).catch(() => {})
          }
        }
      }
      if (!existedBefore) {
        countCache.delete(data.owner)
        changed()
      }
    } catch {
      throw new Error('未能保存草稿，请检查存储空间')
    } finally {
      if (file) await fileIo.close(file).catch(() => {})
      if (tmp && !renamed) await fileIo.unlink(tmp).catch(() => {})
    }
  })
  asyncChain = run.catch(() => {})
  return run
}

export function descriptor(owner: string, item: Asset, slot: string = ''): DraftFile {
  const prefix = slotPath(owner, slot) + '/'
  if (!item.path.startsWith(prefix)) throw new Error('附件未能保存')
  return { name: item.path.slice(prefix.length), kind: item.kind, size: item.size, mime: item.mime,
    seconds: item.seconds, poster: item.poster ? descriptor(owner, item.poster, slot) : undefined }
}

export function reopen(owner: string, item: DraftFile, slot: string = ''): Asset | undefined {
  if (api.userId !== owner) return undefined
  const path = slotPath(owner, slot) + '/' + item.name
  try {
    if (fileIo.statSync(path).size !== item.size) return undefined
    return { kind: item.kind, size: item.size, mime: item.mime, path: path, uri: fileUri.getUriFromPath(path),
      seconds: item.seconds, stored: true, poster: item.poster ? reopen(owner, item.poster, slot) : undefined }
  } catch {
    return undefined
  }
}

// A failed multi-image import has not replaced the user's current draft.
// Discard only the new files staged by this import, never the existing index.
export function discardStaged(owner: string, item?: Asset, slot: string = ''): void {
  if (owner !== api.userId || !item?.stored) return
  const prefix = slotPath(owner, slot) + '/'
  if (!item.path.startsWith(prefix) || !/^moment-[a-f0-9-]{36}\.(jpg|m4a|mp4|mov|webm)$/i.test(item.path.slice(prefix.length))) return
  remove(item.path)
  if (item.poster) discardStaged(owner, item.poster, slot)
}

// Encoded JPEGs and recordings are already ours. Move them, and make exactly
// one native copy of a borrowed video while the picker has granted read access.
export async function persistAsset(owner: string, epoch: number, item: Asset, slot: string = ''): Promise<Asset> {
  let path = ''
  let source: fileIo.File | undefined
  try {
    if (epoch !== api.epoch) throw new Error('账号已切换')
    const dir = prepare(owner, slot)
    if (item.kind === 'video') {
      const ext = item.mime === 'video/webm' ? 'webm' : item.mime === 'video/quicktime' ? 'mov' : 'mp4'
      path = dir + '/moment-' + util.generateRandomUUID() + '.' + ext
      source = await fileIo.open(item.path, fileIo.OpenMode.READ_ONLY)
      if (epoch !== api.epoch) throw new Error('账号已切换')
      await fileIo.copyFile(source.fd, path)
      if (fileIo.statSync(path).size !== item.size) throw new Error('复制视频失败')
    } else {
      path = dir + item.path.substring(item.path.lastIndexOf('/'))
      fileIo.renameSync(item.path, path)
    }
    if (epoch !== api.epoch) throw new Error('账号已切换')
    if (item.poster) item.poster = await persistAsset(owner, epoch, item.poster, slot)
    item.path = path
    item.uri = fileUri.getUriFromPath(path)
    item.stored = true
    return item
  } catch {
    if (path) remove(path)
    removeAsset(item)
    throw new Error('保存附件失败，请检查剩余空间和文件访问权限')
  } finally {
    if (source) await fileIo.close(source).catch(() => {})
  }
}

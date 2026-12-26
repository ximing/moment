import { util } from '@kit.ArkTS'
import { fileIo, fileUri } from '@kit.CoreFileKit'
import { api, context } from '../core/Core'
import { Asset, removeAsset } from './Capture'
import { decodeDraft, DraftFile, draftId, Snapshot } from './Draft'

// Files live under the account's private ability sandbox. The index contains
// basenames only. Picker grants and signed network URLs never go into it.
function root(owner: string): string {
  if (!draftId(owner)) throw new Error('请先登录')
  return context().filesDir + '/compose-v1/' + owner
}

function prepare(owner: string): string {
  try {
    if (api.userId !== owner) throw new Error('账号已切换')
    const path = root(owner)
    if (!fileIo.accessSync(path)) fileIo.mkdirSync(path, true)
    return path
  } catch {
    throw new Error('无法创建草稿目录')
  }
}

function changed(): void {
  AppStorage.setOrCreate('draftRevision', (AppStorage.get<number>('draftRevision') ?? 0) + 1)
}

export function hasDraft(): boolean {
  try {
    return !!api.userId && fileIo.accessSync(root(api.userId) + '/draft.json')
  } catch {
    return false
  }
}

export function readDraft(owner: string): Snapshot | undefined {
  try {
    if (api.userId !== owner || !hasDraft()) return undefined
    return decodeDraft(fileIo.readTextSync(root(owner) + '/draft.json'), owner)
  } catch {
    throw new Error('无法读取本机草稿')
  }
}

function remove(path: string): void {
  try { fileIo.unlinkSync(path) } catch {}
}

export function removeDraft(owner: string): void {
  try {
    if (!draftId(owner)) return
    try {
      const dir = root(owner)
      if (!fileIo.accessSync(dir)) return
      remove(dir + '/draft.json')
      for (const name of fileIo.listFileSync(dir)) remove(dir + '/' + name)
      fileIo.rmdirSync(dir)
    } finally {
      changed()
    }
  } catch {
    throw new Error('无法删除本机草稿')
  }
}

export function writeDraft(data: Snapshot, prune: boolean): void {
  try {
    const dir = prepare(data.owner)
    const raw = JSON.stringify(data)
    decodeDraft(raw, data.owner)
    const bytes = new util.TextEncoder().encodeInto(raw)
    const file = fileIo.openSync(dir + '/pending', fileIo.OpenMode.CREATE | fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.TRUNC)
    try {
      if (fileIo.writeSync(file.fd, bytes.buffer) !== bytes.byteLength) throw new Error('写入草稿失败')
      fileIo.fsyncSync(file.fd)
    } finally {
      fileIo.closeSync(file)
    }
    fileIo.renameSync(dir + '/pending', dir + '/draft.json')
    if (fileIo.readTextSync(dir + '/draft.json') !== raw) throw new Error('无法核对草稿内容')
    // Prune only after publishing the new index and when no imports are in flight.
    if (prune) {
      const keep: string[] = ['draft.json']
      for (const item of data.files) {
        keep.push(item.name)
        if (item.poster) keep.push(item.poster.name)
      }
      for (const name of fileIo.listFileSync(dir)) {
        if (!keep.includes(name)) remove(dir + '/' + name)
      }
    }
    changed()
  } catch {
    throw new Error('未能保存草稿，请检查存储空间')
  }
}

export function descriptor(owner: string, item: Asset): DraftFile {
  const prefix = root(owner) + '/'
  if (!item.path.startsWith(prefix)) throw new Error('附件未能保存')
  return { name: item.path.slice(prefix.length), kind: item.kind, size: item.size, mime: item.mime,
    seconds: item.seconds, poster: item.poster ? descriptor(owner, item.poster) : undefined }
}

export function reopen(owner: string, item: DraftFile): Asset | undefined {
  if (api.userId !== owner) return undefined
  const path = root(owner) + '/' + item.name
  try {
    if (fileIo.statSync(path).size !== item.size) return undefined
    return { kind: item.kind, size: item.size, mime: item.mime, path: path, uri: fileUri.getUriFromPath(path),
      seconds: item.seconds, stored: true, poster: item.poster ? reopen(owner, item.poster) : undefined }
  } catch {
    return undefined
  }
}

// A failed multi-image import has not replaced the user's current draft.
// Discard only the new files staged by this import, never the existing index.
export function discardStaged(owner: string, item?: Asset): void {
  if (owner !== api.userId || !item?.stored) return
  const prefix = root(owner) + '/'
  if (!item.path.startsWith(prefix) || !/^moment-[a-f0-9-]{36}\.(jpg|m4a|mp4|mov|webm)$/i.test(item.path.slice(prefix.length))) return
  remove(item.path)
  if (item.poster) discardStaged(owner, item.poster)
}

// Encoded JPEGs and recordings are already ours. Move them, and make exactly
// one native copy of a borrowed video while the picker has granted read access.
export async function persistAsset(owner: string, epoch: number, item: Asset): Promise<Asset> {
  let path = ''
  let source: fileIo.File | undefined
  try {
    if (epoch !== api.epoch) throw new Error('账号已切换')
    const dir = prepare(owner)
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
    if (item.poster) item.poster = await persistAsset(owner, epoch, item.poster)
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

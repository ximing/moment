import { fileIo } from '@kit.CoreFileKit'
import { formBindingData } from '@kit.FormKit'
import { readCard, TodayData } from './Today'

// FormExtensionAbility can run in another process. Cache only the bounded view model
// and a single resized thumbnail image inside filesDir.
const DATA_NAME = '/moment-card-v1.json'
const COVER_NAME = '/moment-card-cover.img'

export interface CardBinding {
  binding: formBindingData.FormBindingData
  file?: fileIo.File
}

export function coverPath(path: string): string {
  return path + COVER_NAME
}

export function hasCover(path: string): boolean {
  try {
    return fileIo.accessSync(coverPath(path)) && fileIo.statSync(coverPath(path)).size > 0
  } catch {
    return false
  }
}

export function clearCover(path: string): void {
  const file = coverPath(path)
  try { if (fileIo.accessSync(file)) fileIo.unlinkSync(file) } catch {}
  try { if (fileIo.accessSync(file + '.new')) fileIo.unlinkSync(file + '.new') } catch {}
}

export function closeCardBinding(built: CardBinding): void {
  if (!built.file) return
  try { fileIo.closeSync(built.file) } catch {}
  built.file = undefined
}

export function buildCardBinding(path: string, override?: TodayData, wide: boolean = false): CardBinding {
  let data: TodayData
  if (override) {
    data = override
  } else {
    let raw = ''
    try { raw = fileIo.readTextSync(path + DATA_NAME) } catch {}
    data = readCard(raw)
  }
  let file: fileIo.File | undefined = undefined
  let imageKey = ''
  if (data.imageKey) {
    try {
      const target = coverPath(path)
      if (fileIo.accessSync(target) && fileIo.statSync(target).size > 0) {
        file = fileIo.openSync(target, fileIo.OpenMode.READ_ONLY)
        imageKey = data.imageKey
      }
    } catch {
      file = undefined
      imageKey = ''
    }
  }
  const payload: Record<string, Object> = {
    'day': data.day,
    'memories': data.memories,
    'latest': data.latest,
    'meta': data.meta,
    'target': data.target,
    'imageKey': imageKey,
    'mediaKind': data.mediaKind,
    'mediaCount': data.mediaCount,
    'wide': wide
  }
  if (file && imageKey) {
    const images: Record<string, number> = {}
    images[imageKey] = file.fd
    payload['formImages'] = images
  }
  return {
    binding: formBindingData.createFormBindingData(payload),
    file: file
  }
}

export function cacheCard(path: string, data?: TodayData): void {
  const target = path + DATA_NAME
  const next = target + '.new'
  try {
    if (!data) {
      clearCover(path)
      if (fileIo.accessSync(target)) fileIo.unlinkSync(target)
      if (fileIo.accessSync(next)) fileIo.unlinkSync(next)
      return
    }
    if (!data.imageKey) clearCover(path)
    const file = fileIo.openSync(next, fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC | fileIo.OpenMode.WRITE_ONLY)
    try { fileIo.writeSync(file.fd, JSON.stringify(data)) } finally { fileIo.closeSync(file) }
    fileIo.renameSync(next, target)
  } catch {
    // Do not silently reuse a prior account's private snapshot after a write error.
    clearCover(path)
    try { fileIo.unlinkSync(target) } catch {}
    try { fileIo.unlinkSync(next) } catch {}
  }
}

export async function cacheCardAsync(path: string, data?: TodayData): Promise<void> {
  const target = path + DATA_NAME
  const next = target + '.new'
  let file: fileIo.File | undefined = undefined
  try {
    if (!data) {
      clearCover(path)
      await fileIo.unlink(target).catch(() => {})
      await fileIo.unlink(next).catch(() => {})
      return
    }
    if (!data.imageKey) clearCover(path)
    file = await fileIo.open(next, fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC | fileIo.OpenMode.WRITE_ONLY)
    await fileIo.write(file.fd, JSON.stringify(data))
    await fileIo.close(file)
    file = undefined
    await fileIo.rename(next, target)
  } catch {
    clearCover(path)
    await fileIo.unlink(target).catch(() => {})
    await fileIo.unlink(next).catch(() => {})
  } finally {
    if (file) await fileIo.close(file).catch(() => {})
  }
}

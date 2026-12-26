import { fileIo } from '@kit.CoreFileKit'
import { formBindingData } from '@kit.FormKit'
import { readCard, TodayData } from './Today'

// FormExtensionAbility can run in another process. Cache only the bounded view model.
const name = '/moment-card-v1.json'
export function renderCard(path: string): formBindingData.FormBindingData {
  let raw = ''
  try { raw = fileIo.readTextSync(path + name) } catch {}
  return formBindingData.createFormBindingData(readCard(raw))
}

export function cacheCard(path: string, data?: TodayData): void {
  const target = path + name
  const next = target + '.new'
  try {
    if (!data) {
      if (fileIo.accessSync(target)) fileIo.unlinkSync(target)
      if (fileIo.accessSync(next)) fileIo.unlinkSync(next)
      return
    }
    const file = fileIo.openSync(next,fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC | fileIo.OpenMode.WRITE_ONLY)
    try { fileIo.writeSync(file.fd,JSON.stringify(data)) } finally { fileIo.closeSync(file) }
    fileIo.renameSync(next, target)
  } catch {
    // Do not silently reuse a prior account's private snapshot after a write error.
    try { fileIo.unlinkSync(target) } catch {}
    try { fileIo.unlinkSync(next) } catch {}
  }
}

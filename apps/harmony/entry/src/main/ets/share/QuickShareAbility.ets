import { ShareExtensionAbility, UIExtensionContentSession, Want } from '@kit.AbilityKit'
import { uniformTypeDescriptor } from '@kit.ArkData'
import { systemShare } from '@kit.ShareKit'
import { bindContext } from '../core/Core'
import { ImportItem, importSelection, ImportSelection, shareKindFromPath } from '../compose/Draft'

export const QUICK_SHARE_SESSION_KEY = 'quickShare.session'
export const QUICK_SHARE_SELECTION_KEY = 'quickShare.selection'
export const QUICK_SHARE_ERROR_KEY = 'quickShare.error'

function classify(record: systemShare.SharedRecord): ImportItem | undefined {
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
  if (utdId === plainText || utdId === textType || utdId === hyperlink ||
    (!!desc && (desc.belongsTo(plainText) || desc.belongsTo(textType)))) {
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
  if ((record.content || '').trim()) return { kind: 'text', value: record.content || '' }
  return undefined
}

export default class QuickShareAbility extends ShareExtensionAbility {
  onSessionCreate(want: Want, session: UIExtensionContentSession): void {
    bindContext(this.context)
    // Pass per-session data via LocalStorage per UIExtensionContentSession.loadContent docs
    // so concurrent or repeated sessions never overwrite module-level state.
    const loadWith = (selection?: ImportSelection, error?: string): void => {
      const storage = new LocalStorage()
      storage.setOrCreate(QUICK_SHARE_SESSION_KEY, session)
      if (selection) storage.setOrCreate(QUICK_SHARE_SELECTION_KEY, selection)
      if (error) storage.setOrCreate(QUICK_SHARE_ERROR_KEY, error)
      try {
        session.loadContent('pages/QuickShare', storage)
      } catch {
        try { session.terminateSelf() } catch {}
      }
    }
    systemShare.getSharedData(want)
      .then((data: systemShare.SharedData) => {
        const items: ImportItem[] = []
        for (const rec of data.getRecords()) {
          const parsed = classify(rec)
          if (parsed) items.push(parsed)
        }
        try {
          loadWith(importSelection(items))
        } catch (e) {
          loadWith(undefined, e instanceof Error ? e.message : '无法读取分享内容')
        }
      })
      .catch(() => {
        loadWith(undefined, '无法读取分享内容，请重新分享')
      })
  }
}

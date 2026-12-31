import { ShareExtensionAbility, UIExtensionContentSession, Want } from '@kit.AbilityKit'
import { uniformTypeDescriptor } from '@kit.ArkData'
import { systemShare } from '@kit.ShareKit'
import { bindContext } from '../core/Core'
import { ImportItem, importSelection, ImportSelection, shareKindFromPath } from '../compose/Draft'

export interface QuickShareContext {
  session: UIExtensionContentSession
  selection?: ImportSelection
  error?: string
}

let activeShare: QuickShareContext | undefined = undefined

export function takeQuickShare(): QuickShareContext | undefined {
  return activeShare
}

export function clearQuickShare(): void {
  activeShare = undefined
}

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
    activeShare = { session: session }
    systemShare.getSharedData(want)
      .then((data: systemShare.SharedData) => {
        const items: ImportItem[] = []
        for (const rec of data.getRecords()) {
          const parsed = classify(rec)
          if (parsed) items.push(parsed)
        }
        try {
          activeShare = { session: session, selection: importSelection(items) }
        } catch (e) {
          activeShare = { session: session, error: e instanceof Error ? e.message : '无法读取分享内容' }
        }
        session.loadContent('pages/QuickShare')
      })
      .catch(() => {
        activeShare = { session: session, error: '无法读取分享内容，请重新分享' }
        session.loadContent('pages/QuickShare')
      })
  }

  onSessionDestroy(_session: UIExtensionContentSession): void {
    clearQuickShare()
  }
}

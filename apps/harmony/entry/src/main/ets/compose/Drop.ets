import { unifiedDataChannel, uniformTypeDescriptor } from '@kit.ArkData'
import { ImportItem, shareKindFromPath } from './Draft'

export function extractDropItems(event: DragEvent): ImportItem[] {
  const items: ImportItem[] = []
  try {
    const data = event.getData()
    if (!data) return items
    const records = data.getRecords()
    for (const record of records) {
      const type = record.getType()
      if (type === uniformTypeDescriptor.UniformDataType.IMAGE) {
        const uri = (record as unifiedDataChannel.Image).imageUri
        if (uri) items.push({ kind: 'image', value: uri })
      } else if (type === uniformTypeDescriptor.UniformDataType.VIDEO) {
        const uri = (record as unifiedDataChannel.Video).videoUri
        if (uri) items.push({ kind: 'video', value: uri })
      } else if (type === uniformTypeDescriptor.UniformDataType.PLAIN_TEXT) {
        const text = (record as unifiedDataChannel.PlainText).textContent
        if (text && text.trim()) items.push({ kind: 'text', value: text })
      } else {
        const fileRec = record as unifiedDataChannel.File
        const uri = fileRec.uri || ''
        if (uri) {
          const kind = shareKindFromPath(uri)
          if (kind === 'image' || kind === 'video') items.push({ kind: kind, value: uri })
        }
      }
    }
  } catch {
    return []
  }
  return items
}

export const DROP_TYPES: Array<uniformTypeDescriptor.UniformDataType> = [
  uniformTypeDescriptor.UniformDataType.IMAGE,
  uniformTypeDescriptor.UniformDataType.VIDEO,
  uniformTypeDescriptor.UniformDataType.FILE,
  uniformTypeDescriptor.UniformDataType.PLAIN_TEXT
]

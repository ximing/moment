import { parseAgentMarkdown, AgentMdInline } from './Markdown'

export interface Piece {
  text: string
  bold: boolean
  code: boolean
  kind?: string
  target?: string
  period?: string
}

function inline(out: Piece[], parts: AgentMdInline[], bold: boolean): void {
  for (const part of parts) {
    if (part.type === 'bold') inline(out,part.children,true)
    else if (part.type === 'link') {
      out.push({ text: part.text, bold, code: false, kind: part.kind,
        target: part.kind === 'http' ? part.href : part.id, period: part.kind === 'recap' ? part.period : '' })
    } else out.push({text: part.text,bold,code: part.type === 'code'})
  }
}

export function pieces(text: string): Piece[] {
  const out: Piece[] = []
  for (const block of parseAgentMarkdown(text)) {
    if (out.length) out.push({text: '\n\n',bold: false,code: false})
    if (block.type === 'list') {
      block.items.forEach((item,i) => {
        out.push({text: (i ? '\n' : '') + (block.ordered ? (i+1) + '. ' : '• '),bold: false,code: false})
        inline(out,item,false)
      })
    } else inline(out,block.inlines,block.type === 'heading')
  }
  return out
}

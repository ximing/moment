import { api, C, confirmAction, Header, Nav, toast } from '../core/Core'
import { relativeTime } from '../core/Time'
import { openDraft } from './Bridge'
import { DraftSummary, isDraftSlotLocked, listDrafts, removeDraft } from './Local'

function kindLabel(item: DraftSummary): string {
  if (item.editing) return '编辑中'
  if (item.type === 'video') return '视频'
  if (item.type === 'voice') return '语音'
  if (item.type === 'media') return '照片 / 媒体'
  return '文字'
}

function previewText(item: DraftSummary): string {
  if (item.content) return item.content
  if (item.mediaCount > 0) return '已选 ' + item.mediaCount + ' 个媒体附件'
  return '空白草稿'
}

@Component
export struct DraftsPage {
  @StorageProp('draftRevision') @Watch('reload') draftRevision: number = 0
  @State items: DraftSummary[] = []

  aboutToAppear(): void {
    this.reload()
  }

  private reload(): void {
    this.items = listDrafts(api.userId)
  }

  private async remove(item: DraftSummary): Promise<void> {
    if (isDraftSlotLocked(api.userId, item.id)) {
      toast('这条时刻正在后台发布中，暂不可删除')
      this.reload()
      return
    }
    if (!await confirmAction('删除这份草稿？', '未发布的文字和本机附件将一并清除，无法恢复。', '删除')) return
    if (isDraftSlotLocked(api.userId, item.id)) {
      toast('这条时刻正在后台发布中，暂不可删除')
      this.reload()
      return
    }
    try {
      removeDraft(api.userId, item.id)
      this.reload()
      toast('草稿已删除')
    } catch {
      toast('删除草稿失败，请重试')
    }
  }

  build() {
    Column() {
      Header({
        title: '草稿箱',
        action: '新建',
        primary: true,
        onAction: () => Nav.open('compose', '', '__new__')
      })
      if (!this.items.length) {
        Column({ space: 14 }) {
          SymbolGlyph($r('sys.symbol.notepad')).fontSize(30).fontColor([C.subtle])
          Text('本机还没有未发布的草稿').fontSize(15).fontColor(C.muted)
          Button('记下此刻', { type: ButtonType.Normal })
            .height(44).padding({ left: 24, right: 24 }).borderRadius(12)
            .fontSize(15).fontWeight(FontWeight.Medium).fontColor(C.actionFg).backgroundColor(C.action)
            .onClick(() => Nav.open('compose', '', '__new__'))
        }.layoutWeight(1).width('100%').justifyContent(FlexAlign.Center)
      } else {
        List({ space: 10 }) {
          ForEach(this.items, (item: DraftSummary) => {
            ListItem() {
              Column({ space: 8 }) {
                Row({ space: 8 }) {
                  Text(kindLabel(item))
                    .fontSize(12).fontWeight(FontWeight.Medium).fontColor(C.accent)
                    .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                    .backgroundColor(C.wash).borderRadius(8)
                  if (item.chainName) {
                    Text(item.chainName).fontSize(12).fontColor(C.muted)
                      .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).flexShrink(1)
                  }
                  Blank()
                  Text(relativeTime(new Date(item.updatedAt).toISOString())).fontSize(12).fontColor(C.muted)
                }.width('100%')
                Text(previewText(item))
                  .fontSize(15).lineHeight(22).fontColor(C.ink)
                  .maxLines(3).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
                Row({ space: 10 }) {
                  if (item.mediaCount > 0) {
                    Row({ space: 4 }) {
                      SymbolGlyph($r('sys.symbol.picture')).fontSize(15).fontColor([C.subtle])
                      Text(item.mediaCount + ' 个附件').fontSize(12).fontColor(C.muted)
                    }
                  }
                  Blank()
                  Button('删除', { type: ButtonType.Normal })
                    .height(36).fontSize(13).fontColor(C.danger).backgroundColor(Color.Transparent)
                    .padding({ left: 8, right: 8 })
                    .onClick(() => { this.remove(item) })
                  Button('继续编辑', { type: ButtonType.Normal })
                    .height(36).fontSize(13).fontWeight(FontWeight.Medium)
                    .fontColor(C.accent).backgroundColor(C.wash).borderRadius(10)
                    .padding({ left: 12, right: 12 })
                    .onClick(() => openDraft(item.id))
                }.width('100%')
              }
              .width('100%').padding(14).backgroundColor(C.surface)
              .border({ width: 1, color: C.line, radius: 16 })
              .onClick(() => openDraft(item.id))
            }
          }, (item: DraftSummary) => item.id + ':' + item.updatedAt + ':' + item.mediaCount + ':' + item.content.length)
        }.layoutWeight(1).width('100%').padding({ left: 16, right: 16, top: 6, bottom: 20 })
      }
    }.width('100%').height('100%').backgroundColor(C.bg)
  }
}

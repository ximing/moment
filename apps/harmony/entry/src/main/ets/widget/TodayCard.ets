const storage = new LocalStorage()

@Entry(storage)
@Component
struct TodayCard {
  @LocalStorageProp('day') day: string = ''
  @LocalStorageProp('memories') memories: string = '那年今日'
  @LocalStorageProp('latest') latest: string = '打开时刻流'
  @LocalStorageProp('target') target: string = ''

  private open(action: string): void {
    postCardAction(this,{ action:'router',abilityName:'EntryAbility',
      params: { momentCard: action, recordId: action === 'latest' ? this.target : '' } })
  }

  build() {
    Column() {
      Row({space:6}) {
        Image($r('app.media.logo')).width(21).height(21).borderRadius(7)
        Text('时刻').fontSize(15).fontWeight(FontWeight.Bold).fontColor($r('app.color.ink'))
        Blank()
        Text(this.day.slice(5).replace('-', '/')).fontSize(12).fontColor($r('app.color.muted'))
      }.width('100%').onClick(() => this.open('latest'))
      Text(this.latest).width('100%').layoutWeight(1).fontSize(14).fontColor($r('app.color.ink'))
        .maxLines(2).textOverflow({overflow:TextOverflow.Ellipsis}).onClick(() => this.open('latest'))
      Row({space: 4}) {
        Text(this.memories).fontColor($r('app.color.accent')).fontSize(13).minFontSize(10).maxFontSize(13)
          .maxLines(1).layoutWeight(1).height(40).onClick(() => this.open('memories'))
        Row() {
          SymbolGlyph($r('sys.symbol.plus')).fontSize(17).fontColor([$r('app.color.actionFg')])
        }.width(32).height(32).justifyContent(FlexAlign.Center).borderRadius(16).backgroundColor($r('app.color.action'))
          .accessibilityText('记一条时刻').onClick(() => this.open('compose'))
      }.width('100%')
    }.padding(14).width('100%').height('100%').backgroundColor($r('app.color.surface'))
  }
}

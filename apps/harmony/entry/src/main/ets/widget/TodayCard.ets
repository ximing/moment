const storage = new LocalStorage()

@Entry(storage)
@Component
struct TodayCard {
  @LocalStorageProp('day') day: string = ''
  @LocalStorageProp('memories') memories: string = '那年今日'
  @LocalStorageProp('latest') latest: string = '打开时刻流'
  @LocalStorageProp('meta') meta: string = ''
  @LocalStorageProp('target') target: string = ''
  @LocalStorageProp('imageKey') imageKey: string = ''
  @LocalStorageProp('mediaKind') mediaKind: string = ''
  @LocalStorageProp('mediaCount') mediaCount: number = 0
  @State wide: boolean = false

  private open(action: string): void {
    postCardAction(this, {
      action: 'router',
      abilityName: 'EntryAbility',
      params: { momentCard: action, recordId: action === 'latest' ? this.target : '' }
    })
  }

  private shortDay(): string {
    return this.day.length >= 10 ? this.day.slice(5).replace('-', '/') : ''
  }

  private hasMemories(): boolean {
    return this.memories.includes('·')
  }

  @Builder
  mediaBadges() {
    Row({ space: 4 }) {
      if (this.mediaKind === 'video') {
        Row() {
          SymbolGlyph($r('sys.symbol.video')).fontSize(11).fontColor(['#FFFFFF'])
        }.padding({ left: 6, right: 6, top: 3, bottom: 3 }).borderRadius(10).backgroundColor('#7A000000')
      } else if (this.mediaCount > 1) {
        Text(String(this.mediaCount) + ' 图').fontSize(10).fontWeight(FontWeight.Medium).fontColor('#FFFFFF')
          .padding({ left: 6, right: 6, top: 3, bottom: 3 }).borderRadius(10).backgroundColor('#7A000000')
      }
    }
  }

  @Builder
  composeButton(compact: boolean) {
    Row() {
      SymbolGlyph($r('sys.symbol.plus')).fontSize(compact ? 15 : 16).fontColor([$r('app.color.actionFg')])
    }
      .width(compact ? 28 : 30)
      .height(compact ? 28 : 30)
      .justifyContent(FlexAlign.Center)
      .borderRadius(15)
      .backgroundColor($r('app.color.action'))
      .accessibilityText('记一条时刻')
      .onClick(() => this.open('compose'))
  }

  @Builder
  squarePhotoCard() {
    Stack({ alignContent: Alignment.BottomStart }) {
      Image('memory://' + this.imageKey)
        .width('100%')
        .height('100%')
        .objectFit(ImageFit.Cover)
        .onClick(() => this.open('latest'))

      Column()
        .width('100%')
        .height('100%')
        .linearGradient({
          direction: GradientDirection.Bottom,
          colors: [['#38000000', 0.0], ['#00000000', 0.35], ['#C8000000', 1.0]]
        })
        .hitTestBehavior(HitTestMode.None)

      Column() {
        Row({ space: 6 }) {
          if (this.hasMemories()) {
            Text(this.memories)
              .fontSize(10)
              .fontWeight(FontWeight.Medium)
              .fontColor('#FFFFFF')
              .maxLines(1)
              .padding({ left: 7, right: 7, top: 3, bottom: 3 })
              .borderRadius(10)
              .backgroundColor('#66000000')
              .onClick(() => this.open('memories'))
          } else {
            Row({ space: 4 }) {
              Image($r('app.media.logo')).width(14).height(14).borderRadius(4)
              Text(this.shortDay() || '时刻').fontSize(10).fontWeight(FontWeight.Medium).fontColor('#FFFFFF')
            }
              .padding({ left: 6, right: 7, top: 3, bottom: 3 })
              .borderRadius(10)
              .backgroundColor('#66000000')
              .onClick(() => this.open('latest'))
          }
          Blank()
          this.mediaBadges()
          Row() {
            SymbolGlyph($r('sys.symbol.plus')).fontSize(14).fontColor(['#FFFFFF'])
          }
            .width(26)
            .height(26)
            .justifyContent(FlexAlign.Center)
            .borderRadius(13)
            .backgroundColor('#66000000')
            .accessibilityText('记一条时刻')
            .onClick(() => this.open('compose'))
        }.width('100%')

        Blank().onClick(() => this.open('latest'))

        Column({ space: 3 }) {
          if (this.latest) {
            Text(this.latest)
              .width('100%')
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .lineHeight(18)
              .fontColor('#FFFFFF')
              .maxLines(2)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
          if (this.meta) {
            Text(this.meta)
              .width('100%')
              .fontSize(10)
              .fontColor('#D9FFFFFF')
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
        }.width('100%').onClick(() => this.open('latest'))
      }.padding(12).width('100%').height('100%')
    }.width('100%').height('100%').backgroundColor($r('app.color.surface'))
  }

  @Builder
  widePhotoCard() {
    Row({ space: 12 }) {
      Column() {
        Row({ space: 6 }) {
          Image($r('app.media.logo')).width(18).height(18).borderRadius(5)
          Text('时刻').fontSize(14).fontWeight(FontWeight.Bold).fontColor($r('app.color.ink'))
          Blank()
          Text(this.shortDay()).fontSize(11).fontColor($r('app.color.muted'))
        }.width('100%').onClick(() => this.open('latest'))

        Column({ space: 4 }) {
          Text(this.latest || (this.mediaKind === 'video' ? '视频时刻' : '照片时刻'))
            .width('100%')
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .lineHeight(20)
            .fontColor($r('app.color.ink'))
            .maxLines(3)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          if (this.meta) {
            Text(this.meta)
              .width('100%')
              .fontSize(11)
              .fontColor($r('app.color.muted'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
        }.width('100%').layoutWeight(1).justifyContent(FlexAlign.Center).onClick(() => this.open('latest'))

        Row({ space: 6 }) {
          Text(this.memories)
            .fontColor($r('app.color.accent'))
            .fontSize(12)
            .minFontSize(10)
            .maxFontSize(12)
            .maxLines(1)
            .layoutWeight(1)
            .height(28)
            .onClick(() => this.open('memories'))
          this.composeButton(true)
        }.width('100%').alignItems(VerticalAlign.Center)
      }.layoutWeight(1).height('100%')

      Stack({ alignContent: Alignment.TopEnd }) {
        Image('memory://' + this.imageKey)
          .width('100%')
          .height('100%')
          .objectFit(ImageFit.Cover)
        if (this.mediaKind === 'video' || this.mediaCount > 1) {
          Row() { this.mediaBadges() }.padding(6)
        }
      }
        .height('100%')
        .aspectRatio(1)
        .borderRadius(12)
        .clip(true)
        .backgroundColor($r('app.color.fieldBg'))
        .onClick(() => this.open('latest'))
    }.padding(14).width('100%').height('100%').backgroundColor($r('app.color.surface'))
  }

  @Builder
  textCard() {
    Column() {
      Row({ space: 6 }) {
        Image($r('app.media.logo')).width(20).height(20).borderRadius(6)
        Text('时刻').fontSize(14).fontWeight(FontWeight.Bold).fontColor($r('app.color.ink'))
        if (this.mediaKind === 'voice') {
          Row({ space: 3 }) {
            SymbolGlyph($r('sys.symbol.mic')).fontSize(11).fontColor([$r('app.color.accent')])
            Text('语音').fontSize(10).fontColor($r('app.color.accent'))
          }.padding({ left: 6, right: 6, top: 2, bottom: 2 }).borderRadius(8).backgroundColor($r('app.color.wash'))
        }
        Blank()
        Text(this.shortDay()).fontSize(11).fontColor($r('app.color.muted'))
      }.width('100%').onClick(() => this.open('latest'))

      Column({ space: 4 }) {
        Text(this.latest)
          .width('100%')
          .fontSize(this.wide ? 15 : 14)
          .lineHeight(20)
          .fontColor($r('app.color.ink'))
          .maxLines(this.wide ? 3 : 4)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        if (this.meta) {
          Text(this.meta)
            .width('100%')
            .fontSize(11)
            .fontColor($r('app.color.muted'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      }.width('100%').layoutWeight(1).justifyContent(FlexAlign.Center).onClick(() => this.open('latest'))

      Row({ space: 6 }) {
        Text(this.memories)
          .fontColor($r('app.color.accent'))
          .fontSize(12)
          .minFontSize(10)
          .maxFontSize(12)
          .maxLines(1)
          .layoutWeight(1)
          .height(30)
          .onClick(() => this.open('memories'))
        this.composeButton(false)
      }.width('100%').alignItems(VerticalAlign.Center)
    }.padding(14).width('100%').height('100%').backgroundColor($r('app.color.surface'))
  }

  build() {
    Stack() {
      if (this.imageKey) {
        if (this.wide) {
          this.widePhotoCard()
        } else {
          this.squarePhotoCard()
        }
      } else {
        this.textCard()
      }
    }
      .width('100%')
      .height('100%')
      .onAreaChange((_old: Area, area: Area) => {
        const w = Number(area.width)
        const h = Number(area.height)
        if (w > 0 && h > 0) this.wide = w > h * 1.35
      })
  }
}

import { C } from '../core/Core'
import { fallbackColor, Member } from './ChainModel'

export function swatch(name: string): ResourceColor {
  if (/^#[\dA-Fa-f]{6}$/.test(name)) return name
  switch (name) {
    case 'pink': return C.dotPink
    case 'mint': return C.dotMint
    case 'sky': return C.dotBlue
    case 'purple': return C.dotPurple
    case 'cocoa': return C.stroke
    case 'gold': return C.select
    default: return C.action
  }
}

@Component
export struct ChainMark {
  @Prop chainId: string
  @Prop color: string
  @Prop icon: string
  @Prop avatarUrl: string

  build() {
    Stack() {
      if (this.avatarUrl.length > 0) {
        Image(this.avatarUrl).width(44).height(44).objectFit(ImageFit.Cover)
      } else if (this.icon.length > 0) {
        Text(this.icon).fontSize(21)
      }
    }
    .width(44).height(44).borderRadius(22).clip(true)
    .backgroundColor(this.avatarUrl ? C.fieldBg : swatch(this.color || fallbackColor(this.chainId)))
  }
}

@Component
export struct MemberMark {
  @Prop member: Member
  @Prop diameter: number = 36

  build() {
    Stack() {
      Text(Array.from(this.member.nickname)[0] || '').fontColor(C.focus).fontSize(this.diameter * 0.42)
      if (this.member.avatarUrl) {
        Image(this.member.avatarUrl).width('100%').height('100%').objectFit(ImageFit.Cover)
      }
    }.width(this.diameter).height(this.diameter).borderRadius(this.diameter / 2).clip(true)
    .backgroundColor(C.date).border({color: C.surface, width: 1.5})
  }
}

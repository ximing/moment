import { C } from '../core/Core'
import { fallbackColor, Member } from './ChainModel'

// A chain's chosen colour remains identifiable across light and dark appearances.
interface ChainColor {
  value: string
  label: string
}
const palette: Record<string, ChainColor> = {
  'coral': { value: '#D86457', label: '珊瑚红' },
  'orange': { value: '#D8863E', label: '橙色' },
  'pink': { value: '#CD7596', label: '粉色' },
  'mint': { value: '#439780', label: '薄荷绿' },
  'sky': { value: '#578CC6', label: '天蓝色' },
  'purple': { value: '#8F78BA', label: '紫色' },
  'cocoa': { value: '#997157', label: '可可棕' },
  'gold': { value: '#C5A13D', label: '金色' }
}

export function swatch(name: string): ResourceColor {
  if (/^#[\dA-Fa-f]{6}$/.test(name)) return name
  return palette[name]?.value ?? C.action
}

export function colorLabel(name: string): string {
  return palette[name]?.label ?? name
}

@Component
export struct ChainMark {
  @Prop chainId: string
  @Prop color: string
  @Prop icon: string
  @Prop avatarUrl: string
  @Prop diameter: number = 44

  build() {
    Stack() {
      Column().width('100%').height('100%').opacity(0.14)
        .backgroundColor(swatch(this.color || fallbackColor(this.chainId)))
      if (this.icon) {
        Text(this.icon).fontSize(this.diameter * 0.48).maxLines(1)
      } else {
        Circle().width(this.diameter * 0.42).height(this.diameter * 0.42)
          .fill(swatch(this.color || fallbackColor(this.chainId)))
      }
      if (this.avatarUrl) {
        Image(this.avatarUrl).width('100%').height('100%').objectFit(ImageFit.Cover)
      }
    }.width(this.diameter).height(this.diameter).borderRadius(this.diameter * 0.28)
      .backgroundColor(C.surface).clip(true)
  }
}

@Component
export struct MemberMark {
  @Prop member: Member
  @Prop diameter: number = 36

  build() {
    Stack() {
      Text(Array.from(this.member.nickname)[0] || '').fontColor(C.accent).fontSize(this.diameter * 0.42)
        .fontWeight(FontWeight.Medium)
      if (this.member.avatarUrl) {
        Image(this.member.avatarUrl).width('100%').height('100%').objectFit(ImageFit.Cover)
      }
    }.width(this.diameter).height(this.diameter).borderRadius(this.diameter / 2).clip(true)
    .backgroundColor(C.wash).border({color: C.surface, width: 1.5})
  }
}

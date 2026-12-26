import { LengthMetrics } from '@kit.ArkUI'
import { C, errorText, toast } from '../core/Core'
import { iconFile, iconLabel } from '../core/Icons'
import { Field, fieldLabel, fieldsFor, Kind, Manifest, Milestone, Payload, setValue } from './Draft'
import { locate } from './Capture'

interface Unit { value: number; unit: string }
interface Geo { lat: number; lng: number; place_name?: string }

@Component
export struct FormChip {
  @Prop label: string = ''
  @Prop selected: boolean = false
  @Prop symbol: string = ''
  @Prop withLabel: boolean = false
  tap: () => void = () => {}

  build() {
    Row({ space: 5 }) {
      if (this.symbol) {
        Image($rawfile('icons/' + this.symbol)).width(this.withLabel ? 18 : 26).height(this.withLabel ? 18 : 26)
      }
      if (!this.symbol || this.withLabel) {
        Text(this.label).fontSize(14).fontWeight(this.selected ? FontWeight.Medium : FontWeight.Normal)
          .fontColor(this.selected ? C.bg : C.ink).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
      }
    }
    .padding({ left: this.symbol ? 9 : 14, right: this.symbol ? 9 : 14 })
    .constraintSize({ minHeight: 44, maxWidth: '100%' })
    .borderRadius(this.symbol ? 22 : 14)
    .backgroundColor(this.selected ? (this.symbol && !this.withLabel ? C.select : C.ink) : C.secondaryBg)
    .accessibilityText((this.selected ? '已选中，' : '') + this.label)
    .onClick(this.tap)
  }
}

@Component
export struct TemplateForm {
  @Prop manifest: Manifest = {}
  @Prop @Watch('cancelLocation') kind: string = 'standard'
  @Prop @Watch('cancelLocation') chain: string = ''
  @Prop locked: boolean = false
  @Prop data: Payload = {}
  changeKind: (kind: string) => void = () => {}
  changeData: (data: Payload) => void = () => {}
  @State locating: string = ''
  private request: number = 0

  aboutToDisappear(): void {
    this.request++
  }

  private cancelLocation(): void {
    this.request++
    this.locating = ''
  }

  private set(key: string, value?: Object): void {
    this.changeData(setValue(this.data, key, value))
  }

  private toggle(key: string, option: string): void {
    this.set(key, this.data[key] === option ? undefined : option)
  }

  private unit(field: Field): string {
    const item = this.data[field.key] as Unit
    return item?.unit ?? field.options?.[0] ?? ''
  }

  private value(field: Field): string {
    const item = this.data[field.key] as Unit
    return item ? String(item.value) : ''
  }

  private coordinateLabel(key: string): string {
    const item = this.data[key] as Geo
    return item ? item.lat.toFixed(4) + ', ' + item.lng.toFixed(4) : ''
  }

  private async pick(key: string): Promise<void> {
    if (this.locating) return
    const request = ++this.request
    this.locating = key
    try {
      const position = await locate(true)
      if (this.request !== request) return
      const item = this.data[key] as Geo
      const next: Geo = { lat: position.lat, lng: position.lng, place_name: item?.place_name }
      this.set(key, next)
    } catch (e) {
      if (this.request === request) toast(errorText(e as Error))
    } finally {
      if (this.request === request) this.locating = ''
    }
  }

  @Builder
  geo(field: Field) {
    Row({ space: 8 }) {
      FormChip({ label: this.locating ? '正在定位…' : this.data[field.key] ? '重新定位' : '获取定位',
        tap: () => { this.pick(field.key) } })
      if (this.data[field.key]) {
        FormChip({ label: '去掉位置', tap: () => { this.cancelLocation(); this.set(field.key) } })
      }
    }
    if (this.data[field.key]) {
      Text(this.coordinateLabel(field.key)).fontSize(13).fontColor(C.muted)
      TextInput({ text: (this.data[field.key] as Geo)?.place_name ?? '', placeholder: '地点名（可选）' })
        .backgroundColor(C.fieldBg).fontColor(C.ink).placeholderColor(C.muted).height(48)
        .onChange((text: string) => {
          const current = this.data[field.key] as Geo
          const point: Geo = { lat: current.lat, lng: current.lng, place_name: text || undefined }
          this.set(field.key, point)
        })
    }
  }

  @Builder
  measure(field: Field) {
    Row({ space: 8 }) {
      TextInput({ text: this.value(field), placeholder: '数值' }).layoutWeight(1)
        .type(InputType.NUMBER_DECIMAL).backgroundColor(C.fieldBg).fontColor(C.ink).placeholderColor(C.muted)
        .height(48).onChange((text: string) => {
          const item: Unit = { value: Number(text), unit: this.unit(field) }
          this.set(field.key, text && Number.isFinite(item.value) ? item : undefined)
        })
      TextInput({ text: this.unit(field), placeholder: '单位' }).width(96)
        .backgroundColor(C.fieldBg).fontColor(C.ink).placeholderColor(C.muted).height(48)
        .onChange((text: string) => {
          const item: Unit = { value: Number(this.value(field)), unit: text }
          this.set(field.key, item)
        })
    }
  }

  @Builder
  field(field: Field) {
    Text(field.label).fontSize(14).fontColor(C.muted).margin({ top: 6 })
    if (field.type === 'enum' || field.type === 'emoji-picker' || field.type === 'catalog') {
      Flex({ wrap: FlexWrap.Wrap, space: { main: LengthMetrics.vp(8), cross: LengthMetrics.vp(8) } }) {
        if (field.type === 'catalog') {
          ForEach(this.manifest.milestoneCatalog ?? [], (entry: Milestone) => {
            FormChip({ label: entry.label, symbol: iconFile(entry.icon || ''), withLabel: true,
              selected: this.data[field.key] === entry.key,
              tap: () => { this.toggle(field.key, entry.key) } })
          }, (entry: Milestone) => entry.key)
        } else {
          ForEach(field.options ?? [], (option: string) => {
            FormChip({ label: field.type === 'emoji-picker' ? iconLabel(option) : fieldLabel(option),
              symbol: field.type === 'emoji-picker' ? iconFile(option) : '',
              selected: this.data[field.key] === option, tap: () => { this.toggle(field.key, option) } })
          }, (option: string) => option)
        }
      }
    } else if (field.type === 'geo') {
      this.geo(field)
    } else if (field.type === 'number-unit') {
      this.measure(field)
    } else {
      TextInput({ text: String(this.data[field.key] ?? ''), placeholder: field.type === 'date' ? 'YYYY-MM-DD' : field.label })
        .type(field.type === 'number' ? InputType.NUMBER_DECIMAL : InputType.Normal)
        .height(48).backgroundColor(C.fieldBg).fontColor(C.ink).placeholderColor(C.muted)
        .onChange((text: string) => {
          if (field.type === 'number') {
            this.set(field.key, text && Number.isFinite(Number(text)) ? Number(text) : undefined)
          } else {
            this.set(field.key, text || undefined)
          }
        })
    }
  }

  build() {
    Column({ space: 10 }) {
      if (this.manifest.kinds?.length) {
        Flex({ wrap: FlexWrap.Wrap, space: { main: LengthMetrics.vp(8), cross: LengthMetrics.vp(8) } }) {
          ForEach(this.manifest.kinds, (entry: Kind) => {
            if (!this.locked || this.kind === entry.key) {
              FormChip({ label: entry.publisher?.label || entry.label, selected: this.kind === entry.key,
                tap: () => {
                  if (!this.locked) this.changeKind(this.kind === entry.key ? 'standard' : entry.key)
                } })
            }
          }, (entry: Kind) => entry.key)
        }
      }
      ForEach(fieldsFor(this.manifest, this.kind), (field: Field) => {
        this.field(field)
      }, (field: Field) => this.kind + ':' + field.key)
    }.width('100%').alignItems(HorizontalAlign.Start)
  }
}

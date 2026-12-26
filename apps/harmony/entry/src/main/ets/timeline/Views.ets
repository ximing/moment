import { MapComponent, mapCommon, map } from '@kit.MapKit'
import { AsyncCallback } from '@kit.BasicServicesKit'
import { api, C, errorText, Nav } from '../core/Core'
import { iconLabel } from '../core/Icons'
import { shortTime } from '../core/Time'
import { Feedback, TimelineIcon } from './Cards'
import {
  Chain, Moment, TripSection, ViewDef, filterParam, groupTrips, localTime, metricTitle, wallTime
} from './TimelineModel'

interface Measurement { value: number; metric: string; unit: string; happenedAt: string }
interface CurveResponse { points: Measurement[] }
interface AxisItem { momentId: string; happenedAt: string; label: string; icon: string | null; note: string | null }
interface AxisResponse { items: AxisItem[] }
interface Mood { date: string; mood: string; count: number }
interface MoodResponse { days: Mood[] }
const moodSlots: number[] = [0, 1, 2, 3, 4, 5, 6, 7, 8, 9]
interface Pin { momentId: string; lat: number; lng: number; happenedAt: string; placeName: string | null }
interface PinResponse { points: Pin[] }

class Curve {
  title: string
  first: string
  latest: string
  min: string
  max: string
  coordinates: number[][] = []

  constructor(points: Measurement[]) {
    const last = points[points.length - 1]
    const values = points.map((item: Measurement) => item.value)
    const low = Math.min(...values)
    const high = Math.max(...values)
    this.min = low + last.unit
    this.max = high + last.unit
    this.title = metricTitle(last.metric) + '  ·  最近 ' + last.value + last.unit
    this.first = localTime(points[0].happenedAt).slice(0, 10)
    this.latest = localTime(last.happenedAt).slice(0, 10)
    this.coordinates = values.map((v: number, i: number) => [
      points.length === 1 ? 150 : 8 + i * 284 / (points.length - 1),
      high === low ? 70 : 130 - (v - low) * 120 / (high - low)
    ])
  }
}

function curves(points: Measurement[]): Curve[] {
  const groups = new Map<string, Measurement[]>()
  points.forEach((point: Measurement) => {
    const key = point.metric + ':' + point.unit
    const members = groups.get(key) ?? []
    members.push(point)
    groups.set(key, members)
  })
  const result: Curve[] = []
  groups.forEach((subset: Measurement[]) => result.push(new Curve(subset)))
  return result
}

function coordinates(pin: Pin): mapCommon.LatLng {
  const wgs84: mapCommon.LatLng = { latitude: pin.lat, longitude: pin.lng }
  try {
    return map.convertCoordinateSync(mapCommon.CoordinateType.WGS84, mapCommon.CoordinateType.GCJ02, wgs84)
  } catch {
    return wgs84
  }
}

function pinText(pin: Pin): string {
  return pin.placeName || pin.lat.toFixed(4) + ', ' + pin.lng.toFixed(4)
}

@Component
struct FootprintMap {
  @Prop points: Pin[]
  @State failed: boolean = false
  private initial(): mapCommon.MapOptions {
    return { position: { target: coordinates(this.points[0]), zoom: 10 } }
  }

  private ready: AsyncCallback<map.MapComponentController> = (err, controller) => {
    if (err || !controller) {
      this.failed = true
      return
    }
    this.points.forEach((pin: Pin) => {
      controller.addMarker({ position: coordinates(pin), title: pinText(pin) }).catch(() => this.failed = true)
    })
  }

  build() {
    Column({ space: 10 }) {
      if (this.failed || !canIUse('SystemCapability.Map.Core')) {
        Text('地图暂不可用，可从下面的地点查看时刻。').fontColor(C.muted).fontSize(14)
      } else {
        MapComponent({ mapOptions: this.initial(), mapCallback: this.ready })
          .width('100%').height(300).borderRadius(16).clip(true)
      }
      ForEach(this.points, (pin: Pin) => {
        Row() {
          Column({ space: 5 }) {
            Text(pinText(pin)).fontColor(C.ink).fontSize(16)
            Text(localTime(pin.happenedAt, new Date().getTimezoneOffset())).fontColor(C.muted).fontSize(13)
          }.alignItems(HorizontalAlign.Start).layoutWeight(1)
          SymbolGlyph($r('sys.symbol.chevron_right')).fontSize(13).fontColor([C.subtle])
        }.width('100%').padding(14).borderRadius(16).backgroundColor(C.surface).border({ width: 1, color: C.line })
          .onClick(() => Nav.open('moment', pin.momentId))
      }, (pin: Pin) => pin.momentId)
    }.width('100%')
  }
}

@Component
export struct AggregatePane {
  @Prop @Watch('reload') chain: Chain
  @Prop @Watch('reload') view: string
  @Prop posts: Moment[]
  @Prop hasMore: boolean
  @State axes: AxisItem[] = []
  @State charts: Curve[] = []
  @State pins: Pin[] = []
  @State moods: Mood[] = []
  @State error: string = ''
  @State loading: boolean = false
  private gen: number = 0

  aboutToAppear(): void {
    this.reload()
  }

  private async reload(): Promise<void> {
    const gen = ++this.gen
    if (this.view === 'trips') return
    const def = this.chain.templateManifest?.views?.find((v: ViewDef) => this.view === v.type)
    if (!def) return
    this.loading = true
    this.error = ''
    const path = '/api/chains/' + this.chain.id + '/aggregate?view=' + encodeURIComponent(def.type) +
      filterParam('kind', def.source?.kind) + filterParam('field', def.source?.field)
    try {
      if (this.view === 'curve') {
        const curve = await api.get<CurveResponse>(path)
        if (gen === this.gen) this.charts = curves(curve.points)
      } else if (this.view === 'map') {
        const mapData = await api.get<PinResponse>(path)
        if (gen === this.gen) this.pins = mapData.points
      } else if (this.view === 'milestone-axis') {
        const axis = await api.get<AxisResponse>(path)
        if (gen === this.gen) this.axes = axis.items
      } else if (this.view === 'moodline') {
        const line = await api.get<MoodResponse>(path)
        if (gen === this.gen) this.moods = line.days.sort((a: Mood, b: Mood) => b.date.localeCompare(a.date))
      }
    } catch (err) {
      if (gen === this.gen) this.error = errorText(err as Error)
    } finally {
      if (gen === this.gen) this.loading = false
    }
  }

  @Builder
  curveView() {
    if (this.charts.length === 0) {
      Feedback({ message: '还没有成长记录' })
    }
    ForEach(this.charts, (chart: Curve) => {
      Column({ space: 8 }) {
        Text(chart.title).fontSize(16).fontWeight(FontWeight.Medium).fontColor(C.ink)
        Text(chart.min + ' — ' + chart.max).fontSize(12).fontColor(C.muted)
        Shape() {
          if (chart.coordinates.length > 1) {
            Polyline().points(chart.coordinates).stroke(C.action).strokeWidth(2).fill(Color.Transparent)
          }
          ForEach(chart.coordinates, (point: number[]) => {
            Circle({ width: 7, height: 7 }).position({ x: point[0] - 3.5, y: point[1] - 3.5 }).fill(C.action)
          }, (p: number[]) => p.join(','))
        }.width('100%').aspectRatio(300 / 140).viewPort({ x: 0, y: 0, width: 300, height: 140 })
        Row() {
          Text(chart.first).fontSize(12).fontColor(C.muted)
          Blank()
          Text(chart.latest).fontSize(12).fontColor(C.muted)
        }.width('100%')
      }.alignItems(HorizontalAlign.Start).padding(16).width('100%').backgroundColor(C.surface).borderRadius(16)
          .border({ width: 1, color: C.line })
    }, (chart: Curve) => chart.title)
  }

  @Builder
  moodIcons(day: Mood) {
    Flex({ wrap: FlexWrap.Wrap }) {
      ForEach(moodSlots.slice(0, day.count), (_index: number) => {
        TimelineIcon({ value: day.mood })
      }, (index: number) => String(index))
    }.layoutWeight(1).accessibilityGroup(true).accessibilityText('心情' + iconLabel(day.mood) + '，' + day.count + '次')
  }

  @Builder
  trips() {
    if (!this.chain.payload?.trips?.length) {
      Feedback({ message: '还没有行程，可在链设置中补充行程日期。' })
    } else {
      Text(this.hasMore ? '统计已加载的 ' + this.posts.length + ' 条时刻，可在下方加载更多' :
        '共 ' + this.posts.length + ' 条时刻').fontSize(13).fontColor(C.muted)
      ForEach(groupTrips(this.chain.payload?.trips ?? [], this.posts), (section: TripSection) => {
        Column({ space: 6 }) {
          Text(section.trip.name + ' · ' + section.moments.length + ' 条').fontWeight(FontWeight.Medium)
            .fontSize(17).fontColor(C.ink)
          if (section.trip.start) {
            Text(section.trip.start + ' 至 ' + section.trip.end).fontSize(13).fontColor(C.muted)
          }
          if (section.moments.length === 0) {
            Text('已加载的范围里还没有这段行程的时刻。').fontSize(14).fontColor(C.muted)
          }
          ForEach(section.moments, (m: Moment) => {
            Row({ space: 8 }) {
              Column({ space: 3 }) {
                Text(wallTime(m)).fontSize(12).fontColor(C.muted)
                Text(m.content || '查看时刻').fontSize(15).lineHeight(22).fontColor(C.ink)
                  .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
              }.layoutWeight(1).alignItems(HorizontalAlign.Start)
              SymbolGlyph($r('sys.symbol.chevron_right')).fontSize(13).fontColor([C.subtle])
            }.width('100%').constraintSize({ minHeight: 44 }).padding({ top: 8, bottom: 4 })
              .border({ width: { top: 1 }, color: C.line }).onClick(() => Nav.open('moment', m.id))
          }, (m: Moment) => m.id)
        }.alignItems(HorizontalAlign.Start).width('100%').padding(16).backgroundColor(C.surface).borderRadius(16)
          .border({ width: 1, color: C.line })
      })
    }
  }

  build() {
    Column({ space: 12 }) {
      if (this.view === 'trips') {
        this.trips()
      } else if (this.loading) {
        LoadingProgress().width(32).height(32).color(C.action)
      } else if (this.error) {
        Feedback({ message: this.error, button: '重试', action: () => this.reload() })
      } else if (this.view === 'curve') {
        this.curveView()
      } else if (this.view === 'map') {
        if (this.pins.length) {
          FootprintMap({ points: this.pins })
        } else {
          Feedback({ message: '还没有足迹，发布时刻时可添加位置。' })
        }
      } else if (this.view === 'milestone-axis') {
        if (!this.axes.length) {
          Feedback({ message: '还没有里程碑' })
        }
        ForEach(this.axes, (entry: AxisItem) => {
          Row({ space: 12 }) {
            Circle({ width: 10, height: 10 }).fill(C.action)
            Column({ space: 5 }) {
              Row({ space: 6 }) {
                if (entry.icon) {
                  TimelineIcon({ value: entry.icon })
                }
                Text(entry.label).fontSize(16).fontWeight(FontWeight.Medium).fontColor(C.ink).layoutWeight(1)
              }.width('100%')
              Text(shortTime(entry.happenedAt, new Date().getTimezoneOffset())).fontSize(13).fontColor(C.muted)
              if (entry.note) {
                Text(entry.note).fontSize(14).fontColor(C.muted)
              }
            }.layoutWeight(1).alignItems(HorizontalAlign.Start)
            SymbolGlyph($r('sys.symbol.chevron_right')).fontSize(13).fontColor([C.subtle])
          }.width('100%').padding(14).backgroundColor(C.surface).borderRadius(16)
            .border({ width: 1, color: C.line })
            .onClick(() => Nav.open('moment', entry.momentId))
        }, (entry: AxisItem) => entry.momentId)
      } else if (this.view === 'moodline') {
        if (!this.moods.length) {
          Feedback({ message: '还没有心情记录' })
        }
        ForEach(this.moods, (day: Mood) => {
          Row({ space: 12 }) {
            Text(day.date).fontSize(13).fontColor(C.muted)
            this.moodIcons(day)
            Text('× ' + day.count).fontSize(14).fontColor(C.ink)
          }.width('100%').padding(14).backgroundColor(C.surface).borderRadius(16)
            .border({ width: 1, color: C.line })
        }, (day: Mood) => day.date + day.mood + ':' + day.count)
      }
    }.width('100%')
  }
}

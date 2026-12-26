import { formProvider, formBindingData } from '@kit.FormKit'
import { preferences } from '@kit.ArkData'
import { api, context, toast } from '../core/Core'
import { transientFailure } from '../core/Session'
import { cacheCard } from './CardCache'
import { cardSnapshot, readCard, RecordPreview, today, TodayData } from './Today'

interface Recent { moments: RecordPreview[] }
interface Group { moments: RecordPreview[] }
interface Past { years: Group[] }

class Cards {
  private serial: number = 0
  private time: number = 0
  private day: string = ''
  private writing: Promise<void> = Promise.resolve()

  preview(): boolean {
    try {
      const store = preferences.getPreferencesSync(context(),{name:'moment-card'})
      return !!api.userId && store.getSync('previewFor','') === api.userId
    } catch { return false }
  }

  setPreview(enabled: boolean): boolean {
    try {
      const store = preferences.getPreferencesSync(context(),{name:'moment-card'})
      store.putSync('previewFor',enabled ? api.userId : '')
      store.flush().catch(() => {})
      this.clear()
      if (api.userId) this.refresh(true)
      return true
    } catch {
      toast('暂时无法更新卡片设置')
      return false
    }
  }

  // Never let a late fetch or a queued update publish the previous account's snapshot.
  private publish(version: number, data?: TodayData): void {
    if (version !== this.serial) return
    try { cacheCard(context().filesDir, data) } catch {}
    const value = data || readCard('')
    this.writing = this.writing.then(async () => {
      const forms = await formProvider.getPublishedRunningFormInfos()
      if (data && version !== this.serial) return
      await Promise.all(forms.map(form => formProvider.updateForm(form.formId,
        formBindingData.createFormBindingData(value)).catch(() => {})))
    }).catch(() => {})
  }

  clear(): void {
    this.time = 0
    this.publish(++this.serial)
  }

  async refresh(force: boolean = false): Promise<void> {
    if (!api.userId) return
    const day = today()
    if (!force && this.day === day && Date.now() - this.time < 300000) return
    this.time = Date.now()
    this.day = day
    const version = ++this.serial
    const owner = api.userId
    try {
      if (!(await formProvider.getPublishedRunningFormInfos()).length || version !== this.serial) return
      const feed = await api.get<Recent>('/api/feed?limit=1&order=created_at')
      if (owner !== api.userId || version !== this.serial) return
      const past = await api.get<Past>('/api/memories/today?date=' + day)
      if (owner !== api.userId || day !== today()) return
      this.publish(version,cardSnapshot(day,feed.moments,past.years.map((g: Group) => g.moments.length),this.preview()))
    } catch (e) {
      if (version === this.serial && !transientFailure(e as Error)) this.clear()
    }
  }
}
export const cards = new Cards()

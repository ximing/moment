import { Want } from '@kit.AbilityKit'
import { FormExtensionAbility, formBindingData, formInfo, formProvider } from '@kit.FormKit'
import { buildCardBinding, CardBinding, closeCardBinding } from './CardCache'

const DIMENSION_2_4 = 3

interface PendingBinding {
  built: CardBinding
  timer: number
}

export default class TodayAbility extends FormExtensionAbility {
  private pending: PendingBinding[] = []

  private track(built: CardBinding): void {
    if (!built.file) return
    const entry: PendingBinding = { built: built, timer: -1 }
    // Keep the fd alive long enough for formrenderservice to read across IPC after onAddForm returns.
    entry.timer = setTimeout(() => {
      closeCardBinding(built)
      this.pending = this.pending.filter((item: PendingBinding) => item !== entry)
    }, 3000)
    this.pending.push(entry)
  }

  onAddForm(want: Want): formBindingData.FormBindingData {
    const dim = Number(want.parameters?.['ohos.extra.param.key.form_dimension'] || 0)
    const built = buildCardBinding(this.context.filesDir, undefined, dim === DIMENSION_2_4)
    this.track(built)
    return built.binding
  }

  onUpdateForm(formId: string): void {
    formProvider.getPublishedRunningFormInfos()
      .then((forms: formInfo.RunningFormInfo[]) => {
        const matched = forms.find((item: formInfo.RunningFormInfo) => item.formId === formId)
        return matched ? matched.dimension === DIMENSION_2_4 : false
      })
      .catch(() => false)
      .then((wide: boolean) => {
        const built = buildCardBinding(this.context.filesDir, undefined, wide)
        return formProvider.updateForm(formId, built.binding)
          .catch(() => {})
          .finally(() => { closeCardBinding(built) })
      })
      .catch(() => {})
  }

  onRemoveForm(_formId: string): void {}

  onDestroy(): void {
    for (const entry of this.pending) {
      clearTimeout(entry.timer)
      closeCardBinding(entry.built)
    }
    this.pending = []
  }
}

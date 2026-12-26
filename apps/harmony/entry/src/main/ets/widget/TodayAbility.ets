import { Want } from '@kit.AbilityKit'
import { FormExtensionAbility, formBindingData, formInfo, formProvider } from '@kit.FormKit'
import { buildCardBinding, CardBinding, closeCardBinding } from './CardCache'

const DIMENSION_2_4 = 3

export default class TodayAbility extends FormExtensionAbility {
  private pending: CardBinding[] = []

  private track(built: CardBinding): void {
    if (!built.file) return
    this.pending.push(built)
    // Keep the fd alive long enough for formrenderservice to read across IPC after onAddForm returns.
    setTimeout(() => {
      closeCardBinding(built)
      this.pending = this.pending.filter((item: CardBinding) => item !== built)
    }, 3000)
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

  onDestroy(): void {
    for (let i = 0; i < this.pending.length; i++) {
      closeCardBinding(this.pending[i])
    }
    this.pending = []
  }
}

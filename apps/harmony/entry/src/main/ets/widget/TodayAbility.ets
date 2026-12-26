import { FormExtensionAbility, formBindingData, formProvider } from '@kit.FormKit'
import { buildCardBinding, CardBinding, closeCardBinding } from './CardCache'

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

  onAddForm(): formBindingData.FormBindingData {
    const built = buildCardBinding(this.context.filesDir)
    this.track(built)
    return built.binding
  }

  onUpdateForm(formId: string): void {
    const built = buildCardBinding(this.context.filesDir)
    formProvider.updateForm(formId, built.binding)
      .catch(() => {})
      .finally(() => { closeCardBinding(built) })
  }

  onDestroy(): void {
    for (let i = 0; i < this.pending.length; i++) {
      closeCardBinding(this.pending[i])
    }
    this.pending = []
  }
}

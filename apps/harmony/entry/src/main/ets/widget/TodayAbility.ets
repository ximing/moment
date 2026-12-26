import { FormExtensionAbility, formBindingData, formProvider } from '@kit.FormKit'
import { renderCard } from './CardCache'

export default class TodayAbility extends FormExtensionAbility {
  onAddForm(): formBindingData.FormBindingData {
    return renderCard(this.context.filesDir)
  }
  onUpdateForm(formId: string): void {
    formProvider.updateForm(formId,renderCard(this.context.filesDir)).catch(() => {})
  }
}

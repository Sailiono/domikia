import { formBindingData, FormExtensionAbility, formInfo } from '@kit.FormKit';
import { Want } from '@kit.AbilityKit';
import { DomikiaStore } from '../core/DomikiaStore';

export default class DomikiaFormAbility extends FormExtensionAbility {
  onAddForm(want: Want): formBindingData.FormBindingData {
    const store = DomikiaStore.getInstance();
    store.initForFormExtension(this.context);
    if (want.parameters !== undefined) {
      const fid = want.parameters[formInfo.FormParam.IDENTITY_KEY] as string;
      if (typeof fid === 'string' && fid.length > 0) {
        store.registerFormId(fid);
      }
    }
    return formBindingData.createFormBindingData(store.buildWidgetPayload());
  }

  onUpdateForm(formId: string): void {
    DomikiaStore.getInstance().requestFormUpdate(this.context, formId);
  }

  onFormEvent(formId: string, _message: string): void {
    DomikiaStore.getInstance().requestFormUpdate(this.context, formId);
  }

  onRemoveForm(formId: string): void {
    const store = DomikiaStore.getInstance();
    store.initForFormExtension(this.context);
    store.unregisterFormId(formId);
  }
}

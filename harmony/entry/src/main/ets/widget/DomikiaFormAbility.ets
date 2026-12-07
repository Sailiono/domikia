import { formBindingData, FormExtensionAbility, formInfo, formProvider } from '@kit.FormKit';
import { Want } from '@kit.AbilityKit';
import { DomikiaStore } from '../core/DomikiaStore';

export default class DomikiaFormAbility extends FormExtensionAbility {
  onAddForm(want: Want): formBindingData.FormBindingData {
    const store = DomikiaStore.getInstance();
    store.init(this.context);
    if (want.parameters !== undefined) {
      const fid = want.parameters[formInfo.FormParam.IDENTITY_KEY] as string;
      if (typeof fid === 'string' && fid.length > 0) {
        store.registerFormId(fid);
      }
    }
    return formBindingData.createFormBindingData(store.buildWidgetPayload());
  }

  onUpdateForm(formId: string): void {
    const store = DomikiaStore.getInstance();
    store.init(this.context);
    formProvider.updateForm(formId, formBindingData.createFormBindingData(store.buildWidgetPayload())).catch(() => {});
  }

  onFormEvent(formId: string, _message: string): void {
    const store = DomikiaStore.getInstance();
    store.init(this.context);
    store.refreshSnapshotOnce().then(() => {
      formProvider.updateForm(formId, formBindingData.createFormBindingData(store.buildWidgetPayload())).catch(() => {});
    }).catch(() => {});
  }

  onRemoveForm(formId: string): void {
    DomikiaStore.getInstance().unregisterFormId(formId);
  }
}

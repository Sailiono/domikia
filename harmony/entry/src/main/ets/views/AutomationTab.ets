import { DomikiaStore } from '../core/DomikiaStore';
import {
  AutomationAction,
  AutomationCondition,
  AutomationRule,
  AutomationRun,
  AutomationTrigger,
  SnapshotData
} from '../core/Models';
import { getPalette, interactiveSpring, layoutSpring, ThemePalette } from '../ui/Theme';

class ActionOption {
  key: string = '';
  resourceId: string = '';
  actionId: string = '';
  paramsJson: string = '{}';
  label: string = '';

  constructor(key: string, resourceId: string, actionId: string, paramsJson: string, label: string) {
    this.key = key;
    this.resourceId = resourceId;
    this.actionId = actionId;
    this.paramsJson = paramsJson;
    this.label = label;
  }
}

class CondOption {
  kind: string = '';
  value: number = 0;
  label: string = '';

  constructor(kind: string, value: number, label: string) {
    this.kind = kind;
    this.value = value;
    this.label = label;
  }
}

const SAFE_ACTION_OPTIONS: Array<ActionOption> = [
  new ActionOption('prepare_on', 'vehicle.primary', 'prepare_on', '{}', '一键备车'),
  new ActionOption('ac_on_24', 'vehicle.primary', 'ac_on', '{"tempC":24}', '空调 24°C'),
  new ActionOption('rapid_cool', 'vehicle.primary', 'ac_rapid_cool', '{"enabled":true}', '极速制冷'),
  new ActionOption('rapid_heat', 'vehicle.primary', 'ac_rapid_heat', '{"enabled":true}', '极速制热'),
  new ActionOption('defrost', 'vehicle.primary', 'defrost_set', '{"enabled":true}', '前窗除霜'),
  new ActionOption('sentry_on', 'vehicle.primary', 'sentry_on', '{}', '开启哨兵'),
  new ActionOption('chg_valley', 'charger.primary', 'set_mode', '{"mode":"谷电定时(22:00)"}', '切谷电定时'),
  new ActionOption('chg_start', 'charger.primary', 'start', '{}', '启动家充'),
  new ActionOption('chg_stop', 'charger.primary', 'stop', '{}', '停止充电'),
  new ActionOption('ent_daily', 'room.entertainment', 'mode_select', '{"mode":"daily"}', '娱乐室日常灯'),
  new ActionOption('ent_cinema', 'room.entertainment', 'scene_cinema', '{}', '观影电竞场景')
];

const CONDITION_OPTIONS: Array<CondOption> = [
  new CondOption('at_home', 0, '停泊家中'),
  new CondOption('away_from_home', 0, '车辆离家'),
  new CondOption('locked', 0, '已落锁'),
  new CondOption('plugged', 0, '已插枪'),
  new CondOption('in_valley', 0, '谷电时段'),
  new CondOption('evening_window', 0, '18:00–23:30'),
  new CondOption('outside_temp_below', 8, '车外 ≤ 8°C'),
  new CondOption('cabin_temp_above', 36, '座舱 ≥ 36°C'),
  new CondOption('soc_below', 85, '电量 < 85%')
];

@Component
export struct AutomationTab {
  @Prop @Watch('onAutomationsChange') automations: Array<AutomationRule> = [];
  @Prop automationRuns: Array<AutomationRun> = [];
  @Prop snapshot: SnapshotData = new SnapshotData();
  @Prop busyAction: boolean = false;
  @Prop isWideLayout: boolean = false;
  @Prop foldRevealProgress: number = 1.0;
  @Prop foldCreaseWidthVp: number = 20;
  @Prop isDark: boolean = true;
  @Prop @Watch('onModeChange') demoMode: boolean = false;
  @Prop topInsetVp: number = 90;
  @Prop bottomInsetVp: number = 120;

  onToggleRule: (ruleId: string, enabled: boolean) => void = (_id: string, _en: boolean) => {};
  onRunRule: (rule: AutomationRule, dryRun: boolean) => void = (_r: AutomationRule, _d: boolean) => {};
  onSaveRule: (rule: AutomationRule, isCreate: boolean) => void = (_r: AutomationRule, _c: boolean) => {};
  onDeleteRule: (ruleId: string) => void = (_id: string) => {};

  @State private editorOpen: boolean = false;
  @State private editorIsNew: boolean = false;
  @State private editId: string = '';
  @State private editName: string = '';
  @State private editDesc: string = '';
  @State private editCategory: string = 'linkage';
  @State private editEnabled: boolean = false;
  @State private editTrigKind: string = 'schedule';
  @State private editTrigTime: string = '07:40';
  @State private editTrigWeekdays: Array<number> = [1, 2, 3, 4, 5];
  @State private editTrigZone: string = 'away';
  @State private editTrigTemp: number = 8;
  @State private editTrigSoc: number = 30;
  @State private editCooldown: number = 1800;
  @State private editCondKinds: Array<string> = [];
  @State private editCondOutTemp: number = 8;
  @State private editCondCabTemp: number = 36;
  @State private editCondSoc: number = 85;
  @State private editActionKeys: Array<string> = ['prepare_on'];
  @State private editorHasUnsupportedFields: boolean = false;
  @State private confirmRunRule: AutomationRule | undefined = undefined;
  private originalRule: AutomationRule | undefined = undefined;
  private initializedEditor: boolean = false;

  aboutToAppear(): void {
    if (!this.initializedEditor && this.automations.length > 0) {
      this.loadRuleIntoEditor(this.automations[0], false);
      this.initializedEditor = true;
    }
  }

  private resetEditorForCurrentMode(): void {
    this.editorOpen = false;
    this.confirmRunRule = undefined;
    if (this.automations.length > 0) {
      this.loadRuleIntoEditor(this.automations[0], false);
      this.initializedEditor = true;
      return;
    }
    this.editorIsNew = true;
    this.editId = '';
    this.editName = '';
    this.editDesc = '';
    this.editCategory = 'linkage';
    this.editEnabled = false;
    this.editTrigKind = 'schedule';
    this.editTrigTime = '07:40';
    this.editTrigWeekdays = [1, 2, 3, 4, 5];
    this.editTrigZone = 'away';
    this.editTrigTemp = 8;
    this.editTrigSoc = 30;
    this.editCooldown = 1800;
    this.editCondKinds = [];
    this.editCondOutTemp = 8;
    this.editCondCabTemp = 36;
    this.editCondSoc = 85;
    this.editActionKeys = ['prepare_on'];
    this.editorHasUnsupportedFields = false;
    this.originalRule = undefined;
    this.initializedEditor = false;
  }

  private onModeChange(): void {
    this.resetEditorForCurrentMode();
  }

  private onAutomationsChange(): void {
    if (this.confirmRunRule !== undefined) {
      const targetId = this.confirmRunRule.id;
      if (!this.automations.some((r: AutomationRule) => r.id === targetId)) {
        this.confirmRunRule = undefined;
      }
    }
    if (!this.initializedEditor && this.automations.length > 0) {
      this.loadRuleIntoEditor(this.automations[0], false);
      this.initializedEditor = true;
      return;
    }
    if (!this.editorIsNew && this.editId.length > 0 && !this.automations.some((r: AutomationRule) => r.id === this.editId)) {
      this.resetEditorForCurrentMode();
    }
  }

  private pal(): ThemePalette {
    return getPalette(this.isDark);
  }

  private startNewRule(): void {
    this.editorIsNew = true;
    this.editId = '';
    this.editName = '自定义智能联动';
    this.editDesc = '自定义触发条件与车家安全动作';
    this.editCategory = 'linkage';
    this.editEnabled = false;
    this.editTrigKind = 'schedule';
    this.editTrigTime = '08:00';
    this.editTrigWeekdays = [1, 2, 3, 4, 5];
    this.editTrigZone = 'home';
    this.editTrigTemp = 8;
    this.editTrigSoc = 30;
    this.editCooldown = 1800;
    this.editCondKinds = ['at_home'];
    this.editCondOutTemp = 8;
    this.editCondCabTemp = 36;
    this.editCondSoc = 85;
    this.editActionKeys = ['prepare_on'];
    this.editorHasUnsupportedFields = false;
    this.originalRule = undefined;
    this.editorOpen = true;
  }

  private loadRuleIntoEditor(r: AutomationRule, openModal: boolean): void {
    this.editorIsNew = false;
    this.editId = r.id;
    this.editName = r.name;
    this.editDesc = r.description;
    this.editCategory = r.category.length > 0 ? r.category : 'linkage';
    this.editEnabled = r.enabled;
    this.editTrigKind = r.trigger.kind.length > 0 ? r.trigger.kind : 'manual';
    this.editTrigTime = r.trigger.timeHhmm.length > 0 ? r.trigger.timeHhmm : '07:40';
    this.editTrigWeekdays = r.trigger.weekdays.slice();
    this.editTrigZone = r.trigger.zone === 'home' ? 'home' : 'away';
    this.editTrigTemp = r.trigger.thresholdC !== 0 ? r.trigger.thresholdC : (this.editTrigKind === 'temp_above' ? 36 : 8);
    this.editTrigSoc = r.trigger.socPct > 0 ? r.trigger.socPct : 30;
    this.editCooldown = r.cooldownSec > 0 ? r.cooldownSec : 1800;
    this.editCondOutTemp = 8;
    this.editCondCabTemp = 36;
    this.editCondSoc = 85;

    this.originalRule = r;
    const supportedTrigKinds: Array<string> = [
      'schedule',
      'tou_valley',
      'geofence',
      'temp_below',
      'temp_above',
      'charger_plugged',
      'vehicle_soc_below',
      'manual'
    ];
    let unsupported = supportedTrigKinds.indexOf(this.editTrigKind) < 0;

    const cKinds: Array<string> = [];
    for (let i = 0; i < r.conditions.length; i++) {
      const c = r.conditions[i];
      if (!CONDITION_OPTIONS.some((opt: CondOption) => opt.kind === c.kind)) {
        unsupported = true;
      }
      cKinds.push(c.kind);
      if (c.kind === 'outside_temp_below') {
        this.editCondOutTemp = c.value;
      } else if (c.kind === 'cabin_temp_above' && c.value !== 0) {
        this.editCondCabTemp = c.value;
      } else if (c.kind === 'soc_below' && c.value > 0) {
        this.editCondSoc = c.value;
      }
    }
    this.editCondKinds = cKinds;

    const aKeys: Array<string> = [];
    for (let i = 0; i < r.actions.length; i++) {
      const act = r.actions[i];
      let matched = false;
      for (let j = 0; j < SAFE_ACTION_OPTIONS.length; j++) {
        const opt = SAFE_ACTION_OPTIONS[j];
        if (opt.resourceId === act.resourceId && opt.actionId === act.actionId) {
          aKeys.push(opt.key);
          matched = true;
          break;
        }
      }
      if (!matched) {
        unsupported = true;
      }
    }
    if (r.actions.length === 0) {
      unsupported = true;
    }
    this.editorHasUnsupportedFields = unsupported;
    this.editActionKeys = aKeys;
    if (openModal) {
      this.editorOpen = true;
    }
  }

  private buildRuleFromEditor(): AutomationRule {
    const r = new AutomationRule();
    r.id = this.editId;
    r.name = this.editName.trim().length > 0 ? this.editName.trim() : '自定义规则';
    r.description = this.editDesc.trim();
    r.category = this.editCategory;
    r.enabled = this.editEnabled;
    r.cooldownSec = this.editCooldown;

    const t = new AutomationTrigger();
    t.kind = this.editTrigKind;
    t.timeHhmm = this.editTrigTime;
    if (this.editTrigKind === 'schedule') {
      t.weekdays = this.editTrigWeekdays.slice();
    }
    t.zone = this.editTrigZone;
    t.thresholdC = this.editTrigTemp;
    t.socPct = this.editTrigSoc;
    r.trigger = t;

    const conds: Array<AutomationCondition> = [];
    for (let i = 0; i < this.editCondKinds.length; i++) {
      const k = this.editCondKinds[i];
      for (let j = 0; j < CONDITION_OPTIONS.length; j++) {
        if (CONDITION_OPTIONS[j].kind === k) {
          const c = new AutomationCondition();
          c.kind = k;
          if (k === 'outside_temp_below') {
            c.value = this.editCondOutTemp;
          } else if (k === 'cabin_temp_above') {
            c.value = this.editCondCabTemp;
          } else if (k === 'soc_below') {
            c.value = this.editCondSoc;
          } else if (!this.editorIsNew && this.originalRule !== undefined) {
            const origCond = this.originalRule.conditions.find((oc: AutomationCondition) => oc.kind === k);
            c.value = origCond !== undefined ? origCond.value : CONDITION_OPTIONS[j].value;
          } else {
            c.value = CONDITION_OPTIONS[j].value;
          }
          conds.push(c);
          break;
        }
      }
    }
    r.conditions = conds;

    const acts: Array<AutomationAction> = [];
    const usedOrigActionIdx: Array<number> = [];
    for (let i = 0; i < this.editActionKeys.length; i++) {
      const k = this.editActionKeys[i];
      for (let j = 0; j < SAFE_ACTION_OPTIONS.length; j++) {
        const opt = SAFE_ACTION_OPTIONS[j];
        if (opt.key === k) {
          const a = new AutomationAction();
          a.resourceId = opt.resourceId;
          a.actionId = opt.actionId;
          let matchedOrig: AutomationAction | undefined = undefined;
          if (!this.editorIsNew && this.originalRule !== undefined) {
            for (let m = 0; m < this.originalRule.actions.length; m++) {
              if (usedOrigActionIdx.indexOf(m) >= 0) {
                continue;
              }
              const origAct = this.originalRule.actions[m];
              if (origAct.resourceId === opt.resourceId && origAct.actionId === opt.actionId) {
                matchedOrig = origAct;
                usedOrigActionIdx.push(m);
                break;
              }
            }
          }
          a.paramsJson = matchedOrig !== undefined && matchedOrig.paramsJson.length > 0 ? matchedOrig.paramsJson : opt.paramsJson;
          a.label = matchedOrig !== undefined && matchedOrig.label.length > 0 ? matchedOrig.label : opt.label;
          acts.push(a);
          break;
        }
      }
    }
    r.actions = acts;
    return r;
  }

  private toggleCondKind(kind: string): void {
    const idx = this.editCondKinds.indexOf(kind);
    const next = this.editCondKinds.slice();
    if (idx >= 0) {
      next.splice(idx, 1);
    } else if (next.length < 4) {
      next.push(kind);
    }
    this.editCondKinds = next;
  }

  private toggleActionKey(key: string): void {
    const idx = this.editActionKeys.indexOf(key);
    const next = this.editActionKeys.slice();
    if (idx >= 0) {
      if (next.length > 1) {
        next.splice(idx, 1);
      }
    } else if (next.length < 4) {
      next.push(key);
    }
    this.editActionKeys = next;
  }

  private toggleWeekday(day: number): void {
    const idx = this.editTrigWeekdays.indexOf(day);
    const next = this.editTrigWeekdays.slice();
    if (idx >= 0) {
      next.splice(idx, 1);
    } else {
      next.push(day);
      next.sort((a: number, b: number) => a - b);
    }
    this.editTrigWeekdays = next;
  }

  private openTimePicker(): void {
    const parts = this.editTrigTime.split(':');
    const h = parts.length === 2 ? (Number.parseInt(parts[0], 10) || 7) : 7;
    const m = parts.length === 2 ? (Number.parseInt(parts[1], 10) || 40) : 40;
    const initDate = new Date(2026, 0, 1, Math.max(0, Math.min(23, h)), Math.max(0, Math.min(59, m)));
    TimePickerDialog.show({
      selected: initDate,
      useMilitaryTime: true,
      onAccept: (val: TimePickerResult) => {
        const hh = `${val.hour}`.padStart(2, '0');
        const mm = `${val.minute}`.padStart(2, '0');
        this.editTrigTime = `${hh}:${mm}`;
      }
    });
  }

  private weekdaysShort(days: Array<number>): string {
    if (days.length === 0 || days.length >= 7) {
      return '每天';
    }
    const sorted = days.slice().sort((a: number, b: number) => a - b);
    if (sorted.length === 5 && sorted[0] === 1 && sorted[1] === 2 && sorted[2] === 3 && sorted[3] === 4 && sorted[4] === 5) {
      return '工作日';
    }
    if (sorted.length === 2 && sorted[0] === 0 && sorted[1] === 6) {
      return '周末';
    }
    const names = ['日', '一', '二', '三', '四', '五', '六'];
    const labels: Array<string> = [];
    for (let i = 0; i < sorted.length; i++) {
      const d = sorted[i];
      if (d >= 0 && d <= 6) {
        labels.push(names[d]);
      }
    }
    return `周${labels.join('·')}`;
  }

  private triggerText(t: AutomationTrigger): string {
    if (t.kind === 'schedule') return `${this.weekdaysShort(t.weekdays)} ${t.timeHhmm}`;
    if (t.kind === 'tou_valley') return '22:00 转谷电';
    if (t.kind === 'geofence') return t.zone === 'home' ? '定位回到家中' : '定位离开家中';
    if (t.kind === 'temp_below') return `车外 ≤ ${Math.round(t.thresholdC)}°C`;
    if (t.kind === 'temp_above') return `座舱 ≥ ${Math.round(t.thresholdC)}°C`;
    if (t.kind === 'charger_plugged') return '检测到插枪';
    if (t.kind === 'vehicle_soc_below') return `电量 ≤ ${Math.round(t.socPct)}%`;
    return '仅手动触发';
  }

  private conditionsSummary(conds: Array<AutomationCondition>): string {
    if (conds.length === 0) {
      return '无附加条件';
    }
    const parts: Array<string> = [];
    for (let i = 0; i < conds.length; i++) {
      const c = conds[i];
      if (c.kind === 'outside_temp_below') {
        parts.push(`车外 ≤ ${Math.round(c.value)}°C`);
        continue;
      }
      if (c.kind === 'outside_temp_above') {
        parts.push(`车外 ≥ ${Math.round(c.value)}°C`);
        continue;
      }
      if (c.kind === 'cabin_temp_above') {
        parts.push(`座舱 ≥ ${Math.round(c.value)}°C`);
        continue;
      }
      if (c.kind === 'cabin_temp_below') {
        parts.push(`座舱 ≤ ${Math.round(c.value)}°C`);
        continue;
      }
      if (c.kind === 'soc_below') {
        parts.push(`电量 < ${Math.round(c.value)}%`);
        continue;
      }
      if (c.kind === 'soc_above') {
        parts.push(`电量 > ${Math.round(c.value)}%`);
        continue;
      }
      let lbl = c.kind;
      for (let j = 0; j < CONDITION_OPTIONS.length; j++) {
        if (CONDITION_OPTIONS[j].kind === c.kind) {
          lbl = CONDITION_OPTIONS[j].label;
          break;
        }
      }
      parts.push(lbl);
    }
    return parts.join(' & ');
  }

  private actionsSummary(acts: Array<AutomationAction>): string {
    const parts: Array<string> = [];
    for (let i = 0; i < acts.length; i++) {
      parts.push(acts[i].label.length > 0 ? acts[i].label : acts[i].actionId);
    }
    return parts.join(' + ');
  }

  private hasVehicleAction(r: AutomationRule): boolean {
    for (let i = 0; i < r.actions.length; i++) {
      if (r.actions[i].resourceId === 'vehicle.primary') {
        return true;
      }
    }
    return false;
  }

  private triggerSymbol(kind: string): Resource {
    if (kind === 'schedule') return $r('sys.symbol.clock_fill');
    if (kind === 'tou_valley' || kind === 'charger_plugged') return $r('sys.symbol.bolt_fill');
    if (kind === 'geofence') return $r('sys.symbol.location_north_up_right_fill');
    if (kind === 'temp_below') return $r('sys.symbol.snowflake');
    if (kind === 'temp_above') return $r('sys.symbol.flame_fill');
    return $r('sys.symbol.wand_and_stars');
  }

  private formatTs(ts: number): string {
    if (ts <= 0) {
      return '尚未执行';
    }
    const d = new Date(ts * 1000);
    const bjH = d.getHours().toString().padStart(2, '0');
    const bjM = d.getMinutes().toString().padStart(2, '0');
    return `${bjH}:${bjM}`;
  }

  private findPresetOrFallback(id: string): AutomationRule | undefined {
    for (let i = 0; i < this.automations.length; i++) {
      if (this.automations[i].id === id) {
        return this.automations[i];
      }
    }
    return undefined;
  }

  @Builder
  private buildQuickScenesRow() {
    Column({ space: 8 }) {
      Row() {
        Text('一键场景速联')
          .fontSize(13.5)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.pal().inkPrimary)
        Blank()
        Text(this.snapshot.vehicle.hasOutsideTemp ? `车外 ${this.snapshot.vehicle.outsideTempC.toFixed(1)}°C · ${this.snapshot.vehicle.home ? '在家' : '外出'}` : '车家联动就绪')
          .fontSize(11)
          .fontColor(this.pal().inkSecondary)
      }
      .width('100%')

      Row({ space: 8 }) {
        this.buildScenePill('冬季备车', $r('sys.symbol.thermometer'), this.pal().accent, 'preset_winter_commute')
        this.buildScenePill('谷电补能', $r('sys.symbol.bolt_fill'), this.pal().teal, 'preset_valley_charge')
        this.buildScenePill('离家哨兵', $r('sys.symbol.lock_shield_fill'), this.pal().amber, 'preset_away_sentry')
        this.buildScenePill('到家迎宾', $r('sys.symbol.house_fill'), this.pal().teal, 'preset_home_welcome')
      }
      .width('100%')
    }
    .width('100%')
    .padding(14)
    .borderRadius(20)
    .backgroundColor(this.pal().cardFill)
    .border({
      width: { top: 0.8, left: 0.5, right: 0.5, bottom: 0.5 },
      color: { top: this.pal().glassRimTop, left: this.pal().border, right: this.pal().border, bottom: this.pal().glassRimBottom }
    })
    .shadow({ radius: 8, color: this.pal().cardShadow, offsetY: 2 })
  }

  @Builder
  private buildScenePill(label: string, sym: Resource, accentColor: string, ruleId: string) {
    Column({ space: 5 }) {
      Column() {
        SymbolGlyph(sym)
          .fontSize(17)
          .fontColor([accentColor])
      }
      .width(36)
      .height(36)
      .borderRadius(18)
      .backgroundColor(this.pal().glassInnerPillBg)
      .justifyContent(FlexAlign.Center)

      Text(label)
        .fontSize(11)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.pal().inkPrimary)
        .maxLines(1)
    }
    .layoutWeight(1)
    .padding({ top: 6, bottom: 6 })
    .borderRadius(14)
    .backgroundColor(this.pal().glassInnerPillBg)
    .opacity(this.findPresetOrFallback(ruleId) !== undefined ? 1.0 : 0.45)
    .onClick(() => {
      const r = this.findPresetOrFallback(ruleId);
      if (r !== undefined) {
        DomikiaStore.getInstance().triggerHaptic(14);
        this.loadRuleIntoEditor(r, false);
        this.confirmRunRule = r;
      }
    })
  }

  @Builder
  private buildRuleCard(rule: AutomationRule) {
    Column({ space: 10 }) {
      Row({ space: 10 }) {
        Column() {
          SymbolGlyph(this.triggerSymbol(rule.trigger.kind))
            .fontSize(16)
            .fontColor([rule.enabled ? this.pal().teal : this.pal().inkMuted])
        }
        .width(34)
        .height(34)
        .borderRadius(17)
        .backgroundColor(rule.enabled ? this.pal().tealDim : this.pal().glassInnerPillBg)
        .justifyContent(FlexAlign.Center)

        Column({ space: 2 }) {
          Text(rule.name)
            .fontSize(14.5)
            .fontWeight(FontWeight.Bold)
            .fontColor(this.pal().inkPrimary)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        Toggle({ type: ToggleType.Switch, isOn: rule.enabled })
          .selectedColor(this.pal().teal)
          .onChange((isOn: boolean) => {
            if (isOn !== rule.enabled) {
              this.onToggleRule(rule.id, isOn);
            }
          })
      }
      .width('100%')

      // Flow chips: WHEN -> IF -> THEN
      Row({ space: 5 }) {
        Text(`当 ${this.triggerText(rule.trigger)}`)
          .fontSize(10.5)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.pal().accent)
          .padding({ left: 7, right: 7, top: 3, bottom: 3 })
          .borderRadius(8)
          .backgroundColor(this.pal().accentDim)
          .maxLines(1)

        Text('→')
          .fontSize(10.5)
          .fontColor(this.pal().inkMuted)

        Text(this.actionsSummary(rule.actions))
          .fontSize(10.5)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.pal().teal)
          .padding({ left: 7, right: 7, top: 3, bottom: 3 })
          .borderRadius(8)
          .backgroundColor(this.pal().tealDim)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
      }
      .width('100%')

      if (rule.conditions.length > 0) {
        Text(`前置条件：${this.conditionsSummary(rule.conditions)}`)
          .fontSize(10.5)
          .fontColor(this.pal().inkMuted)
          .width('100%')
      }

      Row({ space: 6 }) {
        if (this.hasVehicleAction(rule)) {
          Row({ space: 3 }) {
            SymbolGlyph($r('sys.symbol.lock_shield_fill'))
              .fontSize(11)
              .fontColor([rule.enabled ? this.pal().teal : this.pal().inkMuted])
            Text('驻车互锁')
              .fontSize(10)
              .fontColor(rule.enabled ? this.pal().teal : this.pal().inkMuted)
          }
          .padding({ left: 6, right: 6, top: 2, bottom: 2 })
          .borderRadius(7)
          .backgroundColor(rule.enabled ? this.pal().tealDim : this.pal().glassInnerPillBg)
        }

        Text(rule.lastTriggeredAt > 0 ? `上次 ${this.formatTs(rule.lastTriggeredAt)}` : (rule.lastMessage.length > 0 ? rule.lastMessage : '待命'))
          .fontSize(10.5)
          .fontColor(this.pal().inkMuted)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)

        Button('编辑')
          .height(26)
          .fontSize(11)
          .padding({ left: 9, right: 9 })
          .fontColor(this.pal().inkPrimary)
          .backgroundColor(this.pal().glassInnerPillBg)
          .borderRadius(9)
          .onClick(() => {
            this.loadRuleIntoEditor(rule, !this.isWideLayout);
          })

        Button('演练')
          .height(26)
          .fontSize(11)
          .padding({ left: 9, right: 9 })
          .fontColor(this.pal().inkSecondary)
          .backgroundColor(this.pal().glassInnerPillBg)
          .borderRadius(9)
          .enabled(!this.busyAction)
          .onClick(() => {
            this.onRunRule(rule, true);
          })

        Button('执行')
          .height(26)
          .fontSize(11)
          .fontWeight(FontWeight.Medium)
          .padding({ left: 9, right: 9 })
          .fontColor(this.pal().teal)
          .backgroundColor(this.pal().tealDim)
          .border({ width: 0.5, color: this.pal().teal })
          .borderRadius(9)
          .enabled(!this.busyAction)
          .onClick(() => {
            this.confirmRunRule = rule;
          })
      }
      .width('100%')
    }
    .width('100%')
    .padding(15)
    .borderRadius(20)
    .backgroundColor(this.pal().cardFill)
    .border({
      width: { top: 0.8, left: 0.5, right: 0.5, bottom: 0.5 },
      color: {
        top: (!this.editorIsNew && this.editId === rule.id && this.isWideLayout) ? this.pal().teal : this.pal().glassRimTop,
        left: (!this.editorIsNew && this.editId === rule.id && this.isWideLayout) ? this.pal().teal : this.pal().border,
        right: (!this.editorIsNew && this.editId === rule.id && this.isWideLayout) ? this.pal().teal : this.pal().border,
        bottom: (!this.editorIsNew && this.editId === rule.id && this.isWideLayout) ? this.pal().teal : this.pal().glassRimBottom
      }
    })
    .shadow({ radius: 8, color: this.pal().cardShadow, offsetY: 2 })
  }

  @Builder
  private buildRuleBuilderCard(showCloseBtn: boolean) {
    Column({ space: 12 }) {
      Row() {
        Column({ space: 2 }) {
          Text(this.editorIsNew ? '新建自动化编排' : '规则编排器')
            .fontSize(15.5)
            .fontWeight(FontWeight.Bold)
            .fontColor(this.pal().inkPrimary)
          Text('触发器 → 安全前置条件 → 允许动作')
            .fontSize(11)
            .fontColor(this.pal().inkMuted)
        }
        .alignItems(HorizontalAlign.Start)

        Blank()

        if (showCloseBtn) {
          Button('收起')
            .height(28)
            .fontSize(11.5)
            .fontColor(this.pal().inkSecondary)
            .backgroundColor(this.pal().glassInnerPillBg)
            .borderRadius(10)
            .onClick(() => {
              this.editorOpen = false;
            })
        } else {
          Button('+ 新规则')
            .height(28)
            .fontSize(11.5)
            .fontColor('#FFFFFF')
            .backgroundColor(this.pal().accent)
            .borderRadius(10)
            .onClick(() => {
              this.startNewRule();
            })
        }
      }
      .width('100%')

      TextInput({ text: this.editName, placeholder: '输入规则名称（如：下班前自动预热）' })
        .height(38)
        .fontSize(13)
        .fontColor(this.pal().inkPrimary)
        .backgroundColor(this.pal().glassInnerPillBg)
        .borderRadius(12)
        .padding({ left: 12, right: 12 })
        .onChange((v: string) => {
          this.editName = v;
        })

      // WHEN Trigger
      Column({ space: 6 }) {
        Text('WHEN · 触发条件')
          .fontSize(11.5)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.pal().accent)

        Flex({ wrap: FlexWrap.Wrap, space: { main: { value: 6, unit: 1 }, cross: { value: 6, unit: 1 } } }) {
          ForEach(
            ['schedule', 'tou_valley', 'geofence', 'temp_below', 'temp_above', 'charger_plugged', 'vehicle_soc_below', 'manual'],
            (kind: string) => {
              Button(
                kind === 'schedule' ? '定时'
                  : (kind === 'tou_valley' ? '22:00谷电'
                    : (kind === 'geofence' ? '围栏位置'
                      : (kind === 'temp_below' ? '低温阈值'
                        : (kind === 'temp_above' ? '高温阈值'
                          : (kind === 'charger_plugged' ? '插枪'
                            : (kind === 'vehicle_soc_below' ? '低电量' : '仅手动'))))))
              )
                .height(28)
                .fontSize(11)
                .padding({ left: 10, right: 10 })
                .fontColor(this.editTrigKind === kind ? '#FFFFFF' : this.pal().inkSecondary)
                .backgroundColor(this.editTrigKind === kind ? this.pal().accent : this.pal().glassInnerPillBg)
                .borderRadius(10)
                .onClick(() => {
                  this.editTrigKind = kind;
                })
            },
            (kind: string) => `tk_${kind}`
          )
        }

        if (this.editTrigKind === 'schedule') {
          Column({ space: 6 }) {
            Row({ space: 8 }) {
              Text('触发时间')
                .fontSize(11.5)
                .fontColor(this.pal().inkSecondary)
              Blank()
              Button(`${this.editTrigTime}  修改`)
                .height(28)
                .fontSize(12)
                .fontWeight(FontWeight.Bold)
                .padding({ left: 12, right: 12 })
                .fontColor(this.pal().teal)
                .backgroundColor(this.pal().tealDim)
                .border({ width: 0.5, color: this.pal().teal })
                .borderRadius(10)
                .onClick(() => {
                  this.openTimePicker();
                })
            }
            .width('100%')

            Row({ space: 6 }) {
              ForEach(['07:40', '08:00', '18:00', '22:00'], (tm: string) => {
                Button(tm)
                  .layoutWeight(1)
                  .height(28)
                  .fontSize(11)
                  .fontColor(this.editTrigTime === tm ? '#FFFFFF' : this.pal().inkPrimary)
                  .backgroundColor(this.editTrigTime === tm ? this.pal().teal : this.pal().glassInnerPillBg)
                  .borderRadius(9)
                  .onClick(() => {
                    this.editTrigTime = tm;
                  })
              }, (tm: string) => `tm_${tm}`)
            }
            .width('100%')

            Row({ space: 4 }) {
              ForEach([1, 2, 3, 4, 5, 6, 0], (d: number) => {
                Button(['日', '一', '二', '三', '四', '五', '六'][d])
                  .layoutWeight(1)
                  .height(26)
                  .fontSize(10.5)
                  .padding(0)
                  .fontColor(this.editTrigWeekdays.indexOf(d) >= 0 ? '#FFFFFF' : this.pal().inkSecondary)
                  .backgroundColor(this.editTrigWeekdays.indexOf(d) >= 0 ? this.pal().accent : this.pal().glassInnerPillBg)
                  .borderRadius(8)
                  .onClick(() => {
                    this.toggleWeekday(d);
                  })
              }, (d: number) => `wd_${d}`)
              Button('每天')
                .width(42)
                .height(26)
                .fontSize(10.5)
                .padding(0)
                .fontColor(this.editTrigWeekdays.length === 0 ? '#FFFFFF' : this.pal().inkSecondary)
                .backgroundColor(this.editTrigWeekdays.length === 0 ? this.pal().teal : this.pal().glassInnerPillBg)
                .borderRadius(8)
                .onClick(() => {
                  this.editTrigWeekdays = [];
                })
            }
            .width('100%')
          }
          .width('100%')
        } else if (this.editTrigKind === 'geofence') {
          Row({ space: 8 }) {
            Button('回到家中围栏')
              .layoutWeight(1)
              .height(28)
              .fontSize(11)
              .fontColor(this.editTrigZone === 'home' ? '#FFFFFF' : this.pal().inkPrimary)
              .backgroundColor(this.editTrigZone === 'home' ? this.pal().teal : this.pal().glassInnerPillBg)
              .borderRadius(9)
              .onClick(() => {
                this.editTrigZone = 'home';
              })
            Button('离开家庭围栏')
              .layoutWeight(1)
              .height(28)
              .fontSize(11)
              .fontColor(this.editTrigZone === 'away' ? '#FFFFFF' : this.pal().inkPrimary)
              .backgroundColor(this.editTrigZone === 'away' ? this.pal().amber : this.pal().glassInnerPillBg)
              .borderRadius(9)
              .onClick(() => {
                this.editTrigZone = 'away';
              })
          }
          .width('100%')
        } else if (this.editTrigKind === 'temp_below' || this.editTrigKind === 'temp_above') {
          Column({ space: 6 }) {
            Row({ space: 8 }) {
              Text(this.editTrigKind === 'temp_below' ? '车外降温至' : '座舱升温至')
                .fontSize(11.5)
                .fontColor(this.pal().inkSecondary)
              Blank()
              Button('−')
                .width(30)
                .height(26)
                .fontSize(14)
                .padding(0)
                .fontColor(this.pal().inkPrimary)
                .backgroundColor(this.pal().glassInnerPillBg)
                .borderRadius(8)
                .onClick(() => {
                  this.editTrigTemp = Math.max(-20, this.editTrigTemp - 1);
                })
              Text(`${Math.round(this.editTrigTemp)}°C`)
                .fontSize(13)
                .fontWeight(FontWeight.Bold)
                .fontColor(this.pal().amber)
                .fontFeature("'tnum' 1")
                .width(46)
                .textAlign(TextAlign.Center)
              Button('+')
                .width(30)
                .height(26)
                .fontSize(14)
                .padding(0)
                .fontColor(this.pal().inkPrimary)
                .backgroundColor(this.pal().glassInnerPillBg)
                .borderRadius(8)
                .onClick(() => {
                  this.editTrigTemp = Math.min(55, this.editTrigTemp + 1);
                })
            }
            .width('100%')

            Row({ space: 6 }) {
              ForEach(
                this.editTrigKind === 'temp_below' ? [0, 5, 8, 12] : [30, 34, 36, 40],
                (thr: number) => {
                  Button(`${thr}°C`)
                    .layoutWeight(1)
                    .height(28)
                    .fontSize(11)
                    .fontColor(this.editTrigTemp === thr ? '#FFFFFF' : this.pal().inkPrimary)
                    .backgroundColor(this.editTrigTemp === thr ? this.pal().amber : this.pal().glassInnerPillBg)
                    .borderRadius(9)
                    .onClick(() => {
                      this.editTrigTemp = thr;
                    })
                },
                (thr: number) => `tt_${thr}`
              )
            }
            .width('100%')
          }
          .width('100%')
        } else if (this.editTrigKind === 'vehicle_soc_below') {
          Column({ space: 6 }) {
            Row({ space: 8 }) {
              Text('电量触发线')
                .fontSize(11.5)
                .fontColor(this.pal().inkSecondary)
              Blank()
              Button('−5%')
                .width(40)
                .height(26)
                .fontSize(11)
                .padding(0)
                .fontColor(this.pal().inkPrimary)
                .backgroundColor(this.pal().glassInnerPillBg)
                .borderRadius(8)
                .onClick(() => {
                  this.editTrigSoc = Math.max(10, this.editTrigSoc - 5);
                })
              Text(`≤ ${Math.round(this.editTrigSoc)}%`)
                .fontSize(13)
                .fontWeight(FontWeight.Bold)
                .fontColor(this.pal().teal)
                .fontFeature("'tnum' 1")
                .width(52)
                .textAlign(TextAlign.Center)
              Button('+5%')
                .width(40)
                .height(26)
                .fontSize(11)
                .padding(0)
                .fontColor(this.pal().inkPrimary)
                .backgroundColor(this.pal().glassInnerPillBg)
                .borderRadius(8)
                .onClick(() => {
                  this.editTrigSoc = Math.min(95, this.editTrigSoc + 5);
                })
            }
            .width('100%')

            Row({ space: 6 }) {
              ForEach([20, 30, 50, 80], (soc: number) => {
                Button(`≤${soc}%`)
                  .layoutWeight(1)
                  .height(28)
                  .fontSize(11)
                  .fontColor(this.editTrigSoc === soc ? '#FFFFFF' : this.pal().inkPrimary)
                  .backgroundColor(this.editTrigSoc === soc ? this.pal().teal : this.pal().glassInnerPillBg)
                  .borderRadius(9)
                  .onClick(() => {
                    this.editTrigSoc = soc;
                  })
              }, (soc: number) => `ts_${soc}`)
            }
            .width('100%')
          }
          .width('100%')
        }
      }
      .width('100%')

      // IF Conditions
      Column({ space: 6 }) {
        Text('IF · 叠加限制条件（可多选）')
          .fontSize(11.5)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.pal().inkSecondary)

        Flex({ wrap: FlexWrap.Wrap, space: { main: { value: 6, unit: 1 }, cross: { value: 6, unit: 1 } } }) {
          ForEach(CONDITION_OPTIONS, (opt: CondOption) => {
            Button(
              opt.kind === 'outside_temp_below'
                ? `车外 ≤ ${Math.round(this.editCondOutTemp)}°C`
                : (opt.kind === 'cabin_temp_above'
                  ? `座舱 ≥ ${Math.round(this.editCondCabTemp)}°C`
                  : (opt.kind === 'soc_below' ? `电量 < ${Math.round(this.editCondSoc)}%` : opt.label))
            )
              .height(27)
              .fontSize(10.5)
              .padding({ left: 9, right: 9 })
              .fontColor(this.editCondKinds.indexOf(opt.kind) >= 0 ? '#FFFFFF' : this.pal().inkSecondary)
              .backgroundColor(this.editCondKinds.indexOf(opt.kind) >= 0 ? this.pal().accent : this.pal().glassInnerPillBg)
              .borderRadius(9)
              .onClick(() => {
                this.toggleCondKind(opt.kind);
              })
          }, (opt: CondOption) => `co_${opt.kind}_${this.editCondOutTemp}_${this.editCondCabTemp}_${this.editCondSoc}`)
        }

        if (this.editCondKinds.indexOf('outside_temp_below') >= 0) {
          Row({ space: 6 }) {
            Text('车外低温门槛').fontSize(11).fontColor(this.pal().inkSecondary)
            Blank()
            Button('−').width(28).height(24).fontSize(13).padding(0)
              .fontColor(this.pal().inkPrimary).backgroundColor(this.pal().glassInnerPillBg).borderRadius(7)
              .onClick(() => { this.editCondOutTemp = Math.max(-20, this.editCondOutTemp - 1); })
            Text(`≤ ${Math.round(this.editCondOutTemp)}°C`).fontSize(11.5).fontWeight(FontWeight.Bold).fontColor(this.pal().accent).width(50).textAlign(TextAlign.Center)
            Button('+').width(28).height(24).fontSize(13).padding(0)
              .fontColor(this.pal().inkPrimary).backgroundColor(this.pal().glassInnerPillBg).borderRadius(7)
              .onClick(() => { this.editCondOutTemp = Math.min(35, this.editCondOutTemp + 1); })
          }.width('100%')
        }
        if (this.editCondKinds.indexOf('cabin_temp_above') >= 0) {
          Row({ space: 6 }) {
            Text('座舱高温门槛').fontSize(11).fontColor(this.pal().inkSecondary)
            Blank()
            Button('−').width(28).height(24).fontSize(13).padding(0)
              .fontColor(this.pal().inkPrimary).backgroundColor(this.pal().glassInnerPillBg).borderRadius(7)
              .onClick(() => { this.editCondCabTemp = Math.max(20, this.editCondCabTemp - 1); })
            Text(`≥ ${Math.round(this.editCondCabTemp)}°C`).fontSize(11.5).fontWeight(FontWeight.Bold).fontColor(this.pal().amber).width(50).textAlign(TextAlign.Center)
            Button('+').width(28).height(24).fontSize(13).padding(0)
              .fontColor(this.pal().inkPrimary).backgroundColor(this.pal().glassInnerPillBg).borderRadius(7)
              .onClick(() => { this.editCondCabTemp = Math.min(60, this.editCondCabTemp + 1); })
          }.width('100%')
        }
        if (this.editCondKinds.indexOf('soc_below') >= 0) {
          Row({ space: 6 }) {
            Text('电量限制门槛').fontSize(11).fontColor(this.pal().inkSecondary)
            Blank()
            Button('−5%').width(36).height(24).fontSize(10.5).padding(0)
              .fontColor(this.pal().inkPrimary).backgroundColor(this.pal().glassInnerPillBg).borderRadius(7)
              .onClick(() => { this.editCondSoc = Math.max(10, this.editCondSoc - 5); })
            Text(`< ${Math.round(this.editCondSoc)}%`).fontSize(11.5).fontWeight(FontWeight.Bold).fontColor(this.pal().teal).width(50).textAlign(TextAlign.Center)
            Button('+5%').width(36).height(24).fontSize(10.5).padding(0)
              .fontColor(this.pal().inkPrimary).backgroundColor(this.pal().glassInnerPillBg).borderRadius(7)
              .onClick(() => { this.editCondSoc = Math.min(95, this.editCondSoc + 5); })
          }.width('100%')
        }
      }
      .width('100%')

      // THEN Actions
      Column({ space: 6 }) {
        Text('THEN · 执行动作（已验证 L1/L2，自动驻车互锁）')
          .fontSize(11.5)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.pal().teal)

        Flex({ wrap: FlexWrap.Wrap, space: { main: { value: 6, unit: 1 }, cross: { value: 6, unit: 1 } } }) {
          ForEach(SAFE_ACTION_OPTIONS, (opt: ActionOption) => {
            Button(opt.label)
              .height(28)
              .fontSize(11)
              .padding({ left: 9, right: 9 })
              .fontColor(this.editActionKeys.indexOf(opt.key) >= 0 ? '#FFFFFF' : this.pal().inkPrimary)
              .backgroundColor(this.editActionKeys.indexOf(opt.key) >= 0 ? this.pal().teal : this.pal().glassInnerPillBg)
              .borderRadius(9)
              .onClick(() => {
                this.toggleActionKey(opt.key);
              })
          }, (opt: ActionOption) => `ao_${opt.key}`)

          Text('🔒 解锁车门/开窗 (L4 禁)')
            .fontSize(10.5)
            .fontColor(this.pal().inkMuted)
            .padding({ left: 8, right: 8, top: 5, bottom: 5 })
            .borderRadius(9)
            .backgroundColor(this.pal().glassInnerPillBg)
            .opacity(0.55)

          Text('🔒 关哨兵/冷暖箱 (待验)')
            .fontSize(10.5)
            .fontColor(this.pal().inkMuted)
            .padding({ left: 8, right: 8, top: 5, bottom: 5 })
            .borderRadius(9)
            .backgroundColor(this.pal().glassInnerPillBg)
            .opacity(0.55)
        }
      }
      .width('100%')

      if (!this.editorIsNew && this.editorHasUnsupportedFields) {
        Text('此规则包含当前客户端编辑器不支持的高级触发器、条件或动作，已锁定为只读以防止覆盖丢失安全条件。')
          .width('100%')
          .fontSize(11)
          .fontColor(this.pal().coral)
      }

      Row({ space: 8 }) {
        if (!this.editorIsNew && this.editId.length > 0 && !this.editId.startsWith('preset_')) {
          Button('删除')
            .height(34)
            .fontSize(12)
            .fontColor('#FFFFFF')
            .backgroundColor(this.pal().coral)
            .borderRadius(12)
            .onClick(() => {
              this.onDeleteRule(this.editId);
              this.editorOpen = false;
            })
        }

        if (!this.editorIsNew && this.editId.length > 0) {
          Button('演练验证')
            .layoutWeight(1)
            .height(34)
            .fontSize(12)
            .fontColor(this.pal().inkPrimary)
            .backgroundColor(this.pal().glassInnerPillBg)
            .borderRadius(12)
            .enabled(!this.busyAction)
            .onClick(() => {
              if (!this.editorIsNew && this.editorHasUnsupportedFields && this.originalRule !== undefined) {
                this.onRunRule(this.originalRule, true);
                return;
              }
              const built = this.buildRuleFromEditor();
              this.onRunRule(built, true);
            })
        }

        Button(this.editorIsNew ? '创建规则' : '保存规则')
          .layoutWeight(1)
          .height(34)
          .fontSize(12)
          .fontWeight(FontWeight.Bold)
          .fontColor('#FFFFFF')
          .backgroundColor(this.pal().teal)
          .borderRadius(12)
          .enabled(!this.busyAction && (this.editorIsNew || !this.editorHasUnsupportedFields) && this.editActionKeys.length > 0)
          .onClick(() => {
            if ((!this.editorIsNew && this.editorHasUnsupportedFields) || this.editActionKeys.length === 0) {
              return;
            }
            const built = this.buildRuleFromEditor();
            this.onSaveRule(built, this.editorIsNew);
            if (!this.isWideLayout) {
              this.editorOpen = false;
            }
          })
      }
      .width('100%')
    }
    .width('100%')
    .padding(16)
    .borderRadius(20)
    .backgroundColor(this.pal().cardFill)
    .border({
      width: { top: 0.8, left: 0.5, right: 0.5, bottom: 0.5 },
      color: { top: this.pal().glassRimTop, left: this.pal().border, right: this.pal().border, bottom: this.pal().glassRimBottom }
    })
    .shadow({ radius: 8, color: this.pal().cardShadow, offsetY: 2 })
  }

  @Builder
  private buildRunsCard() {
    Column({ space: 8 }) {
      Row() {
        Text('最近执行记录')
          .fontSize(14)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.pal().inkPrimary)
        Blank()
        Text(`${this.automationRuns.length} 条`)
          .fontSize(11)
          .fontColor(this.pal().inkMuted)
      }
      .width('100%')

      if (this.automationRuns.length === 0) {
        Text('暂无触发记录，可点击规则右侧「演练」安全预览条件与驻车互锁状态。')
          .fontSize(11.5)
          .fontColor(this.pal().inkMuted)
          .width('100%')
      } else {
        ForEach(this.automationRuns.slice(0, 6), (run: AutomationRun) => {
          Row({ space: 8 }) {
            Circle()
              .width(6)
              .height(6)
              .fill(run.status === 'failed' ? this.pal().coral : (run.status === 'skipped' ? this.pal().amber : this.pal().teal))
            Column({ space: 1 }) {
              Text(run.ruleName)
                .fontSize(12.5)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.pal().inkPrimary)
              Text(run.summary)
                .fontSize(10.5)
                .fontColor(this.pal().inkSecondary)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)

            Text(this.formatTs(run.executedAt))
              .fontSize(10.5)
              .fontColor(this.pal().inkMuted)
              .fontFeature("'tnum' 1")
          }
          .width('100%')
          .padding({ top: 5, bottom: 5 })
          .border({ width: { bottom: 0.5 }, color: this.pal().border })
        }, (run: AutomationRun) => `run_${run.id}_${run.executedAt}`)
      }
    }
    .width('100%')
    .padding(16)
    .borderRadius(20)
    .backgroundColor(this.pal().cardFill)
    .border({
      width: { top: 0.8, left: 0.5, right: 0.5, bottom: 0.5 },
      color: { top: this.pal().glassRimTop, left: this.pal().border, right: this.pal().border, bottom: this.pal().glassRimBottom }
    })
    .shadow({ radius: 8, color: this.pal().cardShadow, offsetY: 2 })
  }

  build() {
    Stack({ alignContent: Alignment.Bottom }) {
      Scroll() {
        Column({ space: 12 }) {
          if (this.isWideLayout) {
            Row({ space: 0 }) {
              // Left Pane: Quick scenes + Rule List + New CTA
              Column({ space: 12 }) {
                this.buildQuickScenesRow()

                Row() {
                  Text(`智能编排规则 (${this.automations.length})`)
                    .fontSize(14)
                    .fontWeight(FontWeight.Bold)
                    .fontColor(this.pal().inkPrimary)
                  Blank()
                  Button('+ 新建')
                    .height(28)
                    .fontSize(11.5)
                    .fontColor('#FFFFFF')
                    .backgroundColor(this.pal().accent)
                    .borderRadius(12)
                    .onClick(() => {
                      this.startNewRule();
                    })
                }
                .width('100%')
                .padding({ left: 4, right: 4 })

                ForEach(this.automations, (rule: AutomationRule) => {
                  this.buildRuleCard(rule)
                }, (rule: AutomationRule) => `${rule.id}_${rule.enabled}_${rule.lastTriggeredAt}_${rule.lastStatus}`)
              }
              .layoutWeight(1)

              Row().width(this.foldCreaseWidthVp)

              // Right Unfold Pane: Live Rule Builder + Run History
              Column({ space: 12 }) {
                this.buildRuleBuilderCard(false)
                this.buildRunsCard()
              }
              .layoutWeight(1)
              .blur(this.foldRevealProgress < 0.99 ? 16 * (1 - this.foldRevealProgress) : 0)
              .translate({ x: -28 * (1 - this.foldRevealProgress) })
              .scale({ x: 0.94 + 0.06 * this.foldRevealProgress, y: 1.0, centerX: '0%', centerY: '50%' })
              .opacity(this.foldRevealProgress)
              .transition(
                TransitionEffect.OPACITY
                  .combine(TransitionEffect.translate({ y: 14 }))
                  .animation({ duration: 300, curve: layoutSpring() })
              )
            }
            .width('100%')
            .alignItems(VerticalAlign.Top)
          } else {
            this.buildQuickScenesRow()

            if (this.editorOpen) {
              this.buildRuleBuilderCard(true)
            }

            Row() {
              Text(`全部规则 (${this.automations.length})`)
                .fontSize(14)
                .fontWeight(FontWeight.Bold)
                .fontColor(this.pal().inkPrimary)
              Blank()
              Button('+ 新建')
                .height(28)
                .fontSize(11.5)
                .fontColor('#FFFFFF')
                .backgroundColor(this.pal().accent)
                .borderRadius(12)
                .onClick(() => {
                  animateTo({ curve: interactiveSpring() }, () => {
                    this.startNewRule();
                  });
                })
            }
            .width('100%')
            .padding({ left: 4, right: 4 })

            ForEach(this.automations, (rule: AutomationRule) => {
              this.buildRuleCard(rule)
            }, (rule: AutomationRule) => `${rule.id}_${rule.enabled}_${rule.lastTriggeredAt}_${rule.lastStatus}`)

            this.buildRunsCard()
          }
        }
        .width('100%')
        .padding({
          left: 16,
          right: 16,
          top: this.topInsetVp + 4,
          bottom: this.bottomInsetVp + 44
        })
      }
      .align(Alignment.Top)
      .width('100%')
      .height('100%')
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring)

      Row()
        .width('100%')
        .height(126)
        .linearGradient({
          angle: 180,
          colors: [
            [this.isDark ? '#000C0E11' : '#00EFECE6', 0.0],
            [this.isDark ? '#CC0C0E11' : '#CCEFECE6', 0.28],
            [this.isDark ? '#FA0C0E11' : '#FAEFECE6', 0.46],
            [this.isDark ? '#FF0C0E11' : '#FFEFECE6', 1.0]
          ]
        })
        .hitTestBehavior(HitTestMode.Transparent)

      if (this.confirmRunRule !== undefined) {
        Stack({ alignContent: Alignment.Center }) {
          Row()
            .width('100%')
            .height('100%')
            .backgroundColor('#88000000')
            .onClick(() => {
              this.confirmRunRule = undefined;
            })

          Column({ space: 12 }) {
            Text(`立即执行「${this.confirmRunRule.name}」？`)
              .fontSize(16)
              .fontWeight(FontWeight.Bold)
              .fontColor(this.pal().inkPrimary)
              .width('100%')

            Text(`将执行：${this.actionsSummary(this.confirmRunRule.actions)}`)
              .fontSize(13)
              .lineHeight(19)
              .fontColor(this.pal().inkSecondary)
              .width('100%')

            if (this.hasVehicleAction(this.confirmRunRule)) {
              Row({ space: 5 }) {
                SymbolGlyph($r('sys.symbol.lock_shield_fill'))
                  .fontSize(12)
                  .fontColor([this.pal().teal])
                Text('已启用驻车安全互锁（行驶中自动拦截）')
                  .fontSize(11.5)
                  .fontColor(this.pal().teal)
              }
              .width('100%')
            }

            Row({ space: 10 }) {
              Button('取消')
                .layoutWeight(1)
                .height(38)
                .fontSize(13)
                .fontColor(this.pal().inkPrimary)
                .backgroundColor(this.pal().glassInnerPillBg)
                .borderRadius(12)
                .onClick(() => {
                  this.confirmRunRule = undefined;
                })

              Button('确认执行')
                .layoutWeight(1)
                .height(38)
                .fontSize(13)
                .fontWeight(FontWeight.Bold)
                .fontColor('#FFFFFF')
                .backgroundColor(this.pal().teal)
                .borderRadius(12)
                .onClick(() => {
                  const target = this.confirmRunRule;
                  this.confirmRunRule = undefined;
                  if (target !== undefined) {
                    this.onRunRule(target, false);
                  }
                })
            }
            .width('100%')
          }
          .width('84%')
          .constraintSize({ maxWidth: 380 })
          .padding(18)
          .borderRadius(22)
          .backgroundColor(this.pal().cardFill)
          .border({
            width: { top: 0.8, left: 0.5, right: 0.5, bottom: 0.5 },
            color: { top: this.pal().teal, left: this.pal().border, right: this.pal().border, bottom: this.pal().glassRimBottom }
          })
          .shadow({ radius: 20, color: this.pal().cardShadow, offsetY: 6 })
        }
        .width('100%')
        .height('100%')
      }
    }
    .width('100%')
    .height('100%')
  }
}

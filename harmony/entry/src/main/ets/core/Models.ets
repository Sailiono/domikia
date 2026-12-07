export class TirePressures {
  fl: number = 0;
  fr: number = 0;
  rl: number = 0;
  rr: number = 0;
}

export class TireTemps {
  fl: number = -99;
  fr: number = -99;
  rl: number = -99;
  rr: number = -99;
}

export class VehicleState {
  name: string = '我的座驾';
  source: string = 'ha';
  online: boolean = false;
  home: boolean = false;
  hasHome: boolean = false;
  socPct: number = 0;
  hasSoc: boolean = false;
  limitSocPct: number = 92;
  hasLimitSoc: boolean = false;
  chargingState: string = '';
  charging: boolean = false;
  cltcRangeKm: number = 0;
  comprehensiveRangeKm: number = 0;
  hasComprehensiveRange: boolean = false;
  personalizedRangeKm: number = 0;
  hasPersonalizedRange: boolean = false;
  fullRangeMonthKm: number = 0;
  cautiousRangeKm: number = 0;
  learningStatus: string = '';
  odometerKm: number = 0;
  cabinTempC: number = 0;
  hasCabinTemp: boolean = false;
  targetTempC: number = 24;
  hasTargetTemp: boolean = false;
  outsideTempC: number = 0;
  hasOutsideTemp: boolean = false;
  insidePm25: number = 0;
  hasPm25: boolean = false;
  tiresBar: TirePressures = new TirePressures();
  tires: TirePressures = new TirePressures();
  tireTempsC: TireTemps = new TireTemps();
  prepareActive: boolean = false;
  sentryActive: boolean = false;
  moving: boolean = false;
  moveStatus: number = 0;
  speedKmh: number = 0;
  gear: number = 0;
  chargePowerKw: number = 0;
  hasChargePower: boolean = false;
  chargeVoltageV: number = 0;
  chargeCurrentA: number = 0;
  remainChargeMin: number = 0;
  acPortOpen: boolean = false;
  dcPortOpen: boolean = false;
  chargePortOpen: boolean = false;
  acPlugged: boolean = false;
  dcPlugged: boolean = false;
  acActive: boolean = false;
  hvacKnown: boolean = false;
  rapidCool: boolean = false;
  rapidHeat: boolean = false;
  defrostActive: boolean = false;
  steeringHeat: boolean = false;
  steeringHeatLevel: number = 0;
  sunshadeOpen: boolean = false;
  hasSunshade: boolean = false;
  sunshadePosPct: number = 0;
  seatHeatDriver: number = 0;
  seatHeatPassenger: number = 0;
  seatVentDriver: number = 0;
  seatVentPassenger: number = 0;
  locked: boolean = true;
  hasLocked: boolean = false;
  trunkOpen: boolean = false;
  doorsFlOpen: boolean = false;
  doorsFrOpen: boolean = false;
  doorsRlOpen: boolean = false;
  doorsRrOpen: boolean = false;
  windowsFlOpen: boolean = false;
  windowsFrOpen: boolean = false;
  windowsRlOpen: boolean = false;
  windowsRrOpen: boolean = false;
  fridgeActive: boolean = false;
  fridgeMode: string = '';
  fridgeTempC: number = 0;
  hasFridgeTemp: boolean = false;
  fridgeTargetTempC: number = 50;
  hasFridgeTargetTemp: boolean = false;
  avgConsumptionKwh: number = 0;
  hasAvgConsumption: boolean = false;
  totalAvgConsumptionKwh: number = 0;
  batteryTempC: number = 0;
  hasBatteryTemp: boolean = false;
  sohPct: number = 0;
  hasSoh: boolean = false;
  insideHumidity: number = 0;
  hasHumidity: boolean = false;
  insideCo2: number = 0;
  hasCo2: boolean = false;
  fragranceActive: boolean = false;
  hasFragrance: boolean = false;
  stale: boolean = true;
  controlRev: number = 0;
}

export class ChargerState {
  statusCode: number = 0;
  statusDesc: string = '未知';
  plugged: boolean = false;
  charging: boolean = false;
  vehicleTag: string = 'idle';
  vehicleLabel: string = '未插枪';
  mode: string = '';
  targetSocPct: number = 90;
  effectiveMaxSocPct: number = 92;
  powerW: number = 0;
  powerKw: number = 0;
  hasPower: boolean = false;
  voltageV: number = 0;
  currentA: number = 0;
  sessionWh: number = 0;
  sessionKwh: number = 0;
  efficiencyPct: number = 0;
  monthKwh: number = 0;
  totalKwh: number = 0;
  guestAllow: boolean = false;
  guestAlert: boolean = false;
  guestLimitKwh: number = 0;
  tokenDays: number = 0;
  plugCycleId: string = '';
  stale: boolean = true;
  controlRev: number = 0;
}

export class EnergySummaryState {
  homeMeterYearKwh: number = 0;
  homeMeterYearCostRmb: number = 0;
  chargerMeterYearKwh: number = 0;
  chargerMeterYearCost: number = 0;
  chargerMeterMonthKwh: number = 0;
  lastedDate: string = '';
  settledMeterKwh: number = 0;
  settledChargerKwh: number = 0;
  netLossKwh: number = 0;
  efficiencyPct: number = 0;
  hasEfficiency: boolean = false;
  trackedHomeKwh: number = 0;
  trackedExternalKwh: number = 0;
  homeSharePct: number = 0;
  hasHomeShare: boolean = false;
  estimatedSavedRmb: number = 0;
  stale: boolean = true;
}

export class MeterMonthRow {
  alias: string = '';
  month: string = '';
  meterWh: number = 0;
  chargerWh: number = 0;
  externalWh: number = 0;
  costCents: number = 0;
  adjusted: boolean = false;
  lossWh: number = 0;
  pendingWh: number = 0;
  statusKind: string = '';
  homeSharePct: number = 0;
}

export class EntertainmentState {
  pcOnline: boolean = false;
  pcStage: string = '未知';
  lightOn: boolean = false;
  lightingStatus: string = '';
  activeMode: string = '';
  brightnessPct: number = 0;
  colorTempK: number = 4000;
  tvState: string = 'off';
  tvSource: string = '';
  tvVolume: number = 0;
  atvState: string = 'off';
  atvKeyboardFocus: boolean = false;
  speakerState: string = 'idle';
  stale: boolean = true;
  controlRev: number = 0;
}

export class LivingRoomCard {
  id: string = '';
  title: string = '';
  type: string = '';
  state: string = 'unknown';
  temperature: number = 0;
  hasTemperature: boolean = false;
  hvacMode: string = '';
  brightness: number = 0;
}

export class LivingRoomState {
  name: string = '客厅';
  cards: Array<LivingRoomCard> = [];
  stale: boolean = true;
  controlRev: number = 0;
}

export class SnapshotData {
  epoch: string = '';
  generatedAt: number = 0;
  upstreamConnected: boolean = false;
  vehicle: VehicleState = new VehicleState();
  charger: ChargerState = new ChargerState();
  energy: EnergySummaryState = new EnergySummaryState();
  entertainment: EntertainmentState = new EntertainmentState();
  livingRoom: LivingRoomState = new LivingRoomState();
}

export class PathProbeResult {
  id: string = '';
  label: string = '';
  baseUrl: string = '';
  ok: boolean = false;
  latencyMs: number = 0;
}

export class CommandResult {
  commandId: string = '';
  resourceId: string = '';
  actionId: string = '';
  securityLevel: string = 'L1';
  status: string = '';
  message: string = '';
  controlRev: number = 0;
}

export class ChallengeResult {
  challengeId: string = '';
  nonce: string = '';
  expiresAt: number = 0;
  expectedControlRev: number = 0;
  plugCycleId: string = '';
  paramsHash: string = '';
}

export class ValleyTariffStatus {
  inValley: boolean = false;
  tierLabel: string = '峰电';
  windowText: string = '22:00 – 08:00';
  nextSwitchText: string = '22:00 转谷';
  countdownText: string = '';
  priceText: string = '¥0.60/度';
  shortBadge: string = '峰 ¥0.60';
}

export class AutomationTrigger {
  kind: string = 'manual';
  timeHhmm: string = '07:40';
  weekdays: Array<number> = [];
  thresholdC: number = 8;
  socPct: number = 80;
  zone: string = 'away';
}

export class AutomationCondition {
  kind: string = '';
  value: number = 0;
}

export class AutomationAction {
  resourceId: string = 'vehicle.primary';
  actionId: string = 'prepare_on';
  paramsJson: string = '{}';
  label: string = '';
}

export class AutomationRule {
  id: string = '';
  name: string = '';
  description: string = '';
  category: string = 'linkage';
  enabled: boolean = false;
  trigger: AutomationTrigger = new AutomationTrigger();
  conditions: Array<AutomationCondition> = [];
  actions: Array<AutomationAction> = [];
  cooldownSec: number = 1800;
  lastTriggeredAt: number = 0;
  lastStatus: string = '';
  lastMessage: string = '';
}

export class AutomationRun {
  id: number = 0;
  ruleId: string = '';
  ruleName: string = '';
  triggerSource: string = '';
  status: string = '';
  summary: string = '';
  executedAt: number = 0;
}

export class AutomationsPayload {
  rules: Array<AutomationRule> = [];
  runs: Array<AutomationRun> = [];
}

export function parseAutomationRuleRec(rec: Record<string, Object>): AutomationRule {
  const rule = new AutomationRule();
  rule.id = strVal(rec, 'id', '');
  rule.name = strVal(rec, 'name', '');
  rule.description = strVal(rec, 'description', '');
  rule.category = strVal(rec, 'category', 'linkage');
  rule.enabled = boolVal(rec, 'enabled', false);
  rule.cooldownSec = numVal(rec, 'cooldownSec', 1800);
  rule.lastTriggeredAt = numVal(rec, 'lastTriggeredAt', 0);
  rule.lastStatus = strVal(rec, 'lastStatus', '');
  rule.lastMessage = strVal(rec, 'lastMessage', '');

  const trigRec = asRecord(rec['trigger']);
  if (trigRec !== undefined) {
    const trig = new AutomationTrigger();
    trig.kind = strVal(trigRec, 'kind', 'manual');
    trig.timeHhmm = strVal(trigRec, 'timeHhmm', '07:40');
    trig.thresholdC = numVal(trigRec, 'thresholdC', 8);
    trig.socPct = numVal(trigRec, 'socPct', 80);
    trig.zone = strVal(trigRec, 'zone', 'away');
    const wArr = trigRec['weekdays'];
    if (Array.isArray(wArr)) {
      const days: Array<number> = [];
      for (let i = 0; i < wArr.length; i++) {
        if (typeof wArr[i] === 'number') {
          days.push(wArr[i] as number);
        }
      }
      trig.weekdays = days;
    }
    rule.trigger = trig;
  }

  const condArr = rec['conditions'];
  if (Array.isArray(condArr)) {
    const conds: Array<AutomationCondition> = [];
    for (let i = 0; i < condArr.length; i++) {
      const cRec = asRecord(condArr[i] as Object);
      if (cRec !== undefined) {
        const cond = new AutomationCondition();
        cond.kind = strVal(cRec, 'kind', '');
        cond.value = numVal(cRec, 'value', 0);
        if (cond.kind.length > 0) {
          conds.push(cond);
        }
      }
    }
    rule.conditions = conds;
  }

  const actArr = rec['actions'];
  if (Array.isArray(actArr)) {
    const acts: Array<AutomationAction> = [];
    for (let i = 0; i < actArr.length; i++) {
      const aRec = asRecord(actArr[i] as Object);
      if (aRec !== undefined) {
        const act = new AutomationAction();
        act.resourceId = strVal(aRec, 'resourceId', '');
        act.actionId = strVal(aRec, 'actionId', '');
        act.label = strVal(aRec, 'label', '');
        const pRec = asRecord(aRec['params']);
        act.paramsJson = pRec !== undefined ? JSON.stringify(pRec) : '{}';
        if (act.resourceId.length > 0 && act.actionId.length > 0) {
          acts.push(act);
        }
      }
    }
    rule.actions = acts;
  }
  return rule;
}

export function parseAutomationsJson(rawText: string): AutomationsPayload {
  const out = new AutomationsPayload();
  const root = asRecord(JSON.parse(rawText) as Object);
  if (root === undefined) {
    return out;
  }
  const rulesArr = root['rules'];
  if (Array.isArray(rulesArr)) {
    for (let i = 0; i < rulesArr.length; i++) {
      const rRec = asRecord(rulesArr[i] as Object);
      if (rRec !== undefined) {
        out.rules.push(parseAutomationRuleRec(rRec));
      }
    }
  }
  const runsArr = root['runs'];
  if (Array.isArray(runsArr)) {
    for (let i = 0; i < runsArr.length; i++) {
      const runRec = asRecord(runsArr[i] as Object);
      if (runRec !== undefined) {
        const run = new AutomationRun();
        run.id = numVal(runRec, 'id', 0);
        run.ruleId = strVal(runRec, 'ruleId', '');
        run.ruleName = strVal(runRec, 'ruleName', '');
        run.triggerSource = strVal(runRec, 'triggerSource', '');
        run.status = strVal(runRec, 'status', '');
        run.summary = strVal(runRec, 'summary', '');
        run.executedAt = numVal(runRec, 'executedAt', 0);
        out.runs.push(run);
      }
    }
  }
  return out;
}

export function serializeAutomationRuleJson(rule: AutomationRule): string {
  const trigObj: Record<string, Object> = {
    'kind': rule.trigger.kind
  };
  if (rule.trigger.kind === 'schedule') {
    trigObj['timeHhmm'] = rule.trigger.timeHhmm;
    trigObj['weekdays'] = rule.trigger.weekdays;
  } else if (rule.trigger.kind === 'geofence') {
    trigObj['zone'] = rule.trigger.zone;
  } else if (rule.trigger.kind === 'temp_below' || rule.trigger.kind === 'temp_above') {
    trigObj['thresholdC'] = rule.trigger.thresholdC;
  } else if (rule.trigger.kind === 'vehicle_soc_below') {
    trigObj['socPct'] = rule.trigger.socPct;
  }

  const condList: Array<Record<string, Object>> = [];
  for (let i = 0; i < rule.conditions.length; i++) {
    const c = rule.conditions[i];
    const cObj: Record<string, Object> = { 'kind': c.kind };
    if (
      c.kind === 'outside_temp_below' ||
      c.kind === 'outside_temp_above' ||
      c.kind === 'cabin_temp_above' ||
      c.kind === 'cabin_temp_below' ||
      c.kind === 'soc_below' ||
      c.kind === 'soc_above'
    ) {
      cObj['value'] = c.value;
    }
    condList.push(cObj);
  }

  const actList: Array<Record<string, Object>> = [];
  for (let i = 0; i < rule.actions.length; i++) {
    const a = rule.actions[i];
    let paramsObj: Record<string, Object> = {};
    if (a.paramsJson.length > 0 && a.paramsJson !== '{}') {
      try {
        const parsed = asRecord(JSON.parse(a.paramsJson) as Object);
        if (parsed !== undefined) {
          paramsObj = parsed;
        }
      } catch (_e) {
      }
    }
    actList.push({
      'resourceId': a.resourceId,
      'actionId': a.actionId,
      'params': paramsObj,
      'label': a.label
    });
  }

  return JSON.stringify({
    'id': rule.id,
    'name': rule.name,
    'description': rule.description,
    'category': rule.category,
    'enabled': rule.enabled,
    'trigger': trigObj,
    'conditions': condList,
    'actions': actList,
    'cooldownSec': rule.cooldownSec
  });
}

export function asRecord(val: Object | undefined): Record<string, Object> | undefined {
  if (val === undefined || val === null || typeof val !== 'object' || Array.isArray(val)) {
    return undefined;
  }
  return val as Record<string, Object>;
}

export function strVal(rec: Record<string, Object> | undefined, key: string, fallback: string = ''): string {
  if (rec === undefined) {
    return fallback;
  }
  const v: Object | undefined = rec[key];
  if (typeof v === 'string') {
    return v;
  }
  return fallback;
}

export function numVal(rec: Record<string, Object> | undefined, key: string, fallback: number = 0): number {
  if (rec === undefined) {
    return fallback;
  }
  const v: Object | undefined = rec[key];
  if (typeof v === 'number' && Number.isFinite(v)) {
    return v;
  }
  return fallback;
}

export function hasNumVal(rec: Record<string, Object> | undefined, key: string): boolean {
  if (rec === undefined) {
    return false;
  }
  const v: Object | undefined = rec[key];
  return typeof v === 'number' && Number.isFinite(v);
}

export function boolVal(rec: Record<string, Object> | undefined, key: string, fallback: boolean = false): boolean {
  if (rec === undefined) {
    return fallback;
  }
  const v: Object | undefined = rec[key];
  if (typeof v === 'boolean') {
    return v;
  }
  return fallback;
}

export function parseVehicleModule(mod: Record<string, Object>): VehicleState {
  const out = new VehicleState();
  out.stale = boolVal(mod, 'stale', true);
  out.controlRev = numVal(mod, 'controlRev', 0);
  const data = asRecord(mod['data']);
  if (data === undefined) {
    return out;
  }
  out.name = strVal(data, 'name', '我的座驾');
  out.source = strVal(data, 'source', 'ha');
  out.online = boolVal(data, 'online', false);
  out.hasHome = typeof data['home'] === 'boolean';
  out.home = boolVal(data, 'home', false);
  out.hasSoc = hasNumVal(data, 'socPct');
  out.socPct = numVal(data, 'socPct', 0);
  out.hasLimitSoc = hasNumVal(data, 'limitSocPct');
  out.limitSocPct = numVal(data, 'limitSocPct', 92);
  out.chargingState = strVal(data, 'chargingState', '');
  out.charging = out.chargingState === 'charging';
  out.cltcRangeKm = numVal(data, 'cltcRangeKm', 0);
  out.hasComprehensiveRange = hasNumVal(data, 'comprehensiveRangeKm');
  out.comprehensiveRangeKm = numVal(data, 'comprehensiveRangeKm', 0);
  out.hasPersonalizedRange = hasNumVal(data, 'personalizedRangeKm');
  out.personalizedRangeKm = numVal(data, 'personalizedRangeKm', 0);
  out.fullRangeMonthKm = numVal(data, 'fullRangeMonthKm', 0);
  out.cautiousRangeKm = numVal(data, 'cautiousRangeKm', 0);
  out.learningStatus = strVal(data, 'learningStatus', '');
  out.odometerKm = numVal(data, 'odometerKm', 0);
  out.hasCabinTemp = hasNumVal(data, 'cabinTempC');
  out.cabinTempC = numVal(data, 'cabinTempC', 0);
  out.hasTargetTemp = hasNumVal(data, 'targetTempC');
  out.targetTempC = numVal(data, 'targetTempC', 24);
  out.hasOutsideTemp = hasNumVal(data, 'outsideTempC');
  out.outsideTempC = numVal(data, 'outsideTempC', 0);
  out.hasPm25 = hasNumVal(data, 'insidePm25');
  out.insidePm25 = numVal(data, 'insidePm25', 0);
  out.prepareActive = boolVal(data, 'prepareActive', false);
  out.sentryActive = boolVal(data, 'sentryActive', false);
  out.moving = boolVal(data, 'moving', false);
  out.moveStatus = numVal(data, 'moveStatus', 0);
  out.speedKmh = numVal(data, 'speedKmh', 0);
  out.gear = numVal(data, 'gear', 0);
  out.hasChargePower = hasNumVal(data, 'chargePowerKw');
  out.chargePowerKw = numVal(data, 'chargePowerKw', 0);
  out.chargeVoltageV = numVal(data, 'chargeVoltageV', 0);
  out.chargeCurrentA = numVal(data, 'chargeCurrentA', 0);
  out.remainChargeMin = numVal(data, 'remainChargeMin', 0);
  out.acPortOpen = boolVal(data, 'acPortOpen', false);
  out.dcPortOpen = boolVal(data, 'dcPortOpen', false);
  out.chargePortOpen = boolVal(data, 'chargePortOpen', false);
  out.acPlugged = boolVal(data, 'acPlugged', false);
  out.dcPlugged = boolVal(data, 'dcPlugged', false);
  out.acActive = boolVal(data, 'acActive', false);
  out.hvacKnown = typeof data['hvacKnown'] === 'boolean' ? boolVal(data, 'hvacKnown', false) : hasNumVal(data, 'cabinTempC');
  out.rapidCool = boolVal(data, 'rapidCool', false);
  out.rapidHeat = boolVal(data, 'rapidHeat', false);
  out.defrostActive = boolVal(data, 'defrostActive', false);
  out.steeringHeat = boolVal(data, 'steeringHeat', false);
  out.steeringHeatLevel = numVal(data, 'steeringHeatLevel', out.steeringHeat ? 1 : 0);
  out.hasSunshade = hasNumVal(data, 'sunshadePosPct') || typeof data['sunshadeOpen'] === 'boolean';
  out.sunshadeOpen = boolVal(data, 'sunshadeOpen', false);
  out.sunshadePosPct = hasNumVal(data, 'sunshadePosPct') ? numVal(data, 'sunshadePosPct', 0) : (out.sunshadeOpen ? 100 : 0);
  const shMap = asRecord(data['seatHeat']);
  if (shMap !== undefined) {
    out.seatHeatDriver = numVal(shMap, 'fl', 0);
    out.seatHeatPassenger = numVal(shMap, 'fr', 0);
  }
  const svMap = asRecord(data['seatVent']);
  if (svMap !== undefined) {
    out.seatVentDriver = numVal(svMap, 'fl', 0);
    out.seatVentPassenger = numVal(svMap, 'fr', 0);
  }
  out.hasLocked = typeof data['locked'] === 'boolean';
  out.locked = boolVal(data, 'locked', true);
  out.trunkOpen = boolVal(data, 'trunkOpen', false);
  const doors = asRecord(data['doorsOpen']);
  if (doors !== undefined) {
    out.doorsFlOpen = boolVal(doors, 'fl', false);
    out.doorsFrOpen = boolVal(doors, 'fr', false);
    out.doorsRlOpen = boolVal(doors, 'rl', false);
    out.doorsRrOpen = boolVal(doors, 'rr', false);
  }
  const wins = asRecord(data['windowsOpen']);
  if (wins !== undefined) {
    out.windowsFlOpen = boolVal(wins, 'fl', false);
    out.windowsFrOpen = boolVal(wins, 'fr', false);
    out.windowsRlOpen = boolVal(wins, 'rl', false);
    out.windowsRrOpen = boolVal(wins, 'rr', false);
  }
  out.fridgeActive = boolVal(data, 'fridgeActive', false);
  out.fridgeMode = strVal(data, 'fridgeMode', '');
  out.hasFridgeTemp = hasNumVal(data, 'fridgeTempC');
  out.fridgeTempC = numVal(data, 'fridgeTempC', 0);
  out.hasFridgeTargetTemp = hasNumVal(data, 'fridgeTargetTempC');
  out.fridgeTargetTempC = numVal(data, 'fridgeTargetTempC', 50);
  out.hasAvgConsumption = hasNumVal(data, 'avgConsumptionKwh');
  out.avgConsumptionKwh = numVal(data, 'avgConsumptionKwh', 0);
  out.totalAvgConsumptionKwh = numVal(data, 'totalAvgConsumptionKwh', 0);
  out.hasBatteryTemp = hasNumVal(data, 'batteryTempC');
  out.batteryTempC = numVal(data, 'batteryTempC', 0);
  out.hasSoh = hasNumVal(data, 'sohPct');
  out.sohPct = numVal(data, 'sohPct', 0);
  out.hasHumidity = hasNumVal(data, 'insideHumidity');
  out.insideHumidity = numVal(data, 'insideHumidity', 0);
  out.hasCo2 = hasNumVal(data, 'insideCo2');
  out.insideCo2 = numVal(data, 'insideCo2', 0);
  out.hasFragrance = typeof data['fragranceActive'] === 'boolean';
  out.fragranceActive = boolVal(data, 'fragranceActive', false);
  const tires = asRecord(data['tiresBar']);
  if (tires !== undefined) {
    out.tiresBar.fl = numVal(tires, 'fl', 0);
    out.tiresBar.fr = numVal(tires, 'fr', 0);
    out.tiresBar.rl = numVal(tires, 'rl', 0);
    out.tiresBar.rr = numVal(tires, 'rr', 0);
    out.tires = out.tiresBar;
  }
  const tTemps = asRecord(data['tireTempsC']);
  if (tTemps !== undefined) {
    out.tireTempsC.fl = numVal(tTemps, 'fl', -99);
    out.tireTempsC.fr = numVal(tTemps, 'fr', -99);
    out.tireTempsC.rl = numVal(tTemps, 'rl', -99);
    out.tireTempsC.rr = numVal(tTemps, 'rr', -99);
  }
  return out;
}

export function parseChargerModule(mod: Record<string, Object>): ChargerState {
  const out = new ChargerState();
  out.stale = boolVal(mod, 'stale', true);
  out.controlRev = numVal(mod, 'controlRev', 0);
  const data = asRecord(mod['data']);
  if (data === undefined) {
    return out;
  }
  out.statusCode = numVal(data, 'statusCode', 0);
  out.statusDesc = strVal(data, 'statusDesc', '未知');
  out.plugged = boolVal(data, 'plugged', false);
  out.charging = boolVal(data, 'charging', false);
  out.vehicleTag = strVal(data, 'vehicleTag', 'idle');
  out.vehicleLabel = strVal(data, 'vehicleLabel', out.plugged ? '已插枪' : '未插枪');
  out.mode = strVal(data, 'mode', '');
  out.targetSocPct = numVal(data, 'targetSocPct', 90);
  out.effectiveMaxSocPct = numVal(data, 'effectiveMaxSocPct', 92);
  out.hasPower = hasNumVal(data, 'powerW');
  out.powerW = numVal(data, 'powerW', 0);
  out.powerKw = out.powerW / 1000.0;
  out.voltageV = numVal(data, 'voltageV', 0);
  out.currentA = numVal(data, 'currentA', 0);
  out.sessionWh = numVal(data, 'sessionWh', 0);
  out.sessionKwh = out.sessionWh / 1000.0;
  out.efficiencyPct = numVal(data, 'efficiencyPct', 0);
  out.monthKwh = numVal(data, 'monthKwh', 0);
  out.totalKwh = numVal(data, 'totalKwh', 0);
  out.guestAllow = boolVal(data, 'guestAllow', false);
  out.guestAlert = boolVal(data, 'guestAlert', false);
  out.guestLimitKwh = numVal(data, 'guestLimitKwh', 0);
  out.tokenDays = numVal(data, 'tokenDays', 0);
  out.plugCycleId = strVal(data, 'plugCycleId', '');
  return out;
}

export function parseEnergyModule(mod: Record<string, Object>): EnergySummaryState {
  const out = new EnergySummaryState();
  out.stale = boolVal(mod, 'stale', true);
  const data = asRecord(mod['data']);
  if (data === undefined) {
    return out;
  }
  out.homeMeterYearKwh = numVal(data, 'homeMeterYearKwh', 0);
  out.homeMeterYearCostRmb = numVal(data, 'homeMeterYearCostRmb', 0);
  out.chargerMeterYearKwh = numVal(data, 'chargerMeterYearKwh', 0);
  out.chargerMeterYearCost = numVal(data, 'chargerMeterYearCost', 0);
  out.chargerMeterMonthKwh = numVal(data, 'chargerMeterMonthKwh', 0);
  out.lastedDate = strVal(data, 'lastedDate', '');
  out.settledMeterKwh = numVal(data, 'settledMeterKwh', 0);
  out.settledChargerKwh = numVal(data, 'settledChargerKwh', 0);
  out.netLossKwh = numVal(data, 'netLossKwh', 0);
  out.hasEfficiency = hasNumVal(data, 'efficiencyPct');
  out.efficiencyPct = numVal(data, 'efficiencyPct', 0);
  out.trackedHomeKwh = numVal(data, 'trackedHomeKwh', 0);
  out.trackedExternalKwh = numVal(data, 'trackedExternalKwh', 0);
  out.hasHomeShare = hasNumVal(data, 'homeSharePct');
  out.homeSharePct = numVal(data, 'homeSharePct', 0);
  out.estimatedSavedRmb = numVal(data, 'estimatedSavedRmb', 0);
  return out;
}

export function parseEntertainmentModule(mod: Record<string, Object>): EntertainmentState {
  const out = new EntertainmentState();
  out.stale = boolVal(mod, 'stale', true);
  out.controlRev = numVal(mod, 'controlRev', 0);
  const data = asRecord(mod['data']);
  if (data === undefined) {
    return out;
  }
  out.pcOnline = boolVal(data, 'pcOnline', false);
  out.pcStage = strVal(data, 'pcStage', '未知');
  out.lightOn = boolVal(data, 'lightOn', false);
  out.lightingStatus = strVal(data, 'lightingStatus', '');
  out.activeMode = strVal(data, 'activeMode', '');
  out.brightnessPct = numVal(data, 'brightnessPct', 0);
  out.colorTempK = numVal(data, 'colorTempK', 4000);
  out.tvState = strVal(data, 'tvState', 'off');
  out.tvSource = strVal(data, 'tvSource', '');
  out.tvVolume = numVal(data, 'tvVolume', 0);
  out.atvState = strVal(data, 'atvState', 'off');
  out.atvKeyboardFocus = boolVal(data, 'atvKeyboardFocus', false);
  out.speakerState = strVal(data, 'speakerState', 'idle');
  return out;
}

export function parseLivingRoomModule(mod: Record<string, Object>): LivingRoomState {
  const out = new LivingRoomState();
  out.stale = boolVal(mod, 'stale', true);
  out.controlRev = numVal(mod, 'controlRev', 0);
  const data = asRecord(mod['data']);
  if (data === undefined) {
    return out;
  }
  out.name = strVal(data, 'name', '客厅');
  const cardsObj = asRecord(data['cards']);
  if (cardsObj === undefined) {
    return out;
  }
  const cardDefs: Array<[string, string, string]> = [
    ['living_ac', '客厅空调', 'control.climate'],
    ['living_main_light', '客厅大灯', 'control.light'],
    ['living_spot_light', '客厅边灯', 'control.light'],
  ];
  const cards: Array<LivingRoomCard> = [];
  for (let i = 0; i < cardDefs.length; i++) {
    const def = cardDefs[i];
    const cardRaw = asRecord(cardsObj[def[0]]);
    const card = new LivingRoomCard();
    card.id = def[0];
    card.title = def[1];
    card.type = def[2];
    if (cardRaw !== undefined) {
      card.state = strVal(cardRaw, 'state', 'unknown');
      card.hasTemperature = hasNumVal(cardRaw, 'temperature');
      card.temperature = numVal(cardRaw, 'temperature', 0);
      card.hvacMode = strVal(cardRaw, 'hvacMode', '');
      card.brightness = numVal(cardRaw, 'brightness', 0);
    }
    cards.push(card);
  }
  out.cards = cards;
  return out;
}

export function parseSnapshotJson(rawText: string): SnapshotData {
  const root = asRecord(JSON.parse(rawText) as Object);
  const snap = new SnapshotData();
  if (root === undefined) {
    return snap;
  }
  snap.epoch = strVal(root, 'epoch', '');
  snap.generatedAt = numVal(root, 'generatedAt', 0);
  snap.upstreamConnected = boolVal(root, 'upstreamConnected', false);
  const mods = asRecord(root['modules']);
  if (mods === undefined) {
    return snap;
  }
  const veh = asRecord(mods['vehicle.primary']);
  if (veh !== undefined) {
    snap.vehicle = parseVehicleModule(veh);
  }
  const chg = asRecord(mods['charger.primary']);
  if (chg !== undefined) {
    snap.charger = parseChargerModule(chg);
  }
  const eng = asRecord(mods['energy.summary']);
  if (eng !== undefined) {
    snap.energy = parseEnergyModule(eng);
  }
  const ent = asRecord(mods['room.entertainment']);
  if (ent !== undefined) {
    snap.entertainment = parseEntertainmentModule(ent);
  }
  const liv = asRecord(mods['room.living_room']);
  if (liv !== undefined) {
    snap.livingRoom = parseLivingRoomModule(liv);
  }
  return snap;
}

export function parseMeterRowsJson(rawText: string): Array<MeterMonthRow> {
  const root = asRecord(JSON.parse(rawText) as Object);
  if (root === undefined) {
    return [];
  }
  const arrObj = root['rows'];
  if (!Array.isArray(arrObj)) {
    return [];
  }
  const rows: Array<MeterMonthRow> = [];
  for (let i = 0; i < arrObj.length; i++) {
    const rec = asRecord(arrObj[i] as Object);
    if (rec === undefined) {
      continue;
    }
    const row = new MeterMonthRow();
    row.alias = strVal(rec, 'alias', '');
    row.month = strVal(rec, 'month', '');
    row.meterWh = numVal(rec, 'meterWh', 0);
    row.chargerWh = numVal(rec, 'chargerWh', 0);
    row.externalWh = numVal(rec, 'externalWh', 0);
    row.costCents = numVal(rec, 'costCents', 0);
    row.adjusted = boolVal(rec, 'adjusted', false);
    row.lossWh = numVal(rec, 'lossWh', 0);
    row.pendingWh = numVal(rec, 'pendingWh', 0);
    row.statusKind = strVal(rec, 'statusKind', '');
    row.homeSharePct = numVal(rec, 'homeSharePct', 0);
    rows.push(row);
  }
  return rows;
}

export function computeValleyTariffStatus(now: Date): ValleyTariffStatus {
  const out = new ValleyTariffStatus();
  const curMin = now.getHours() * 60 + now.getMinutes();
  const startMin = 22 * 60;
  const endMin = 8 * 60;
  out.windowText = '22:00 – 08:00';
  out.inValley = curMin >= startMin || curMin < endMin;

  let remainMin = 0;
  if (out.inValley) {
    remainMin = curMin >= startMin ? (24 * 60 - curMin + endMin) : (endMin - curMin);
  } else {
    remainMin = startMin - curMin;
  }
  const h = Math.floor(remainMin / 60);
  const m = remainMin % 60;
  out.countdownText = `${h}h ${m}m`;

  if (out.inValley) {
    out.tierLabel = '谷电';
    out.priceText = '¥0.30/度';
    out.nextSwitchText = '08:00 转峰';
    out.shortBadge = '谷 ¥0.30';
  } else {
    out.tierLabel = '峰电';
    out.priceText = '¥0.60/度';
    out.nextSwitchText = '22:00 转谷';
    out.shortBadge = '峰 ¥0.60';
  }
  return out;
}

export class ModelCameraConfig {
  heroYawDeg: number = 38.0;
  heroPitchDeg: number = 16.0;
  heroDistM: number = 5.8;
  topYawDeg: number = 0.0;
  topPitchDeg: number = 82.0;
  topDistM: number = 7.6;
  targetYM: number = 0.54;
}

export class ModelPackSummary {
  id: string = '';
  name: string = '';
  version: string = '';
  category: string = '';
  availablePlatforms: Array<string> = [];
  assetPath: string = '';
  assetSha256: Record<string, string> = {};
  assetSize: Record<string, number> = {};
  camera: ModelCameraConfig = new ModelCameraConfig();
  parts: Record<string, string> = {};
}

export function parseModelPacksJson(raw: string): Array<ModelPackSummary> {
  const out: Array<ModelPackSummary> = [];
  try {
    const root = asRecord(JSON.parse(raw) as Object);
    if (root === undefined || !Array.isArray(root['models'])) {
      return out;
    }
    const arr = root['models'] as Array<Object>;
    for (let i = 0; i < arr.length; i++) {
      const rec = asRecord(arr[i]);
      if (rec === undefined) {
        continue;
      }
      const item = new ModelPackSummary();
      item.id = strVal(rec, 'id', '');
      item.name = strVal(rec, 'name', '');
      item.version = strVal(rec, 'version', '');
      item.category = strVal(rec, 'category', '');
      item.assetPath = strVal(rec, 'assetPath', '');
      if (Array.isArray(rec['availablePlatforms'])) {
        const plats = rec['availablePlatforms'] as Array<Object>;
        for (let j = 0; j < plats.length; j++) {
          if (typeof plats[j] === 'string') {
            item.availablePlatforms.push(plats[j] as string);
          }
        }
      }
      const shaRec = asRecord(rec['assetSha256']);
      if (shaRec !== undefined) {
        const shaKeys = Object.keys(shaRec);
        for (let k = 0; k < shaKeys.length; k++) {
          const val = shaRec[shaKeys[k]];
          if (typeof val === 'string') {
            item.assetSha256[shaKeys[k]] = val;
          }
        }
      }
      const sizeRec = asRecord(rec['assetSize']);
      if (sizeRec !== undefined) {
        const sizeKeys = Object.keys(sizeRec);
        for (let k = 0; k < sizeKeys.length; k++) {
          const val = numVal(sizeRec, sizeKeys[k], 0);
          if (val > 0) {
            item.assetSize[sizeKeys[k]] = val;
          }
        }
      }
      const cam = asRecord(rec['camera']);
      if (cam !== undefined) {
        item.camera.heroYawDeg = numVal(cam, 'heroYawDeg', 38.0);
        item.camera.heroPitchDeg = numVal(cam, 'heroPitchDeg', 16.0);
        item.camera.heroDistM = numVal(cam, 'heroDistM', 5.8);
        item.camera.topYawDeg = numVal(cam, 'topYawDeg', 0.0);
        item.camera.topPitchDeg = numVal(cam, 'topPitchDeg', 82.0);
        item.camera.topDistM = numVal(cam, 'topDistM', 7.6);
        item.camera.targetYM = numVal(cam, 'targetYM', 0.54);
      }
      const partsRec = asRecord(rec['parts']);
      if (partsRec !== undefined) {
        const keys = Object.keys(partsRec);
        for (let k = 0; k < keys.length; k++) {
          const val = partsRec[keys[k]];
          if (typeof val === 'string') {
            item.parts[keys[k]] = val;
          }
        }
      }
      out.push(item);
    }
  } catch (_e) {
  }
  return out;
}

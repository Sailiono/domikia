import {
  AutomationAction,
  AutomationCondition,
  AutomationRule,
  AutomationRun,
  AutomationTrigger,
  ChargerState,
  EnergySummaryState,
  EntertainmentState,
  LivingRoomCard,
  LivingRoomState,
  MeterMonthRow,
  PathProbeResult,
  SnapshotData,
  VehicleState
} from './Models';

export function buildDemoSnapshot(): SnapshotData {
  const snap = new SnapshotData();
  snap.epoch = 'demo_v5';
  snap.generatedAt = Math.floor(Date.now() / 1000);
  snap.upstreamConnected = true;

  const v = new VehicleState();
  v.name = '我的座驾';
  v.source = 'provider';
  v.online = true;
  v.home = true;
  v.hasHome = true;
  v.socPct = 82;
  v.hasSoc = true;
  v.limitSocPct = 90;
  v.hasLimitSoc = true;
  v.chargingState = 'idle';
  v.charging = false;
  v.cltcRangeKm = 540;
  v.comprehensiveRangeKm = 445;
  v.hasComprehensiveRange = true;
  v.personalizedRangeKm = 445;
  v.hasPersonalizedRange = true;
  v.fullRangeMonthKm = 634;
  v.cautiousRangeKm = 410;
  v.learningStatus = '已校准';
  v.odometerKm = 12680;
  v.cabinTempC = 14.5;
  v.hasCabinTemp = true;
  v.targetTempC = 24.0;
  v.hasTargetTemp = true;
  v.outsideTempC = 5.5;
  v.hasOutsideTemp = true;
  v.insidePm25 = 12;
  v.hasPm25 = true;
  v.tiresBar.fl = 2.6;
  v.tiresBar.fr = 2.6;
  v.tiresBar.rl = 2.6;
  v.tiresBar.rr = 2.6;
  v.tires = v.tiresBar;
  v.tireTempsC.fl = 9;
  v.tireTempsC.fr = 9;
  v.tireTempsC.rl = 8;
  v.tireTempsC.rr = 9;
  v.locked = true;
  v.hasLocked = true;
  v.hvacKnown = true;
  v.steeringHeat = false;
  v.steeringHeatLevel = 0;
  v.sunshadeOpen = true;
  v.hasSunshade = true;
  v.sunshadePosPct = 35;
  v.seatHeatDriver = 1;
  v.seatHeatPassenger = 0;
  v.seatVentDriver = 0;
  v.seatVentPassenger = 0;
  v.fridgeActive = true;
  v.fridgeMode = 'warm';
  v.fridgeTempC = 45;
  v.hasFridgeTemp = true;
  v.fridgeTargetTempC = 45;
  v.hasFridgeTargetTemp = true;
  v.avgConsumptionKwh = 15.8;
  v.hasAvgConsumption = true;
  v.totalAvgConsumptionKwh = 15.6;
  v.batteryTempC = 26;
  v.hasBatteryTemp = true;
  v.sohPct = 98.4;
  v.hasSoh = true;
  v.insideHumidity = 44;
  v.hasHumidity = true;
  v.insideCo2 = 520;
  v.hasCo2 = true;
  v.fragranceActive = true;
  v.hasFragrance = true;
  v.stale = false;
  snap.vehicle = v;

  const c = new ChargerState();
  c.statusCode = 2;
  c.statusDesc = '预约待充';
  c.plugged = true;
  c.charging = false;
  c.vehicleTag = 'self';
  c.vehicleLabel = '我的座驾 · 已插枪';
  c.mode = '谷电定时(22:00)';
  c.targetSocPct = 90;
  c.effectiveMaxSocPct = 90;
  c.powerW = 0;
  c.powerKw = 0;
  c.hasPower = true;
  c.voltageV = 228;
  c.currentA = 0;
  c.sessionWh = 0;
  c.sessionKwh = 0;
  c.efficiencyPct = 91.4;
  c.monthKwh = 72.0;
  c.totalKwh = 1554;
  c.guestAllow = false;
  c.guestAlert = false;
  c.guestLimitKwh = 20;
  c.tokenDays = 180;
  c.plugCycleId = 'demo-cycle-01';
  c.stale = false;
  snap.charger = c;

  const e = new EnergySummaryState();
  e.homeMeterYearKwh = 2920;
  e.homeMeterYearCostRmb = 1696.00;
  e.chargerMeterYearKwh = 1700;
  e.chargerMeterYearCost = 614.00;
  e.chargerMeterMonthKwh = 79.0;
  e.lastedDate = '2026-12-06';
  e.settledMeterKwh = 1700;
  e.settledChargerKwh = 1554;
  e.netLossKwh = 146.0;
  e.efficiencyPct = 91.4;
  e.hasEfficiency = true;
  e.trackedHomeKwh = 1554;
  e.trackedExternalKwh = 232;
  e.homeSharePct = 87;
  e.hasHomeShare = true;
  e.estimatedSavedRmb = 2280;
  e.stale = false;
  snap.energy = e;

  const ent = new EntertainmentState();
  ent.pcOnline = true;
  ent.pcStage = '运行中';
  ent.lightOn = true;
  ent.lightingStatus = '日常 80%';
  ent.activeMode = 'daily';
  ent.brightnessPct = 80;
  ent.colorTempK = 4500;
  ent.tvState = 'off';
  ent.tvSource = 'Media Box';
  ent.tvVolume = 18;
  ent.atvState = 'idle';
  ent.speakerState = 'idle';
  ent.stale = false;
  snap.entertainment = ent;

  const liv = new LivingRoomState();
  liv.name = '客厅';
  liv.stale = false;
  const c1 = new LivingRoomCard();
  c1.id = 'living_ac';
  c1.title = '客厅空调';
  c1.type = 'control.climate';
  c1.state = '制热';
  c1.temperature = 23;
  c1.hasTemperature = true;
  const c2 = new LivingRoomCard();
  c2.id = 'living_main_light';
  c2.title = '客厅大灯';
  c2.type = 'control.light';
  c2.state = 'on';
  const c3 = new LivingRoomCard();
  c3.id = 'living_spot_light';
  c3.title = '客厅边灯';
  c3.type = 'control.light';
  c3.state = 'off';
  liv.cards = [c1, c2, c3];
  snap.livingRoom = liv;

  return snap;
}

export function buildDemoChargerRows(): Array<MeterMonthRow> {
  const months = ['2026-07', '2026-08', '2026-09', '2026-10', '2026-11', '2026-12'];
  const meterKwh = [312, 286, 340, 295, 388, 79];
  const chgKwh = [285, 261, 311, 270, 355, 72];
  const extKwh = [45, 32, 60, 28, 52, 15];
  const costCents = [11240, 10290, 12280, 10650, 14120, 2820];
  const out: Array<MeterMonthRow> = [];
  for (let i = 0; i < months.length; i++) {
    const row = new MeterMonthRow();
    row.alias = 'charger';
    row.month = months[i];
    row.meterWh = meterKwh[i] * 1000;
    row.chargerWh = chgKwh[i] * 1000;
    row.externalWh = extKwh[i] * 1000;
    row.costCents = costCents[i];
    row.adjusted = i === 4;
    out.push(row);
  }
  return out;
}

export function buildDemoHomeRows(): Array<MeterMonthRow> {
  const months = ['2026-07', '2026-08', '2026-09', '2026-10', '2026-11', '2026-12'];
  const kwh = [620, 680, 510, 460, 540, 110];
  const cents = [36200, 39840, 29400, 26520, 31280, 6360];
  const out: Array<MeterMonthRow> = [];
  for (let i = 0; i < months.length; i++) {
    const row = new MeterMonthRow();
    row.alias = 'home';
    row.month = months[i];
    row.meterWh = kwh[i] * 1000;
    row.costCents = cents[i];
    out.push(row);
  }
  return out;
}

export function buildDemoProbes(): Array<PathProbeResult> {
  const p1 = new PathProbeResult();
  p1.id = 'lan';
  p1.label = '本地直连';
  p1.baseUrl = 'https://demo.local';
  p1.ok = true;
  p1.latencyMs = 12;

  const p2 = new PathProbeResult();
  p2.id = 'edge';
  p2.label = '安全加速';
  p2.baseUrl = 'https://edge.demo.local';
  p2.ok = true;
  p2.latencyMs = 34;

  return [p1, p2];
}

export function describePendingAction(resourceId: string, actionId: string): string {
  if (resourceId === 'vehicle.primary') {
    if (actionId === 'ac_on') return '正在唤醒车辆调整空调…';
    if (actionId === 'ac_off') return '正在关闭座舱空调…';
    if (actionId === 'ac_rapid_cool') return '正在开启极速制冷…';
    if (actionId === 'ac_rapid_heat') return '正在开启极速制热…';
    if (actionId === 'defrost_set') return '正在切换前窗除霜…';
    if (actionId === 'prepare_on') return '正在启动一键备车…';
    if (actionId === 'prepare_off') return '正在取消一键备车…';
    if (actionId === 'sentry_on') return '正在开启哨兵守护…';
    if (actionId === 'sentry_off') return '正在关闭哨兵守护…';
    if (actionId === 'seat_heat') return '正在调节座椅加热…';
    if (actionId === 'seat_vent') return '正在调节座椅通风…';
    if (actionId === 'steering_heat') return '正在调节方向盘加热…';
    if (actionId === 'fridge_set') return '正在调整冷暖箱状态…';
    if (actionId === 'sunshade_set') return '正在调节电动遮阳帘…';
    if (actionId === 'refresh') return '正在同步最新车况…';
  }
  if (resourceId === 'charger.primary') {
    if (actionId === 'start') return '正在启动家充桩供电…';
    if (actionId === 'stop') return '正在安全停止充电…';
    if (actionId === 'set_target_soc') return '正在更新目标电量上限…';
    if (actionId === 'set_mode') return '正在切换充电计划模式…';
    if (actionId === 'guest_allow') return '正在签发访客充电授权…';
    if (actionId === 'guest_deny') return '正在收回访客授权…';
  }
  if (resourceId === 'room.entertainment') {
    if (actionId === 'pc_power_on') return '正在唤醒主机…';
    if (actionId === 'pc_power_off') return '正在安全关闭主机…';
    if (actionId === 'scene_cinema') return '正在切换影院氛围…';
  }
  return '正在下发安全指令…';
}

export function applyDemoCommand(
  snap: SnapshotData,
  resourceId: string,
  actionId: string,
  paramsJson: string
): string {
  const v = snap.vehicle;
  const c = snap.charger;
  const ent = snap.entertainment;
  let parsedTemp: number = -1;
  let parsedBool: boolean | undefined = undefined;
  let parsedNum: number = -1;
  let parsedStr: string = '';

  try {
    const obj = JSON.parse(paramsJson) as Record<string, Object>;
    if (typeof obj['tempC'] === 'number') {
      parsedTemp = obj['tempC'] as number;
    }
    if (typeof obj['enabled'] === 'boolean') {
      parsedBool = obj['enabled'] as boolean;
    }
    if (typeof obj['soc'] === 'number') {
      parsedNum = obj['soc'] as number;
    }
    if (typeof obj['kwh'] === 'number') {
      parsedNum = obj['kwh'] as number;
    }
    if (typeof obj['mode'] === 'string') {
      parsedStr = obj['mode'] as string;
    }
    if (typeof obj['cardId'] === 'string') {
      parsedStr = obj['cardId'] as string;
    }
    if (typeof obj['brightnessPct'] === 'number') {
      parsedNum = obj['brightnessPct'] as number;
    }
    if (typeof obj['colorTempK'] === 'number') {
      parsedNum = obj['colorTempK'] as number;
    }
  } catch (_e) {
  }

  if (resourceId === 'vehicle.primary') {
    if (actionId === 'ac_on') {
      v.acActive = true;
      v.rapidCool = false;
      v.rapidHeat = false;
      if (parsedTemp >= 16 && parsedTemp <= 31) {
        v.targetTempC = parsedTemp;
      }
      return `演示模式：空调已开启 (${v.targetTempC.toFixed(1)}°C)`;
    }
    if (actionId === 'ac_off') {
      v.acActive = false;
      v.rapidCool = false;
      v.rapidHeat = false;
      return '演示模式：空调已关闭';
    }
    if (actionId === 'ac_rapid_cool') {
      v.acActive = parsedBool !== undefined ? (parsedBool || v.acActive) : true;
      v.rapidCool = parsedBool !== undefined ? parsedBool : !v.rapidCool;
      if (v.rapidCool) {
        v.rapidHeat = false;
      }
      return v.rapidCool ? '演示模式：极速制冷已开启' : '演示模式：已退出极速制冷';
    }
    if (actionId === 'ac_rapid_heat') {
      v.acActive = parsedBool !== undefined ? (parsedBool || v.acActive) : true;
      v.rapidHeat = parsedBool !== undefined ? parsedBool : !v.rapidHeat;
      if (v.rapidHeat) {
        v.rapidCool = false;
      }
      return v.rapidHeat ? '演示模式：极速制热已开启' : '演示模式：已退出极速制热';
    }
    if (actionId === 'defrost_set') {
      v.defrostActive = parsedBool !== undefined ? parsedBool : !v.defrostActive;
      return v.defrostActive ? '演示模式：前窗除霜已开启' : '演示模式：前窗除霜已关闭';
    }
    if (actionId === 'seat_vent') {
      let seat = 'fl';
      let level = 0;
      try {
        const obj = JSON.parse(paramsJson) as Record<string, Object>;
        if (typeof obj['seat'] === 'string') seat = obj['seat'] as string;
        if (typeof obj['level'] === 'number') level = Math.max(0, Math.min(3, Math.round(obj['level'] as number)));
      } catch (_e) {
      }
      if (seat === 'fr') {
        v.seatVentPassenger = level;
        if (level > 0) v.seatHeatPassenger = 0;
      } else {
        v.seatVentDriver = level;
        if (level > 0) v.seatHeatDriver = 0;
      }
      return level > 0 ? `演示模式：${seat === 'fr' ? '副驾' : '主驾'}座椅通风 ${level} 挡` : `演示模式：已关闭${seat === 'fr' ? '副驾' : '主驾'}座椅通风`;
    }
    if (actionId === 'seat_heat') {
      let seat = 'fl';
      let level = 0;
      try {
        const obj = JSON.parse(paramsJson) as Record<string, Object>;
        if (typeof obj['seat'] === 'string') seat = obj['seat'] as string;
        if (typeof obj['level'] === 'number') level = Math.max(0, Math.min(3, Math.round(obj['level'] as number)));
      } catch (_e) {
      }
      if (seat === 'fr') {
        v.seatHeatPassenger = level;
        if (level > 0) v.seatVentPassenger = 0;
      } else {
        v.seatHeatDriver = level;
        if (level > 0) v.seatVentDriver = 0;
      }
      return level > 0 ? `演示模式：${seat === 'fr' ? '副驾' : '主驾'}座椅加热 ${level} 挡` : `演示模式：已关闭${seat === 'fr' ? '副驾' : '主驾'}座椅加热`;
    }
    if (actionId === 'steering_heat') {
      let level = v.steeringHeat ? 0 : 2;
      try {
        const obj = JSON.parse(paramsJson) as Record<string, Object>;
        if (typeof obj['level'] === 'number') level = Math.max(0, Math.min(3, Math.round(obj['level'] as number)));
      } catch (_e) {
      }
      v.steeringHeatLevel = level;
      v.steeringHeat = level > 0;
      return v.steeringHeat ? `演示模式：方向盘加热 ${level} 挡` : '演示模式：方向盘加热已关闭';
    }
    if (actionId === 'fridge_set') {
      try {
        const obj = JSON.parse(paramsJson) as Record<string, Object>;
        if (typeof obj['active'] === 'boolean') v.fridgeActive = obj['active'] as boolean;
        if (typeof obj['mode'] === 'string') v.fridgeMode = obj['mode'] as string;
        if (typeof obj['targetTempC'] === 'number') {
          const minT = v.fridgeMode === 'warm' ? 35 : 3;
          const maxT = v.fridgeMode === 'warm' ? 50 : 15;
          const t = Math.max(minT, Math.min(maxT, Math.round(obj['targetTempC'] as number)));
          v.fridgeTargetTempC = t;
          v.fridgeTempC = t;
          v.hasFridgeTemp = true;
          v.hasFridgeTargetTemp = true;
        }
      } catch (_e) {
      }
      return v.fridgeActive ? `演示模式：冷暖箱${v.fridgeMode === 'warm' ? '制热' : '制冷'} ${Math.round(v.fridgeTargetTempC)}°C` : '演示模式：冷暖箱已关闭';
    }
    if (actionId === 'sunshade_set') {
      let pos = v.sunshadePosPct;
      try {
        const obj = JSON.parse(paramsJson) as Record<string, Object>;
        if (typeof obj['posPct'] === 'number') pos = Math.max(0, Math.min(100, Math.round(obj['posPct'] as number)));
      } catch (_e) {
      }
      v.hasSunshade = true;
      v.sunshadePosPct = pos;
      v.sunshadeOpen = pos > 0;
      return pos > 0 ? `演示模式：遮阳帘已开启 ${pos}%` : '演示模式：遮阳帘已完全闭合';
    }
    if (actionId === 'prepare_on') {
      v.prepareActive = true;
      v.acActive = true;
      return '演示模式：一键备车已启动';
    }
    if (actionId === 'prepare_off') {
      v.prepareActive = false;
      return '演示模式：已取消备车';
    }
    if (actionId === 'sentry_on') {
      v.sentryActive = true;
      return '演示模式：哨兵守护已开启';
    }
    if (actionId === 'sentry_off') {
      v.sentryActive = false;
      return '演示模式：哨兵守护已关闭';
    }
    if (actionId === 'refresh') {
      return '演示模式：车况已刷新（离线脱敏）';
    }
  }

  if (resourceId === 'charger.primary') {
    if (actionId === 'start') {
      c.charging = true;
      c.statusDesc = '家充充电中';
      c.powerW = 7040;
      c.powerKw = 7.04;
      c.currentA = 31.0;
      c.sessionKwh = 12.6;
      v.charging = true;
      v.chargingState = 'charging';
      v.chargePowerKw = 7.0;
      v.hasChargePower = true;
      v.remainChargeMin = 52;
      v.chargePortOpen = true;
      v.acPlugged = true;
      return '演示模式：7kW 交流充电已启动';
    }
    if (actionId === 'stop') {
      c.charging = false;
      c.statusDesc = '谷电待命';
      c.powerW = 0;
      c.powerKw = 0;
      c.currentA = 0;
      v.charging = false;
      v.chargingState = 'idle';
      v.chargePowerKw = 0;
      v.remainChargeMin = 0;
      return '演示模式：充电已停止';
    }
    if (actionId === 'set_target_soc' && parsedNum >= 50) {
      c.targetSocPct = Math.round(parsedNum);
      return `演示模式：目标电量已设为 ${c.targetSocPct}%`;
    }
    if (actionId === 'set_mode' && parsedStr.length > 0) {
      c.mode = parsedStr;
      return `演示模式：模式已切换为 ${parsedStr}`;
    }
    if (actionId === 'set_guest_limit' && parsedNum >= 0 && parsedNum <= 100) {
      c.guestLimitKwh = parsedNum;
      return `演示模式：访客限额 ${parsedNum} kWh`;
    }
    if (actionId === 'guest_allow') {
      c.guestAllow = true;
      if (parsedNum >= 0 && parsedNum <= 100) {
        c.guestLimitKwh = parsedNum;
      }
      return '演示模式：已授权访客充电';
    }
    if (actionId === 'guest_deny') {
      c.guestAllow = false;
      return '演示模式：已收回访客授权';
    }
  }

  if (resourceId === 'room.entertainment') {
    if (actionId === 'light_toggle') {
      ent.lightOn = !ent.lightOn;
      ent.lightingStatus = ent.lightOn ? `开启 ${Math.round(ent.brightnessPct)}%` : '已关闭';
      return ent.lightOn ? '演示模式：吸顶灯已开' : '演示模式：吸顶灯已关';
    }
    if (actionId === 'mode_select' && parsedStr.length > 0) {
      ent.activeMode = parsedStr;
      return `演示模式：灯光模式 ${parsedStr}`;
    }
    if (actionId === 'light_set' && parsedNum > 0) {
      if (parsedNum <= 100) {
        ent.brightnessPct = parsedNum;
      } else {
        ent.colorTempK = parsedNum;
      }
      return '演示模式：灯光参数已更新';
    }
  }

  if (resourceId === 'room.living_room' && parsedStr.length > 0) {
    let targetTemp = -1;
    try {
      const obj = JSON.parse(paramsJson) as Record<string, Object>;
      if (typeof obj['temperature'] === 'number') {
        targetTemp = Math.max(16, Math.min(30, Math.round(obj['temperature'] as number)));
      }
    } catch (_e) {
    }
    for (let i = 0; i < snap.livingRoom.cards.length; i++) {
      const card = snap.livingRoom.cards[i];
      if (card.id === parsedStr) {
        if (actionId === 'set_temperature' && targetTemp >= 16) {
          card.temperature = targetTemp;
          card.hasTemperature = true;
          return `演示模式：${card.title} 已设为 ${targetTemp}°C`;
        }
        card.state = card.state === 'on' ? 'off' : 'on';
        return `演示模式：${card.title} 已切换`;
      }
    }
  }

  return '演示模式：操作已完成';
}

function makeDemoRule(
  id: string,
  name: string,
  desc: string,
  category: string,
  enabled: boolean,
  trigKind: string,
  trigArg: string,
  trigNum: number,
  condKinds: Array<string>,
  condVals: Array<number>,
  acts: Array<Array<string>>,
  lastStatus: string,
  lastMessage: string,
  lastTsOffsetSec: number
): AutomationRule {
  const r = new AutomationRule();
  r.id = id;
  r.name = name;
  r.description = desc;
  r.category = category;
  r.enabled = enabled;
  r.cooldownSec = 1800;
  const nowSec = Math.floor(Date.now() / 1000);
  r.lastTriggeredAt = lastTsOffsetSec > 0 ? nowSec - lastTsOffsetSec : 0;
  r.lastStatus = lastStatus;
  r.lastMessage = lastMessage;

  const t = new AutomationTrigger();
  t.kind = trigKind;
  if (trigKind === 'schedule') {
    t.timeHhmm = trigArg;
    t.weekdays = [1, 2, 3, 4, 5];
  } else if (trigKind === 'geofence') {
    t.zone = trigArg;
  } else if (trigKind === 'temp_below' || trigKind === 'temp_above') {
    t.thresholdC = trigNum;
  } else if (trigKind === 'vehicle_soc_below') {
    t.socPct = trigNum;
  }
  r.trigger = t;

  for (let i = 0; i < condKinds.length; i++) {
    const c = new AutomationCondition();
    c.kind = condKinds[i];
    c.value = i < condVals.length ? condVals[i] : 0;
    r.conditions.push(c);
  }
  for (let i = 0; i < acts.length; i++) {
    const a = new AutomationAction();
    a.resourceId = acts[i][0];
    a.actionId = acts[i][1];
    a.paramsJson = acts[i][2];
    a.label = acts[i][3];
    r.actions.push(a);
  }
  return r;
}

export function buildDemoAutomations(): Array<AutomationRule> {
  return [
    makeDemoRule(
      'preset_winter_commute',
      '冬季低温上班备车',
      '工作日 07:40 若车外气温 ≤ 8°C 且停泊家中，自动一键备车并除霜',
      'comfort',
      true,
      'schedule',
      '07:40',
      0,
      ['at_home', 'outside_temp_below'],
      [0, 8],
      [
        ['vehicle.primary', 'prepare_on', '{}', '一键备车预热'],
        ['vehicle.primary', 'defrost_set', '{"enabled":true}', '开启前窗除霜']
      ],
      'ok',
      '一键备车预热 已执行；开启前窗除霜 已执行',
      14400
    ),
    makeDemoRule(
      'preset_valley_charge',
      '22:00 谷电自动补能',
      '进入谷电时段且已插枪、电量低于 85% 时切谷电定时并启动充电',
      'energy',
      true,
      'tou_valley',
      '',
      0,
      ['plugged', 'soc_below'],
      [0, 85],
      [
        ['charger.primary', 'set_mode', '{"mode":"谷电定时(22:00)"}', '切谷电定时'],
        ['charger.primary', 'start', '{}', '启动家充供电']
      ],
      'ok',
      '切谷电定时 已执行；启动家充供电 已执行',
      43200
    ),
    makeDemoRule(
      'preset_away_sentry',
      '离家停泊开启哨兵',
      '车辆离开家庭围栏并落锁后，自动开启哨兵守护',
      'security',
      true,
      'geofence',
      'away',
      0,
      ['locked'],
      [0],
      [['vehicle.primary', 'sentry_on', '{}', '开启哨兵守护']],
      'ok',
      '开启哨兵守护 已执行',
      86400
    ),
    makeDemoRule(
      'preset_summer_cool',
      '高温暴晒自动降温',
      '座舱温度 ≥ 36°C 且已锁车停泊时，开启极速制冷',
      'climate',
      false,
      'temp_above',
      '',
      36,
      ['locked'],
      [0],
      [['vehicle.primary', 'ac_rapid_cool', '{"enabled":true}', '开启极速制冷']],
      '',
      '待命中',
      0
    ),
    makeDemoRule(
      'preset_home_welcome',
      '夜间到家开灯迎宾',
      '18:00–23:30 驾车回到家中围栏，自动切换娱乐室日常灯光',
      'home',
      false,
      'geofence',
      'home',
      0,
      ['evening_window'],
      [0],
      [['room.entertainment', 'mode_select', '{"mode":"daily"}', '娱乐室日常灯光']],
      '',
      '待命中',
      0
    )
  ];
}

export function buildDemoAutomationRuns(rules: Array<AutomationRule>): Array<AutomationRun> {
  const nowSec = Math.floor(Date.now() / 1000);
  const runs: Array<AutomationRun> = [];
  for (let i = 0; i < rules.length; i++) {
    const r = rules[i];
    if (r.lastTriggeredAt > 0) {
      const run = new AutomationRun();
      run.id = i + 1;
      run.ruleId = r.id;
      run.ruleName = r.name;
      run.triggerSource = `trigger:${r.trigger.kind}`;
      run.status = r.lastStatus;
      run.summary = r.lastMessage;
      run.executedAt = r.lastTriggeredAt > 0 ? r.lastTriggeredAt : nowSec - (i + 1) * 3600;
      runs.push(run);
    }
  }
  return runs;
}

export function executeDemoAutomation(snap: SnapshotData, rule: AutomationRule, dryRun: boolean): string {
  const parts: Array<string> = [];
  for (let i = 0; i < rule.actions.length; i++) {
    const act = rule.actions[i];
    if (dryRun) {
      parts.push(`演练通过：${act.label.length > 0 ? act.label : act.actionId}`);
    } else {
      applyDemoCommand(snap, act.resourceId, act.actionId, act.paramsJson);
      parts.push(`${act.label.length > 0 ? act.label : act.actionId} 已执行`);
    }
  }
  return parts.join('；');
}

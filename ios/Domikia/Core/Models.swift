import Foundation

public struct TirePressures: Sendable, Equatable {
    public var fl: Double = 0
    public var fr: Double = 0
    public var rl: Double = 0
    public var rr: Double = 0
    public init() {}
}

public struct TireTemps: Sendable, Equatable {
    public var fl: Double = -99
    public var fr: Double = -99
    public var rl: Double = -99
    public var rr: Double = -99
    public init() {}
}

public struct VehicleState: Sendable, Equatable {
    public var name: String = "我的座驾"
    public var source: String = "ha"
    public var online: Bool = false
    public var home: Bool = false
    public var hasHome: Bool = false
    public var socPct: Double = 0
    public var hasSoc: Bool = false
    public var limitSocPct: Double = 92
    public var hasLimitSoc: Bool = false
    public var chargingState: String = ""
    public var charging: Bool = false
    public var cltcRangeKm: Double = 0
    public var comprehensiveRangeKm: Double = 0
    public var hasComprehensiveRange: Bool = false
    public var personalizedRangeKm: Double = 0
    public var hasPersonalizedRange: Bool = false
    public var fullRangeMonthKm: Double = 0
    public var cautiousRangeKm: Double = 0
    public var learningStatus: String = ""
    public var odometerKm: Double = 0
    public var cabinTempC: Double = 0
    public var hasCabinTemp: Bool = false
    public var targetTempC: Double = 24
    public var hasTargetTemp: Bool = false
    public var outsideTempC: Double = 0
    public var hasOutsideTemp: Bool = false
    public var insidePm25: Double = 0
    public var hasPm25: Bool = false
    public var tiresBar: TirePressures = TirePressures()
    public var tires: TirePressures = TirePressures()
    public var tireTempsC: TireTemps = TireTemps()
    public var prepareActive: Bool = false
    public var sentryActive: Bool = false
    public var moving: Bool = false
    public var moveStatus: Double = 0
    public var speedKmh: Double = 0
    public var gear: Double = 0
    public var chargePowerKw: Double = 0
    public var hasChargePower: Bool = false
    public var chargeVoltageV: Double = 0
    public var chargeCurrentA: Double = 0
    public var remainChargeMin: Double = 0
    public var acPortOpen: Bool = false
    public var dcPortOpen: Bool = false
    public var chargePortOpen: Bool = false
    public var acPlugged: Bool = false
    public var dcPlugged: Bool = false
    public var acActive: Bool = false
    public var hvacKnown: Bool = false
    public var rapidCool: Bool = false
    public var rapidHeat: Bool = false
    public var defrostActive: Bool = false
    public var steeringHeat: Bool = false
    public var steeringHeatLevel: Int = 0
    public var sunshadeOpen: Bool = false
    public var hasSunshade: Bool = false
    public var sunshadePosPct: Double = 0
    public var seatHeatDriver: Int = 0
    public var seatHeatPassenger: Int = 0
    public var seatVentDriver: Int = 0
    public var seatVentPassenger: Int = 0
    public var locked: Bool = true
    public var hasLocked: Bool = false
    public var trunkOpen: Bool = false
    public var doorsFlOpen: Bool = false
    public var doorsFrOpen: Bool = false
    public var doorsRlOpen: Bool = false
    public var doorsRrOpen: Bool = false
    public var windowsFlOpen: Bool = false
    public var windowsFrOpen: Bool = false
    public var windowsRlOpen: Bool = false
    public var windowsRrOpen: Bool = false
    public var fridgeActive: Bool = false
    public var fridgeMode: String = ""
    public var fridgeTempC: Double = 0
    public var hasFridgeTemp: Bool = false
    public var fridgeTargetTempC: Double = 50
    public var hasFridgeTargetTemp: Bool = false
    public var avgConsumptionKwh: Double = 0
    public var hasAvgConsumption: Bool = false
    public var totalAvgConsumptionKwh: Double = 0
    public var batteryTempC: Double = 0
    public var hasBatteryTemp: Bool = false
    public var sohPct: Double = 0
    public var hasSoh: Bool = false
    public var insideHumidity: Double = 0
    public var hasHumidity: Bool = false
    public var insideCo2: Double = 0
    public var hasCo2: Bool = false
    public var fragranceActive: Bool = false
    public var hasFragrance: Bool = false
    public var stale: Bool = true
    public var controlRev: Int = 0

    public init() {}
}

public struct ChargerState: Sendable, Equatable {
    public var statusCode: Int = 0
    public var statusDesc: String = "未知"
    public var plugged: Bool = false
    public var charging: Bool = false
    public var vehicleTag: String = "idle"
    public var vehicleLabel: String = "未插枪"
    public var mode: String = ""
    public var targetSocPct: Double = 90
    public var effectiveMaxSocPct: Double = 92
    public var powerW: Double = 0
    public var powerKw: Double = 0
    public var hasPower: Bool = false
    public var voltageV: Double = 0
    public var currentA: Double = 0
    public var sessionWh: Double = 0
    public var sessionKwh: Double = 0
    public var efficiencyPct: Double = 0
    public var monthKwh: Double = 0
    public var totalKwh: Double = 0
    public var guestAllow: Bool = false
    public var guestAlert: Bool = false
    public var guestLimitKwh: Double = 0
    public var tokenDays: Int = 0
    public var plugCycleId: String = ""
    public var stale: Bool = true
    public var controlRev: Int = 0

    public init() {}
}

public struct EnergySummaryState: Sendable, Equatable {
    public var homeMeterYearKwh: Double = 0
    public var homeMeterYearCostRmb: Double = 0
    public var chargerMeterYearKwh: Double = 0
    public var chargerMeterYearCost: Double = 0
    public var chargerMeterMonthKwh: Double = 0
    public var lastedDate: String = ""
    public var settledMeterKwh: Double = 0
    public var settledChargerKwh: Double = 0
    public var netLossKwh: Double = 0
    public var efficiencyPct: Double = 0
    public var hasEfficiency: Bool = false
    public var trackedHomeKwh: Double = 0
    public var trackedExternalKwh: Double = 0
    public var homeSharePct: Double = 0
    public var hasHomeShare: Bool = false
    public var estimatedSavedRmb: Double = 0
    public var stale: Bool = true

    public init() {}
}

public struct MeterMonthRow: Sendable, Equatable, Identifiable {
    public var alias: String = ""
    public var month: String = ""
    public var meterWh: Double = 0
    public var chargerWh: Double = 0
    public var externalWh: Double = 0
    public var costCents: Double = 0
    public var adjusted: Bool = false
    public var lossWh: Double = 0
    public var pendingWh: Double = 0
    public var statusKind: String = ""
    public var homeSharePct: Double = 0

    public var id: String { "\(alias)_\(month)" }
    public init() {}
}

public struct EntertainmentState: Sendable, Equatable {
    public var pcOnline: Bool = false
    public var pcStage: String = "未知"
    public var lightOn: Bool = false
    public var lightingStatus: String = ""
    public var activeMode: String = ""
    public var brightnessPct: Double = 0
    public var colorTempK: Double = 4000
    public var tvState: String = "off"
    public var tvSource: String = ""
    public var tvVolume: Double = 0
    public var atvState: String = "off"
    public var atvKeyboardFocus: Bool = false
    public var speakerState: String = "idle"
    public var stale: Bool = true
    public var controlRev: Int = 0

    public init() {}
}

public struct LivingRoomCard: Sendable, Equatable, Identifiable {
    public var id: String = ""
    public var title: String = ""
    public var type: String = ""
    public var state: String = "unknown"
    public var temperature: Double = 0
    public var hasTemperature: Bool = false
    public var hvacMode: String = ""
    public var brightness: Double = 0

    public init() {}
}

public struct LivingRoomState: Sendable, Equatable {
    public var name: String = "客厅"
    public var cards: [LivingRoomCard] = []
    public var stale: Bool = true
    public var controlRev: Int = 0

    public init() {}
}

public struct SnapshotData: Sendable, Equatable {
    public var epoch: String = ""
    public var generatedAt: Int = 0
    public var upstreamConnected: Bool = false
    public var vehicle: VehicleState = VehicleState()
    public var charger: ChargerState = ChargerState()
    public var energy: EnergySummaryState = EnergySummaryState()
    public var entertainment: EntertainmentState = EntertainmentState()
    public var livingRoom: LivingRoomState = LivingRoomState()

    public init() {}
}

public struct PathProbeResult: Sendable, Equatable, Identifiable {
    public var id: String = ""
    public var label: String = ""
    public var baseUrl: String = ""
    public var ok: Bool = false
    public var latencyMs: Int = 0

    public init(id: String = "", label: String = "", baseUrl: String = "", ok: Bool = false, latencyMs: Int = 0) {
        self.id = id
        self.label = label
        self.baseUrl = baseUrl
        self.ok = ok
        self.latencyMs = latencyMs
    }
}

public struct CommandResult: Sendable, Equatable {
    public var commandId: String = ""
    public var resourceId: String = ""
    public var actionId: String = ""
    public var securityLevel: String = "L1"
    public var status: String = ""
    public var message: String = ""
    public var controlRev: Int = 0

    public init() {}
}

public struct ChallengeResult: Sendable, Equatable {
    public var challengeId: String = ""
    public var nonce: String = ""
    public var expiresAt: Int = 0
    public var expectedControlRev: Int = 0
    public var plugCycleId: String = ""
    public var paramsHash: String = ""

    public init() {}
}

public struct PairOutcome: Sendable, Equatable {
    public var deviceId: String = ""
    public var accessToken: String = ""
    public var refreshToken: String = ""
    public var actionKeyPolicy: String = "legacy"
    public var actionKeyVersion: Int = 1

    public init() {}
}

public struct ActionKeyStatus: Sendable, Equatable {
    public var deviceId: String = ""
    public var actionKeyVersion: Int = 1
    public var actionKeyPolicy: String = "legacy"
    public var actionPubHash: String = ""

    public init() {}
}

public struct ActionKeyChallengeResult: Sendable, Equatable {
    public var challengeId: String = ""
    public var nonce: String = ""
    public var expiresAt: Int = 0
    public var oldKeyVersion: Int = 1
    public var newPubHash: String = ""

    public init() {}
}

public struct RefreshOutcome: Sendable, Equatable {
    public var accessToken: String = ""
    public var refreshToken: String = ""

    public init() {}
}

public struct ValleyTariffStatus: Sendable, Equatable {
    public var inValley: Bool = false
    public var tierLabel: String = "峰电"
    public var windowText: String = "22:00 – 08:00"
    public var nextSwitchText: String = "22:00 转谷"
    public var countdownText: String = ""
    public var priceText: String = "¥0.60/度"
    public var shortBadge: String = "峰 ¥0.60"

    public init() {}
}

public struct AutomationTrigger: Sendable, Equatable {
    public var kind: String = "manual"
    public var timeHhmm: String = "07:40"
    public var weekdays: [Int] = []
    public var thresholdC: Double = 8
    public var socPct: Double = 80
    public var zone: String = "away"

    public init() {}
}

public struct AutomationCondition: Sendable, Equatable {
    public var kind: String = ""
    public var value: Double = 0

    public init(kind: String = "", value: Double = 0) {
        self.kind = kind
        self.value = value
    }
}

public struct AutomationAction: Sendable, Equatable {
    public var resourceId: String = "vehicle.primary"
    public var actionId: String = "prepare_on"
    public var paramsJson: String = "{}"
    public var label: String = ""

    public init(resourceId: String = "vehicle.primary", actionId: String = "prepare_on", paramsJson: String = "{}", label: String = "") {
        self.resourceId = resourceId
        self.actionId = actionId
        self.paramsJson = paramsJson
        self.label = label
    }
}

public struct AutomationRule: Sendable, Equatable, Identifiable {
    public var id: String = ""
    public var name: String = ""
    public var description: String = ""
    public var category: String = "linkage"
    public var enabled: Bool = false
    public var trigger: AutomationTrigger = AutomationTrigger()
    public var conditions: [AutomationCondition] = []
    public var actions: [AutomationAction] = []
    public var cooldownSec: Int = 1800
    public var lastTriggeredAt: Int = 0
    public var lastStatus: String = ""
    public var lastMessage: String = ""

    public init() {}
}

public struct AutomationRun: Sendable, Equatable, Identifiable {
    public var id: Int = 0
    public var ruleId: String = ""
    public var ruleName: String = ""
    public var triggerSource: String = ""
    public var status: String = ""
    public var summary: String = ""
    public var executedAt: Int = 0

    public init() {}
}

public struct AutomationsPayload: Sendable, Equatable {
    public var rules: [AutomationRule] = []
    public var runs: [AutomationRun] = []

    public init() {}
}

// MARK: - JSON Extraction Helpers

public func jsonDict(_ value: Any?) -> [String: Any]? {
    value as? [String: Any]
}

public func jsonStr(_ dict: [String: Any]?, _ key: String, fallback: String = "") -> String {
    guard let s = dict?[key] as? String else { return fallback }
    return s
}

public func safeRoundedInt(_ d: Double, fallback: Int = 0) -> Int {
    guard d.isFinite && abs(d) < 9.0e15 else { return fallback }
    return Int(d.rounded())
}

public func jsonNum(_ dict: [String: Any]?, _ key: String, fallback: Double = 0) -> Double {
    guard let raw = dict?[key] else { return fallback }
    if let n = raw as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() {
        let d = n.doubleValue
        return d.isFinite ? d : fallback
    }
    return fallback
}

public func jsonInt(_ dict: [String: Any]?, _ key: String, fallback: Int = 0) -> Int {
    guard let raw = dict?[key] else { return fallback }
    if let n = raw as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() {
        return safeRoundedInt(n.doubleValue, fallback: fallback)
    }
    return fallback
}

public func jsonHasNum(_ dict: [String: Any]?, _ key: String) -> Bool {
    guard let raw = dict?[key] else { return false }
    if let n = raw as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() {
        return n.doubleValue.isFinite
    }
    return false
}

public func jsonHasBool(_ dict: [String: Any]?, _ key: String) -> Bool {
    guard let n = dict?[key] as? NSNumber else { return false }
    return CFGetTypeID(n) == CFBooleanGetTypeID()
}

public func jsonBool(_ dict: [String: Any]?, _ key: String, fallback: Bool = false) -> Bool {
    guard let n = dict?[key] as? NSNumber, CFGetTypeID(n) == CFBooleanGetTypeID() else {
        return fallback
    }
    return n.boolValue
}

// MARK: - Snapshot & Module Parsers

public func parseVehicleModule(_ mod: [String: Any]) -> VehicleState {
    var out = VehicleState()
    out.stale = jsonBool(mod, "stale", fallback: true)
    out.controlRev = jsonInt(mod, "controlRev", fallback: 0)
    guard let data = jsonDict(mod["data"]) else { return out }

    out.name = jsonStr(data, "name", fallback: "我的座驾")
    out.source = jsonStr(data, "source", fallback: "ha")
    out.online = jsonBool(data, "online", fallback: false)
    out.hasHome = jsonHasBool(data, "home")
    out.home = jsonBool(data, "home", fallback: false)
    out.hasSoc = jsonHasNum(data, "socPct")
    out.socPct = jsonNum(data, "socPct", fallback: 0)
    out.hasLimitSoc = jsonHasNum(data, "limitSocPct")
    out.limitSocPct = jsonNum(data, "limitSocPct", fallback: 92)
    out.chargingState = jsonStr(data, "chargingState")
    out.charging = out.chargingState == "charging"
    out.cltcRangeKm = jsonNum(data, "cltcRangeKm", fallback: 0)
    out.hasComprehensiveRange = jsonHasNum(data, "comprehensiveRangeKm")
    out.comprehensiveRangeKm = jsonNum(data, "comprehensiveRangeKm", fallback: 0)
    out.hasPersonalizedRange = jsonHasNum(data, "personalizedRangeKm")
    out.personalizedRangeKm = jsonNum(data, "personalizedRangeKm", fallback: 0)
    out.fullRangeMonthKm = jsonNum(data, "fullRangeMonthKm", fallback: 0)
    out.cautiousRangeKm = jsonNum(data, "cautiousRangeKm", fallback: 0)
    out.learningStatus = jsonStr(data, "learningStatus")
    out.odometerKm = jsonNum(data, "odometerKm", fallback: 0)
    out.hasCabinTemp = jsonHasNum(data, "cabinTempC")
    out.cabinTempC = jsonNum(data, "cabinTempC", fallback: 0)
    out.hasTargetTemp = jsonHasNum(data, "targetTempC")
    out.targetTempC = jsonNum(data, "targetTempC", fallback: 24)
    out.hasOutsideTemp = jsonHasNum(data, "outsideTempC")
    out.outsideTempC = jsonNum(data, "outsideTempC", fallback: 0)
    out.hasPm25 = jsonHasNum(data, "insidePm25")
    out.insidePm25 = jsonNum(data, "insidePm25", fallback: 0)
    out.prepareActive = jsonBool(data, "prepareActive", fallback: false)
    out.sentryActive = jsonBool(data, "sentryActive", fallback: false)
    out.moving = jsonBool(data, "moving", fallback: false)
    out.moveStatus = jsonNum(data, "moveStatus", fallback: 0)
    out.speedKmh = jsonNum(data, "speedKmh", fallback: 0)
    out.gear = jsonNum(data, "gear", fallback: 0)
    out.hasChargePower = jsonHasNum(data, "chargePowerKw")
    out.chargePowerKw = jsonNum(data, "chargePowerKw", fallback: 0)
    out.chargeVoltageV = jsonNum(data, "chargeVoltageV", fallback: 0)
    out.chargeCurrentA = jsonNum(data, "chargeCurrentA", fallback: 0)
    out.remainChargeMin = jsonNum(data, "remainChargeMin", fallback: 0)
    out.acPortOpen = jsonBool(data, "acPortOpen", fallback: false)
    out.dcPortOpen = jsonBool(data, "dcPortOpen", fallback: false)
    out.chargePortOpen = jsonBool(data, "chargePortOpen", fallback: false)
    out.acPlugged = jsonBool(data, "acPlugged", fallback: false)
    out.dcPlugged = jsonBool(data, "dcPlugged", fallback: false)
    out.acActive = jsonBool(data, "acActive", fallback: false)
    out.hvacKnown = jsonHasBool(data, "hvacKnown")
        ? jsonBool(data, "hvacKnown", fallback: false)
        : jsonHasNum(data, "cabinTempC")
    out.rapidCool = jsonBool(data, "rapidCool", fallback: false)
    out.rapidHeat = jsonBool(data, "rapidHeat", fallback: false)
    out.defrostActive = jsonBool(data, "defrostActive", fallback: false)
    out.steeringHeat = jsonBool(data, "steeringHeat", fallback: false)
    out.steeringHeatLevel = jsonInt(data, "steeringHeatLevel", fallback: out.steeringHeat ? 1 : 0)
    out.hasSunshade = jsonHasNum(data, "sunshadePosPct") || jsonHasBool(data, "sunshadeOpen")
    out.sunshadeOpen = jsonBool(data, "sunshadeOpen", fallback: false)
    out.sunshadePosPct = jsonHasNum(data, "sunshadePosPct")
        ? jsonNum(data, "sunshadePosPct", fallback: 0)
        : (out.sunshadeOpen ? 100 : 0)

    if let sh = jsonDict(data["seatHeat"]) {
        out.seatHeatDriver = jsonInt(sh, "fl", fallback: 0)
        out.seatHeatPassenger = jsonInt(sh, "fr", fallback: 0)
    }
    if let sv = jsonDict(data["seatVent"]) {
        out.seatVentDriver = jsonInt(sv, "fl", fallback: 0)
        out.seatVentPassenger = jsonInt(sv, "fr", fallback: 0)
    }
    out.hasLocked = jsonHasBool(data, "locked")
    out.locked = jsonBool(data, "locked", fallback: true)
    out.trunkOpen = jsonBool(data, "trunkOpen", fallback: false)

    if let doors = jsonDict(data["doorsOpen"]) {
        out.doorsFlOpen = jsonBool(doors, "fl", fallback: false)
        out.doorsFrOpen = jsonBool(doors, "fr", fallback: false)
        out.doorsRlOpen = jsonBool(doors, "rl", fallback: false)
        out.doorsRrOpen = jsonBool(doors, "rr", fallback: false)
    }
    if let wins = jsonDict(data["windowsOpen"]) {
        out.windowsFlOpen = jsonBool(wins, "fl", fallback: false)
        out.windowsFrOpen = jsonBool(wins, "fr", fallback: false)
        out.windowsRlOpen = jsonBool(wins, "rl", fallback: false)
        out.windowsRrOpen = jsonBool(wins, "rr", fallback: false)
    }
    out.fridgeActive = jsonBool(data, "fridgeActive", fallback: false)
    out.fridgeMode = jsonStr(data, "fridgeMode")
    out.hasFridgeTemp = jsonHasNum(data, "fridgeTempC")
    out.fridgeTempC = jsonNum(data, "fridgeTempC", fallback: 0)
    out.hasFridgeTargetTemp = jsonHasNum(data, "fridgeTargetTempC")
    out.fridgeTargetTempC = jsonNum(data, "fridgeTargetTempC", fallback: 50)
    out.hasAvgConsumption = jsonHasNum(data, "avgConsumptionKwh")
    out.avgConsumptionKwh = jsonNum(data, "avgConsumptionKwh", fallback: 0)
    out.totalAvgConsumptionKwh = jsonNum(data, "totalAvgConsumptionKwh", fallback: 0)
    out.hasBatteryTemp = jsonHasNum(data, "batteryTempC")
    out.batteryTempC = jsonNum(data, "batteryTempC", fallback: 0)
    out.hasSoh = jsonHasNum(data, "sohPct")
    out.sohPct = jsonNum(data, "sohPct", fallback: 0)
    out.hasHumidity = jsonHasNum(data, "insideHumidity")
    out.insideHumidity = jsonNum(data, "insideHumidity", fallback: 0)
    out.hasCo2 = jsonHasNum(data, "insideCo2")
    out.insideCo2 = jsonNum(data, "insideCo2", fallback: 0)
    out.hasFragrance = jsonHasBool(data, "fragranceActive")
    out.fragranceActive = jsonBool(data, "fragranceActive", fallback: false)

    if let tires = jsonDict(data["tiresBar"]) {
        out.tiresBar.fl = jsonNum(tires, "fl", fallback: 0)
        out.tiresBar.fr = jsonNum(tires, "fr", fallback: 0)
        out.tiresBar.rl = jsonNum(tires, "rl", fallback: 0)
        out.tiresBar.rr = jsonNum(tires, "rr", fallback: 0)
        out.tires = out.tiresBar
    }
    if let temps = jsonDict(data["tireTempsC"]) {
        out.tireTempsC.fl = jsonNum(temps, "fl", fallback: -99)
        out.tireTempsC.fr = jsonNum(temps, "fr", fallback: -99)
        out.tireTempsC.rl = jsonNum(temps, "rl", fallback: -99)
        out.tireTempsC.rr = jsonNum(temps, "rr", fallback: -99)
    }
    return out
}

public func parseChargerModule(_ mod: [String: Any]) -> ChargerState {
    var out = ChargerState()
    out.stale = jsonBool(mod, "stale", fallback: true)
    out.controlRev = jsonInt(mod, "controlRev", fallback: 0)
    guard let data = jsonDict(mod["data"]) else { return out }

    out.statusCode = jsonInt(data, "statusCode", fallback: 0)
    out.statusDesc = jsonStr(data, "statusDesc", fallback: "未知")
    out.plugged = jsonBool(data, "plugged", fallback: false)
    out.charging = jsonBool(data, "charging", fallback: false)
    out.vehicleTag = jsonStr(data, "vehicleTag", fallback: "idle")
    out.vehicleLabel = jsonStr(data, "vehicleLabel", fallback: out.plugged ? "已插枪" : "未插枪")
    out.mode = jsonStr(data, "mode")
    out.targetSocPct = jsonNum(data, "targetSocPct", fallback: 90)
    out.effectiveMaxSocPct = jsonNum(data, "effectiveMaxSocPct", fallback: 92)
    out.hasPower = jsonHasNum(data, "powerW")
    out.powerW = jsonNum(data, "powerW", fallback: 0)
    out.powerKw = out.powerW / 1000.0
    out.voltageV = jsonNum(data, "voltageV", fallback: 0)
    out.currentA = jsonNum(data, "currentA", fallback: 0)
    out.sessionWh = jsonNum(data, "sessionWh", fallback: 0)
    out.sessionKwh = out.sessionWh / 1000.0
    out.efficiencyPct = jsonNum(data, "efficiencyPct", fallback: 0)
    out.monthKwh = jsonNum(data, "monthKwh", fallback: 0)
    out.totalKwh = jsonNum(data, "totalKwh", fallback: 0)
    out.guestAllow = jsonBool(data, "guestAllow", fallback: false)
    out.guestAlert = jsonBool(data, "guestAlert", fallback: false)
    out.guestLimitKwh = jsonNum(data, "guestLimitKwh", fallback: 0)
    out.tokenDays = jsonInt(data, "tokenDays", fallback: 0)
    out.plugCycleId = jsonStr(data, "plugCycleId")
    return out
}

public func parseEnergyModule(_ mod: [String: Any]) -> EnergySummaryState {
    var out = EnergySummaryState()
    out.stale = jsonBool(mod, "stale", fallback: true)
    guard let data = jsonDict(mod["data"]) else { return out }

    out.homeMeterYearKwh = jsonNum(data, "homeMeterYearKwh", fallback: 0)
    out.homeMeterYearCostRmb = jsonNum(data, "homeMeterYearCostRmb", fallback: 0)
    out.chargerMeterYearKwh = jsonNum(data, "chargerMeterYearKwh", fallback: 0)
    out.chargerMeterYearCost = jsonNum(data, "chargerMeterYearCost", fallback: 0)
    out.chargerMeterMonthKwh = jsonNum(data, "chargerMeterMonthKwh", fallback: 0)
    out.lastedDate = jsonStr(data, "lastedDate")
    out.settledMeterKwh = jsonNum(data, "settledMeterKwh", fallback: 0)
    out.settledChargerKwh = jsonNum(data, "settledChargerKwh", fallback: 0)
    out.netLossKwh = jsonNum(data, "netLossKwh", fallback: 0)
    out.hasEfficiency = jsonHasNum(data, "efficiencyPct")
    out.efficiencyPct = jsonNum(data, "efficiencyPct", fallback: 0)
    out.trackedHomeKwh = jsonNum(data, "trackedHomeKwh", fallback: 0)
    out.trackedExternalKwh = jsonNum(data, "trackedExternalKwh", fallback: 0)
    out.hasHomeShare = jsonHasNum(data, "homeSharePct")
    out.homeSharePct = jsonNum(data, "homeSharePct", fallback: 0)
    out.estimatedSavedRmb = jsonNum(data, "estimatedSavedRmb", fallback: 0)
    return out
}

public func parseEntertainmentModule(_ mod: [String: Any]) -> EntertainmentState {
    var out = EntertainmentState()
    out.stale = jsonBool(mod, "stale", fallback: true)
    out.controlRev = jsonInt(mod, "controlRev", fallback: 0)
    guard let data = jsonDict(mod["data"]) else { return out }

    out.pcOnline = jsonBool(data, "pcOnline", fallback: false)
    out.pcStage = jsonStr(data, "pcStage", fallback: "未知")
    out.lightOn = jsonBool(data, "lightOn", fallback: false)
    out.lightingStatus = jsonStr(data, "lightingStatus")
    out.activeMode = jsonStr(data, "activeMode")
    out.brightnessPct = jsonNum(data, "brightnessPct", fallback: 0)
    out.colorTempK = jsonNum(data, "colorTempK", fallback: 4000)
    out.tvState = jsonStr(data, "tvState", fallback: "off")
    out.tvSource = jsonStr(data, "tvSource")
    out.tvVolume = jsonNum(data, "tvVolume", fallback: 0)
    out.atvState = jsonStr(data, "atvState", fallback: "off")
    out.atvKeyboardFocus = jsonBool(data, "atvKeyboardFocus", fallback: false)
    out.speakerState = jsonStr(data, "speakerState", fallback: "idle")
    return out
}

public func parseLivingRoomModule(_ mod: [String: Any]) -> LivingRoomState {
    var out = LivingRoomState()
    out.stale = jsonBool(mod, "stale", fallback: true)
    out.controlRev = jsonInt(mod, "controlRev", fallback: 0)
    guard let data = jsonDict(mod["data"]) else { return out }

    out.name = jsonStr(data, "name", fallback: "客厅")
    guard let cardsObj = jsonDict(data["cards"]) else { return out }

    let cardDefs: [(String, String, String)] = [
        ("living_ac", "客厅空调", "control.climate"),
        ("living_main_light", "客厅大灯", "control.light"),
        ("living_spot_light", "客厅边灯", "control.light"),
    ]
    out.cards = cardDefs.map { def in
        var card = LivingRoomCard()
        card.id = def.0
        card.title = def.1
        card.type = def.2
        if let cardRaw = jsonDict(cardsObj[def.0]) {
            card.state = jsonStr(cardRaw, "state", fallback: "unknown")
            card.hasTemperature = jsonHasNum(cardRaw, "temperature")
            card.temperature = jsonNum(cardRaw, "temperature", fallback: 0)
            card.hvacMode = jsonStr(cardRaw, "hvacMode")
            card.brightness = jsonNum(cardRaw, "brightness", fallback: 0)
        }
        return card
    }
    return out
}

public func parseSnapshotDict(_ root: [String: Any]) -> SnapshotData {
    var snap = SnapshotData()
    snap.epoch = jsonStr(root, "epoch")
    snap.generatedAt = jsonInt(root, "generatedAt", fallback: 0)
    snap.upstreamConnected = jsonBool(root, "upstreamConnected", fallback: false)
    guard let mods = jsonDict(root["modules"]) else { return snap }

    if let veh = jsonDict(mods["vehicle.primary"]) { snap.vehicle = parseVehicleModule(veh) }
    if let chg = jsonDict(mods["charger.primary"]) { snap.charger = parseChargerModule(chg) }
    if let eng = jsonDict(mods["energy.summary"]) { snap.energy = parseEnergyModule(eng) }
    if let ent = jsonDict(mods["room.entertainment"]) { snap.entertainment = parseEntertainmentModule(ent) }
    if let liv = jsonDict(mods["room.living_room"]) { snap.livingRoom = parseLivingRoomModule(liv) }
    return snap
}

public func parseSnapshotData(from data: Data) -> SnapshotData {
    guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
        return SnapshotData()
    }
    return parseSnapshotDict(root)
}

public func parseMeterRows(from data: Data) -> [MeterMonthRow] {
    guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let arr = root["rows"] as? [[String: Any]] else {
        return []
    }
    return arr.map { rec in
        var row = MeterMonthRow()
        row.alias = jsonStr(rec, "alias")
        row.month = jsonStr(rec, "month")
        row.meterWh = jsonNum(rec, "meterWh", fallback: 0)
        row.chargerWh = jsonNum(rec, "chargerWh", fallback: 0)
        row.externalWh = jsonNum(rec, "externalWh", fallback: 0)
        row.costCents = jsonNum(rec, "costCents", fallback: 0)
        row.adjusted = jsonBool(rec, "adjusted", fallback: false)
        row.lossWh = jsonNum(rec, "lossWh", fallback: 0)
        row.pendingWh = jsonNum(rec, "pendingWh", fallback: 0)
        row.statusKind = jsonStr(rec, "statusKind")
        row.homeSharePct = jsonNum(rec, "homeSharePct", fallback: 0)
        return row
    }
}

public func parseAutomationRuleDict(_ rec: [String: Any]) -> AutomationRule {
    var rule = AutomationRule()
    rule.id = jsonStr(rec, "id")
    rule.name = jsonStr(rec, "name")
    rule.description = jsonStr(rec, "description")
    rule.category = jsonStr(rec, "category", fallback: "linkage")
    rule.enabled = jsonBool(rec, "enabled", fallback: false)
    rule.cooldownSec = jsonInt(rec, "cooldownSec", fallback: 1800)
    rule.lastTriggeredAt = jsonInt(rec, "lastTriggeredAt", fallback: 0)
    rule.lastStatus = jsonStr(rec, "lastStatus")
    rule.lastMessage = jsonStr(rec, "lastMessage")

    if let trigRec = jsonDict(rec["trigger"]) {
        var trig = AutomationTrigger()
        trig.kind = jsonStr(trigRec, "kind", fallback: "manual")
        trig.timeHhmm = jsonStr(trigRec, "timeHhmm", fallback: "07:40")
        trig.thresholdC = jsonNum(trigRec, "thresholdC", fallback: 8)
        trig.socPct = jsonNum(trigRec, "socPct", fallback: 80)
        trig.zone = jsonStr(trigRec, "zone", fallback: "away")
        if let wArr = trigRec["weekdays"] as? [NSNumber] {
            trig.weekdays = wArr.map { $0.intValue }
        }
        rule.trigger = trig
    }

    if let condArr = rec["conditions"] as? [[String: Any]] {
        rule.conditions = condArr.compactMap { cRec in
            let kind = jsonStr(cRec, "kind")
            guard !kind.isEmpty else { return nil }
            return AutomationCondition(kind: kind, value: jsonNum(cRec, "value", fallback: 0))
        }
    }

    if let actArr = rec["actions"] as? [[String: Any]] {
        rule.actions = actArr.compactMap { aRec in
            let resId = jsonStr(aRec, "resourceId")
            let actId = jsonStr(aRec, "actionId")
            guard !resId.isEmpty, !actId.isEmpty else { return nil }
            let paramsJson: String
            if let pRec = jsonDict(aRec["params"]),
               let pData = try? JSONSerialization.data(withJSONObject: pRec),
               let pStr = String(data: pData, encoding: .utf8) {
                paramsJson = pStr
            } else {
                paramsJson = "{}"
            }
            return AutomationAction(resourceId: resId, actionId: actId, paramsJson: paramsJson, label: jsonStr(aRec, "label"))
        }
    }
    return rule
}

public func parseAutomations(from data: Data) -> AutomationsPayload {
    var out = AutomationsPayload()
    guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return out }

    if let rulesArr = root["rules"] as? [[String: Any]] {
        out.rules = rulesArr.map(parseAutomationRuleDict)
    }
    if let runsArr = root["runs"] as? [[String: Any]] {
        out.runs = runsArr.map { runRec in
            var run = AutomationRun()
            run.id = jsonInt(runRec, "id", fallback: 0)
            run.ruleId = jsonStr(runRec, "ruleId")
            run.ruleName = jsonStr(runRec, "ruleName")
            run.triggerSource = jsonStr(runRec, "triggerSource")
            run.status = jsonStr(runRec, "status")
            run.summary = jsonStr(runRec, "summary")
            run.executedAt = jsonInt(runRec, "executedAt", fallback: 0)
            return run
        }
    }
    return out
}

public func serializeAutomationRule(_ rule: AutomationRule) -> Data {
    var trigObj: [String: Any] = ["kind": rule.trigger.kind]
    switch rule.trigger.kind {
    case "schedule":
        trigObj["timeHhmm"] = rule.trigger.timeHhmm
        trigObj["weekdays"] = rule.trigger.weekdays
    case "geofence":
        trigObj["zone"] = rule.trigger.zone
    case "temp_below", "temp_above":
        trigObj["thresholdC"] = rule.trigger.thresholdC
    case "vehicle_soc_below":
        trigObj["socPct"] = rule.trigger.socPct
    default:
        break
    }

    let valuedCondKinds: Set<String> = [
        "outside_temp_below", "outside_temp_above",
        "cabin_temp_above", "cabin_temp_below",
        "soc_below", "soc_above"
    ]
    let condList: [[String: Any]] = rule.conditions.map { c in
        var obj: [String: Any] = ["kind": c.kind]
        if valuedCondKinds.contains(c.kind) {
            obj["value"] = c.value
        }
        return obj
    }

    let actList: [[String: Any]] = rule.actions.map { a in
        var paramsObj: [String: Any] = [:]
        if !a.paramsJson.isEmpty, a.paramsJson != "{}",
           let pData = a.paramsJson.data(using: .utf8),
           let parsed = try? JSONSerialization.jsonObject(with: pData) as? [String: Any] {
            paramsObj = parsed
        }
        return [
            "resourceId": a.resourceId,
            "actionId": a.actionId,
            "params": paramsObj,
            "label": a.label
        ]
    }

    let payload: [String: Any] = [
        "id": rule.id,
        "name": rule.name,
        "description": rule.description,
        "category": rule.category,
        "enabled": rule.enabled,
        "trigger": trigObj,
        "conditions": condList,
        "actions": actList,
        "cooldownSec": rule.cooldownSec
    ]
    return (try? JSONSerialization.data(withJSONObject: payload)) ?? Data("{}".utf8)
}

public func computeValleyTariffStatus(now: Date = Date()) -> ValleyTariffStatus {
    var out = ValleyTariffStatus()
    let cal = Calendar.current
    let comps = cal.dateComponents([.hour, .minute], from: now)
    let curMin = (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
    let startMin = 22 * 60
    let endMin = 8 * 60

    out.windowText = "22:00 – 08:00"
    out.inValley = curMin >= startMin || curMin < endMin

    let remainMin = out.inValley
        ? (curMin >= startMin ? (24 * 60 - curMin + endMin) : (endMin - curMin))
        : (startMin - curMin)
    out.countdownText = "\(remainMin / 60)h \(remainMin % 60)m"

    if out.inValley {
        out.tierLabel = "谷电"
        out.priceText = "¥0.30/度"
        out.nextSwitchText = "08:00 转峰"
        out.shortBadge = "谷 ¥0.30"
    } else {
        out.tierLabel = "峰电"
        out.priceText = "¥0.60/度"
        out.nextSwitchText = "22:00 转谷"
        out.shortBadge = "峰 ¥0.60"
    }
    return out
}

public struct ModelCameraConfig: Sendable, Equatable {
    public var heroYawDeg: Float = 38.0
    public var heroPitchDeg: Float = 15.0
    public var heroDistM: Float = 9.2
    public var topYawDeg: Float = 270.0
    public var topPitchDeg: Float = 85.0
    public var topDistM: Float = 12.6
    public var targetYM: Float = 0.54
}

public struct ModelPackSummary: Sendable, Equatable {
    public var id: String = ""
    public var name: String = ""
    public var version: String = ""
    public var category: String = ""
    public var availablePlatforms: [String] = []
    public var assetPath: String = ""
    public var assetSha256: [String: String] = [:]
    public var assetSize: [String: Int] = [:]
    public var camera: ModelCameraConfig = ModelCameraConfig()
    public var parts: [String: String] = [:]
}

public func parseModelPacks(from data: Data) -> [ModelPackSummary] {
    guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let arr = root["models"] as? [[String: Any]] else {
        return []
    }
    return arr.map { item in
        var out = ModelPackSummary()
        out.id = jsonStr(item, "id")
        out.name = jsonStr(item, "name")
        out.version = jsonStr(item, "version")
        out.category = jsonStr(item, "category")
        out.assetPath = jsonStr(item, "assetPath")
        if let plats = item["availablePlatforms"] as? [String] {
            out.availablePlatforms = plats
        }
        if let shaMap = item["assetSha256"] as? [String: String] {
            out.assetSha256 = shaMap
        }
        if let szMap = item["assetSize"] as? [String: Any] {
            var parsedSizes: [String: Int] = [:]
            for k in szMap.keys {
                let val = jsonInt(szMap, k, fallback: 0)
                if val > 0 { parsedSizes[k] = val }
            }
            out.assetSize = parsedSizes
        }
        if let cam = jsonDict(item["camera"]) {
            out.camera.heroYawDeg = Float(jsonNum(cam, "heroYawDeg", fallback: 38.0))
            out.camera.heroPitchDeg = Float(jsonNum(cam, "heroPitchDeg", fallback: 15.0))
            out.camera.heroDistM = Float(jsonNum(cam, "heroDistM", fallback: 9.2))
            out.camera.topYawDeg = Float(jsonNum(cam, "topYawDeg", fallback: 270.0))
            out.camera.topPitchDeg = Float(jsonNum(cam, "topPitchDeg", fallback: 85.0))
            out.camera.topDistM = Float(jsonNum(cam, "topDistM", fallback: 12.6))
            out.camera.targetYM = Float(jsonNum(cam, "targetYM", fallback: 0.54))
        }
        if let parts = item["parts"] as? [String: String] {
            out.parts = parts
        }
        return out
    }
}

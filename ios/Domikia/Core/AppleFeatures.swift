import ActivityKit
import Foundation
import Observation
import SwiftUI

public enum ThemeMode: String, CaseIterable, Sendable {
    case auto
    case light
    case dark

    public var label: String {
        switch self {
        case .auto: return "自动"
        case .light: return "浅色"
        case .dark: return "深色"
        }
    }
}

public enum HandPreference: String, CaseIterable, Sendable {
    case left
    case center
    case right

    public var label: String {
        switch self {
        case .left: return "左手"
        case .center: return "居中"
        case .right: return "右手"
        }
    }
}

@Observable
@MainActor
public final class AppleFeatures {
    private static let themeKey = "domikia.apple.themeMode"
    private static let handKey = "domikia.apple.handPreference"

    public var themeMode: ThemeMode
    public var handPreference: HandPreference
    public var liveActivityStatusText: String = "检测中"
    public var liveActivityActive: Bool = false
    public var previewActive: Bool = false
    private var activityGen: Int = 0
    private var activityQueueTask: Task<Void, Never>?

    public init() {
        let savedTheme = UserDefaults.standard.string(forKey: Self.themeKey) ?? "auto"
        self.themeMode = ThemeMode(rawValue: savedTheme) ?? .auto

        let savedHand = UserDefaults.standard.string(forKey: Self.handKey) ?? "center"
        self.handPreference = HandPreference(rawValue: savedHand) ?? .center

        refreshLiveActivityCapability()
    }

    public var preferredColorScheme: ColorScheme? {
        switch themeMode {
        case .auto: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    public func setThemeMode(_ mode: ThemeMode) {
        themeMode = mode
        UserDefaults.standard.set(mode.rawValue, forKey: Self.themeKey)
    }

    public func setHandPreference(_ hand: HandPreference) {
        handPreference = hand
        UserDefaults.standard.set(hand.rawValue, forKey: Self.handKey)
    }

    public func refreshLiveActivityCapability() {
        let auth = ActivityAuthorizationInfo()
        if !auth.areActivitiesEnabled {
            liveActivityStatusText = "系统设置中未开启实时活动"
            return
        }
        let running = !Activity<ChargingActivityAttributes>.activities.isEmpty
        liveActivityActive = running
        liveActivityStatusText = running ? "灵动岛实时活动中" : "已就绪（充电时自动激活）"
    }

    public func syncChargingLiveActivity(snapshot: SnapshotData) {
        let isCharging = snapshot.charger.charging || snapshot.vehicle.charging
        if isCharging {
            previewActive = false
            upsertActivity(snapshot: snapshot, isPreview: false)
            return
        }
        if !previewActive {
            enqueueActivityOp {
                await self.endAllActivities(statusText: "已就绪（充电时自动激活）")
            }
        }
    }

    public func triggerTestLiveActivity(snapshot: SnapshotData) -> String {
        let auth = ActivityAuthorizationInfo()
        guard auth.areActivitiesEnabled else {
            liveActivityStatusText = "请在系统设置中开启实时活动权限"
            return liveActivityStatusText
        }
        previewActive = true
        upsertActivity(snapshot: snapshot, isPreview: true)
        return liveActivityStatusText
    }

    public func stopLiveActivityPreview() {
        previewActive = false
        activityGen += 1
        enqueueActivityOp {
            await self.endAllActivities(statusText: "已就绪（充电时自动激活）")
        }
    }

    public func endAllActivitiesForIsolation() {
        previewActive = false
        activityGen += 1
        enqueueActivityOp {
            await self.endAllActivities(statusText: "已就绪（充电时自动激活）")
        }
    }

    private func enqueueActivityOp(_ op: @escaping @MainActor () async -> Void) {
        let prev = activityQueueTask
        activityQueueTask = Task { @MainActor in
            await prev?.value
            await op()
        }
    }

    private func makeContentState(snapshot: SnapshotData, isPreview: Bool) -> ChargingActivityAttributes.ContentState {
        let v = snapshot.vehicle
        let c = snapshot.charger
        let soc = max(0, min(100, safeRoundedInt(v.socPct)))
        let limit = max(50, min(100, safeRoundedInt(c.effectiveMaxSocPct > 0 ? c.effectiveMaxSocPct : v.limitSocPct, fallback: 90)))
        let rangeKm = safeRoundedInt(v.hasPersonalizedRange ? v.personalizedRangeKm : v.cltcRangeKm)
        let kw = c.powerKw > 0.05 ? c.powerKw : v.chargePowerKw
        let charging = c.charging || v.charging
        return ChargingActivityAttributes.ContentState(
            socPct: soc,
            limitSocPct: limit,
            rangeKm: rangeKm,
            plugged: c.plugged || v.acPlugged || v.dcPlugged,
            charging: charging,
            powerKw: kw,
            remainChargeMin: safeRoundedInt(v.remainChargeMin),
            statusDesc: charging ? "充电中" : c.statusDesc,
            mode: c.mode.isEmpty ? "谷电定时(22:00)" : c.mode,
            isPreview: isPreview && !charging
        )
    }

    private func upsertActivity(snapshot: SnapshotData, isPreview: Bool) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            liveActivityStatusText = "系统设置中未开启实时活动"
            return
        }
        let gen = activityGen
        let state = makeContentState(snapshot: snapshot, isPreview: isPreview)
        let content = ActivityContent(state: state, staleDate: Date().addingTimeInterval(isPreview ? 300 : 1800))
        let vehName = snapshot.vehicle.name.isEmpty ? "我的座驾" : snapshot.vehicle.name
        liveActivityStatusText = isPreview ? "预览已推送至灵动岛与锁屏" : "灵动岛实时活动中"

        enqueueActivityOp {
            guard gen == self.activityGen else { return }
            if let existing = Activity<ChargingActivityAttributes>.activities.first {
                await existing.update(content)
                if gen != self.activityGen {
                    await self.endAllActivities(statusText: "已就绪（充电时自动激活）")
                    return
                }
                self.liveActivityActive = true
                return
            }
            let attrs = ChargingActivityAttributes(vehicleName: vehName)
            do {
                _ = try Activity.request(attributes: attrs, content: content, pushType: nil)
                self.liveActivityActive = true
                self.liveActivityStatusText = isPreview ? "预览已推送至灵动岛与锁屏" : "灵动岛实时活动中"
            } catch {
                self.liveActivityActive = false
                self.liveActivityStatusText = "启动失败：\(error.localizedDescription)"
            }
        }
    }

    private func endAllActivities(statusText: String) async {
        for activity in Activity<ChargingActivityAttributes>.activities {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
        liveActivityActive = false
        liveActivityStatusText = statusText
    }
}

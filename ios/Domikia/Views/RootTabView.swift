import Combine
import SwiftUI

public struct L3PromptState: Identifiable, Equatable {
    public let id = UUID()
    public let title: String
    public let description: String
    public let resourceId: String
    public let actionId: String
    public let paramsJson: String
    public let expectedControlRev: Int
    public let plugCycleId: String
}

struct RootTabView: View {
    @Environment(DomikiaStore.self) private var store
    @Environment(AppleFeatures.self) private var appleFeatures
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.horizontalSizeClass) private var hSizeClass

    @Binding var selectedTab: Int
    @State private var selectedMeterAlias: String = "charger"
    @State private var minuteTick: Int = 0
    @State private var showSettings: Bool = false
    @State private var climateOpenTick: Int = 0
    @State private var l3Prompt: L3PromptState?

    @State private var toastText: String = ""
    @State private var toastIsError: Bool = false
    @State private var lastToastSeq: Int = -1
    @State private var toastTask: Task<Void, Never>?

    private let minuteTimer = Timer.publish(every: 60, on: .main, in: .common).autoconnect()

    private var palette: ThemePalette {
        ThemePalette.resolve(colorScheme)
    }

    private var isWideLayout: Bool {
        hSizeClass == .regular
    }

    private var currentTitle: String {
        switch selectedTab {
        case 1: return "能源"
        case 2: return "自动化"
        case 3: return "房间"
        default: return store.snapshot.vehicle.name.isEmpty ? "我的座驾" : store.snapshot.vehicle.name
        }
    }

    private var isChargingActive: Bool {
        store.snapshot.vehicle.charging || store.snapshot.charger.charging
    }

    private var hasMiniPill: Bool {
        !store.pendingActionLabel.isEmpty
            || !store.completedActionLabel.isEmpty
            || isChargingActive
            || store.snapshot.vehicle.acActive
    }

    private var miniPillAccent: Color {
        if !store.pendingActionLabel.isEmpty || !store.completedActionLabel.isEmpty || isChargingActive {
            return palette.teal
        }
        return store.snapshot.vehicle.rapidHeat ? palette.amber : palette.accent
    }

    private var miniPillPrimaryText: String {
        if !store.pendingActionLabel.isEmpty { return store.pendingActionLabel }
        if !store.completedActionLabel.isEmpty { return store.completedActionLabel }
        if isChargingActive {
            let kw = store.snapshot.charger.powerKw > 0.05 ? store.snapshot.charger.powerKw : store.snapshot.vehicle.chargePowerKw
            return kw > 0.05 ? String(format: "正在充电 %.1f kW", kw) : "正在充电"
        }
        return String(format: "座舱空调运行中 · 设定 %.1f°C", store.snapshot.vehicle.targetTempC)
    }

    private var miniPillSecondaryText: String {
        if !store.pendingActionLabel.isEmpty { return "车云同步中" }
        if !store.completedActionLabel.isEmpty { return "" }
        if isChargingActive {
            let soc = Int(store.snapshot.vehicle.socPct.rounded())
            let tgt = Int(store.snapshot.charger.targetSocPct.rounded())
            return "\(soc)% → \(tgt)%"
        }
        return store.snapshot.vehicle.hasCabinTemp
            ? String(format: "车内 %.1f°C", store.snapshot.vehicle.cabinTempC)
            : "点击调温"
    }

    var body: some View {
        ZStack(alignment: .top) {
            palette.bg.ignoresSafeArea()

            if !store.isPaired {
                PairingView(palette: palette)
            } else {
                TabView(selection: $selectedTab) {
                    Tab("首页", systemImage: "house.fill", value: 0) {
                        HomeTabView(
                            palette: palette,
                            isWideLayout: isWideLayout,
                            climateOpenTick: climateOpenTick,
                            isTabActive: selectedTab == 0 && !showSettings && l3Prompt == nil,
                            onJumpTab: { selectedTab = $0 },
                            onRunCommand: { res, act, params in
                                Task { await store.sendCommand(resourceId: res, actionId: act, paramsJson: params) }
                            },
                            onConfirmL3: { title, desc, res, act, params in
                                l3Prompt = L3PromptState(
                                    title: title,
                                    description: desc,
                                    resourceId: res,
                                    actionId: act,
                                    paramsJson: params,
                                    expectedControlRev: store.expectedControlRev(for: res),
                                    plugCycleId: res == "charger.primary" ? store.snapshot.charger.plugCycleId : ""
                                )
                            }
                        )
                        .background(palette.bg)
                    }

                    Tab("能源", systemImage: "bolt.fill", value: 1) {
                        EnergyTabView(
                            palette: palette,
                            isWideLayout: isWideLayout,
                            selectedAlias: $selectedMeterAlias,
                            minuteTick: minuteTick,
                            onRunCommand: { res, act, params in
                                Task { await store.sendCommand(resourceId: res, actionId: act, paramsJson: params) }
                            },
                            onConfirmL3: { title, desc, res, act, params in
                                l3Prompt = L3PromptState(
                                    title: title,
                                    description: desc,
                                    resourceId: res,
                                    actionId: act,
                                    paramsJson: params,
                                    expectedControlRev: store.expectedControlRev(for: res),
                                    plugCycleId: res == "charger.primary" ? store.snapshot.charger.plugCycleId : ""
                                )
                            }
                        )
                        .background(palette.bg)
                    }

                    Tab("自动化", systemImage: "wand.and.stars", value: 2) {
                        AutomationTabView(palette: palette, isWideLayout: isWideLayout)
                            .background(palette.bg)
                    }

                    Tab("房间", systemImage: "square.grid.2x2.fill", value: 3) {
                        RoomsTabView(
                            palette: palette,
                            isWideLayout: isWideLayout,
                            onRunCommand: { res, act, params in
                                Task { await store.sendCommand(resourceId: res, actionId: act, paramsJson: params) }
                            }
                        )
                        .background(palette.bg)
                    }
                }
                .tint(palette.accent)
                .tabBarMinimizeBehavior(.onScrollDown)
                .tabViewBottomAccessory(isEnabled: hasMiniPill && !showSettings && l3Prompt == nil) {
                    floatingStatusAccessory
                }

                floatingHeaderOverlay
            }

            if let prompt = l3Prompt {
                HighRiskDialog(
                    title: prompt.title,
                    description: prompt.description,
                    palette: palette,
                    onCancel: {
                        withAnimation(DomikiaSprings.interactive) {
                            l3Prompt = nil
                        }
                    },
                    onConfirm: {
                        let p = prompt
                        withAnimation(DomikiaSprings.interactive) {
                            l3Prompt = nil
                        }
                        Task {
                            await store.sendCommand(
                                resourceId: p.resourceId,
                                actionId: p.actionId,
                                paramsJson: p.paramsJson,
                                isL3HighRisk: true,
                                pinnedControlRev: p.expectedControlRev,
                                pinnedPlugCycleId: p.plugCycleId
                            )
                        }
                    }
                )
            }
        }
        .sheet(isPresented: $showSettings) {
            SettingsSheetView(palette: palette)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
        }
        .onReceive(minuteTimer) { _ in
            minuteTick += 1
        }
        .onChange(of: store.toastSeq) { _, seq in
            handleToastChange(seq: seq)
        }
        .onChange(of: store.demoMode) { _, _ in
            l3Prompt = nil
        }
        .onChange(of: store.isPaired) { _, _ in
            l3Prompt = nil
        }
    }

    private var floatingHeaderOverlay: some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                HStack(spacing: 7) {
                    Text(currentTitle)
                        .font(.system(size: 21, weight: .bold))
                        .foregroundStyle(palette.inkPrimary)

                    Circle()
                        .fill(store.demoMode ? palette.teal : (store.wsConnected ? palette.teal : palette.amber))
                        .frame(width: 7, height: 7)

                    if store.demoMode {
                        Text("展示")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(palette.teal)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(palette.tealDim))
                    } else if store.effectivePathLabel == "离线" {
                        Text("离线")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(palette.coral)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(palette.coralDim))
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .glassEffect(.regular.interactive(), in: .capsule)
                .onLongPressGesture(minimumDuration: 0.5) {
                    store.toggleDemoMode()
                }

                Spacer(minLength: 0)

                GlassEffectContainer(spacing: 8) {
                    HStack(spacing: 8) {
                        Button {
                            HapticEngine.trigger(.tick)
                            Task {
                                if store.demoMode {
                                    await store.sendCommand(resourceId: "vehicle.primary", actionId: "refresh")
                                } else {
                                    await store.syncAll(includeMeters: true, userInitiated: true)
                                }
                            }
                        } label: {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(store.loading ? palette.accent : palette.inkPrimary)
                                .frame(width: 36, height: 36)
                                .glassEffect(.regular.interactive(), in: .circle)
                        }
                        .buttonStyle(.plain)

                        Button {
                            HapticEngine.trigger(.tick)
                            showSettings = true
                        } label: {
                            Image(systemName: "gearshape")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(palette.inkPrimary)
                                .frame(width: 36, height: 36)
                                .glassEffect(.regular.interactive(), in: .circle)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 6)

            if !toastText.isEmpty {
                Button {
                    dismissToast()
                } label: {
                    HStack(spacing: 8) {
                        Circle()
                            .fill(toastIsError ? palette.coral : palette.teal)
                            .frame(width: 6, height: 6)
                        Text(toastText)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(palette.inkPrimary)
                            .lineLimit(2)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Image(systemName: "xmark")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(palette.inkMuted)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .frame(maxWidth: 360)
                    .glassEffect(
                        .regular.tint((toastIsError ? palette.coral : palette.teal).opacity(0.14)).interactive(),
                        in: .capsule
                    )
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 24)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
    }

    private var floatingStatusAccessory: some View {
        Button {
            guard store.pendingActionLabel.isEmpty, store.completedActionLabel.isEmpty else { return }
            HapticEngine.trigger(.tick)
            if isChargingActive {
                selectedTab = 1
            } else if store.snapshot.vehicle.acActive {
                selectedTab = 0
                climateOpenTick += 1
            }
        } label: {
            HStack(spacing: 9) {
                if !store.pendingActionLabel.isEmpty {
                    ProgressView()
                        .controlSize(.small)
                        .tint(palette.teal)
                } else if !store.completedActionLabel.isEmpty {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 15))
                        .foregroundStyle(palette.teal)
                } else if isChargingActive {
                    Image(systemName: "bolt.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(palette.teal)
                } else {
                    Image(systemName: "thermometer.medium")
                        .font(.system(size: 14))
                        .foregroundStyle(miniPillAccent)
                }

                Text(miniPillPrimaryText)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(palette.inkPrimary)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)

                if !miniPillSecondaryText.isEmpty {
                    Text(miniPillSecondaryText)
                        .font(.system(size: 11.5, weight: .bold))
                        .monospacedDigit()
                        .foregroundStyle(miniPillAccent)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
        }
        .buttonStyle(.plain)
    }

    private func handleToastChange(seq: Int) {
        guard seq != lastToastSeq else { return }
        let err = store.lastError
        let banner = store.statusBanner
        let text = !err.isEmpty ? err : banner
        guard !text.isEmpty else { return }
        lastToastSeq = seq
        let isErr = !err.isEmpty
        toastTask?.cancel()
        withAnimation(DomikiaSprings.interactive) {
            toastText = text
            toastIsError = isErr
        }
        toastTask = Task {
            try? await Task.sleep(for: .seconds(isErr ? 4.2 : 2.6))
            guard !Task.isCancelled else { return }
            withAnimation(DomikiaSprings.interactive) {
                toastText = ""
            }
            store.clearToast()
        }
    }

    private func dismissToast() {
        toastTask?.cancel()
        withAnimation(DomikiaSprings.interactive) {
            toastText = ""
        }
        store.clearToast()
    }
}

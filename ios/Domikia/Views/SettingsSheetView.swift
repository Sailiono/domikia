import SwiftUI

struct SettingsSheetView: View {
    @Environment(DomikiaStore.self) private var store
    @Environment(AppleFeatures.self) private var appleFeatures
    @Environment(\.dismiss) private var dismiss

    let palette: ThemePalette

    @State private var customUrl: String = ""
    @State private var liveMsg: String = ""

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(spacing: 12) {
                    // Demo / Screenshot Showcase Mode
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text("截图展示模式")
                                        .font(.system(size: 13.5, weight: .bold))
                                        .foregroundStyle(palette.inkPrimary)
                                    if store.demoMode {
                                        Text("DEMO·00000")
                                            .font(.system(size: 10.5, weight: .bold))
                                            .foregroundStyle(palette.teal)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(Capsule().fill(palette.tealDim))
                                    }
                                }
                                Text("隐藏实车演示标记并拦截真实控车")
                                    .font(.system(size: 11))
                                    .foregroundStyle(palette.inkSecondary)
                            }
                            Spacer()
                            Toggle("", isOn: Binding(
                                get: { store.demoMode },
                                set: { store.setDemoMode($0) }
                            ))
                            .labelsHidden()
                            .tint(palette.teal)
                        }
                        Text("首页长按左上角车辆标题可快速切换")
                            .font(.system(size: 10.5))
                            .foregroundStyle(palette.inkMuted)
                    }
                    .padding(14)
                    .domikiaCard(palette, radius: 16)

                    // Theme Mode
                    VStack(alignment: .leading, spacing: 8) {
                        Text("外观")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(palette.inkPrimary)

                        HStack(spacing: 6) {
                            ForEach(ThemeMode.allCases, id: \.rawValue) { mode in
                                let active = appleFeatures.themeMode == mode
                                Button {
                                    HapticEngine.trigger(.tick)
                                    appleFeatures.setThemeMode(mode)
                                } label: {
                                    Text(mode.label)
                                        .font(.system(size: 12, weight: active ? .bold : .regular))
                                        .foregroundStyle(active ? palette.onAccent : palette.inkPrimary)
                                        .frame(maxWidth: .infinity)
                                        .frame(height: 32)
                                        .background(RoundedRectangle(cornerRadius: 10).fill(active ? palette.accent : palette.surfacePill))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .padding(14)
                    .domikiaCard(palette, radius: 16)

                    // Device & Keystore
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(store.deviceName.isEmpty ? "iOS 设备" : store.deviceName)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(palette.inkPrimary)
                            Spacer()
                            Text(store.demoMode ? "iOS · 演示" : "iOS \(UIDevice.current.systemVersion)")
                                .font(.system(size: 11))
                                .foregroundStyle(palette.teal)
                        }

                        Text("\(store.deviceId) · v\(store.effectiveActionKeyVersion) \(store.actionKeyPolicy == "biometric_v2" ? "Face ID 高危锁" : "待升级生物密钥")")
                            .font(.system(size: 11))
                            .foregroundStyle(store.actionKeyPolicy == "biometric_v2" ? palette.teal : palette.amber)
                            .lineLimit(1)

                        if store.actionKeyPolicy != "biometric_v2" && !store.demoMode {
                            Button("立即升级 Face ID 硬件高危密钥") {
                                Task { await store.triggerActionKeyUpgradeManual() }
                            }
                            .buttonStyle(.glassProminent)
                            .tint(palette.teal)
                            .controlSize(.small)
                            .padding(.top, 4)
                        }
                    }
                    .padding(14)
                    .domikiaCard(palette, radius: 16)

                    // Apple Native Features: Live Activity & One-hand Remote
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Apple 原生特性")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(palette.inkPrimary)

                        HStack {
                            Text("遥控器单手布局")
                                .font(.system(size: 12))
                                .foregroundStyle(palette.inkSecondary)
                            Spacer()
                            Text(appleFeatures.handPreference.label)
                                .font(.system(size: 11))
                                .foregroundStyle(palette.teal)
                        }

                        HStack(spacing: 6) {
                            ForEach(HandPreference.allCases, id: \.rawValue) { hand in
                                let active = appleFeatures.handPreference == hand
                                Button {
                                    HapticEngine.trigger(.tick)
                                    appleFeatures.setHandPreference(hand)
                                } label: {
                                    Text(hand.label)
                                        .font(.system(size: 11.5, weight: active ? .bold : .regular))
                                        .foregroundStyle(active ? palette.onAccent : palette.inkPrimary)
                                        .frame(maxWidth: .infinity)
                                        .frame(height: 30)
                                        .background(RoundedRectangle(cornerRadius: 10).fill(active ? palette.teal : palette.surfacePill))
                                }
                                .buttonStyle(.plain)
                            }
                        }

                        HStack(spacing: 8) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("灵动岛 & 锁屏实时活动")
                                    .font(.system(size: 12))
                                    .foregroundStyle(palette.inkSecondary)
                                Text(liveMsg.isEmpty ? appleFeatures.liveActivityStatusText : liveMsg)
                                    .font(.system(size: 11))
                                    .foregroundStyle(palette.inkMuted)
                                    .lineLimit(2)
                            }
                            Spacer()

                            if appleFeatures.previewActive {
                                Button("关闭预览") {
                                    appleFeatures.stopLiveActivityPreview()
                                    liveMsg = appleFeatures.liveActivityStatusText
                                }
                                .buttonStyle(.glass)
                                .controlSize(.small)
                            } else {
                                Button("测试预览") {
                                    liveMsg = appleFeatures.triggerTestLiveActivity(snapshot: store.snapshot)
                                }
                                .buttonStyle(.glass)
                                .controlSize(.small)
                            }
                        }
                        .padding(.top, 2)
                    }
                    .padding(14)
                    .domikiaCard(palette, radius: 16)

                    // Control Architecture Status
                    VStack(alignment: .leading, spacing: 6) {
                        Text("控制架构")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(palette.inkPrimary)

                        let vehicleLive = store.snapshot.vehicle.source == "provider" || store.snapshot.vehicle.source == "direct"
                        archRow("车辆通道",
                                value: vehicleLive ? "外部插件 · 正常" : "Home Assistant / 待命",
                                color: vehicleLive ? palette.teal : palette.amber)
                        archRow("家充桩",
                                value: !store.snapshot.charger.stale ? "已连接 · 就绪" : "待同步",
                                color: !store.snapshot.charger.stale ? palette.teal : palette.amber)
                        archRow("居家空间", value: "家居中枢 · 正常", color: palette.inkMuted)
                    }
                    .padding(14)
                    .domikiaCard(palette, radius: 16)

                    // Network Probes
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("通道 · \(store.effectivePathLabel) (\(store.effectivePathLatencyMs)ms)")
                                .font(.system(size: 12))
                                .monospacedDigit()
                                .foregroundStyle(store.effectivePathLabel == "离线" ? palette.coral : palette.teal)
                            Spacer()
                            Button("重测") {
                                Task { await store.reprobeAndReconnect() }
                            }
                            .buttonStyle(.glass)
                            .controlSize(.mini)
                        }

                        ForEach(store.probeResults) { p in
                            HStack {
                                Text(p.label)
                                    .font(.system(size: 11))
                                    .foregroundStyle(palette.inkSecondary)
                                Spacer()
                                Text(p.ok ? "\(p.latencyMs)ms" : "离线")
                                    .font(.system(size: 11))
                                    .monospacedDigit()
                                    .foregroundStyle(p.ok ? palette.teal : palette.inkMuted)
                            }
                        }
                    }
                    .padding(14)
                    .domikiaCard(palette, radius: 16)

                    // Fallback Tunnel URL
                    VStack(alignment: .leading, spacing: 8) {
                        Text("保底隧道 URL")
                            .font(.system(size: 11))
                            .foregroundStyle(palette.inkSecondary)
                        TextField("https://tunnel.example.com", text: $customUrl)
                            .textFieldStyle(.plain)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .disabled(store.demoMode)
                            .opacity(store.demoMode ? 0.6 : 1.0)
                            .padding(.horizontal, 12)
                            .frame(height: 38)
                            .font(.system(size: 13))
                            .foregroundStyle(palette.inkPrimary)
                            .background(RoundedRectangle(cornerRadius: 10).fill(palette.surfaceElevated))
                            .onChange(of: customUrl) { _, val in
                                if !store.demoMode {
                                    store.setCustomBaseUrl(val)
                                }
                            }
                        #if DEBUG
                        if !store.demoMode {
                            Toggle(isOn: Binding(
                                get: { store.allowInsecureLanHttp },
                                set: { store.setAllowInsecureLanHttp($0) }
                            )) {
                                Text("允许局域网明文 HTTP（仅开发调试）")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(palette.inkSecondary)
                            }
                            .tint(palette.amber)
                        }
                        #endif
                    }

                    Button {
                        if store.demoMode {
                            store.setDemoMode(false)
                        } else {
                            store.unpairLocal()
                        }
                        dismiss()
                    } label: {
                        Text(store.demoMode ? "退出演示模式" : "退出配对")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(store.demoMode ? palette.teal : palette.coral)
                            .frame(maxWidth: .infinity)
                            .frame(height: 40)
                            .background(RoundedRectangle(cornerRadius: 12).fill(store.demoMode ? palette.surfaceElevated : palette.coralDim))
                            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(store.demoMode ? palette.teal : palette.coral, lineWidth: 0.5))
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 4)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 28)
            }
            .background(palette.bg)
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") {
                        dismiss()
                    }
                }
            }
            .onAppear {
                customUrl = store.customBaseUrl
                appleFeatures.refreshLiveActivityCapability()
            }
            .onChange(of: store.demoMode) { _, _ in
                customUrl = store.customBaseUrl
            }
        }
    }

    private func archRow(_ title: String, value: String, color: Color) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 11.5))
                .foregroundStyle(palette.inkSecondary)
            Spacer()
            Text(value)
                .font(.system(size: 11.5))
                .foregroundStyle(color)
        }
    }
}

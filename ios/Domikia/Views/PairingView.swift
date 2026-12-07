import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

struct PairingView: View {
    @Environment(DomikiaStore.self) private var store
    let palette: ThemePalette

    @State private var pairCode: String = ""
    @State private var deviceName: String = {
        #if canImport(UIKit)
        let name = UIDevice.current.name
        return name.isEmpty ? "iPhone" : name
        #else
        return "iPhone"
        #endif
    }()
    @State private var customUrl: String = ""
    @State private var showAdvanced: Bool = false

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 10) {
                        Image(systemName: "bolt.circle.fill")
                            .font(.system(size: 28))
                            .foregroundStyle(palette.teal)
                        Text("Domikia")
                            .font(.system(size: 28, weight: .bold))
                            .foregroundStyle(palette.inkPrimary)
                    }
                    Text("能源 · 出行 · 空间安全中控")
                        .font(.system(size: 13))
                        .foregroundStyle(palette.inkSecondary)
                }
                .padding(.top, 28)

                // Network Probes Card
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("连接通路")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(palette.inkPrimary)
                        Spacer()
                        Text(store.effectivePathLabel == "离线" ? "暂未连通" : "\(store.effectivePathLabel) \(store.effectivePathLatencyMs)ms")
                            .font(.system(size: 12))
                            .monospacedDigit()
                            .foregroundStyle(store.effectivePathLabel == "离线" ? palette.coral : palette.teal)
                    }

                    ForEach(store.probeResults) { p in
                        HStack {
                            Text(p.label)
                                .font(.system(size: 12))
                                .foregroundStyle(palette.inkSecondary)
                            Spacer()
                            Text(p.ok ? "\(p.latencyMs)ms" : "离线")
                                .font(.system(size: 12))
                                .monospacedDigit()
                                .foregroundStyle(p.ok ? palette.teal : palette.inkMuted)
                        }
                    }

                    Button("重测通道") {
                        Task { await store.probeNetwork() }
                    }
                    .buttonStyle(.glass)
                    .controlSize(.small)
                }
                .padding(16)
                .domikiaCard(palette, radius: 20)

                // Secure Enclave Pairing Card
                VStack(alignment: .leading, spacing: 12) {
                    Text("绑定硬件密钥 · Secure Enclave P-256 (Face ID)")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(palette.inkPrimary)

                    VStack(alignment: .leading, spacing: 6) {
                        Text("设备名称")
                            .font(.system(size: 12))
                            .foregroundStyle(palette.inkSecondary)
                        TextField("例如 iPhone", text: $deviceName)
                            .textFieldStyle(.plain)
                            .padding(.horizontal, 12)
                            .frame(height: 42)
                            .foregroundStyle(palette.inkPrimary)
                            .background(RoundedRectangle(cornerRadius: 12).fill(palette.surfaceElevated))
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text("一次性配对码")
                            .font(.system(size: 12))
                            .foregroundStyle(palette.inkSecondary)
                        TextField("输入配对码", text: $pairCode)
                            .textFieldStyle(.plain)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .padding(.horizontal, 12)
                            .frame(height: 44)
                            .font(.system(size: 17, weight: .medium))
                            .foregroundStyle(palette.teal)
                            .background(RoundedRectangle(cornerRadius: 12).fill(palette.surfaceElevated))
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        Text("网关地址 (BFF URL)")
                            .font(.system(size: 12))
                            .foregroundStyle(palette.inkSecondary)
                        TextField("https://domikia.example.com", text: $customUrl)
                            .textFieldStyle(.plain)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .disabled(store.demoMode)
                            .opacity(store.demoMode ? 0.6 : 1.0)
                            .padding(.horizontal, 12)
                            .frame(height: 40)
                            .foregroundStyle(palette.inkPrimary)
                            .background(RoundedRectangle(cornerRadius: 12).fill(palette.surfaceElevated))
                            .onChange(of: customUrl) { _, val in
                                if !store.demoMode {
                                    store.setCustomBaseUrl(val)
                                }
                            }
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
                    }

                    if !store.lastError.isEmpty {
                        Text(store.lastError)
                            .font(.system(size: 12))
                            .foregroundStyle(palette.coral)
                    }

                    Button {
                        Task { try? await store.pairDevice(code: pairCode, deviceName: deviceName) }
                    } label: {
                        Text(store.loading ? "正在生成密钥并配对..." : "生成密钥并配对")
                            .font(.system(size: 14, weight: .bold))
                            .frame(maxWidth: .infinity)
                            .frame(height: 44)
                    }
                    .buttonStyle(.glassProminent)
                    .tint(palette.teal)
                    .disabled(
                        store.loading
                            || store.demoMode
                            || pairCode.trimmingCharacters(in: .whitespacesAndNewlines).count < 4
                            || deviceName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    )
                }
                .padding(16)
                .domikiaCard(palette, radius: 20)
            }
            .frame(maxWidth: 520)
            .padding(.horizontal, 16)
            .padding(.bottom, 32)
        }
        .onAppear {
            customUrl = store.customBaseUrl
        }
        .onChange(of: store.demoMode) { _, _ in
            customUrl = store.customBaseUrl
        }
    }
}

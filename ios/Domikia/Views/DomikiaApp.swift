import SwiftUI

@main
struct DomikiaApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @State private var store = DomikiaStore()
    @State private var appleFeatures = AppleFeatures()
    @State private var selectedTab: Int = 0

    var body: some Scene {
        WindowGroup {
            RootTabView(selectedTab: $selectedTab)
                .environment(store)
                .environment(appleFeatures)
                .preferredColorScheme(appleFeatures.preferredColorScheme)
                .onAppear {
                    store.appleFeatures = appleFeatures
                    #if DEBUG
                    let env = ProcessInfo.processInfo.environment
                    if let themeRaw = env["DOMIKIA_THEME"],
                       let themeMode = ThemeMode(rawValue: themeRaw) {
                        appleFeatures.setThemeMode(themeMode)
                    }
                    if let tabRaw = env["DOMIKIA_INITIAL_TAB"],
                       let tabIdx = Int(tabRaw), (0 ... 3).contains(tabIdx) {
                        selectedTab = tabIdx
                    }
                    #endif
                    Task {
                        await store.bootstrap()
                        #if DEBUG
                        await runDebugAutoPairIfNeeded()
                        #endif
                    }
                }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active {
                        store.handleForeground()
                        appleFeatures.refreshLiveActivityCapability()
                    } else if phase == .background {
                        store.handleBackground()
                    }
                }
                .onOpenURL { url in
                    guard url.scheme == "domikia", url.host == "tab",
                          let idx = Int(url.pathComponents.last ?? ""), (0 ... 3).contains(idx) else {
                        return
                    }
                    selectedTab = idx
                }
        }
    }

    #if DEBUG
    @MainActor
    private func runDebugAutoPairIfNeeded() async {
        let env = ProcessInfo.processInfo.environment
        if !store.isPaired,
           let code = env["DOMIKIA_AUTO_PAIR_CODE"],
           !code.isEmpty {
            let deviceName = env["DOMIKIA_AUTO_PAIR_NAME"] ?? "iPhone"
            do {
                try await store.pairDevice(code: code, deviceName: deviceName)
                print("[DomikiaDebug] pairDevice succeeded for \(deviceName)")
            } catch {
                print("[DomikiaDebug] pairDevice failed: \(error.localizedDescription)")
            }
        }

        let probesSummary = store.probeResults
            .map { "\($0.label)=\($0.ok ? "\($0.latencyMs)ms" : "fail")" }
            .joined(separator: ", ")
        print("[DomikiaDebug] isPaired=\(store.isPaired) path=\(store.effectivePathLabel)(\(store.effectivePathLatencyMs)ms) ws=\(store.wsConnected) probes=[\(probesSummary)]")
        print("[DomikiaDebug] vehicle soc=\(store.snapshot.vehicle.socPct)% range=\(store.snapshot.vehicle.cltcRangeKm)km charger=\(store.snapshot.charger.statusDesc) lastError=\(store.lastError)")
    }
    #endif
}

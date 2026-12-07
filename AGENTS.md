# Domikia Engineering & Multi-Client Specification

This document defines the shared engineering, security, and privacy rules across the Domikia Go BFF (`bff/`), open schemas (`contract/`), and all native clients (**iOS, HarmonyOS, and upcoming Android**).

## 1. Demo Mode Complete Privacy & Redaction Specification (All Clients)

Whenever **Demo Mode** (`demoMode == true`) is enabled on **any** client platform (**iOS, HarmonyOS, or Android**), the client must guarantee zero leakage of personal identity, location, proprietary hardware brands, or live session state across **every screen, sheet, modal, notification, home-screen widget, and disk cache**:

1. **Zero Geographic, Location, or Personal Identifiers**
   - Never hardcode or display real city/province names (including time-of-use tariff titles or preset automation descriptions). Use generic labels such as `"TOU Tariff · General Schedule"` / `"峰谷时段 · 通用分时电价"`.
   - Never display license-plate strings with real regional/province prefixes or real device model names; use neutral placeholders (e.g. `"demo-ios-phone"`, `"demo-harmony-phone"`, `"demo-android-phone"`). Open-source in-app Demo Mode (`domikia-oss`) displays only neutral markers (`DEMO·00000`, `generic_ev`), while external README showcase recordings must explicitly label any fictional demo plate (`沪A·888888`) as simulated non-affiliated showcase media.
   - Never expose real LAN IPs, private hostnames, tunnel URLs, geofence coordinates, or Wi-Fi SSIDs.

2. **Zero Third-Party Hardware or Vehicle Brands in UI Defaults**
   - Replace vehicle, EVSE, TV/media-box, and phone titles/fallbacks with vendor-neutral labels when `demoMode == true` (for example `"My EV"` / `"我的座驾"`, `"7kW Home Wallbox"`, `"Media Box"`, `"Smart TV"`). Do not hardcode commercial OEM brand names in shared views or default model constructors.

3. **3D Assets & Preview Cache Isolation**
   - In Demo Mode, load only the procedural/open-licensed generic 3D stage asset (`generic_ev.usdz` / `generic_ev.glb` from [tools/](tools/)) and ensure no personal or real-plate nodes/textures are visible.
   - Do not read or overwrite live vehicle 3D snapshot preview caches while `demoMode == true`.

4. **Live Activity / Live View / Widget Synchronization**
   - Entering Demo Mode or unpairing locally (`unpairLocal`) must immediately terminate or reset active **iOS Live Activities**, **HarmonyOS Live Views**, **Android ongoing charging notifications**, and **home-screen widgets**.
   - Guard all async UI/LiveView callbacks with monotonic generation tokens so canceled operations cannot restart or mark live components active after Demo Mode is enabled.

5. **Transport-Layer Command Isolation (`LiveFence`)**
   - Entering Demo Mode must close the WebSocket stream and arm a transport-level gate (`LiveFence` tracking `demoBlocked`, `modeEpoch`, and `pairEpoch`) inside the HTTP client.
   - Validate the fence before request dispatch, **immediately before final transport submission after DPoP signing** (with no async suspension between check and submission), and before/after 401 token refresh so an in-flight challenge, biometric prompt, or retry can never dispatch a live command after Demo Mode is toggled.
   - If an already-sent `/v1/session/refresh` succeeds while the pairing itself is unchanged, persist the rotated `accessToken` / `refreshToken` durably (checking Keychain/Preferences flush status) before aborting the retry so the server does not trigger refresh-token-family revocation when exiting Demo Mode later.

6. **New Client & Feature Gate (iOS / HarmonyOS / Android)**
   - Future Android clients and any new views, settings rows, automation presets, widgets, or notifications across existing clients must satisfy rules 1–5 under `demoMode == true` before merging.

## 2. Cross-Platform Visual/Interaction Parity & Platform-Native Adaptation

- **Core Principle**: Maintain visual and primary-interaction parity across **iOS, HarmonyOS, and upcoming Android** clients so user experience and public showcases align across platforms, while adapting dedicated platform-native hardware and OS capabilities on each platform instead of compromising to a lowest common denominator.

1. **Cross-Platform Visual & Interaction Baseline**
   - **Glass Hierarchy & Stage Craft**: Match translucent floating dock and card hierarchy (iOS Liquid Glass, HarmonyOS HDS immersive `uiMaterial`, Android Material 3 Expressive translucency), 3D vehicle stage proportions and studio lighting, light/dark palettes with tabular numerals, and floating header title/action pills.
   - **Scroll-Triggered Floating Dock Collapse & Status Pill Merge** (matching iOS `tabBarMinimizeBehavior(.onScrollDown)` + `tabViewBottomAccessory` and HarmonyOS HDS horizontal mini-bar behavior):
     - At scroll top or when scrolling back up, show the full bottom tab bar (and full active status bar when charging, climate control, or command sync is active).
     - **When scrolling down through page content**, smoothly collapse the bottom navigation bar into a compact single-side icon capsule while merging the active status pill side-by-side in the same row on the opposite side to free vertical viewport space.
     - **Bidirectional Symmetric Motion**: Scrolling back up (or tapping the collapsed navigation capsule) must follow the **exact physical reverse trajectory** of scrolling down (the collapsed tab capsule expands back toward full width while the merged status bar lifts smoothly back up-left above it). Never trigger abrupt horizontal slide-in-from-left jumps or asymmetric layout rebuilds.
   - **Core Interaction Flows**: Keep L3 high-risk confirmation dialogs, long-press title toggle for Demo Mode, tap-active-tab scroll-to-top, toast notifications, and sync status indicators consistent across all clients.

2. **Platform-Native Feature Adaptation**
   - **HarmonyOS**: **Smart Grip Posture / Handedness** (`@kit.MultimodalAwarenessKit` operating/holding hand detection, `HdsTabsFloatingStyle.adaptToHandedness`, ergonomic one-handed layout alignment with `auto`/`left`/`center`/`right` override in settings), foldable dual-pane hinge/crease adaptation, compute-adaptive HDS immersive materials, HarmonyOS Live View Kit, and home-screen service widgets.
   - **iOS**: Native Liquid Glass (`glassEffect` / `GlassEffectContainer`), native `TabView` scroll-down minimization and bottom accessory, Dynamic Island / Live Activity, WidgetKit, Secure Enclave + Face ID / Touch ID, and `HapticEngine`.
   - **Upcoming Android**: Material 3 Expressive collapsing bottom bars and spring motion, Live Updates ongoing charging notifications, Glance home-screen widgets, Predictive Back, and Android Keystore / StrongBox + `BiometricPrompt`.

3. **Cross-Platform Parity Verification**
   - Whenever a client undergoes UI refactoring or adds new interactions, verify key visual hierarchy and scroll-collapse/status-merge parity against peer clients before merging.

## 3. Contract & Security Invariants

- **Contract First**: [contract/](contract/) is the single source of truth for REST/WebSocket snapshots, catalogs, provider adapters, and 3D model packs.
- **L0–L4 Fail-Closed Execution**: Never downgrade security checks on missing, stale, or mismatched-source provider telemetry; unready or invalid provider manifests force vehicle actions to `L4` (permanently disabled).
- **Local Verification**: Before submitting changes, run `cd bff && go vet ./... && go test -race ./...` and `python3 -m py_compile tools/*.py examples/mock-evse-provider/server.py`, plus the corresponding client build checks.

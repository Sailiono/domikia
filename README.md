# Domikia

**English** | [简体中文](README.zh-CN.md)

**A unified self-hosted smart-living platform & native cross-platform companion (iOS / HarmonyOS)** built on open JSON contracts — connecting **vehicles, EV chargers/energy meters, and whole-home devices/spaces**, with **extensible 3D model packs** and **risk-tiered safety gates**.

> [!NOTE]
> **Platform, Not a Car-Only App**: Although showcase videos highlight vehicle and charging controls for visual demonstration, Domikia is an open, multi-device platform across **cars, EV chargers/meters, and smart-home rooms/appliances**. For vehicles, Domikia supports **any vehicle you can import and connect yourself** via bring-your-own `.glb`/`.usdz` 3D Model Packs and open standards (Home Assistant or Provider Protocol v1). Domikia provides the platform, contracts, and native clients — it does **not** bundle proprietary OEM vehicle-control connectors.

## Showcase (iOS 26 & HarmonyOS 6)

https://github.com/user-attachments/assets/9ad7380e-8549-44e6-a4ad-59b2b41bd5ac

<sub>Recorded on physical iPhone Air and HarmonyOS 6 devices in **offline Demo Mode** (simulated telemetry and placeholder demo license plate, zero live control or OEM affiliation). First half shows shared cross-platform UX (3D stage, cabin climate, Liquid Glass scroll-collapse dock, energy reconciliation, automation, landscape dual-pane); finale shows side-by-side platform-native features (**iOS 26 Liquid Glass** vs **HarmonyOS 6 Immersive Light & real-time Smart Grip Posture**).</sub>

## Key Highlights

- **L0–L4 Risk-Tiered Control**: High-risk actions (`L3`) enforce precondition checks (`controlRev`, `plugCycleId`, parking/safety interlocks) and hardware-backed P-256 challenge signatures (Secure Enclave / HUKS), explicitly distinguishing `confirmed` vs `uncertain` outcomes instead of blindly retrying; undeclared or unready provider capabilities automatically fail closed to `L4` (permanently disabled).
- **Open Client & Provider Contracts (`contract/`)**:
  - `protocol.schema.json` & `catalog.schema.json`: Snapshot + incremental WebSocket patches, server-driven cards, and context rules.
  - `provider.schema.json`: Vendor-neutral HTTP sidecar adapter contract (`/v1/manifest`, `/v1/state`, `/v1/actions/{action}`) for energy meters, EVSE/OCPP bridges, media hubs, and telemetry sources.
  - `model_pack.schema.json`: Single `.zip` 3D Model Pack format serving both HarmonyOS (`.glb`) and iOS RealityKit (`.usdz`) from one unified API endpoint.
- **Embedded Local Admin Console**: Served on loopback `127.0.0.1:8091` with CSRF origin protection for one-time device pairing, device revocation, provider status inspection, and drag-and-drop 3D model pack upload.
- **Dual-Mode Deployment**: Runs as a single static Go binary on bare metal or via Docker Compose, with a standalone `--demo` mode requiring zero hardware or Home Assistant setup.

## Architecture

```mermaid
flowchart LR
  HA["Home Assistant (WS/REST)"] --> BFF["domikia-bff (Go + SQLite WAL)"]
  PROV["External Providers (HTTP JSON /v1/*)"] --> BFF
  PACK["3D Model Packs (.zip: .glb + .usdz)"] --> BFF
  BFF <-->|"REST + WebSocket + DPoP"| IOS["iOS App (SwiftUI + RealityKit)"]
  BFF <-->|"REST + WebSocket + DPoP"| HM["HarmonyOS App (ArkUI + ArkGraphics 3D)"]
  ADMIN["Admin Web UI (127.0.0.1:8091)"] --> BFF
```

## Repository Layout

| Path | Description |
|---|---|
| [bff/](bff/) | Go BFF gateway (DPoP & P-256 challenge auth, SQLite WAL, HA client, provider pollers, projection engine, loopback Admin UI) |
| [contract/](contract/) | Open JSON Schemas (`protocol`, `catalog`, `provider`, `model_pack`), design tokens, and demo fixtures |
| [ios/](ios/) | Native iOS SwiftUI + RealityKit + Live Activity client & XcodeGen spec ([project.yml](ios/project.yml)) |
| [harmony/](harmony/) | Native HarmonyOS ArkUI + ArkGraphics 3D + HUKS + widgets & Live View client |
| [examples/mock-evse-provider/](examples/mock-evse-provider/) | Python 3 stdlib reference adapter implementing Provider Protocol v1 |
| [tools/](tools/) | Procedural 3D sample EV generator and `.glb` + `.usdz` Model Pack bundler |

## 1-Minute Quickstart (Docker Demo Mode)

```bash
docker compose up --build -d
curl -fsS http://127.0.0.1:8090/v1/healthz
```

Run Admin Console commands inside the container (the admin server binds strictly to container loopback `127.0.0.1:8091`):

```bash
docker compose exec domikia-bff sh -c 'wget -qO- \
  --post-data="{\"deviceName\":\"My Phone\"}" \
  --header="Content-Type: application/json" \
  --header="Authorization: Bearer $(cat /data/.domikia-demo/demo-admin.token)" \
  http://127.0.0.1:8091/admin/v1/pairing-codes'
```

## Bare-Metal Run

```bash
cd bff
go run ./cmd/domikia-bff --config ./config.example.yaml --demo
```

Open `http://127.0.0.1:8091/` in your browser for the embedded Admin Console and paste the Admin Bearer Token printed/created at `bff/data/.domikia-demo/demo-admin.token` (or set via `DOMIKIA_DEMO_ADMIN_TOKEN`). New pairing codes default to `legacy` action-key policy unless `Allow L3 biometric_v2 enrollment` (`allowBiometricV2: true`) is explicitly approved when minting the code. In `--demo` mode, `domikia-bff` automatically isolates state under `bff/data/.domikia-demo/` (`demo.db`, `demo-jwt.secret`, `demo-admin.token`, `models/`) so demo pairings and uploads never mix with live data.

## Live Home Assistant & Production Deployment

1. Copy [bff/config.example.yaml](bff/config.example.yaml) (bare metal) or [bff/config.docker.example.yaml](bff/config.docker.example.yaml) (Docker) to `config.yaml` (ignored by Git).
2. Set `home_assistant.ws_url` (`wss://` recommended; use `ws://` only on isolated loopback/LAN dev), `home_assistant.rest_url` (`https://` recommended), `DOMIKIA_HA_TOKEN`, `server.public_base_urls`, `server.allowed_origins`, `server.trusted_proxy_ips`, and map your `resources` / `rooms` entities.
3. For Docker live mode, update [docker-compose.yml](docker-compose.yml) to replace `command` with `["--config", "/data/config.yaml"]` (removing `--demo` and `--demo-fixture`), mount `./config.yaml:/data/config.yaml:ro` with a dedicated live volume, set `server.timezone` (IANA name) to match your local tariff schedule, and terminate TLS in front of `127.0.0.1:8090` (Nginx / Caddy forwarding HTTPS + WebSocket). Keep `:8091` strictly on loopback and authenticate `/admin/v1/*` and `/internal/v1/*` with `Authorization: Bearer <token>` from `admin_token_file` (auto-generated `0600` on startup) or `DOMIKIA_ADMIN_TOKEN`.

## Connecting Providers & Custom 3D Models

- **Mock EVSE Provider Example**:
  ```bash
  python3 examples/mock-evse-provider/server.py --port 8092 --token "$(openssl rand -hex 16)"
  ```
- **Build & Package a Cross-Platform 3D Model Pack** (`.glb` -> `.glb` + `.usdz` `.zip` when Blender is installed):
  ```bash
  python3 tools/generate_generic_ev_glb.py --out /tmp/generic_ev.glb
  python3 tools/pack_model.py --glb /tmp/generic_ev.glb --id generic-ev --name "Generic EV" --author "Domikia Community" --license "CC0-1.0" --out /tmp/generic-ev-pack.zip
  ```
  Upload `/tmp/generic-ev-pack.zip` in the Admin Console (or `POST /admin/v1/models`). iOS clients automatically download the `.usdz` asset and HarmonyOS clients download the `.glb` asset from `/v1/models/{id}/asset` with SHA-256 integrity verification.

## Building Clients

- **iOS** (recorded showcase on iOS 26 hardware; project builds with Xcode 27 / iOS 27.0 SDK for RealityKit `EnvironmentResource` APIs per [ios/project.yml](ios/project.yml)):
  ```bash
  cd ios
  cp Local.xcconfig.example Local.xcconfig   # set your DEVELOPMENT_TEAM
  xcodegen generate
  open Domikia.xcodeproj
  ```
- **HarmonyOS**: Open `harmony/` in DevEco Studio, configure your signing files under the gitignored `harmony/.sign/` directory (never commit signing credentials or `.p7b`/`.p12`/`.cer` into `harmony/build-profile.json5`), and build `entry`.

## Security Notes

- **Transport**: Plain HTTP (`http://domikia.local:8090` / `http://127.0.0.1:8090`) is disabled by default for non-loopback LAN hosts unless explicitly enabled in settings (`allowInsecureLanHttp`) for isolated local development. Deploy production gateways behind HTTPS (`https://` / `wss://`), and terminate TLS (`wss://` / `https://`) on the Home Assistant hop as well; once paired, clients pin `pairedOrigin` and reject requests to any other origin until re-paired.
- **L3 Hardware Keys**: The official iOS and HarmonyOS clients gate `biometric_v2` action keys locally via Secure Enclave / HUKS biometric prompts (ATL3+ hardware biometrics on HarmonyOS). On the server side, the BFF validates enrolled P-256 public key possession and challenge signatures (server-enforced App Attest / HUKS hardware attestation for untrusted custom clients is not yet implemented).
- **Binary Provenance & Third-Party Notices**: See [NOTICE](NOTICE) and [ASSETS.md](ASSETS.md) for dependency notices and checked-in 3D/texture asset provenance.

## Community & Acknowledgments

- Thanks to the [LINUX DO](https://linux.do/) community for its open-source sharing culture and developer discussions.

## Contributing & Disclaimer

- Please read [CONTRIBUTING.md](CONTRIBUTING.md) before submitting PRs or adapters.
- Domikia is provided under the [Apache License 2.0](LICENSE) for personal smart-home, energy-monitoring, and standard-protocol automation use. Users are solely responsible for ensuring that any external data sources, adapters, or 3D assets they connect comply with applicable laws and third-party terms.
- **No Vehicle-Control Connectors Provided**: This repository does **not** provide, bundle, or distribute any vehicle connection methods, OEM telematics/cloud protocols, proprietary vehicle APIs, or remote car-control implementations for any vehicle brand. Domikia provides only the open JSON contract, self-hosted gateway framework, and cross-platform UI; any hardware integration must be built independently by the user using open standards (Home Assistant, OCPP, MQTT, Modbus, OBD-II, or official public APIs).
- **Showcase & Affiliation Disclaimer**: Any vehicle appearance, placeholder license plate, control interactions, battery telemetry, tariff figures, or smart-home states shown in showcase videos or screenshots are **local Demo Mode simulations** for UI/UX and contract illustration only. They do **not** represent any official affiliation, sponsorship, authorization, or endorsement by any automotive OEM, EVSE vendor, or smart-home brand; all trademarks and vehicle designs belong to their respective owners. This repository ships only procedurally generated generic 3D assets (`generic_ev`) and neutral placeholder plates (`DEMO·00000`).

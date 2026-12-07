# Domikia

**Safety-first self-hosted gateway & native cross-platform companion (iOS / HarmonyOS)** built on open JSON contracts for **Home Assistant**, **energy/EVSE adapters**, **space automation**, and **unified 3D model packs**.

## Key Highlights

- **L0–L3 Risk-Tiered Control**: High-risk actions (`L3`) enforce precondition checks (`controlRev`, `plugCycleId`, parking/safety interlocks) and hardware-backed P-256 challenge signatures (Secure Enclave / HUKS), explicitly distinguishing `confirmed` vs `uncertain` outcomes instead of blindly retrying.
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

## 1-Minute Quickstart (Docker Demo Mode)

```bash
docker compose up --build -d
curl -fsS http://127.0.0.1:8090/v1/healthz
```

Run Admin Console commands inside the container (the admin server binds strictly to container loopback `127.0.0.1:8091`):

```bash
docker compose exec domikia-bff wget -qO- \
  --post-data='{"deviceName":"My Phone"}' \
  --header='Content-Type: application/json' \
  http://127.0.0.1:8091/admin/v1/pairing-codes
```

## Bare-Metal Run

```bash
cd bff
go run ./cmd/domikia-bff --config ./config.example.yaml --demo
```

Open `http://127.0.0.1:8091/` in your browser for the embedded Admin Console. In `--demo` mode, `domikia-bff` automatically isolates state under `.domikia-demo/` (`demo.db`, `demo-jwt.secret`, `models/`) so demo pairings and uploads never mix with live data.

## Connecting Providers & Custom 3D Models

- **Mock EVSE Provider Example**:
  ```bash
  python3 examples/mock-evse-provider/server.py --port 8092 --token demo-provider-token
  ```
- **Build & Package a Cross-Platform 3D Model Pack** (`.glb` -> `.glb` + `.usdz` `.zip` when Blender is installed):
  ```bash
  python3 tools/generate_generic_ev_glb.py --out /tmp/generic_ev.glb
  python3 tools/pack_model.py --glb /tmp/generic_ev.glb --id generic-ev --name "Generic EV" --out /tmp/generic-ev-pack.zip
  ```
  Upload `/tmp/generic-ev-pack.zip` in the Admin Console (or `POST /admin/v1/models`). iOS clients automatically download the `.usdz` asset and HarmonyOS clients download the `.glb` asset from `/v1/models/{id}/asset`.

## Building Clients

- **iOS** (requires Xcode 27 / iOS 27.0 SDK for RealityKit `EnvironmentResource` APIs):
  ```bash
  cd ios
  cp Local.xcconfig.example Local.xcconfig   # set your DEVELOPMENT_TEAM
  xcodegen generate
  open Domikia.xcodeproj
  ```
- **HarmonyOS**: Open `harmony/` in DevEco Studio, configure your signing profile, and build `entry`.

## Security Notes

- **Transport**: Plain HTTP (`http://domikia.local:8090` / `http://127.0.0.1:8090`) is intended strictly for local LAN/loopback development. Deploy production gateways behind HTTPS (`https://` / `wss://`); configured custom gateways will never silently fail over to cleartext LAN HTTP.
- **L3 Hardware Keys**: The official iOS and HarmonyOS clients gate `biometric_v2` action keys locally via Secure Enclave / HUKS biometric prompts. On the server side, the BFF validates enrolled P-256 public key possession and challenge signatures (server-enforced App Attest / HUKS hardware attestation for untrusted custom clients is not yet implemented).

## Disclaimer

Domikia is provided under the [Apache License 2.0](LICENSE) for personal smart-home, energy-monitoring, and standard-protocol automation use. Users are solely responsible for ensuring that any external data sources, adapters, or 3D assets they connect comply with applicable laws and third-party terms.

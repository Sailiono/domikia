# Contributing to Domikia

Thank you for helping improve Domikia!

## Contribution Policy

To keep this project legally clean, vendor-neutral, and safe for everyone:

1. **No Reverse-Engineering or Packet-Capture Material**
   - Do **not** submit proprietary vendor endpoints, private app API wrappers, spoofed `User-Agent`/device headers, SSL-pinning bypasses, credential-extraction scripts, or packet-capture tutorials in Pull Requests or Issues.
   - Official adapters in this repository only use open standards (Home Assistant, OCPP, MQTT, Modbus, OBD-II, or documented public APIs) and the vendor-neutral [Domikia Provider Protocol](contract/schema/provider.schema.json).

2. **No Copyrighted Third-Party 3D Assets**
   - Only submit CC0 / permissively licensed or procedurally generated 3D models (`tools/generate_generic_ev_glb.py`). Do not upload models ripped from commercial apps or games.

3. **Keep Personal Data Out**
   - Never commit personal domains, Apple Developer Team IDs, Home Assistant tokens, or LAN IP addresses.

4. **Demo Mode Complete Privacy & Redaction (iOS / HarmonyOS / Android)**
   - All client platforms (and new UI views, widgets, notifications, or 3D features) must follow the [Demo Mode Privacy Specification](AGENTS.md#1-demo-mode-complete-privacy--redaction-specification-all-clients) so `demoMode == true` hides all locations, plates, third-party brands, and live gateways and blocks live control at the transport layer.

5. **Cross-Platform Parity & Platform-Native Craft**
   - New UI work across iOS, HarmonyOS, and Android should preserve visual hierarchy and scroll-driven dock collapse + status pill merge parity while adapting platform-native capabilities as described in [Cross-Platform Visual/Interaction Parity & Platform-Native Adaptation](AGENTS.md#2-cross-platform-visualinteraction-parity--platform-native-adaptation).

## Running Local Checks

```bash
cd bff
go vet ./...
go test -race ./...
```

For Python tools and example providers:

```bash
python3 -m py_compile tools/*.py examples/mock-evse-provider/server.py
```

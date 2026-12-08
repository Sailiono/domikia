# Domikia

[English](README.md) | **简体中文**

**面向车辆、充电桩/能源电表与全屋智能家居空间的自托管统一平台与原生双端应用（iOS / HarmonyOS）**，基于开放 JSON 契约构建，支持 **跨平台 3D 模型包扩展** 与 **L0–L4 分级安全控制**。

> [!NOTE]
> **这是多设备开放平台，并非单一品牌控车软件**：尽管演示视频主要展示控车与充电交互，但 Domikia 统一兼容 **车、充电桩 / 电表、居家房间与各类智能家居设备**；在车辆侧，**支持用户自行导入模型包（`.glb` / `.usdz`）并通过 Home Assistant 或开放 Provider 协议接入的任意车型**。本项目提供的是开放平台、契约体系与跨端客户端，不提供或内置任何特定车企的私有控车连接方式。

## 实机演示（iOS 26 & HarmonyOS 6）

https://github.com/user-attachments/assets/9ad7380e-8549-44e6-a4ad-59b2b41bd5ac

<sub>基于真机 iPhone Air 与 HarmonyOS 6 在**离线演示模式**下实录（模拟遥测数据与占位演示车牌，无任何真实控车或车企官方背书）。前半段展示双端对齐的共用体验（3D 实时展台、座舱温控与舒适、滑动底栏收缩与状态并排、能源对账、自动化演练、横屏双栏）；后半段为**左 iOS 26 / 右 HarmonyOS 6** 同屏对比双方原生特性（Liquid Glass vs HDS 沉浸光感、同轨可逆底栏、实时智感握姿左右手切换）。</sub>

## 核心特性

- **L0–L4 风险分级控车与控桩**：高危操作（`L3`）强制校验设备前置状态（`controlRev`、`plugCycleId`、驻车/离线安全联锁）以及硬件私钥 P-256 挑战签名（iOS Secure Enclave / HarmonyOS HUKS），并明确区分 `confirmed`（已确认执行）与 `uncertain`（超时或状态不明，不盲目自动重发）；未声明或不可用能力自动兜底为 `L4`（永久禁用）。
- **开放客户端与适配器契约（[contract/](contract/)）**：
  - `protocol.schema.json` 与 `catalog.schema.json`：全量快照与 WebSocket 增量补丁（patch）、服务端驱动房间卡片及自动化上下文规则。
  - `provider.schema.json`：厂商中立的 HTTP Sidecar 适配器契约（`/v1/manifest`、`/v1/state`、`/v1/actions/{action}`），可用于电表、充电桩/OCPP 网关、影音中枢与车辆遥测接入。
  - `model_pack.schema.json`：单一 `.zip` 3D 模型包格式，一次上传即可同时服务 HarmonyOS（`.glb`）与 iOS RealityKit（`.usdz`）。
- **内置本地管理后台（Loopback Admin Console）**：仅监听本机回环 `127.0.0.1:8091` 并带 CSRF Origin 校验，用于签发一次性设备配对码、查看与吊销已配对设备、检查外置 Provider 状态以及拖拽上传 3D 模型包。
- **双模式部署（Demo 零硬件体验 / Live 实景接入）**：支持单静态 Go 二进制裸机运行或 Docker Compose 容器部署；独立 `--demo` 模式无需任何真实硬件或 Home Assistant 即可完整体验，且演示数据自动隔离存放。

## 系统架构

```mermaid
flowchart LR
  HA["Home Assistant (WS/REST)"] --> BFF["domikia-bff (Go + SQLite WAL)"]
  PROV["外置 Providers (HTTP JSON /v1/*)"] --> BFF
  PACK["3D 模型包 (.zip: .glb + .usdz)"] --> BFF
  BFF <-->|"REST + WebSocket + DPoP"| IOS["iOS 客户端 (SwiftUI + RealityKit)"]
  BFF <-->|"REST + WebSocket + DPoP"| HM["HarmonyOS 客户端 (ArkUI + ArkGraphics 3D)"]
  ADMIN["本地管理后台 (127.0.0.1:8091)"] --> BFF
```

## 仓库目录结构

| 路径 | 说明 |
|---|---|
| [bff/](bff/) | Go 服务端网关（认证、DPoP、P-256 挑战签名、SQLite WAL、Home Assistant 客户端、Provider 轮询、投影引擎与本地 Admin UI） |
| [contract/](contract/) | 开放 JSON Schema 契约（`protocol`、`catalog`、`provider`、`model_pack`）、设计 Token 与演示 Fixture |
| [ios/](ios/) | 原生 iOS SwiftUI + RealityKit + Live Activity 客户端与 XcodeGen 工程配置（[project.yml](ios/project.yml)） |
| [harmony/](harmony/) | 原生 HarmonyOS ArkUI + ArkGraphics 3D + HUKS + 桌面卡片 / 实况窗客户端 |
| [examples/mock-evse-provider/](examples/mock-evse-provider/) | 仅依赖 Python 3 标准库的 `Provider Protocol v1` 充电桩参考适配器示例 |
| [tools/](tools/) | 程序化 3D 示例电动车生成脚本与 `.glb` / `.usdz` 模型打包脚本 |

## 1 分钟快速体验（Docker Demo 模式）

```bash
docker compose up --build -d
curl -fsS http://127.0.0.1:8090/v1/healthz
```

容器默认以 `--demo` 模式运行，宿主机仅绑定回环 `127.0.0.1:8090`；管理后台 `127.0.0.1:8091` 仅在容器内部回环监听。可通过 `docker compose exec` 签发配对码：

```bash
docker compose exec domikia-bff sh -c 'wget -qO- \
  --post-data="{\"deviceName\":\"My Phone\"}" \
  --header="Content-Type: application/json" \
  --header="Authorization: Bearer $(cat /data/.domikia-demo/demo-admin.token)" \
  http://127.0.0.1:8091/admin/v1/pairing-codes'
```

## 裸机运行（Demo 模式）

```bash
cd bff
go run ./cmd/domikia-bff --config ./config.example.yaml --demo
```

启动后在浏览器打开 `http://127.0.0.1:8091/` 进入本地管理后台，并填入 `bff/data/.domikia-demo/demo-admin.token`（或 `DOMIKIA_DEMO_ADMIN_TOKEN`）中的管理 Bearer Token；生成配对码默认签发 `legacy` 策略，仅当管理端显式勾选/传入 `allowBiometricV2: true` 时才允许直接注册 `biometric_v2`：

- **数据完全隔离**：在 `--demo` 模式下，`domikia-bff` 会自动把数据库、JWT 密钥、管理 Token 与上传的模型隔离在配置数据库同级目录下的 `.domikia-demo/`（默认 `bff/data/.domikia-demo/`，包含 `demo.db`、`demo-jwt.secret`、`demo-admin.token`、`models/`），不会混入生产库。

## 接入 Home Assistant 与生产部署

### 1. 准备配置文件

- **裸机运行**：复制 [bff/config.example.yaml](bff/config.example.yaml) 为 `bff/config.yaml`（`config.yaml` 与 `.env*` 已加入 `.gitignore`）。
- **Docker 运行**：复制 [bff/config.docker.example.yaml](bff/config.docker.example.yaml) 为 `config.yaml`，并按需修改映射。

关键配置项说明：

- `server.public_base_urls` 与 `server.allowed_origins`：填入客户端实际访问的外部 HTTPS 地址（以及本地开发 HTTP 地址）。
- `server.trusted_proxy_ips`：当位于 Nginx / Caddy 等反向代理后方时，加入代理所在网段/网关 IP。
- `home_assistant`：配置 `ws_url`（生产环境推荐 `wss://`）、`rest_url`（生产环境推荐 `https://`；`ws://` / `http://` 仅用于隔离回环或受信局域网开发），并通过环境变量 `DOMIKIA_HA_TOKEN`（或 `token_file`）提供 Home Assistant 长效访问令牌。
- `resources` 与 `rooms`：将你的车辆、充电桩、电网电表、影音设备实体 ID 与房间卡片映射到 Domikia 契约字段。

### 2. 生产 Docker 启动建议

编辑 [docker-compose.yml](docker-compose.yml)：

1. 去掉 `command` 中的 `--demo`（及 `--demo-fixture`），改为指向挂载配置 `["--config", "/data/config.yaml"]`。
2. 挂载只读配置与独立的生产数据卷（例如 `./config.yaml:/data/config.yaml:ro` 和 `domikia_live_data:/data`），通过环境文件传入 `DOMIKIA_HA_TOKEN`（及 `DOMIKIA_ADMIN_TOKEN`，或使用启动时自动生成的 `0600` `/data/admin.token`），并设置 `server.timezone` 以匹配本地峰谷电价与定时规则时区。
3. 使用 Nginx / Caddy 配置 TLS 证书，将 `https://` 与 WebSocket `wss://` 流量反代至 `127.0.0.1:8090`；管理端口 `8091` 保持回环隔离，需要管理时通过 SSH 端口转发或 `docker compose exec` 访问，严禁直接暴露到公网。

## 客户端构建与配对

### iOS 客户端

> 展示视频基于 iOS 26 真机实录；工程编译依赖包含 **iOS 27.0 SDK** 的 Xcode 27（用于 [ios/project.yml](ios/project.yml) 指定的 RealityKit `EnvironmentResource(equirectangular:options:)` 等新版 SDK 接口）以及 [XcodeGen](https://github.com/yonaskolb/XcodeGen)。

```bash
cd ios
cp Local.xcconfig.example Local.xcconfig   # 在 Local.xcconfig 中填入你的 DEVELOPMENT_TEAM
xcodegen generate
open Domikia.xcodeproj
```

### HarmonyOS 客户端

1. 使用 **DevEco Studio** 打开 [harmony/](harmony/) 目录。
2. 将你的鸿蒙签名证书与 Profile 放在已忽略提交的 `harmony/.sign/` 目录（切勿把任何个人签名凭据或证书路径提交到跟踪文件 `harmony/build-profile.json5`）。
3. 构建并运行 `entry` 模块到真机或模拟器。

### 配对与离线演示

- 在端侧「设置 → 网关配对」填写服务端地址（公网 HTTPS 或局域网地址）以及管理后台签发的一次性配对码，客户端会自动生成并导出硬件绑定公钥完成 DPoP 配对。
- 如暂未部署服务端，也可在 App 设置中（或在首页长按左上角车辆标题）随时切换**离线演示模式**，体验完整交互，切入演示模式后真实网络控制将被严格拦截。

## 接入外置 Provider 与自定义 3D 模型包

- **运行充电桩 Mock Provider**：
  ```bash
  python3 examples/mock-evse-provider/server.py --port 8092 --token "$(openssl rand -hex 16)"
  ```
  在 `bff/config.yaml` 中开启 `direct_charger.enabled: true`，将 `base_url` 指向 `http://127.0.0.1:8092`，`token_file` 指向保存了上述随机令牌的文件（详见 [examples/mock-evse-provider/README.md](examples/mock-evse-provider/README.md)）。
- **构建并打包跨平台 3D 模型包**（当本机安装 Blender 时，会同时自动生成 `.usdz` 并打包进 `.zip`）：
  ```bash
  python3 tools/generate_generic_ev_glb.py --out /tmp/generic_ev.glb
  python3 tools/pack_model.py --glb /tmp/generic_ev.glb --id generic-ev --name "Generic EV" --author "Domikia Community" --license "CC0-1.0" --out /tmp/generic-ev-pack.zip
  ```
  在管理后台（或 `POST /admin/v1/models`）上传 `/tmp/generic-ev-pack.zip` 后，iOS 客户端会自动拉取 `.usdz`，HarmonyOS 客户端会自动拉取 `.glb` 并完成 SHA-256 完整性校验（统一入口 `/v1/models/{id}/asset`）。

## API 与安全模型速查

### 安全等级（L0–L4）

| 等级 | 含义与交互约束 |
|---|---|
| `L0` / `L1` | 只读刷新或低风险常规设置（如目标电量微调、客厅灯光开关） |
| `L2` | 中风险状态变更（如启动/停止充电、空调开关、滑动确认），校验 `controlRev` / `plugCycleId` 前置条件 |
| `L3` | 高危操作（如访客充电放行、已放行时修改访客限额、关闭哨兵模式等），强制弹出专项确认页并发起单次 `challengeId` + 硬件 P-256 签名验证 |
| `L4` | 永久禁用动作（或未认证/Manifest 缺失及异常时的安全降级状态） |

### 端点分工

- **App 路由（`:8090`）**：`/v1/healthz`、`/v1/pair`、`/v1/session/refresh`、`/v1/snapshot`、`/v1/stream`（WebSocket）、`/v1/commands/challenge`、`/v1/commands`、`/v1/device/action-key*`、`/v1/automations*`、`/v1/models*`（除健康检查/配对/刷新外均强制校验 DPoP + Access Token）。
- **Admin 路由（`127.0.0.1:8091`）**：管理控制台页面及 `/admin/v1/{status,pairing-codes,devices,models}`（仅限回环 Host 与同源校验，与 App 公网端口物理/逻辑隔离）。

### 安全边界说明

- **传输安全**：客户端默认拒绝非回环主机的明文 `http://` 与 `ws://`（除非开发者在设置中显式开启「允许局域网明文 HTTP」）。生产环境请部署于 HTTPS / WSS 反向代理之后，并建议 Home Assistant 上游链路同样启用 `wss://` / `https://`；配对完成后客户端自动锁定 `pairedOrigin`，拒绝向其他域名发送令牌。
- **L3 硬件密钥边界**：官方 iOS 与 HarmonyOS 客户端通过 Secure Enclave / HUKS 生物识别提示保护 `biometric_v2` 动作私钥（HarmonyOS 强制要求 `ATL3+` 人脸或指纹，禁用降级或密码兜底）。服务端验证已注册 P-256 公钥持有权与挑战签名（针对不可信第三方自制客户端的服务端强制 App Attest / HUKS 硬件证书证明暂未实现）。

## 常见问题（FAQ）

- **Docker 启动后宿主机访问 `127.0.0.1:8091` 无响应？**
  正常现象。出于安全隔离，`8091` 仅绑定在**容器内部回环地址** `127.0.0.1`，宿主机未映射该端口。请按「1 分钟快速体验」使用 `docker compose exec domikia-bff wget ...` 调用管理接口。
- **iOS 生成工程提示找不到 `Local.xcconfig`？**
  `ios/Local.xcconfig` 为本地开发团队配置且已忽略提交，请在运行 `xcodegen generate` 前先执行 `cp ios/Local.xcconfig.example ios/Local.xcconfig`。
- **切换演示模式后真实设备会被控制吗？**
  不会。进入演示模式后，客户端状态与传输层会同步启用 `LiveFence` 闸门拦截并在所有异步签名/刷新重发边界校验演示状态；所有操作只更新本地沙盒演示快照。

## 社区与致谢

- 感谢 [LINUX DO](https://linux.do/) 社区提供的开放技术交流与开源分享氛围。

## 贡献与开源协议

- 提交代码或 Adapter 前请先阅读 [CONTRIBUTING.md](CONTRIBUTING.md)（包含反逆向/版权素材/隐私合规要求及本地自检命令）。
- 本项目基于 [Apache License 2.0](LICENSE) 开源；依赖署名与内嵌素材来源详见 [NOTICE](NOTICE) 与 [ASSETS.md](ASSETS.md)。用户接入外部数据源、适配器或第三方 3D 资源包时，请自行确保遵守相关法律法规与第三方服务条款。
- **不提供任何车辆控车连接方式**：本开源仓库**不提供、不内置、也不分发任何针对特定品牌或车型的车辆连接方式、车联网协议、私有控车接口或实车远程控制实现**。Domikia 仅提供开放 JSON 契约、自托管网关框架与跨端客户端界面；用户如需接入自有设备，请自行基于公开标准协议（如 Home Assistant、OCPP、MQTT、Modbus、OBD-II 或官方公开 API）合法合规地自行集成。
- **演示素材与商标免责声明**：仓库演示视频与截图中展示的车辆外观、占位演示车牌、控车交互、电量、电费及智能家居状态均为**本地演示模式下的模拟示例**，仅用于直观展示界面交互与开放契约能力，**不代表任何汽车厂商、充电桩厂商或智能家居品牌的官方合作、授权、赞助或背书**；相关商标与外观知识产权均归各自权利人所有。本开源仓库仅包含程序化生成的通用开源 3D 车模（`generic_ev`）与中性占位车牌（`DEMO·00000`）。

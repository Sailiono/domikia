# Binary & 3D Asset Provenance

All binary assets committed in this repository are original Domikia creations or procedurally generated assets. No third-party commercial 3D models, CAD files, OEM trade dress, real vehicle registration plates, or proprietary textures are included.

| Asset Path | Purpose | Bytes | SHA-256 | Generation / Provenance | License |
|---|---|---:|---|---|---|
| `harmony/entry/src/main/resources/rawfile/models/generic_ev.glb` | Generic procedural EV 3D model for HarmonyOS ArkGraphics 3D (13 geometric nodes, 0 images/textures, 0 plate meshes) | 66676 | `d647ec3f8cec7854d17fff05da5876f38144da76bcf8d2580f26faa857a87b96` | Procedurally generated deterministically by Domikia contributors via `python3 tools/generate_generic_ev_glb.py` | CC0-1.0 |
| `ios/Domikia/Resources/generic_ev.usdz` | Generic procedural EV 3D model for iOS RealityKit (converted from `generic_ev.glb`, 0 plate meshes) | 86947 | `a9c42960f2192d7edac14ad11f0b4544ebdd7079574926b1b66c0af6730e92c7` | Built from `generic_ev.glb` using Blender / OpenUSD (`pxr`) invoked via `tools/pack_model.py` | CC0-1.0 |
| `harmony/entry/src/main/resources/rawfile/models/ibl_day.ktx` | HarmonyOS 3D stage daytime studio environment cubemap | 524376 | `974ae4e07009643bc6194e718e1a9d92815ac411eab9eaf2f16d7063c576bc5a` | Procedurally synthesized HDR studio lighting map authored for Domikia | Apache-2.0 |
| `harmony/entry/src/main/resources/rawfile/models/ibl_night.ktx` | HarmonyOS 3D stage dark showroom environment cubemap | 524376 | `b17893ce91930a8e15716d5dd4a7f85304c36c1e0a13ecdaefbccd4bfe827b4d` | Procedurally synthesized HDR studio lighting map authored for Domikia | Apache-2.0 |
| `ios/Domikia/Resources/ibl_day.png` | iOS RealityKit daytime studio equirectangular lighting map | 29071 | `4c2c4aa6853c100384e83732b1ccf6ab074d46befc8396777575c6af9709f286` | Procedurally synthesized equirectangular lighting map authored for Domikia | Apache-2.0 |
| `ios/Domikia/Resources/ibl_night.png` | iOS RealityKit dark showroom equirectangular lighting map | 36328 | `4861a3cf567ac639a626d68aced41a28066c1a8c807650ddf737feb912ab58a7` | Procedurally synthesized equirectangular lighting map authored for Domikia | Apache-2.0 |
| `ios/Domikia/Resources/stage_contact_shadow_alpha.png` | 3D vehicle stage ground contact shadow alpha mask | 44394 | `db33a99bcafcdbcfbd9b37492f72d0005c43e9d62255562d11d543a46fd35047` | Procedurally generated soft-elliptical alpha mask authored for Domikia | Apache-2.0 |
| `ios/Domikia/Resources/stage_dark_floor_alpha.png` | 3D dark showroom floor vignette alpha mask | 33786 | `1dd1dc3cbc3c8e307cab9a8d7fd1eac67b85dae35ef394b3ee865067be223f43` | Procedurally generated radial alpha gradient authored for Domikia | Apache-2.0 |
| `ios/Domikia/Resources/stage_mirror_veil1_alpha.png` | 3D mirror floor subtle reflection veil mask 1 | 29003 | `709dc079b5a8ae2e41dfc40a5016ea360b2c9774edf7dcecdc3718472d9c6587` | Procedurally generated vertical alpha gradient authored for Domikia | Apache-2.0 |
| `ios/Domikia/Resources/stage_mirror_veil2_alpha.png` | 3D mirror floor subtle reflection veil mask 2 | 34967 | `a4a133682ce3c2db4c21f016b057d10f031e4a8810846690c5300b420b3b16e1` | Procedurally generated vertical alpha gradient authored for Domikia | Apache-2.0 |
| `ios/Domikia/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png` | iOS application launcher icon | 135848 | `367c6e566533ee990146fa369c64612b49dead3f15183336c83f5916bf6a834b` | Original Domikia geometric graphic | Apache-2.0 |
| `harmony/AppScope/resources/base/media/foreground.png` | HarmonyOS adaptive launcher foreground icon | 34510 | `9ab2413d151f9761feffb32781d0b22ee5f27c2bee4275e029d058205dc064ac` | Original Domikia geometric graphic | Apache-2.0 |
| `harmony/AppScope/resources/base/media/background.png` | HarmonyOS adaptive launcher background layer | 5352 | `8cef5e8b242cc0796802fb2a54d931e03a59fe8a17a1c297b8d5266b5efbc644` | Original Domikia gradient backdrop | Apache-2.0 |
| `harmony/entry/src/main/resources/base/media/startIcon.png` | HarmonyOS ability splash icon | 32411 | `ae6ce680bb623060d35c3e6940b5007ef3685c37df0a7e2928cbabf3ca02e43b` | Original Domikia geometric graphic | Apache-2.0 |
| `harmony/entry/src/main/resources/rawfile/lv_bolt.png` | HarmonyOS Live View charging bolt badge | 273 | `578c36e391e4301ce43ae695fdfa984e1a04d57e92769d095a9409c789649627` | Original Domikia geometric glyph | Apache-2.0 |
| `harmony/entry/src/main/resources/rawfile/lv_dot.png` | HarmonyOS Live View progress indicator dot | 228 | `61cff3e9ea35df8866f25022d8a8eb8215a618fead638b50670f4c3d1cff41dc` | Original Domikia geometric glyph | Apache-2.0 |

For client-specific manifests, see also [harmony/ASSETS.md](harmony/ASSETS.md) and [ios/ASSETS.md](ios/ASSETS.md).

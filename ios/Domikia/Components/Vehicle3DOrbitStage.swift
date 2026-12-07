import ImageIO
import QuartzCore
import RealityKit
import SwiftUI
import UIKit

private final class CacheStateBox: @unchecked Sendable {
    let lock = NSLock()
    var writeEpoch: Int = 0
}

enum VehicleStagePreviewCache {
    private static let state = CacheStateBox()

    static func currentEpoch() -> Int {
        state.lock.withLock { state.writeEpoch }
    }

    static func invalidateAndClear() {
        state.lock.withLock {
            state.writeEpoch += 1
            if let darkUrl = cacheURL(isDark: true) {
                try? FileManager.default.removeItem(at: darkUrl)
            }
            if let lightUrl = cacheURL(isDark: false) {
                try? FileManager.default.removeItem(at: lightUrl)
            }
        }
    }

    static func cacheURL(isDark: Bool) -> URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent(isDark ? "vehicle_stage_cache_dark.jpg" : "vehicle_stage_cache_light.jpg")
    }

    static func load(isDark: Bool) -> UIImage? {
        guard let url = cacheURL(isDark: isDark),
              let data = try? Data(contentsOf: url) else {
            return nil
        }
        return UIImage(data: data)
    }

    static func save(image: UIImage, isDark: Bool, epoch: Int) {
        guard let url = cacheURL(isDark: isDark) else { return }
        Task.detached(priority: .utility) {
            guard let data = image.jpegData(compressionQuality: 0.88) else { return }
            state.lock.withLock {
                guard epoch == state.writeEpoch else { return }
                try? data.write(to: url, options: [.atomic, .completeFileProtectionUnlessOpen])
            }
        }
    }
}

private enum VehicleStageConst {
    static let heroYawDeg: Float = 38.0
    static let heroPitchDeg: Float = 15.0
    static let heroDistM: Float = 9.2
    static let topYawDeg: Float = 270.0
    static let topPitchDeg: Float = 85.0
    static let topDistM: Float = 12.6
    static let targetYM: Float = 0.54
}

@MainActor
private final class VehicleARViewCoordinator: NSObject, UIGestureRecognizerDelegate {
    weak var arView: ARView?
    var anchorEntity: AnchorEntity?
    var rootEntity: Entity?
    var cameraEntity: PerspectiveCamera?
    var keyLight: Entity?
    var fillLight: Entity?
    var rimLight: Entity?

    var envDay: EnvironmentResource?
    var envNight: EnvironmentResource?

    var plateDemoFront: Entity?
    var plateDemoRear: Entity?
    var plateDemoFrontMirror: Entity?
    var plateDemoRearMirror: Entity?

    var studioDarkNode: Entity?
    var floorDarkNode: Entity?
    var mirrorNode: Entity?
    var contactShadowNode: Entity?
    var contactShadowMesh: Entity?
    var contactShadowTex: TextureResource?
    var sentryRingNode: Entity?
    var sunshadeNode: Entity?
    var sunshadeBarNode: Entity?
    private var loadGen: Int = 0

    func invalidateLoads() {
        loadGen += 1
    }

    let stageSortGroup = ModelSortGroup(depthPass: nil)

    weak var panGesture: UIPanGestureRecognizer?
    var yawDeg: Float = VehicleStageConst.heroYawDeg
    var pitchDeg: Float = VehicleStageConst.heroPitchDeg
    var distM: Float = VehicleStageConst.heroDistM
    var dragStartYaw: Float = VehicleStageConst.heroYawDeg
    var pinchStartDist: Float = VehicleStageConst.heroDistM
    var lastHapticYawBucket: Int = 0
    var lastDragHapticAt: Date = .distantPast

    var modelFileUrl: URL?
    var cameraConfig: ModelCameraConfig = ModelCameraConfig()
    var partMappings: [String: String] = [:]
    var lastLoadedModelKey: String = ""

    var isTopDown: Bool = false
    var loaded = false

    // Dirty-checking cache so updateUIView never repeats heavy RealityKit mutations
    var lastIsDark: Bool?
    var lastIsTopDown: Bool?
    var lastDemoMode: Bool?
    var lastSunshadePct: Double?
    var lastShowSentry: Bool?
    var lastIsTabActive: Bool?
    var lastIsWideLayout: Bool?

    var onToggleTopDownAction: (() -> Void)?
    var onDebugForceTopDown: (() -> Void)?
    var onSceneStateChange: ((Bool, Bool, String) -> Void)?

    // 120Hz ProMotion CADisplayLink for orbit inertia & fly-to animations
    private var displayLink: CADisplayLink?
    private enum AnimMode {
        case none
        case inertia(velYaw: Float)
        case flyTo(
            startYaw: Float,
            dYaw: Float,
            startPitch: Float,
            dPitch: Float,
            startDist: Float,
            dDist: Float,
            startAt: CFTimeInterval,
            durationSec: Double,
            targetTopDown: Bool,
            onDone: (() -> Void)?
        )
    }
    private var animMode: AnimMode = .none

    // Ring pulse task (only active when sentry is on & tab is active)
    var pulseTask: Task<Void, Never>?
    var snapshotTask: Task<Void, Never>?
    var ringPhase: Double = 0

    #if DEBUG
    private var perfLink: CADisplayLink?
    private var perfStart: CFTimeInterval = 0
    private var perfLast: CFTimeInterval = 0
    private var perfDts: [Double] = []
    #endif

    func setupScene(in arView: ARView, isDark: Bool) {
        self.arView = arView

        let anchor = AnchorEntity(world: .zero)
        arView.scene.addAnchor(anchor)
        anchorEntity = anchor

        let cam = PerspectiveCamera()
        cam.camera = PerspectiveCameraComponent(near: 0.1, far: 60.0, fieldOfViewInDegrees: 28.0)
        anchor.addChild(cam)
        cameraEntity = cam

        let key = makeDirectionalLight(pos: SIMD3<Float>(-4.2, 6.5, 4.5))
        let fill = makeDirectionalLight(pos: SIMD3<Float>(4.5, 4.0, -4.5))
        let rim = makeDirectionalLight(pos: SIMD3<Float>(0.4, 4.2, 6.0))
        anchor.addChild(key)
        anchor.addChild(fill)
        anchor.addChild(rim)
        keyLight = key
        fillLight = fill
        rimLight = rim

        applyCameraPose(isTopDown: isTopDown)

        Task { @MainActor [weak self] in
            await self?.loadModelAndHDR(initialDark: isDark)
        }
    }

    private func makeDirectionalLight(pos: SIMD3<Float>) -> Entity {
        let light = Entity()
        light.components.set(DirectionalLightComponent(color: .white, intensity: 1800, isRealWorldProxy: false))
        light.look(at: SIMD3<Float>(0, cameraConfig.targetYM, 0), from: pos, upVector: SIMD3<Float>(0, 1, 0), relativeTo: nil, forward: .negativeZ)
        return light
    }

    private func resolvedUsdzURL() -> (url: URL, key: String)? {
        if let custom = modelFileUrl, FileManager.default.fileExists(atPath: custom.path) {
            return (custom, custom.path)
        }
        if let bundled = Bundle.main.url(forResource: "generic_ev", withExtension: "usdz") {
            return (bundled, "bundle:generic_ev")
        }
        return nil
    }

    private func loadModelAndHDR(initialDark: Bool) async {
        loadGen += 1
        let gen = loadGen
        guard let target = resolvedUsdzURL() else {
            onSceneStateChange?(false, true, "缺少 3D 模型资源 (generic_ev.usdz)")
            return
        }

        do {
            let model = try await Entity(contentsOf: target.url)
            guard gen == loadGen, resolvedUsdzURL()?.key == target.key, let anchorEntity else { return }
            rootEntity?.removeFromParent()
            anchorEntity.addChild(model)
            anchorEntity.isEnabled = lastIsTabActive ?? true
            rootEntity = model
            lastLoadedModelKey = target.key
            bindSceneNodes(from: model)
            if target.key != "bundle:generic_ev" {
                applyUnlitStageMaterials(from: model, initialDark: initialDark)
            }

            if envDay == nil, let dayImg = Self.makeHDRStudioEquirectImage(isDark: false) {
                let loadedDay = try? await EnvironmentResource(equirectangular: dayImg, options: .init(samplingQuality: .normal))
                guard gen == loadGen, resolvedUsdzURL()?.key == target.key else { return }
                envDay = loadedDay
            }
            if envNight == nil, let nightImg = Self.makeHDRStudioEquirectImage(isDark: true) {
                let loadedNight = try? await EnvironmentResource(equirectangular: nightImg, options: .init(samplingQuality: .normal))
                guard gen == loadGen, resolvedUsdzURL()?.key == target.key else { return }
                envNight = loadedNight
            }
            guard gen == loadGen, resolvedUsdzURL()?.key == target.key else { return }

            loaded = true
            let dark = lastIsDark ?? initialDark
            applyThemeLighting(isDark: dark, isTopDown: isTopDown)
            applyPlateVisibility(demoMode: lastDemoMode ?? false)
            applySunshadePosition(lastSunshadePct ?? 0)
            sentryRingNode?.isEnabled = lastShowSentry ?? false

            #if DEBUG
            if let camEnv = ProcessInfo.processInfo.environment["DOMIKIA_CAMERA_YAW"] {
                if camEnv == "top" {
                    isTopDown = true
                    yawDeg = cameraConfig.topYawDeg
                    pitchDeg = cameraConfig.topPitchDeg
                    distM = cameraConfig.topDistM
                    applyShowroomVisibility(isDark: dark, isTopDown: true)
                    onDebugForceTopDown?()
                } else if let yawVal = Float(camEnv) {
                    yawDeg = Self.normalizeYaw(yawVal)
                    dragStartYaw = yawDeg
                }
            }
            #endif

            applyCameraPose(isTopDown: isTopDown)
            onSceneStateChange?(true, false, "")
            capturePreviewSnapshotIfHero(isDark: dark)
        } catch {
            guard gen == loadGen else { return }
            onSceneStateChange?(false, true, error.localizedDescription)
        }
    }

    func reloadModelIfNeeded(initialDark: Bool) {
        guard let target = resolvedUsdzURL(), target.key != lastLoadedModelKey else { return }
        lastLoadedModelKey = target.key
        rootEntity?.removeFromParent()
        rootEntity = nil
        loaded = false
        onSceneStateChange?(false, false, "")
        Task { @MainActor [weak self] in
            await self?.loadModelAndHDR(initialDark: initialDark)
        }
    }

    func capturePreviewSnapshotIfHero(isDark: Bool) {
        let gen = loadGen
        let cacheEpoch = VehicleStagePreviewCache.currentEpoch()
        snapshotTask?.cancel()
        snapshotTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(380))
            guard !Task.isCancelled,
                  let self,
                  gen == self.loadGen,
                  cacheEpoch == VehicleStagePreviewCache.currentEpoch(),
                  self.loaded,
                  !self.isTopDown,
                  !(self.lastDemoMode ?? false),
                  abs(self.yawDeg - self.cameraConfig.heroYawDeg) < 2.0,
                  (self.lastIsTabActive ?? true),
                  let arView = self.arView else {
                return
            }
            arView.snapshot(saveToHDR: false) { [weak self] image in
                guard let self, let image,
                      gen == self.loadGen,
                      cacheEpoch == VehicleStagePreviewCache.currentEpoch(),
                      !(self.lastDemoMode ?? false),
                      !self.isTopDown else { return }
                VehicleStagePreviewCache.save(image: image, isDark: isDark, epoch: cacheEpoch)
            }
        }
    }

    func bindSceneNodes(from root: Entity) {
        let nameFor = { (key: String, fallback: String) -> String in
            let v = self.partMappings[key]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return v.isEmpty ? fallback : v
        }
        plateDemoFront = findNode(root, "PlateDemoFront")
        plateDemoRear = findNode(root, "PlateDemoRear")
        plateDemoFrontMirror = findNode(root, "PlateDemoFront_Mirror")
        plateDemoRearMirror = findNode(root, "PlateDemoRear_Mirror")
        studioDarkNode = findNode(root, nameFor("studio_dark", "DomikiaStudioDark"))
        floorDarkNode = findNode(root, nameFor("floor_dark", "DomikiaFloorDark"))
        mirrorNode = findNode(root, nameFor("mirror_reflection", "DomikiaMirrorReflection"))
        contactShadowNode = findNode(root, nameFor("contact_shadow", "DomikiaContactShadow"))
        sentryRingNode = findNode(root, nameFor("sentry_ring", "DomikiaSentryRing"))
        sunshadeNode = findNode(root, nameFor("sunshade", "DomikiaSunshade"))
        sunshadeBarNode = findNode(root, nameFor("sunshade_bar", "DomikiaSunshadeBar"))
    }

    private func findNode(_ root: Entity, _ name: String) -> Entity? {
        if let direct = root.findEntity(named: name) { return direct }
        return recursiveSearch(root, target: name)
    }

    private func recursiveSearch(_ node: Entity, target: String) -> Entity? {
        if node.name == target { return node }
        for child in node.children {
            if let hit = recursiveSearch(child, target: target) { return hit }
        }
        return nil
    }

    private func findOwnMeshEntity(under node: Entity?) -> Entity? {
        guard let node else { return nil }
        if node.components[ModelComponent.self] != nil { return node }
        return node.children.first {
            $0.components[ModelComponent.self] != nil && !$0.name.hasPrefix("DomikiaMirrorVeil")
        }
    }

    private func makeUnlitAlphaMaterial(tint: UIColor, alphaTexture: TextureResource, opacityScale: Float) -> UnlitMaterial {
        var mat = UnlitMaterial(applyPostProcessToneMap: false)
        mat.color = .init(tint: tint)
        mat.blending = .transparent(opacity: .init(scale: opacityScale, texture: .init(alphaTexture)))
        mat.faceCulling = .none
        mat.writesDepth = false
        return mat
    }

    private func applyUnlit(
        to meshEntity: Entity?,
        resourceName: String,
        tint: UIColor,
        opacityScale: Float,
        sortOrder: Int32
    ) -> TextureResource? {
        guard let meshEntity,
              var model = meshEntity.components[ModelComponent.self],
              let url = Bundle.main.url(forResource: resourceName, withExtension: "png"),
              let tex = try? TextureResource.load(contentsOf: url, options: .init(semantic: .raw)) else {
            return nil
        }
        model.materials = [makeUnlitAlphaMaterial(tint: tint, alphaTexture: tex, opacityScale: opacityScale)]
        meshEntity.components.set(model)
        meshEntity.components.set(ModelSortGroupComponent(group: stageSortGroup, order: sortOrder))
        return tex
    }

    private func applyUnlitStageMaterials(from root: Entity, initialDark: Bool) {
        let floorTint = UIColor(red: 12.0 / 255.0, green: 14.0 / 255.0, blue: 17.0 / 255.0, alpha: 1.0)
        let shadowTint = UIColor(red: 22.0 / 255.0, green: 25.0 / 255.0, blue: 31.0 / 255.0, alpha: 1.0)

        let veil2Applied = applyUnlit(
            to: findOwnMeshEntity(under: findNode(root, "DomikiaMirrorVeil2")),
            resourceName: "stage_mirror_veil2_alpha",
            tint: floorTint,
            opacityScale: 0.92,
            sortOrder: 1
        ) != nil
        let veil1Applied = applyUnlit(
            to: findOwnMeshEntity(under: findNode(root, "DomikiaMirrorVeil1")),
            resourceName: "stage_mirror_veil1_alpha",
            tint: floorTint,
            opacityScale: 0.72,
            sortOrder: 2
        ) != nil
        let floorApplied = applyUnlit(
            to: findOwnMeshEntity(under: floorDarkNode),
            resourceName: "stage_dark_floor_alpha",
            tint: floorTint,
            opacityScale: 0.88,
            sortOrder: 3
        ) != nil

        let shadowMesh = findOwnMeshEntity(under: contactShadowNode)
        contactShadowMesh = shadowMesh
        contactShadowTex = applyUnlit(
            to: shadowMesh,
            resourceName: "stage_contact_shadow_alpha",
            tint: shadowTint,
            opacityScale: initialDark ? 0.90 : 0.58,
            sortOrder: 4
        )

        #if DEBUG
        print("[Domikia3D] stage unlit applied: shadow=\(contactShadowTex != nil) floor=\(floorApplied) veil1=\(veil1Applied) veil2=\(veil2Applied)")
        #endif
    }

    func applyPlateVisibility(demoMode: Bool) {
        plateDemoFront?.isEnabled = demoMode
        plateDemoRear?.isEnabled = demoMode
        plateDemoFrontMirror?.isEnabled = demoMode
        plateDemoRearMirror?.isEnabled = demoMode
    }

    func applyShowroomVisibility(isDark: Bool, isTopDown: Bool) {
        studioDarkNode?.isEnabled = isDark && !isTopDown
        floorDarkNode?.isEnabled = isDark && !isTopDown
        mirrorNode?.isEnabled = isDark && !isTopDown
        contactShadowNode?.isEnabled = true
    }

    func applySunshadePosition(_ pct: Double) {
        let clamped = Float(max(0, min(100, pct)))
        let t = clamped / 100.0
        if let sunshadeNode {
            sunshadeNode.scale = SIMD3<Float>(max(0.04, 1.0 - t * 0.96), 1.0, 1.0)
        }
        // In USDZ, root has rotateXYZ = (-90, 0, 0), so local Z maps to world +Y (vertical roof height).
        if let sunshadeBarNode {
            let x = -0.36 + 1.62 * t
            let roofArc = (x - 0.45) / 0.95
            let z = 1.561 - 0.11 * roofArc * roofArc
            sunshadeBarNode.position = SIMD3<Float>(x, 0.0, z)
        }
    }

    func applyThemeLighting(isDark: Bool, isTopDown: Bool) {
        if let arView {
            let bgColor = isDark
                ? UIColor(red: 12.0 / 255.0, green: 14.0 / 255.0, blue: 17.0 / 255.0, alpha: 1.0)
                : UIColor(red: 239.0 / 255.0, green: 236.0 / 255.0, blue: 230.0 / 255.0, alpha: 1.0)
            arView.backgroundColor = bgColor
            arView.environment.background = .color(bgColor)
            let chosenEnv = isDark ? (envNight ?? envDay) : (envDay ?? envNight)
            if let chosenEnv {
                arView.environment.lighting.resource = chosenEnv
                arView.environment.lighting.intensityExponent = isDark ? 0.55 : 0.45
            }
        }

        applyShowroomVisibility(isDark: isDark, isTopDown: isTopDown)

        if let contactShadowMesh, let contactShadowTex,
           var shadowModel = contactShadowMesh.components[ModelComponent.self] {
            let shadowTint = UIColor(red: 22.0 / 255.0, green: 25.0 / 255.0, blue: 31.0 / 255.0, alpha: 1.0)
            shadowModel.materials = [
                makeUnlitAlphaMaterial(
                    tint: shadowTint,
                    alphaTexture: contactShadowTex,
                    opacityScale: isDark ? 0.90 : 0.58
                )
            ]
            contactShadowMesh.components.set(shadowModel)
            contactShadowMesh.components.set(ModelSortGroupComponent(group: stageSortGroup, order: 4))
        }

        if isDark {
            keyLight?.components.set(DirectionalLightComponent(
                color: .init(red: 0.96, green: 0.98, blue: 1.0, alpha: 1.0),
                intensity: 3200,
                isRealWorldProxy: false
            ))
            fillLight?.components.set(DirectionalLightComponent(
                color: .init(red: 0.64, green: 0.84, blue: 0.92, alpha: 1.0),
                intensity: 950,
                isRealWorldProxy: false
            ))
            rimLight?.components.set(DirectionalLightComponent(
                color: .init(red: 0.80, green: 0.95, blue: 0.98, alpha: 1.0),
                intensity: 2200,
                isRealWorldProxy: false
            ))
        } else {
            keyLight?.components.set(DirectionalLightComponent(
                color: .init(red: 1.0, green: 0.99, blue: 0.97, alpha: 1.0),
                intensity: 3000,
                isRealWorldProxy: false
            ))
            fillLight?.components.set(DirectionalLightComponent(
                color: .init(red: 0.88, green: 0.94, blue: 0.98, alpha: 1.0),
                intensity: 1100,
                isRealWorldProxy: false
            ))
            rimLight?.components.set(DirectionalLightComponent(
                color: .init(red: 0.95, green: 0.98, blue: 1.0, alpha: 1.0),
                intensity: 1600,
                isRealWorldProxy: false
            ))
        }
    }

    func applyCameraPose(isTopDown: Bool) {
        guard let cameraEntity else { return }
        let yRad = yawDeg * .pi / 180.0
        let pRad = pitchDeg * .pi / 180.0
        let sp = sin(pRad)
        let cp = cos(pRad)
        let pitchT = max(0, (sp - 0.24) / 0.76)
        let effectiveDist = isTopDown ? distM : (distM + 3.65 * pow(pitchT, 0.75))
        let tx: Float = 0
        let ex = tx + effectiveDist * cp * cos(yRad)
        let ey = cameraConfig.targetYM + effectiveDist * sp
        let ez = effectiveDist * cp * sin(yRad)

        let eye = SIMD3<Float>(ex, ey, ez)
        let target = SIMD3<Float>(tx, cameraConfig.targetYM, 0)
        cameraEntity.look(at: target, from: eye, upVector: SIMD3<Float>(0, 1, 0), relativeTo: nil, forward: .negativeZ)
    }

    // MARK: - 120Hz DisplayLink Animations

    private func startDisplayLink() {
        guard displayLink == nil else { return }
        let link = CADisplayLink(target: self, selector: #selector(stepAnimation(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    func stopCameraAnimation() {
        animMode = .none
        displayLink?.invalidate()
        displayLink = nil
    }

    func flyCamera(
        toYaw: Float,
        toPitch: Float,
        toDist: Float,
        durationMs: Int,
        isTopDown targetTopDown: Bool,
        onDone: (() -> Void)? = nil
    ) {
        let dYaw = shortestYawDelta(from: yawDeg, to: toYaw)
        animMode = .flyTo(
            startYaw: yawDeg,
            dYaw: dYaw,
            startPitch: pitchDeg,
            dPitch: toPitch - pitchDeg,
            startDist: distM,
            dDist: toDist - distM,
            startAt: CACurrentMediaTime(),
            durationSec: max(0.12, Double(durationMs) / 1000.0),
            targetTopDown: targetTopDown,
            onDone: onDone
        )
        startDisplayLink()
    }

    func startOrbitInertia(vx: Double) {
        let velYaw = Float(max(-240, min(240, vx * 0.20)))
        guard abs(velYaw) >= 12 else {
            stopCameraAnimation()
            return
        }
        animMode = .inertia(velYaw: velYaw)
        startDisplayLink()
    }

    @objc private func stepAnimation(_ link: CADisplayLink) {
        let dt = Float(max(0.001, min(0.05, link.targetTimestamp - link.timestamp)))
        switch animMode {
        case .none:
            stopCameraAnimation()
        case .inertia(var velYaw):
            velYaw *= pow(0.08, dt)
            yawDeg = Self.normalizeYaw(yawDeg + velYaw * dt)
            applyCameraPose(isTopDown: false)
            if abs(velYaw) <= 3.0 {
                dragStartYaw = yawDeg
                stopCameraAnimation()
            } else {
                animMode = .inertia(velYaw: velYaw)
            }
        case let .flyTo(startYaw, dYaw, startPitch, dPitch, startDist, dDist, startAt, durationSec, targetTopDown, onDone):
            let u = min(1.0, (CACurrentMediaTime() - startAt) / durationSec)
            let e = Float(u * u * (3.0 - 2.0 * u))
            yawDeg = Self.normalizeYaw(startYaw + dYaw * e)
            pitchDeg = startPitch + dPitch * e
            distM = startDist + dDist * e
            applyCameraPose(isTopDown: targetTopDown)
            if u >= 1.0 {
                stopCameraAnimation()
                onDone?()
            }
        }
    }

    // MARK: - Native UIKit Gestures (zero ScrollView conflict)

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === panGesture, let pan = gestureRecognizer as? UIPanGestureRecognizer else {
            return true
        }
        guard !isTopDown else { return false }
        let vel = pan.velocity(in: pan.view)
        return abs(vel.x) > abs(vel.y) * 1.25
    }

    @objc func handlePan(_ pan: UIPanGestureRecognizer) {
        guard !isTopDown else { return }
        switch pan.state {
        case .began:
            stopCameraAnimation()
            dragStartYaw = yawDeg
            lastHapticYawBucket = Int(floor(yawDeg / 25.0))
        case .changed:
            let tx = pan.translation(in: pan.view).x
            yawDeg = Self.normalizeYaw(dragStartYaw + Float(tx) * 0.42)
            applyCameraPose(isTopDown: false)

            let bucket = Int(floor(yawDeg / 25.0))
            let now = Date()
            if bucket != lastHapticYawBucket && now.timeIntervalSince(lastDragHapticAt) > 0.045 {
                lastHapticYawBucket = bucket
                lastDragHapticAt = now
                HapticEngine.trigger(.tick)
            }
        case .ended, .cancelled:
            dragStartYaw = yawDeg
            startOrbitInertia(vx: pan.velocity(in: pan.view).x)
        default:
            break
        }
    }

    @objc func handlePinch(_ pinch: UIPinchGestureRecognizer) {
        switch pinch.state {
        case .began:
            stopCameraAnimation()
            pinchStartDist = distM
        case .changed:
            distM = max(5.2, min(13.5, pinchStartDist / Float(max(0.5, pinch.scale))))
            applyCameraPose(isTopDown: isTopDown)
        case .ended, .cancelled:
            pinchStartDist = distM
        default:
            break
        }
    }

    @objc func handleDoubleTap(_ tap: UITapGestureRecognizer) {
        guard tap.state == .ended else { return }
        onToggleTopDownAction?()
    }

    func syncPulseLoop(showSentry: Bool, active: Bool) {
        pulseTask?.cancel()
        pulseTask = nil
        sentryRingNode?.isEnabled = showSentry
        guard showSentry && active else { return }
        pulseTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                self.ringPhase = (self.ringPhase + 0.08).truncatingRemainder(dividingBy: 1.0)
                let s = Float(0.96 + 0.06 * sin(self.ringPhase * .pi * 2.0))
                // Local XY lies on the horizontal ground plane under root rotateXYZ(-90, 0, 0).
                self.sentryRingNode?.scale = SIMD3<Float>(s, s, 1.0)
                try? await Task.sleep(for: .milliseconds(80))
            }
        }
    }

    // MARK: - 32-bit Linear HDR Studio IBL Generator

    private static func clamp01(_ v: Float) -> Float {
        min(1.0, max(0.0, v))
    }

    private static func smoothstep(_ e0: Float, _ e1: Float, _ x: Float) -> Float {
        let t = clamp01((x - e0) / max(1e-6, e1 - e0))
        return t * t * (3.0 - 2.0 * t)
    }

    private static func makeHDRStudioEquirectImage(isDark: Bool) -> CGImage? {
        let w = 256
        let h = 128
        var pixels = [Float](repeating: 0, count: w * h * 4)

        let floorC: SIMD3<Float> = isDark ? SIMD3(0.004, 0.005, 0.008) : SIMD3(0.035, 0.040, 0.046)
        let wallC: SIMD3<Float> = isDark ? SIMD3(0.022, 0.028, 0.036) : SIMD3(0.11, 0.12, 0.135)
        let canopyC: SIMD3<Float> = isDark ? SIMD3(0.18, 0.22, 0.26) : SIMD3(0.42, 0.44, 0.48)
        let stripC: SIMD3<Float> = isDark ? SIMD3(0.94, 0.98, 1.0) : SIMD3(1.0, 0.99, 0.97)

        for py in 0 ..< h {
            let v = (Float(py) + 0.5) / Float(h)
            let theta = (0.5 - v) * .pi
            let cosT = cos(theta)
            let sinT = sin(theta)

            for px in 0 ..< w {
                let u = (Float(px) + 0.5) / Float(w)
                let phi = (u - 0.5) * 2.0 * .pi
                let dx = cosT * cos(phi)
                let dy = sinT
                let dz = cosT * sin(phi)

                var base: SIMD3<Float>
                if dy < 0 {
                    let t = smoothstep(0.0, 0.58, -dy)
                    base = wallC + (floorC - wallC) * t
                } else {
                    let t = smoothstep(0.10, 0.72, dy)
                    base = wallC + (canopyC - wallC) * t
                }

                let coveBand = isDark
                    ? smoothstep(0.01, 0.055, dy) * (1.0 - smoothstep(0.09, 0.20, dy)) * 0.55
                    : smoothstep(0.03, 0.08, dy) * (1.0 - smoothstep(0.14, 0.24, dy)) * 0.55

                let zenithStrip = smoothstep(0.56, 0.78, dy) * exp(-(dz * dz) / 0.045) * 4.2
                let az = atan2(dz, dx)
                let keyStrip = smoothstep(0.18, 0.30, dy) * (1.0 - smoothstep(0.38, 0.56, dy)) * exp(-pow(az - 2.25, 2) / 0.45) * 3.6
                let rimStrip = smoothstep(0.20, 0.32, dy) * (1.0 - smoothstep(0.42, 0.56, dy)) * exp(-pow(az + 0.85, 2) / 0.45) * 2.8

                let hdrRgb = base + stripC * (zenithStrip + keyStrip + rimStrip + coveBand)
                let idx = (py * w + px) * 4
                pixels[idx] = hdrRgb.x
                pixels[idx + 1] = hdrRgb.y
                pixels[idx + 2] = hdrRgb.z
                pixels[idx + 3] = 1.0
            }
        }

        let data = pixels.withUnsafeBytes { Data($0) }
        guard let provider = CGDataProvider(data: data as CFData),
              let space = CGColorSpace(name: CGColorSpace.extendedLinearSRGB) else {
            return nil
        }
        let bitmapInfo = CGBitmapInfo(
            rawValue: CGBitmapInfo.floatComponents.rawValue
                | CGImageAlphaInfo.premultipliedLast.rawValue
                | CGBitmapInfo.byteOrder32Little.rawValue
        )
        return CGImage(
            width: w,
            height: h,
            bitsPerComponent: 32,
            bitsPerPixel: 128,
            bytesPerRow: w * 16,
            space: space,
            bitmapInfo: bitmapInfo,
            provider: provider,
            decode: nil,
            shouldInterpolate: true,
            intent: .defaultIntent
        )
    }

    static func normalizeYaw(_ deg: Float) -> Float {
        let m = deg.truncatingRemainder(dividingBy: 360.0)
        return m < 0 ? m + 360.0 : m
    }

    private func shortestYawDelta(from: Float, to: Float) -> Float {
        var d = Self.normalizeYaw(to) - Self.normalizeYaw(from)
        if d > 180 { d -= 360 }
        else if d < -180 { d += 360 }
        return d
    }

    #if DEBUG
    private func startPerfProbe() {
        perfLink?.invalidate()
        perfDts.removeAll(keepingCapacity: true)
        perfStart = CACurrentMediaTime()
        perfLast = perfStart
        let link = CADisplayLink(target: self, selector: #selector(stepPerfProbe(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        perfLink = link
    }

    @objc private func stepPerfProbe(_ link: CADisplayLink) {
        let now = link.timestamp
        let dt = now - perfLast
        perfLast = now
        if dt > 0.0005 {
            perfDts.append(dt)
        }
        if now - perfStart >= 2.0 {
            perfLink?.invalidate()
            perfLink = nil
            let count = perfDts.count
            guard count > 0 else { return }
            let sum = perfDts.reduce(0, +)
            let avgMs = (sum / Double(count)) * 1000.0
            let maxMs = (perfDts.max() ?? 0) * 1000.0
            let fps = Double(count) / sum
            print(String(format: "[DomikiaPerf] samples=%d fps=%.1f avgMs=%.2f maxMs=%.2f", count, fps, avgMs, maxMs))
        }
    }
    #endif
}

private struct VehicleARViewRepresentable: UIViewRepresentable {
    let coordinator: VehicleARViewCoordinator
    let isDark: Bool
    let isTopDown: Bool
    let demoMode: Bool
    let sunshadePosPct: Double
    let showSentry: Bool
    let isTabActive: Bool
    let isWideLayout: Bool
    let modelFileUrl: URL?
    let cameraConfig: ModelCameraConfig?
    let partMappings: [String: String]

    func makeCoordinator() -> VehicleARViewCoordinator {
        coordinator
    }

    func makeUIView(context: Context) -> ARView {
        let arView = ARView(frame: .zero, cameraMode: .nonAR, automaticallyConfigureSession: false)
        let bgColor = isDark
            ? UIColor(red: 12.0 / 255.0, green: 14.0 / 255.0, blue: 17.0 / 255.0, alpha: 1.0)
            : UIColor(red: 239.0 / 255.0, green: 236.0 / 255.0, blue: 230.0 / 255.0, alpha: 1.0)
        arView.backgroundColor = bgColor
        arView.environment.background = .color(bgColor)
        arView.renderOptions = [
            .disableMotionBlur,
            .disableDepthOfField,
            .disableCameraGrain,
            .disableGroundingShadows,
            .disableAREnvironmentLighting,
            .disableFaceMesh,
            .disablePersonOcclusion,
        ]
        arView.isOpaque = true
        arView.isHidden = !isTabActive

        let coord = context.coordinator
        coord.modelFileUrl = modelFileUrl
        coord.cameraConfig = cameraConfig ?? ModelCameraConfig()
        coord.partMappings = partMappings
        coord.yawDeg = coord.cameraConfig.heroYawDeg
        coord.pitchDeg = coord.cameraConfig.heroPitchDeg
        coord.distM = coord.cameraConfig.heroDistM
        coord.dragStartYaw = coord.yawDeg
        coord.pinchStartDist = coord.distM
        coord.lastIsTabActive = isTabActive
        coord.setupScene(in: arView, isDark: isDark)

        let pan = UIPanGestureRecognizer(target: coord, action: #selector(VehicleARViewCoordinator.handlePan(_:)))
        pan.maximumNumberOfTouches = 1
        pan.delegate = coord
        coord.panGesture = pan
        arView.addGestureRecognizer(pan)

        let pinch = UIPinchGestureRecognizer(target: coord, action: #selector(VehicleARViewCoordinator.handlePinch(_:)))
        arView.addGestureRecognizer(pinch)

        let doubleTap = UITapGestureRecognizer(target: coord, action: #selector(VehicleARViewCoordinator.handleDoubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        arView.addGestureRecognizer(doubleTap)

        return arView
    }

    func updateUIView(_ uiView: ARView, context: Context) {
        let coord = context.coordinator
        coord.isTopDown = isTopDown
        coord.modelFileUrl = modelFileUrl
        coord.partMappings = partMappings
        if let cam = cameraConfig {
            coord.cameraConfig = cam
        }
        coord.reloadModelIfNeeded(initialDark: isDark)

        if coord.lastIsWideLayout != isWideLayout {
            let prev = coord.lastIsWideLayout
            coord.lastIsWideLayout = isWideLayout
            if prev != nil && coord.loaded && !isTopDown {
                let yaw = isWideLayout ? coord.cameraConfig.heroYawDeg + 8.0 : coord.cameraConfig.heroYawDeg
                coord.flyCamera(toYaw: yaw, toPitch: coord.cameraConfig.heroPitchDeg, toDist: coord.cameraConfig.heroDistM, durationMs: 520, isTopDown: false)
            }
        }

        if coord.lastIsTabActive != isTabActive {
            coord.lastIsTabActive = isTabActive
            uiView.isHidden = !isTabActive
            coord.anchorEntity?.isEnabled = isTabActive
            if !isTabActive {
                coord.stopCameraAnimation()
            }
            if coord.loaded {
                coord.syncPulseLoop(showSentry: showSentry, active: isTabActive)
            }
        }

        guard coord.loaded else {
            coord.lastIsDark = isDark
            coord.lastIsTopDown = isTopDown
            coord.lastDemoMode = demoMode
            coord.lastSunshadePct = sunshadePosPct
            coord.lastShowSentry = showSentry
            return
        }

        if coord.lastIsDark != isDark || coord.lastIsTopDown != isTopDown {
            let themeChanged = coord.lastIsDark != isDark
            coord.lastIsDark = isDark
            coord.lastIsTopDown = isTopDown
            coord.applyThemeLighting(isDark: isDark, isTopDown: isTopDown)
            if themeChanged {
                coord.capturePreviewSnapshotIfHero(isDark: isDark)
            }
        }

        if coord.lastDemoMode != demoMode {
            coord.lastDemoMode = demoMode
            coord.applyPlateVisibility(demoMode: demoMode)
        }

        if coord.lastSunshadePct != sunshadePosPct {
            coord.lastSunshadePct = sunshadePosPct
            coord.applySunshadePosition(sunshadePosPct)
        }

        if coord.lastShowSentry != showSentry {
            coord.lastShowSentry = showSentry
            coord.syncPulseLoop(showSentry: showSentry, active: isTabActive)
        }
    }

    static func dismantleUIView(_ uiView: ARView, coordinator: VehicleARViewCoordinator) {
        coordinator.invalidateLoads()
        coordinator.stopCameraAnimation()
        coordinator.pulseTask?.cancel()
        coordinator.pulseTask = nil
        coordinator.snapshotTask?.cancel()
        coordinator.snapshotTask = nil
    }
}

public struct Vehicle3DOrbitStage: View {
    public let vehicle: VehicleState
    public let charger: ChargerState
    public let palette: ThemePalette
    public let demoMode: Bool
    public let isWideLayout: Bool
    public let sunshadePosPct: Double
    public let stageHeight: CGFloat
    public let sentryActive: Bool
    public let pendingActionKey: String
    public let isTabActive: Bool
    public let modelFileUrl: URL?
    public let cameraConfig: ModelCameraConfig?
    public let partMappings: [String: String]

    public let onToggleTopDown: (Bool) -> Void
    public let onTapClimate: () -> Void
    public let onTapCharge: () -> Void
    public let onTapStatus: () -> Void

    @State private var coordinator = VehicleARViewCoordinator()
    @State private var sceneReady = false
    @State private var cachedPreview: UIImage?
    @State private var loadFailed = false
    @State private var loadErrorDetail = ""
    @State private var isTopDown = false
    @State private var hotspotsVisible = false
    @State private var pulseActive = false

    public init(
        vehicle: VehicleState,
        charger: ChargerState,
        palette: ThemePalette,
        demoMode: Bool,
        isWideLayout: Bool,
        sunshadePosPct: Double,
        stageHeight: CGFloat = 248,
        sentryActive: Bool,
        pendingActionKey: String,
        isTabActive: Bool,
        modelFileUrl: URL? = nil,
        cameraConfig: ModelCameraConfig? = nil,
        partMappings: [String: String] = [:],
        onToggleTopDown: @escaping (Bool) -> Void,
        onTapClimate: @escaping () -> Void,
        onTapCharge: @escaping () -> Void,
        onTapStatus: @escaping () -> Void
    ) {
        self.vehicle = vehicle
        self.charger = charger
        self.palette = palette
        self.demoMode = demoMode
        self.isWideLayout = isWideLayout
        self.sunshadePosPct = sunshadePosPct
        self.stageHeight = stageHeight
        self.sentryActive = sentryActive
        self.pendingActionKey = pendingActionKey
        self.isTabActive = isTabActive
        self.modelFileUrl = modelFileUrl
        self.cameraConfig = cameraConfig
        self.partMappings = partMappings
        self.onToggleTopDown = onToggleTopDown
        self.onTapClimate = onTapClimate
        self.onTapCharge = onTapCharge
        self.onTapStatus = onTapStatus
    }

    private var isSentryPending: Bool {
        pendingActionKey == "vehicle.primary:sentry_on" || pendingActionKey == "vehicle.primary:sentry_off"
    }

    private var isOtherVehiclePending: Bool {
        pendingActionKey.hasPrefix("vehicle.primary:") && !isSentryPending
    }

    private var showSentry: Bool {
        isSentryPending || sentryActive || vehicle.sentryActive
    }

    private func tireAlertColor(_ bar: Double, _ tempC: Double) -> Color {
        if bar > 0 && bar < 2.2 { return palette.coral }
        if tempC >= 42 { return palette.amber }
        return palette.teal
    }

    public var body: some View {
        ZStack {
            palette.bg

            if !sceneReady && !loadFailed {
                if let preview = cachedPreview {
                    Image(uiImage: preview)
                        .resizable()
                        .scaledToFill()
                        .frame(maxWidth: .infinity, maxHeight: stageHeight)
                        .clipped()
                        .allowsHitTesting(false)
                } else {
                    ZStack {
                        RadialGradient(
                            colors: [
                                (palette.isDark ? Color.white.opacity(0.05) : Color.black.opacity(0.045)),
                                .clear,
                            ],
                            center: .center,
                            startRadius: 10,
                            endRadius: stageHeight * 0.65
                        )
                        ProgressView()
                            .controlSize(.small)
                            .tint(palette.inkMuted)
                    }
                    .allowsHitTesting(false)
                }
            }

            VehicleARViewRepresentable(
                coordinator: coordinator,
                isDark: palette.isDark,
                isTopDown: isTopDown,
                demoMode: demoMode,
                sunshadePosPct: sunshadePosPct,
                showSentry: showSentry,
                isTabActive: isTabActive,
                isWideLayout: isWideLayout,
                modelFileUrl: modelFileUrl,
                cameraConfig: cameraConfig,
                partMappings: partMappings
            )
            .frame(maxWidth: .infinity)
            .frame(height: stageHeight)
            .opacity(sceneReady ? 1.0 : 0.0)
            .animation(.easeOut(duration: 0.24), value: sceneReady)
            .onAppear {
                cachedPreview = demoMode ? nil : VehicleStagePreviewCache.load(isDark: palette.isDark)
                coordinator.onToggleTopDownAction = { toggleTopDown() }
                coordinator.onDebugForceTopDown = {
                    isTopDown = true
                    hotspotsVisible = true
                    onToggleTopDown(true)
                }
                coordinator.onSceneStateChange = { ready, failed, detail in
                    sceneReady = ready
                    loadFailed = failed
                    loadErrorDetail = detail
                }
            }
            .onChange(of: palette.isDark) { _, dark in
                if !sceneReady {
                    cachedPreview = demoMode ? nil : VehicleStagePreviewCache.load(isDark: dark)
                }
            }
            .onChange(of: demoMode) { _, isDemo in
                cachedPreview = isDemo ? nil : VehicleStagePreviewCache.load(isDark: palette.isDark)
            }

            // 4-edge seamless canvas feathering matching HarmonyOS 3D showroom integration
            edgeFeathers

            if loadFailed {
                Text("3D 车模加载失败: \(loadErrorDetail)")
                    .font(.system(size: 11))
                    .foregroundStyle(palette.inkMuted)
                    .padding(.horizontal, 16)
            }

            if isOtherVehiclePending {
                RadialGradient(
                    colors: [palette.teal.opacity(0.18), .clear],
                    center: pulseActive ? .trailing : .leading,
                    startRadius: 8,
                    endRadius: stageHeight * 0.45
                )
                .allowsHitTesting(false)
                .animation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true), value: pulseActive)
                .onAppear { pulseActive = true }
                .onDisappear { pulseActive = false }
            }

            if sentryActive || vehicle.sentryActive {
                HStack(spacing: 4) {
                    Circle().fill(palette.amber).frame(width: 6, height: 6)
                    Text("哨兵守护中")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(palette.amber)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .glassEffect(.regular.tint(palette.amber.opacity(0.14)), in: .capsule)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                .padding(.trailing, 14)
                .padding(.top, 6)
                .allowsHitTesting(false)
            }

            if isTopDown {
                topDownHotspots
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: stageHeight)
        .onDisappear {
            coordinator.stopCameraAnimation()
            coordinator.pulseTask?.cancel()
            coordinator.pulseTask = nil
        }
    }

    private func toggleTopDown() {
        if isTopDown {
            isTopDown = false
            coordinator.isTopDown = false
            coordinator.applyShowroomVisibility(isDark: palette.isDark, isTopDown: false)
            withAnimation(DomikiaSprings.interactive) {
                hotspotsVisible = false
            }
            onToggleTopDown(false)
            let targetYaw = isWideLayout ? coordinator.cameraConfig.heroYawDeg + 8.0 : coordinator.cameraConfig.heroYawDeg
            coordinator.flyCamera(
                toYaw: targetYaw,
                toPitch: coordinator.cameraConfig.heroPitchDeg,
                toDist: coordinator.cameraConfig.heroDistM,
                durationMs: 420,
                isTopDown: false
            ) {
                coordinator.dragStartYaw = coordinator.yawDeg
                coordinator.pinchStartDist = coordinator.distM
                HapticEngine.trigger(.confirm)
            }
            return
        }

        isTopDown = true
        coordinator.isTopDown = true
        coordinator.applyShowroomVisibility(isDark: palette.isDark, isTopDown: true)
        hotspotsVisible = false
        onToggleTopDown(true)
        coordinator.flyCamera(
            toYaw: coordinator.cameraConfig.topYawDeg,
            toPitch: coordinator.cameraConfig.topPitchDeg,
            toDist: coordinator.cameraConfig.topDistM,
            durationMs: 460,
            isTopDown: true
        ) {
            coordinator.dragStartYaw = coordinator.yawDeg
            coordinator.pinchStartDist = coordinator.distM
            HapticEngine.trigger(.threshold)
            withAnimation(DomikiaSprings.hotspot) {
                hotspotsVisible = true
            }
        }
    }

    private var edgeFeathers: some View {
        ZStack {
            VStack {
                LinearGradient(colors: [palette.bg, palette.bg.opacity(0.62), .clear], startPoint: .top, endPoint: .bottom)
                    .frame(height: 54)
                Spacer()
                LinearGradient(colors: [.clear, palette.bg.opacity(0.72), palette.bg], startPoint: .top, endPoint: .bottom)
                    .frame(height: 64)
            }
            HStack {
                LinearGradient(colors: [palette.bg, palette.bg.opacity(0.62), .clear], startPoint: .leading, endPoint: .trailing)
                    .frame(width: 44)
                Spacer()
                LinearGradient(colors: [.clear, palette.bg.opacity(0.62), palette.bg], startPoint: .leading, endPoint: .trailing)
                    .frame(width: 44)
            }
        }
        .allowsHitTesting(false)
    }

    private var topDownHotspots: some View {
        GlassEffectContainer(spacing: 12) {
            GeometryReader { geo in
                let h = geo.size.height
                ZStack {
                    tireHotspot("左前", bar: vehicle.tires.fl, tempC: vehicle.tireTempsC.fl, isLeft: true)
                        .position(x: 82, y: h * 0.24)
                    tireHotspot("右前", bar: vehicle.tires.fr, tempC: vehicle.tireTempsC.fr, isLeft: false)
                        .position(x: geo.size.width - 82, y: h * 0.24)
                    tireHotspot("左后", bar: vehicle.tires.rl, tempC: vehicle.tireTempsC.rl, isLeft: true)
                        .position(x: 82, y: h * 0.71)
                    tireHotspot("右后", bar: vehicle.tires.rr, tempC: vehicle.tireTempsC.rr, isLeft: false)
                        .position(x: geo.size.width - 82, y: h * 0.71)

                    if vehicle.fridgeActive || vehicle.hasFridgeTemp {
                        Button {
                            onTapStatus()
                        } label: {
                            Text(
                                vehicle.fridgeActive
                                    ? "冷暖箱 \(vehicle.fridgeMode == "warm" ? "制热" : "制冷")\(vehicle.hasFridgeTemp ? " \(Int(vehicle.fridgeTempC.rounded()))°C" : "")"
                                    : "冷暖箱 关闭"
                            )
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(vehicle.fridgeActive ? palette.teal : palette.inkSecondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .glassEffect(.regular.interactive(), in: .capsule)
                        }
                        .buttonStyle(.plain)
                        .position(x: 68, y: h * 0.48)
                    }

                    Button {
                        HapticEngine.trigger(.tick)
                        onTapClimate()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "thermometer.medium")
                                .font(.system(size: 11))
                                .foregroundStyle(vehicle.acActive ? palette.accent : palette.inkSecondary)
                            Text(
                                vehicle.acActive
                                    ? String(format: "空调 %.1f°C", vehicle.targetTempC)
                                    : (vehicle.hasCabinTemp ? String(format: "座舱 %.1f°C", vehicle.cabinTempC) : "控温")
                            )
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(palette.inkPrimary)
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .glassEffect(
                            vehicle.acActive ? .regular.tint(palette.accent.opacity(0.2)).interactive() : .regular.interactive(),
                            in: .capsule
                        )
                    }
                    .buttonStyle(.plain)
                    .position(x: geo.size.width - 68, y: h * 0.48)

                    Button {
                        HapticEngine.trigger(.tick)
                        onTapCharge()
                    } label: {
                        HStack(spacing: 5) {
                            Circle()
                                .fill((vehicle.charging || charger.charging) ? palette.teal : (charger.plugged ? palette.amber : palette.inkMuted))
                                .frame(width: 7, height: 7)
                            Text(
                                vehicle.charging && vehicle.chargePowerKw > 0.05
                                    ? String(format: "充电 %.1f kW", vehicle.chargePowerKw)
                                    : (charger.plugged ? "已插枪 · 上限\(Int(vehicle.limitSocPct.rounded()))%" : "充电口\(vehicle.chargePortOpen ? "开" : "关")")
                            )
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(palette.inkPrimary)
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .glassEffect(
                            (vehicle.charging || charger.charging)
                                ? .regular.tint(palette.teal.opacity(0.2)).interactive()
                                : .regular.interactive(),
                            in: .capsule
                        )
                    }
                    .buttonStyle(.plain)
                    .position(x: 78, y: h - 20)
                }
            }
        }
        .opacity(hotspotsVisible ? 1 : 0)
        .scaleEffect(hotspotsVisible ? 1 : 0.88)
        .animation(DomikiaSprings.hotspot, value: hotspotsVisible)
    }

    private func tireHotspot(_ label: String, bar: Double, tempC: Double, isLeft: Bool) -> some View {
        let color = tireAlertColor(bar, tempC)
        return Button {
            HapticEngine.trigger(.tick)
            onTapStatus()
        } label: {
            HStack(spacing: 4) {
                if !isLeft {
                    HStack(spacing: 0) {
                        Circle().fill(color).frame(width: 4, height: 4)
                        Rectangle().fill(color.opacity(0.7)).frame(width: 32, height: 1.2)
                    }
                }

                VStack(alignment: isLeft ? .trailing : .leading, spacing: 1) {
                    HStack(spacing: 4) {
                        Circle().fill(color).frame(width: 5, height: 5)
                        Text(bar > 0 ? String(format: "%.1f bar", bar) : "-- bar")
                            .font(.system(size: 11.5, weight: .bold))
                            .monospacedDigit()
                            .foregroundStyle(palette.inkPrimary)
                    }
                    Text(tempC > -40 ? "\(label) · \(Int(tempC.rounded()))°C" : label)
                        .font(.system(size: 9.5))
                        .foregroundStyle(palette.inkSecondary)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .glassEffect(.regular.interactive(), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                if isLeft {
                    HStack(spacing: 0) {
                        Rectangle().fill(color.opacity(0.7)).frame(width: 32, height: 1.2)
                        Circle().fill(color).frame(width: 4, height: 4)
                    }
                }
            }
        }
        .buttonStyle(.plain)
    }
}

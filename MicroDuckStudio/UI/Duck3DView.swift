import SwiftUI
import SceneKit
import simd

/// 官方 Studio 3D 鸭子的原生 SceneKit 版本。
///
/// 直接读取官方 `web/model/model.json` + `meshes.bin`（与应用一起打包，Apache-2.0，见 MODEL_NOTICE.md）：
/// - 16 个刚体、15 个关节，关节轴与刚体四元数跟网页版 `duck3d.js` 完全同源；
/// - `joints[15]` 按 JOINT_NAMES 顺序驱动关节，`gravity` 驱动机身俯仰/横滚；
/// - 支持单指旋转 / 双指缩放，点「回正」回到默认前 3/4 视角。
struct Duck3DView: UIViewRepresentable {
    var joints: [Double] = []
    var gravity: [Double]? = nil
    var resetToken: Int = 0
    var modelRevision: Int = 0
    var allowsCameraControl: Bool = true

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView()
        view.backgroundColor = .clear
        view.allowsCameraControl = allowsCameraControl
        view.autoenablesDefaultLighting = false
        view.antialiasingMode = .multisampling4X
        view.preferredFramesPerSecond = 30
        view.rendersContinuously = false
        view.isPlaying = true
        view.defaultCameraController.interactionMode = .orbitTurntable
        view.defaultCameraController.inertiaEnabled = true
        context.coordinator.attach(to: view)
        return view
    }

    func updateUIView(_ uiView: SCNView, context: Context) {
        uiView.allowsCameraControl = allowsCameraControl
        context.coordinator.update(joints: joints, gravity: gravity)
        if context.coordinator.lastResetToken != resetToken {
            context.coordinator.lastResetToken = resetToken
            context.coordinator.resetCamera()
        }
        if context.coordinator.lastModelRevision != modelRevision {
            context.coordinator.lastModelRevision = modelRevision
            context.coordinator.reloadModel()
        }
    }

    final class Coordinator {
        static let jointNames = ["left_hip_yaw", "left_hip_roll", "left_hip_pitch", "left_knee", "left_ankle",
                                 "neck_pitch", "head_pitch", "head_yaw", "head_roll", "mouth",
                                 "right_hip_yaw", "right_hip_roll", "right_hip_pitch", "right_knee", "right_ankle"]

        private let scene = SCNScene()
        private let worldNode = SCNNode()
        private let trunkNode = SCNNode()
        private let contentNode = SCNNode()
        private let fallbackRoot = SCNNode()
        private let cameraNode = SCNNode()
        private weak var view: SCNView?
        private var jointNodes: [String: (node: SCNNode, axis: SIMD3<Float>)] = [:]
        private var attached = false
        private var loadGeneration = 0
        private var lastJoints: [Double] = []
        private var lastGravity: [Double]?
        private var homePosition = SCNVector3(0.53, 0.23, 0.30)
        private var homeTarget = SCNVector3(0, 0.10, 0)
        var lastResetToken = 0
        var lastModelRevision = 0

        func attach(to view: SCNView) {
            self.view = view
            guard !attached else { return }
            attached = true
            buildScene()
            view.scene = scene
            view.pointOfView = cameraNode
            loadModel()
        }

        private func buildScene() {
            // 模型坐标系是 Z 朝上（MJCF / three.js）；绕 X 轴转 -90° 变成 SceneKit 的 Y 朝上。
            worldNode.eulerAngles = SCNVector3(-CGFloat.pi / 2, 0, 0)
            scene.rootNode.addChildNode(worldNode)
            worldNode.addChildNode(trunkNode)
            trunkNode.addChildNode(contentNode)
            // 降级几何体直接挂在世界根节点下（Y 朝上），不经过 Z-up → Y-up 的 worldNode 旋转。
            scene.rootNode.addChildNode(fallbackRoot)

            let camera = SCNCamera()
            camera.fieldOfView = 30
            camera.zNear = 0.01
            camera.zFar = 20
            camera.wantsHDR = false
            camera.wantsExposureAdaptation = false
            cameraNode.camera = camera
            scene.rootNode.addChildNode(cameraNode)
            applyCamera(homePosition: homePosition, target: homeTarget)

            let key = SCNLight()
            key.type = .directional
            key.color = UIColor(red: 1.0, green: 0.95, blue: 0.86, alpha: 1)
            key.intensity = 1050
            let keyNode = SCNNode(); keyNode.light = key
            keyNode.eulerAngles = SCNVector3(-0.55, 0.45, 0)
            scene.rootNode.addChildNode(keyNode)

            let fill = SCNLight()
            fill.type = .directional
            fill.color = UIColor(red: 0.88, green: 0.92, blue: 1.0, alpha: 1)
            fill.intensity = 420
            let fillNode = SCNNode(); fillNode.light = fill
            fillNode.eulerAngles = SCNVector3(-0.2, -1.1, 0)
            scene.rootNode.addChildNode(fillNode)

            let rim = SCNLight()
            rim.type = .directional
            rim.color = UIColor(red: 0.82, green: 0.89, blue: 1.0, alpha: 1)
            rim.intensity = 620
            let rimNode = SCNNode(); rimNode.light = rim
            rimNode.eulerAngles = SCNVector3(-0.9, 2.4, 0)
            scene.rootNode.addChildNode(rimNode)

            let ambient = SCNLight()
            ambient.type = .ambient
            ambient.color = UIColor(white: 0.96, alpha: 1)
            ambient.intensity = 330
            let ambientNode = SCNNode(); ambientNode.light = ambient
            scene.rootNode.addChildNode(ambientNode)
        }

        private func applyCamera(homePosition: SCNVector3, target: SCNVector3) {
            cameraNode.position = homePosition
            cameraNode.look(at: target, up: SCNVector3(0, 1, 0), localFront: SCNVector3(0, 0, -1))
            if let controller = view?.defaultCameraController {
                controller.target = target
            }
        }

        func resetCamera() {
            applyCamera(homePosition: homePosition, target: homeTarget)
            view?.defaultCameraController.target = homeTarget
        }

        func reloadModel() {
            contentNode.childNodes.forEach { $0.removeFromParentNode() }
            fallbackRoot.childNodes.forEach { $0.removeFromParentNode() }
            contentNode.simdPosition = .zero
            trunkNode.simdPosition = .zero
            trunkNode.simdOrientation = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
            jointNodes.removeAll()
            loadModel()
        }

        private func loadModel() {
            loadGeneration += 1
            let generation = loadGeneration
            let candidates = DuckModelStore.loadCandidates()
            guard !candidates.isEmpty else {
                buildFallbackDuck()
                return
            }
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                var built: DuckModelBuilder.Result?
                for candidate in candidates {
                    guard let manifestData = try? Data(contentsOf: candidate.manifest),
                          let binData = try? Data(contentsOf: candidate.bin) else { continue }
                    if let result = DuckModelBuilder.build(manifestData: manifestData, binData: binData) {
                        built = result
                        break
                    }
                }
                DispatchQueue.main.async {
                    guard let self, self.loadGeneration == generation else { return }
                    if let built {
                        self.attachModel(built)
                    } else {
                        self.buildFallbackDuck()
                    }
                }
            }
        }

        private func attachModel(_ built: DuckModelBuilder.Result) {
            let mj = built.manifest
            guard let root = mj.bodies.first(where: { $0.parent < 0 }) else {
                buildFallbackDuck()
                return
            }
            fallbackRoot.childNodes.forEach { $0.removeFromParentNode() }
            contentNode.childNodes.forEach { $0.removeFromParentNode() }
            jointNodes.removeAll()
            let rootPos = Self.float3(root.pos)
            trunkNode.simdPosition = rootPos
            contentNode.simdPosition = -rootPos

            var inners: [SCNNode] = []
            for (index, body) in mj.bodies.enumerated() {
                let node = SCNNode()
                node.name = body.name ?? "body_\(index)"
                node.simdPosition = Self.float3(body.pos)
                node.simdOrientation = Self.quat(body.quat)
                let inner = SCNNode()
                node.addChildNode(inner)
                if let joint = body.joint {
                    let axis = Self.normalize(Self.float3(joint.axis))
                    jointNodes[joint.name] = (inner, axis)
                }
                for geom in body.geoms {
                    guard let geometry = built.geometries[geom.mesh]?.copy() as? SCNGeometry else { continue }
                    let material = SCNMaterial()
                    material.lightingModel = .physicallyBased
                    let color = Self.color(rgba: geom.rgba)
                    material.diffuse.contents = color
                    material.roughness.contents = Self.roughness(rgba: geom.rgba)
                    material.metalness.contents = 0.0
                    geometry.materials = [material]
                    let meshNode = SCNNode(geometry: geometry)
                    meshNode.simdPosition = Self.float3(geom.pos)
                    meshNode.simdOrientation = Self.quat(geom.quat)
                    inner.addChildNode(meshNode)
                }
                inners.append(inner)
                if body.parent < 0 {
                    contentNode.addChildNode(node)
                } else if body.parent < inners.count {
                    inners[body.parent].addChildNode(node)
                }
            }
            // 采用刚体包围盒估算相机，使默认视角装下整只鸭子。
            let (minB, maxB) = contentNode.boundingBox
            if minB.x.isFinite, maxB.x.isFinite {
                // boundingBox 是 content 局部（Z-up）坐标；模型 x/y/z → 世界 x/z/-y。
                let cx = Double((minB.x + maxB.x) / 2)
                let cy = Double((minB.y + maxB.y) / 2)
                let cz = Double((minB.z + maxB.z) / 2)
                let height = max(0.18, Double(maxB.z - minB.z))
                let distance = (height / 0.92) / (2 * tan(15.0 * .pi / 180.0))
                let az = -30.0 * .pi / 180.0
                let el = 12.0 * .pi / 180.0
                homeTarget = SCNVector3(cx, cz, -cy)
                homePosition = SCNVector3(
                    cx + distance * cos(el) * cos(az),
                    cz + distance * sin(el),
                    -cy - distance * cos(el) * sin(az)
                )
                applyCamera(homePosition: homePosition, target: homeTarget)
            }
            applyJoints(lastJoints)
            applyGravity(lastGravity)
        }

        func update(joints: [Double], gravity: [Double]?) {
            lastJoints = joints
            lastGravity = gravity
            guard !jointNodes.isEmpty else { return }
            applyJoints(joints)
            applyGravity(gravity)
        }

        private func applyJoints(_ joints: [Double]) {
            guard joints.count == 15 else { return }
            for (index, name) in Self.jointNames.enumerated() {
                guard let entry = jointNodes[name] else { continue }
                let rad = Float(joints[index])
                guard rad.isFinite else { continue }
                entry.node.simdOrientation = simd_quatf(angle: rad, axis: entry.axis)
            }
        }

        private func applyGravity(_ gravity: [Double]?) {
            guard let gravity, gravity.count == 3 else {
                trunkNode.simdOrientation = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
                return
            }
            let g = SIMD3<Float>(Float(gravity[0]), Float(gravity[1]), Float(gravity[2]))
            let len = simd_length(g)
            guard len > 1e-4 else { return }
            trunkNode.simdOrientation = simd_quatf(from: g / len, to: SIMD3<Float>(0, 0, -1))
        }

        private func buildFallbackDuck() {
            // 仅当内置与 Studio 同步的模型都读不到/无效时使用。fallbackRoot 在场景根节点下，
            // 已经是 Y 朝上坐标，不能再放进会旋转 -90° 的 worldNode 里。
            contentNode.childNodes.forEach { $0.removeFromParentNode() }
            fallbackRoot.childNodes.forEach { $0.removeFromParentNode() }
            jointNodes.removeAll()
            let yellow = UIColor(red: 0.96, green: 0.71, blue: 0.0, alpha: 1)
            let body = SCNNode(geometry: SCNBox(width: 0.14, height: 0.10, length: 0.12, chamferRadius: 0.03))
            body.geometry?.firstMaterial?.diffuse.contents = yellow
            body.position = SCNVector3(0, 0.14, 0)
            fallbackRoot.addChildNode(body)
            let head = SCNNode(geometry: SCNSphere(radius: 0.055))
            head.geometry?.firstMaterial?.diffuse.contents = yellow
            head.position = SCNVector3(0.06, 0.24, 0)
            fallbackRoot.addChildNode(head)
            let beak = SCNNode(geometry: SCNCone(topRadius: 0.012, bottomRadius: 0.035, height: 0.06))
            beak.geometry?.firstMaterial?.diffuse.contents = UIColor.orange
            beak.eulerAngles = SCNVector3(x: 0, y: 0, z: -Float.pi / 2)
            beak.position = SCNVector3(0.12, 0.23, 0)
            fallbackRoot.addChildNode(beak)
            let eye = SCNNode(geometry: SCNSphere(radius: 0.008))
            eye.geometry?.firstMaterial?.diffuse.contents = UIColor.black
            eye.position = SCNVector3(0.095, 0.262, 0.035)
            fallbackRoot.addChildNode(eye)
            homePosition = SCNVector3(0.5, 0.28, 0.40)
            homeTarget = SCNVector3(0, 0.16, 0)
            applyCamera(homePosition: homePosition, target: homeTarget)
        }

        // MARK: 数学工具

        private static func float3(_ v: [Double]) -> SIMD3<Float> {
            guard v.count >= 3 else { return .zero }
            return SIMD3<Float>(Float(v[0]), Float(v[1]), Float(v[2]))
        }

        private static func normalize(_ v: SIMD3<Float>) -> SIMD3<Float> {
            let len = simd_length(v)
            return len > 1e-6 ? v / len : SIMD3<Float>(0, 0, 1)
        }

        /// 官方 quat 是 [w, x, y, z]。
        private static func quat(_ q: [Double]) -> simd_quatf {
            guard q.count >= 4 else { return simd_quatf(ix: 0, iy: 0, iz: 0, r: 1) }
            return simd_quatf(ix: Float(q[1]), iy: Float(q[2]), iz: Float(q[3]), r: Float(q[0]))
        }

        private static func near(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 0.04 }

        private static func color(rgba: [Double]?) -> UIColor {
            guard let c = rgba, c.count >= 3 else { return UIColor(white: 0.8, alpha: 1) }
            let r = c[0], g = c[1], b = c[2]
            if near(r, 0.98) && near(g, 0.71) && near(b, 0.0) { return UIColor(red: 0.96, green: 0.71, blue: 0.0, alpha: 1) }
            if near(r, 0.29) && near(g, 0.29) && near(b, 0.29) { return UIColor(red: 0.37, green: 0.38, blue: 0.40, alpha: 1) }
            if near(r, 0.35) && near(g, 0.38) && near(b, 0.40) { return UIColor(red: 0.30, green: 0.32, blue: 0.34, alpha: 1) }
            if near(r, 0.26) && near(g, 0.28) && near(b, 0.30) { return UIColor(red: 0.18, green: 0.20, blue: 0.22, alpha: 1) }
            if near(r, 0.54) && near(g, 0.85) && near(b, 0.83) { return UIColor(red: 0.53, green: 0.83, blue: 0.80, alpha: 1) }
            if r > 0.75 && g > 0.75 && b > 0.75 { return UIColor(red: 0.93, green: 0.93, blue: 0.91, alpha: 1) }
            return UIColor(red: r, green: g, blue: b, alpha: c.count > 3 ? c[3] : 1)
        }

        private static func roughness(rgba: [Double]?) -> Double {
            guard let c = rgba, c.count >= 3 else { return 0.5 }
            let r = c[0], g = c[1], b = c[2]
            if near(r, 0.98) && near(g, 0.71) && near(b, 0.0) { return 0.42 }
            if near(r, 0.29) && near(g, 0.29) && near(b, 0.29) { return 0.58 }
            if near(r, 0.26) && near(g, 0.28) && near(b, 0.30) { return 0.40 }
            if near(r, 0.54) && near(g, 0.85) && near(b, 0.83) { return 0.60 }
            if r > 0.75 && g > 0.75 && b > 0.75 { return 0.50 }
            return 0.55
        }
    }
}

// MARK: - 本地模型缓存

/// 官方模型随 App 打包；也可以从当前 Studio 拉取 `/model/model.json` 与 `/model/meshes.bin` 缓存到 Application Support，
/// 下次启动或切换模型版本后 Duck3DView 会优先加载缓存，失败再回退内置模型。
enum DuckModelStore {
    private static var cacheDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("MicroDuckStudio", isDirectory: true)
            .appendingPathComponent("ModelCache", isDirectory: true)
    }

    static func cachedFiles() -> (manifest: URL, bin: URL)? {
        let dir = cacheDirectory
        let manifest = dir.appendingPathComponent("model.json")
        let bin = dir.appendingPathComponent("meshes.bin")
        guard FileManager.default.fileExists(atPath: manifest.path),
              FileManager.default.fileExists(atPath: bin.path) else { return nil }
        return (manifest, bin)
    }

    static func bundledFiles() -> (manifest: URL, bin: URL)? {
        guard let manifest = Bundle.main.url(forResource: "model", withExtension: "json"),
              let bin = Bundle.main.url(forResource: "meshes", withExtension: "bin") else { return nil }
        return (manifest, bin)
    }

    static func loadCandidates() -> [(manifest: URL, bin: URL)] {
        var out: [(manifest: URL, bin: URL)] = []
        if let cached = cachedFiles() { out.append(cached) }
        if let bundled = bundledFiles() { out.append(bundled) }
        return out
    }

    static func save(manifest: Data, bin: Data) throws {
        let dir = cacheDirectory
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        // 先写网格再写清单：清单出现时网格一定已就位；cachedFiles 要求两者都存在。
        try bin.write(to: dir.appendingPathComponent("meshes.bin"), options: .atomic)
        try manifest.write(to: dir.appendingPathComponent("model.json"), options: .atomic)
    }

    static func clearCache() {
        try? FileManager.default.removeItem(at: cacheDirectory)
    }

    static var hasCachedModel: Bool { cachedFiles() != nil }

    static var summary: String {
        guard let cached = cachedFiles() else { return L("App 内置官方模型") }
        let attrs = try? FileManager.default.attributesOfItem(atPath: cached.bin.path)
        let bytes = (attrs?[.size] as? NSNumber)?.intValue ?? 0
        return String(format: L("Studio 同步模型（%.1f MB）"), Double(bytes) / 1024.0 / 1024.0)
    }
}

// MARK: - 官方模型解码

enum DuckModelBuilder {
    struct Manifest: Decodable {
        let bodies: [Body]
        let meshes: [String: MeshDesc]
    }
    struct Body: Decodable {
        let name: String?
        let parent: Int
        let pos: [Double]
        let quat: [Double]
        let joint: Joint?
        let geoms: [Geom]
    }
    struct Joint: Decodable {
        let name: String
        let axis: [Double]
    }
    struct Geom: Decodable {
        let mesh: String
        let pos: [Double]
        let quat: [Double]
        let rgba: [Double]?
    }
    struct MeshDesc: Decodable {
        let voff: Int
        let nverts: Int
        let ioff: Int
        let ntris: Int
        let index_bytes: Int
        let bbox_min: [Double]
        let bbox_max: [Double]
    }
    struct Result {
        let manifest: Manifest
        let geometries: [String: SCNGeometry]
    }

    static func build(manifestData: Data, binData: Data) -> Result? {
        guard let manifest = try? JSONDecoder().decode(Manifest.self, from: manifestData) else { return nil }
        var geometries: [String: SCNGeometry] = [:]
        for (name, desc) in manifest.meshes {
            if let g = makeGeometry(desc: desc, bin: binData) { geometries[name] = g }
        }
        guard !geometries.isEmpty else { return nil }
        return Result(manifest: manifest, geometries: geometries)
    }

    private static func makeGeometry(desc: MeshDesc, bin: Data) -> SCNGeometry? {
        let n = desc.nverts
        let tri = desc.ntris
        guard n > 0, tri > 0, desc.bbox_min.count >= 3, desc.bbox_max.count >= 3 else { return nil }
        let bytesPerIndex = desc.index_bytes == 2 ? 2 : 4
        guard desc.voff >= 0, desc.ioff >= 0,
              desc.voff + n * 6 <= bin.count,
              desc.ioff + tri * 3 * bytesPerIndex <= bin.count else { return nil }

        var positions = [SIMD3<Float>](repeating: .zero, count: n)
        bin.withUnsafeBytes { raw in
            for i in 0..<n {
                for k in 0..<3 {
                    let off = desc.voff + (i * 3 + k) * 2
                    let q = Int16(bitPattern: raw.loadUnaligned(fromByteOffset: off, as: UInt16.self))
                    let span = desc.bbox_max[k] - desc.bbox_min[k]
                    let val = desc.bbox_min[k] + (Double(q) + 32768.0) / 65535.0 * (span == 0 ? 1 : span)
                    positions[i][k] = Float(val)
                }
            }
        }

        var indices = [UInt32](repeating: 0, count: tri * 3)
        bin.withUnsafeBytes { raw in
            if desc.index_bytes == 2 {
                for i in 0..<(tri * 3) {
                    let off = desc.ioff + i * 2
                    indices[i] = UInt32(raw.loadUnaligned(fromByteOffset: off, as: UInt16.self))
                }
            } else {
                for i in 0..<(tri * 3) {
                    let off = desc.ioff + i * 4
                    indices[i] = raw.loadUnaligned(fromByteOffset: off, as: UInt32.self)
                }
            }
        }

        // 按 30° 折边角生成法线（接近官方 toCreasedNormals）：相邻面夹角超过阈值就断开法线，
        // 避免把机壳/腿部的硬边全部糊成圆滑面。按 (顶点, 量化法线) 去重，控制顶点数量。
        let cosLimit: Float = 0.8660254 // cos(30°)
        var faceNormals = [SIMD3<Float>](repeating: .zero, count: tri)
        for t in 0..<tri {
            let i0 = Int(indices[t * 3])
            let i1 = Int(indices[t * 3 + 1])
            let i2 = Int(indices[t * 3 + 2])
            guard i0 < n, i1 < n, i2 < n else { continue }
            let cross = simd_cross(positions[i1] - positions[i0], positions[i2] - positions[i0])
            let len = simd_length(cross)
            if len > 1e-9 { faceNormals[t] = cross / len }
        }
        // 用 CSR 结构记录每个顶点相邻的面，避免 Swift 嵌套数组的堆分配。
        var counts = [Int](repeating: 0, count: n)
        for idx in indices {
            let v = Int(idx)
            if v < n { counts[v] += 1 }
        }
        var offsets = [Int](repeating: 0, count: n + 1)
        for i in 0..<n { offsets[i + 1] = offsets[i] + counts[i] }
        var cursor = offsets
        var incident = [Int](repeating: 0, count: offsets[n])
        for t in 0..<tri {
            for k in 0..<3 {
                let v = Int(indices[t * 3 + k])
                if v < n {
                    incident[cursor[v]] = t
                    cursor[v] += 1
                }
            }
        }
        var outPositions = [SIMD3<Float>]()
        var outNormals = [SIMD3<Float>]()
        outPositions.reserveCapacity(n * 2)
        outNormals.reserveCapacity(n * 2)
        var outIndices = [UInt32](repeating: 0, count: tri * 3)
        var dedup = [UInt64: UInt32]()
        dedup.reserveCapacity(n * 2)
        for t in 0..<tri {
            let fn = faceNormals[t]
            let fnValid = simd_length_squared(fn) > 1e-12
            for k in 0..<3 {
                let vi = Int(indices[t * 3 + k])
                guard vi < n else { continue }
                var sum = SIMD3<Float>.zero
                if fnValid {
                    for p in offsets[vi]..<offsets[vi + 1] {
                        let nf = faceNormals[incident[p]]
                        if simd_dot(fn, nf) >= cosLimit { sum += nf }
                    }
                }
                let nn: SIMD3<Float>
                if simd_length_squared(sum) > 1e-12 { nn = simd_normalize(sum) }
                else if fnValid { nn = fn }
                else { nn = SIMD3<Float>(0, 0, 1) }
                let qx = Int8(clamping: Int((nn.x * 127).rounded()))
                let qy = Int8(clamping: Int((nn.y * 127).rounded()))
                let qz = Int8(clamping: Int((nn.z * 127).rounded()))
                let key = (UInt64(vi) << 24)
                    | (UInt64(UInt8(bitPattern: qx)) << 16)
                    | (UInt64(UInt8(bitPattern: qy)) << 8)
                    | UInt64(UInt8(bitPattern: qz))
                if let existing = dedup[key] {
                    outIndices[t * 3 + k] = existing
                } else {
                    let newIndex = UInt32(outPositions.count)
                    outPositions.append(positions[vi])
                    outNormals.append(nn)
                    dedup[key] = newIndex
                    outIndices[t * 3 + k] = newIndex
                }
            }
        }
        let outCount = outPositions.count
        guard outCount > 0 else { return nil }
        let posData = outPositions.withUnsafeBufferPointer { Data(buffer: $0) }
        let normData = outNormals.withUnsafeBufferPointer { Data(buffer: $0) }
        let indexData = outIndices.withUnsafeBufferPointer { Data(buffer: $0) }
        let posSource = SCNGeometrySource(data: posData, semantic: .vertex, vectorCount: outCount,
                                          usesFloatComponents: true, componentsPerVector: 3,
                                          bytesPerComponent: MemoryLayout<Float>.size, dataOffset: 0,
                                          dataStride: MemoryLayout<SIMD3<Float>>.stride)
        let normSource = SCNGeometrySource(data: normData, semantic: .normal, vectorCount: outCount,
                                           usesFloatComponents: true, componentsPerVector: 3,
                                           bytesPerComponent: MemoryLayout<Float>.size, dataOffset: 0,
                                           dataStride: MemoryLayout<SIMD3<Float>>.stride)
        let element = SCNGeometryElement(data: indexData, primitiveType: .triangles,
                                         primitiveCount: tri, bytesPerIndex: 4)
        return SCNGeometry(sources: [posSource, normSource], elements: [element])
    }
}

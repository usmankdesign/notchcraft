import AppKit
import SceneKit
import SwiftUI

/// AirPods in real 3D, turning like they do in the iPhone's Dynamic Island when the case opens.
///
/// The model is built from SceneKit shapes (Apple ships no AirPods model apps can use), lit like
/// glossy white plastic, and rendered once as a turntable of frames. Showing it is then just
/// picking a frame by time: smooth, nearly free, and it shows the same on screen and in snapshots.
enum AirPodsModel {
    enum Kind: String { case airpods, pro, max }

    static func kind(for symbol: String) -> Kind? {
        switch symbol {
        case "airpodspro": .pro
        case "airpodsmax": .max
        case "airpods", "airpods.gen3": .airpods
        default: nil
        }
    }

    static let frameCount = 60

    @MainActor private static var cache: [Kind: [NSImage]] = [:]
    @MainActor private static var rendering: Set<Kind> = []

    /// The turntable for a model, rendering it the first time it's asked for.
    @MainActor
    static func frames(for kind: Kind, ready: @escaping ([NSImage]) -> Void) {
        if let frames = cache[kind] { ready(frames); return }
        guard !rendering.contains(kind) else {
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(100))
                frames(for: kind, ready: ready)
            }
            return
        }
        rendering.insert(kind)
        Task.detached(priority: .userInitiated) {
            let frames = render(kind)
            await MainActor.run {
                cache[kind] = frames
                rendering.remove(kind)
                ready(frames)
            }
        }
    }

    /// Renders the model in advance, so the first connection doesn't wait.
    @MainActor
    static func warmUp() {
        for kind in [Kind.pro, .airpods] { frames(for: kind) { _ in } }
    }

    // MARK: Rendering

    nonisolated static func render(_ kind: Kind, pixels: CGFloat = 96, frames frameTotal: Int = frameCount) -> [NSImage] {
        let scene = SCNScene()
        let model = SCNNode()
        scene.rootNode.addChildNode(model)
        switch kind {
        case .pro where loadMesh(kind) != nil, .airpods where loadMesh(kind) != nil:
            // The smooth meshes from scripts/airpods/generate.py.
            let parts = loadMesh(kind)!
            let front = meshNode(parts, mirrored: false)
            front.position = SCNVector3(-0.32, -0.08, 0.38)
            front.eulerAngles.y = 0.25
            let back = meshNode(parts, mirrored: true)
            back.position = SCNVector3(0.36, 0.1, -0.36)
            back.eulerAngles.y = .pi + 0.25
            model.addChildNode(front)
            model.addChildNode(back)
        case .pro, .airpods:
            let pro = kind == .pro
            // As Apple shows them: one bud in front and lower, the other behind and higher, both
            // with the stem on the left, so the front one shows its ear tip and the back one its
            // outer face with the vents.
            let front = bud(pro: pro, side: -1)
            front.position = SCNVector3(-0.32, -0.08, 0.38)
            front.eulerAngles.y = 0.25
            let back = bud(pro: pro, side: 1)
            back.position = SCNVector3(0.36, 0.1, -0.36)
            back.eulerAngles.y = .pi + 0.25
            model.addChildNode(front)
            model.addChildNode(back)
        case .max:
            model.addChildNode(headphones())
        }
        model.eulerAngles.x = 0.12

        let camera = SCNCamera()
        camera.fieldOfView = 26
        camera.wantsHDR = false
        let cameraNode = SCNNode()
        cameraNode.camera = camera
        cameraNode.position = SCNVector3(0, 0.05, 5.9)
        scene.rootNode.addChildNode(cameraNode)

        let key = SCNLight()
        key.type = .directional
        key.intensity = 700
        let keyNode = SCNNode()
        keyNode.light = key
        keyNode.eulerAngles = SCNVector3(-0.6, -0.45, 0)
        scene.rootNode.addChildNode(keyNode)

        let fill = SCNLight()
        fill.type = .directional
        fill.intensity = 380
        let fillNode = SCNNode()
        fillNode.light = fill
        fillNode.eulerAngles = SCNVector3(-0.2, 0.9, 0)
        scene.rootNode.addChildNode(fillNode)

        // A light from behind for the soft bright edge Apple's render has.
        let rim = SCNLight()
        rim.type = .directional
        rim.intensity = 520
        let rimNode = SCNNode()
        rimNode.light = rim
        rimNode.eulerAngles = SCNVector3(-0.3, .pi, 0)
        scene.rootNode.addChildNode(rimNode)

        let ambient = SCNLight()
        ambient.type = .ambient
        ambient.intensity = 60
        let ambientNode = SCNNode()
        ambientNode.light = ambient
        scene.rootNode.addChildNode(ambientNode)

        scene.background.contents = NSColor.clear
        // A studio around the model for reflections: bright softboxes above and to the sides,
        // darker below, like the soft gloss on Apple's product renders.
        scene.lightingEnvironment.contents = studioEnvironment()
        scene.lightingEnvironment.intensity = 0.75

        let renderer = SCNRenderer(device: MTLCreateSystemDefaultDevice(), options: nil)
        renderer.scene = scene
        renderer.pointOfView = cameraNode
        renderer.autoenablesDefaultLighting = false

        var frames: [NSImage] = []
        for index in 0..<frameTotal {
            model.eulerAngles.y = CGFloat(Double(index) / Double(frameTotal) * 2 * .pi)
            let image = renderer.snapshot(atTime: 0, with: CGSize(width: pixels, height: pixels), antialiasingMode: .multisampling4X)
            image.size = NSSize(width: pixels / 2, height: pixels / 2)
            frames.append(image)
        }
        return frames
    }

    /// An equirectangular studio: a large softbox overhead, two strips at the sides, a dim floor.
    /// Drawn with Core Graphics, which is safe off the main thread.
    nonisolated static func studioEnvironment() -> CGImage? {
        let width = 512, height = 256
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        let colors = [CGColor(gray: 0.18, alpha: 1), CGColor(gray: 0.55, alpha: 1), CGColor(gray: 0.95, alpha: 1)] as CFArray
        if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceGray(), colors: colors, locations: [0, 0.5, 1]) {
            // Core Graphics' origin is bottom left: dark floor at the bottom, bright sky at the top.
            context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: height), options: [])
        }
        context.setFillColor(gray: 1, alpha: 1)
        for rect in [CGRect(x: 120, y: 200, width: 280, height: 46),
                     CGRect(x: 40, y: 110, width: 36, height: 110),
                     CGRect(x: 296, y: 110, width: 36, height: 110)] {
            context.addPath(RoundedRectangle(cornerRadius: Radius.md, style: .continuous).path(in: rect).cgPath)
        }
        context.fillPath()
        return context.makeImage()
    }

    // MARK: Meshes

    struct MeshPart {
        let name: String
        let material: Int
        let positions: [SCNVector3]
        let normals: [SCNVector3]
        let indices: [UInt32]
    }

    /// Where the meshes are: the app's Resources/AirPods, or MACISLAND_AIRPODS_DIR for previews.
    nonisolated static func meshURL(_ kind: Kind) -> URL? {
        if let dir = ProcessInfo.processInfo.environment["MACISLAND_AIRPODS_DIR"] {
            return URL(fileURLWithPath: dir).appendingPathComponent("\(kind.rawValue).mesh")
        }
        return Bundle.main.url(forResource: kind.rawValue, withExtension: "mesh", subdirectory: "AirPods")
    }

    nonisolated static func loadMesh(_ kind: Kind) -> [MeshPart]? {
        guard let url = meshURL(kind), let data = try? Data(contentsOf: url), data.count > 8,
              data.prefix(4) == Data("APM1".utf8) else { return nil }
        var offset = 4
        func u32() -> Int {
            let value = data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self) }
            offset += 4
            return Int(UInt32(littleEndian: value))
        }
        func floats(_ count: Int) -> [Float] {
            let values = data.withUnsafeBytes { raw in
                (0..<count).map { raw.loadUnaligned(fromByteOffset: offset + $0 * 4, as: Float.self) }
            }
            offset += count * 4
            return values
        }
        var parts: [MeshPart] = []
        let count = u32()
        for _ in 0..<count {
            let nameData = data.subdata(in: offset..<(offset + 16))
            offset += 16
            let name = String(decoding: nameData.prefix { $0 != 0 }, as: UTF8.self)
            let material = u32(), vertexCount = u32(), triangleCount = u32()
            let p = floats(vertexCount * 3), n = floats(vertexCount * 3)
            let indices: [UInt32] = data.withUnsafeBytes { raw in
                (0..<(triangleCount * 3)).map { raw.loadUnaligned(fromByteOffset: offset + $0 * 4, as: UInt32.self) }
            }
            offset += triangleCount * 12
            let positions = stride(from: 0, to: p.count, by: 3).map { SCNVector3(CGFloat(p[$0]), CGFloat(p[$0 + 1]), CGFloat(p[$0 + 2])) }
            let normals = stride(from: 0, to: n.count, by: 3).map { SCNVector3(CGFloat(n[$0]), CGFloat(n[$0 + 1]), CGFloat(n[$0 + 2])) }
            parts.append(MeshPart(name: name, material: material, positions: positions, normals: normals, indices: indices))
        }
        return parts
    }

    /// One bud from the mesh parts; the mirrored copy flips x and the triangles' winding, so the
    /// surfaces stay facing out.
    nonisolated static func meshNode(_ parts: [MeshPart], mirrored: Bool) -> SCNNode {
        let node = SCNNode()
        for part in parts {
            let positions = mirrored ? part.positions.map { SCNVector3(-$0.x, $0.y, $0.z) } : part.positions
            let normals = mirrored ? part.normals.map { SCNVector3(-$0.x, $0.y, $0.z) } : part.normals
            var indices = part.indices
            if mirrored {
                for t in stride(from: 0, to: indices.count, by: 3) { indices.swapAt(t + 1, t + 2) }
            }
            let geometry = SCNGeometry(
                sources: [SCNGeometrySource(vertices: positions), SCNGeometrySource(normals: normals)],
                elements: [SCNGeometryElement(indices: indices, primitiveType: .triangles)]
            )
            switch part.material {
            case 1: geometry.firstMaterial = silicone()
            case 2: geometry.firstMaterial = matte(0.025)
            case 3: geometry.firstMaterial = metal()
            case 4: geometry.firstMaterial = matte(0.24)
            default: geometry.firstMaterial = plastic()
            }
            let child = SCNNode(geometry: geometry)
            child.name = part.name
            node.addChildNode(child)
        }
        return node
    }

    private nonisolated static func plastic() -> SCNMaterial {
        let material = SCNMaterial()
        material.lightingModel = .physicallyBased
        material.diffuse.contents = NSColor(white: 0.9, alpha: 1)
        material.roughness.contents = 0.3
        material.metalness.contents = 0.0
        return material
    }

    private nonisolated static func matte(_ white: CGFloat) -> SCNMaterial {
        let material = SCNMaterial()
        material.lightingModel = .physicallyBased
        material.diffuse.contents = NSColor(white: white, alpha: 1)
        material.roughness.contents = 0.8
        return material
    }

    private nonisolated static func gloss(_ white: CGFloat) -> SCNMaterial {
        let material = SCNMaterial()
        material.lightingModel = .physicallyBased
        material.diffuse.contents = NSColor(white: white, alpha: 1)
        material.roughness.contents = 0.2
        return material
    }

    private nonisolated static func silicone() -> SCNMaterial {
        let material = SCNMaterial()
        material.lightingModel = .physicallyBased
        material.diffuse.contents = NSColor(white: 0.9, alpha: 1)
        material.roughness.contents = 0.6
        return material
    }

    private nonisolated static func metal() -> SCNMaterial {
        let material = SCNMaterial()
        material.lightingModel = .physicallyBased
        material.diffuse.contents = NSColor(white: 0.75, alpha: 1)
        material.roughness.contents = 0.3
        material.metalness.contents = 0.9
        return material
    }

    /// One bud, shaped like Apple's render: a big bean-shaped head that flows into a thick,
    /// straight stem under its outer end, black pill vents on the head, a dark ring at the stem's
    /// tip, and on the Pro a grey silicone ear tip with a dark nozzle pointing inwards. `side` is
    /// -1 when the ear tip points right; mirroring is by position, since a negative scale would
    /// turn the surfaces inside out for the lighting.
    private nonisolated static func bud(pro: Bool, side: CGFloat) -> SCNNode {
        let bud = SCNNode()
        let inward = -side
        let stemLength: CGFloat = pro ? 1.0 : 1.25
        let stemRadius: CGFloat = pro ? 0.17 : 0.15

        // The head: one large ellipsoid, a smaller one blending its outer end down into the stem.
        let head = SCNNode(geometry: SCNSphere(radius: 0.5))
        head.geometry?.firstMaterial = plastic()
        head.scale = SCNVector3(1.12, 0.8, 0.86)
        head.position = SCNVector3(inward * 0.12, 0.62, 0)
        bud.addChildNode(head)
        let shoulder = SCNNode(geometry: SCNSphere(radius: 0.3))
        shoulder.geometry?.firstMaterial = plastic()
        shoulder.scale = SCNVector3(0.85, 1.05, 0.8)
        shoulder.position = SCNVector3(-inward * 0.2, 0.42, 0)
        bud.addChildNode(shoulder)

        // The stem, straight down from the shoulder, slightly flattened front to back.
        let stem = SCNNode(geometry: SCNCapsule(capRadius: stemRadius, height: stemLength))
        stem.geometry?.firstMaterial = plastic()
        stem.scale = SCNVector3(1, 1, 0.88)
        stem.position = SCNVector3(-inward * 0.24, 0.38 - stemLength / 2, 0)
        bud.addChildNode(stem)

        // The microphone ring at the tip of the stem.
        let mic = SCNNode(geometry: SCNCylinder(radius: stemRadius * 0.93, height: 0.045))
        mic.geometry?.firstMaterial = metal()
        mic.scale = SCNVector3(1, 1, 0.88)
        mic.position = SCNVector3(-inward * 0.24, 0.38 - stemLength + stemRadius * 0.55, 0)
        bud.addChildNode(mic)
        let micEnd = SCNNode(geometry: SCNCylinder(radius: stemRadius * 0.6, height: 0.02))
        micEnd.geometry?.firstMaterial = matte(0.2)
        micEnd.position = SCNVector3(-inward * 0.24, 0.38 - stemLength - stemRadius + 0.012, 0)
        bud.addChildNode(micEnd)

        // Vents: black pills on the head's outer face and top.
        let vent = SCNNode(geometry: SCNCapsule(capRadius: 0.05, height: 0.2))
        vent.geometry?.firstMaterial = gloss(0.04)
        vent.position = SCNVector3(-inward * 0.16, 0.8, 0.33)
        vent.eulerAngles = SCNVector3(0.45, 0, inward * 0.9)
        bud.addChildNode(vent)
        if pro {
            let top = SCNNode(geometry: SCNCapsule(capRadius: 0.04, height: 0.14))
            top.geometry?.firstMaterial = gloss(0.04)
            top.position = SCNVector3(inward * 0.32, 0.86, 0.2)
            top.eulerAngles = SCNVector3(0.9, 0, inward * 1.2)
            bud.addChildNode(top)
        }

        if pro {
            // The ear tip, grey silicone, pointing inwards and a little back, with its nozzle.
            let tipGroup = SCNNode()
            tipGroup.position = SCNVector3(inward * 0.5, 0.6, -0.12)
            tipGroup.eulerAngles = SCNVector3(0, inward * -0.5, inward * -1.2)
            let tip = SCNNode(geometry: SCNSphere(radius: 0.27))
            tip.geometry?.firstMaterial = silicone()
            tip.scale = SCNVector3(1, 0.85, 1)
            tipGroup.addChildNode(tip)
            let nozzle = SCNNode(geometry: SCNCylinder(radius: 0.08, height: 0.02))
            nozzle.geometry?.firstMaterial = matte(0.1)
            nozzle.position = SCNVector3(0, 0.23, 0)
            tipGroup.addChildNode(nozzle)
            bud.addChildNode(tipGroup)
        } else {
            // The speaker grille where the bud sits in the ear.
            let grille = SCNNode(geometry: SCNCylinder(radius: 0.13, height: 0.02))
            grille.geometry?.firstMaterial = matte(0.12)
            grille.position = SCNVector3(inward * 0.55, 0.64, -0.05)
            grille.eulerAngles.z = .pi / 2
            bud.addChildNode(grille)
        }

        // Centre the bud vertically between the top of the head and the tip of the stem.
        let top: CGFloat = 1.02
        let bottom: CGFloat = 0.38 - stemLength - stemRadius
        bud.pivot = SCNMatrix4MakeTranslation(0, (top + bottom) / 2, 0)
        return bud
    }

    /// AirPods Max: two rounded cups on a band arching over them.
    private nonisolated static func headphones() -> SCNNode {
        let node = SCNNode()
        for side in [-1.0, 1.0] {
            let cup = SCNNode(geometry: SCNBox(width: 0.42, height: 0.95, length: 0.78, chamferRadius: 0.2))
            cup.geometry?.firstMaterial = metal()
            cup.position = SCNVector3(CGFloat(side) * 0.78, -0.35, 0)
            node.addChildNode(cup)
            let cushion = SCNNode(geometry: SCNBox(width: 0.16, height: 0.85, length: 0.68, chamferRadius: 0.08))
            cushion.geometry?.firstMaterial = matte(0.85)
            cushion.position = SCNVector3(CGFloat(side) * 0.52, -0.35, 0)
            node.addChildNode(cushion)
        }
        // The band: short segments along an arc.
        let segments = 14
        for index in 0...segments {
            let angle = Double.pi * Double(index) / Double(segments)
            let piece = SCNNode(geometry: SCNSphere(radius: 0.1))
            piece.geometry?.firstMaterial = matte(0.82)
            piece.position = SCNVector3(CGFloat(cos(angle) * 0.8), CGFloat(sin(angle) * 0.85 + 0.05), 0)
            node.addChildNode(piece)
        }
        return node
    }
}

/// The turning AirPods, by time.
struct AirPods3DView: View {
    let kind: AirPodsModel.Kind
    @ViewState private var frames: [NSImage] = []
    @ViewState private var start = Date()

    var body: some View {
        TimelineView(.animation) { context in
            if frames.isEmpty {
                Color.clear
            } else {
                let period = 3.0
                let phase = context.date.timeIntervalSince(start).truncatingRemainder(dividingBy: period) / period
                let index = min(frames.count - 1, Int(phase * Double(frames.count)))
                Image(nsImage: frames[index])
                    .resizable()
                    .interpolation(.high)
            }
        }
        .onAppear {
            AirPodsModel.frames(for: kind) { frames = $0 }
        }
    }
}

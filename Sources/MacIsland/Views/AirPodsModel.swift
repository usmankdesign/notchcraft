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

    nonisolated static func render(_ kind: Kind) -> [NSImage] {
        let scene = SCNScene()
        let model = SCNNode()
        scene.rootNode.addChildNode(model)
        switch kind {
        case .pro, .airpods:
            let pro = kind == .pro
            let left = bud(pro: pro, side: -1)
            let right = bud(pro: pro, side: 1)
            left.position = SCNVector3(-0.62, 0, 0)
            right.position = SCNVector3(0.62, 0, 0)
            // Turned a little towards each other, as they sit in the case.
            left.eulerAngles.y = 0.35
            right.eulerAngles.y = -0.35
            model.addChildNode(left)
            model.addChildNode(right)
        case .max:
            model.addChildNode(headphones())
        }
        model.eulerAngles.x = -0.12

        let camera = SCNCamera()
        camera.fieldOfView = 30
        camera.wantsHDR = false
        let cameraNode = SCNNode()
        cameraNode.camera = camera
        cameraNode.position = SCNVector3(0, 0.05, 5.2)
        scene.rootNode.addChildNode(cameraNode)

        let key = SCNLight()
        key.type = .directional
        key.intensity = 1100
        let keyNode = SCNNode()
        keyNode.light = key
        keyNode.eulerAngles = SCNVector3(-0.7, 0.5, 0)
        scene.rootNode.addChildNode(keyNode)

        let fill = SCNLight()
        fill.type = .directional
        fill.intensity = 450
        let fillNode = SCNNode()
        fillNode.light = fill
        fillNode.eulerAngles = SCNVector3(0.3, -2.4, 0)
        scene.rootNode.addChildNode(fillNode)

        let ambient = SCNLight()
        ambient.type = .ambient
        ambient.intensity = 380
        let ambientNode = SCNNode()
        ambientNode.light = ambient
        scene.rootNode.addChildNode(ambientNode)

        scene.background.contents = NSColor.clear

        let renderer = SCNRenderer(device: MTLCreateSystemDefaultDevice(), options: nil)
        renderer.scene = scene
        renderer.pointOfView = cameraNode
        renderer.autoenablesDefaultLighting = false

        var frames: [NSImage] = []
        for index in 0..<frameCount {
            model.eulerAngles.y = CGFloat(Double(index) / Double(frameCount) * 2 * .pi)
            let image = renderer.snapshot(atTime: 0, with: CGSize(width: 96, height: 96), antialiasingMode: .multisampling4X)
            image.size = NSSize(width: 48, height: 48)
            frames.append(image)
        }
        return frames
    }

    private nonisolated static func plastic() -> SCNMaterial {
        let material = SCNMaterial()
        material.lightingModel = .physicallyBased
        material.diffuse.contents = NSColor(white: 0.97, alpha: 1)
        material.roughness.contents = 0.28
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

    private nonisolated static func metal() -> SCNMaterial {
        let material = SCNMaterial()
        material.lightingModel = .physicallyBased
        material.diffuse.contents = NSColor(white: 0.75, alpha: 1)
        material.roughness.contents = 0.3
        material.metalness.contents = 0.9
        return material
    }

    /// One bud: a rounded head, a stem dropping from it, a dark speaker grille, a silver
    /// microphone tip, and on the Pro an ear tip and a shorter stem. `side` is -1 for the left
    /// bud and 1 for the right, mirroring by position rather than a negative scale, which would
    /// turn the surfaces inside out for the lighting.
    private nonisolated static func bud(pro: Bool, side: CGFloat) -> SCNNode {
        let bud = SCNNode()
        let stemLength: CGFloat = pro ? 0.95 : 1.35

        let head = SCNNode(geometry: SCNSphere(radius: 0.42))
        head.geometry?.firstMaterial = plastic()
        head.scale = SCNVector3(1.0, 0.92, 0.95)
        head.position = SCNVector3(0, 0.5, 0)
        bud.addChildNode(head)

        if pro {
            // The ear tip points inwards, towards the other bud.
            let tip = SCNNode(geometry: SCNSphere(radius: 0.26))
            tip.geometry?.firstMaterial = matte(0.9)
            tip.scale = SCNVector3(0.85, 1, 1)
            tip.position = SCNVector3(-side * 0.36, 0.56, -0.05)
            bud.addChildNode(tip)
        }

        // The dark mesh facing out, on the head's front.
        let grille = SCNNode(geometry: SCNCylinder(radius: pro ? 0.09 : 0.12, height: 0.02))
        grille.geometry?.firstMaterial = matte(0.12)
        grille.eulerAngles.x = .pi / 2
        grille.position = SCNVector3(side * 0.05, pro ? 0.62 : 0.55, 0.4)
        bud.addChildNode(grille)

        // The stem hangs from the head, leaning slightly outwards, with the mic at its end.
        let stemGroup = SCNNode()
        stemGroup.position = SCNVector3(side * 0.1, 0.45, 0.02)
        stemGroup.eulerAngles.z = side * 0.12
        let stem = SCNNode(geometry: SCNCapsule(capRadius: 0.13, height: stemLength))
        stem.geometry?.firstMaterial = plastic()
        stem.position = SCNVector3(0, -stemLength / 2, 0)
        stemGroup.addChildNode(stem)
        let mic = SCNNode(geometry: SCNCylinder(radius: 0.105, height: 0.05))
        mic.geometry?.firstMaterial = metal()
        mic.position = SCNVector3(0, -stemLength + 0.09, 0)
        stemGroup.addChildNode(mic)
        bud.addChildNode(stemGroup)

        // Centre the bud vertically between the top of the head and the end of the stem.
        let top: CGFloat = 0.9
        let bottom: CGFloat = 0.45 - stemLength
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

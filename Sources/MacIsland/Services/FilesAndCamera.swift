import AppKit
import AVFoundation
import ImageIO
import PDFKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - File converter

/// Converts and packs files dropped on the shelf. Output goes next to the original,
/// or to Downloads when that folder can't be written to.
enum ConvertTarget: String, CaseIterable, Identifiable {
    case png, jpeg, heic, tiff, pdf, mp4, m4a, zip, unzip

    var id: String { rawValue }

    var title: String {
        switch self {
        case .png: "PNG"
        case .jpeg: "JPEG"
        case .heic: "HEIC"
        case .tiff: "TIFF"
        case .pdf: "PDF"
        case .mp4: "MP4 video"
        case .m4a: "M4A audio"
        case .zip: "Compress (ZIP)"
        case .unzip: "Unzip"
        }
    }

    var symbol: String {
        switch self {
        case .png, .jpeg, .heic, .tiff: "photo"
        case .pdf: "doc.richtext"
        case .mp4: "film"
        case .m4a: "waveform"
        case .zip: "archivebox"
        case .unzip: "archivebox.fill"
        }
    }
}

enum FileConverter {
    enum ConvertError: LocalizedError {
        case unreadable, failed(String)
        var errorDescription: String? {
            switch self {
            case .unreadable: "The file couldn't be read."
            case .failed(let reason): reason
            }
        }
    }

    static func targets(for url: URL) -> [ConvertTarget] {
        let type = UTType(filenameExtension: url.pathExtension.lowercased())
        var targets: [ConvertTarget] = []
        if let type {
            if type.conforms(to: .image) {
                targets += [.png, .jpeg, .heic, .tiff, .pdf].filter { $0.rawValue != url.pathExtension.lowercased() && !(url.pathExtension.lowercased() == "jpg" && $0 == .jpeg) }
            } else if type.conforms(to: .movie) || type.conforms(to: .video) {
                targets += [.mp4, .m4a]
            } else if type.conforms(to: .audio) {
                targets += [.m4a]
            }
            if type.conforms(to: .zip) { targets.append(.unzip) }
        }
        targets.append(.zip)
        return targets
    }

    static func convert(_ url: URL, to target: ConvertTarget) async throws -> URL {
        switch target {
        case .png: return try convertImage(url, type: .png, ext: "png")
        case .jpeg: return try convertImage(url, type: .jpeg, ext: "jpg")
        case .heic: return try convertImage(url, type: .heic, ext: "heic")
        case .tiff: return try convertImage(url, type: .tiff, ext: "tiff")
        case .pdf: return try imagesToPDF([url])
        case .mp4: return try await export(url, preset: AVAssetExportPresetHighestQuality, type: .mp4, ext: "mp4")
        case .m4a: return try await export(url, preset: AVAssetExportPresetAppleM4A, type: .m4a, ext: "m4a")
        case .zip: return try await zip([url])
        case .unzip: return try await unzip(url)
        }
    }

    static func outputURL(for source: URL, ext: String, name: String? = nil) -> URL {
        let manager = FileManager.default
        var folder = source.deletingLastPathComponent()
        if !manager.isWritableFile(atPath: folder.path) {
            folder = manager.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
        }
        let base = name ?? source.deletingPathExtension().lastPathComponent
        var candidate = folder.appendingPathComponent(base).appendingPathExtension(ext)
        var counter = 2
        while manager.fileExists(atPath: candidate.path) {
            candidate = folder.appendingPathComponent("\(base) \(counter)").appendingPathExtension(ext)
            counter += 1
        }
        return candidate
    }

    private static func convertImage(_ url: URL, type: UTType, ext: String) throws -> URL {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { throw ConvertError.unreadable }
        let output = outputURL(for: url, ext: ext)
        guard let destination = CGImageDestinationCreateWithURL(output as CFURL, type.identifier as CFString, 1, nil) else {
            throw ConvertError.failed("This Mac can't write \(ext.uppercased()) files.")
        }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil)
        CGImageDestinationAddImage(destination, image, properties)
        guard CGImageDestinationFinalize(destination) else { throw ConvertError.failed("Couldn't save the image.") }
        return output
    }

    static func imagesToPDF(_ urls: [URL]) throws -> URL {
        let document = PDFDocument()
        for url in urls {
            guard let image = NSImage(contentsOf: url), let page = PDFPage(image: image) else { continue }
            document.insert(page, at: document.pageCount)
        }
        guard document.pageCount > 0, let first = urls.first else { throw ConvertError.unreadable }
        let output = outputURL(for: first, ext: "pdf", name: urls.count > 1 ? "Combined" : nil)
        guard document.write(to: output) else { throw ConvertError.failed("Couldn't save the PDF.") }
        return output
    }

    private static func export(_ url: URL, preset: String, type: AVFileType, ext: String) async throws -> URL {
        let asset = AVURLAsset(url: url)
        guard let session = AVAssetExportSession(asset: asset, presetName: preset) else {
            throw ConvertError.failed("This file can't be converted.")
        }
        let output = outputURL(for: url, ext: ext)
        session.outputURL = output
        session.outputFileType = type
        session.shouldOptimizeForNetworkUse = true
        let box = UncheckedBox(session)
        return try await withCheckedThrowingContinuation { continuation in
            box.value.exportAsynchronously {
                if box.value.status == .completed {
                    continuation.resume(returning: output)
                } else {
                    continuation.resume(throwing: ConvertError.failed(box.value.error?.localizedDescription ?? "Conversion failed."))
                }
            }
        }
    }

    static func zip(_ urls: [URL]) async throws -> URL {
        guard let first = urls.first else { throw ConvertError.unreadable }
        let output = outputURL(for: first, ext: "zip", name: urls.count > 1 ? "Archive" : first.lastPathComponent)
        if urls.count == 1 {
            try await run("/usr/bin/ditto", ["-c", "-k", "--sequesterRsrc", "--keepParent", first.path, output.path])
        } else {
            let staging = FileManager.default.temporaryDirectory.appendingPathComponent("MacIsland-\(UUID().uuidString)/Archive")
            try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
            for url in urls { try FileManager.default.copyItem(at: url, to: staging.appendingPathComponent(url.lastPathComponent)) }
            try await run("/usr/bin/ditto", ["-c", "-k", "--sequesterRsrc", "--keepParent", staging.path, output.path])
            try? FileManager.default.removeItem(at: staging.deletingLastPathComponent())
        }
        return output
    }

    private static func unzip(_ url: URL) async throws -> URL {
        let folder = outputURL(for: url, ext: "", name: url.deletingPathExtension().lastPathComponent)
        let clean = URL(fileURLWithPath: folder.path.hasSuffix(".") ? String(folder.path.dropLast()) : folder.path)
        try await run("/usr/bin/ditto", ["-x", "-k", url.path, clean.path])
        return clean
    }

    private static func run(_ tool: String, _ arguments: [String]) async throws {
        let status: Int32 = try await Task.detached {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: tool)
            process.arguments = arguments
            process.standardOutput = Pipe()
            process.standardError = Pipe()
            try process.run()
            process.waitUntilExit()
            return process.terminationStatus
        }.value
        if status != 0 { throw ConvertError.failed("\(URL(fileURLWithPath: tool).lastPathComponent) failed (\(status)).") }
    }
}

/// Moves a non-Sendable value across a callback that runs once.
final class UncheckedBox<Value>: @unchecked Sendable {
    let value: Value
    init(_ value: Value) { self.value = value }
}

// MARK: - Camera mirror

/// Runs the camera only while the Mirror panel is on screen.
final class CameraController: @unchecked Sendable {
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "app.macisland.camera")
    private var configured = false

    func start(completion: @escaping @Sendable (Bool) -> Void) {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            run(completion)
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                if granted { self?.run(completion) } else { completion(false) }
            }
        default:
            completion(false)
        }
    }

    private func run(_ completion: @escaping @Sendable (Bool) -> Void) {
        queue.async { [weak self] in
            guard let self else { return }
            if !self.configured {
                self.session.beginConfiguration()
                self.session.sessionPreset = .high
                guard let device = AVCaptureDevice.default(for: .video),
                      let input = try? AVCaptureDeviceInput(device: device),
                      self.session.canAddInput(input)
                else {
                    self.session.commitConfiguration()
                    completion(false)
                    return
                }
                self.session.addInput(input)
                self.session.commitConfiguration()
                self.configured = true
            }
            if !self.session.isRunning { self.session.startRunning() }
            completion(true)
        }
    }

    func stop() {
        queue.async { [weak self] in
            guard let self, self.session.isRunning else { return }
            self.session.stopRunning()
        }
    }
}

final class CameraPreviewNSView: NSView {
    let previewLayer: AVCaptureVideoPreviewLayer

    init(session: AVCaptureSession) {
        previewLayer = AVCaptureVideoPreviewLayer(session: session)
        super.init(frame: .zero)
        wantsLayer = true
        previewLayer.videoGravity = .resizeAspectFill
        layer = CALayer()
        layer?.addSublayer(previewLayer)
        if let connection = previewLayer.connection, connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = true
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func layout() {
        super.layout()
        previewLayer.frame = bounds
        if let connection = previewLayer.connection, connection.isVideoMirroringSupported, !connection.isVideoMirrored {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = true
        }
    }
}

struct CameraPreview: NSViewRepresentable {
    let controller: CameraController

    func makeNSView(context: Context) -> CameraPreviewNSView {
        CameraPreviewNSView(session: controller.session)
    }

    func updateNSView(_ nsView: CameraPreviewNSView, context: Context) {}
}

/// A frosted background drawn by AppKit, for the Glass style.
struct VisualEffectBackground: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .hudWindow
    /// behindWindow blurs the desktop under the panel; withinWindow blurs the panel's own content.
    var blending: NSVisualEffectView.BlendingMode = .behindWindow

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blending
        view.state = .active
        view.appearance = NSAppearance(named: .darkAqua)
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

import Combine
import CoreImage
import Darwin
import ImageIO
import ReplayKit
import UIKit
import UniformTypeIdentifiers
import Vision

enum Cutout {
    static func subject(from image: UIImage) -> UIImage? {
        guard let cg = image.cgImage else { return nil }
        let request = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(cgImage: cg)
        do { try handler.perform([request]) } catch { return nil }
        guard let result = request.results?.first, !result.allInstances.isEmpty,
              let buffer = try? result.generateScaledMaskForImage(forInstances: result.allInstances, from: handler)
        else { return nil }
        let soft = CIImage(cvPixelBuffer: buffer)
        guard let mask = CIContext(options: [.workingColorSpace: NSNull()])
            .createCGImage(soft, from: soft.extent, format: .L8, colorSpace: CGColorSpaceCreateDeviceGray())
        else { return nil }
        return lift(image, mask: UIImage(cgImage: mask))
    }

    static func lift(_ photo: UIImage, mask: UIImage) -> UIImage? {
        let n = Wax.made
        let side = CGFloat(n)
        guard let grey = mask.cgImage, let box = bounds(of: grey) else { return nil }
        let sx = photo.size.width / CGFloat(grey.width), sy = photo.size.height / CGFloat(grey.height)
        let k = min(side * 0.9 / (box.width * sx), side * 0.84 / (box.height * sy))
        let frame = CGRect(x: side / 2 - box.midX * sx * k, y: side * 0.53 - box.midY * sy * k,
                           width: photo.size.width * k, height: photo.size.height * k)
        func placed(_ image: UIImage) -> (r: [Float], g: [Float], b: [Float], a: [Float])? {
            Surface.planes(Art.renderer(CGSize(width: side, height: side)).image { _ in image.draw(in: frame) }, n)
        }
        guard let colour = placed(photo), let shape = placed(mask) else { return nil }
        var r = colour.r, g = colour.g, b = colour.b
        Surface.despill(&r, &g, &b, subject: shape.r.map { $0 / 255 }, cover: shape.a, n)
        return Surface.image(r, g, b, zip(shape.r, shape.a).map { min($0 / 255, $1) }, n)
    }

    static func bounds(of mask: CGImage) -> CGRect? {
        let w = mask.width, h = mask.height
        var grey = [UInt8](repeating: 0, count: w * h)
        let drawn = grey.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
            else { return false }
            context.draw(mask, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drawn else { return nil }
        var minX = w, minY = h, maxX = -1, maxY = -1
        for y in 0..<h {
            for x in 0..<w where grey[y * w + x] > 25 {
                minX = min(minX, x)
                maxX = max(maxX, x)
                minY = min(minY, y)
                maxY = max(maxY, y)
            }
        }
        guard maxX >= 0 else { return nil }
        return CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1)
    }

    static func upright(_ image: UIImage, maxSide: CGFloat = 1600) -> UIImage {
        let k = min(1, maxSide / max(image.size.width, image.size.height))
        let size = CGSize(width: image.size.width * k, height: image.size.height * k)
        return Art.renderer(size).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
    }

    static func prepare(_ image: UIImage) -> UIImage {
        let small = upright(image)
        return subject(from: small) ?? Art.blobCrop(small)
    }
}

struct SquishFile: Codable {
    var version = 1
    var flavor: Int
    var png: Data
    var note: String?
    var toy: Int?
    var drawn: Bool?
    var under: Int?

    static let noteLimit = 40
    private static let byteLimit = 8_000_000

    static func temporaryURL(extension suffix: String) -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("squish-\(UUID().uuidString)").appendingPathExtension(suffix)
    }

    static func writeBytes(_ data: Data) throws -> URL {
        guard (1..<byteLimit).contains(data.count) else { throw CocoaError(.fileWriteUnknown) }
        let url = Self.temporaryURL(extension: "squish")
        try data.write(to: url, options: [.atomic, .completeFileProtection])
        guard bytes(at: url) == data else { throw CocoaError(.fileWriteUnknown) }
        return url
    }

    func write() -> URL? {
        try? Self.writeBytes(JSONEncoder().encode(self))
    }

    static func read(_ url: URL) -> SquishFile? {
        checked(url, strict: false)?.file
    }

    static func checked(_ url: URL, strict: Bool = true) -> (file: SquishFile, image: UIImage)? {
        guard let data = bytes(at: url) else { return nil }
        return checked(data: data, strict: strict)
    }

    static func bytes(at url: URL) -> Data? {
        guard url.isFileURL else { return nil }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let fd = url.withUnsafeFileSystemRepresentation { path -> Int32 in
            guard let path else { return -1 }
            return Darwin.open(path, O_RDONLY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC)
        }
        guard fd >= 0 else { return nil }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        return bytes(from: handle)
    }

    static func bytes(from handle: FileHandle) -> Data? {
        var before = stat(), after = stat()
        let fd = handle.fileDescriptor
        guard fstat(fd, &before) == 0, (before.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG),
              before.st_size > 0, before.st_size < off_t(byteLimit),
              let data = try? handle.read(upToCount: byteLimit), off_t(data.count) == before.st_size,
              fstat(fd, &after) == 0, before.st_size == after.st_size,
              before.st_mtimespec.tv_sec == after.st_mtimespec.tv_sec,
              before.st_mtimespec.tv_nsec == after.st_mtimespec.tv_nsec,
              before.st_ctimespec.tv_sec == after.st_ctimespec.tv_sec,
              before.st_ctimespec.tv_nsec == after.st_ctimespec.tv_nsec else { return nil }
        return data
    }

    static func checked(data: Data, strict: Bool = true) -> (file: SquishFile, image: UIImage)? {
        guard (1..<byteLimit).contains(data.count),
              var file = try? JSONDecoder().decode(SquishFile.self, from: data),
              file.version == 1, Flavor.all.indices.contains(file.flavor)
        else { return nil }
        if strict {
            if let toy = file.toy, !Art.toys.indices.contains(toy) || file.drawn == true { return nil }
            if let under = file.under, !Flavor.all.indices.contains(under) { return nil }
        }
        file.note = file.note.map { String($0.prefix(noteLimit)) }
        file.toy = file.toy.flatMap { Art.toys.indices.contains($0) ? $0 : nil }
        file.under = file.under.flatMap { Flavor.all.indices.contains($0) ? $0 : nil }
        guard let image = file.decodedImage() else { return nil }
        return (file, image)
    }

    private func decodedImage() -> UIImage? {
        guard let source = CGImageSourceCreateWithData(png as CFData, nil),
              CGImageSourceGetType(source) as String? == UTType.png.identifier,
              CGImageSourceGetCount(source) == 1,
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = info[kCGImagePropertyPixelWidth] as? Int, (1...2048).contains(w),
              let h = info[kCGImagePropertyPixelHeight] as? Int, (1...2048).contains(h),
              let cg = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary),
              CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete else { return nil }
        let image = UIImage(cgImage: cg)
        guard AlphaMask(image: image).alpha.contains(where: { $0 > 110 }) else { return nil }
        return image
    }
}

@MainActor
final class Recorder: NSObject, ObservableObject, RPScreenRecorderDelegate {
    enum Phase { case idle, starting, recording, stopping }
    enum Notice: Equatable { case rehearsal, blocked, failed }
    typealias Performance = (@escaping () -> Void) -> Void

    struct Capture {
        let recording: Bool
        let captured: Bool
        let mirrored: Bool

        @MainActor static var current: Self {
            Self(recording: RPScreenRecorder.shared().isRecording, captured: UIScreen.main.isCaptured,
                 mirrored: UIScreen.screens.contains { $0.mirrored != nil })
        }

        var inUse: Bool { recording || captured || mirrored }
        var external: Bool { mirrored || (captured && !recording) }
    }

    @Published private(set) var phase = Phase.idle
    @Published private(set) var notice: Notice?
    @Published private(set) var clip: URL?
    private(set) var attempt = UUID()
    private var exporting: URL?
    private var cancelledStart = false
    private var uncertainCapture = false

    var recording: Bool { phase == .recording }
    var busy: Bool { phase != .idle }
    static var previewRun: Bool {
#if DEBUG
        CommandLine.arguments.contains("-no-capture")
#else
        false
#endif
    }

    func clearResult() {
        clip = nil
        notice = nil
    }

    func start(play: Performance? = nil) {
        let recorder = RPScreenRecorder.shared()
        guard prepare(.current, available: recorder.isAvailable, rehearsal: Self.previewRun, play: play) else { return }
        recorder.delegate = self
        recorder.isMicrophoneEnabled = false
        recorder.isCameraEnabled = false
        let id = attempt
        recorder.startRecording { error in
            DispatchQueue.main.async {
                self.didStart(.current, for: id, succeeded: error == nil,
                              active: UIApplication.shared.applicationState == .active, play: play,
                              discard: self.discardRecording)
            }
        }
    }

    func prepare(_ capture: Capture, available: Bool, rehearsal: Bool, play: Performance?) -> Bool {
        guard !busy else { return false }
        guard !capture.inUse else { notice = .blocked; return false }
        if rehearsal {
            guard let play else { notice = .failed; return false }
            notice = .rehearsal
            play({})
            return false
        }
        guard available else { notice = .failed; return false }
        notice = nil
        attempt = UUID()
        cancelledStart = false
        uncertainCapture = false
        phase = .starting
        return true
    }

    func didStart(_ capture: Capture, for id: UUID, succeeded: Bool, active: Bool,
                  play: Performance?, discard: () -> Void) {
        guard phase == .starting, attempt == id else { return }
        guard succeeded, capture.recording else {
            phase = .idle
            notice = capture.inUse ? .blocked : .failed
            return
        }
        guard !cancelledStart, active, !capture.external, !(uncertainCapture && play != nil) else {
            beginDiscard(discard)
            return
        }
        clip = nil
        phase = .recording
        play? { [weak self] in
            guard let self, self.attempt == id, self.recording else { return }
            self.stop()
        }
    }

    func captureChanged(_ capture: Capture, filming: Bool) {
        if phase == .starting {
            if capture.mirrored { cancelledStart = true }
            if capture.captured && !capture.recording { uncertainCapture = true }
        }
        if filming && notice == .rehearsal && capture.inUse { notice = .blocked }
        if recording && !capture.recording {
            phase = .idle
            notice = .failed
        } else if recording && capture.mirrored {
            beginDiscard(discardRecording)
        }
    }

    private func beginDiscard(_ discard: () -> Void) {
        phase = .stopping
        notice = .failed
        discard()
    }

    private func discardRecording() {
        let id = attempt
        RPScreenRecorder.shared().stopRecording { _, _ in
            DispatchQueue.main.async { self.finishDiscard(for: id) }
        }
    }

    func finishDiscard(for id: UUID) {
        guard phase == .stopping, attempt == id, exporting == nil else { return }
        phase = .idle
    }

    func stop() {
        if phase == .starting { cancelledStart = true; return }
        guard recording else { return }
        let recorder = RPScreenRecorder.shared()
        guard recorder.isRecording else {
            phase = .idle
            notice = .failed
            return
        }
        guard let url = beginExport() else { return }
        recorder.stopRecording(withOutput: url) { error in
            DispatchQueue.main.async { self.finishExport(url, error: error) }
        }
    }

    func beginExport() -> URL? {
        guard recording else { return nil }
        let url = SquishFile.temporaryURL(extension: "mp4")
        exporting = url
        phase = .stopping
        return url
    }

    func finishExport(_ url: URL, error: Error?) {
        guard phase == .stopping, exporting == url else { return }
        exporting = nil
        if error == nil, let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > 0 {
            clip = url
        } else {
            notice = .failed
        }
        phase = .idle
    }

    nonisolated func screenRecorder(_ screenRecorder: RPScreenRecorder,
                                    didStopRecordingWith previewViewController: RPPreviewViewController?, error: Error?) {
        Task { @MainActor in
            guard self.recording, !RPScreenRecorder.shared().isRecording else { return }
            self.phase = .idle
            self.notice = .failed
        }
    }
}

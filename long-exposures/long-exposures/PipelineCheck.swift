//
//  PipelineCheck.swift
//  long-exposures
//
//  Debug-only end-to-end check: import, preview, export and video for one clip.
//    simctl launch --console <device> com.jameshou.longexposures --check <clip path>
//  On a phone, copy the clip into the app's Documents and pass just its name;
//  it is deleted once the check finishes, unless --keep is passed too.
//

#if DEBUG
import CoreImage
import CoreMedia
import CoreVideo
import UIKit

@MainActor
enum PipelineCheck {

    static func runIfRequested() async {
        let arguments = CommandLine.arguments
        guard let flag = arguments.firstIndex(of: "--check"), flag + 1 < arguments.count else { return }
        setbuf(stdout, nil)
        let path = arguments[flag + 1]
        let url = path.hasPrefix("/") ? URL(fileURLWithPath: path)
            : URL.documentsDirectory.appendingPathComponent(path)
        let name = url.deletingPathExtension().lastPathComponent
        var failures = 0
        func expect(_ ok: Bool, _ what: String) {
            if !ok { failures += 1 }
            print("CHECK \(name) \(ok ? "ok  " : "FAIL") \(what)")
        }

        // work stops if the phone locks or the app isn't in front
        UIApplication.shared.isIdleTimerDisabled = true
        func appState() -> String { ["active", "inactive", "background"][UIApplication.shared.applicationState.rawValue] }
        for _ in 0..<100 where UIApplication.shared.applicationState != .active { try? await Task.sleep(for: .milliseconds(100)) }
        print("CHECK \(name) app is \(appState())")

        let monitor = Monitor()
        do {
            try checkKnownBlend(expect)
            try await checkKnownBlendGPU(expect)
            checkKnownShift(expect)

            var clock = Date()
            func lap() -> String { defer { clock = Date() }; return String(format: "%.2fs", Date().timeIntervalSince(clock)) }

            let info = try await ImportService().info(for: url)
            print("CHECK \(name) importing")
            var attempts = 0
            let clip = try await Foreground.run {
                attempts += 1
                return try await ImportService().importClip(from: url)
            }
            print("CHECK \(name) darkest corner \(clip.previews.map { rgb($0, 0.95, 0.95).max() ?? 0 }.min() ?? 0) (0 would mean a blank frame)")
            print("CHECK \(name) import took \(attempts) attempt(s)")
            print("CHECK \(name) import stall \(String(format: "%.2fs", monitor.takeStall()))")
            print("CHECK \(name) import \(lap()) frames=\(clip.times.count) of ~\(info.estimatedFrames) mem=\(monitor.now)MB")
            expect((1...ImportService.maxFrames).contains(clip.times.count), "frame count within cap")
            expect(info.estimatedFrames > ImportService.maxFrames || abs(clip.times.count - info.estimatedFrames) <= 1,
                   "short clips keep every frame")
            expect(zip(clip.times, clip.times.dropFirst()).allSatisfy { $0 < $1 }, "timestamps increase")

            // the last frame starts a little before the clip ends
            expect((clip.times.last?.seconds ?? 0) > info.duration * 0.95 - 0.1, "frames cover the whole clip")
            try await checkClosingMidBlend(clip)
            expect(true, "closing while aligning is safe")
            let resumed = try await checkLeavingMidBlend(clip)
            expect(resumed, "leaving the app mid-blend gives the same picture on return")

            try checkOldLibrary(expect)
            if clip.times.count >= 8 {
                try await checkEditingAgain(clip, "whole clip", expect)
                let part = try await Foreground.run {
                    try await ImportService().importClip(from: url, seconds: info.duration * 0.3...info.duration * 0.6)
                }
                try await checkEditingAgain(part, "part of clip", expect)
            }

            let store = FrameStore(clip)
            print("CHECK \(name) corners tl=\(rgb(clip.previews[0], 0.05, 0.05)) tr=\(rgb(clip.previews[0], 0.95, 0.05)) bl=\(rgb(clip.previews[0], 0.05, 0.95)) br=\(rgb(clip.previews[0], 0.95, 0.95)) size=\(CVPixelBufferGetWidth(clip.previews[0]))x\(CVPixelBufferGetHeight(clip.previews[0]))")

            // the frames exported must be the frames previewed
            let last = clip.times.count - 1
            let part = (last / 3)...(last / 3 + min(4, last - last / 3))
            let previews = await store.previewStream(for: part)
            let fulls = try await store.fullResolutionStream(for: part, longEdgeCap: ImportService.previewLongEdge)
            var worst = 0, compared = 0
            while let a = try previews.next(), let b = try fulls.next() {
                worst = max(worst, difference(a, b)); compared += 1
            }
            expect(compared == part.count && worst <= 3, "export re-reads the previewed frames (max diff \(worst), \(compared) compared)")

            _ = monitor.takeStall() // the comparison above decodes on the main thread; the app never does
            var worstStall = 0.0
            for allOn in [false, true] {
                let store = FrameStore(clip)
                let settings = AppSettings(defaults: UserDefaults(suiteName: "pipeline-check")!)
                settings.defaultResolution = .full
                clock = Date()
                let library = LibraryStore()
                let model = EditorViewModel(frameStore: store, engine: try BlendEngine(), library: library, settings: settings)
                model.registrationEnabled = allOn
                model.normalizationEnabled = allOn
                model.interpolationEnabled = allOn
                try await Task.sleep(for: .milliseconds(30)) // let the blend start
                while model.isBlending || model.previewImage == nil, model.previewError == nil { try await Task.sleep(for: .milliseconds(5)) }
                let label = allOn ? "all-on" : "plain"
                print("CHECK \(name) \(label) preview \(lap()) mem=\(monitor.now)MB")
                expect(model.previewError == nil, "\(label) preview")
                if allOn { print("CHECK \(name) smooth motion \(model.flowUnavailable ? "unavailable (normal in the simulator)" : "ran")") }

                let image = try await Foreground.run(model.renderFinal)
                print("CHECK \(name) \(label) export \(image.width)x\(image.height) \(lap()) mem=\(monitor.now)MB")
                if let preview = model.previewImage?.cgImage {
                    let d = difference(preview, image)
                    expect(d <= 6, "\(label) export looks like the preview (mean diff \(d))")
                }
                await model.exportVideo()
                let size = model.videoURL.flatMap { try? FileManager.default.attributesOfItem(atPath: $0.path)[.size] as? Int } ?? 0
                print("CHECK \(name) \(label) video \(lap()) \(size / 1000)KB mem=\(monitor.now)MB")
                expect(clip.times.count < 2 || size > 1000, "\(label) build-up video")
                model.close()
                let stall = monitor.takeStall()
                print("CHECK \(name) \(label) longest main-thread stall \(String(format: "%.2fs", stall))")
                worstStall = max(worstStall, stall)
            }
            // phones also count GPU memory, which the simulator leaves out. iPhones with 4 GB allow about 2 GB.
            expect(monitor.peak < 1200, "peak memory \(monitor.peak)MB under 1200MB")
            expect(worstStall < 0.25, "main thread stays responsive")
        } catch {
            expect(false, "threw \(error), app is \(appState())")
        }
        if !path.hasPrefix("/"), !arguments.contains("--keep") { try? FileManager.default.removeItem(at: url) }
        print("CHECK \(name) DONE failures=\(failures)")
        exit(failures == 0 ? 0 : 1)
    }

    /// closes an editor while alignment is still being measured. Used to trap.
    private static func checkClosingMidBlend(_ clip: ImportedClip) async throws {
        // a made-up URL, so closing doesn't delete the clip being checked
        let copy = ImportedClip(url: URL(fileURLWithPath: "/dev/null"), times: clip.times, previews: clip.previews)
        let model = EditorViewModel(frameStore: FrameStore(copy), engine: try BlendEngine(), library: LibraryStore(),
                                    settings: AppSettings(defaults: UserDefaults(suiteName: "pipeline-check")!))
        model.registrationEnabled = true
        try await Task.sleep(for: .milliseconds(40))
        model.close()
        try await Task.sleep(for: .seconds(2))
    }

    /// leaves the app while alignment and exposure are being measured, then comes back.
    private static func checkLeavingMidBlend(_ clip: ImportedClip) async throws -> Bool {
        let copy = ImportedClip(url: URL(fileURLWithPath: "/dev/null"), times: clip.times, previews: clip.previews)
        func editor() throws -> EditorViewModel {
            let model = EditorViewModel(frameStore: FrameStore(copy), engine: try BlendEngine(), library: LibraryStore(),
                                        settings: AppSettings(defaults: UserDefaults(suiteName: "pipeline-check")!))
            model.registrationEnabled = true
            model.normalizationEnabled = true
            return model
        }
        func finished(_ model: EditorViewModel) async throws -> CGImage? {
            for _ in 0..<2000 where model.isBlending || model.previewImage == nil { try await Task.sleep(for: .milliseconds(5)) }
            return model.previewError == nil ? model.previewImage?.cgImage : nil
        }
        let undisturbed = try editor(), interrupted = try editor()
        try await Task.sleep(for: .milliseconds(60))
        interrupted.enteredBackground()
        try await Task.sleep(for: .milliseconds(100))
        interrupted.becameActive()
        try await Task.sleep(for: .milliseconds(30))
        guard let a = try await finished(undisturbed), let b = try await finished(interrupted) else { return false }
        return difference(a, b) == 0
    }

    private static func scratchLibrary() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("check-\(UUID().uuidString)")
    }

    /// an index written by 1.2 has no "edit" key and must still load.
    private static func checkOldLibrary(_ expect: (Bool, String) -> Void) throws {
        let folder = scratchLibrary()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data([0]).write(to: folder.appendingPathComponent("a.jpg"))
        try Data(#"[{"mode":"lighten 62%","frameCount":167,"id":"BB8D6966-2AB4-46D8-A590-D9A5477FD5FB","createdAt":820100111.59,"imageFileName":"a.jpg"}]"#.utf8)
            .write(to: folder.appendingPathComponent("index.json"))
        let library = LibraryStore(directory: folder)
        expect(library.exposures.count == 1 && library.clipURL(for: library.exposures[0]) == nil,
               "a 1.2 library loads, without an Edit button")
    }

    /// save, quit, reopen from disk, change, save changes, delete.
    private static func checkEditingAgain(_ clip: ImportedClip, _ what: String,
                                          _ expect: (Bool, String) -> Void) async throws {
        let folder = scratchLibrary()
        defer { try? FileManager.default.removeItem(at: folder) }
        let settings = AppSettings(defaults: UserDefaults(suiteName: "pipeline-check")!)
        settings.keepsClips = true
        settings.defaultResolution = .standard
        func settle(_ model: EditorViewModel) async throws -> CGImage? {
            for _ in 0..<4000 where model.isBlending || model.previewImage == nil { try await Task.sleep(for: .milliseconds(5)) }
            return model.previewImage?.cgImage
        }

        let model = EditorViewModel(frameStore: FrameStore(clip), engine: try BlendEngine(),
                                    library: LibraryStore(directory: folder), settings: settings)
        let last = clip.times.count - 1
        model.selectionStart = last / 4
        model.selectionEnd = last / 2
        model.blendBias = 0.4
        model.registrationEnabled = true
        try await Task.sleep(for: .milliseconds(30))
        let before = try await settle(model)
        await model.save(to: .newExposure)

        let library = LibraryStore(directory: folder) // read back from disk
        guard let saved = library.exposures.first, let edit = saved.edit, let url = library.clipURL(for: saved) else {
            return expect(false, "\(what): saved with its clip (\(model.exportMessage ?? ""))")
        }
        let size = ((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) / 1000
        let reopened = try await Foreground.run { try await ImportService().reopen(url, times: edit.times) }
        let worst = zip(clip.previews, reopened.previews).map { difference($0, $1) }.max() ?? 255
        expect(reopened.times.count == clip.times.count && worst <= 3,
               "\(what): reopened with the same \(reopened.times.count) frames (max diff \(worst), clip \(size)KB)")

        let again = EditorViewModel(frameStore: FrameStore(reopened), engine: try BlendEngine(),
                                    library: library, settings: settings, editing: saved)
        try await Task.sleep(for: .milliseconds(30))
        let after = try await settle(again)
        expect(again.selection == last / 4...last / 2 && again.blendBias == 0.4 && again.registrationEnabled
               && !again.hasUnsavedEdits, "\(what): settings came back")
        if let before, let after { expect(difference(before, after) <= 1, "\(what): same picture") }

        again.blendBias = -1
        _ = try await settle(again)
        await again.save(to: .update)
        let updated = LibraryStore(directory: folder).exposures
        expect(updated.count == 1 && updated[0].id == saved.id && updated[0].edit?.bias == -1 && updated[0].mode == "darken",
               "\(what): changes saved in place (\(again.exportMessage ?? ""))")
        library.delete(library.exposures[0])
        let left = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        expect(left == ["index.json"], "\(what): deleting leaves nothing behind \(left)")
        FramePool.shared.drain()
    }

    /// exposure matching: a frame at half the light should come back equal to the reference.
    private static func checkKnownBlend(_ expect: (Bool, String) -> Void) throws {
        let context = CIContext(), service = NormalizationService()
        let bright = solid(188), dark = solid(148) // 0.503 and 0.296 linear
        let gain = service.gain(from: linear(148), to: linear(188))
        let fixed = service.apply(gain, to: dark, using: context)
        let got = rgb(fixed, 0.5, 0.5), want = rgb(bright, 0.5, 0.5)
        expect(zip(got, want).allSatisfy { abs($0 - $1) <= 2 }, "exposure match \(got) vs \(want)")
    }

    /// a frame shifted by a known amount lines back up, and a bogus shift is refused.
    private static func checkKnownShift(_ expect: (Bool, String) -> Void) {
        let service = RegistrationService(), context = CIContext()
        let noise = CIFilter(name: "CIRandomGenerator")!.outputImage!
            .transformed(by: CGAffineTransform(scaleX: 9, y: 9))
            .applyingFilter("CIColorMatrix", parameters: ["inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: 1)])
        func frame(shiftedBy dx: CGFloat, _ dy: CGFloat) -> CVPixelBuffer {
            let buffer = CVPixelBuffer.bgra(width: 720, height: 540)!
            context.render(noise.transformed(by: CGAffineTransform(translationX: dx - 200, y: dy - 200)), to: buffer)
            return buffer
        }
        let reference = frame(shiftedBy: 0, 0), moved = frame(shiftedBy: 23, -11)
        let transform = service.transforms(for: [moved, reference], reference: 1)[0]
        let fixed = service.apply(transform, to: moved, using: context)
        var off = 0
        for x in [0.3, 0.45, 0.6, 0.7] { for y in [0.3, 0.45, 0.6, 0.7] {
            off = max(off, zip(rgb(fixed, x, y), rgb(reference, x, y)).map { abs($0 - $1) }.max()!)
        } }
        expect(off <= 4, "known shift is undone: \(transform), max diff \(off)")
        expect(!service.improvesMatch(dx: 0, dy: -200, moving: reference, reference: reference), "bogus shift refused")
    }

    /// black + white in linear light is 188, not 128. Lighten is 255, darken is 0.
    private static func checkKnownBlendGPU(_ expect: (Bool, String) -> Void) async throws {
        let engine = try BlendEngine()
        var frames = [solid(0), solid(255)]
        let stream = FrameStream { frames.isEmpty ? nil : frames.removeFirst() }
        let totals = try await engine.accumulate(BlendFeed(stream: stream, interpolation: nil))
        for (bias, want) in [(Float(0), 188), (1, 255), (-1, 0)] {
            let image = try await engine.resolve(totals, bias: bias)
            let got = pixels(image, width: 1, height: 1)[0]
            expect(abs(Int(got) - want) <= 1, "blend bias \(bias) gives \(got), want \(want)")
        }
    }

    // MARK: helpers

    private static func linear(_ v: Int) -> SIMD3<Float> {
        SIMD3(repeating: pow((Float(v) / 255 + 0.055) / 1.055, 2.4))
    }

    private static func solid(_ value: UInt8) -> CVPixelBuffer {
        let buffer = CVPixelBuffer.bgra(width: 64, height: 64)!
        CVPixelBufferLockBaseAddress(buffer, [])
        var bgra = [value, value, value, 255]
        memset_pattern4(CVPixelBufferGetBaseAddress(buffer)!, &bgra, CVPixelBufferGetDataSize(buffer))
        CVPixelBufferUnlockBaseAddress(buffer, [])
        return buffer
    }

    private static func rgb(_ buffer: CVPixelBuffer, _ x: Double, _ y: Double) -> [Int] {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let row = Int(y * Double(CVPixelBufferGetHeight(buffer))) * CVPixelBufferGetBytesPerRow(buffer)
        let column = Int(x * Double(CVPixelBufferGetWidth(buffer))) * 4
        let p = CVPixelBufferGetBaseAddress(buffer)!.advanced(by: row + column).assumingMemoryBound(to: UInt8.self)
        return [Int(p[2]), Int(p[1]), Int(p[0])]
    }

    /// largest difference over a grid of points
    private static func difference(_ a: CVPixelBuffer, _ b: CVPixelBuffer) -> Int {
        var worst = 0
        for x in stride(from: 0.05, to: 1, by: 0.1) {
            for y in stride(from: 0.05, to: 1, by: 0.1) {
                worst = max(worst, zip(rgb(a, x, y), rgb(b, x, y)).map { abs($0 - $1) }.max()!)
            }
        }
        return worst
    }

    private static func pixels(_ image: CGImage, width: Int, height: Int) -> [UInt8] {
        var data = [UInt8](repeating: 0, count: width * height * 4)
        let context = CGContext(data: &data, width: width, height: height, bitsPerComponent: 8,
                                bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return data
    }

    /// mean difference once both are shrunk to the same small size
    private static func difference(_ a: CGImage, _ b: CGImage) -> Int {
        let (p, q) = (pixels(a, width: 48, height: 48), pixels(b, width: 48, height: 48))
        return zip(p, q).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) } / p.count
    }

    /// samples memory off the main thread, and how long the main thread goes quiet.
    private nonisolated final class Monitor: @unchecked Sendable {
        private let lock = NSLock()
        private var _peak = 0
        private var _stall = 0.0
        private var beat = Date()

        var peak: Int { lock.withLock { _peak } }
        func takeStall() -> Double { lock.withLock { defer { _stall = 0; beat = Date() }; return _stall } }
        var now: Int { Self.footprint() }

        init() {
            Timer.scheduledTimer(withTimeInterval: 0.02, repeats: true) { [self] _ in
                lock.withLock { _stall = max(_stall, Date().timeIntervalSince(beat)); beat = Date() }
            }
            Thread.detachNewThread { [self] in
                while true {
                    let value = Self.footprint()
                    lock.withLock { _peak = max(_peak, value) }
                    usleep(5000)
                }
            }
        }

        private static func footprint() -> Int {
            var info = task_vm_info_data_t()
            var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
            let result = withUnsafeMutablePointer(to: &info) {
                $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                    task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
                }
            }
            return result == KERN_SUCCESS ? Int(info.phys_footprint / 1_000_000) : 0
        }
    }
}
#endif

import AppKit
import ScreenCaptureKit
import Carbon

private actor ScrollStitchWorker {
    private var stitcher = ScrollStitcher()
    func append(_ image: CGImage) -> (ScrollStitchResult, Int, Int, CGImage?) {
        let result = stitcher.append(image)
        return (result, stitcher.width, stitcher.totalPixelHeight, stitcher.previewImage)
    }
    func reset() { stitcher.reset() }
    func compose() -> CGImage? { stitcher.composeImage() }
    func composeAndFinalize(fallback: CGImage?, scaleX: CGFloat, scaleY: CGFloat, radius: CGFloat,
                            shadow: Bool) throws -> CGImage {
        guard let image = stitcher.composeImage() ?? fallback else { throw CaptureError.crop }
        return try ExportService.finalize(image: image, scaleX: scaleX, scaleY: scaleY, radius: radius, shadow: shadow)
    }
}

@MainActor
final class ScrollCaptureSession {
    private let snapshot: DisplaySnapshot
    private let edits: SelectionEdits
    private let pixels: CGRect
    private let region: CGRect
    private let regionScreenRect: CGRect
    private let onFinish: () -> Void
    private let onError: (Error) -> Void
    private let worker = ScrollStitchWorker()
    private var frameWindow: ScrollFrameOverlayWindow?
    private var controlWindow: ScrollControlBarWindow?
    private var previewWindow: ScrollPreviewWindow?
    private let escShortcut = GlobalShortcut()
    private var captureTask: Task<Void, Never>?
    private var stopped = false
    private var generation: UInt64 = 0
    private var status: ScrollCaptureStatus = .capturing

    init(snapshot: DisplaySnapshot, edits: SelectionEdits, onFinish: @escaping () -> Void,
         onError: @escaping (Error) -> Void) {
        self.snapshot = snapshot; self.edits = edits; self.onFinish = onFinish; self.onError = onError
        pixels = snapshot.pixelRect(for: edits.region)
        region = snapshot.pointRect(for: pixels)
        regionScreenRect = snapshot.screenRect(for: region)
    }

    func start() {
        guard !pixels.isEmpty else { onFinish(); return }
        frameWindow = ScrollFrameOverlayWindow(region: regionScreenRect)
        controlWindow = ScrollControlBarWindow(region: regionScreenRect, screenFrame: NSScreen.screens.first(where: { $0.frame.intersects(regionScreenRect) })?.frame ?? snapshot.screenFrame)
        if let screen = NSScreen.screens.first(where: { $0.frame.intersects(regionScreenRect) }),
           let frame = ScrollCaptureGeometry.previewFrame(for: regionScreenRect, controlBarFrame: controlWindow!.frame, in: screen.frame) {
            previewWindow = ScrollPreviewWindow(frame: frame)
        }
        frameWindow?.orderFrontRegardless(); controlWindow?.orderFrontRegardless(); previewWindow?.orderFrontRegardless()
        controlWindow?.update(status: .capturing, width: pixels.width.intValue, height: pixels.height.intValue)
        controlWindow?.onRestart = { [weak self] in self?.restart() }
        controlWindow?.onCancel = { [weak self] in self?.cancel() }
        controlWindow?.onComplete = { [weak self] in self?.complete() }
        _ = escShortcut.register(keyCode: UInt32(kVK_Escape), modifiers: 0, id: 2) { [weak self] in self?.cancel() }
        startCaptureLoop()
    }

    func restart() {
        guard !stopped else { return }
        generation &+= 1
        let currentGen = generation
        let previousTask = captureTask
        previousTask?.cancel(); captureTask = nil; status = .capturing
        Task {
            await previousTask?.value
            await worker.reset()
            guard !stopped, self.generation == currentGen else { return }
            controlWindow?.update(status: .capturing, width: pixels.width.intValue, height: pixels.height.intValue)
            previewWindow?.update(nil)
            startCaptureLoop()
        }
    }

    func cancel() { guard !stopped else { return }; teardown(); onFinish() }

    func complete() {
        guard !stopped else { return }
        teardown()
        Task { @MainActor in
            do {
                let final = try await worker.composeAndFinalize(fallback: snapshot.image.cropping(to: pixels),
                                                               scaleX: snapshot.scaleX, scaleY: snapshot.scaleY,
                                                               radius: edits.radius, shadow: edits.shadow)
                try ExportService.copy(final)
                onFinish()
            } catch { onError(error) }
        }
    }

    private func teardown() {
        stopped = true
        captureTask?.cancel(); captureTask = nil
        escShortcut.unregister()
        closeWindows()
    }

    private func startCaptureLoop() {
        guard !stopped, captureTask == nil else { return }
        captureTask = Task { [weak self] in
            guard let self else { return }
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
                try Task.checkCancellation()
                guard let display = content.displays.first(where: { $0.displayID == self.snapshot.displayID }) else { throw CaptureError.noDisplay }
                let ownPID = ProcessInfo.processInfo.processIdentifier
                let ownApps = content.applications.filter { $0.processID == ownPID }
                let filter = SCContentFilter(display: display, excludingApplications: ownApps, exceptingWindows: [])
                while !Task.isCancelled && !stopped {
                    let image = try await Self.capture(filter: filter, sourceRect: region, pixels: pixels)
                    guard !Task.isCancelled else { break }
                    let result = await worker.append(image)
                    await MainActor.run { self.update(result) }
                    if result.0 == .reachedLimit { break }
                    try await Task.sleep(for: .milliseconds(80))
                }
            } catch is CancellationError { } catch { await MainActor.run { if !self.stopped { self.teardown(); self.onError(error) } } }
            if !Task.isCancelled { captureTask = nil }
        }
    }

    private func update(_ result: (ScrollStitchResult, Int, Int, CGImage?)) {
        switch result.0 {
        case .started, .stitched: status = .capturing
        case .tooFast: status = .tooFast
        case .reachedLimit: status = .reachedLimit
        case .unchanged, .rolledBack: break
        }
        controlWindow?.update(status: status, width: result.1, height: result.2)
        previewWindow?.update(result.3)
    }

    private func closeWindows() {
        controlWindow?.onRestart = nil
        controlWindow?.onCancel = nil
        controlWindow?.onComplete = nil

        frameWindow?.orderOut(nil)
        frameWindow?.close()
        frameWindow = nil

        controlWindow?.orderOut(nil)
        controlWindow?.close()
        controlWindow = nil

        previewWindow?.orderOut(nil)
        previewWindow?.close()
        previewWindow = nil
    }

    private static func capture(filter: SCContentFilter, sourceRect: CGRect, pixels: CGRect) async throws -> CGImage {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            let config = SCScreenshotConfiguration(); config.sourceRect = sourceRect; config.width = Int(pixels.width); config.height = Int(pixels.height)
            config.showsCursor = false; config.ignoreShadows = false; config.ignoreClipping = false; config.includeChildWindows = true
            config.displayIntent = .local; config.dynamicRange = .sdr
            let output = try await SCScreenshotManager.captureScreenshot(contentFilter: filter, configuration: config)
            guard let image = output.sdrImage else { throw CaptureError.crop }
            return image
        }
        #endif
        let config = SCStreamConfiguration(); config.sourceRect = sourceRect; config.width = Int(pixels.width); config.height = Int(pixels.height)
        config.captureResolution = .best; config.showsCursor = false; config.ignoreShadowsDisplay = false
        config.ignoreShadowsSingleWindow = false; config.ignoreGlobalClipDisplay = false
        if #available(macOS 14.2, *) { config.includeChildWindows = true }
        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
    }
}

private extension CGFloat { var intValue: Int { Int(self) } }

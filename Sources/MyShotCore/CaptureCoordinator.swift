import AppKit
import ScreenCaptureKit

@MainActor
final class CaptureCoordinator {
    private var captureTask: Task<Void, Never>?
    private var overlays: [SelectionOverlayWindow] = []
    private var pins: [UUID: PinnedImagePanel] = [:]
    private var exporting = false
    private var scrollSession: ScrollCaptureSession?
    private var previousApplication: NSRunningApplication?

    func begin() {
        guard captureTask == nil, overlays.isEmpty, !exporting, scrollSession == nil else { return }

        let ownPID = ProcessInfo.processInfo.processIdentifier
        let frontmost = NSWorkspace.shared.frontmostApplication
        previousApplication = frontmost?.processIdentifier == ownPID ? nil : frontmost
        let windows = WindowTarget.onScreenWindows()

        captureTask = Task {
            defer { captureTask = nil }
            do {
                let snapshots = try await Self.captureDisplays(windows: windows, ownPID: ownPID)
                try Task.checkCancellation()
                showSelection(snapshots)
            } catch is CancellationError {
                previousApplication = nil
                return
            } catch {
                previousApplication = nil
                guard !Task.isCancelled else { return }
                if Self.isPermissionError(error) {
                    _ = CGRequestScreenCaptureAccess()
                    showPermissionHelp()
                } else {
                    showError("无法截取屏幕", error: error)
                }
            }
        }
    }

    func displaysChanged() {
        scrollSession?.cancel()
        scrollSession = nil
        captureTask?.cancel()
        closeSelection(restoringPreviousApplication: true)
        for pin in pins.values { pin.keepOnScreen() }
    }

    private static func captureDisplays(windows: [[String: Any]], ownPID: pid_t) async throws -> [DisplaySnapshot] {
        var shareableContent: SCShareableContent?
        var snapshots: [DisplaySnapshot] = []
        for screen in NSScreen.screens {
            try Task.checkCancellation()
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
            else { continue }
            let displayID = number.uint32Value
            let frame = screen.frame
            let displayBounds = CGDisplayBounds(displayID)
            let width = Int((frame.width * screen.backingScaleFactor).rounded())
            let height = Int((frame.height * screen.backingScaleFactor).rounded())

            var image: CGImage?
            #if compiler(>=6.2)
            if #available(macOS 26.0, *) {
                let configuration = SCScreenshotConfiguration()
                configuration.width = width
                configuration.height = height
                configuration.showsCursor = false
                configuration.ignoreShadows = false
                configuration.ignoreClipping = false
                configuration.includeChildWindows = true
                configuration.displayIntent = .local
                configuration.dynamicRange = .sdr
                let screenshot = try await SCScreenshotManager.captureScreenshot(rect: displayBounds,
                                                                                 configuration: configuration)
                image = screenshot.sdrImage
            }
            #endif
            if image == nil {
                if shareableContent == nil {
                    shareableContent = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                }
                guard let display = shareableContent?.displays.first(where: { $0.displayID == displayID })
                else { throw CaptureError.noDisplay }
                let configuration = SCStreamConfiguration()
                configuration.width = width
                configuration.height = height
                configuration.captureResolution = .best
                configuration.showsCursor = false
                configuration.ignoreShadowsDisplay = false
                configuration.ignoreShadowsSingleWindow = false
                configuration.ignoreGlobalClipDisplay = false
                if #available(macOS 14.2, *) { configuration.includeChildWindows = true }
                let filter = SCContentFilter(display: display, excludingWindows: [])
                image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
            }
            if let image {
                let targets = WindowTarget.onDisplay(displayBounds, from: windows, excluding: ownPID)
                snapshots.append(DisplaySnapshot(screenFrame: frame, image: image, windowTargets: targets, displayID: displayID))
            }
        }
        guard !snapshots.isEmpty else { throw CaptureError.noDisplay }
        return snapshots
    }

    private func showSelection(_ snapshots: [DisplaySnapshot]) {
        for snapshot in snapshots {
            let overlay = SelectionOverlayWindow(snapshot: snapshot)
            overlay.selectionView.onStart = { [weak self, weak overlay] in
                self?.overlays.filter { $0 !== overlay }.forEach { $0.selectionView.clearSelection() }
            }
            overlay.selectionView.onCancel = { [weak self] in
                self?.closeSelection(restoringPreviousApplication: true)
            }
            overlay.selectionView.onExport = { [weak self] action, edits, renderer in
                self?.finish(action, edits: edits, snapshot: snapshot, renderer: renderer)
            }
            overlay.selectionView.onScrollCapture = { [weak self] edits in
                self?.startScrollCapture(edits: edits, snapshot: snapshot)
            }
            overlays.append(overlay)
        }
        overlays.forEach { $0.present() }
        NSApp.activate(ignoringOtherApps: true)
        let pointer = NSEvent.mouseLocation
        let active = overlays.first { $0.frame.contains(pointer) } ?? overlays.first
        active?.makeKeyAndOrderFront(nil)
        active?.makeFirstResponder(active?.selectionView)
        active?.selectionView.synchronizePointer(at: pointer)
        DispatchQueue.main.async { [weak self] in
            guard let self, !overlays.isEmpty else { return }
            let pointer = NSEvent.mouseLocation
            let active = overlays.first { $0.frame.contains(pointer) } ?? overlays.first
            active?.makeKeyAndOrderFront(nil)
            active?.makeFirstResponder(active?.selectionView)
            active?.selectionView.synchronizePointer(at: pointer)
        }
    }

    private func startScrollCapture(edits: SelectionEdits, snapshot: DisplaySnapshot) {
        closeSelection(restoringPreviousApplication: true)
        let session = ScrollCaptureSession(snapshot: snapshot, edits: edits, onFinish: { [weak self] in
            self?.scrollSession = nil
        }, onError: { [weak self] error in
            self?.scrollSession = nil
            self?.showError("无法拼接长截图", error: error)
        })
        scrollSession = session
        session.start()
    }

    private func closeSelection(restoringPreviousApplication: Bool) {
        guard !overlays.isEmpty else { return }
        for overlay in overlays { overlay.close() }
        overlays.removeAll()
        NSCursor.arrow.set()
        let previous = previousApplication
        previousApplication = nil
        if restoringPreviousApplication, NSApp.isActive, let previous, !previous.isTerminated {
            NSApp.yieldActivation(to: previous)
            previous.activate(options: [])
        }
    }

    private func finish(_ action: SelectionCommand, edits: SelectionEdits, snapshot: DisplaySnapshot,
                        renderer: AnnotationRenderer) {
        closeSelection(restoringPreviousApplication: action == .copy || action == .pin)
        do {
            let output = try ExportService.render(edits, from: snapshot, renderer: renderer)
            switch action {
            case .copy:
                try ExportService.copy(output.image)
            case .save:
                exporting = true
                try ExportService.save(output.image) { [weak self] result in
                    self?.exporting = false
                    if case .failure(let error) = result { self?.showError("无法保存截图", error: error) }
                }
            case .pin:
                let id = UUID()
                let pin = PinnedImagePanel(output: output)
                pin.onClose = { [weak self] in self?.pins[id] = nil }
                pins[id] = pin
                pin.orderFrontRegardless()
            case .undo, .redo, .cancel, .scrollCapture:
                break
            }
        } catch {
            exporting = false
            showError("无法处理截图", error: error)
        }
    }

    private static func isPermissionError(_ error: Error) -> Bool {
        if let streamError = error as? SCStreamError, streamError.code == .userDeclined {
            return true
        }
        let nsError = error as NSError
        if nsError.domain == SCStreamErrorDomain, nsError.code == SCStreamError.userDeclined.rawValue {
            return true
        }
        return !CGPreflightScreenCaptureAccess()
    }

    private func showPermissionHelp() {
        let alert = NSAlert()
        alert.messageText = "允许 myshot 截取屏幕"
        alert.informativeText = "请在「系统设置 → 隐私与安全性 → 录屏与系统录音」中启用 myshot，然后退出并重新打开应用。\n\n如果列表中已开启但仍提示无权限，请先选中 myshot 点击左下角「-」移除旧记录，再重新添加并勾选。"
        alert.addButton(withTitle: "打开系统设置")
        alert.addButton(withTitle: "取消")
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn,
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    private func showError(_ title: String, error: Error) {
        let alert = NSAlert(error: error)
        alert.messageText = title
        alert.informativeText = error.localizedDescription
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }
}

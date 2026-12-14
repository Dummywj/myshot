import AppKit
import Carbon
import QuartzCore

final class PinnedImagePanel: NSPanel {
    var onClose: (() -> Void)?
    private let output: ExportedImage
    private let viewer = PinViewer()
    private var image: CGImage
    private var turns = 0
    private var scale: CGFloat
    private var copyReset: DispatchWorkItem?

    init(output: ExportedImage) {
        self.output = output
        image = output.image
        let screens = NSScreen.screens.map(\.visibleFrame)
        let visible = PinnedImageGeometry.visibleFrame(for: output.frame, screens: screens) ?? output.frame
        let initial = PinnedImageGeometry.initialFrame(for: output.frame, in: visible)
        scale = initial.width / output.frame.width
        super.init(contentRect: initial, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isFloatingPanel = true
        becomesKeyOnlyIfNeeded = false
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        hasShadow = !output.hasShadow
        if output.hasTransparency {
            isOpaque = false
            backgroundColor = .clear
        }
        appearance = NSAppearance(named: .darkAqua)
        level = .floating
        animationBehavior = .none
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        isMovableByWindowBackground = false
        acceptsMouseMovedEvents = true
        contentView = viewer
        viewer.attach(self)
        viewer.show(image, logicalSize: output.frame.size)
        viewer.updateScale(scale)
        viewer.pinState(true)
        setFrame(initial, display: false)
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func close() {
        super.close()
        copyReset?.cancel()
        onClose?()
        onClose = nil
    }

    private var logicalSize: CGSize {
        PinnedImageGeometry.rotatedSize(output.frame.size, quarterTurns: turns)
    }

    private var visibleFrame: CGRect? {
        PinnedImageGeometry.visibleFrame(for: frame, screens: NSScreen.screens.map(\.visibleFrame))
    }

    func keepOnScreen() {
        guard let visible = visibleFrame else { return }
        let next = PinnedImageGeometry.keepingOnScreen(frame, in: visible)
        applyFrame(next)
    }

    fileprivate var currentScale: CGFloat { scale }

    fileprivate func resize(scale requested: CGFloat, anchor: CGPoint? = nil, from start: CGRect? = nil) {
        let reference = start ?? frame
        guard let visible = PinnedImageGeometry.visibleFrame(for: reference, screens: NSScreen.screens.map(\.visibleFrame))
        else { return }
        let center = anchor ?? CGPoint(x: reference.midX, y: reference.midY)
        let nextScale = PinnedImageGeometry.scale(requested, image: logicalSize, visible: visible)
        let size = CGSize(width: logicalSize.width * nextScale, height: logicalSize.height * nextScale)
        applyFrame(PinnedImageGeometry.zoomedFrame(from: reference, size: size, anchor: center, in: visible))
    }

    private func applyFrame(_ next: CGRect) {
        if next != frame { setFrame(next, display: true) }
        scale = next.width / logicalSize.width
        viewer.updateScale(scale)
        viewer.layoutSubtreeIfNeeded()
        viewer.refreshPointer()
    }

    @objc func zoomIn() { resize(scale: scale * 1.16) }
    @objc func zoomOut() { resize(scale: scale / 1.16) }
    @objc func resetZoom() { resize(scale: 1) }

    @objc func togglePin() {
        level = level == .floating ? .normal : .floating
        viewer.pinState(level == .floating)
        orderFrontRegardless()
    }

    @objc func rotateRight() { rotate(1) }
    @objc func rotateLeft() { rotate(-1) }

    private func rotate(_ delta: Int) {
        let nextTurns = (turns + delta + 4) % 4
        do {
            let rotated = try ExportService.rotated(output.image, clockwiseQuarterTurns: nextTurns)
            guard let visible = visibleFrame else { return }
            turns = nextTurns
            image = rotated
            let nextScale = PinnedImageGeometry.scale(scale, image: logicalSize, visible: visible)
            let size = CGSize(width: logicalSize.width * nextScale, height: logicalSize.height * nextScale)
            let next = PinnedImageGeometry.centeredFrame(size: size, at: CGPoint(x: frame.midX, y: frame.midY), in: visible)
            viewer.show(image, logicalSize: logicalSize)
            applyFrame(next)
        } catch {
            showError(error)
        }
    }

    @objc func copyImage() {
        do {
            try ExportService.copy(image)
            viewer.showCopied(true)
            copyReset?.cancel()
            let task = DispatchWorkItem { [weak viewer] in viewer?.showCopied(false) }
            copyReset = task
            DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: task)
        } catch { showError(error) }
    }

    @objc func saveImage() {
        do {
            try ExportService.save(image) { [weak self] result in
                if case .failure(let error) = result { self?.showError(error) }
            }
        } catch {
            showError(error)
        }
    }

    @objc func more(_ sender: NSButton) { showActionsMenu(from: sender) }

    private func showActionsMenu(from sender: NSView) {
        let menu = actionsMenu()
        viewer.beginMenuTracking()
        defer { viewer.endMenuTracking() }
        menu.popUp(positioning: nil, at: CGPoint(x: sender.bounds.minX, y: sender.bounds.maxY), in: sender)
    }

    func actionsMenu() -> NSMenu {
        let menu = NSMenu()
        let actions: [(String, Selector)] = [
            ("置顶", #selector(togglePin)), ("恢复原始大小 100%", #selector(resetZoom)),
            ("顺时针旋转", #selector(rotateRight)), ("逆时针旋转", #selector(rotateLeft)),
            ("复制图片", #selector(copyImage)), ("保存为 PNG", #selector(saveImage)), ("关闭钉图", #selector(close))
        ]
        for (title, action) in actions {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            item.target = self
            if action == #selector(togglePin) { item.state = level == .floating ? .on : .off }
        }
        return menu
    }

    private func showError(_ error: Error) {
        NSApp.activate(ignoringOtherApps: true)
        NSAlert(error: error).runModal()
    }

    override func scrollWheel(with event: NSEvent) {
        let delta = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY / 30 : event.scrollingDeltaY
        guard delta != 0 else { return }
        resize(scale: scale * pow(1.12, min(max(delta, -4), 4)), anchor: convertPoint(toScreen: event.locationInWindow))
    }

    override func magnify(with event: NSEvent) {
        resize(scale: scale * max(0.05, 1 + event.magnification), anchor: convertPoint(toScreen: event.locationInWindow))
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool { handle(event) || super.performKeyEquivalent(with: event) }
    override func keyDown(with event: NSEvent) { if !handle(event) { super.keyDown(with: event) } }

    private func handle(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if event.keyCode == kVK_Escape && flags.isEmpty { close(); return true }
        guard flags.contains(.command), flags.subtracting([.command, .shift]).isEmpty,
              let key = event.charactersIgnoringModifiers?.lowercased() else { return false }
        switch key {
        case "=", "+": zoomIn()
        case "-", "_": zoomOut()
        case "0": resetZoom()
        case "c": copyImage()
        case "s": saveImage()
        case "w": close()
        default: return false
        }
        return true
    }
}

private final class PinViewer: NSView {
    private let imageLayer = CALayer()
    private let closeButton = PinButton()
    private let wrapper = NSView()
    private let hud = NSVisualEffectView()
    private enum Tool: Int, CaseIterable {
        case zoomOut, percentage, zoomIn, rotate, pin, copy, save, more
    }

    private var buttons: [PinButton] = []
    private let separator = NSView()
    private var percentage: Int?
    private weak var panel: PinnedImagePanel?
    private var tracking: NSTrackingArea?
    private var showsControls = false
    private var menuOpen = false
    private var draggingHandle: ResizeHandle?
    private var dragStartFrame = CGRect.zero
    private var dragStartScale: CGFloat = 1
    private var dragStartPoint = CGPoint.zero

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func menu(for event: NSEvent) -> NSMenu? { panel?.actionsMenu() }

    func attach(_ panel: PinnedImagePanel) {
        self.panel = panel
        wantsLayer = true
        layer?.addSublayer(imageLayer)
        imageLayer.contentsGravity = .resize
        imageLayer.minificationFilter = .trilinear
        closeButton.title = ""
        closeButton.setSymbol("xmark", pointSize: 9)
        closeButton.isCloseButton = true
        closeButton.isBordered = false
        closeButton.contentTintColor = .white
        closeButton.wantsLayer = true
        closeButton.layer?.cornerRadius = 11
        closeButton.layer?.backgroundColor = NSColor(white: 0.08, alpha: 0.86).cgColor
        closeButton.layer?.borderWidth = 0.7
        closeButton.layer?.borderColor = NSColor(white: 1, alpha: 0.5).cgColor
        closeButton.target = panel
        closeButton.action = #selector(PinnedImagePanel.close)
        closeButton.toolTip = "关闭"
        closeButton.setAccessibilityLabel("关闭")
        addSubview(closeButton)

        wrapper.wantsLayer = true
        wrapper.layer?.cornerRadius = 10
        wrapper.layer?.masksToBounds = false
        wrapper.layer?.borderWidth = 0.6
        wrapper.layer?.borderColor = NSColor(white: 1, alpha: 0.16).cgColor
        wrapper.layer?.shadowColor = NSColor.black.cgColor
        wrapper.layer?.shadowOpacity = 0.25
        wrapper.layer?.shadowRadius = 8
        wrapper.layer?.shadowOffset = CGSize(width: 0, height: -2)
        addSubview(wrapper)
        hud.appearance = NSAppearance(named: .darkAqua)
        hud.material = .hudWindow
        hud.blendingMode = .withinWindow
        hud.state = .active
        hud.wantsLayer = true
        hud.layer?.cornerRadius = 10
        hud.layer?.masksToBounds = true
        wrapper.addSubview(hud)
        separator.wantsLayer = true
        separator.layer?.backgroundColor = NSColor(white: 1, alpha: 0.23).cgColor
        hud.addSubview(separator)
        makeButtons()
        wrapper.alphaValue = 0
        closeButton.alphaValue = 0
    }

    private func makeButtons() {
        guard let panel else { return }
        let specs: [(String, String?, Selector)] = [
            ("缩小", "minus.magnifyingglass", #selector(PinnedImagePanel.zoomOut)),
            ("恢复原始大小 100%", nil, #selector(PinnedImagePanel.resetZoom)),
            ("放大", "plus.magnifyingglass", #selector(PinnedImagePanel.zoomIn)),
            ("顺时针旋转", "rotate.right", #selector(PinnedImagePanel.rotateRight)),
            ("切换置顶", "pin.fill", #selector(PinnedImagePanel.togglePin)),
            ("复制图片", "doc.on.doc", #selector(PinnedImagePanel.copyImage)),
            ("保存为 PNG", "arrow.down.to.line", #selector(PinnedImagePanel.saveImage)),
            ("更多操作", "ellipsis", #selector(PinnedImagePanel.more(_:)))
        ]
        for (label, symbol, action) in specs {
            let button = PinButton(title: "", target: panel, action: action)
            button.isBordered = false
            button.toolTip = label
            button.setAccessibilityLabel(label)
            button.wantsLayer = true
            button.layer?.cornerRadius = 5
            button.contentTintColor = .white
            if let symbol { button.setSymbol(symbol) }
            hud.addSubview(button)
            buttons.append(button)
        }
    }

    func show(_ image: CGImage, logicalSize: CGSize) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        imageLayer.contents = image
        imageLayer.contentsScale = CGFloat(image.width) / max(1, logicalSize.width)
        CATransaction.commit()
        needsLayout = true
    }

    func updateScale(_ scale: CGFloat) {
        let value = Int((scale * 100).rounded())
        guard percentage != value else { return }
        percentage = value
        buttons[Tool.percentage.rawValue].attributedTitle = NSAttributedString(string: "\(value)%", attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold),
            .foregroundColor: NSColor.white
        ])
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        imageLayer.frame = bounds
        closeButton.frame = PinnedImageGeometry.closeFrame(in: bounds)
        let diameter = closeButton.bounds.width
        closeButton.layer?.cornerRadius = diameter / 2
        closeButton.setSymbol("xmark", pointSize: min(9, diameter / 2))
        let tier = PinnedImageGeometry.toolbarTier(for: bounds.size)
        wrapper.isHidden = tier == .none
        guard tier != .none else { return }

        wrapper.frame = PinnedImageGeometry.toolbarFrame(in: bounds)
        wrapper.layer?.shadowPath = CGPath(roundedRect: wrapper.bounds, cornerWidth: 10, cornerHeight: 10, transform: nil)
        hud.frame = wrapper.bounds
        let tools: [Tool]
        switch tier {
        case .full: tools = Tool.allCases
        case .compact: tools = [.zoomOut, .zoomIn, .pin, .copy, .more]
        case .minimal: tools = [.copy, .more]
        case .none: return
        }
        for (index, button) in buttons.enumerated() {
            button.isHidden = !tools.contains { $0.rawValue == index }
        }
        separator.isHidden = tier != .full
        let gap: CGFloat = 2
        let buttonWidth: CGFloat = tier == .full ? 26 : 24
        let total = CGFloat(tools.count) * buttonWidth + CGFloat(tools.count - 1) * gap
            + (tier == .full ? (44 - buttonWidth) + 7 : 0)
        var x = (hud.bounds.width - total) / 2
        for tool in tools {
            if tier == .full && tool == .rotate {
                separator.frame = CGRect(x: x + 2, y: 8, width: 1, height: 16)
                x += 7
            }
            let width: CGFloat = tool == .percentage ? 44 : buttonWidth
            buttons[tool.rawValue].frame = CGRect(x: x, y: 2, width: width, height: 28)
            x += width + gap
        }
    }

    override func hitTest(_ point: CGPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        if showsControls && hit is PinButton { return hit }
        return self
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.inVisibleRect, .mouseEnteredAndExited, .mouseMoved, .cursorUpdate, .activeAlways], owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) { trackPointer(event) }
    override func mouseMoved(with event: NSEvent) { trackPointer(event) }
    override func cursorUpdate(with event: NSEvent) { trackPointer(event) }

    override func mouseExited(with event: NSEvent) {
        if !menuOpen { setControlsVisible(false) }
    }

    private func trackPointer(_ event: NSEvent) {
        guard !menuOpen else { return }
        let point = convert(event.locationInWindow, from: nil)
        setControlsVisible(bounds.contains(point))
        updateCursor(at: point)
    }

    private func controlsContain(_ point: CGPoint) -> Bool {
        showsControls && (closeButton.frame.contains(point) || (!wrapper.isHidden && wrapper.frame.contains(point)))
    }

    private func updateCursor(at point: CGPoint) {
        guard bounds.contains(point) else { return }
        let handle = controlsContain(point) ? nil : PinnedImageGeometry.handle(at: point, in: bounds)
        (draggingHandle ?? handle)?.cursor.set()
        if draggingHandle == nil && handle == nil { NSCursor.arrow.set() }
    }

    override func mouseDown(with event: NSEvent) {
        guard let window, let panel else { return }
        window.makeKey()
        let point = convert(event.locationInWindow, from: nil)
        guard !controlsContain(point) else { return }
        if event.clickCount == 2 {
            panel.resetZoom()
        } else if let handle = PinnedImageGeometry.handle(at: point, in: bounds) {
            draggingHandle = handle
            dragStartFrame = window.frame
            dragStartScale = panel.currentScale
            dragStartPoint = window.convertPoint(toScreen: event.locationInWindow)
        } else {
            window.performDrag(with: event)
            panel.keepOnScreen()
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let handle = draggingHandle, let window, let panel else { return }
        let point = window.convertPoint(toScreen: event.locationInWindow)
        let delta = CGPoint(x: point.x - dragStartPoint.x, y: point.y - dragStartPoint.y)
        let factor = PinnedImageGeometry.edgeZoom(handle: handle, start: dragStartFrame, delta: delta)
        let anchor = PinnedImageGeometry.oppositeAnchor(for: handle, in: dragStartFrame)
        panel.resize(scale: dragStartScale * factor, anchor: anchor, from: dragStartFrame)
    }

    override func mouseUp(with event: NSEvent) {
        draggingHandle = nil
        refreshPointer()
    }

    func beginMenuTracking() {
        menuOpen = true
        setControlsVisible(true)
    }

    func endMenuTracking() {
        menuOpen = false
        refreshPointer()
    }

    func refreshPointer() {
        guard !menuOpen, let window, window.isVisible else { return }
        let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        setControlsVisible(bounds.contains(point))
        updateCursor(at: point)
    }

    private func setControlsVisible(_ visible: Bool) {
        guard showsControls != visible else { return }
        showsControls = visible
        NSAnimationContext.runAnimationGroup { context in
            context.duration = visible ? 0.14 : 0.16
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            wrapper.animator().alphaValue = visible ? 1 : 0
            closeButton.animator().alphaValue = visible ? 1 : 0
        }
    }

    func pinState(_ on: Bool) {
        let button = buttons[Tool.pin.rawValue]
        button.setSymbol(on ? "pin.fill" : "pin")
        button.contentTintColor = on ? .systemBlue : .white
    }

    func showCopied(_ copied: Bool) {
        let button = buttons[Tool.copy.rawValue]
        button.setSymbol(copied ? "checkmark" : "doc.on.doc")
        button.contentTintColor = copied ? .systemGreen : .white
    }
}

private final class PinButton: NSButton {
    private var hoverArea: NSTrackingArea?
    var isCloseButton = false

    func setSymbol(_ name: String, pointSize: CGFloat = 13) {
        imagePosition = .imageOnly
        if pointSize >= 1 {
            image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: pointSize, weight: .semibold))
        } else {
            image = nil
        }
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        let area = NSTrackingArea(rect: .zero, options: [.inVisibleRect, .mouseEnteredAndExited, .activeAlways], owner: self, userInfo: nil)
        addTrackingArea(area)
        hoverArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        if isCloseButton {
            layer?.backgroundColor = NSColor.systemRed.withAlphaComponent(0.75).cgColor
        } else {
            layer?.backgroundColor = NSColor.white.withAlphaComponent(0.14).cgColor
        }
    }

    override func mouseExited(with event: NSEvent) {
        layer?.backgroundColor = isCloseButton ? NSColor(white: 0.08, alpha: 0.86).cgColor : nil
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeKey()
        super.mouseDown(with: event)
    }
}

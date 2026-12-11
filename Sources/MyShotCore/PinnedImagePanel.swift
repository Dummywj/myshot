import AppKit
import Carbon
import QuartzCore

final class PinnedImagePanel: NSPanel {
    var onClose: (() -> Void)?
    private let output: ExportedImage
    private var image: CGImage
    private var quarterTurns = 0
    private let viewer = PinnedImageViewer()
    private var copyFeedback: DispatchWorkItem?

    init(output: ExportedImage) {
        self.output = output
        image = output.image
        let screens = NSScreen.screens
        let visible = PinnedImageGeometry.visibleFrame(for: output.frame, screens: screens.map(\.visibleFrame))
            ?? output.frame
        let frame = PinnedImageGeometry.initialFrame(for: output.frame, in: visible)
        super.init(contentRect: frame, styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                   backing: .buffered, defer: false)
        title = "myshot 钉图"
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        appearance = NSAppearance(named: .darkAqua)
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        hasShadow = true
        isMovableByWindowBackground = false
        animationBehavior = .none
        acceptsMouseMovedEvents = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        minSize = PinnedImageGeometry.minimumWindowSize
        contentView = viewer
        viewer.connect(to: self)
        viewer.show(image, logicalSize: output.frame.size)
        setFrame(frame, display: false)
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func close() {
        super.close()
        copyFeedback?.cancel()
        onClose?()
        onClose = nil
    }

    func keepOnScreen() {
        guard let visible = PinnedImageGeometry.visibleFrame(for: frame, screens: NSScreen.screens.map(\.visibleFrame))
        else { return }
        setFrame(PinnedImageGeometry.keepingOnScreen(frame, in: visible), display: true)
    }

    override func scrollWheel(with event: NSEvent) {
        guard event.scrollingDeltaY != 0 else { return }
        let delta = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY / 30 : event.scrollingDeltaY
        viewer.zoom(by: pow(1.12, min(max(delta, -4), 4)), at: event.locationInWindow)
    }

    override func magnify(with event: NSEvent) {
        viewer.zoom(by: max(0.05, 1 + event.magnification), at: event.locationInWindow)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        handleKey(event) || super.performKeyEquivalent(with: event)
    }

    override func keyDown(with event: NSEvent) {
        if !handleKey(event) { super.keyDown(with: event) }
    }

    private func handleKey(_ event: NSEvent) -> Bool {
        if event.keyCode == kVK_Escape { close(); return true }
        let flags = event.modifierFlags.intersection([.command, .shift, .control, .option])
        guard flags == .command || flags == [.command, .shift] else { return false }
        switch event.charactersIgnoringModifiers?.lowercased() {
        case "=", "+": zoomIn()
        case "-", "_": zoomOut()
        case "0": toggleActualSize()
        case "9": fitImage()
        case "w": close()
        default: return false
        }
        return true
    }

    @objc func zoomIn() { viewer.zoom(by: 1.16) }
    @objc func zoomOut() { viewer.zoom(by: 1 / 1.16) }
    @objc func fitImage() { viewer.fit() }
    @objc func toggleActualSize() { viewer.toggleActualSize() }

    @objc func toggleOnTop() {
        level = level == .floating ? .normal : .floating
        viewer.updatePinButton(isOnTop: level == .floating)
        orderFrontRegardless()
    }

    @objc func rotateRight() { rotate(by: 1) }
    @objc func rotateLeft() { rotate(by: -1) }

    private func rotate(by steps: Int) {
        let rotation = (quarterTurns + steps + 4) % 4
        do {
            let rotated = try ExportService.rotated(output.image, clockwiseQuarterTurns: rotation)
            quarterTurns = rotation
            image = rotated
            let size = output.frame.size
            viewer.show(image, logicalSize: rotation.isMultiple(of: 2) ? size : CGSize(width: size.height, height: size.width))
        } catch {
            showError(error)
        }
    }

    @objc func copyImage() {
        do {
            try ExportService.copy(image)
            copyFeedback?.cancel()
            viewer.showCopied(true)
            let reset = DispatchWorkItem { [weak self] in self?.viewer.showCopied(false) }
            copyFeedback = reset
            DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: reset)
        } catch { showError(error) }
    }

    @objc func saveImage() {
        do {
            try ExportService.save(image) { [weak self] result in
                if case .failure(let error) = result { self?.showError(error) }
            }
        } catch { showError(error) }
    }

    @objc func showActions(_ sender: NSButton) {
        actionsMenu().popUp(positioning: nil, at: CGPoint(x: sender.bounds.minX, y: sender.bounds.maxY + 4), in: sender)
    }

    func actionsMenu() -> NSMenu {
        let menu = NSMenu()
        func item(_ title: String, _ action: Selector, _ key: String = "") -> NSMenuItem {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
            item.target = self
            return item
        }
        item("置顶", #selector(toggleOnTop)).state = level == .floating ? .on : .off
        _ = item("适合窗口", #selector(fitImage), "9")
        item("实际大小", #selector(toggleActualSize), "0").state = viewer.isActualSize ? .on : .off
        menu.addItem(.separator())
        _ = item("顺时针旋转", #selector(rotateRight))
        _ = item("逆时针旋转", #selector(rotateLeft))
        menu.addItem(.separator())
        _ = item("复制图片", #selector(copyImage))
        _ = item("保存为 PNG", #selector(saveImage))
        menu.addItem(.separator())
        _ = item("关闭钉图", #selector(close), "w")
        return menu
    }

    private func showError(_ error: Error) {
        NSApp.activate(ignoringOtherApps: true)
        NSAlert(error: error).runModal()
    }
}

private final class PinnedImageViewer: NSView {
    private enum ScaleMode {
        case fit, actualSize, manual
    }

    private let header = PinHeader()
    private let canvas = PinCanvas()
    private let toolbar = NSView()
    private let divider = NSView()
    private let toolSeparator = NSView()
    private let minus = PinToolbarButton("缩小", symbol: "minus.magnifyingglass")
    private let percentage = PinToolbarButton("适合窗口（⌘9）")
    private let plus = PinToolbarButton("放大", symbol: "plus.magnifyingglass")
    private let actual = PinToolbarButton("实际大小（⌘0）", outline: true)
    private let rotate = PinToolbarButton("顺时针旋转", symbol: "rotate.right")
    private let pin = PinToolbarButton("置顶", symbol: "pin.fill")
    private let copy = PinToolbarButton("复制图片", symbol: "doc.on.doc")
    private let save = PinToolbarButton("保存为 PNG", symbol: "arrow.down.to.line")
    private let actions = PinToolbarButton("更多操作", symbol: "ellipsis")

    private var imageSize = CGSize.zero
    private var mode = ScaleMode.fit
    private var manualScale: CGFloat = 1
    private var pan = CGPoint.zero

    override var isFlipped: Bool { true }
    var isActualSize: Bool { mode == .actualSize }

    init() {
        super.init(frame: .zero)
        paint(self, gray: 0x14)
        paint(header, gray: 0x14)
        paint(canvas, gray: 0x1A)
        paint(toolbar, gray: 0x14)
        paint(divider, gray: 0x33)
        paint(toolSeparator, gray: 0x30)
        addSubview(canvas)
        addSubview(header)
        addSubview(toolbar)
        toolbar.addSubview(divider)
        for view in [minus, percentage, plus, actual, toolSeparator, rotate, pin, copy, save, actions] {
            toolbar.addSubview(view)
        }
        actual.setText("1:1")
        updatePinButton(isOnTop: true)
        canvas.onPan = { [weak self] delta in
            guard let self else { return }
            pan.x += delta.x
            pan.y += delta.y
            layoutImage()
        }
    }

    required init?(coder: NSCoder) { nil }

    func connect(to panel: PinnedImagePanel) {
        for (button, action) in [
            (minus, #selector(PinnedImagePanel.zoomOut)),
            (percentage, #selector(PinnedImagePanel.fitImage)),
            (plus, #selector(PinnedImagePanel.zoomIn)),
            (actual, #selector(PinnedImagePanel.toggleActualSize)),
            (rotate, #selector(PinnedImagePanel.rotateRight)),
            (pin, #selector(PinnedImagePanel.toggleOnTop)),
            (copy, #selector(PinnedImagePanel.copyImage)),
            (save, #selector(PinnedImagePanel.saveImage)),
            (actions, #selector(PinnedImagePanel.showActions(_:)))
        ] {
            button.target = panel
            button.action = action
        }
    }

    override func layout() {
        super.layout()
        let width = bounds.width
        let height = max(0, bounds.height - PinnedImageGeometry.chromeHeight)
        header.frame = CGRect(x: 0, y: 0, width: width, height: PinnedImageGeometry.headerHeight)
        canvas.frame = CGRect(x: 0, y: header.frame.maxY, width: width, height: height)
        toolbar.frame = CGRect(x: 0, y: canvas.frame.maxY, width: width, height: PinnedImageGeometry.toolbarHeight)
        let lineWidth = 1 / (window?.backingScaleFactor ?? 1)
        divider.frame = CGRect(x: 0, y: toolbar.bounds.height - lineWidth, width: width, height: lineWidth)
        let items: [(NSView, CGFloat)] = [
            (minus, 30), (percentage, 50), (plus, 30), (actual, 30), (toolSeparator, 1),
            (rotate, 30), (pin, 30), (copy, 30), (save, 30), (actions, 30)
        ]
        let gap: CGFloat = 6
        let total = items.reduce(0) { $0 + $1.1 } + CGFloat(items.count - 1) * gap
        var x = (width - total) / 2
        for (view, itemWidth) in items {
            let itemHeight: CGFloat = view === toolSeparator ? 16 : 30
            view.frame = CGRect(x: x, y: (toolbar.bounds.height - itemHeight) / 2, width: itemWidth, height: itemHeight)
            x += itemWidth + gap
        }
        layoutImage()
    }

    func show(_ image: CGImage, logicalSize: CGSize) {
        imageSize = logicalSize
        canvas.imageLayer.contents = image
        canvas.imageLayer.contentsScale = CGFloat(image.width) / max(1, logicalSize.width)
        pan = .zero
        layoutImage()
    }

    func fit() {
        mode = .fit
        pan = .zero
        layoutImage()
    }

    func toggleActualSize() {
        mode = isActualSize ? .fit : .actualSize
        pan = .zero
        layoutImage()
    }

    func zoom(by factor: CGFloat, at windowPoint: CGPoint? = nil) {
        let oldScale = scale
        let nextScale = PinnedImageGeometry.manualScale(oldScale * factor, fitScale: fitScale)
        guard oldScale != nextScale else { return }
        let center = CGPoint(x: canvas.bounds.midX, y: canvas.bounds.midY)
        let anchor = windowPoint.map { canvas.convert($0, from: nil) } ?? center
        let ratio = nextScale / oldScale
        pan = CGPoint(x: pan.x * ratio + (anchor.x - center.x) * (1 - ratio),
                      y: pan.y * ratio + (anchor.y - center.y) * (1 - ratio))
        manualScale = nextScale
        mode = .manual
        layoutImage()
    }

    func updatePinButton(isOnTop: Bool) {
        pin.setSymbol(isOnTop ? "pin.fill" : "pin")
        pin.isSelected = isOnTop
    }

    func showCopied(_ copied: Bool) {
        copy.setSymbol(copied ? "checkmark" : "doc.on.doc")
        copy.isSelected = copied
    }

    private var fitScale: CGFloat { PinnedImageGeometry.fitScale(image: imageSize, viewport: canvas.bounds.size) }

    private var scale: CGFloat {
        switch mode {
        case .fit: return fitScale
        case .actualSize: return 1
        case .manual: return manualScale
        }
    }

    private func layoutImage() {
        let rect = PinnedImageGeometry.imageFrame(image: imageSize, viewport: canvas.bounds.size, scale: scale, pan: pan)
        pan = CGPoint(x: rect.midX - canvas.bounds.midX, y: rect.midY - canvas.bounds.midY)
        let canPan = rect.width > canvas.bounds.width || rect.height > canvas.bounds.height
        canvas.placeImage(in: rect, canPan: canPan)
        percentage.setText("\(Int((scale * 100).rounded()))%")
        actual.isSelected = isActualSize
    }

    private func paint(_ view: NSView, gray: Int) {
        view.wantsLayer = true
        let value = CGFloat(gray) / 255
        view.layer?.backgroundColor = NSColor(srgbRed: value, green: value, blue: value, alpha: 1).cgColor
    }
}

private final class PinHeader: NSView {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        window?.makeKey()
        window?.performDrag(with: event)
    }
}

private final class PinCanvas: NSView {
    let imageLayer = CALayer()
    var onPan: ((CGPoint) -> Void)?
    private var canPan = false
    private var lastDragPoint: CGPoint?

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = true
        layer?.addSublayer(imageLayer)
        imageLayer.contentsGravity = .resize
        imageLayer.minificationFilter = .trilinear
        setAccessibilityLabel("钉图")
    }

    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func placeImage(in frame: CGRect, canPan: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        imageLayer.frame = frame
        CATransaction.commit()
        if self.canPan != canPan {
            self.canPan = canPan
            window?.invalidateCursorRects(for: self)
        }
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: canPan ? .openHand : .arrow)
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeKey()
        if canPan {
            lastDragPoint = convert(event.locationInWindow, from: nil)
            NSCursor.closedHand.set()
        } else {
            window?.performDrag(with: event)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let last = lastDragPoint else { return }
        let point = convert(event.locationInWindow, from: nil)
        onPan?(CGPoint(x: point.x - last.x, y: point.y - last.y))
        lastDragPoint = point
    }

    override func mouseUp(with event: NSEvent) {
        lastDragPoint = nil
        (canPan && bounds.contains(convert(event.locationInWindow, from: nil)) ? NSCursor.openHand : .arrow).set()
    }

    override func scrollWheel(with event: NSEvent) { window?.scrollWheel(with: event) }
    override func magnify(with event: NSEvent) { window?.magnify(with: event) }
    override func menu(for event: NSEvent) -> NSMenu? { (window as? PinnedImagePanel)?.actionsMenu() }
}

private final class PinToolbarButton: NSButton {
    private var tracking: NSTrackingArea?
    private var hovering = false
    private var labelText = ""
    private let outline: CALayer?
    var isSelected = false { didSet { refresh() } }

    init(_ tooltip: String, symbol: String? = nil, outline: Bool = false) {
        self.outline = outline ? CALayer() : nil
        super.init(frame: .zero)
        title = ""
        toolTip = tooltip
        setAccessibilityLabel(tooltip)
        isBordered = false
        wantsLayer = true
        layer?.cornerRadius = 5
        if let border = self.outline {
            border.borderWidth = 1
            border.cornerRadius = 2
            layer?.addSublayer(border)
        }
        if let symbol { setSymbol(symbol) }
        refresh()
    }

    required init?(coder: NSCoder) { nil }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func setText(_ title: String) {
        labelText = title
        let color = isSelected ? AnnotationColor.blue.color : NSColor(white: 0.91, alpha: 1)
        attributedTitle = NSAttributedString(string: title, attributes: [
            .foregroundColor: color,
            .font: NSFont.monospacedDigitSystemFont(ofSize: outline == nil ? 13 : 11, weight: .semibold)
        ])
    }

    func setSymbol(_ name: String) {
        imagePosition = .imageOnly
        image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 16, weight: .medium))
    }

    override func layout() {
        super.layout()
        outline?.frame = CGRect(x: bounds.midX - 11, y: bounds.midY - 8, width: 22, height: 16)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.inVisibleRect, .activeAlways, .mouseEnteredAndExited],
                                  owner: self)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) { hovering = true; refresh() }
    override func mouseExited(with event: NSEvent) { hovering = false; refresh() }

    private func refresh() {
        let color = isSelected ? AnnotationColor.blue.color : NSColor(white: 0.91, alpha: 1)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.backgroundColor = NSColor(white: 1, alpha: hovering ? 0.13 : 0).cgColor
        outline?.borderColor = color.cgColor
        contentTintColor = color
        if !labelText.isEmpty { setText(labelText) }
        CATransaction.commit()
    }
}

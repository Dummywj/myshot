import AppKit

enum ScrollCaptureStatus: Equatable {
    case capturing, tooFast, reachedLimit
}

enum ScrollCaptureGeometry {
    static func borderWindowFrame(for regionScreenRect: CGRect, borderWidth: CGFloat = 2,
                                  outset: CGFloat = 2) -> CGRect {
        regionScreenRect.insetBy(dx: -(borderWidth + outset), dy: -(borderWidth + outset))
    }

    static func controlBarFrame(for regionScreenRect: CGRect, barSize: CGSize, in screenFrame: CGRect,
                                margin: CGFloat = 10) -> CGRect {
        let safe = screenFrame.insetBy(dx: 8, dy: 8)
        let x = min(max(regionScreenRect.midX - barSize.width / 2, safe.minX), safe.maxX - barSize.width)
        let belowY = regionScreenRect.minY - margin - barSize.height
        if belowY >= safe.minY { return CGRect(x: x, y: min(belowY, safe.maxY - barSize.height), width: barSize.width, height: barSize.height) }
        let aboveY = regionScreenRect.maxY + margin
        if aboveY + barSize.height <= safe.maxY { return CGRect(x: x, y: aboveY, width: barSize.width, height: barSize.height) }
        return CGRect(x: min(max(regionScreenRect.maxX - barSize.width - 8, safe.minX), safe.maxX - barSize.width),
                      y: min(max(regionScreenRect.minY + 8, safe.minY), safe.maxY - barSize.height),
                      width: barSize.width, height: barSize.height)
    }

    static func previewFrame(for regionScreenRect: CGRect, controlBarFrame: CGRect, in screenFrame: CGRect,
                             width: CGFloat = 132, margin: CGFloat = 10) -> CGRect? {
        let safe = screenFrame.insetBy(dx: 8, dy: 12)
        let height = min(max(regionScreenRect.height, 120), max(120, safe.height))
        let y = min(max(regionScreenRect.midY - height / 2, safe.minY), safe.maxY - height)
        for x in [regionScreenRect.maxX + margin, regionScreenRect.minX - margin - width] {
            let frame = CGRect(x: x, y: y, width: width, height: height).intersection(safe)
            guard frame.width >= width, frame.height >= 120 else { continue }
            if !frame.intersects(controlBarFrame) { return frame }
            let zones = [CGRect(x: safe.minX, y: controlBarFrame.maxY + margin, width: safe.width,
                                height: safe.maxY - controlBarFrame.maxY - margin),
                         CGRect(x: safe.minX, y: safe.minY, width: safe.width,
                                height: controlBarFrame.minY - margin - safe.minY)]
            for zone in zones where zone.height >= 120 {
                let availableHeight = min(height, zone.height)
                let zoneY = min(max(y, zone.minY), zone.maxY - availableHeight)
                return CGRect(x: frame.minX, y: zoneY, width: frame.width, height: availableHeight)
            }
        }
        return nil
    }
}

@MainActor
final class ScrollFrameOverlayWindow: NSWindow {
    init(region: CGRect) {
        let frame = ScrollCaptureGeometry.borderWindowFrame(for: region)
        super.init(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        isOpaque = false; backgroundColor = .clear; ignoresMouseEvents = true
        animationBehavior = .none; hasShadow = false; level = .screenSaver
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        contentView = ScrollBorderView(frame: CGRect(origin: .zero, size: frame.size), region: region.offsetBy(dx: -frame.minX, dy: -frame.minY))
    }
}

private final class ScrollBorderView: NSView {
    let region: CGRect
    init(frame: CGRect, region: CGRect) { self.region = region; super.init(frame: frame); wantsLayer = true }
    required init?(coder: NSCoder) { nil }
    override func draw(_ dirtyRect: CGRect) {
        NSColor.white.setStroke()
        let white = NSBezierPath(rect: region.insetBy(dx: -2.5, dy: -2.5)); white.lineWidth = 1; white.stroke()
        NSColor(red: 10/255, green: 132/255, blue: 1, alpha: 1).setStroke()
        let blue = NSBezierPath(rect: region.insetBy(dx: -1, dy: -1)); blue.lineWidth = 2; blue.stroke()
    }
}

@MainActor
final class ScrollControlBarWindow: NSPanel {
    private let statusLabel = NSTextField(labelWithString: "向下滚动拼接")
    private let sizeLabel = NSTextField(labelWithString: "")
    private let dot = NSView()
    var onRestart: (() -> Void)?
    var onCancel: (() -> Void)?
    var onComplete: (() -> Void)?
    private let barSize = CGSize(width: 448, height: 44)

    init(region: CGRect, screenFrame: CGRect) {
        super.init(contentRect: ScrollCaptureGeometry.controlBarFrame(for: region, barSize: barSize, in: screenFrame),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        animationBehavior = .none; level = .screenSaver; becomesKeyOnlyIfNeeded = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        hidesOnDeactivate = false; hasShadow = true; isOpaque = false; backgroundColor = .clear
        let glass = glassView(frame: CGRect(origin: .zero, size: barSize))
        contentView = glass
        dot.frame = CGRect(x: 13, y: 18, width: 8, height: 8); dot.wantsLayer = true; dot.layer?.cornerRadius = 4; dot.layer?.backgroundColor = NSColor.systemGreen.cgColor
        glass.addSubview(dot)
        statusLabel.frame = CGRect(x: 27, y: 12, width: 128, height: 20); statusLabel.font = .systemFont(ofSize: 12); glass.addSubview(statusLabel)
        sizeLabel.frame = CGRect(x: 159, y: 12, width: 92, height: 20); sizeLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular); glass.addSubview(sizeLabel)
        let divider = NSView(frame: CGRect(x: 258, y: 9, width: 1, height: 26)); divider.wantsLayer = true; divider.layer?.backgroundColor = NSColor.separatorColor.cgColor; glass.addSubview(divider)
        button("重来", symbol: "arrow.counterclockwise", x: 268, action: #selector(restart)).tag = 1
        button("取消", symbol: "xmark", x: 326, action: #selector(cancel)).tag = 2
        button("完成", symbol: "checkmark", x: 384, action: #selector(finishCapture)).tag = 3
        contentView = glass
    }

    func update(status: ScrollCaptureStatus, width: Int, height: Int) {
        statusLabel.stringValue = switch status { case .capturing: "向下滚动拼接"; case .tooFast: "滚动过快，请稍回滚"; case .reachedLimit: "已达最大高度" }
        sizeLabel.stringValue = "\(width) × \(height)"
        dot.layer?.backgroundColor = (status == .tooFast ? NSColor.systemOrange : status == .reachedLimit ? NSColor.systemBlue : NSColor.systemGreen).cgColor
    }

    @objc private func restart() { onRestart?() }
    @objc private func cancel() { onCancel?() }
    @objc private func finishCapture() { onComplete?() }
    private func button(_ title: String, symbol: String, x: CGFloat, action: Selector) -> NSButton {
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: title) ?? NSImage(size: NSSize(width: 1, height: 1))
        let button = ScrollActionButton(title: title, image: image, target: self, action: action)
        button.wantsLayer = true; button.layer?.cornerRadius = 6
        button.frame = CGRect(x: x, y: 7, width: 58, height: 30); button.isBordered = false; button.toolTip = title
        button.imagePosition = .imageLeading; button.font = .systemFont(ofSize: 11)
        button.contentTintColor = title == "完成" ? .systemBlue : .labelColor
        button.setAccessibilityLabel(title)
        contentView?.addSubview(button)
        return button
    }
}

@MainActor
final class ScrollPreviewWindow: NSPanel {
    init(frame: CGRect) {
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        animationBehavior = .none; level = .screenSaver; hasShadow = true; ignoresMouseEvents = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isOpaque = false; backgroundColor = .clear
        let glass = glassView(frame: CGRect(origin: .zero, size: frame.size))
        glass.addSubview(ScrollPreviewContentView(frame: glass.bounds.insetBy(dx: 5, dy: 5))); contentView = glass
    }
    func update(_ image: CGImage?) { (contentView?.subviews.first as? ScrollPreviewContentView)?.image = image }
}

private final class ScrollPreviewContentView: NSView {
    var image: CGImage? { didSet { needsDisplay = true } }
    override var isFlipped: Bool { false }
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect); wantsLayer = true; layer?.masksToBounds = true; layer?.cornerRadius = 5
    }
    required init?(coder: NSCoder) { nil }
    override func draw(_ dirtyRect: NSRect) {
        guard let image, let context = NSGraphicsContext.current?.cgContext else { return }
        let drawWidth = bounds.width
        let drawHeight = drawWidth * CGFloat(image.height) / CGFloat(image.width)
        let y = drawHeight <= bounds.height ? bounds.height - drawHeight : 0
        context.draw(image, in: CGRect(x: 0, y: y, width: drawWidth, height: drawHeight))
    }
}

private final class ScrollActionButton: NSButton {
    private var trackingArea: NSTrackingArea?
    override func updateTrackingAreas() {
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(area); trackingArea = area
        super.updateTrackingAreas()
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseEntered(with event: NSEvent) { layer?.backgroundColor = NSColor.gray.withAlphaComponent(0.14).cgColor }
    override func mouseExited(with event: NSEvent) { layer?.backgroundColor = NSColor.clear.cgColor }
}

@MainActor
private func glassView(frame: CGRect) -> NSVisualEffectView {
    let glass = NSVisualEffectView(frame: frame); glass.material = .popover; glass.blendingMode = .behindWindow
    glass.state = .active; glass.appearance = NSAppearance(named: .aqua); glass.wantsLayer = true
    glass.layer?.cornerRadius = 9; glass.layer?.masksToBounds = true; glass.layer?.borderWidth = 0.5; glass.layer?.borderColor = NSColor.white.withAlphaComponent(0.72).cgColor
    return glass
}

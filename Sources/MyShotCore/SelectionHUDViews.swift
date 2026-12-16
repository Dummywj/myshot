import AppKit

enum SelectionCommand: CaseIterable {
    case pin, scrollCapture, undo, redo, save, cancel, copy

    var title: String {
        switch self {
        case .pin: return "钉到桌面"
        case .scrollCapture: return "长截图（滚动拼接）"
        case .undo: return "撤销（⌘Z）"
        case .redo: return "重做（⇧⌘Z）"
        case .save: return "保存 PNG（⌘S）"
        case .cancel: return "取消（Esc）"
        case .copy: return "完成并复制（Enter / ⌘C）"
        }
    }

    var symbol: String {
        switch self {
        case .pin: return "pin"
        case .scrollCapture: return "arrow.up.and.down.text.horizontal"
        case .undo: return "arrow.uturn.backward"
        case .redo: return "arrow.uturn.forward"
        case .save: return "arrow.down.to.line"
        case .cancel: return "xmark"
        case .copy: return "checkmark"
        }
    }
}

final class SelectionHUDViews {
    let options = GlassBar()
    let toolbar = GlassBar()
    let styles = GlassBar()

    var onRadius: ((CGFloat) -> Void)?
    var onShadow: ((Bool) -> Void)?
    var onTool: ((AnnotationTool) -> Void)?
    var onCommand: ((SelectionCommand) -> Void)?
    var onShape: ((AnnotationShape) -> Void)?
    var onSize: ((AnnotationSize) -> Void)?
    var onColor: ((AnnotationColor) -> Void)?

    private let dimensions = NSTextField(labelWithString: "")
    private let radiusLabel = NSTextField(labelWithString: "0")
    private let radiusSlider = NSSlider(value: 0, minValue: 0, maxValue: 48, target: nil, action: nil)
    private let shadow = NSButton(checkboxWithTitle: "阴影", target: nil, action: nil)
    private var toolButtons: [AnnotationTool: IconButton] = [:]
    private var commandButtons: [SelectionCommand: IconButton] = [:]
    private var styleTool: AnnotationTool?
    private var shapeButtons: [AnnotationShape: IconButton] = [:]
    private var sizeButtons: [AnnotationSize: IconButton] = [:]
    private var colorButtons: [AnnotationColor: IconButton] = [:]

    var bars: [GlassBar] { [options, toolbar, styles] }

    init() {
        dimensions.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        radiusLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        radiusLabel.alignment = .center
        radiusSlider.controlSize = .small
        radiusSlider.isContinuous = true
        radiusSlider.toolTip = "圆角半径（0–48 pt）"
        radiusSlider.setAccessibilityLabel("圆角")
        radiusSlider.target = self
        radiusSlider.action = #selector(changeRadius)
        shadow.controlSize = .small
        shadow.toolTip = "导出时添加透明外边距和阴影"
        shadow.target = self
        shadow.action = #selector(changeShadow)
        let radiusTitle = NSTextField(labelWithString: "圆角")
        radiusTitle.font = .systemFont(ofSize: 12, weight: .regular)
        options.setItems([
            (dimensions, 98), (separator(), 1), (radiusTitle, max(30, ceil(radiusTitle.fittingSize.width) + 2)),
            (radiusSlider, 86), (radiusLabel, 24), (separator(), 1),
            (shadow, max(56, ceil(shadow.fittingSize.width) + 2))
        ], height: 30, spacing: 6)

        var items: [(NSView, CGFloat)] = []
        for tool in AnnotationTool.allCases {
            let button = IconButton(title: tool.title, symbol: tool.symbol) { [weak self] in self?.onTool?(tool) }
            toolButtons[tool] = button
            items.append((button, 31))
        }
        for command in SelectionCommand.allCases {
            if command == .pin || command == .undo { items.append((separator(), 1)) }
            let button = IconButton(title: command.title, symbol: command.symbol) { [weak self] in
                self?.onCommand?(command)
            }
            commandButtons[command] = button
            items.append((button, 31))
        }
        toolbar.setItems(items, height: 38, spacing: 2)
    }

    func update(pixels: CGSize) {
        dimensions.stringValue = "\(Int(pixels.width)) * \(Int(pixels.height))"
    }

    func resetOptions() {
        radiusSlider.doubleValue = 0
        radiusLabel.stringValue = "0"
        shadow.state = .off
    }

    func update(tool: AnnotationTool?, shape: AnnotationShape, style: AnnotationStyle, canUndo: Bool, canRedo: Bool) {
        for (option, button) in toolButtons { button.selected = option == tool }
        commandButtons[.undo]?.isEnabled = canUndo
        commandButtons[.redo]?.isEnabled = canRedo
        if styleTool != tool {
            styleTool = tool
            if let tool { makeStyles(for: tool) }
        }
        for (option, button) in shapeButtons { button.selected = option == shape }
        for (option, button) in sizeButtons { button.selected = option == style.size }
        for (option, button) in colorButtons { button.selected = option == style.color }
    }

    private func makeStyles(for tool: AnnotationTool) {
        var items: [(NSView, CGFloat)] = []
        shapeButtons.removeAll()
        sizeButtons.removeAll()
        colorButtons.removeAll()
        if tool == .shape {
            for shape in AnnotationShape.allCases {
                let button = IconButton(title: shape == .rectangle ? "矩形" : "椭圆",
                                        symbol: shape == .rectangle ? "rectangle" : "oval") { [weak self] in
                    self?.onShape?(shape)
                }
                shapeButtons[shape] = button
                items.append((button, 27))
            }
            items.append((separator(), 1))
        }
        for size in AnnotationSize.allCases {
            let button = IconButton(title: ["小", "中", "大"][size.rawValue], symbol: "circle.fill",
                                    iconSize: CGFloat(5 + 4 * size.rawValue)) { [weak self] in self?.onSize?(size) }
            sizeButtons[size] = button
            items.append((button, 26))
        }
        if tool != .mosaic {
            items.append((separator(), 1))
            for color in AnnotationColor.allCases {
                let button = IconButton(title: color.title, swatch: color.color) { [weak self] in self?.onColor?(color) }
                colorButtons[color] = button
                items.append((button, 25))
            }
        }
        styles.setItems(items, height: 32, spacing: 2)
    }

    private func separator() -> NSView {
        let line = NSView()
        line.wantsLayer = true
        line.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.13).cgColor
        return line
    }

    @objc private func changeRadius() {
        let value = radiusSlider.doubleValue.rounded()
        radiusLabel.stringValue = String(Int(value))
        onRadius?(value)
    }

    @objc private func changeShadow() { onShadow?(shadow.state == .on) }
}

final class GlassBar: NSView {
    private let glass = NSVisualEffectView()

    override var isFlipped: Bool { true }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = 0.23
        layer?.shadowRadius = 5
        layer?.shadowOffset = CGSize(width: 0, height: -2)

        glass.material = .popover
        glass.blendingMode = .withinWindow
        glass.state = .active
        glass.appearance = NSAppearance(named: .aqua)
        glass.wantsLayer = true
        glass.layer?.cornerRadius = 8
        glass.layer?.borderWidth = 0.5
        glass.layer?.borderColor = NSColor.white.withAlphaComponent(0.72).cgColor
        glass.layer?.masksToBounds = true
        addSubview(glass)
        isHidden = true
    }

    required init?(coder: NSCoder) { nil }

    func setItems(_ items: [(NSView, CGFloat)], height: CGFloat, spacing: CGFloat) {
        glass.subviews.forEach { $0.removeFromSuperview() }
        var x: CGFloat = 7
        for (view, width) in items {
            let itemHeight: CGFloat
            if width <= 1 {
                itemHeight = min(18, height - 12)
            } else if view is NSTextField {
                itemHeight = min(height - 8, view.fittingSize.height)
            } else {
                itemHeight = height - 8
            }
            view.frame = CGRect(x: x, y: (height - itemHeight) / 2, width: width, height: itemHeight)
            glass.addSubview(view)
            x += width + spacing
        }
        setFrameSize(CGSize(width: x - spacing + 7, height: height))
        glass.frame = bounds
        layer?.shadowPath = SelectionGeometry.roundedPath(bounds, radius: 8)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private final class IconButton: NSButton {
    private let callback: () -> Void
    private let swatch: NSColor?
    private var tracking: NSTrackingArea?
    private var hovered = false
    var selected = false { didSet { refresh() } }

    init(title: String, symbol: String? = nil, iconSize: CGFloat = 16, swatch: NSColor? = nil,
         callback: @escaping () -> Void) {
        self.callback = callback
        self.swatch = swatch
        super.init(frame: .zero)
        self.title = ""
        toolTip = title
        setAccessibilityLabel(title)
        isBordered = false
        imagePosition = .imageOnly
        if let symbol {
            image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: iconSize, weight: .medium))
        }
        wantsLayer = true
        layer?.cornerRadius = 6
        target = self
        action = #selector(activate)
        refresh()
    }

    required init?(coder: NSCoder) { nil }

    override var isEnabled: Bool { didSet { refresh() } }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.inVisibleRect, .activeAlways, .mouseEnteredAndExited],
                                  owner: self)
        addTrackingArea(area)
        tracking = area
        hovered = window.map { self.bounds.contains(convert($0.mouseLocationOutsideOfEventStream, from: nil)) } ?? false
        refresh()
    }

    override func mouseEntered(with event: NSEvent) { hovered = true; refresh() }
    override func mouseExited(with event: NSEvent) { hovered = false; refresh() }

    override func draw(_ dirtyRect: CGRect) {
        if let swatch {
            let rect = CGRect(x: bounds.midX - 7, y: bounds.midY - 7, width: 14, height: 14)
            let circle = NSBezierPath(ovalIn: rect)
            swatch.setFill()
            circle.fill()
            NSColor.black.withAlphaComponent(0.22).setStroke()
            circle.lineWidth = 0.75
            circle.stroke()
            if selected {
                AnnotationColor.blue.color.setStroke()
                let ring = NSBezierPath(ovalIn: rect.insetBy(dx: -2.5, dy: -2.5))
                ring.lineWidth = 1.5
                ring.stroke()
            }
        } else {
            super.draw(dirtyRect)
        }
    }

    private func refresh() {
        let tint = AnnotationColor.blue.color
        layer?.backgroundColor = (selected && swatch == nil ? tint.withAlphaComponent(0.17)
                                  : NSColor.black.withAlphaComponent(hovered && isEnabled ? 0.08 : 0)).cgColor
        contentTintColor = selected ? tint : NSColor(white: 0.13, alpha: 1)
        alphaValue = isEnabled ? 1 : 0.35
        needsDisplay = true
    }

    @objc private func activate() { callback() }
}

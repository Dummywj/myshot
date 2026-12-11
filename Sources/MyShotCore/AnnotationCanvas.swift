import AppKit

final class AnnotationCanvas: NSView {
    private let renderer: AnnotationRenderer
    var region = CGRect.zero
    var annotations: [Annotation] = []
    var draft: Annotation?

    init(renderer: AnnotationRenderer) {
        self.renderer = renderer
        super.init(frame: .zero)
        wantsLayer = true
    }

    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: CGRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        renderer.draw(draft.map { annotations + [$0] } ?? annotations, in: context, region: region)
    }
}

final class AnnotationTextEditor: NSTextView {
    var onFinish: ((Bool) -> Void)?
    private(set) var style: AnnotationStyle
    let textWidth: CGFloat
    private let borderLayer = CAShapeLayer()

    init(frame: CGRect, style: AnnotationStyle) {
        self.style = style
        textWidth = frame.width
        let storage = NSTextStorage()
        let layout = NSLayoutManager()
        let container = AnnotationRenderer.textContainer(width: frame.width)
        storage.addLayoutManager(layout)
        layout.addTextContainer(container)
        super.init(frame: frame, textContainer: container)
        textContainerInset = .zero
        isRichText = false
        isAutomaticQuoteSubstitutionEnabled = false
        isAutomaticDashSubstitutionEnabled = false
        isHorizontallyResizable = false
        isVerticallyResizable = false
        drawsBackground = false
        wantsLayer = true
        borderLayer.fillColor = nil
        borderLayer.strokeColor = NSColor.systemBlue.withAlphaComponent(0.75).cgColor
        borderLayer.lineWidth = 1
        borderLayer.lineDashPattern = [4, 3]
        layer?.addSublayer(borderLayer)
        apply(style: style)
        setAccessibilityLabel("截图文字标注")
        updateBorder()
    }

    required init?(coder: NSCoder) { nil }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func apply(style: AnnotationStyle) {
        self.style = style
        font = style.font
        textColor = style.color.color
        insertionPointColor = style.color.color
        if let storage = textStorage, storage.length > 0 {
            storage.addAttributes([.font: style.font, .foregroundColor: style.color.color],
                                  range: NSRange(location: 0, length: storage.length))
        }
        updateBorder()
    }

    override func didChangeText() {
        super.didChangeText()
        updateBorder()
    }

    override func layout() {
        super.layout()
        updateBorder()
    }

    private func updateBorder() {
        guard let layoutManager, let textContainer else { return }
        layoutManager.ensureLayout(for: textContainer)
        let used = layoutManager.usedRect(for: textContainer)
        let minHeight = max(style.font.pointSize * 1.4, used.height + 4)
        let minWidth = max(60, min(bounds.width, used.width + 12))
        let box = CGRect(x: 0.5, y: 0.5,
                         width: min(bounds.width - 1, minWidth),
                         height: min(bounds.height - 1, minHeight))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        borderLayer.frame = bounds
        borderLayer.path = CGPath(roundedRect: box, cornerWidth: 3, cornerHeight: 3, transform: nil)
        CATransaction.commit()
    }

    override func cancelOperation(_ sender: Any?) { onFinish?(false) }
}

import AppKit
import Carbon
import QuartzCore

final class SelectionOverlayView: NSView {
    var onStart: (() -> Void)?
    var onCancel: (() -> Void)?
    var onExport: ((SelectionCommand, SelectionEdits, AnnotationRenderer) -> Void)?
    var onScrollCapture: ((SelectionEdits) -> Void)?

    private enum Drag {
        case pending(CGPoint, WindowTarget?)
        case select(CGPoint)
        case move(CGPoint, CGRect)
        case resize(CGPoint, CGRect, ResizeHandle)
        case draw(AnnotationTool)
    }

    private let snapshot: DisplaySnapshot
    private let renderer: AnnotationRenderer
    private let canvas: AnnotationCanvas
    private let hud = SelectionHUDViews()
    private let backgroundLayer = CALayer()
    private let dimMaskLayer = CAShapeLayer()
    private let hoverOutline = CAShapeLayer()
    private let hoverDimensions = HoverDimensionsLabel(labelWithString: "")
    private let selectionBorderLayer = CAShapeLayer()
    private let canvasMask = CAShapeLayer()
    private var handles: [ResizeHandle: CAShapeLayer] = [:]
    private var tracking: NSTrackingArea?
    private var selection = CGRect.zero
    private var drag: Drag?
    private var hoveredWindowID: CGWindowID?
    private var radius: CGFloat = 0
    private var includesShadow = false
    private var tool: AnnotationTool?
    private var shape: AnnotationShape = .rectangle
    private var toolStyles: [AnnotationTool: AnnotationStyle] = [:]
    private var history = AnnotationHistory()
    private var editor: AnnotationTextEditor?
    private var points: [CGPoint] = []
    private var draft: Annotation?
    private var style: AnnotationStyle { tool.flatMap { toolStyles[$0] } ?? AnnotationStyle() }

    init(snapshot: DisplaySnapshot) {
        self.snapshot = snapshot
        renderer = AnnotationRenderer(snapshot: snapshot)
        canvas = AnnotationCanvas(renderer: renderer)
        super.init(frame: snapshot.bounds)
        setUpLayers()
        setUpHUD()
    }

    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }
    override var isOpaque: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private func setUpLayers() {
        wantsLayer = true
        guard let layer else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        backgroundLayer.frame = bounds
        backgroundLayer.contents = snapshot.image
        backgroundLayer.contentsScale = snapshot.scaleX
        backgroundLayer.contentsGravity = .resize
        layer.addSublayer(backgroundLayer)

        dimMaskLayer.frame = bounds
        dimMaskLayer.fillRule = .evenOdd
        dimMaskLayer.fillColor = CGColor(gray: 0, alpha: 0.40)
        layer.addSublayer(dimMaskLayer)

        canvas.layer?.mask = canvasMask
        addSubview(canvas)

        let blue = NSColor(srgbRed: 43 / 255, green: 127 / 255, blue: 1, alpha: 1).cgColor
        hoverOutline.frame = bounds
        hoverOutline.lineWidth = 2
        hoverOutline.strokeColor = blue
        hoverOutline.fillColor = blue.copy(alpha: 0.08)
        hoverOutline.zPosition = 1
        hoverOutline.isHidden = true
        layer.addSublayer(hoverOutline)
        hoverDimensions.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        hoverDimensions.textColor = .white
        hoverDimensions.alignment = .center
        hoverDimensions.wantsLayer = true
        hoverDimensions.layer?.cornerRadius = 5
        hoverDimensions.layer?.backgroundColor = blue
        hoverDimensions.layer?.zPosition = 2
        hoverDimensions.isHidden = true
        addSubview(hoverDimensions)

        selectionBorderLayer.frame = bounds
        selectionBorderLayer.lineWidth = 1.5
        selectionBorderLayer.strokeColor = blue
        selectionBorderLayer.fillColor = nil
        selectionBorderLayer.zPosition = 1
        layer.addSublayer(selectionBorderLayer)
        for handle in ResizeHandle.allCases {
            let dot = CAShapeLayer()
            dot.bounds = CGRect(x: 0, y: 0, width: 8, height: 8)
            dot.path = CGPath(ellipseIn: dot.bounds.insetBy(dx: 0.6, dy: 0.6), transform: nil)
            dot.lineWidth = 1.2
            dot.fillColor = CGColor(gray: 1, alpha: 1)
            dot.strokeColor = blue
            selectionBorderLayer.addSublayer(dot)
            handles[handle] = dot
        }
        dimMaskLayer.isHidden = true
        selectionBorderLayer.isHidden = true
        CATransaction.commit()
    }

    private func setUpHUD() {
        for bar in hud.bars {
            addSubview(bar)
            bar.layer?.zPosition = 3
        }
        hud.onRadius = { [weak self] value in
            self?.radius = value
            self?.updateLayers()
        }
        hud.onShadow = { [weak self] in self?.includesShadow = $0 }
        hud.onTool = { [weak self] in self?.chooseTool($0) }
        hud.onCommand = { [weak self] in self?.perform($0) }
        hud.onShape = { [weak self] shape in
            self?.shape = shape
            self?.updateHUD()
        }
        hud.onSize = { [weak self] size in
            guard let self, let tool else { return }
            toolStyles[tool, default: AnnotationStyle()].size = size
            editor?.apply(style: style)
            updateHUD()
        }
        hud.onColor = { [weak self] color in
            guard let self, let tool else { return }
            toolStyles[tool, default: AnnotationStyle()].color = color
            editor?.apply(style: style)
            updateHUD()
        }
        updateHUD()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero,
                                  options: [.mouseMoved, .mouseEnteredAndExited, .cursorUpdate, .activeAlways, .inVisibleRect],
                                  owner: self)
        addTrackingArea(area)
        tracking = area
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .crosshair)
        for (handle, dot) in handles where !selectionBorderLayer.isHidden {
            addCursorRect(dot.frame.insetBy(dx: -4, dy: -4).intersection(bounds), cursor: handle.cursor)
        }
        if let editor { addCursorRect(editor.frame, cursor: .iBeam) }
        for bar in hud.bars where !bar.isHidden { addCursorRect(bar.frame, cursor: .arrow) }
    }

    override func mouseEntered(with event: NSEvent) { updatePointer(at: point(for: event)) }
    override func mouseMoved(with event: NSEvent) { updatePointer(at: point(for: event)) }
    override func cursorUpdate(with event: NSEvent) { updatePointer(at: point(for: event)) }
    override func mouseExited(with event: NSEvent) { setHoveredWindow(nil) }

    func synchronizePointer(at screenPoint: CGPoint) {
        guard let window else { return }
        window.invalidateCursorRects(for: self)
        let point = convert(window.convertPoint(fromScreen: screenPoint), from: nil)
        updatePointer(at: point)
    }

    private func updatePointer(at point: CGPoint) {
        if selection.isEmpty && drag == nil {
            setHoveredWindow(snapshot.window(at: point))
        }
        updateCursor(at: point)
    }

    private func setHoveredWindow(_ target: WindowTarget?) {
        guard target?.windowID != hoveredWindowID else { return }
        hoveredWindowID = target?.windowID
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        hoverOutline.isHidden = target == nil
        hoverDimensions.isHidden = target == nil
        if let target {
            let rect = snapshot.snapped(target.rect)
            hoverOutline.path = CGPath(rect: rect, transform: nil)
            let pixels = snapshot.pixelRect(for: rect).size
            hoverDimensions.stringValue = "\(Int(pixels.width)) × \(Int(pixels.height))"
            let size = hoverDimensions.fittingSize
            let badgeSize = CGSize(width: size.width + 12, height: size.height + 4)
            let margin: CGFloat = 5
            let x = min(rect.minX + margin, bounds.maxX - badgeSize.width - margin)
            let y = min(rect.minY + margin, bounds.maxY - badgeSize.height - margin)
            hoverDimensions.frame = CGRect(origin: CGPoint(x: max(margin, x), y: max(margin, y)), size: badgeSize)
        }
        CATransaction.commit()
    }

    private func updateCursor(at point: CGPoint) {
        if hud.bars.contains(where: { !$0.isHidden && $0.frame.contains(point) }) {
            NSCursor.arrow.set()
        } else if editor?.frame.contains(point) == true {
            NSCursor.iBeam.set()
        } else if let handle = SelectionGeometry.handle(at: point, in: selection) {
            handle.cursor.set()
        } else if tool == nil && selection.contains(point) {
            if case .move = drag { NSCursor.closedHand.set() } else { NSCursor.openHand.set() }
        } else {
            NSCursor.crosshair.set()
        }
    }

    override func mouseDown(with event: NSEvent) {
        let point = point(for: event)
        window?.makeKey()
        window?.makeFirstResponder(self)
        onStart?()
        if let handle = SelectionGeometry.handle(at: point, in: selection) {
            drag = .resize(point, selection, handle)
        } else if selection.contains(point) {
            if let tool {
                beginAnnotation(tool, at: localPoint(point))
                return
            }
            drag = .move(point, selection)
            NSCursor.closedHand.set()
        } else {
            if !selection.isEmpty { clearSelection() }
            drag = .pending(point, snapshot.window(at: point))
        }
        placeHUD()
    }

    override func mouseDragged(with event: NSEvent) {
        guard let drag else { return }
        let rawPoint = convert(event.locationInWindow, from: nil)
        let point = SelectionGeometry.clamped(rawPoint, to: bounds)
        let previous = selection
        switch drag {
        case let .pending(start, _):
            guard hypot(rawPoint.x - start.x, rawPoint.y - start.y) >= 4 else { return }
            self.drag = .select(start)
            setHoveredWindow(nil)
            selection = snapshot.snapped(SelectionGeometry.between(start, point))
        case let .select(start):
            selection = snapshot.snapped(SelectionGeometry.between(start, point))
        case let .move(start, original):
            let delta = difference(point, start)
            let aligned = CGPoint(x: (delta.x * snapshot.scaleX).rounded() / snapshot.scaleX,
                                  y: (delta.y * snapshot.scaleY).rounded() / snapshot.scaleY)
            selection = SelectionGeometry.moving(original, by: aligned, in: bounds)
        case let .resize(start, original, handle):
            selection = snapshot.snapped(SelectionGeometry.resizing(original, handle: handle,
                                                                      by: difference(point, start), in: bounds))
        case let .draw(tool):
            updateDraft(tool, at: localPoint(point))
            return
        }
        guard selection != previous else { return }
        if previous.origin != selection.origin && !previous.isEmpty {
            history.offset(by: CGPoint(x: previous.minX - selection.minX, y: previous.minY - selection.minY))
            refreshAnnotations()
        }
        updateLayers()
        placeHUD()
    }

    override func mouseUp(with event: NSEvent) {
        guard drag != nil else { return }
        mouseDragged(with: event)
        guard let drag else { return }
        self.drag = nil
        if case let .pending(_, target) = drag {
            setHoveredWindow(nil)
            selection = snapshot.snapped(target?.rect ?? bounds)
            updateLayers()
        } else if case .draw = drag {
            if let draft { append(draft.content, style: draft.style) }
            draft = nil
            points.removeAll(keepingCapacity: true)
            refreshAnnotations()
        } else if selection.width < SelectionGeometry.minimum || selection.height < SelectionGeometry.minimum {
            clearSelection()
        }
        placeHUD()
        updatePointer(at: point(for: event))
    }

    override func rightMouseDown(with event: NSEvent) {
        if editor != nil { finishText(commit: false) } else { onCancel?() }
    }

    func commitTextIfOutside(_ event: NSEvent) {
        guard let editor else { return }
        let click = point(for: event)
        if !hud.styles.isHidden && hud.styles.frame.contains(click) { return }
        if !editor.frame.contains(click) ||
            hud.bars.contains(where: { !$0.isHidden && $0.frame.contains(click) }) {
            finishText(commit: true)
        }
    }

    func handleKey(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        let isReturn = [kVK_Return, kVK_ANSI_KeypadEnter].contains(Int(event.keyCode))
        if editor != nil {
            if isReturn && flags == .command { finishText(commit: true); return true }
            if event.keyCode == kVK_Escape && !((editor?.hasMarkedText()) ?? false) {
                finishText(commit: false)
                return true
            }
            return false
        }
        if event.keyCode == kVK_Escape { perform(.cancel); return true }
        if isReturn && flags.isEmpty { perform(.copy); return true }
        switch (event.charactersIgnoringModifiers?.lowercased(), flags) {
        case ("c", .command): perform(.copy)
        case ("s", .command): perform(.save)
        case ("z", .command): perform(.undo)
        case ("z", [.command, .shift]): perform(.redo)
        default: return false
        }
        return true
    }

    override func keyDown(with event: NSEvent) {
        if !handleKey(event) { super.keyDown(with: event) }
    }

    func clearSelection() {
        finishText(commit: false)
        drag = nil
        selection = .zero
        setHoveredWindow(nil)
        history = AnnotationHistory()
        draft = nil
        points.removeAll()
        tool = nil
        radius = 0
        includesShadow = false
        hud.resetOptions()
        refreshAnnotations()
        updateLayers()
        updateHUD()
    }

    private func chooseTool(_ newTool: AnnotationTool) {
        finishText(commit: true)
        tool = tool == newTool ? nil : newTool
        updateHUD()
        window?.makeFirstResponder(self)
    }

    private func perform(_ command: SelectionCommand) {
        if command == .cancel { onCancel?(); return }
        guard drag == nil, !selection.isEmpty else { return }
        finishText(commit: true)
        if command == .scrollCapture {
            onScrollCapture?(SelectionEdits(region: selection, annotations: [], radius: radius, shadow: includesShadow))
            return
        }
        switch command {
        case .undo: history.undo()
        case .redo: history.redo()
        case .pin, .scrollCapture, .save, .copy:
            let edits = SelectionEdits(region: selection, annotations: history.annotations, radius: radius, shadow: includesShadow)
            onExport?(command, edits, renderer)
            return
        case .cancel: return
        }
        refreshAnnotations()
        updateHUD()
    }

    private func beginAnnotation(_ tool: AnnotationTool, at point: CGPoint) {
        switch tool {
        case .number: append(.number(0, point), style: style)
        case .text: startText(at: point)
        case .shape, .arrow, .pen, .mosaic:
            drag = .draw(tool)
            points = [point]
            updateDraft(tool, at: point)
        }
    }

    private func updateDraft(_ tool: AnnotationTool, at point: CGPoint) {
        guard let first = points.first else { return }
        let content: Annotation.Content
        switch tool {
        case .shape:
            let rect = SelectionGeometry.between(first, point)
            content = .shape(shape, rect)
            if rect.width < 1 || rect.height < 1 { draft = nil; refreshAnnotations(); return }
        case .arrow:
            content = .arrow(first, point)
            if hypot(point.x - first.x, point.y - first.y) <= 1 { draft = nil; refreshAnnotations(); return }
        case .pen, .mosaic:
            if points.last != point { points.append(point) }
            content = tool == .pen ? .pen(points) : .mosaic(points)
        case .number, .text: return
        }
        draft = Annotation(content: content, style: style)
        refreshAnnotations()
    }

    private func startText(at point: CGPoint) {
        let activeStyle = style
        let x = min(point.x, max(0, selection.width - activeStyle.font.pointSize * 2))
        let y = min(point.y, max(0, selection.height - activeStyle.font.pointSize * 1.3))
        let frame = CGRect(x: selection.minX + x, y: selection.minY + y,
                           width: selection.width - x, height: selection.height - y)
        let input = AnnotationTextEditor(frame: frame, style: activeStyle)
        let clip = CAShapeLayer()
        clip.frame = CGRect(origin: .zero, size: frame.size)
        clip.path = SelectionGeometry.roundedPath(selection.offsetBy(dx: -frame.minX, dy: -frame.minY), radius: radius)
        input.wantsLayer = true
        input.layer?.mask = clip
        input.layer?.zPosition = 2
        input.onFinish = { [weak self] in self?.finishText(commit: $0) }
        addSubview(input, positioned: .above, relativeTo: canvas)
        editor = input
        window?.makeFirstResponder(input)
        window?.invalidateCursorRects(for: self)
    }

    private func finishText(commit: Bool) {
        guard let input = editor else { return }
        editor = nil
        let text = input.string
        window?.makeFirstResponder(self)
        input.removeFromSuperview()
        if commit && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            append(.text(text, localPoint(input.frame.origin), width: input.textWidth), style: input.style)
        }
        window?.invalidateCursorRects(for: self)
    }

    private func append(_ content: Annotation.Content, style: AnnotationStyle) {
        history.append(content, style: style)
        refreshAnnotations()
        updateHUD()
    }

    private func refreshAnnotations() {
        canvas.annotations = history.annotations
        canvas.draft = draft
        canvas.needsDisplay = true
    }

    private func updateLayers() {
        let outline = SelectionGeometry.roundedPath(selection, radius: radius)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        dimMaskLayer.isHidden = selection.isEmpty
        selectionBorderLayer.isHidden = selection.isEmpty
        canvas.isHidden = selection.isEmpty
        if !selection.isEmpty {
            let mask = CGMutablePath()
            mask.addRect(bounds)
            mask.addPath(outline)
            dimMaskLayer.path = mask
            selectionBorderLayer.path = outline
            for (handle, dot) in handles { dot.position = handle.point(in: selection) }
            canvas.frame = selection
            canvasMask.frame = canvas.bounds
            canvasMask.path = SelectionGeometry.roundedPath(canvas.bounds, radius: radius)
            if canvas.region != selection {
                canvas.region = selection
                if !canvas.annotations.isEmpty || canvas.draft != nil {
                    canvas.needsDisplay = true
                }
            }
        }
        CATransaction.commit()
    }

    private func updateHUD() {
        hud.update(tool: tool, shape: shape, style: style, canUndo: history.canUndo, canRedo: history.canRedo)
        placeHUD()
    }

    private func placeHUD() {
        let visible = !selection.isEmpty
        let showTools: Bool
        switch drag {
        case .none, .draw: showTools = visible
        default: showTools = false
        }
        hud.options.isHidden = !visible
        hud.toolbar.isHidden = !showTools
        hud.styles.isHidden = !showTools || tool == nil
        guard visible else {
            window?.invalidateCursorRects(for: self)
            return
        }
        hud.update(pixels: snapshot.pixelRect(for: selection).size)
        let gap: CGFloat = 7
        let margin: CGFloat = 5
        func clampedX(_ x: CGFloat, for bar: NSView) -> CGFloat {
            min(max(x, margin), max(margin, bounds.maxX - bar.frame.width - margin))
        }
        let topY = selection.minY - hud.options.frame.height - gap
        hud.options.setFrameOrigin(CGPoint(x: clampedX(selection.minX, for: hud.options),
                                             y: topY >= margin ? topY : min(selection.minY + gap,
                                                                            bounds.maxY - hud.options.frame.height - margin)))
        if showTools {
            let main = hud.toolbar.frame.size
            let stylesHeight = hud.styles.isHidden ? 0 : hud.styles.frame.height + 4
            let clusterHeight = main.height + stylesHeight
            let below = selection.maxY + gap
            let above = selection.minY - gap - clusterHeight
            let mainY: CGFloat
            let styleY: CGFloat
            if below + clusterHeight <= bounds.maxY - margin {
                mainY = below
                styleY = mainY + main.height + 4
            } else if above >= margin && above + clusterHeight <= hud.options.frame.minY - 3 {
                styleY = above
                mainY = styleY + stylesHeight
            } else {
                mainY = max(margin, selection.maxY - gap - main.height)
                styleY = max(margin, mainY - stylesHeight)
            }
            let x = clampedX(selection.maxX - main.width, for: hud.toolbar)
            hud.toolbar.setFrameOrigin(CGPoint(x: x, y: mainY))
            if !hud.styles.isHidden {
                hud.styles.setFrameOrigin(CGPoint(x: clampedX(x, for: hud.styles), y: styleY))
            }
        }
        window?.invalidateCursorRects(for: self)
    }

    private func point(for event: NSEvent) -> CGPoint {
        SelectionGeometry.clamped(convert(event.locationInWindow, from: nil), to: bounds)
    }

    private func localPoint(_ point: CGPoint) -> CGPoint {
        SelectionGeometry.clamped(difference(point, selection.origin), to: canvas.bounds)
    }

    private func difference(_ point: CGPoint, _ origin: CGPoint) -> CGPoint {
        CGPoint(x: point.x - origin.x, y: point.y - origin.y)
    }
}

private final class HoverDimensionsLabel: NSTextField {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

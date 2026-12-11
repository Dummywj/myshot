import AppKit

enum ResizeHandle: CaseIterable {
    case topLeft, top, topRight, right, bottomRight, bottom, bottomLeft, left

    // In flipped view coordinates, negative vertical movement points up.
    var horizontal: CGFloat {
        switch self {
        case .topLeft, .left, .bottomLeft: return -1
        case .topRight, .right, .bottomRight: return 1
        default: return 0
        }
    }

    var vertical: CGFloat {
        switch self {
        case .topLeft, .top, .topRight: return -1
        case .bottomLeft, .bottom, .bottomRight: return 1
        default: return 0
        }
    }

    func point(in rect: CGRect) -> CGPoint {
        CGPoint(x: rect.midX + horizontal * rect.width / 2, y: rect.midY + vertical * rect.height / 2)
    }

    var cursor: NSCursor {
        if #available(macOS 15.0, *) {
            let position: NSCursor.FrameResizePosition
            switch self {
            case .topLeft: position = .topLeft
            case .top: position = .top
            case .topRight: position = .topRight
            case .right: position = .right
            case .bottomRight: position = .bottomRight
            case .bottom: position = .bottom
            case .bottomLeft: position = .bottomLeft
            case .left: position = .left
            }
            return .frameResize(position: position, directions: .all)
        }
        if horizontal == 0 { return .resizeUpDown }
        if vertical == 0 { return .resizeLeftRight }
        return Self.diagonalCursors[horizontal == vertical ? 0 : 1]
    }

    private static let diagonalCursors: [NSCursor] = [1.0, -1.0].map { direction in
        let size = NSSize(width: 24, height: 24)
        let image = NSImage(size: size, flipped: true) { _ in
            let path = NSBezierPath()
            path.move(to: CGPoint(x: 5, y: 12 - 7 * direction))
            path.line(to: CGPoint(x: 19, y: 12 + 7 * direction))
            for corner in [-1.0, 1.0] {
                let x = 12 + 7 * corner
                let y = 12 + 7 * corner * direction
                path.move(to: CGPoint(x: x - 5 * corner, y: y))
                path.line(to: CGPoint(x: x, y: y))
                path.line(to: CGPoint(x: x, y: y - 5 * corner * direction))
            }
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            NSColor.white.setStroke()
            path.lineWidth = 3.5
            path.stroke()
            NSColor.black.setStroke()
            path.lineWidth = 1.5
            path.stroke()
            return true
        }
        return NSCursor(image: image, hotSpot: CGPoint(x: 12, y: 12))
    }
}

enum SelectionGeometry {
    static let minimum: CGFloat = 2

    static func clamped(_ point: CGPoint, to bounds: CGRect) -> CGPoint {
        CGPoint(x: min(max(point.x, bounds.minX), bounds.maxX),
                y: min(max(point.y, bounds.minY), bounds.maxY))
    }

    static func between(_ start: CGPoint, _ end: CGPoint) -> CGRect {
        CGRect(x: min(start.x, end.x), y: min(start.y, end.y),
               width: abs(end.x - start.x), height: abs(end.y - start.y))
    }

    static func moving(_ rect: CGRect, by delta: CGPoint, in bounds: CGRect) -> CGRect {
        let origins = CGRect(x: bounds.minX, y: bounds.minY,
                             width: max(0, bounds.width - rect.width), height: max(0, bounds.height - rect.height))
        let origin = clamped(CGPoint(x: rect.minX + delta.x, y: rect.minY + delta.y), to: origins)
        return CGRect(origin: origin, size: rect.size)
    }

    static func resizing(_ rect: CGRect, handle: ResizeHandle, by delta: CGPoint, in bounds: CGRect) -> CGRect {
        var (left, right, top, bottom) = (rect.minX, rect.maxX, rect.minY, rect.maxY)
        if handle.horizontal < 0 { left = min(max(left + delta.x, bounds.minX), right - minimum) }
        if handle.horizontal > 0 { right = max(min(right + delta.x, bounds.maxX), left + minimum) }
        if handle.vertical < 0 { top = min(max(top + delta.y, bounds.minY), bottom - minimum) }
        if handle.vertical > 0 { bottom = max(min(bottom + delta.y, bounds.maxY), top + minimum) }
        return CGRect(x: left, y: top, width: right - left, height: bottom - top)
    }

    static func handle(at point: CGPoint, in rect: CGRect, tolerance: CGFloat = 8) -> ResizeHandle? {
        guard !rect.isEmpty else { return nil }
        var nearest: ResizeHandle?
        var distance = tolerance
        for handle in ResizeHandle.allCases {
            let center = handle.point(in: rect)
            let candidate = hypot(center.x - point.x, center.y - point.y)
            if candidate <= distance {
                nearest = handle
                distance = candidate
            }
        }
        return nearest
    }

    static func roundedPath(_ rect: CGRect, radius: CGFloat) -> CGPath {
        let corner = min(max(0, radius), min(rect.width, rect.height) / 2)
        if corner == 0 { return CGPath(rect: rect, transform: nil) }
        return CGPath(roundedRect: rect, cornerWidth: corner, cornerHeight: corner, transform: nil)
    }
}

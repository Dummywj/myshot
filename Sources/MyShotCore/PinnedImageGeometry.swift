import CoreGraphics

enum PinnedImageGeometry {
    static let minimumScale: CGFloat = 0.05
    static let maximumScale: CGFloat = 16

    enum ToolbarTier {
        case none, minimal, compact, full
    }

    static func initialFrame(for image: CGRect, in visible: CGRect) -> CGRect {
        keepingOnScreen(image, in: visible)
    }

    static func visibleFrame(for frame: CGRect, screens: [CGRect]) -> CGRect? {
        var bestScreen: CGRect?
        var bestOverlap: CGFloat = -1
        var bestDistance: CGFloat = .infinity

        for screen in screens {
            let intersection = frame.intersection(screen)
            let overlap = intersection.isEmpty ? 0 : intersection.width * intersection.height
            let horizontalDistance = max(0, screen.minX - frame.midX, frame.midX - screen.maxX)
            let verticalDistance = max(0, screen.minY - frame.midY, frame.midY - screen.maxY)
            let distance = hypot(horizontalDistance, verticalDistance)

            if overlap > bestOverlap || (overlap == bestOverlap && distance < bestDistance) {
                bestScreen = screen
                bestOverlap = overlap
                bestDistance = distance
            }
        }

        return bestScreen
    }

    static func scale(_ requested: CGFloat, image: CGSize, visible: CGRect) -> CGFloat {
        let upperLimit = min(maximumScale, fitScale(for: image, in: visible))
        let lowerLimit = min(minimumScale, upperLimit)
        return min(max(requested, lowerLimit), upperLimit)
    }

    static func zoomedFrame(from frame: CGRect, size: CGSize, anchor: CGPoint, in visible: CGRect) -> CGRect {
        let fittedSize = fitted(size, in: visible)
        let anchorX = frame.width > 0 ? (anchor.x - frame.minX) / frame.width : 0.5
        let anchorY = frame.height > 0 ? (anchor.y - frame.minY) / frame.height : 0.5
        let origin = CGPoint(
            x: anchor.x - anchorX * fittedSize.width,
            y: anchor.y - anchorY * fittedSize.height
        )
        return clampedFrame(origin: origin, size: fittedSize, in: visible)
    }

    static func keepingOnScreen(_ frame: CGRect, in visible: CGRect) -> CGRect {
        clampedFrame(origin: frame.origin, size: fitted(frame.size, in: visible), in: visible)
    }

    static func rotatedSize(_ size: CGSize, quarterTurns: Int) -> CGSize {
        quarterTurns.isMultiple(of: 2) ? size : CGSize(width: size.height, height: size.width)
    }

    static func centeredFrame(size: CGSize, at center: CGPoint, in visible: CGRect) -> CGRect {
        let fittedSize = fitted(size, in: visible)
        let origin = CGPoint(x: center.x - fittedSize.width / 2, y: center.y - fittedSize.height / 2)
        return clampedFrame(origin: origin, size: fittedSize, in: visible)
    }

    static func handle(at point: CGPoint, in bounds: CGRect) -> ResizeHandle? {
        guard !bounds.isEmpty,
              point.x >= bounds.minX, point.x <= bounds.maxX,
              point.y >= bounds.minY, point.y <= bounds.maxY else { return nil }

        let tolerance = min(8, min(bounds.width, bounds.height) / 3)
        let nearLeft = point.x - bounds.minX <= tolerance
        let nearRight = bounds.maxX - point.x <= tolerance

        if bounds.maxY - point.y <= tolerance {
            if nearLeft { return .topLeft }
            if nearRight { return .topRight }
            return .top
        }
        if point.y - bounds.minY <= tolerance {
            if nearLeft { return .bottomLeft }
            if nearRight { return .bottomRight }
            return .bottom
        }
        if nearLeft { return .left }
        if nearRight { return .right }
        return nil
    }

    static func edgeZoom(handle: ResizeHandle, start: CGRect, delta: CGPoint) -> CGFloat {
        // ResizeHandle uses flipped coordinates, so its vertical direction is reversed on screen.
        let dragX = handle.horizontal * start.width
        let dragY = -handle.vertical * start.height
        let lengthSquared = dragX * dragX + dragY * dragY
        guard lengthSquared > 0 else { return 1 }

        let projection = delta.x * dragX + delta.y * dragY
        return 1 + projection / lengthSquared
    }

    static func oppositeAnchor(for handle: ResizeHandle, in frame: CGRect) -> CGPoint {
        CGPoint(
            x: frame.midX - handle.horizontal * frame.width / 2,
            y: frame.midY + handle.vertical * frame.height / 2
        )
    }

    static func toolbarTier(for size: CGSize) -> ToolbarTier {
        guard size.height >= 88, size.width >= 84 else { return .none }
        if size.width >= 290 { return .full }
        if size.width >= 175 { return .compact }
        return .minimal
    }

    static func toolbarFrame(in bounds: CGRect) -> CGRect {
        let width: CGFloat
        switch toolbarTier(for: bounds.size) {
        case .none: return .zero
        case .minimal: width = 64
        case .compact: width = 144
        case .full: width = 258
        }
        return CGRect(x: bounds.midX - width / 2, y: bounds.minY + 9, width: width, height: 32)
    }

    static func closeFrame(in bounds: CGRect) -> CGRect {
        guard !bounds.isEmpty else { return .zero }
        let diameter = min(22, bounds.width, bounds.height)
        let horizontalInset = min(8, (bounds.width - diameter) / 2)
        let verticalInset = min(8, (bounds.height - diameter) / 2)
        return CGRect(
            x: bounds.minX + horizontalInset,
            y: bounds.maxY - diameter - verticalInset,
            width: diameter,
            height: diameter
        )
    }

    private static func fitScale(for size: CGSize, in visible: CGRect) -> CGFloat {
        let widthScale = size.width > 0 ? visible.width / size.width : .infinity
        let heightScale = size.height > 0 ? visible.height / size.height : .infinity
        return min(widthScale, heightScale)
    }

    private static func fitted(_ size: CGSize, in visible: CGRect) -> CGSize {
        let factor = min(1, fitScale(for: size, in: visible))
        return CGSize(width: max(0, size.width) * factor, height: max(0, size.height) * factor)
    }

    private static func clampedFrame(origin: CGPoint, size: CGSize, in visible: CGRect) -> CGRect {
        CGRect(
            x: max(visible.minX, min(origin.x, visible.maxX - size.width)),
            y: max(visible.minY, min(origin.y, visible.maxY - size.height)),
            width: size.width,
            height: size.height
        )
    }
}

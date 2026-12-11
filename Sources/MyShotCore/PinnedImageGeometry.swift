import CoreGraphics

enum PinnedImageGeometry {
    static let minimumWindowSize = CGSize(width: 380, height: 260)
    static let headerHeight: CGFloat = 30
    static let toolbarHeight: CGFloat = 44
    static let chromeHeight = headerHeight + toolbarHeight

    static func initialFrame(for image: CGRect, in visible: CGRect) -> CGRect {
        let width = min(max(image.width, minimumWindowSize.width),
                        max(minimumWindowSize.width, visible.width * 0.78), visible.width)
        let height = min(max(image.height + chromeHeight, minimumWindowSize.height),
                         max(minimumWindowSize.height, visible.height * 0.78), visible.height)
        let frame = CGRect(x: image.midX - width / 2, y: image.midY - height / 2, width: width, height: height)
        return keepingOnScreen(frame, in: visible)
    }

    static func keepingOnScreen(_ frame: CGRect, in visible: CGRect) -> CGRect {
        let width = min(frame.width, visible.width)
        let height = min(frame.height, visible.height)
        let x = min(max(frame.minX, visible.minX), visible.maxX - width)
        let y = min(max(frame.minY, visible.minY), visible.maxY - height)
        return CGRect(x: x, y: y, width: width, height: height)
    }

    static func visibleFrame(for frame: CGRect, screens: [CGRect]) -> CGRect? {
        func overlap(with screen: CGRect) -> CGFloat {
            let intersection = frame.intersection(screen)
            return intersection.isEmpty ? 0 : intersection.width * intersection.height
        }
        return screens.max { overlap(with: $0) < overlap(with: $1) }
    }

    static func fitScale(image: CGSize, viewport: CGSize) -> CGFloat {
        guard image.width > 0, image.height > 0, viewport.width > 0, viewport.height > 0 else { return 1 }
        return min(1, viewport.width / image.width, viewport.height / image.height)
    }

    static func manualScale(_ requested: CGFloat, fitScale: CGFloat) -> CGFloat {
        min(max(requested, min(0.05, fitScale)), 16)
    }

    static func imageFrame(image: CGSize, viewport: CGSize, scale: CGFloat, pan: CGPoint) -> CGRect {
        let size = CGSize(width: image.width * scale, height: image.height * scale)
        let limitX = max(0, (size.width - viewport.width) / 2)
        let limitY = max(0, (size.height - viewport.height) / 2)
        let x = (viewport.width - size.width) / 2 + min(max(pan.x, -limitX), limitX)
        let y = (viewport.height - size.height) / 2 + min(max(pan.y, -limitY), limitY)
        return CGRect(origin: CGPoint(x: x, y: y), size: size)
    }
}

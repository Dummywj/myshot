import CoreGraphics

struct DisplaySnapshot {
    let displayID: CGDirectDisplayID
    let screenFrame: CGRect
    let image: CGImage
    let windowTargets: [WindowTarget]

    init(screenFrame: CGRect, image: CGImage, windowTargets: [WindowTarget] = [],
         displayID: CGDirectDisplayID = CGMainDisplayID()) {
        self.displayID = displayID
        self.screenFrame = screenFrame
        self.image = image
        self.windowTargets = windowTargets
    }

    func window(at point: CGPoint) -> WindowTarget? {
        windowTargets.first { $0.rect.contains(point) }
    }

    var bounds: CGRect { CGRect(origin: .zero, size: screenFrame.size) }
    var pixelBounds: CGRect { CGRect(x: 0, y: 0, width: image.width, height: image.height) }
    var scaleX: CGFloat { CGFloat(image.width) / bounds.width }
    var scaleY: CGFloat { CGFloat(image.height) / bounds.height }

    // Overlay and image coordinates both start at the top left.
    func pixelRect(for region: CGRect) -> CGRect {
        func integralEdge(_ value: CGFloat, round: (CGFloat) -> CGFloat) -> CGFloat {
            let nearest = value.rounded()
            return abs(value - nearest) < 1e-8 ? nearest : round(value)
        }
        let left = integralEdge(region.minX * scaleX, round: floor)
        let top = integralEdge(region.minY * scaleY, round: floor)
        let right = integralEdge(region.maxX * scaleX, round: ceil)
        let bottom = integralEdge(region.maxY * scaleY, round: ceil)
        return CGRect(x: left, y: top, width: right - left, height: bottom - top)
            .intersection(pixelBounds)
    }

    func pointRect(for pixels: CGRect) -> CGRect {
        CGRect(x: pixels.minX / scaleX, y: pixels.minY / scaleY,
               width: pixels.width / scaleX, height: pixels.height / scaleY)
    }

    func snapped(_ region: CGRect) -> CGRect {
        guard !region.isEmpty else { return .zero }
        let pixels = pixelRect(for: region)
        return pixels.isEmpty ? .zero : pointRect(for: pixels)
    }

    func screenRect(for region: CGRect) -> CGRect {
        CGRect(x: screenFrame.minX + region.minX, y: screenFrame.maxY - region.maxY,
               width: region.width, height: region.height)
    }
}

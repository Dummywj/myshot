import AppKit

final class AnnotationRenderer {
    private let snapshot: DisplaySnapshot
    private var mosaicImages: [AnnotationSize: CGImage] = [:]

    init(snapshot: DisplaySnapshot) {
        self.snapshot = snapshot
    }

    // Both the overlay and export call this in local, top-left point coordinates.
    func draw(_ annotations: [Annotation], in context: CGContext, region: CGRect) {
        for annotation in annotations {
            guard case let .mosaic(points) = annotation.content,
                  let image = mosaicImage(for: annotation.style.size) else { continue }
            context.saveGState()
            let path = Self.strokePath(points)
            context.addPath(path.copy(strokingWithWidth: annotation.style.size.mosaicWidth,
                                      lineCap: .round, lineJoin: .round, miterLimit: 1))
            context.clip()
            context.interpolationQuality = .none
            Self.drawImage(image, in: snapshot.bounds.offsetBy(dx: -region.minX, dy: -region.minY), context: context)
            context.restoreGState()
        }
        for annotation in annotations {
            Self.drawVector(annotation, in: context)
        }
    }

    func mosaicImage(for size: AnnotationSize) -> CGImage? {
        if let cached = mosaicImages[size] { return cached }
        let width = Int(ceil(snapshot.bounds.width / size.mosaicBlock))
        let height = Int(ceil(snapshot.bounds.height / size.mosaicBlock))
        let space = snapshot.image.colorSpace
        guard let context = Self.bitmap(width: width, height: height, colorSpace: space) else { return nil }
        context.interpolationQuality = .medium
        context.draw(snapshot.image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let image = context.makeImage()
        mosaicImages[size] = image
        return image
    }

    static func bitmap(width: Int, height: Int, colorSpace: CGColorSpace? = nil) -> CGContext? {
        guard let rgb = colorSpace.flatMap({ $0.model == .rgb ? $0 : nil }) ??
                CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                         space: rgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }

    static func drawImage(_ image: CGImage, in rect: CGRect, context: CGContext) {
        context.saveGState()
        context.translateBy(x: rect.minX, y: rect.maxY)
        context.scaleBy(x: 1, y: -1)
        context.draw(image, in: CGRect(origin: .zero, size: rect.size))
        context.restoreGState()
    }

    private static func strokePath(_ points: [CGPoint]) -> CGPath {
        let path = CGMutablePath()
        guard let first = points.first else { return path }
        path.move(to: first)
        var previous = first
        for point in points.dropFirst() {
            let middle = CGPoint(x: (previous.x + point.x) / 2, y: (previous.y + point.y) / 2)
            path.addQuadCurve(to: middle, control: previous)
            previous = point
        }
        // A tiny segment lets round caps render a single-point stroke.
        path.addLine(to: points.count == 1 ? CGPoint(x: first.x + 0.01, y: first.y) : previous)
        return path
    }

    private static func drawVector(_ annotation: Annotation, in context: CGContext) {
        let style = annotation.style
        let color = style.color.color
        context.saveGState()
        defer { context.restoreGState() }
        context.setStrokeColor(color.cgColor)
        context.setFillColor(color.cgColor)
        context.setLineWidth(style.size.lineWidth)
        context.setLineCap(.round)
        context.setLineJoin(.round)

        switch annotation.content {
        case let .shape(shape, rect):
            context.addPath(shape == .rectangle ? CGPath(rect: rect, transform: nil)
                                               : CGPath(ellipseIn: rect, transform: nil))
            context.strokePath()
        case let .arrow(start, end):
            drawArrow(from: start, to: end, lineWidth: style.size.lineWidth, in: context)
        case let .pen(points):
            context.addPath(strokePath(points))
            context.strokePath()
        case let .text(text, origin, width):
            drawText(text, at: origin, width: width, style: style, in: context)
        case let .number(number, center):
            drawBadge(number, at: center, diameter: style.size.badgeDiameter, in: context)
        case .mosaic:
            break
        }
    }

    private static func drawArrow(from start: CGPoint, to end: CGPoint, lineWidth: CGFloat, in context: CGContext) {
        let distance = hypot(end.x - start.x, end.y - start.y)
        guard distance > 1 else { return }
        let dx = (end.x - start.x) / distance
        let dy = (end.y - start.y) / distance
        let headLength = min(distance, max(9, lineWidth * 3.4))
        let halfWidth = headLength * 0.48
        let base = CGPoint(x: end.x - dx * headLength, y: end.y - dy * headLength)
        if distance > headLength {
            context.move(to: start)
            context.addLine(to: CGPoint(x: base.x + dx * lineWidth / 2, y: base.y + dy * lineWidth / 2))
            context.strokePath()
        }
        context.move(to: end)
        context.addLine(to: CGPoint(x: base.x - dy * halfWidth, y: base.y + dx * halfWidth))
        context.addLine(to: CGPoint(x: base.x + dy * halfWidth, y: base.y - dx * halfWidth))
        context.closePath()
        context.fillPath()
    }

    static func textContainer(width: CGFloat) -> NSTextContainer {
        let container = NSTextContainer(containerSize: CGSize(width: width, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        return container
    }

    private static func drawText(_ text: String, at origin: CGPoint, width: CGFloat,
                                 style: AnnotationStyle, in context: CGContext) {
        let content = NSTextStorage(string: text, attributes: [
            .font: style.font, .foregroundColor: style.color.color
        ])
        let layout = NSLayoutManager()
        let container = textContainer(width: width)
        content.addLayoutManager(layout)
        layout.addTextContainer(container)
        let glyphs = layout.glyphRange(for: container)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        layout.drawGlyphs(forGlyphRange: glyphs, at: origin)
        NSGraphicsContext.restoreGraphicsState()
    }

    private static func drawBadge(_ number: Int, at center: CGPoint, diameter: CGFloat, in context: CGContext) {
        let circle = CGRect(x: center.x - diameter / 2, y: center.y - diameter / 2,
                            width: diameter, height: diameter)
        context.fillEllipse(in: circle)
        let digits = String(number)
        let fontSize = min(diameter * 0.56, diameter / (CGFloat(digits.count) * 0.82))
        let label = NSAttributedString(string: digits, attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: fontSize, weight: .semibold),
            .foregroundColor: NSColor.white
        ])
        let size = label.size()
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        label.draw(at: CGPoint(x: center.x - size.width / 2, y: center.y - size.height / 2))
        NSGraphicsContext.restoreGraphicsState()
    }
}

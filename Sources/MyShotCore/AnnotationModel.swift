import AppKit

enum AnnotationTool: CaseIterable {
    case shape, arrow, pen, text, number, mosaic

    var title: String {
        switch self {
        case .shape: return "形状"
        case .arrow: return "箭头"
        case .pen: return "画笔"
        case .text: return "文字"
        case .number: return "序号"
        case .mosaic: return "马赛克"
        }
    }

    var symbol: String {
        switch self {
        case .shape: return "square.on.circle"
        case .arrow: return "arrow.up.right"
        case .pen: return "pencil"
        case .text: return "textformat"
        case .number: return "1.circle"
        case .mosaic: return "checkerboard.rectangle"
        }
    }
}

enum AnnotationShape: CaseIterable {
    case rectangle, ellipse
}

enum AnnotationSize: Int, CaseIterable {
    case small, medium, large

    var lineWidth: CGFloat { [2, 4, 7][rawValue] }
    var fontSize: CGFloat { [14, 20, 28][rawValue] }
    var badgeDiameter: CGFloat { [20, 28, 38][rawValue] }
    var mosaicBlock: CGFloat { [5, 10, 16][rawValue] }
    var mosaicWidth: CGFloat { [16, 28, 44][rawValue] }
}

enum AnnotationColor: UInt32, CaseIterable {
    case red = 0xFF3B30, orange = 0xFF9500, green = 0x34C759, blue = 0x007AFF
    case white = 0xFFFFFF, black = 0x1C1C1E

    var color: NSColor {
        NSColor(srgbRed: CGFloat((rawValue >> 16) & 255) / 255,
                green: CGFloat((rawValue >> 8) & 255) / 255,
                blue: CGFloat(rawValue & 255) / 255, alpha: 1)
    }

    var title: String {
        switch self {
        case .red: return "红色"
        case .orange: return "橙色"
        case .green: return "绿色"
        case .blue: return "蓝色"
        case .white: return "白色"
        case .black: return "黑色"
        }
    }
}

struct AnnotationStyle: Equatable {
    var size: AnnotationSize = .medium
    var color: AnnotationColor = .red

    var font: NSFont { .systemFont(ofSize: size.fontSize, weight: .medium) }
}

struct Annotation: Equatable {
    enum Content: Equatable {
        case shape(AnnotationShape, CGRect)
        case arrow(CGPoint, CGPoint)
        case pen([CGPoint])
        case text(String, CGPoint, width: CGFloat)
        case number(Int, CGPoint)
        case mosaic([CGPoint])
    }

    let content: Content
    let style: AnnotationStyle
}

struct AnnotationHistory {
    private(set) var annotations: [Annotation] = []
    private var redoStack: [Annotation] = []
    private var numberCount = 0

    var canUndo: Bool { !annotations.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }

    mutating func append(_ content: Annotation.Content, style: AnnotationStyle) {
        let resolved: Annotation.Content
        if case .number(_, let point) = content {
            numberCount += 1
            resolved = .number(numberCount, point)
        } else {
            resolved = content
        }
        annotations.append(Annotation(content: resolved, style: style))
        redoStack.removeAll()
    }

    mutating func undo() {
        guard let annotation = annotations.popLast() else { return }
        if case .number = annotation.content { numberCount -= 1 }
        redoStack.append(annotation)
    }

    mutating func redo() {
        guard let annotation = redoStack.popLast() else { return }
        if case .number = annotation.content { numberCount += 1 }
        annotations.append(annotation)
    }

    mutating func offset(by delta: CGPoint) {
        guard delta != .zero else { return }
        annotations = annotations.map { $0.offset(by: delta) }
        redoStack = redoStack.map { $0.offset(by: delta) }
    }
}

extension Annotation {
    func offset(by delta: CGPoint) -> Annotation {
        let shifted: Content
        switch content {
        case let .shape(shape, rect):
            shifted = .shape(shape, rect.offsetBy(dx: delta.x, dy: delta.y))
        case let .arrow(start, end):
            shifted = .arrow(CGPoint(x: start.x + delta.x, y: start.y + delta.y),
                             CGPoint(x: end.x + delta.x, y: end.y + delta.y))
        case let .pen(points):
            shifted = .pen(points.map { CGPoint(x: $0.x + delta.x, y: $0.y + delta.y) })
        case let .text(text, origin, width):
            shifted = .text(text, CGPoint(x: origin.x + delta.x, y: origin.y + delta.y), width: width)
        case let .number(number, center):
            shifted = .number(number, CGPoint(x: center.x + delta.x, y: center.y + delta.y))
        case let .mosaic(points):
            shifted = .mosaic(points.map { CGPoint(x: $0.x + delta.x, y: $0.y + delta.y) })
        }
        return Annotation(content: shifted, style: style)
    }
}

import AppKit
import ImageIO
import UniformTypeIdentifiers

struct SelectionEdits {
    let region: CGRect
    let annotations: [Annotation]
    let radius: CGFloat
    let shadow: Bool
}

struct ExportedImage {
    let image: CGImage
    let frame: CGRect
    let hasTransparency: Bool
    let hasShadow: Bool
}

enum ExportService {
    static func finalize(image: CGImage, scaleX: CGFloat, scaleY: CGFloat,
                         radius: CGFloat, shadow: Bool) throws -> CGImage {
        let px = shadow ? Int(ceil(24 * scaleX)) : 0
        let py = shadow ? Int(ceil(24 * scaleY)) : 0
        let width = image.width + px * 2
        let height = image.height + py * 2
        guard let context = AnnotationRenderer.bitmap(width: width, height: height, colorSpace: image.colorSpace) else {
            throw CaptureError.crop
        }
        let rect = CGRect(x: 0, y: 0, width: CGFloat(image.width) / scaleX, height: CGFloat(image.height) / scaleY)
        let path = SelectionGeometry.roundedPath(rect, radius: radius)
        let transform = CGAffineTransform(a: scaleX, b: 0, c: 0, d: scaleY, tx: CGFloat(px), ty: CGFloat(py))
        if shadow {
            let silhouette = CGMutablePath()
            silhouette.addPath(path, transform: transform)
            context.saveGState()
            context.addRect(CGRect(x: 0, y: 0, width: width, height: height))
            context.addPath(silhouette)
            context.clip(using: .evenOdd)
            context.setShadow(offset: CGSize(width: 0, height: -4 * scaleY), blur: 11 * max(scaleX, scaleY), color: CGColor(gray: 0, alpha: 0.36))
            context.addPath(silhouette)
            context.setFillColor(CGColor(gray: 0, alpha: 1))
            context.fillPath()
            context.restoreGState()
        }
        context.translateBy(x: CGFloat(px), y: CGFloat(height - py))
        context.scaleBy(x: scaleX, y: -scaleY)
        context.addPath(path)
        context.clip()
        context.interpolationQuality = .none
        AnnotationRenderer.drawImage(image, in: rect, context: context)
        guard let result = context.makeImage() else { throw CaptureError.crop }
        return result
    }

    static func rotated(_ image: CGImage, clockwiseQuarterTurns: Int) throws -> CGImage {
        let turns = ((clockwiseQuarterTurns % 4) + 4) % 4
        guard turns != 0 else { return image }
        let swapsAxes = !turns.isMultiple(of: 2)
        let width = swapsAxes ? image.height : image.width
        let height = swapsAxes ? image.width : image.height
        guard let context = AnnotationRenderer.bitmap(width: width, height: height, colorSpace: image.colorSpace)
        else { throw CaptureError.crop }
        context.translateBy(x: CGFloat(width) / 2, y: CGFloat(height) / 2)
        context.rotate(by: -CGFloat(turns) * .pi / 2)
        context.interpolationQuality = .none
        context.draw(image, in: CGRect(x: -CGFloat(image.width) / 2, y: -CGFloat(image.height) / 2,
                                       width: CGFloat(image.width), height: CGFloat(image.height)))
        guard let rotated = context.makeImage() else { throw CaptureError.crop }
        return rotated
    }

    static func render(_ edits: SelectionEdits, from snapshot: DisplaySnapshot,
                       renderer: AnnotationRenderer? = nil) throws -> ExportedImage {
        let pixels = snapshot.pixelRect(for: edits.region)
        guard !pixels.isEmpty, let crop = snapshot.image.cropping(to: pixels) else { throw CaptureError.crop }
        let region = snapshot.pointRect(for: pixels)
        let paddingX = edits.shadow ? Int(ceil(24 * snapshot.scaleX)) : 0
        let paddingY = edits.shadow ? Int(ceil(24 * snapshot.scaleY)) : 0
        let width = crop.width + 2 * paddingX
        let height = crop.height + 2 * paddingY
        guard let context = AnnotationRenderer.bitmap(width: width, height: height, colorSpace: crop.colorSpace)
        else { throw CaptureError.crop }

        let clip = SelectionGeometry.roundedPath(CGRect(origin: .zero, size: region.size), radius: edits.radius)
        if edits.shadow {
            context.saveGState()
            let silhouette = CGMutablePath()
            let transform = CGAffineTransform(a: snapshot.scaleX, b: 0, c: 0, d: snapshot.scaleY,
                                              tx: CGFloat(paddingX), ty: CGFloat(paddingY))
            silhouette.addPath(clip, transform: transform)
            context.addRect(CGRect(x: 0, y: 0, width: width, height: height))
            context.addPath(silhouette)
            context.clip(using: .evenOdd)
            let scale = max(snapshot.scaleX, snapshot.scaleY)
            context.setShadow(offset: CGSize(width: 0, height: -4 * snapshot.scaleY), blur: 11 * scale,
                              color: CGColor(gray: 0, alpha: 0.36))
            context.setFillColor(CGColor(gray: 0, alpha: 1))
            context.addPath(silhouette)
            context.fillPath()
            context.restoreGState()
        }

        context.translateBy(x: CGFloat(paddingX), y: CGFloat(height - paddingY))
        context.scaleBy(x: snapshot.scaleX, y: -snapshot.scaleY)
        context.addPath(clip)
        context.clip()
        context.interpolationQuality = .none
        AnnotationRenderer.drawImage(crop, in: CGRect(origin: .zero, size: region.size), context: context)
        (renderer ?? AnnotationRenderer(snapshot: snapshot)).draw(edits.annotations, in: context, region: region)
        guard let image = context.makeImage() else { throw CaptureError.crop }
        return ExportedImage(
            image: image,
            frame: snapshot.screenRect(for: region).insetBy(dx: -CGFloat(paddingX) / snapshot.scaleX,
                                                            dy: -CGFloat(paddingY) / snapshot.scaleY),
            hasTransparency: edits.radius > 0 || edits.shadow,
            hasShadow: edits.shadow
        )
    }

    static func pngData(for image: CGImage) throws -> Data {
        let data = NSMutableData()
        guard let encoder = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)
        else { throw CaptureError.png }
        CGImageDestinationAddImage(encoder, image, nil)
        guard CGImageDestinationFinalize(encoder) else { throw CaptureError.png }
        return data as Data
    }

    @MainActor
    static func copy(_ image: CGImage) throws {
        let item = NSPasteboardItem()
        item.setData(try pngData(for: image), forType: .png)
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        guard pasteboard.writeObjects([item]) else { throw CaptureError.clipboard }
    }

    @MainActor
    static func save(_ image: CGImage, completion: @escaping (Result<Void, Error>) -> Void) throws {
        let data = try pngData(for: image)
        let panel = NSSavePanel()
        panel.title = "保存截图"
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "myshot.png"
        panel.canCreateDirectories = true
        NSApp.activate(ignoringOtherApps: true)
        panel.begin { response in
            guard response == .OK, let url = panel.url else {
                completion(.success(()))
                return
            }
            completion(Result { try data.write(to: url, options: .atomic) })
        }
    }
}

enum CaptureError: LocalizedError {
    case noDisplay, crop, png, clipboard

    var errorDescription: String? {
        switch self {
        case .noDisplay: return "找不到可截取的显示器。"
        case .crop: return "无法裁剪所选区域。"
        case .png: return "无法生成 PNG 图片。"
        case .clipboard: return "无法写入剪贴板。"
        }
    }
}

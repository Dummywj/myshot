import XCTest
import CoreGraphics
import AppKit
@testable import MyShotCore

final class CoreTests: XCTestCase {
    func testRetinaPixelCropAndDisplayOrigin() throws {
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let context = CGContext(data: nil, width: 400, height: 200, bitsPerComponent: 8, bytesPerRow: 0,
                                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(NSColor.red.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: 400, height: 200))
        let snapshot = DisplaySnapshot(screenFrame: CGRect(x: -1000, y: 40, width: 200, height: 100),
                                      image: context.makeImage()!)
        XCTAssertEqual(snapshot.pixelRect(for: CGRect(x: 12.25, y: 10.25, width: 10.25, height: 20.25)),
                       CGRect(x: 24, y: 20, width: 21, height: 41))
        XCTAssertEqual(snapshot.screenRect(for: CGRect(x: 10, y: 15, width: 20, height: 25)),
                       CGRect(x: -990, y: 100, width: 20, height: 25))
        XCTAssertEqual(try XCTUnwrap(snapshot.image.cropping(to: snapshot.pixelRect(for: CGRect(x: 12, y: 10, width: 10, height: 20)))).width, 20)
    }

    func testAnnotationUndoRedoAndNumbering() {
        var history = AnnotationHistory()
        let style = AnnotationStyle()
        history.append(.number(0, CGPoint(x: 1, y: 1)), style: style)
        history.append(.number(0, CGPoint(x: 2, y: 2)), style: style)
        XCTAssertEqual(number(history.annotations[1]), 2)
        history.undo()
        history.append(.number(0, CGPoint(x: 3, y: 3)), style: style)
        XCTAssertEqual(number(history.annotations[1]), 2)
        XCTAssertFalse(history.canRedo)
        history.undo()
        history.redo()
        XCTAssertEqual(number(history.annotations[1]), 2)
        history.append(.shape(.rectangle, CGRect(x: 10, y: 20, width: 30, height: 40)), style: style)
        history.offset(by: CGPoint(x: -5, y: 8))
        if case let .shape(.rectangle, rect) = history.annotations[2].content {
            XCTAssertEqual(rect, CGRect(x: 5, y: 28, width: 30, height: 40))
        } else {
            XCTFail("Expected shifted rectangle annotation")
        }
    }

    func testEightHandleConstraintsAndMovement() {
        let bounds = CGRect(x: 0, y: 0, width: 200, height: 120)
        let original = CGRect(x: 40, y: 30, width: 60, height: 40)
        for handle in ResizeHandle.allCases {
            XCTAssertEqual(SelectionGeometry.handle(at: handle.point(in: original), in: original), handle)
            let rect = SelectionGeometry.resizing(original, handle: handle, by: CGPoint(x: -80, y: -60), in: bounds)
            XCTAssertGreaterThanOrEqual(rect.width, SelectionGeometry.minimum)
            XCTAssertGreaterThanOrEqual(rect.height, SelectionGeometry.minimum)
            XCTAssertTrue(bounds.contains(CGPoint(x: rect.minX, y: rect.minY)))
            XCTAssertTrue(bounds.contains(CGPoint(x: rect.maxX, y: rect.maxY)))
        }
        XCTAssertEqual(SelectionGeometry.moving(original, by: CGPoint(x: 1000, y: -1000), in: bounds),
                       CGRect(x: 140, y: 0, width: 60, height: 40))
    }

    func testExportRenderingRoundCornersShadowAndPNG() throws {
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let context = CGContext(data: nil, width: 80, height: 60, bitsPerComponent: 8, bytesPerRow: 0,
                                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(NSColor.white.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: 80, height: 60))
        let snapshot = DisplaySnapshot(screenFrame: CGRect(x: 50, y: -200, width: 40, height: 30), image: context.makeImage()!)
        let shape = Annotation(content: .shape(.rectangle, CGRect(x: 5, y: 5, width: 20, height: 15)), style: AnnotationStyle())
        let text = Annotation(content: .text("A", CGPoint(x: 4, y: 3), width: 20), style: AnnotationStyle())
        let mosaic = Annotation(content: .mosaic([CGPoint(x: 8, y: 8), CGPoint(x: 12, y: 12)]), style: AnnotationStyle())
        let output = try ExportService.render(SelectionEdits(region: CGRect(x: 2, y: 3, width: 30, height: 20),
            annotations: [shape, text, mosaic], radius: 4, shadow: true), from: snapshot)
        XCTAssertEqual(output.image.width, 156)
        XCTAssertEqual(output.image.height, 136)
        XCTAssertTrue(output.hasTransparency)
        XCTAssertTrue(output.hasShadow)
        XCTAssertFalse(try ExportService.pngData(for: output.image).isEmpty)
        let outRep = NSBitmapImageRep(cgImage: output.image)
        XCTAssertLessThan(try XCTUnwrap(outRep.colorAt(x: 0, y: 0)?.alphaComponent), 0.05)

        let roundedOnly = try ExportService.render(SelectionEdits(region: CGRect(x: 2, y: 3, width: 30, height: 20),
            annotations: [shape], radius: 8, shadow: false), from: snapshot)
        let roundedRep = NSBitmapImageRep(cgImage: roundedOnly.image)
        XCTAssertEqual(try XCTUnwrap(roundedRep.colorAt(x: 0, y: 0)?.alphaComponent), 0, accuracy: 0.01)
        let strokeColor = try XCTUnwrap(roundedRep.colorAt(x: 10, y: 10)?.usingColorSpace(.sRGB))
        XCTAssertGreaterThan(strokeColor.redComponent, 0.8)
        XCTAssertLessThan(strokeColor.blueComponent, 0.3)

        let plain = try ExportService.render(SelectionEdits(region: CGRect(x: 2, y: 3, width: 30, height: 20),
            annotations: [], radius: 0, shadow: false), from: snapshot)
        XCTAssertEqual(plain.image.width, 60)
        XCTAssertEqual(plain.image.height, 40)
    }

    func testWindowTargetsUseQuartzCoordinatesAndFrontToBackOrdering() {
        let windows: [[String: Any]] = [
            [kCGWindowNumber as String: 1, kCGWindowOwnerPID as String: 10, kCGWindowLayer as String: 0,
             kCGWindowAlpha as String: 1, kCGWindowBounds as String: ["X": -1200, "Y": 100, "Width": 300, "Height": 200],
             kCGWindowName as String: "front"],
            [kCGWindowNumber as String: 2, kCGWindowOwnerPID as String: 11, kCGWindowLayer as String: 0,
             kCGWindowAlpha as String: 1, kCGWindowBounds as String: ["X": -1100, "Y": 150, "Width": 300, "Height": 200],
             kCGWindowName as String: "behind"],
            [kCGWindowNumber as String: 3, kCGWindowOwnerPID as String: 99, kCGWindowLayer as String: 0,
             kCGWindowAlpha as String: 1, kCGWindowBounds as String: ["X": -1200, "Y": 100, "Width": 300, "Height": 200]],
            [kCGWindowNumber as String: 4, kCGWindowOwnerPID as String: 12, kCGWindowLayer as String: 2,
             kCGWindowAlpha as String: 1, kCGWindowBounds as String: ["X": -1200, "Y": 100, "Width": 300, "Height": 200]],
            [kCGWindowNumber as String: 5, kCGWindowOwnerPID as String: 13, kCGWindowLayer as String: 0,
             kCGWindowAlpha as String: 0, kCGWindowBounds as String: ["X": -1200, "Y": 100, "Width": 300, "Height": 200]],
            [kCGWindowNumber as String: 6, kCGWindowOwnerPID as String: 14, kCGWindowLayer as String: 0,
             kCGWindowAlpha as String: 1, kCGWindowBounds as String: ["X": -1200, "Y": 100, "Width": 15, "Height": 200]],
            [kCGWindowNumber as String: 7, kCGWindowOwnerPID as String: 15, kCGWindowLayer as String: 0,
             kCGWindowAlpha as String: 1, kCGWindowBounds as String: ["X": -1200, "Y": 100, "Width": 200, "Height": 15]],
            [kCGWindowNumber as String: 8, kCGWindowOwnerPID as String: 16, kCGWindowLayer as String: 0,
             kCGWindowAlpha as String: 1, kCGWindowBounds as String: ["X": -1250, "Y": 100, "Width": 100, "Height": 100]],
            [kCGWindowNumber as String: 9, kCGWindowOwnerPID as String: 17, kCGWindowLayer as String: 0,
             kCGWindowAlpha as String: 1, kCGWindowBounds as String: ["X": -1600, "Y": 100, "Width": 100, "Height": 100]]
        ]
        let targets = WindowTarget.onDisplay(CGRect(x: -1200, y: 0, width: 500, height: 800),
                                             from: windows, excluding: 99)
        XCTAssertEqual(targets.map(\.windowID), [1, 2, 8])
        XCTAssertEqual(targets[0].rect, CGRect(x: 0, y: 100, width: 300, height: 200))
        XCTAssertEqual(targets[1].rect, CGRect(x: 100, y: 150, width: 300, height: 200))
        let hit = targets.first { $0.rect.contains(CGPoint(x: 150, y: 180)) }
        XCTAssertEqual(hit?.windowID, 1)
        XCTAssertEqual(hit?.title, "front")
        XCTAssertEqual(targets.first { $0.windowID == 8 }?.rect, CGRect(x: 0, y: 100, width: 50, height: 100))
        XCTAssertNil(targets.first { $0.windowID == 9 })
        XCTAssertFalse(targets.contains { [3, 4, 5, 6, 7].contains($0.windowID) })
    }

    func testWindowTargetsApplySecondaryDisplayQuartzYOffset() {
        let display = CGRect(x: -900, y: -1200, width: 800, height: 600)
        let windows: [[String: Any]] = [
            [kCGWindowNumber as String: 30, kCGWindowOwnerPID as String: 30, kCGWindowLayer as String: 0,
             kCGWindowAlpha as String: 1, kCGWindowBounds as String: ["X": -850, "Y": -1100, "Width": 200, "Height": 150]]
        ]
        let targets = WindowTarget.onDisplay(display, from: windows, excluding: -1)
        XCTAssertEqual(targets.first?.rect, CGRect(x: 50, y: 100, width: 200, height: 150))
    }

    func testPinnedInitialFrameAndZoomGeometry() {
        let visible = CGRect(x: -1200, y: 0, width: 1200, height: 900)
        let small = CGRect(x: -900, y: 300, width: 120, height: 80)
        let initialSmall = PinnedImageGeometry.initialFrame(for: small, in: visible)
        XCTAssertGreaterThanOrEqual(initialSmall.width, PinnedImageGeometry.minimumWindowSize.width)
        XCTAssertEqual(initialSmall.midX, small.midX, accuracy: 1)
        let large = CGRect(x: -900, y: 300, width: 2400, height: 1600)
        let initialLarge = PinnedImageGeometry.initialFrame(for: large, in: visible)
        XCTAssertLessThanOrEqual(initialLarge.width, visible.width * 0.78)
        XCTAssertEqual(PinnedImageGeometry.fitScale(image: CGSize(width: 1200, height: 800),
                                                     viewport: CGSize(width: 500, height: 300)), 0.375)
        XCTAssertEqual(PinnedImageGeometry.imageFrame(image: CGSize(width: 1000, height: 500),
            viewport: CGSize(width: 300, height: 200), scale: 1,
            pan: CGPoint(x: 1000, y: 0)).minX, 0)
    }

    func testPinnedQuarterTurnRotatesPixelsClockwise() throws {
        let context = CGContext(data: nil, width: 2, height: 3, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(NSColor.red.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: 1, height: 1))
        context.setFillColor(NSColor.blue.cgColor)
        context.fill(CGRect(x: 1, y: 0, width: 1, height: 1))
        context.setFillColor(NSColor.green.cgColor)
        context.fill(CGRect(x: 0, y: 1, width: 1, height: 2))
        let rotated = try ExportService.rotated(context.makeImage()!, clockwiseQuarterTurns: 1)
        XCTAssertEqual(rotated.width, 3)
        XCTAssertEqual(rotated.height, 2)
        let pixels = NSBitmapImageRep(cgImage: rotated)
        XCTAssertGreaterThan(try XCTUnwrap(pixels.colorAt(x: 0, y: 0)?.redComponent), 0.8)
        XCTAssertGreaterThan(try XCTUnwrap(pixels.colorAt(x: 0, y: 1)?.blueComponent), 0.8)
        XCTAssertGreaterThan(try XCTUnwrap(pixels.colorAt(x: 2, y: 0)?.greenComponent), 0.8)

        let counterclockwise = try ExportService.rotated(context.makeImage()!, clockwiseQuarterTurns: -1)
        XCTAssertEqual(counterclockwise.width, 3)
        XCTAssertEqual(counterclockwise.height, 2)
        let counterclockwisePixels = NSBitmapImageRep(cgImage: counterclockwise)
        XCTAssertGreaterThan(try XCTUnwrap(counterclockwisePixels.colorAt(x: 2, y: 1)?.redComponent), 0.8)
        XCTAssertGreaterThan(try XCTUnwrap(counterclockwisePixels.colorAt(x: 2, y: 0)?.blueComponent), 0.8)
        XCTAssertGreaterThan(try XCTUnwrap(counterclockwisePixels.colorAt(x: 0, y: 1)?.greenComponent), 0.8)
    }

    private func number(_ annotation: Annotation) -> Int? {
        if case .number(let value, _) = annotation.content { return value }
        return nil
    }
}

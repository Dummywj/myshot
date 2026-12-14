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
        XCTAssertEqual(initialSmall, small)
        let large = CGRect(x: -900, y: 300, width: 2400, height: 1600)
        let initialLarge = PinnedImageGeometry.initialFrame(for: large, in: visible)
        XCTAssertLessThanOrEqual(initialLarge.width, visible.width)
        XCTAssertLessThanOrEqual(initialLarge.height, visible.height)
        XCTAssertEqual(initialLarge.width / large.width, initialLarge.height / large.height, accuracy: 0.0001)
        XCTAssertEqual(initialLarge.minX, visible.minX)
        XCTAssertEqual(initialLarge.maxY, visible.maxY)

        let image = CGSize(width: 1200, height: 800)
        XCTAssertEqual(PinnedImageGeometry.scale(20, image: image, visible: visible), 1)
        XCTAssertEqual(PinnedImageGeometry.scale(20, image: CGSize(width: 10, height: 10), visible: visible), 16)
        XCTAssertEqual(PinnedImageGeometry.scale(1, image: CGSize(width: 48_000, height: 16_000),
                                                visible: visible), 0.025)
        XCTAssertEqual(PinnedImageGeometry.scale(0, image: image, visible: visible), PinnedImageGeometry.minimumScale)
        XCTAssertEqual(PinnedImageGeometry.scale(0.5, image: image, visible: visible), 0.5)

        let left = CGRect(x: -1200, y: 0, width: 1200, height: 900)
        let right = CGRect(x: 0, y: 0, width: 1000, height: 800)
        XCTAssertEqual(PinnedImageGeometry.visibleFrame(for: CGRect(x: -100, y: 100, width: 200, height: 100),
            screens: [left, right]), left)
        XCTAssertEqual(PinnedImageGeometry.visibleFrame(for: CGRect(x: 800, y: 200, width: 100, height: 100),
            screens: [left, right]), right)
        XCTAssertEqual(PinnedImageGeometry.visibleFrame(for: CGRect(x: 3000, y: 3000, width: 20, height: 20),
            screens: [left, right]), right)
        XCTAssertNil(PinnedImageGeometry.visibleFrame(for: .zero, screens: []))

        XCTAssertEqual(PinnedImageGeometry.keepingOnScreen(CGRect(x: -50, y: 850, width: 300, height: 200), in: left),
                       CGRect(x: -300, y: 700, width: 300, height: 200))
        let oversized = PinnedImageGeometry.keepingOnScreen(
            CGRect(x: -1500, y: -20, width: 1400, height: 1000), in: left)
        XCTAssertEqual(oversized.origin, left.origin)
        XCTAssertEqual(oversized.width, left.width)
        XCTAssertEqual(oversized.height / oversized.width, 1000.0 / 1400, accuracy: 0.0001)
    }

    func testPinnedCloseButtonFrame() {
        let bounds = CGRect(x: 10, y: 20, width: 200, height: 120)
        XCTAssertEqual(PinnedImageGeometry.closeFrame(in: bounds), CGRect(x: 18, y: 110, width: 22, height: 22))

        let smallBounds = CGRect(x: 10, y: 20, width: 24, height: 26)
        XCTAssertEqual(PinnedImageGeometry.closeFrame(in: smallBounds), CGRect(x: 11, y: 22, width: 22, height: 22))
    }

    func testPinnedResizeHandleDetection() {
        let bounds = CGRect(x: 10, y: 20, width: 200, height: 120)
        let expected: [(CGPoint, ResizeHandle)] = [
            (CGPoint(x: 10, y: 80), .left), (CGPoint(x: 210, y: 80), .right),
            (CGPoint(x: 110, y: 140), .top), (CGPoint(x: 110, y: 20), .bottom),
            (CGPoint(x: 10, y: 140), .topLeft), (CGPoint(x: 210, y: 140), .topRight),
            (CGPoint(x: 10, y: 20), .bottomLeft), (CGPoint(x: 210, y: 20), .bottomRight)
        ]
        for (point, handle) in expected {
            XCTAssertEqual(PinnedImageGeometry.handle(at: point, in: bounds), handle)
        }
        XCTAssertNil(PinnedImageGeometry.handle(at: CGPoint(x: 110, y: 80), in: bounds))
        XCTAssertNil(PinnedImageGeometry.handle(at: CGPoint(x: 0, y: 80), in: bounds))
    }

    func testPinnedEdgeZoomPreservesOppositeAnchorForAllHandles() {
        let start = CGRect(x: 100, y: 120, width: 200, height: 100)
        let visible = CGRect(x: 0, y: 0, width: 500, height: 500)
        let cases: [(ResizeHandle, CGPoint, CGPoint)] = [
            (.left, CGPoint(x: -20, y: 0), CGPoint(x: 1, y: 0.5)),
            (.right, CGPoint(x: 20, y: 0), CGPoint(x: 0, y: 0.5)),
            (.top, CGPoint(x: 0, y: 10), CGPoint(x: 0.5, y: 0)),
            (.bottom, CGPoint(x: 0, y: -10), CGPoint(x: 0.5, y: 1)),
            (.topLeft, CGPoint(x: -20, y: 10), CGPoint(x: 1, y: 0)),
            (.topRight, CGPoint(x: 20, y: 10), CGPoint(x: 0, y: 0)),
            (.bottomLeft, CGPoint(x: -20, y: -10), CGPoint(x: 1, y: 1)),
            (.bottomRight, CGPoint(x: 20, y: -10), CGPoint(x: 0, y: 1))
        ]
        for (handle, outward, fraction) in cases {
            let anchor = CGPoint(x: start.minX + fraction.x * start.width, y: start.minY + fraction.y * start.height)
            XCTAssertEqual(PinnedImageGeometry.oppositeAnchor(for: handle, in: start), anchor)
            for direction: CGFloat in [1, -1] {
                let delta = CGPoint(x: direction * outward.x, y: direction * outward.y)
                let factor = PinnedImageGeometry.edgeZoom(handle: handle, start: start, delta: delta)
                XCTAssertEqual(factor, 1 + 0.1 * direction, accuracy: 0.0001, "\(handle)")
                let size = CGSize(width: start.width * factor, height: start.height * factor)
                let resized = PinnedImageGeometry.zoomedFrame(from: start, size: size, anchor: anchor, in: visible)
                XCTAssertEqual(resized.minX + fraction.x * resized.width, anchor.x, accuracy: 0.0001)
                XCTAssertEqual(resized.minY + fraction.y * resized.height, anchor.y, accuracy: 0.0001)
            }
        }
    }

    func testPinnedZoomRotationAndToolbarGeometry() {
        let visible = CGRect(x: 0, y: 0, width: 1000, height: 800)
        let start = CGRect(x: 100, y: 100, width: 200, height: 100)
        let anchor = CGPoint(x: 150, y: 125)
        let zoomed = PinnedImageGeometry.zoomedFrame(from: start, size: CGSize(width: 400, height: 200), anchor: anchor, in: visible)
        XCTAssertEqual(CGPoint(x: zoomed.minX + zoomed.width * 0.25, y: zoomed.minY + zoomed.height * 0.25), anchor)
        for edgeAnchor in [CGPoint(x: 0, y: 400), CGPoint(x: 1000, y: 400),
                           CGPoint(x: 500, y: 0), CGPoint(x: 500, y: 800)] {
            let bounded = PinnedImageGeometry.zoomedFrame(from: start, size: CGSize(width: 1600, height: 1200),
                                                          anchor: edgeAnchor, in: visible)
            XCTAssertTrue(visible.contains(bounded))
        }
        XCTAssertEqual(PinnedImageGeometry.rotatedSize(CGSize(width: 200, height: 100), quarterTurns: 1), CGSize(width: 100, height: 200))
        XCTAssertEqual(PinnedImageGeometry.rotatedSize(CGSize(width: 200, height: 100), quarterTurns: 2), CGSize(width: 200, height: 100))
        XCTAssertEqual(PinnedImageGeometry.rotatedSize(CGSize(width: 200, height: 100), quarterTurns: -1), CGSize(width: 100, height: 200))
        XCTAssertEqual(PinnedImageGeometry.rotatedSize(CGSize(width: 200, height: 100), quarterTurns: 5), CGSize(width: 100, height: 200))
        XCTAssertEqual(PinnedImageGeometry.centeredFrame(size: CGSize(width: 200, height: 100), at: CGPoint(x: 200, y: 200), in: visible).midX, 200)
        XCTAssertEqual(PinnedImageGeometry.centeredFrame(size: CGSize(width: 200, height: 100), at: CGPoint(x: 200, y: 200), in: visible).midY, 200)
        let fittedCenter = PinnedImageGeometry.centeredFrame(size: CGSize(width: 1600, height: 1200),
                                                              at: CGPoint(x: 500, y: 400), in: visible)
        XCTAssertTrue(visible.contains(fittedCenter))
        XCTAssertEqual(fittedCenter.midX, 500)
        XCTAssertEqual(fittedCenter.midY, 400)

        XCTAssertEqual(PinnedImageGeometry.toolbarTier(for: CGSize(width: 500, height: 87)), .none)
        XCTAssertEqual(PinnedImageGeometry.toolbarTier(for: CGSize(width: 83, height: 100)), .none)
        XCTAssertEqual(PinnedImageGeometry.toolbarTier(for: CGSize(width: 84, height: 88)), .minimal)
        XCTAssertEqual(PinnedImageGeometry.toolbarTier(for: CGSize(width: 175, height: 88)), .compact)
        XCTAssertEqual(PinnedImageGeometry.toolbarTier(for: CGSize(width: 290, height: 88)), .full)
        for (width, boundsWidth) in [(64.0, 84.0), (144.0, 175.0), (258.0, 290.0)] {
            let bounds = CGRect(x: 20, y: 30, width: boundsWidth, height: 100)
            let toolbar = PinnedImageGeometry.toolbarFrame(in: bounds)
            XCTAssertEqual(toolbar.width, width)
            XCTAssertEqual(toolbar.height, 32)
            XCTAssertEqual(toolbar.midX, bounds.midX)
            XCTAssertEqual(toolbar.minY - bounds.minY, 9)
            XCTAssertTrue(bounds.contains(toolbar))
        }
        XCTAssertEqual(PinnedImageGeometry.toolbarFrame(in: CGRect(x: 0, y: 0, width: 80, height: 87)), .zero)
        XCTAssertEqual(PinnedImageGeometry.closeFrame(in: CGRect(x: 10, y: 20, width: 100, height: 80)).size, CGSize(width: 22, height: 22))
        XCTAssertEqual(PinnedImageGeometry.closeFrame(in: CGRect(x: 0, y: 0, width: 8, height: 6)).size, CGSize(width: 6, height: 6))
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

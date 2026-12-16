import XCTest
import AppKit
@testable import MyShotCore

final class ScrollStitcherTests: XCTestCase {
    @MainActor
    func testScrollCaptureWindowsDisableReleaseWhenClosed() async {
        _ = NSApplication.shared

        autoreleasepool {
            let region = CGRect(x: 100, y: 100, width: 300, height: 200)
            let screen = CGRect(x: 0, y: 0, width: 800, height: 600)
            let previewFrame = CGRect(x: 410, y: 100, width: 160, height: 200)
            var windows: [NSWindow] = [
                ScrollFrameOverlayWindow(region: region),
                ScrollControlBarWindow(region: region, screenFrame: screen),
                ScrollPreviewWindow(frame: previewFrame)
            ]

            for window in windows {
                XCTAssertFalse(window.isReleasedWhenClosed, "\(type(of: window)) must disable release on close")
                window.orderOut(nil)
                window.close()
            }
            windows.removeAll()
        }
    }

    func testScrollCaptureGeometry() throws {
        let region = CGRect(x: 100, y: 100, width: 300, height: 200)
        let border = ScrollCaptureGeometry.borderWindowFrame(for: region)
        XCTAssertLessThan(border.minX, region.minX); XCTAssertLessThan(border.minY, region.minY)
        XCTAssertGreaterThan(border.maxX, region.maxX); XCTAssertGreaterThan(border.maxY, region.maxY)

        let bar = CGSize(width: 200, height: 40)
        let screen = CGRect(x: 0, y: 0, width: 800, height: 600)
        let below = ScrollCaptureGeometry.controlBarFrame(for: region, barSize: bar, in: screen)
        XCTAssertLessThan(below.maxY, region.minY)
        let topRegion = CGRect(x: 100, y: 500, width: 300, height: 70)
        let above = ScrollCaptureGeometry.controlBarFrame(for: topRegion, barSize: bar, in: screen)
        XCTAssertLessThan(above.maxY, topRegion.minY)
        let crowded = CGRect(x: 100, y: 30, width: 300, height: 540)
        let inside = ScrollCaptureGeometry.controlBarFrame(for: crowded, barSize: bar, in: screen)
        XCTAssertTrue(crowded.contains(inside))

        let control = CGRect(x: 200, y: 20, width: 200, height: 40)
        let right = try! XCTUnwrap(ScrollCaptureGeometry.previewFrame(for: region, controlBarFrame: control, in: screen))
        XCTAssertEqual(right.minX, region.maxX + 10)
        let horizontalOnlyControl = CGRect(x: right.maxX + 5, y: right.minY, width: 20, height: right.height)
        let horizontallyClear = try XCTUnwrap(ScrollCaptureGeometry.previewFrame(for: region,
                                                                                 controlBarFrame: horizontalOnlyControl,
                                                                                 in: screen))
        XCTAssertEqual(horizontallyClear.minY, right.minY)
        let rightBlockedRegion = CGRect(x: 650, y: 200, width: 100, height: 180)
        let left = try! XCTUnwrap(ScrollCaptureGeometry.previewFrame(for: rightBlockedRegion, controlBarFrame: .zero, in: screen))
        XCTAssertLessThan(left.maxX, rightBlockedRegion.minX)
        let blockedRegion = CGRect(x: 100, y: 200, width: 300, height: 180)
        let overlappingBar = CGRect(x: 400, y: 230, width: 50, height: 40)
        let aboveBar = try XCTUnwrap(ScrollCaptureGeometry.previewFrame(for: blockedRegion,
                                                                        controlBarFrame: overlappingBar,
                                                                        in: screen))
        XCTAssertGreaterThanOrEqual(aboveBar.minY, overlappingBar.maxY + 10)
        let lowerScreen = CGRect(x: 0, y: 0, width: 800, height: 400)
        let lowerRegion = CGRect(x: 100, y: 200, width: 300, height: 180)
        let upperBlocked = CGRect(x: 400, y: 250, width: 50, height: 40)
        let belowBar = try XCTUnwrap(ScrollCaptureGeometry.previewFrame(for: lowerRegion,
                                                                         controlBarFrame: upperBlocked,
                                                                         in: lowerScreen))
        XCTAssertLessThanOrEqual(belowBar.maxY, upperBlocked.minY - 10)
        let noRoom = CGRect(x: 145, y: 200, width: 210, height: 180)
        XCTAssertNil(ScrollCaptureGeometry.previewFrame(for: noRoom, controlBarFrame: .zero, in: CGRect(x: 0, y: 0, width: 500, height: 400)))
    }

    func testScrollsWithSmallMediumAndLargeSteps() throws {
        let full = texture(width: 32, height: 260)
        let stitcher = ScrollStitcher()
        let offsets = [0, 6, 30, 75]
        for (index, offset) in offsets.enumerated() {
            let result = stitcher.append(frame(full, offset: offset, height: 80))
            XCTAssertEqual(result, index == 0 ? .started : .stitched)
        }
        XCTAssertEqual(stitcher.totalPixelHeight, 155)
        try assertEqual(stitcher.composeImage(), crop(full, y: 0, height: 155))
    }

    func testStickyHeaderAndFooterAndIndividuallyFixedBars() throws {
        for (header, footer) in [(12, 10), (12, 0), (0, 10)] {
            let full = texture(width: 32, height: 260)
            let stitcher = ScrollStitcher()
            let offsets = [0, 8, 25, 50]
            for (index, offset) in offsets.enumerated() {
                XCTAssertEqual(stitcher.append(stickyFrame(full, offset: offset, height: 80,
                                                           header: header, footer: footer)),
                               index == 0 ? .started : .stitched)
            }
            XCTAssertEqual(stitcher.topFixedHeight, header)
            XCTAssertEqual(stitcher.bottomFixedHeight, footer)
            let expectedHeight = 80 + 50
            XCTAssertEqual(stitcher.totalPixelHeight, expectedHeight)
            let expected = expectedSticky(full, offset: 50, height: expectedHeight, header: header, footer: footer)
            try assertEqual(stitcher.composeImage(), expected)
            let preview = try XCTUnwrap(stitcher.previewImage)
            let expectedPixels = NSBitmapImageRep(cgImage: expected)
            let previewPixels = NSBitmapImageRep(cgImage: preview)
            XCTAssertEqual(color(previewPixels, x: 16, y: 0), color(expectedPixels, x: 16, y: 0))
            XCTAssertEqual(color(previewPixels, x: 16, y: preview.height - 1),
                           color(expectedPixels, x: 16, y: expected.height - 1))
        }
    }

    func testUnchangedRollbackRecoveryAndFastScrollRecovery() throws {
        let full = texture(width: 32, height: 300)
        let stitcher = ScrollStitcher()
        XCTAssertEqual(stitcher.append(frame(full, offset: 0, height: 80)), .started)
        XCTAssertEqual(stitcher.append(frame(full, offset: 0, height: 80)), .unchanged)
        XCTAssertEqual(stitcher.append(frame(full, offset: 12, height: 80)), .stitched)
        let heightBeforeRollback = stitcher.totalPixelHeight
        XCTAssertEqual(stitcher.append(frame(full, offset: 6, height: 80)), .rolledBack)
        XCTAssertEqual(stitcher.totalPixelHeight, heightBeforeRollback)
        XCTAssertEqual(stitcher.append(frame(full, offset: 25, height: 80)), .stitched)
        try assertEqual(stitcher.composeImage(), crop(full, y: 0, height: 105))

        let fast = ScrollStitcher()
        XCTAssertEqual(fast.append(frame(full, offset: 0, height: 80)), .started)
        let saved = try XCTUnwrap(fast.composeImage())
        XCTAssertEqual(fast.append(frame(full, offset: 140, height: 80)), .tooFast)
        XCTAssertEqual(fast.totalPixelHeight, 80)
        try assertEqual(fast.composeImage(), saved)
        XCTAssertEqual(fast.append(frame(full, offset: 20, height: 80)), .stitched)
        XCTAssertEqual(fast.totalPixelHeight, 100)
    }

    func testMaximumHeightIsClippedExactly() throws {
        let full = texture(width: 32, height: 300)
        let stitcher = ScrollStitcher(maxPixelHeight: 95)
        XCTAssertEqual(stitcher.append(frame(full, offset: 0, height: 80)), .started)
        XCTAssertEqual(stitcher.append(frame(full, offset: 30, height: 80)), .reachedLimit)
        XCTAssertEqual(stitcher.totalPixelHeight, 95)
        XCTAssertEqual(stitcher.composeImage()?.height, 95)
    }

    func testFinalizeOrientationCornersShadowAndPNG() throws {
        let image = texture(width: 40, height: 30)
        let plain = try ExportService.finalize(image: image, scaleX: 1, scaleY: 1, radius: 0, shadow: false)
        let sourcePixels = NSBitmapImageRep(cgImage: image)
        let plainPixels = NSBitmapImageRep(cgImage: plain)
        XCTAssertEqual(color(plainPixels, x: 20, y: 0), color(sourcePixels, x: 20, y: 0))
        XCTAssertEqual(color(plainPixels, x: 20, y: 29), color(sourcePixels, x: 20, y: 29))

        let rounded = try ExportService.finalize(image: image, scaleX: 1, scaleY: 1, radius: 8, shadow: false)
        XCTAssertLessThan(NSBitmapImageRep(cgImage: rounded).colorAt(x: 0, y: 0)!.alphaComponent, 0.05)
        let shadow = try ExportService.finalize(image: image, scaleX: 1, scaleY: 1, radius: 6, shadow: true)
        XCTAssertEqual(shadow.width, 88)
        XCTAssertEqual(shadow.height, 78)
        XCTAssertGreaterThan(NSBitmapImageRep(cgImage: shadow).colorAt(x: 14, y: 39)!.alphaComponent, 0)
        XCTAssertFalse(try ExportService.pngData(for: shadow).isEmpty)
    }

    private func texture(width: Int, height: Int) -> CGImage {
        let context = AnnotationRenderer.bitmap(width: width, height: height)!
        for y in 0..<height {
            for x in 0..<width {
                var value = UInt64(x &* 0x9E3779B9) ^ UInt64(y &* 0x85EBCA6B)
                value ^= value >> 16
                value = value &* 0x7FEB352D
                value ^= value >> 15
                let red = CGFloat(value & 255) / 255
                let green = CGFloat((value >> 8) & 255) / 255
                let blue = CGFloat((value >> 16) & 255) / 255
                context.setFillColor(red: red, green: green, blue: blue, alpha: 1)
                context.fill(CGRect(x: x, y: height - y - 1, width: 1, height: 1))
            }
        }
        return context.makeImage()!
    }

    private func frame(_ image: CGImage, offset: Int, height: Int) -> CGImage {
        image.cropping(to: CGRect(x: 0, y: offset, width: image.width, height: height))!
    }

    private func stickyFrame(_ image: CGImage, offset: Int, height: Int, header: Int, footer: Int) -> CGImage {
        let context = AnnotationRenderer.bitmap(width: image.width, height: height)!
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        if header > 0 {
            let crop = image.cropping(to: CGRect(x: 0, y: 0, width: image.width, height: header))!
            AnnotationRenderer.drawImage(crop, in: CGRect(x: 0, y: 0, width: image.width, height: header), context: context)
        }
        let movingHeight = height - header - footer
        let moving = image.cropping(to: CGRect(x: 0, y: offset + header, width: image.width, height: movingHeight))!
        AnnotationRenderer.drawImage(moving, in: CGRect(x: 0, y: header, width: image.width, height: movingHeight), context: context)
        if footer > 0 {
            let crop = image.cropping(to: CGRect(x: 0, y: image.height - footer, width: image.width, height: footer))!
            AnnotationRenderer.drawImage(crop, in: CGRect(x: 0, y: height - footer, width: image.width, height: footer), context: context)
        }
        return context.makeImage()!
    }

    private func expectedSticky(_ image: CGImage, offset: Int, height: Int, header: Int, footer: Int) -> CGImage {
        let context = AnnotationRenderer.bitmap(width: image.width, height: height)!
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        var y = 0
        if header > 0 {
            let top = image.cropping(to: CGRect(x: 0, y: 0, width: image.width, height: header))!
            AnnotationRenderer.drawImage(top, in: CGRect(x: 0, y: y, width: image.width, height: header), context: context)
            y += header
        }
        let movingHeight = height - header - footer
        let moving = image.cropping(to: CGRect(x: 0, y: header, width: image.width, height: movingHeight))!
        AnnotationRenderer.drawImage(moving, in: CGRect(x: 0, y: y, width: image.width, height: movingHeight), context: context)
        y += movingHeight
        if footer > 0 {
            let bottom = image.cropping(to: CGRect(x: 0, y: image.height - footer, width: image.width, height: footer))!
            AnnotationRenderer.drawImage(bottom, in: CGRect(x: 0, y: y, width: image.width, height: footer), context: context)
        }
        return context.makeImage()!
    }

    private func crop(_ image: CGImage, y: Int, height: Int) -> CGImage {
        image.cropping(to: CGRect(x: 0, y: y, width: image.width, height: height))!
    }

    private func assertEqual(_ actual: CGImage?, _ expected: CGImage, file: StaticString = #filePath, line: UInt = #line) throws {
        let actual = try XCTUnwrap(actual, file: file, line: line)
        XCTAssertEqual(actual.width, expected.width, file: file, line: line)
        XCTAssertEqual(actual.height, expected.height, file: file, line: line)
        let a = NSBitmapImageRep(cgImage: actual)
        let b = NSBitmapImageRep(cgImage: expected)
        for y in 0..<actual.height {
            for x in 0..<actual.width {
                guard color(a, x: x, y: y) == color(b, x: x, y: y) else {
                    XCTFail("Pixel (\(x), \(y)) differs", file: file, line: line)
                    return
                }
            }
        }
    }

    private func color(_ image: NSBitmapImageRep, x: Int, y: Int) -> [Int] {
        let color = image.colorAt(x: x, y: y)!.usingColorSpace(.deviceRGB)!
        return [color.redComponent, color.greenComponent, color.blueComponent, color.alphaComponent].map { Int(($0 * 255).rounded()) }
    }
}

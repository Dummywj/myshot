import AppKit

enum ScrollStitchResult: Equatable {
    case started, stitched, unchanged, rolledBack, tooFast, reachedLimit
}

private struct FrameSignature {
    let width: Int
    let height: Int
    let sampleWidth: Int
    let rows: [UInt8]

    init?(image: CGImage) {
        width = image.width
        height = image.height
        sampleWidth = min(image.width, 128)
        guard let context = AnnotationRenderer.bitmap(width: sampleWidth, height: height),
              let bytes = context.data else { return nil }
        context.interpolationQuality = .none
        context.draw(image, in: CGRect(x: 0, y: 0, width: sampleWidth, height: height))
        let stride = context.bytesPerRow
        var compact = [UInt8](repeating: 0, count: height * sampleWidth * 3)
        for y in 0..<height {
            for x in 0..<sampleWidth {
                let source = bytes.advanced(by: y * stride + x * 4).assumingMemoryBound(to: UInt8.self)
                let destination = (y * sampleWidth + x) * 3
                compact[destination] = source[0]
                compact[destination + 1] = source[1]
                compact[destination + 2] = source[2]
            }
        }
        rows = compact
    }

    func rowDifference(_ other: FrameSignature, y: Int) -> Double {
        rowDifference(other, y: y, otherY: y)
    }

    func rowDifference(_ other: FrameSignature, y: Int, otherY: Int) -> Double {
        var sum = 0
        for index in 0..<(sampleWidth * 3) {
            sum += abs(Int(rows[y * sampleWidth * 3 + index]) - Int(other.rows[otherY * sampleWidth * 3 + index]))
        }
        return Double(sum) / Double(sampleWidth * 3 * 255)
    }

    func sampledRowDifference(_ other: FrameSignature, y: Int, otherY: Int, columnStep: Int) -> Double {
        var sum = 0
        var samples = 0
        for x in stride(from: 0, to: sampleWidth, by: columnStep) {
            let index = x * 3
            let a = y * sampleWidth * 3 + index
            let b = otherY * sampleWidth * 3 + index
            sum += abs(Int(rows[a]) - Int(other.rows[b]))
            sum += abs(Int(rows[a + 1]) - Int(other.rows[b + 1]))
            sum += abs(Int(rows[a + 2]) - Int(other.rows[b + 2]))
            samples += 3
        }
        return Double(sum) / Double(samples * 255)
    }
}

final class ScrollStitcher {
    private(set) var width = 0
    private(set) var topFixedHeight = 0
    private(set) var bottomFixedHeight = 0
    private(set) var totalPixelHeight = 0
    private(set) var previewImage: CGImage?
    private(set) var scrollingStrips: [CGImage] = []
    private var maxPixelHeight: Int
    private var first: CGImage?
    private var baseline: CGImage?
    private var baselineSignature: FrameSignature?
    private var hasCommittedFirstScroll = false
    private var previewTop: CGImage?
    private var previewStrips: [CGImage] = []
    private var previewBottom: CGImage?

    init(maxPixelHeight: Int = 25_000) { self.maxPixelHeight = maxPixelHeight }

    func reset(maxPixelHeight: Int? = nil) {
        if let maxPixelHeight { self.maxPixelHeight = maxPixelHeight }
        width = 0
        topFixedHeight = 0
        bottomFixedHeight = 0
        totalPixelHeight = 0
        previewImage = nil
        scrollingStrips.removeAll()
        previewTop = nil
        previewStrips.removeAll()
        previewBottom = nil
        first = nil
        baseline = nil
        baselineSignature = nil
        hasCommittedFirstScroll = false
    }

    func append(_ frame: CGImage) -> ScrollStitchResult {
        guard let signature = FrameSignature(image: frame) else { return .tooFast }
        guard let baseline, let baselineSignature else {
            self.baseline = frame
            self.baselineSignature = signature
            first = frame
            width = frame.width
            totalPixelHeight = frame.height
            scrollingStrips = [frame]
            appendPreview(frame)
            return .started
        }
        guard frame.width == width, frame.height == baseline.height else { return .tooFast }
        if totalPixelHeight >= maxPixelHeight { return .reachedLimit }
        let height = frame.height
        let fixedTop = min(fixedRows(baselineSignature, signature, fromTop: true), height / 3)
        let fixedBottom = min(fixedRows(baselineSignature, signature, fromTop: false), height / 3)
        let bandTop = hasCommittedFirstScroll ? topFixedHeight : fixedTop
        let bandBottom = height - (hasCommittedFirstScroll ? bottomFixedHeight : fixedBottom)
        let bandHeight = bandBottom - bandTop
        guard bandHeight >= max(24, height / 4) else { return .unchanged }

        var sumRowDiff = 0.0
        var maxRowDiff = 0.0
        for y in bandTop..<bandBottom {
            let rowDiff = baselineSignature.rowDifference(signature, y: y)
            sumRowDiff += rowDiff
            maxRowDiff = max(maxRowDiff, rowDiff)
        }
        if sumRowDiff / Double(bandHeight) < 0.004 && maxRowDiff < 0.035 { return .unchanged }

        let minOverlap = max(24, bandHeight / 5)
        let maxShift = bandHeight - minOverlap
        let minShift = 2
        guard maxShift >= minShift else { return .tooFast }
        var positive = (shift: 0, score: Double.greatestFiniteMagnitude)
        var negative = (shift: 0, score: Double.greatestFiniteMagnitude)
        let rowStep = max(1, bandHeight / 32)
        let colStep = max(1, signature.sampleWidth / 32)
        for shift in minShift...maxShift {
            let candidateScore = score(baselineSignature, signature, aStart: bandTop + shift, bStart: bandTop,
                                       rows: bandHeight - shift, rowStep: rowStep, colStep: colStep)
            if candidateScore < positive.score { positive = (shift, candidateScore) }
            let reverseScore = score(baselineSignature, signature, aStart: bandTop, bStart: bandTop + shift,
                                     rows: bandHeight - shift, rowStep: rowStep, colStep: colStep)
            if reverseScore < negative.score { negative = (shift, reverseScore) }
        }
        positive = refine(positive, baselineSignature, signature, bandTop: bandTop, bandHeight: bandHeight, forward: true)
        negative = refine(negative, baselineSignature, signature, bandTop: bandTop, bandHeight: bandHeight, forward: false)
        if negative.score < 0.035 && negative.score < positive.score { return .rolledBack }
        guard positive.shift > 0, positive.score < 0.035 else { return .tooFast }
        let newHeight = min(positive.shift, maxPixelHeight - totalPixelHeight)
        guard let strip = frame.cropping(to: CGRect(x: 0, y: bandBottom - positive.shift, width: width,
                                                    height: newHeight)) else { return .tooFast }
        if !hasCommittedFirstScroll {
            guard let first, let initial = first.cropping(to: CGRect(x: 0, y: bandTop, width: width,
                                                                     height: bandHeight)) else { return .tooFast }
            topFixedHeight = fixedTop
            bottomFixedHeight = fixedBottom
            scrollingStrips[0] = initial
            previewStrips = makePreview(initial).map { [$0] } ?? []
            if topFixedHeight > 0,
               let top = first.cropping(to: CGRect(x: 0, y: 0, width: width, height: topFixedHeight)) {
                previewTop = makePreview(top)
            }
            hasCommittedFirstScroll = true
        }
        scrollingStrips.append(strip)
        if bottomFixedHeight > 0,
           let bottom = frame.cropping(to: CGRect(x: 0, y: bandBottom, width: width, height: bottomFixedHeight)) {
            previewBottom = makePreview(bottom)
        }
        appendPreview(strip)
        self.baseline = frame
        self.baselineSignature = signature
        totalPixelHeight += newHeight
        return totalPixelHeight >= maxPixelHeight ? .reachedLimit : .stitched
    }

    func composeImage() -> CGImage? {
        guard let first, let context = AnnotationRenderer.bitmap(width: width, height: totalPixelHeight,
                                                                 colorSpace: first.colorSpace) else { return nil }
        context.interpolationQuality = .none
        var y = totalPixelHeight
        if topFixedHeight > 0, let image = first.cropping(to: CGRect(x: 0, y: 0, width: width, height: topFixedHeight)) {
            y -= image.height
            context.draw(image, in: CGRect(x: 0, y: y, width: width, height: image.height))
        }
        for strip in scrollingStrips {
            y -= strip.height
            context.draw(strip, in: CGRect(x: 0, y: y, width: width, height: strip.height))
        }
        if bottomFixedHeight > 0, let baseline,
           let image = baseline.cropping(to: CGRect(x: 0, y: baseline.height - bottomFixedHeight,
                                                    width: width, height: bottomFixedHeight)) {
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: image.height))
        }
        return context.makeImage()
    }

    private func fixedRows(_ a: FrameSignature, _ b: FrameSignature, fromTop: Bool) -> Int {
        let limit = a.height / 3
        var count = 0
        while count < limit {
            let y = fromTop ? count : a.height - count - 1
            if a.rowDifference(b, y: y) >= 0.008 { break }
            count += 1
        }
        return count
    }

    private func score(_ a: FrameSignature, _ b: FrameSignature, aStart: Int, bStart: Int, rows: Int,
                       rowStep: Int = 1, colStep: Int = 1) -> Double {
        guard rows > 0 else { return 1 }
        var sum = 0.0
        var sampleCount = 0
        for row in stride(from: 0, to: rows, by: rowStep) {
            sum += a.sampledRowDifference(b, y: aStart + row, otherY: bStart + row, columnStep: colStep)
            sampleCount += 1
        }
        return sum / Double(sampleCount)
    }

    private func refine(_ candidate: (shift: Int, score: Double), _ a: FrameSignature, _ b: FrameSignature,
                        bandTop: Int, bandHeight: Int, forward: Bool) -> (shift: Int, score: Double) {
        guard candidate.shift > 0 else { return candidate }
        let minOverlap = max(24, bandHeight / 5)
        var best = (shift: 0, score: Double.greatestFiniteMagnitude)
        for shift in max(2, candidate.shift - 2)...min(bandHeight - minOverlap, candidate.shift + 2) {
            let aStart = forward ? bandTop + shift : bandTop
            let bStart = forward ? bandTop : bandTop + shift
            let result = score(a, b, aStart: aStart, bStart: bStart, rows: bandHeight - shift,
                               rowStep: 1, colStep: 1)
            if result < best.score { best = (shift, result) }
        }
        return best
    }

    private func makePreview(_ image: CGImage) -> CGImage? {
        let previewWidth = min(136, image.width)
        let previewHeight = max(1, Int((Double(image.height) * Double(previewWidth) / Double(image.width)).rounded()))
        guard let context = AnnotationRenderer.bitmap(width: previewWidth, height: previewHeight, colorSpace: image.colorSpace) else { return nil }
        context.interpolationQuality = .low
        context.draw(image, in: CGRect(x: 0, y: 0, width: previewWidth, height: previewHeight))
        return context.makeImage()
    }

    private func appendPreview(_ image: CGImage) {
        if let preview = makePreview(image) { previewStrips.append(preview) }
        rebuildPreview()
    }

    private func rebuildPreview() {
        let previewWidth = min(136, width)
        let fixedHeight = (previewTop?.height ?? 0) + (previewBottom?.height ?? 0)
        let height = previewStrips.reduce(fixedHeight) { $0 + $1.height }
        guard height > 0, let context = AnnotationRenderer.bitmap(width: previewWidth, height: height,
                                                                 colorSpace: first?.colorSpace) else { return }
        context.interpolationQuality = .none
        var y = height
        if let previewTop {
            y -= previewTop.height
            context.draw(previewTop, in: CGRect(x: 0, y: y, width: previewWidth, height: previewTop.height))
        }
        for strip in previewStrips {
            y -= strip.height
            context.draw(strip, in: CGRect(x: 0, y: y, width: previewWidth, height: strip.height))
        }
        if let previewBottom {
            context.draw(previewBottom, in: CGRect(x: 0, y: 0, width: previewWidth, height: previewBottom.height))
        }
        previewImage = context.makeImage()
    }
}

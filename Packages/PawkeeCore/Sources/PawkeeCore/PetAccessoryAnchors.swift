import CoreGraphics
import Foundation

/// Normalized anchor coordinates (0...1 within the sprite's rendered `drawRect`, top-left origin)
/// plus proportional head dimensions so Bow Tie, Party Hat, Sunglasses, and Royal Crown fit any pet pose.
public struct PetAccessoryAnchor: Equatable, Sendable {
    /// Center-top of the skull (between ears) where Party Hat & Royal Crown sit.
    public var headTop: CGPoint
    /// Eye-line center where Sunglasses sit.
    public var eyeCenter: CGPoint
    /// Throat / collar position where Bow Tie sits.
    public var neck: CGPoint
    /// Head width as a fraction of the sprite's rendered width.
    public var headWidthRatio: CGFloat
    /// Head height as a fraction of the sprite's rendered height.
    public var headHeightRatio: CGFloat

    public init(
        headTop: CGPoint,
        eyeCenter: CGPoint,
        neck: CGPoint,
        headWidthRatio: CGFloat,
        headHeightRatio: CGFloat
    ) {
        self.headTop = headTop
        self.eyeCenter = eyeCenter
        self.neck = neck
        self.headWidthRatio = headWidthRatio
        self.headHeightRatio = headHeightRatio
    }

    public static let mochi = PetAccessoryAnchor(
        headTop: CGPoint(x: 0.66, y: 0.25),
        eyeCenter: CGPoint(x: 0.68, y: 0.42),
        neck: CGPoint(x: 0.63, y: 0.62),
        headWidthRatio: 0.44,
        headHeightRatio: 0.39
    )

    public static let biscuit = PetAccessoryAnchor(
        headTop: CGPoint(x: 0.66, y: 0.23),
        eyeCenter: CGPoint(x: 0.69, y: 0.39),
        neck: CGPoint(x: 0.65, y: 0.61),
        headWidthRatio: 0.44,
        headHeightRatio: 0.38
    )

    public static let pip = PetAccessoryAnchor(
        headTop: CGPoint(x: 0.54, y: 0.26),
        eyeCenter: CGPoint(x: 0.61, y: 0.42),
        neck: CGPoint(x: 0.62, y: 0.61),
        headWidthRatio: 0.42,
        headHeightRatio: 0.40
    )

    public static let defaultSideProfile = PetAccessoryAnchor(
        headTop: CGPoint(x: 0.74, y: 0.14),
        eyeCenter: CGPoint(x: 0.78, y: 0.30),
        neck: CGPoint(x: 0.71, y: 0.48),
        headWidthRatio: 0.30,
        headHeightRatio: 0.36
    )

    public static let defaultPortrait = PetAccessoryAnchor(
        headTop: CGPoint(x: 0.50, y: 0.14),
        eyeCenter: CGPoint(x: 0.50, y: 0.32),
        neck: CGPoint(x: 0.50, y: 0.56),
        headWidthRatio: 0.44,
        headHeightRatio: 0.38
    )

    public static func builtIn(for profileID: UUID?) -> PetAccessoryAnchor {
        switch profileID {
        case PetProfile.builtInBiscuitID:
            return .biscuit
        case PetProfile.builtInPipID:
            return .pip
        default:
            return .mochi
        }
    }
}

/// Optional per-pet fine-tuning offset for accessories (persisted in `PetCareState`).
public struct AccessoryFitOffset: Codable, Equatable, Sendable {
    /// Horizontal nudge in fraction of petSize (-0.35...0.35).
    public var offsetX: Double
    /// Vertical nudge in fraction of petSize (-0.35...0.35).
    public var offsetY: Double
    /// Scale multiplier (0.55...1.60, default 1.0).
    public var scale: Double

    public static let zero = AccessoryFitOffset(offsetX: 0, offsetY: 0, scale: 1.0)

    public init(offsetX: Double = 0, offsetY: Double = 0, scale: Double = 1.0) {
        self.offsetX = Self.clamp(offsetX, min: -0.35, max: 0.35)
        self.offsetY = Self.clamp(offsetY, min: -0.35, max: 0.35)
        self.scale = Self.clamp(scale, min: 0.55, max: 1.60)
    }

    public var isDefault: Bool {
        abs(offsetX) < 0.001 && abs(offsetY) < 0.001 && abs(scale - 1.0) < 0.001
    }

    public mutating func sanitize() {
        offsetX = Self.clamp(offsetX, min: -0.35, max: 0.35)
        offsetY = Self.clamp(offsetY, min: -0.35, max: 0.35)
        scale = Self.clamp(scale, min: 0.55, max: 1.60)
    }

    private static func clamp(_ value: Double, min minVal: Double, max maxVal: Double) -> Double {
        guard value.isFinite else { return minVal <= 1.0 && maxVal >= 1.0 ? 1.0 : 0.0 }
        return Swift.min(maxVal, Swift.max(minVal, value))
    }
}

/// Deterministic, offline, sub-millisecond alpha-silhouette analyzer that locates a custom pet's
/// head top, eye line, and neck/collar directly from each trimmed pose `CGImage`.
public enum PetAccessoryAnchors {
    public static func detect(
        in image: CGImage,
        isSideProfileFacingRight: Bool,
        pose: PetPose? = nil
    ) -> PetAccessoryAnchor {
        let origW = image.width
        let origH = image.height
        guard origW >= 4, origH >= 4 else {
            return isSideProfileFacingRight ? .defaultSideProfile : .defaultPortrait
        }

        // Downsample to a compact grid (max 64px on the long edge) for instant analysis.
        let maxGrid: CGFloat = 64
        let scale = min(1.0, maxGrid / CGFloat(max(origW, origH)))
        let sw = max(8, Int((CGFloat(origW) * scale).rounded()))
        let sh = max(8, Int((CGFloat(origH) * scale).rounded()))

        let bytesPerRow = sw * 4
        var pixels = [UInt8](repeating: 0, count: sh * bytesPerRow)
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                  data: &pixels,
                  width: sw,
                  height: sh,
                  bitsPerComponent: 8,
                  bytesPerRow: bytesPerRow,
                  space: colorSpace,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              )
        else {
            return isSideProfileFacingRight ? .defaultSideProfile : .defaultPortrait
        }

        ctx.interpolationQuality = .low
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: sw, height: sh))

        // Build row/column opacity mask (row 0 = top of image, row sh-1 = bottom).
        var opaque = [Bool](repeating: false, count: sw * sh)
        var opaqueCount = 0
        for y in 0..<sh {
            let rowByte = y * bytesPerRow
            let rowIdx = y * sw
            for x in 0..<sw {
                if pixels[rowByte + x * 4 + 3] > 24 {
                    opaque[rowIdx + x] = true
                    opaqueCount += 1
                }
            }
        }

        // Guard against fully transparent or completely opaque un-cutout rectangles
        let totalPixels = sw * sh
        guard opaqueCount > 4 else {
            return isSideProfileFacingRight ? .defaultSideProfile : .defaultPortrait
        }
        if Double(opaqueCount) / Double(totalPixels) > 0.96 {
            return isSideProfileFacingRight ? .defaultSideProfile : .defaultPortrait
        }

        if isSideProfileFacingRight {
            return detectSideProfile(opaque: opaque, sw: sw, sh: sh, pose: pose)
        } else {
            return detectGeneralPortrait(opaque: opaque, sw: sw, sh: sh)
        }
    }

    private static func detectSideProfile(
        opaque: [Bool],
        sw: Int,
        sh: Int,
        pose: PetPose?
    ) -> PetAccessoryAnchor {
        let aspect = CGFloat(sw) / CGFloat(max(1, sh))

        // Tall sitting / vertical poses often have a centered head; avoid chopping off the left cheek.
        if (pose == .idle || pose == .idle2 || pose == .happy || pose == .love || pose == .groom || pose == .climb || pose == .dragged),
           aspect < 1.05 {
            let portrait = detectGeneralPortrait(opaque: opaque, sw: sw, sh: sh)
            if portrait.headTop.x >= 0.34 && portrait.headTop.x <= 0.66 {
                return portrait
            }
        }

        // For right-facing side-profile sprites, the head is on the right half while a raised tail
        // may reach the top on the left half. Choose a pose-aware horizontal search boundary.
        let searchMinXFraction: CGFloat
        switch pose {
        case .petted, .stretch:
            // Eating & front-bow stretch lower the head toward the ground on the far right, below the arched back/rump.
            searchMinXFraction = 0.60
        case .sleeping:
            // Curled-up sleeping cat rests its head toward the right half.
            searchMinXFraction = 0.50
        case .idle, .idle2, .groom, .love:
            searchMinXFraction = aspect < 1.15 ? 0.34 : 0.48
        case .climb, .dragged:
            // Vertical climbing/dangling poses keep the head near the top center-right.
            searchMinXFraction = aspect < 1.15 ? 0.30 : 0.48
        default:
            // Walking, running, jumping, pouncing, happy: head is cleanly on the right side.
            searchMinXFraction = aspect < 1.10 ? 0.38 : 0.52
        }

        let searchMinX = max(0, min(sw - 3, Int(CGFloat(sw) * searchMinXFraction)))

        // 1. Find the topmost opaque row in the head search region.
        var headTopRow = -1
        outerTop: for y in 0..<sh {
            let rowIdx = y * sw
            for x in searchMinX..<sw {
                if opaque[rowIdx + x] {
                    headTopRow = y
                    break outerTop
                }
            }
        }
        if headTopRow < 0 {
            return .defaultSideProfile
        }

        // 2. Initial vertical band estimate for scanning the head region.
        let initialBandFraction: CGFloat
        switch pose {
        case .sleeping:
            initialBandFraction = 0.54
        case .petted, .stretch:
            initialBandFraction = 0.44
        default:
            initialBandFraction = aspect > 1.35 ? 0.44 : 0.38
        }
        let scanBandH = max(5, Int((CGFloat(sh) * initialBandFraction).rounded()))
        let scanBottomRow = min(sh - 1, headTopRow + scanBandH)

        // 3. Extract contiguous horizontal segments per row inside searchMinX..<sw.
        //    Picking the widest/main right-side segment ignores thin gaps from arched backs or outstretched paws.
        struct RowSpan {
            let y: Int
            let minX: Int
            let maxX: Int
            let count: Int
        }
        var spans: [RowSpan] = []
        for y in headTopRow...scanBottomRow {
            let rowIdx = y * sw
            var segments: [(minX: Int, maxX: Int, count: Int)] = []
            var x = searchMinX
            while x < sw {
                if opaque[rowIdx + x] {
                    let start = x
                    while x < sw && opaque[rowIdx + x] { x += 1 }
                    let end = x - 1
                    segments.append((start, end, end - start + 1))
                } else {
                    x += 1
                }
            }
            if let chosen = selectHeadSegment(from: segments) {
                spans.append(RowSpan(y: y, minX: chosen.minX, maxX: chosen.maxX, count: chosen.count))
            }
        }
        guard !spans.isEmpty else {
            return .defaultSideProfile
        }

        // 4. Locate skull top (below pointed ear tips) using upper-half rows so torso width doesn't skew the threshold.
        let upperLimitY = headTopRow + max(3, Int((CGFloat(scanBandH) * 0.52).rounded()))
        let upperSpans = spans.filter { $0.y <= upperLimitY }
        let upperMaxCount = (upperSpans.isEmpty ? spans : upperSpans).map(\.count).max() ?? 1
        let solidThreshold = max(2, Int(Double(upperMaxCount) * 0.55))
        var skullTopRow = headTopRow
        for s in spans {
            if s.count >= solidThreshold {
                skullTopRow = s.y
                break
            }
        }
        let maxEarDrop = max(1, Int((CGFloat(scanBandH) * 0.30).rounded()))
        skullTopRow = min(skullTopRow, headTopRow + maxEarDrop)

        // 5. Detect where the head merges leftward into the back/shoulders so torso pixels never drag headLeftPx backward.
        let skullSpans = spans.filter { $0.y >= skullTopRow }
        let seedCount = min(3, skullSpans.count)
        let seedMinX: Int = seedCount > 0
            ? skullSpans.prefix(seedCount).map(\.minX).sorted()[seedCount / 2]
            : searchMinX
        let shoulderJumpThreshold = max(3, Int((CGFloat(sw) * 0.10).rounded()))

        let maxPureHeadY = min(scanBottomRow, skullTopRow + max(3, Int((CGFloat(scanBandH) * 0.52).rounded())))
        var pureHeadSpans: [RowSpan] = []
        for s in skullSpans where s.y <= maxPureHeadY {
            // Once past the top 2 skull rows, a sudden leftward jump toward searchMinX signals the back/shoulder merge.
            if pureHeadSpans.count >= 2 && (seedMinX - s.minX) >= shoulderJumpThreshold {
                break
            }
            pureHeadSpans.append(s)
        }
        if pureHeadSpans.isEmpty {
            pureHeadSpans = Array(skullSpans.prefix(max(1, min(4, skullSpans.count))))
        }

        // Use medians over the pure head rows for robust bounds resistant to single-pixel whiskers or paw tips.
        let sortedMins = pureHeadSpans.map(\.minX).sorted()
        let sortedMaxs = pureHeadSpans.map(\.maxX).sorted()
        let headLeftPx = CGFloat(sortedMins[sortedMins.count / 2])
        let medianMaxPx = CGFloat(sortedMaxs[sortedMaxs.count / 2])
        let p75MaxPx = CGFloat(sortedMaxs[min(sortedMaxs.count - 1, (sortedMaxs.count * 3) / 4)])
        let headRightPx = max(medianMaxPx, p75MaxPx)

        let rawHeadW = max(CGFloat(sw) * 0.20, headRightPx - headLeftPx + 1)
        let headCenterX = (headLeftPx + headRightPx + 1) * 0.5

        // Estimate true head vertical height from measured head width (heads are roughly circular) blended with scan band.
        let widthBasedHeadH = rawHeadW * 0.94
        let effectiveHeadH = min(
            CGFloat(sh) * 0.58,
            max(CGFloat(sh) * 0.24, widthBasedHeadH * 0.65 + CGFloat(scanBandH) * 0.35)
        )

        let fsw = CGFloat(sw)
        let fsh = CGFloat(sh)

        let headTopNormX = clamp01(headCenterX / fsw, min: 0.45, max: 0.90)
        let headTopNormY = clamp01((CGFloat(skullTopRow) + 0.5) / fsh, min: 0.04, max: 0.72)

        // Eyes sit slightly toward the front (right) of the head and ~34% down from skull top.
        let eyeNormX = clamp01((headLeftPx + rawHeadW * 0.62) / fsw, min: 0.48, max: 0.94)
        let eyeNormY = clamp01((CGFloat(skullTopRow) + effectiveHeadH * 0.34) / fsh, min: 0.12, max: 0.80)

        // Neck / collar sits right beneath the chin/throat where head meets chest.
        let neckNormX = clamp01((headLeftPx + rawHeadW * 0.50) / fsw, min: 0.42, max: 0.88)
        let neckNormY = clamp01((CGFloat(skullTopRow) + effectiveHeadH * 0.86) / fsh, min: 0.24, max: 0.88)

        let headWRatio = clamp01(rawHeadW / fsw, min: 0.22, max: 0.52)
        let headHRatio = clamp01(effectiveHeadH / fsh, min: 0.24, max: 0.58)

        return PetAccessoryAnchor(
            headTop: CGPoint(x: headTopNormX, y: headTopNormY),
            eyeCenter: CGPoint(x: eyeNormX, y: eyeNormY),
            neck: CGPoint(x: neckNormX, y: neckNormY),
            headWidthRatio: headWRatio,
            headHeightRatio: headHRatio
        )
    }

    private static func selectHeadSegment(
        from segments: [(minX: Int, maxX: Int, count: Int)]
    ) -> (minX: Int, maxX: Int, count: Int)? {
        guard !segments.isEmpty else { return nil }
        if segments.count == 1 { return segments[0] }
        // Prefer the rightmost substantial segment (at least 45% as wide as the widest segment) so a raised
        // back on the left is ignored while a tiny 1-2px outstretched paw/whisker on the far right doesn't win.
        let maxW = segments.map(\.count).max() ?? 1
        let substantial = segments.filter { $0.count >= max(2, Int(Double(maxW) * 0.45)) }
        return substantial.last ?? segments.max(by: { $0.count < $1.count })
    }

    private static func detectGeneralPortrait(
        opaque: [Bool],
        sw: Int,
        sh: Int
    ) -> PetAccessoryAnchor {
        // Scan the top 40% of the cutout to find the densest horizontal cluster (the head, ignoring thin tails).
        let upperRows = max(4, Int((CGFloat(sh) * 0.40).rounded()))
        var colMass = [Int](repeating: 0, count: sw)
        for y in 0..<upperRows {
            let rowIdx = y * sw
            for x in 0..<sw where opaque[rowIdx + x] {
                colMass[x] += 1
            }
        }

        let winW = max(4, Int((CGFloat(sw) * 0.34).rounded()))
        var bestStart = 0
        var bestSum = -1
        var runningSum = 0
        for x in 0..<sw {
            runningSum += colMass[x]
            if x >= winW {
                runningSum -= colMass[x - winW]
            }
            if x >= winW - 1 && runningSum > bestSum {
                bestSum = runningSum
                bestStart = x - winW + 1
            }
        }
        guard bestSum > 0 else { return .defaultPortrait }

        let clusterMinX = max(0, bestStart - winW / 4)
        let clusterMaxX = min(sw - 1, bestStart + winW + winW / 4)

        var headTopRow = -1
        outer: for y in 0..<sh {
            let rowIdx = y * sw
            for x in clusterMinX...clusterMaxX where opaque[rowIdx + x] {
                headTopRow = y
                break outer
            }
        }
        guard headTopRow >= 0 else { return .defaultPortrait }

        let headBandH = max(4, Int((CGFloat(sh) * 0.38).rounded()))
        let headBottomRow = min(sh - 1, headTopRow + headBandH)

        var maxRowCount = 0
        var rowSpans: [(y: Int, minX: Int, maxX: Int, count: Int)] = []
        for y in headTopRow...headBottomRow {
            let rowIdx = y * sw
            var rMin = sw
            var rMax = -1
            var count = 0
            for x in clusterMinX...clusterMaxX where opaque[rowIdx + x] {
                if x < rMin { rMin = x }
                if x > rMax { rMax = x }
                count += 1
            }
            if count > 0 {
                rowSpans.append((y, rMin, rMax, count))
                if count > maxRowCount { maxRowCount = count }
            }
        }
        guard !rowSpans.isEmpty, maxRowCount > 0 else { return .defaultPortrait }

        let solidThreshold = max(2, Int(Double(maxRowCount) * 0.50))
        var skullTopRow = headTopRow
        for s in rowSpans where s.count >= solidThreshold {
            skullTopRow = s.y
            break
        }
        skullTopRow = min(skullTopRow, headTopRow + max(1, Int((CGFloat(headBandH) * 0.30).rounded())))

        let upperEnd = min(headBottomRow, skullTopRow + max(2, Int((CGFloat(headBandH) * 0.55).rounded())))
        var leftSum: CGFloat = 0
        var rightSum: CGFloat = 0
        var wTotal: CGFloat = 0
        for s in rowSpans where s.y >= skullTopRow && s.y <= upperEnd {
            let w = CGFloat(s.count)
            leftSum += CGFloat(s.minX) * w
            rightSum += CGFloat(s.maxX) * w
            wTotal += w
        }

        let headLeftPx = wTotal > 0 ? (leftSum / wTotal) : CGFloat(clusterMinX)
        let headRightPx = wTotal > 0 ? (rightSum / wTotal) : CGFloat(clusterMaxX)
        let headCenterX = (headLeftPx + headRightPx + 1) * 0.5
        let headW = max(CGFloat(sw) * 0.24, headRightPx - headLeftPx + 1)

        let fsw = CGFloat(sw)
        let fsh = CGFloat(sh)
        let cx = clamp01(headCenterX / fsw, min: 0.18, max: 0.82)

        return PetAccessoryAnchor(
            headTop: CGPoint(x: cx, y: clamp01((CGFloat(skullTopRow) + 0.5) / fsh, min: 0.04, max: 0.65)),
            eyeCenter: CGPoint(x: cx, y: clamp01((CGFloat(skullTopRow) + CGFloat(headBandH) * 0.36) / fsh, min: 0.14, max: 0.75)),
            neck: CGPoint(x: cx, y: clamp01((CGFloat(skullTopRow) + CGFloat(headBandH) * 0.86) / fsh, min: 0.30, max: 0.88)),
            headWidthRatio: clamp01(headW / fsw, min: 0.24, max: 0.56),
            headHeightRatio: clamp01(CGFloat(headBandH) / fsh, min: 0.26, max: 0.54)
        )
    }

    private static func clamp01(_ value: CGFloat, min minVal: CGFloat, max maxVal: CGFloat) -> CGFloat {
        guard value.isFinite else { return (minVal + maxVal) * 0.5 }
        return Swift.min(maxVal, Swift.max(minVal, value))
    }
}

#!/usr/bin/env swift
import AppKit
import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

// Generates the native macOS DMG installer background for Aere Cue in Aere Browser's
// Scribble design language (warm dot-grid paper, New York Bold Italic title with
// cursor-red marker underline, wobbly landing zones aligned to Finder icon centers,
// hand-drawn curved arrow, and an awake & smiling vertical Cue peeking from bottom-left).
//
// Run from the `cue/` directory:
//     swift scripts/generate_dmg_bg.swift [output_dir]
//
// Outputs (in `build/` by default):
//     dmg-bg.png       — crisp Retina @2x PNG (1320 x 800 px) for preview & inspection
//     dmg-bg@1x.png    — standard @1x PNG (660 x 400 px)
//     dmg-bg.tiff      — multi-resolution HiDPI TIFF (72 DPI @1x + 144 DPI @2x) for Finder

enum Palette {
    static let paper: UInt32 = 0xF7F5EF
    static let card: UInt32 = 0xFFFDF8
    static let ink: UInt32 = 0x151515
    static let inkSecondary: UInt32 = 0x5B5953
    static let inkFaint: UInt32 = 0xBDB9AF
    static let accent: UInt32 = 0xC92A2A
    static let dots: UInt32 = 0xD9D5CB
}

let logicalWidth: CGFloat = 660
let logicalHeight: CGFloat = 400

// Exact Finder icon coordinates used by scripts/build_dmg.sh
let leftSlotCenter = CGPoint(x: 185, y: 215)
let rightSlotCenter = CGPoint(x: 475, y: 215)

let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

func cgColor(_ hex: UInt32, alpha: CGFloat = 1.0) -> CGColor {
    CGColor(
        srgbRed: CGFloat((hex >> 16) & 0xFF) / 255.0,
        green: CGFloat((hex >> 8) & 0xFF) / 255.0,
        blue: CGFloat(hex & 0xFF) / 255.0,
        alpha: alpha
    )
}

func nsColor(_ hex: UInt32, alpha: CGFloat = 1.0) -> NSColor {
    NSColor(
        srgbRed: CGFloat((hex >> 16) & 0xFF) / 255.0,
        green: CGFloat((hex >> 8) & 0xFF) / 255.0,
        blue: CGFloat(hex & 0xFF) / 255.0,
        alpha: alpha
    )
}

// MARK: - Deterministic Scribble Pen (matching CueTheme.CueScribblePen)

func fnvSeed(_ key: String) -> UInt64 {
    var hash: UInt64 = 14_695_981_039_346_656_037
    for byte in key.utf8 {
        hash ^= UInt64(byte)
        hash &*= 1_099_511_628_211
    }
    return hash
}

func hashUnit(_ i: Int64, seed: UInt64) -> CGFloat {
    var h = seed ^ UInt64(bitPattern: i) &* 0xBF58_476D_1CE4_E5B9
    h = (h ^ (h >> 30)) &* 0xBF58_476D_1CE4_E5B9
    h = (h ^ (h >> 27)) &* 0x94D0_49BB_1331_11EB
    h ^= (h >> 31)
    return CGFloat(h & 0xFFFF_FFFF) / CGFloat(0xFFFF_FFFF)
}

func valueNoise(_ x: CGFloat, seed: UInt64) -> CGFloat {
    let xi = floor(x)
    let t = x - xi
    let smooth = t * t * (3 - 2 * t)
    let a = hashUnit(Int64(xi), seed: seed)
    let b = hashUnit(Int64(xi) &+ 1, seed: seed)
    return (a + (b - a) * smooth) * 2 - 1
}

func scribbleNoise(_ x: CGFloat, seed: UInt64) -> CGFloat {
    let primary = valueNoise(x, seed: seed)
    let secondary = valueNoise(x * 2.7 + 17.3, seed: seed &+ 0x9E37_79B9_7F4A_7C15)
    return primary * 0.78 + secondary * 0.22
}

/// Builds a smooth hand-drawn wobbly path along a polyline or sampled curve.
func wobblyPath(points: [CGPoint], amplitude: CGFloat, frequency: CGFloat, seed: UInt64, closed: Bool = false) -> CGPath {
    guard points.count >= 2 else { return CGMutablePath() }
    var perturbed: [CGPoint] = []
    var dist: CGFloat = 0

    for i in 0..<points.count {
        let p = points[i]
        if i > 0 {
            dist += hypot(p.x - points[i - 1].x, p.y - points[i - 1].y)
        }
        let prev = i > 0 ? points[i - 1] : (closed ? points[points.count - 1] : points[i])
        let next = i + 1 < points.count ? points[i + 1] : (closed ? points[0] : points[i])
        let dx = next.x - prev.x
        let dy = next.y - prev.y
        let len = max(0.001, hypot(dx, dy))
        let nx = -dy / len
        let ny = dx / len

        // Taper wobble at open endpoints so strokes start/end cleanly
        let edgeFade: CGFloat
        if closed {
            edgeFade = 1.0
        } else {
            let t = CGFloat(i) / CGFloat(max(1, points.count - 1))
            edgeFade = sin(t * .pi)
        }
        let offset = scribbleNoise(dist * frequency, seed: seed) * amplitude * (0.25 + 0.75 * edgeFade)
        perturbed.append(CGPoint(x: p.x + nx * offset, y: p.y + ny * offset))
    }

    let path = CGMutablePath()
    path.move(to: perturbed[0])
    for i in 1..<perturbed.count {
        let prev = perturbed[i - 1]
        let curr = perturbed[i]
        let mid = CGPoint(x: (prev.x + curr.x) * 0.5, y: (prev.y + curr.y) * 0.5)
        path.addQuadCurve(to: mid, control: prev)
    }
    if let last = perturbed.last {
        path.addLine(to: last)
    }
    if closed {
        path.closeSubpath()
    }
    return path
}

func sampleLine(from a: CGPoint, to b: CGPoint, step: CGFloat = 6) -> [CGPoint] {
    let length = hypot(b.x - a.x, b.y - a.y)
    let count = max(2, Int(ceil(length / step)))
    return (0...count).map { i in
        let t = CGFloat(i) / CGFloat(count)
        return CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
    }
}

func sampleQuadBezier(from p0: CGPoint, control p1: CGPoint, to p2: CGPoint, steps: Int = 44) -> [CGPoint] {
    (0...steps).map { i in
        let t = CGFloat(i) / CGFloat(steps)
        let mt = 1 - t
        let x = mt * mt * p0.x + 2 * mt * t * p1.x + t * t * p2.x
        let y = mt * mt * p0.y + 2 * mt * t * p1.y + t * t * p2.y
        return CGPoint(x: x, y: y)
    }
}

func sampleRoundedRect(_ rect: CGRect, radius: CGFloat, step: CGFloat = 6) -> [CGPoint] {
    let r = min(radius, min(rect.width, rect.height) * 0.5)
    var pts: [CGPoint] = []

    func appendArc(center: CGPoint, startAngle: CGFloat, endAngle: CGFloat) {
        let arcLen = abs(endAngle - startAngle) * r
        let n = max(4, Int(ceil(arcLen / step)))
        for i in 0...n {
            let a = startAngle + (endAngle - startAngle) * (CGFloat(i) / CGFloat(n))
            pts.append(CGPoint(x: center.x + cos(a) * r, y: center.y + sin(a) * r))
        }
    }

    func appendSegment(from a: CGPoint, to b: CGPoint) {
        let seg = sampleLine(from: a, to: b, step: step)
        if !pts.isEmpty {
            pts.append(contentsOf: seg.dropFirst())
        } else {
            pts.append(contentsOf: seg)
        }
    }

    // Top edge (left -> right)
    appendSegment(from: CGPoint(x: rect.minX + r, y: rect.minY), to: CGPoint(x: rect.maxX - r, y: rect.minY))
    appendArc(center: CGPoint(x: rect.maxX - r, y: rect.minY + r), startAngle: -.pi / 2, endAngle: 0)
    // Right edge (top -> bottom)
    appendSegment(from: CGPoint(x: rect.maxX, y: rect.minY + r), to: CGPoint(x: rect.maxX, y: rect.maxY - r))
    appendArc(center: CGPoint(x: rect.maxX - r, y: rect.maxY - r), startAngle: 0, endAngle: .pi / 2)
    // Bottom edge (right -> left)
    appendSegment(from: CGPoint(x: rect.maxX - r, y: rect.maxY), to: CGPoint(x: rect.minX + r, y: rect.maxY))
    appendArc(center: CGPoint(x: rect.minX + r, y: rect.maxY - r), startAngle: .pi / 2, endAngle: .pi)
    // Left edge (bottom -> top)
    appendSegment(from: CGPoint(x: rect.minX, y: rect.maxY - r), to: CGPoint(x: rect.minX, y: rect.minY + r))
    appendArc(center: CGPoint(x: rect.minX + r, y: rect.minY + r), startAngle: .pi, endAngle: 1.5 * .pi)
    return pts
}

/// Fills the current clipped region with a crisp 50% ink checkerboard shadow.
func fillCheckerboard(in ctx: CGContext, cellSize: CGFloat, bounds: CGRect, fillColor: CGColor) {
    ctx.saveGState()
    ctx.setFillColor(fillColor)
    let startX = floor(bounds.minX / cellSize) * cellSize
    let startY = floor(bounds.minY / cellSize) * cellSize
    var row = Int(floor(startY / cellSize))
    var y = startY
    while y < bounds.maxY {
        var col = Int(floor(startX / cellSize))
        var x = startX
        while x < bounds.maxX {
            if (row + col) & 1 == 0 {
                ctx.fill(CGRect(x: x, y: y, width: cellSize, height: cellSize))
            }
            x += cellSize
            col += 1
        }
        y += cellSize
        row += 1
    }
    ctx.restoreGState()
}

// MARK: - Typography Helpers

func newYorkBoldItalic(size: CGFloat) -> NSFont {
    let base = NSFont.systemFont(ofSize: size, weight: .bold)
    let serif = base.fontDescriptor.withDesign(.serif) ?? base.fontDescriptor
    let italic = serif.withSymbolicTraits(.italic)
    return NSFont(descriptor: italic, size: size) ?? base
}

func sfProRounded(size: CGFloat, weight: NSFont.Weight = .regular) -> NSFont {
    let base = NSFont.systemFont(ofSize: size, weight: weight)
    let rounded = base.fontDescriptor.withDesign(.rounded) ?? base.fontDescriptor
    return NSFont(descriptor: rounded, size: size) ?? base
}

@discardableResult
func drawCenteredText(
    _ text: String,
    font: NSFont,
    color: NSColor,
    centerX: CGFloat,
    topY: CGFloat,
    in ctx: CGContext
) -> CGRect {
    let attrs: [NSAttributedString.Key: Any] = [
        .font: font,
        .foregroundColor: color
    ]
    let attrStr = NSAttributedString(string: text, attributes: attrs)
    let line = CTLineCreateWithAttributedString(attrStr)
    var ascent: CGFloat = 0
    var descent: CGFloat = 0
    var leading: CGFloat = 0
    let width = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))

    let originX = centerX - width * 0.5
    let baselineY = topY + ascent

    // Context is flipped (top-left origin), so flip text matrix locally for CoreText
    ctx.saveGState()
    ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
    ctx.textPosition = CGPoint(x: originX, y: baselineY)
    CTLineDraw(line, ctx)
    ctx.restoreGState()

    return CGRect(x: originX, y: topY, width: width, height: ascent + descent)
}

// MARK: - Drawing Layers

func drawPaperAndDotGrid(in ctx: CGContext) {
    ctx.setFillColor(cgColor(Palette.paper))
    ctx.fill(CGRect(x: 0, y: 0, width: logicalWidth, height: logicalHeight))

    // 18 pt dot grid, 1.6 pt dots in #D9D5CB
    let pitch: CGFloat = 18.0
    let dotSize: CGFloat = 1.6
    let radius = dotSize * 0.5
    ctx.setFillColor(cgColor(Palette.dots))

    var y: CGFloat = pitch * 0.5
    while y < logicalHeight {
        var x: CGFloat = pitch * 0.5
        while x < logicalWidth {
            ctx.fillEllipse(in: CGRect(x: x - radius, y: y - radius, width: dotSize, height: dotSize))
            x += pitch
        }
        y += pitch
    }
}

func drawHeader(in ctx: CGContext) {
    // Title: New York Bold Italic in ink (#151515)
    let titleFont = newYorkBoldItalic(size: 27)
    let titleRect = drawCenteredText(
        "Drag Cue to Applications",
        font: titleFont,
        color: nsColor(Palette.ink),
        centerX: logicalWidth * 0.5,
        topY: 36,
        in: ctx
    )

    // Hand-drawn cursor-red (#C92A2A) marker underline (2.6 pt round-capped wobbly stroke)
    let underlineY = titleRect.maxY + 4.5
    let startPt = CGPoint(x: titleRect.minX - 6, y: underlineY + 1.2)
    let ctrlPt = CGPoint(x: titleRect.midX, y: underlineY - 2.0)
    let endPt = CGPoint(x: titleRect.maxX + 6, y: underlineY + 0.6)
    let underlineSamples = sampleQuadBezier(from: startPt, control: ctrlPt, to: endPt, steps: 48)
    let underlinePath = wobblyPath(
        points: underlineSamples,
        amplitude: 1.1,
        frequency: 0.045,
        seed: fnvSeed("dmg-title-underline"),
        closed: false
    )

    ctx.saveGState()
    ctx.addPath(underlinePath)
    ctx.setStrokeColor(cgColor(Palette.accent))
    ctx.setLineWidth(2.6)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.strokePath()
    ctx.restoreGState()

    // Subtle SF Pro Rounded subtitle below (#5B5953)
    let subtitleFont = sfProRounded(size: 13.5, weight: .regular)
    drawCenteredText(
        "Drop Cue into your Applications folder to install",
        font: subtitleFont,
        color: nsColor(Palette.inkSecondary),
        centerX: logicalWidth * 0.5,
        topY: underlineY + 11.5,
        in: ctx
    )
}

func drawLandingZone(center: CGPoint, seedKey: String, isTarget: Bool, in ctx: CGContext) {
    // Encloses both the 112x112 Finder icon (centered at `center`) and its label below it.
    let slotWidth: CGFloat = 154
    let slotHeight: CGFloat = 166
    let slotRect = CGRect(
        x: center.x - slotWidth * 0.5,
        y: center.y - 74,
        width: slotWidth,
        height: slotHeight
    )

    let samples = sampleRoundedRect(slotRect, radius: 22, step: 6)
    let path = wobblyPath(
        points: samples,
        amplitude: 0.9,
        frequency: 0.038,
        seed: fnvSeed(seedKey),
        closed: true
    )

    // Subtle warm card tint inside the drop slot
    ctx.saveGState()
    ctx.addPath(path)
    ctx.setFillColor(cgColor(Palette.card, alpha: isTarget ? 0.68 : 0.48))
    ctx.fillPath()
    ctx.restoreGState()

    // Crisp hand-drawn dashed Scribble outline
    ctx.saveGState()
    ctx.addPath(path)
    ctx.setStrokeColor(cgColor(isTarget ? Palette.ink : Palette.inkFaint, alpha: isTarget ? 0.28 : 0.92))
    ctx.setLineWidth(isTarget ? 1.85 : 1.65)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.setLineDash(phase: 0, lengths: [7.5, 6.0])
    ctx.strokePath()
    ctx.restoreGState()

    // Subtle corner tick marks on the target Applications slot for tactile landing-zone polish
    if isTarget {
        let inset: CGFloat = 8
        let tick: CGFloat = 9
        let corners: [(CGPoint, CGPoint, CGPoint)] = [
            (CGPoint(x: slotRect.minX + inset, y: slotRect.minY + inset + tick),
             CGPoint(x: slotRect.minX + inset, y: slotRect.minY + inset),
             CGPoint(x: slotRect.minX + inset + tick, y: slotRect.minY + inset)),
            (CGPoint(x: slotRect.maxX - inset - tick, y: slotRect.minY + inset),
             CGPoint(x: slotRect.maxX - inset, y: slotRect.minY + inset),
             CGPoint(x: slotRect.maxX - inset, y: slotRect.minY + inset + tick)),
            (CGPoint(x: slotRect.maxX - inset, y: slotRect.maxY - inset - tick),
             CGPoint(x: slotRect.maxX - inset, y: slotRect.maxY - inset),
             CGPoint(x: slotRect.maxX - inset - tick, y: slotRect.maxY - inset)),
            (CGPoint(x: slotRect.minX + inset + tick, y: slotRect.maxY - inset),
             CGPoint(x: slotRect.minX + inset, y: slotRect.maxY - inset),
             CGPoint(x: slotRect.minX + inset, y: slotRect.maxY - inset - tick))
        ]
        ctx.saveGState()
        ctx.setStrokeColor(cgColor(Palette.accent, alpha: 0.45))
        ctx.setLineWidth(1.5)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        for (a, b, c) in corners {
            let p = CGMutablePath()
            p.move(to: a)
            p.addLine(to: b)
            p.addLine(to: c)
            ctx.addPath(p)
        }
        ctx.strokePath()
        ctx.restoreGState()
    }
}

func drawScribbleArrow(in ctx: CGContext) {
    // Sweeps cleanly from the right side of the left slot (x=262) to the left side of the right slot (x=398)
    let p0 = CGPoint(x: 274, y: 218)
    let ctrl = CGPoint(x: 330, y: 184)
    let p2 = CGPoint(x: 384, y: 215)

    let shaftSamples = sampleQuadBezier(from: p0, control: ctrl, to: p2, steps: 42)
    let shaftPath = wobblyPath(
        points: shaftSamples,
        amplitude: 0.85,
        frequency: 0.055,
        seed: fnvSeed("dmg-arrow-shaft"),
        closed: false
    )

    // Ink shaft
    ctx.saveGState()
    ctx.addPath(shaftPath)
    ctx.setStrokeColor(cgColor(Palette.ink))
    ctx.setLineWidth(2.6)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.strokePath()
    ctx.restoreGState()

    // Compute tangent at the tip for the arrowhead orientation
    let tangent = CGPoint(x: p2.x - ctrl.x, y: p2.y - ctrl.y)
    let angle = atan2(tangent.y, tangent.x)
    let headLen: CGFloat = 14.5
    let spread: CGFloat = 0.56

    let wing1 = CGPoint(
        x: p2.x - cos(angle - spread) * headLen,
        y: p2.y - sin(angle - spread) * headLen
    )
    let wing2 = CGPoint(
        x: p2.x - cos(angle + spread) * headLen,
        y: p2.y - sin(angle + spread) * headLen
    )

    let upperHead = wobblyPath(
        points: sampleLine(from: wing1, to: p2, step: 4),
        amplitude: 0.45,
        frequency: 0.1,
        seed: fnvSeed("dmg-arrow-head-1")
    )
    let lowerHead = wobblyPath(
        points: sampleLine(from: wing2, to: p2, step: 4),
        amplitude: 0.45,
        frequency: 0.1,
        seed: fnvSeed("dmg-arrow-head-2")
    )

    ctx.saveGState()
    ctx.addPath(upperHead)
    ctx.addPath(lowerHead)
    ctx.setStrokeColor(cgColor(Palette.ink))
    ctx.setLineWidth(2.6)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.strokePath()
    ctx.restoreGState()

    // Cursor-red (#C92A2A) motion accent ticks nestled cleanly above the arc
    let ticks: [(CGPoint, CGPoint)] = [
        (CGPoint(x: 312, y: 186), CGPoint(x: 328, y: 183)),
        (CGPoint(x: 338, y: 184), CGPoint(x: 352, y: 188))
    ]
    ctx.saveGState()
    ctx.setStrokeColor(cgColor(Palette.accent))
    ctx.setLineWidth(2.2)
    ctx.setLineCap(.round)
    for (idx, (a, b)) in ticks.enumerated() {
        let tp = wobblyPath(
            points: sampleLine(from: a, to: b, step: 4),
            amplitude: 0.35,
            frequency: 0.12,
            seed: fnvSeed("dmg-arrow-tick-\(idx)")
        )
        ctx.addPath(tp)
    }
    ctx.strokePath()
    ctx.restoreGState()
}

/// Draws a cute, subtle awake & smiling vertical Cue peeking from the bottom-left corner
/// with red top rule, big vertical oval eyes, friendly smile, tiny red cheek checkmark,
/// hard 50% checkerboard shadow, and little peeking fingertips (`CueFingersView`).
func drawPeekingCue(in ctx: CGContext) {
    ctx.saveGState()

    // Positioned cleanly in the bottom-left corner, peeking up over the bottom rim
    let cardW: CGFloat = 56
    let cardH: CGFloat = 68
    let center = CGPoint(x: 56, y: 374)
    let tilt: CGFloat = -7.0 * .pi / 180.0

    ctx.translateBy(x: center.x, y: center.y)
    ctx.rotate(by: tilt)

    let cardRect = CGRect(x: -cardW * 0.5, y: -cardH * 0.5, width: cardW, height: cardH)
    let cardCorner: CGFloat = 9.0
    let cardPath = CGPath(roundedRect: cardRect, cornerWidth: cardCorner, cornerHeight: cardCorner, transform: nil)

    // Hard 50% checkerboard offset shadow
    ctx.saveGState()
    ctx.translateBy(x: 4.0, y: 4.0)
    ctx.addPath(cardPath)
    ctx.clip()
    fillCheckerboard(
        in: ctx,
        cellSize: 1.5,
        bounds: cardRect.insetBy(dx: -4, dy: -4),
        fillColor: cgColor(Palette.ink, alpha: 0.85)
    )
    ctx.restoreGState()

    // Card fill (#FFFDF8)
    ctx.addPath(cardPath)
    ctx.setFillColor(cgColor(Palette.card))
    ctx.fillPath()

    // Edge-to-edge cursor-red (#C92A2A) top rule, clipped cleanly inside the card
    ctx.saveGState()
    ctx.addPath(cardPath)
    ctx.clip()
    let ruleY = cardRect.minY + cardH * 0.21
    ctx.setStrokeColor(cgColor(Palette.accent))
    ctx.setLineWidth(4.8)
    ctx.setLineCap(.butt)
    ctx.move(to: CGPoint(x: cardRect.minX - 2, y: ruleY))
    ctx.addLine(to: CGPoint(x: cardRect.maxX + 2, y: ruleY))
    ctx.strokePath()
    ctx.restoreGState()

    // Bold ink card outline
    ctx.addPath(cardPath)
    ctx.setStrokeColor(cgColor(Palette.ink))
    ctx.setLineWidth(3.2)
    ctx.setLineJoin(.round)
    ctx.setLineCap(.round)
    ctx.strokePath()

    // Awake & friendly big vertical oval eyes (196:252 aspect) with crisp paper highlights
    // Slightly gazing up-right toward the drag action!
    let eyeY = cardRect.minY + cardH * 0.50
    let eyeW: CGFloat = 9.4
    let eyeH: CGFloat = 12.2
    let eyeOffsets: [CGFloat] = [-10.2, 10.2]

    for ex in eyeOffsets {
        let eyeRect = CGRect(x: ex - eyeW * 0.5, y: eyeY - eyeH * 0.5, width: eyeW, height: eyeH)
        ctx.setFillColor(cgColor(Palette.ink))
        ctx.fillEllipse(in: eyeRect)

        // Crisp paper highlight shifted up-right
        let hlSize: CGFloat = 4.2
        let hlRect = CGRect(
            x: ex + 1.2 - hlSize * 0.5,
            y: eyeY - 2.4 - hlSize * 0.5,
            width: hlSize,
            height: hlSize
        )
        ctx.setFillColor(cgColor(Palette.card))
        ctx.fillEllipse(in: hlRect)
    }

    // Warm friendly smile
    let smilePath = CGMutablePath()
    let smileY = cardRect.minY + cardH * 0.67
    smilePath.move(to: CGPoint(x: -5.2, y: smileY))
    smilePath.addQuadCurve(to: CGPoint(x: 5.2, y: smileY), control: CGPoint(x: 0, y: smileY + 5.0))
    ctx.addPath(smilePath)
    ctx.setStrokeColor(cgColor(Palette.ink))
    ctx.setLineWidth(2.1)
    ctx.setLineCap(.round)
    ctx.strokePath()

    // Tiny cursor-red (#C92A2A) checkmark on his right cheek (never covering face)
    let checkPath = CGMutablePath()
    let cx: CGFloat = 14.2
    let cy: CGFloat = cardRect.minY + cardH * 0.64
    checkPath.move(to: CGPoint(x: cx - 2.6, y: cy + 0.2))
    checkPath.addLine(to: CGPoint(x: cx - 0.6, y: cy + 2.3))
    checkPath.addLine(to: CGPoint(x: cx + 3.2, y: cy - 2.4))
    ctx.addPath(checkPath)
    ctx.setStrokeColor(cgColor(Palette.accent))
    ctx.setLineWidth(1.9)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.strokePath()

    ctx.restoreGState()

    // Little peeking fingertips (CueFingersView style) gripping the bottom rim beside Cue
    let fingerPositions: [(x: CGFloat, y: CGFloat, angle: CGFloat)] = [
        (19, 394, -0.14),
        (95, 393, 0.12)
    ]
    let fw: CGFloat = 8.5
    let fh: CGFloat = 11.0
    for fp in fingerPositions {
        ctx.saveGState()
        ctx.translateBy(x: fp.x, y: fp.y)
        ctx.rotate(by: fp.angle)
        let fRect = CGRect(x: -fw * 0.5, y: -fh * 0.5, width: fw, height: fh)
        let fPath = CGPath(roundedRect: fRect, cornerWidth: fw * 0.5, cornerHeight: fw * 0.5, transform: nil)
        ctx.addPath(fPath)
        ctx.setFillColor(cgColor(Palette.card))
        ctx.fillPath()
        ctx.addPath(fPath)
        ctx.setStrokeColor(cgColor(Palette.ink))
        ctx.setLineWidth(1.8)
        ctx.strokePath()
        ctx.restoreGState()
    }
}

func drawFooterNote(in ctx: CGContext) {
    let font = sfProRounded(size: 10.5, weight: .medium)
    let attrs: [NSAttributedString.Key: Any] = [
        .font: font,
        .foregroundColor: nsColor(Palette.inkFaint)
    ]
    let attrStr = NSAttributedString(string: "Aere Cue · macOS", attributes: attrs)
    let line = CTLineCreateWithAttributedString(attrStr)
    var ascent: CGFloat = 0
    var descent: CGFloat = 0
    var leading: CGFloat = 0
    let width = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))

    ctx.saveGState()
    ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
    ctx.textPosition = CGPoint(x: logicalWidth - 18 - width, y: logicalHeight - 16)
    CTLineDraw(line, ctx)
    ctx.restoreGState()
}

// MARK: - Render & Export

func renderImage(scale: CGFloat) -> CGImage {
    let pixelW = Int(logicalWidth * scale)
    let pixelH = Int(logicalHeight * scale)
    guard let ctx = CGContext(
        data: nil,
        width: pixelW,
        height: pixelH,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: sRGB,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else {
        fatalError("Failed to create CGContext")
    }

    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    ctx.setAllowsFontSmoothing(true)
    ctx.setShouldSmoothFonts(true)

    // Flip to top-left origin in logical points
    ctx.translateBy(x: 0, y: CGFloat(pixelH))
    ctx.scaleBy(x: scale, y: -scale)

    drawPaperAndDotGrid(in: ctx)
    drawHeader(in: ctx)
    drawLandingZone(center: leftSlotCenter, seedKey: "dmg-slot-left", isTarget: false, in: ctx)
    drawLandingZone(center: rightSlotCenter, seedKey: "dmg-slot-right", isTarget: true, in: ctx)
    drawScribbleArrow(in: ctx)
    drawPeekingCue(in: ctx)
    drawFooterNote(in: ctx)

    guard let image = ctx.makeImage() else {
        fatalError("Failed to create CGImage")
    }
    return image
}

func writePNG(_ image: CGImage, dpi: CGFloat, to url: URL) {
    guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
        fatalError("Failed to create PNG destination at \(url.path)")
    }
    let props: [CFString: Any] = [
        kCGImagePropertyDPIWidth: dpi,
        kCGImagePropertyDPIHeight: dpi
    ]
    CGImageDestinationAddImage(dest, image, props as CFDictionary)
    guard CGImageDestinationFinalize(dest) else {
        fatalError("Failed to write PNG at \(url.path)")
    }
}

func writeMultiResTIFF(image1x: CGImage, image2x: CGImage, to url: URL) {
    guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.tiff.identifier as CFString, 2, nil) else {
        fatalError("Failed to create TIFF destination at \(url.path)")
    }
    let props1x: [CFString: Any] = [
        kCGImagePropertyDPIWidth: 72.0,
        kCGImagePropertyDPIHeight: 72.0
    ]
    let props2x: [CFString: Any] = [
        kCGImagePropertyDPIWidth: 144.0,
        kCGImagePropertyDPIHeight: 144.0
    ]
    CGImageDestinationAddImage(dest, image1x, props1x as CFDictionary)
    CGImageDestinationAddImage(dest, image2x, props2x as CFDictionary)
    guard CGImageDestinationFinalize(dest) else {
        fatalError("Failed to write multi-resolution TIFF at \(url.path)")
    }
}

// MARK: - Main

let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let outDir: URL
if CommandLine.arguments.count > 1 {
    outDir = URL(fileURLWithPath: CommandLine.arguments[1], relativeTo: cwd).standardizedFileURL
} else {
    outDir = cwd.appendingPathComponent("build", isDirectory: true)
}

try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

let img1x = renderImage(scale: 1.0)
let img2x = renderImage(scale: 2.0)

let png2xURL = outDir.appendingPathComponent("dmg-bg.png")
let png1xURL = outDir.appendingPathComponent("dmg-bg@1x.png")
let tiffURL = outDir.appendingPathComponent("dmg-bg.tiff")

writePNG(img2x, dpi: 144.0, to: png2xURL)
writePNG(img1x, dpi: 72.0, to: png1xURL)
writeMultiResTIFF(image1x: img1x, image2x: img2x, to: tiffURL)

print("Generated DMG backgrounds in \(outDir.path):")
print("  - \(png2xURL.lastPathComponent) (\(img2x.width)x\(img2x.height) @2x)")
print("  - \(png1xURL.lastPathComponent) (\(img1x.width)x\(img1x.height) @1x)")
print("  - \(tiffURL.lastPathComponent) (multi-res 72/144 DPI HiDPI TIFF)")

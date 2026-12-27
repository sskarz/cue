import AppKit
import CoreGraphics
import SwiftUI

/// Aere Browser's "Scribble" design system adapted for Cue on macOS:
/// black marker ink on warm dot-grid paper, hard 50% checkerboard offset shadows,
/// and ONE red accent used like a text cursor. No gradients, no blurred shadows.
public enum CueTheme {
    // MARK: - Dynamic Color Swatches

    /// A light/dark sRGB color pair matching Aere Browser's `AereTheme.Swatch`.
    public struct Swatch: Sendable, Hashable {
        public let lightHex: UInt32
        public let darkHex: UInt32

        public init(light: UInt32, dark: UInt32) {
            self.lightHex = light
            self.darkHex = dark
        }

        @MainActor
        public static func isDark(_ appearance: NSAppearance? = nil) -> Bool {
            let effective = appearance ?? NSApp?.effectiveAppearance
            return effective?.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        }

        public func nsColor(dark: Bool) -> NSColor {
            Self.nsColor(hex: dark ? darkHex : lightHex)
        }

        public func cgColor(dark: Bool) -> CGColor {
            nsColor(dark: dark).cgColor
        }

        /// Dynamic AppKit color that automatically follows the current `NSAppearance`.
        public var nsColor: NSColor {
            let light = Self.nsColor(hex: lightHex)
            let dark = Self.nsColor(hex: darkHex)
            return NSColor(name: nil) { appearance in
                let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                return isDark ? dark : light
            }
        }

        /// Dynamic SwiftUI color backed by the appearance-aware `NSColor`.
        public var color: Color {
            Color(nsColor: nsColor)
        }

        public func color(dark: Bool) -> Color {
            Color(nsColor: nsColor(dark: dark))
        }

        public static func nsColor(hex: UInt32, alpha: CGFloat = 1) -> NSColor {
            NSColor(
                srgbRed: CGFloat((hex >> 16) & 0xFF) / 255.0,
                green: CGFloat((hex >> 8) & 0xFF) / 255.0,
                blue: CGFloat(hex & 0xFF) / 255.0,
                alpha: alpha
            )
        }
    }

    // Core Scribble palette (Light: Warm Paper / Dark: Chalk on Slate)
    public enum Swatches {
        public static let paper = Swatch(light: 0xF7F5EF, dark: 0x141413)
        public static let card = Swatch(light: 0xFFFDF8, dark: 0x1D1D1B)
        public static let ink = Swatch(light: 0x151515, dark: 0xF2F0E8)
        public static let inkSecondary = Swatch(light: 0x5B5953, dark: 0xA8A59C)
        public static let inkFaint = Swatch(light: 0xBDB9AF, dark: 0x4D4B46)
        public static let accent = Swatch(light: 0xC92A2A, dark: 0xFF6B6B)
        public static let warningText = Swatch(light: 0xA35400, dark: 0xFFA94D)
        public static let dots = Swatch(light: 0xD9D5CB, dark: 0x2E2D2A)
        public static let onInk = Swatch(light: 0xF7F5EF, dark: 0x141413)
    }

    // Convenient SwiftUI colors
    public static let paper = Swatches.paper.color
    public static let card = Swatches.card.color
    public static let ink = Swatches.ink.color
    public static let inkSecondary = Swatches.inkSecondary.color
    public static let inkFaint = Swatches.inkFaint.color
    public static let accent = Swatches.accent.color
    public static let warningText = Swatches.warningText.color
    public static let dots = Swatches.dots.color
    public static let onInk = Swatches.onInk.color

    /// Flat paper scrim used behind modal cards / overlays (no vibrancy blur).
    public static let scrimOpacity: Double = 0.78
    public static var scrim: Color { paper.opacity(scrimOpacity) }

    // MARK: - Metrics

    public enum Metrics {
        public static let line: CGFloat = 1.75
        public static let hairline: CGFloat = 1.1
        public static let marker: CGFloat = 2.6
        public static let zigzagStroke: CGFloat = 3.4
        public static let zigzagSpacing: CGFloat = 9
        public static let shadowOffset: CGFloat = 4
        public static let compactShadowOffset: CGFloat = 3
        public static let toggleShadowOffset: CGFloat = 2
        public static let checkerCell: CGFloat = 1.5
        public static let dotSpacing: CGFloat = 18
        public static let dotSize: CGFloat = 1.6
        public static let cornerRadius: CGFloat = 12
        public static let compactCornerRadius: CGFloat = 10
        public static let floatingCornerRadius: CGFloat = 14
        public static let inputCornerRadius: CGFloat = 8
        public static let toggleCornerRadius: CGFloat = 4
        public static let wobble: CGFloat = 0.9
        public static let cardWobble: CGFloat = 0.6
        public static let buttonWobble: CGFloat = 0.7
        public static let inputWobble: CGFloat = 0.4
        public static let toggleWobble: CGFloat = 0.35
        public static let iconWobble: CGFloat = 0.3
    }

    // MARK: - Typography

    /// Display / card title font: New York Bold Italic (`.serif`).
    public static func titleFont(size: CGFloat) -> Font {
        .system(size: size, weight: .bold, design: .serif).italic()
    }

    /// UI chrome / body font: SF Pro Rounded (`.rounded`).
    public static func bodyFont(size: CGFloat, weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .rounded)
    }

    /// Code / technical / metadata font: system monospace.
    public static func monoFont(size: CGFloat, weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }

    /// AppKit New York Bold Italic title font.
    public static func nsTitleFont(size: CGFloat) -> NSFont {
        let base = NSFont.systemFont(ofSize: size, weight: .bold)
        let serif = base.fontDescriptor.withDesign(.serif) ?? base.fontDescriptor
        let italic = serif.withSymbolicTraits(.italic)
        return NSFont(descriptor: italic, size: size) ?? base
    }

    /// AppKit SF Pro Rounded body font.
    public static func nsBodyFont(size: CGFloat, weight: NSFont.Weight = .regular) -> NSFont {
        let base = NSFont.systemFont(ofSize: size, weight: weight)
        let rounded = base.fontDescriptor.withDesign(.rounded) ?? base.fontDescriptor
        return NSFont(descriptor: rounded, size: size) ?? base
    }

    /// AppKit system monospace font.
    public static func nsMonoFont(size: CGFloat, weight: NSFont.Weight = .regular) -> NSFont {
        NSFont.monospacedSystemFont(ofSize: size, weight: weight)
    }

    // MARK: - Deterministic Seeding (FNV-1a)

    /// Stable FNV-1a 64-bit seed so a surface's hand-drawn wobble never shimmers across redraws.
    public static func seed(for key: String) -> UInt64 {
        var hash: UInt64 = 14_695_981_039_346_656_037
        for byte in key.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1_099_511_628_211
        }
        return hash
    }
}

// MARK: - Deterministic Hand-Drawn Geometry

/// Pure deterministic hand-drawn path generator matching Aere Browser's `ScribblePen`.
/// Paths are constructed in pen order so `.trim(from:to:)` draws them naturally.
public enum CueScribblePen {
    /// 2-octave smooth value noise in `[-1, 1]`.
    public static func noise(_ x: CGFloat, seed: UInt64) -> CGFloat {
        let primary = valueNoise(x, seed: seed)
        let secondary = valueNoise(x * 2.7 + 17.3, seed: seed &+ 0x9E37_79B9_7F4A_7C15)
        return primary * 0.78 + secondary * 0.22
    }

    private static func valueNoise(_ x: CGFloat, seed: UInt64) -> CGFloat {
        let xi = floor(x)
        let t = x - xi
        let smooth = t * t * (3 - 2 * t)
        let a = hashUnit(Int64(xi), seed: seed)
        let b = hashUnit(Int64(xi) &+ 1, seed: seed)
        return (a + (b - a) * smooth) * 2 - 1
    }

    private static func hashUnit(_ i: Int64, seed: UInt64) -> CGFloat {
        var h = seed ^ UInt64(bitPattern: i) &* 0xBF58_476D_1CE4_E5B9
        h = (h ^ (h >> 30)) &* 0xBF58_476D_1CE4_E5B9
        h = (h ^ (h >> 27)) &* 0x94D0_49BB_1331_11EB
        h ^= (h >> 31)
        return CGFloat(h & 0xFFFF_FFFF) / CGFloat(0xFFFF_FFFF)
    }

    /// Subdivided line points with perpendicular deterministic wobble.
    public static func linePoints(
        from a: CGPoint,
        to b: CGPoint,
        wobble: CGFloat = CueTheme.Metrics.wobble,
        seed: UInt64,
        step: CGFloat = 10
    ) -> [CGPoint] {
        let dx = b.x - a.x
        let dy = b.y - a.y
        let length = hypot(dx, dy)
        guard length > 0.01 else { return [a, b] }
        let nx = -dy / length
        let ny = dx / length
        let segments = max(2, Int((length / max(3, step)).rounded(.up)))
        var points: [CGPoint] = []
        points.reserveCapacity(segments + 1)
        for i in 0...segments {
            let t = CGFloat(i) / CGFloat(segments)
            // Taper wobble cleanly to 0 at endpoints so corners join crisply.
            let taper = sin(t * .pi)
            let offset = noise(t * max(1.5, length / 18), seed: seed) * wobble * taper
            points.append(CGPoint(
                x: a.x + dx * t + nx * offset,
                y: a.y + dy * t + ny * offset
            ))
        }
        return points
    }

    /// Hand-drawn rounded rectangle path in pen order.
    public static func roundedRect(
        _ rect: CGRect,
        cornerRadius: CGFloat,
        wobble: CGFloat = CueTheme.Metrics.cardWobble,
        seed: UInt64,
        anchored: Bool = false
    ) -> CGPath {
        let r = min(cornerRadius, min(rect.width, rect.height) / 2)
        let path = CGMutablePath()
        guard rect.width > 1, rect.height > 1 else {
            path.addRect(rect)
            return path
        }

        let topL = CGPoint(x: rect.minX + r, y: rect.minY)
        let topR = CGPoint(x: rect.maxX - r, y: rect.minY)
        let rightT = CGPoint(x: rect.maxX, y: rect.minY + r)
        let rightB = CGPoint(x: rect.maxX, y: rect.maxY - r)
        let botR = CGPoint(x: rect.maxX - r, y: rect.maxY)
        let botL = CGPoint(x: rect.minX + r, y: rect.maxY)
        let leftB = CGPoint(x: rect.minX, y: rect.maxY - r)
        let leftT = CGPoint(x: rect.minX, y: rect.minY + r)

        func addEdge(_ from: CGPoint, _ to: CGPoint, edgeSeed: UInt64) {
            let dx = to.x - from.x
            let dy = to.y - from.y
            let length = hypot(dx, dy)
            guard length > 0.5 else {
                path.addLine(to: to)
                return
            }
            let nx = -dy / length
            let ny = dx / length
            let count = max(2, Int((length / 16).rounded(.up)))
            for i in 1...count {
                let t = CGFloat(i) / CGFloat(count)
                let dist = anchored ? t * length : t * max(1.5, length / 18) * 18
                let taper = sin(t * .pi)
                let off = noise(dist / 22, seed: edgeSeed) * wobble * taper
                path.addLine(to: CGPoint(
                    x: from.x + dx * t + nx * off,
                    y: from.y + dy * t + ny * off
                ))
            }
        }

        path.move(to: topL)
        addEdge(topL, topR, edgeSeed: seed &+ 1)
        path.addQuadCurve(to: rightT, control: CGPoint(x: rect.maxX, y: rect.minY))
        addEdge(rightT, rightB, edgeSeed: seed &+ 2)
        path.addQuadCurve(to: botR, control: CGPoint(x: rect.maxX, y: rect.maxY))
        addEdge(botR, botL, edgeSeed: seed &+ 3)
        path.addQuadCurve(to: leftB, control: CGPoint(x: rect.minX, y: rect.maxY))
        addEdge(leftB, leftT, edgeSeed: seed &+ 4)
        path.addQuadCurve(to: topL, control: CGPoint(x: rect.minX, y: rect.minY))
        path.closeSubpath()
        return path
    }

    /// Hand-drawn red marker underline stroke.
    public static func underline(
        from startX: CGFloat,
        to endX: CGFloat,
        y: CGFloat,
        wobble: CGFloat = 0.8,
        seed: UInt64
    ) -> CGPath {
        let path = CGMutablePath()
        let pts = linePoints(from: CGPoint(x: startX, y: y), to: CGPoint(x: endX, y: y), wobble: wobble, seed: seed, step: 8)
        guard let first = pts.first else { return path }
        path.move(to: first)
        for p in pts.dropFirst() { path.addLine(to: p) }
        return path
    }

    /// Hand-drawn slightly overshooting selection loop around `rect` (e.g. circled active button).
    public static func loop(
        around rect: CGRect,
        wobble: CGFloat = 0.9,
        seed: UInt64
    ) -> CGPath {
        let path = CGMutablePath()
        let cx = rect.midX
        let cy = rect.midY
        let rx = rect.width / 2
        let ry = rect.height / 2
        let steps = 40
        let totalAngle = CGFloat.pi * 2.14
        let startAngle: CGFloat = -.pi * 0.72
        for i in 0...steps {
            let t = CGFloat(i) / CGFloat(steps)
            let angle = startAngle + totalAngle * t
            let jitter = 1 + noise(t * 7.5, seed: seed) * (wobble / max(10, min(rx, ry)))
            let p = CGPoint(
                x: cx + cos(angle) * rx * jitter,
                y: cy + sin(angle) * ry * jitter
            )
            if i == 0 { path.move(to: p) } else { path.addLine(to: p) }
        }
        return path
    }

    /// Hand-drawn checkmark inside `rect`.
    public static func checkmark(in rect: CGRect, wobble: CGFloat = 0.35, seed: UInt64) -> CGPath {
        let p0 = CGPoint(x: rect.minX + rect.width * 0.16, y: rect.minY + rect.height * 0.54)
        let p1 = CGPoint(x: rect.minX + rect.width * 0.42, y: rect.minY + rect.height * 0.80)
        let p2 = CGPoint(x: rect.minX + rect.width * 0.86, y: rect.minY + rect.height * 0.22)
        let path = CGMutablePath()
        let firstLeg = linePoints(from: p0, to: p1, wobble: wobble, seed: seed &+ 11, step: 4)
        let secondLeg = linePoints(from: p1, to: p2, wobble: wobble, seed: seed &+ 23, step: 4)
        guard let start = firstLeg.first else { return path }
        path.move(to: start)
        for p in firstLeg.dropFirst() { path.addLine(to: p) }
        for p in secondLeg.dropFirst() { path.addLine(to: p) }
        return path
    }

    /// Hand-drawn thought cloud centered inside `rect`, used by Cue's `.thinking` pose.
    public static func thoughtCloud(in rect: CGRect, wobble: CGFloat = 0.6, seed: UInt64) -> CGPath {
        let path = CGMutablePath()
        let cx = rect.midX
        let cy = rect.midY
        let rx = rect.width * 0.48
        let ry = rect.height * 0.42
        let lobes: [(angle: CGFloat, radius: CGFloat)] = [
            (-2.6, 0.34), (-1.9, 0.38), (-1.1, 0.40), (-0.3, 0.35),
            (0.45, 0.36), (1.2, 0.38), (2.0, 0.35), (2.7, 0.33),
        ]
        var anchors: [CGPoint] = []
        for (idx, lobe) in lobes.enumerated() {
            let n = noise(CGFloat(idx) * 1.9, seed: seed) * wobble * 0.8
            anchors.append(CGPoint(
                x: cx + cos(lobe.angle) * rx * 0.86 + n,
                y: cy + sin(lobe.angle) * ry * 0.86 + n
            ))
        }
        guard anchors.count >= 3 else { return path }
        let start = CGPoint(x: (anchors.last!.x + anchors[0].x) / 2, y: (anchors.last!.y + anchors[0].y) / 2)
        path.move(to: start)
        for i in 0..<anchors.count {
            let a = anchors[i]
            let b = anchors[(i + 1) % anchors.count]
            let mid = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
            let dx = mid.x - cx
            let dy = mid.y - cy
            let d = max(1, hypot(dx, dy))
            let bulge = max(rx, ry) * lobes[i].radius * 0.45
            let ctrl = CGPoint(x: a.x + dx / d * bulge * 0.6, y: a.y + dy / d * bulge * 0.6)
            path.addQuadCurve(to: mid, control: ctrl)
        }
        path.closeSubpath()
        return path
    }

    /// Hand-drawn acoustic ink ribbon arc for Cue's `.listening` pose.
    public static func acousticRibbon(
        center: CGPoint,
        radius: CGFloat,
        startAngle: CGFloat,
        endAngle: CGFloat,
        wobble: CGFloat = 0.7,
        seed: UInt64
    ) -> CGPath {
        let path = CGMutablePath()
        let steps = 14
        for i in 0...steps {
            let t = CGFloat(i) / CGFloat(steps)
            let angle = startAngle + (endAngle - startAngle) * t
            let off = noise(t * 5.0, seed: seed) * wobble * sin(t * .pi)
            let r = radius + off
            let p = CGPoint(x: center.x + cos(angle) * r, y: center.y + sin(angle) * r)
            if i == 0 { path.move(to: p) } else { path.addLine(to: p) }
        }
        return path
    }

    /// Diagonal zig-zag hatch fill path used on pressed primary buttons.
    public static func zigzagHatch(in rect: CGRect, spacing: CGFloat = CueTheme.Metrics.zigzagSpacing) -> CGPath {
        let path = CGMutablePath()
        var x = rect.minX - rect.height
        while x < rect.maxX + rect.height {
            path.move(to: CGPoint(x: x, y: rect.maxY + 2))
            path.addLine(to: CGPoint(x: x + rect.height * 0.62, y: rect.minY - 2))
            x += spacing
        }
        return path
    }
}

// MARK: - AppKit Checkerboard & Dot-Grid Helpers

public enum CueTextures {
    /// Draws a hard 50% checkerboard pattern inside `clipPath`. Never uses blurred shadows.
    public static func fillChecker(
        in ctx: CGContext,
        path: CGPath,
        color: CGColor,
        cell: CGFloat = CueTheme.Metrics.checkerCell
    ) {
        ctx.saveGState()
        ctx.addPath(path)
        ctx.clip()

        let bounds = path.boundingBoxOfPath
        guard !bounds.isNull, !bounds.isEmpty else {
            ctx.restoreGState()
            return
        }

        // Prevent moiré when the backing scale shrinks cells below ~2 device pixels.
        let scaleX = hypot(ctx.ctm.a, ctx.ctm.b)
        if cell * scaleX < 1.8 {
            ctx.setFillColor(color.copy(alpha: 0.5) ?? color)
            ctx.fill(bounds)
            ctx.restoreGState()
            return
        }

        ctx.setFillColor(color)
        let startCol = Int(floor(bounds.minX / cell))
        let endCol = Int(ceil(bounds.maxX / cell))
        let startRow = Int(floor(bounds.minY / cell))
        let endRow = Int(ceil(bounds.maxY / cell))
        for row in startRow..<endRow {
            let y = CGFloat(row) * cell
            for col in startCol..<endCol where ((row + col) & 1) == 0 {
                let x = CGFloat(col) * cell
                ctx.fill(CGRect(x: x, y: y, width: cell, height: cell))
            }
        }
        ctx.restoreGState()
    }

    /// Draws the warm paper dot-grid background inside `rect`.
    public static func drawDotGrid(
        in ctx: CGContext,
        rect: CGRect,
        dotColor: CGColor,
        spacing: CGFloat = CueTheme.Metrics.dotSpacing,
        dotSize: CGFloat = CueTheme.Metrics.dotSize
    ) {
        ctx.saveGState()
        ctx.setFillColor(dotColor)
        let r = dotSize / 2
        var y = floor(rect.minY / spacing) * spacing + spacing / 2
        while y <= rect.maxY + spacing {
            var x = floor(rect.minX / spacing) * spacing + spacing / 2
            while x <= rect.maxX + spacing {
                ctx.fillEllipse(in: CGRect(x: x - r, y: y - r, width: dotSize, height: dotSize))
                x += spacing
            }
            y += spacing
        }
        ctx.restoreGState()
    }
}

// MARK: - SwiftUI Primitives

/// Warm paper canvas with subtle 18 pt dot grid.
public struct CueDotGridBackground: View {
    public var spacing: CGFloat = CueTheme.Metrics.dotSpacing
    public var dotSize: CGFloat = CueTheme.Metrics.dotSize
    @Environment(\.colorScheme) private var colorScheme

    public init(spacing: CGFloat = CueTheme.Metrics.dotSpacing, dotSize: CGFloat = CueTheme.Metrics.dotSize) {
        self.spacing = spacing
        self.dotSize = dotSize
    }

    public var body: some View {
        let dark = colorScheme == .dark
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(CueTheme.Swatches.paper.color(dark: dark)))
            let dotColor = CueTheme.Swatches.dots.color(dark: dark)
            let r = dotSize / 2
            var y = spacing / 2
            while y < size.height {
                var x = spacing / 2
                while x < size.width {
                    context.fill(
                        Path(ellipseIn: CGRect(x: x - r, y: y - r, width: dotSize, height: dotSize)),
                        with: .color(dotColor)
                    )
                    x += spacing
                }
                y += spacing
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Hard 50% checkerboard offset shadow shape (NO blurred shadows).
public struct CueCheckerShadow: View {
    public var cornerRadius: CGFloat = CueTheme.Metrics.cornerRadius
    public var offset: CGFloat = CueTheme.Metrics.shadowOffset
    public var cell: CGFloat = CueTheme.Metrics.checkerCell
    public var seed: UInt64 = CueTheme.seed(for: "checker.shadow")
    @Environment(\.colorScheme) private var colorScheme

    public init(
        cornerRadius: CGFloat = CueTheme.Metrics.cornerRadius,
        offset: CGFloat = CueTheme.Metrics.shadowOffset,
        cell: CGFloat = CueTheme.Metrics.checkerCell,
        seed: UInt64 = CueTheme.seed(for: "checker.shadow")
    ) {
        self.cornerRadius = cornerRadius
        self.offset = offset
        self.cell = cell
        self.seed = seed
    }

    public var body: some View {
        let dark = colorScheme == .dark
        Canvas { context, size in
            let rect = CGRect(x: offset, y: offset, width: max(0, size.width - offset), height: max(0, size.height - offset))
            let cgPath = CueScribblePen.roundedRect(rect, cornerRadius: cornerRadius, wobble: CueTheme.Metrics.cardWobble, seed: seed)
            let inkColor = CueTheme.Swatches.ink.color(dark: dark)
            context.clip(to: Path(cgPath))
            let cols = Int(ceil(rect.width / cell))
            let rows = Int(ceil(rect.height / cell))
            for row in 0..<rows {
                let y = rect.minY + CGFloat(row) * cell
                for col in stride(from: row & 1, to: cols, by: 2) {
                    let x = rect.minX + CGFloat(col) * cell
                    context.fill(Path(CGRect(x: x, y: y, width: cell, height: cell)), with: .color(inkColor))
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Hand-drawn wobbly rounded rectangle `Shape` for SwiftUI clipping and borders.
public struct CueWobblyRect: Shape {
    public var cornerRadius: CGFloat = CueTheme.Metrics.cornerRadius
    public var wobble: CGFloat = CueTheme.Metrics.cardWobble
    public var seed: UInt64 = CueTheme.seed(for: "wobbly.rect")
    public var anchored: Bool = false

    public init(
        cornerRadius: CGFloat = CueTheme.Metrics.cornerRadius,
        wobble: CGFloat = CueTheme.Metrics.cardWobble,
        seed: UInt64 = CueTheme.seed(for: "wobbly.rect"),
        anchored: Bool = false
    ) {
        self.cornerRadius = cornerRadius
        self.wobble = wobble
        self.seed = seed
        self.anchored = anchored
    }

    public func path(in rect: CGRect) -> Path {
        Path(CueScribblePen.roundedRect(rect, cornerRadius: cornerRadius, wobble: wobble, seed: seed, anchored: anchored))
    }
}

/// Raised Scribble card surface: `card` paper + `1.75 pt` wobbly `ink` outline + hard checker shadow.
public struct CueScribbleCard<Content: View>: View {
    public var cornerRadius: CGFloat
    public var shadowOffset: CGFloat
    public var lineWidth: CGFloat
    public var padding: CGFloat
    public var seed: UInt64
    private let content: Content
    @Environment(\.colorScheme) private var colorScheme

    public init(
        cornerRadius: CGFloat = CueTheme.Metrics.cornerRadius,
        shadowOffset: CGFloat = CueTheme.Metrics.shadowOffset,
        lineWidth: CGFloat = CueTheme.Metrics.line,
        padding: CGFloat = 16,
        seed: UInt64 = CueTheme.seed(for: "cue.card"),
        @ViewBuilder content: () -> Content
    ) {
        self.cornerRadius = cornerRadius
        self.shadowOffset = shadowOffset
        self.lineWidth = lineWidth
        self.padding = padding
        self.seed = seed
        self.content = content()
    }

    public var body: some View {
        let dark = colorScheme == .dark
        let cardColor = CueTheme.Swatches.card.color(dark: dark)
        let inkColor = CueTheme.Swatches.ink.color(dark: dark)
        let shape = CueWobblyRect(cornerRadius: cornerRadius, wobble: CueTheme.Metrics.cardWobble, seed: seed, anchored: true)

        content
            .padding(padding)
            .background {
                ZStack {
                    CueCheckerShadow(cornerRadius: cornerRadius, offset: shadowOffset, seed: seed)
                        .padding(.trailing, -shadowOffset)
                        .padding(.bottom, -shadowOffset)
                    shape.fill(cardColor)
                    shape.stroke(inkColor, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))
                }
            }
            .padding(.trailing, shadowOffset)
            .padding(.bottom, shadowOffset)
    }
}

/// Single hand-drawn red marker underline placed beneath major card and notice titles.
public struct CueTitleUnderline: View {
    public var height: CGFloat = 6
    public var lineWidth: CGFloat = CueTheme.Metrics.marker
    public var seed: UInt64 = CueTheme.seed(for: "title.underline")
    @Environment(\.colorScheme) private var colorScheme

    public init(
        height: CGFloat = 6,
        lineWidth: CGFloat = CueTheme.Metrics.marker,
        seed: UInt64 = CueTheme.seed(for: "title.underline")
    ) {
        self.height = height
        self.lineWidth = lineWidth
        self.seed = seed
    }

    public var body: some View {
        let dark = colorScheme == .dark
        Canvas { context, size in
            let path = CueScribblePen.underline(
                from: lineWidth / 2,
                to: max(lineWidth / 2, size.width - lineWidth / 2),
                y: size.height / 2,
                wobble: 0.75,
                seed: seed
            )
            context.stroke(
                Path(path),
                with: .color(CueTheme.Swatches.accent.color(dark: dark)),
                style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round)
            )
        }
        .frame(height: height)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Aere Browser's tactile Scribble button style:
/// - Primary: solid `ink` fill, `onInk` text, red zig-zag hatch while pressed.
/// - Secondary: `card` fill, `ink` text.
/// - Hover lifts `(-1, -1)`; press sinks `(+3, +3)` over a stationary hard checker shadow.
/// - `isCircled`: hand-drawn red selection loop around the button.
public struct CueScribbleButtonStyle: ButtonStyle {
    public enum Variant: Sendable {
        case primary
        case secondary
    }

    public var variant: Variant
    public var isCircled: Bool
    public var isCompact: Bool
    public var seed: UInt64

    public init(
        variant: Variant = .secondary,
        isCircled: Bool = false,
        isCompact: Bool = false,
        seed: UInt64 = CueTheme.seed(for: "cue.button")
    ) {
        self.variant = variant
        self.isCircled = isCircled
        self.isCompact = isCompact
        self.seed = seed
    }

    public func makeBody(configuration: Configuration) -> some View {
        ButtonBody(
            configuration: configuration,
            variant: variant,
            isCircled: isCircled,
            isCompact: isCompact,
            seed: seed
        )
    }

    private struct ButtonBody: View {
        let configuration: Configuration
        let variant: Variant
        let isCircled: Bool
        let isCompact: Bool
        let seed: UInt64

        @State private var isHovering = false
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.colorScheme) private var colorScheme
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            let dark = colorScheme == .dark
            let shadowOffset = isCompact ? CueTheme.Metrics.compactShadowOffset : CueTheme.Metrics.shadowOffset
            let radius = isCompact ? CueTheme.Metrics.compactCornerRadius : CueTheme.Metrics.cornerRadius
            let inkColor = CueTheme.Swatches.ink.color(dark: dark)
            let onInkColor = CueTheme.Swatches.onInk.color(dark: dark)
            let cardColor = CueTheme.Swatches.card.color(dark: dark)
            let accentColor = CueTheme.Swatches.accent.color(dark: dark)

            let fill = variant == .primary ? inkColor : cardColor
            let foreground = variant == .primary ? onInkColor : inkColor
            let faceOffset: CGFloat = {
                if configuration.isPressed { return shadowOffset - 1 }
                if isHovering && isEnabled { return -1 }
                return 0
            }()
            let shape = CueWobblyRect(cornerRadius: radius, wobble: CueTheme.Metrics.buttonWobble, seed: seed, anchored: true)

            configuration.label
                .font(CueTheme.bodyFont(size: isCompact ? 12 : 13, weight: variant == .primary ? .semibold : .medium))
                .foregroundStyle(foreground)
                .padding(.horizontal, isCompact ? 12 : 16)
                .padding(.vertical, isCompact ? 6 : 8)
                .background {
                    ZStack {
                        shape.fill(fill)
                        if variant == .primary && configuration.isPressed {
                            Canvas { ctx, size in
                                let hatch = CueScribblePen.zigzagHatch(in: CGRect(origin: .zero, size: size))
                                ctx.stroke(
                                    Path(hatch),
                                    with: .color(accentColor),
                                    style: StrokeStyle(lineWidth: CueTheme.Metrics.zigzagStroke, lineCap: .round, lineJoin: .round)
                                )
                            }
                            .clipShape(shape)
                            .allowsHitTesting(false)
                        }
                        shape.stroke(
                            inkColor,
                            style: StrokeStyle(lineWidth: CueTheme.Metrics.line, lineCap: .round, lineJoin: .round)
                        )
                        if isCircled {
                            Canvas { ctx, size in
                                let loopRect = CGRect(origin: .zero, size: size).insetBy(dx: -5, dy: -5)
                                let loopPath = CueScribblePen.loop(around: loopRect, wobble: 0.9, seed: seed &+ 77)
                                ctx.stroke(
                                    Path(loopPath),
                                    with: .color(accentColor),
                                    style: StrokeStyle(lineWidth: CueTheme.Metrics.marker, lineCap: .round, lineJoin: .round)
                                )
                            }
                            .padding(-6)
                            .allowsHitTesting(false)
                        }
                    }
                }
                .offset(x: faceOffset, y: faceOffset)
                .background(alignment: .topLeading) {
                    CueCheckerShadow(cornerRadius: radius, offset: shadowOffset, seed: seed)
                        .padding(.trailing, -shadowOffset)
                        .padding(.bottom, -shadowOffset)
                }
                .padding(.trailing, shadowOffset)
                .padding(.bottom, shadowOffset)
                .opacity(isEnabled ? 1 : 0.45)
                .animation(
                    reduceMotion ? nil : CueMotion.fastStart(duration: CueMotion.Timing.quickExit),
                    value: configuration.isPressed
                )
                .animation(
                    reduceMotion ? nil : CueMotion.fastStart(duration: CueMotion.Timing.barIn),
                    value: isHovering
                )
                .onHover { isHovering = $0 }
        }
    }
}

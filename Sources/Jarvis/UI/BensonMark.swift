import AppKit
import Combine
import SwiftUI

// MARK: - Canonical Vertical Cue Mascot

/// Poses for the vertical "Cue for Agents" index-card mascot.
public enum CueMascotPose: String, CaseIterable, Sendable {
    case resting
    case sleeping
    case listening
    case thinking
    case acting
    case confirming
    case happy
    case puzzled
}

/// SwiftUI view for the canonical vertical Cue index-card mascot (~5:6 tall portrait,
/// `-6°` tilt, bold ink outline, edge-to-edge red top rule, big vertical oval eyes with
/// paper highlights, hard 50% checkerboard shadow at ≥ 40 pt).
public struct CueMark: NSViewRepresentable {
    public var size: CGFloat = 30
    public var pose: CueMascotPose = .resting
    public var strength: Float = 1

    public init(size: CGFloat = 30, pose: CueMascotPose = .resting, strength: Float = 1) {
        self.size = size
        self.pose = pose
        self.strength = strength
    }

    /// Maps the app's working state to a canonical Cue mascot pose.
    public static func pose(phase: JarvisPhase, isRecording: Bool, isError: Bool, isPaused: Bool) -> CueMascotPose {
        if isError { return .puzzled }
        if isRecording { return .listening }
        if isPaused { return .sleeping }
        switch phase {
        case .listening: return .listening
        case .thinking: return .thinking
        case .acting: return .acting
        case .confirming: return .confirming
        default: return .resting
        }
    }

    public func makeNSView(context: Context) -> CueMarkView {
        CueMarkView(size: size)
    }

    public func updateNSView(_ view: CueMarkView, context: Context) {
        let reduced = context.environment.accessibilityReduceMotion || CueMotion.prefersReduceMotion
        view.show(pose: pose, reduceMotion: reduced, strength: strength)
    }

    public func sizeThatFits(_ proposal: ProposedViewSize, nsView: CueMarkView, context: Context) -> CGSize? {
        CGSize(width: size, height: size)
    }
}

/// The two fingertips Cue holds a card or bar edge with (matching Aere Browser's `CueFingersView`).
public struct CueFingersView: View {
    public var fingerWidth: CGFloat = 8
    public var fingerHeight: CGFloat = 10
    public var spacing: CGFloat = 44
    @Environment(\.colorScheme) private var colorScheme

    public init(fingerWidth: CGFloat = 8, fingerHeight: CGFloat = 10, spacing: CGFloat = 44) {
        self.fingerWidth = fingerWidth
        self.fingerHeight = fingerHeight
        self.spacing = spacing
    }

    public var body: some View {
        let dark = colorScheme == .dark
        let fill = CueTheme.Swatches.card.color(dark: dark)
        let stroke = CueTheme.Swatches.ink.color(dark: dark)
        HStack(spacing: spacing) {
            ForEach(0..<2, id: \.self) { _ in
                RoundedRectangle(cornerRadius: fingerWidth / 2, style: .continuous)
                    .fill(fill)
                    .overlay(
                        RoundedRectangle(cornerRadius: fingerWidth / 2, style: .continuous)
                            .stroke(stroke, lineWidth: 1.6)
                    )
                    .frame(width: fingerWidth, height: fingerHeight)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// AppKit host view for the vertical Cue index-card mascot.
/// Uses pure Core Animation layers and pauses automatically when occluded, hidden,
/// or when Reduce Motion is enabled.
public final class CueMarkView: NSView {
    private let container = CALayer()
    private let shadowLayer = CALayer()
    private let cardGroup = CALayer()
    private let cardFill = CAShapeLayer()
    private let redRule = CAShapeLayer()
    private let cardStroke = CAShapeLayer()
    private let eyesGroup = CALayer()
    private let leftEye = CAShapeLayer()
    private let leftHighlight = CAShapeLayer()
    private let rightEye = CAShapeLayer()
    private let rightHighlight = CAShapeLayer()
    private let mouthLayer = CAShapeLayer()
    private let cheekCheckLayer = CAShapeLayer()
    private let fingertipsGroup = CALayer()
    private let leftFinger = CAShapeLayer()
    private let rightFinger = CAShapeLayer()

    // Pose-specific accessory layers
    private let ribbonsLayer = CALayer()
    private let ribbonArcs = (0..<3).map { _ in CAShapeLayer() }
    private let thoughtGroup = CALayer()
    private let thoughtBubble1 = CAShapeLayer()
    private let thoughtBubble2 = CAShapeLayer()
    private let thoughtCloud = CAShapeLayer()
    private let thoughtDots = (0..<3).map { _ in CAShapeLayer() }
    private let speedTicks = CAShapeLayer()
    private let sleepZ1 = CATextLayer()
    private let sleepZ2 = CATextLayer()
    private let puzzledMark = CATextLayer()

    private var pose: CueMascotPose = .resting
    private var reduceMotion = false
    private var voiceSubscription: AnyCancellable?
    nonisolated(unsafe) private var occlusionObserver: NSObjectProtocol?
    private var lastDarkMode: Bool?

    private var cardRect: CGRect = .zero
    private var cardCorner: CGFloat = 4
    private var baseTilt: CGFloat = -6 * .pi / 180

    public init(size: CGFloat) {
        super.init(frame: CGRect(x: 0, y: 0, width: size, height: size))
        wantsLayer = true
        container.frame = bounds
        container.allowsGroupOpacity = true
        layer?.addSublayer(container)

        buildHierarchy()
        layoutGeometry(for: bounds.size)
        updateColors(force: true)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    deinit {
        if let observer = occlusionObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    public override var isFlipped: Bool { true }
    public override func hitTest(_ point: NSPoint) -> NSView? { nil }

    public override func layout() {
        super.layout()
        guard bounds.size != container.bounds.size else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        container.frame = bounds
        layoutGeometry(for: bounds.size)
        CATransaction.commit()
        updateColors(force: true)
        applyPoseGeometry()
    }

    public override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors(force: true)
    }

    public override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        let scale = window?.backingScaleFactor ?? 2
        for l in [container, shadowLayer, cardFill, redRule, cardStroke, leftEye, leftHighlight, rightEye, rightHighlight, mouthLayer, cheekCheckLayer, leftFinger, rightFinger, thoughtBubble1, thoughtBubble2, thoughtCloud, speedTicks, sleepZ1, sleepZ2, puzzledMark] + ribbonArcs + thoughtDots {
            l.contentsScale = scale
        }
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let observer = occlusionObserver {
            NotificationCenter.default.removeObserver(observer)
            occlusionObserver = nil
        }
        if let window {
            occlusionObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didChangeOcclusionStateNotification,
                object: window,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in
                    self?.refreshAnimationState()
                }
            }
        }
        refreshAnimationState()
    }

    public func show(pose: CueMascotPose, reduceMotion: Bool, strength: Float = 1) {
        let changedPose = pose != self.pose
        let changedReduce = reduceMotion != self.reduceMotion
        self.pose = pose
        self.reduceMotion = reduceMotion

        if strength != container.opacity {
            CATransaction.begin()
            CATransaction.setAnimationDuration(CueMotion.Timing.morph)
            container.opacity = strength
            CATransaction.commit()
        }

        if changedPose || changedReduce {
            applyPoseGeometry()
            refreshAnimationState()
        }
    }

    private func buildHierarchy() {
        // Accessories behind card
        container.addSublayer(ribbonsLayer)
        for arc in ribbonArcs {
            arc.fillColor = nil
            arc.lineCap = .round
            ribbonsLayer.addSublayer(arc)
        }
        container.addSublayer(speedTicks)
        speedTicks.fillColor = nil
        speedTicks.lineCap = .round

        // Hard 50% checkerboard offset shadow (shown at >= 40 pt)
        container.addSublayer(shadowLayer)

        // Main tilted index card
        container.addSublayer(cardGroup)
        cardGroup.addSublayer(cardFill)
        cardGroup.addSublayer(redRule)
        cardGroup.addSublayer(cardStroke)
        cardGroup.addSublayer(eyesGroup)
        eyesGroup.addSublayer(leftEye)
        eyesGroup.addSublayer(leftHighlight)
        eyesGroup.addSublayer(rightEye)
        eyesGroup.addSublayer(rightHighlight)
        cardGroup.addSublayer(mouthLayer)
        cardGroup.addSublayer(cheekCheckLayer)

        // Card styling
        cardStroke.fillColor = nil
        cardStroke.lineJoin = .round
        cardStroke.lineCap = .round
        redRule.fillColor = nil
        redRule.lineCap = .butt
        mouthLayer.fillColor = nil
        mouthLayer.lineCap = .round
        mouthLayer.lineJoin = .round
        cheekCheckLayer.fillColor = nil
        cheekCheckLayer.lineCap = .round
        cheekCheckLayer.lineJoin = .round

        // Peeking fingertips for .confirming
        container.addSublayer(fingertipsGroup)
        for finger in [leftFinger, rightFinger] {
            finger.lineCap = .round
            finger.lineJoin = .round
            fingertipsGroup.addSublayer(finger)
        }

        // Thought cloud for .thinking
        container.addSublayer(thoughtGroup)
        for b in [thoughtBubble1, thoughtBubble2, thoughtCloud] {
            b.lineCap = .round
            b.lineJoin = .round
            thoughtGroup.addSublayer(b)
        }
        for dot in thoughtDots {
            thoughtGroup.addSublayer(dot)
        }

        // Sleep z z and puzzled ?
        for textLayer in [sleepZ1, sleepZ2, puzzledMark] {
            textLayer.alignmentMode = .center
            textLayer.contentsScale = NSScreen.main?.backingScaleFactor ?? 2
            container.addSublayer(textLayer)
        }
        sleepZ1.string = "z"
        sleepZ2.string = "z"
        puzzledMark.string = "?"
    }

    private func layoutGeometry(for size: CGSize) {
        let s = min(size.width, size.height)
        guard s > 0 else { return }

        // Canonical 5:6 tall portrait vertical Cue card
        let cardW = s * 0.62
        let cardH = cardW * (6.0 / 5.0)
        cardRect = CGRect(
            x: (size.width - cardW) / 2,
            y: (size.height - cardH) / 2 + s * 0.03,
            width: cardW,
            height: cardH
        )
        cardCorner = max(2.2, cardW * 0.14)
        let strokeW = max(1.2, s < 26 ? cardW * 0.095 : cardW * 0.075)
        let ruleY = cardRect.minY + cardRect.height * 0.21
        let ruleW = max(1.6, cardW * 0.092)

        cardGroup.bounds = CGRect(origin: .zero, size: size)
        cardGroup.position = CGPoint(x: size.width / 2, y: size.height / 2)

        // Anchor eyesGroup on the eyes' vertical midline so natural blinks scale cleanly in place
        let eyeMidY = cardRect.minY + cardRect.height * 0.48
        eyesGroup.bounds = CGRect(origin: .zero, size: size)
        eyesGroup.anchorPoint = CGPoint(x: 0.5, y: size.height > 0 ? eyeMidY / size.height : 0.5)
        eyesGroup.position = CGPoint(x: size.width / 2, y: eyeMidY)

        let cardPath = CGPath(roundedRect: cardRect, cornerWidth: cardCorner, cornerHeight: cardCorner, transform: nil)
        cardFill.path = cardPath
        cardStroke.path = cardPath
        cardStroke.lineWidth = strokeW

        // Edge-to-edge red top rule clipped cleanly inside card
        let ruleMask = CAShapeLayer()
        ruleMask.path = cardPath
        redRule.mask = ruleMask
        let rulePath = CGMutablePath()
        rulePath.move(to: CGPoint(x: cardRect.minX - 2, y: ruleY))
        rulePath.addLine(to: CGPoint(x: cardRect.maxX + 2, y: ruleY))
        redRule.path = rulePath
        redRule.lineWidth = ruleW

        // Hard 50% checkerboard offset shadow only at >= 40 pt
        if s >= 40 {
            let shadowOffset = max(2.5, s * 0.045)
            shadowLayer.isHidden = false
            shadowLayer.frame = CGRect(origin: .zero, size: size)
            shadowLayer.contents = renderCheckerShadowImage(
                size: size,
                cardRect: cardRect.offsetBy(dx: shadowOffset, dy: shadowOffset),
                cornerRadius: cardCorner,
                tilt: baseTilt,
                dark: CueTheme.Swatch.isDark(effectiveAppearance)
            )
        } else {
            shadowLayer.isHidden = true
            shadowLayer.contents = nil
        }

        // Small red checkmark tucked neatly on Cue's right cheek (never covering eyes!)
        let checkSize = cardW * 0.24
        let checkRect = CGRect(
            x: cardRect.maxX - checkSize - cardW * 0.09,
            y: cardRect.minY + cardH * 0.62,
            width: checkSize,
            height: checkSize
        )
        cheekCheckLayer.path = CueScribblePen.checkmark(in: checkRect, wobble: 0.25, seed: CueTheme.seed(for: "cue.cheek.check"))
        cheekCheckLayer.lineWidth = max(1.5, cardW * 0.068)

        // Peeking fingertips along the bottom edge
        let fingerW = max(3.5, cardW * 0.16)
        let fingerH = max(4.5, cardW * 0.20)
        let fingerY = cardRect.maxY - fingerH * 0.42
        let lfRect = CGRect(x: cardRect.minX + cardW * 0.17, y: fingerY, width: fingerW, height: fingerH)
        let rfRect = CGRect(x: cardRect.maxX - cardW * 0.17 - fingerW, y: fingerY, width: fingerW, height: fingerH)
        leftFinger.path = CGPath(roundedRect: lfRect, cornerWidth: fingerW / 2, cornerHeight: fingerW / 2, transform: nil)
        rightFinger.path = CGPath(roundedRect: rfRect, cornerWidth: fingerW / 2, cornerHeight: fingerW / 2, transform: nil)
        let fingerStroke = max(1.0, strokeW * 0.72)
        leftFinger.lineWidth = fingerStroke
        rightFinger.lineWidth = fingerStroke

        // Acoustic ink ribbons curving around left/right edges for .listening
        ribbonsLayer.frame = CGRect(origin: .zero, size: size)
        let ribbonCenter = CGPoint(x: cardRect.midX, y: cardRect.midY)
        for (i, arc) in ribbonArcs.enumerated() {
            let r = cardW * (0.64 + CGFloat(i) * 0.15)
            arc.path = CueScribblePen.acousticRibbon(
                center: ribbonCenter,
                radius: r,
                startAngle: -.pi * 0.28,
                endAngle: .pi * 0.24,
                wobble: 0.55,
                seed: CueTheme.seed(for: "cue.ribbon.\(i)")
            )
            arc.lineWidth = max(1.1, strokeW * 0.62)
        }

        // Speed ticks for .acting
        let tickPath = CGMutablePath()
        for idx in 0..<3 {
            let y = cardRect.minY + cardH * (0.34 + CGFloat(idx) * 0.18)
            let len = cardW * (idx == 1 ? 0.18 : 0.12)
            tickPath.move(to: CGPoint(x: cardRect.minX - cardW * 0.12, y: y))
            tickPath.addLine(to: CGPoint(x: cardRect.minX - cardW * 0.12 - len, y: y + len * 0.2))
        }
        speedTicks.path = tickPath
        speedTicks.lineWidth = max(1.2, strokeW * 0.65)

        // Thought cloud rising from top-right for .thinking
        let b1R = max(1.6, cardW * 0.05)
        let b2R = max(2.2, cardW * 0.072)
        let b1Center = CGPoint(x: cardRect.maxX - cardW * 0.02, y: cardRect.minY + cardH * 0.08)
        let b2Center = CGPoint(x: cardRect.maxX + cardW * 0.06, y: cardRect.minY - cardH * 0.01)
        thoughtBubble1.path = CGPath(ellipseIn: CGRect(x: b1Center.x - b1R, y: b1Center.y - b1R, width: b1R * 2, height: b1R * 2), transform: nil)
        thoughtBubble2.path = CGPath(ellipseIn: CGRect(x: b2Center.x - b2R, y: b2Center.y - b2R, width: b2R * 2, height: b2R * 2), transform: nil)
        let cloudRect = CGRect(x: cardRect.maxX - cardW * 0.10, y: max(1, cardRect.minY - cardH * 0.30), width: cardW * 0.42, height: cardH * 0.24)
        thoughtCloud.path = CueScribblePen.thoughtCloud(in: cloudRect, wobble: 0.35, seed: CueTheme.seed(for: "cue.thought"))
        let cloudStroke = max(1.0, strokeW * 0.65)
        for b in [thoughtBubble1, thoughtBubble2, thoughtCloud] { b.lineWidth = cloudStroke }
        let dotR = max(1.0, cloudRect.height * 0.11)
        for (i, dot) in thoughtDots.enumerated() {
            let x = cloudRect.midX + (CGFloat(i) - 1) * dotR * 3.1
            let y = cloudRect.midY
            dot.path = CGPath(ellipseIn: CGRect(x: x - dotR, y: y - dotR, width: dotR * 2, height: dotR * 2), transform: nil)
        }

        // Sleep z z and puzzled ?
        let zFont1 = CueTheme.nsTitleFont(size: max(6, cardW * 0.22))
        let zFont2 = CueTheme.nsTitleFont(size: max(7, cardW * 0.28))
        sleepZ1.font = zFont1
        sleepZ1.fontSize = zFont1.pointSize
        sleepZ1.frame = CGRect(x: cardRect.maxX - cardW * 0.08, y: max(0, cardRect.minY - cardH * 0.06), width: cardW * 0.32, height: cardW * 0.32)

        sleepZ2.font = zFont2
        sleepZ2.fontSize = zFont2.pointSize
        sleepZ2.frame = CGRect(x: cardRect.maxX + cardW * 0.04, y: max(0, cardRect.minY - cardH * 0.20), width: cardW * 0.36, height: cardW * 0.36)

        let qFont = CueTheme.nsTitleFont(size: max(8, cardW * 0.42))
        puzzledMark.font = qFont
        puzzledMark.fontSize = qFont.pointSize
        puzzledMark.frame = CGRect(x: cardRect.maxX - cardW * 0.10, y: max(0, cardRect.minY - cardH * 0.20), width: cardW * 0.42, height: cardW * 0.48)
    }

    private func updateColors(force: Bool = false) {
        let dark = CueTheme.Swatch.isDark(effectiveAppearance)
        guard force || dark != lastDarkMode else { return }
        lastDarkMode = dark

        let cardColor = CueTheme.Swatches.card.cgColor(dark: dark)
        let inkColor = CueTheme.Swatches.ink.cgColor(dark: dark)
        let inkSec = CueTheme.Swatches.inkSecondary.cgColor(dark: dark)
        let accentColor = CueTheme.Swatches.accent.cgColor(dark: dark)

        cardFill.fillColor = cardColor
        cardStroke.strokeColor = inkColor
        redRule.strokeColor = accentColor
        leftHighlight.fillColor = cardColor
        rightHighlight.fillColor = cardColor
        mouthLayer.strokeColor = inkColor
        cheekCheckLayer.strokeColor = accentColor

        for finger in [leftFinger, rightFinger] {
            finger.fillColor = cardColor
            finger.strokeColor = inkColor
        }
        for arc in ribbonArcs { arc.strokeColor = accentColor }
        speedTicks.strokeColor = inkColor
        for b in [thoughtBubble1, thoughtBubble2, thoughtCloud] {
            b.fillColor = cardColor
            b.strokeColor = inkColor
        }
        for dot in thoughtDots { dot.fillColor = accentColor }
        sleepZ1.foregroundColor = inkSec
        sleepZ2.foregroundColor = inkSec
        puzzledMark.foregroundColor = accentColor

        if !shadowLayer.isHidden, bounds.width >= 40 {
            let s = min(bounds.width, bounds.height)
            let shadowOffset = max(2.5, s * 0.045)
            shadowLayer.contents = renderCheckerShadowImage(
                size: bounds.size,
                cardRect: cardRect.offsetBy(dx: shadowOffset, dy: shadowOffset),
                cornerRadius: cardCorner,
                tilt: baseTilt,
                dark: dark
            )
        }
        applyPoseGeometry()
    }

    private func applyPoseGeometry() {
        let dark = CueTheme.Swatch.isDark(effectiveAppearance)
        let inkColor = CueTheme.Swatches.ink.cgColor(dark: dark)

        let eyeW = cardRect.width * 0.24
        let eyeH = cardRect.height * 0.255
        let eyeY = cardRect.minY + cardRect.height * 0.48
        let lx = cardRect.minX + cardRect.width * 0.31
        let rx = cardRect.minX + cardRect.width * 0.69
        let strokeW = max(1.3, cardRect.width * 0.072)

        // Reset accessory visibility
        ribbonsLayer.isHidden = pose != .listening
        thoughtGroup.isHidden = pose != .thinking
        speedTicks.isHidden = pose != .acting
        fingertipsGroup.isHidden = pose != .confirming
        cheekCheckLayer.isHidden = pose != .happy
        sleepZ1.isHidden = pose != .sleeping
        sleepZ2.isHidden = pose != .sleeping
        puzzledMark.isHidden = pose != .puzzled

        // Tilt per pose
        switch pose {
        case .resting: baseTilt = -6 * .pi / 180
        case .sleeping: baseTilt = -6 * .pi / 180
        case .listening: baseTilt = -2 * .pi / 180
        case .thinking: baseTilt = -5 * .pi / 180
        case .acting: baseTilt = -8 * .pi / 180
        case .confirming: baseTilt = 0
        case .happy: baseTilt = -4 * .pi / 180
        case .puzzled: baseTilt = 7 * .pi / 180
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        cardGroup.transform = CATransform3DMakeRotation(baseTilt, 0, 0, 1)
        CATransaction.commit()

        let gazeShift: CGPoint = {
            switch pose {
            case .thinking: return CGPoint(x: eyeW * 0.16, y: -eyeH * 0.14)
            case .acting: return CGPoint(x: eyeW * 0.08, y: eyeH * 0.05)
            case .puzzled: return CGPoint(x: eyeW * 0.12, y: -eyeH * 0.08)
            default: return .zero
            }
        }()

        // Configure eyes & mouth per pose
        mouthLayer.path = nil
        switch pose {
        case .resting:
            // Awake, alert, and friendly: open vertical oval eyes + subtle warm smile
            setOpenOvalEyes(eyeW: eyeW, eyeH: eyeH, eyeY: eyeY, lx: lx, rx: rx, gaze: .zero, inkColor: inkColor)
            let smile = CGMutablePath()
            let my = eyeY + eyeH * 0.58
            smile.move(to: CGPoint(x: cardRect.midX - cardRect.width * 0.11, y: my))
            smile.addQuadCurve(
                to: CGPoint(x: cardRect.midX + cardRect.width * 0.11, y: my),
                control: CGPoint(x: cardRect.midX, y: my + eyeH * 0.17)
            )
            mouthLayer.path = smile
            mouthLayer.lineWidth = strokeW * 0.78

        case .sleeping:
            // Closed sleepy arcs (︶ ︶)
            for (layer, highlight, x) in [(leftEye, leftHighlight, lx), (rightEye, rightHighlight, rx)] {
                let p = CGMutablePath()
                p.move(to: CGPoint(x: x - eyeW * 0.44, y: eyeY))
                p.addQuadCurve(to: CGPoint(x: x + eyeW * 0.44, y: eyeY), control: CGPoint(x: x, y: eyeY + eyeH * 0.18))
                layer.path = p
                layer.fillColor = nil
                layer.strokeColor = inkColor
                layer.lineWidth = strokeW
                layer.lineCap = .round
                highlight.isHidden = true
            }

        case .happy:
            // Joyful ^ ^ eyes + warm smile + small red checkmark on right cheek
            for (layer, highlight, x) in [(leftEye, leftHighlight, lx), (rightEye, rightHighlight, rx)] {
                let p = CGMutablePath()
                p.move(to: CGPoint(x: x - eyeW * 0.42, y: eyeY + eyeH * 0.08))
                p.addQuadCurve(to: CGPoint(x: x + eyeW * 0.42, y: eyeY + eyeH * 0.08), control: CGPoint(x: x, y: eyeY - eyeH * 0.30))
                layer.path = p
                layer.fillColor = nil
                layer.strokeColor = inkColor
                layer.lineWidth = strokeW
                layer.lineCap = .round
                highlight.isHidden = true
            }
            let smile = CGMutablePath()
            let my = eyeY + eyeH * 0.56
            smile.move(to: CGPoint(x: cardRect.midX - cardRect.width * 0.16, y: my))
            smile.addQuadCurve(
                to: CGPoint(x: cardRect.midX + cardRect.width * 0.16, y: my),
                control: CGPoint(x: cardRect.midX, y: my + eyeH * 0.28)
            )
            mouthLayer.path = smile
            mouthLayer.lineWidth = strokeW * 0.85

        case .puzzled:
            setOpenOvalEyes(eyeW: eyeW, eyeH: eyeH, eyeY: eyeY, lx: lx, rx: rx, gaze: gazeShift, inkColor: inkColor)
            let wavy = CGMutablePath()
            let my = eyeY + eyeH * 0.58
            let mw = cardRect.width * 0.20
            wavy.move(to: CGPoint(x: cardRect.midX - mw / 2, y: my))
            wavy.addCurve(
                to: CGPoint(x: cardRect.midX + mw / 2, y: my),
                control1: CGPoint(x: cardRect.midX - mw / 6, y: my - eyeH * 0.12),
                control2: CGPoint(x: cardRect.midX + mw / 6, y: my + eyeH * 0.12)
            )
            mouthLayer.path = wavy
            mouthLayer.lineWidth = strokeW * 0.78

        default:
            setOpenOvalEyes(eyeW: eyeW, eyeH: eyeH, eyeY: eyeY, lx: lx, rx: rx, gaze: gazeShift, inkColor: inkColor)
        }
    }

    private func setOpenOvalEyes(
        eyeW: CGFloat,
        eyeH: CGFloat,
        eyeY: CGFloat,
        lx: CGFloat,
        rx: CGFloat,
        gaze: CGPoint,
        inkColor: CGColor
    ) {
        let hiR = eyeW * 0.24
        for (layer, highlight, x) in [(leftEye, leftHighlight, lx), (rightEye, rightHighlight, rx)] {
            let ex = x + gaze.x
            let ey = eyeY + gaze.y
            layer.path = CGPath(ellipseIn: CGRect(x: ex - eyeW / 2, y: ey - eyeH / 2, width: eyeW, height: eyeH), transform: nil)
            layer.fillColor = inkColor
            layer.strokeColor = nil
            highlight.isHidden = false
            highlight.path = CGPath(
                ellipseIn: CGRect(
                    x: ex + eyeW * 0.11 - hiR,
                    y: ey - eyeH * 0.18 - hiR,
                    width: hiR * 2,
                    height: hiR * 2
                ),
                transform: nil
            )
        }
    }

    private func refreshAnimationState() {
        voiceSubscription = nil
        let allLayers: [CALayer] = [cardGroup, eyesGroup, redRule, ribbonsLayer, thoughtGroup, speedTicks, sleepZ1, sleepZ2, puzzledMark] + ribbonArcs + thoughtDots
        allLayers.forEach { $0.removeAllAnimations() }

        guard !reduceMotion,
              let window,
              window.occlusionState.contains(.visible)
        else { return }

        switch pose {
        case .resting:
            // Gentle breathing float
            let float = CABasicAnimation(keyPath: "transform.translation.y")
            float.fromValue = 0
            float.toValue = -1.6
            float.duration = 2.6
            float.autoreverses = true
            float.repeatCount = .infinity
            float.timingFunction = CueMotion.softStartTimingFunction
            cardGroup.add(float, forKey: "cue.float")

            let breath = CABasicAnimation(keyPath: "transform.scale")
            breath.fromValue = 1.0
            breath.toValue = 1.02
            breath.duration = 2.6
            breath.autoreverses = true
            breath.repeatCount = .infinity
            breath.timingFunction = CueMotion.softStartTimingFunction
            cardGroup.add(breath, forKey: "cue.motion")

            // Natural eye blink every ~4.0 s
            let blink = CAKeyframeAnimation(keyPath: "transform.scale.y")
            blink.values = [1.0, 1.0, 0.08, 1.0, 1.0]
            blink.keyTimes = [0.0, 0.92, 0.955, 0.985, 1.0]
            blink.duration = 4.0
            blink.repeatCount = .infinity
            blink.timingFunctions = [
                CAMediaTimingFunction(name: .linear),
                CueMotion.fastStartTimingFunction,
                CueMotion.softStartTimingFunction,
                CAMediaTimingFunction(name: .linear)
            ]
            eyesGroup.add(blink, forKey: "cue.blink")

        case .sleeping:
            let breath = CABasicAnimation(keyPath: "transform.scale")
            breath.fromValue = 1.0
            breath.toValue = 1.03
            breath.duration = 2.4
            breath.autoreverses = true
            breath.repeatCount = .infinity
            breath.timingFunction = CueMotion.softStartTimingFunction
            cardGroup.add(breath, forKey: "cue.motion")

            for (idx, z) in [sleepZ1, sleepZ2].enumerated() {
                let drift = CABasicAnimation(keyPath: "transform.translation.y")
                drift.fromValue = 0
                drift.toValue = -4
                drift.duration = 1.8
                drift.autoreverses = true
                drift.repeatCount = .infinity
                drift.timeOffset = Double(idx) * 0.6
                drift.timingFunction = CueMotion.softStartTimingFunction
                z.add(drift, forKey: "cue.z")
            }

        case .listening:
            voiceSubscription = VoiceMeterState.shared.$level
                .receive(on: DispatchQueue.main)
                .sink { [weak self] level in
                    guard let self else { return }
                    let v = CGFloat(max(0, min(1, level)))
                    CATransaction.begin()
                    CATransaction.setAnimationDuration(CueMotion.Timing.barIn)
                    self.redRule.lineWidth = max(1.6, self.cardRect.width * (0.092 + v * 0.04))
                    for (i, arc) in self.ribbonArcs.enumerated() {
                        let s = 0.9 + v * (0.14 + CGFloat(i) * 0.08)
                        arc.opacity = Float(0.35 + v * 0.65)
                        arc.transform = CATransform3DMakeScale(s, s, 1)
                    }
                    CATransaction.commit()
                }

        case .thinking:
            for (idx, dot) in thoughtDots.enumerated() {
                let bounce = CABasicAnimation(keyPath: "opacity")
                bounce.fromValue = 0.25
                bounce.toValue = 1.0
                bounce.duration = 0.75
                bounce.autoreverses = true
                bounce.repeatCount = .infinity
                bounce.timeOffset = Double(idx) * 0.22
                bounce.timingFunction = CueMotion.fastStartTimingFunction
                dot.add(bounce, forKey: "cue.think")
            }

        case .acting:
            let lunge = CAKeyframeAnimation(keyPath: "transform.translation.x")
            lunge.values = [0, 2.2, -1.0, 0]
            lunge.keyTimes = [0, 0.35, 0.72, 1]
            lunge.duration = 0.85
            lunge.repeatCount = .infinity
            lunge.timingFunctions = [CueMotion.fastStartTimingFunction, CueMotion.exitTimingFunction, CueMotion.fastStartTimingFunction]
            cardGroup.add(lunge, forKey: "cue.act")

        case .confirming:
            let perk = CABasicAnimation(keyPath: "transform.translation.y")
            perk.fromValue = 0
            perk.toValue = -1.6
            perk.duration = 1.4
            perk.autoreverses = true
            perk.repeatCount = .infinity
            perk.timingFunction = CueMotion.softStartTimingFunction
            cardGroup.add(perk, forKey: "cue.confirm")

        case .happy:
            let hop = CAKeyframeAnimation(keyPath: "transform.translation.y")
            hop.values = [0, -3.5, 0]
            hop.keyTimes = [0, 0.45, 1]
            hop.duration = 0.9
            hop.repeatCount = .infinity
            hop.timingFunctions = [CueMotion.fastStartTimingFunction, CueMotion.exitTimingFunction]
            cardGroup.add(hop, forKey: "cue.happy")

        case .puzzled:
            let bob = CABasicAnimation(keyPath: "transform.translation.y")
            bob.fromValue = 0
            bob.toValue = -2.5
            bob.duration = 1.1
            bob.autoreverses = true
            bob.repeatCount = .infinity
            bob.timingFunction = CueMotion.softStartTimingFunction
            puzzledMark.add(bob, forKey: "cue.puzzled")
        }
    }

    private func renderCheckerShadowImage(
        size: CGSize,
        cardRect: CGRect,
        cornerRadius: CGFloat,
        tilt: CGFloat,
        dark: Bool
    ) -> CGImage? {
        let scale = window?.backingScaleFactor ?? 2
        let w = max(1, Int((size.width * scale).rounded(.up)))
        let h = max(1, Int((size.height * scale).rounded(.up)))
        guard let ctx = CGContext(
            data: nil,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }

        ctx.scaleBy(x: scale, y: scale)
        // Flip to top-left origin to match layer coordinates
        ctx.translateBy(x: 0, y: size.height)
        ctx.scaleBy(x: 1, y: -1)

        ctx.translateBy(x: size.width / 2, y: size.height / 2)
        ctx.rotate(by: tilt)
        ctx.translateBy(x: -size.width / 2, y: -size.height / 2)

        let path = CGPath(roundedRect: cardRect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)
        CueTextures.fillChecker(in: ctx, path: path, color: CueTheme.Swatches.ink.cgColor(dark: dark))
        return ctx.makeImage()
    }
}

// MARK: - Legacy BensonMark Wrapper (now renders vertical Cue mascot)

/// Legacy `BensonMark` SwiftUI API preserved for Wave 1 compatibility.
/// Every SwiftUI caller now renders the canonical vertical Cue index-card mascot (`CueMarkView`).
struct BensonMark: NSViewRepresentable {
    enum Palette: CaseIterable {
        /// Resting, listening, thinking and working.
        case blue
        /// Waiting for the user, or paused.
        case amber
        /// An error, or a screen recording.
        case red
        /// Not listening: the same blue, dimmed.
        case softBlue

        /// From the outside in (preserved for legacy `BensonMarkView` contract).
        fileprivate var colors: [UInt32] {
            switch self {
            case .blue: return [0x0552D6, 0x0F74F5, 0x3A9BFF, 0x7CC2FF]
            case .amber: return [0xD97400, 0xF58F0A, 0xFFA62B, 0xFFC05C]
            case .red: return [0x8C1710, 0xC42C20, 0xEE4D3E, 0xFF8D80]
            case .softBlue: return [0x123C80, 0x1D569F, 0x3B78BF, 0x74A3D8]
            }
        }
    }

    enum Motion {
        case still
        /// The rings grow with the voice.
        case voice
        /// The rings grow and shrink slowly.
        case breathing
        /// The pointer makes a small tap.
        case tapping
        /// The rings fade in and out gently.
        case pulsing
    }

    var size: CGFloat = 30
    var palette: Palette = .blue
    var motion: Motion = .still
    var showsPointer = true
    var strength: Float = 1

    /// Maps legacy `Palette` + `Motion` onto the canonical vertical Cue pose.
    static func cuePose(palette: Palette, motion: Motion) -> CueMascotPose {
        switch (palette, motion) {
        case (.red, .still): return .puzzled
        case (.red, _): return .listening
        case (.amber, .pulsing): return .confirming
        case (.amber, .still): return .sleeping
        case (.amber, _): return .resting
        case (_, .voice): return .listening
        case (_, .breathing): return .thinking
        case (_, .tapping): return .acting
        case (_, .pulsing): return .confirming
        case (.softBlue, .still): return .sleeping
        case (.softBlue, _), (.blue, .still): return .resting
        }
    }

    /// What the working bar shows for each state.
    static func look(phase: JarvisPhase, isRecording: Bool, isError: Bool, isPaused: Bool) -> (palette: Palette, motion: Motion) {
        if isError { return (.red, .still) }
        if isRecording { return (.red, .breathing) }
        if isPaused { return (.amber, .still) }
        switch phase {
        case .listening: return (.blue, .voice)
        case .thinking: return (.blue, .breathing)
        case .acting: return (.blue, .tapping)
        case .confirming: return (.amber, .pulsing)
        default: return (.blue, .still)
        }
    }

    func makeNSView(context: Context) -> CueMarkView {
        CueMarkView(size: size)
    }

    func updateNSView(_ view: CueMarkView, context: Context) {
        let reduced = context.environment.accessibilityReduceMotion || CueMotion.prefersReduceMotion
        view.show(pose: Self.cuePose(palette: palette, motion: motion), reduceMotion: reduced, strength: strength)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: CueMarkView, context: Context) -> CGSize? {
        CGSize(width: size, height: size)
    }
}

/// Legacy Core Animation ring view retained to keep `BensonMarkTests` passing unmodified.
final class BensonMarkView: NSView {
    private static let side: CGFloat = 26
    private static let tip: CGFloat = 8.6
    private static let radii: [CGFloat] = [17.5, 12, 7]

    private let disc = CALayer()
    private let rings = radii.map { _ in CALayer() }
    private let pointer = CAShapeLayer()
    private var palette: BensonMark.Palette?
    private var motion = BensonMark.Motion.still
    private var voice: AnyCancellable?

    init(size: CGFloat, showsPointer: Bool) {
        super.init(frame: CGRect(x: 0, y: 0, width: size, height: size))
        wantsLayer = true
        let scale = size / Self.side
        let tip = CGPoint(x: Self.tip * scale, y: Self.tip * scale)

        disc.frame = bounds
        disc.cornerRadius = size / 2
        disc.masksToBounds = true
        disc.allowsGroupOpacity = true
        layer?.addSublayer(disc)
        for (ring, radius) in zip(rings, Self.radii) {
            ring.bounds = CGRect(x: 0, y: 0, width: radius * 2 * scale, height: radius * 2 * scale)
            ring.cornerRadius = radius * scale
            ring.position = tip
            disc.addSublayer(ring)
        }

        guard showsPointer else { return }
        let length = 11.6 * scale
        let path = CGMutablePath()
        path.addLines(between: [
            .zero,
            CGPoint(x: length, y: 0.36 * length),
            CGPoint(x: 0.555 * length, y: 0.555 * length),
            CGPoint(x: 0.36 * length, y: length)
        ])
        path.closeSubpath()
        pointer.path = path
        pointer.fillColor = .white
        pointer.strokeColor = .white
        pointer.lineWidth = 1.5 * scale
        pointer.lineJoin = .round
        pointer.position = tip
        disc.addSublayer(pointer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        pointer.contentsScale = window?.backingScaleFactor ?? 2
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        startMotion()
    }

    func show(_ palette: BensonMark.Palette, motion: BensonMark.Motion, strength: Float = 1) {
        if strength != disc.opacity {
            Self.change(seconds: self.palette == nil ? 0 : 0.2) { disc.opacity = strength }
        }
        if palette != self.palette {
            let isFirst = self.palette == nil
            self.palette = palette
            Self.change(seconds: isFirst ? 0 : 0.2) {
                for (layer, hex) in zip([disc] + rings, palette.colors) {
                    layer.backgroundColor = CGColor(
                        srgbRed: CGFloat(hex >> 16 & 0xFF) / 255,
                        green: CGFloat(hex >> 8 & 0xFF) / 255,
                        blue: CGFloat(hex & 0xFF) / 255,
                        alpha: 1
                    )
                }
            }
        }
        if motion != self.motion {
            self.motion = motion
            startMotion()
        }
    }

    private func startMotion() {
        voice = nil
        (rings + [pointer]).forEach { $0.removeAllAnimations() }
        if motion != .voice { setRingScales([1, 1, 1], seconds: 0.2) }
        guard window != nil else { return }

        switch motion {
        case .still:
            break
        case .voice:
            voice = VoiceMeterState.shared.$level.sink { [weak self] level in
                let v = CGFloat(level)
                self?.setRingScales([0.88 + v * 0.22, 0.78 + v * 0.42, 0.65 + v * 0.75], seconds: 0.12)
            }
        case .breathing:
            animateRings("transform.scale", from: 0.76, to: 1.16, seconds: 1.5, stagger: 0.4)
        case .pulsing:
            animateRings("opacity", from: 0.35, to: 1, seconds: 1.3, stagger: 0.3)
        case .tapping:
            let point = bounds.width / Self.side
            let tap = CAKeyframeAnimation(keyPath: "transform")
            tap.keyTimes = [0, 0.46, 0.58, 0.68, 0.8, 1]
            tap.values = [
                CATransform3DIdentity,
                CATransform3DIdentity,
                CATransform3DMakeTranslation(1.4 * point, 1.4 * point, 0),
                CATransform3DScale(CATransform3DMakeTranslation(-1.6 * point, -1.6 * point, 0), 0.93, 0.93, 1),
                CATransform3DIdentity,
                CATransform3DIdentity
            ]
            tap.timingFunctions = Array(repeating: CAMediaTimingFunction(controlPoints: 0.4, 0, 0.2, 1), count: 5)
            tap.duration = 1.7
            tap.repeatCount = .infinity
            pointer.add(tap, forKey: "motion")
        }
    }

    private func animateRings(_ keyPath: String, from: CGFloat, to: CGFloat, seconds: Double, stagger: Double) {
        for (index, ring) in rings.reversed().enumerated() {
            let animation = CABasicAnimation(keyPath: keyPath)
            animation.fromValue = from
            animation.toValue = to
            animation.duration = seconds
            animation.autoreverses = true
            animation.repeatCount = .infinity
            animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            animation.timeOffset = stagger * Double(index)
            ring.add(animation, forKey: "motion")
        }
    }

    private func setRingScales(_ scales: [CGFloat], seconds: Double) {
        Self.change(seconds: window == nil ? 0 : seconds) {
            for (ring, scale) in zip(rings, scales) { ring.transform = CATransform3DMakeScale(scale, scale, 1) }
        }
    }

    private static func change(seconds: Double, _ body: () -> Void) {
        CATransaction.begin()
        CATransaction.setAnimationDuration(seconds)
        CATransaction.setDisableActions(seconds == 0)
        body()
        CATransaction.commit()
    }
}

extension BensonMark {
    /// Crisp 18×18 template silhouette of the vertical Cue index card for the macOS menu bar.
    static let menuBarImage: NSImage = {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { bounds in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            let cx = bounds.midX
            let cy = bounds.midY
            context.saveGState()
            context.translateBy(x: cx, y: cy)
            context.rotate(by: -6 * .pi / 180)
            context.translateBy(x: -cx, y: -cy)

            let cardRect = CGRect(x: 3.3, y: 2.0, width: 11.4, height: 14.0)
            let cardPath = CGPath(roundedRect: cardRect, cornerWidth: 2.1, cornerHeight: 2.1, transform: nil)

            context.setStrokeColor(NSColor.black.cgColor)
            context.setLineWidth(1.5)
            context.setLineJoin(.round)
            context.addPath(cardPath)
            context.strokePath()

            // Top index-card rule
            context.setLineWidth(1.3)
            context.move(to: CGPoint(x: cardRect.minX + 0.5, y: cardRect.minY + 3.1))
            context.addLine(to: CGPoint(x: cardRect.maxX - 0.5, y: cardRect.minY + 3.1))
            context.strokePath()

            // Vertical oval eyes
            context.setFillColor(NSColor.black.cgColor)
            let eyeW: CGFloat = 2.1
            let eyeH: CGFloat = 3.1
            let eyeY: CGFloat = cardRect.minY + 7.2
            context.fillEllipse(in: CGRect(x: cardRect.midX - 2.3 - eyeW / 2, y: eyeY - eyeH / 2, width: eyeW, height: eyeH))
            context.fillEllipse(in: CGRect(x: cardRect.midX + 2.3 - eyeW / 2, y: eyeY - eyeH / 2, width: eyeW, height: eyeH))

            context.restoreGState()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Cue"
        return image
    }()
}

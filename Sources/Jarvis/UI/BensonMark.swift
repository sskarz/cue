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
/// `-6°` tilt, bold ink outline, edge-to-edge red top rule, mouthless with big vertical
/// oval eyes + single large paper circle highlight, hard 50% checkerboard shadow at ≥ 40 pt).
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

/// Deprecated zero-frame stub kept only while external callers finish migrating off fingertips.
public struct CueFingersView: View {
    public var fingerWidth: CGFloat = 8
    public var fingerHeight: CGFloat = 10
    public var spacing: CGFloat = 44

    public init(fingerWidth: CGFloat = 8, fingerHeight: CGFloat = 10, spacing: CGFloat = 44) {
        self.fingerWidth = fingerWidth
        self.fingerHeight = fingerHeight
        self.spacing = spacing
    }

    public var body: some View {
        EmptyView()
    }
}

/// AppKit host view for the vertical Cue index-card mascot (100% mouthless, Option 1 eyes).
/// Uses pure Core Animation layers and pauses automatically when occluded, hidden,
/// or when Reduce Motion is enabled.
public final class CueMarkView: NSView {
    /// Exact Aere Browser `FirstRunDrawing.swift` eye proportions (`196×252` oval, `96×96` highlight).
    private static let eyeAspectRatio: CGFloat = 252.0 / 196.0
    private static let highlightWidthRatio: CGFloat = 96.0 / 196.0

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
    private let cheekCheckLayer = CAShapeLayer()

    // Pose-specific accessory layers
    private let soundArcsLayer = CALayer()
    private let soundArcs = (0..<3).map { _ in CAShapeLayer() }
    private let thoughtGroup = CALayer()
    private let thoughtBubble1 = CAShapeLayer()
    private let thoughtBubble2 = CAShapeLayer()
    private let thoughtCloud = CAShapeLayer()
    private let thoughtDots = (0..<3).map { _ in CAShapeLayer() }
    private let actionPropsGroup = CALayer()
    private let clickPulseRing = CAShapeLayer()
    private let actionSparks = (0..<3).map { _ in CAShapeLayer() }
    private let happySparksGroup = CALayer()
    private let happySparks = (0..<4).map { _ in CAShapeLayer() }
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
    private var baseRuleWidth: CGFloat = 1.6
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

    public override var isHidden: Bool {
        didSet {
            if isHidden != oldValue {
                refreshAnimationState()
            }
        }
    }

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
        let allScaledLayers: [CALayer] = [
            container, shadowLayer, cardFill, redRule, cardStroke,
            leftEye, leftHighlight, rightEye, rightHighlight,
            cheekCheckLayer,
            thoughtBubble1, thoughtBubble2, thoughtCloud,
            clickPulseRing, sleepZ1, sleepZ2, puzzledMark
        ] + soundArcs + thoughtDots + actionSparks + happySparks
        for l in allScaledLayers {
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
        let previousTilt = self.baseTilt
        self.pose = pose
        self.reduceMotion = reduceMotion

        if strength != container.opacity {
            CATransaction.begin()
            CATransaction.setAnimationDuration(reduceMotion ? CueMotion.Timing.reduceMotionFade : CueMotion.Timing.morph)
            CATransaction.setAnimationTimingFunction(CueMotion.fastStartTimingFunction)
            container.opacity = strength
            CATransaction.commit()
        }

        if changedPose || changedReduce {
            applyPoseGeometry()
            refreshAnimationState()
            if changedPose && !reduceMotion && !isHidden,
               let window, window.occlusionState.contains(.visible) {
                animatePoseTransition(fromTilt: previousTilt, toTilt: baseTilt)
            }
        }
    }

    /// Smoothly blends card tilt and accessory entrance across mascot pose switches
    /// so transitions like `.resting` → `.listening` → `.thinking` → `.acting` → `.happy` never snap.
    private func animatePoseTransition(fromTilt: CGFloat, toTilt: CGFloat) {
        if abs(toTilt - fromTilt) > 0.001 {
            let tiltBlend = CABasicAnimation(keyPath: "transform.rotation.z")
            tiltBlend.fromValue = fromTilt
            tiltBlend.toValue = toTilt
            tiltBlend.duration = CueMotion.Timing.morph
            tiltBlend.timingFunction = CueMotion.fastStartTimingFunction
            cardGroup.add(tiltBlend, forKey: "cue.poseTilt")
        }

        let revealedAccessories: [CALayer] = {
            switch pose {
            case .listening: return [soundArcsLayer]
            case .thinking: return [thoughtGroup]
            case .acting: return [actionPropsGroup]
            case .happy: return [cheekCheckLayer, happySparksGroup]
            case .sleeping: return [sleepZ1, sleepZ2]
            case .puzzled: return [puzzledMark]
            case .resting, .confirming: return []
            }
        }()

        for accessory in revealedAccessories {
            let fadeIn = CABasicAnimation(keyPath: "opacity")
            fadeIn.fromValue = 0.0
            fadeIn.toValue = accessory.opacity
            fadeIn.duration = CueMotion.Timing.overlayIn
            fadeIn.timingFunction = CueMotion.fastStartTimingFunction
            accessory.add(fadeIn, forKey: "cue.poseAccessoryIn")
        }
    }

    private func buildHierarchy() {
        // Minimal concentric sound arcs beside Cue for .listening
        container.addSublayer(soundArcsLayer)
        for arc in soundArcs {
            arc.fillColor = nil
            arc.lineCap = .round
            soundArcsLayer.addSublayer(arc)
        }

        // Hard 50% checkerboard offset shadow (shown at >= 40 pt)
        container.addSublayer(shadowLayer)

        // Main tilted index card (100% mouthless)
        container.addSublayer(cardGroup)
        cardGroup.addSublayer(cardFill)
        cardGroup.addSublayer(redRule)
        cardGroup.addSublayer(cardStroke)
        cardGroup.addSublayer(eyesGroup)
        eyesGroup.addSublayer(leftEye)
        eyesGroup.addSublayer(leftHighlight)
        eyesGroup.addSublayer(rightEye)
        eyesGroup.addSublayer(rightHighlight)
        cardGroup.addSublayer(cheekCheckLayer)

        // Card styling
        cardStroke.fillColor = nil
        cardStroke.lineJoin = .round
        cardStroke.lineCap = .round
        redRule.fillColor = nil
        redRule.lineCap = .butt
        cheekCheckLayer.fillColor = nil
        cheekCheckLayer.lineCap = .round
        cheekCheckLayer.lineJoin = .round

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

        // Corner red click-pulse + ink sparks for .acting
        container.addSublayer(actionPropsGroup)
        clickPulseRing.fillColor = nil
        clickPulseRing.lineCap = .round
        actionPropsGroup.addSublayer(clickPulseRing)
        for spark in actionSparks {
            spark.fillColor = nil
            spark.lineCap = .round
            actionPropsGroup.addSublayer(spark)
        }

        // 4 celebratory ink sparks for .happy
        container.addSublayer(happySparksGroup)
        for spark in happySparks {
            spark.fillColor = nil
            spark.lineCap = .round
            happySparksGroup.addSublayer(spark)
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
        baseRuleWidth = max(1.6, cardW * 0.092)

        cardGroup.bounds = CGRect(origin: .zero, size: size)
        cardGroup.position = CGPoint(x: size.width / 2, y: size.height / 2)

        // Anchor eyesGroup on the eyes' vertical midline so natural double-blinks scale cleanly in place
        let eyeMidY = cardRect.minY + cardRect.height * 0.50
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
        redRule.lineWidth = baseRuleWidth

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

        // Small crisp red checkmark tucked neatly on Cue's right cheek (never covering eyes!)
        let checkSize = cardW * 0.23
        let checkRect = CGRect(
            x: cardRect.maxX - checkSize - cardW * 0.08,
            y: cardRect.minY + cardH * 0.65,
            width: checkSize,
            height: checkSize
        )
        cheekCheckLayer.bounds = CGRect(origin: .zero, size: size)
        cheekCheckLayer.anchorPoint = CGPoint(x: checkRect.midX / size.width, y: checkRect.midY / size.height)
        cheekCheckLayer.position = CGPoint(x: checkRect.midX, y: checkRect.midY)
        cheekCheckLayer.path = CueScribblePen.checkmark(in: checkRect, wobble: 0.22, seed: CueTheme.seed(for: "cue.cheek.check"))
        cheekCheckLayer.lineWidth = max(1.4, cardW * 0.068)

        // 3 clean minimal hand-drawn concentric sound arcs `) ) )` beside Cue for .listening
        soundArcsLayer.frame = CGRect(origin: .zero, size: size)
        let arcOrigin = CGPoint(x: cardRect.maxX - cardW * 0.06, y: cardRect.midY)
        for (i, arc) in soundArcs.enumerated() {
            let r = cardW * (0.20 + CGFloat(i) * 0.13)
            arc.bounds = CGRect(origin: .zero, size: size)
            arc.anchorPoint = CGPoint(x: arcOrigin.x / size.width, y: arcOrigin.y / size.height)
            arc.position = arcOrigin
            arc.path = CueScribblePen.acousticRibbon(
                center: arcOrigin,
                radius: r,
                startAngle: -.pi * 0.23,
                endAngle: .pi * 0.23,
                wobble: 0.25,
                seed: CueTheme.seed(for: "cue.soundarc.\(i)")
            )
            arc.lineWidth = max(1.1, strokeW * (0.64 - CGFloat(i) * 0.06))
        }

        // Corner red click-pulse + 3 crisp ink sparks for .acting
        actionPropsGroup.frame = CGRect(origin: .zero, size: size)
        let pulseCenter = CGPoint(x: cardRect.maxX + cardW * 0.06, y: cardRect.maxY - cardH * 0.10)
        let pulseR = max(2.2, cardW * 0.11)
        clickPulseRing.bounds = CGRect(origin: .zero, size: size)
        clickPulseRing.anchorPoint = CGPoint(x: pulseCenter.x / size.width, y: pulseCenter.y / size.height)
        clickPulseRing.position = pulseCenter
        clickPulseRing.path = CGPath(
            ellipseIn: CGRect(x: pulseCenter.x - pulseR, y: pulseCenter.y - pulseR, width: pulseR * 2, height: pulseR * 2),
            transform: nil
        )
        clickPulseRing.lineWidth = max(1.2, strokeW * 0.65)

        let actionSparkAngles: [CGFloat] = [-.pi * 0.18, .pi * 0.16, .pi * 0.48]
        for (i, spark) in actionSparks.enumerated() {
            let angle = actionSparkAngles[i]
            let r0 = pulseR * 1.15
            let r1 = pulseR * 1.95
            let p = CGMutablePath()
            p.move(to: CGPoint(x: pulseCenter.x + cos(angle) * r0, y: pulseCenter.y + sin(angle) * r0))
            p.addLine(to: CGPoint(x: pulseCenter.x + cos(angle) * r1, y: pulseCenter.y + sin(angle) * r1))
            spark.bounds = CGRect(origin: .zero, size: size)
            spark.anchorPoint = CGPoint(x: pulseCenter.x / size.width, y: pulseCenter.y / size.height)
            spark.position = pulseCenter
            spark.path = p
            spark.lineWidth = max(1.1, strokeW * 0.58)
        }

        // 4 crisp celebratory ink sparks around Cue for .happy
        happySparksGroup.frame = CGRect(origin: .zero, size: size)
        let sparkSpecs: [(origin: CGPoint, angle: CGFloat)] = [
            (CGPoint(x: cardRect.minX - cardW * 0.04, y: cardRect.minY + cardH * 0.08), -.pi * 0.78),
            (CGPoint(x: cardRect.maxX + cardW * 0.04, y: cardRect.minY + cardH * 0.04), -.pi * 0.24),
            (CGPoint(x: cardRect.minX - cardW * 0.08, y: cardRect.midY + cardH * 0.06), .pi * 0.92),
            (CGPoint(x: cardRect.maxX + cardW * 0.08, y: cardRect.midY - cardH * 0.04), .pi * 0.08)
        ]
        let sparkLen = max(2.4, cardW * 0.14)
        for (i, spark) in happySparks.enumerated() {
            let spec = sparkSpecs[i]
            let p = CGMutablePath()
            p.move(to: spec.origin)
            p.addLine(to: CGPoint(
                x: spec.origin.x + cos(spec.angle) * sparkLen,
                y: spec.origin.y + sin(spec.angle) * sparkLen
            ))
            spark.bounds = CGRect(origin: .zero, size: size)
            spark.anchorPoint = CGPoint(x: spec.origin.x / size.width, y: spec.origin.y / size.height)
            spark.position = spec.origin
            spark.path = p
            spark.lineWidth = max(1.1, strokeW * 0.60)
        }

        // Thought cloud rising from top-right for .thinking
        let b1R = max(1.6, cardW * 0.05)
        let b2R = max(2.2, cardW * 0.072)
        let b1Center = CGPoint(x: cardRect.maxX - cardW * 0.02, y: cardRect.minY + cardH * 0.08)
        let b2Center = CGPoint(x: cardRect.maxX + cardW * 0.06, y: cardRect.minY - cardH * 0.01)
        thoughtBubble1.path = CGPath(ellipseIn: CGRect(x: b1Center.x - b1R, y: b1Center.y - b1R, width: b1R * 2, height: b1R * 2), transform: nil)
        thoughtBubble2.path = CGPath(ellipseIn: CGRect(x: b2Center.x - b2R, y: b2Center.y - b2R, width: b2R * 2, height: b2R * 2), transform: nil)
        let cloudRect = CGRect(x: cardRect.maxX - cardW * 0.10, y: max(1, cardRect.minY - cardH * 0.30), width: cardW * 0.42, height: cardH * 0.24)
        thoughtGroup.bounds = CGRect(origin: .zero, size: size)
        thoughtGroup.anchorPoint = CGPoint(x: cloudRect.midX / size.width, y: cloudRect.midY / size.height)
        thoughtGroup.position = CGPoint(x: cloudRect.midX, y: cloudRect.midY)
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
        cheekCheckLayer.strokeColor = accentColor

        for arc in soundArcs { arc.strokeColor = accentColor }
        clickPulseRing.strokeColor = accentColor
        for spark in actionSparks { spark.strokeColor = inkColor }
        for spark in happySparks { spark.strokeColor = inkColor }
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

        // Exact Option 1 eye proportions: 196×252 vertical oval + single 96×96 paper circle highlight
        let eyeW = cardRect.width * 0.24
        let eyeH = eyeW * Self.eyeAspectRatio
        let eyeY = cardRect.minY + cardRect.height * 0.50
        let lx = cardRect.minX + cardRect.width * 0.31
        let rx = cardRect.minX + cardRect.width * 0.69
        let strokeW = max(1.3, cardRect.width * 0.072)

        // Reset accessory visibility
        soundArcsLayer.isHidden = pose != .listening
        thoughtGroup.isHidden = pose != .thinking
        actionPropsGroup.isHidden = pose != .acting
        cheekCheckLayer.isHidden = pose != .happy
        happySparksGroup.isHidden = pose != .happy
        sleepZ1.isHidden = pose != .sleeping
        sleepZ2.isHidden = pose != .sleeping
        puzzledMark.isHidden = pose != .puzzled

        // Tilt per pose (matching a3 v6)
        switch pose {
        case .resting: baseTilt = -6 * .pi / 180
        case .sleeping: baseTilt = -6 * .pi / 180
        case .listening: baseTilt = -3 * .pi / 180
        case .thinking: baseTilt = -5 * .pi / 180
        case .acting: baseTilt = -7 * .pi / 180
        case .confirming: baseTilt = 0
        case .happy: baseTilt = -4 * .pi / 180
        case .puzzled: baseTilt = 8 * .pi / 180
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        cardGroup.transform = CATransform3DMakeRotation(baseTilt, 0, 0, 1)
        eyesGroup.transform = CATransform3DIdentity
        redRule.lineWidth = baseRuleWidth
        cheekCheckLayer.transform = CATransform3DIdentity
        thoughtGroup.transform = CATransform3DIdentity
        clickPulseRing.transform = CATransform3DIdentity
        clickPulseRing.opacity = 1
        for (i, arc) in soundArcs.enumerated() {
            arc.transform = CATransform3DIdentity
            arc.opacity = Float(0.75 - Double(i) * 0.18)
        }
        for spark in actionSparks {
            spark.transform = CATransform3DIdentity
            spark.opacity = 1
        }
        for spark in happySparks {
            spark.transform = CATransform3DIdentity
            spark.opacity = 1
        }
        sleepZ1.opacity = 1
        sleepZ2.opacity = 1
        CATransaction.commit()

        // Configure 100% mouthless eyes per pose
        switch pose {
        case .resting:
            // Awake, alert, friendly: Option 1 vertical oval eyes + single large paper highlight
            setOption1Eyes(eyeW: eyeW, eyeH: eyeH, eyeY: eyeY, lx: lx, rx: rx, inkColor: inkColor)

        case .listening:
            // Clean attentive Option 1 eyes
            setOption1Eyes(eyeW: eyeW, eyeH: eyeH, eyeY: eyeY, lx: lx, rx: rx, inkColor: inkColor)

        case .thinking:
            // Option 1 highlights glancing up-right toward the rising Scribble thought cloud
            setOption1Eyes(
                eyeW: eyeW,
                eyeH: eyeH,
                eyeY: eyeY,
                lx: lx,
                rx: rx,
                gaze: CGPoint(x: eyeW * 0.08, y: -eyeH * 0.06),
                highlightShift: CGPoint(x: eyeW * 0.10, y: -eyeH * 0.09),
                inkColor: inkColor
            )

        case .acting:
            // Friendly, upbeat, round, wide, and eager Option 1 eyes (NEVER angry or furrowed!)
            setOption1Eyes(
                eyeW: eyeW * 1.05,
                eyeH: eyeH * 1.05,
                eyeY: eyeY,
                lx: lx,
                rx: rx,
                gaze: CGPoint(x: eyeW * 0.07, y: eyeH * 0.03),
                highlightShift: CGPoint(x: eyeW * 0.05, y: 0),
                inkColor: inkColor
            )

        case .confirming:
            // Bright attentive Option 1 eyes in an alert upright posture
            setOption1Eyes(
                eyeW: eyeW * 1.02,
                eyeH: eyeH * 1.02,
                eyeY: eyeY,
                lx: lx,
                rx: rx,
                inkColor: inkColor
            )

        case .puzzled:
            // Expressive asymmetric curious eyes: left eye wide, right eye slightly smaller, both Option 1
            setSingleOption1Eye(
                layer: leftEye,
                highlight: leftHighlight,
                center: CGPoint(x: lx + eyeW * 0.05, y: eyeY - eyeH * 0.03),
                width: eyeW * 1.07,
                height: eyeH * 1.07,
                highlightShift: CGPoint(x: eyeW * 0.05, y: -eyeH * 0.04),
                inkColor: inkColor
            )
            setSingleOption1Eye(
                layer: rightEye,
                highlight: rightHighlight,
                center: CGPoint(x: rx + eyeW * 0.05, y: eyeY + eyeH * 0.02),
                width: eyeW * 0.84,
                height: eyeH * 0.84,
                highlightShift: CGPoint(x: eyeW * 0.04, y: -eyeH * 0.03),
                inkColor: inkColor
            )

        case .happy:
            // Joyful ^ ^ eyes + small red checkmark on right cheek + 4 ink sparks (no mouth!)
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

        case .sleeping:
            // Soft closed sleepy arcs (︶ ︶) — paused/off only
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
        }
    }

    private func setOption1Eyes(
        eyeW: CGFloat,
        eyeH: CGFloat,
        eyeY: CGFloat,
        lx: CGFloat,
        rx: CGFloat,
        gaze: CGPoint = .zero,
        highlightShift: CGPoint = .zero,
        inkColor: CGColor
    ) {
        setSingleOption1Eye(
            layer: leftEye,
            highlight: leftHighlight,
            center: CGPoint(x: lx + gaze.x, y: eyeY + gaze.y),
            width: eyeW,
            height: eyeH,
            highlightShift: highlightShift,
            inkColor: inkColor
        )
        setSingleOption1Eye(
            layer: rightEye,
            highlight: rightHighlight,
            center: CGPoint(x: rx + gaze.x, y: eyeY + gaze.y),
            width: eyeW,
            height: eyeH,
            highlightShift: highlightShift,
            inkColor: inkColor
        )
    }

    /// Draws one Option 1 eye: exact `196×252` vertical ink oval + ONE large `96×96` crisp paper circle highlight.
    private func setSingleOption1Eye(
        layer: CAShapeLayer,
        highlight: CAShapeLayer,
        center: CGPoint,
        width: CGFloat,
        height: CGFloat,
        highlightShift: CGPoint,
        inkColor: CGColor
    ) {
        layer.path = CGPath(
            ellipseIn: CGRect(x: center.x - width / 2, y: center.y - height / 2, width: width, height: height),
            transform: nil
        )
        layer.fillColor = inkColor
        layer.strokeColor = nil

        let hiD = width * Self.highlightWidthRatio
        let hiR = hiD / 2
        let hiCenterX = center.x + width * 0.10 + highlightShift.x
        let hiCenterY = center.y - height * 0.16 + highlightShift.y
        highlight.isHidden = false
        highlight.path = CGPath(
            ellipseIn: CGRect(x: hiCenterX - hiR, y: hiCenterY - hiR, width: hiD, height: hiD),
            transform: nil
        )
    }

    private func refreshAnimationState() {
        voiceSubscription = nil
        let allLayers: [CALayer] = [
            cardGroup, eyesGroup, redRule, cheekCheckLayer,
            soundArcsLayer, thoughtGroup, actionPropsGroup, clickPulseRing,
            happySparksGroup, sleepZ1, sleepZ2, puzzledMark
        ] + soundArcs + thoughtDots + actionSparks + happySparks
        allLayers.forEach { $0.removeAllAnimations() }

        guard !reduceMotion,
              !isHidden,
              let window,
              window.occlusionState.contains(.visible)
        else { return }

        switch pose {
        case .resting:
            // Buoyant gentle breathing float/bob
            let float = CABasicAnimation(keyPath: "transform.translation.y")
            float.fromValue = 0
            float.toValue = -1.8
            float.duration = 2.4
            float.autoreverses = true
            float.repeatCount = .infinity
            float.timingFunction = CueMotion.softStartTimingFunction
            cardGroup.add(float, forKey: "cue.float")

            let breath = CABasicAnimation(keyPath: "transform.scale")
            breath.fromValue = 1.0
            breath.toValue = 1.022
            breath.duration = 2.4
            breath.autoreverses = true
            breath.repeatCount = .infinity
            breath.timingFunction = CueMotion.softStartTimingFunction
            cardGroup.add(breath, forKey: "cue.motion")

            // Natural occasional double-blink (~4.0 s cycle)
            let doubleBlink = CAKeyframeAnimation(keyPath: "transform.scale.y")
            doubleBlink.values = [1.0, 1.0, 0.08, 1.0, 0.08, 1.0, 1.0]
            doubleBlink.keyTimes = [0.0, 0.84, 0.87, 0.90, 0.93, 0.96, 1.0]
            doubleBlink.duration = 4.0
            doubleBlink.repeatCount = .infinity
            doubleBlink.timingFunctions = [
                CAMediaTimingFunction(name: .linear),
                CueMotion.fastStartTimingFunction,
                CueMotion.softStartTimingFunction,
                CueMotion.fastStartTimingFunction,
                CueMotion.softStartTimingFunction,
                CAMediaTimingFunction(name: .linear)
            ]
            eyesGroup.add(doubleBlink, forKey: "cue.blink")

        case .listening:
            // Clean voice-synced sound arcs `) ) )`, subtle eye lift, and warm red top-rule pulse
            voiceSubscription = VoiceMeterState.shared.$level
                .receive(on: DispatchQueue.main)
                .sink { [weak self] level in
                    guard let self else { return }
                    let v = CGFloat(max(0, min(1, level)))
                    CATransaction.begin()
                    CATransaction.setAnimationDuration(CueMotion.Timing.barIn)
                    self.redRule.lineWidth = max(1.6, self.cardRect.width * (0.092 + v * 0.045))
                    let eyeLift = -v * self.cardRect.height * 0.032
                    self.eyesGroup.transform = CATransform3DMakeTranslation(0, eyeLift, 0)
                    for (i, arc) in self.soundArcs.enumerated() {
                        let baseScale: CGFloat = 0.92 + CGFloat(i) * 0.02
                        let s = baseScale + v * (0.14 + CGFloat(i) * 0.07)
                        let baseAlpha = 0.42 - Double(i) * 0.10
                        arc.opacity = Float(min(1.0, baseAlpha + Double(v) * (0.58 + Double(i) * 0.06)))
                        arc.transform = CATransform3DMakeScale(s, s, 1)
                    }
                    CATransaction.commit()
                }

        case .thinking:
            // Playful gentle side-to-side sway around baseTilt
            let sway = CABasicAnimation(keyPath: "transform.rotation.z")
            sway.fromValue = baseTilt - 0.045
            sway.toValue = baseTilt + 0.045
            sway.duration = 1.6
            sway.autoreverses = true
            sway.repeatCount = .infinity
            sway.timingFunction = CueMotion.softStartTimingFunction
            cardGroup.add(sway, forKey: "cue.sway")

            let bob = CABasicAnimation(keyPath: "transform.translation.y")
            bob.fromValue = 0
            bob.toValue = -1.2
            bob.duration = 1.6
            bob.autoreverses = true
            bob.repeatCount = .infinity
            bob.timingFunction = CueMotion.softStartTimingFunction
            cardGroup.add(bob, forKey: "cue.thinkBob")

            // Subtle hand-drawn boil on the thought cloud
            let boil = CAKeyframeAnimation(keyPath: "transform.rotation.z")
            boil.values = [0.0, 0.025, -0.02, 0.015, 0.0]
            boil.keyTimes = [0.0, 0.25, 0.5, 0.75, 1.0]
            boil.duration = 0.9
            boil.repeatCount = .infinity
            boil.calculationMode = .discrete
            thoughtGroup.add(boil, forKey: "cue.boil")

            // Staggered animated dots inside thought cloud
            for (idx, dot) in thoughtDots.enumerated() {
                let bounce = CABasicAnimation(keyPath: "opacity")
                bounce.fromValue = 0.22
                bounce.toValue = 1.0
                bounce.duration = 0.72
                bounce.autoreverses = true
                bounce.repeatCount = .infinity
                bounce.timeOffset = Double(idx) * 0.20
                bounce.timingFunction = CueMotion.fastStartTimingFunction
                dot.add(bounce, forKey: "cue.think")
            }

        case .acting:
            // Playful forward tap-hop with volume-preserving squash-and-stretch
            let cycle = 0.95
            let hopY = CAKeyframeAnimation(keyPath: "transform.translation.y")
            hopY.values = [0, 0.8, -3.2, 0.6, 0]
            hopY.keyTimes = [0, 0.16, 0.42, 0.68, 1]
            hopY.duration = cycle
            hopY.repeatCount = .infinity
            hopY.timingFunctions = [
                CueMotion.softStartTimingFunction,
                CueMotion.fastStartTimingFunction,
                CueMotion.exitTimingFunction,
                CueMotion.softStartTimingFunction
            ]
            cardGroup.add(hopY, forKey: "cue.actY")

            let tapX = CAKeyframeAnimation(keyPath: "transform.translation.x")
            tapX.values = [0, -0.5, 2.2, 0.4, 0]
            tapX.keyTimes = [0, 0.16, 0.42, 0.68, 1]
            tapX.duration = cycle
            tapX.repeatCount = .infinity
            tapX.timingFunctions = [
                CueMotion.softStartTimingFunction,
                CueMotion.fastStartTimingFunction,
                CueMotion.exitTimingFunction,
                CueMotion.softStartTimingFunction
            ]
            cardGroup.add(tapX, forKey: "cue.actX")

            let squashX = CAKeyframeAnimation(keyPath: "transform.scale.x")
            squashX.values = [1.0, 1.06, 0.95, 1.04, 1.0]
            squashX.keyTimes = [0, 0.16, 0.42, 0.68, 1]
            squashX.duration = cycle
            squashX.repeatCount = .infinity
            cardGroup.add(squashX, forKey: "cue.actSX")

            let squashY = CAKeyframeAnimation(keyPath: "transform.scale.y")
            squashY.values = [1.0, 0.94, 1.06, 0.96, 1.0]
            squashY.keyTimes = [0, 0.16, 0.42, 0.68, 1]
            squashY.duration = cycle
            squashY.repeatCount = .infinity
            cardGroup.add(squashY, forKey: "cue.actSY")

            // Crisp corner red click-pulse expanding on tap
            let pulseScale = CAKeyframeAnimation(keyPath: "transform.scale")
            pulseScale.values = [0.45, 0.45, 1.35, 1.55, 0.45]
            pulseScale.keyTimes = [0, 0.34, 0.68, 0.88, 1]
            pulseScale.duration = cycle
            pulseScale.repeatCount = .infinity
            pulseScale.timingFunctions = [
                CAMediaTimingFunction(name: .linear),
                CueMotion.fastStartTimingFunction,
                CueMotion.exitTimingFunction,
                CAMediaTimingFunction(name: .linear)
            ]
            clickPulseRing.add(pulseScale, forKey: "cue.pulseScale")

            let pulseOpacity = CAKeyframeAnimation(keyPath: "opacity")
            pulseOpacity.values = [0.0, 0.0, 0.95, 0.0, 0.0]
            pulseOpacity.keyTimes = [0, 0.34, 0.46, 0.86, 1]
            pulseOpacity.duration = cycle
            pulseOpacity.repeatCount = .infinity
            clickPulseRing.add(pulseOpacity, forKey: "cue.pulseOpacity")

            // Crisp ink sparks popping outward on tap
            for spark in actionSparks {
                let sScale = CAKeyframeAnimation(keyPath: "transform.scale")
                sScale.values = [0.5, 0.5, 1.18, 1.25, 0.5]
                sScale.keyTimes = [0, 0.36, 0.62, 0.84, 1]
                sScale.duration = cycle
                sScale.repeatCount = .infinity
                spark.add(sScale, forKey: "cue.sparkScale")

                let sAlpha = CAKeyframeAnimation(keyPath: "opacity")
                sAlpha.values = [0.0, 0.0, 1.0, 0.0, 0.0]
                sAlpha.keyTimes = [0, 0.36, 0.50, 0.84, 1]
                sAlpha.duration = cycle
                sAlpha.repeatCount = .infinity
                spark.add(sAlpha, forKey: "cue.sparkOpacity")
            }

        case .confirming:
            // Alert upright posture with gentle attentive perk-up bob and subtle lean
            let perk = CABasicAnimation(keyPath: "transform.translation.y")
            perk.fromValue = 0
            perk.toValue = -1.6
            perk.duration = 1.4
            perk.autoreverses = true
            perk.repeatCount = .infinity
            perk.timingFunction = CueMotion.softStartTimingFunction
            cardGroup.add(perk, forKey: "cue.confirm")

            let lean = CABasicAnimation(keyPath: "transform.rotation.z")
            lean.fromValue = baseTilt - 0.018
            lean.toValue = baseTilt + 0.018
            lean.duration = 2.8
            lean.autoreverses = true
            lean.repeatCount = .infinity
            lean.timingFunction = CueMotion.softStartTimingFunction
            cardGroup.add(lean, forKey: "cue.confirmLean")

        case .happy:
            // Celebratory squash-and-stretch double-hop + cheek checkmark recoil dip + 4 ink sparks
            let cycle = 1.45
            let doubleHopY = CAKeyframeAnimation(keyPath: "transform.translation.y")
            doubleHopY.values = [0, 0.9, -4.0, 0.8, -2.8, 1.1, 0, 0]
            doubleHopY.keyTimes = [0, 0.10, 0.26, 0.42, 0.56, 0.72, 0.84, 1.0]
            doubleHopY.duration = cycle
            doubleHopY.repeatCount = .infinity
            cardGroup.add(doubleHopY, forKey: "cue.happyY")

            let doubleHopSX = CAKeyframeAnimation(keyPath: "transform.scale.x")
            doubleHopSX.values = [1.0, 1.07, 0.94, 1.06, 0.95, 1.06, 1.0, 1.0]
            doubleHopSX.keyTimes = [0, 0.10, 0.26, 0.42, 0.56, 0.72, 0.84, 1.0]
            doubleHopSX.duration = cycle
            doubleHopSX.repeatCount = .infinity
            cardGroup.add(doubleHopSX, forKey: "cue.happySX")

            let doubleHopSY = CAKeyframeAnimation(keyPath: "transform.scale.y")
            doubleHopSY.values = [1.0, 0.93, 1.07, 0.94, 1.05, 0.94, 1.0, 1.0]
            doubleHopSY.keyTimes = [0, 0.10, 0.26, 0.42, 0.56, 0.72, 0.84, 1.0]
            doubleHopSY.duration = cycle
            doubleHopSY.repeatCount = .infinity
            cardGroup.add(doubleHopSY, forKey: "cue.happySY")

            let wiggle = CAKeyframeAnimation(keyPath: "transform.rotation.z")
            wiggle.values = [baseTilt, baseTilt - 0.045, baseTilt + 0.045, baseTilt - 0.02, baseTilt, baseTilt]
            wiggle.keyTimes = [0, 0.22, 0.50, 0.70, 0.84, 1.0]
            wiggle.duration = cycle
            wiggle.repeatCount = .infinity
            cardGroup.add(wiggle, forKey: "cue.happyRot")

            // Red cheek checkmark stamps in with crisp pop right before recoil dip
            let checkPop = CAKeyframeAnimation(keyPath: "transform.scale")
            checkPop.values = [0.88, 1.16, 1.0, 1.0]
            checkPop.keyTimes = [0, 0.66, 0.80, 1.0]
            checkPop.duration = cycle
            checkPop.repeatCount = .infinity
            cheekCheckLayer.add(checkPop, forKey: "cue.checkPop")

            // 4 crisp ink sparks popping outward
            for spark in happySparks {
                let sScale = CAKeyframeAnimation(keyPath: "transform.scale")
                sScale.values = [0.4, 1.25, 1.0, 0.4, 0.4]
                sScale.keyTimes = [0, 0.28, 0.55, 0.78, 1.0]
                sScale.duration = cycle
                sScale.repeatCount = .infinity
                spark.add(sScale, forKey: "cue.happySparkScale")

                let sAlpha = CAKeyframeAnimation(keyPath: "opacity")
                sAlpha.values = [0.0, 1.0, 0.85, 0.0, 0.0]
                sAlpha.keyTimes = [0, 0.22, 0.52, 0.78, 1.0]
                sAlpha.duration = cycle
                sAlpha.repeatCount = .infinity
                spark.add(sAlpha, forKey: "cue.happySparkAlpha")
            }

        case .puzzled:
            // Playful +8° double-take wiggle
            let doubleTake = CAKeyframeAnimation(keyPath: "transform.rotation.z")
            doubleTake.values = [baseTilt, baseTilt + 0.06, baseTilt - 0.055, baseTilt + 0.045, baseTilt, baseTilt]
            doubleTake.keyTimes = [0, 0.18, 0.36, 0.52, 0.68, 1.0]
            doubleTake.duration = 2.0
            doubleTake.repeatCount = .infinity
            doubleTake.timingFunctions = [
                CueMotion.fastStartTimingFunction,
                CueMotion.fastStartTimingFunction,
                CueMotion.softStartTimingFunction,
                CueMotion.softStartTimingFunction,
                CAMediaTimingFunction(name: .linear)
            ]
            cardGroup.add(doubleTake, forKey: "cue.puzzledTilt")

            let bob = CABasicAnimation(keyPath: "transform.translation.y")
            bob.fromValue = 0
            bob.toValue = -2.6
            bob.duration = 1.05
            bob.autoreverses = true
            bob.repeatCount = .infinity
            bob.timingFunction = CueMotion.softStartTimingFunction
            puzzledMark.add(bob, forKey: "cue.puzzled")

        case .sleeping:
            // Slow peaceful breath + lazily drifting z z
            let breath = CABasicAnimation(keyPath: "transform.scale")
            breath.fromValue = 1.0
            breath.toValue = 1.028
            breath.duration = 3.2
            breath.autoreverses = true
            breath.repeatCount = .infinity
            breath.timingFunction = CueMotion.softStartTimingFunction
            cardGroup.add(breath, forKey: "cue.motion")

            for (idx, z) in [sleepZ1, sleepZ2].enumerated() {
                let driftY = CABasicAnimation(keyPath: "transform.translation.y")
                driftY.fromValue = 0
                driftY.toValue = -4.2
                driftY.duration = 2.2
                driftY.autoreverses = true
                driftY.repeatCount = .infinity
                driftY.timeOffset = Double(idx) * 0.75
                driftY.timingFunction = CueMotion.softStartTimingFunction
                z.add(driftY, forKey: "cue.zY")

                let driftX = CABasicAnimation(keyPath: "transform.translation.x")
                driftX.fromValue = 0
                driftX.toValue = 1.6
                driftX.duration = 2.2
                driftX.autoreverses = true
                driftX.repeatCount = .infinity
                driftX.timeOffset = Double(idx) * 0.75
                driftX.timingFunction = CueMotion.softStartTimingFunction
                z.add(driftX, forKey: "cue.zX")

                let fade = CABasicAnimation(keyPath: "opacity")
                fade.fromValue = 0.42
                fade.toValue = 0.95
                fade.duration = 2.2
                fade.autoreverses = true
                fade.repeatCount = .infinity
                fade.timeOffset = Double(idx) * 0.75
                fade.timingFunction = CueMotion.softStartTimingFunction
                z.add(fade, forKey: "cue.zAlpha")
            }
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

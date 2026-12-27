import AppKit
import QuartzCore
import SwiftUI

/// Aere Browser's snappy, tactile motion language for Cue:
/// fast start, soft landing, zero bouncy springs, global hard cap ≤ 0.25 s.
public enum CueMotion {
    // MARK: - Timing Constants (all capped ≤ 0.25 s)

    public enum Timing {
        public static let quickExit: Double = 0.08
        public static let overlayOut: Double = 0.10
        public static let barIn: Double = 0.12
        public static let overlayIn: Double = 0.14
        public static let morph: Double = 0.15
        public static let notchRetract: Double = 0.15
        public static let panel: Double = 0.18
        public static let notchExpand: Double = 0.20
        public static let cap: Double = 0.25
        public static let reduceMotionFade: Double = 0.10
    }

    // MARK: - Core Animation Curves

    /// Default for all moves, entries, reveals, and swaps:
    /// `cubic-bezier(0.2, 0.9, 0.25, 1)`.
    public static var fastStartTimingFunction: CAMediaTimingFunction {
        CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.25, 1.0)
    }

    /// Default for all exits, hides, and dismissals:
    /// `cubic-bezier(0.3, 0, 0.9, 0.6)`.
    public static var exitTimingFunction: CAMediaTimingFunction {
        CAMediaTimingFunction(controlPoints: 0.3, 0.0, 0.9, 0.6)
    }

    /// Gentle start for stepped color/tint fades:
    /// `cubic-bezier(0.25, 0.46, 0.45, 0.94)`.
    public static var softStartTimingFunction: CAMediaTimingFunction {
        CAMediaTimingFunction(controlPoints: 0.25, 0.46, 0.45, 0.94)
    }

    // MARK: - SwiftUI Animations

    /// Fast-start entry/move animation, clamped to `Timing.cap`.
    public static func fastStart(duration: Double = Timing.barIn) -> Animation {
        .timingCurve(0.2, 0.9, 0.25, 1.0, duration: clamped(duration))
    }

    /// Crisp exit/dismiss animation, clamped to `Timing.cap`.
    public static func exit(duration: Double = Timing.overlayOut) -> Animation {
        .timingCurve(0.3, 0.0, 0.9, 0.6, duration: clamped(duration))
    }

    /// Soft-start color/opacity fade, clamped to `Timing.cap`.
    public static func softStart(duration: Double = Timing.panel) -> Animation {
        .timingCurve(0.25, 0.46, 0.45, 0.94, duration: clamped(duration))
    }

    /// Standard Reduce Motion fade (≤ 0.10 s).
    public static var reduceMotionFade: Animation {
        .linear(duration: Timing.reduceMotionFade)
    }

    /// Returns either the requested fast-start animation or the short Reduce Motion fade.
    public static func adaptiveFastStart(duration: Double = Timing.barIn, reduceMotion: Bool = prefersReduceMotion) -> Animation {
        reduceMotion ? reduceMotionFade : fastStart(duration: duration)
    }

    /// Returns either the requested exit animation or the short Reduce Motion fade.
    public static func adaptiveExit(duration: Double = Timing.overlayOut, reduceMotion: Bool = prefersReduceMotion) -> Animation {
        reduceMotion ? reduceMotionFade : exit(duration: duration)
    }

    // MARK: - Reduce Motion Helper

    public static var prefersReduceMotion: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    public static func clamped(_ duration: Double) -> Double {
        min(max(0, duration), Timing.cap)
    }
}

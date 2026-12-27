import SwiftUI

/// Aere Browser's hand-drawn `CueScribbleToggle` checkbox style:
/// - Off: `paper` fill with hairline wobbly `ink` box, no shadow.
/// - On: solid `ink` fill, `2 pt` hard checker offset shadow, `onInk` checkmark.
struct BensonSwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        LabeledContent {
            ScribbleCheckbox(isOn: configuration.$isOn, isMixed: configuration.isMixed)
                .accessibilityHidden(true)
        } label: {
            configuration.label
        }
        .accessibilityRepresentation {
            Toggle(isOn: configuration.$isOn) { configuration.label }
        }
    }

    private struct ScribbleCheckbox: View {
        @Binding var isOn: Bool
        let isMixed: Bool
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.colorScheme) private var colorScheme
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @FocusState private var isFocused: Bool

        private static let hitSize: CGFloat = 24
        private static let boxSize: CGFloat = 16
        private static let shadowOffset: CGFloat = CueTheme.Metrics.toggleShadowOffset
        private static let seed: UInt64 = CueTheme.seed(for: "cue.toggle")

        var body: some View {
            let dark = colorScheme == .dark
            let inkColor = CueTheme.Swatches.ink.color(dark: dark)
            let onInkColor = CueTheme.Swatches.onInk.color(dark: dark)
            let paperColor = CueTheme.Swatches.paper.color(dark: dark)
            let boxShape = CueWobblyRect(
                cornerRadius: CueTheme.Metrics.toggleCornerRadius,
                wobble: CueTheme.Metrics.toggleWobble,
                seed: Self.seed,
                anchored: true
            )

            ZStack {
                if isOn {
                    CueCheckerShadow(
                        cornerRadius: CueTheme.Metrics.toggleCornerRadius,
                        offset: Self.shadowOffset,
                        cell: 1.5,
                        seed: Self.seed
                    )
                    .frame(width: Self.boxSize + Self.shadowOffset, height: Self.boxSize + Self.shadowOffset)
                    .offset(x: Self.shadowOffset / 2, y: Self.shadowOffset / 2)
                }

                boxShape
                    .fill(isOn ? inkColor : paperColor)
                    .frame(width: Self.boxSize, height: Self.boxSize)

                boxShape
                    .stroke(
                        inkColor,
                        style: StrokeStyle(
                            lineWidth: isOn ? CueTheme.Metrics.line : CueTheme.Metrics.hairline,
                            lineCap: .round,
                            lineJoin: .round
                        )
                    )
                    .frame(width: Self.boxSize, height: Self.boxSize)

                if isMixed {
                    RoundedRectangle(cornerRadius: 1)
                        .fill(isOn ? onInkColor : inkColor)
                        .frame(width: 8, height: 2)
                } else if isOn {
                    Canvas { ctx, size in
                        let path = CueScribblePen.checkmark(
                            in: CGRect(origin: .zero, size: size),
                            wobble: 0.25,
                            seed: Self.seed &+ 3
                        )
                        ctx.stroke(
                            Path(path),
                            with: .color(onInkColor),
                            style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round)
                        )
                    }
                    .frame(width: 12, height: 12)
                }
            }
            .frame(width: Self.hitSize, height: Self.hitSize)
            .overlay {
                if isFocused {
                    RoundedRectangle(cornerRadius: CueTheme.Metrics.toggleCornerRadius + 2)
                        .stroke(CueTheme.Swatches.accent.color(dark: dark), lineWidth: 1.5)
                        .frame(width: Self.boxSize + 5, height: Self.boxSize + 5)
                }
            }
            .opacity(isEnabled ? 1 : 0.45)
            .animation(reduceMotion ? nil : CueMotion.fastStart(duration: CueMotion.Timing.quickExit), value: isOn)
            .contentShape(Rectangle())
            .onTapGesture { isOn.toggle() }
            .focusable(isEnabled, interactions: .activate)
            .focused($isFocused)
            .onKeyPress(.space) {
                isOn.toggle()
                return .handled
            }
        }
    }
}

/// Canonical Aere Scribble alias for `BensonSwitchStyle`.
typealias CueScribbleToggleStyle = BensonSwitchStyle

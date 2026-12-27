import SwiftUI

/// Central chrome backdrop layer for Cue's floating surfaces (status pill, undo chip,
/// guide pill, confirmation card). Replaces Liquid Glass / `.ultraThinMaterial` with
/// Aere Browser's Scribble aesthetic: raised `card` paper, `1.75 pt` wobbly `ink` outline,
/// and a hard 50% checkerboard offset shadow.
///
/// Legacy color/scrim constants are preserved so existing callers and contrast tests keep compiling.
enum BensonGlass {
    /// Legacy near-black tint (retained for test/caller compatibility).
    static let darkTint = Color(red: 0.07, green: 0.08, blue: 0.11)

    /// Legacy scrim opacity (retained for test/caller compatibility).
    static let legacyScrimOpacity: Double = 0.84

    /// Legacy glass scrim opacity (retained for test/caller compatibility).
    static let glassScrimOpacity: Double = 0.76

    /// Legacy macOS 26+ glass descriptor (retained for API compatibility).
    @available(macOS 26.0, *)
    static var tintedRegular: Glass {
        .regular.tint(darkTint)
    }

    /// Scribble backdrop helper usable on all supported macOS versions (14+):
    /// `card` paper fill + `1.75 pt` wobbly `ink` border + hard checkerboard offset shadow.
    @MainActor
    static func scribbleBackdrop<S: Shape>(
        in shape: S,
        cornerRadius: CGFloat = CueTheme.Metrics.cornerRadius,
        shadowOffset: CGFloat = CueTheme.Metrics.shadowOffset,
        seed: UInt64 = CueTheme.seed(for: "chrome.backdrop")
    ) -> some View {
        ScribbleBackdropView(
            shape: shape,
            cornerRadius: cornerRadius,
            shadowOffset: shadowOffset,
            seed: seed
        )
    }

    /// Preserved macOS 26+ backdrop entry point — now renders Aere Scribble paper,
    /// wobbly ink border, and hard checkerboard shadow instead of Liquid Glass.
    @available(macOS 26.0, *)
    @MainActor
    static func darkBackdrop<S: Shape>(in shape: S) -> some View {
        scribbleBackdrop(in: shape)
    }

    private struct ScribbleBackdropView<S: Shape>: View {
        let shape: S
        let cornerRadius: CGFloat
        let shadowOffset: CGFloat
        let seed: UInt64
        @Environment(\.colorScheme) private var colorScheme

        var body: some View {
            let dark = colorScheme == .dark
            let cardColor = CueTheme.Swatches.card.color(dark: dark)
            let inkColor = CueTheme.Swatches.ink.color(dark: dark)
            let wobbly = CueWobblyRect(
                cornerRadius: cornerRadius,
                wobble: CueTheme.Metrics.cardWobble,
                seed: seed,
                anchored: true
            )

            ZStack {
                CueCheckerShadow(cornerRadius: cornerRadius, offset: shadowOffset, seed: seed)
                    .padding(.trailing, -shadowOffset)
                    .padding(.bottom, -shadowOffset)
                shape.fill(cardColor)
                wobbly.stroke(
                    inkColor,
                    style: StrokeStyle(lineWidth: CueTheme.Metrics.line, lineCap: .round, lineJoin: .round)
                )
            }
        }
    }
}

import AppKit
import SwiftUI

/// "Keep Cue up to date", with the switch for it, in setup and in `UpdateQuestionWindowController`.
struct UpdateQuestionView: View {
    let markSize: CGFloat
    let onAnswer: (Bool) -> Void

    @State private var isOn = true
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let dark = colorScheme == .dark
        let ink = CueTheme.Swatches.ink.color(dark: dark)
        let inkSecondary = CueTheme.Swatches.inkSecondary.color(dark: dark)
        let titleText = UpdateQuestion.text
        let detailText = UpdateQuestion.detail
        let switchLabel = UpdateText.switchTitle

        VStack(spacing: 0) {
            Spacer(minLength: 0)

            CueMark(size: markSize, pose: .resting)
                .accessibilityHidden(true)
                .padding(.bottom, markSize * 0.20)

            VStack(spacing: 4) {
                Text(titleText)
                    .font(CueTheme.titleFont(size: 22))
                    .foregroundStyle(ink)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)

                CueTitleUnderline(height: 6, seed: CueTheme.seed(for: "update.title.underline"))
                    .frame(maxWidth: 210)
            }

            Text(detailText)
                .font(CueTheme.bodyFont(size: 13.5))
                .foregroundStyle(inkSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 10)

            Spacer(minLength: 20)

            VStack(spacing: 12) {
                CueScribbleCard(
                    cornerRadius: CueTheme.Metrics.cornerRadius,
                    shadowOffset: CueTheme.Metrics.compactShadowOffset,
                    lineWidth: CueTheme.Metrics.line,
                    padding: 12,
                    seed: CueTheme.seed(for: "update.toggle.card")
                ) {
                    Toggle(switchLabel, isOn: $isOn)
                        .toggleStyle(CueScribbleToggleStyle())
                        .font(CueTheme.bodyFont(size: 13.5, weight: .semibold))
                        .foregroundStyle(ink)
                }

                Button {
                    onAnswer(isOn)
                } label: {
                    Text(UpdateQuestion.goOn)
                        .frame(maxWidth: .infinity)
                        .frame(height: 22)
                }
                .buttonStyle(CueScribbleButtonStyle(
                    variant: .primary,
                    seed: CueTheme.seed(for: "update.primary.btn")
                ))
            }
        }
    }
}

/// Asks someone who already finished setup, once. It never takes the keyboard from the app in front, and closing it is
/// a no.
@MainActor
final class UpdateQuestionWindowController: NSObject, NSWindowDelegate {
    static let shared = UpdateQuestionWindowController()
    static let size = NSSize(width: 448, height: 356)

    private var panel: NSPanel?

    func show() {
        guard panel == nil else { return }
        UpdateQuestion.markAsked()
        let panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: Self.size),
            styleMask: [.titled, .closable, .fullSizeContentView, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.titlebarAppearsTransparent = true
        panel.titleVisibility = .hidden
        panel.title = "Cue Updates"
        panel.isMovableByWindowBackground = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.level = .floating
        panel.standardWindowButton(.miniaturizeButton)?.isHidden = true
        panel.standardWindowButton(.zoomButton)?.isHidden = true
        panel.delegate = self
        panel.contentView = Self.contentView { [weak self] yes in
            AppState.shared.updatesAutomatically = yes
            self?.panel?.close()
        }
        panel.center()
        panel.orderFrontRegardless()
        self.panel = panel
    }

    static func contentView(onAnswer: @escaping (Bool) -> Void) -> NSView {
        let hosting = NSHostingView(rootView: UpdateQuestionPanelContent(onAnswer: onAnswer))
        // The panel has a fixed size. Left alone, the hosting view adds the title bar's height to it.
        hosting.sizingOptions = []
        hosting.frame = NSRect(origin: .zero, size: size)
        return hosting
    }

    func windowWillClose(_ notification: Notification) { panel = nil }
}

private struct UpdateQuestionPanelContent: View {
    let onAnswer: (Bool) -> Void
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isPresented = false

    var body: some View {
        let dark = colorScheme == .dark
        let reduced = reduceMotion || CueMotion.prefersReduceMotion
        let ink = CueTheme.Swatches.ink.color(dark: dark)
        let shape = CueWobblyRect(
            cornerRadius: CueTheme.Metrics.floatingCornerRadius,
            wobble: CueTheme.Metrics.cardWobble,
            seed: CueTheme.seed(for: "update.panel.frame"),
            anchored: true
        )

        ZStack {
            CueDotGridBackground()
                .clipShape(shape)
                .overlay(
                    shape.stroke(
                        ink,
                        style: StrokeStyle(lineWidth: CueTheme.Metrics.line, lineCap: .round, lineJoin: .round)
                    )
                )

            UpdateQuestionView(markSize: 66, onAnswer: onAnswer)
                .padding(.horizontal, 26)
                .padding(.top, 32)
                .padding(.bottom, 22)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .opacity(isPresented ? 1 : 0)
        .scaleEffect(isPresented || reduced ? 1 : 0.97)
        .onAppear {
            withAnimation(CueMotion.adaptiveFastStart(duration: CueMotion.Timing.panel, reduceMotion: reduced)) {
                isPresented = true
            }
        }
    }
}

import AppKit
import AVFoundation
import Security
import ServiceManagement
import Speech
import SwiftUI

/// First-run & voice-pack setup window styled in Aere Browser's Scribble UI/UX
/// (Warm Paper / Chalk on Slate dot-grid canvas, wobbly ink outlines, hard checker shadows).
@MainActor
public final class OnboardingWindowController: NSObject, NSWindowDelegate {
    public static let shared = OnboardingWindowController()

    private var window: NSWindow?

    private override init() {
        super.init()
    }

    /// Returns `true` when voice-pack downloads are still missing. Smart speech detection (Silero) always needs
    /// its model. The Parakeet voice pack is needed when it transcribes commands: Earlybird modes, in a language
    /// it covers (`usesVoicePack`). Apple's speech recognition needs no download.
    public nonisolated static func needsVoicePack(
        sttMode: STTProviderMode,
        isParakeetInstalled: Bool,
        isSileroVADInstalled: Bool,
        usesVoicePack: Bool = SpeechLanguagePlan.current.usesVoicePack
    ) -> Bool {
        let needsSilero = !isSileroVADInstalled
        let needsParakeet: Bool
        switch sttMode {
        case .earlybird, .parakeet:
            needsParakeet = usesVoicePack && !isParakeetInstalled
        case .appleLocal:
            needsParakeet = false
        }
        return needsSilero || needsParakeet
    }

    /// Title of the voice step's main button. Setup never waits for the voice pack: the button always
    /// finishes setup, and a missing pack starts (or keeps) downloading in the background.
    public nonisolated static let voiceStepPrimaryTitle = "Finish Setup"

    /// Detail line for the voice pack while setup is open: what is happening and that voice already works.
    /// `progress` is the download fraction when known.
    public nonisolated static func voicePackDetail(
        isInstalled: Bool,
        isDownloading: Bool,
        progress: Double?,
        statusNote: String,
        packName: String
    ) -> String {
        if isInstalled { return "Installed. Runs on the Apple Neural Engine ($0, offline)." }
        func sentence(_ raw: String) -> String {
            var text = raw
            while text.hasSuffix("…") || text.hasSuffix(".") { text.removeLast() }
            return text + "."
        }
        let note = statusNote.trimmingCharacters(in: .whitespacesAndNewlines)
        if isDownloading {
            if !note.isEmpty { return "\(sentence(note)) You can finish setup now." }
            if let progress { return "Downloading \(packName): \(Int((progress * 100).rounded()))%. You can finish setup now." }
            return "Downloading \(packName). You can finish setup now."
        }
        if note.hasPrefix("Download failed") {
            return "\(sentence(note)) Finish Setup tries again in the background."
        }
        return "\(packName) (about 630 MB, $0) downloads in the background after setup. Voice works right away and gets more accurate when it finishes."
    }

    /// One line for the last setup screen while the voice pack is still on its way, or nil once it is ready.
    public nonisolated static func voicePackPendingNote(isInstalled: Bool, isDownloading: Bool, progress: Double?) -> String? {
        guard !isInstalled else { return nil }
        let percent = progress.map { " (\(Int(($0 * 100).rounded()))%)" } ?? ""
        let lead = isDownloading ? "The voice pack is downloading\(percent)." : "The voice pack will download in the background."
        return "\(lead) Voice and typed commands work now; voice gets more accurate when it finishes. Progress is in the menu bar and Settings > Voice."
    }

    // MARK: - Background voice pack

    private nonisolated static let pendingVoicePackKey = "jarvis.onboarding.voicePackPending"

    /// Whether setup shows "Launch at login" switched on. A first setup does, in plain view, and nothing is
    /// registered until Finish Setup. Later, and for anyone who turned Cue off in System Settings > Login Items,
    /// it shows what is really set.
    nonisolated static func launchAtLoginStartsOn(status: SMAppService.Status, setupDone: Bool) -> Bool {
        if status == .enabled { return true }
        return !setupDone && status != .requiresApproval
    }

    /// Set when setup finished before the voice pack did, so the download resumes after a relaunch.
    public nonisolated static var isVoicePackPendingFromSetup: Bool {
        get { UserDefaults.standard.bool(forKey: pendingVoicePackKey) }
        set { UserDefaults.standard.set(newValue, forKey: pendingVoicePackKey) }
    }

    /// Starts any missing voice-pack models the current speech settings need. Typed commands never
    /// wait for them, and voice keeps using the built-in engine (Earlybird, or Apple Speech) meanwhile.
    public static func startMissingVoicePackDownloads(_ state: AppState) {
        let missing = needsVoicePack(
            sttMode: state.sttMode,
            isParakeetInstalled: state.isParakeetInstalled,
            isSileroVADInstalled: state.isSileroVADInstalled
        )
        guard missing else {
            isVoicePackPendingFromSetup = false
            return
        }
        isVoicePackPendingFromSetup = true
        if !state.isSileroVADInstalled && !state.isSileroVADDownloading {
            SileroVADController.shared.downloadAndLoad()
        }
        let needsParakeet = (state.sttMode == .earlybird || state.sttMode == .parakeet)
            && SpeechLanguagePlan.current.usesVoicePack
        if needsParakeet && !state.isParakeetInstalled && !state.isParakeetDownloading {
            ParakeetLocalSTT.shared.downloadModel()
        }
    }

    /// After a relaunch, resumes a voice-pack download that setup started but did not see finish.
    public static func resumeBackgroundVoicePackIfNeeded(_ state: AppState) {
        guard state.hasCompletedOnboarding, isVoicePackPendingFromSetup else { return }
        state.appendLog("Voice pack: resuming the download started during setup")
        startMissingVoicePackDownloads(state)
    }

    private var wasVoicePackDownloading = false

    /// Follows a voice-pack download that setup handed to the background: clears the pending flag once
    /// the pack is ready, and says so (with a retry) if the download stops while setup is closed.
    public func trackBackgroundVoicePack(_ state: AppState) {
        let downloading = state.isParakeetDownloading || state.isSileroVADDownloading
        defer { wasVoicePackDownloading = downloading }
        guard Self.isVoicePackPendingFromSetup, state.hasCompletedOnboarding else { return }
        let missing = Self.needsVoicePack(
            sttMode: state.sttMode,
            isParakeetInstalled: state.isParakeetInstalled,
            isSileroVADInstalled: state.isSileroVADInstalled
        )
        if !missing {
            Self.isVoicePackPendingFromSetup = false
            state.appendLog("Voice pack ready: voice now uses the more accurate engine")
            return
        }
        guard wasVoicePackDownloading, !downloading, window == nil else { return }
        state.showReply(
            "The voice pack download stopped. Voice still works with the built-in engine, and Cue tries again next time it starts.",
            autoHideAfter: 12,
            speak: false,
            actionLabel: "Retry"
        ) {
            OnboardingWindowController.startMissingVoicePackDownloads(AppState.shared)
        }
    }

    /// Returns the initial onboarding step to auto-present on launch (`0` = Welcome, `4` = Voice Pack),
    /// or `nil` when onboarding should stay hidden.
    /// Never reopens onboarding once `hasCompletedOnboarding` is true.
    public nonisolated static func autoPresentStep(
        hasCompletedOnboarding: Bool,
        needsSetup: Bool,
        needsVoicePack: Bool
    ) -> Int? {
        if hasCompletedOnboarding { return nil }
        if needsSetup { return 0 }
        if needsVoicePack { return OnboardingStep.voicePack }
        return nil
    }

    public func show(startStep: Int = 0) {
        if let existing = window {
            existing.delegate = nil
            existing.close()
            window = nil
        }

        let windowSize = NSSize(width: 492, height: 560)
        let win = NSWindow(
            contentRect: NSRect(origin: .zero, size: windowSize),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        win.title = "Welcome to Cue"
        win.titleVisibility = .visible
        win.titlebarAppearsTransparent = false
        win.backgroundColor = CueTheme.Swatches.paper.nsColor
        win.isMovableByWindowBackground = true
        win.isMovable = true
        win.isReleasedWhenClosed = false
        win.contentMinSize = windowSize
        win.contentMaxSize = windowSize
        win.delegate = self

        let rootView = OnboardingRootView(
            appState: AppState.shared,
            initialStep: startStep,
            onClose: { [weak self] in
                self?.close()
            }
        )
        let hosting = MovableOnboardingHostingView(rootView: rootView)
        hosting.sizingOptions = []
        hosting.frame = NSRect(origin: .zero, size: windowSize)
        win.contentView = hosting
        win.setContentSize(windowSize)
        win.center()
        win.makeKeyAndOrderFront(nil)
        NSApp.activate()
        self.window = win
    }

    public func close() {
        window?.close()
        window = nil
    }

    public func windowWillClose(_ notification: Notification) {
        window = nil
    }
}

private final class MovableOnboardingHostingView<Content: View>: NSHostingView<Content> {
    override var mouseDownCanMoveWindow: Bool { true }
}

/// The steps after Welcome (0), the model (1) and permissions (2).
enum OnboardingStep {
    static let updates = 3
    static let voicePack = 4
    static let done = 5
}

// MARK: - Aere Scribble Palette (Warm Paper / Chalk on Slate)

struct OnboardingPalette {
    let isDark: Bool

    var bg: Color { CueTheme.Swatches.paper.color(dark: isDark) }
    var surface: Color { CueTheme.Swatches.card.color(dark: isDark) }
    var surfaceSelected: Color { CueTheme.Swatches.card.color(dark: isDark) }
    var fieldBg: Color { CueTheme.Swatches.paper.color(dark: isDark) }

    var border: Color { CueTheme.Swatches.ink.color(dark: isDark) }
    var borderStrong: Color { CueTheme.Swatches.ink.color(dark: isDark) }

    var textPrimary: Color { CueTheme.Swatches.ink.color(dark: isDark) }
    var textSecondary: Color { CueTheme.Swatches.inkSecondary.color(dark: isDark) }
    var textTertiary: Color { CueTheme.Swatches.inkSecondary.color(dark: isDark) }

    var primaryBg: Color { CueTheme.Swatches.ink.color(dark: isDark) }
    var primaryFg: Color { CueTheme.Swatches.onInk.color(dark: isDark) }
    var primaryMutedBg: Color { CueTheme.Swatches.inkFaint.color(dark: isDark) }
    var primaryMutedFg: Color { CueTheme.Swatches.ink.color(dark: isDark) }

    var secondaryBg: Color { CueTheme.Swatches.card.color(dark: isDark) }
    var secondaryFg: Color { CueTheme.Swatches.ink.color(dark: isDark) }

    var segmentTrack: Color { CueTheme.Swatches.paper.color(dark: isDark) }
    var segmentSelectedBg: Color { CueTheme.Swatches.ink.color(dark: isDark) }
    var segmentSelectedBorder: Color { CueTheme.Swatches.ink.color(dark: isDark) }
    var segmentSelectedFg: Color { CueTheme.Swatches.onInk.color(dark: isDark) }

    var dotActive: Color { CueTheme.Swatches.accent.color(dark: isDark) }
    var dotInactive: Color { CueTheme.Swatches.inkFaint.color(dark: isDark) }

    var badgeBg: Color { CueTheme.Swatches.paper.color(dark: isDark) }
    var badgeFg: Color { CueTheme.Swatches.inkSecondary.color(dark: isDark) }

    var iconTileBg: Color { CueTheme.Swatches.paper.color(dark: isDark) }
    var iconTileFg: Color { CueTheme.Swatches.ink.color(dark: isDark) }

    var accent: Color { CueTheme.Swatches.accent.color(dark: isDark) }
    var warning: Color { CueTheme.Swatches.warningText.color(dark: isDark) }
    var cardShadow: Color { Color.clear }
    var replyCardBg: Color { CueTheme.Swatches.card.color(dark: isDark) }
    var replyCardShadow: Color { Color.clear }
}

private enum OnboardingProvider: String, CaseIterable, Identifiable {
    case openRouter = "OpenRouter"
    case anthropic = "Anthropic"
    case openAI = "OpenAI"
    case local = "Local"
    var id: String { rawValue }
}

private enum OnboardingPreviewStage: Equatable {
    case idle, listening, thinking, opening, replied
}

// MARK: - Root View

struct OnboardingRootView: View {
    @ObservedObject var appState: AppState
    let initialStep: Int
    let onClose: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var step: Int
    @State private var goingForward: Bool = true
    /// The question about automatic updates is a step only while it is still open.
    private let asksAboutUpdates: Bool
    private let control: ControlPermission

    // Step 0 preview
    @State private var previewStage: OnboardingPreviewStage = .idle
    @State private var previewTask: Task<Void, Never>?

    // Step 1 provider / API key
    @State private var provider: OnboardingProvider
    @State private var apiKeyInput: String = ""
    @State private var localHostInput: String
    @State private var localModelInput: String
    @State private var localKeyInput: String = ""
    @State private var keyError: String? = nil
    @State private var isCheckingKey: Bool = false
    /// Set after a key was rejected once, so a second press continues anyway.
    @State private var allowContinueDespiteKeyProblem: Bool = false
    @State private var lastRejectedKey: String? = nil
    @State private var keyValidationGeneration: Int = 0
    @StateObject private var openRouterSignIn = OpenRouterSignInController()

    // Voice pack step
    @State private var downloadError: String? = nil
    /// What the switch shows. Finish Setup applies it.
    @State private var launchAtLogin: Bool

    /// - Parameter openingStep: for snapshots, a later step of a setup that began at `initialStep`.
    init(
        appState: AppState,
        initialStep: Int,
        openingStep: Int? = nil,
        asksAboutUpdates: Bool = UpdateQuestion.isOpen,
        control: ControlPermission = .thisMac,
        onClose: @escaping () -> Void
    ) {
        self.appState = appState
        self.control = control
        self.asksAboutUpdates = asksAboutUpdates
        self.initialStep = initialStep
        self.onClose = onClose
        self._step = State(initialValue: openingStep ?? initialStep)
        self._launchAtLogin = State(initialValue: OnboardingWindowController.launchAtLoginStartsOn(
            status: SMAppService.mainApp.status, setupDone: appState.hasCompletedOnboarding
        ))
        let initialProv: OnboardingProvider = {
            switch appState.providerChoice {
            case .openAI: return .openAI
            case .openRouter: return .openRouter
            case .custom: return .local
            case .anthropic, .auto:
                // With no key saved yet, start on OpenRouter: signing in takes one browser approval.
                let anyCloudKey = appState.hasAnthropicKey || appState.hasOpenAIKey || appState.hasOpenRouterKey
                return anyCloudKey ? .anthropic : .openRouter
            }
        }()
        self._provider = State(initialValue: initialProv)
        let savedURL = appState.customBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let isLocal = CustomOpenAIClient.resolvedEndpointURL(from: savedURL).map(CustomOpenAIClient.isLocalEndpoint) ?? false
        self._localHostInput = State(initialValue: isLocal ? savedURL : "http://localhost:11434/v1")
        let savedModel = appState.customModelID.trimmingCharacters(in: .whitespacesAndNewlines)
        self._localModelInput = State(initialValue: isLocal && !savedModel.isEmpty ? savedModel : "qwen3.5:9b")
    }

    private var isDark: Bool { colorScheme == .dark }
    private var p: OnboardingPalette { OnboardingPalette(isDark: isDark) }

    private var selectedKeySaved: Bool {
        switch provider {
        case .anthropic: return appState.hasAnthropicKey
        case .openAI: return appState.hasOpenAIKey
        case .openRouter: return appState.hasOpenRouterKey
        case .local:
            let modelOK = !localModelInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            let endpointOK = CustomOpenAIClient.resolvedEndpointURL(from: localHostInput).map(CustomOpenAIClient.isLocalEndpoint) ?? false
            return modelOK && endpointOK
        }
    }

    private var hasKeyOrLocalReady: Bool {
        if selectedKeySaved { return true }
        if provider == .local { return false }
        return apiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines).count >= 6
    }

    private var allPermsGranted: Bool {
        appState.permissions.microphone && appState.permissions.accessibility && appState.permissions.screenRecording
    }

    /// The voice pack transcribes commands in the speech language (Apple's speech recognition does otherwise).
    private var requiresParakeet: Bool {
        (appState.sttMode == .earlybird || appState.sttMode == .parakeet) && SpeechLanguagePlan.current.usesVoicePack
    }

    private func go(to next: Int) {
        keyValidationGeneration &+= 1
        isCheckingKey = false
        previewTask?.cancel()
        previewTask = nil
        previewStage = .idle
        goingForward = next >= step
        if reduceMotion || CueMotion.prefersReduceMotion {
            withAnimation(CueMotion.reduceMotionFade) {
                step = next
            }
        } else {
            withAnimation(CueMotion.fastStart(duration: CueMotion.Timing.panel)) {
                step = next
            }
        }
    }

    private func stepTransition() -> AnyTransition {
        if reduceMotion || CueMotion.prefersReduceMotion {
            return .opacity
        }
        let insertion = AnyTransition.move(edge: goingForward ? .trailing : .leading).combined(with: .opacity)
        let removal = AnyTransition.move(edge: goingForward ? .leading : .trailing).combined(with: .opacity)
        return .asymmetric(insertion: insertion, removal: removal)
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar

            ZStack {
                switch step {
                case 0:
                    welcomeStep.transition(stepTransition())
                case 1:
                    apiKeyStep.transition(stepTransition())
                case 2:
                    permissionsStep.transition(stepTransition())
                case OnboardingStep.updates:
                    updatesStep.transition(stepTransition())
                case OnboardingStep.voicePack:
                    voicePackStep.transition(stepTransition())
                default:
                    doneStep.transition(stepTransition())
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
        }
        .padding(.horizontal, 26)
        .padding(.top, 12)
        .padding(.bottom, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            CueDotGridBackground()
                .allowsHitTesting(false)
        )
        .onAppear {
            appState.refreshKeychainStatus()
            appState.isSileroVADInstalled = SileroVADController.isModelCachedOnDisk()
            ParakeetLocalSTT.shared.refreshInstallState()
            refreshPermissions()
        }
        .onDisappear {
            previewTask?.cancel()
        }
        .task(id: step) {
            guard step == 2 else { return }
            while !Task.isCancelled {
                refreshPermissions()
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
    }

    // MARK: - Top Bar

    private var dottedSteps: [Int] {
        asksAboutUpdates ? [1, 2, OnboardingStep.updates, OnboardingStep.voicePack] : [1, 2, OnboardingStep.voicePack]
    }

    private var topBar: some View {
        HStack {
            Spacer().frame(width: 44)
            Spacer()
            if dottedSteps.contains(step) && initialStep == 0 {
                HStack(spacing: 8) {
                    ForEach(dottedSteps, id: \.self) { idx in
                        let isActive = idx == step
                        let isDone = idx < step
                        RoundedRectangle(cornerRadius: 3)
                            .fill(isActive ? p.accent : (isDone ? p.textPrimary : p.dotInactive))
                            .frame(width: isActive ? 18 : 7, height: 6)
                            .overlay(
                                RoundedRectangle(cornerRadius: 3)
                                    .stroke(p.border, lineWidth: isActive || isDone ? 1.1 : 0.7)
                            )
                    }
                }
                .animation(
                    reduceMotion ? CueMotion.reduceMotionFade : CueMotion.fastStart(duration: CueMotion.Timing.morph),
                    value: step
                )
                .transition(.opacity)
            }
            Spacer()
            Spacer().frame(width: 44)
        }
        .frame(height: 24)
    }

    // MARK: - Step 0: Welcome

    private var welcomePose: CueMascotPose {
        switch previewStage {
        case .idle: return .resting
        case .listening: return .listening
        case .thinking: return .thinking
        case .opening: return .acting
        case .replied: return .happy
        }
    }

    private var welcomeStep: some View {
        VStack(spacing: 0) {
            Spacer()

            CueMark(size: 98, pose: welcomePose)
                .accessibilityHidden(true)
                .padding(.bottom, 18)

            VStack(spacing: 4) {
                Text("Meet Cue")
                    .font(CueTheme.titleFont(size: 30))
                    .foregroundStyle(p.textPrimary)

                CueTitleUnderline(height: 7, seed: CueTheme.seed(for: "onboarding.welcome.underline"))
                    .frame(width: 140)
            }

            Text("Hands-free voice control for your Mac.\nLocal speech, your own API key.")
                .font(CueTheme.bodyFont(size: 14))
                .foregroundStyle(p.textSecondary)
                .multilineTextAlignment(.center)
                .lineSpacing(3)
                .padding(.top, 10)
                .padding(.horizontal, 12)

            ZStack {
                if previewStage != .idle {
                    miniPreviewCard
                        .transition(.scale(scale: 0.96).combined(with: .opacity))
                }
            }
            .frame(height: previewStage == .idle ? 20 : 96)
            .padding(.top, 18)
            .animation(
                reduceMotion ? CueMotion.reduceMotionFade : CueMotion.fastStart(duration: CueMotion.Timing.overlayIn),
                value: previewStage
            )

            Spacer()

            VStack(spacing: 10) {
                Button { go(to: 1) } label: {
                    Text("Get Started")
                        .frame(maxWidth: .infinity)
                        .frame(height: 24)
                }
                .buttonStyle(CueScribbleButtonStyle(
                    variant: .primary,
                    seed: CueTheme.seed(for: "onboarding.getStarted")
                ))

                Button { runMiniPreview() } label: {
                    HStack(spacing: 6) {
                        Image(systemName: previewStage == .idle ? "play.fill" : "arrow.clockwise")
                            .font(.system(size: 10.5, weight: .semibold))
                        Text(previewStage == .idle ? "Play preview" : "Replay preview")
                            .font(CueTheme.bodyFont(size: 12.5, weight: .semibold))
                    }
                    .foregroundStyle(p.textSecondary)
                    .frame(height: 28)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    @ViewBuilder
    private var miniPreviewCard: some View {
        switch previewStage {
        case .idle:
            EmptyView()
        case .listening, .thinking, .opening:
            let label = previewStage == .listening ? "Listening" : (previewStage == .thinking ? "Thinking" : "Opening")
            VStack(spacing: 8) {
                CueScribbleCard(
                    cornerRadius: CueTheme.Metrics.compactCornerRadius,
                    shadowOffset: CueTheme.Metrics.compactShadowOffset,
                    lineWidth: CueTheme.Metrics.line,
                    padding: 8,
                    seed: CueTheme.seed(for: "onboarding.preview.pill")
                ) {
                    HStack(spacing: 8) {
                        Circle()
                            .fill(p.accent)
                            .frame(width: 7, height: 7)
                        Text(label)
                            .font(CueTheme.bodyFont(size: 12.5, weight: .bold))
                            .foregroundStyle(p.textPrimary)
                        RoundedRectangle(cornerRadius: 2)
                            .fill(p.textPrimary)
                            .frame(width: 8, height: 8)
                    }
                    .padding(.horizontal, 6)
                }

                Text(previewStage == .listening ? "\"Hey Cue, open YouTube\"" : "Handled locally")
                    .font(CueTheme.monoFont(size: 11))
                    .foregroundStyle(p.textSecondary)
            }
        case .replied:
            CueScribbleCard(
                cornerRadius: CueTheme.Metrics.cornerRadius,
                shadowOffset: CueTheme.Metrics.compactShadowOffset,
                lineWidth: CueTheme.Metrics.line,
                padding: 12,
                seed: CueTheme.seed(for: "onboarding.preview.reply")
            ) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Cue")
                        .font(CueTheme.titleFont(size: 13))
                        .foregroundStyle(p.accent)
                    Text("Opened YouTube. Replies stream into a small index card like this.")
                        .font(CueTheme.bodyFont(size: 12.5))
                        .foregroundStyle(p.textPrimary)
                        .lineSpacing(2)
                }
                .frame(maxWidth: 320, alignment: .leading)
            }
        }
    }

    private func runMiniPreview() {
        previewTask?.cancel()
        previewTask = Task { @MainActor in
            previewStage = .listening
            try? await Task.sleep(nanoseconds: 950_000_000)
            guard !Task.isCancelled else { return }
            previewStage = .thinking
            try? await Task.sleep(nanoseconds: 650_000_000)
            guard !Task.isCancelled else { return }
            previewStage = .opening
            try? await Task.sleep(nanoseconds: 650_000_000)
            guard !Task.isCancelled else { return }
            previewStage = .replied
        }
    }

    // MARK: - Step 1: API Key

    private var apiKeyStep: some View {
        VStack(alignment: .leading, spacing: 0) {
            stepHeader(
                title: "Connect a model",
                subtitle: "Tuned best for Claude Haiku 5.5. Local models are experimental.",
                pose: .listening,
                seedKey: "onboarding.model"
            )
            .padding(.top, 14)

            HStack(spacing: 6) {
                ForEach(OnboardingProvider.allCases) { item in
                    let selected = provider == item
                    Button {
                        withAnimation(CueMotion.adaptiveFastStart(duration: CueMotion.Timing.barIn, reduceMotion: reduceMotion)) {
                            keyValidationGeneration &+= 1
                            isCheckingKey = false
                            openRouterSignIn.cancel()
                            provider = item
                            apiKeyInput = ""
                            keyError = nil
                            allowContinueDespiteKeyProblem = false
                            lastRejectedKey = nil
                        }
                    } label: {
                        Text(item.rawValue)
                            .font(CueTheme.bodyFont(size: 12, weight: selected ? .bold : .medium))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(CueScribbleButtonStyle(
                        variant: selected ? .primary : .secondary,
                        isCircled: selected,
                        isCompact: true,
                        seed: CueTheme.seed(for: "onboarding.provider.\(item.rawValue)")
                    ))
                    .disabled(isCheckingKey)
                }
            }
            .opacity(isCheckingKey ? 0.65 : 1.0)
            .padding(.top, 18)

            if provider == .local {
                let isGemini = localHostInput.lowercased().contains("googleapis.com")
                    || localHostInput.lowercased().contains("gemini")
                    || localModelInput.lowercased().contains("gemini")
                CueScribbleCard(
                    cornerRadius: CueTheme.Metrics.cornerRadius,
                    shadowOffset: CueTheme.Metrics.compactShadowOffset,
                    lineWidth: CueTheme.Metrics.line,
                    padding: 14,
                    seed: CueTheme.seed(for: "onboarding.local.card")
                ) {
                    VStack(alignment: .leading, spacing: 11) {
                        inputField(label: "Endpoint URL", placeholder: "http://localhost:11434/v1", text: $localHostInput, isSecure: false)
                        inputField(label: "Model ID", placeholder: "qwen3.5:9b", text: $localModelInput, isSecure: false)
                        inputField(label: "API Key (optional)", placeholder: "Only if your server requires one", text: $localKeyInput, isSecure: true)
                        if keyError == nil {
                            Text(isGemini
                                 ? "Experimental. Gemini uses 0-1000 click coordinates automatically. Cue is tuned best for Claude Haiku 5.5."
                                 : "Experimental. Ollama, LM Studio and MLX need no key. Smaller local models miss clicks more often than Haiku 5.5.")
                                .font(CueTheme.bodyFont(size: 11.5))
                                .foregroundStyle(p.textSecondary)
                        }
                    }
                }
                .padding(.top, 14)
            } else {
                let (placeholder, modelHint) = cloudKeyDetails
                let offersSignIn = provider == .openRouter && !selectedKeySaved
                CueScribbleCard(
                    cornerRadius: CueTheme.Metrics.cornerRadius,
                    shadowOffset: CueTheme.Metrics.compactShadowOffset,
                    lineWidth: CueTheme.Metrics.line,
                    padding: 14,
                    seed: CueTheme.seed(for: "onboarding.cloud.card")
                ) {
                    VStack(alignment: .leading, spacing: 8) {
                        if offersSignIn {
                            openRouterSignInBlock
                                .padding(.bottom, 8)
                        }
                        Text(offersSignIn ? "Or paste a key" : "\(provider.rawValue) API key")
                            .font(CueTheme.bodyFont(size: 12, weight: .semibold))
                            .foregroundStyle(p.textSecondary)

                        if selectedKeySaved && apiKeyInput.isEmpty {
                            HStack(spacing: 8) {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.system(size: 15))
                                    .foregroundStyle(p.accent)
                                Text("Saved in macOS Keychain")
                                    .font(CueTheme.bodyFont(size: 13, weight: .semibold))
                                    .foregroundStyle(p.textPrimary)
                                Spacer()
                            }
                            .padding(.horizontal, 12)
                            .frame(height: 38)
                            .background(
                                CueWobblyRect(
                                    cornerRadius: CueTheme.Metrics.inputCornerRadius,
                                    wobble: CueTheme.Metrics.inputWobble,
                                    seed: CueTheme.seed(for: "onboarding.key.saved"),
                                    anchored: true
                                )
                                .fill(p.fieldBg)
                                .overlay(
                                    CueWobblyRect(
                                        cornerRadius: CueTheme.Metrics.inputCornerRadius,
                                        wobble: CueTheme.Metrics.inputWobble,
                                        seed: CueTheme.seed(for: "onboarding.key.saved"),
                                        anchored: true
                                    )
                                    .stroke(p.border, lineWidth: CueTheme.Metrics.hairline)
                                )
                            )
                            .transition(.opacity)
                        } else {
                            HStack(spacing: 8) {
                                SecureField(placeholder, text: $apiKeyInput)
                                    .textFieldStyle(.plain)
                                    .font(CueTheme.monoFont(size: 12.5))
                                    .foregroundStyle(p.textPrimary)
                                    .disabled(isCheckingKey)
                                    .onChange(of: apiKeyInput) { _, _ in
                                        keyValidationGeneration &+= 1
                                        allowContinueDespiteKeyProblem = false
                                        lastRejectedKey = nil
                                        keyError = nil
                                    }
                                if isCheckingKey {
                                    ProgressView()
                                        .controlSize(.small)
                                        .accessibilityLabel("Checking key")
                                        .transition(.opacity)
                                }
                            }
                            .padding(.horizontal, 12)
                            .frame(height: 38)
                            .background(
                                CueWobblyRect(
                                    cornerRadius: CueTheme.Metrics.inputCornerRadius,
                                    wobble: CueTheme.Metrics.inputWobble,
                                    seed: CueTheme.seed(for: "onboarding.key.field"),
                                    anchored: true
                                )
                                .fill(p.fieldBg)
                                .overlay(
                                    CueWobblyRect(
                                        cornerRadius: CueTheme.Metrics.inputCornerRadius,
                                        wobble: CueTheme.Metrics.inputWobble,
                                        seed: CueTheme.seed(for: "onboarding.key.field"),
                                        anchored: true
                                    )
                                    .stroke(p.border, lineWidth: CueTheme.Metrics.hairline)
                                )
                            )
                            .transition(.opacity)
                        }

                        Text(modelHint)
                            .font(CueTheme.bodyFont(size: 11.5))
                            .foregroundStyle(p.textSecondary)
                            .padding(.top, 2)
                    }
                    .animation(
                        CueMotion.adaptiveFastStart(duration: CueMotion.Timing.morph, reduceMotion: reduceMotion || CueMotion.prefersReduceMotion),
                        value: selectedKeySaved && apiKeyInput.isEmpty
                    )
                    .animation(
                        CueMotion.adaptiveFastStart(duration: CueMotion.Timing.barIn, reduceMotion: reduceMotion || CueMotion.prefersReduceMotion),
                        value: isCheckingKey
                    )
                }
                .padding(.top, 16)
                .transition(.opacity)
            }

            if let err = keyError {
                Text(err)
                    .font(CueTheme.bodyFont(size: 12, weight: .medium))
                    .foregroundStyle(p.warning)
                    .padding(.top, 8)
                    .transition(.opacity)
            }

            Spacer()

            HStack(spacing: 6) {
                Image(systemName: "lock.fill")
                    .font(.system(size: 10.5))
                    .foregroundStyle(p.textSecondary)
                Text("Stored in macOS Keychain. Sent only to your chosen provider.")
                    .font(CueTheme.bodyFont(size: 11))
                    .foregroundStyle(p.textSecondary)
            }
            .padding(.bottom, 12)

            footerNav(
                backStep: 0,
                backDisabled: isCheckingKey || openRouterSignIn.isWaiting,
                primaryTitle: isCheckingKey
                    ? "Checking key…"
                    : (allowContinueDespiteKeyProblem ? "Continue anyway" : (hasKeyOrLocalReady ? "Continue" : "Skip for now")),
                primaryHighlighted: hasKeyOrLocalReady && !isCheckingKey,
                primaryDisabled: isCheckingKey || openRouterSignIn.isWaiting,
                primaryAction: { commitProviderAndContinue() }
            )
        }
    }

    /// The main way to connect: approve Cue on openrouter.ai and the key arrives by itself.
    private var openRouterSignInBlock: some View {
        VStack(alignment: .leading, spacing: 7) {
            Button {
                startOpenRouterSignIn()
            } label: {
                HStack(spacing: 8) {
                    if openRouterSignIn.isWaiting {
                        ProgressView()
                            .controlSize(.small)
                    }
                    Text(openRouterSignIn.isWaiting ? "Waiting for your browser…" : "Sign in with OpenRouter")
                }
                .frame(maxWidth: .infinity)
                .frame(height: 22)
            }
            .buttonStyle(CueScribbleButtonStyle(
                variant: openRouterSignIn.isWaiting ? .secondary : .primary,
                seed: CueTheme.seed(for: "onboarding.openrouter.signin")
            ))
            .disabled(openRouterSignIn.isWaiting || isCheckingKey)
            .accessibilityHint("Opens OpenRouter in your browser")

            HStack(spacing: 6) {
                if let failure = openRouterSignIn.failureMessage {
                    Text(failure)
                        .foregroundStyle(p.warning)
                } else {
                    Text(openRouterSignIn.isWaiting
                         ? "Approve Cue in your browser, then come back here."
                         : "Opens your browser. Cue keeps the new key in your Keychain.")
                        .foregroundStyle(p.textSecondary)
                }
                Spacer(minLength: 4)
                if openRouterSignIn.isWaiting {
                    Button("Cancel") { openRouterSignIn.cancel() }
                        .buttonStyle(.plain)
                        .font(CueTheme.bodyFont(size: 11.5, weight: .semibold))
                        .foregroundStyle(p.accent)
                }
            }
            .font(CueTheme.bodyFont(size: 11.5))
        }
    }

    private func startOpenRouterSignIn() {
        keyValidationGeneration &+= 1
        isCheckingKey = false
        keyError = nil
        allowContinueDespiteKeyProblem = false
        lastRejectedKey = nil
        apiKeyInput = ""
        openRouterSignIn.start { _ in
            appState.providerChoice = .openRouter
        }
    }

    private var cloudKeyDetails: (String, String) {
        switch provider {
        case .anthropic: return ("sk-ant-api03-...", "Cue is tuned for Claude Haiku 5.5.")
        case .openAI: return ("sk-proj-...", "Uses GPT-6 Luna. Cue is tuned best for Claude Haiku 5.5.")
        case .openRouter: return ("sk-or-v1-...", "Uses \(appState.openRouterModelID). Change models from the Cue menu.")
        case .local: return ("", "")
        }
    }

    private func commitProviderAndContinue() {
        keyError = nil
        switch provider {
        case .anthropic, .openAI, .openRouter:
            let account: KeychainStore.Account
            let choice: LLMProviderChoice
            let validatorProvider: APIKeyValidator.Provider
            switch provider {
            case .anthropic:
                account = .anthropic
                choice = .anthropic
                validatorProvider = .anthropic
            case .openAI:
                account = .openAI
                choice = .openAI
                validatorProvider = .openAI
            case .openRouter:
                account = .openRouter
                choice = .openRouter
                validatorProvider = .openRouter
            case .local:
                return
            }

            let trimmed = apiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
            appState.providerChoice = choice
            guard !trimmed.isEmpty else {
                go(to: 2)
                return
            }
            if allowContinueDespiteKeyProblem && lastRejectedKey == trimmed {
                allowContinueDespiteKeyProblem = false
                lastRejectedKey = nil
                apiKeyInput = ""
                go(to: 2)
                return
            }
            let status = KeychainStore.saveWithStatus(trimmed, for: account)
            guard status == errSecSuccess else {
                keyError = KeychainStore.describeError(status)
                return
            }
            appState.refreshKeychainStatus()
            allowContinueDespiteKeyProblem = false
            lastRejectedKey = nil
            isCheckingKey = true
            keyValidationGeneration &+= 1
            let generation = keyValidationGeneration
            Task { @MainActor in
                let result = await APIKeyValidator.validate(provider: validatorProvider, key: trimmed)
                guard keyValidationGeneration == generation else { return }
                isCheckingKey = false
                if result.isProblem {
                    keyError = result.note
                    lastRejectedKey = trimmed
                    allowContinueDespiteKeyProblem = true
                } else {
                    apiKeyInput = ""
                    go(to: 2)
                }
            }
        case .local:
            let url = localHostInput.trimmingCharacters(in: .whitespacesAndNewlines)
            let model = localModelInput.trimmingCharacters(in: .whitespacesAndNewlines)
            if !url.isEmpty {
                appState.customBaseURL = url
            }
            if !model.isEmpty {
                appState.customModelID = model
            }
            let localKey = localKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
            if !localKey.isEmpty {
                let status = KeychainStore.saveWithStatus(localKey, for: .custom)
                guard status == errSecSuccess else {
                    keyError = KeychainStore.describeError(status)
                    return
                }
                localKeyInput = ""
                appState.refreshKeychainStatus()
            }
            if selectedKeySaved {
                appState.providerChoice = .custom
            }
            go(to: 2)
        }
    }

    // MARK: - Step 2: Permissions

    private var permissionsStep: some View {
        VStack(alignment: .leading, spacing: 0) {
            stepHeader(
                title: "Allow permissions",
                subtitle: "Cue runs locally and uses three macOS permissions.",
                pose: .confirming,
                seedKey: "onboarding.permissions"
            )
            .padding(.top, 14)

            VStack(spacing: 10) {
                permissionRow(
                    icon: "mic.fill",
                    title: "Microphone",
                    detail: "Listen for your wake word and voice commands locally",
                    granted: appState.permissions.microphone,
                    onAllow: { requestMicPermission() }
                )
                permissionRow(
                    icon: "hand.point.up.left.fill",
                    title: control.title,
                    detail: control.detail(usual: "Click, type, scroll, and read UI labels for you"),
                    detailLines: control.isOverride ? 5 : 2,
                    granted: appState.permissions.accessibility,
                    onAllow: { requestAccessibilityPermission() }
                )
                permissionRow(
                    icon: "macwindow",
                    title: "Screen Recording",
                    detail: "View your screen only when a task needs it",
                    granted: appState.permissions.screenRecording,
                    onAllow: { requestScreenPermission() }
                )
            }
            .padding(.top, 18)

            Spacer()

            HStack(spacing: 6) {
                Image(systemName: "shield.lefthalf.filled")
                    .font(.system(size: 11))
                    .foregroundStyle(p.textSecondary)
                Text("Privacy Shield masks password managers, keys, and cards before upload.")
                    .font(CueTheme.bodyFont(size: 11))
                    .foregroundStyle(p.textSecondary)
            }
            .padding(.bottom, 12)

            footerNav(
                backStep: 1,
                primaryTitle: allPermsGranted ? "Continue" : "Continue anyway",
                primaryHighlighted: allPermsGranted,
                primaryDisabled: false,
                primaryAction: { go(to: asksAboutUpdates && UpdateQuestion.isOpen ? OnboardingStep.updates : OnboardingStep.voicePack) }
            )
        }
    }

    private func requestMicPermission() {
        let status = AVCaptureDevice.authorizationStatus(for: .audio)
        if status == .denied || status == .restricted {
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") {
                NSWorkspace.shared.open(url)
            }
            refreshPermissions()
        } else {
            Task { @MainActor in
                _ = await WakeAndSTTManager.shared.requestPermissions()
                refreshPermissions()
            }
        }
    }

    private func requestAccessibilityPermission() {
        PermissionQuestion.ask(orOpen: SettingsActions.PrivacyPane.accessibility.url) {
            _ = AccessibilityEngine.shared.isTrusted(prompt: true)
        }
        refreshPermissions()
    }

    private func requestScreenPermission() {
        PermissionQuestion.ask(orOpen: SettingsActions.PrivacyPane.screenRecording.url) {
            _ = ScreenVisionEngine.shared.requestScreenRecordingPermission()
        }
        refreshPermissions()
    }

    private func refreshPermissions() {
        appState.permissions.microphone = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        appState.permissions.speechRecognition = SFSpeechRecognizer.authorizationStatus() == .authorized
        appState.permissions.accessibility = AccessibilityEngine.shared.isTrusted(prompt: false)
        appState.permissions.screenRecording = ScreenVisionEngine.shared.hasScreenRecordingPermission()
        if appState.permissions.accessibility {
            InputInjector.shared.startHardwareMonitor()
        }
        let canEarlybird = EarlybirdLocalSTT.isAvailableOnDisk() && appState.sttMode.usesEarlybirdTriggerWhenAvailable
        if appState.permissions.microphone && (appState.permissions.speechRecognition || canEarlybird)
            && appState.isWakeListeningEnabled && !WakeAndSTTManager.shared.isRunning {
            WakeAndSTTManager.shared.startListening()
        }
    }

    // MARK: - Step 3: Auto-Updates & Step 4: Voice Pack

    private var areRequiredVoiceModelsReady: Bool {
        !OnboardingWindowController.needsVoicePack(
            sttMode: appState.sttMode,
            isParakeetInstalled: appState.isParakeetInstalled,
            isSileroVADInstalled: appState.isSileroVADInstalled
        )
    }

    private var isVoicePackBusy: Bool {
        appState.isSileroVADDownloading || (requiresParakeet && appState.isParakeetDownloading)
    }

    private var updatesStep: some View {
        UpdateQuestionView(markSize: 88) { yes in
            appState.updatesAutomatically = yes
            go(to: OnboardingStep.voicePack)
        }
        // Shown counts as asked: closing setup here is a no.
        .onAppear { UpdateQuestion.markAsked() }
    }

    private var voicePackStep: some View {
        VStack(alignment: .leading, spacing: 0) {
            stepHeader(
                title: "Set up your voice",
                subtitle: "Cue uses a one-time offline voice pack (Silero VAD + Parakeet, $0) for fast, accurate speech.",
                pose: .thinking,
                seedKey: "onboarding.voice"
            )
            .padding(.top, 12)

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 10) {
                    if requiresParakeet {
                        voicePackRow
                    } else {
                        appleSpeechRow
                    }

                    wakePhraseRow

                    callMeRow

                    if initialStep == 0 {
                        launchAtLoginRow
                    }

                    optionalVoiceSafetySection

                    if let err = downloadError {
                        Text(err)
                            .font(CueTheme.bodyFont(size: 11.5, weight: .medium))
                            .foregroundStyle(p.warning)
                            .lineLimit(3)
                    }
                }
                .padding(.top, 12)
                .padding(.bottom, 8)
            }

            footerNav(
                backStep: initialStep == 0 ? 2 : nil,
                primaryTitle: OnboardingWindowController.voiceStepPrimaryTitle,
                primaryHighlighted: true,
                primaryDisabled: false,
                primaryAction: { finishVoiceSetup() }
            )
            .padding(.top, 6)
        }
        .onChange(of: appState.isParakeetDownloading) { _, downloading in
            if !downloading && requiresParakeet && !appState.isParakeetInstalled {
                let note = appState.parakeetStatusNote.trimmingCharacters(in: .whitespacesAndNewlines)
                downloadError = note.isEmpty ? "Download did not finish. Check your connection and try again." : note
            }
        }
    }

    private var voicePackRow: some View {
        CueScribbleCard(
            cornerRadius: CueTheme.Metrics.cornerRadius,
            shadowOffset: CueTheme.Metrics.compactShadowOffset,
            lineWidth: CueTheme.Metrics.line,
            padding: 12,
            seed: CueTheme.seed(for: "onboarding.voice.pack")
        ) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Voice pack (\(appState.parakeetModelChoice.shortName))")
                            .font(CueTheme.bodyFont(size: 13.5, weight: .bold))
                            .foregroundStyle(p.textPrimary)
                        Text(parakeetDetailLine)
                            .font(CueTheme.bodyFont(size: 11.5))
                            .foregroundStyle(p.textSecondary)
                            .lineLimit(3)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    if areRequiredVoiceModelsReady {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 18))
                            .foregroundStyle(p.accent)
                            .accessibilityLabel("Installed")
                    } else {
                        Text(isVoicePackBusy ? "Downloading…" : "~630 MB")
                            .font(CueTheme.monoFont(size: 10.5, weight: .semibold))
                            .foregroundStyle(p.badgeFg)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(
                                RoundedRectangle(cornerRadius: 6)
                                    .fill(p.badgeBg)
                                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(p.border, lineWidth: CueTheme.Metrics.hairline))
                            )
                    }
                }
                if isVoicePackBusy {
                    Group {
                        if let fraction = appState.parakeetDownloadFraction {
                            ProgressView(value: fraction)
                                .tint(p.accent)
                                .controlSize(.small)
                                .accessibilityLabel("Voice pack download")
                        } else {
                            ProgressView()
                                .tint(p.accent)
                                .controlSize(.small)
                        }
                    }
                    .transition(.opacity)
                }
            }
            .animation(
                CueMotion.adaptiveFastStart(duration: CueMotion.Timing.panel, reduceMotion: reduceMotion || CueMotion.prefersReduceMotion),
                value: isVoicePackBusy
            )
            .animation(
                CueMotion.adaptiveFastStart(duration: CueMotion.Timing.morph, reduceMotion: reduceMotion || CueMotion.prefersReduceMotion),
                value: areRequiredVoiceModelsReady
            )
        }
    }

    private var appleSpeechRow: some View {
        CueScribbleCard(
            cornerRadius: CueTheme.Metrics.cornerRadius,
            shadowOffset: CueTheme.Metrics.compactShadowOffset,
            lineWidth: CueTheme.Metrics.line,
            padding: 12,
            seed: CueTheme.seed(for: "onboarding.voice.apple")
        ) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Apple speech recognition")
                        .font(CueTheme.bodyFont(size: 13.5, weight: .bold))
                        .foregroundStyle(p.textPrimary)
                    Text(areRequiredVoiceModelsReady
                        ? "Understands \(SpeechLanguagePlan.current.languageName) on this Mac. No voice pack needed."
                        : "Understands \(SpeechLanguagePlan.current.languageName) on this Mac. Downloading speech detection (~2 MB).")
                        .font(CueTheme.bodyFont(size: 11.5))
                        .foregroundStyle(p.textSecondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                if areRequiredVoiceModelsReady {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 18))
                        .foregroundStyle(p.accent)
                        .accessibilityLabel("Ready")
                } else {
                    Text(isVoicePackBusy ? "Downloading…" : "~2 MB")
                        .font(CueTheme.monoFont(size: 10.5, weight: .semibold))
                        .foregroundStyle(p.badgeFg)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(
                            RoundedRectangle(cornerRadius: 6)
                                .fill(p.badgeBg)
                                .overlay(RoundedRectangle(cornerRadius: 6).stroke(p.border, lineWidth: CueTheme.Metrics.hairline))
                        )
                }
            }
        }
    }

    private var wakePhraseRow: some View {
        let presets = VoiceLexicon.active.wake.selectablePhrases
        let current = WakePhraseChoice.from(wakeWord: appState.wakeWord, presets: presets)
        return CueScribbleCard(
            cornerRadius: CueTheme.Metrics.cornerRadius,
            shadowOffset: CueTheme.Metrics.compactShadowOffset,
            lineWidth: CueTheme.Metrics.line,
            padding: 11,
            seed: CueTheme.seed(for: "onboarding.voice.wake")
        ) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Wake phrase")
                        .font(CueTheme.bodyFont(size: 13, weight: .bold))
                        .foregroundStyle(p.textPrimary)
                    Text("\"Hey Cue\" is harder to trigger by accident")
                        .font(CueTheme.bodyFont(size: 11.5))
                        .foregroundStyle(p.textSecondary)
                }
                Spacer(minLength: 8)
                HStack(spacing: 5) {
                    ForEach(presets, id: \.self) { preset in
                        let selected = current == .preset(preset)
                        Button {
                            withAnimation(CueMotion.adaptiveFastStart(duration: CueMotion.Timing.barIn, reduceMotion: reduceMotion || CueMotion.prefersReduceMotion)) {
                                appState.wakeWord = preset
                            }
                        } label: {
                            Text(WakePhraseChoice.displayName(forPreset: preset).replacingOccurrences(of: "Benson", with: "Cue"))
                        }
                        .buttonStyle(CueScribbleButtonStyle(
                            variant: selected ? .primary : .secondary,
                            isCircled: selected,
                            isCompact: true,
                            seed: CueTheme.seed(for: "onboarding.wake.\(preset)")
                        ))
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
            }
        }
    }

    private var callMeRow: some View {
        CueScribbleCard(
            cornerRadius: CueTheme.Metrics.cornerRadius,
            shadowOffset: CueTheme.Metrics.compactShadowOffset,
            lineWidth: CueTheme.Metrics.line,
            padding: 11,
            seed: CueTheme.seed(for: "onboarding.voice.callme")
        ) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("What should I call you?")
                        .font(CueTheme.bodyFont(size: 13, weight: .bold))
                        .foregroundStyle(p.textPrimary)
                    Text("Your name, \"sir\", \"boss\", or leave it empty")
                        .font(CueTheme.bodyFont(size: 11.5))
                        .foregroundStyle(p.textSecondary)
                }
                Spacer(minLength: 8)
                TextField("Optional", text: $appState.callMe)
                    .textFieldStyle(.plain)
                    .font(CueTheme.bodyFont(size: 12.5))
                    .foregroundStyle(p.textPrimary)
                    .padding(.horizontal, 10)
                    .frame(width: 124, height: 30)
                    .background(
                        CueWobblyRect(
                            cornerRadius: CueTheme.Metrics.inputCornerRadius,
                            wobble: CueTheme.Metrics.inputWobble,
                            seed: CueTheme.seed(for: "onboarding.callme.input"),
                            anchored: true
                        )
                        .fill(p.fieldBg)
                        .overlay(
                            CueWobblyRect(
                                cornerRadius: CueTheme.Metrics.inputCornerRadius,
                                wobble: CueTheme.Metrics.inputWobble,
                                seed: CueTheme.seed(for: "onboarding.callme.input"),
                                anchored: true
                            )
                            .stroke(p.border, lineWidth: CueTheme.Metrics.hairline)
                        )
                    )
                    .accessibilityLabel("What should I call you? Optional")
            }
        }
    }

    private var optionalVoiceSafetySection: some View {
        CueScribbleCard(
            cornerRadius: CueTheme.Metrics.cornerRadius,
            shadowOffset: CueTheme.Metrics.compactShadowOffset,
            lineWidth: CueTheme.Metrics.line,
            padding: 11,
            seed: CueTheme.seed(for: "onboarding.voice.safety")
        ) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Optional (Beta)")
                    .font(CueTheme.monoFont(size: 10.5, weight: .bold))
                    .foregroundStyle(p.accent)
                betaToggleRow(
                    title: "Voice ID",
                    detail: SpeakerVerifierController.isSupportedOnThisOS
                        ? "Only act on your voice (~8 MB). Record three short phrases in Settings to finish."
                        : "Only act on your voice. Needs macOS 15 or later.",
                    isOn: Binding(
                        get: { appState.useSpeakerVerification },
                        set: { enabled in
                            appState.useSpeakerVerification = enabled
                            if enabled && !appState.isSpeakerModelInstalled {
                                Task { @MainActor in
                                    _ = await SpeakerVerifierController.shared.downloadModelIfNeeded { _ in }
                                    appState.isSpeakerModelInstalled = SpeakerVerifierController.shared.isModelInstalled
                                }
                            }
                        }
                    ),
                    enabled: SpeakerVerifierController.isSupportedOnThisOS
                )
            }
        }
    }

    private func betaToggleRow(title: String, detail: String, isOn: Binding<Bool>, enabled: Bool) -> some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(CueTheme.bodyFont(size: 13, weight: .bold))
                    .foregroundStyle(p.textPrimary)
                Text(detail)
                    .font(CueTheme.bodyFont(size: 11.5))
                    .foregroundStyle(p.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Toggle(title, isOn: isOn)
                .toggleStyle(CueScribbleToggleStyle())
                .labelsHidden()
                .disabled(!enabled)
                .accessibilityLabel(title)
        }
    }

    private var launchAtLoginRow: some View {
        CueScribbleCard(
            cornerRadius: CueTheme.Metrics.cornerRadius,
            shadowOffset: CueTheme.Metrics.compactShadowOffset,
            lineWidth: CueTheme.Metrics.line,
            padding: 11,
            seed: CueTheme.seed(for: "onboarding.voice.login")
        ) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Launch at login")
                        .font(CueTheme.bodyFont(size: 13, weight: .bold))
                        .foregroundStyle(p.textPrimary)
                    Text("Opens Cue when your Mac starts, so it is always ready.")
                        .font(CueTheme.bodyFont(size: 11.5))
                        .foregroundStyle(p.textSecondary)
                        .lineLimit(2)
                }
                Spacer()
                Toggle("Launch at login", isOn: $launchAtLogin)
                    .toggleStyle(CueScribbleToggleStyle())
                    .labelsHidden()
                    .accessibilityLabel("Launch at login")
            }
        }
    }

    private var parakeetDetailLine: String {
        OnboardingWindowController.voicePackDetail(
            isInstalled: areRequiredVoiceModelsReady,
            isDownloading: isVoicePackBusy,
            progress: appState.parakeetDownloadFraction,
            statusNote: appState.parakeetStatusNote,
            packName: appState.parakeetModelChoice.shortName
        )
    }

    private func finishVoiceSetup() {
        downloadError = nil
        OnboardingWindowController.startMissingVoicePackDownloads(appState)
        if initialStep == 0 { applyLaunchAtLogin() }
        appState.hasCompletedOnboarding = true
        if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined { requestMicPermission() }
        go(to: OnboardingStep.done)
    }

    private func applyLaunchAtLogin() {
        let isOn = SMAppService.mainApp.status == .enabled
        guard launchAtLogin != isOn else { return }
        do {
            if launchAtLogin {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            appState.appendLog("Launch at login could not be changed: \(error.localizedDescription)")
        }
    }

    // MARK: - Step 5: Done

    private var doneStep: some View {
        VStack(spacing: 0) {
            CueMark(size: 82, pose: .happy)
                .accessibilityHidden(true)
                .padding(.top, 4)
                .padding(.bottom, 6)

            VStack(spacing: 3) {
                Text("You're all set")
                    .font(CueTheme.titleFont(size: 26))
                    .foregroundStyle(p.textPrimary)

                CueTitleUnderline(height: 6, seed: CueTheme.seed(for: "onboarding.done.underline"))
                    .frame(width: 150)
            }

            Text("Cue lives in your menu bar. Things to try:")
                .font(CueTheme.bodyFont(size: 13))
                .foregroundStyle(p.textSecondary)
                .multilineTextAlignment(.center)
                .padding(.top, 6)

            if requiresParakeet, let pending = OnboardingWindowController.voicePackPendingNote(
                isInstalled: areRequiredVoiceModelsReady,
                isDownloading: isVoicePackBusy,
                progress: appState.parakeetDownloadFraction
            ) {
                Text(pending)
                    .font(CueTheme.bodyFont(size: 11))
                    .foregroundStyle(p.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 4)
                    .padding(.horizontal, 6)
                    .accessibilityLabel(pending)
            }

            VStack(spacing: 7) {
                let wakeDisplay = WakePhraseChoice.displayName(forPreset: appState.wakeWord.lowercased())
                    .replacingOccurrences(of: "Benson", with: "Cue")
                tipRow(
                    icon: "waveform",
                    headline: "\"\(wakeDisplay), open YouTube\"",
                    detail: "Say it once, then keep talking naturally"
                )
                tipRow(
                    icon: "cursorarrow.rays",
                    headline: "\"What is this?\"",
                    detail: "Explains what is under your cursor"
                )
                tipRow(
                    icon: "repeat",
                    headline: "\"Save that as a skill\"",
                    detail: "After a task, so you can run it again by name"
                )
                tipRow(
                    icon: "command",
                    headline: appState.commandShortcut.name ?? "Type to Cue from its menu",
                    detail: appState.commandShortcut.name == nil ? "When you would rather not talk" : "Press to talk without its name, twice to type"
                )
                tipRow(
                    icon: "stop.circle",
                    headline: "To stop Cue",
                    detail: "Press Esc twice, say \"stop\", or click the square on the pill"
                )
            }
            .padding(.top, 10)

            Spacer(minLength: 8)

            Button(action: onClose) {
                Text("Start Using Cue")
                    .frame(maxWidth: .infinity)
                    .frame(height: 22)
            }
            .buttonStyle(CueScribbleButtonStyle(
                variant: .primary,
                seed: CueTheme.seed(for: "onboarding.done.start")
            ))
        }
    }

    // MARK: - Shared Helpers

    private func stepHeader(title: String, subtitle: String, pose: CueMascotPose, seedKey: String) -> some View {
        HStack(alignment: .center, spacing: 14) {
            CueMark(size: 56, pose: pose)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(CueTheme.titleFont(size: 22))
                    .foregroundStyle(p.textPrimary)
                CueTitleUnderline(height: 6, seed: CueTheme.seed(for: "\(seedKey).underline"))
                    .frame(maxWidth: 180)
                Text(subtitle)
                    .font(CueTheme.bodyFont(size: 12.5))
                    .foregroundStyle(p.textSecondary)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
    }

    private func inputField(label: String, placeholder: String, text: Binding<String>, isSecure: Bool) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label)
                .font(CueTheme.bodyFont(size: 12, weight: .semibold))
                .foregroundStyle(p.textSecondary)
            Group {
                if isSecure {
                    SecureField(placeholder, text: text)
                } else {
                    TextField(placeholder, text: text)
                }
            }
            .textFieldStyle(.plain)
            .font(CueTheme.monoFont(size: 12.5))
            .foregroundStyle(p.textPrimary)
            .padding(.horizontal, 12)
            .frame(height: 36)
            .background(
                CueWobblyRect(
                    cornerRadius: CueTheme.Metrics.inputCornerRadius,
                    wobble: CueTheme.Metrics.inputWobble,
                    seed: CueTheme.seed(for: "onboarding.input.\(label)"),
                    anchored: true
                )
                .fill(p.fieldBg)
                .overlay(
                    CueWobblyRect(
                        cornerRadius: CueTheme.Metrics.inputCornerRadius,
                        wobble: CueTheme.Metrics.inputWobble,
                        seed: CueTheme.seed(for: "onboarding.input.\(label)"),
                        anchored: true
                    )
                    .stroke(p.border, lineWidth: CueTheme.Metrics.hairline)
                )
            )
        }
    }

    private func permissionRow(icon: String, title: String, detail: String, detailLines: Int = 2, granted: Bool, onAllow: @escaping () -> Void) -> some View {
        CueScribbleCard(
            cornerRadius: CueTheme.Metrics.cornerRadius,
            shadowOffset: CueTheme.Metrics.compactShadowOffset,
            lineWidth: CueTheme.Metrics.line,
            padding: 12,
            seed: CueTheme.seed(for: "onboarding.perm.\(title)")
        ) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8)
                        .fill(p.iconTileBg)
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(p.border, lineWidth: CueTheme.Metrics.hairline))
                        .frame(width: 34, height: 34)
                    Image(systemName: icon)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(granted ? p.accent : p.iconTileFg)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(CueTheme.bodyFont(size: 13.5, weight: .bold))
                        .foregroundStyle(p.textPrimary)
                    Text(detail)
                        .font(CueTheme.bodyFont(size: 11.5))
                        .foregroundStyle(p.textSecondary)
                        .lineLimit(detailLines)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                if granted {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 18))
                        .foregroundStyle(p.accent)
                        .transition(reduceMotion || CueMotion.prefersReduceMotion ? .opacity : .scale(scale: 0.82).combined(with: .opacity))
                } else {
                    Button("Allow", action: onAllow)
                        .buttonStyle(CueScribbleButtonStyle(
                            variant: .secondary,
                            isCompact: true,
                            seed: CueTheme.seed(for: "onboarding.allow.\(title)")
                        ))
                        .transition(.opacity)
                }
            }
            .animation(
                CueMotion.adaptiveFastStart(duration: CueMotion.Timing.morph, reduceMotion: reduceMotion || CueMotion.prefersReduceMotion),
                value: granted
            )
        }
    }

    private func tipRow(icon: String, headline: String, detail: String) -> some View {
        CueScribbleCard(
            cornerRadius: CueTheme.Metrics.compactCornerRadius,
            shadowOffset: CueTheme.Metrics.toggleShadowOffset,
            lineWidth: CueTheme.Metrics.hairline,
            padding: 9,
            seed: CueTheme.seed(for: "onboarding.tip.\(icon)")
        ) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(p.accent)
                    .frame(width: 28, height: 28)
                    .background(
                        RoundedRectangle(cornerRadius: 7)
                            .fill(p.iconTileBg)
                            .overlay(RoundedRectangle(cornerRadius: 7).stroke(p.border, lineWidth: 1))
                    )
                VStack(alignment: .leading, spacing: 1) {
                    Text(headline)
                        .font(CueTheme.bodyFont(size: 12.5, weight: .bold))
                        .foregroundStyle(p.textPrimary)
                    Text(detail)
                        .font(CueTheme.bodyFont(size: 11))
                        .foregroundStyle(p.textSecondary)
                }
                Spacer()
            }
        }
    }

    private func footerNav(
        backStep: Int?,
        backDisabled: Bool = false,
        primaryTitle: String,
        primaryHighlighted: Bool,
        primaryDisabled: Bool,
        primaryAction: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 10) {
            if let backStep {
                Button { go(to: backStep) } label: {
                    Text("Back")
                        .frame(width: 56, height: 22)
                }
                .buttonStyle(CueScribbleButtonStyle(
                    variant: .secondary,
                    seed: CueTheme.seed(for: "onboarding.back")
                ))
                .disabled(backDisabled)
            }

            Button(action: primaryAction) {
                Text(primaryTitle)
                    .frame(maxWidth: .infinity)
                    .frame(height: 22)
            }
            .buttonStyle(CueScribbleButtonStyle(
                variant: primaryHighlighted ? .primary : .secondary,
                seed: CueTheme.seed(for: "onboarding.next")
            ))
            .disabled(primaryDisabled)
        }
    }
}

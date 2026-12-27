import AppKit
import AVFoundation
import SwiftUI

/// The menu bar popover, styled in Aere Browser's Scribble UI/UX: Warm Paper / Chalk on Slate
/// index card with `1.75 pt` wobbly `ink` outline, hard checker shadow, vertical `CueMark`,
/// `CueScribbleToggleStyle` listening switch, and crisp `CueMotion` highlights. Which rows
/// appear is decided in `MenuBarPanelContent`.
public struct MenuBarPanelView: View {
    @ObservedObject var appState: AppState
    @StateObject private var keyboard = MenuBarPanelKeyboard()
    private let onOpenNotchBar: (() -> Void)?
    private let onOpenSettings: ((SettingsPage?) -> Void)?
    private let onRerunSetup: (() -> Void)?
    private let onQuit: (() -> Void)?

    public init(
        appState: AppState = .shared,
        onOpenNotchBar: (() -> Void)? = nil,
        onOpenSettings: ((SettingsPage?) -> Void)? = nil,
        onRerunSetup: (() -> Void)? = nil,
        onQuit: (() -> Void)? = nil
    ) {
        self.appState = appState
        self.onOpenNotchBar = onOpenNotchBar
        self.onOpenSettings = onOpenSettings
        self.onRerunSetup = onRerunSetup
        self.onQuit = onQuit
    }

    static let width: CGFloat = 312

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Snapshot renders only: the row drawn highlighted, to check the hover look.
    static var snapshotHighlight: MenuBarPanelRow?

    public var body: some View {
        let dark = colorScheme == .dark
        let reduced = reduceMotion || CueMotion.prefersReduceMotion
        let content = MenuBarPanelContent(inputs)
        let cardColor = CueTheme.Swatches.card.color(dark: dark)
        let inkColor = CueTheme.Swatches.ink.color(dark: dark)
        let shadowOffset = CueTheme.Metrics.compactShadowOffset
        let shape = CueWobblyRect(
            cornerRadius: CueTheme.Metrics.cornerRadius,
            wobble: CueTheme.Metrics.cardWobble,
            seed: CueTheme.seed(for: "cue.menubar.panel"),
            anchored: true
        )

        VStack(alignment: .leading, spacing: 0) {
            header(content)

            if !content.alerts.isEmpty {
                PanelSeparator()
                ForEach(content.alerts, id: \.self) { alert in
                    alertRow(alert)
                        .transition(.opacity)
                }
            }

            if let setup = content.setup {
                PanelSeparator()
                setupSection(setup)
                    .transition(.opacity)
            }

            if let session = content.session {
                PanelSeparator()
                sessionSection(session)
                    .transition(.opacity)
            }

            if let controls = content.controls {
                PanelSeparator()
                effortSection(controls.effort)
                PanelSeparator()
                modelSection(controls.model)
            }

            PanelSeparator()
            menuItems(content)
        }
        .animation(
            CueMotion.adaptiveFastStart(duration: CueMotion.Timing.panel, reduceMotion: reduced),
            value: content.alerts
        )
        .animation(
            CueMotion.adaptiveFastStart(duration: CueMotion.Timing.panel, reduceMotion: reduced),
            value: content.setup
        )
        .animation(
            CueMotion.adaptiveFastStart(duration: CueMotion.Timing.panel, reduceMotion: reduced),
            value: content.session
        )
        .animation(
            CueMotion.adaptiveFastStart(duration: CueMotion.Timing.panel, reduceMotion: reduced),
            value: content.controls
        )
        .padding(.top, 10)
        .padding(.bottom, 7)
        .frame(width: Self.width, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .background {
            ZStack {
                CueCheckerShadow(
                    cornerRadius: CueTheme.Metrics.cornerRadius,
                    offset: shadowOffset,
                    seed: CueTheme.seed(for: "cue.menubar.panel")
                )
                .padding(.trailing, -shadowOffset)
                .padding(.bottom, -shadowOffset)
                shape.fill(cardColor)
                shape.stroke(
                    inkColor,
                    style: StrokeStyle(lineWidth: CueTheme.Metrics.line, lineCap: .round, lineJoin: .round)
                )
            }
        }
        .padding(.trailing, shadowOffset)
        .padding(.bottom, shadowOffset)
        .background(PanelWindowReader(keyboard: keyboard))
        .environmentObject(keyboard)
        .onAppear {
            keyboard.rows = content.interactiveRows
            keyboard.perform = { row in perform(row) }
            keyboard.adjustEffort = { step in stepEffort(by: step) }
            keyboard.close = { PopoverMetricsState.shared.onRequestCloseSettingsPopover?() }
            keyboard.installMonitor()
            if SettingsActions.isRenderingSnapshot {
                keyboard.highlighted = Self.snapshotHighlight
            }
            SettingsActions.refreshOnOpen(appState)
        }
        .onChange(of: content.interactiveRows) { _, rows in
            keyboard.rows = rows
        }
        .onChange(of: appState.isWakeListeningEnabled) { _, enabled in
            SettingsActions.wakeListeningChanged(enabled, appState: appState)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            SettingsActions.refreshPermissions(appState)
        }
        .onReceive(NotificationCenter.default.publisher(for: .bensonSettingsPopoverClosed)) { _ in
            keyboard.highlighted = nil
        }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                if SettingsActions.hasMissingPermission(appState) {
                    SettingsActions.refreshPermissions(appState)
                }
            }
        }
    }

    // MARK: - Inputs

    private var inputs: MenuBarPanelInputs {
        let micStatus = AVCaptureDevice.authorizationStatus(for: .audio)
        var input = MenuBarPanelInputs()
        input.isListeningEnabled = appState.isWakeListeningEnabled
        input.isMuted = appState.isMuted
        input.hasMicPermission = appState.permissions.microphone
        input.isMicAccessDenied = micStatus == .denied || micStatus == .restricted
        input.micFailureNote = appState.micFailureNote
        input.isPausedForLock = appState.isListeningPausedForLock
        input.isOpenMicHeldForMedia = appState.isOpenMicHeldForMedia
        input.phase = appState.phase
        input.isSessionAwake = appState.isSessionAwake
        input.errorLabel = appState.errorPillLabel
        input.wakePhrase = WakePhraseChoice.displayName(forPreset: appState.wakeWord.lowercased())
            .replacingOccurrences(of: "Benson", with: "Cue")
        input.isSetupNeeded = SettingsActions.isSetupNeeded(appState)
        input.hasModel = SettingsActions.hasConfiguredModel(appState)
        input.hasAccessibility = appState.permissions.accessibility
        input.hasScreenRecording = appState.permissions.screenRecording
        input.hasCompletedOnboarding = appState.hasCompletedOnboarding
        input.canContinueSetup = onRerunSetup != nil
        input.canTryDemo = SettingsActions.canTryDemo(appState)
        input.sessionTurnCount = appState.sessionTurnCount
        input.remembersEarlier = appState.remembersEarlierConversation
        input.hasDrawings = !appState.drawings.isEmpty
        input.watcherSummary = appState.activeWatcherSummary
        input.currentTaskCommand = appState.recentHeardCommand()
        input.lastHeardCommandAt = appState.lastHeardCommandAt
        input.lastError = appState.lastErrorSummary
        input.lastErrorAt = appState.lastErrorAt
        input.updateTag = appState.availableUpdateTag
        input.updateStatus = appState.updateStatus
        let monthly = appState.monthlyUsageStats
        input.hasMonthlyUsage = monthly.totalInputTokens > 0 || monthly.totalCachedReadTokens > 0 || monthly.totalEstimatedUSD > 0
        input.monthlySpendUSD = monthly.totalEstimatedUSD
        input.sessionSpendUSD = appState.usageStats.totalEstimatedUSD
        input.commandBarShortcut = appState.commandShortcut.name == nil ? nil : appState.notchBarHotkey?.glyphs
        input.hasCommandBar = onOpenNotchBar != nil
        input.effort = SimpleEffortLevel(effort: appState.reasoningEffort)
        input.providerChoice = appState.providerChoice
        input.hasAnthropicKey = appState.hasAnthropicKey
        input.hasOpenAIKey = appState.hasOpenAIKey
        input.hasOpenRouterKey = appState.hasOpenRouterKey
        input.hasCustomKey = appState.hasCustomKey
        input.anthropicModelID = appState.anthropicFastModel
        input.openAIModelID = appState.openAIFastModel
        input.openRouterModelID = appState.openRouterModelID
        input.customBaseURL = appState.customBaseURL
        input.customModelID = appState.customModelID
        input.now = Date()
        return input
    }

    // MARK: - Actions

    /// What each row does. These are the same calls the earlier panel's buttons made.
    private func perform(_ row: MenuBarPanelRow) {
        switch row {
        case .alert(let alert):
            switch alert {
            case .micBlocked:
                SettingsActions.openSystemSettings(.microphone)
                SettingsActions.refreshPermissions(appState)
            case .micFailed:
                WakeAndSTTManager.shared.retryMicrophone()
            case .permissionsStale:
                onOpenSettings?(.permissions)
            case .update:
                NSWorkspace.shared.open(UpdateChecker.releasesPageURL)
            case .updateReady:
                AppUpdater.shared.installNow()
            case .pausedForLock, .mediaHoldsOpenMic:
                break
            }
        case .setupModel:
            onOpenSettings?(.modelAndKeys)
        case .setupAccessibility:
            SettingsActions.requestAccessibility(appState)
        case .setupScreenRecording:
            SettingsActions.requestScreenRecording(appState)
        case .continueSetup:
            onRerunSetup?()
        case .tryDemo:
            SettingsActions.tryDemo(appState)
        case .stop:
            JarvisOrchestrator.shared.emergencyStop()
        case .newSession:
            JarvisOrchestrator.shared.clearSession(showConfirmation: true)
        case .clearDrawings:
            appState.clearDrawings()
        case .cancelWatcher:
            LocalWatcherManager.shared.cancelAll()
        case .effort:
            break
        case .model:
            guard let model = MenuBarPanelContent(inputs).controls?.model else { return }
            if model.status == .ready {
                showModelMenu(model)
            } else {
                onOpenSettings?(.modelAndKeys)
            }
        case .commandBar:
            onOpenNotchBar?()
        case .activity:
            onOpenSettings?(.activity)
        case .settings:
            onOpenSettings?(nil)
        case .quit:
            SettingsActions.quit(onQuit)
        }
    }

    /// The same binding as the Effort control on Settings > Model & Keys.
    private var effortBinding: Binding<SimpleEffortLevel> {
        Binding(
            get: { SimpleEffortLevel(effort: appState.reasoningEffort) },
            set: { appState.reasoningEffort = $0.effort }
        )
    }

    private func stepEffort(by step: Int) {
        let current = SimpleEffortLevel(effort: appState.reasoningEffort)
        let next = current.stepped(by: step)
        if next != current {
            appState.reasoningEffort = next.effort
        }
    }

    /// The model menu: the current model ticked, the quick picks, and
    /// More Models… for the full list in Settings.
    private func showModelMenu(_ model: MenuBarPanelContent.Model) {
        guard let anchor = keyboard.modelAnchor else {
            onOpenSettings?(.modelAndKeys)
            return
        }
        let actions = PanelMenuActions()
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.addItem(.sectionHeader(title: model.place))
        for choice in model.choices {
            let item = actions.item(choice.name, state: choice.isCurrent ? .on : .off) { [appState] in
                guard !choice.isCurrent, model.provider == .openRouter else { return }
                appState.openRouterModelID = choice.id
            }
            item.toolTip = choice.id
            menu.addItem(item)
        }
        menu.addItem(.separator())
        menu.addItem(actions.item("More Models\u{2026}") { [onOpenSettings] in
            onOpenSettings?(.modelAndKeys)
        })
        keyboard.menuActions = actions
        menu.popUp(positioning: nil, at: NSPoint(x: PanelMetrics.highlightInset, y: -4), in: anchor)
    }

    // MARK: - Header

    private func header(_ content: MenuBarPanelContent) -> some View {
        let dark = colorScheme == .dark
        let ink = CueTheme.Swatches.ink.color(dark: dark)
        let inkSecondary = CueTheme.Swatches.inkSecondary.color(dark: dark)
        let pose = CueMark.pose(
            phase: appState.phase,
            isRecording: appState.phase == .listening,
            isError: appState.phase == .error,
            isPaused: !appState.isWakeListeningEnabled || appState.isListeningPausedForLock
        )

        return HStack(alignment: .center, spacing: 10) {
            CueMark(size: 36, pose: pose)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 1) {
                Text("Cue")
                    .font(CueTheme.titleFont(size: 16))
                    .foregroundStyle(ink)
                Text(content.statusLine)
                    .font(CueTheme.bodyFont(size: 11))
                    .foregroundStyle(inkSecondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .contentTransition(.numericText())
                    .animation(
                        CueMotion.adaptiveFastStart(duration: CueMotion.Timing.barIn, reduceMotion: reduceMotion || CueMotion.prefersReduceMotion),
                        value: content.statusLine
                    )
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)

            Spacer(minLength: 8)

            Toggle("Listening", isOn: $appState.isWakeListeningEnabled)
                .toggleStyle(CueScribbleToggleStyle())
                .labelsHidden()
                .accessibilityLabel("Listening")
                .accessibilityHint("Turns the microphone and wake word on or off")
                .help("Turn the microphone and wake word on or off. Cue remembers this after a restart.")
        }
        .padding(.horizontal, PanelMetrics.contentInset)
        .padding(.bottom, 4)
    }

    // MARK: - Alerts

    @ViewBuilder
    private func alertRow(_ alert: MenuBarPanelAlert) -> some View {
        let icon = PanelIcon(symbol: alert.symbol, tone: alert.tone.iconTone)
        if alert.isActionable {
            PanelActionRow(
                row: .alert(alert),
                icon: icon,
                title: alert.title,
                titleLines: 2,
                subtitle: alert.subtitle,
                subtitleLines: 2,
                trailing: alert.actionTitle.map { .text($0) } ?? .chevron,
                help: alert.help,
                accessibilityHint: alert.accessibilityHint
            ) { perform(.alert(alert)) }
        } else {
            PanelInfoRow(icon: icon, title: alert.title, subtitle: alert.subtitle, subtitleLines: 2)
        }
    }

    // MARK: - Setup

    private func setupSection(_ setup: MenuBarPanelContent.Setup) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            PanelSectionHeader(title: "Finish Setting Up")
            setupStep(.setupModel, symbol: "cpu", title: "Connect a model", action: "Add Key", done: setup.hasModel)
            setupStep(.setupAccessibility, symbol: "accessibility", title: ControlPermission.thisMac.title, action: "Allow", done: setup.hasAccessibility)
            setupStep(.setupScreenRecording, symbol: "rectangle.dashed.badge.record", title: "Screen Recording", action: "Allow", done: setup.hasScreenRecording)
            PanelActionRow(
                row: .continueSetup,
                icon: PanelIcon(symbol: "arrow.right", tone: .accent),
                title: "Continue Setup\u{2026}",
                isEnabled: setup.canContinue,
                accessibilityHint: "Opens the setup window"
            ) { perform(.continueSetup) }
            PanelActionRow(
                row: .tryDemo,
                icon: PanelIcon(symbol: "play.fill", tone: .neutral),
                title: "Try Demo",
                isEnabled: setup.canTryDemo,
                help: "Preview the bar, drawings and reply card offline. No key or permissions needed.",
                accessibilityHint: "Plays a short offline preview"
            ) { perform(.tryDemo) }
        }
    }

    @ViewBuilder
    private func setupStep(_ row: MenuBarPanelRow, symbol: String, title: String, action: String, done: Bool) -> some View {
        let reduced = reduceMotion || CueMotion.prefersReduceMotion
        Group {
            if done {
                PanelInfoRow(
                    icon: PanelIcon(symbol: symbol, tone: .accent),
                    title: title,
                    trailing: .checkmark,
                    accessibilityLabel: "\(title), done"
                )
                .transition(.opacity)
            } else {
                PanelActionRow(
                    row: row,
                    icon: PanelIcon(symbol: symbol, tone: .neutral),
                    title: title,
                    trailing: .text(action),
                    accessibilityLabel: "\(action): \(title)"
                ) { perform(row) }
                .transition(.opacity)
            }
        }
        .animation(CueMotion.adaptiveFastStart(duration: CueMotion.Timing.barIn, reduceMotion: reduced), value: done)
    }

    // MARK: - Session

    private func sessionSection(_ session: MenuBarPanelContent.Session) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            PanelSectionHeader(title: "Session")
            if session.showsStop {
                PanelActionRow(
                    row: .stop,
                    icon: PanelIcon(symbol: "stop.fill", tone: .danger),
                    title: "Stop",
                    help: "Stop what Cue is doing",
                    accessibilityHint: "Stops what Cue is doing"
                ) { perform(.stop) }
            }
            PanelActionRow(
                row: .newSession,
                icon: PanelIcon(symbol: "bubble.left.and.bubble.right.fill", tone: session.hasHistory ? .accent : .neutral),
                title: session.stateLabel,
                trailing: .text("New Session"),
                help: "Clear the conversation and start fresh (or say \u{201C}new session\u{201D})",
                accessibilityLabel: "New Session",
                accessibilityValue: session.stateLabel,
                accessibilityHint: "Clears the conversation and starts fresh"
            ) { perform(.newSession) }
            if session.showsClearDrawings {
                PanelActionRow(
                    row: .clearDrawings,
                    icon: PanelIcon(symbol: "scribble", tone: .neutral),
                    title: "Clear Drawings",
                    help: "Remove Cue\u{2019}s drawings from the screen"
                ) { perform(.clearDrawings) }
            }
            if let watcher = session.watcherSummary {
                PanelActionRow(
                    row: .cancelWatcher,
                    icon: PanelIcon(symbol: "eye.fill", tone: .accent),
                    title: watcher,
                    trailing: .text("Cancel"),
                    help: "Stop watching the screen",
                    accessibilityLabel: "Cancel screen watcher",
                    accessibilityValue: watcher
                ) { perform(.cancelWatcher) }
            }
        }
    }

    // MARK: - Effort and model

    private func effortSection(_ effort: SimpleEffortLevel) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            PanelSectionHeader(title: "Effort")
            PanelEffortRow(selection: effortBinding, detail: effort.detail)
        }
    }

    private func modelSection(_ model: MenuBarPanelContent.Model) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            PanelSectionHeader(title: "Model")
            PanelActionRow(
                row: .model,
                icon: model.status == .ready
                    ? PanelIcon(symbol: model.place == "Local" ? "desktopcomputer" : "cpu", tone: .accent)
                    : PanelIcon(symbol: "key.fill", tone: .warning),
                title: model.title,
                subtitle: model.statusLabel,
                trailing: model.actionTitle.map { .text($0) } ?? .popUp,
                help: model.status == .ready ? "Choose a model" : "Open Model & Keys in Settings",
                accessibilityLabel: "Model",
                accessibilityValue: [model.title, model.statusLabel].compactMap { $0 }.joined(separator: ", "),
                accessibilityHint: model.status == .ready ? "Shows the models you can switch to" : "Opens Model & Keys in Settings"
            ) { perform(.model) }
            .background(PanelAnchorReader(keyboard: keyboard))
        }
    }

    // MARK: - Menu items

    private func menuItems(_ content: MenuBarPanelContent) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if content.hasCommandBar {
                PanelActionRow(
                    row: .commandBar,
                    title: "Command Bar",
                    trailing: content.commandBarShortcut.map { .shortcut($0) } ?? .none,
                    help: content.commandBarShortcut.map { "Open the command bar (\($0) twice)" } ?? "Open the command bar",
                    accessibilityLabel: "Open command bar"
                ) { perform(.commandBar) }
            }
            PanelActionRow(
                row: .activity,
                title: "Activity\u{2026}",
                trailing: content.spendLabel.map { .text($0) } ?? .none,
                help: content.spendHelp ?? "Open the activity log in Settings",
                accessibilityValue: content.spendLabel.map { "Spent \($0)" },
                accessibilityHint: "Opens the activity log in Settings"
            ) { perform(.activity) }
            PanelActionRow(
                row: .settings,
                title: "Settings\u{2026}",
                trailing: .shortcut("\u{2318},"),
                help: "Open Cue Settings"
            ) { perform(.settings) }
            .keyboardShortcut(",", modifiers: .command)
            PanelActionRow(
                row: .quit,
                title: "Quit Cue",
                trailing: .shortcut("\u{2318}Q"),
                help: "Quit Cue completely"
            ) { perform(.quit) }
            .keyboardShortcut("q", modifiers: .command)
        }
    }
}

// MARK: - Metrics

private enum PanelMetrics {
    /// Where text starts, measured from the panel edge (the highlight starts at `highlightInset`).
    static let contentInset: CGFloat = 14
    static let highlightInset: CGFloat = 5
    static let plainRowHeight: CGFloat = 22
    static let iconRowHeight: CGFloat = 26
    static let iconSize: CGFloat = 22
    static let cornerRadius: CGFloat = 6
}

// MARK: - Keyboard

/// One highlight shared by the mouse and the keyboard, the way NSMenu works: hovering a row or
/// pressing the arrow keys moves it, Return runs the highlighted row, Left and Right change the
/// effort while it is highlighted, and Esc closes the panel.
@MainActor
final class MenuBarPanelKeyboard: ObservableObject {
    @Published var highlighted: MenuBarPanelRow?
    var rows: [MenuBarPanelRow] = [] {
        didSet {
            if let highlighted, !rows.contains(highlighted) {
                self.highlighted = nil
            }
        }
    }
    var perform: ((MenuBarPanelRow) -> Void)?
    var adjustEffort: ((Int) -> Void)?
    var close: (() -> Void)?
    weak var window: NSWindow?
    /// The model row's view, so its menu opens under it.
    weak var modelAnchor: NSView?
    /// Keeps the open model menu's item targets alive.
    var menuActions: AnyObject?
    nonisolated(unsafe) private var monitor: Any?

    func installMonitor() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let handled = MainActor.assumeIsolated { self?.handle(event) ?? false }
            return handled ? nil : event
        }
    }

    deinit {
        if let monitor {
            NSEvent.removeMonitor(monitor)
        }
    }

    enum Key { case up, down, left, right, activate, cancel }

    /// Handles a key aimed at the panel's window. Returns false for keys the panel leaves alone.
    private func handle(_ event: NSEvent) -> Bool {
        guard let window, event.window === window, window.isVisible else { return false }
        guard event.modifierFlags.intersection([.command, .control, .option]).isEmpty else { return false }
        let key: Key
        switch event.keyCode {
        case 125: key = .down
        case 126: key = .up
        case 123: key = .left
        case 124: key = .right
        case 36, 76: key = .activate
        case 53: key = .cancel
        default: return false
        }
        return handle(key)
    }

    @discardableResult
    func handle(_ key: Key) -> Bool {
        switch key {
        case .up, .down:
            highlighted = Self.moved(from: highlighted, in: rows, by: key == .down ? 1 : -1)
            return true
        case .left, .right:
            guard highlighted == .effort, let adjustEffort else { return false }
            adjustEffort(key == .right ? 1 : -1)
            return true
        case .activate:
            guard let highlighted else { return false }
            perform?(highlighted)
            return true
        case .cancel:
            guard let close else { return false }
            highlighted = nil
            close()
            return true
        }
    }

    /// The next row up or down, wrapping at the ends like a menu. With nothing highlighted, Down
    /// picks the first row and Up the last.
    static func moved(from current: MenuBarPanelRow?, in rows: [MenuBarPanelRow], by step: Int) -> MenuBarPanelRow? {
        guard !rows.isEmpty else { return nil }
        guard let current, let index = rows.firstIndex(of: current) else {
            return step > 0 ? rows.first : rows.last
        }
        let next = (index + step + rows.count) % rows.count
        return rows[next]
    }
}

/// Reports the window the panel is in, so the key monitor only reacts to the panel's own keys.
private struct PanelWindowReader: NSViewRepresentable {
    let keyboard: MenuBarPanelKeyboard

    func makeNSView(context: Context) -> NSView {
        let view = ReportingView()
        view.keyboard = keyboard
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        (nsView as? ReportingView)?.keyboard = keyboard
        keyboard.window = nsView.window
    }

    final class ReportingView: NSView {
        weak var keyboard: MenuBarPanelKeyboard?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            keyboard?.window = window
        }
    }
}

/// Gives the model menu a view to open under.
private struct PanelAnchorReader: NSViewRepresentable {
    let keyboard: MenuBarPanelKeyboard

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        keyboard.modelAnchor = view
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        keyboard.modelAnchor = nsView
    }
}

/// Targets for the model menu's items.
@MainActor
private final class PanelMenuActions: NSObject {
    private var actions: [() -> Void] = []

    func item(_ title: String, state: NSControl.StateValue = .off, action: @escaping () -> Void) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: #selector(run(_:)), keyEquivalent: "")
        item.target = self
        item.tag = actions.count
        item.state = state
        actions.append(action)
        return item
    }

    @objc private func run(_ sender: NSMenuItem) {
        guard actions.indices.contains(sender.tag) else { return }
        actions[sender.tag]()
    }
}

// MARK: - Row parts

/// An SF Symbol in a small filled circle, like the network rows in the Wi-Fi menu.
private struct PanelIcon: Equatable {
    enum Tone: Equatable { case neutral, accent, warning, danger }
    let symbol: String
    let tone: Tone
}

private extension MenuBarPanelAlert.Tone {
    var iconTone: PanelIcon.Tone {
        switch self {
        case .warning: return .warning
        case .info: return .neutral
        case .accent: return .accent
        }
    }
}

private struct PanelIconCircle: View {
    let icon: PanelIcon
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        let dark = colorScheme == .dark
        let ink = CueTheme.Swatches.ink.color(dark: dark)
        Image(systemName: icon.symbol)
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(glyph(dark: dark))
            .frame(width: PanelMetrics.iconSize, height: PanelMetrics.iconSize)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(fill(dark: dark))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(ink, lineWidth: CueTheme.Metrics.hairline))
            )
            .opacity(isEnabled ? 1 : 0.45)
            .accessibilityHidden(true)
    }

    private func fill(dark: Bool) -> Color {
        switch icon.tone {
        case .neutral: return CueTheme.Swatches.paper.color(dark: dark)
        case .accent: return CueTheme.Swatches.ink.color(dark: dark)
        case .warning: return CueTheme.Swatches.warningText.color(dark: dark)
        case .danger: return CueTheme.Swatches.accent.color(dark: dark)
        }
    }

    private func glyph(dark: Bool) -> Color {
        icon.tone == .neutral ? CueTheme.Swatches.ink.color(dark: dark) : CueTheme.Swatches.onInk.color(dark: dark)
    }
}

/// What sits at the end of a row.
private enum PanelTrailing: Equatable {
    case none
    /// A word or value in grey ("Allow", "New Session", "$0.57 in 30 days").
    case text(String)
    /// A key equivalent in grey, like NSMenu ("⌘,").
    case shortcut(String)
    case chevron
    /// Opens a menu of choices, like a pop-up button.
    case popUp
    case checkmark
}

/// The hand-drawn highlight behind a hovered or focused row.
private struct PanelHighlight: View {
    let isHighlighted: Bool
    var isPressed = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let dark = colorScheme == .dark
        let reduced = reduceMotion || CueMotion.prefersReduceMotion
        let paper = CueTheme.Swatches.paper.color(dark: dark)
        let ink = CueTheme.Swatches.ink.color(dark: dark)
        let accent = CueTheme.Swatches.accent.color(dark: dark)
        RoundedRectangle(cornerRadius: PanelMetrics.cornerRadius, style: .continuous)
            .fill(isHighlighted || isPressed ? paper : Color.clear)
            .overlay(
                RoundedRectangle(cornerRadius: PanelMetrics.cornerRadius, style: .continuous)
                    .stroke(isPressed ? accent : (isHighlighted ? ink : Color.clear), lineWidth: CueTheme.Metrics.hairline)
            )
            .animation(
                CueMotion.adaptiveFastStart(duration: CueMotion.Timing.quickExit, reduceMotion: reduced),
                value: isHighlighted
            )
            .animation(
                CueMotion.adaptiveFastStart(duration: CueMotion.Timing.quickExit, reduceMotion: reduced),
                value: isPressed
            )
    }
}

/// The shared row layout: an optional icon circle, a title with an optional grey line under it,
/// and something at the end. The highlight is a rounded fill inset from the panel edges.
private struct PanelRowLabel: View {
    var icon: PanelIcon? = nil
    let title: String
    var titleLines: Int = 1
    var subtitle: String? = nil
    var subtitleLines: Int = 1
    var trailing: PanelTrailing = .none
    var isHighlighted = false
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.panelRowPressed) private var isPressed
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let dark = colorScheme == .dark
        let ink = CueTheme.Swatches.ink.color(dark: dark)
        let inkSecondary = CueTheme.Swatches.inkSecondary.color(dark: dark)

        HStack(alignment: isMultiline ? .top : .center, spacing: 8) {
            if let icon {
                PanelIconCircle(icon: icon)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(CueTheme.bodyFont(size: 12.5, weight: isHighlighted ? .semibold : .medium))
                    .foregroundStyle(isEnabled ? ink : inkSecondary.opacity(0.65))
                    .lineLimit(titleLines)
                    .truncationMode(.tail)
                    .fixedSize(horizontal: false, vertical: true)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(CueTheme.bodyFont(size: 11))
                        .foregroundStyle(inkSecondary)
                        .lineLimit(subtitleLines)
                        .truncationMode(.tail)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            // Centre a single title line on the icon; longer text starts level with it.
            .padding(.top, isMultiline && icon != nil ? 3 : 0)
            Spacer(minLength: 8)
            trailingView(dark: dark)
                .padding(.top, isMultiline && icon != nil ? 3 : 0)
        }
        .padding(.horizontal, PanelMetrics.contentInset - PanelMetrics.highlightInset)
        .padding(.vertical, icon == nil ? 3 : 2.5)
        .frame(maxWidth: .infinity, minHeight: icon == nil ? PanelMetrics.plainRowHeight : PanelMetrics.iconRowHeight, alignment: .leading)
        .background(PanelHighlight(isHighlighted: isEnabled && isHighlighted, isPressed: isEnabled && isPressed))
        .contentShape(Rectangle())
        .padding(.horizontal, PanelMetrics.highlightInset)
    }

    private var isMultiline: Bool {
        subtitle != nil || titleLines > 1
    }

    @ViewBuilder
    private func trailingView(dark: Bool) -> some View {
        let inkSecondary = CueTheme.Swatches.inkSecondary.color(dark: dark)
        let accent = CueTheme.Swatches.accent.color(dark: dark)
        switch trailing {
        case .none:
            EmptyView()
        case .text(let text):
            Text(text)
                .font(CueTheme.bodyFont(size: 11.5, weight: .medium))
                .foregroundStyle(inkSecondary)
                .lineLimit(1)
                .layoutPriority(1)
        case .shortcut(let text):
            Text(text)
                .font(CueTheme.monoFont(size: 11, weight: .medium))
                .foregroundStyle(inkSecondary)
                .lineLimit(1)
                .layoutPriority(1)
        case .chevron:
            Image(systemName: "chevron.right")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(inkSecondary)
        case .popUp:
            Image(systemName: "chevron.up.chevron.down")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(inkSecondary)
        case .checkmark:
            Image(systemName: "checkmark")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(accent)
        }
    }
}

/// A clickable row: highlights on hover or arrow keys, runs its action on click or Return.
private struct PanelActionRow: View {
    let row: MenuBarPanelRow
    var icon: PanelIcon? = nil
    let title: String
    var titleLines: Int = 1
    var subtitle: String? = nil
    var subtitleLines: Int = 1
    var trailing: PanelTrailing = .none
    var isEnabled: Bool = true
    var help: String? = nil
    var accessibilityLabel: String? = nil
    var accessibilityValue: String? = nil
    var accessibilityHint: String? = nil
    let action: () -> Void
    @EnvironmentObject private var keyboard: MenuBarPanelKeyboard

    var body: some View {
        Button(action: action) {
            PanelRowLabel(
                icon: icon,
                title: title,
                titleLines: titleLines,
                subtitle: subtitle,
                subtitleLines: subtitleLines,
                trailing: trailing,
                isHighlighted: keyboard.highlighted == row
            )
        }
        .buttonStyle(PanelRowButtonStyle())
        .disabled(!isEnabled)
        .onHover { inside in
            if inside, isEnabled {
                keyboard.highlighted = row
            } else if keyboard.highlighted == row {
                keyboard.highlighted = nil
            }
        }
        .help(help ?? "")
        .accessibilityLabel(accessibilityLabel ?? title)
        .accessibilityValue(accessibilityValue ?? subtitle ?? trailingValue ?? "")
        .accessibilityHint(accessibilityHint ?? "")
    }

    private var trailingValue: String? {
        switch trailing {
        case .text(let text) where accessibilityLabel == nil: return text
        case .shortcut(let text): return text
        default: return nil
        }
    }
}

/// Tells the row label the mouse is down, so it draws a slightly darker highlight.
private struct PanelRowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .environment(\.panelRowPressed, configuration.isPressed)
    }
}

private struct PanelRowPressedKey: EnvironmentKey {
    static let defaultValue = false
}

private extension EnvironmentValues {
    var panelRowPressed: Bool {
        get { self[PanelRowPressedKey.self] }
        set { self[PanelRowPressedKey.self] = newValue }
    }
}

/// A row that only shows something (a done setup step, an information alert).
private struct PanelInfoRow: View {
    var icon: PanelIcon? = nil
    let title: String
    var titleLines: Int = 1
    var subtitle: String? = nil
    var subtitleLines: Int = 1
    var trailing: PanelTrailing = .none
    var accessibilityLabel: String? = nil

    var body: some View {
        PanelRowLabel(
            icon: icon,
            title: title,
            titleLines: titleLines,
            subtitle: subtitle,
            subtitleLines: subtitleLines,
            trailing: trailing
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel ?? [title, subtitle].compactMap { $0 }.joined(separator: ", "))
    }
}

/// Fast / Balanced / Thorough as compact Scribble buttons with the choice explained underneath.
private struct PanelEffortRow: View {
    @Binding var selection: SimpleEffortLevel
    let detail: String
    @EnvironmentObject private var keyboard: MenuBarPanelKeyboard
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let dark = colorScheme == .dark
        let inkSecondary = CueTheme.Swatches.inkSecondary.color(dark: dark)

        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                ForEach(SimpleEffortLevel.allCases, id: \.self) { level in
                    let selected = selection == level
                    Button {
                        withAnimation(CueMotion.adaptiveFastStart(duration: CueMotion.Timing.barIn, reduceMotion: reduceMotion)) {
                            selection = level
                        }
                    } label: {
                        Text(level.displayName)
                            .font(CueTheme.bodyFont(size: 11.5, weight: selected ? .bold : .medium))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(CueScribbleButtonStyle(
                        variant: selected ? .primary : .secondary,
                        isCircled: selected,
                        isCompact: true,
                        seed: CueTheme.seed(for: "menubar.effort.\(level.displayName)")
                    ))
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }

            Text(detail)
                .font(CueTheme.bodyFont(size: 11))
                .foregroundStyle(inkSecondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .contentTransition(.numericText())
                .animation(
                    CueMotion.adaptiveFastStart(duration: CueMotion.Timing.barIn, reduceMotion: reduceMotion || CueMotion.prefersReduceMotion),
                    value: detail
                )
                .accessibilityHidden(true)
        }
        .padding(.horizontal, PanelMetrics.contentInset - PanelMetrics.highlightInset)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(PanelHighlight(isHighlighted: keyboard.highlighted == .effort))
        .padding(.horizontal, PanelMetrics.highlightInset)
        .help("How hard the model thinks before acting. You can also say it, for example \u{201C}thorough effort\u{201D}.")
    }
}

/// A small hand-drawn section title.
private struct PanelSectionHeader: View {
    let title: String
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let dark = colorScheme == .dark
        Text(title.uppercased())
            .font(CueTheme.monoFont(size: 10, weight: .bold))
            .foregroundStyle(CueTheme.Swatches.inkSecondary.color(dark: dark))
            .padding(.horizontal, PanelMetrics.contentInset)
            .padding(.top, 2)
            .padding(.bottom, 3)
            .accessibilityAddTraits(.isHeader)
    }
}

/// Thin hairline ink separator between sections.
private struct PanelSeparator: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let dark = colorScheme == .dark
        Rectangle()
            .fill(CueTheme.Swatches.inkFaint.color(dark: dark))
            .frame(height: 1)
            .padding(.horizontal, PanelMetrics.contentInset)
            .padding(.vertical, 6)
            .accessibilityHidden(true)
    }
}

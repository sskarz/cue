import Foundation

/// Core OS and browser action categories covered by SWM-Lite typed contracts.
public enum ContractActionKind: String, Sendable, CaseIterable {
    case openApp = "open_app"
    case focusWindow = "focus_window"
    case click = "click"
    case typeText = "type_text"
    case pressKey = "press_key"
    case navigateURL = "navigate_url"
    case switchTab = "switch_tab"
    case scroll = "scroll"
}

/// Deterministic precondition failure detected before executing an action.
public enum PreconditionViolation: Sendable, Equatable {
    case wrongFrontmostApp(expected: String, actual: String)
    case blockingModalPresent(modalNames: [String])
    case wrongActiveTab(expected: String, actual: String)
    case staleWorldState
}

/// Bounded local recovery strategy executed without burning a cloud VLM round-trip.
public enum LocalRecoveryStrategy: Sendable, Equatable {
    case refocusApp(name: String, pid: pid_t?)
    case dismissModalWithEscape
    case retryViaAXOrDOMFallback(target: String)
    case retryActionOnce
    case scrollIntoViewAndRetry(target: String)
    case none
}

/// Only preparatory actions are permitted in the live orchestrator without a
/// fresh, independently verified postcondition. Retrying an action may duplicate it.
public enum OrchestratorRecoveryPolicy {
    public static func permitsPreparation(_ strategy: LocalRecoveryStrategy) -> Bool {
        switch strategy {
        case .refocusApp, .dismissModalWithEscape: return true
        case .retryViaAXOrDOMFallback, .retryActionOnce, .scrollIntoViewAndRetry, .none: return false
        }
    }
}

/// Result of evaluating an action's postcondition against `ScreenChange` / `ScreenDigest` / `WorldStateGraph`.
public struct ContractEvaluation: Sendable, Equatable {
    public let actionKind: ContractActionKind
    public let passed: Bool
    public let reason: String
    public let suggestedRecovery: LocalRecoveryStrategy

    public init(
        actionKind: ContractActionKind,
        passed: Bool,
        reason: String,
        suggestedRecovery: LocalRecoveryStrategy = .none
    ) {
        self.actionKind = actionKind
        self.passed = passed
        self.reason = reason
        self.suggestedRecovery = suggestedRecovery
    }
}

/// Outcome of bounded local self-healing.
public struct LocalHealOutcome: Sendable, Equatable {
    public let attempted: Bool
    public let succeeded: Bool
    public let strategy: LocalRecoveryStrategy
    public let attempts: Int

    public static let notAttempted = LocalHealOutcome(attempted: false, succeeded: false, strategy: .none, attempts: 0)
}

/// Typed precondition and postcondition contracts for core OS/browser actions.
public enum ActionContract {
    private static let textRoles: Set<String> = ["textfield", "textarea", "combobox", "searchfield", "axtextfield", "axtextarea", "axsearchfield", "axcombobox"]

    /// Maps an `ActionStep.op` into its canonical `ContractActionKind`, or `nil` for non-contract ops.
    public static func kind(for step: ActionStep) -> ContractActionKind? {
        switch step.op {
        case "open_app":
            return .openApp
        case "focus_window":
            return .focusWindow
        case "click", "double_click", "right_click", "press", "ax_press", "ocr_click":
            return .click
        case "type_text", "ax_set_value", "replace_selection":
            return .typeText
        case "key", "hotkey":
            return .pressKey
        case "open_url", "navigate_url":
            return .navigateURL
        case "switch_tab":
            return .switchTab
        case "scroll":
            return .scroll
        default:
            return nil
        }
    }

    /// Evaluates deterministic preconditions against `WorldStateGraph` (and optional live `ScreenDigest`).
    /// Returns `nil` when all preconditions pass or when no deterministic violation is observed.
    public static func checkPreconditions(
        for step: ActionStep,
        expectedApp: String? = nil,
        expectedTabHost: String? = nil,
        graph: WorldStateGraph = .shared,
        currentDigest: ScreenDigest? = nil
    ) -> PreconditionViolation? {
        guard let kind = kind(for: step) else { return nil }
        let snap = graph.snapshot()

        // 1. App focus check for typing / key / click steps when an expected app is known.
        if let expected = expectedApp?.trimmingCharacters(in: .whitespacesAndNewlines), !expected.isEmpty,
           [.typeText, .pressKey, .click, .scroll].contains(kind),
           let actual = snap.frontmostApp?.name, !actual.isEmpty,
           !namesMatch(expected, actual) {
            return .wrongFrontmostApp(expected: expected, actual: actual)
        }

        // 2. Blocking modal check: if a modal/sheet is open and the step is a click/type targeting something
        // outside popups (not Escape / dismiss), flag it for bounded recovery or VLM awareness.
        if kind == .click || kind == .typeText {
            let popups: [String]
            if let currentDigest, !currentDigest.popups.isEmpty {
                popups = currentDigest.popups.map(\.name).filter { !$0.isEmpty }
            } else if snap.hasBlockingModal, let win = snap.activeWindow {
                popups = win.popupNames
            } else {
                popups = []
            }

            if !popups.isEmpty {
                let targetName = (step.target ?? step.label ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                let targetsPopupControl: Bool
                if let currentDigest, !targetName.isEmpty {
                    targetsPopupControl = currentDigest.items.contains { $0.inPopup && $0.title.lowercased().contains(targetName) }
                } else if !targetName.isEmpty {
                    targetsPopupControl = snap.freshAffordances.contains { $0.inPopup && $0.title.lowercased().contains(targetName) }
                } else {
                    targetsPopupControl = false
                }
                if !targetsPopupControl {
                    return .blockingModalPresent(modalNames: popups)
                }
            }
        }

        // 3. Active browser tab host check when an expected tab host is specified.
        if let expectedHost = expectedTabHost?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
           !expectedHost.isEmpty,
           [.click, .typeText, .scroll].contains(kind),
           let activeTab = snap.activeTab, activeTab.freshness == .fresh, !activeTab.domain.isEmpty,
           !activeTab.domain.contains(expectedHost) && !expectedHost.contains(activeTab.domain) {
            return .wrongActiveTab(expected: expectedHost, actual: activeTab.domain)
        }

        return nil
    }

    /// Maps a precondition violation to a bounded local recovery strategy.
    public static func recoveryForPrecondition(_ violation: PreconditionViolation, step: ActionStep) -> LocalRecoveryStrategy {
        switch violation {
        case .wrongFrontmostApp(let expected, _):
            return .refocusApp(name: expected, pid: nil)
        case .blockingModalPresent:
            // Only auto-dismiss via Escape for non-destructive navigation/typing when clearly unintended;
            // otherwise let the caller decide.
            if step.op == "type_text" || step.op == "scroll" {
                return .dismissModalWithEscape
            }
            return .none
        case .wrongActiveTab, .staleWorldState:
            return .none
        }
    }

    /// Evaluates an action's postcondition directly against `ScreenDigest` / `ScreenDifference` / `WorldStateGraph`.
    public static func evaluatePostcondition(
        for step: ActionStep,
        before: ScreenDigest?,
        after: ScreenDigest?,
        diff: ScreenDifference? = nil,
        stepFailed: Bool = false,
        graph: WorldStateGraph = .shared,
        pageURLAfter: String? = nil,
        metrics: SWMLiteMetrics? = nil
    ) -> ContractEvaluation {
        guard let kind = kind(for: step) else {
            return ContractEvaluation(actionKind: .click, passed: !stepFailed, reason: stepFailed ? "step failed" : "no contract")
        }

        let computedDiff: ScreenDifference? = diff ?? {
            guard let before, let after else { return nil }
            return ScreenChange.between(before, after)
        }()

        let eval: ContractEvaluation
        switch kind {
        case .openApp:
            eval = evaluateOpenApp(step: step, before: before, after: after, diff: computedDiff, stepFailed: stepFailed, graph: graph)
        case .focusWindow:
            eval = evaluateFocusWindow(step: step, before: before, after: after, diff: computedDiff, stepFailed: stepFailed, graph: graph)
        case .click:
            eval = evaluateClick(step: step, before: before, after: after, diff: computedDiff, stepFailed: stepFailed)
        case .typeText:
            eval = evaluateTypeText(step: step, before: before, after: after, diff: computedDiff, stepFailed: stepFailed, graph: graph)
        case .pressKey:
            eval = evaluatePressKey(step: step, before: before, after: after, diff: computedDiff, stepFailed: stepFailed)
        case .navigateURL:
            eval = evaluateNavigateURL(step: step, before: before, after: after, diff: computedDiff, stepFailed: stepFailed, graph: graph, pageURLAfter: pageURLAfter)
        case .switchTab:
            eval = evaluateSwitchTab(step: step, before: before, after: after, diff: computedDiff, stepFailed: stepFailed, graph: graph, pageURLAfter: pageURLAfter)
        case .scroll:
            eval = evaluateScroll(step: step, before: before, after: after, diff: computedDiff, stepFailed: stepFailed)
        }

        metrics?.recordContractEvaluation(passed: eval.passed)
        return eval
    }

    // MARK: - Per-Action Postcondition Evaluators

    private static func evaluateOpenApp(
        step: ActionStep,
        before: ScreenDigest?,
        after: ScreenDigest?,
        diff: ScreenDifference?,
        stepFailed: Bool,
        graph: WorldStateGraph
    ) -> ContractEvaluation {
        let target = (step.target ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if stepFailed {
            return ContractEvaluation(
                actionKind: .openApp,
                passed: false,
                reason: "open_app reported failure",
                suggestedRecovery: target.isEmpty ? .none : .refocusApp(name: target, pid: nil)
            )
        }
        if let snapApp = graph.snapshot().frontmostApp, !target.isEmpty, namesMatch(target, snapApp.name) {
            return ContractEvaluation(actionKind: .openApp, passed: true, reason: "frontmost app matches '\(target)'")
        }
        if let before, let after, before.app != after.app {
            return ContractEvaluation(actionKind: .openApp, passed: true, reason: "active app PID changed")
        }
        if let diff, !diff.isEmpty {
            return ContractEvaluation(actionKind: .openApp, passed: true, reason: "screen changed after open_app")
        }
        return ContractEvaluation(
            actionKind: .openApp,
            passed: false,
            reason: "target app '\(target)' did not become frontmost",
            suggestedRecovery: target.isEmpty ? .retryActionOnce : .refocusApp(name: target, pid: nil)
        )
    }

    private static func evaluateFocusWindow(
        step: ActionStep,
        before: ScreenDigest?,
        after: ScreenDigest?,
        diff: ScreenDifference?,
        stepFailed: Bool,
        graph: WorldStateGraph
    ) -> ContractEvaluation {
        let target = (step.target ?? step.label ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if stepFailed {
            return ContractEvaluation(actionKind: .focusWindow, passed: false, reason: "focus_window failed", suggestedRecovery: .retryActionOnce)
        }
        if let after, !target.isEmpty, namesMatch(target, after.window) {
            return ContractEvaluation(actionKind: .focusWindow, passed: true, reason: "focused window matches '\(target)'")
        }
        if let win = graph.activeWindow(), !target.isEmpty, namesMatch(target, win.title) {
            return ContractEvaluation(actionKind: .focusWindow, passed: true, reason: "world graph active window matches '\(target)'")
        }
        if let before, let after, !ScreenChange.isSameWindow(before, after) {
            return ContractEvaluation(actionKind: .focusWindow, passed: true, reason: "active window changed")
        }
        if let diff, !diff.isEmpty {
            return ContractEvaluation(actionKind: .focusWindow, passed: true, reason: "window content changed")
        }
        return ContractEvaluation(actionKind: .focusWindow, passed: false, reason: "window focus did not change", suggestedRecovery: .retryActionOnce)
    }

    private static func evaluateClick(
        step: ActionStep,
        before: ScreenDigest?,
        after: ScreenDigest?,
        diff: ScreenDifference?,
        stepFailed: Bool
    ) -> ContractEvaluation {
        let targetName = (step.target ?? step.label ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let fallback: LocalRecoveryStrategy = !targetName.isEmpty ? .retryViaAXOrDOMFallback(target: targetName) : .retryActionOnce
        if stepFailed {
            return ContractEvaluation(actionKind: .click, passed: false, reason: "click step failed", suggestedRecovery: fallback)
        }
        if let before, let after {
            if ScreenChange.answered(before: before, now: after, byPress: true) {
                return ContractEvaluation(actionKind: .click, passed: true, reason: "screen answered click")
            }
            if before.app != after.app || !ScreenChange.isSameWindow(before, after) || before.popups.count != after.popups.count {
                return ContractEvaluation(actionKind: .click, passed: true, reason: "window/popup changed after click")
            }
        }
        if let diff, !diff.isEmpty {
            return ContractEvaluation(actionKind: .click, passed: true, reason: "observed UI diff after click")
        }
        if before == nil || after == nil {
            // Without before/after digests we cannot falsify a successful click.
            return ContractEvaluation(actionKind: .click, passed: true, reason: "no digest pair to falsify")
        }
        return ContractEvaluation(
            actionKind: .click,
            passed: false,
            reason: "click produced no observable UI or focus change",
            suggestedRecovery: fallback
        )
    }

    private static func evaluateTypeText(
        step: ActionStep,
        before: ScreenDigest?,
        after: ScreenDigest?,
        diff: ScreenDifference?,
        stepFailed: Bool,
        graph: WorldStateGraph
    ) -> ContractEvaluation {
        let expectedText = (step.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if stepFailed {
            let appName = graph.snapshot().frontmostApp?.name
            return ContractEvaluation(
                actionKind: .typeText,
                passed: false,
                reason: "type_text failed",
                suggestedRecovery: appName.map { .refocusApp(name: $0, pid: graph.snapshot().frontmostApp?.pid) } ?? .retryActionOnce
            )
        }
        if let diff, !diff.isEmpty {
            if !expectedText.isEmpty {
                let matchedValue = diff.updated.contains { $0.value.localizedCaseInsensitiveContains(expectedText) }
                    || diff.newText.contains { $0.localizedCaseInsensitiveContains(expectedText) }
                if matchedValue {
                    return ContractEvaluation(actionKind: .typeText, passed: true, reason: "typed text observed in UI")
                }
            }
            return ContractEvaluation(actionKind: .typeText, passed: true, reason: "UI updated after typing")
        }
        if let after {
            if !expectedText.isEmpty, after.items.contains(where: { $0.value.localizedCaseInsensitiveContains(expectedText) }) {
                return ContractEvaluation(actionKind: .typeText, passed: true, reason: "typed text present in control value")
            }
            if before == nil, after.items.contains(where: { $0.isFocused && textRoles.contains($0.role.lowercased()) }) {
                return ContractEvaluation(actionKind: .typeText, passed: true, reason: "text input remained focused")
            }
        }
        if before == nil || after == nil {
            return ContractEvaluation(actionKind: .typeText, passed: true, reason: "no digest pair to falsify")
        }
        let appName = graph.snapshot().frontmostApp?.name
        return ContractEvaluation(
            actionKind: .typeText,
            passed: false,
            reason: "typed text produced no observable field update",
            suggestedRecovery: appName.map { .refocusApp(name: $0, pid: graph.snapshot().frontmostApp?.pid) } ?? .retryActionOnce
        )
    }

    private static func evaluatePressKey(
        step: ActionStep,
        before: ScreenDigest?,
        after: ScreenDigest?,
        diff: ScreenDifference?,
        stepFailed: Bool
    ) -> ContractEvaluation {
        if stepFailed {
            return ContractEvaluation(actionKind: .pressKey, passed: false, reason: "key/hotkey failed", suggestedRecovery: .retryActionOnce)
        }
        // A key press needs a fresh, complete before/after digest pair. Missing or partial evidence
        // cannot prove the key did anything, and retrying it could duplicate the action.
        guard let before, let after, !before.isPartial, !after.isPartial else {
            return ContractEvaluation(
                actionKind: .pressKey, passed: false,
                reason: "key press requires complete before/after digest evidence",
                suggestedRecovery: .none
            )
        }
        if before.app != after.app || !ScreenChange.isSameWindow(before, after) || before.popups.count != after.popups.count {
            return ContractEvaluation(actionKind: .pressKey, passed: true, reason: "window/popup changed after key")
        }
        if let diff, !diff.isEmpty {
            return ContractEvaluation(actionKind: .pressKey, passed: true, reason: "UI diff observed after key")
        }
        return ContractEvaluation(actionKind: .pressKey, passed: false, reason: "key press produced no observable change", suggestedRecovery: .retryActionOnce)
    }

    private static func evaluateNavigateURL(
        step: ActionStep,
        before: ScreenDigest?,
        after: ScreenDigest?,
        diff: ScreenDifference?,
        stepFailed: Bool,
        graph: WorldStateGraph,
        pageURLAfter: String?
    ) -> ContractEvaluation {
        if stepFailed {
            return ContractEvaluation(actionKind: .navigateURL, passed: false, reason: "navigate_url failed", suggestedRecovery: .retryActionOnce)
        }
        let rawTarget = (step.url ?? step.target ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let targetHost = extractHost(rawTarget)
        if let pageURLAfter, !targetHost.isEmpty, extractHost(pageURLAfter).contains(targetHost) {
            return ContractEvaluation(actionKind: .navigateURL, passed: true, reason: "browser navigated to host '\(targetHost)'")
        }
        if let tab = graph.activeBrowserTab(), !targetHost.isEmpty, tab.domain.contains(targetHost) {
            return ContractEvaluation(actionKind: .navigateURL, passed: true, reason: "world graph tab matches '\(targetHost)'")
        }
        if let before, let after, before.window != after.window || before.app != after.app {
            return ContractEvaluation(actionKind: .navigateURL, passed: true, reason: "window changed after URL navigation")
        }
        if let diff, !diff.isEmpty {
            return ContractEvaluation(actionKind: .navigateURL, passed: true, reason: "page content changed after navigation")
        }
        if before == nil || after == nil {
            return ContractEvaluation(actionKind: .navigateURL, passed: true, reason: "no digest pair to falsify")
        }
        return ContractEvaluation(actionKind: .navigateURL, passed: false, reason: "URL navigation produced no page change", suggestedRecovery: .retryActionOnce)
    }

    private static func evaluateSwitchTab(
        step: ActionStep,
        before: ScreenDigest?,
        after: ScreenDigest?,
        diff: ScreenDifference?,
        stepFailed: Bool,
        graph: WorldStateGraph,
        pageURLAfter: String?
    ) -> ContractEvaluation {
        if stepFailed {
            return ContractEvaluation(actionKind: .switchTab, passed: false, reason: "switch_tab failed", suggestedRecovery: .retryActionOnce)
        }
        let target = (step.target ?? step.label ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if let after, !target.isEmpty, namesMatch(target, after.window) {
            return ContractEvaluation(actionKind: .switchTab, passed: true, reason: "switched to tab matching '\(target)'")
        }
        if let pageURLAfter, !target.isEmpty, pageURLAfter.localizedCaseInsensitiveContains(target) {
            return ContractEvaluation(actionKind: .switchTab, passed: true, reason: "switched to tab URL matching '\(target)'")
        }
        if let tab = graph.activeBrowserTab(), !target.isEmpty, namesMatch(target, tab.title) || tab.domain.localizedCaseInsensitiveContains(target) {
            return ContractEvaluation(actionKind: .switchTab, passed: true, reason: "world graph tab matches '\(target)'")
        }
        if let before, let after, before.window != after.window {
            return ContractEvaluation(actionKind: .switchTab, passed: true, reason: "browser window title changed")
        }
        if let diff, !diff.isEmpty {
            return ContractEvaluation(actionKind: .switchTab, passed: true, reason: "page content changed after switch_tab")
        }
        return ContractEvaluation(actionKind: .switchTab, passed: false, reason: "tab did not change", suggestedRecovery: .retryActionOnce)
    }

    private static func evaluateScroll(
        step: ActionStep,
        before: ScreenDigest?,
        after: ScreenDigest?,
        diff: ScreenDifference?,
        stepFailed: Bool
    ) -> ContractEvaluation {
        if stepFailed {
            return ContractEvaluation(actionKind: .scroll, passed: false, reason: "scroll failed", suggestedRecovery: .retryActionOnce)
        }
        if let diff, !diff.isEmpty {
            return ContractEvaluation(actionKind: .scroll, passed: true, reason: "scroll revealed new content")
        }
        if let before, let after, before != after {
            return ContractEvaluation(actionKind: .scroll, passed: true, reason: "item positions shifted after scroll")
        }
        if before == nil || after == nil {
            return ContractEvaluation(actionKind: .scroll, passed: true, reason: "no digest pair to falsify")
        }
        return ContractEvaluation(actionKind: .scroll, passed: false, reason: "scroll produced no visible shift", suggestedRecovery: .none)
    }

    // MARK: - Helpers

    private static func namesMatch(_ expected: String, _ actual: String) -> Bool {
        let a = expected.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let b = actual.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !a.isEmpty, !b.isEmpty else { return false }
        return a == b || b.contains(a) || a.contains(b)
    }

    private static func extractHost(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let withScheme = trimmed.contains("://") ? trimmed : "https://\(trimmed)"
        return URL(string: withScheme)?.host?.lowercased() ?? trimmed.lowercased()
    }
}

/// Bounded fast local self-healer that retries deterministic recovery strategies without a VLM round-trip.
public struct LocalSelfHealer: Sendable {
    public let maxAttempts: Int
    private let metrics: SWMLiteMetrics

    public init(maxAttempts: Int = 1, metrics: SWMLiteMetrics = .shared) {
        self.maxAttempts = max(1, min(maxAttempts, 2))
        self.metrics = metrics
    }

    /// Runs a bounded recovery attempt if `strategy != .none`, recording telemetry in `SWMLiteMetrics`.
    public func attempt(
        isolation: isolated (any Actor)? = #isolation,
        strategy: LocalRecoveryStrategy,
        executor: (LocalRecoveryStrategy) async -> Bool
    ) async -> LocalHealOutcome {
        guard strategy != .none else { return .notAttempted }
        var attempts = 0
        for _ in 0..<maxAttempts {
            attempts += 1
            let ok = await executor(strategy)
            metrics.recordLocalSelfHeal(succeeded: ok)
            if ok {
                return LocalHealOutcome(attempted: true, succeeded: true, strategy: strategy, attempts: attempts)
            }
        }
        return LocalHealOutcome(attempted: true, succeeded: false, strategy: strategy, attempts: attempts)
    }
}

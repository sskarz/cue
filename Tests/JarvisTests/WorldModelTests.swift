import CoreGraphics
import Foundation
import XCTest
@testable import JarvisCore

final class WorldModelTests: XCTestCase {

    override func tearDown() {
        SWMLiteConfig.setTestOverride(nil)
        super.tearDown()
    }

    // MARK: - Helpers

    private func makeNode(
        id: Int,
        role: String,
        title: String,
        value: String? = nil,
        x: Int = 100,
        y: Int = 100,
        w: Int = 120,
        h: Int = 32,
        isFocused: Bool = false,
        isEnabled: Bool = true
    ) -> AXNodeSnapshot {
        AXNodeSnapshot(
            id: id,
            role: role,
            title: title,
            value: value,
            x: x,
            y: y,
            w: w,
            h: h,
            isFocused: isFocused,
            isEnabled: isEnabled
        )
    }

    private func makeSnapshot(
        appName: String = "Safari",
        bundleID: String = "com.apple.Safari",
        pid: pid_t = 1001,
        windowTitle: String = "GitHub - Pull Requests",
        elements: [AXNodeSnapshot] = [],
        popups: [OpenPopup] = [],
        popupIDs: Set<Int> = [],
        pageIDs: Set<Int> = [],
        hasPage: Bool = false,
        fromBrowserExtension: Bool = false,
        isPartial: Bool = false
    ) -> DesktopContextSnapshot {
        DesktopContextSnapshot(
            appName: appName,
            bundleID: bundleID,
            pid: pid,
            windowTitle: windowTitle,
            windowFrame: CGRect(x: 0, y: 0, width: 1440, height: 900),
            screenSize: CGSize(width: 1440, height: 900),
            elements: elements,
            secureFieldRects: [],
            elapsedMs: 12,
            fromBrowserExtension: fromBrowserExtension,
            hasPage: hasPage,
            pageIDs: pageIDs,
            popupIDs: popupIDs,
            popups: popups,
            isPartial: isPartial
        )
    }

    // MARK: - 1. WorldStateGraph Updates, Invalidation, and Staleness Protection

    func testWorldStateGraphObserveAndCacheHit() {
        let metrics = SWMLiteMetrics(persistURL: nil)
        let taskID = UUID()
        metrics.beginTask(taskID: taskID, command: "test graph", swmEnabled: true)

        final class TestClock: @unchecked Sendable {
            var now: Double = 1000.0
        }
        let clock = TestClock()
        let graph = WorldStateGraph(maxAgeSeconds: 30.0, metrics: metrics, nowProvider: { clock.now })

        let searchField = makeNode(id: 1, role: "AXTextField", title: "Search", x: 200, y: 80, w: 300, h: 32, isFocused: true)
        let submitBtn = makeNode(id: 2, role: "AXButton", title: "Submit", x: 520, y: 80, w: 80, h: 32)
        let snap = makeSnapshot(
            appName: "Chrome",
            bundleID: "com.google.Chrome",
            pid: 2001,
            windowTitle: "Docs - Search",
            elements: [searchField, submitBtn],
            pageIDs: [1, 2],
            hasPage: true,
            fromBrowserExtension: true
        )

        graph.observe(snapshot: snap, pageURL: "https://docs.example.com/search")

        let worldSnap = graph.snapshot()
        XCTAssertEqual(worldSnap.frontmostApp?.name, "Chrome")
        XCTAssertEqual(worldSnap.frontmostApp?.freshness, .fresh)
        XCTAssertEqual(worldSnap.activeWindow?.title, "Docs - Search")
        XCTAssertEqual(worldSnap.activeTab?.domain, "docs.example.com")
        XCTAssertTrue(worldSnap.activeTab?.isFromExtension == true)

        let cached = graph.freshAffordance(matching: "Submit", role: "button", inPID: 2001)
        XCTAssertNotNil(cached)
        XCTAssertEqual(cached?.title, "Submit")
        XCTAssertEqual(metrics.currentTaskSnapshot()?.graphCacheHits, 1)

        // Advance clock past maxAgeSeconds -> staleness protection must reject cached affordance.
        clock.now += 31.0
        XCTAssertNil(graph.freshAffordance(matching: "Submit", inPID: 2001))
        XCTAssertFalse(graph.isFresh(pid: 2001))
        XCTAssertEqual(graph.activeWindow(forPID: 2001)?.freshness, .stale)
    }

    func testWorldStateGraphEventDrivenInvalidation() {
        let metrics = SWMLiteMetrics(persistURL: nil)
        let taskID = UUID()
        metrics.beginTask(taskID: taskID, command: "test invalidation", swmEnabled: true)

        let graph = WorldStateGraph(maxAgeSeconds: 60.0, metrics: metrics, nowProvider: { 500.0 })

        let leftBtn = makeNode(id: 1, role: "AXButton", title: "Save", x: 50, y: 50, w: 80, h: 30)
        let rightBtn = makeNode(id: 2, role: "AXButton", title: "Publish", x: 900, y: 50, w: 100, h: 30)
        graph.observe(snapshot: makeSnapshot(pid: 3001, elements: [leftBtn, rightBtn]))

        // Selective pixel dirty-rect invalidation only dirties intersecting affordances.
        graph.invalidateScreenMotion(rects: [CGRect(x: 40, y: 40, width: 100, height: 50)])
        XCTAssertNil(graph.freshAffordance(matching: "Save", inPID: 3001))
        XCTAssertNotNil(graph.freshAffordance(matching: "Publish", inPID: 3001))

        // App activation invalidates previous & new app windows/affordances.
        graph.invalidateAppActivation(pid: 3002, appName: "Notes", bundleID: "com.apple.Notes")
        XCTAssertNil(graph.freshAffordance(matching: "Publish", inPID: 3001))
        XCTAssertEqual(graph.snapshot().frontmostApp?.pid, 3002)
        XCTAssertEqual(graph.snapshot().frontmostApp?.freshness, .dirty)

        // User takeover invalidates everything.
        graph.observe(snapshot: makeSnapshot(appName: "Notes", bundleID: "com.apple.Notes", pid: 3002, windowTitle: "Scratchpad", elements: [leftBtn]))
        XCTAssertNotNil(graph.freshAffordance(matching: "Save", inPID: 3002))
        graph.invalidateUserTakeover()
        XCTAssertNil(graph.freshAffordance(matching: "Save", inPID: 3002))
        XCTAssertGreaterThanOrEqual(metrics.currentTaskSnapshot()?.graphInvalidations ?? 0, 3)
    }

    func testWorldStateGraphIncrementalScreenDifferenceAndCompactSummary() {
        let graph = WorldStateGraph(maxAgeSeconds: 60.0, nowProvider: { 200.0 })
        let beforeSnap = makeSnapshot(
            appName: "Slack",
            bundleID: "com.tinyspeck.slackmacgap",
            pid: 4001,
            windowTitle: "#engineering",
            elements: [makeNode(id: 1, role: "AXButton", title: "Send")]
        )
        let afterSnap = makeSnapshot(
            appName: "Slack",
            bundleID: "com.tinyspeck.slackmacgap",
            pid: 4001,
            windowTitle: "#engineering",
            elements: [makeNode(id: 2, role: "AXStaticText", title: "Message sent", isFocused: false)]
        )

        graph.observe(snapshot: beforeSnap)
        let beforeDigest = ScreenDigest(beforeSnap)
        let afterDigest = ScreenDigest(afterSnap)
        let diff = ScreenChange.between(beforeDigest, afterDigest)
        graph.observeScreenDifference(diff, in: afterDigest)

        XCTAssertNil(graph.freshAffordance(matching: "Send", inPID: 4001))
        XCTAssertNotNil(graph.freshAffordance(matching: "Message sent", inPID: 4001))

        let summary = graph.compactPromptSummary(maxChars: 240, privacyEnabled: false)
        XCTAssertNotNil(summary)
        XCTAssertTrue(summary!.hasPrefix("WORLD STATE (SWM-Lite):"))
        XCTAssertTrue(summary!.contains("Slack"))
        XCTAssertLessThanOrEqual(summary!.count, 240)
    }

    // MARK: - 2. ActionContract Preconditions, Postconditions, and Local Self-Healing

    func testActionContractPreconditionsAndRecoveryMapping() {
        let graph = WorldStateGraph(maxAgeSeconds: 60.0, nowProvider: { 100.0 })
        let modalSnap = makeSnapshot(
            appName: "Finder",
            bundleID: "com.apple.finder",
            pid: 5001,
            windowTitle: "Desktop",
            elements: [makeNode(id: 1, role: "AXButton", title: "Cancel")],
            popups: [OpenPopup(name: "Confirm Delete", frame: CGRect(x: 300, y: 300, width: 400, height: 200))],
            popupIDs: [1]
        )
        graph.observe(snapshot: modalSnap)

        let typeStep = ActionStep(op: "type_text", text: "hello world")
        let wrongApp = ActionContract.checkPreconditions(for: typeStep, expectedApp: "Notes", graph: graph)
        XCTAssertEqual(wrongApp, .wrongFrontmostApp(expected: "Notes", actual: "Finder"))
        XCTAssertEqual(
            ActionContract.recoveryForPrecondition(wrongApp!, step: typeStep),
            .refocusApp(name: "Notes", pid: nil)
        )

        // When app matches but a blocking modal is present, detect blockingModalPresent.
        let modalViolation = ActionContract.checkPreconditions(for: typeStep, expectedApp: "Finder", graph: graph)
        XCTAssertEqual(modalViolation, .blockingModalPresent(modalNames: ["Confirm Delete"]))
        XCTAssertEqual(
            ActionContract.recoveryForPrecondition(modalViolation!, step: typeStep),
            .dismissModalWithEscape
        )
    }

    func testActionContractPostconditionsAcrossCoreActions() {
        let metrics = SWMLiteMetrics(persistURL: nil)
        let taskID = UUID()
        metrics.beginTask(taskID: taskID, command: "contracts", swmEnabled: true)
        let graph = WorldStateGraph(maxAgeSeconds: 60.0, nowProvider: { 100.0 })

        let beforeSnap = makeSnapshot(
            appName: "Safari",
            pid: 6001,
            windowTitle: "Inbox",
            elements: [makeNode(id: 1, role: "AXTextField", title: "Search", value: "", isFocused: true)],
            hasPage: true
        )
        let afterTypedSnap = makeSnapshot(
            appName: "Safari",
            pid: 6001,
            windowTitle: "Inbox",
            elements: [makeNode(id: 1, role: "AXTextField", title: "Search", value: "quarterly report", isFocused: true)],
            hasPage: true
        )
        let beforeDigest = ScreenDigest(beforeSnap)
        let afterTypedDigest = ScreenDigest(afterTypedSnap)

        // type_text passes when field value updates
        let typeEval = ActionContract.evaluatePostcondition(
            for: ActionStep(op: "type_text", text: "quarterly report"),
            before: beforeDigest,
            after: afterTypedDigest,
            graph: graph,
            metrics: metrics
        )
        XCTAssertTrue(typeEval.passed)
        XCTAssertEqual(typeEval.actionKind, .typeText)

        // click fails with AX/DOM fallback recovery when screen is completely unchanged
        let clickMiss = ActionContract.evaluatePostcondition(
            for: ActionStep(op: "press", target: "Compose"),
            before: beforeDigest,
            after: beforeDigest,
            graph: graph,
            metrics: metrics
        )
        XCTAssertFalse(clickMiss.passed)
        XCTAssertEqual(clickMiss.suggestedRecovery, .retryViaAXOrDOMFallback(target: "Compose"))

        // navigate_url passes when URL host matches
        let navPass = ActionContract.evaluatePostcondition(
            for: ActionStep(op: "open_url", url: "https://linear.app/issues"),
            before: beforeDigest,
            after: afterTypedDigest,
            graph: graph,
            pageURLAfter: "https://linear.app/team/ENG/active",
            metrics: metrics
        )
        XCTAssertTrue(navPass.passed)

        // switch_tab passes when window title changes
        let switchedSnap = makeSnapshot(appName: "Safari", pid: 6001, windowTitle: "Calendar - Week View")
        let tabPass = ActionContract.evaluatePostcondition(
            for: ActionStep(op: "switch_tab", target: "Calendar"),
            before: beforeDigest,
            after: ScreenDigest(switchedSnap),
            graph: graph,
            metrics: metrics
        )
        XCTAssertTrue(tabPass.passed)

        XCTAssertEqual(metrics.currentTaskSnapshot()?.contractHits, 3)
        XCTAssertEqual(metrics.currentTaskSnapshot()?.contractMisses, 1)
    }

    func testOrchestratorRecoveryAllowsOnlyPreparation() {
        XCTAssertTrue(OrchestratorRecoveryPolicy.permitsPreparation(.refocusApp(name: "Notes", pid: nil)))
        XCTAssertTrue(OrchestratorRecoveryPolicy.permitsPreparation(.dismissModalWithEscape))
        XCTAssertFalse(OrchestratorRecoveryPolicy.permitsPreparation(.retryViaAXOrDOMFallback(target: "Save")))
        XCTAssertFalse(OrchestratorRecoveryPolicy.permitsPreparation(.retryActionOnce))
        XCTAssertFalse(OrchestratorRecoveryPolicy.permitsPreparation(.scrollIntoViewAndRetry(target: "Save")))
        XCTAssertFalse(OrchestratorRecoveryPolicy.permitsPreparation(.none))
    }

    func testLocalSelfHealerBoundedRetries() async {
        let metrics = SWMLiteMetrics(persistURL: nil)
        let taskID = UUID()
        metrics.beginTask(taskID: taskID, command: "heal", swmEnabled: true)

        let healer = LocalSelfHealer(maxAttempts: 2, metrics: metrics)
        var calls = 0
        let outcome = await healer.attempt(strategy: .refocusApp(name: "Notes", pid: nil)) { _ in
            calls += 1
            return calls == 2
        }

        XCTAssertTrue(outcome.attempted)
        XCTAssertTrue(outcome.succeeded)
        XCTAssertEqual(outcome.attempts, 2)
        XCTAssertEqual(metrics.currentTaskSnapshot()?.localSelfHealsAttempted, 2)
        XCTAssertEqual(metrics.currentTaskSnapshot()?.localSelfHealsSucceeded, 1)

        let noOp = await healer.attempt(strategy: .none) { _ in true }
        XCTAssertFalse(noOp.attempted)
    }

    // MARK: - 3. SkillComposer Parameterized Matching & Replay

    func testSkillComposerPatternExtractionAndWorldGraphPruning() {
        let graph = WorldStateGraph(maxAgeSeconds: 60.0, nowProvider: { 100.0 })
        graph.observe(snapshot: makeSnapshot(appName: "Slack", bundleID: "com.tinyspeck.slackmacgap", pid: 7001, windowTitle: "General"))

        let composer = SkillComposer(metrics: SWMLiteMetrics(persistURL: nil), includeDefaults: true)

        // Because Slack is already frontmost & fresh in WorldStateGraph, the leading `open_app Slack` step is pruned.
        let match = composer.match(command: "open Slack and search for Q3 budget", worldState: graph.snapshot())
        XCTAssertNotNil(match)
        XCTAssertEqual(match?.bindings["app"], "Slack")
        XCTAssertEqual(match?.bindings["query"], "Q3 budget")
        XCTAssertEqual(match?.skippedRedundantSteps, 1)
        XCTAssertEqual(match?.steps.map(\.op), ["hotkey", "type_text", "key"])
        XCTAssertEqual(match?.steps[1].text, "Q3 budget")
    }

    func testSkillComposerReplayWithLocalSelfHeal() async {
        let metrics = SWMLiteMetrics(persistURL: nil)
        let taskID = UUID()
        metrics.beginTask(taskID: taskID, command: "replay skill", swmEnabled: true)

        let graph = WorldStateGraph(maxAgeSeconds: 60.0, nowProvider: { 100.0 })
        let composer = SkillComposer(metrics: metrics, includeDefaults: false)
        composer.register(ComposedSkill(
            id: "test.go_and_click",
            name: "Go and Click",
            triggerPattern: "go to {url} and click {target}",
            slots: ["url", "target"],
            steps: [
                ParameterizedStep(op: "open_url", urlTemplate: "$url"),
                ParameterizedStep(op: "press", targetTemplate: "$target")
            ]
        ))

        let match = composer.match(command: "go to https://example.com and click Sign In", worldState: graph.snapshot())
        XCTAssertNotNil(match)

        let before = ScreenDigest(makeSnapshot(windowTitle: "Blank", elements: []))
        let afterNav = ScreenDigest(makeSnapshot(windowTitle: "Example", elements: [makeNode(id: 1, role: "AXButton", title: "Sign In")]))
        let afterClick = ScreenDigest(makeSnapshot(windowTitle: "Login Form", elements: [makeNode(id: 2, role: "AXTextField", title: "Email", isFocused: true)]))

        var clickAttempt = 0
        let report = await composer.execute(
            match: match!,
            graph: graph,
            executeStep: { step in
                if step.op == "open_url" {
                    return SkillStepObservation(ok: true, before: before, after: afterNav, pageURLAfter: "https://example.com")
                }
                clickAttempt += 1
                if clickAttempt == 1 {
                    // An unverified action must not be repeated.
                    return SkillStepObservation(ok: true, before: afterNav, after: afterNav)
                }
                return SkillStepObservation(ok: true, before: afterNav, after: afterClick)
            }
        )

        XCTAssertFalse(report.completedAll)
        XCTAssertEqual(report.stepsAttempted, 2)
        XCTAssertEqual(report.stepsSucceeded, 1)
        XCTAssertEqual(clickAttempt, 1)
        XCTAssertEqual(report.healedSteps, 0)
    }

    func testComposerStopsAfterUncertainReturn() async {
        let composer = SkillComposer(metrics: SWMLiteMetrics(persistURL: nil), includeDefaults: false)
        composer.register(ComposedSkill(id: "return-test", name: "Return test", triggerPattern: "submit {query}", slots: ["query"], steps: [ParameterizedStep(op: "key", key: "return"), ParameterizedStep(op: "type_text", textTemplate: "$query")]))
        let match = composer.match(command: "submit report")!
        var operations: [String] = []
        let report = await composer.execute(match: match, graph: WorldStateGraph(), executeStep: { step in
            operations.append(step.op)
            return SkillStepObservation(ok: false)
        })
        XCTAssertFalse(report.completedAll)
        XCTAssertEqual(operations, ["key"])
    }

    func testComposerStopsBeforeUnmetPrecondition() async {
        let graph = WorldStateGraph(maxAgeSeconds: 60, nowProvider: { 100 })
        graph.observe(snapshot: makeSnapshot(appName: "Slack", bundleID: "slack", pid: 7001, windowTitle: "General"))
        let composer = SkillComposer(metrics: SWMLiteMetrics(persistURL: nil), includeDefaults: false)
        composer.register(ComposedSkill(id: "precondition", name: "Precondition", triggerPattern: "submit {query}", slots: ["query"], requiredApp: "Notes", steps: [ParameterizedStep(op: "key", key: "return")]))
        let match = composer.match(command: "submit report")!
        var calls = 0
        let report = await composer.execute(match: match, graph: graph, executeStep: { _ in
            calls += 1
            return SkillStepObservation(ok: true)
        })
        XCTAssertFalse(report.completedAll)
        XCTAssertEqual(calls, 0)
        XCTAssertTrue(report.failureReason?.contains("precondition") == true)
    }

    // MARK: - 4. Zero-Overhead Parity When SWMLiteConfig.isEnabled == false

    func testZeroOverheadParityWhenDisabled() {
        SWMLiteConfig.setTestOverride(false)
        XCTAssertFalse(SWMLiteConfig.isEnabled)

        let graph = WorldStateGraph(maxAgeSeconds: 60.0, nowProvider: { 100.0 })
        let beforeSnap = makeSnapshot(pid: 8001, windowTitle: "Doc", elements: [makeNode(id: 1, role: "AXButton", title: "A")])
        let afterSnap = makeSnapshot(pid: 8001, windowTitle: "Doc", elements: [makeNode(id: 2, role: "AXButton", title: "B")])
        let diff = ScreenChange.between(ScreenDigest(beforeSnap), ScreenDigest(afterSnap))

        // ScreenChange.notifyWorldGraph must be a strict no-op when SWM-Lite is disabled.
        ScreenChange.notifyWorldGraph(diff, in: ScreenDigest(afterSnap), graph: graph)
        XCTAssertNil(graph.snapshot().frontmostApp)
        XCTAssertTrue(graph.snapshot().freshAffordances.isEmpty)

        // Metrics collector must aggregate Baseline vs SWM-Lite cleanly for A/B comparison.
        let metrics = SWMLiteMetrics(persistURL: nil)
        let baselineID = UUID()
        metrics.beginTask(taskID: baselineID, command: "task 1", swmEnabled: false)
        // When telemetry env var is off and swmEnabled is false, beginTask is a no-op (0 overhead).
        if !SWMLiteConfig.isTelemetryEnabled {
            XCTAssertNil(metrics.currentTaskSnapshot())
        }

        let swmID = UUID()
        metrics.beginTask(taskID: swmID, command: "task 1", swmEnabled: true)
        metrics.recordTurn(hasImage: true)
        metrics.recordUsage(inputTokens: 1200, cachedReadTokens: 800, outputTokens: 150, estimatedUSD: 0.004)
        metrics.recordContractEvaluation(passed: true)
        let finished = metrics.finishTask(taskID: swmID, succeeded: true)
        XCTAssertNotNil(finished)

        let summary = metrics.abSummary()
        XCTAssertEqual(summary.swmLite.taskCount, 1)
        XCTAssertEqual(summary.swmLite.avgTurns, 1.0)
        XCTAssertEqual(summary.swmLite.avgVLMCalls, 1.0)
        XCTAssertEqual(summary.swmLite.contractHitRate, 1.0)
    }
}

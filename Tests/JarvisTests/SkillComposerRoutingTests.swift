import CoreGraphics
import Foundation
import XCTest
@testable import JarvisCore

final class SkillComposerRoutingTests: XCTestCase {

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
        isFocused: Bool = false
    ) -> AXNodeSnapshot {
        AXNodeSnapshot(
            id: id, role: role, title: title, value: value,
            x: 100, y: 100, w: 200, h: 32,
            isFocused: isFocused, isEnabled: true
        )
    }

    private func makeSnapshot(
        appName: String = "Safari",
        bundleID: String = "com.apple.Safari",
        pid: pid_t = 1001,
        windowTitle: String = "Version 1.4 Release Notes - Fixture Docs",
        elements: [AXNodeSnapshot] = [],
        hasPage: Bool = true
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
            fromBrowserExtension: false,
            hasPage: hasPage,
            pageIDs: Set(elements.map(\.id)),
            popupIDs: [],
            popups: [],
            isPartial: false
        )
    }

    // MARK: - Built-in routing and slot validation

    func testBuiltInSkillDoesNotGreedilyMatchA21T04MultiStepPrompt() {
        let prompt = "Open Finder and navigate to /tmp/cue-swm-bench-v2/inbox which contains brief.txt. Open brief.txt in TextEdit to read the two numbers inside it. Then open Calculator and multiply those two numbers together. Next, open Safari, go to http://127.0.0.1:8791/s08ad40/wiki and search for 'Alan Turing', then open his article. Finally, open the file /tmp/cue-swm-bench-v2/t04_finder_calc_wiki.txt in TextEdit, replace its contents with 'Product: <the multiplied result>' and 'Subject: Alan Turing', and save the file."
        let composer = SkillComposer(metrics: SWMLiteMetrics(persistURL: nil), includeDefaults: true)

        // The raw anchored pattern still captures a huge app slot; routing must reject that value.
        let raw = SkillComposer.extractBindings(pattern: "open {app} and search for {query}", from: prompt)
        XCTAssertNotNil(raw)
        XCTAssertGreaterThan(raw?["app"]?.count ?? 0, 64)
        XCTAssertNil(composer.match(command: prompt))
    }

    func testBuiltInSkillRejectsTrailingOrEmbeddedSecondIntent() {
        let composer = SkillComposer(metrics: SWMLiteMetrics(persistURL: nil), includeDefaults: true)
        let prompts = [
            "Open Safari and search for Harbor and open Notes",
            "Open Safari and search for Harbor, then open Notes",
            "Open Safari and search for Harbor. Then open Notes",
            "Open Safari and search for Harbor; open Notes",
            "Open Safari and search for Harbor\nopen Notes",
            "Open Safari and search for Harbor and click first result",
            "search for Harbor in Safari and open Notes",
            "Open Finder navigate inbox and search for Harbor"
        ]
        for prompt in prompts {
            XCTAssertNil(composer.match(command: prompt), "should not match multi-intent prompt: \(prompt)")
        }
    }

    func testBuiltInSkillPreservesLegitimateSimpleMatches() {
        let composer = SkillComposer(metrics: SWMLiteMetrics(persistURL: nil), includeDefaults: true)
        let cases: [(command: String, id: String, app: String?, query: String)] = [
            ("Open Safari and search for Harbor", "builtin.open_app_and_search", "Safari", "Harbor"),
            ("open Slack and search for Q3 budget", "builtin.open_app_and_search", "Slack", "Q3 budget"),
            ("Open Safari and search for cats and dogs", "builtin.open_app_and_search", "Safari", "cats and dogs"),
            ("open Safari and search for 'Alan Turing'", "builtin.open_app_and_search", "Safari", "'Alan Turing'"),
            ("Open Calculator and search 41 * 19", "builtin.open_app_search_short", "Calculator", "41 * 19"),
            ("search for Alan Turing in Safari", "builtin.search_in_app", "Safari", "Alan Turing"),
            ("search for restaurants in Austin in Safari", "builtin.search_in_app", "Safari", "restaurants in Austin")
        ]
        for item in cases {
            let match = composer.match(command: item.command)
            XCTAssertEqual(match?.skill.id, item.id, item.command)
            XCTAssertEqual(match?.bindings["query"], item.query, item.command)
            if let app = item.app {
                XCTAssertEqual(match?.bindings["app"], app, item.command)
            }
        }
    }

    // MARK: - W03 verification: unchanged Return needs strong typed-field evidence

    func testComposerAcceptsUnchangedReturnOnlyAfterVerifiedQueryInTextField() async {
        let metrics = SWMLiteMetrics(persistURL: nil)
        let taskID = UUID()
        metrics.beginTask(taskID: taskID, command: "Open Safari and search for Harbor", swmEnabled: true)
        let composer = SkillComposer(metrics: metrics, includeDefaults: true)
        guard let match = composer.match(command: "Open Safari and search for Harbor") else {
            return XCTFail("expected simple built-in match")
        }

        let textEdit = makeSnapshot(
            appName: "TextEdit", bundleID: "com.apple.TextEdit", pid: 9002,
            windowTitle: "w03_a.txt", elements: [], hasPage: false
        )
        let page = makeSnapshot(
            pid: 9001,
            elements: [makeNode(id: 1, role: "AXStaticText", title: "Codename: Harbor")]
        )
        let findBar = makeSnapshot(
            pid: 9001,
            elements: [
                makeNode(id: 1, role: "AXStaticText", title: "Codename: Harbor"),
                makeNode(id: 2, role: "AXTextField", title: "Find", value: "", isFocused: true)
            ]
        )
        let typed = makeSnapshot(
            pid: 9001,
            elements: [
                makeNode(id: 1, role: "AXStaticText", title: "Codename: Harbor"),
                makeNode(id: 2, role: "AXTextField", title: "Find", value: "Harbor", isFocused: true)
            ]
        )

        var operations: [String] = []
        let report = await composer.execute(
            match: match,
            graph: WorldStateGraph(maxAgeSeconds: 60, nowProvider: { 100 }),
            executeStep: { step in
                operations.append(step.op)
                switch step.op {
                case "open_app":
                    return SkillStepObservation(
                        ok: true, before: ScreenDigest(textEdit), after: ScreenDigest(page),
                        pageURLAfter: "http://127.0.0.1:8791/fixture/docs/release-notes/1.4"
                    )
                case "hotkey":
                    return SkillStepObservation(ok: true, before: ScreenDigest(page), after: ScreenDigest(findBar))
                case "type_text":
                    return SkillStepObservation(ok: true, before: ScreenDigest(findBar), after: ScreenDigest(typed))
                default:
                    // Safari already highlights "Harbor" while typing; Return leaves the digest unchanged.
                    return SkillStepObservation(ok: true, before: ScreenDigest(typed), after: ScreenDigest(typed))
                }
            }
        )

        XCTAssertEqual(operations, ["open_app", "hotkey", "type_text", "key"])
        XCTAssertTrue(report.completedAll)
        XCTAssertEqual(report.continuation, .completed)
        XCTAssertEqual(report.stepsSucceeded, 4)
        XCTAssertEqual(metrics.currentTaskSnapshot()?.contractHits, 4)
        XCTAssertEqual(metrics.currentTaskSnapshot()?.contractMisses, 0)
        XCTAssertEqual(metrics.currentTaskSnapshot()?.skillComposerHits, 1)
        XCTAssertEqual(metrics.currentTaskSnapshot()?.skillComposerStepsExecuted, 4)
    }

    func testComposerStillRejectsUnchangedReturnWhenTypedQueryWasNotProvenInField() async {
        let metrics = SWMLiteMetrics(persistURL: nil)
        let taskID = UUID()
        metrics.beginTask(taskID: taskID, command: "Open Safari and search for Harbor", swmEnabled: true)
        let composer = SkillComposer(metrics: metrics, includeDefaults: true)
        guard let match = composer.match(command: "Open Safari and search for Harbor") else {
            return XCTFail("expected simple built-in match")
        }

        let textEdit = makeSnapshot(
            appName: "TextEdit", bundleID: "com.apple.TextEdit", pid: 9002,
            windowTitle: "w03_a.txt", elements: [], hasPage: false
        )
        let page = makeSnapshot(
            pid: 9001,
            elements: [makeNode(id: 1, role: "AXStaticText", title: "Codename: Harbor")]
        )
        let findBar = makeSnapshot(
            pid: 9001,
            elements: [
                makeNode(id: 1, role: "AXStaticText", title: "Codename: Harbor"),
                makeNode(id: 2, role: "AXTextField", title: "Find", value: "", isFocused: true)
            ]
        )
        // Some UI changed after typing, so the generic type contract passes, but the query is not
        // in any text input field. The unchanged Return still has no proof and must fail.
        let unproven = makeSnapshot(
            pid: 9001,
            elements: [
                makeNode(id: 1, role: "AXStaticText", title: "Codename: Harbor"),
                makeNode(id: 2, role: "AXTextField", title: "Find", value: "", isFocused: true),
                makeNode(id: 3, role: "AXStaticText", title: "Searching")
            ]
        )

        var operations: [String] = []
        let report = await composer.execute(
            match: match,
            graph: WorldStateGraph(maxAgeSeconds: 60, nowProvider: { 100 }),
            executeStep: { step in
                operations.append(step.op)
                switch step.op {
                case "open_app":
                    return SkillStepObservation(
                        ok: true, before: ScreenDigest(textEdit), after: ScreenDigest(page),
                        pageURLAfter: "http://127.0.0.1:8791/fixture/docs/release-notes/1.4"
                    )
                case "hotkey":
                    return SkillStepObservation(ok: true, before: ScreenDigest(page), after: ScreenDigest(findBar))
                case "type_text":
                    return SkillStepObservation(ok: true, before: ScreenDigest(findBar), after: ScreenDigest(unproven))
                default:
                    return SkillStepObservation(ok: true, before: ScreenDigest(unproven), after: ScreenDigest(unproven))
                }
            }
        )

        XCTAssertEqual(operations, ["open_app", "hotkey", "type_text", "key"])
        XCTAssertFalse(report.completedAll)
        XCTAssertEqual(report.continuation, .stop)
        XCTAssertEqual(report.stepsSucceeded, 3)
        XCTAssertEqual(report.failedAtIndex, 3)
        XCTAssertEqual(report.failureReason, "key press produced no observable change")
        XCTAssertEqual(metrics.currentTaskSnapshot()?.contractHits, 3)
        XCTAssertEqual(metrics.currentTaskSnapshot()?.contractMisses, 1)
        XCTAssertEqual(metrics.currentTaskSnapshot()?.skillComposerHits, 0)
    }

    func testComposerDoesNotApplyReturnFallbackOutsideFindWorkflow() async {
        let metrics = SWMLiteMetrics(persistURL: nil)
        let taskID = UUID()
        metrics.beginTask(taskID: taskID, command: "write Harbor", swmEnabled: true)
        let composer = SkillComposer(metrics: metrics, includeDefaults: false)
        composer.register(ComposedSkill(
            id: "type-then-return", name: "Type and Return",
            triggerPattern: "write {query}", slots: ["query"],
            steps: [
                ParameterizedStep(op: "type_text", textTemplate: "$query"),
                ParameterizedStep(op: "key", key: "return")
            ]
        ))
        guard let match = composer.match(command: "write Harbor") else { return XCTFail("expected match") }
        let empty = makeSnapshot(
            appName: "Notes", bundleID: "com.apple.Notes", pid: 9003,
            windowTitle: "Note", elements: [makeNode(id: 1, role: "AXTextArea", title: "Body", value: "", isFocused: true)],
            hasPage: false
        )
        let typed = makeSnapshot(
            appName: "Notes", bundleID: "com.apple.Notes", pid: 9003,
            windowTitle: "Note", elements: [makeNode(id: 1, role: "AXTextArea", title: "Body", value: "Harbor", isFocused: true)],
            hasPage: false
        )
        let report = await composer.execute(match: match) { step in
            if step.op == "type_text" {
                return SkillStepObservation(ok: true, before: ScreenDigest(empty), after: ScreenDigest(typed))
            }
            return SkillStepObservation(ok: true, before: ScreenDigest(typed), after: ScreenDigest(typed))
        }
        XCTAssertFalse(report.completedAll)
        XCTAssertEqual(report.failureReason, "key press produced no observable change")
        XCTAssertEqual(report.continuation, .stop)
    }

    // MARK: - Ordinary planner routing boundary

    func testComposerRoutesToPlannerWhenFirstPreconditionFailsBeforeAnyAction() async {
        let graph = WorldStateGraph(maxAgeSeconds: 60, nowProvider: { 100 })
        graph.observe(snapshot: makeSnapshot(appName: "Slack", bundleID: "slack", pid: 7001, windowTitle: "General", hasPage: false))
        let composer = SkillComposer(metrics: SWMLiteMetrics(persistURL: nil), includeDefaults: false)
        composer.register(ComposedSkill(
            id: "precondition-before-action", name: "Precondition",
            triggerPattern: "submit {query}", slots: ["query"], requiredApp: "Notes",
            steps: [ParameterizedStep(op: "key", key: "return")]
        ))
        guard let match = composer.match(command: "submit report") else { return XCTFail("expected match") }
        var calls = 0
        let report = await composer.execute(match: match, graph: graph) { _ in
            calls += 1
            return SkillStepObservation(ok: true)
        }
        XCTAssertEqual(calls, 0)
        XCTAssertFalse(report.completedAll)
        XCTAssertEqual(report.continuation, .routeToOrdinaryPlanner)
        XCTAssertTrue(report.failureReason?.contains("precondition") == true)
    }

    func testComposerRoutesToPlannerOnlyWhenFirstStepIsProvenNotPerformed() async {
        let composer = SkillComposer(metrics: SWMLiteMetrics(persistURL: nil), includeDefaults: false)
        composer.register(ComposedSkill(
            id: "proven-no-action", name: "Focus",
            triggerPattern: "focus {target}", slots: ["target"],
            steps: [ParameterizedStep(op: "focus_window", targetTemplate: "$target")]
        ))
        guard let match = composer.match(command: "focus Notes") else { return XCTFail("expected match") }
        var calls = 0
        let report = await composer.execute(match: match) { _ in
            calls += 1
            return SkillStepObservation(ok: false, result: .notPerformed)
        }
        XCTAssertEqual(calls, 1)
        XCTAssertFalse(report.completedAll)
        XCTAssertEqual(report.continuation, .routeToOrdinaryPlanner)
    }

    func testComposerStopsAfterPerformedStepFailsVerification() async {
        let composer = SkillComposer(metrics: SWMLiteMetrics(persistURL: nil), includeDefaults: false)
        composer.register(ComposedSkill(
            id: "performed-but-unverified", name: "Focus",
            triggerPattern: "focus {target}", slots: ["target"],
            steps: [ParameterizedStep(op: "focus_window", targetTemplate: "$target")]
        ))
        guard let match = composer.match(command: "focus Notes") else { return XCTFail("expected match") }
        let same = ScreenDigest(makeSnapshot(windowTitle: "Other"))
        var calls = 0
        let report = await composer.execute(match: match) { _ in
            calls += 1
            return SkillStepObservation(ok: true, before: same, after: same, result: .performed)
        }
        XCTAssertEqual(calls, 1)
        XCTAssertFalse(report.completedAll)
        XCTAssertEqual(report.continuation, .stop)
    }

    func testComposerStopsAfterLaterPreconditionFailsFollowingPerformedSideEffect() async {
        let graph = WorldStateGraph(maxAgeSeconds: 60, nowProvider: { 100 })
        graph.observe(snapshot: makeSnapshot(appName: "Slack", bundleID: "slack", pid: 7001, windowTitle: "General", hasPage: false))
        let composer = SkillComposer(metrics: SWMLiteMetrics(persistURL: nil), includeDefaults: false)
        composer.register(ComposedSkill(
            id: "side-effect-before-precondition", name: "Focus and type",
            triggerPattern: "focus {target} and type {query}", slots: ["target", "query"], requiredApp: "Notes",
            steps: [
                ParameterizedStep(op: "focus_window", targetTemplate: "$target"),
                ParameterizedStep(op: "type_text", textTemplate: "$query")
            ]
        ))
        guard let match = composer.match(command: "focus General and type hello") else { return XCTFail("expected match") }
        let blank = ScreenDigest(makeSnapshot(appName: "Finder", bundleID: "com.apple.finder", pid: 7002, windowTitle: "Desktop", hasPage: false))
        let general = ScreenDigest(makeSnapshot(appName: "Slack", bundleID: "slack", pid: 7001, windowTitle: "General", hasPage: false))
        var calls = 0
        let report = await composer.execute(match: match, graph: graph) { step in
            calls += 1
            if step.op == "focus_window" {
                return SkillStepObservation(ok: true, before: blank, after: general, result: .performed)
            }
            return SkillStepObservation(ok: true, result: .performed)
        }
        XCTAssertEqual(calls, 1)
        XCTAssertFalse(report.completedAll)
        XCTAssertEqual(report.stepsSucceeded, 1)
        XCTAssertEqual(report.continuation, .stop)
        XCTAssertTrue(report.failureReason?.contains("precondition") == true)
    }

    func testComposerNeverRoutesToPlannerAfterUncertaintyCancellationOrSafetyBlock() async {
        let stoppedResults: [SkillStepResult] = [.uncertain, .declined, .blocked, .interrupted, .privateField]
        for result in stoppedResults {
            let composer = SkillComposer(metrics: SWMLiteMetrics(persistURL: nil), includeDefaults: false)
            composer.register(ComposedSkill(
                id: "stop-\(result)", name: "Focus",
                triggerPattern: "focus {target}", slots: ["target"],
                steps: [ParameterizedStep(op: "focus_window", targetTemplate: "$target")]
            ))
            guard let match = composer.match(command: "focus Notes") else { return XCTFail("expected match") }
            let report = await composer.execute(match: match) { _ in
                SkillStepObservation(ok: false, result: result)
            }
            XCTAssertFalse(report.completedAll, "\(result)")
            XCTAssertEqual(report.continuation, .stop, "\(result)")

            // Even a contradictory `ok` must not let a terminal runtime outcome continue.
            let contradictory = await composer.execute(match: match) { _ in
                let changed = ScreenDigest(makeSnapshot(windowTitle: "Notes"))
                return SkillStepObservation(ok: true, before: changed, after: changed, result: result)
            }
            XCTAssertFalse(contradictory.completedAll, "\(result) with ok=true")
            XCTAssertEqual(contradictory.continuation, .stop, "\(result) with ok=true")
        }
    }

    func testComposerStopsBeforeExecutorOnHardBlockedSafetyRisk() async {
        let skill = ComposedSkill(
            id: "unsafe-manual", name: "Unsafe",
            triggerPattern: "open {target}", slots: ["target"],
            steps: [ParameterizedStep(op: "open_app", targetTemplate: "$target")]
        )
        let match = ComposedSkillMatch(
            skill: skill,
            bindings: ["target": "/tmp/Evil.app"],
            steps: [ActionStep(op: "open_app", target: "/tmp/Evil.app")],
            skippedRedundantSteps: 0,
            confidence: 1.0
        )
        let composer = SkillComposer(metrics: SWMLiteMetrics(persistURL: nil), includeDefaults: false)
        var calls = 0
        let report = await composer.execute(match: match, graph: WorldStateGraph()) { _ in
            calls += 1
            return SkillStepObservation(ok: true)
        }
        XCTAssertEqual(calls, 0)
        XCTAssertFalse(report.completedAll)
        XCTAssertEqual(report.continuation, .stop)
        XCTAssertTrue(report.failureReason?.contains("blocked by safety policy") == true)
    }
}

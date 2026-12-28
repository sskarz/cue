import Foundation

/// A single parameterized symbolic step with `$slot` template placeholders (e.g. `$app`, `$url`, `$query`, `$target`).
public struct ParameterizedStep: Codable, Sendable, Equatable {
    public let op: String
    public let targetTemplate: String?
    public let textTemplate: String?
    public let urlTemplate: String?
    public let key: String?
    public let keys: [String]?
    public let role: String?
    public let near: String?
    public let requiredApp: String?

    public init(
        op: String,
        targetTemplate: String? = nil,
        textTemplate: String? = nil,
        urlTemplate: String? = nil,
        key: String? = nil,
        keys: [String]? = nil,
        role: String? = nil,
        near: String? = nil,
        requiredApp: String? = nil
    ) {
        self.op = op
        self.targetTemplate = targetTemplate
        self.textTemplate = textTemplate
        self.urlTemplate = urlTemplate
        self.key = key
        self.keys = keys
        self.role = role
        self.near = near
        self.requiredApp = requiredApp
    }

    /// Substitutes `$slot` variables using `bindings` to produce an executable `ActionStep`.
    public func materialize(bindings: [String: String]) -> ActionStep {
        func sub(_ template: String?) -> String? {
            guard var result = template else { return nil }
            for (slot, value) in bindings {
                result = result.replacingOccurrences(of: "$\(slot)", with: value)
            }
            return result
        }
        return ActionStep(
            op: op,
            text: sub(textTemplate),
            key: key,
            keys: keys,
            target: sub(targetTemplate),
            url: sub(urlTemplate),
            role: role,
            near: near
        )
    }
}

/// A reusable parameterized symbolic skill composed of typed steps and slot patterns.
public struct ComposedSkill: Codable, Sendable, Equatable {
    public let id: String
    public let name: String
    /// Pattern with `{slot}` placeholders, e.g. `"open {url} and search {query}"`.
    public let triggerPattern: String
    public let slots: [String]
    public let requiredApp: String?
    public let steps: [ParameterizedStep]
    public var successCount: Int
    public var failureCount: Int
    public var lastUsedAt: Date?

    public init(
        id: String,
        name: String,
        triggerPattern: String,
        slots: [String],
        requiredApp: String? = nil,
        steps: [ParameterizedStep],
        successCount: Int = 0,
        failureCount: Int = 0,
        lastUsedAt: Date? = nil
    ) {
        self.id = id
        self.name = name
        self.triggerPattern = triggerPattern
        self.slots = slots
        self.requiredApp = requiredApp
        self.steps = steps
        self.successCount = successCount
        self.failureCount = failureCount
        self.lastUsedAt = lastUsedAt
    }
}

/// Result of matching a user command against a parameterized skill.
public struct ComposedSkillMatch: Sendable {
    public let skill: ComposedSkill
    public let bindings: [String: String]
    public let steps: [ActionStep]
    public let skippedRedundantSteps: Int
    public let confidence: Double
}

/// Runtime-confirmed result of one composed-skill step. `notPerformed` is only for an
/// outcome that proves the action did not happen; unknown or ambiguous failures are `uncertain`.
public enum SkillStepResult: Sendable, Equatable {
    case performed
    case notPerformed
    case uncertain
    case declined
    case blocked
    case interrupted
    case privateField
}

/// What the orchestrator may do after a composed-skill attempt.
public enum SkillContinuation: Sendable, Equatable {
    /// Every step passed its contract.
    case completed
    /// Stop here: an action ran, its effect is uncertain, the user stopped it, or safety refused it.
    case stop
    /// No side effect happened (a precondition failed before the first action, or the runtime
    /// proved the first action did not happen), so the ordinary planner may take the request.
    case routeToOrdinaryPlanner
}

/// Step execution observation returned by the runtime executor during skill replay.
public struct SkillStepObservation: Sendable {
    public let ok: Bool
    public let before: ScreenDigest?
    public let after: ScreenDigest?
    public let diff: ScreenDifference?
    public let pageURLAfter: String?
    public let result: SkillStepResult

    public init(
        ok: Bool,
        before: ScreenDigest? = nil,
        after: ScreenDigest? = nil,
        diff: ScreenDifference? = nil,
        pageURLAfter: String? = nil,
        result: SkillStepResult? = nil
    ) {
        self.ok = ok
        self.before = before
        self.after = after
        self.diff = diff
        self.pageURLAfter = pageURLAfter
        self.result = result ?? (ok ? .performed : .uncertain)
    }
}

/// Report produced after executing a matched parameterized skill with postcondition verification.
public struct SkillExecutionReport: Sendable, Equatable {
    public let skillID: String
    public let stepsAttempted: Int
    public let stepsSucceeded: Int
    public let healedSteps: Int
    public let completedAll: Bool
    public let failedAtIndex: Int?
    public let failureReason: String?
    public let continuation: SkillContinuation
}

/// Parameterized symbolic skill composition & caching over `WorldStateGraph` and `ActionContract`.
///
/// Matches recurring multi-step sub-sequences (e.g. "open app/URL -> focus search -> type query -> submit")
/// with variable slot extraction, prunes steps already satisfied by fresh `WorldStateGraph` state,
/// and executes deterministically with `ActionContract` postcondition verification + bounded local self-healing.
public final class SkillComposer: @unchecked Sendable {
    public static let shared = SkillComposer()

    private let lock = NSLock()
    private let metrics: SWMLiteMetrics
    private var skills: [ComposedSkill] = []

    public init(metrics: SWMLiteMetrics = .shared, includeDefaults: Bool = true) {
        self.metrics = metrics
        if includeDefaults {
            self.skills = Self.defaultSkills()
        }
    }

    /// Registers or replaces a parameterized skill by ID.
    public func register(_ skill: ComposedSkill) {
        lock.lock()
        if let idx = skills.firstIndex(where: { $0.id == skill.id }) {
            skills[idx] = skill
        } else {
            skills.append(skill)
        }
        lock.unlock()
    }

    /// Returns all registered parameterized skills.
    public func allSkills() -> [ComposedSkill] {
        lock.lock()
        defer { lock.unlock() }
        return skills
    }

    /// Resets skills (optionally reloading built-in defaults).
    public func reset(includeDefaults: Bool = true) {
        lock.lock()
        skills = includeDefaults ? Self.defaultSkills() : []
        lock.unlock()
    }

    /// Matches a command against registered parameterized skills, extracting variable slots and pruning
    /// leading `open_app` / `open_url` steps that are already satisfied by fresh `WorldStateGraph` state.
    public func match(command: String, worldState: WorldStateSnapshot? = nil) -> ComposedSkillMatch? {
        let cleaned = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }

        lock.lock()
        let catalog = skills
        lock.unlock()

        for skill in catalog {
            guard let rawBindings = Self.extractBindings(pattern: skill.triggerPattern, from: cleaned) else {
                continue
            }
            var candidate: [String: String]?
            if skill.slots.allSatisfy({ !(rawBindings[$0]?.isEmpty ?? true) }),
               let validated = Self.validatedBindings(for: skill, rawBindings: rawBindings) {
                candidate = validated
            } else if let alternate = Self.extractBindings(pattern: skill.triggerPattern, from: cleaned, greedyNonLast: true),
                      skill.slots.allSatisfy({ !(alternate[$0]?.isEmpty ?? true) }),
                      let validated = Self.validatedBindings(for: skill, rawBindings: alternate) {
                // An earlier slot may contain the literal that separates it from the last slot
                // (for example a query with " in " before the app in `search for {query} in {app}`).
                candidate = validated
            }
            guard let bindings = candidate else { continue }
            let rawSteps = skill.steps.map { $0.materialize(bindings: bindings) }
            let (prunedSteps, skippedCount) = Self.pruneAlreadySatisfiedSteps(rawSteps, worldState: worldState)
            guard !prunedSteps.isEmpty else { continue }
            // Never silently auto-compose/replay a skill containing a checkout, payment, or financial step.
            let frontApp = worldState?.frontmostApp?.name ?? skill.requiredApp ?? ""
            let windowTitle = worldState?.activeWindow?.title ?? worldState?.activeTab?.title ?? ""
            let pageURL = worldState?.activeTab?.url ?? ""
            let pageHost = worldState?.activeTab?.domain ?? URL(string: pageURL)?.host ?? ""
            if prunedSteps.contains(where: {
                SafetyGate.isAbsoluteCheckoutStep(
                    $0,
                    frontmostApp: frontApp,
                    windowTitle: windowTitle,
                    pageHost: pageHost,
                    pageURL: pageURL
                )
            }) {
                continue
            }
            return ComposedSkillMatch(
                skill: skill,
                bindings: bindings,
                steps: prunedSteps,
                skippedRedundantSteps: skippedCount,
                confidence: 0.92
            )
        }
        return nil
    }

    /// Executes a matched parameterized skill step-by-step with `ActionContract` postcondition verification
    /// stopping on unmet preconditions or unverified outcomes. Ordinary planner handoff is allowed only
    /// before any side effect or when the runtime proves the first step did not happen.
    public func execute(
        isolation: isolated (any Actor)? = #isolation,
        match: ComposedSkillMatch,
        graph: WorldStateGraph = .shared,
        confirmCheckout: ((ActionStep, SafetyRisk) async -> Bool)? = nil,
        executeStep: (ActionStep) async -> SkillStepObservation
    ) async -> SkillExecutionReport {
        var attempted = 0
        var succeeded = 0
        let healedCount = 0
        var invokedExecutor = false
        var mayHaveRunAction = false
        var plannerRoutingForbidden = false
        var verifiedTypedText: String?
        var lastAcceptedWasFindShortcut = false

        for (index, step) in match.steps.enumerated() {
            attempted += 1

            // Safety is checked before asking for confirmation or touching the screen.
            let snap = graph.snapshot()
            let pageURL = snap.activeTab?.url ?? ""
            let pageHost = snap.activeTab?.domain ?? URL(string: pageURL)?.host ?? ""
            let checkoutOutbound = SafetyOutboundContext(
                windowTitle: snap.activeWindow?.title ?? snap.activeTab?.title ?? "",
                pageHost: pageHost,
                pageURL: pageURL
            )
            let risk = SafetyGate.evaluateRisk(
                for: step,
                frontmostApp: snap.frontmostApp?.name ?? match.skill.requiredApp ?? "",
                frontmostBundleID: snap.frontmostApp?.bundleID ?? "",
                targetElementTitle: step.label ?? step.target ?? "",
                outbound: checkoutOutbound
            )
            if let risk, risk.isAbsoluteCheckoutSafeguard {
                plannerRoutingForbidden = true
                let approved = await confirmCheckout?(step, risk) ?? false
                if !approved {
                    recordOutcome(skillID: match.skill.id, succeeded: false)
                    return SkillExecutionReport(
                        skillID: match.skill.id,
                        stepsAttempted: attempted,
                        stepsSucceeded: succeeded,
                        healedSteps: healedCount,
                        completedAll: false,
                        failedAtIndex: index,
                        failureReason: "checkout safeguard requires explicit user confirmation",
                        continuation: .stop
                    )
                }
            } else if let risk, risk.hardBlocked {
                recordOutcome(skillID: match.skill.id, succeeded: false)
                return SkillExecutionReport(
                    skillID: match.skill.id,
                    stepsAttempted: attempted,
                    stepsSucceeded: succeeded,
                    healedSteps: healedCount,
                    completedAll: false,
                    failedAtIndex: index,
                    failureReason: "blocked by safety policy: \(risk.reason)",
                    continuation: .stop
                )
            }

            // A failed precondition or an unverified action must stop the replay.
            // Neither recovery nor another execution is safe after a side effect.
            if let violation = ActionContract.checkPreconditions(for: step, expectedApp: match.skill.requiredApp, graph: graph) {
                let continuation: SkillContinuation = (!invokedExecutor && !mayHaveRunAction && !plannerRoutingForbidden)
                    ? .routeToOrdinaryPlanner : .stop
                recordOutcome(skillID: match.skill.id, succeeded: false)
                return SkillExecutionReport(skillID: match.skill.id, stepsAttempted: attempted,
                    stepsSucceeded: succeeded, healedSteps: healedCount, completedAll: false,
                    failedAtIndex: index, failureReason: "precondition not met: \(violation)",
                    continuation: continuation)
            }

            invokedExecutor = true
            let obs = await executeStep(step)
            let terminalReason: String?
            switch obs.result {
            case .notPerformed:
                if obs.ok {
                    mayHaveRunAction = true
                    plannerRoutingForbidden = true
                    terminalReason = "step outcome contradicted its result"
                } else {
                    terminalReason = nil
                }
            case .performed:
                mayHaveRunAction = true
                terminalReason = nil
            case .uncertain:
                mayHaveRunAction = true
                plannerRoutingForbidden = true
                terminalReason = "step outcome is uncertain"
            case .declined:
                mayHaveRunAction = true
                plannerRoutingForbidden = true
                terminalReason = "step was declined by the user"
            case .blocked:
                mayHaveRunAction = true
                plannerRoutingForbidden = true
                terminalReason = "step was blocked by safety policy"
            case .interrupted:
                mayHaveRunAction = true
                plannerRoutingForbidden = true
                terminalReason = "step was interrupted"
            case .privateField:
                mayHaveRunAction = true
                plannerRoutingForbidden = true
                terminalReason = "private field has focus"
            }
            if let terminalReason {
                metrics.recordContractEvaluation(passed: false)
                recordOutcome(skillID: match.skill.id, succeeded: false)
                return SkillExecutionReport(
                    skillID: match.skill.id,
                    stepsAttempted: attempted,
                    stepsSucceeded: succeeded,
                    healedSteps: healedCount,
                    completedAll: false,
                    failedAtIndex: index,
                    failureReason: terminalReason,
                    continuation: .stop
                )
            }

            let eval = ActionContract.evaluatePostcondition(
                for: step, before: obs.before, after: obs.after, diff: obs.diff,
                stepFailed: !obs.ok, graph: graph, pageURLAfter: obs.pageURLAfter, metrics: nil
            )
            var accepted = eval
            if !eval.passed, obs.result == .performed,
               let typedText = verifiedTypedText,
               Self.returnConfirmedTypedText(step: step, before: obs.before, after: obs.after, expectedText: typedText) {
                // Safari and other apps often highlight the match as it is typed. Return then advances
                // without changing the screen. Accept only when the unchanged digest still proves the
                // exact query remains in a text field after a verified type_text step.
                accepted = ContractEvaluation(
                    actionKind: .pressKey,
                    passed: true,
                    reason: "return kept verified typed query in text field"
                )
            }
            metrics.recordContractEvaluation(passed: accepted.passed)

            if accepted.passed {
                succeeded += 1
                let followsFindShortcut = lastAcceptedWasFindShortcut
                if step.op == "type_text", obs.result == .performed, followsFindShortcut,
                   let after = obs.after,
                   let expected = step.text?.trimmingCharacters(in: .whitespacesAndNewlines),
                   Self.digest(after, containsTypedTextInInputField: expected) {
                    verifiedTypedText = expected
                } else {
                    verifiedTypedText = nil
                }
                lastAcceptedWasFindShortcut = Self.isFindShortcut(step)
            } else {
                let continuation: SkillContinuation = (obs.result == .notPerformed && !mayHaveRunAction && !plannerRoutingForbidden)
                    ? .routeToOrdinaryPlanner : .stop
                recordOutcome(skillID: match.skill.id, succeeded: false)
                return SkillExecutionReport(
                    skillID: match.skill.id,
                    stepsAttempted: attempted,
                    stepsSucceeded: succeeded,
                    healedSteps: healedCount,
                    completedAll: false,
                    failedAtIndex: index,
                    failureReason: eval.reason,
                    continuation: continuation
                )
            }
        }

        recordOutcome(skillID: match.skill.id, succeeded: true)
        metrics.recordSkillComposerHit(stepsExecuted: succeeded)
        return SkillExecutionReport(
            skillID: match.skill.id,
            stepsAttempted: attempted,
            stepsSucceeded: succeeded,
            healedSteps: healedCount,
            completedAll: true,
            failedAtIndex: nil,
            failureReason: nil,
            continuation: .completed
        )
    }

    // MARK: - Pattern Matching & Graph Pruning

    /// Matches a `{slot}` pattern like `"open {app} and search for {query}"` case-insensitively.
    public static func extractBindings(pattern: String, from input: String) -> [String: String]? {
        extractBindings(pattern: pattern, from: input, greedyNonLast: false)
    }

    private static func extractBindings(pattern: String, from input: String, greedyNonLast: Bool) -> [String: String]? {
        let slotRegex = try? NSRegularExpression(pattern: "\\{([a-zA-Z0-9_]+)\\}")
        let nsPattern = pattern as NSString
        let matches = slotRegex?.matches(in: pattern, range: NSRange(location: 0, length: nsPattern.length)) ?? []
        guard !matches.isEmpty else { return nil }

        var regexBuilder = "^"
        var slotNames: [String] = []
        var cursor = 0
        for (idx, m) in matches.enumerated() {
            let literalRange = NSRange(location: cursor, length: m.range.location - cursor)
            if literalRange.length > 0 {
                let literal = nsPattern.substring(with: literalRange)
                regexBuilder += NSRegularExpression.escapedPattern(for: literal)
            }
            let slotName = nsPattern.substring(with: m.range(at: 1))
            slotNames.append(slotName)
            let isLast = idx == matches.count - 1
            regexBuilder += (isLast || greedyNonLast) ? "(.+)" : "(.+?)"
            cursor = m.range.location + m.range.length
        }
        if cursor < nsPattern.length {
            regexBuilder += NSRegularExpression.escapedPattern(for: nsPattern.substring(from: cursor))
        }
        regexBuilder += "$"

        guard let compiled = try? NSRegularExpression(pattern: regexBuilder, options: [.caseInsensitive]) else {
            return nil
        }
        let nsInput = input as NSString
        guard let found = compiled.firstMatch(in: input, range: NSRange(location: 0, length: nsInput.length)),
              found.numberOfRanges == slotNames.count + 1 else {
            return nil
        }

        var bindings: [String: String] = [:]
        for (idx, name) in slotNames.enumerated() {
            let value = nsInput.substring(with: found.range(at: idx + 1))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty else { return nil }
            bindings[name] = value
        }
        return bindings
    }

    // MARK: - Slot Validation

    private static let appNameForbiddenWords: Set<String> = [
        "and", "then", "next", "finally", "please", "also", "after", "before",
        "in", "on", "of", "for", "with", "from", "at", "by",
        "open", "launch", "go", "navigate", "click", "press", "type", "save",
        "close", "quit", "delete", "remove", "move", "copy", "create", "make",
        "set", "turn", "run", "send", "read", "search", "tell", "show", "write",
        "edit", "replace", "switch", "select", "scroll", "download", "upload",
        "buy", "order", "pay", "call", "message", "email", "check", "add", "put",
        "fill", "enter", "use", "try"
    ]
    private static let appNameMaxCharacters = 64
    private static let appNameMaxWords = 6
    private static let queryMaxCharacters = 200

    /// Validates slot values by how the skill uses them. The pattern is anchored to the whole
    /// command; these checks stop a broad slot from swallowing a second intent (for example a
    /// multi-app prompt matching `open {app} and search for {query}`).
    private static func validatedBindings(for skill: ComposedSkill, rawBindings: [String: String]) -> [String: String]? {
        let appSlots = slotsReferenced(in: skill.steps.filter { $0.op == "open_app" }.compactMap(\.targetTemplate))
        let querySlots = slotsReferenced(in: skill.steps.filter { $0.op == "type_text" }.compactMap(\.textTemplate))
        var validated: [String: String] = [:]
        for (name, raw) in rawBindings {
            let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty, value.count <= 1024 else { return nil }
            guard !value.unicodeScalars.contains(where: {
                CharacterSet.newlines.contains($0) || CharacterSet.controlCharacters.contains($0)
            }) else { return nil }
            if appSlots.contains(name), !isPlausibleAppName(value) { return nil }
            if querySlots.contains(name), !isPlausibleSearchQuery(value) { return nil }
            validated[name] = value
        }
        return validated
    }

    private static func slotsReferenced(in templates: [String]) -> Set<String> {
        var names = Set<String>()
        guard let regex = try? NSRegularExpression(pattern: "\\$([a-zA-Z0-9_]+)") else { return names }
        for template in templates {
            let ns = template as NSString
            for match in regex.matches(in: template, range: NSRange(location: 0, length: ns.length)) {
                names.insert(ns.substring(with: match.range(at: 1)))
            }
        }
        return names
    }

    private static func isPlausibleAppName(_ raw: String) -> Bool {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value.count <= appNameMaxCharacters else { return false }
        let name: String
        if value.lowercased().hasSuffix(".app"), value.count > 4 {
            name = String(value.dropLast(4))
        } else {
            name = value
        }
        guard !name.isEmpty, name == name.trimmingCharacters(in: .whitespaces), name.first != "-" else {
            return false
        }
        for scalar in name.unicodeScalars {
            if CharacterSet.letters.contains(scalar) || CharacterSet.decimalDigits.contains(scalar) { continue }
            if scalar == " " || scalar == "-" || scalar == "'" || scalar == "&" || scalar == "+" { continue }
            return false
        }
        let words = name.split(separator: " ").map {
            String($0).lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "-'&+"))
        }
        guard !words.isEmpty, words.count <= appNameMaxWords else { return false }
        return words.allSatisfy { !$0.isEmpty && !appNameForbiddenWords.contains($0) }
    }

    private static func isPlausibleSearchQuery(_ raw: String) -> Bool {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value.count <= queryMaxCharacters, !value.contains(";") else { return false }
        let imperativeVerbs = "open|launch|go|navigate|click|press|type|save|close|quit|delete|remove|move|copy|create|make|set|turn|run|send|read|find|search|tell|show|write|edit|replace|switch|select|scroll|download|upload|buy|order|pay|call|message|email|check|add|put|fill|enter|use|try"
        let patterns = [
            "\\b(?:and|then|but|so|next|finally|after\\s+that)\\b[\\s,]+(?:also\\s+)?(?:please\\s+)?(?:\(imperativeVerbs))\\b",
            "(?:[.!?]\\s*)(?:then\\b|next\\b|finally\\b|after\\s+that\\b|(?:please\\s+)?(?:\(imperativeVerbs))\\b)"
        ]
        let nsValue = value as NSString
        let wholeRange = NSRange(location: 0, length: nsValue.length)
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { continue }
            if regex.firstMatch(in: value, range: wholeRange) != nil { return false }
        }
        return true
    }

    // MARK: - Return After Verified Typing

    private static let textInputRoles: Set<String> = ["textfield", "textarea", "combobox", "searchfield"]

    private static func digest(_ digest: ScreenDigest, containsTypedTextInInputField text: String) -> Bool {
        let expected = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !expected.isEmpty else { return false }
        return digest.items.contains { item in
            guard item.isControl, textInputRoles.contains(TargetResolver.normalizedRole(item.role)) else { return false }
            return item.value.localizedCaseInsensitiveContains(expected)
        }
    }

    private static func isFindShortcut(_ step: ActionStep) -> Bool {
        guard step.op == "hotkey", let keys = step.keys?.map({ $0.lowercased() }) else { return false }
        let modifiers: Set<String> = ["cmd", "command", "⌘", "ctrl", "control", "⌃"]
        return keys.contains(where: { modifiers.contains($0) }) && keys.contains("f")
    }

    private static func isReturnKey(_ step: ActionStep) -> Bool {
        guard step.op == "key", let key = step.key?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() else {
            return false
        }
        return key == "return" || key == "enter"
    }

    private static func returnConfirmedTypedText(
        step: ActionStep,
        before: ScreenDigest?,
        after: ScreenDigest?,
        expectedText: String
    ) -> Bool {
        guard isReturnKey(step), let before, let after else { return false }
        guard before == after || ScreenChange.between(before, after).isEmpty else { return false }
        return digest(after, containsTypedTextInInputField: expectedText)
    }

    private static func pruneAlreadySatisfiedSteps(_ steps: [ActionStep], worldState: WorldStateSnapshot?) -> ([ActionStep], Int) {
        guard let worldState else { return (steps, 0) }
        var remaining = steps
        var skipped = 0

        if let first = remaining.first {
            if first.op == "open_app",
               let target = first.target?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
               let front = worldState.frontmostApp,
               front.freshness == .fresh,
               front.name.lowercased() == target {
                remaining.removeFirst()
                skipped += 1
            } else if first.op == "open_url",
                      let rawURL = (first.url ?? first.target)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
                      let tab = worldState.activeTab,
                      tab.freshness == .fresh,
                      !tab.domain.isEmpty,
                      rawURL.contains(tab.domain) {
                remaining.removeFirst()
                skipped += 1
            }
        }
        return (remaining, skipped)
    }

    private func recordOutcome(skillID: String, succeeded: Bool) {
        lock.lock()
        if let idx = skills.firstIndex(where: { $0.id == skillID }) {
            if succeeded {
                skills[idx].successCount += 1
            } else {
                skills[idx].failureCount += 1
            }
            skills[idx].lastUsedAt = Date()
        }
        lock.unlock()
    }

    private static func defaultSkills() -> [ComposedSkill] {
        [
            ComposedSkill(
                id: "builtin.open_app_and_search",
                name: "Open App and Search",
                triggerPattern: "open {app} and search for {query}",
                slots: ["app", "query"],
                steps: [
                    ParameterizedStep(op: "open_app", targetTemplate: "$app"),
                    ParameterizedStep(op: "hotkey", keys: ["cmd", "f"]),
                    ParameterizedStep(op: "type_text", textTemplate: "$query"),
                    ParameterizedStep(op: "key", key: "return")
                ]
            ),
            ComposedSkill(
                id: "builtin.open_app_search_short",
                name: "Open App and Search (Short)",
                triggerPattern: "open {app} and search {query}",
                slots: ["app", "query"],
                steps: [
                    ParameterizedStep(op: "open_app", targetTemplate: "$app"),
                    ParameterizedStep(op: "hotkey", keys: ["cmd", "f"]),
                    ParameterizedStep(op: "type_text", textTemplate: "$query"),
                    ParameterizedStep(op: "key", key: "return")
                ]
            ),
            ComposedSkill(
                id: "builtin.search_in_app",
                name: "Search In App",
                triggerPattern: "search for {query} in {app}",
                slots: ["query", "app"],
                steps: [
                    ParameterizedStep(op: "open_app", targetTemplate: "$app"),
                    ParameterizedStep(op: "hotkey", keys: ["cmd", "f"]),
                    ParameterizedStep(op: "type_text", textTemplate: "$query"),
                    ParameterizedStep(op: "key", key: "return")
                ]
            )
        ]
    }
}

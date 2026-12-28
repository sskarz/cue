import Foundation

/// Runtime configuration for the SWM-Lite (Symbolic World Model Lite) architecture.
///
/// Enabled by default. An explicit saved preference or environment value still turns it off.
/// Toggle via either:
/// - Environment variable `CUE_SWM_LITE=1` or `CUE_SWM_LITE=0` (takes precedence for reproducible A/B benchmark runs)
/// - `UserDefaults.standard` key `cue.swmLite.enabled` (a saved `false` is preserved)
public enum SWMLiteConfig {
    public static let defaultsKey = "cue.swmLite.enabled"
    public static let envKey = "CUE_SWM_LITE"
    public static let benchmarkEnvKey = "CUE_SWM_BENCHMARK"

    private static let lock = NSLock()
    private nonisolated(unsafe) static var testOverride: Bool?

    /// Returns `true` when SWM-Lite is active.
    /// Fast path: when disabled, callers should skip all WorldStateGraph, ActionContract, and SkillComposer work.
    public static var isEnabled: Bool {
        lock.lock()
        let overrideValue = testOverride
        lock.unlock()
        if let overrideValue {
            return overrideValue
        }
        return resolveEnabled(
            environmentValue: ProcessInfo.processInfo.environment[envKey],
            defaults: .standard
        )
    }

    /// Resolves the toggle without the test override: explicit environment, then explicit saved
    /// preference, then the default (`true`) when nothing has been saved yet.
    static func resolveEnabled(environmentValue rawEnv: String?, defaults: UserDefaults) -> Bool {
        if let rawEnv = rawEnv?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
           !rawEnv.isEmpty {
            switch rawEnv {
            case "1", "true", "yes", "on":
                return true
            case "0", "false", "no", "off":
                return false
            default:
                break
            }
        }
        if defaults.object(forKey: defaultsKey) != nil {
            return defaults.bool(forKey: defaultsKey)
        }
        return true
    }

    /// True when A/B benchmark telemetry should be recorded (either SWM-Lite is enabled or `CUE_SWM_BENCHMARK=1`).
    public static var isTelemetryEnabled: Bool {
        if isEnabled { return true }
        if let rawEnv = ProcessInfo.processInfo.environment[benchmarkEnvKey]?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            return rawEnv == "1" || rawEnv == "true" || rawEnv == "yes" || rawEnv == "on"
        }
        return false
    }

    /// Persists the SWM-Lite preference in `UserDefaults.standard`.
    public static func setEnabled(_ enabled: Bool, defaults: UserDefaults = .standard) {
        defaults.set(enabled, forKey: defaultsKey)
    }

    /// Test-only override so unit tests can toggle SWM-Lite deterministically without mutating UserDefaults or env vars.
    public static func setTestOverride(_ enabled: Bool?) {
        lock.lock()
        testOverride = enabled
        lock.unlock()
    }
}

/// Per-task telemetry record for apples-to-apples A/B benchmarking between Baseline Cue and SWM-Lite.
public struct SWMLiteTaskMetrics: Codable, Sendable, Equatable {
    public let taskID: String
    public let command: String
    public let swmEnabled: Bool
    public let startedAt: Date
    public var endedAt: Date?
    public var wallClockMs: Int
    public var turns: Int
    public var vlmCalls: Int
    public var inputTokens: Int
    public var cachedReadTokens: Int
    public var outputTokens: Int
    public var estimatedUSD: Double
    public var localSelfHealsAttempted: Int
    public var localSelfHealsSucceeded: Int
    public var contractHits: Int
    public var contractMisses: Int
    public var graphCacheHits: Int
    public var graphInvalidations: Int
    public var graphDiagnostics: WorldGraphDiagnostics? = nil
    public var skillComposerHits: Int
    public var skillComposerStepsExecuted: Int
    public var succeeded: Bool

    public init(
        taskID: String,
        command: String,
        swmEnabled: Bool,
        startedAt: Date = Date(),
        endedAt: Date? = nil,
        wallClockMs: Int = 0,
        turns: Int = 0,
        vlmCalls: Int = 0,
        inputTokens: Int = 0,
        cachedReadTokens: Int = 0,
        outputTokens: Int = 0,
        estimatedUSD: Double = 0,
        localSelfHealsAttempted: Int = 0,
        localSelfHealsSucceeded: Int = 0,
        contractHits: Int = 0,
        contractMisses: Int = 0,
        graphCacheHits: Int = 0,
        graphInvalidations: Int = 0,
        skillComposerHits: Int = 0,
        skillComposerStepsExecuted: Int = 0,
        succeeded: Bool = false
    ) {
        self.taskID = taskID
        self.command = command
        self.swmEnabled = swmEnabled
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.wallClockMs = wallClockMs
        self.turns = turns
        self.vlmCalls = vlmCalls
        self.inputTokens = inputTokens
        self.cachedReadTokens = cachedReadTokens
        self.outputTokens = outputTokens
        self.estimatedUSD = estimatedUSD
        self.localSelfHealsAttempted = localSelfHealsAttempted
        self.localSelfHealsSucceeded = localSelfHealsSucceeded
        self.contractHits = contractHits
        self.contractMisses = contractMisses
        self.graphCacheHits = graphCacheHits
        self.graphInvalidations = graphInvalidations
        self.skillComposerHits = skillComposerHits
        self.skillComposerStepsExecuted = skillComposerStepsExecuted
        self.succeeded = succeeded
    }
}

/// Aggregated A/B comparison summary across completed Baseline vs. SWM-Lite tasks.
public struct SWMLiteABSummary: Sendable, Equatable {
    public struct ArmStats: Sendable, Equatable {
        public let taskCount: Int
        public let successRate: Double
        public let avgTurns: Double
        public let avgVLMCalls: Double
        public let avgWallClockMs: Double
        public let avgInputTokens: Double
        public let avgOutputTokens: Double
        public let totalLocalSelfHealsSucceeded: Int
        public let contractHitRate: Double
        public let totalGraphCacheHits: Int
        public let totalSkillComposerHits: Int
    }

    public let baseline: ArmStats
    public let swmLite: ArmStats
}

/// Thread-safe telemetry collector recording per-task metrics for Baseline vs. SWM-Lite A/B evaluation.
public final class SWMLiteMetrics: @unchecked Sendable {
    public static let shared = SWMLiteMetrics(
        persistURL: FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/Benson/swm-lite-metrics.jsonl")
    )

    public static let maxHistory = 200

    private let lock = NSLock()
    private let persistURL: URL?
    private var activeTask: SWMLiteTaskMetrics?
    private var activeStartUptime: Double = 0
    private var completedTasks: [SWMLiteTaskMetrics] = []

    public init(persistURL: URL? = nil) {
        self.persistURL = persistURL
    }

    public func beginTask(taskID: UUID, command: String, swmEnabled: Bool = SWMLiteConfig.isEnabled) {
        guard swmEnabled || SWMLiteConfig.isTelemetryEnabled else { return }
        lock.lock()
        activeTask = SWMLiteTaskMetrics(
            taskID: taskID.uuidString,
            command: String(command.prefix(160)),
            swmEnabled: swmEnabled
        )
        activeTask?.graphDiagnostics = WorldGraphDiagnostics()
        activeStartUptime = ProcessInfo.processInfo.systemUptime
        lock.unlock()
    }

    public func recordTurn(hasImage: Bool) {
        lock.lock()
        if activeTask != nil {
            activeTask?.turns += 1
            if hasImage {
                activeTask?.vlmCalls += 1
            }
        }
        lock.unlock()
    }

    public func recordUsage(inputTokens: Int, cachedReadTokens: Int, outputTokens: Int, estimatedUSD: Double) {
        lock.lock()
        if activeTask != nil {
            activeTask?.inputTokens += max(0, inputTokens)
            activeTask?.cachedReadTokens += max(0, cachedReadTokens)
            activeTask?.outputTokens += max(0, outputTokens)
            activeTask?.estimatedUSD += max(0, estimatedUSD)
        }
        lock.unlock()
    }

    public func recordContractEvaluation(passed: Bool) {
        lock.lock()
        if activeTask != nil {
            if passed {
                activeTask?.contractHits += 1
            } else {
                activeTask?.contractMisses += 1
            }
        }
        lock.unlock()
    }

    public func recordLocalSelfHeal(succeeded: Bool) {
        lock.lock()
        if activeTask != nil {
            activeTask?.localSelfHealsAttempted += 1
            if succeeded {
                activeTask?.localSelfHealsSucceeded += 1
            }
        }
        lock.unlock()
    }

    /// Adds an event delta to the currently active task; JSONL includes these counts.
    public func recordGraphDiagnostics(_ delta: WorldGraphDiagnostics) {
        lock.lock()
        defer { lock.unlock() }
        guard activeTask != nil else { return }
        var d = activeTask?.graphDiagnostics ?? WorldGraphDiagnostics()
        d.appActivationEvents += delta.appActivationEvents
        d.axEvents += delta.axEvents
        d.screenMotionEvents += delta.screenMotionEvents
        d.userTakeoverEvents += delta.userTakeoverEvents
        d.freshToDirtyTransitions += delta.freshToDirtyTransitions
        d.cacheLookupAttempts += delta.cacheLookupAttempts
        d.cacheLookupHits += delta.cacheLookupHits
        d.cacheLookupMisses += delta.cacheLookupMisses
        activeTask?.graphDiagnostics = d
    }

    public func recordGraphCacheHit() {
        lock.lock()
        activeTask?.graphCacheHits += 1
        lock.unlock()
    }

    public func recordGraphInvalidation() {
        lock.lock()
        activeTask?.graphInvalidations += 1
        lock.unlock()
    }

    public func recordSkillComposerHit(stepsExecuted: Int) {
        lock.lock()
        if activeTask != nil {
            activeTask?.skillComposerHits += 1
            activeTask?.skillComposerStepsExecuted += max(0, stepsExecuted)
        }
        lock.unlock()
    }

    @discardableResult
    public func finishTask(taskID: UUID, succeeded: Bool) -> SWMLiteTaskMetrics? {
        let now = Date()
        let nowUptime = ProcessInfo.processInfo.systemUptime
        lock.lock()
        guard var current = activeTask, current.taskID == taskID.uuidString else {
            lock.unlock()
            return nil
        }
        current.endedAt = now
        current.wallClockMs = max(0, Int(((nowUptime - activeStartUptime) * 1000).rounded()))
        current.succeeded = succeeded
        activeTask = nil
        completedTasks.append(current)
        if completedTasks.count > Self.maxHistory {
            completedTasks.removeFirst(completedTasks.count - Self.maxHistory)
        }
        let url = persistURL
        lock.unlock()

        if let url {
            appendJSONL(current, to: url)
        }
        return current
    }

    public func currentTaskSnapshot() -> SWMLiteTaskMetrics? {
        lock.lock()
        defer { lock.unlock() }
        return activeTask
    }

    public func recentTasks(limit: Int = 50) -> [SWMLiteTaskMetrics] {
        lock.lock()
        defer { lock.unlock() }
        return Array(completedTasks.suffix(max(0, limit)))
    }

    public func abSummary() -> SWMLiteABSummary {
        lock.lock()
        let tasks = completedTasks
        lock.unlock()
        return SWMLiteABSummary(
            baseline: Self.summarize(tasks.filter { !$0.swmEnabled }),
            swmLite: Self.summarize(tasks.filter { $0.swmEnabled })
        )
    }

    public func reset() {
        lock.lock()
        activeTask = nil
        activeStartUptime = 0
        completedTasks.removeAll()
        lock.unlock()
    }

    private static func summarize(_ tasks: [SWMLiteTaskMetrics]) -> SWMLiteABSummary.ArmStats {
        guard !tasks.isEmpty else {
            return SWMLiteABSummary.ArmStats(
                taskCount: 0,
                successRate: 0,
                avgTurns: 0,
                avgVLMCalls: 0,
                avgWallClockMs: 0,
                avgInputTokens: 0,
                avgOutputTokens: 0,
                totalLocalSelfHealsSucceeded: 0,
                contractHitRate: 0,
                totalGraphCacheHits: 0,
                totalSkillComposerHits: 0
            )
        }
        let n = Double(tasks.count)
        let hits = tasks.reduce(0) { $0 + $1.contractHits }
        let totalContracts = hits + tasks.reduce(0) { $0 + $1.contractMisses }
        return SWMLiteABSummary.ArmStats(
            taskCount: tasks.count,
            successRate: Double(tasks.filter(\.succeeded).count) / n,
            avgTurns: Double(tasks.reduce(0) { $0 + $1.turns }) / n,
            avgVLMCalls: Double(tasks.reduce(0) { $0 + $1.vlmCalls }) / n,
            avgWallClockMs: Double(tasks.reduce(0) { $0 + $1.wallClockMs }) / n,
            avgInputTokens: Double(tasks.reduce(0) { $0 + $1.inputTokens }) / n,
            avgOutputTokens: Double(tasks.reduce(0) { $0 + $1.outputTokens }) / n,
            totalLocalSelfHealsSucceeded: tasks.reduce(0) { $0 + $1.localSelfHealsSucceeded },
            contractHitRate: totalContracts > 0 ? Double(hits) / Double(totalContracts) : 0,
            totalGraphCacheHits: tasks.reduce(0) { $0 + $1.graphCacheHits },
            totalSkillComposerHits: tasks.reduce(0) { $0 + $1.skillComposerHits }
        )
    }

    private func appendJSONL(_ record: SWMLiteTaskMetrics, to url: URL) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(record),
              var line = String(data: data, encoding: .utf8) else { return }
        line.append("\n")
        guard let lineData = line.data(using: .utf8) else { return }
        let fm = FileManager.default
        let dir = url.deletingLastPathComponent()
        if !fm.fileExists(atPath: dir.path) {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        if !fm.fileExists(atPath: url.path) {
            fm.createFile(atPath: url.path, contents: lineData)
            return
        }
        if let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: lineData)
        }
    }
}

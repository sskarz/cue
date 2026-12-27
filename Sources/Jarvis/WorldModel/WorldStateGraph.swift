import CoreGraphics
import Foundation

/// Freshness state of a node in `WorldStateGraph`.
/// Only `.fresh` nodes within `maxAgeSeconds` are trusted for local decisions or affordance lookups.
public enum WorldNodeFreshness: String, Sendable, Equatable {
    case fresh
    case dirty
    case stale
}

/// Entity-level provenance tag for safety and context tracking.
public enum WorldTaintProvenance: String, Sendable, Equatable {
    case trustedUser
    case localApp
    case webUntrusted
}

/// Tracked macOS application entity.
public struct WorldAppNode: Sendable, Equatable {
    public let pid: pid_t
    public var bundleID: String
    public var name: String
    public var isFrontmost: Bool
    public var lastActivatedAt: Double
    public var lastUpdatedAt: Double
    public var freshness: WorldNodeFreshness
    public var taint: WorldTaintProvenance
}

/// Tracked window entity belonging to an app.
public struct WorldWindowNode: Sendable, Equatable {
    public let id: String
    public let pid: pid_t
    public var appName: String
    public var title: String
    public var bounds: CGRect
    public var isFocused: Bool
    public var isMinimized: Bool
    public var hasModalOrDialog: Bool
    public var popupNames: [String]
    public var documentName: String?
    public var lastUpdatedAt: Double
    public var freshness: WorldNodeFreshness
}

/// Tracked browser tab / page entity.
public struct WorldBrowserTabNode: Sendable, Equatable {
    public let id: String
    public let browserPID: pid_t
    public var browserName: String
    public var url: String
    public var domain: String
    public var title: String
    public var isActive: Bool
    public var isFromExtension: Bool
    public var lastUpdatedAt: Double
    public var freshness: WorldNodeFreshness
    public var taint: WorldTaintProvenance
}

/// Tracked UI affordance / landmark / recently verified click target.
public struct WorldAffordanceNode: Sendable, Equatable {
    public let id: String
    public let appPID: pid_t
    public let windowTitle: String
    public var role: String
    public var title: String
    public var value: String
    public var frame: CGRect
    public var isFocused: Bool
    public var isEnabled: Bool
    public var inPage: Bool
    public var inPopup: Bool
    public var lastVerifiedAt: Double
    public var hitCount: Int
    public var freshness: WorldNodeFreshness
}

/// Immutable point-in-time read view of `WorldStateGraph`.
public struct WorldStateSnapshot: Sendable, Equatable {
    public let capturedAt: Double
    public let frontmostApp: WorldAppNode?
    public let activeWindow: WorldWindowNode?
    public let activeTab: WorldBrowserTabNode?
    public let recentApps: [WorldAppNode]
    public let recentTabs: [WorldBrowserTabNode]
    public let freshAffordances: [WorldAffordanceNode]
    public let hasBlockingModal: Bool
}

/// Cumulative graph diagnostics. Transitions count stored `.fresh` nodes, including TTL-expired nodes.
/// Counts are reset explicitly, independent of graph state.
public struct WorldGraphDiagnostics: Codable, Sendable, Equatable {
    public var appActivationEvents = 0
    public var axEvents = 0
    public var screenMotionEvents = 0
    public var userTakeoverEvents = 0
    public var freshToDirtyTransitions = 0
    public var cacheLookupAttempts = 0
    public var cacheLookupHits = 0
    public var cacheLookupMisses = 0
}

/// Lazy, event-invalidated persistent symbolic entity graph for SWM-Lite.
///
/// Tracks:
/// - Active & recent macOS apps (bundle ID, PID, frontmost state)
/// - Windows (title, bounds, minimized/focused, modal/dialog presence)
/// - Browser tabs & page URL/title/domain (from `BrowserPageAgent` & `AccessibilityEngine`)
/// - Known UI affordances / landmarks & recent verified target locations
///
/// Strict staleness discipline:
/// - `SettleDetector` (app activation, AX notifications, pixel dirty rects) and user takeover immediately mark
///   affected nodes `.dirty` in `<1 ms`.
/// - Nodes older than `maxAgeSeconds` automatically resolve as `.stale` on read and are never blindly trusted.
public final class WorldStateGraph: @unchecked Sendable {
    public static let shared = WorldStateGraph()

    private static let maxApps = 16
    private static let maxWindows = 16
    private static let maxTabs = 20
    private static let maxAffordancesPerWindow = 48

    private let lock = NSLock()
    private let nowProvider: @Sendable () -> Double
    private let metrics: SWMLiteMetrics
    public let maxAgeSeconds: Double

    private var apps: [pid_t: WorldAppNode] = [:]
    private var windows: [String: WorldWindowNode] = [:]
    private var tabs: [String: WorldBrowserTabNode] = [:]
    private var affordances: [String: WorldAffordanceNode] = [:]
    private var frontmostPID: pid_t?
    private var diagnostics = WorldGraphDiagnostics()

    public func diagnosticsSnapshot() -> WorldGraphDiagnostics {
        lock.lock()
        defer { lock.unlock() }
        return diagnostics
    }

    public func resetDiagnostics() {
        lock.lock()
        defer { lock.unlock() }
        diagnostics = WorldGraphDiagnostics()
    }

    public init(
        maxAgeSeconds: Double = 30.0,
        metrics: SWMLiteMetrics = .shared,
        nowProvider: @escaping @Sendable () -> Double = { ProcessInfo.processInfo.systemUptime }
    ) {
        self.maxAgeSeconds = maxAgeSeconds
        self.metrics = metrics
        self.nowProvider = nowProvider
    }

    // MARK: - Lazy Observation / Upserts

    /// Lazily upserts app, window, optional browser tab, and key UI affordances from a `DesktopContextSnapshot`.
    public func observe(snapshot: DesktopContextSnapshot, pageURL: String? = nil) {
        let now = nowProvider()
        lock.lock()
        defer { lock.unlock() }

        let pid = snapshot.pid
        if pid > 0 {
            if let prev = frontmostPID, prev != pid, var prevApp = apps[prev] {
                prevApp.isFrontmost = false
                apps[prev] = prevApp
            }
            frontmostPID = pid

            let taint: WorldTaintProvenance = (snapshot.hasPage || pageURL != nil) ? .webUntrusted : .localApp
            let existingApp = apps[pid]
            apps[pid] = WorldAppNode(
                pid: pid,
                bundleID: snapshot.bundleID,
                name: snapshot.appName,
                isFrontmost: true,
                lastActivatedAt: existingApp?.isFrontmost == true ? (existingApp?.lastActivatedAt ?? now) : now,
                lastUpdatedAt: now,
                freshness: .fresh,
                taint: taint
            )
        }

        let winKey = Self.windowKey(pid: pid, title: snapshot.windowTitle)
        let popupNames = snapshot.popups.map(\.name).filter { !$0.isEmpty }
        // Clear focused flag on other windows of the same app
        for (k, var w) in windows where w.pid == pid && k != winKey && w.isFocused {
            w.isFocused = false
            windows[k] = w
        }
        windows[winKey] = WorldWindowNode(
            id: winKey,
            pid: pid,
            appName: snapshot.appName,
            title: snapshot.windowTitle,
            bounds: snapshot.windowFrame,
            isFocused: true,
            isMinimized: snapshot.windowFrame.isEmpty,
            hasModalOrDialog: !snapshot.popups.isEmpty,
            popupNames: popupNames,
            documentName: snapshot.document?.name,
            lastUpdatedAt: now,
            freshness: snapshot.isPartial ? .dirty : .fresh
        )

        if let url = pageURL?.trimmingCharacters(in: .whitespacesAndNewlines), !url.isEmpty {
            upsertBrowserTabLocked(
                browserPID: pid,
                browserName: snapshot.appName,
                url: url,
                title: snapshot.windowTitle,
                isActive: true,
                fromExtension: snapshot.fromBrowserExtension,
                now: now
            )
        }

        // Refresh affordances for this window (bounded to avoid bloat).
        let existingHitCounts: [String: Int] = affordances.values
            .filter { $0.appPID == pid && $0.windowTitle == snapshot.windowTitle }
            .reduce(into: [:]) { $0[$1.id] = $1.hitCount }
        affordances = affordances.filter { !($0.value.appPID == pid && $0.value.windowTitle == snapshot.windowTitle) }

        let prioritized = snapshot.elements.sorted { lhs, rhs in
            if lhs.isFocused != rhs.isFocused { return lhs.isFocused }
            return lhs.id < rhs.id
        }.prefix(Self.maxAffordancesPerWindow)

        for node in prioritized {
            let trimmedTitle = node.title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedTitle.isEmpty, trimmedTitle != "(unlabeled)" else { continue }
            let affID = Self.affordanceKey(pid: pid, windowTitle: snapshot.windowTitle, role: node.role, title: trimmedTitle)
            affordances[affID] = WorldAffordanceNode(
                id: affID,
                appPID: pid,
                windowTitle: snapshot.windowTitle,
                role: node.role,
                title: trimmedTitle,
                value: node.value ?? "",
                frame: CGRect(x: node.x, y: node.y, width: node.w, height: node.h),
                isFocused: node.isFocused,
                isEnabled: node.isEnabled != false,
                inPage: snapshot.pageIDs.contains(node.id),
                inPopup: snapshot.popupIDs.contains(node.id),
                lastVerifiedAt: now,
                hitCount: existingHitCounts[affID] ?? 0,
                freshness: snapshot.isPartial ? .dirty : .fresh
            )
        }

        pruneLocked()
    }

    /// Upserts a browser tab entity (from `BrowserPageAgent` or URL navigation).
    public func observeBrowserTab(
        browserPID: pid_t,
        browserName: String,
        url: String,
        title: String,
        isActive: Bool = true,
        fromExtension: Bool = false
    ) {
        let now = nowProvider()
        lock.lock()
        defer { lock.unlock() }
        upsertBrowserTabLocked(
            browserPID: browserPID,
            browserName: browserName,
            url: url,
            title: title,
            isActive: isActive,
            fromExtension: fromExtension,
            now: now
        )
        pruneLocked()
    }

    /// Records a verified click/press target location (e.g. from `ClickPathLog` or successful `ActionStep`).
    public func observeVerifiedTarget(
        appPID: pid_t,
        windowTitle: String,
        role: String,
        title: String,
        frame: CGRect,
        value: String = "",
        inPage: Bool = false,
        inPopup: Bool = false
    ) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let now = nowProvider()
        lock.lock()
        defer { lock.unlock() }
        let key = Self.affordanceKey(pid: appPID, windowTitle: windowTitle, role: role, title: trimmed)
        let prevHits = affordances[key]?.hitCount ?? 0
        affordances[key] = WorldAffordanceNode(
            id: key,
            appPID: appPID,
            windowTitle: windowTitle,
            role: role,
            title: trimmed,
            value: value,
            frame: frame,
            isFocused: false,
            isEnabled: true,
            inPage: inPage,
            inPopup: inPopup,
            lastVerifiedAt: now,
            hitCount: prevHits + 1,
            freshness: .fresh
        )
    }

    /// Incrementally updates affordance nodes from a `ScreenChange.between` structural diff.
    public func observeScreenDifference(_ diff: ScreenDifference, in digest: ScreenDigest) {
        let now = nowProvider()
        lock.lock()
        defer { lock.unlock() }

        let pid = digest.app
        let winTitle = digest.window
        let winKey = Self.windowKey(pid: pid, title: winTitle)
        if var win = windows[winKey] {
            win.hasModalOrDialog = !digest.popups.isEmpty
            win.popupNames = digest.popups.map(\.name).filter { !$0.isEmpty }
            win.lastUpdatedAt = now
            win.freshness = digest.isPartial ? .dirty : .fresh
            windows[winKey] = win
        }

        for gone in diff.gone {
            let key = Self.affordanceKey(pid: pid, windowTitle: winTitle, role: gone.role, title: gone.title)
            affordances.removeValue(forKey: key)
        }
        for item in diff.appeared + diff.updated {
            let trimmed = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let key = Self.affordanceKey(pid: pid, windowTitle: winTitle, role: item.role, title: trimmed)
            let prevHits = affordances[key]?.hitCount ?? 0
            affordances[key] = WorldAffordanceNode(
                id: key,
                appPID: pid,
                windowTitle: winTitle,
                role: item.role,
                title: trimmed,
                value: item.value,
                frame: item.frame,
                isFocused: item.isFocused,
                isEnabled: item.isEnabled,
                inPage: item.inPage,
                inPopup: item.inPopup,
                lastVerifiedAt: now,
                hitCount: prevHits,
                freshness: digest.isPartial ? .dirty : .fresh
            )
        }
    }

    // MARK: - Event-Driven Invalidation (Never Blindly Trust Stale State)

    /// Called when `NSWorkspace.didActivateApplicationNotification` fires in `SettleDetector`.
    public func invalidateAppActivation(pid: pid_t, appName: String? = nil, bundleID: String? = nil) {
        let now = nowProvider()
        lock.lock()
        let transitionStart = diagnostics.freshToDirtyTransitions
        diagnostics.appActivationEvents += 1
        if let prev = frontmostPID, prev != pid {
            if var prevApp = apps[prev] {
                prevApp.isFrontmost = false
                if prevApp.freshness == .fresh { diagnostics.freshToDirtyTransitions += 1 }
                prevApp.freshness = .dirty
                apps[prev] = prevApp
            }
            markAppWindowsAndAffordancesDirtyLocked(pid: prev)
        }
        if pid > 0 {
            frontmostPID = pid
            if var app = apps[pid] {
                app.isFrontmost = true
                app.lastActivatedAt = now
                if app.freshness == .fresh { diagnostics.freshToDirtyTransitions += 1 }
                app.freshness = .dirty
                apps[pid] = app
            } else if let appName {
                apps[pid] = WorldAppNode(
                    pid: pid,
                    bundleID: bundleID ?? "",
                    name: appName,
                    isFrontmost: true,
                    lastActivatedAt: now,
                    lastUpdatedAt: now,
                    freshness: .dirty,
                    taint: .localApp
                )
            }
            markAppWindowsAndAffordancesDirtyLocked(pid: pid)
        }
        var delta = WorldGraphDiagnostics()
        delta.appActivationEvents = 1
        delta.freshToDirtyTransitions = diagnostics.freshToDirtyTransitions - transitionStart
        lock.unlock()
        metrics.recordGraphDiagnostics(delta)
        metrics.recordGraphInvalidation()
    }

    /// Called when `SettleDetector` receives a macOS Accessibility notification for `pid`.
    public func invalidateAXEvent(pid: pid_t, notification: String) {
        lock.lock()
        let transitionStart = diagnostics.freshToDirtyTransitions
        diagnostics.axEvents += 1
        markAppWindowsAndAffordancesDirtyLocked(pid: pid)
        for (k, var tab) in tabs where tab.browserPID == pid && tab.isActive {
            if tab.freshness == .fresh { diagnostics.freshToDirtyTransitions += 1 }
            tab.freshness = .dirty
            tabs[k] = tab
        }
        var delta = WorldGraphDiagnostics()
        delta.axEvents = 1
        delta.freshToDirtyTransitions = diagnostics.freshToDirtyTransitions - transitionStart
        lock.unlock()
        metrics.recordGraphDiagnostics(delta)
        metrics.recordGraphInvalidation()
    }

    /// Called when `SettleDetector` observes non-idle compositor pixel changes (`dirtyRects`).
    public func invalidateScreenMotion(rects: [CGRect]?) {
        lock.lock()
        let transitionStart = diagnostics.freshToDirtyTransitions
        diagnostics.screenMotionEvents += 1
        var invalidatedAny = false
        if let rects, !rects.isEmpty {
            for (k, var aff) in affordances where aff.freshness == .fresh {
                if rects.contains(where: { $0.intersects(aff.frame) }) {
                    diagnostics.freshToDirtyTransitions += 1
                    aff.freshness = .dirty
                    affordances[k] = aff
                    invalidatedAny = true
                }
            }
        } else if let pid = frontmostPID {
            markAppWindowsAndAffordancesDirtyLocked(pid: pid)
            invalidatedAny = true
        }
        var delta = WorldGraphDiagnostics()
        delta.screenMotionEvents = 1
        delta.freshToDirtyTransitions = diagnostics.freshToDirtyTransitions - transitionStart
        lock.unlock()
        metrics.recordGraphDiagnostics(delta)
        if invalidatedAny {
            metrics.recordGraphInvalidation()
        }
    }

    /// Called when the user takes over the mouse/keyboard (`PausePolicy`) so cached UI coordinates are never trusted.
    public func invalidateUserTakeover() {
        lock.lock()
        let transitionStart = diagnostics.freshToDirtyTransitions
        diagnostics.userTakeoverEvents += 1
        for (k, var w) in windows {
            if w.freshness == .fresh { diagnostics.freshToDirtyTransitions += 1 }
            w.freshness = .dirty
            windows[k] = w
        }
        for (k, var t) in tabs {
            if t.freshness == .fresh { diagnostics.freshToDirtyTransitions += 1 }
            t.freshness = .dirty
            tabs[k] = t
        }
        for (k, var a) in affordances {
            if a.freshness == .fresh { diagnostics.freshToDirtyTransitions += 1 }
            a.freshness = .dirty
            affordances[k] = a
        }
        var delta = WorldGraphDiagnostics()
        delta.userTakeoverEvents = 1
        delta.freshToDirtyTransitions = diagnostics.freshToDirtyTransitions - transitionStart
        lock.unlock()
        metrics.recordGraphDiagnostics(delta)
        metrics.recordGraphInvalidation()
    }

    /// Clears all tracked nodes.
    public func reset() {
        lock.lock()
        apps.removeAll()
        windows.removeAll()
        tabs.removeAll()
        affordances.removeAll()
        frontmostPID = nil
        lock.unlock()
    }

    // MARK: - Staleness-Safe Queries

    /// Looks up a fresh affordance by title (and optional role/PID).
    /// Returns `nil` if the matching node is `.dirty` or older than `maxAgeSeconds`.
    public func freshAffordance(matching title: String, role: String? = nil, inPID pid: pid_t? = nil) -> WorldAffordanceNode? {
        let needle = title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else {
            lock.lock()
            diagnostics.cacheLookupAttempts += 1
            diagnostics.cacheLookupMisses += 1
            var delta = WorldGraphDiagnostics()
            delta.cacheLookupAttempts = 1
            delta.cacheLookupMisses = 1
            lock.unlock()
            metrics.recordGraphDiagnostics(delta)
            return nil
        }
        let normalizedRole = role?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let now = nowProvider()

        lock.lock()
        diagnostics.cacheLookupAttempts += 1
        let targetPID = pid ?? frontmostPID
        let candidates = affordances.values.filter { node in
            if let targetPID, node.appPID != targetPID { return false }
            guard effectiveFreshness(node.freshness, updatedAt: node.lastVerifiedAt, now: now) == .fresh else { return false }
            if let normalizedRole, !normalizedRole.isEmpty, !node.role.lowercased().contains(normalizedRole) {
                return false
            }
            return node.title.lowercased() == needle || node.title.lowercased().contains(needle)
        }
        let best = candidates.sorted { lhs, rhs in
            let lhsExact = lhs.title.lowercased() == needle
            let rhsExact = rhs.title.lowercased() == needle
            if lhsExact != rhsExact { return lhsExact }
            if lhs.hitCount != rhs.hitCount { return lhs.hitCount > rhs.hitCount }
            return lhs.lastVerifiedAt > rhs.lastVerifiedAt
        }.first
        var delta = WorldGraphDiagnostics()
        delta.cacheLookupAttempts = 1
        if best != nil { diagnostics.cacheLookupHits += 1; delta.cacheLookupHits = 1 }
        else { diagnostics.cacheLookupMisses += 1; delta.cacheLookupMisses = 1 }
        lock.unlock()
        metrics.recordGraphDiagnostics(delta)

        if best != nil {
            metrics.recordGraphCacheHit()
        }
        return best
    }

    /// Returns the active window for `pid` (or frontmost app) with staleness evaluated at read time.
    public func activeWindow(forPID pid: pid_t? = nil) -> WorldWindowNode? {
        let now = nowProvider()
        lock.lock()
        defer { lock.unlock() }
        let targetPID = pid ?? frontmostPID
        guard let targetPID else { return nil }
        guard var win = windows.values
            .filter({ $0.pid == targetPID })
            .sorted(by: { ($0.isFocused ? 1 : 0, $0.lastUpdatedAt) > ($1.isFocused ? 1 : 0, $1.lastUpdatedAt) })
            .first else { return nil }
        win.freshness = effectiveFreshness(win.freshness, updatedAt: win.lastUpdatedAt, now: now)
        return win
    }

    /// Returns the active browser tab for `pid` (or frontmost app) with staleness evaluated at read time.
    public func activeBrowserTab(forPID pid: pid_t? = nil) -> WorldBrowserTabNode? {
        let now = nowProvider()
        lock.lock()
        defer { lock.unlock() }
        let targetPID = pid ?? frontmostPID
        let pool = targetPID.map { p in tabs.values.filter { $0.browserPID == p } } ?? Array(tabs.values)
        guard var tab = pool
            .sorted(by: { ($0.isActive ? 1 : 0, $0.lastUpdatedAt) > ($1.isActive ? 1 : 0, $1.lastUpdatedAt) })
            .first else { return nil }
        tab.freshness = effectiveFreshness(tab.freshness, updatedAt: tab.lastUpdatedAt, now: now)
        return tab
    }

    /// True when the active window has a fresh, observed modal/dialog/sheet open.
    public func hasBlockingModal(forPID pid: pid_t? = nil) -> Bool {
        guard let win = activeWindow(forPID: pid), win.freshness == .fresh else { return false }
        return win.hasModalOrDialog
    }

    /// True if the app's active window state is fresh (not invalidated and within TTL).
    public func isFresh(pid: pid_t) -> Bool {
        guard let win = activeWindow(forPID: pid) else { return false }
        return win.freshness == .fresh
    }

    /// Returns an immutable snapshot of the current world graph.
    public func snapshot() -> WorldStateSnapshot {
        let now = nowProvider()
        lock.lock()
        defer { lock.unlock() }

        let frontApp: WorldAppNode? = frontmostPID.flatMap { pid in
            guard var app = apps[pid] else { return nil }
            app.freshness = effectiveFreshness(app.freshness, updatedAt: app.lastUpdatedAt, now: now)
            return app
        }
        let activeWin: WorldWindowNode? = frontmostPID.flatMap { pid in
            guard var win = windows.values
                .filter({ $0.pid == pid })
                .sorted(by: { ($0.isFocused ? 1 : 0, $0.lastUpdatedAt) > ($1.isFocused ? 1 : 0, $1.lastUpdatedAt) })
                .first else { return nil }
            win.freshness = effectiveFreshness(win.freshness, updatedAt: win.lastUpdatedAt, now: now)
            return win
        }
        let activeTab: WorldBrowserTabNode? = frontmostPID.flatMap { pid in
            guard var tab = tabs.values
                .filter({ $0.browserPID == pid && $0.isActive })
                .sorted(by: { $0.lastUpdatedAt > $1.lastUpdatedAt })
                .first else { return nil }
            tab.freshness = effectiveFreshness(tab.freshness, updatedAt: tab.lastUpdatedAt, now: now)
            return tab
        }

        let recentApps = apps.values
            .sorted { $0.lastActivatedAt > $1.lastActivatedAt }
            .prefix(6)
            .map { node -> WorldAppNode in
                var copy = node
                copy.freshness = effectiveFreshness(copy.freshness, updatedAt: copy.lastUpdatedAt, now: now)
                return copy
            }

        let recentTabs = tabs.values
            .sorted { $0.lastUpdatedAt > $1.lastUpdatedAt }
            .prefix(5)
            .map { node -> WorldBrowserTabNode in
                var copy = node
                copy.freshness = effectiveFreshness(copy.freshness, updatedAt: copy.lastUpdatedAt, now: now)
                return copy
            }

        let freshAffs = affordances.values
            .filter { effectiveFreshness($0.freshness, updatedAt: $0.lastVerifiedAt, now: now) == .fresh }
            .sorted { ($0.isFocused ? 1 : 0, $0.hitCount, $0.lastVerifiedAt) > ($1.isFocused ? 1 : 0, $1.hitCount, $1.lastVerifiedAt) }

        return WorldStateSnapshot(
            capturedAt: now,
            frontmostApp: frontApp,
            activeWindow: activeWin,
            activeTab: activeTab,
            recentApps: recentApps,
            recentTabs: recentTabs,
            freshAffordances: freshAffs,
            hasBlockingModal: activeWin?.freshness == .fresh && activeWin?.hasModalOrDialog == true
        )
    }

    // MARK: - Compact Symbolic Prompt Summary

    /// Generates a compact, token-efficient cross-app/tab/window state summary for injection into multi-step LLM turns.
    /// Returns `nil` if the graph has no meaningful state yet.
    public func compactPromptSummary(maxChars: Int = 520, privacyEnabled: Bool = false) -> String? {
        guard maxChars >= 80 else { return nil }
        let snap = snapshot()
        guard snap.frontmostApp != nil || !snap.recentApps.isEmpty || !snap.recentTabs.isEmpty else {
            return nil
        }

        func clean(_ text: String, limit: Int = 48) -> String {
            let redacted = privacyEnabled ? PrivacyRedactor.redactText(text) : text
            let collapsed = redacted.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            return collapsed.count > limit ? String(collapsed.prefix(limit - 1)) + "…" : collapsed
        }

        var segments: [String] = []
        if let app = snap.frontmostApp {
            var activeDesc = "front=\(clean(app.name, limit: 28))"
            if let win = snap.activeWindow, !win.title.isEmpty {
                activeDesc += "(\"\(clean(win.title, limit: 36))\")"
            }
            if let win = snap.activeWindow {
                activeDesc += "[\(win.freshness.rawValue)]"
                if win.hasModalOrDialog {
                    let modalList = win.popupNames.prefix(2).map { clean($0, limit: 24) }.joined(separator: ",")
                    activeDesc += modalList.isEmpty ? " MODAL_OPEN" : " MODAL(\(modalList))"
                }
            }
            segments.append(activeDesc)
        }

        if let tab = snap.activeTab {
            segments.append("tab=\(clean(tab.domain.isEmpty ? tab.url : tab.domain, limit: 36))[\(tab.freshness.rawValue)]")
        }

        let otherApps = snap.recentApps
            .filter { $0.pid != snap.frontmostApp?.pid }
            .prefix(4)
            .map { clean($0.name, limit: 22) }
        if !otherApps.isEmpty {
            segments.append("recent_apps=\(otherApps.joined(separator: ","))")
        }

        let otherTabs = snap.recentTabs
            .filter { $0.id != snap.activeTab?.id }
            .prefix(3)
            .map { clean($0.domain.isEmpty ? $0.title : $0.domain, limit: 28) }
        if !otherTabs.isEmpty {
            segments.append("recent_tabs=\(otherTabs.joined(separator: ","))")
        }

        if let focused = snap.freshAffordances.first(where: \.isFocused) {
            segments.append("focused=\(focused.role):\"\(clean(focused.title, limit: 28))\"")
        }

        let verified = snap.freshAffordances.filter { $0.hitCount > 0 }.prefix(3)
        if !verified.isEmpty {
            let names = verified.map { "\"\(clean($0.title, limit: 22))\"" }.joined(separator: ",")
            segments.append("verified_targets=\(names)")
        }

        guard !segments.isEmpty else { return nil }
        let prefix = "WORLD STATE (SWM-Lite): "
        let joined = prefix + segments.joined(separator: " | ")
        if joined.count <= maxChars {
            return joined
        }
        return String(joined.prefix(maxChars - 1)) + "…"
    }

    // MARK: - Helpers

    private func effectiveFreshness(_ current: WorldNodeFreshness, updatedAt: Double, now: Double) -> WorldNodeFreshness {
        if current == .dirty { return .dirty }
        if now - updatedAt > maxAgeSeconds { return .stale }
        return .fresh
    }

    private func markAppWindowsAndAffordancesDirtyLocked(pid: pid_t) {
        for (k, var w) in windows where w.pid == pid {
            if w.freshness == .fresh { diagnostics.freshToDirtyTransitions += 1 }
            w.freshness = .dirty
            windows[k] = w
        }
        for (k, var a) in affordances where a.appPID == pid {
            if a.freshness == .fresh { diagnostics.freshToDirtyTransitions += 1 }
            a.freshness = .dirty
            affordances[k] = a
        }
    }

    private func upsertBrowserTabLocked(
        browserPID: pid_t,
        browserName: String,
        url: String,
        title: String,
        isActive: Bool,
        fromExtension: Bool,
        now: Double
    ) {
        let normalizedURL = url.trimmingCharacters(in: .whitespacesAndNewlines)
        let domain = URL(string: normalizedURL)?.host?.lowercased() ?? ""
        let key = "\(browserPID):\(normalizedURL.lowercased())"
        if isActive {
            for (k, var tab) in tabs where tab.browserPID == browserPID && k != key && tab.isActive {
                tab.isActive = false
                tabs[k] = tab
            }
        }
        tabs[key] = WorldBrowserTabNode(
            id: key,
            browserPID: browserPID,
            browserName: browserName,
            url: normalizedURL,
            domain: domain,
            title: title,
            isActive: isActive,
            isFromExtension: fromExtension,
            lastUpdatedAt: now,
            freshness: .fresh,
            taint: .webUntrusted
        )
    }

    private func pruneLocked() {
        if apps.count > Self.maxApps {
            let keep = Set(apps.values.sorted { $0.lastActivatedAt > $1.lastActivatedAt }.prefix(Self.maxApps).map(\.pid))
            apps = apps.filter { keep.contains($0.key) }
        }
        if windows.count > Self.maxWindows {
            let keep = Set(windows.values.sorted { $0.lastUpdatedAt > $1.lastUpdatedAt }.prefix(Self.maxWindows).map(\.id))
            windows = windows.filter { keep.contains($0.key) }
        }
        if tabs.count > Self.maxTabs {
            let keep = Set(tabs.values.sorted { $0.lastUpdatedAt > $1.lastUpdatedAt }.prefix(Self.maxTabs).map(\.id))
            tabs = tabs.filter { keep.contains($0.key) }
        }
    }

    private static func windowKey(pid: pid_t, title: String) -> String {
        "\(pid)::\(title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())"
    }

    private static func affordanceKey(pid: pid_t, windowTitle: String, role: String, title: String) -> String {
        "\(pid)::\(windowTitle.lowercased())::\(role.lowercased())::\(title.lowercased())"
    }
}

import AppKit
import SwiftUI

/// The Settings window styled in Aere Browser's Scribble UI/UX:
/// Warm Paper / Chalk on Slate dot-grid canvas, red-underlined/circled active nav item,
/// `CueScribbleCard` sections, and snappy `CueMotion` page transitions.
struct SettingsRootView: View {
    @ObservedObject var appState: AppState
    @ObservedObject var navigator: SettingsNavigator
    let onRerunSetup: (() -> Void)?
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let dark = colorScheme == .dark
        let inkFaint = CueTheme.Swatches.inkFaint.color(dark: dark)

        ZStack {
            CueDotGridBackground()
                .ignoresSafeArea()

            HStack(spacing: 0) {
                SettingsSidebar(
                    navigator: navigator,
                    entries: SettingsIndex.visibleEntries(provider: appState.providerChoice, openRouterModelID: appState.openRouterModelID)
                )
                .frame(width: 224)

                Rectangle()
                    .fill(inkFaint)
                    .frame(width: CueTheme.Metrics.hairline)
                    .ignoresSafeArea()

                page(navigator.page)
                    .id(navigator.page)
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: 4)))
                    .frame(minWidth: 480, maxWidth: .infinity, maxHeight: .infinity)
            }
            .animation(
                reduceMotion ? CueMotion.reduceMotionFade : CueMotion.fastStart(duration: CueMotion.Timing.panel),
                value: navigator.page
            )
        }
        .background(
            // ⌘W closes the window even though Cue shows no menu bar of its own.
            Button("Close Settings") {
                SettingsWindowController.shared.close()
            }
            .keyboardShortcut("w", modifiers: .command)
            .opacity(0)
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
        )
        .onChange(of: navigator.searchText) { _, _ in navigator.searchChanged() }
        .environmentObject(navigator)
        .onAppear {
            SettingsActions.refreshOnOpen(appState)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            SettingsActions.refreshPermissions(appState)
        }
        .task {
            // Same live permission check the popover ran: re-read every 1.5 s while one is missing.
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                if SettingsActions.hasMissingPermission(appState) {
                    SettingsActions.refreshPermissions(appState)
                }
            }
        }
    }

    @ViewBuilder
    private func page(_ page: SettingsPage) -> some View {
        switch page {
        case .general: GeneralSettingsPage(appState: appState, onRerunSetup: onRerunSetup)
        case .voice: VoiceSettingsPage(appState: appState)
        case .skills: SkillsSettingsPage(appState: appState)
        case .modelAndKeys: ModelKeysSettingsPage(appState: appState)
        case .permissions: PermissionsSettingsPage(appState: appState)
        case .privacy: PrivacySettingsPage(appState: appState)
        case .localModels: LocalModelsSettingsPage(appState: appState)
        case .activity: ActivitySettingsPage(appState: appState)
        case .about: AboutSettingsPage()
        }
    }
}

/// Scribble sidebar: Cue brand mark, hairline wobbly search box, and nav rows with red underline on active.
struct SettingsSidebar: View {
    @ObservedObject var navigator: SettingsNavigator
    /// The searchable settings shown for the current provider.
    var entries: [SettingsSearchEntry] = SettingsIndex.all
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isSearching: Bool {
        !SettingsSearch.tokens(navigator.searchText).isEmpty
    }

    var body: some View {
        let dark = colorScheme == .dark
        let ink = CueTheme.Swatches.ink.color(dark: dark)
        let inkSecondary = CueTheme.Swatches.inkSecondary.color(dark: dark)
        let inkFaint = CueTheme.Swatches.inkFaint.color(dark: dark)
        let card = CueTheme.Swatches.card.color(dark: dark)
        let searchShape = CueWobblyRect(
            cornerRadius: CueTheme.Metrics.inputCornerRadius,
            wobble: CueTheme.Metrics.inputWobble,
            seed: CueTheme.seed(for: "settings.search"),
            anchored: true
        )

        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 9) {
                CueMark(size: 32, pose: .resting)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 0) {
                    Text("Cue")
                        .font(CueTheme.titleFont(size: 18))
                        .foregroundStyle(ink)
                    Text("Settings")
                        .font(CueTheme.monoFont(size: 10, weight: .semibold))
                        .foregroundStyle(inkSecondary)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .padding(.top, 10)

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(inkSecondary)
                TextField("Search", text: $navigator.searchText)
                    .textFieldStyle(.plain)
                    .font(CueTheme.bodyFont(size: 12.5))
                    .foregroundStyle(ink)
                if !navigator.searchText.isEmpty {
                    Button {
                        navigator.searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(inkSecondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear search")
                }
            }
            .padding(.horizontal, 9)
            .frame(height: 30)
            .background(searchShape.fill(card))
            .overlay(searchShape.stroke(ink, lineWidth: CueTheme.Metrics.hairline))
            .padding(.horizontal, 12)

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 3) {
                    if isSearching {
                        let pages = SettingsSearch.pages(matching: navigator.searchText, in: entries)
                        let results = SettingsSearch.results(for: navigator.searchText, in: entries)
                        if pages.isEmpty && results.isEmpty {
                            Text("No results for \u{201C}\(navigator.searchText)\u{201D}")
                                .font(CueTheme.bodyFont(size: 12))
                                .foregroundStyle(inkSecondary)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                        }
                        if !results.isEmpty {
                            sectionLabel("SETTINGS", color: inkSecondary)
                            ForEach(results) { entry in
                                SidebarResultRow(
                                    entry: entry,
                                    isSelected: navigator.sidebarSelection == .result(entry.id)
                                ) {
                                    withAnimation(CueMotion.adaptiveFastStart(duration: CueMotion.Timing.barIn, reduceMotion: reduceMotion)) {
                                        navigator.select(.result(entry.id))
                                    }
                                }
                            }
                        }
                        if !pages.isEmpty {
                            sectionLabel("PAGES", color: inkSecondary)
                                .padding(.top, 6)
                            ForEach(pages) { page in
                                SidebarPageRow(
                                    page: page,
                                    isSelected: navigator.sidebarSelection == .page(page)
                                ) {
                                    withAnimation(CueMotion.adaptiveFastStart(duration: CueMotion.Timing.barIn, reduceMotion: reduceMotion)) {
                                        navigator.select(.page(page))
                                    }
                                }
                            }
                        }
                    } else {
                        ForEach(SettingsPage.allCases.filter { $0 != .about && $0 != .activity }) { page in
                            SidebarPageRow(
                                page: page,
                                isSelected: navigator.page == page
                            ) {
                                withAnimation(CueMotion.adaptiveFastStart(duration: CueMotion.Timing.barIn, reduceMotion: reduceMotion)) {
                                    navigator.select(.page(page))
                                }
                            }
                        }

                        Rectangle()
                            .fill(inkFaint)
                            .frame(height: 1)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 6)

                        ForEach([SettingsPage.activity, .about]) { page in
                            SidebarPageRow(
                                page: page,
                                isSelected: navigator.page == page
                            ) {
                                withAnimation(CueMotion.adaptiveFastStart(duration: CueMotion.Timing.barIn, reduceMotion: reduceMotion)) {
                                    navigator.select(.page(page))
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 16)
            }
        }
        .background(Color.clear)
    }

    private func sectionLabel(_ title: String, color: Color) -> some View {
        Text(title)
            .font(CueTheme.monoFont(size: 9.5, weight: .bold))
            .foregroundStyle(color)
            .padding(.horizontal, 8)
            .padding(.top, 4)
            .padding(.bottom, 2)
    }
}

private struct SidebarPageRow: View {
    let page: SettingsPage
    let isSelected: Bool
    let action: () -> Void
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovering = false

    var body: some View {
        let dark = colorScheme == .dark
        let reduced = reduceMotion || CueMotion.prefersReduceMotion
        let ink = CueTheme.Swatches.ink.color(dark: dark)
        let inkSecondary = CueTheme.Swatches.inkSecondary.color(dark: dark)
        let accent = CueTheme.Swatches.accent.color(dark: dark)
        let card = CueTheme.Swatches.card.color(dark: dark)
        let shape = CueWobblyRect(
            cornerRadius: CueTheme.Metrics.inputCornerRadius,
            wobble: CueTheme.Metrics.inputWobble,
            seed: CueTheme.seed(for: "settings.nav.\(page.rawValue)"),
            anchored: true
        )

        Button(action: action) {
            HStack(spacing: 9) {
                SettingsIconTile(symbol: page.symbol, tint: isSelected ? accent : ink, size: 22)
                VStack(alignment: .leading, spacing: 1) {
                    Text(page.title)
                        .font(CueTheme.bodyFont(size: 13, weight: isSelected ? .bold : .medium))
                        .foregroundStyle(isSelected ? ink : inkSecondary)
                    if isSelected {
                        CueTitleUnderline(height: 3.5, lineWidth: 2, seed: CueTheme.seed(for: "settings.nav.ul.\(page.rawValue)"))
                            .frame(maxWidth: 92)
                            .transition(.opacity)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background {
                if isSelected {
                    shape.fill(card)
                        .overlay(shape.stroke(accent, lineWidth: CueTheme.Metrics.hairline))
                } else if isHovering {
                    shape.fill(card.opacity(0.65))
                        .overlay(shape.stroke(CueTheme.Swatches.inkFaint.color(dark: dark), lineWidth: 0.9))
                }
            }
            .animation(
                CueMotion.adaptiveFastStart(duration: CueMotion.Timing.quickExit, reduceMotion: reduced),
                value: isHovering
            )
            .animation(
                CueMotion.adaptiveFastStart(duration: CueMotion.Timing.barIn, reduceMotion: reduced),
                value: isSelected
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .accessibilityLabel(page.title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct SidebarResultRow: View {
    let entry: SettingsSearchEntry
    let isSelected: Bool
    let action: () -> Void
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovering = false

    var body: some View {
        let dark = colorScheme == .dark
        let reduced = reduceMotion || CueMotion.prefersReduceMotion
        let ink = CueTheme.Swatches.ink.color(dark: dark)
        let inkSecondary = CueTheme.Swatches.inkSecondary.color(dark: dark)
        let accent = CueTheme.Swatches.accent.color(dark: dark)
        let card = CueTheme.Swatches.card.color(dark: dark)

        Button(action: action) {
            HStack(spacing: 8) {
                SettingsIconTile(symbol: entry.page.symbol, tint: isSelected ? accent : ink, size: 20)
                VStack(alignment: .leading, spacing: 1) {
                    Text(entry.title)
                        .font(CueTheme.bodyFont(size: 12, weight: isSelected ? .bold : .medium))
                        .foregroundStyle(ink)
                        .lineLimit(2)
                    Text(entry.page.title)
                        .font(CueTheme.monoFont(size: 10))
                        .foregroundStyle(inkSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background {
                if isSelected {
                    RoundedRectangle(cornerRadius: 7)
                        .fill(card)
                        .overlay(RoundedRectangle(cornerRadius: 7).stroke(accent, lineWidth: CueTheme.Metrics.hairline))
                } else if isHovering {
                    RoundedRectangle(cornerRadius: 7).fill(card.opacity(0.6))
                }
            }
            .animation(
                CueMotion.adaptiveFastStart(duration: CueMotion.Timing.quickExit, reduceMotion: reduced),
                value: isHovering
            )
            .animation(
                CueMotion.adaptiveFastStart(duration: CueMotion.Timing.barIn, reduceMotion: reduced),
                value: isSelected
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .accessibilityLabel("\(entry.title), in \(entry.page.title)")
    }
}

import SwiftUI

/// The words on the confirmation card: a plain question and what will happen after a yes. `SafetyGate` writes its summaries
/// and reasons for the log; this turns them into words anyone can read. A command or a script is never shown: the card says
/// what it does (`PlainWords`). A reason it does not know is shown as it is, so a new warning is never hidden.
struct ConfirmCopy: Equatable {
    var title: String
    var message: String
    /// The text of a message, or what a dialog says.
    var detail: String
    /// What Cue says out loud. For a message it is always the same question, without any of the words that send it: the
    /// microphone may hear it.
    var spoken: String
    var allow = "Allow"
    var deny = "Deny"
    /// A message that is typed and waits: any answer will do.
    var isMessage: Bool
    /// An ordinary message: Cue just asks, in its own words, and there is no card with Allow and Deny.
    var isLight = false

    static let messageQuestion = "How does that look?"

    init(_ pending: PendingConfirmation) {
        self.init(summary: pending.summary, reason: pending.reason, preview: pending.commandPreview, isMessage: pending.isMessage,
                  isSensitive: pending.isSensitive, plain: pending.plain, question: pending.question)
    }

    init(summary: String, reason: String, preview: String, isMessage: Bool = false, isSensitive: Bool = false, plain: PlainWords? = nil, question: String? = nil) {
        let summary = summary.trimmingCharacters(in: .whitespacesAndNewlines)
        let preview = preview.trimmingCharacters(in: .whitespacesAndNewlines)
        self.isMessage = isMessage
        if isMessage {
            let isPost = summary.lowercased().hasPrefix("post")
            // Where it goes. The usual reason says nothing the question does not.
            let place = summary.range(of: " in ").map { String(summary[$0.upperBound...]) }
                ?? summary.range(of: " to ").map { String(summary[$0.upperBound...]) } ?? ""
            detail = preview
            spoken = Self.messageQuestion
            isLight = !isSensitive
            if isSensitive {
                title = isPost ? "Post this?" : "Send this?"
                message = [place, Self.explanation(reason)].filter { !$0.isEmpty }.joined(separator: "\n")
            } else {
                title = question ?? Self.messageQuestion
                message = place
                allow = isPost ? "Post" : "Send"
                deny = "Not now"
            }
            return
        }
        let asked = Self.question(summary, hasPreview: !preview.isEmpty, plain: plain)
        title = asked.text
        spoken = asked.text
        // The title says it already, or it is an address, a path or a key.
        detail = asked.showsDetail && !asked.text.contains(preview) && !CommandFacts.looksLikeCode(preview) ? preview : ""
        message = Self.explanation(reason)
        if let plain, !asked.isTool {
            message = plain.explanation(leavingOut: asked.said)
            if message.isEmpty { message = Self.explanation(reason) }
        }
    }

    /// What the model says with a message it is about to send, when that is one short question about it.
    static func ownQuestion(from say: String?) -> String? {
        let text = (say ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return text.hasSuffix("?") && text.count <= 120 ? text : nil
    }

    /// The question, whether what is behind it may be shown below it, and which effect the question names already.
    private struct Question {
        var text: String
        var showsDetail = false
        var said: String?
        var isTool = false
    }

    private static func question(_ summary: String, hasPreview: Bool, plain: PlainWords?) -> Question {
        let low = summary.lowercased()
        func rest(_ prefix: String) -> String? {
            guard low.hasPrefix(prefix) else { return nil }
            let tail = summary.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
            return tail.isEmpty ? nil : tail
        }
        /// What a command is for in the model's words, else the first thing it does, else a question that promises nothing.
        func doing(_ otherwise: String, before lead: String = "") -> Question {
            if lead.isEmpty, let purpose = plain?.purpose { return Question(text: purpose + "?") }
            guard let first = plain?.effects.first else { return Question(text: otherwise) }
            let words = lead + first
            return Question(text: words.prefix(1).uppercased() + words.dropFirst() + "?", said: first)
        }
        if low == "run applescript action" { return doing("Let Cue do this on your Mac?") }
        if low == "run browser script" { return doing("Let Cue work on this page?") }
        if low == "watch screen" { return Question(text: "Keep watching your screen?", showsDetail: true) }
        if low == "schedule a reminder" { return Question(text: "Set this reminder?", showsDetail: true) }
        if low == "search contacts" { return Question(text: "Search your contacts?") }
        if low == "read calendar events" { return Question(text: "Read your calendar?") }
        if hasPreview, low.hasPrefix("run "), !low.hasPrefix("run shortcut"), let colon = summary.firstIndex(of: ":") {
            // "Run Terminal input", "Run in python", or a command that no window shows.
            let place = summary[..<colon].dropFirst("run ".count)
            if let app = place.range(of: " input").map({ place[..<$0.lowerBound] }) { return doing("Run what Cue types in \(app)?") }
            if place.lowercased().hasPrefix("in ") { return Question(text: "Run what Cue types in \(place.dropFirst(3))?") }
            return doing("Let Cue do this on your Mac?")
        }
        if hasPreview, let tail = rest("open "), let end = tail.range(of: " and run:") {
            return doing("Open \(tail[..<end.lowerBound]) and start something there?", before: "open \(tail[..<end.lowerBound]) and ")
        }
        if hasPreview, rest("schedule:") != nil { return Question(text: "Do this later, by itself?", showsDetail: true) }
        if hasPreview, let tail = rest("type into "), let colon = tail.firstIndex(of: ":") {
            return Question(text: "Let Cue type into \(tail[..<colon])?")
        }
        if hasPreview, let tail = rest("send to "), let colon = tail.firstIndex(of: ":") {
            return Question(text: "Send this to \(tail[..<colon])?", showsDetail: true)
        }
        if let app = rest("press return in ") ?? rest("press enter in ") { return Question(text: "Run what is typed in \(app)?") }
        if low.hasPrefix("press "), let keys = rest("press ").flatMap({ $0.range(of: " in ") != nil ? $0 : nil }), let place = keys.range(of: " in ") {
            let app = keys[place.upperBound...]
            if low.hasPrefix("press cmd+delete in finder") { return Question(text: "Move this to the Trash?") }
            return Question(text: keys[..<place.lowerBound].lowercased().hasSuffix("+v") ? "Paste into \(app)?" : "Run what is typed in \(app)?")
        }
        if let place = rest("send in ") { return Question(text: "Send this in \(place)?", showsDetail: true) }
        if let host = rest("open url on ") ?? rest("open local url ") { return Question(text: "Open \(host)?") }
        if let host = rest("fetch ") { return Question(text: "Read \(host)?") }
        if let file = rest("read ") { return Question(text: "Read “\(file)”?") }
        if let item = rest("menu ") { return Question(text: "Choose \(curly(item))?") }
        if let tail = rest("mcp "), let colon = tail.firstIndex(of: ":") {
            let tool = CommandFacts.spaced(tail[tail.index(after: colon)...].trimmingCharacters(in: .whitespaces))
            return Question(text: "\(plain?.purpose ?? "Use “\(tool)” from \(CommandFacts.spaced(String(tail[..<colon])))")?", showsDetail: true, isTool: true)
        }
        if let name = rest("run shortcut ") { return Question(text: "Run the \(curly(name)) shortcut?") }
        if low == "press cmd+shift+delete" { return Question(text: "Clear or delete everything here?") }
        if low == "press cmd+q" { return Question(text: "Quit this app?") }
        guard let last = summary.last else { return Question(text: "Go ahead?") }
        return Question(text: curly(summary) + ("?!".contains(last) ? "" : "?"), showsDetail: true)
    }

    /// Straight quotes around a name become curly ones.
    private static func curly(_ text: String) -> String {
        var open = false
        return String(text.map { ch -> Character in
            guard ch == "\"" else { return ch }
            open.toggle()
            return open ? "“" : "”"
        })
    }

    /// The more serious a warning, the earlier it is matched.
    private static let explanations: [(match: [String], text: String)] = [
        (["submits a form"], "This sends the form. You may not be able to take it back."),
        (["agrees to a dialog"], "That is what the window says. You may not be able to take it back."),
        (["url data exfiltration"], "This link may carry your information to another site."),
        (["encoded-looking subdomain"], "This link looks suspicious, and you didn’t ask for it."),
        (["unrequested", "did not ask for"], "You didn’t ask for this site. It came up while Cue was reading a page."),
        (["cookies/storage"], "It can read or send information from this page."),
        (["private-network"], "This address may be on your own network. It came up while Cue was reading a page."),
        (["after web", "web-tainted", "after viewing", "after reading web", "web or message content"],
         "Cue was just reading a page or message, so it’s checking that this is really what you want."),
        (["irreversible delete"], "This can’t be undone."),
        (["to trash"], "You can still get it back from the Trash."),
        (["moving or renaming"], "This moves or renames a file on your computer."),
        (["apple shortcut"], "A shortcut can do anything it was built to do."),
        (["mcp tool"], "This uses a tool outside Cue."),
        (["run later by itself"], "Cue will run it later without asking again."),
        (["follow-up command"], "When it sees what you described, Cue will act on it."),
        (["ui action", "menu item"], "This might send, delete or pay for something."),
        (["data-exfiltrating"], "This could delete something, change your computer or send your information elsewhere."),
        (["destructive", "applescript"], "This could delete or change something on your computer."),
        (["metacharacters", "non-read-only", "buffered command"], "This could change something on your computer.")
    ]

    private static func explanation(_ reason: String) -> String {
        let low = reason.lowercased()
        return explanations.first { $0.match.contains(where: low.contains) }?.text
            ?? reason.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// The card next to the bar when Cue needs a yes: one question, two crisp Scribble buttons. The buttons carry the same
/// words the user can say out loud. "Always allow" is click only, because a misheard word must not become a
/// lasting yes.
struct ConfirmCard: View {
    nonisolated static let width: CGFloat = 340
    /// An ordinary message is a question in the look and the width of Cue's other replies.
    nonisolated static let lightWidth: CGFloat = StatusPillController.compactBarWidth

    nonisolated static func width(for pending: PendingConfirmation) -> CGFloat {
        pending.isMessage && !pending.isSensitive ? lightWidth : width
    }

    let copy: ConfirmCopy
    /// False for the first moment, so a click meant for something else cannot approve it.
    let isReady: Bool
    let canSay: Bool
    var answer: QuestionAnswer = .none
    /// Cue's answer to what the user asked about the card.
    var reply: String?
    let onDeny: () -> Void
    let onAllow: () -> Void
    /// `nil` when the action must be asked about every time.
    let onAlwaysAllow: (() -> Void)?

    /// Accent color preserved as a shared token for confirmation ticks (`TickBadge`).
    static let green = CueTheme.Swatches.accent.color
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// How tall the card is for this text.
    @MainActor
    static func height(copy: ConfirmCopy, canSay: Bool, canAlwaysAllow: Bool, reply: String? = nil) -> CGFloat {
        let card = ConfirmCard(copy: copy, isReady: true, canSay: canSay, reply: reply, onDeny: {}, onAllow: {},
                               onAlwaysAllow: canAlwaysAllow ? {} : nil)
        return ceil(NSHostingView(rootView: card).fittingSize.height)
    }

    var body: some View {
        let reduced = reduceMotion || CueMotion.prefersReduceMotion
        let replyTransition: AnyTransition = reduced
            ? .opacity
            : .opacity.combined(with: .move(edge: .top))

        VStack(spacing: 8) {
            if copy.isLight {
                light.transition(.opacity)
            } else {
                card.transition(.opacity)
            }
            if let reply {
                below(reply)
                    .transition(replyTransition)
            }
        }
        .animation(
            CueMotion.adaptiveFastStart(duration: CueMotion.Timing.morph, reduceMotion: reduced),
            value: copy.isLight
        )
        .animation(
            CueMotion.adaptiveFastStart(duration: CueMotion.Timing.panel, reduceMotion: reduced),
            value: reply != nil
        )
        .animation(
            CueMotion.adaptiveFastStart(duration: CueMotion.Timing.barIn, reduceMotion: reduced),
            value: answer
        )
        .opacity(answer.isLeaving ? 0 : 1)
        .scaleEffect(answer.isLeaving && !reduced ? 0.96 : 1, anchor: .top)
        .animation(
            answer.isLeaving ? CueMotion.adaptiveExit(duration: min(QuestionAnswer.leaveSeconds, CueMotion.Timing.cap), reduceMotion: reduced) : nil,
            value: answer.isLeaving
        )
        .allowsHitTesting(!answer.isYes)
    }

    private func below(_ reply: String) -> some View {
        let dark = colorScheme == .dark
        return CueScribbleCard(
            cornerRadius: CueTheme.Metrics.cornerRadius,
            shadowOffset: CueTheme.Metrics.compactShadowOffset,
            lineWidth: CueTheme.Metrics.line,
            padding: 12,
            seed: CueTheme.seed(for: "confirm.reply")
        ) {
            Text(reply)
                .font(CueTheme.bodyFont(size: 13.5, weight: .medium))
                .lineSpacing(2.5)
                .foregroundStyle(CueTheme.Swatches.ink.color(dark: dark))
                .lineLimit(7)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(width: copy.isLight ? Self.lightWidth : Self.width)
        .accessibilityLabel("Cue: \(reply)")
    }

    private var card: some View {
        let dark = colorScheme == .dark
        let ink = CueTheme.Swatches.ink.color(dark: dark)
        let inkSecondary = CueTheme.Swatches.inkSecondary.color(dark: dark)

        return ZStack(alignment: .topTrailing) {
            // Vertical Cue mascot peeking over the top-right edge of the card.
            CueMark(size: 48, pose: .confirming)
                .padding(.trailing, 24)
                .offset(y: -4)

            CueScribbleCard(
                cornerRadius: CueTheme.Metrics.floatingCornerRadius,
                shadowOffset: CueTheme.Metrics.shadowOffset,
                lineWidth: CueTheme.Metrics.line,
                padding: 18,
                seed: CueTheme.seed(for: "confirm.card")
            ) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(copy.title)
                        .font(CueTheme.titleFont(size: 17))
                        .foregroundStyle(ink)
                        .lineLimit(4)
                        .fixedSize(horizontal: false, vertical: true)

                    CueTitleUnderline(
                        height: 6,
                        lineWidth: CueTheme.Metrics.marker,
                        seed: CueTheme.seed(for: "confirm.title.underline")
                    )
                    .padding(.top, 3)

                    if !copy.message.isEmpty {
                        Text(copy.message)
                            .font(CueTheme.bodyFont(size: 13))
                            .foregroundStyle(inkSecondary)
                            .lineSpacing(1.5)
                            .lineLimit(5)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 8)
                    }

                    if !copy.detail.isEmpty {
                        detail(maxHeight: 104).padding(.top, 12)
                    }

                    buttons.padding(.top, 16)

                    if canSay {
                        Text(copy.isMessage ? "Say “yes”, or tell me what to change." : "Say “allow” or “go ahead”, or ask me about it.")
                            .font(CueTheme.bodyFont(size: 11.5))
                            .foregroundStyle(inkSecondary)
                            .frame(maxWidth: .infinity)
                            .padding(.top, 12)
                    }
                }
            }
            .padding(.top, 32)
        }
        .frame(width: Self.width)
    }

    /// "How does that look?" with the message below it. The answer is said; the buttons are there for the mouse.
    private var light: some View {
        let dark = colorScheme == .dark
        let ink = CueTheme.Swatches.ink.color(dark: dark)
        let inkSecondary = CueTheme.Swatches.inkSecondary.color(dark: dark)

        return ZStack(alignment: .topTrailing) {
            CueMark(size: 36, pose: .confirming)
                .padding(.trailing, 18)
                .offset(y: -2)

            CueScribbleCard(
                cornerRadius: CueTheme.Metrics.cornerRadius,
                shadowOffset: CueTheme.Metrics.compactShadowOffset,
                lineWidth: CueTheme.Metrics.line,
                padding: 14,
                seed: CueTheme.seed(for: "confirm.light")
            ) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(copy.title)
                        .font(CueTheme.titleFont(size: 14.5))
                        .lineSpacing(2)
                        .foregroundStyle(ink)
                        .lineLimit(4)
                        .fixedSize(horizontal: false, vertical: true)

                    CueTitleUnderline(
                        height: 5,
                        lineWidth: 2.2,
                        seed: CueTheme.seed(for: "confirm.light.underline")
                    )
                    .padding(.top, 2)

                    if !copy.detail.isEmpty {
                        detail(maxHeight: 168).padding(.top, 9)
                    }

                    HStack(spacing: 8) {
                        if !copy.message.isEmpty {
                            Text(copy.message)
                                .font(CueTheme.monoFont(size: 11))
                                .foregroundStyle(inkSecondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .help(copy.message)
                        }
                        Spacer(minLength: 4)
                        Button(copy.deny, action: onDeny)
                            .buttonStyle(CueScribbleButtonStyle(
                                variant: .secondary,
                                isCompact: true,
                                seed: CueTheme.seed(for: "confirm.light.deny")
                            ))
                            .help("Control Option Escape")

                        Button(action: onAllow) {
                            allowLabel(copy.allow, isTicked: answer.isYesOnce, isSmall: true)
                        }
                        .buttonStyle(CueScribbleButtonStyle(
                            variant: .primary,
                            isCircled: answer == .heard,
                            isCompact: true,
                            seed: CueTheme.seed(for: "confirm.light.allow")
                        ))
                        .opacity(isReady ? 1 : 0.6)
                        .help("Control Option Return")
                    }
                    .animation(
                        reduceMotion ? nil : CueMotion.fastStart(duration: CueMotion.Timing.barIn),
                        value: isReady
                    )
                    .padding(.top, 10)
                }
            }
            .padding(.top, 24)
        }
        .frame(width: Self.lightWidth)
    }

    private var buttons: some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                Button(action: onDeny) {
                    Text(copy.deny)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(CueScribbleButtonStyle(
                    variant: .secondary,
                    seed: CueTheme.seed(for: "confirm.deny")
                ))
                .help("Control Option Escape")
                .accessibilityLabel(copy.deny)

                Button(action: onAllow) {
                    allowLabel(copy.allow, isTicked: answer.isYesOnce, isSmall: false)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(CueScribbleButtonStyle(
                    variant: .primary,
                    isCircled: answer == .heard,
                    seed: CueTheme.seed(for: "confirm.allow")
                ))
                .opacity(isReady ? 1 : 0.6)
                .help("Control Option Return")
                .accessibilityLabel(copy.isMessage ? copy.allow : "Allow once")
            }
            if let onAlwaysAllow {
                Button(action: onAlwaysAllow) {
                    allowLabel("Always allow", isTicked: answer.isYesAlways, isSmall: true)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(CueScribbleButtonStyle(
                    variant: .secondary,
                    isCircled: answer.isYesAlways,
                    isCompact: true,
                    seed: CueTheme.seed(for: "confirm.always")
                ))
                .opacity(isReady ? 1 : 0.6)
                .help("Cue won’t ask about this again. Change it in Settings, under Privacy & Safety.")
                .accessibilityLabel("Always allow. Cue will not ask about this again.")
            }
        }
        .animation(
            reduceMotion ? nil : CueMotion.fastStart(duration: CueMotion.Timing.barIn),
            value: isReady
        )
    }

    private func allowLabel(_ title: String, isTicked: Bool, isSmall: Bool) -> some View {
        let dark = colorScheme == .dark
        let reduced = reduceMotion || CueMotion.prefersReduceMotion
        let tickColor = isSmall ? CueTheme.Swatches.accent.color(dark: dark) : CueTheme.Swatches.onInk.color(dark: dark)
        return Text(title)
            .lineLimit(1)
            .opacity(isTicked ? 0 : 1)
            .animation(
                CueMotion.adaptiveFastStart(duration: CueMotion.Timing.barIn, reduceMotion: reduced),
                value: isTicked
            )
            .overlay {
                Tick()
                    .trim(from: 0, to: isTicked ? 1 : 0)
                    .stroke(tickColor, style: StrokeStyle(lineWidth: isSmall ? 2.2 : 2.6, lineCap: .round, lineJoin: .round))
                    .frame(width: isSmall ? 12 : 15, height: isSmall ? 9 : 11)
                    .opacity(isTicked ? 1 : 0)
                    .animation(
                        isTicked ? CueMotion.adaptiveFastStart(duration: CueMotion.Timing.panel, reduceMotion: reduced) : nil,
                        value: isTicked
                    )
            }
    }

    /// A long message scrolls, so nothing in it is ever cut off unseen.
    @ViewBuilder
    private func detail(maxHeight: CGFloat) -> some View {
        let dark = colorScheme == .dark
        let paper = CueTheme.Swatches.paper.color(dark: dark)
        let ink = CueTheme.Swatches.ink.color(dark: dark)
        let inkFaint = CueTheme.Swatches.inkFaint.color(dark: dark)
        let boxShape = CueWobblyRect(
            cornerRadius: CueTheme.Metrics.inputCornerRadius,
            wobble: CueTheme.Metrics.inputWobble,
            seed: CueTheme.seed(for: "confirm.detail"),
            anchored: true
        )
        let text = Text(copy.detail)
            .font(CueTheme.bodyFont(size: 12.5))
            .foregroundStyle(ink)
            .lineSpacing(2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, copy.isLight ? 10 : 12)
            .padding(.vertical, copy.isLight ? 8 : 10)
        ViewThatFits(in: .vertical) {
            text
            ScrollView { text }
        }
        .frame(maxHeight: maxHeight)
        .fixedSize(horizontal: false, vertical: true)
        .background {
            boxShape.fill(paper)
            boxShape.stroke(inkFaint, lineWidth: CueTheme.Metrics.hairline)
        }
        .accessibilityLabel(copy.detail)
    }
}

/// Scribble confirmation tick badge where there is no button to mark accepted.
struct TickBadge: View {
    let isTicked: Bool
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let dark = colorScheme == .dark
        let shape = CueWobblyRect(
            cornerRadius: CueTheme.Metrics.compactCornerRadius,
            wobble: CueTheme.Metrics.toggleWobble,
            seed: CueTheme.seed(for: "tick.badge"),
            anchored: true
        )
        Tick()
            .trim(from: 0, to: isTicked ? 1 : 0)
            .stroke(CueTheme.Swatches.onInk.color(dark: dark), style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
            .frame(width: 12, height: 9)
            .animation(
                isTicked && !reduceMotion ? CueMotion.fastStart(duration: CueMotion.Timing.panel) : nil,
                value: isTicked
            )
            .frame(width: 44, height: 24)
            .background {
                shape.fill(CueTheme.Swatches.accent.color(dark: dark))
                shape.stroke(CueTheme.Swatches.ink.color(dark: dark), lineWidth: CueTheme.Metrics.hairline)
            }
            .scaleEffect(isTicked || reduceMotion ? 1 : 0.85)
            .opacity(isTicked ? 1 : 0)
            .animation(
                isTicked && !reduceMotion ? CueMotion.fastStart(duration: CueMotion.Timing.overlayIn) : nil,
                value: isTicked
            )
            .accessibilityHidden(true)
    }
}

/// A tick, drawn from its short end.
private struct Tick: Shape {
    func path(in rect: CGRect) -> Path {
        Path { p in
            p.move(to: CGPoint(x: rect.minX, y: rect.minY + rect.height * 0.55))
            p.addLine(to: CGPoint(x: rect.minX + rect.width * 0.36, y: rect.maxY))
            p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        }
    }
}

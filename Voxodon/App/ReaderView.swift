// Voxodon. Copyright (c) 2026 William D'angelo (Furball).
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0. See LICENSE.md and NOTICE.

import SafariServices
import SwiftUI

/// The main screen: three zones stacked top to bottom.
///
/// With VoiceOver, each zone is one element: swipe right/left moves between them, swipe
/// up/down moves within one, double tap does it, double tap and hold replies, a two-finger
/// double tap starts or stops auto reading, and the two-finger scrub goes back.
/// Without VoiceOver, the whole screen takes the same gestures and Voxodon speaks for itself.
struct ReaderView: View {
    @Environment(Session.self) private var session
    @State private var reader: Reader
    @State private var voiceOver = UIAccessibility.isVoiceOverRunning
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @AppStorage(ReaderView.hintsKey) private var hints = true

    static let hintsKey = "gestureHints"

    /// A gesture hint, unless the listener turned hints off in Settings.
    private func hint(_ text: String) -> Text { Text(hints ? text : "") }
    @AccessibilityFocusState private var focus: Reader.Zone?

    init(session: Session) {
        _reader = State(initialValue: Reader(session: session))
    }

    /// The same screen running a given reader (the practice tutorial uses this).
    init(reader: Reader) {
        _reader = State(initialValue: reader)
    }

    var body: some View {
        VStack(spacing: 0) {
            keyboardShortcuts
            header
            postZone
                .accessibilityFocused($focus, equals: .post)
            actionsZone
                .accessibilityFocused($focus, equals: .actions)
            menuZone
                .accessibilityFocused($focus, equals: .menu)
        }
        .background(Color.voxPaper.ignoresSafeArea())
        .overlay {
            if !voiceOver {
                GestureSurface(reader: reader).ignoresSafeArea()
            }
        }
        .task { await session.loadProfile(); await reader.load(announce: true) }
        .task { await reader.watchNotifications() }
        .task {
            // Natural voices first: if this iPhone only has standard ones, say how to get better once.
            guard !UIAccessibility.isVoiceOverRunning else { return }
            VoiceCatalog.shared.load {
                let key = "toldAboutNaturalVoices"
                guard !VoiceCatalog.shared.hasNaturalVoice, !UserDefaults.standard.bool(forKey: key) else { return }
                UserDefaults.standard.set(true, forKey: key)
                Speaker.shared.say("Tip: Voxodon sounds much more natural with an Enhanced or Premium voice. You can download one in the iPhone's Settings, under Accessibility, Spoken Content, Voices, then choose it in Voxodon's settings.", interrupt: false)
            }
        }
        #if VOXODON_PUSH
        // A tapped notification opens Notifications.
        .onChange(of: AppRouter.shared.openNotifications) { _, wanted in
            if wanted { AppRouter.shared.openNotifications = false; reader.open(.notifications) }
        }
        .onAppear {
            if AppRouter.shared.openNotifications { AppRouter.shared.openNotifications = false; reader.open(.notifications) }
        }
        #endif
        .onReceive(NotificationCenter.default.publisher(for: UIAccessibility.voiceOverStatusDidChangeNotification)) { _ in
            voiceOver = UIAccessibility.isVoiceOverRunning
        }
        // VoiceOver focus and the reader's zone follow each other.
        .onChange(of: focus) { _, new in
            if let new, new != reader.zone { reader.setZone(new, speak: false) }
        }
        .onChange(of: reader.zone) { _, new in
            if voiceOver, focus != new { focus = new }
        }
        .onChange(of: reader.screens) { _, _ in if voiceOver { focus = .post } }
        .sheet(item: $reader.composing) { request in
            ComposeSheet(request: request, reader: reader)
        }
        // Mute, block and report always ask first, and say plainly what will happen.
        .confirmationDialog(moderationTitle, isPresented: Binding(get: { reader.moderating != nil },
                                                                  set: { if !$0 { reader.moderating = nil } }),
                            titleVisibility: .visible, presenting: reader.moderating) { request in
            switch request.action {
            case .report:
                ForEach(MastodonClient.ReportReason.allCases) { reason in
                    Button(reason.title) { reader.moderate(request, reason: reason) }
                }
            case .mute: Button("Mute") { reader.moderate(request) }
            case .unmute: Button("Unmute") { reader.moderate(request) }
            case .block: Button("Block", role: .destructive) { reader.moderate(request) }
            case .unblock: Button("Unblock") { reader.moderate(request) }
            default: EmptyView()
            }
            Button("Cancel", role: .cancel) { reader.moderating = nil }
        } message: { request in
            Text(moderationMessage(request))
        }
        .sheet(item: $reader.voiceReplying) { request in
            VoiceReplySheet(replyTo: request.replyTo, reader: reader)
        }
        .sheet(isPresented: $reader.searching) {
            SearchSheet(reader: reader)
        }
        .sheet(isPresented: $reader.showingTips) { TipJarSheet() }
        .sheet(isPresented: $reader.showingSettings) {
            SettingsSheet(reader: reader)
        }
        .sheet(item: Binding(get: { reader.openingLink.map(IdentifiedURL.init) }, set: { reader.openingLink = $0?.url })) {
            SafariView(url: $0.url).ignoresSafeArea()
        }
    }

    // MARK: Keyboard

    /// For hardware keyboards and braille displays (and Full Keyboard Access): arrows move,
    /// space or return does the chosen thing, R replies, A starts or stops auto reading,
    /// Escape goes back. Invisible, and hidden from VoiceOver, which has its own commands.
    private var keyboardShortcuts: some View {
        HStack {
            Button("") { reader.step(1) }.keyboardShortcut(.downArrow, modifiers: [])
            Button("") { reader.step(-1) }.keyboardShortcut(.upArrow, modifiers: [])
            Button("") { reader.moveZone(1) }.keyboardShortcut(.rightArrow, modifiers: [])
            Button("") { reader.moveZone(-1) }.keyboardShortcut(.leftArrow, modifiers: [])
            Button("") { reader.activate() }.keyboardShortcut(.space, modifiers: [])
            Button("") { reader.activate() }.keyboardShortcut(.return, modifiers: [])
            Button("") { reader.reply() }.keyboardShortcut("r", modifiers: [])
            Button("") { reader.toggleAuto() }.keyboardShortcut("a", modifiers: [])
            Button("") { reader.back() }.keyboardShortcut(.escape, modifiers: [])
        }
        .frame(width: 0, height: 0)
        .opacity(0)
        .accessibilityHidden(true)
    }

    // MARK: Mute, block, report

    private var moderationTitle: String {
        guard let r = reader.moderating else { return "" }
        let name = Speech.clean(r.account.displayName).isEmpty ? r.account.username : Speech.clean(r.account.displayName)
        switch r.action {
        case .mute: return "Mute \(name)?"
        case .unmute: return "Unmute \(name)?"
        case .block: return "Block \(name)?"
        case .unblock: return "Unblock \(name)?"
        case .report: return r.status == nil ? "Why are you reporting \(name)?" : "Why are you reporting this post?"
        default: return ""
        }
    }

    private func moderationMessage(_ r: ModerationRequest) -> String {
        switch r.action {
        case .mute: return "You won't hear their posts or boosts. They won't know, and you can unmute them from their profile."
        case .block: return "Neither of you will see the other's posts, and they'll stop following you. You can unblock them from their profile."
        case .report: return "Your server's moderators will see the report\(r.account.acct.contains("@") ? ", and it's passed on to their server too" : ""). They won't be told who sent it."
        default: return ""
        }
    }

    // MARK: Zones

    private var header: some View {
        HStack {
            Text(reader.practice ? "Practice" : reader.screen.title).font(.vox(28, .bold))
            Spacer()
            if reader.autoMode {
                Label("Auto", systemImage: "play.fill").font(.vox(17, .semibold))
            }
            if !reader.items.isEmpty {
                Text("\(reader.index + 1) of \(reader.items.count)").font(.vox(17)).monospacedDigit()
            }
        }
        .foregroundStyle(Color.voxInk)
        .padding(.horizontal, 20).padding(.vertical, 12)
        .accessibilityHidden(true)      // the post zone's own name says all this
    }

    private var postPanel: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    let pieces = reader.currentPieces
                    if pieces.isEmpty {
                        Text(reader.postValue).font(.vox(24))
                    } else {
                        ForEach(pieces) { piece in
                            transcriptPiece(piece, speaking: piece.id == reader.speakingPiece)
                                .id(piece.id)
                                .padding(.top, piece.firstOfLine ? 10 : 0)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(20)
            }
            // The text follows the voice: the sentence being read is kept in view.
            .onChange(of: reader.speakingPiece) { _, id in
                guard let id else { return }
                // With Reduce Motion, the text jumps to the sentence instead of gliding.
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.35)) { proxy.scrollTo(id, anchor: .center) }
            }
            .onChange(of: reader.index) { _, _ in
                if let first = reader.currentPieces.first?.id { proxy.scrollTo(first, anchor: .top) }
            }
        }
        .foregroundStyle(Color.voxInk)
        .zoneFrame(selected: reader.zone == .post)
    }

    /// The post zone as VoiceOver, Voice Control and Switch Control see it.
    private var postZone: some View {
        postPanel
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(reader.positionLabel)
        .accessibilityValue(reader.postAccessibilityValue)
        .accessibilityHint(hint("Swipe up or down for the next or previous post. Double tap to like. Double tap and hold to reply. Swipe right for actions."))
        // Voice Control: say "tap Post", or the action names ("Next post", "Like").
        .accessibilityInputLabels(["Post", "Posts", reader.screen.title])
        .accessibilityAdjustableAction { direction in
            reader.zone = .post
            reader.step(direction == .increment ? 1 : -1)
        }
        .accessibilityAction { reader.zone = .post; reader.activate() }
        .accessibilityAction(named: "Reply") { reader.reply() }
        .accessibilityAction(named: "Next post") { reader.zone = .post; reader.step(1) }
        .accessibilityAction(named: "Previous post") { reader.zone = .post; reader.step(-1) }
        .accessibilityAction(named: "Like") { reader.zone = .post; reader.activate() }
        .accessibilityAction(named: "Read it again") { reader.readCurrent() }
        .accessibilityAction(.magicTap) { reader.toggleAuto() }
        .accessibilityAction(.escape) { reader.back() }
        .onLongPressGesture(minimumDuration: 0.5) { reader.reply() }   // VoiceOver's double tap and hold
    }

    /// The transcript: what's being said, written large, with a mark for the kind of line.
    /// One piece of the transcript: a line, or a sentence of a long one. The piece being read
    /// is shown inverted, so low-vision readers can follow along.
    private func transcriptPiece(_ piece: Reader.Piece, speaking: Bool) -> some View {
        let line = piece.line
        return HStack(alignment: .firstTextBaseline, spacing: 10) {
            if let symbol = symbol(for: line) {
                Image(systemName: symbol).font(.vox(20, .semibold)).frame(width: 26)
                    .opacity(piece.firstOfLine ? 1 : 0)
            }
            Text(piece.text)
                .font(.vox(line.part == .intro ? 22 : (line.part == .body ? 26 : 21), line.part == .intro ? .semibold : .regular))
                .foregroundStyle(speaking ? Color.voxPaper : (line.part == .counts ? Color.voxDim : Color.voxInk))
                .fixedSize(horizontal: false, vertical: true)
                // The same padding whether highlighted or not, so the text never rewraps as the
                // highlight moves; only the colors change.
                .padding(.horizontal, 6)
                .background(speaking ? Color.voxInk : Color.clear)
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.15), value: speaking)
    }

    private func symbol(for line: NarrationLine) -> String? {
        switch line.part {
        case .warning: return "exclamationmark.triangle"
        case .media: return "photo"
        case .link: return "link"
        case .poll: return "chart.bar"
        case .quote: return "quote.bubble"
        default: return nil
        }
    }

    private var actionsZone: some View {
        zoneBar(title: "Actions", value: reader.actionValue, selected: reader.zone == .actions)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Actions")
            .accessibilityValue(reader.actionValue)
            .accessibilityHint(hint("Swipe up or down to choose, double tap to do it. Swipe right for the menu, left for the post."))
            .accessibilityInputLabels(["Actions"])
            .accessibilityAction(named: "Next action") { reader.zone = .actions; reader.step(1) }
            .accessibilityAction(named: "Previous action") { reader.zone = .actions; reader.step(-1) }
            .accessibilityAdjustableAction { direction in
                reader.zone = .actions
                reader.step(direction == .increment ? 1 : -1)
            }
            .accessibilityAction { reader.zone = .actions; reader.activate() }
            .accessibilityAction(.magicTap) { reader.toggleAuto() }
            .accessibilityAction(.escape) { reader.back() }
    }

    private var menuZone: some View {
        zoneBar(title: "Menu", value: reader.menuValue, selected: reader.zone == .menu)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Menu")
            .accessibilityValue(reader.menuValue)
            .accessibilityHint(hint("Swipe up or down to choose, double tap to open. Swipe left for actions."))
            .accessibilityInputLabels(["Menu"])
            .accessibilityAction(named: "Next menu item") { reader.zone = .menu; reader.step(1) }
            .accessibilityAction(named: "Previous menu item") { reader.zone = .menu; reader.step(-1) }
            .accessibilityAdjustableAction { direction in
                reader.zone = .menu
                reader.step(direction == .increment ? 1 : -1)
            }
            .accessibilityAction { reader.zone = .menu; reader.activate() }
            .accessibilityAction(.magicTap) { reader.toggleAuto() }
            .accessibilityAction(.escape) { reader.back() }
    }

    private func zoneBar(title: String, value: String, selected: Bool) -> some View {
        let large = typeSize.isAccessibilitySize
        return VStack(alignment: .leading, spacing: 4) {
            Text(title.uppercased()).font(.vox(14, .bold)).foregroundStyle(Color.voxDim)
            HStack(alignment: .firstTextBaseline) {
                if !large { Image(systemName: "chevron.up.chevron.down").font(.vox(18)) }
                // Wraps rather than cutting off, however large the text.
                Text(value).font(.vox(22, .semibold))
                    .lineLimit(large ? nil : 2)
                    .minimumScaleFactor(large ? 1 : 0.8)
                    .fixedSize(horizontal: false, vertical: large)
                Spacer(minLength: 0)
            }
        }
        .foregroundStyle(Color.voxInk)
        .padding(.horizontal, 20).padding(.vertical, large ? 10 : 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        // The panels stay big but stop growing at a size that leaves the post room to read.
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .zoneFrame(selected: selected)
    }
}

// MARK: - Look

extension Color {
    /// High contrast in both modes: near-black on white, or white on black.
    static let voxInk = Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? .white : UIColor(white: 0.05, alpha: 1) })
    static let voxPaper = Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? .black : .white })
    static let voxDim = Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 0.75, alpha: 1) : UIColor(white: 0.3, alpha: 1) })
}

extension Font {
    /// Atkinson Hyperlegible, made for low vision, scaled with the reader's text size setting.
    static func vox(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        let face: String
        switch weight {
        case .bold, .heavy, .black: face = "Bold"
        case .semibold: face = "SemiBold"
        case .medium: face = "Medium"
        default: face = "Regular"
        }
        return .custom("AtkinsonHyperlegibleNext-\(face)", size: size, relativeTo: .body)
    }
}

private extension View {
    /// The zone you're in gets a thick border, so low-vision readers can see where they are.
    func zoneFrame(selected: Bool) -> some View {
        self
            .overlay(Rectangle().strokeBorder(Color.voxInk, lineWidth: selected ? 4 : 1).padding(.horizontal, 8))
            .padding(.vertical, 4)
    }
}

private struct IdentifiedURL: Identifiable {
    let url: URL
    var id: String { url.absoluteString }
}

/// Links open in Safari inside the app, which works with VoiceOver and has a Done button.
struct SafariView: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> SFSafariViewController { SFSafariViewController(url: url) }
    func updateUIViewController(_ vc: SFSafariViewController, context: Context) {}
}

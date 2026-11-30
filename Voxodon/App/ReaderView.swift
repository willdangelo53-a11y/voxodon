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
    @AccessibilityFocusState private var focus: Reader.Zone?

    init(session: Session) {
        _reader = State(initialValue: Reader(session: session))
    }

    var body: some View {
        VStack(spacing: 0) {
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
        .sheet(item: $reader.voiceReplying) { request in
            VoiceReplySheet(replyTo: request.replyTo, reader: reader)
        }
        .sheet(isPresented: $reader.searching) {
            SearchSheet(reader: reader)
        }
        .sheet(isPresented: $reader.showingSettings) {
            SettingsSheet(reader: reader)
        }
        .sheet(item: Binding(get: { reader.openingLink.map(IdentifiedURL.init) }, set: { reader.openingLink = $0?.url })) {
            SafariView(url: $0.url).ignoresSafeArea()
        }
    }

    // MARK: Zones

    private var header: some View {
        HStack {
            Text(reader.screen.title).font(.vox(28, .bold))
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

    private var postZone: some View {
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
                withAnimation(.easeInOut(duration: 0.35)) { proxy.scrollTo(id, anchor: .center) }
            }
            .onChange(of: reader.index) { _, _ in
                if let first = reader.currentPieces.first?.id { proxy.scrollTo(first, anchor: .top) }
            }
        }
        .foregroundStyle(Color.voxInk)
        .zoneFrame(selected: reader.zone == .post)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(reader.positionLabel)
        .accessibilityValue(reader.postAccessibilityValue)
        .accessibilityHint("Swipe up or down for the next or previous post. Double tap to like. Double tap and hold to reply. Swipe right for actions.")
        .accessibilityAdjustableAction { direction in
            reader.zone = .post
            reader.step(direction == .increment ? 1 : -1)
        }
        .accessibilityAction { reader.zone = .post; reader.activate() }
        .accessibilityAction(named: "Reply") { reader.reply() }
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
                .padding(.horizontal, speaking ? 6 : 0)
                .background(speaking ? Color.voxInk : Color.clear)
        }
        .animation(.easeInOut(duration: 0.15), value: speaking)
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
            .accessibilityHint("Swipe up or down to choose, double tap to do it. Swipe right for the menu, left for the post.")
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
            .accessibilityHint("Swipe up or down to choose, double tap to open. Swipe left for actions.")
            .accessibilityAdjustableAction { direction in
                reader.zone = .menu
                reader.step(direction == .increment ? 1 : -1)
            }
            .accessibilityAction { reader.zone = .menu; reader.activate() }
            .accessibilityAction(.magicTap) { reader.toggleAuto() }
            .accessibilityAction(.escape) { reader.back() }
    }

    private func zoneBar(title: String, value: String, selected: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title.uppercased()).font(.vox(14, .bold)).foregroundStyle(Color.voxDim)
            HStack {
                Image(systemName: "chevron.up.chevron.down").font(.vox(18))
                Text(value).font(.vox(22, .semibold)).lineLimit(2).minimumScaleFactor(0.7)
                Spacer(minLength: 0)
            }
        }
        .foregroundStyle(Color.voxInk)
        .padding(.horizontal, 20).padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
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

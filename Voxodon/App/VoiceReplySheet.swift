// Voxodon. Copyright (c) 2026 William D'angelo (Furball).
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0. See LICENSE.md and NOTICE.

import SwiftUI

/// Replying by voice: speak, hear it back, then send, say it again, edit it as text, or cancel.
///
/// With VoiceOver off, it starts listening as soon as it opens. With VoiceOver on, one double
/// tap on "Start speaking" begins (so VoiceOver's own speech isn't written down). A pause of
/// about two seconds ends it. Nothing is sent until you double tap Send, whose label says
/// exactly what goes and to whom.
struct VoiceReplySheet: View {
    let replyTo: Status
    let reader: Reader

    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var voice = VoiceInput()
    @State private var heard = ""
    @State private var reviewing = false
    @State private var sending = false
    @State private var visibility = "public"
    @State private var idempotencyKey = UUID().uuidString
    @AccessibilityFocusState private var focus: Field?

    private enum Field: Hashable { case start, stop, send }

    private var name: String {
        let n = Speech.clean(Speech.dropCustomEmoji(replyTo.account.displayName, keepNames: false))
        return n.isEmpty ? replyTo.account.username : n
    }

    private var audience: String {
        switch visibility {
        case "unlisted": return "quiet public"
        case "private": return "their followers and yours"
        case "direct": return "only the people mentioned"
        default: return "public"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("Reply to \(name)").font(.vox(30, .bold)).accessibilityAddTraits(.isHeader)

            switch voice.state {
            case .listening:
                Text(voice.transcript.isEmpty ? "Listening…" : voice.transcript)
                    .font(.vox(28))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityHidden(true)
                Spacer()
                bigButton("Stop listening", filled: true) { voice.stop() }
                    .accessibilityFocused($focus, equals: .stop)
            case .denied(let message), .failed(let message):
                Text(message).font(.vox(22))
                Spacer()
                bigButton("Type it instead", filled: true) { editAsText() }
                bigButton("Cancel", filled: false) { dismiss() }
            case .idle:
                if reviewing {
                    review
                } else {
                    Text("Double tap Start speaking, then say your reply. Pause for a couple of seconds when you're done.")
                        .font(.vox(22))
                    Spacer()
                    bigButton("Start speaking", filled: true) { listen() }
                        .accessibilityAddTraits(.startsMediaSession)
                        .accessibilityFocused($focus, equals: .start)
                    bigButton("Type it instead", filled: false) { editAsText() }
                    bigButton("Cancel", filled: false) { dismiss() }
                }
            }
        }
        .foregroundStyle(Color.voxInk)
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color.voxPaper.ignoresSafeArea())
        .interactiveDismissDisabled(reviewing && !heard.isEmpty)
        .onAppear(perform: prepare)
        .onDisappear { voice.cancel() }
    }

    private var review: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("You said:").font(.vox(20, .semibold)).foregroundStyle(Color.voxDim)
            ScrollView {
                Text(heard).font(.vox(28)).frame(maxWidth: .infinity, alignment: .leading)
            }
            bigButton(sending ? "Sending…" : "Send reply", filled: true) { Task { await send() } }
                .disabled(sending || heard.isEmpty)
                .accessibilityLabel("Send this reply to \(name), \(audience): \(heard)")
                .accessibilityFocused($focus, equals: .send)
            bigButton("Say it again", filled: false) { listen() }
                .accessibilityAddTraits(.startsMediaSession)
            bigButton("Edit it as text", filled: false) { editAsText() }
            bigButton("Cancel", filled: false) { dismiss() }
        }
    }

    private func bigButton(_ title: String, filled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.vox(24, .bold))
                .foregroundStyle(filled ? Color.voxPaper : Color.voxInk)
                .frame(maxWidth: .infinity, minHeight: 64)
                .background(filled ? Color.voxInk : Color.clear)
                .overlay(Rectangle().strokeBorder(Color.voxInk, lineWidth: 2))
        }
    }

    // MARK: Steps

    private func prepare() {
        visibility = ["private", "direct"].contains(replyTo.visibility ?? "")
            ? (replyTo.visibility ?? "public") : (session.me?.source?.privacy ?? "public")
        voice.onFinished = { text in finished(text) }
        if Speaker.shared.voiceOverOn {
            Speaker.shared.say("Reply to \(name). Double tap Start speaking, then say your reply.")
            focus = .start
        } else {
            Speaker.shared.stop()
            listen()
        }
    }

    private func listen() {
        Speaker.shared.stop()
        reviewing = false
        SoundPlayer.shared.play(.listening)
        Haptics.tap()
        Task {
            // Let the sound finish so it isn't written down.
            try? await Task.sleep(nanoseconds: 350_000_000)
            await voice.start()
            if case .denied(let m) = voice.state { Speaker.shared.say(m) }
            if case .failed(let m) = voice.state { Speaker.shared.say(m) }
        }
    }

    private func finished(_ text: String) {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        heard = words
        idempotencyKey = UUID().uuidString
        SoundPlayer.shared.play(.toActions)
        guard !words.isEmpty else {
            reviewing = false
            Speaker.shared.say("I didn't catch anything. Double tap Start speaking to try again.")
            focus = .start
            return
        }
        reviewing = true
        Speaker.shared.say("You said: \(words). Double tap Send to send it to \(name), \(audience). Or say it again, or edit it as text.")
        focus = .send
    }

    private func editAsText() {
        let text = heard
        dismiss()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            reader.composing = ComposeRequest(replyTo: replyTo, text: text)
        }
    }

    private func send() async {
        guard let client = session.client, !heard.isEmpty else { return }
        sending = true
        defer { sending = false }
        // Mastodon only notifies people who are mentioned, so the reply starts with their names.
        var seen = Set<String>()
        let mentions = ([replyTo.account.acct] + (replyTo.mentions ?? []).map(\.acct))
            .filter { $0 != session.me?.acct && seen.insert($0).inserted }
            .map { "@\($0)" }.joined(separator: " ")
        var draft = StatusDraft()
        draft.text = mentions.isEmpty ? heard : "\(mentions) \(heard)"
        draft.visibility = visibility
        draft.inReplyTo = replyTo.id
        do {
            _ = try await client.post(draft, idempotencyKey: idempotencyKey)
            SoundPlayer.shared.play(.sent)
            Haptics.success()
            Speaker.shared.say("Reply sent to \(name).")
            dismiss()
        } catch {
            SoundPlayer.shared.play(.failed)
            Haptics.failure()
            Speaker.shared.say("It wasn't sent. \(error.localizedDescription) Your reply is still here; double tap Send to try again.")
        }
    }
}

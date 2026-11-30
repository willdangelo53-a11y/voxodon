// Voxodon. Copyright (c) 2026 William D'angelo (Furball).
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0. See LICENSE.md and NOTICE.

import SwiftUI

/// Writing a post or a reply: one big text box (type or dictate), who can see it, and Post.
/// Nothing is sent until you've confirmed, after hearing what will be sent and to whom.
struct ComposeSheet: View {
    let request: ComposeRequest
    let reader: Reader

    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var visibility = "public"
    @State private var confirming = false
    @State private var confirmDiscard = false
    @State private var sending = false
    @State private var idempotencyKey = UUID().uuidString
    @FocusState private var editing: Bool

    private var replyTo: Status? { request.replyTo }
    private var limit: Int { session.instance.maxCharacters }
    private var remaining: Int { limit - text.count }
    private var hasWords: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private static let visibilities: [(id: String, title: String, says: String)] = [
        ("public", "Public", "everyone, and it shows in public timelines"),
        ("unlisted", "Quiet public", "everyone, but it stays out of public timelines"),
        ("private", "Followers only", "only your followers"),
        ("direct", "Private mention", "only the people you mention"),
    ]

    private var visibilityInfo: (id: String, title: String, says: String) {
        Self.visibilities.first { $0.id == visibility } ?? Self.visibilities[0]
    }

    private var title: String {
        guard let replyTo else { return "New post" }
        let name = Speech.clean(replyTo.account.displayName)
        return "Reply to \(name.isEmpty ? replyTo.account.username : name)"
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if let replyTo {
                        Text("Replying to: \(Narrator(detail: .simple).script(for: replyTo).line(.body)?.text ?? "their post")")
                            .font(.vox(18)).foregroundStyle(Color.voxDim)
                            .lineLimit(4)
                    }

                    TextField(replyTo == nil ? "What's on your mind?" : "Your reply", text: $text, axis: .vertical)
                        .font(.vox(26))
                        .lineLimit(4...16)
                        .padding(14)
                        .overlay(Rectangle().strokeBorder(Color.voxInk, lineWidth: 2))
                        .focused($editing)
                        .accessibilityLabel(replyTo == nil ? "Your post" : "Your reply")
                        .accessibilityHint("Type, or dictate: with VoiceOver, a two-finger double tap starts and stops dictation.")

                    Text(remaining >= 0 ? "\(remaining) characters left" : "\(-remaining) characters too many")
                        .font(.vox(18, remaining < 0 ? .bold : .regular))
                        .foregroundStyle(remaining < 0 ? Color.voxInk : Color.voxDim)

                    HStack {
                        Text("Who can see it").font(.vox(20, .semibold)).accessibilityHidden(true)
                        Spacer()
                        Picker("Who can see it", selection: $visibility) {
                            ForEach(Self.visibilities, id: \.id) { v in Text(v.title).tag(v.id) }
                        }
                        .pickerStyle(.menu)
                        .font(.vox(20))
                        .accessibilityHint("Now: \(visibilityInfo.says).")
                    }

                    Button { readBack() } label: {
                        Label("Read it back to me", systemImage: "speaker.wave.2").font(.vox(22, .semibold))
                            .frame(maxWidth: .infinity, minHeight: 56)
                            .overlay(Rectangle().strokeBorder(Color.voxInk, lineWidth: 2))
                    }
                    .disabled(!hasWords)

                    Button { confirming = true } label: {
                        Text(sending ? "Sending…" : (replyTo == nil ? "Post" : "Send reply")).font(.vox(24, .bold))
                            .foregroundStyle(Color.voxPaper)
                            .frame(maxWidth: .infinity, minHeight: 64)
                            .background(hasWords && remaining >= 0 ? Color.voxInk : Color.voxDim)
                    }
                    .disabled(!hasWords || remaining < 0 || sending)
                    .accessibilityHint("You'll hear what's being sent and can confirm.")
                }
                .padding(20)
            }
            .foregroundStyle(Color.voxInk)
            .background(Color.voxPaper.ignoresSafeArea())
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { if hasWords { confirmDiscard = true } else { dismiss() } }
                        .font(.vox(18))
                }
            }
            .confirmationDialog(confirmTitle, isPresented: $confirming, titleVisibility: .visible) {
                Button(replyTo == nil ? "Yes, post it" : "Yes, send it") { Task { await send() } }
                Button("Keep editing", role: .cancel) {}
            } message: {
                Text("It says: \(text)")
            }
            .confirmationDialog("Throw this away?", isPresented: $confirmDiscard, titleVisibility: .visible) {
                Button("Throw it away", role: .destructive) { dismiss() }
                Button("Keep editing", role: .cancel) {}
            }
        }
        .interactiveDismissDisabled(hasWords)
        .onAppear(perform: prepare)
        .onChange(of: text) { idempotencyKey = UUID().uuidString }
        .onChange(of: visibility) { idempotencyKey = UUID().uuidString }
    }

    private var confirmTitle: String {
        "\(replyTo == nil ? "Post" : "Send") this to \(visibilityInfo.says)?"
    }

    private func prepare() {
        visibility = session.me?.source?.privacy ?? "public"
        if let replyTo {
            // Mastodon only notifies people who are mentioned, so a reply starts with their names.
            var seen = Set<String>()
            let names = ([replyTo.account.acct] + (replyTo.mentions ?? []).map(\.acct))
                .filter { $0 != session.me?.acct && seen.insert($0).inserted }
            text = names.map { "@\($0) " }.joined() + request.text
            // A reply stays as private as the post it answers.
            if ["private", "direct"].contains(replyTo.visibility ?? "") { visibility = replyTo.visibility ?? visibility }
            Speaker.shared.say("\(title). It already mentions them, so they'll see it. Type or dictate your reply.")
        }
        if replyTo == nil, !request.text.isEmpty { text = request.text }
        editing = true
    }

    private func readBack() {
        let body = SpokenBody(post: draftPreview, detail: .simple).text
        Speaker.shared.say("Your \(replyTo == nil ? "post" : "reply"), for \(visibilityInfo.says), says: \(body.isEmpty ? text : body)")
    }

    /// The draft as a post, so it's read back the way it'll be heard by others.
    private var draftPreview: Status {
        let escaped = text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
        let json: [String: Any] = [
            "id": "draft", "created_at": "2026-01-01T00:00:00Z", "content": "<p>\(escaped)</p>",
            "account": ["id": "0", "username": "you", "acct": "you", "display_name": "", "avatar": "https://example.com/a.png"],
            "media_attachments": [], "replies_count": 0, "reblogs_count": 0, "favourites_count": 0,
            "spoiler_text": "", "sensitive": false,
        ]
        let data = (try? JSONSerialization.data(withJSONObject: json)) ?? Data()
        return (try? MastodonCoding.decoder.decode(Status.self, from: data)) ?? replyTo!
    }

    private func send() async {
        guard let client = session.client else { return }
        sending = true
        defer { sending = false }
        var draft = StatusDraft()
        draft.text = text
        draft.visibility = visibility
        draft.inReplyTo = replyTo?.id
        do {
            _ = try await client.post(draft, idempotencyKey: idempotencyKey)
            SoundPlayer.shared.play(.sent)
            Haptics.success()
            Speaker.shared.say(replyTo == nil ? "Posted." : "Reply sent.")
            dismiss()
        } catch {
            SoundPlayer.shared.play(.failed)
            Haptics.failure()
            Speaker.shared.say("It wasn't sent. \(error.localizedDescription) Your words are still here.")
        }
    }
}

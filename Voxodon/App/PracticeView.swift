// Voxodon. Copyright (c) 2026 William D'angelo (Furball).
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0. See LICENSE.md and NOTICE.

import SwiftUI

/// The first-run tutorial: the real screen with three pretend posts. Each step is spoken (and
/// shown, large), and moves on when the gesture is done, with a sound for each success.
/// Nothing in practice is real; it can be repeated from Settings.
struct PracticeView: View {
    var onFinish: () -> Void

    @Environment(Session.self) private var session
    @State private var reader: Reader?
    @State private var step = 0

    static let doneKey = "finishedPractice"

    private struct Step {
        let say: String
        let done: (Reader.Event) -> Bool
    }

    private let steps: [Step] = [
        Step(say: "Welcome to Voxodon! This is a short practice with pretend posts, so nothing you do here is real. You'll hear a happy sound each time you get it right. First, swipe up to go to the next post.",
             done: { $0 == .next }),
        Step(say: "Nice. Swipe down to go back.", done: { $0 == .previous }),
        Step(say: "Now double tap to like this post.", done: { $0 == .like }),
        Step(say: "Liked! Rising sounds mean something worked. Next, swipe right to get to this post's actions.",
             done: { $0 == .zone(.actions) }),
        Step(say: "These are the things you can do with a post: reply, like, boost, bookmark and more. Swipe up to hear the next one.",
             done: { $0 == .actionStep }),
        Step(say: "Swipe right once more for the menu: Home, Notifications, writing a post, search, and settings.",
             done: { $0 == .zone(.menu) }),
        Step(say: "Last one. Double tap with two fingers to start auto reading, which reads post after post for you. Do it again any time to stop.",
             done: { $0 == .auto }),
        Step(say: "That's it, you're ready! One more thing: double tap and hold any post to reply by voice. You can practice again any time from Settings. Now, in the menu, choose Finish practice to go to your timeline.",
             done: { $0 == .finish }),
    ]

    var body: some View {
        VStack(spacing: 0) {
            Text(steps[min(step, steps.count - 1)].say)
                .font(.vox(20, .semibold))
                .foregroundStyle(Color.voxPaper)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .background(Color.voxInk)
                .accessibilityHidden(true)    // it's spoken; VoiceOver reads the zones below
            if let reader {
                ReaderView(reader: reader)
                    .onChange(of: reader.eventCount) { _, _ in
                        guard let event = reader.lastEvent else { return }
                        if event == .repeatInstruction { return say() }
                        if event == .finish { return finish() }
                        guard step < steps.count, steps[step].done(event) else { return }
                        step += 1
                        SoundPlayer.shared.play(.sent)
                        Haptics.success()
                        // After VoiceOver has read what the gesture did.
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { say() }
                    }
            }
        }
        .background(Color.voxPaper.ignoresSafeArea())
        .onAppear {
            if reader == nil { reader = Reader(practiceWith: session, posts: PracticePosts.make()) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { say() }
        }
    }

    private func say() {
        Speaker.shared.say(steps[min(step, steps.count - 1)].say, interrupt: false)
    }

    private func finish() {
        Speaker.shared.stop()
        UserDefaults.standard.set(true, forKey: Self.doneKey)
        SoundPlayer.shared.play(.autoOn)
        onFinish()
    }
}

/// Three friendly, made-up posts that explain Voxodon while you practice on them.
enum PracticePosts {
    static func make() -> [Status] {
        let guide: [String: Any] = ["id": "practice-guide", "username": "guide", "acct": "guide@voxodon.example",
                                    "display_name": "Voxodon Guide", "avatar": "https://example.com/a.png"]
        let friend: [String: Any] = ["id": "practice-friend", "username": "sam", "acct": "sam@voxodon.example",
                                     "display_name": "Sam", "avatar": "https://example.com/a.png"]
        let now = Date()
        func post(_ id: String, _ who: [String: Any], _ text: String, minutes: Double, extra: [String: Any] = [:]) -> Status? {
            var json: [String: Any] = [
                "id": id, "created_at": ISO8601DateFormatter().string(from: now.addingTimeInterval(-minutes * 60)),
                "content": "<p>\(text)</p>", "account": who, "media_attachments": [], "replies_count": 0,
                "reblogs_count": 0, "favourites_count": 0, "spoiler_text": "", "sensitive": false, "visibility": "public",
            ]
            for (k, v) in extra { json[k] = v }
            guard let data = try? JSONSerialization.data(withJSONObject: json) else { return nil }
            return try? MastodonCoding.decoder.decode(Status.self, from: data)
        }
        return [
            post("practice-1", guide, "Hi! This is a practice post. Every post starts with who wrote it, then what they said.", minutes: 2,
                 extra: ["favourites_count": 3]),
            post("practice-2", friend, "Here's a post with a photo. Voxodon reads the description people write for their photos.", minutes: 10,
                 extra: ["media_attachments": [["id": "practice-photo", "type": "image", "url": "https://example.com/p.jpg",
                                                "description": "A golden retriever asleep on a sunny kitchen floor"]],
                         "replies_count": 2, "favourites_count": 12]),
            post("practice-3", guide, "And one more. When you reach the end, you'll hear a soft bump.", minutes: 30),
        ].compactMap { $0 }
    }
}

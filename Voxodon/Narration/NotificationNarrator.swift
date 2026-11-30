// Voxodon. Copyright (c) 2026 William D'angelo (Furball).
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0. See LICENSE.md and NOTICE.

import Foundation

/// What Voxodon says for a notification: who did what, then the post it's about, in the same
/// friendly voice as the timeline.
struct NotificationNarrator {
    var narrator: Narrator

    func script(for note: AppNotification) -> NarrationScript {
        let who = name(note.account)
        let when = Speech.when(note.createdAt, now: narrator.now, calendar: narrator.calendar)
        var seed = Seed(note.id)

        // The post's own lines, without its "who posted this" intro or (for likes and boosts) its counts.
        func postLines(full: Bool) -> [NarrationLine] {
            guard let status = note.status else { return [] }
            var lines = narrator.script(for: status).lines.filter { $0.part != .intro }
            if !full {
                lines = lines.filter { $0.part != .counts }
                if let i = lines.firstIndex(where: { $0.part == .body }) {
                    lines[i].text = Speech.sentence(Speech.shorten(lines[i].text, words: 20))
                }
            }
            return lines
        }

        let intro: NarrationLine
        var rest: [NarrationLine] = []
        switch note.type {
        case "mention":
            let isReply = note.status?.inReplyToId != nil
            intro = line(seed.pick(isReply
                ? ["\(who) replied to you \(when).", "\(who) answered you \(when)."]
                : ["\(who) mentioned you \(when).", "\(who) tagged you in a post \(when)."]), .reply)
            rest = postLines(full: true)
        case "favourite":
            intro = line(seed.pick(["\(who) liked your post \(when).", "\(who) favourited your post \(when)."]), .post)
            rest = postLines(full: false)
        case "reblog":
            intro = line(seed.pick(["\(who) boosted your post \(when).", "\(who) shared your post \(when)."]), .boost)
            rest = postLines(full: false)
        case "quote":
            intro = line("\(who) quoted your post \(when).", .quote)
            rest = postLines(full: true)
        case "follow":
            intro = line(seed.pick(["\(who) followed you \(when).", "\(who) started following you \(when)."]), .post)
            if narrator.detail == .detailed { rest = [line("That's \(Speech.handle(note.account.acct)).", nil)] }
        case "follow_request":
            intro = line("\(who) asked to follow you \(when).", .post)
        case "poll":
            intro = line("A poll has ended \(when).", .poll)
            rest = postLines(full: true)
        case "status":
            intro = line("\(who) just posted, \(when).", .post)
            rest = postLines(full: true)
        case "update":
            intro = line("\(who) edited a post you interacted with, \(when).", .post)
            rest = postLines(full: false)
        default:
            intro = line("There's a notification from \(who), \(when).", .post)
            rest = postLines(full: false)
        }
        return NarrationScript(lines: ([intro] + rest).map { var l = $0; l.text = Speech.tidy(l.text); return l })
    }

    private func line(_ text: String, _ cue: NarrationCue?) -> NarrationLine {
        NarrationLine(part: .intro, text: text, cue: cue)
    }

    private func name(_ account: Account) -> String {
        let cleaned = Speech.clean(Speech.dropCustomEmoji(account.displayName, keepNames: false))
        let display = cleaned.isEmpty ? account.username : cleaned
        return narrator.detail == .detailed ? "\(display), that's \(Speech.handle(account.acct))," : display
    }
}

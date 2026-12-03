// Voxodon. Copyright (c) 2026 William D'angelo (Furball).
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0. See LICENSE.md and NOTICE.

import Foundation
import NaturalLanguage

/// How much the narrator says: streamlined, or everything.
enum NarrationDetail: String, CaseIterable, Codable {
    case simple, detailed
}

/// A sound that leads into a part of a post, so a listener knows what's coming before the words.
enum NarrationCue: String, Codable {
    case post, boost, reply, warning, media, link, poll, quote, counts
}

/// One spoken line of a post.
struct NarrationLine: Equatable {
    enum Part: String { case intro, warning, body, quote, media, link, poll, counts }
    var part: Part
    var text: String
    var cue: NarrationCue?
    /// The language the line is written in ("de", "ja"…), when it's the post's own words;
    /// nil means Voxodon's own language. Lets each line be read by a voice that speaks it.
    var language: String? = nil
}

/// Everything said about one post, in order.
struct NarrationScript {
    var lines: [NarrationLine]
    var spoken: String { lines.map(\.text).joined(separator: " ") }
    func line(_ part: NarrationLine.Part) -> NarrationLine? { lines.first { $0.part == part } }
}

/// Turns a post into what a friend would say reading it to you: who it's from, what it says,
/// what the photos show, where the links go, and how people reacted. No screen involved, so it's
/// tested on its own.
///
/// Wording varies a little between posts so a timeline doesn't sound canned, but a given post
/// always reads the same way (the choice is seeded by its id).
struct Narrator {
    var detail: NarrationDetail = .simple
    /// "Now", for "2 hours ago".
    var now = Date()
    /// Descriptions made on the device for media without alt text, by media id.
    var generatedDescriptions: [String: String] = [:]
    /// Whether to read past a content warning (the listener asked, or the setting is on).
    var readsPastWarnings = false
    /// Whether to describe media marked sensitive (otherwise it's only mentioned).
    var describesSensitiveMedia = false
    /// The signed-in account, for "you" instead of your own name.
    var myAccountID: String?
    var calendar = Calendar.current
    /// Voxodon's own language ("en", "de"…): posts in any other language are introduced as such.
    var appLanguage = "en"
    /// Whether posts in other languages are read translated (when a translation is ready).
    var translatesPosts = false
    /// Translations into `appLanguage`, by post id, made on the device.
    var translations: [String: String] = [:]
    /// Languages this iPhone can't translate from yet (not downloaded).
    var untranslatable: Set<String> = []

    func script(for entry: Status) -> NarrationScript {
        let post = entry.display
        var lines: [NarrationLine] = []
        var seed = Seed(post.id)

        lines.append(intro(entry, post, &seed))

        let hasWarning = !post.spoilerText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if hasWarning {
            let warning = Speech.clean(Speech.dropCustomEmoji(post.spoilerText, keepNames: detail == .detailed))
            lines.append(NarrationLine(part: .warning, text: seed.pick([
                "Heads up, there's a content warning: \(Speech.sentence(warning))",
                "Just so you know, \(firstName(post.account)) added a content warning: \(Speech.sentence(warning))",
            ]), cue: .warning))
        }
        let hidden = hasWarning && !readsPastWarnings

        if !hidden {
            let body = SpokenBody(post: post, detail: detail)
            if !body.text.isEmpty { lines += bodyLines(post, body.text) }
            if let quote = quote(post, &seed) { lines.append(quote) }
            if let poll = poll(post) { lines.append(poll) }
        }

        if let media = media(post, behindWarning: hidden, &seed) { lines.append(media) }
        if !hidden, let link = link(post, &seed) { lines.append(link) }
        if hidden {
            lines.append(NarrationLine(part: .body, text: seed.pick([
                "The rest is hidden behind the warning for now.",
                "I'll hold the rest back unless you want to hear it.",
            ]), cue: nil))
        }
        if let counts = counts(post) { lines.append(counts) }
        return NarrationScript(lines: lines.map { var l = $0; l.text = Speech.tidy(l.text); return l })
    }

    // MARK: Languages

    /// The post's text, introduced by its language when that isn't Voxodon's own: read as written
    /// in a voice for that language, or translated, as the listener chose.
    private func bodyLines(_ post: Status, _ text: String) -> [NarrationLine] {
        guard let language = Self.language(of: post, text: text), !Self.same(language, appLanguage) else {
            return [NarrationLine(part: .body, text: text, cue: nil, language: nil)]
        }
        let name = Self.languageName(language, in: appLanguage)
        if translatesPosts, let translated = translations[post.id], !translated.isEmpty {
            return [NarrationLine(part: .intro, text: "Translated from \(name):", cue: nil),
                    NarrationLine(part: .body, text: translated, cue: nil, language: nil)]
        }
        let note = translatesPosts && untranslatable.contains(String(language.prefix(2)))
            ? "It's in \(name), and that translation isn't downloaded yet, so here it is as written:"
            : "In \(name):"
        return [NarrationLine(part: .intro, text: note, cue: nil),
                NarrationLine(part: .body, text: text, cue: nil, language: language)]
    }

    /// The language a post is written in: Mastodon's tag, unless the text itself clearly says
    /// otherwise (people often post in one language with their account set to another).
    static func language(of post: Status, text: String) -> String? {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        let detected = recognizer.languageHypotheses(withMaximum: 1).first
        if let tagged = post.language, !tagged.isEmpty {
            if let (lang, confidence) = detected, confidence > 0.9, text.split(separator: " ").count >= 6,
               !same(lang.rawValue, tagged) {
                return lang.rawValue
            }
            return tagged
        }
        guard let (lang, confidence) = detected, confidence > 0.75, text.split(separator: " ").count >= 4 else { return nil }
        return lang.rawValue
    }

    static func same(_ a: String, _ b: String) -> Bool { a.prefix(2).lowercased() == b.prefix(2).lowercased() }

    /// "German", in the listener's own language.
    static func languageName(_ code: String, in app: String) -> String {
        Locale(identifier: app).localizedString(forLanguageCode: String(code.prefix(2))) ?? code
    }

    // MARK: Who and when

    private func intro(_ entry: Status, _ post: Status, _ seed: inout Seed) -> NarrationLine {
        let who = name(post.account)
        let when = Speech.when(post.createdAt, now: now, calendar: calendar)

        // A boost: say who shared it first, then whose post it is.
        if entry.reblog != nil {
            let booster = name(entry.account)
            var text = seed.pick([
                "\(booster) shared a post from \(who).",
                "\(booster) boosted this one from \(who).",
            ])
            if detail == .detailed { text += " \(firstName(post.account)) posted it \(when)." }
            return NarrationLine(part: .intro, text: text, cue: .boost)
        }

        // A reply: to whom, from the mentions (Mastodon lists them on the post).
        if post.inReplyToId != nil {
            let text: String
            if post.inReplyToAccountId == post.account.id {
                let their = post.account.id == myAccountID ? "your" : "their"
                text = seed.pick([
                    "\(who) added to \(their) thread \(when).",
                    "\(who) kept \(their) thread going \(when).",
                ])
            } else {
                let to = replyTargets(post)
                text = seed.pick([
                    "\(who) replied to \(to) \(when).",
                    "\(who) answered \(to) \(when).",
                ])
            }
            return NarrationLine(part: .intro, text: text + extras(post), cue: .reply)
        }

        let text = seed.pick([
            "\(who) posted this \(when).",
            "Here's one from \(who), \(when).",
            "\(who) wrote this \(when).",
        ])
        return NarrationLine(part: .intro, text: text + extras(post), cue: .post)
    }

    /// Detailed only: who can see it, and whether it was edited.
    private func extras(_ post: Status) -> String {
        guard detail == .detailed else { return "" }
        var out = ""
        switch post.visibility {
        case "private": out += " It's for followers only."
        case "direct": out += " It's a private mention."
        case "unlisted": out += " It's quiet public."
        default: break
        }
        if post.editedAt != nil { out += " It was edited after posting." }
        return out
    }

    /// "Alper", or in detail "Alper, that's alper at mas.to,"; "you" for your own posts.
    private func name(_ account: Account) -> String {
        if account.id == myAccountID { return "You" }
        let display = firstName(account)
        guard detail == .detailed else { return display }
        return "\(display), that's \(Speech.handle(account.acct)),"
    }

    private func firstName(_ account: Account) -> String {
        if account.id == myAccountID { return "you" }
        let cleaned = Speech.clean(Speech.dropCustomEmoji(account.displayName, keepNames: false))
        return cleaned.isEmpty ? account.username : cleaned
    }

    private func replyTargets(_ post: Status) -> String {
        var people = (post.mentions ?? []).filter { $0.id != post.account.id }
        // The person replied to goes first.
        if let target = post.inReplyToAccountId, let i = people.firstIndex(where: { $0.id == target }) {
            people.insert(people.remove(at: i), at: 0)
        }
        let names = people.map { mention -> String in
            if mention.id == myAccountID { return "you" }
            return detail == .detailed ? Speech.handle(mention.acct) : mention.username
        }
        if names.isEmpty { return "someone" }
        if detail == .simple, names.count > 3 {
            return Speech.list(Array(names.prefix(2)) + ["\(names.count - 2) others"])
        }
        return Speech.list(names)
    }

    // MARK: Quotes and polls

    private func quote(_ post: Status, _ seed: inout Seed) -> NarrationLine? {
        guard let quoted = post.quote?.quotedStatus?.value else { return nil }
        let who = quoted.account.id == myAccountID ? "you" : firstName(quoted.account)
        var said = SpokenBody(post: quoted, detail: detail).text
        if detail == .simple { said = Speech.shorten(said, words: 40) }
        let lead = seed.pick(["They're quoting \(who), who said:", "This quotes \(who):"])
        let text = said.isEmpty ? "They're quoting a post from \(who)." : "\(lead) \(said)"
        return NarrationLine(part: .quote, text: text, cue: .quote)
    }

    private func poll(_ post: Status) -> NarrationLine? {
        guard let poll = post.poll else { return nil }
        let choices = poll.options.map { Speech.clean($0.title) }
        let total = max(poll.votesCount, 1)
        var text = "There's a poll: \(Speech.list(choices, joiner: "or"))."

        if poll.expired {
            if let best = poll.options.max(by: { ($0.votesCount ?? 0) < ($1.votesCount ?? 0) }), (best.votesCount ?? 0) > 0 {
                text += " It's closed. \(Speech.clean(best.title)) won with \(Speech.percent(best.votesCount ?? 0, of: total))."
            } else {
                text += " It's closed, with no votes."
            }
        } else if let ends = poll.expiresAt {
            text += " It closes \(Speech.until(ends, now: now))."
        }
        if poll.voted == true, let mine = poll.ownVotes, !mine.isEmpty {
            let picked = mine.compactMap { poll.options.indices.contains($0) ? Speech.clean(poll.options[$0].title) : nil }
            text += " You voted for \(Speech.list(picked))."
        }
        if detail == .detailed, poll.voted == true || poll.expired {
            let results = poll.options.map { "\(Speech.clean($0.title)), \(Speech.percent($0.votesCount ?? 0, of: total))" }
            text += " The results: \(Speech.list(results))."
        }
        if detail == .detailed, !poll.expired, poll.multiple { text += " You can pick more than one." }
        return NarrationLine(part: .poll, text: text, cue: .poll)
    }

    // MARK: Media

    private func media(_ post: Status, behindWarning: Bool, _ seed: inout Seed) -> NarrationLine? {
        let items = post.mediaAttachments
        guard !items.isEmpty else { return nil }
        let summary = Speech.mediaSummary(items)

        if behindWarning {
            return NarrationLine(part: .media, text: "There's \(summary) too, behind the warning.", cue: .media)
        }
        if post.sensitive && !describesSensitiveMedia {
            return NarrationLine(part: .media, text: "There's \(summary) here, marked sensitive. I won't describe it unless you ask.", cue: .media)
        }

        if items.count == 1 {
            let item = items[0]
            return NarrationLine(part: .media,
                                 text: "There's \(summary) here. \(describe(item, author: post.account, single: true))",
                                 cue: .media)
        }
        var text = seed.pick(["There are \(summary) here.", "This one has \(summary)."])
        let ordinals = ["The first", "The second", "The third", "The fourth"]
        for (i, item) in items.prefix(4).enumerated() {
            text += " \(ordinals[i]) \(describe(item, author: post.account, single: false))"
        }
        return NarrationLine(part: .media, text: text, cue: .media)
    }

    /// One item's description, as a natural sentence. `single` phrases it for "There's a photo
    /// here. It's …"; otherwise it follows "The first …".
    private func describe(_ item: Media, author: Account, single: Bool) -> String {
        let alt = Speech.clean(item.description ?? "")
        if !alt.isEmpty {
            if let phrase = Speech.nounPhrase(alt) {
                return single ? "It's \(Speech.sentence(phrase))" : "is \(Speech.sentence(phrase))"
            }
            let whose = detail == .detailed && author.id != myAccountID ? "\(firstName(author)) describes it" : "It's described"
            return single ? "\(whose) like this: \(Speech.sentence(alt))" : "is described like this: \(Speech.sentence(alt))"
        }
        if let made = generatedDescriptions[item.id].map(Speech.clean), !made.isEmpty {
            let looks = Speech.nounPhrase(made) ?? made
            return single
                ? "There's no description, but it looks like \(Speech.sentence(Speech.lowercasedFirst(looks)))"
                : "has no description, but it looks like \(Speech.sentence(Speech.lowercasedFirst(looks)))"
        }
        return single ? "It doesn't have a description." : "doesn't have a description."
    }

    // MARK: Links

    private func link(_ post: Status, _ seed: inout Seed) -> NarrationLine? {
        let hosts = SpokenBody(post: post, detail: detail).webLinks.compactMap(Speech.host)
        let card = post.card
        guard !hosts.isEmpty || card != nil else { return nil }

        if let card, let cardHost = card.url.flatMap(Speech.host) ?? hosts.first {
            let site = Speech.clean(card.providerName ?? "").isEmpty ? cardHost : Speech.clean(card.providerName ?? "")
            let title = Speech.clean(card.title ?? "")
            let kind = card.type == "video" ? "a video" : "a page"
            var text: String
            if title.isEmpty {
                text = "There's a link to \(site)."
            } else {
                text = seed.pick([
                    "There's a link here to \(kind) on \(site) called \(Speech.quoted(title)).",
                    "It links to \(kind) on \(site): \(Speech.quoted(title)).",
                ])
            }
            if detail == .detailed, let summary = card.description.map(Speech.clean), !summary.isEmpty {
                text += " It says: \(Speech.sentence(Speech.shorten(summary, words: 35)))"
            }
            let others = Set(hosts).subtracting([cardHost])
            if !others.isEmpty { text += " There are also links to \(Speech.list(others.sorted()))." }
            return NarrationLine(part: .link, text: text, cue: .link)
        }

        let unique = hosts.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        let text = hosts.count == 1
            ? "There's a link to \(unique[0])."
            : "There are \(hosts.count) links, to \(Speech.list(unique))."
        return NarrationLine(part: .link, text: text, cue: .link)
    }

    // MARK: Counts

    private func counts(_ post: Status) -> NarrationLine? {
        var parts: [String] = []
        if post.repliesCount > 0 { parts.append(Speech.count(post.repliesCount, "reply", "replies")) }
        if detail == .detailed, post.reblogsCount > 0 { parts.append(Speech.count(post.reblogsCount, "boost", "boosts")) }
        if post.favouritesCount > 0 { parts.append(Speech.count(post.favouritesCount, "like", "likes")) }

        var text = parts.isEmpty ? "" : Speech.sentence(Speech.capitalizedFirst(Speech.list(parts)))
        if detail == .detailed {
            if parts.isEmpty { text = "No replies or likes yet." }
            var yours: [String] = []
            if post.favourited == true { yours.append("liked") }
            if post.reblogged == true { yours.append("boosted") }
            if post.bookmarked == true { yours.append("bookmarked") }
            if !yours.isEmpty { text += " You \(Speech.list(yours)) it." }
        } else if post.favourited == true {
            text += text.isEmpty ? "You liked this." : " You liked it."
        }
        text = text.trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? nil : NarrationLine(part: .counts, text: text, cue: .counts)
    }
}

// MARK: - The post's text, cleaned up for listening

/// A post's text the way you'd say it out loud: the @mentions a reply starts with are left out
/// (the intro already says who it's to), hashtags become words, links aren't read as addresses,
/// and a closing pile of hashtags is summed up.
struct SpokenBody {
    var text: String
    var webLinks: [URL]

    init(post: Status, detail: NarrationDetail) {
        let attributed = HTMLText.attributed(post.content, mentions: post.mentions)
        let mentionsByID = Dictionary((post.mentions ?? []).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })

        enum Piece { case text(String), mention(String), tag(String), link }
        var pieces: [Piece] = []
        var links: [URL] = []
        for run in attributed.runs {
            let raw = String(attributed[run.range].characters)
            guard let url = run.link else {
                // A shortened link's "…" comes right after it as plain text.
                let trimmed = raw.trimmingCharacters(in: .whitespaces)
                if case .link? = pieces.last, trimmed.hasPrefix("\u{2026}") {
                    pieces.append(.text(" " + String(trimmed.dropFirst())))
                } else {
                    pieces.append(.text(raw))
                }
                continue
            }
            switch Route(url: url) {
            case .account(let id):
                let acct = mentionsByID[id]?.acct ?? raw.trimmingCharacters(in: CharacterSet(charactersIn: "@"))
                pieces.append(.mention(acct))
            case .lookup(let acct):
                pieces.append(.mention(acct))
            case .tag(let name):
                pieces.append(.tag(name))
            default:
                if url.scheme == "mailto" { pieces.append(.text(raw)) } else {
                    // Mastodon splits a link's text into visible and hidden parts; only one entry per link.
                    if links.last != url { links.append(url); pieces.append(.link) }
                }
            }
        }

        // Leading mentions (and the spaces between them) in a reply.
        while let first = pieces.first {
            if case .mention = first { pieces.removeFirst(); continue }
            if case .text(let t) = first, t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, pieces.count > 1 {
                pieces.removeFirst(); continue
            }
            break
        }

        // A closing run of hashtags (only tags and spaces after the last real words).
        var trailingTags: [String] = []
        while let last = pieces.last {
            if case .tag(let name) = last { trailingTags.insert(name, at: 0); pieces.removeLast(); continue }
            if case .text(let t) = last, t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { pieces.removeLast(); continue }
            if case .link = last, !trailingTags.isEmpty { break }
            break
        }
        // One hashtag on its own at the end reads fine inline.
        if trailingTags.count == 1 { pieces.append(.text(" ")); pieces.append(.tag(trailingTags[0])); trailingTags = [] }

        var out = ""
        func word(_ w: String) {
            // "cc@FediTips" in the source still reads as two words.
            if let last = out.last, last.isLetter || last.isNumber { out += " " }
            out += w
        }
        for piece in pieces {
            switch piece {
            case .text(let t): out += t
            case .mention(let acct): word(detail == .detailed ? Speech.handle(acct) : String(acct.split(separator: "@").first ?? ""))
            case .tag(let name): word(Speech.tagWords(name))
            case .link: out += " "
            }
        }
        out = Speech.dropCustomEmoji(out, keepNames: detail == .detailed)
        var spoken = Speech.clean(out)
        if !spoken.isEmpty { spoken = Speech.sentence(spoken) }

        if !trailingTags.isEmpty {
            let words = trailingTags.map(Speech.tagWords)
            let tagged: String
            if detail == .simple, words.count > 3 {
                tagged = Speech.list(Array(words.prefix(3)) + ["\(words.count - 3) more"])
            } else {
                tagged = Speech.list(words)
            }
            spoken += (spoken.isEmpty ? "" : " ") + "Tagged \(tagged)."
        }
        text = spoken
        webLinks = links
    }
}

// MARK: - Speaking helpers

enum Speech {
    /// Collapses whitespace and line breaks into single spaces.
    static func clean(_ s: String) -> String {
        // Divider lines ("______", "-----", "=====", "•••") are for the eye: a pause, not words.
        s.replacingOccurrences(of: #"[_=~*•·—–\-]{3,}"#, with: ". ", options: .regularExpression)
            .replacingOccurrences(of: "\u{2026}", with: "...")
            .components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// Ends a sentence so speech pauses there.
    static func sentence(_ s: String) -> String {
        var t = s.trimmingCharacters(in: .whitespaces)
        // "New write-up on retro computing:" ends a sentence, not a list.
        while let last = t.last, ",;:-\u{2013}\u{2014}".contains(last) {
            t.removeLast()
            t = t.trimmingCharacters(in: .whitespaces)
        }
        guard let last = t.last else { return t }
        return ".!?…\"'”’)".contains(last) ? t : t + "."
    }

    /// Fixes the punctuation left where pieces meet ("Iris, that's iris at x,." becomes "…at x."),
    /// so speech doesn't pause in odd places.
    static func tidy(_ s: String) -> String {
        var t = s
        for (pattern, template) in [(#"\.(\s+\.)+"#, "."), (#"[:;,]\s*\."#, "."), (#"([!?])\s*\."#, "$1"),
                                    (#",\s*([.,!?])"#, "$1"), (#"\s+([.,!?])"#, "$1"), (#"\.{4,}"#, "..."), (#"\s{2,}"#, " ")] {
            t = t.replacingOccurrences(of: pattern, with: template, options: .regularExpression)
        }
        return t.trimmingCharacters(in: .whitespaces)
    }

    static func quoted(_ s: String) -> String { "\u{201C}\(s)\u{201D}" }

    /// "alper at mas.to" for "alper@mas.to".
    static func handle(_ acct: String) -> String {
        acct.trimmingCharacters(in: CharacterSet(charactersIn: "@")).replacingOccurrences(of: "@", with: " at ")
    }

    /// "RetroComputing" → "retro computing", "ai_art" → "ai art", "askfedi" stays.
    static func tagWords(_ tag: String) -> String {
        var out = ""
        let chars = Array(tag)
        for (i, c) in chars.enumerated() {
            if c == "_" || c == "-" { out += " "; continue }
            if i > 0, c.isUppercase, chars[i - 1].isLowercase || (i + 1 < chars.count && chars[i - 1].isUppercase && chars[i + 1].isLowercase) {
                out += " "
            } else if i > 0, c.isNumber, !chars[i - 1].isNumber, chars[i - 1] != "_" {
                out += " "
            }
            out.append(c)
        }
        // Words in capitals (EU, NASA) stay as they are so they're spelled or said properly.
        return out.split(separator: " ").map { w in
            w.count > 1 && w.filter(\.isLetter).allSatisfy(\.isUppercase) ? String(w) : w.lowercased()
        }
            .joined(separator: " ")
    }

    /// `:blobcat:` becomes "blobcat" when names are kept, or is dropped.
    static func dropCustomEmoji(_ s: String, keepNames: Bool) -> String {
        guard let re = try? NSRegularExpression(pattern: ":([A-Za-z0-9_]{2,}):") else { return s }
        var out = s
        // Replace from the end so earlier ranges stay valid; only the emoji's own underscores change.
        for match in re.matches(in: s, range: NSRange(s.startIndex..., in: s)).reversed() {
            guard let whole = Range(match.range, in: out), let name = Range(match.range(at: 1), in: s) else { continue }
            out.replaceSubrange(whole, with: keepNames ? " \(s[name].replacingOccurrences(of: "_", with: " ")) " : " ")
        }
        return out
    }

    /// "a, b and c"; with "or" for choices.
    static func list(_ items: [String], joiner: String = "and") -> String {
        switch items.count {
        case 0: return ""
        case 1: return items[0]
        case 2: return "\(items[0]) \(joiner) \(items[1])"
        default: return items.dropLast().joined(separator: ", ") + ", \(joiner) " + items.last!
        }
    }

    static func count(_ n: Int, _ one: String, _ many: String) -> String { n == 1 ? "1 \(one)" : "\(n) \(many)" }

    static func percent(_ part: Int, of total: Int) -> String {
        "\(Int((Double(part) / Double(max(total, 1)) * 100).rounded())) percent"
    }

    static func capitalizedFirst(_ s: String) -> String { s.prefix(1).uppercased() + s.dropFirst() }

    static func lowercasedFirst(_ s: String) -> String {
        // Leave "I", acronyms and names that are capitals throughout alone.
        guard let first = s.split(separator: " ").first, first != "I",
              first.count == 1 || !first.allSatisfy(\.isUppercase) else { return s }
        return s.prefix(1).lowercased() + s.dropFirst()
    }

    static func shorten(_ s: String, words: Int) -> String {
        let all = s.split(separator: " ")
        guard all.count > words else { return s }
        return all.prefix(words).joined(separator: " ") + ", and so on."
    }

    static func host(_ url: URL) -> String? {
        guard var host = url.host?.lowercased() else { return nil }
        if host.hasPrefix("www.") { host.removeFirst(4) }
        return host
    }

    static func host(_ string: String) -> String? { URL(string: string).flatMap(host) }

    /// Alt text that already reads as a thing ("A dog on a couch", "Photo of a dog") gets "It's"
    /// in front; returns nil for alt text that's a sentence or a caption instead.
    static func nounPhrase(_ alt: String) -> String? {
        let lower = alt.lowercased()
        for lead in ["a photo of ", "a picture of ", "an image of ", "a screenshot of ", "a drawing of ", "a painting of "] where lower.hasPrefix(lead) {
            return lowercasedFirst(alt)
        }
        for (lead, replacement) in [("photo of ", "a photo of "), ("picture of ", "a picture of "), ("image of ", "an image of "),
                                    ("screenshot of ", "a screenshot of "), ("drawing of ", "a drawing of ")] where lower.hasPrefix(lead) {
            return replacement + alt.dropFirst(lead.count)
        }
        for article in ["a ", "an ", "the "] where lower.hasPrefix(article) {
            // A full sentence ("A dog sleeps on the couch. It's cute.") still reads fine after "It's"
            // only when it's one short phrase.
            if alt.split(separator: " ").count <= 25, !alt.dropLast().contains(where: { ".!?".contains($0) }) {
                return lowercasedFirst(alt)
            }
            return nil
        }
        return nil
    }

    /// "a photo", "2 photos and a video", "a 12 second video", "an audio clip about 3 minutes long".
    static func mediaSummary(_ items: [Media]) -> String {
        var counts: [(String, String, Int)] = []   // (one, many, count) in order of first appearance
        func add(_ one: String, _ many: String) {
            if let i = counts.firstIndex(where: { $0.0 == one }) { counts[i].2 += 1 } else { counts.append((one, many, 1)) }
        }
        for item in items {
            switch item.type {
            case "image": add("photo", "photos")
            case "gifv": add("GIF", "GIFs")
            case "video": add("video", "videos")
            case "audio": add("audio clip", "audio clips")
            default: add("attachment", "attachments")
            }
        }
        if items.count == 1, let seconds = items[0].meta?.original?.duration, seconds > 0, items[0].type == "video" || items[0].type == "audio" {
            let length = duration(seconds)
            return items[0].type == "video" ? "a \(length) video" : "an audio clip, \(length) long"
        }
        let parts = counts.map { one, many, n in n == 1 ? article(one) + " " + one : "\(n) \(many)" }
        return list(parts)
    }

    static func article(_ word: String) -> String {
        if word == "GIF" { return "a" }
        return "aeiou".contains(word.lowercased().first ?? "x") ? "an" : "a"
    }

    /// "12 second", "2 minute", "1 hour" — for "a 12 second video".
    static func duration(_ seconds: Double) -> String {
        let s = Int(seconds.rounded())
        if s < 60 { return "\(max(1, s)) second" }
        if s < 3600 { return "\(Int((Double(s) / 60).rounded())) minute" }
        return "\(Int((Double(s) / 3600).rounded())) hour"
    }

    /// "just now", "a few minutes ago", "an hour ago", "yesterday", "on Tuesday", "on March 3".
    static func when(_ date: Date, now: Date, calendar: Calendar) -> String {
        let seconds = now.timeIntervalSince(date)
        if seconds < 60 { return "just now" }
        if seconds < 5 * 60 { return "a few minutes ago" }
        if seconds < 55 * 60 { return "\(Int((seconds / 60).rounded())) minutes ago" }
        if seconds < 90 * 60 { return "an hour ago" }
        if seconds < 20 * 3600 { return "\(Int((seconds / 3600).rounded())) hours ago" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) { return "yesterday" }
        if seconds < 6 * 86400 { return "on \(date.formatted(.dateTime.weekday(.wide)))" }
        if calendar.isDate(date, equalTo: now, toGranularity: .year) { return "on \(date.formatted(.dateTime.month(.wide).day()))" }
        return "on \(date.formatted(.dateTime.month(.wide).day().year()))"
    }

    /// "in 2 days", "in 3 hours", "in a few minutes".
    static func until(_ date: Date, now: Date) -> String {
        let seconds = date.timeIntervalSince(now)
        if seconds <= 0 { return "any moment now" }
        if seconds < 5 * 60 { return "in a few minutes" }
        if seconds < 55 * 60 { return "in \(Int((seconds / 60).rounded())) minutes" }
        if seconds < 90 * 60 { return "in an hour" }
        if seconds < 36 * 3600 { return "in \(Int((seconds / 3600).rounded())) hours" }
        return "in \(Int((seconds / 86400).rounded())) days"
    }
}

/// Picks wording deterministically from a post's id, so a post always reads the same way.
struct Seed {
    private var state: UInt64

    init(_ id: String) {
        var h: UInt64 = 0xcbf29ce484222325           // FNV-1a
        for b in id.utf8 { h = (h ^ UInt64(b)) &* 0x100000001b3 }
        state = h == 0 ? 1 : h
    }

    mutating func pick(_ options: [String]) -> String {
        state ^= state << 13; state ^= state >> 7; state ^= state << 17   // xorshift
        return options[Int(state % UInt64(options.count))]
    }
}

// Voxodon. Copyright (c) 2026 William D'angelo (Furball).
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0. See LICENSE.md and NOTICE.

import Foundation
import SwiftUI

/// Converts Mastodon's HTML post bodies into an AttributedString.
/// Handles paragraphs, line breaks, links (including mentions and hashtags),
/// and Mastodon's hidden/truncated URL spans. Everything else is stripped.
enum HTMLText {
    /// - Parameter mentions: the post's mention list, used to send mention links to the right
    ///   profile. Hashtag and mention links become `mono://` routes; other links stay web URLs.
    /// The text of some HTML with the tags taken out.
    static func plain(_ html: String) -> String { String(attributed(html).characters) }

    static func attributed(_ html: String, mentions: [Mention]? = nil) -> AttributedString {
        var out = AttributedString()
        var link: URL?
        var spans: [(hidden: Bool, ellipsis: Bool)] = []
        var buffer = ""

        func hidden() -> Bool { spans.contains { $0.hidden } }
        func flush() {
            guard !buffer.isEmpty else { return }
            if !hidden() {
                var a = AttributedString(decode(buffer))
                if let link { a.link = link; a.underlineStyle = .single }
                out += a
            }
            buffer = ""
        }

        var i = html.startIndex
        while i < html.endIndex {
            let ch = html[i]
            if ch == "<", let close = html[i...].firstIndex(of: ">") {
                flush()
                let tag = String(html[html.index(after: i)..<close])
                let name = tag.split(whereSeparator: { $0 == " " || $0 == "/" }).first.map { $0.lowercased() } ?? ""
                let closing = tag.hasPrefix("/")
                switch (name, closing) {
                case ("br", _): out += AttributedString("\n")
                case ("p", true): out += AttributedString("\n\n")
                case ("a", false): link = destination(of: tag, mentions: mentions)
                case ("a", true): link = nil
                case ("span", false):
                    let cls = attribute("class", in: tag) ?? ""
                    spans.append((cls.contains("invisible"), cls.contains("ellipsis")))
                case ("span", true):
                    if let s = spans.popLast(), s.ellipsis, !hidden() { out += AttributedString("…") }
                default: break
                }
                i = html.index(after: close)
            } else {
                buffer.append(ch)
                i = html.index(after: i)
            }
        }
        flush()

        // Trim trailing blank lines left by the final </p>.
        while let last = out.characters.last, last == "\n" {
            out.characters.removeLast()
        }
        return out
    }

    /// Where an `<a>` tag should go: a hashtag page, a profile, or the web.
    private static func destination(of tag: String, mentions: [Mention]?) -> URL? {
        guard let href = attribute("href", in: tag) else { return nil }
        let cls = attribute("class", in: tag) ?? ""

        if cls.contains("hashtag") {
            let name = URL(string: href)?.lastPathComponent.removingPercentEncoding ?? ""
            if !name.isEmpty { return Route.tag(name).url }
        } else if cls.contains("mention") {
            if let match = mentions?.first(where: { $0.url == href }) { return Route.account(match.id).url }
            if let acct = Route.acct(fromProfileURL: href) { return Route.lookup(acct).url }
        }
        // Post text is written by strangers: only ordinary web and mail links may open. Anything else
        // (javascript:, tel:, data:, or an in-app mono:// address) is dropped.
        guard let url = URL(string: href), ["http", "https", "mailto"].contains(url.scheme?.lowercased() ?? "") else {
            return nil
        }
        return url
    }

    private static func attribute(_ name: String, in tag: String) -> String? {
        guard let r = tag.range(of: "\(name)=\"") else { return nil }
        let rest = tag[r.upperBound...]
        guard let end = rest.firstIndex(of: "\"") else { return nil }
        return decode(String(rest[..<end]))
    }

    private static func decode(_ s: String) -> String {
        guard s.contains("&") else { return s }
        var r = s
        for (k, v) in [("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"),
                       ("&apos;", "'"), ("&nbsp;", " ")] {
            r = r.replacingOccurrences(of: k, with: v)
        }
        // Numeric entities like &#8217; and &#x1F600;
        while let start = r.range(of: "&#"), let end = r[start.upperBound...].firstIndex(of: ";"),
              r.distance(from: start.upperBound, to: end) <= 8 {
            let digits = String(r[start.upperBound..<end])
            let code = digits.hasPrefix("x") || digits.hasPrefix("X")
                ? UInt32(digits.dropFirst(), radix: 16) : UInt32(digits)
            guard let c = code, let scalar = Unicode.Scalar(c) else { break }
            r.replaceSubrange(start.lowerBound...end, with: String(Character(scalar)))
        }
        return r.replacingOccurrences(of: "&amp;", with: "&")
    }
}

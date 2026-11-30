// Voxodon. Copyright (c) 2026 William D'angelo (Furball).
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0. See LICENSE.md and NOTICE.

import Foundation

/// An in-app destination. Links inside post text are rewritten to `mono://` URLs for these,
/// so SwiftUI's openURL can hand them to the navigation stack instead of Safari.
enum Route: Hashable {
    case account(String)      // by account id
    case lookup(String)       // by user@host, when only a profile URL is known
    case tag(String)
    case thread(String)       // by status id
    case followers(String)    // an account's followers, by account id
    case following(String)
    case bookmarks
    case favourites
    case followRequests

    var url: URL {
        // A slash inside a value would split it into two path parts, so it's escaped too.
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove("/")
        func encoded(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s }
        switch self {
        case .account(let id): return URL(string: "mono://account/\(encoded(id))")!
        case .lookup(let acct): return URL(string: "mono://lookup/\(encoded(acct))")!
        case .tag(let name): return URL(string: "mono://tag/\(encoded(name))")!
        case .thread(let id): return URL(string: "mono://thread/\(encoded(id))")!
        case .followers(let id): return URL(string: "mono://followers/\(encoded(id))")!
        case .following(let id): return URL(string: "mono://following/\(encoded(id))")!
        case .bookmarks: return URL(string: "mono://bookmarks")!
        case .favourites: return URL(string: "mono://favourites")!
        case .followRequests: return URL(string: "mono://follow-requests")!
        }
    }

    init?(url: URL) {
        guard url.scheme == "mono", let host = url.host else { return nil }
        let arg = url.pathComponents.dropFirst().first?.removingPercentEncoding
        switch (host, arg) {
        case ("account", let id?): self = .account(id)
        case ("lookup", let acct?): self = .lookup(acct)
        case ("tag", let name?): self = .tag(name)
        case ("thread", let id?): self = .thread(id)
        case ("followers", let id?): self = .followers(id)
        case ("following", let id?): self = .following(id)
        case ("bookmarks", _): self = .bookmarks
        case ("favourites", _): self = .favourites
        case ("follow-requests", _): self = .followRequests
        default: return nil
        }
    }

    /// Best-effort "user@host" from a profile URL such as https://host/@user or https://host/users/user.
    static func acct(fromProfileURL href: String) -> String? {
        guard let url = URL(string: href), let host = url.host else { return nil }
        let parts = url.pathComponents.filter { $0 != "/" }
        if let first = parts.first, first.hasPrefix("@") { return "\(first.dropFirst())@\(host)" }
        if parts.count >= 2, parts[0] == "users" { return "\(parts[1])@\(host)" }
        return nil
    }
}

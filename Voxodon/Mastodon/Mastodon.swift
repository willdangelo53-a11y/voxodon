// Voxodon. Copyright (c) 2026 William D'angelo (Furball).
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0. See LICENSE.md and NOTICE.

import Foundation

/// Lets a struct hold an optional value of its own type (Status.reblog, Quote.quotedStatus).
final class Boxed<T: Codable>: Codable {
    let value: T
    init(_ value: T) { self.value = value }
    required init(from decoder: Decoder) throws { value = try T(from: decoder) }
    func encode(to encoder: Encoder) throws { try value.encode(to: encoder) }
}

// MARK: - Custom emoji

struct CustomEmoji: Codable, Hashable {
    let shortcode: String
    let url: URL
    /// A still frame. Animated emoji are shown static so a line of text stays calm.
    let staticUrl: URL
    var visibleInPicker: Bool?
    var category: String?
}

// MARK: - Accounts

struct Account: Codable, Identifiable, Hashable {
    struct Source: Codable, Hashable {
        var privacy: String?
        var sensitive: Bool?
        var language: String?
        /// Whether your followers and following are hidden from other people (only on your own account).
        var hideCollections: Bool?
        /// Your bio as plain text, the way you typed it (`note` on the account is the HTML version).
        var note: String?
        /// How many people are waiting for you to approve their follow.
        var followRequestsCount: Int?
    }

    let id: String
    let username: String
    let acct: String
    let displayName: String
    let avatar: URL
    /// A still copy of the avatar. Lists use this so a screen of animated avatars stays calm and cheap.
    var avatarStatic: URL?
    var note: String?
    var header: URL?
    var url: URL?
    var followersCount: Int?
    var followingCount: Int?
    var statusesCount: Int?
    var locked: Bool?
    var bot: Bool?
    var source: Source?
    /// Custom emoji used in the display name and bio, as :shortcode: in the text.
    var emojis: [CustomEmoji]?

    var name: String { displayName.isEmpty ? username : displayName }
    var staticAvatar: URL { avatarStatic ?? avatar }
    /// True when the account uploaded an animated avatar: Mastodon then serves a different still copy.
    var hasAnimatedAvatar: Bool { avatarStatic != nil && avatarStatic != avatar }
}

struct Relationship: Codable, Hashable {
    let id: String
    var following: Bool
    var followedBy: Bool
    var blocking: Bool
    var muting: Bool
    var requested: Bool?
}

// MARK: - Media, polls, quotes

struct Media: Codable, Identifiable {
    struct Dim: Codable {
        let width: Int?; let height: Int?; let aspect: Double?
        /// Seconds, for video, GIFs and audio.
        var duration: Double?
    }
    struct Meta: Codable { let original: Dim?; let small: Dim? }

    let id: String
    let type: String
    let url: URL?
    let previewUrl: URL?
    let description: String?
    let meta: Meta?

    var isImage: Bool { type == "image" }

    /// Width / height, clamped so one odd image can't take over the timeline.
    var aspect: CGFloat {
        let d = meta?.original ?? meta?.small
        var a = d?.aspect ?? 0
        if a <= 0, let w = d?.width, let h = d?.height, h > 0 { a = Double(w) / Double(h) }
        if a <= 0 { a = 4.0 / 3.0 }
        return CGFloat(min(max(a, 0.75), 2.0))
    }

    /// Originals are sharpest; non-images only have a preview frame.
    var sourceURL: URL? { isImage ? (url ?? previewUrl) : (previewUrl ?? url) }
}

struct Poll: Codable, Identifiable {
    struct Option: Codable {
        let title: String
        let votesCount: Int?
    }

    let id: String
    var expired: Bool
    var multiple: Bool
    var votesCount: Int
    var votersCount: Int?
    var voted: Bool?
    var ownVotes: [Int]?
    var options: [Option]
    var expiresAt: Date?
}

/// Mastodon 4.5 quote posts. `quotedStatus` is nil while pending, declined, or deleted.
struct Quote: Codable {
    var state: String?
    var quotedStatus: Boxed<Status>?
}

struct QuoteApproval: Codable {
    /// "automatic", "manual", "denied" or "unknown" for the signed-in reader.
    var currentUser: String?
}

/// A link's preview: its page title, summary and site.
struct PreviewCard: Codable {
    var url: String?
    var title: String?
    var description: String?
    /// "link", "photo", "video" or "rich".
    var type: String?
    var providerName: String?
}

struct Mention: Codable, Hashable {
    let id: String
    let username: String
    let acct: String
    let url: String
}

struct Tag: Codable, Hashable {
    let name: String
    let url: String?
}

// MARK: - Statuses

struct Status: Codable, Identifiable {
    let id: String
    let createdAt: Date
    let content: String
    let account: Account
    var mediaAttachments: [Media]
    var repliesCount: Int
    var reblogsCount: Int
    var favouritesCount: Int
    var favourited: Bool?
    var reblogged: Bool?
    var bookmarked: Bool?
    /// Whether it's pinned to its author's profile. Mastodon only says so for your own posts.
    var pinned: Bool?
    var reblog: Boxed<Status>?
    let spoilerText: String
    let sensitive: Bool
    let url: URL?
    var inReplyToId: String?
    /// Who the reply is to; the same as the author when it continues their own thread.
    var inReplyToAccountId: String?
    var visibility: String?
    /// The preview Mastodon makes for the first link in the post.
    var card: PreviewCard?
    var mentions: [Mention]?
    var tags: [Tag]?
    var poll: Poll?
    var quote: Quote?
    var quoteApproval: QuoteApproval?
    var editedAt: Date?
    var language: String?
    /// Custom emoji used in the post text and content warning.
    var emojis: [CustomEmoji]?

    /// The post to show: the original when this entry is a boost.
    var display: Status { reblog?.value ?? self }

    /// Boosting needs a public or unlisted post.
    var canBoost: Bool { visibility != "private" && visibility != "direct" }
    var canQuote: Bool { canBoost && quoteApproval?.currentUser != "denied" }
    /// Mastodon lets you pin your own public and quiet public posts, not followers-only or private ones.
    var canPin: Bool { canBoost && reblog == nil }

    /// Replaces the shown post (the original, if this entry is a boost) with a fresh copy.
    func replacingDisplay(with updated: Status) -> Status {
        guard reblog != nil else { return updated }
        var copy = self
        copy.reblog = Boxed(updated)
        return copy
    }
}

struct StatusSource: Codable {
    let id: String
    let text: String
    let spoilerText: String
}

struct StatusContext: Codable {
    var ancestors: [Status]
    var descendants: [Status]
}

// MARK: - Notifications, search, instance

struct AppNotification: Codable, Identifiable {
    let id: String
    let type: String
    let createdAt: Date
    let account: Account
    var status: Status?
}

struct SearchResults: Codable {
    var accounts: [Account]
    var statuses: [Status]
    var hashtags: [Tag]
}

struct InstanceInfo: Codable {
    struct Config: Codable {
        struct Statuses: Codable {
            var maxCharacters: Int?
            var maxMediaAttachments: Int?
        }
        struct Polls: Codable {
            var maxOptions: Int?
            var maxCharactersPerOption: Int?
        }
        struct MediaAttachments: Codable {
            var videoSizeLimit: Int?
            var imageSizeLimit: Int?
        }
        var statuses: Statuses?
        var polls: Polls?
        var mediaAttachments: MediaAttachments?
    }

    var version: String?
    var configuration: Config?

    var maxCharacters: Int { configuration?.statuses?.maxCharacters ?? 500 }
    var maxMedia: Int { configuration?.statuses?.maxMediaAttachments ?? 4 }
    var maxPollOptions: Int { configuration?.polls?.maxOptions ?? 4 }

    /// The largest video file the server accepts. Mastodon's default is 99 MiB.
    var videoSizeLimit: Int { configuration?.mediaAttachments?.videoSizeLimit ?? 40_000_000 }

    /// Quote posts arrived in Mastodon 4.5; older servers ignore the field, so we link instead.
    var supportsQuotes: Bool {
        guard let version else { return false }
        let parts = version.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
        guard parts.count >= 2 else { return false }
        return parts[0] > 4 || (parts[0] == 4 && parts[1] >= 5)
    }
}

enum MastodonCoding {
    private static let withFraction: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    private static let plain = ISO8601DateFormatter()

    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        d.dateDecodingStrategy = .custom { decoder in
            let s = try decoder.singleValueContainer().decode(String.self)
            if let date = withFraction.date(from: s) ?? plain.date(from: s) { return date }
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Bad date \(s)"))
        }
        return d
    }()
}

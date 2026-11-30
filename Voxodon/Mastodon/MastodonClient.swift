// Voxodon. Copyright (c) 2026 William D'angelo (Furball).
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0. See LICENSE.md and NOTICE.

import Foundation

enum APIError: LocalizedError {
    case http(Int, String?)
    case badInstance
    case noCode
    case unreadable(String)

    var errorDescription: String? {
        switch self {
        case .http(let code, let message):
            if let message, !message.isEmpty { return message }
            return "The server returned an error (\(code))."
        case .badInstance: return "Enter an instance like mastodon.social."
        case .noCode: return "Sign-in was cancelled."
        case .unreadable(let detail): return "Your server's reply wasn't in the format Voxodon expected (\(detail))." 
        }
    }
}

/// Where a list of posts comes from.
enum FeedSource: Hashable {
    enum AccountFilter: String, Hashable { case posts, replies, media }

    case home
    /// Every public post the server knows about, from its own users and everyone they connect to.
    case federated
    case tag(String)
    case account(String, AccountFilter)
    case bookmarks
    case favourites

    /// Bookmarks and favourites page by their own ids, not status ids, so they load once.
    var pagesByStatusID: Bool {
        switch self {
        case .bookmarks, .favourites: return false
        default: return true
        }
    }
}

/// What a reader can do to a post.
enum StatusChange {
    case favourite, boost, bookmark, pin, delete
    case vote([Int])
    case moderate(ModerationAction)
}

enum ModerationAction: Identifiable {
    case mute, block, report
    var id: Self { self }

    var title: String {
        switch self {
        case .mute: return "Mute"
        case .block: return "Block"
        case .report: return "Report"
        }
    }
}

enum StatusResult {
    /// A fresh copy of the shown post.
    case updated(Status)
    case removed(statusID: String)
    case removedAccount(id: String)
    case none
}

/// Everything needed to create or edit a post.
struct StatusDraft {
    struct PollDraft {
        var options: [String]
        var expiresIn: Int
        var multiple: Bool
    }

    var text = ""
    var spoiler = ""
    var visibility = "public"
    var sensitive = false
    var inReplyTo: String?
    var quotedStatusID: String?
    var mediaIDs: [String] = []
    /// Alt text for media already attached to a post being edited. The media endpoint can't change
    /// these, so they travel inside the edit itself.
    var mediaAttributes: [(id: String, description: String)] = []
    var poll: PollDraft?
    var language: String?
}

/// The session used for every Mastodon API call. It writes nothing to disk (responses include
/// direct messages and notifications), keeps no cookies, and refuses to follow a redirect to a
/// different host, so the access token can never be sent anywhere but the server you signed in to.
private final class APISessionDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        let sameHost = request.url?.host == task.originalRequest?.url?.host
        completionHandler(sameHost ? request : nil)
    }
}

enum APISession {
    fileprivate static let delegate = APISessionDelegate()
    static let shared: URLSession = {
        let config = URLSessionConfiguration.default
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.tlsMinimumSupportedProtocolVersion = .TLSv12
        return URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
    }()
}

struct MastodonClient {
    let host: String
    var token: String?
    /// When set, the home timeline reads this public hashtag instead. Used by the debug demo flag.
    var tag: String?
    /// The demo hashtag feed shows only posts with media, unless this is turned off.
    var tagOnlyMedia = true
    /// Always https and the default port for real servers. Tests point these at a local mock.
    var scheme = "https"
    var port: Int?

    /// Strips scheme, path and whitespace so "https://Mastodon.social/" becomes "mastodon.social".
    static func normalize(_ input: String) -> String? {
        var s = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        for prefix in ["https://", "http://"] where s.hasPrefix(prefix) { s.removeFirst(prefix.count) }
        // "@me@mas.to" or "me@mas.to": the server is the part after the last @.
        if !s.contains("/"), let at = s.lastIndex(of: "@") { s = String(s[s.index(after: at)...]) }
        s = s.split(separator: "/").first.map(String.init) ?? ""
        return s.contains(".") ? s : nil
    }

    // MARK: Transport

    static func formBody(_ fields: [String: String]) -> Data? {
        var f = URLComponents()
        f.queryItems = fields.map { URLQueryItem(name: $0.key, value: $0.value) }
        return f.percentEncodedQuery?.data(using: .utf8)
    }

    func request(_ method: String, _ path: String, query: [URLQueryItem] = [],
                 form: [String: String] = [:], body: Data? = nil, contentType: String? = nil,
                 headers: [String: String] = [:]) async throws -> Data {
        try await requestRaw(method, path, query: query, form: form, body: body,
                             contentType: contentType, headers: headers).data
    }

    /// Like `request`, but also returns the HTTP status. Mastodon answers 206 while a video is
    /// still processing and 200 once it's ready, and the difference matters.
    func requestRaw(_ method: String, _ path: String, query: [URLQueryItem] = [],
                    form: [String: String] = [:], body: Data? = nil, contentType: String? = nil,
                    headers: [String: String] = [:]) async throws -> (data: Data, status: Int) {
        let full = try await requestFull(method, path, query: query, form: form, body: body,
                                         contentType: contentType, headers: headers)
        return (full.data, full.status)
    }

    /// Like `requestRaw`, and also returns the `Link` header, which Mastodon uses to say where the next page is.
    func requestFull(_ method: String, _ path: String, query: [URLQueryItem] = [],
                     form: [String: String] = [:], body: Data? = nil, contentType: String? = nil,
                     headers: [String: String] = [:]) async throws -> (data: Data, status: Int, link: String?) {
        let req = try makeRequest(method, path, query: query, headers: headers)
        var request = req
        if let body {
            request.httpBody = body
            request.setValue(contentType ?? "application/json", forHTTPHeaderField: "Content-Type")
        } else if !form.isEmpty {
            request.httpBody = Self.formBody(form)
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        }
        let (data, resp) = try await APISession.shared.data(for: request)
        let status = try Self.checked(data, resp)
        return (data, status, (resp as? HTTPURLResponse)?.value(forHTTPHeaderField: "Link"))
    }

    private func makeRequest(_ method: String, _ path: String, query: [URLQueryItem] = [],
                             headers: [String: String] = [:]) throws -> URLRequest {
        var c = URLComponents()
        c.scheme = scheme
        c.host = host
        c.port = port
        c.path = path
        if !query.isEmpty { c.queryItems = query }
        guard let url = c.url else { throw APIError.badInstance }

        var req = URLRequest(url: url)
        req.httpMethod = method
        if let token { req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
        return req
    }

    /// Returns the status code, or throws with the server's own error message.
    private static func checked(_ data: Data, _ resp: URLResponse) throws -> Int {
        guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            let message = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"] as? String
            throw APIError.http(code, message)
        }
        return http.statusCode
    }

    private func get<T: Decodable>(_ type: T.Type, _ path: String, _ query: [URLQueryItem] = []) async throws -> T {
        try MastodonCoding.decoder.decode(type, from: try await request("GET", path, query: query))
    }

    private func send<T: Decodable>(_ type: T.Type, _ method: String, _ path: String,
                                    form: [String: String] = [:]) async throws -> T {
        try MastodonCoding.decoder.decode(type, from: try await request(method, path, form: form))
    }

    private static func page(_ maxID: String?, limit: Int = 20) -> [URLQueryItem] {
        var q = [URLQueryItem(name: "limit", value: "\(limit)")]
        if let maxID { q.append(URLQueryItem(name: "max_id", value: maxID)) }
        return q
    }

    // MARK: Feeds

    func feed(_ source: FeedSource, maxID: String? = nil) async throws -> [Status] {
        var q = Self.page(maxID)
        switch source {
        case .home:
            if let tag {
                if tagOnlyMedia { q.append(URLQueryItem(name: "only_media", value: "true")) }
                return try await get([Status].self, "/api/v1/timelines/tag/\(tag)", q)
            }
            return try await get([Status].self, "/api/v1/timelines/home", q)
        case .federated:
            return try await get([Status].self, "/api/v1/timelines/public", q)
        case .tag(let name):
            return try await get([Status].self, "/api/v1/timelines/tag/\(name)", q)
        case .account(let id, let filter):
            switch filter {
            case .posts: q.append(URLQueryItem(name: "exclude_replies", value: "true"))
            case .replies: break
            case .media: q.append(URLQueryItem(name: "only_media", value: "true"))
            }
            return try await get([Status].self, "/api/v1/accounts/\(id)/statuses", q)
        case .bookmarks:
            return try await get([Status].self, "/api/v1/bookmarks", [URLQueryItem(name: "limit", value: "40")])
        case .favourites:
            return try await get([Status].self, "/api/v1/favourites", [URLQueryItem(name: "limit", value: "40")])
        }
    }

    /// One page of bookmarks or favourites. Mastodon pages these by its own cursor (in the `Link`
    /// header), not by post id, so the next page's cursor comes back with each one. A nil cursor
    /// in the result means that was the last page.
    func feedPage(_ source: FeedSource, cursor: String?) async throws -> (statuses: [Status], next: String?) {
        let path: String
        switch source {
        case .bookmarks: path = "/api/v1/bookmarks"
        case .favourites: path = "/api/v1/favourites"
        default: return (try await feed(source, maxID: cursor), nil)
        }
        var q = [URLQueryItem(name: "limit", value: "20")]
        if let cursor { q.append(URLQueryItem(name: "max_id", value: cursor)) }
        let page = try await requestFull("GET", path, query: q)
        let statuses = try MastodonCoding.decoder.decode([Status].self, from: page.data)
        return (statuses, Self.nextCursor(inLink: page.link))
    }

    /// Reads `max_id` from the `rel="next"` address in a Link header.
    static func nextCursor(inLink link: String?) -> String? {
        guard let link else { return nil }
        for part in link.split(separator: ",") where part.contains("rel=\"next\"") {
            guard let open = part.firstIndex(of: "<"), let close = part.firstIndex(of: ">"), open < close,
                  let url = URLComponents(string: String(part[part.index(after: open)..<close])) else { continue }
            return url.queryItems?.first(where: { $0.name == "max_id" })?.value
        }
        return nil
    }

    func notifications(maxID: String? = nil, mentionsOnly: Bool = false) async throws -> [AppNotification] {
        var q = Self.page(maxID, limit: 30)
        if mentionsOnly { q.append(URLQueryItem(name: "types[]", value: "mention")) }
        return try await get([AppNotification].self, "/api/v1/notifications", q)
    }

    // MARK: Accounts

    func verifyCredentials() async throws -> Account {
        try await get(Account.self, "/api/v1/accounts/verify_credentials")
    }

    func account(id: String) async throws -> Account { try await get(Account.self, "/api/v1/accounts/\(id)") }

    func lookup(acct: String) async throws -> Account {
        try await get(Account.self, "/api/v1/accounts/lookup", [URLQueryItem(name: "acct", value: acct)])
    }

    func relationship(id: String) async throws -> Relationship? {
        try await get([Relationship].self, "/api/v1/accounts/relationships", [URLQueryItem(name: "id[]", value: id)]).first
    }

    func setFollow(_ id: String, _ on: Bool) async throws -> Relationship {
        try await send(Relationship.self, "POST", "/api/v1/accounts/\(id)/\(on ? "follow" : "unfollow")")
    }

    /// One page of an account's followers or following. Pages are joined by cursors in the `Link` header,
    /// like bookmarks, and a page holds up to 80. An account that hides its lists returns an empty list.
    func accountList(_ id: String, followers: Bool, cursor: String?) async throws -> (accounts: [Account], next: String?) {
        var q = [URLQueryItem(name: "limit", value: "40")]
        if let cursor { q.append(URLQueryItem(name: "max_id", value: cursor)) }
        let page = try await requestFull("GET", "/api/v1/accounts/\(id)/\(followers ? "followers" : "following")", query: q)
        return (try Self.decodeReply([Account].self, from: page.data), Self.nextCursor(inLink: page.link))
    }

    /// One page of people asking to follow you. Paged by cursors in the `Link` header.
    func followRequests(cursor: String?) async throws -> (accounts: [Account], next: String?) {
        var q = [URLQueryItem(name: "limit", value: "40")]
        if let cursor { q.append(URLQueryItem(name: "max_id", value: cursor)) }
        let page = try await requestFull("GET", "/api/v1/follow_requests", query: q)
        return (try Self.decodeReply([Account].self, from: page.data), Self.nextCursor(inLink: page.link))
    }

    /// Accepts or declines someone's request to follow you.
    func answerFollowRequest(_ accountID: String, accept: Bool) async throws -> Relationship {
        try Self.decodeReply(Relationship.self, from: try await request(
            "POST", "/api/v1/follow_requests/\(accountID)/\(accept ? "authorize" : "reject")"))
    }

    /// Hides your followers and following from other people, or shows them again. Returns your updated account.
    func setHideCollections(_ hide: Bool) async throws -> Account {
        try Self.decodeReply(Account.self, from: try await request(
            "PATCH", "/api/v1/accounts/update_credentials", form: ["hide_collections": hide ? "true" : "false"]))
    }

    /// An image for a profile, ready to upload: its bytes and type.
    struct ProfileImage {
        var data: Data
        var mime: String
        var filename: String
    }

    /// Changes your name, bio, avatar or banner. Only what's passed is sent; the rest stays as it is.
    func updateProfile(displayName: String?, note: String?,
                       avatar: ProfileImage?, header: ProfileImage?) async throws -> Account {
        let boundary = "mono-\(UUID().uuidString)"
        var body = Data()
        func field(_ name: String, _ value: String) {
            body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n".utf8))
            body.append(Data(value.utf8))
            body.append(Data("\r\n".utf8))
        }
        func file(_ name: String, _ image: ProfileImage) {
            body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"; filename=\"\(image.filename)\"\r\nContent-Type: \(image.mime)\r\n\r\n".utf8))
            body.append(image.data)
            body.append(Data("\r\n".utf8))
        }
        if let displayName { field("display_name", displayName) }
        if let note { field("note", note) }
        if let avatar { file("avatar", avatar) }
        if let header { file("header", header) }
        body.append(Data("--\(boundary)--\r\n".utf8))
        let data = try await request("PATCH", "/api/v1/accounts/update_credentials", body: body,
                                     contentType: "multipart/form-data; boundary=\(boundary)")
        return try Self.decodeReply(Account.self, from: data)
    }

    func block(account id: String) async throws {
        _ = try await request("POST", "/api/v1/accounts/\(id)/block")
    }

    func mute(account id: String) async throws {
        _ = try await request("POST", "/api/v1/accounts/\(id)/mute")
    }

    /// Mutes or unmutes an account: their posts and boosts stop appearing in your timelines.
    func setMute(_ id: String, _ on: Bool) async throws -> Relationship {
        try await send(Relationship.self, "POST", "/api/v1/accounts/\(id)/\(on ? "mute" : "unmute")")
    }

    /// Blocks or unblocks an account: neither of you sees the other, and they stop following you.
    func setBlock(_ id: String, _ on: Bool) async throws -> Relationship {
        try await send(Relationship.self, "POST", "/api/v1/accounts/\(id)/\(on ? "block" : "unblock")")
    }

    /// Why a post or account is being reported, in Mastodon's categories.
    enum ReportReason: String, CaseIterable, Identifiable {
        case spam, abuse, illegal, other
        var id: String { rawValue }
        var category: String {
            switch self {
            case .spam: return "spam"
            case .illegal: return "legal"
            case .abuse, .other: return "other"
            }
        }
        var title: String {
            switch self {
            case .spam: return "It's spam"
            case .abuse: return "It's abusive or harmful"
            case .illegal: return "It's illegal"
            case .other: return "Something else"
            }
        }
    }

    /// Reports an account (and a post of theirs, if given) to your server's moderators, and to
    /// theirs when they're on another server.
    func report(account id: String, statusID: String?, reason: ReportReason, forward: Bool) async throws {
        var body: [String: Any] = [
            "account_id": id, "category": reason.category, "forward": forward,
            "comment": reason == .abuse ? "Abusive or harmful (reported with Voxodon)" : "Reported with Voxodon",
        ]
        if let statusID { body["status_ids"] = [statusID] }
        _ = try await request("POST", "/api/v1/reports", body: try JSONSerialization.data(withJSONObject: body))
    }

    func report(account id: String, statusID: String, comment: String = "") async throws {
        _ = try await request("POST", "/api/v1/reports", form: [
            "account_id": id, "status_ids[]": statusID, "comment": comment,
        ])
    }

    // MARK: Statuses

    func status(id: String) async throws -> Status { try await get(Status.self, "/api/v1/statuses/\(id)") }

    func context(id: String) async throws -> StatusContext {
        try await get(StatusContext.self, "/api/v1/statuses/\(id)/context")
    }

    func setFavourite(_ id: String, _ on: Bool) async throws -> Status {
        try await send(Status.self, "POST", "/api/v1/statuses/\(id)/\(on ? "favourite" : "unfavourite")")
    }

    func setBoost(_ id: String, _ on: Bool) async throws -> Status {
        try await send(Status.self, "POST", "/api/v1/statuses/\(id)/\(on ? "reblog" : "unreblog")")
    }

    func setBookmark(_ id: String, _ on: Bool) async throws -> Status {
        try await send(Status.self, "POST", "/api/v1/statuses/\(id)/\(on ? "bookmark" : "unbookmark")")
    }

    /// Pins one of your own posts to the top of your profile, or unpins it.
    func setPinned(_ id: String, _ on: Bool) async throws -> Status {
        try await send(Status.self, "POST", "/api/v1/statuses/\(id)/\(on ? "pin" : "unpin")")
    }

    /// The posts an account has pinned to its profile, newest pin first.
    func pinned(account id: String) async throws -> [Status] {
        try await get([Status].self, "/api/v1/accounts/\(id)/statuses", [URLQueryItem(name: "pinned", value: "true")])
    }

    func delete(statusID id: String) async throws {
        _ = try await request("DELETE", "/api/v1/statuses/\(id)")
    }

    func vote(poll id: String, choices: [Int]) async throws -> Poll {
        let body = try JSONSerialization.data(withJSONObject: ["choices": choices])
        return try MastodonCoding.decoder.decode(
            Poll.self, from: try await request("POST", "/api/v1/polls/\(id)/votes", body: body))
    }

    /// Applies a reader's action and returns what changed. The server returns the post itself
    /// for favourite and bookmark, and the new boost (wrapping the post) for boost.
    func perform(_ change: StatusChange, on wrapper: Status) async throws -> StatusResult {
        let target = wrapper.display
        switch change {
        case .favourite: return .updated(try await setFavourite(target.id, !(target.favourited ?? false)).display)
        case .boost: return .updated(try await setBoost(target.id, !(target.reblogged ?? false)).display)
        case .bookmark: return .updated(try await setBookmark(target.id, !(target.bookmarked ?? false)).display)
        case .pin: return .updated(try await setPinned(target.id, !(target.pinned ?? false)).display)
        case .delete:
            try await delete(statusID: target.id)
            return .removed(statusID: target.id)
        case .vote(let choices):
            guard let poll = target.poll else { return .none }
            var updated = target
            updated.poll = try await vote(poll: poll.id, choices: choices)
            return .updated(updated)
        case .moderate(let action):
            switch action {
            case .mute:
                try await mute(account: target.account.id)
                return .removedAccount(id: target.account.id)
            case .block:
                try await block(account: target.account.id)
                return .removedAccount(id: target.account.id)
            case .report:
                try await report(account: target.account.id, statusID: target.id)
                return .none
            }
        }
    }

    // MARK: Search and instance

    func search(_ query: String) async throws -> SearchResults {
        try await get(SearchResults.self, "/api/v2/search", [
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "resolve", value: "true"),
            URLQueryItem(name: "limit", value: "15"),
        ])
    }

    /// The server's custom emoji, for the compose picker.
    func customEmojis() async throws -> [CustomEmoji] { try await get([CustomEmoji].self, "/api/v1/custom_emojis") }

    /// Decodes a reply, and if it can't be read, says which part was wrong instead of a vague error.
    static func decodeReply<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        do { return try MastodonCoding.decoder.decode(type, from: data) }
        catch let error as DecodingError {
            let path: ([CodingKey]) -> String = { $0.map(\.stringValue).joined(separator: ".") }
            switch error {
            case .keyNotFound(let key, let ctx): throw APIError.unreadable("missing \(path(ctx.codingPath + [key]))")
            case .typeMismatch(_, let ctx), .valueNotFound(_, let ctx): throw APIError.unreadable("wrong type at \(path(ctx.codingPath))")
            case .dataCorrupted: throw APIError.unreadable("not valid JSON")
            @unknown default: throw APIError.unreadable("unknown")
            }
        }
    }

    func instance() async throws -> InstanceInfo { try await get(InstanceInfo.self, "/api/v2/instance") }

    // MARK: Posting

    private static func json(for draft: StatusDraft, includeReply: Bool) -> [String: Any] {
        var body: [String: Any] = [
            "status": draft.text,
            "visibility": draft.visibility,
            "sensitive": draft.sensitive,
            "media_ids": draft.mediaIDs,
        ]
        if !draft.spoiler.isEmpty { body["spoiler_text"] = draft.spoiler }
        if !includeReply, !draft.mediaAttributes.isEmpty {
            body["media_attributes"] = draft.mediaAttributes.map { ["id": $0.id, "description": $0.description] }
        }
        if includeReply, let id = draft.inReplyTo { body["in_reply_to_id"] = id }
        if includeReply, let id = draft.quotedStatusID { body["quoted_status_id"] = id }
        if let language = draft.language { body["language"] = language }
        if let poll = draft.poll {
            body["poll"] = ["options": poll.options, "expires_in": poll.expiresIn, "multiple": poll.multiple]
        }
        return body
    }

    /// `idempotencyKey` makes a retried request create only one post.
    func post(_ draft: StatusDraft, idempotencyKey: String) async throws -> Status {
        let body = try JSONSerialization.data(withJSONObject: Self.json(for: draft, includeReply: true))
        return try MastodonCoding.decoder.decode(Status.self, from: try await request(
            "POST", "/api/v1/statuses", body: body, headers: ["Idempotency-Key": idempotencyKey]))
    }

    func edit(statusID: String, _ draft: StatusDraft) async throws -> Status {
        let body = try JSONSerialization.data(withJSONObject: Self.json(for: draft, includeReply: false))
        return try MastodonCoding.decoder.decode(
            Status.self, from: try await request("PUT", "/api/v1/statuses/\(statusID)", body: body))
    }

    /// Uploads one image. Returns the attachment id to put in `StatusDraft.mediaIDs`.
    func upload(jpeg: Data, description: String) async throws -> String {
        let boundary = "mono-\(UUID().uuidString)"
        var body = Data()
        func append(_ s: String) { body.append(Data(s.utf8)) }
        if !description.isEmpty {
            append("--\(boundary)\r\nContent-Disposition: form-data; name=\"description\"\r\n\r\n\(description)\r\n")
        }
        append("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"photo.jpg\"\r\n")
        append("Content-Type: image/jpeg\r\n\r\n")
        body.append(jpeg)
        append("\r\n--\(boundary)--\r\n")
        let data = try await request("POST", "/api/v2/media", body: body,
                                     contentType: "multipart/form-data; boundary=\(boundary)")
        return try MastodonCoding.decoder.decode(Media.self, from: data).id
    }

    /// Uploads a file (a video) without loading it into memory: the multipart body is written to a
    /// temporary file in chunks and streamed from disk. Returns the attachment id.
    /// Large videos are processed in the background, so call `waitUntilProcessed` before posting.
    func upload(file: URL, mime: String, filename: String) async throws -> String {
        let boundary = "mono-\(UUID().uuidString)"
        let bodyFile = FileManager.default.temporaryDirectory.appendingPathComponent("upload-\(UUID().uuidString)")
        FileManager.default.createFile(atPath: bodyFile.path, contents: nil)
        defer { try? FileManager.default.removeItem(at: bodyFile) }

        let writer = try FileHandle(forWritingTo: bodyFile)
        let reader = try FileHandle(forReadingFrom: file)
        defer { try? writer.close(); try? reader.close() }
        try writer.write(contentsOf: Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(filename)\"\r\nContent-Type: \(mime)\r\n\r\n".utf8))
        while let chunk = try reader.read(upToCount: 1_048_576), !chunk.isEmpty {
            try writer.write(contentsOf: chunk)
        }
        try writer.write(contentsOf: Data("\r\n--\(boundary)--\r\n".utf8))
        try writer.close()

        var request = try makeRequest("POST", "/api/v2/media")
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 300
        let (data, resp) = try await APISession.shared.upload(for: request, fromFile: bodyFile)
        _ = try Self.checked(data, resp)
        return try MastodonCoding.decoder.decode(Media.self, from: data).id
    }

    /// Videos are transcoded after upload. The server answers 206 until the attachment is ready
    /// and 200 after; attaching it to a post any earlier fails with "not finished processing".
    func waitUntilProcessed(mediaID: String, timeout: TimeInterval = 180) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while true {
            let result = try await requestRaw("GET", "/api/v1/media/\(mediaID)")
            if result.status == 200 { return }
            if Date() > deadline { throw APIError.http(408, "The server is taking too long to process the video.") }
            try await Task.sleep(nanoseconds: 1_000_000_000)
        }
    }

    /// The plain text of one of your posts, for editing (the timeline only has its HTML).
    func source(statusID: String) async throws -> StatusSource {
        try MastodonCoding.decoder.decode(
            StatusSource.self, from: try await request("GET", "/api/v1/statuses/\(statusID)/source"))
    }

    func updateMedia(id: String, description: String) async throws {
        _ = try await request("PUT", "/api/v1/media/\(id)", form: ["description": description])
    }
}

enum OAuth {
    /// Each app signs in under its own name and comes back through its own address:
    /// "voxodon://oauth" for Voxodon (named after the app's bundle identifier).
    static var scheme: String {
        Bundle.main.bundleIdentifier?.split(separator: ".").last.map { $0.lowercased() } ?? "voxodon"
    }
    static var redirect: String { "\(scheme)://oauth" }
    static var clientName: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "Voxodon"
    }
    #if VOXODON_PUSH
    static let scopes = "read write follow push"
    #else
    static let scopes = "read write follow"
    #endif

    private struct AppCredentials: Decodable { let clientId: String; let clientSecret: String }
    private struct Token: Decodable { let accessToken: String }

    /// Registers the app on the instance, runs the browser sign-in, returns an access token.
    /// `authenticate` presents the authorize URL and returns the callback URL.
    static func signIn(host: String, authenticate: (URL) async throws -> URL) async throws -> String {
        let anon = MastodonClient(host: host, token: nil)

        let appData = try await anon.request("POST", "/api/v1/apps", form: [
            "client_name": clientName, "redirect_uris": redirect, "scopes": scopes,
        ])
        let app = try MastodonCoding.decoder.decode(AppCredentials.self, from: appData)

        var a = URLComponents()
        a.scheme = "https"; a.host = host; a.path = "/oauth/authorize"
        a.queryItems = [
            URLQueryItem(name: "client_id", value: app.clientId),
            URLQueryItem(name: "scope", value: scopes),
            URLQueryItem(name: "redirect_uri", value: redirect),
            URLQueryItem(name: "response_type", value: "code"),
        ]
        guard let authURL = a.url else { throw APIError.badInstance }

        let callback = try await authenticate(authURL)
        guard let code = URLComponents(url: callback, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "code" })?.value else { throw APIError.noCode }

        let tokenData = try await anon.request("POST", "/oauth/token", form: [
            "grant_type": "authorization_code", "code": code,
            "client_id": app.clientId, "client_secret": app.clientSecret,
            "redirect_uri": redirect, "scope": scopes,
        ])
        return try MastodonCoding.decoder.decode(Token.self, from: tokenData).accessToken
    }
}

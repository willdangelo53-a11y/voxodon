// Voxodon. Copyright (c) 2026 William D'angelo (Furball).
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0. See LICENSE.md and NOTICE.

// Voxodon. Copyright (c) 2026 William D'angelo (Furball).
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0. See LICENSE.md and NOTICE.

import Foundation

// Push notifications through Mastodon's Web Push API. Only built with project-push.yml.

/// Which kinds of notification to receive.
struct PushAlerts: Codable, Equatable {
    var mention = true
    var favourite = true
    var reblog = true
    var follow = true
    var poll = true

    /// The Mastodon API names. Follow requests and edits come along with the follow and mention settings.
    var apiBody: [String: Bool] {
        ["mention": mention, "favourite": favourite, "reblog": reblog, "follow": follow,
         "follow_request": follow, "poll": poll, "update": mention, "status": false]
    }
}

/// Mastodon's reply when you subscribe. Read leniently: servers differ in whether the id is text or a
/// number and in which extra fields they add, and only the signing key matters here.
struct PushSubscriptionInfo: Decodable {
    let id: String
    /// The Mastodon server's VAPID public key. The relay uses it to check that a push is really from this server.
    let serverKey: String?
    /// True when the server confirmed standards-compliant (RFC 8291) encryption.
    let standard: Bool?

    private enum CodingKeys: String, CodingKey { case id, serverKey, standard }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let text = try? c.decode(String.self, forKey: .id) {
            id = text
        } else if let number = try? c.decode(Int.self, forKey: .id) {
            id = String(number)
        } else {
            id = ""
        }
        serverKey = try? c.decodeIfPresent(String.self, forKey: .serverKey)
        standard = try? c.decodeIfPresent(Bool.self, forKey: .standard)
    }
}

extension MastodonClient {
    func subscribePush(endpoint: String, p256dh: String, auth: String, alerts: PushAlerts) async throws -> PushSubscriptionInfo {
        // "standard": true asks for RFC 8291 encryption (aes128gcm), which the app decrypts. Without it,
        // Mastodon 4.4 and later fall back to an older scheme. Older servers simply ignore the field.
        let body = try JSONSerialization.data(withJSONObject: [
            "subscription": ["endpoint": endpoint, "standard": true, "keys": ["p256dh": p256dh, "auth": auth]],
            "data": ["alerts": alerts.apiBody, "policy": "all"],
        ] as [String: Any])
        return try Self.decodeReply(PushSubscriptionInfo.self,
                                    from: try await request("POST", "/api/v1/push/subscription", body: body))
    }

    /// Nil when this sign-in has no push subscription.
    func pushSubscription() async throws -> PushSubscriptionInfo? {
        do { return try Self.decodeReply(PushSubscriptionInfo.self, from: try await request("GET", "/api/v1/push/subscription")) }
        catch APIError.http(404, _) { return nil }
    }

    func updatePushAlerts(_ alerts: PushAlerts) async throws {
        let body = try JSONSerialization.data(withJSONObject: ["data": ["alerts": alerts.apiBody, "policy": "all"]] as [String: Any])
        _ = try await request("PUT", "/api/v1/push/subscription", body: body)
    }

    func deletePushSubscription() async throws {
        _ = try await request("DELETE", "/api/v1/push/subscription")
    }

    /// The server's push signing key, from its instance information (used when a subscription
    /// reply leaves it out).
    func vapidKey() async throws -> String? {
        struct Info: Decodable {
            struct Config: Decodable {
                struct Vapid: Decodable { var publicKey: String? }
                var vapid: Vapid?
            }
            var configuration: Config?
        }
        let data = try await request("GET", "/api/v2/instance")
        return try MastodonCoding.decoder.decode(Info.self, from: data).configuration?.vapid?.publicKey
    }
}

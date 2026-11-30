// Voxodon. Copyright (c) 2026 William D'angelo (Furball).
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0. See LICENSE.md and NOTICE.

import Foundation
import Observation
import Security

enum Keychain {
    private static func query(_ key: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         // The sign-in is kept under the app's own bundle identifier.
         kSecAttrService as String: Bundle.main.bundleIdentifier ?? "voxodon",
         kSecAttrAccount as String: key]
    }

    static func set(_ value: String, for key: String) {
        SecItemDelete(query(key) as CFDictionary)
        var q = query(key)
        q[kSecValueData as String] = Data(value.utf8)
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(q as CFDictionary, nil)
    }

    static func get(_ key: String) -> String? {
        var q = query(key)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }

    static func remove(_ key: String) { SecItemDelete(query(key) as CFDictionary) }
}

@MainActor @Observable
final class Session {
    private(set) var host: String?
    private(set) var token: String?
    /// The signed-in account, loaded after launch. Used to show Edit and Delete on your own posts.
    private(set) var me: Account?
    /// Character and attachment limits, and whether the server supports quote posts.
    private(set) var instance = InstanceInfo()
    /// The server's custom emoji, for the compose picker.
    private(set) var customEmojis: [CustomEmoji] = []

    #if DEBUG
    /// Launch with `-demoTag video` to browse a public hashtag without signing in.
    private var demoTag: String?
    #endif

    var client: MastodonClient? {
        #if DEBUG
        if let demoTag {
            var c = MastodonClient(host: "mastodon.social", token: nil, tag: demoTag)
            c.tagOnlyMedia = !CommandLine.arguments.contains("-demoAll")   // `-demoAll` includes text-only posts
            // `-demoServer http://127.0.0.1:8098` browses a local stand-in server instead, for
            // screenshots and tests with made-up posts.
            let args = CommandLine.arguments
            if let i = args.firstIndex(of: "-demoServer"), i + 1 < args.count,
               let url = URL(string: args[i + 1]), let host = url.host {
                c = MastodonClient(host: host, token: nil, tag: demoTag)
                c.tagOnlyMedia = false
                c.scheme = url.scheme ?? "http"
                c.port = url.port
            }
            return c
        }
        #endif
        guard let host, let token else { return nil }
        return MastodonClient(host: host, token: token)
    }

    init() {
        host = UserDefaults.standard.string(forKey: "host")
        token = host == nil ? nil : Keychain.get("token")
        // Earlier versions stored the token so it could move to a new phone through a backup. Saving it
        // again applies the stricter "this device only" protection.
        if let token { Keychain.set(token, for: "token") }
        #if DEBUG
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "-demoTag"), i + 1 < args.count { demoTag = args[i + 1] }
        #endif
    }

    /// Loads your account and the server's limits. Failures are harmless: defaults apply.
    func loadProfile() async {
        guard let client, token != nil else { return }
        async let account: Account? = {
            do { return try await client.verifyCredentials() }
            catch APIError.http(let code, _) where code == 401 || code == 403 {
                // The server no longer accepts this sign-in (revoked, or the app was removed from the account).
                await MainActor.run { self.signOut() }
                return nil
            }
            catch { return nil }
        }()
        async let info = try? client.instance()
        async let emojis = try? client.customEmojis()
        if let account = await account { me = account }
        if let info = await info { instance = info }
        if let emojis = await emojis { customEmojis = emojis.filter { $0.visibleInPicker != false } }
    }

    /// Replaces your account details after you change a setting on the server.
    func updateMe(_ account: Account) { me = account }

    func signIn(instance: String, authenticate: (URL) async throws -> URL) async throws {
        guard let host = MastodonClient.normalize(instance) else { throw APIError.badInstance }
        let t = try await OAuth.signIn(host: host, authenticate: authenticate)
        Keychain.set(t, for: "token")
        UserDefaults.standard.set(host, forKey: "host")
        self.host = host
        self.token = t
    }

    func signOut() {
        // A half-written post belongs to the account that wrote it.
        UserDefaults.standard.removeObject(forKey: "composeDraft")
        Keychain.remove("token")
        UserDefaults.standard.removeObject(forKey: "host")
        host = nil
        token = nil
        me = nil
    }
}

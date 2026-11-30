// Voxodon. Copyright (c) 2026 William D'angelo (Furball).
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0. See LICENSE.md and NOTICE.

import CryptoKit
import Foundation
import Security

/// Where the push decryption key lives. The app creates it; the notification extension, a separate
/// process, reads it to decrypt each notification. The Keychain is shared between the two through
/// the app group. The key never leaves the phone: Mastodon only ever receives the public half.
enum PushKeyStore {
    /// The app group the app and its notification extension share, from Info.plist
    /// (`VoxodonAppGroup`, set from the VOXODON_APP_GROUP build setting in project-push.yml).
    static let group = Bundle.main.object(forInfoDictionaryKey: "VoxodonAppGroup") as? String ?? ""
    private static var service: String { group + ".push" }
    private static let account = "webpush-keys"

    private struct Stored: Codable {
        let privateKey: String
        let auth: String
    }

    private static func query(inGroup: Bool) -> [String: Any] {
        var q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        if inGroup { q[kSecAttrAccessGroup as String] = group }
        return q
    }

    static func save(_ keys: WebPush.Keys) {
        let stored = Stored(privateKey: keys.privateKey.rawRepresentation.base64URLEncoded(),
                            auth: keys.auth.base64URLEncoded())
        guard let data = try? JSONEncoder().encode(stored) else { return }
        delete()
        for inGroup in [true, false] {
            var q = query(inGroup: inGroup)
            q[kSecValueData as String] = data
            // Readable after the first unlock, so a notification arriving while the phone is locked
            // can still be decrypted. Never backed up or synced to another device.
            q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            if SecItemAdd(q as CFDictionary, nil) == errSecSuccess { return }
        }
    }

    static func load() -> WebPush.Keys? {
        for inGroup in [true, false] {
            var q = query(inGroup: inGroup)
            q[kSecReturnData as String] = true
            q[kSecMatchLimit as String] = kSecMatchLimitOne
            var out: CFTypeRef?
            guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess,
                  let data = out as? Data,
                  let stored = try? JSONDecoder().decode(Stored.self, from: data),
                  let raw = Data(base64URL: stored.privateKey), let auth = Data(base64URL: stored.auth),
                  let key = try? P256.KeyAgreement.PrivateKey(rawRepresentation: raw) else { continue }
            return WebPush.Keys(privateKey: key, auth: auth)
        }
        return nil
    }

    /// True if the key is in the shared group (where the extension looks), not just the app's own keychain.
    static func isSharedWithExtension() -> Bool {
        var q = query(inGroup: true)
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        return SecItemCopyMatching(q as CFDictionary, nil) == errSecSuccess
    }

    static func delete() {
        for inGroup in [true, false] { SecItemDelete(query(inGroup: inGroup) as CFDictionary) }
    }
}

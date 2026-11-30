// Voxodon. Copyright (c) 2026 William D'angelo (Furball).
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0. See LICENSE.md and NOTICE.

import CryptoKit
import Foundation

/// Web Push message decryption (RFC 8291 over RFC 8188 "aes128gcm"), which is how a Mastodon
/// server encrypts notifications. Shared by the app (key generation) and the notification
/// extension (decryption), so it only uses Foundation and CryptoKit.
enum WebPush {
    struct Keys {
        let privateKey: P256.KeyAgreement.PrivateKey
        let auth: Data

        /// The 65-byte uncompressed public key Mastodon encrypts to ("p256dh").
        var publicKey: Data { privateKey.publicKey.x963Representation }

        static func generate() -> Keys {
            var auth = Data(count: 16)
            auth.withUnsafeMutableBytes { _ = SecRandomCopyBytes(kSecRandomDefault, 16, $0.baseAddress!) }
            return Keys(privateKey: P256.KeyAgreement.PrivateKey(), auth: auth)
        }
    }

    enum DecryptError: Error { case malformed, authenticationFailed }

    /// Decrypts one Web Push body: header (salt, record size, sender key), then encrypted records.
    static func decrypt(_ body: Data, with keys: Keys) throws -> Data {
        let body = Data(body)   // re-base indices at zero
        guard body.count > 21 + 16 else { throw DecryptError.malformed }

        let salt = body.subdata(in: 0..<16)
        let recordSize = body.subdata(in: 16..<20).reduce(0) { ($0 << 8) | Int($1) }
        let idLength = Int(body[20])
        let headerEnd = 21 + idLength
        guard idLength == 65, recordSize > 16, body.count > headerEnd else { throw DecryptError.malformed }
        let senderKey = body.subdata(in: 21..<headerEnd)

        guard let senderPublic = try? P256.KeyAgreement.PublicKey(x963Representation: senderKey),
              let shared = try? keys.privateKey.sharedSecretFromKeyAgreement(with: senderPublic)
        else { throw DecryptError.malformed }

        // RFC 8291 section 3.4: mix the shared secret with the auth secret and both public keys.
        var info = Data("WebPush: info\0".utf8)
        info.append(keys.publicKey)
        info.append(senderKey)
        let ikm = shared.hkdfDerivedSymmetricKey(using: SHA256.self, salt: keys.auth, sharedInfo: info, outputByteCount: 32)

        let contentKey = HKDF<SHA256>.deriveKey(inputKeyMaterial: ikm, salt: salt,
                                                info: Data("Content-Encoding: aes128gcm\0".utf8), outputByteCount: 16)
        let nonceBase = HKDF<SHA256>.deriveKey(inputKeyMaterial: ikm, salt: salt,
                                               info: Data("Content-Encoding: nonce\0".utf8), outputByteCount: 12)
            .withUnsafeBytes { Data($0) }

        var plaintext = Data()
        var offset = headerEnd
        var index: UInt64 = 0
        while offset < body.count {
            let end = min(offset + recordSize, body.count)
            let record = body.subdata(in: offset..<end)
            guard record.count > 16 else { throw DecryptError.malformed }
            let isLast = end == body.count

            // Each record's nonce is the base nonce XOR its sequence number (big-endian, in the low bytes).
            var nonce = nonceBase
            for i in 0..<8 { nonce[11 - i] ^= UInt8((index >> (8 * UInt64(i))) & 0xff) }

            guard let sealed = try? AES.GCM.SealedBox(nonce: AES.GCM.Nonce(data: nonce),
                                                      ciphertext: record.dropLast(16), tag: record.suffix(16)),
                  let opened = try? AES.GCM.open(sealed, using: contentKey) else {
                throw DecryptError.authenticationFailed
            }

            // Padding is zeros after a delimiter byte: 0x02 on the last record, 0x01 on the others.
            guard let delimiter = opened.lastIndex(where: { $0 != 0 }),
                  opened[delimiter] == (isLast ? 0x02 : 0x01) else { throw DecryptError.malformed }
            plaintext.append(opened.prefix(upTo: delimiter))

            offset = end
            index += 1
        }
        return plaintext
    }
}

// MARK: - base64url

extension Data {
    /// Accepts base64url with or without padding, and plain base64.
    init?(base64URL string: String) {
        var s = string.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while s.count % 4 != 0 { s.append("=") }
        self.init(base64Encoded: s)
    }

    func base64URLEncoded() -> String {
        base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

// MARK: - What Mastodon puts inside a push

/// The decrypted JSON of a Mastodon push notification.
struct PushPayload: Decodable {
    let title: String
    let body: String
    let notificationType: String?
    let notificationID: String?

    enum CodingKeys: String, CodingKey {
        case title, body
        case notificationType = "notification_type"
        case notificationID = "notification_id"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        body = try c.decodeIfPresent(String.self, forKey: .body) ?? ""
        notificationType = try c.decodeIfPresent(String.self, forKey: .notificationType)
        // Mastodon sends the id as a number on some versions and a string on others.
        if let s = try? c.decodeIfPresent(String.self, forKey: .notificationID) {
            notificationID = s
        } else if let n = try? c.decodeIfPresent(Int.self, forKey: .notificationID) {
            notificationID = String(n)
        } else {
            notificationID = nil
        }
    }
}

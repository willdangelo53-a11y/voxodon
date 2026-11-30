// Voxodon. Copyright (c) 2026 William D'angelo (Furball).
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0. See LICENSE.md and NOTICE.

import Foundation

enum PushError: LocalizedError {
    case relayNotSet, relayInvalid, notARelay, notAllowed, noDeviceToken, needsNewSignIn, noServerKey
    case relay(String)

    var errorDescription: String? {
        switch self {
        case .relayNotSet: return "Enter the address of your push relay first."
        case .relayInvalid: return "The relay address must start with https://"
        case .notARelay: return "That address answered, but it isn't a Voxodon push relay. Check the address, and that index.php and .htaccess are uploaded to that folder."
        case .noServerKey: return "Your Mastodon server didn't say which key signs its notifications, so Voxodon can't set up push with it."
        case .notAllowed: return "Notifications are turned off for Voxodon. Allow them in the iOS Settings app."
        case .noDeviceToken: return "Apple didn't provide a device token. Check your connection and try again."
        case .needsNewSignIn: return "Push needs a permission your sign-in doesn't have yet. Sign out, sign in again, then retry."
        case .relay(let message): return message
        }
    }
}

/// The app's side of the relay's small HTTP interface.
struct RelayClient {
    let base: String

    /// Mastodon publishes its signing key as base64 with "=" padding; the relay wants plain base64url.
    static func normalizedKey(_ key: String) -> String {
        key.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .trimmingCharacters(in: CharacterSet(charactersIn: "="))
    }

    struct Registered: Decodable {
        let id: String
        let pushUrl: String
        let manageToken: String
    }

    private func send(_ method: String, _ path: String, body: [String: String]? = nil,
                      manageToken: String? = nil) async throws -> Data {
        guard let url = URL(string: base + path) else { throw PushError.relayInvalid }
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.httpMethod = method
        if let body {
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        if let manageToken { request.setValue(manageToken, forHTTPHeaderField: "X-Manage-Token") }
        let (data, response) = try await APISession.shared.data(for: request)
        let json = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Type")?.contains("json") ?? false
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let message = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"] as? String
            // A web page or an empty reply means this address isn't the relay at all.
            throw PushError.relay(json ? (message ?? "The push relay didn't accept the request.") : PushError.notARelay.localizedDescription)
        }
        guard json else { throw PushError.notARelay }
        return data
    }

    func register(deviceToken: String, environment: String) async throws -> Registered {
        let data = try await send("POST", "/register", body: ["device_token": deviceToken, "environment": environment])
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        do { return try decoder.decode(Registered.self, from: data) }
        catch { throw PushError.notARelay }
    }

    func update(id: String, manageToken: String, fields: [String: String]) async throws {
        _ = try await send("PUT", "/device/\(id)", body: fields, manageToken: manageToken)
    }

    func remove(id: String, manageToken: String) async throws {
        _ = try await send("DELETE", "/device/\(id)", manageToken: manageToken)
    }
}


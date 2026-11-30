// Voxodon. Copyright (c) 2026 William D'angelo (Furball).
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0. See LICENSE.md and NOTICE.

import Foundation
import Observation
import UIKit
import UserNotifications

/// What the relay told us when we registered, kept so it can be updated or removed later.
private struct PushRegistration: Codable {
    var relayURL: String
    var id: String
    var manageToken: String
    var deviceToken: String
}

/// Turns push notifications on and off: asks iOS for permission, registers the phone with the relay,
/// and subscribes your Mastodon account to send its notifications there.
@MainActor @Observable
final class PushManager {
    static let relayKey = "pushRelayURL"
    private static let enabledKey = "pushEnabled"
    private static let alertsKey = "pushAlerts"
    private static let registrationKey = "push-registration"

    #if DEBUG
    private static let environment = "sandbox"
    #else
    private static let environment = "production"
    #endif

    private(set) var isOn = UserDefaults.standard.bool(forKey: enabledKey)
    private(set) var isBusy = false
    var message: String?

    var relayURL = UserDefaults.standard.string(forKey: relayKey) ?? "" {
        didSet { UserDefaults.standard.set(relayURL, forKey: Self.relayKey) }
    }

    var alerts: PushAlerts = {
        guard let data = UserDefaults.standard.data(forKey: alertsKey),
              let saved = try? JSONDecoder().decode(PushAlerts.self, from: data) else { return PushAlerts() }
        return saved
    }()

    private var registration: PushRegistration? {
        get {
            Keychain.get(Self.registrationKey).flatMap { $0.data(using: .utf8) }
                .flatMap { try? JSONDecoder().decode(PushRegistration.self, from: $0) }
        }
        set {
            if let newValue, let data = try? JSONEncoder().encode(newValue) {
                Keychain.set(String(decoding: data, as: UTF8.self), for: Self.registrationKey)
            } else {
                Keychain.remove(Self.registrationKey)
            }
        }
    }

    private var normalizedRelay: String? {
        var s = relayURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasSuffix("/") { s.removeLast() }
        return s.isEmpty ? nil : s
    }

    // MARK: Turning on and off

    func enable(client: MastodonClient) async {
        guard !isBusy else { return }
        isBusy = true
        message = nil
        defer { isBusy = false }
        do {
            try await performEnable(client: client)
            isOn = true
            UserDefaults.standard.set(true, forKey: Self.enabledKey)
            Haptics.success()
        } catch {
            message = error.localizedDescription
            Haptics.failure()
        }
    }

    private func performEnable(client: MastodonClient) async throws {
        guard let relay = normalizedRelay else { throw PushError.relayNotSet }
        #if DEBUG
        guard relay.hasPrefix("https://") || relay.hasPrefix("http://") else { throw PushError.relayInvalid }
        #else
        guard relay.hasPrefix("https://") else { throw PushError.relayInvalid }
        #endif

        let granted = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge])) ?? false
        guard granted else { throw PushError.notAllowed }

        let deviceToken = try await DeviceTokenCenter.shared.request()
        let relayClient = RelayClient(base: relay)

        // A fresh key every time it's turned on, so an old key can't decrypt new notifications.
        let keys = WebPush.Keys.generate()
        PushKeyStore.save(keys)

        let registered = try await relayClient.register(deviceToken: deviceToken, environment: Self.environment)
        do {
            let subscription = try await client.subscribePush(
                endpoint: registered.pushUrl, p256dh: keys.publicKey.base64URLEncoded(),
                auth: keys.auth.base64URLEncoded(), alerts: alerts)
            // The relay only forwards pushes signed by this Mastodon server's key. The subscription reply
            // carries it; if a server leaves it out, its instance information has the same key.
            let serverKey: String
            if let key = subscription.serverKey, !key.isEmpty {
                serverKey = key
            } else if let key = try? await client.vapidKey(), !key.isEmpty {
                serverKey = key
            } else {
                throw PushError.noServerKey
            }
            try await relayClient.update(id: registered.id, manageToken: registered.manageToken,
                                         fields: ["vapid_key": RelayClient.normalizedKey(serverKey)])
        } catch {
            try? await client.deletePushSubscription()
            // Undo the half-finished setup so nothing is left registered.
            try? await relayClient.remove(id: registered.id, manageToken: registered.manageToken)
            PushKeyStore.delete()
            if case APIError.http(403, _) = error { throw PushError.needsNewSignIn }
            throw error
        }
        registration = PushRegistration(relayURL: relay, id: registered.id,
                                        manageToken: registered.manageToken, deviceToken: deviceToken)
    }

    func disable(client: MastodonClient?) async {
        guard !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        try? await client?.deletePushSubscription()
        if let registration {
            try? await RelayClient(base: registration.relayURL).remove(id: registration.id, manageToken: registration.manageToken)
        }
        registration = nil
        PushKeyStore.delete()
        isOn = false
        message = nil
        UserDefaults.standard.set(false, forKey: Self.enabledKey)
        Haptics.toggle()
    }

    /// Called when you sign out: tears down the subscription while the token still works.
    func signedOut(client: MastodonClient?) async {
        if isOn { await disable(client: client) }
    }

    // MARK: Preferences

    func setAlerts(_ new: PushAlerts, client: MastodonClient) async {
        alerts = new
        if let data = try? JSONEncoder().encode(new) { UserDefaults.standard.set(data, forKey: Self.alertsKey) }
        guard isOn else { return }
        do { try await client.updatePushAlerts(new) } catch { message = error.localizedDescription }
    }

    // MARK: Keeping it healthy

    /// On launch: if push is on, make sure everything still points at the right place. Apple can hand
    /// out a new device token, Mastodon drops a subscription its relay called gone, and iOS lets
    /// people switch notifications off, and each of those is repaired or reflected here.
    func sync(client: MastodonClient) async {
        guard isOn, !isBusy else { return }
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else {
            message = PushError.notAllowed.localizedDescription
            return
        }
        guard let current = registration, let token = try? await DeviceTokenCenter.shared.request() else { return }

        if token != current.deviceToken {
            do {
                try await RelayClient(base: current.relayURL).update(
                    id: current.id, manageToken: current.manageToken,
                    fields: ["device_token": token, "environment": Self.environment])
                var updated = current
                updated.deviceToken = token
                registration = updated
            } catch {
                await enable(client: client)   // the relay forgot us; start over
                return
            }
        }
        guard let subscription = try? await client.pushSubscription() else {
            await enable(client: client)
            return
        }
        // Keep the relay's copy of the server key current (cheap, and covers a rotated key).
        if let key = subscription.serverKey, !key.isEmpty {
            try? await RelayClient(base: current.relayURL).update(
                id: current.id, manageToken: current.manageToken, fields: ["vapid_key": RelayClient.normalizedKey(key)])
        }
    }
}

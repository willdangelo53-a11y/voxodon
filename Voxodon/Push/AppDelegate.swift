// Voxodon. Copyright (c) 2026 William D'angelo (Furball).
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0. See LICENSE.md and NOTICE.

import Observation
import SwiftUI
import UIKit
import UserNotifications

/// Tells the reader to open Notifications when a notification is tapped.
@MainActor @Observable
final class AppRouter {
    static let shared = AppRouter()
    var openNotifications = false
}

/// Hands Apple's device token to whoever asked for it. Registering is a request that answers later,
/// through the app delegate, so this turns it into something that can be awaited.
@MainActor
final class DeviceTokenCenter {
    static let shared = DeviceTokenCenter()
    private var waiters: [CheckedContinuation<String, Error>] = []

    func request() async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            waiters.append(continuation)
            UIApplication.shared.registerForRemoteNotifications()
            Task {
                try? await Task.sleep(nanoseconds: 20_000_000_000)
                finish(.failure(PushError.noDeviceToken))
            }
        }
    }

    func received(_ data: Data) { finish(.success(data.map { String(format: "%02x", $0) }.joined())) }
    func failed(_ error: Error) { finish(.failure(error)) }

    private func finish(_ result: Result<String, Error>) {
        let pending = waiters
        waiters = []
        pending.forEach { $0.resume(with: result) }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        #if DEBUG
        // `-pushSelfTest YES` makes a fresh key in the shared Keychain and writes the public half to
        // Documents, so a test can encrypt a notification for this app and deliver it with simctl.
        if CommandLine.arguments.contains("-pushSelfTest") {
            let keys = WebPush.Keys.generate()
            PushKeyStore.save(keys)
            let file = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("push-selftest.json")
            let json = ["p256dh": keys.publicKey.base64URLEncoded(), "auth": keys.auth.base64URLEncoded(),
                        "sharedKeychain": PushKeyStore.isSharedWithExtension() ? "yes" : "no"]
            try? JSONSerialization.data(withJSONObject: json).write(to: file)
            Task { _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge]) }
        }
        #endif
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        Task { @MainActor in DeviceTokenCenter.shared.received(deviceToken) }
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        Task { @MainActor in DeviceTokenCenter.shared.failed(error) }
    }

    /// While the app is open, Voxodon's own sound and menu count say what's new, so no banner.
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        Task { @MainActor in AppRouter.shared.openNotifications = true }
        completionHandler()
    }
}

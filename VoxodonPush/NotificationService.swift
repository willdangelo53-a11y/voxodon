// Voxodon. Copyright (c) 2026 William D'angelo (Furball).
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0. See LICENSE.md and NOTICE.

import UserNotifications

/// Runs on the phone for every push, before it's shown. The relay delivers Mastodon's encrypted
/// message in the "p" field; this decrypts it with the key the app keeps in the shared Keychain and
/// fills in the real title and text. If anything fails, the generic alert from the relay is shown
/// instead, so a notification is never lost.
final class NotificationService: UNNotificationServiceExtension {
    private var handler: ((UNNotificationContent) -> Void)?
    private var content: UNMutableNotificationContent?

    override func didReceive(_ request: UNNotificationRequest,
                             withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void) {
        handler = contentHandler
        let mutable = (request.content.mutableCopy() as? UNMutableNotificationContent) ?? UNMutableNotificationContent()
        content = mutable

        /// In debug builds the banner says how far decryption got, which is the only way to see an
        /// extension's behaviour in the Simulator. Release builds never show this.
        func note(_ text: String) {
            #if DEBUG
            mutable.subtitle = text
            #endif
        }
        note("extension ran")

        guard let encoded = request.content.userInfo["p"] as? String, let body = Data(base64URL: encoded) else {
            note("no encrypted payload")
            return contentHandler(mutable)
        }
        guard let keys = PushKeyStore.load() else {
            note("no decryption key")
            return contentHandler(mutable)
        }
        guard let plain = try? WebPush.decrypt(body, with: keys) else {
            note("decryption failed")
            return contentHandler(mutable)
        }
        guard let payload = try? JSONDecoder().decode(PushPayload.self, from: plain) else {
            note("unreadable payload")
            return contentHandler(mutable)
        }

        mutable.userInfo.removeValue(forKey: "p")   // the ciphertext has done its job
        mutable.title = payload.title
        mutable.body = payload.body
        mutable.subtitle = ""
        mutable.sound = .default   // heard as well as seen
        if let type = payload.notificationType { mutable.threadIdentifier = type }
        if let id = payload.notificationID { mutable.userInfo["notification_id"] = id }
        contentHandler(mutable)
    }

    override func serviceExtensionTimeWillExpire() {
        // Out of time: deliver whatever we have rather than dropping the notification.
        if let handler, let content { handler(content) }
    }
}

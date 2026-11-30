# Security and privacy

## Who can see what

| | Notification text | Who it's from | Your device token | Your IP / timing |
|---|---|---|---|---|
| Your phone | yes | yes | yes | n/a |
| Your Mastodon server | yes (it writes them) | yes | no | n/a |
| **Your relay** | **no** | **no** | yes | yes |
| **Apple** | **no** | **no** | yes | yes |
| Anyone who breaks into the relay | no | no | the device tokens | recent request times |

Mastodon encrypts every notification for a key that exists only on your phone. The relay passes
the sealed bytes to Apple without opening them, and the app's notification extension opens them on
the phone. There is nothing readable on the relay or in transit to steal. The relay keeps no
notification, log of senders, or message history.

## What is protected, and how

| Risk | Protection | Tested |
|---|---|---|
| Someone learns a push address and sends fake notifications | Every push must carry a signature from your Mastodon server's own key (VAPID). Wrong key, wrong signature, expired, too long-lived, or meant for another host: all rejected with one identical answer | 8 forgery cases |
| Someone guesses addresses | 128-bit random ids; same "not found" answer for unknown ids and wrong tokens | yes |
| Relay database is stolen | Holds only random ids, device tokens, a hash of each management token, and a public key | design |
| The `.p8` key or database sits in a downloadable folder | The relay refuses to run if either is inside the web folder | yes |
| Plain-HTTP access | Refused (HTTP 400); HSTS sent on HTTPS | yes |
| Errors that reveal paths or software versions | `display_errors` off; every failure returns a short fixed message; only the exception's class name is logged | yes |
| SQL injection, path tricks | Prepared statements; ids and tokens validated by pattern before use | yes |
| Floods | Per-address registration limit; per-subscription push limit; hard size limits that hold even if the sender lies about length | yes |
| Stale or abandoned registrations | Unfinished ones expire after an hour; Apple's "device gone" answers delete the record | yes |
| Apple's signing token leaking | Cached in a file readable only by the owner; redirects are never followed | design |
| Notification tampered with in transit | Authenticated encryption: one flipped bit makes decryption fail and the generic alert shows | yes |
| Old key reused | A new decryption key is made every time push is switched on | design |

## On the phone

- **Mastodon access token and push key**: Keychain, "this device only". Never in backups, never copied to another device.
- **API responses** (direct messages, notifications) are never written to disk by the network layer, and no cookies are kept.
- **Redirects**: the access token can't follow a redirect to a different host (tested).
- **Links in posts**: only web and mail links open. `javascript:`, `tel:`, `data:`, other apps' schemes and the app's own internal addresses are dropped, so a post can't steer the app (tested, 15 cases).
- **No third-party code.** The app uses no packages or SDKs, so there is no analytics, advertising or tracking code to leak anything. A privacy manifest states that nothing is collected.
- **Test hooks** (fake uploads, demo mode, push self-test, the banner diagnostics) exist only in debug builds. A Release build contains none of them (checked in the binaries).
- **Notification extension**: reads the key, decrypts, and shows the text. It discards the access token Mastodon includes in each payload without storing it, and removes the encrypted blob from the delivered notification. Failures fall back to a generic "New notification".

## What can't be fully protected

- **Lock-screen previews.** Whoever can see your lock screen can read notification text. Choose Settings, Notifications, Voxodon, Show Previews, When Unlocked, if that matters.
- **Metadata.** The relay and Apple can see that a notification arrived and when, but not what it said or who sent it.
- **Your Mastodon server** can read your notifications; it creates them. Same as any client.
- **Drafts** are stored in the app's private storage, protected by iOS file encryption but not in the Keychain.
- **The `.p8` file.** Anyone who has it can send pushes to your app's devices, though not read anything. Keep it only on the relay, set to 0600, and revoke it in the portal if it's ever exposed.
- **A compromised phone** exposes everything on it, as with any app.

## Keeping it that way

1. Delete `check.php` from your server after using it.
2. Keep `voxodon-relay/` outside `public_html`, folder 0700, files 0600.
3. Don't share the `.p8`; revoke and replace it if in doubt.
4. Watch cPanel's error log occasionally for `voxodon-relay:` lines you don't recognise.

## Re-running the checks

```bash
python3 -m venv venv && venv/bin/pip install http-ece cryptography
venv/bin/python Relay/test_relay.py              # 64 relay tests (needs php)
```

The app-side checks (`links`, `ext*`, `push*`, `mock`) live in `Tools/Check`.

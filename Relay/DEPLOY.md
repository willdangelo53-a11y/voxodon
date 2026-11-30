# Push notifications: run your own relay

Voxodon's standard build has no push notifications. If you want them, you run a small relay
yourself: Mastodon encrypts each notification for a key only your phone holds, your relay
forwards the sealed bytes to Apple, and Voxodon's notification extension opens them on the
phone. The relay can't read them, and only your Mastodon server can trigger one. See
[SECURITY.md](SECURITY.md).

You need: a paid Apple developer account, a web host that runs PHP 8 with SQLite over HTTPS
(shared hosting with cPanel works), and about 30 minutes.

## 0. Your identifiers

Pick your own, based on a domain or account you control, and use them everywhere below:

| What | Example | Where it goes |
|---|---|---|
| App bundle ID | `com.example.voxodon` | `PRODUCT_BUNDLE_IDENTIFIER` (Voxodon) in `project-push.yml`; `bundle_id` in the relay's `config.php` |
| Notification extension | `com.example.voxodon.push` | `PRODUCT_BUNDLE_IDENTIFIER` (VoxodonPush) in `project-push.yml` |
| App group | `group.com.example.voxodon` | `VOXODON_APP_GROUP` in `project-push.yml` |

Then generate the project with push:

```bash
xcodegen generate --spec project-push.yml
```

## 1. Apple developer portal

1. **Xcode does most of it.** Open `Voxodon.xcodeproj`, select the **Voxodon** target, then
   Signing & Capabilities, and choose your Team. Do the same for **VoxodonPush**. With
   automatic signing, Xcode registers both App IDs, turns on Push Notifications and App
   Groups, and creates the group.
2. **Make a push key** at developer.apple.com: Certificates, Identifiers & Profiles, Keys, the
   plus button. Tick **Apple Push Notifications service (APNs)**, choose **Sandbox &
   Production**, Continue, Register, and **Download**. You can only download it once.
3. Note the **Key ID** (10 characters) and your **Team ID** (Membership details).

Keep the `AuthKey_XXXXXXXXXX.p8` file private: it lets anyone push as your app. It goes on the
relay and nowhere else. Never put it in this project folder or a repository.

## 2. Put the relay on your site

With cPanel's File Manager (other hosts are similar):

1. In your **home folder** (the one that *contains* `public_html`), create a folder
   `voxodon-relay` and upload your `.p8` file into it.
2. In `voxodon-relay`, create `config.php` from `Relay/config.sample.php`, with your Team ID,
   Key ID, bundle ID and real paths.
3. Permissions: `voxodon-relay` **0700**; the `.p8` and `config.php` **0600**.
4. Inside `public_html`, create a folder `relay` and upload `Relay/public/index.php` and
   `Relay/public/.htaccess` (a hidden file: turn on "Show Hidden Files").

If `config.php` or the key ends up inside `public_html`, the relay refuses to run and says so
in its error log. That's deliberate. `Relay/check.php` can be uploaded once to see whether a
host can run the relay; delete it afterwards.

## 3. Check it works

Replace `your-site.example`:

```bash
curl https://your-site.example/relay/health
```

Expect `{"ok":true,"authorization_header":false}`.

```bash
curl -H 'Authorization: vapid t=a.b.c,k=x' https://your-site.example/relay/health
```

Expect `"authorization_header":true`. If it's `false`, your host hides the Authorization
header from PHP and the relay can't tell real pushes from fake ones; don't use that host.

## 4. Turn it on in Voxodon

1. Build and run on your iPhone from Xcode.
2. Sign in (or sign out and in again: push needs a permission the standard build doesn't ask
   for).
3. Settings, Push notifications: enter `https://your-site.example/relay`, switch it on, and
   allow notifications.

Builds run from Xcode use Apple's sandbox push service; TestFlight and App Store builds use
production. The app picks the right one by itself.

## Testing the relay

`Relay/test_relay.py` runs the relay locally against fake Apple and Mastodon servers
(needs Python 3, PHP 8 and `pip install cryptography http-ece`).

## If something's wrong

- **A debug build's banner shows a line under the title** ("no decryption key", "decryption
  failed"): how far the notification got. Release builds never show this.
- **Nothing arrives:** check your host's error log. Relay lines start with `voxodon-relay:`
  and never contain notification text.
- **New phone or reinstall:** switch push off and on again.

## Rotating the key

If the `.p8` is ever exposed, revoke it in the portal, make a new one, replace the file on the
server and update `key_id` in `config.php`. Nothing in the app changes.

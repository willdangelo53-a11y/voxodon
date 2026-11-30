# Releasing Voxodon on the App Store

The steps for each release. Listing text, privacy and accessibility answers are in
[`AppStore/LISTING.md`](../AppStore/LISTING.md).

## 1. The App ID (once)

At [developer.apple.com](https://developer.apple.com/account/resources/identifiers/list):
Certificates, Identifiers & Profiles, **Identifiers**, **+**.

1. Choose **App IDs**, Continue. Choose **App**, Continue.
2. **Description:** `Voxodon`
3. **Bundle ID:** **Explicit**, `io.github.willdangelo53-a11y.voxodon`
4. **Capabilities:** leave all unticked. The standard build needs none. (Push notifications
   are only for the separate push build; see `Relay/DEPLOY.md`.)
5. Continue, Register.

No certificate or profile needs making by hand: Xcode creates the distribution signing when
the build is uploaded.

## 2. The app record (once)

At [App Store Connect](https://appstoreconnect.apple.com): Apps, **+**, New App.

- Platforms: iOS. Name: `Voxodon`. Primary language: English (U.S.).
- Bundle ID: `io.github.willdangelo53-a11y.voxodon`. SKU: `voxodon-ios`. Full Access.

## 3. Each build

1. Raise `CFBundleVersion` in `project.yml` (and `CFBundleShortVersionString` for a new version).
2. Check: `./check narrate` passes, and the Release build has no debug switches
   (`strings` on the binary finds no `demoServer` or `demoTag`).
3. Archive and upload:

   ```bash
   xcodegen generate
   xcodebuild -project Voxodon.xcodeproj -scheme Voxodon -configuration Release \
     -destination 'generic/platform=iOS' -archivePath build/Voxodon.xcarchive \
     -allowProvisioningUpdates DEVELOPMENT_TEAM=<team id> archive
   xcodebuild -exportArchive -archivePath build/Voxodon.xcarchive \
     -exportOptionsPlist Tools/AppStore/ExportOptions.plist -allowProvisioningUpdates
   ```

   The export options send the build straight to App Store Connect, signed by Xcode.
4. Apple processes it (10 to 30 minutes) and emails when it's ready.

## 4. TestFlight

- **Internal:** add yourself under Internal Testing, install from the TestFlight app.
- **External:** create a group (for example "VoiceOver testers"), add the build, fill in the
  Test Information, and submit for beta review (about a day). Then share the Public Link.

## 5. Submitting

In the App Store tab: paste the listing from `AppStore/LISTING.md`, upload
`AppStore/screenshots/6.1-inch/` (required) and `6.9-inch/` and `AppStore/preview/voxodon-preview.mov`, answer App Privacy
("Data Not Collected") and the Accessibility questions, choose the build, add the review notes,
and submit.

## Before every submission

On a real iPhone: VoiceOver through every main task, Voice Control, the largest text size,
Reduce Motion, mute, block and report on a real post, and the first-run practice.

// Voxodon. Copyright (c) 2026 William D'angelo (Furball).
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0. See LICENSE.md and NOTICE.

import SwiftUI

/// How Voxodon reads and sounds, and the account. A standard form, so every control works
/// with VoiceOver the way people already know.
struct SettingsSheet: View {
    let reader: Reader

    @Environment(Session.self) private var session
    #if VOXODON_PUSH
    @Environment(PushManager.self) private var push
    #endif
    @Environment(\.dismiss) private var dismiss
    @AppStorage(Reader.detailKey) private var detail = NarrationDetail.simple.rawValue
    @AppStorage(SoundPlayer.enabledKey) private var sounds = true
    @AppStorage(SoundPlayer.volumeKey) private var volume = 0.6
    @AppStorage(Speaker.rateKey) private var rate = 0.5
    @AppStorage(Reader.translateKey) private var translatePosts = false
    @AppStorage(ReaderView.hintsKey) private var hints = true
    @State private var catalog = VoiceCatalog.shared

    private var myLanguage: String {
        Narrator.languageName(Speaker.languageCode, in: Speaker.languageCode)
    }

    private var voiceSummary: String {
        guard let voice = catalog.mainVoice else { return "Automatic" }
        return "\(catalog.chosenID == nil ? "Automatic: " : "")\(voice.name), \(voice.qualityName)"
    }
    @AppStorage(Reader.describeKey) private var describePhotos = true
    @State private var confirmSignOut = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Reading style", selection: $detail) {
                        Text("Simple").tag(NarrationDetail.simple.rawValue)
                        Text("Detailed").tag(NarrationDetail.detailed.rawValue)
                    }
                    .pickerStyle(.segmented)
                } header: {
                    Text("Reading")
                } footer: {
                    Text("Simple keeps it short: first names and the essentials. Detailed adds full usernames, who can see each post, every hashtag, link summaries, and all the counts.")
                }

                Section {
                    Toggle("Describe photos that have no description", isOn: $describePhotos)
                } header: {
                    Text("Photos")
                } footer: {
                    Text("\(ImageDescriber.method) Nothing leaves your phone. A made-up description is always introduced as a guess, with \"it looks like\", because it can be wrong; the poster's own description always comes first.")
                }

                Section {
                    Toggle("Sounds", isOn: $sounds)
                    if sounds {
                        VStack(alignment: .leading) {
                            Text("Sound volume")
                            Slider(value: $volume, in: 0.1...1) { Text("Sound volume") }
                                .onChange(of: volume) { SoundPlayer.shared.play(.item) }
                        }
                    }
                    Button("Play the sounds") { preview() }
                } header: {
                    Text("Sounds")
                } footer: {
                    Text("Short sounds tell you what's coming: a new post, a photo, a link, a content warning. Rising sounds mean something worked; falling ones mean it was undone.")
                }

                Section {
                    NavigationLink {
                        VoicePicker()
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Voice")
                            Text(voiceSummary).font(.vox(16)).foregroundStyle(Color.voxDim)
                        }
                    }
                    VStack(alignment: .leading) {
                        Text("Speaking speed")
                        Slider(value: $rate, in: 0.2...0.9) { Text("Speaking speed") }
                    }
                    Button("Try it") { Speaker.shared.say("This is how fast Voxodon reads when VoiceOver is off.") }
                } header: {
                    Text("Voxodon's own voice")
                } footer: {
                    Text("Used when VoiceOver is off. With VoiceOver on, Voxodon reads in your VoiceOver voice and speed. For the most natural sound, download an Enhanced or Premium voice in the iPhone's Settings, under Accessibility, Spoken Content, Voices.")
                }

                Section {
                    Picker("Posts in other languages", selection: $translatePosts) {
                        Text("Read as written").tag(false)
                        Text("Translate into \(myLanguage)").tag(true)
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                } header: {
                    Text("Posts in other languages")
                } footer: {
                    Text("Either way, Voxodon first says which language a post is in. As written, it's read by a voice for that language when one is installed. Translated, it's translated on this iPhone with Apple's Translation; download the languages you need in the iPhone's Settings, under Apps, Translate, Downloaded Languages. Until then, those posts are read as written.")
                }

                #if VOXODON_PUSH
                pushSection
                #endif

                Section("Account") {
                    if let me = session.me {
                        Text("Signed in as \(Speech.clean(me.displayName).isEmpty ? me.username : Speech.clean(me.displayName)), \(Speech.handle(me.acct)) on \(session.host ?? "your server")")
                    }
                    Button("Sign out", role: .destructive) { confirmSignOut = true }
                }

                Section {
                    NavigationLink("Support Voxodon with a tip") { TipJarContent() }
                }

                Section {
                    Button("Practice the gestures") {
                        dismiss()
                        // The app shows the practice whenever this is off.
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                            UserDefaults.standard.set(false, forKey: PracticeView.doneKey)
                        }
                    }
                    Toggle("Gesture hints", isOn: $hints)
                } footer: {
                    Text("VoiceOver reads a short hint about the gestures on each part of the screen. Turn this off once you know them.")
                }

                Section("Gestures") {
                    Text("Swipe up or down: next or previous. Swipe right: the post's actions, then the menu. Swipe left: back toward the post. Double tap: like, or do what's chosen. Double tap and hold: reply. Two-finger double tap: auto reading on or off. Two-finger scrub: back.")
                    Text("With VoiceOver off, the same gestures work anywhere on the screen, a single tap repeats what's chosen, and a two-finger swipe right goes back.")
                    Text("With a keyboard or braille display: the arrow keys move, Space or Return does what's chosen, R replies, A starts or stops auto reading, and Escape goes back.")
                }
            }
            .font(.vox(19))
            // Standard switch colors: the app's white-on-black tint makes "on" invisible here.
            .tint(.green)
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.font(.vox(18, .semibold)) }
            }
            .confirmationDialog("Sign out of Voxodon?", isPresented: $confirmSignOut, titleVisibility: .visible) {
                Button("Sign out", role: .destructive) {
                    #if VOXODON_PUSH
                    let client = session.client
                    Task { await push.signedOut(client: client); session.signOut() }
                    dismiss()
                    #else
                    session.signOut(); dismiss()
                    #endif
                }
            }
        }
    }

    #if VOXODON_PUSH
    /// Push notifications through a relay you run yourself (see Relay/DEPLOY.md).
    private var pushSection: some View {
        @Bindable var push = push
        return Section {
            if !push.isOn {
                TextField("https://your-site.example/relay", text: $push.relayURL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .accessibilityLabel("Relay address")
            }
            Toggle("Push notifications", isOn: Binding(
                get: { push.isOn },
                set: { on in
                    guard let client = session.client else { return }
                    Task { if on { await push.enable(client: client) } else { await push.disable(client: client) } }
                }))
                .disabled(push.isBusy)
            if push.isOn {
                alertToggle("Mentions and replies", \.mention)
                alertToggle("Likes", \.favourite)
                alertToggle("Boosts", \.reblog)
                alertToggle("New followers", \.follow)
                alertToggle("Polls ending", \.poll)
            }
            if push.isBusy { Text("Setting up…") }
            if let message = push.message { Text(message).accessibilityAddTraits(.updatesFrequently) }
        } header: {
            Text("Push notifications")
        } footer: {
            Text("Notifications travel from your Mastodon server through a small relay you run yourself, encrypted so the relay can't read them, and are opened on this iPhone. See Relay/DEPLOY.md in the Voxodon source for how to set one up.")
        }
    }

    private func alertToggle(_ title: String, _ key: WritableKeyPath<PushAlerts, Bool>) -> some View {
        Toggle(title, isOn: Binding(
            get: { push.alerts[keyPath: key] },
            set: { on in
                guard let client = session.client else { return }
                var alerts = push.alerts
                alerts[keyPath: key] = on
                Task { await push.setAlerts(alerts, client: client) }
            }))
    }
    #endif

    private func preview() {
        let demo: [(Sound, Double)] = [(.next, 0), (.media, 0.5), (.link, 1.0), (.warning, 1.5), (.liked, 2.1), (.sent, 2.8), (.edge, 3.6)]
        for (sound, delay) in demo {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { SoundPlayer.shared.play(sound) }
        }
        Speaker.shared.say("Next post. A photo. A link. A content warning. Liked. Sent. The end of the list.")
    }
}

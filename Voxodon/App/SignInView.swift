// Voxodon. Copyright (c) 2026 William D'angelo (Furball).
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0. See LICENSE.md and NOTICE.

import AuthenticationServices
import SwiftUI

/// Signing in, one clear step at a time. Everything that will happen is said before it happens,
/// and every problem is explained in plain words with what to do next.
struct SignInView: View {
    @Environment(Session.self) private var session
    @Environment(\.webAuthenticationSession) private var webAuth
    @State private var server = ""
    @State private var message: String?
    @State private var busy = false
    @State private var showingServers = false
    @FocusState private var typing: Bool

    private var host: String? { MastodonClient.normalize(server) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                Text("Welcome to Voxodon")
                    .font(.vox(36, .bold))
                    .accessibilityAddTraits(.isHeader)
                Text("Mastodon, read to you like a friend would.")
                    .font(.vox(22)).foregroundStyle(Color.voxDim)

                VStack(alignment: .leading, spacing: 10) {
                    Text("Your Mastodon server or username").font(.vox(20, .semibold))
                        .accessibilityHidden(true)
                    TextField("mastodon.social", text: $server)
                        .font(.vox(26))
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.go)
                        .onSubmit(signIn)
                        .focused($typing)
                        .padding(14)
                        .overlay(Rectangle().strokeBorder(Color.voxInk, lineWidth: 2))
                        .accessibilityLabel("Your Mastodon server or username")
                        .accessibilityHint("Type your server, like mastodon.social, or your whole username, like at you at mastodon.social.")
                    if let host {
                        Text("Server: \(host)").font(.vox(18)).foregroundStyle(Color.voxDim)
                    }
                }

                Text("What happens next: your server's own sign-in page opens. It has a field for your email or username, a field for your password, and a Log in button. Your password manager can fill them in. If you use two-factor sign-in, the code goes on the page after that. Then you'll come straight back here.")
                    .font(.vox(19))

                if let message {
                    Text(message).font(.vox(20, .semibold))
                        .accessibilityAddTraits(.updatesFrequently)
                }

                Button(action: signIn) {
                    Text(busy ? "Opening your server…" : "Continue to sign in").font(.vox(24, .bold))
                        .foregroundStyle(Color.voxPaper)
                        .frame(maxWidth: .infinity, minHeight: 64)
                        .background(host == nil ? Color.voxDim : Color.voxInk)
                }
                .disabled(busy)

                Button { showingServers = true } label: {
                    Text("I don't have an account yet").font(.vox(20, .semibold))
                        .frame(maxWidth: .infinity, minHeight: 56)
                        .overlay(Rectangle().strokeBorder(Color.voxInk, lineWidth: 2))
                }
                .accessibilityHint("Opens joinmastodon.org, where you can pick a server and make an account. Then come back and sign in.")
            }
            .foregroundStyle(Color.voxInk)
            .padding(24)
        }
        .background(Color.voxPaper.ignoresSafeArea())
        .sheet(isPresented: $showingServers) {
            SafariView(url: URL(string: "https://joinmastodon.org/servers")!).ignoresSafeArea()
        }
        .onAppear {
            Speaker.shared.say("Welcome to Voxodon. To start, type your Mastodon server, like mastodon.social, or your whole username.")
        }
    }

    private func signIn() {
        guard let host else {
            say("That doesn't look like a server yet. Type something like mastodon.social, or your username like at you at mastodon.social.", failed: true)
            typing = true
            return
        }
        busy = true
        message = nil
        SoundPlayer.shared.play(.loading)
        Task {
            defer { busy = false }
            do {
                try await session.signIn(instance: host) { url in
                    try await webAuth.authenticate(using: url, callbackURLScheme: OAuth.scheme)
                }
                SoundPlayer.shared.play(.sent)
                Haptics.success()
                Speaker.shared.say("You're signed in. Welcome to Voxodon! Swipe up and down to move through your timeline.")
            } catch let error as ASWebAuthenticationSessionError where error.code == .canceledLogin {
                say("Sign-in was cancelled. You can try again whenever you're ready.", failed: false)
            } catch APIError.badInstance {
                say("I couldn't find a Mastodon server at \(host). Check the spelling and try again.", failed: true)
            } catch {
                say("Signing in didn't work: \(error.localizedDescription) Check the server name and your connection, then try again.", failed: true)
            }
        }
    }

    private func say(_ text: String, failed: Bool) {
        message = text
        if failed { SoundPlayer.shared.play(.failed); Haptics.failure() }
        Speaker.shared.say(text)
    }
}

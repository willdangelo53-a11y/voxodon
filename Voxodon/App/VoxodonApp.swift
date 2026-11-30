// Voxodon. Copyright (c) 2026 William D'angelo (Furball).
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0. See LICENSE.md and NOTICE.

import SwiftUI

@main
struct VoxodonApp: App {
    @State private var session = Session()
    @AppStorage(PracticeView.doneKey) private var finishedPractice = false
    #if VOXODON_PUSH
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var push = PushManager()
    #endif

    init() {
        // VoiceOver users hear VoiceOver's own voice; only pick one when Voxodon speaks for itself.
        if !UIAccessibility.isVoiceOverRunning { Speaker.prepareVoice() }
    }

    /// Debug builds: `-practice` opens the practice without signing in.
    static var forcePractice: Bool {
        #if DEBUG
        CommandLine.arguments.contains("-practice")
        #else
        false
        #endif
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if session.client != nil {
                    // First time after signing in: a short spoken practice of the gestures.
                    if (session.token != nil && !finishedPractice) || Self.forcePractice {
                        PracticeView { finishedPractice = true }
                    } else {
                        ReaderView(session: session)
                            .id(session.token ?? "demo")
                    }
                } else {
                    SignInView()
                }
            }
            .environment(session)
            #if VOXODON_PUSH
            .environment(push)
            .task(id: session.token) {
                // Keep push pointed at the right place after Apple hands out a new device token.
                if let client = session.client { await push.sync(client: client) }
            }
            #endif
            .tint(Color.voxInk)
        }
    }
}

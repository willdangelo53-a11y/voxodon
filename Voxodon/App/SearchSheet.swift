// Voxodon. Copyright (c) 2026 William D'angelo (Furball).
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0. See LICENSE.md and NOTICE.

import SwiftUI

/// One question: what to look for. Type it or dictate it; results open as a screen you move
/// through like the timeline (people, then hashtags, then posts).
struct SearchSheet: View {
    let reader: Reader

    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @FocusState private var typing: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("Search").font(.vox(30, .bold)).accessibilityAddTraits(.isHeader)
            TextField("People, hashtags or words", text: $query)
                .font(.vox(26))
                .submitLabel(.search)
                .onSubmit(go)
                .focused($typing)
                .padding(14)
                .overlay(Rectangle().strokeBorder(Color.voxInk, lineWidth: 2))
                .accessibilityLabel("Search for")
                .accessibilityHint("A name, a username like at someone at mastodon.social, a hashtag, or words. With VoiceOver, a two-finger double tap starts dictation.")
            Button(action: go) {
                Text("Search").font(.vox(24, .bold))
                    .foregroundStyle(Color.voxPaper)
                    .frame(maxWidth: .infinity, minHeight: 64)
                    .background(query.trimmingCharacters(in: .whitespaces).isEmpty ? Color.voxDim : Color.voxInk)
            }
            Button("Cancel") { dismiss() }.font(.vox(22))
            Spacer()
        }
        .foregroundStyle(Color.voxInk)
        .padding(24)
        .background(Color.voxPaper.ignoresSafeArea())
        .onAppear { typing = true }
    }

    private func go() {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else {
            Speaker.shared.say("Type or say what to look for first.")
            return
        }
        dismiss()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { reader.search(q) }
    }
}

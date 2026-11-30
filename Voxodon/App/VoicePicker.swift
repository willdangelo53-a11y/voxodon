// Voxodon. Copyright (c) 2026 William D'angelo (Furball).
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0. See LICENSE.md and NOTICE.

import AVFoundation
import SwiftUI

/// Choosing Voxodon's own voice from the ones on this iPhone, best first, each with a sample.
struct VoicePicker: View {
    @State private var catalog = VoiceCatalog.shared
    @State private var chosen: String? = VoiceCatalog.shared.chosenID
    @State private var personal = AVSpeechSynthesizer.personalVoiceAuthorizationStatus

    private static let sample = "Maya Chen posted this an hour ago. Finally finished the garden bench I've been building all spring."

    var body: some View {
        List {
            Section {
                row(title: "Automatic", detail: "The most natural voice installed\(catalog.mainVoiceIfAutomatic.map { ": \($0.name)" } ?? "")",
                    selected: chosen == nil) {
                    choose(nil)
                }
            }
            ForEach(groups, id: \.title) { group in
                Section(group.title) {
                    ForEach(group.voices) { voice in
                        row(title: voice.name, detail: "\(voice.qualityName), \(regionName(voice.language))",
                            selected: chosen == voice.id) { choose(voice.id) }
                    }
                }
            }
            if personal == .notDetermined {
                Section {
                    Button("Use my Personal Voice") {
                        AVSpeechSynthesizer.requestPersonalVoiceAuthorization { status in
                            DispatchQueue.main.async {
                                personal = status
                                catalog.reload()
                            }
                        }
                    }
                } footer: {
                    Text("If you've made a Personal Voice on this iPhone, Voxodon can read in it.")
                }
            }
            Section {
                EmptyView()
            } footer: {
                Text("For the most natural sound, download an Enhanced or Premium voice: open the iPhone's Settings, then Accessibility, Spoken Content, Voices, choose your language, and tap a voice to download it. It appears here once it's downloaded. With VoiceOver on, Voxodon reads in your VoiceOver voice instead.")
            }
        }
        .font(.vox(19))
        .navigationTitle("Voice")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { catalog.load() }
    }

    private struct Group { let title: String; let voices: [VoiceCatalog.Voice] }

    private var groups: [Group] {
        let voices = catalog.pickable
        return [("Personal Voice", voices.filter(\.isPersonal)),
                ("Premium", voices.filter { !$0.isPersonal && $0.quality == .premium }),
                ("Enhanced", voices.filter { !$0.isPersonal && $0.quality == .enhanced }),
                ("Standard", voices.filter { !$0.isPersonal && $0.quality != .premium && $0.quality != .enhanced })]
            .filter { !$0.1.isEmpty }
            .map { Group(title: $0.0, voices: $0.1) }
    }

    private func row(title: String, detail: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.vox(20, .semibold))
                    Text(detail).font(.vox(16)).foregroundStyle(Color.voxDim)
                }
                Spacer()
                if selected { Image(systemName: "checkmark").font(.vox(18, .bold)) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityHint("Plays a sample and uses this voice.")
    }

    private func choose(_ id: String?) {
        chosen = id
        catalog.chosenID = id
        SoundPlayer.shared.play(.item)
        if let voice = id ?? catalog.mainVoice?.id {
            Speaker.shared.preview(voice, text: Self.sample)
        }
    }

    private func regionName(_ language: String) -> String {
        Locale.current.localizedString(forIdentifier: language.replacingOccurrences(of: "-", with: "_")) ?? language
    }
}

extension VoiceCatalog {
    /// The voice "Automatic" uses, for showing its name.
    var mainVoiceIfAutomatic: Voice? { best(for: Self.appLanguage) }
}

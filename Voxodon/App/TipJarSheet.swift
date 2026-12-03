// Voxodon. Copyright (c) 2026 William D'angelo (Furball).
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0. See LICENSE.md and NOTICE.

import StoreKit
import SwiftUI

/// "Support Voxodon": a few tips, each read with its price, through Apple's own payment sheet.
struct TipJarSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            TipJarContent()
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.font(.vox(18, .semibold)) }
                }
        }
    }
}

/// The tips themselves, shown in the sheet from the menu or pushed from Settings.
struct TipJarContent: View {
    @State private var jar = TipJar.shared

    var body: some View {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text("Voxodon is free, and it stays free. Nothing is locked away. If it makes Mastodon better for you, a tip helps keep it going and growing.")
                        .font(.vox(22))
                        .fixedSize(horizontal: false, vertical: true)

                    switch jar.state {
                    case .loading:
                        Text("Getting the tips from the App Store…").font(.vox(20))
                    case .unavailable:
                        Text("Tips aren't available right now. Check your connection and try again later.").font(.vox(20))
                    case .thanked:
                        Text("Thank you so much! It really helps.")
                            .font(.vox(26, .bold))
                            .accessibilityAddTraits(.isHeader)
                    default:
                        EmptyView()
                    }

                    ForEach(jar.tips, id: \.id) { tip in
                        Button { Task { await give(tip) } } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(TipJar.title(tip)).font(.vox(24, .bold))
                                    if !tip.description.isEmpty {
                                        Text(tip.description).font(.vox(18)).foregroundStyle(Color.voxDim)
                                    }
                                }
                                Spacer()
                                Text(tip.displayPrice).font(.vox(24, .bold))
                            }
                            .padding(18)
                            .frame(maxWidth: .infinity, minHeight: 72)
                            .overlay(Rectangle().strokeBorder(Color.voxInk, lineWidth: 2))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(jar.state == .buying(tip.id))
                        .accessibilityLabel("\(TipJar.title(tip)), \(tip.displayPrice)")
                        .accessibilityHint("Opens Apple's payment sheet. Nothing is charged until you confirm there.")
                    }

                    if case .failed(let message) = jar.state {
                        Text("That tip didn't go through. \(message)").font(.vox(19))
                    }

                    Text("Tips are paid through Apple. They're optional, they don't unlock anything, and they aren't refundable through Voxodon; Apple handles any refunds.")
                        .font(.vox(17)).foregroundStyle(Color.voxDim)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .foregroundStyle(Color.voxInk)
                .padding(24)
            }
            .background(Color.voxPaper.ignoresSafeArea())
            .navigationTitle("Support Voxodon")
            .navigationBarTitleDisplayMode(.inline)
        .task {
            await jar.load()
            if jar.state == .unavailable { Speaker.shared.say("Tips aren't available right now.", interrupt: false) }
        }
    }

    private func give(_ tip: Product) async {
        if await jar.give(tip) {
            SoundPlayer.shared.play(.sent)
            Haptics.success()
            Speaker.shared.say("Thank you so much! It really helps.")
        } else if case .failed = jar.state {
            SoundPlayer.shared.play(.failed)
            Haptics.failure()
        }
    }
}

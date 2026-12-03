// Voxodon. Copyright (c) 2026 William D'angelo (Furball).
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0. See LICENSE.md and NOTICE.

import StoreKit

/// Optional tips through Apple's in-app purchase. Voxodon is free and nothing is unlocked by a
/// tip; it just says thank you. Tips are consumables, so the same one can be given again.
@MainActor @Observable
final class TipJar {
    static let shared = TipJar()

    /// The tip products, set up in App Store Connect (and in Voxodon/Tips.storekit for testing).
    static let productIDs = [
        "io.github.willdangelo53a11y.voxodon.tip.small",
        "io.github.willdangelo53a11y.voxodon.tip.medium",
        "io.github.willdangelo53a11y.voxodon.tip.large",
    ]

    enum State: Equatable { case idle, loading, unavailable, buying(String), thanked, failed(String) }

    private(set) var tips: [Product] = []
    private(set) var state = State.idle
    @ObservationIgnored private var listener: Task<Void, Never>?

    private init() {
        // Purchases can finish later (Ask to Buy, a slow connection): finish them when they do.
        listener = Task.detached {
            for await result in Transaction.updates {
                if case .verified(let transaction) = result {
                    await transaction.finish()
                    await MainActor.run { TipJar.shared.state = .thanked }
                }
            }
        }
    }

    func load() async {
        guard tips.isEmpty, state != .loading else { return }
        state = .loading
        do {
            tips = try await Product.products(for: Self.productIDs).sorted { $0.price < $1.price }
            state = tips.isEmpty ? .unavailable : .idle
        } catch {
            state = .unavailable
        }
    }

    /// True when the tip went through.
    func give(_ tip: Product) async -> Bool {
        state = .buying(tip.id)
        do {
            switch try await tip.purchase() {
            case .success(.verified(let transaction)):
                await transaction.finish()
                state = .thanked
                return true
            case .success(.unverified):
                state = .failed("Apple couldn't confirm that purchase, so nothing was charged as a tip.")
            case .pending:
                state = .idle      // waiting on approval (Ask to Buy); the listener says thanks later
            case .userCancelled:
                state = .idle
            @unknown default:
                state = .idle
            }
        } catch {
            state = .failed(error.localizedDescription)
        }
        return false
    }

    /// "Small tip" for the product's name, or the name set in App Store Connect.
    static func title(_ tip: Product) -> String {
        tip.displayName.isEmpty ? "Tip" : tip.displayName
    }
}

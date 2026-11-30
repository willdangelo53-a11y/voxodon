// Voxodon. Copyright (c) 2026 William D'angelo (Furball).
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0. See LICENSE.md and NOTICE.

import Foundation
#if canImport(UIKit)
import CoreHaptics
import UIKit
#endif

/// Every vibration in the app: a tap you can feel alongside Voxodon's sounds and speech, so
/// results (liked, sent, failed) come through touch as well as sound. All calls are safe to
/// make anywhere and do nothing when haptics are unsupported.
@MainActor
enum Haptics {
    static let defaultsKey = "hapticsEnabled"

    private static var enabled: Bool {
        UserDefaults.standard.object(forKey: defaultsKey) as? Bool ?? true
    }

    // MARK: Light, system-provided feedback

    /// A plain button press.
    static func tap() { impact(.light) }

    /// Moving between two states, like opening or closing something.
    static func toggle() { impact(.soft) }

    /// Something solid being set down: stopping a video, dismissing.
    static func thud() { impact(.rigid) }

    /// One step of a slider or picker.
    static func tick() { selection() }

    static func success() { notify(.success) }
    static func warning() { notify(.warning) }
    static func failure() { notify(.error) }

    // MARK: Signature patterns

    /// Hold an image to see the original: a camera shutter, sharp click then a softer second.
    static func shutter() {
        play([.hit(0, 1.0, 1.0), .hit(0.075, 0.55, 0.3)], fallback: { impact(.heavy) })
    }

    /// Letting go of the original: a single quiet tick.
    static func release() { impact(.light, intensity: 0.6) }

    /// Favourite: a heartbeat, strong then soft.
    static func heartbeat() {
        play([.hit(0, 0.9, 0.6), .hit(0.13, 0.5, 0.3)], fallback: { notify(.success) })
    }

    /// Un-favourite or un-boost: one muted beat.
    static func fade() { play([.hit(0, 0.35, 0.2)], fallback: { impact(.soft) }) }

    /// Boost: three quick taps climbing in strength.
    static func boost() {
        play([.hit(0, 0.35, 0.4), .hit(0.06, 0.65, 0.6), .hit(0.12, 1.0, 0.9)], fallback: { impact(.medium) })
    }

    /// Opening the full-screen player: a firm single hit.
    static func present() { play([.hit(0, 0.8, 0.5)], fallback: { impact(.medium) }) }

    /// A hidden post or media being revealed: a short soft swell.
    static func reveal() { play([.hit(0, 0.3, 0.2), .hit(0.05, 0.5, 0.3)], fallback: { impact(.soft) }) }

    // MARK: Plumbing

    struct Beat {
        let time: TimeInterval
        let intensity: Double
        let sharpness: Double
        static func hit(_ time: TimeInterval, _ intensity: Double, _ sharpness: Double) -> Beat {
            Beat(time: time, intensity: max(0.05, min(1, intensity)), sharpness: max(0, min(1, sharpness)))
        }
    }

    #if canImport(UIKit)
    private static var engine: CHHapticEngine?
    private static var supportsCustom: Bool { CHHapticEngine.capabilitiesForHardware().supportsHaptics }

    private static func impact(_ style: UIImpactFeedbackGenerator.FeedbackStyle, intensity: CGFloat = 1) {
        guard enabled else { return }
        let g = UIImpactFeedbackGenerator(style: style)
        g.impactOccurred(intensity: intensity)
    }

    private static func notify(_ type: UINotificationFeedbackGenerator.FeedbackType) {
        guard enabled else { return }
        UINotificationFeedbackGenerator().notificationOccurred(type)
    }

    private static func selection() {
        guard enabled else { return }
        UISelectionFeedbackGenerator().selectionChanged()
    }

    private static func play(_ beats: [Beat], fallback: () -> Void) {
        guard enabled else { return }
        guard supportsCustom, let engine = makeEngine() else { fallback(); return }
        do {
            let events = beats.map {
                CHHapticEvent(eventType: .hapticTransient, parameters: [
                    CHHapticEventParameter(parameterID: .hapticIntensity, value: Float($0.intensity)),
                    CHHapticEventParameter(parameterID: .hapticSharpness, value: Float($0.sharpness)),
                ], relativeTime: $0.time)
            }
            let player = try engine.makePlayer(with: CHHapticPattern(events: events, parameters: []))
            try engine.start()
            try player.start(atTime: CHHapticTimeImmediate)
        } catch {
            fallback()
        }
    }

    /// One engine, rebuilt if the system stops or resets it (backgrounding, audio interruptions).
    private static func makeEngine() -> CHHapticEngine? {
        if let engine { return engine }
        guard let e = try? CHHapticEngine() else { return nil }
        e.isAutoShutdownEnabled = true
        e.playsHapticsOnly = true   // never touches the audio session
        e.stoppedHandler = { _ in Task { @MainActor in Haptics.engine = nil } }
        e.resetHandler = { Task { @MainActor in Haptics.engine = nil } }
        engine = e
        return e
    }
    #else
    private static func impact(_ style: Int, intensity: Double = 1) {}
    private static func play(_ beats: [Beat], fallback: () -> Void) {}
    private static func notify(_ type: Int) {}
    private static func selection() {}
    #endif
}

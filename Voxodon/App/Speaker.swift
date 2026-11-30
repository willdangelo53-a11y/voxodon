// Voxodon. Copyright (c) 2026 William D'angelo (Furball).
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0. See LICENSE.md and NOTICE.

import AVFoundation
import UIKit

/// Says things out loud, in order, and says when it's finished (auto mode waits for that).
///
/// Everything goes through one queue of lines, each with an optional sound that plays as the
/// line starts. A new request either replaces what's queued (interrupt) or waits its turn, so
/// nothing can cut into the middle of a post or leave it half read.
///
/// With VoiceOver on, lines are VoiceOver announcements, in the user's own voice and rate.
/// Without it, Voxodon speaks for itself with the best natural voice on the phone.
@MainActor
final class Speaker: NSObject, AVSpeechSynthesizerDelegate {
    static let shared = Speaker()
    static let rateKey = "speakerRate"

    struct Line {
        var text: String
        var sound: Sound?
    }

    private struct Pending {
        var line: Line
        /// Runs after this line if it was heard to the end.
        var then: (() -> Void)?
    }

    private let synth = AVSpeechSynthesizer()
    /// Lines waiting to be said, VoiceOver mode (announcements go one at a time).
    private var queue: [Pending] = []
    /// The announcement VoiceOver is reading now.
    private var current: Pending?
    /// Own-voice mode: lines still to say, in order. Only the first is ever with the speech
    /// engine: given several at once it can say them out of order (a post's link before its
    /// text), so the next one is handed over only when the last has finished.
    private var spoken: [Pending] = []
    private var speakingFirst = false

    var voiceOverOn: Bool { UIAccessibility.isVoiceOverRunning }

    override private init() {
        super.init()
        synth.delegate = self
        NotificationCenter.default.addObserver(forName: UIAccessibility.announcementDidFinishNotification,
                                               object: nil, queue: .main) { note in
            let text = note.userInfo?[UIAccessibility.announcementStringValueUserInfoKey] as? String
            let ok = note.userInfo?[UIAccessibility.announcementWasSuccessfulUserInfoKey] as? Bool ?? false
            MainActor.assumeIsolated { Speaker.shared.announcementEnded(text, ok) }
        }
    }

    /// Speaks `text`. `then` runs only if it was heard to the end (not cut off).
    func say(_ text: String, interrupt: Bool = true, then: (() -> Void)? = nil) {
        speak([Line(text: text, sound: nil)], interrupt: interrupt, then: then)
    }

    /// Speaks lines in order, each led by its sound. `then` runs after the last one, only if
    /// everything was heard to the end.
    func speak(_ lines: [Line], interrupt: Bool = true, then: (() -> Void)? = nil) {
        let lines = lines.filter { !$0.text.isEmpty }
        if interrupt { stop() }
        guard !lines.isEmpty else { then?(); return }
        let pending = lines.enumerated().map { i, line in Pending(line: line, then: i == lines.count - 1 ? then : nil) }

        if voiceOverOn {
            queue += pending
            if current == nil { announceNext() }
        } else if Self.chosenVoice == nil && !Self.gaveUpWaiting {
            // No voice yet: the engine says nothing without one, so these wait for it.
            waitingForVoice += pending
            Self.prepareVoice()
        } else {
            utter(pending)
        }
    }

    /// Lines held until the first voice is ready.
    private var waitingForVoice: [Pending] = []

    private func utter(_ pending: [Pending]) {
        spoken += pending
        utterNext()
    }

    private func utterNext() {
        guard !speakingFirst, let p = spoken.first else { return }
        speakingFirst = true
        let utterance = AVSpeechUtterance(string: p.line.text)
        utterance.voice = Self.chosenVoice
        let rate = UserDefaults.standard.object(forKey: Self.rateKey) as? Float ?? 0.5
        utterance.rate = AVSpeechUtteranceMinimumSpeechRate + (AVSpeechUtteranceMaximumSpeechRate - AVSpeechUtteranceMinimumSpeechRate) * rate
        utterance.postUtteranceDelay = 0.18
        synth.speak(utterance)
    }

    fileprivate func voiceReady() {
        let held = waitingForVoice
        waitingForVoice = []
        if !held.isEmpty { utter(held) }
    }

    func stop() {
        queue = []
        current = nil
        waitingForVoice = []
        // Only cut the engine off when something of ours is still waiting or playing: stopping it
        // right as a line finishes can make it drop the next lines.
        if speakingFirst { synth.stopSpeaking(at: .immediate) }
        speakingFirst = false
        spoken = []
    }

    // MARK: VoiceOver announcements

    private func announceNext() {
        guard !queue.isEmpty else { current = nil; return }
        let next = queue.removeFirst()
        current = next
        if let sound = next.line.sound { SoundPlayer.shared.play(sound) }
        // Queued behind whatever VoiceOver is already saying, so it never cuts VoiceOver off.
        let attributed = NSAttributedString(string: next.line.text, attributes: [.accessibilitySpeechQueueAnnouncement: true])
        UIAccessibility.post(notification: .announcement, argument: attributed)
    }

    private func announcementEnded(_ text: String?, _ ok: Bool) {
        guard let current, text == current.line.text else { return }
        self.current = nil
        if ok {
            current.then?()
            announceNext()
        } else {
            // The listener moved on (a swipe interrupts announcements): drop the rest.
            queue = []
        }
    }

    // MARK: Own voice

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        let text = utterance.speechString
        Task { @MainActor in
            if let first = self.spoken.first, first.line.text == text, let sound = first.line.sound {
                SoundPlayer.shared.play(sound)
            }
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let text = utterance.speechString
        Task { @MainActor in
            // Only the line we're waiting on; a stale notice from before a stop is ignored.
            guard self.speakingFirst, let first = self.spoken.first, first.line.text == text else { return }
            self.spoken.removeFirst()
            self.speakingFirst = false
            first.then?()
            self.utterNext()
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
    }

    /// Looking through the installed voices can take a moment and, on the main thread, can wait
    /// on the main thread itself and never finish. So the list is read once on a background
    /// thread, and nothing on the main thread asks Apple's voice APIs anything meanwhile: until
    /// the choice is made, speech uses the phone's default voice (a nil voice), with no lookup.
    fileprivate static var chosenVoice: AVSpeechSynthesisVoice?
    fileprivate static var gaveUpWaiting = false
    private static var choosing = false

    static func prepareVoice() {
        guard !choosing else { return }
        choosing = true
        // A plain background queue: guaranteed off the main thread, where Apple's voice lookup
        // can wait on the main thread itself and never return.
        DispatchQueue.global(qos: .userInitiated).async {
            // The default voice first, so speech can start; then the most natural one installed.
            let quick = AVSpeechSynthesisVoice(language: Speaker.languageCode)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    if chosenVoice == nil { chosenVoice = quick }
                    Speaker.shared.voiceReady()
                }
            }
            let best = findBestVoice()
            DispatchQueue.main.async {
                MainActor.assumeIsolated { if let best { chosenVoice = best } }
            }
        }
        // Never keep someone waiting on the voice list: after a few seconds, speak regardless.
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            gaveUpWaiting = true
            Speaker.shared.voiceReady()
        }
    }

    /// The most natural voice installed for the phone's language: premium, then enhanced, then default.
    /// The phone's language as "en-US", from its locale settings (asking the speech service
    /// for this can stall).
    nonisolated static var languageCode: String {
        let language = Locale.current.language
        guard let code = language.languageCode?.identifier else { return "en-US" }
        return language.region.map { "\(code)-\($0.identifier)" } ?? code
    }

    nonisolated private static func findBestVoice() -> AVSpeechSynthesisVoice? {
        let language = languageCode
        let prefix = String(language.prefix(2))
        let voices = AVSpeechSynthesisVoice.speechVoices().filter { $0.language.hasPrefix(prefix) }
        let exact = voices.filter { $0.language == language }
        for quality in [AVSpeechSynthesisVoiceQuality.premium, .enhanced] {
            if let v = exact.first(where: { $0.quality == quality }) ?? voices.first(where: { $0.quality == quality }) { return v }
        }
        return AVSpeechSynthesisVoice(language: language)
    }
}

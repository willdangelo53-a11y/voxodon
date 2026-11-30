// Voxodon. Copyright (c) 2026 William D'angelo (Furball).
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0. See LICENSE.md and NOTICE.

import AVFoundation
import UIKit

/// Says things out loud, in order, and says when each line starts and when it's all finished
/// (the screen follows along; auto mode waits for the end).
///
/// Everything goes through one queue of lines. Each line can carry a sound (played as it
/// starts), the part of the post it is (which sets its tone), and its language (which picks a
/// voice that speaks it). A new request either replaces what's queued (interrupt) or waits.
///
/// With VoiceOver on, lines are VoiceOver announcements, in the listener's own voice and speed,
/// with pitch, language and pronunciation marked. Without it, Voxodon speaks for itself.
@MainActor
final class Speaker: NSObject, AVSpeechSynthesizerDelegate {
    static let shared = Speaker()
    static let rateKey = "speakerRate"

    struct Line {
        var text: String
        var sound: Sound?
        var part: NarrationLine.Part? = nil
        var language: String? = nil
        /// Runs as the line starts being spoken.
        var onStart: (() -> Void)? = nil
    }

    private struct Pending {
        var line: Line
        /// Runs after this line if it was heard to the end.
        var then: (() -> Void)?
    }

    private let synth = AVSpeechSynthesizer()
    /// VoiceOver mode: lines waiting (announcements go one at a time).
    private var queue: [Pending] = []
    private var current: Pending?
    /// Own-voice mode: lines still to say, in order. Only the first is ever with the speech
    /// engine: given several at once it can say them out of order, so the next one is handed
    /// over only when the last has finished.
    private var spoken: [Pending] = []
    private var speakingFirst = false
    /// Lines held until the installed voices are known.
    private var waitingForVoice: [Pending] = []
    private var gaveUpWaiting = false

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

    /// Finds the installed voices in the background, and never keeps anyone waiting long.
    static func prepareVoice() {
        VoiceCatalog.shared.load { Speaker.shared.voiceReady() }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            Speaker.shared.gaveUpWaiting = true
            Speaker.shared.voiceReady()
        }
    }

    /// Speaks `text`. `then` runs only if it was heard to the end (not cut off).
    func say(_ text: String, interrupt: Bool = true, then: (() -> Void)? = nil) {
        speak([Line(text: text, sound: nil)], interrupt: interrupt, then: then)
    }

    /// Speaks lines in order. `then` runs after the last one, only if all was heard to the end.
    func speak(_ lines: [Line], interrupt: Bool = true, then: (() -> Void)? = nil) {
        let lines = lines.filter { !$0.text.isEmpty }
        if interrupt { stop() }
        guard !lines.isEmpty else { then?(); return }
        let pending = lines.enumerated().map { i, line in Pending(line: line, then: i == lines.count - 1 ? then : nil) }

        if voiceOverOn {
            queue += pending
            if current == nil { announceNext() }
        } else if !VoiceCatalog.shared.loaded && !gaveUpWaiting {
            waitingForVoice += pending
            Self.prepareVoice()
        } else {
            spoken += pending
            utterNext()
        }
    }

    private func voiceReady() {
        let held = waitingForVoice
        waitingForVoice = []
        guard !held.isEmpty else { return }
        spoken += held
        utterNext()
    }

    func stop() {
        queue = []
        current = nil
        waitingForVoice = []
        // Only cut the engine off when something of ours is playing: stopping it right as a line
        // finishes can make it drop the next lines.
        if speakingFirst { synth.stopSpeaking(at: .immediate) }
        speakingFirst = false
        spoken = []
    }

    // MARK: Own voice

    private func utterNext() {
        guard !speakingFirst, let p = spoken.first else { return }
        speakingFirst = true
        let line = p.line
        let catalog = VoiceCatalog.shared
        let utterance = AVSpeechUtterance(attributedString: SpokenText.utterance(line.text, language: line.language))
        if let id = catalog.voice(forLine: line.language)?.id { utterance.voice = catalog.objects[id] }
        let tone = Tone.of(line.part)
        let speed = UserDefaults.standard.object(forKey: Self.rateKey) as? Float ?? 0.5
        let base = AVSpeechUtteranceMinimumSpeechRate + (AVSpeechUtteranceMaximumSpeechRate - AVSpeechUtteranceMinimumSpeechRate) * speed
        utterance.rate = min(AVSpeechUtteranceMaximumSpeechRate, base * tone.rate)
        utterance.pitchMultiplier = tone.pitch
        utterance.volume = tone.volume
        utterance.preUtteranceDelay = tone.pauseBefore
        utterance.postUtteranceDelay = tone.pauseAfter
        synth.speak(utterance)
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        let text = utterance.speechString
        Task { @MainActor in
            guard let first = self.spoken.first, first.line.text == text else { return }
            if let sound = first.line.sound { SoundPlayer.shared.play(sound) }
            first.line.onStart?()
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

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {}

    // MARK: VoiceOver announcements

    private func announceNext() {
        guard !queue.isEmpty else { current = nil; return }
        let next = queue.removeFirst()
        current = next
        if let sound = next.line.sound { SoundPlayer.shared.play(sound) }
        next.line.onStart?()
        // Queued behind whatever VoiceOver is already saying, so it never cuts VoiceOver off.
        UIAccessibility.post(notification: .announcement,
                             argument: SpokenText.announcement(next.line.text, part: next.line.part, language: next.line.language))
    }

    private func announcementEnded(_ text: String?, _ ok: Bool) {
        guard let current, text == current.line.text else { return }
        self.current = nil
        if ok {
            current.then?()
            announceNext()
        } else {
            queue = []   // the listener moved on: drop the rest
        }
    }

    /// The phone's language as "en-US", from its locale settings (asking the speech service for
    /// this can stall).
    nonisolated static var languageCode: String {
        let language = Locale.current.language
        guard let code = language.languageCode?.identifier else { return "en-US" }
        return language.region.map { "\(code)-\($0.identifier)" } ?? code
    }

    /// For Settings: plays a sample in a given voice.
    func preview(_ voiceID: String, text: String) {
        stop()
        let utterance = AVSpeechUtterance(attributedString: SpokenText.utterance(text, language: nil))
        utterance.voice = VoiceCatalog.shared.objects[voiceID]
        let speed = UserDefaults.standard.object(forKey: Self.rateKey) as? Float ?? 0.5
        utterance.rate = AVSpeechUtteranceMinimumSpeechRate + (AVSpeechUtteranceMaximumSpeechRate - AVSpeechUtteranceMinimumSpeechRate) * speed
        synth.speak(utterance)
    }
}

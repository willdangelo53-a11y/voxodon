// Voxodon. Copyright (c) 2026 William D'angelo (Furball).
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0. See LICENSE.md and NOTICE.

import AVFoundation
import NaturalLanguage
import UIKit

// MARK: - Installed voices

/// The voices on this iPhone, read once on a background queue (asking from the main thread can
/// stall the speech engine), best first.
@MainActor @Observable
final class VoiceCatalog {
    static let shared = VoiceCatalog()
    static let choiceKey = "voiceIdentifier"

    struct Voice: Identifiable, Hashable {
        let id: String          // AVSpeechSynthesisVoice.identifier
        let name: String
        let language: String    // "en-US"
        let quality: AVSpeechSynthesisVoiceQuality
        let isPersonal: Bool

        var qualityName: String {
            if isPersonal { return "Personal Voice" }
            switch quality {
            case .premium: return "Premium"
            case .enhanced: return "Enhanced"
            default: return "Standard"
            }
        }
        var rank: Int { isPersonal ? 3 : (quality == .premium ? 2 : quality == .enhanced ? 1 : 0) }

        /// Within the same quality: Siri voices sound most natural, then the regular voices, then
        /// the older Eloquence ones.
        var naturalness: Int {
            if id.contains("siri") { return 2 }
            if id.contains("eloquence") { return 0 }
            return 1
        }

        /// Apple's character voices (Zarvox, Bells, Bubbles…): fun, but not for reading a timeline.
        static func isNovelty(_ identifier: String) -> Bool {
            identifier.contains("speech.synthesis.voice.")
        }
    }

    private(set) var voices: [Voice] = []
    /// The voices themselves, by id, made on the background queue (so the main thread never asks).
    @ObservationIgnored private(set) var objects: [String: AVSpeechSynthesisVoice] = [:]
    private(set) var loaded = false
    @ObservationIgnored private var loading = false
    @ObservationIgnored private var waiters: [() -> Void] = []

    /// What the listener picked in Settings; nil means "the best one installed".
    var chosenID: String? {
        get { UserDefaults.standard.string(forKey: Self.choiceKey) }
        set { UserDefaults.standard.set(newValue, forKey: Self.choiceKey) }
    }

    func load(then: (() -> Void)? = nil) {
        if loaded { then?(); return }
        if let then { waiters.append(then) }
        guard !loading else { return }
        loading = true
        DispatchQueue.global(qos: .userInitiated).async {
            let all = AVSpeechSynthesisVoice.speechVoices()
            let found = all.filter { !Voice.isNovelty($0.identifier) }.map {
                Voice(id: $0.identifier, name: $0.name, language: $0.language, quality: $0.quality,
                      isPersonal: $0.voiceTraits.contains(.isPersonalVoice))
            }
            let byID = Dictionary(all.map { ($0.identifier, $0) }, uniquingKeysWith: { a, _ in a })
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self.objects = byID
                    // Best first: quality, then naturalness, then A to Z.
                    self.voices = found.sorted {
                        if $0.rank != $1.rank { return $0.rank > $1.rank }
                        if $0.naturalness != $1.naturalness { return $0.naturalness > $1.naturalness }
                        return $0.name < $1.name
                    }
                    self.loaded = true
                    self.loading = false
                    let pending = self.waiters
                    self.waiters = []
                    pending.forEach { $0() }
                }
            }
        }
    }

    /// Reloads after Personal Voice permission changes or a voice is downloaded.
    func reload() {
        loaded = false
        load()
    }

    static var appLanguage: String { Speaker.languageCode }

    /// The voice for Voxodon's own words: the listener's choice, else the best for the phone's language.
    var mainVoice: Voice? {
        if let id = chosenID, let picked = voices.first(where: { $0.id == id }) { return picked }
        return best(for: Self.appLanguage)
    }

    /// The best installed voice for a language ("de" or "de-DE"), preferring the phone's region.
    func best(for language: String) -> Voice? {
        let code = String(language.prefix(2)).lowercased()
        let matching = voices.filter { $0.language.lowercased().hasPrefix(code) && !$0.isPersonal }
        // Highest quality first (the list is sorted that way), then the phone's own region.
        guard let topRank = matching.first?.rank, let topNatural = matching.first?.naturalness else { return nil }
        let top = matching.filter { $0.rank == topRank && $0.naturalness == topNatural }
        return top.first { $0.language == language || $0.language == Self.appLanguage } ?? top.first
    }

    /// The voice for one line: the main voice when the line is in its language (or has none),
    /// otherwise the best voice for the line's language, if one is installed.
    func voice(forLine language: String?) -> Voice? {
        guard let main = mainVoice else { return nil }
        guard let language, !language.isEmpty,
              !main.language.lowercased().hasPrefix(String(language.prefix(2)).lowercased()) else { return main }
        return best(for: language) ?? main
    }

    /// Whether the phone has an Enhanced or Premium voice for its language.
    var hasNaturalVoice: Bool { (best(for: Self.appLanguage)?.rank ?? 0) >= 1 }

    /// Voices offered in the picker: the phone's language first, then the rest.
    var pickable: [Voice] {
        let code = String(Self.appLanguage.prefix(2)).lowercased()
        return voices.filter { $0.isPersonal || $0.language.lowercased().hasPrefix(code) }
    }
}

// MARK: - Tone

/// How each part of a post sounds, so it reads like a person telling you about it: who posted it
/// brisk, the post itself at an even pace after a breath, photos and links a little lower like an
/// aside, and the counts quick and soft.
struct Tone {
    var pitch: Float = 1.0          // AVSpeechUtterance.pitchMultiplier (0.5…2)
    var rate: Float = 1.0           // multiplied with the listener's speed
    var volume: Float = 1.0
    var pauseBefore: TimeInterval = 0
    var pauseAfter: TimeInterval = 0.12

    static func of(_ part: NarrationLine.Part?) -> Tone {
        switch part {
        case .intro: return Tone(pitch: 1.04, rate: 1.06, pauseAfter: 0.22)
        case .warning: return Tone(pitch: 0.96, rate: 0.97, pauseAfter: 0.25)
        case .body, .quote: return Tone(pitch: 1.0, rate: 1.0, pauseAfter: 0.08)
        case .media, .link, .poll: return Tone(pitch: 0.93, rate: 1.0, pauseBefore: 0.15, pauseAfter: 0.15)
        case .counts: return Tone(pitch: 0.95, rate: 1.12, volume: 0.85, pauseBefore: 0.1)
        case nil: return Tone()
        }
    }
}

// MARK: - Pronunciation

/// Words voices tend to get wrong, with how to say them (IPA). Applied to English lines only.
enum Pronunciation {
    static let words: [String: String] = [
        "fediverse": "ˈfɛdɪvɝs",
        "fedi": "ˈfɛdi",
        "mastodon": "ˈmæstədɑn",
        "voxodon": "ˈvɑksədɑn",
        "toot": "tut",
        "toots": "tuts",
        "boosted": "bustɪd",
        "alt text": "ɔlt tɛkst",
    ]

    /// Ranges in `text` to say with an IPA pronunciation, with the pronunciation.
    static func spans(in text: String, language: String?) -> [(NSRange, String)] {
        if let language, !language.lowercased().hasPrefix("en") { return [] }
        let ns = text as NSString
        var found: [(NSRange, String)] = []
        for (word, ipa) in words {
            let pattern = "\\b" + NSRegularExpression.escapedPattern(for: word) + "\\b"
            guard let re = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { continue }
            for match in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
                found.append((match.range, ipa))
            }
        }
        return found
    }
}

// MARK: - Sentences

enum Sentences {
    /// Splits text into sentences, in its own language, so long posts can be read and followed
    /// one sentence at a time.
    static func split(_ text: String, language: String?) -> [String] {
        let tokenizer = NLTokenizer(unit: .sentence)
        tokenizer.string = text
        if let language { tokenizer.setLanguage(NLLanguage(rawValue: String(language.prefix(2)))) }
        var out: [String] = []
        tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { range, _ in
            let s = text[range].trimmingCharacters(in: .whitespacesAndNewlines)
            if !s.isEmpty { out.append(s) }
            return true
        }
        // Very short pieces read better joined to the one before ("Hi. I'm Maya.").
        var merged: [String] = []
        for s in out {
            if let last = merged.last, last.count < 18 || s.count < 6 { merged[merged.count - 1] = last + " " + s } else { merged.append(s) }
        }
        return merged.isEmpty ? [text] : merged
    }
}

// MARK: - Spoken text

extension NarrationLine.Part {
    /// VoiceOver keeps the listener's own speed, so only pitch carries the tone there.
    var voiceOverPitch: Double {
        switch self {
        case .intro: return 1.05
        case .media, .link, .poll: return 0.92
        case .counts: return 0.94
        default: return 1.0
        }
    }
}

enum SpokenText {
    /// A line as styled text for VoiceOver: its pitch, its language, and pronunciations.
    static func forVoiceOver(_ text: String, part: NarrationLine.Part?, language: String?) -> AttributedString {
        var s = AttributedString(text)
        if let part { s.accessibilitySpeechAdjustedPitch = part.voiceOverPitch }
        if let language { s.languageIdentifier = language }
        for (range, ipa) in Pronunciation.spans(in: text, language: language) {
            if let r = Range(range, in: text),
               let lower = AttributedString.Index(r.lowerBound, within: s),
               let upper = AttributedString.Index(r.upperBound, within: s) {
                s[lower..<upper].accessibilitySpeechPhoneticNotation = ipa
            }
        }
        return s
    }

    /// The same, for a VoiceOver announcement.
    static func announcement(_ text: String, part: NarrationLine.Part?, language: String?) -> NSAttributedString {
        let s = NSMutableAttributedString(string: text, attributes: [
            .accessibilitySpeechQueueAnnouncement: true,
            .accessibilitySpeechPitch: part?.voiceOverPitch ?? 1.0,
        ])
        if let language { s.addAttribute(.accessibilitySpeechLanguage, value: language, range: NSRange(location: 0, length: s.length)) }
        for (range, ipa) in Pronunciation.spans(in: text, language: language) {
            s.addAttribute(.accessibilitySpeechIPANotation, value: ipa, range: range)
        }
        return s
    }

    /// The same, for Voxodon's own voice.
    static func utterance(_ text: String, language: String?) -> NSAttributedString {
        let s = NSMutableAttributedString(string: text)
        let key = NSAttributedString.Key(rawValue: AVSpeechSynthesisIPANotationAttribute)
        for (range, ipa) in Pronunciation.spans(in: text, language: language) {
            s.addAttribute(key, value: ipa, range: range)
        }
        return s
    }
}

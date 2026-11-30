// Voxodon. Copyright (c) 2026 William D'angelo (Furball).
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0. See LICENSE.md and NOTICE.

import AVFoundation

/// Voxodon's sounds: short, clear cues that tell you what's coming and whether something worked,
/// before or without any words. Each is a few soft notes made on the device, so they're crisp,
/// tiny, and identical every time. They mix with VoiceOver and with music rather than
/// interrupting either.
///
/// The language is simple and consistent: rising notes for things that went well or move
/// forward, falling for undoing or going back, a low bump for the end of a list, and a distinct
/// chime for each kind of thing a post can hold.
enum Sound: String, CaseIterable {
    // Moving
    case next, previous, edge, toActions, toMenu, toPost, item, back
    // What a post is or holds
    case boostedPost, reply, warning, media, link, poll, quote
    // Results
    case liked, unliked, boosted, unboosted, bookmarked, unbookmarked, sent, failed
    // Activity
    case newPosts, loading, autoOn, autoOff, listening

    /// (frequency in Hz, length in seconds) per note; 0 Hz is a short rest.
    fileprivate var notes: [(Double, Double)] {
        switch self {
        case .next: return [(880, 0.035)]
        case .previous: return [(698, 0.035)]
        case .edge: return [(196, 0.09)]
        case .toActions: return [(523, 0.04), (659, 0.05)]
        case .toMenu: return [(523, 0.04), (784, 0.05)]
        case .toPost: return [(659, 0.04), (523, 0.05)]
        case .item: return [(1175, 0.025)]
        case .back: return [(784, 0.04), (587, 0.05)]
        case .boostedPost: return [(659, 0.03), (988, 0.04)]
        case .reply: return [(784, 0.03), (659, 0.03), (784, 0.04)]
        case .warning: return [(330, 0.05), (0, 0.03), (330, 0.06)]
        case .media: return [(1319, 0.06)]
        case .link: return [(1047, 0.035), (784, 0.045)]
        case .poll: return [(880, 0.025), (988, 0.025), (1109, 0.035)]
        case .quote: return [(587, 0.03), (880, 0.04)]
        case .liked: return [(659, 0.04), (784, 0.04), (988, 0.07)]
        case .unliked: return [(784, 0.04), (587, 0.06)]
        case .boosted: return [(587, 0.035), (880, 0.035), (1175, 0.06)]
        case .unboosted: return [(880, 0.04), (587, 0.06)]
        case .bookmarked: return [(880, 0.035), (1175, 0.06)]
        case .unbookmarked: return [(1175, 0.035), (880, 0.06)]
        case .sent: return [(523, 0.04), (659, 0.04), (784, 0.04), (1047, 0.09)]
        case .failed: return [(311, 0.07), (233, 0.11)]
        case .newPosts: return [(988, 0.04), (1319, 0.07)]
        case .loading: return [(440, 0.03)]
        case .autoOn: return [(523, 0.04), (784, 0.04), (1047, 0.06)]
        case .autoOff: return [(1047, 0.04), (784, 0.04), (523, 0.06)]
        case .listening: return [(880, 0.05), (0, 0.02), (1175, 0.07)]
        }
    }

    /// For a post's narration cues.
    init?(cue: NarrationCue) {
        switch cue {
        case .post, .counts: return nil          // a new post already has the "next" tick
        case .boost: self = .boostedPost
        case .reply: self = .reply
        case .warning: self = .warning
        case .media: self = .media
        case .link: self = .link
        case .poll: self = .poll
        case .quote: self = .quote
        }
    }
}

@MainActor
final class SoundPlayer {
    static let shared = SoundPlayer()
    static let enabledKey = "soundsEnabled"
    static let volumeKey = "soundsVolume"

    private let engine = AVAudioEngine()
    private var players: [AVAudioPlayerNode] = []
    private var next = 0
    private var buffers: [Sound: AVAudioPCMBuffer] = [:]
    private let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!
    private var started = false

    private var enabled: Bool { UserDefaults.standard.object(forKey: Self.enabledKey) as? Bool ?? true }
    private var volume: Float { UserDefaults.standard.object(forKey: Self.volumeKey) as? Float ?? 0.6 }

    private init() {
        // A few voices, so quick cues can overlap instead of cutting each other off.
        for _ in 0..<4 {
            let p = AVAudioPlayerNode()
            engine.attach(p)
            engine.connect(p, to: engine.mainMixerNode, format: format)
            players.append(p)
        }
        for sound in Sound.allCases { buffers[sound] = render(sound) }
    }

    func play(_ sound: Sound) {
        guard enabled, let buffer = buffers[sound] else { return }
        if !started {
            // Ambient and mixing: never stops the user's music, and VoiceOver keeps talking.
            try? AVAudioSession.sharedInstance().setCategory(.ambient, mode: .default, options: [.mixWithOthers])
            try? AVAudioSession.sharedInstance().setActive(true)
            do { try engine.start(); started = true } catch { return }
        }
        engine.mainMixerNode.outputVolume = volume
        let player = players[next]
        next = (next + 1) % players.count
        player.stop()
        player.scheduleBuffer(buffer, at: nil, options: [], completionHandler: nil)
        player.play()
    }

    /// Soft notes: a sine with a little second harmonic for warmth, a fast attack and a gentle
    /// fade so nothing clicks.
    private func render(_ sound: Sound) -> AVAudioPCMBuffer? {
        let rate = format.sampleRate
        let gap = 0.012
        let total = sound.notes.reduce(0) { $0 + $1.1 + gap } + 0.02
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(total * rate)) else { return nil }
        buffer.frameLength = buffer.frameCapacity
        let out = buffer.floatChannelData![0]
        for i in 0..<Int(buffer.frameLength) { out[i] = 0 }
        var start = 0
        for (freq, length) in sound.notes {
            let frames = Int(length * rate)
            if freq > 0 {
                for i in 0..<frames where start + i < Int(buffer.frameLength) {
                    let t = Double(i) / rate
                    let attack = min(1, t / 0.004)
                    let release = min(1, (length - t) / 0.025)
                    let env = max(0, min(attack, release))
                    let wave = sin(2 * .pi * freq * t) + 0.25 * sin(4 * .pi * freq * t)
                    out[start + i] += Float(wave * env * 0.32)
                }
            }
            start += frames + Int(gap * rate)
        }
        return buffer
    }
}

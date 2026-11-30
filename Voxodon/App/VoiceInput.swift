// Voxodon. Copyright (c) 2026 William D'angelo (Furball).
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0. See LICENSE.md and NOTICE.

import AVFoundation
import Speech

/// Listens and writes down what you say, on the device where the phone supports it.
/// Stops by itself after a pause, or when asked.
@MainActor @Observable
final class VoiceInput {
    enum State: Equatable { case idle, listening, denied(String), failed(String) }

    private(set) var state = State.idle
    private(set) var transcript = ""

    @ObservationIgnored private let engine = AVAudioEngine()
    @ObservationIgnored private var request: SFSpeechAudioBufferRecognitionRequest?
    @ObservationIgnored private var task: SFSpeechRecognitionTask?
    @ObservationIgnored private var lastHeard = Date()
    @ObservationIgnored private var watchdog: Task<Void, Never>?
    @ObservationIgnored var onFinished: ((String) -> Void)?

    /// How long a pause ends it.
    private let pause: TimeInterval = 2.2

    func start() async {
        guard state != .listening else { return }
        transcript = ""
        guard await Self.permitted() else {
            state = .denied("Voxodon needs the microphone and speech recognition to take a spoken reply. You can allow them in the iPhone's Settings, under Voxodon. You can still type your reply.")
            return
        }
        guard let recognizer = SFSpeechRecognizer(locale: .current) ?? SFSpeechRecognizer(), recognizer.isAvailable else {
            state = .failed("Speech recognition isn't available right now. You can type your reply instead.")
            return
        }

        let audio = AVAudioSession.sharedInstance()
        do {
            try audio.setCategory(.playAndRecord, mode: .measurement, options: [.duckOthers, .defaultToSpeaker])
            try audio.setActive(true, options: .notifyOthersOnDeactivation)
        } catch {
            state = .failed("The microphone couldn't start: \(error.localizedDescription)")
            return
        }

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        if recognizer.supportsOnDeviceRecognition { request.requiresOnDeviceRecognition = true }
        self.request = request

        let input = engine.inputNode
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: input.outputFormat(forBus: 0)) { buffer, _ in
            request.append(buffer)
        }
        engine.prepare()
        do { try engine.start() } catch {
            state = .failed("The microphone couldn't start: \(error.localizedDescription)")
            return
        }

        state = .listening
        lastHeard = Date()
        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            let text = result?.bestTranscription.formattedString
            let final = result?.isFinal ?? false
            Task { @MainActor in
                guard let self else { return }
                if let text, !text.isEmpty, text != self.transcript {
                    self.transcript = text
                    self.lastHeard = Date()
                }
                if final || error != nil, self.state == .listening { self.stop() }
            }
        }
        // Ends after a pause once something's been said, or after a minute regardless.
        watchdog = Task { [weak self] in
            let started = Date()
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 250_000_000)
                guard let self, self.state == .listening else { return }
                let quiet = Date().timeIntervalSince(self.lastHeard)
                if (!self.transcript.isEmpty && quiet > self.pause) || Date().timeIntervalSince(started) > 60
                    || (self.transcript.isEmpty && quiet > 8) {
                    self.stop()
                    return
                }
            }
        }
    }

    func stop() {
        guard state == .listening else { return }
        watchdog?.cancel()
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        request?.endAudio()
        task?.finish()
        task = nil
        request = nil
        state = .idle
        // Back to the playback-only session the sounds use.
        try? AVAudioSession.sharedInstance().setCategory(.ambient, mode: .default, options: [.mixWithOthers])
        onFinished?(transcript)
    }

    func cancel() {
        onFinished = nil
        stop()
    }

    private static func permitted() async -> Bool {
        let speech: Bool = await withCheckedContinuation { c in
            SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0 == .authorized) }
        }
        guard speech else { return false }
        return await AVAudioApplication.requestRecordPermission()
    }
}

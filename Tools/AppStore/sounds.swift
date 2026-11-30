// Voxodon. Copyright (c) 2026 William D'angelo (Furball).
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0. See LICENSE.md and NOTICE.
//
// Writes Voxodon's sounds as WAV files (the same notes and shaping as Voxodon/App/Sounds.swift),
// for the App Store preview's soundtrack.  usage: sounds <out dir>
import Foundation

let notes: [String: [(Double, Double)]] = [
    "next": [(880, 0.035)],
    "media": [(1319, 0.06)],
    "link": [(1047, 0.035), (784, 0.045)],
    "liked": [(659, 0.04), (784, 0.04), (988, 0.07)],
    "toActions": [(523, 0.04), (659, 0.05)],
    "listening": [(880, 0.05), (0, 0.02), (1175, 0.07)],
    "sent": [(523, 0.04), (659, 0.04), (784, 0.04), (1047, 0.09)],
    "autoOn": [(523, 0.04), (784, 0.04), (1047, 0.06)],
    "item": [(1175, 0.025)],
]
let rate = 44_100.0
let out = URL(fileURLWithPath: CommandLine.arguments[1])
for (name, seq) in notes {
    var samples: [Int16] = []
    for (freq, length) in seq {
        let frames = Int(length * rate)
        for i in 0..<frames {
            let t = Double(i) / rate
            let env = max(0, min(min(1, t / 0.004), min(1, (length - t) / 0.025)))
            let wave = freq > 0 ? sin(2 * .pi * freq * t) + 0.25 * sin(4 * .pi * freq * t) : 0
            samples.append(Int16(max(-1, min(1, wave * env * 0.32 * 1.4)) * 32767))
        }
        samples += Array(repeating: 0, count: Int(0.012 * rate))
    }
    samples += Array(repeating: 0, count: Int(0.02 * rate))
    var data = Data()
    func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) } }
    func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) } }
    data.append(contentsOf: Array("RIFF".utf8)); u32(UInt32(36 + samples.count * 2)); data.append(contentsOf: Array("WAVE".utf8))
    data.append(contentsOf: Array("fmt ".utf8)); u32(16); u16(1); u16(1); u32(44_100); u32(88_200); u16(2); u16(16)
    data.append(contentsOf: Array("data".utf8)); u32(UInt32(samples.count * 2))
    for s in samples { u16(UInt16(bitPattern: s)) }
    try! data.write(to: out.appendingPathComponent("\(name).wav"))
}
print("wrote \(notes.count) sounds")

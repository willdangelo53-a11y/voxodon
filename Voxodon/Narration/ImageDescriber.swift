// Voxodon. Copyright (c) 2026 William D'angelo (Furball).
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0. See LICENSE.md and NOTICE.

import CoreGraphics
import Foundation
import ImageIO
import Vision
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Describes a photo that came without alt text, entirely on the device.
///
/// Apple's Vision framework finds what it can: what the scene shows, people and animals, and any
/// words in the picture. Where Apple's on-device language model is available, it turns those
/// findings into one natural phrase; otherwise a plain phrase is built from them. The result
/// reads after "it looks like…", and the narrator always says it's a guess. Nothing is sent
/// anywhere.
actor ImageDescriber {
    static let shared = ImageDescriber()

    private var cache: [URL: String] = [:]
    private var running: [URL: Task<String?, Never>] = [:]

    /// What Vision found in one image.
    struct Findings: Equatable {
        var labels: [String] = []
        var people = 0
        var animals: [String] = []
        var text: [String] = []

        var isEmpty: Bool { labels.isEmpty && people == 0 && animals.isEmpty && text.isEmpty }
    }

    func describe(_ url: URL) async -> String? {
        if let done = cache[url] { return done }
        if let task = running[url] { return await task.value }
        let task = Task<String?, Never> {
            guard let (data, response) = try? await URLSession.shared.data(from: url),
                  (response as? HTTPURLResponse)?.statusCode ?? 200 < 400,
                  let image = Self.cgImage(data) else { return nil }
            return await Self.describe(image)
        }
        running[url] = task
        let result = await task.value
        running[url] = nil
        if let result { cache[url] = result }
        return result
    }

    static func cgImage(_ data: Data, maxPixel: Int = 1024) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    // MARK: Looking

    /// Labels too vague to be worth saying.
    private static let vague: Set<String> = [
        "structure", "material", "outdoor", "indoor", "people", "person", "adult", "child", "animal",
        "mammal", "liquid", "consumer electronics", "document", "printed page", "text", "screenshot",
        "machine", "conveyance", "vehicle", "land", "plant", "art", "wood processed",
    ]

    /// A label that's dropped when the plainer word for the same thing is also there.
    private static let synonyms: [String: String] = [
        "automobile": "car", "canine": "dog", "feline": "cat", "skyscraper": "building",
        "foliage": "tree", "blossom": "flower", "sea": "ocean", "rim": "wheel",
    ]

    static func analyze(_ image: CGImage) -> Findings {
        let classify = VNClassifyImageRequest()
        let text = VNRecognizeTextRequest()
        text.recognitionLevel = .accurate
        text.usesLanguageCorrection = true
        let animals = VNRecognizeAnimalsRequest()
        let humans = VNDetectHumanRectanglesRequest()
        humans.upperBodyOnly = false

        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        try? handler.perform([classify, text, animals, humans])

        var f = Findings()
        f.people = humans.results?.filter { $0.confidence > 0.6 }.count ?? 0
        f.animals = (animals.results ?? []).compactMap { $0.labels.first?.identifier.lowercased() }
        f.text = (text.results ?? []).compactMap { $0.topCandidates(1).first }
            .filter { $0.confidence > 0.4 }.map(\.string)
        let covered = Set(f.animals + (f.people > 0 ? ["people", "person", "adult"] : []))
        f.labels = (classify.results ?? [])
            .filter { $0.confidence > 0.2 }
            .map { $0.identifier.replacingOccurrences(of: "_", with: " ").lowercased() }
            .filter { !vague.contains($0) && !covered.contains($0) }
        // Say one word for one thing: "car" rather than "automobile, car".
        f.labels = f.labels.filter { label in !(synonyms[label].map(f.labels.contains) ?? false) }
        f.labels = Array(f.labels.prefix(4))
        return f
    }

    /// Best available description for an image, in order: Apple Intelligence looking at the
    /// image itself (iOS 27, on phones whose model can see), Apple Intelligence phrasing what
    /// Vision found, or a plain phrase from Vision's findings.
    static func describe(_ image: CGImage) async -> String? {
        let findings = analyze(image)
        #if canImport(FoundationModels) && !targetEnvironment(simulator)
        // (The Simulator's copy of the model crashes when given an image; real devices and Macs don't.)
        if #available(iOS 27.0, macOS 27.0, *), let plain = standardRGB(image), let seen = await lookedAt(plain, text: findings.text) {
            return fixArticle(seen)
        }
        #endif
        return await phrase(for: findings)
    }

    /// The image redrawn as plain 8-bit sRGB, the format every part of the system expects.
    static func standardRGB(_ image: CGImage) -> CGImage? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return ctx.makeImage()
    }

    /// Which way descriptions are made on this device, for Settings.
    static var method: String {
        #if canImport(FoundationModels)
        if #available(iOS 27.0, macOS 27.0, *), case .available = SystemLanguageModel.default.availability,
           SystemLanguageModel.default.capabilities.contains(.vision) {
            return "Apple Intelligence looks at each photo, on this iPhone."
        }
        if #available(iOS 26.0, macOS 26.0, *), case .available = SystemLanguageModel.default.availability {
            return "This iPhone finds what's in each photo, and Apple Intelligence puts it into words."
        }
        #endif
        return "This iPhone finds what's in each photo and says it simply. Apple Intelligence, where available, makes these more natural."
    }

    // MARK: Saying

    static func phrase(for f: Findings) async -> String? {
        // With nothing found there's nothing honest to say; never let the model fill a blank.
        guard !f.isEmpty else { return nil }
        #if canImport(FoundationModels)
        if #available(iOS 26.0, macOS 26.0, *), let natural = await modelPhrase(for: f), stays(natural, on: f) {
            return fixArticle(natural)
        }
        #endif
        return plainPhrase(for: f).map(fixArticle)
    }

    /// The model's phrase must be about something Vision actually found; otherwise it's made up.
    static func stays(_ phrase: String, on f: Findings) -> Bool {
        let lower = phrase.lowercased()
        var anchors = f.labels + f.animals + (f.people > 0 ? ["person", "people", "man", "woman", "child", "someone"] : [])
        anchors += f.text.flatMap { $0.lowercased().split(separator: " ").map(String.init) }.filter { $0.count > 3 }
        anchors += f.labels.compactMap { synonyms[$0] }
        return anchors.contains { anchor in
            lower.contains(anchor) || (anchor.count > 4 && lower.contains(anchor.prefix(anchor.count - 1)))
        }
    }

    /// "an building" → "a building", "a apple" → "an apple".
    static func fixArticle(_ phrase: String) -> String {
        let words = phrase.split(separator: " ", maxSplits: 1).map(String.init)
        guard words.count == 2, ["a", "an"].contains(words[0].lowercased()) else { return phrase }
        return "\(Speech.article(words[1])) \(words[1])"
    }

    /// "2 people and a dog, with grass and sky", "a screenshot with the words: …".
    static func plainPhrase(for f: Findings) -> String? {
        var subjects: [String] = []
        if f.people == 1 { subjects.append("a person") } else if f.people > 1 { subjects.append("\(f.people) people") }
        let animalCounts = Dictionary(grouping: f.animals, by: { $0 }).mapValues(\.count)
        for (animal, n) in animalCounts.sorted(by: { $0.key < $1.key }) {
            subjects.append(n == 1 ? "\(Speech.article(animal)) \(animal)" : "\(n) \(animal)s")
        }
        let words = f.text.joined(separator: " ").split(separator: " ")
        let quote = words.isEmpty ? nil : Speech.quoted(words.prefix(15).joined(separator: " ") + (words.count > 15 ? "…" : ""))

        var phrase: String
        if !subjects.isEmpty {
            phrase = Speech.list(subjects)
            if !f.labels.isEmpty { phrase += ", with \(Speech.list(Array(f.labels.prefix(3))))" }
        } else if words.count >= 8 {
            return "a screenshot or picture of text that says \(quote!)"
        } else if !f.labels.isEmpty {
            phrase = "a picture of \(Speech.list(Array(f.labels.prefix(3))))"
        } else if let quote {
            return "a picture with the words \(quote)"
        } else {
            return nil
        }
        if let quote { phrase += ", and the words \(quote)" }
        return phrase
    }

    #if canImport(FoundationModels)
    /// Apple's on-device model looking at the image itself.
    @available(iOS 27.0, macOS 27.0, *)
    static func lookedAt(_ image: CGImage, text: [String]) async -> String? {
        let model = SystemLanguageModel.default
        guard case .available = model.availability, model.capabilities.contains(.vision) else { return nil }
        let session = LanguageModelSession(model: model, instructions: """
            You describe images for people who are blind, like a friend would in passing. Reply \
            with one short noun phrase, under 25 words, starting with "a", "an" or a number, for \
            example "a golden retriever asleep on a blue couch". Say what matters most: the main \
            subject, what's happening, and the setting. If there's important text, quote it \
            briefly. Describe only what you can see. Never name or guess who a person is, and \
            don't guess age, race, health or other personal traits. No full sentences, no "the \
            image shows", no ending period.
            """)
        let words = text.joined(separator: " ")
        let reply = try? await session.respond {
            "Describe this image."
            if !words.isEmpty { "Text detected in it (for exact quoting): \(String(words.prefix(300)))" }
            Attachment(image)
        }
        guard var phrase = reply?.content.trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
        phrase = phrase.trimmingCharacters(in: CharacterSet(charactersIn: "\"'.“”"))
        for lead in ["The image shows ", "This image shows ", "It shows ", "Image of ", "An image of "] where phrase.hasPrefix(lead) {
            phrase = String(phrase.dropFirst(lead.count))
        }
        let count = phrase.split(separator: " ").count
        guard count >= 2, count <= 40, !phrase.contains("\n") else { return nil }
        return Speech.lowercasedFirst(phrase)
    }

    @available(iOS 26.0, macOS 26.0, *)
    private static func modelPhrase(for f: Findings) async -> String? {
        guard case .available = SystemLanguageModel.default.availability else { return nil }
        var details: [String] = []
        if !f.labels.isEmpty { details.append("scene labels: \(f.labels.joined(separator: ", "))") }
        if f.people > 0 { details.append("people detected: \(f.people)") }
        if !f.animals.isEmpty { details.append("animals detected: \(f.animals.joined(separator: ", "))") }
        if !f.text.isEmpty { details.append("text in the image: \"\(f.text.joined(separator: " ").prefix(200))\"") }

        let session = LanguageModelSession(instructions: """
            You describe images for people who can't see them, using only the details an image \
            analyzer found. Reply with one short noun phrase, under 20 words, that starts with "a" \
            or "an" or a number, for example "a person walking a dog on a beach". If there's text \
            in the image, include a short quote of it. Never add details that aren't listed. No \
            full sentences, no "the image shows", no ending period.
            """)
        guard let reply = try? await session.respond(to: details.joined(separator: "\n")) else { return nil }
        var phrase = reply.content.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "\"'.“”"))
        for lead in ["The image shows ", "This image shows ", "It shows ", "Image of "] where phrase.hasPrefix(lead) {
            phrase = String(phrase.dropFirst(lead.count))
        }
        let wordCount = phrase.split(separator: " ").count
        guard wordCount >= 2, wordCount <= 30, !phrase.contains("\n") else { return nil }
        return Speech.lowercasedFirst(phrase)
    }
    #endif
}

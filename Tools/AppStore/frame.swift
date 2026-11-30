// Voxodon. Copyright (c) 2026 William D'angelo (Furball).
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0. See LICENSE.md and NOTICE.
//
// Frames raw 6.9" screenshots (1320 x 2868) for the App Store: a big caption on near-black,
// in Atkinson Hyperlegible, with the screenshot below it at the same output size.
//
//   swiftc -O Tools/AppStore/frame.swift -o frame && ./frame AppStore/raw AppStore/screenshots
import AppKit
import CoreText

let W = 1320, H = 2868
let args = CommandLine.arguments
let rawDir = URL(fileURLWithPath: args[1]), outDir = URL(fileURLWithPath: args[2])
try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

for name in ["Bold", "Regular"] {
    let font = URL(fileURLWithPath: "Voxodon/Resources/Fonts/AtkinsonHyperlegibleNext-\(name).ttf")
    CTFontManagerRegisterFontsForURL(font as CFURL, .process, nil)
}

let captions: [(file: String, title: String, sub: String)] = [
    ("1-post", "Every post, read like a friend would", "Who wrote it, what they said, and what the photo shows"),
    ("2-follow-along", "Follow along, sentence by sentence", "The words move with the voice"),
    ("3-actions", "Like, boost, reply. One swipe away", "Simple gestures built for VoiceOver"),
    ("4-languages", "Posts in any language", "Read in their own voice, or translated on your iPhone"),
    ("5-practice", "Learn it in a minute", "A spoken practice teaches every gesture"),
]

let yellow = NSColor(srgbRed: 1, green: 0.84, blue: 0.04, alpha: 1)
let ink = NSColor(srgbRed: 0.067, green: 0.067, blue: 0.067, alpha: 1)

for c in captions {
    guard let shot = NSImage(contentsOf: rawDir.appendingPathComponent("\(c.file).png")) else { print("missing \(c.file)"); continue }
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: W, pixelsHigh: H, bitsPerSample: 8, samplesPerPixel: 3,
                               hasAlpha: false, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: W, height: H)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    ink.setFill(); NSRect(x: 0, y: 0, width: W, height: H).fill()

    // Caption at the top.
    let style = NSMutableParagraphStyle(); style.alignment = .center; style.lineSpacing = 6
    let title = NSAttributedString(string: c.title, attributes: [
        .font: NSFont(name: "AtkinsonHyperlegibleNext-Bold", size: 92)!, .foregroundColor: yellow, .paragraphStyle: style])
    let sub = NSAttributedString(string: c.sub, attributes: [
        .font: NSFont(name: "AtkinsonHyperlegibleNext-Regular", size: 54)!, .foregroundColor: NSColor.white, .paragraphStyle: style])
    let titleRect = NSRect(x: 90, y: Double(H - 140 - 230), width: Double(W - 180), height: 230)
    title.draw(with: titleRect, options: [.usesLineFragmentOrigin])
    sub.draw(with: NSRect(x: 110, y: titleRect.minY - 200, width: Double(W - 220), height: 160), options: [.usesLineFragmentOrigin])

    // The screenshot, scaled down to fit under the caption, with rounded corners and a thin edge.
    let top = Double(H) - 640, scale = (top - 60) / Double(H)
    let w = Double(W) * scale, h = Double(H) * scale
    let frame = NSRect(x: (Double(W) - w) / 2, y: 60, width: w, height: h)
    let clip = NSBezierPath(roundedRect: frame, xRadius: 70, yRadius: 70)
    NSGraphicsContext.saveGraphicsState(); clip.addClip(); shot.draw(in: frame); NSGraphicsContext.restoreGraphicsState()
    NSColor(white: 0.35, alpha: 1).setStroke(); clip.lineWidth = 4; clip.stroke()

    NSGraphicsContext.restoreGraphicsState()
    try! rep.representation(using: .png, properties: [:])!.write(to: outDir.appendingPathComponent("\(c.file).png"))
    print("framed \(c.file)")
}

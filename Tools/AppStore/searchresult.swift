// Voxodon. Copyright (c) 2026 William D'angelo (Furball).
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0. See LICENSE.md and NOTICE.
// The App Store search results asset: the icon, name and pitch beside a real app screen.
// Flatten to RGB before uploading: ffmpeg -i in.png -pix_fmt rgb24 out.png
//   usage: searchresult <icon.png> <screen.png> <out dir>
import AppKit
import CoreText

for name in ["Bold", "Regular", "SemiBold"] {
    CTFontManagerRegisterFontsForURL(URL(fileURLWithPath: "Voxodon/Resources/Fonts/AtkinsonHyperlegibleNext-\(name).ttf") as CFURL, .process, nil)
}
let icon = NSImage(contentsOfFile: CommandLine.arguments[1])!
let screen = NSImage(contentsOfFile: CommandLine.arguments[2])!
let outDir = CommandLine.arguments[3]
let ink = NSColor(srgbRed: 0.067, green: 0.067, blue: 0.067, alpha: 1)
let yellow = NSColor(srgbRed: 1, green: 0.84, blue: 0.04, alpha: 1)

for (w, h) in [(3840, 2560), (1920, 1280)] {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let W = Double(w), H = Double(h), u = H / 2560
    ink.setFill(); NSRect(x: 0, y: 0, width: W, height: H).fill()

    // Right: a real screen from the app, as a phone.
    let ph = H * 0.84, pw = ph * 1320 / 2868
    let phone = NSRect(x: W - pw - 260 * u, y: (H - ph) / 2, width: pw, height: ph)
    let clip = NSBezierPath(roundedRect: phone, xRadius: 110 * u, yRadius: 110 * u)
    NSGraphicsContext.saveGraphicsState(); clip.addClip(); screen.draw(in: phone); NSGraphicsContext.restoreGraphicsState()
    NSColor(white: 0.4, alpha: 1).setStroke(); clip.lineWidth = 6 * u; clip.stroke()

    // Left: icon, name, pitch, and what it's for.
    let x = 260 * u
    let side = 360 * u
    let iconRect = NSRect(x: x, y: H - 520 * u - side, width: side, height: side)
    let iclip = NSBezierPath(roundedRect: iconRect, xRadius: side * 0.225, yRadius: side * 0.225)
    NSGraphicsContext.saveGraphicsState(); iclip.addClip(); icon.draw(in: iconRect); NSGraphicsContext.restoreGraphicsState()
    func text(_ s: String, _ font: String, _ size: Double, _ color: NSColor, _ y: Double) {
        NSAttributedString(string: s, attributes: [.font: NSFont(name: "AtkinsonHyperlegibleNext-\(font)", size: size * u)!,
                                                   .foregroundColor: color]).draw(at: NSPoint(x: x, y: y))
    }
    text("Voxodon", "Bold", 250, yellow, iconRect.minY - 340 * u)
    text("Mastodon, read aloud.", "Regular", 120, .white, iconRect.minY - 520 * u)
    let points = ["Made for VoiceOver", "Photos described on your iPhone", "Reply by voice", "No data collected"]
    for (i, p) in points.enumerated() {
        let y = iconRect.minY - 800 * u - Double(i) * 150 * u
        yellow.setFill(); NSBezierPath(ovalIn: NSRect(x: x, y: y + 35 * u, width: 34 * u, height: 34 * u)).fill()
        NSAttributedString(string: p, attributes: [.font: NSFont(name: "AtkinsonHyperlegibleNext-SemiBold", size: 92 * u)!,
                                                   .foregroundColor: NSColor.white]).draw(at: NSPoint(x: x + 70 * u, y: y))
    }
    NSGraphicsContext.restoreGraphicsState()
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(outDir)/search-\(w)x\(h).png"))
    print("wrote search-\(w)x\(h).png")
}

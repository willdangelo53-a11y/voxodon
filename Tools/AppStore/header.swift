// Voxodon. Copyright (c) 2026 William D'angelo (Furball).
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0. See LICENSE.md and NOTICE.
// The App Store product page header (custom header asset). Flatten the output to RGB before
// uploading (App Store Connect rejects transparency): ffmpeg -i in.png -pix_fmt rgb24 out.png.
// Everything that matters sits in the
// middle, since the header is cropped differently on each device and orientation.
//   usage: header <icon.png> <out dir>
import AppKit
import CoreText

for name in ["Bold", "Regular"] {
    CTFontManagerRegisterFontsForURL(URL(fileURLWithPath: "Voxodon/Resources/Fonts/AtkinsonHyperlegibleNext-\(name).ttf") as CFURL, .process, nil)
}
let icon = NSImage(contentsOfFile: CommandLine.arguments[1])!
let outDir = CommandLine.arguments[2]
let ink = NSColor(srgbRed: 0.067, green: 0.067, blue: 0.067, alpha: 1)
let yellow = NSColor(srgbRed: 1, green: 0.84, blue: 0.04, alpha: 1)

for (w, h) in [(5244, 2950), (3840, 1646)] {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    ink.setFill(); NSRect(x: 0, y: 0, width: w, height: h).fill()

    // A soft waveform across the whole width, echoing the icon, dim so text stays readable,
    // and left out behind the icon and title.
    let W = Double(w), H = Double(h), unit = H / 1646
    let clearLeft = (W - (520 + 60 + 1500) * unit) / 2 - 60 * unit, clearRight = W - clearLeft
    NSColor(srgbRed: 1, green: 0.84, blue: 0.04, alpha: 0.10).setFill()
    let bar = 46 * unit, gap = 40 * unit
    var x = 0.0, i = 0
    while x < W {
        let t = Double(i)
        let len = (0.18 + 0.32 * abs(sin(t * 0.37)) * abs(cos(t * 0.11))) * H
        if x + bar < clearLeft || x > clearRight {
            NSBezierPath(roundedRect: NSRect(x: x, y: H / 2 - len / 2, width: bar, height: len), xRadius: bar / 2, yRadius: bar / 2).fill()
        }
        x += bar + gap; i += 1
    }

    // Center: icon, name, tagline.
    let side = 520 * unit
    let block = side + 60 * unit + 1500 * unit          // icon + gap + text width
    let left = (W - block) / 2
    let iconRect = NSRect(x: left, y: (H - side) / 2, width: side, height: side)
    let clip = NSBezierPath(roundedRect: iconRect, xRadius: side * 0.225, yRadius: side * 0.225)
    NSGraphicsContext.saveGraphicsState(); clip.addClip(); icon.draw(in: iconRect); NSGraphicsContext.restoreGraphicsState()
    let textX = iconRect.maxX + 60 * unit
    NSAttributedString(string: "Voxodon", attributes: [.font: NSFont(name: "AtkinsonHyperlegibleNext-Bold", size: 260 * unit)!,
        .foregroundColor: yellow]).draw(at: NSPoint(x: textX, y: H / 2 - 10 * unit))
    NSAttributedString(string: "Mastodon, read aloud.", attributes: [.font: NSFont(name: "AtkinsonHyperlegibleNext-Regular", size: 120 * unit)!,
        .foregroundColor: NSColor.white]).draw(at: NSPoint(x: textX + 8 * unit, y: H / 2 - 190 * unit))
    NSGraphicsContext.restoreGraphicsState()
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(outDir)/header-\(w)x\(h).png"))
    print("wrote header-\(w)x\(h).png")
}

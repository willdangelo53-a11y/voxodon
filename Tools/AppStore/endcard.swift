// Voxodon. Copyright (c) 2026 William D'angelo (Furball).
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0. See LICENSE.md and NOTICE.
// The App Preview's closing card: the icon, the name, and what it is.   usage: endcard <icon.png> <out.png>
import AppKit
import CoreText

let W = 1320, H = 2868
for name in ["Bold", "Regular"] {
    CTFontManagerRegisterFontsForURL(URL(fileURLWithPath: "Voxodon/Resources/Fonts/AtkinsonHyperlegibleNext-\(name).ttf") as CFURL, .process, nil)
}
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: W, pixelsHigh: H, bitsPerSample: 8, samplesPerPixel: 4,
                           hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
NSColor(srgbRed: 0.067, green: 0.067, blue: 0.067, alpha: 1).setFill(); NSRect(x: 0, y: 0, width: W, height: H).fill()
let icon = NSImage(contentsOfFile: CommandLine.arguments[1])!
let side = 620.0, iconRect = NSRect(x: (Double(W) - side) / 2, y: 1500, width: side, height: side)
let clip = NSBezierPath(roundedRect: iconRect, xRadius: 140, yRadius: 140)
NSGraphicsContext.saveGraphicsState(); clip.addClip(); icon.draw(in: iconRect); NSGraphicsContext.restoreGraphicsState()
let style = NSMutableParagraphStyle(); style.alignment = .center
NSAttributedString(string: "Voxodon", attributes: [.font: NSFont(name: "AtkinsonHyperlegibleNext-Bold", size: 170)!,
    .foregroundColor: NSColor(srgbRed: 1, green: 0.84, blue: 0.04, alpha: 1), .paragraphStyle: style])
    .draw(with: NSRect(x: 0, y: 1180, width: Double(W), height: 230), options: [.usesLineFragmentOrigin])
NSAttributedString(string: "Mastodon, read aloud.", attributes: [.font: NSFont(name: "AtkinsonHyperlegibleNext-Regular", size: 84)!,
    .foregroundColor: NSColor.white, .paragraphStyle: style])
    .draw(with: NSRect(x: 0, y: 1020, width: Double(W), height: 130), options: [.usesLineFragmentOrigin])
NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[2]))

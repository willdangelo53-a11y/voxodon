// Voxodon. Copyright (c) 2026 William D'angelo (Furball).
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0. See LICENSE.md and NOTICE.
//
// Draws Voxodon's app icon: a bold yellow speech bubble on near-black, with a voice waveform in
// it. High contrast and simple shapes, so it's easy to find for people with low vision.
//
//   swiftc -O Tools/Icon/make_icon.swift -o make_icon && ./make_icon Voxodon/Assets.xcassets/AppIcon.appiconset/icon-1024.png
import AppKit
import CoreGraphics

let size = 1024
let path = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon-1024.png"
let space = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                    space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
func color(_ hex: UInt32) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
}
let ink = color(0x111111), yellow = color(0xFFD60A)

// Background (iOS rounds the corners itself).
ctx.setFillColor(ink)
ctx.fill(CGRect(x: 0, y: 0, width: size, height: size))

// The speech bubble, with its tail at the lower left. (Core Graphics measures up from the bottom.)
let bubble = CGRect(x: 168, y: 300, width: 688, height: 500)
ctx.setFillColor(yellow)
ctx.addPath(CGPath(roundedRect: bubble, cornerWidth: 170, cornerHeight: 170, transform: nil))
ctx.fillPath()
let tail = CGMutablePath()
tail.move(to: CGPoint(x: 300, y: 340))
tail.addLine(to: CGPoint(x: 238, y: 178))
tail.addQuadCurve(to: CGPoint(x: 470, y: 312), control: CGPoint(x: 330, y: 230))
tail.closeSubpath()
ctx.addPath(tail)
ctx.fillPath()

// A voice waveform: rounded bars, tallest in the middle.
let heights: [CGFloat] = [120, 230, 330, 230, 300, 170, 100]
let barWidth: CGFloat = 52, gap: CGFloat = 30
let total = CGFloat(heights.count) * barWidth + CGFloat(heights.count - 1) * gap
var x = bubble.midX - total / 2
ctx.setFillColor(ink)
for h in heights {
    let bar = CGRect(x: x, y: bubble.midY - h / 2, width: barWidth, height: h)
    ctx.addPath(CGPath(roundedRect: bar, cornerWidth: barWidth / 2, cornerHeight: barWidth / 2, transform: nil))
    ctx.fillPath()
    x += barWidth + gap
}

let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
print("wrote \(path)")

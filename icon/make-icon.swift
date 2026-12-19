#!/usr/bin/env swift
// Draws the 1024x1024 master artwork for the ScyroxBattery app icon.
// Usage: swift icon/make-icon.swift icon/AppIcon-1024.png
//
// Design: Apple-style dark squircle (824px body on a 1024 canvas) with a
// near-black, acid-lime ambience, carrying a glossy lime battery glyph and
// three wireless-signal arcs rising from its top edge.

import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let S: CGFloat = 1024

func rgb(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    let r = CGFloat((hex >> 16) & 0xff) / 255
    let g = CGFloat((hex >> 8) & 0xff) / 255
    let b = CGFloat(hex & 0xff) / 255
    return CGColor(colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
                   components: [r, g, b, alpha])!
}

func gradient(_ stops: [(CGFloat, CGColor)]) -> CGGradient {
    CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
               colors: stops.map { $0.1 } as CFArray,
               locations: stops.map { $0.0 })!
}

/// Apple-like continuous squircle: superellipse with exponent ~5.
func squircle(center: CGPoint, a: CGFloat, n: CGFloat = 5, segments: Int = 720) -> CGPath {
    let path = CGMutablePath()
    for i in 0...segments {
        let t = CGFloat(i) / CGFloat(segments) * 2 * .pi
        let c = cos(t), s = sin(t)
        let x = center.x + a * copysign(pow(abs(c), 2 / n), c)
        let y = center.y + a * copysign(pow(abs(s), 2 / n), s)
        let p = CGPoint(x: x, y: y)
        if i == 0 { path.move(to: p) } else { path.addLine(to: p) }
    }
    path.closeSubpath()
    return path
}

func roundedRect(_ r: CGRect, _ radius: CGFloat) -> CGPath {
    CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil)
}

let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

guard let ctx = CGContext(data: nil, width: Int(S), height: Int(S), bitsPerComponent: 8,
                          bytesPerRow: 0, space: colorSpace,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
    fatalError("Could not create bitmap context")
}
ctx.setAllowsAntialiasing(true)
ctx.setShouldAntialias(true)
ctx.interpolationQuality = .high

let center = CGPoint(x: 512, y: 512)
let bodyPath = squircle(center: center, a: 412)

// MARK: - Soft drop shadow beneath the squircle
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -22), blur: 44, color: rgb(0x000000, 0.55))
ctx.addPath(bodyPath)
ctx.setFillColor(rgb(0x080a04))
ctx.fillPath()
ctx.restoreGState()

// MARK: - Squircle body
ctx.saveGState()
ctx.addPath(bodyPath)
ctx.clip()

// Deep near-black base with a cool-green upper lift.
ctx.drawLinearGradient(
    gradient([(0.0, rgb(0x17210d)), (0.46, rgb(0x0a0f06)), (1.0, rgb(0x040602))]),
    start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])

// Ambient lime bloom behind the glyph.
ctx.drawRadialGradient(
    gradient([(0.0, rgb(0xb4ff3c, 0.25)), (0.42, rgb(0x8ee62a, 0.10)), (1.0, rgb(0x5bbf18, 0.0))]),
    startCenter: CGPoint(x: 500, y: 500), startRadius: 0,
    endCenter: CGPoint(x: 500, y: 500), endRadius: 385,
    options: [])

// Cool teal counter-light in the upper-left for depth.
ctx.drawRadialGradient(
    gradient([(0.0, rgb(0x2fd6a0, 0.085)), (1.0, rgb(0x2fd6a0, 0.0))]),
    startCenter: CGPoint(x: 240, y: 790), startRadius: 0,
    endCenter: CGPoint(x: 240, y: 790), endRadius: 380,
    options: [])

// Soft top-left light lift (no hard edges).
ctx.drawRadialGradient(
    gradient([(0.0, rgb(0xffffff, 0.055)), (1.0, rgb(0xffffff, 0.0))]),
    startCenter: CGPoint(x: 512, y: 900), startRadius: 0,
    endCenter: CGPoint(x: 512, y: 900), endRadius: 500,
    options: [])

// Bottom vignette for grounding.
ctx.drawLinearGradient(
    gradient([(0.0, rgb(0x000000, 0.0)), (0.72, rgb(0x000000, 0.0)), (1.0, rgb(0x000000, 0.50))]),
    start: CGPoint(x: 512, y: 512), end: CGPoint(x: 512, y: 100), options: [])

// Inner rim light: bright at top, fading around the sides.
ctx.saveGState()
ctx.addPath(squircle(center: center, a: 409.5))
ctx.setLineWidth(5)
ctx.replacePathWithStrokedPath()
ctx.clip()
ctx.drawLinearGradient(
    gradient([(0.0, rgb(0xffffff, 0.34)), (0.35, rgb(0xffffff, 0.08)), (0.7, rgb(0xffffff, 0.02)), (1.0, rgb(0xffffff, 0.05))]),
    start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])
ctx.restoreGState()

// MARK: - Wireless arcs (drawn first, glow into background)
let arcCenter = CGPoint(x: 488, y: 532)
let arcs: [(CGFloat, CGFloat, CGColor)] = [
    (80, 36, rgb(0xe9ff8c, 0.98)),
    (146, 36, rgb(0xc4ff4c, 0.90)),
    (212, 34, rgb(0x96ee2e, 0.68)),
]
ctx.saveGState()
ctx.setLineCap(.round)
ctx.setShadow(offset: .zero, blur: 18, color: rgb(0xb4ff3c, 0.40))
for (radius, width, color) in arcs {
    ctx.addArc(center: arcCenter, radius: radius,
               startAngle: 38 * .pi / 180, endAngle: 142 * .pi / 180, clockwise: false)
    ctx.setLineWidth(width)
    ctx.setStrokeColor(color)
    ctx.strokePath()
}
ctx.restoreGState()

// MARK: - Battery glyph
let bodyRect = CGRect(x: 252, y: 296, width: 450, height: 232)
let nubRadius: CGFloat = 78
let body = roundedRect(bodyRect, nubRadius)
let nub = roundedRect(CGRect(x: 690, y: 368, width: 58, height: 88), 28)

let glyph = CGMutablePath()
glyph.addPath(body)
glyph.addPath(nub)

let glyphBounds = CGRect(x: 252, y: 296, width: 496, height: 232)

// Lime glow around the battery.
ctx.saveGState()
ctx.setShadow(offset: .zero, blur: 40, color: rgb(0xa6ff30, 0.42))
ctx.addPath(glyph)
ctx.setFillColor(rgb(0xb9ff3b))
ctx.fillPath()
ctx.restoreGState()

// Battery fill: luminous lime gradient, top-lit.
ctx.saveGState()
ctx.addPath(glyph)
ctx.clip()
ctx.drawLinearGradient(
    gradient([(0.0, rgb(0xf0ff96)), (0.22, rgb(0xd2ff58)), (0.50, rgb(0xa2f032)), (0.78, rgb(0x6bd81c)), (1.0, rgb(0x3fae10))]),
    start: CGPoint(x: 470, y: 528), end: CGPoint(x: 470, y: 296), options: [])

// Subtle horizontal sheen so the capsule feels cylindrical.
ctx.drawLinearGradient(
    gradient([(0.0, rgb(0xffffff, 0.0)), (0.45, rgb(0xffffff, 0.13)), (0.55, rgb(0xffffff, 0.09)), (1.0, rgb(0xffffff, 0.0))]),
    start: CGPoint(x: 252, y: 412), end: CGPoint(x: 748, y: 412), options: [])

// Top glass highlight.
let gloss = roundedRect(CGRect(x: 274, y: 424, width: 406, height: 82), 41)
ctx.saveGState()
ctx.addPath(gloss)
ctx.clip()
ctx.drawLinearGradient(
    gradient([(0.0, rgb(0xffffff, 0.40)), (1.0, rgb(0xffffff, 0.0))]),
    start: CGPoint(x: 470, y: 504), end: CGPoint(x: 470, y: 420), options: [])
ctx.restoreGState()

// Bottom inner shade for volume.
ctx.drawLinearGradient(
    gradient([(0.0, rgb(0x1d5c00, 0.0)), (1.0, rgb(0x1d5c00, 0.30))]),
    start: CGPoint(x: 470, y: 372), end: CGPoint(x: 470, y: 296), options: [])

// Cell grooves dividing the battery into four cells.
for k in 1...3 {
    let x = bodyRect.minX + bodyRect.width * CGFloat(k) / 4
    let groove = roundedRect(CGRect(x: x - 5, y: bodyRect.minY + 18, width: 10, height: bodyRect.height - 36), 5)
    ctx.addPath(groove)
    ctx.setFillColor(rgb(0x1f5a00, 0.20))
    ctx.fillPath()
}
ctx.restoreGState()

// Crisp rim light along the top of the battery.
ctx.saveGState()
ctx.addPath(glyph)
ctx.clip()
ctx.addPath(body)
ctx.setLineWidth(5)
ctx.setStrokeColor(rgb(0xffffff, 0.34))
ctx.strokePath()
ctx.restoreGState()

// Terminal nub gets a tiny polish cap so it reads as a separate terminal.
ctx.saveGState()
ctx.addPath(roundedRect(CGRect(x: 702, y: 386, width: 24, height: 52), 12))
ctx.setFillColor(rgb(0xffffff, 0.22))
ctx.fillPath()
ctx.restoreGState()

ctx.restoreGState() // end squircle clip

// MARK: - Export
guard let image = ctx.makeImage() else { fatalError("Could not render image") }
let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon/AppIcon-1024.png"
let url = URL(fileURLWithPath: out) as CFURL
guard let dest = CGImageDestinationCreateWithURL(url, UTType.png.identifier as CFString, 1, nil) else {
    fatalError("Could not create PNG destination at \(out)")
}
CGImageDestinationAddImage(dest, image, nil)
guard CGImageDestinationFinalize(dest) else { fatalError("Could not write PNG") }
print("Wrote \(out)")

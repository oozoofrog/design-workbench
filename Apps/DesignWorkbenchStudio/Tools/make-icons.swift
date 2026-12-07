#!/usr/bin/env swift
// Renders the universal Design Studio app icon variants for iOS/iPadOS and macOS.
// Run from anywhere: swift Apps/DesignWorkbenchStudio/Tools/make-icons.swift

import AppKit
import CoreGraphics
import Foundation
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

struct RGB {
    let r: CGFloat
    let g: CGFloat
    let b: CGFloat

    init(_ hex: UInt32) {
        r = CGFloat((hex >> 16) & 0xFF) / 255.0
        g = CGFloat((hex >> 8) & 0xFF) / 255.0
        b = CGFloat(hex & 0xFF) / 255.0
    }

    func cg(_ alpha: CGFloat = 1.0) -> CGColor {
        CGColor(colorSpace: sRGB, components: [r, g, b, alpha])!
    }
}

enum Variant {
    case light
    case dark
    case tinted
}

struct Palette {
    let boardTop: RGB
    let boardBottom: RGB
    let keyLight: RGB
    let keyLightAlpha: CGFloat
    let gridColor: RGB
    let gridAlpha: CGFloat
    let backCardTop: RGB
    let backCardBottom: RGB
    let backPill: RGB
    let backPillAlpha: CGFloat
    let frontCardTop: RGB
    let frontCardBottom: RGB
    let frontCardRimAlpha: CGFloat
    let swatchTop: RGB
    let swatchBottom: RGB
    let inkPrimary: RGB
    let inkSecondary: RGB
    let chipAccent: RGB
    let chipSecondary: RGB
    let bezelTop: RGB
    let bezelBottom: RGB
    let dialFaceTop: RGB
    let dialFaceBottom: RGB
    let trackAlpha: CGFloat
    let activeArc: RGB
    let tickAlpha: CGFloat
    let knobTop: RGB
    let knobBottom: RGB
    let needle: RGB
    let bodyRimAlpha: CGFloat
}

func palette(for variant: Variant) -> Palette {
    switch variant {
    case .light:
        return Palette(
            boardTop: RGB(0x1D3561),
            boardBottom: RGB(0x0D182E),
            keyLight: RGB(0x3B6FD4),
            keyLightAlpha: 0.22,
            gridColor: RGB(0xFFFFFF),
            gridAlpha: 0.055,
            backCardTop: RGB(0xEAE1D3),
            backCardBottom: RGB(0xD2C4B0),
            backPill: RGB(0x7A8799),
            backPillAlpha: 0.50,
            frontCardTop: RGB(0xFFFDF9),
            frontCardBottom: RGB(0xEDF2FA),
            frontCardRimAlpha: 0.0,
            swatchTop: RGB(0xF26A3D),
            swatchBottom: RGB(0xD94824),
            inkPrimary: RGB(0x1E2D45),
            inkSecondary: RGB(0x8C9BB0),
            chipAccent: RGB(0x2458D3),
            chipSecondary: RGB(0xDCE4F0),
            bezelTop: RGB(0xFFFFFF),
            bezelBottom: RGB(0xDCE5F2),
            dialFaceTop: RGB(0x182844),
            dialFaceBottom: RGB(0x0C1424),
            trackAlpha: 0.16,
            activeArc: RGB(0xFF9F2E),
            tickAlpha: 0.40,
            knobTop: RGB(0x2A3F66),
            knobBottom: RGB(0x1A2945),
            needle: RGB(0xFFFFFF),
            bodyRimAlpha: 0.14
        )
    case .dark:
        return Palette(
            boardTop: RGB(0x141923),
            boardBottom: RGB(0x080B10),
            keyLight: RGB(0x264682),
            keyLightAlpha: 0.18,
            gridColor: RGB(0xFFFFFF),
            gridAlpha: 0.04,
            backCardTop: RGB(0x273042),
            backCardBottom: RGB(0x1C2331),
            backPill: RGB(0x63728A),
            backPillAlpha: 0.42,
            frontCardTop: RGB(0x344056),
            frontCardBottom: RGB(0x252E3F),
            frontCardRimAlpha: 0.14,
            swatchTop: RGB(0xF47146),
            swatchBottom: RGB(0xDC4E2A),
            inkPrimary: RGB(0xE2E8F0),
            inkSecondary: RGB(0x8596B0),
            chipAccent: RGB(0x5B8AF5),
            chipSecondary: RGB(0x3F4D66),
            bezelTop: RGB(0x4B5B75),
            bezelBottom: RGB(0x2E394B),
            dialFaceTop: RGB(0x161C28),
            dialFaceBottom: RGB(0x0B0E15),
            trackAlpha: 0.18,
            activeArc: RGB(0xFFA938),
            tickAlpha: 0.36,
            knobTop: RGB(0x2E3B52),
            knobBottom: RGB(0x1B2333),
            needle: RGB(0xFFFFFF),
            bodyRimAlpha: 0.10
        )
    case .tinted:
        // Strict neutral grayscale (R == G == B) for iOS tinted appearance luminance mapping.
        return Palette(
            boardTop: RGB(0x2E2E2E),
            boardBottom: RGB(0x121212),
            keyLight: RGB(0x545454),
            keyLightAlpha: 0.18,
            gridColor: RGB(0xFFFFFF),
            gridAlpha: 0.045,
            backCardTop: RGB(0x969696),
            backCardBottom: RGB(0x747474),
            backPill: RGB(0x4E4E4E),
            backPillAlpha: 0.55,
            frontCardTop: RGB(0xECECEC),
            frontCardBottom: RGB(0xCECECE),
            frontCardRimAlpha: 0.0,
            swatchTop: RGB(0x343434),
            swatchBottom: RGB(0x222222),
            inkPrimary: RGB(0x3A3A3A),
            inkSecondary: RGB(0x7A7A7A),
            chipAccent: RGB(0x4E4E4E),
            chipSecondary: RGB(0xA0A0A0),
            bezelTop: RGB(0xF2F2F2),
            bezelBottom: RGB(0xBDBDBD),
            dialFaceTop: RGB(0x202020),
            dialFaceBottom: RGB(0x101010),
            trackAlpha: 0.22,
            activeArc: RGB(0xFFFFFF),
            tickAlpha: 0.45,
            knobTop: RGB(0x464646),
            knobBottom: RGB(0x242424),
            needle: RGB(0xFFFFFF),
            bodyRimAlpha: 0.12
        )
    }
}

func makeGradient(_ top: RGB, _ bottom: RGB, alphaTop: CGFloat = 1.0, alphaBottom: CGFloat = 1.0) -> CGGradient {
    CGGradient(
        colorsSpace: sRGB,
        colors: [top.cg(alphaTop), bottom.cg(alphaBottom)] as CFArray,
        locations: [0.0, 1.0]
    )!
}

func continuousRoundedRect(_ rect: CGRect, radius: CGFloat) -> CGPath {
    RoundedRectangle(cornerRadius: radius, style: .continuous)
        .path(in: rect)
        .cgPath
}

func fillVertical(_ ctx: CGContext, path: CGPath, top: RGB, bottom: RGB) {
    let box = path.boundingBox
    ctx.saveGState()
    ctx.addPath(path)
    ctx.clip()
    ctx.drawLinearGradient(
        makeGradient(top, bottom),
        start: CGPoint(x: box.midX, y: box.maxY),
        end: CGPoint(x: box.midX, y: box.minY),
        options: []
    )
    ctx.restoreGState()
}

func setShadow(_ ctx: CGContext, scale: CGFloat, dy: CGFloat, blur: CGFloat, alpha: CGFloat) {
    ctx.setShadow(
        offset: CGSize(width: 0, height: dy * scale),
        blur: blur * scale,
        color: RGB(0x000000).cg(alpha)
    )
}

func drawIcon(_ ctx: CGContext, pixels: Int, variant: Variant, fullBleed: Bool) {
    let p = palette(for: variant)
    let scale = CGFloat(pixels) / (fullBleed ? 824.0 : 1024.0)
    let small = pixels < 64
    ctx.scaleBy(x: scale, y: scale)

    let bodyRect = CGRect(x: 100, y: 100, width: 824, height: 824)
    let bodyShape: CGPath
    if fullBleed {
        ctx.translateBy(x: -100, y: -100)
        bodyShape = CGPath(rect: bodyRect, transform: nil)
    } else {
        bodyShape = continuousRoundedRect(bodyRect, radius: 185.4)
        ctx.saveGState()
        setShadow(ctx, scale: scale, dy: -12, blur: 28, alpha: 0.34)
        ctx.addPath(bodyShape)
        ctx.setFillColor(p.boardBottom.cg())
        ctx.fillPath()
        ctx.restoreGState()
    }

    // Clipped drafting board interior.
    ctx.saveGState()
    ctx.addPath(bodyShape)
    ctx.clip()

    ctx.drawLinearGradient(
        makeGradient(p.boardTop, p.boardBottom),
        start: CGPoint(x: bodyRect.midX, y: bodyRect.maxY),
        end: CGPoint(x: bodyRect.midX, y: bodyRect.minY),
        options: []
    )

    // Upper-left radial studio key-light.
    let keyGradient = makeGradient(p.keyLight, p.keyLight, alphaTop: p.keyLightAlpha, alphaBottom: 0.0)
    ctx.drawRadialGradient(
        keyGradient,
        startCenter: CGPoint(x: 350, y: 730),
        startRadius: 0,
        endCenter: CGPoint(x: 350, y: 730),
        endRadius: 460,
        options: [.drawsAfterEndLocation]
    )

    // Subtle architectural grid lines (dropped under 64px to stay clean).
    if !small {
        ctx.setStrokeColor(p.gridColor.cg(p.gridAlpha))
        ctx.setLineWidth(3.5)
        for offset in stride(from: 103.0, to: 824.0, by: 103.0) {
            let x = bodyRect.minX + offset
            let y = bodyRect.minY + offset
            ctx.move(to: CGPoint(x: x, y: bodyRect.minY))
            ctx.addLine(to: CGPoint(x: x, y: bodyRect.maxY))
            ctx.move(to: CGPoint(x: bodyRect.minX, y: y))
            ctx.addLine(to: CGPoint(x: bodyRect.maxX, y: y))
        }
        ctx.strokePath()
    }

    // Back card ("Proposal A"), tilted counter-clockwise behind the hero card.
    ctx.saveGState()
    ctx.translateBy(x: 436, y: 560)
    ctx.rotate(by: 11.0 * .pi / 180.0)
    let backCardRect = CGRect(x: -193, y: -228, width: 386, height: 456)
    let backCardPath = continuousRoundedRect(backCardRect, radius: small ? 48 : 40)
    ctx.saveGState()
    setShadow(ctx, scale: scale, dy: -12, blur: 26, alpha: 0.30)
    ctx.addPath(backCardPath)
    ctx.setFillColor(p.backCardBottom.cg())
    ctx.fillPath()
    ctx.restoreGState()
    fillVertical(ctx, path: backCardPath, top: p.backCardTop, bottom: p.backCardBottom)
    if !small {
        let headerPill = continuousRoundedRect(
            CGRect(x: -145, y: 128, width: 196, height: 46),
            radius: 14
        )
        ctx.addPath(headerPill)
        ctx.setFillColor(p.backPill.cg(p.backPillAlpha))
        ctx.fillPath()
    }
    ctx.restoreGState()

    // Front hero card ("Proposal B").
    ctx.saveGState()
    ctx.translateBy(x: 504, y: 536)
    ctx.rotate(by: -3.5 * .pi / 180.0)
    let frontCardRect = CGRect(x: -208, y: -242, width: 416, height: 484)
    let frontCardPath = continuousRoundedRect(frontCardRect, radius: small ? 50 : 42)
    ctx.saveGState()
    setShadow(ctx, scale: scale, dy: -16, blur: 34, alpha: 0.36)
    ctx.addPath(frontCardPath)
    ctx.setFillColor(p.frontCardBottom.cg())
    ctx.fillPath()
    ctx.restoreGState()
    fillVertical(ctx, path: frontCardPath, top: p.frontCardTop, bottom: p.frontCardBottom)
    if p.frontCardRimAlpha > 0 {
        ctx.addPath(frontCardPath)
        ctx.setStrokeColor(RGB(0xFFFFFF).cg(p.frontCardRimAlpha))
        ctx.setLineWidth(3.0)
        ctx.strokePath()
    }

    // Top swatch block inside hero card.
    let swatchRect = small
        ? CGRect(x: -158, y: 24, width: 316, height: 164)
        : CGRect(x: -162, y: 58, width: 324, height: 136)
    let swatchPath = continuousRoundedRect(swatchRect, radius: small ? 30 : 24)
    fillVertical(ctx, path: swatchPath, top: p.swatchTop, bottom: p.swatchBottom)

    if small {
        let bar = continuousRoundedRect(
            CGRect(x: -158, y: -88, width: 196, height: 52),
            radius: 18
        )
        ctx.addPath(bar)
        ctx.setFillColor(p.inkPrimary.cg())
        ctx.fillPath()
    } else {
        let line1 = continuousRoundedRect(
            CGRect(x: -162, y: -6, width: 220, height: 30),
            radius: 10
        )
        ctx.addPath(line1)
        ctx.setFillColor(p.inkPrimary.cg())
        ctx.fillPath()

        let line2 = continuousRoundedRect(
            CGRect(x: -162, y: -54, width: 156, height: 22),
            radius: 8
        )
        ctx.addPath(line2)
        ctx.setFillColor(p.inkSecondary.cg())
        ctx.fillPath()

        let chip1 = continuousRoundedRect(
            CGRect(x: -162, y: -152, width: 92, height: 64),
            radius: 16
        )
        ctx.addPath(chip1)
        ctx.setFillColor(p.chipAccent.cg())
        ctx.fillPath()

        let chip2 = continuousRoundedRect(
            CGRect(x: -54, y: -152, width: 92, height: 64),
            radius: 16
        )
        ctx.addPath(chip2)
        ctx.setFillColor(p.chipSecondary.cg())
        ctx.fillPath()
    }
    ctx.restoreGState()

    // Foreground tactile Studio rotary dial gauge badge.
    let dialCenter = CGPoint(x: 696, y: 334)
    let outerR: CGFloat = small ? 158 : 146
    let outerRect = CGRect(
        x: dialCenter.x - outerR,
        y: dialCenter.y - outerR,
        width: outerR * 2,
        height: outerR * 2
    )
    let outerPath = CGPath(ellipseIn: outerRect, transform: nil)
    ctx.saveGState()
    setShadow(ctx, scale: scale, dy: -12, blur: 28, alpha: 0.38)
    ctx.addPath(outerPath)
    ctx.setFillColor(p.bezelBottom.cg())
    ctx.fillPath()
    ctx.restoreGState()
    fillVertical(ctx, path: outerPath, top: p.bezelTop, bottom: p.bezelBottom)

    let innerR = outerR - (small ? 22 : 16)
    let innerRect = CGRect(
        x: dialCenter.x - innerR,
        y: dialCenter.y - innerR,
        width: innerR * 2,
        height: innerR * 2
    )
    let innerPath = CGPath(ellipseIn: innerRect, transform: nil)
    fillVertical(ctx, path: innerPath, top: p.dialFaceTop, bottom: p.dialFaceBottom)

    // 270-degree gauge track (225 deg bottom-left clockwise across top to -45 deg bottom-right).
    let arcR = innerR * 0.67
    let trackWidth: CGFloat = small ? 26 : 20
    let startAngle: CGFloat = 5.0 * .pi / 4.0
    let endAngle: CGFloat = -.pi / 4.0
    let valueAngle: CGFloat = 35.0 * .pi / 180.0

    ctx.setLineCap(.round)
    ctx.setLineWidth(trackWidth)
    ctx.setStrokeColor(RGB(0xFFFFFF).cg(p.trackAlpha))
    ctx.addArc(
        center: dialCenter,
        radius: arcR,
        startAngle: startAngle,
        endAngle: endAngle,
        clockwise: true
    )
    ctx.strokePath()

    ctx.setStrokeColor(p.activeArc.cg())
    ctx.addArc(
        center: dialCenter,
        radius: arcR,
        startAngle: startAngle,
        endAngle: valueAngle,
        clockwise: true
    )
    ctx.strokePath()

    if !small {
        ctx.setStrokeColor(RGB(0xFFFFFF).cg(p.tickAlpha))
        ctx.setLineWidth(5.5)
        let tickInner = arcR + 17
        let tickOuter = arcR + 27
        let tickAnglesDeg: [CGFloat] = [225, 157.5, 90, 22.5, -45]
        for deg in tickAnglesDeg {
            let rad = deg * .pi / 180.0
            let dx = cos(rad)
            let dy = sin(rad)
            ctx.move(to: CGPoint(x: dialCenter.x + dx * tickInner, y: dialCenter.y + dy * tickInner))
            ctx.addLine(to: CGPoint(x: dialCenter.x + dx * tickOuter, y: dialCenter.y + dy * tickOuter))
        }
        ctx.strokePath()
    }

    // Center machined cap + pointer needle.
    let needleLen = arcR * 0.78
    ctx.setStrokeColor(p.needle.cg())
    ctx.setLineWidth(small ? 20 : 14)
    ctx.setLineCap(.round)
    ctx.move(to: dialCenter)
    ctx.addLine(
        to: CGPoint(
            x: dialCenter.x + cos(valueAngle) * needleLen,
            y: dialCenter.y + sin(valueAngle) * needleLen
        )
    )
    ctx.strokePath()

    let knobR = innerR * 0.28
    let knobRect = CGRect(
        x: dialCenter.x - knobR,
        y: dialCenter.y - knobR,
        width: knobR * 2,
        height: knobR * 2
    )
    let knobPath = CGPath(ellipseIn: knobRect, transform: nil)
    fillVertical(ctx, path: knobPath, top: p.knobTop, bottom: p.knobBottom)

    ctx.setFillColor(p.needle.cg())
    let pipR = knobR * 0.36
    ctx.fillEllipse(
        in: CGRect(
            x: dialCenter.x - pipR,
            y: dialCenter.y - pipR,
            width: pipR * 2,
            height: pipR * 2
        )
    )

    if !fullBleed {
        ctx.addPath(bodyShape)
        ctx.setStrokeColor(RGB(0xFFFFFF).cg(p.bodyRimAlpha))
        ctx.setLineWidth(4.0)
        ctx.strokePath()
    }

    ctx.restoreGState()
}

func renderPNG(pixels: Int, to url: URL, variant: Variant, fullBleed: Bool) throws {
    // Strip alpha channel completely for iOS opaque icons; keep alpha on macOS rounded squircle.
    let alphaInfo: CGImageAlphaInfo = fullBleed ? .noneSkipLast : .premultipliedLast
    guard let ctx = CGContext(
        data: nil,
        width: pixels,
        height: pixels,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: sRGB,
        bitmapInfo: alphaInfo.rawValue
    ) else {
        throw NSError(domain: "make-icons", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed CGContext \(pixels)"])
    }

    ctx.interpolationQuality = .high
    ctx.setShouldAntialias(true)
    ctx.setAllowsAntialiasing(true)
    ctx.clear(CGRect(x: 0, y: 0, width: pixels, height: pixels))
    drawIcon(ctx, pixels: pixels, variant: variant, fullBleed: fullBleed)

    guard let image = ctx.makeImage(),
          let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
        throw NSError(domain: "make-icons", code: 2, userInfo: [NSLocalizedDescriptionKey: "Failed PNG destination \(url.path)"])
    }
    CGImageDestinationAddImage(dest, image, nil)
    guard CGImageDestinationFinalize(dest) else {
        throw NSError(domain: "make-icons", code: 3, userInfo: [NSLocalizedDescriptionKey: "Failed PNG write \(url.path)"])
    }
}

let scriptURL = URL(fileURLWithPath: #filePath)
let appDir = scriptURL.deletingLastPathComponent().deletingLastPathComponent()
let appIconDir = appDir
    .appendingPathComponent("DesignWorkbenchStudio")
    .appendingPathComponent("Assets.xcassets")
    .appendingPathComponent("AppIcon.appiconset")

guard FileManager.default.fileExists(atPath: appIconDir.path) else {
    FileHandle.standardError.write("Missing AppIcon.appiconset at \(appIconDir.path)\n".data(using: .utf8)!)
    exit(1)
}

try renderPNG(pixels: 1024, to: appIconDir.appendingPathComponent("icon_ios_1024.png"), variant: .light, fullBleed: true)
try renderPNG(pixels: 1024, to: appIconDir.appendingPathComponent("icon_ios_1024_dark.png"), variant: .dark, fullBleed: true)
try renderPNG(pixels: 1024, to: appIconDir.appendingPathComponent("icon_ios_1024_tinted.png"), variant: .tinted, fullBleed: true)

var macEntries: [String] = []
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let filename = "icon_\(size)x\(size)\(scale == 2 ? "@2x" : "").png"
        try renderPNG(pixels: size * scale, to: appIconDir.appendingPathComponent(filename), variant: .light, fullBleed: false)
        macEntries.append("""
            {
              "filename" : "\(filename)",
              "idiom" : "mac",
              "scale" : "\(scale)x",
              "size" : "\(size)x\(size)"
            }
        """)
    }
}

let contentsJSON = """
{
  "images" : [
    {
      "filename" : "icon_ios_1024.png",
      "idiom" : "universal",
      "platform" : "ios",
      "size" : "1024x1024"
    },
    {
      "appearances" : [
        {
          "appearance" : "luminosity",
          "value" : "dark"
        }
      ],
      "filename" : "icon_ios_1024_dark.png",
      "idiom" : "universal",
      "platform" : "ios",
      "size" : "1024x1024"
    },
    {
      "appearances" : [
        {
          "appearance" : "luminosity",
          "value" : "tinted"
        }
      ],
      "filename" : "icon_ios_1024_tinted.png",
      "idiom" : "universal",
      "platform" : "ios",
      "size" : "1024x1024"
    },
\(macEntries.joined(separator: ",\n"))
  ],
  "info" : {
    "author" : "xcode",
    "version" : 1
  }
}
"""

try contentsJSON.write(to: appIconDir.appendingPathComponent("Contents.json"), atomically: true, encoding: .utf8)
print("Generated 3 iOS variants + \(macEntries.count) macOS icons in \(appIconDir.path)")

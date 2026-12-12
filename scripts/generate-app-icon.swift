#!/usr/bin/env swift
// Generates `Packaging/OpenSWSC/AppIcon.icns` using native macOS AppKit/CoreGraphics vector drawing
// and `/usr/bin/iconutil`. Zero external dependencies.
//
// Usage:
//   swift scripts/generate-app-icon.swift [--output Packaging/OpenSWSC/AppIcon.icns] [--preview <dir>]

import AppKit
import CoreGraphics
import Foundation

struct Options {
    var outputPath: String?
    var previewDir: String?
}

func parseArgs() -> Options {
    var options = Options()
    var index = 1
    let args = CommandLine.arguments
    while index < args.count {
        switch args[index] {
        case "--output":
            guard index + 1 < args.count else {
                fputs("error: --output requires a path\n", stderr)
                exit(64)
            }
            options.outputPath = args[index + 1]
            index += 2
        case "--preview":
            guard index + 1 < args.count else {
                fputs("error: --preview requires a directory\n", stderr)
                exit(64)
            }
            options.previewDir = args[index + 1]
            index += 2
        case "-h", "--help":
            print("Usage: swift scripts/generate-app-icon.swift [--output <AppIcon.icns>] [--preview <dir>]")
            exit(0)
        default:
            fputs("error: unknown argument '\(args[index])'\n", stderr)
            exit(64)
        }
    }
    return options
}

/// Draws the OpenSWSC app icon inside a unit-normalized 1024x1024 coordinate space (y-up).
///
/// Visual design:
/// - macOS squircle tile (824x824 centered) in deep SideWinder gunmetal graphite.
/// - Sculpted left-hand Microsoft SideWinder Strategic Commander silhouette (floating puck dome,
///   curved thumb-Shift wing on the right, subtle lower palm base).
/// - Six warm amber LED action buttons (`Button 1...6`, verified hardware color) in the classic
///   two-row curved arc on the puck face.
/// - Red `REC` LED indicator on the upper-right chassis shoulder.
/// - Subtle 3-position profile switch indicator at the upper-left (omitted at <=32px for sharpness).
func drawAppIcon(in ctx: CGContext, pixelSize: Int) {
    let s = CGFloat(pixelSize) / 1024.0
    ctx.saveGState()
    ctx.scaleBy(x: s, y: s)
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    ctx.interpolationQuality = .high

    let colorSpace = CGColorSpaceCreateDeviceRGB()

    func rgba(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1.0) -> CGColor {
        CGColor(colorSpace: colorSpace, components: [r, g, b, a])!
    }

    let isSmall = pixelSize <= 32
    let isTiny = pixelSize <= 16

    // 1. Standard macOS squircle tile (824x824 centered at 512,512) with subtle drop shadow.
    let tileRect = CGRect(x: 100, y: 100, width: 824, height: 824)
    let tilePath = CGPath(roundedRect: tileRect, cornerWidth: 185, cornerHeight: 185, transform: nil)

    if !isTiny {
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 26, color: rgba(0, 0, 0, 0.42))
        ctx.addPath(tilePath)
        ctx.setFillColor(rgba(0.11, 0.125, 0.155, 1.0))
        ctx.fillPath()
        ctx.restoreGState()
    }

    // Clip to squircle interior.
    ctx.saveGState()
    ctx.addPath(tilePath)
    ctx.clip()

    // Background gunmetal gradient (top-lit dark slate to deep anodized graphite).
    let bgGradient = CGGradient(
        colorsSpace: colorSpace,
        colors: [
            rgba(0.245, 0.275, 0.325, 1.0),
            rgba(0.150, 0.172, 0.212, 1.0),
            rgba(0.098, 0.112, 0.142, 1.0),
        ] as CFArray,
        locations: [0.0, 0.52, 1.0]
    )!
    ctx.drawLinearGradient(
        bgGradient,
        start: CGPoint(x: 512, y: 924),
        end: CGPoint(x: 512, y: 100),
        options: []
    )

    // Subtle warm ambient reflection from the amber button LEDs.
    let amberAmbient = CGGradient(
        colorsSpace: colorSpace,
        colors: [
            rgba(1.0, 0.62, 0.06, 0.22),
            rgba(1.0, 0.52, 0.02, 0.06),
            rgba(1.0, 0.50, 0.0, 0.0),
        ] as CFArray,
        locations: [0.0, 0.45, 1.0]
    )!
    ctx.drawRadialGradient(
        amberAmbient,
        startCenter: CGPoint(x: 470, y: 540),
        startRadius: 0,
        endCenter: CGPoint(x: 470, y: 540),
        endRadius: 390,
        options: [.drawsBeforeStartLocation]
    )

    // Subtle teal edge highlight on the left (echoes OpenSWSC's live-input teal accent).
    let tealAccent = CGGradient(
        colorsSpace: colorSpace,
        colors: [
            rgba(0.10, 0.72, 0.76, 0.14),
            rgba(0.10, 0.72, 0.76, 0.0),
        ] as CFArray,
        locations: [0.0, 1.0]
    )!
    ctx.drawRadialGradient(
        tealAccent,
        startCenter: CGPoint(x: 240, y: 780),
        startRadius: 0,
        endCenter: CGPoint(x: 240, y: 780),
        endRadius: 340,
        options: [.drawsBeforeStartLocation]
    )

    // 2. Strategic Commander base chassis (sculpted organic footprint: puck collar + right thumb wing).
    let basePath = CGMutablePath()
    basePath.move(to: CGPoint(x: 222, y: 420))
    // Left flank rising toward top-left shoulder
    basePath.addCurve(
        to: CGPoint(x: 430, y: 816),
        control1: CGPoint(x: 196, y: 635),
        control2: CGPoint(x: 280, y: 812)
    )
    // Top arch across top shoulder toward REC side
    basePath.addCurve(
        to: CGPoint(x: 710, y: 720),
        control1: CGPoint(x: 565, y: 820),
        control2: CGPoint(x: 668, y: 782)
    )
    // Right thumb-Shift wing bulge
    basePath.addCurve(
        to: CGPoint(x: 818, y: 445),
        control1: CGPoint(x: 775, y: 642),
        control2: CGPoint(x: 836, y: 552)
    )
    // Lower thumb sweep into wrist base
    basePath.addCurve(
        to: CGPoint(x: 648, y: 212),
        control1: CGPoint(x: 798, y: 325),
        control2: CGPoint(x: 736, y: 236)
    )
    // Palm / wrist-rest bottom curve
    basePath.addCurve(
        to: CGPoint(x: 298, y: 248),
        control1: CGPoint(x: 530, y: 180),
        control2: CGPoint(x: 382, y: 186)
    )
    // Close back up the lower-left curve
    basePath.addCurve(
        to: CGPoint(x: 222, y: 420),
        control1: CGPoint(x: 242, y: 292),
        control2: CGPoint(x: 232, y: 342)
    )
    basePath.closeSubpath()

    // Base chassis shadow and dark metallic body.
    ctx.saveGState()
    if !isTiny {
        ctx.setShadow(offset: CGSize(width: 0, height: -18), blur: 30, color: rgba(0, 0, 0, 0.55))
    }
    ctx.addPath(basePath)
    ctx.setFillColor(rgba(0.145, 0.162, 0.195, 1.0))
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(basePath)
    ctx.clip()
    let chassisGradient = CGGradient(
        colorsSpace: colorSpace,
        colors: [
            rgba(0.325, 0.355, 0.405, 1.0),
            rgba(0.205, 0.228, 0.268, 1.0),
            rgba(0.125, 0.140, 0.172, 1.0),
        ] as CFArray,
        locations: [0.0, 0.50, 1.0]
    )!
    ctx.drawLinearGradient(
        chassisGradient,
        start: CGPoint(x: 420, y: 825),
        end: CGPoint(x: 580, y: 195),
        options: []
    )
    ctx.restoreGState()

    // Crisp rim highlight on base silhouette.
    ctx.saveGState()
    ctx.addPath(basePath)
    ctx.setStrokeColor(rgba(0.75, 0.80, 0.88, isSmall ? 0.28 : 0.20))
    ctx.setLineWidth(isSmall ? 14 : 6)
    ctx.strokePath()
    ctx.restoreGState()

    // 3. Recessed floating-puck well / collar (conveys 3-axis X/Y/Rz floating puck).
    let wellCenter = CGPoint(x: 462, y: 518)
    let wellRadius: CGFloat = 222
    let wellRect = CGRect(
        x: wellCenter.x - wellRadius,
        y: wellCenter.y - wellRadius,
        width: wellRadius * 2,
        height: wellRadius * 2
    )
    ctx.saveGState()
    ctx.addEllipse(in: wellRect)
    ctx.setFillColor(rgba(0.068, 0.078, 0.098, 0.92))
    ctx.fillPath()
    if !isTiny {
        ctx.addEllipse(in: wellRect)
        ctx.setStrokeColor(rgba(0.16, 0.78, 0.82, isSmall ? 0.42 : 0.34))
        ctx.setLineWidth(isSmall ? 10 : 5)
        ctx.strokePath()
    }
    ctx.restoreGState()

    // 4. Floating puck dome (centered inside the collar, subtly elevated).
    let puckRadius: CGFloat = 194
    let puckRect = CGRect(
        x: wellCenter.x - puckRadius,
        y: wellCenter.y - puckRadius,
        width: puckRadius * 2,
        height: puckRadius * 2
    )

    ctx.saveGState()
    if !isTiny {
        ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 20, color: rgba(0, 0, 0, 0.60))
    }
    ctx.addEllipse(in: puckRect)
    ctx.setFillColor(rgba(0.24, 0.27, 0.32, 1.0))
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addEllipse(in: puckRect)
    ctx.clip()
    let puckGradient = CGGradient(
        colorsSpace: colorSpace,
        colors: [
            rgba(0.415, 0.452, 0.512, 1.0),
            rgba(0.265, 0.292, 0.342, 1.0),
            rgba(0.165, 0.185, 0.222, 1.0),
        ] as CFArray,
        locations: [0.0, 0.48, 1.0]
    )!
    ctx.drawRadialGradient(
        puckGradient,
        startCenter: CGPoint(x: wellCenter.x - 42, y: wellCenter.y + 84),
        startRadius: 0,
        endCenter: wellCenter,
        endRadius: puckRadius * 1.12,
        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
    )
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addEllipse(in: puckRect)
    ctx.setStrokeColor(rgba(0.84, 0.88, 0.94, isSmall ? 0.32 : 0.24))
    ctx.setLineWidth(isSmall ? 10 : 4.5)
    ctx.strokePath()
    ctx.restoreGState()

    // 5. Six signature warm amber LED action buttons in 2 curved rows (1-2-3 upper, 4-5-6 lower).
    // Coordinates are centered on the puck face with gentle ergonomic arc matching the Strategic Commander.
    let buttonPositions: [CGPoint] = [
        // Top row: Buttons 1, 2, 3
        CGPoint(x: 356, y: 572),
        CGPoint(x: 462, y: 594),
        CGPoint(x: 568, y: 572),
        // Bottom row: Buttons 4, 5, 6
        CGPoint(x: 364, y: 466),
        CGPoint(x: 462, y: 486),
        CGPoint(x: 560, y: 466),
    ]

    let keyW: CGFloat = isTiny ? 86 : (isSmall ? 82 : 76)
    let keyH: CGFloat = isTiny ? 62 : (isSmall ? 58 : 54)
    let keyR: CGFloat = isSmall ? 24 : 20

    for (idx, center) in buttonPositions.enumerated() {
        let tiltDegrees: CGFloat
        switch idx % 3 {
        case 0: tiltDegrees = 10
        case 2: tiltDegrees = -10
        default: tiltDegrees = 0
        }

        ctx.saveGState()
        ctx.translateBy(x: center.x, y: center.y)
        ctx.rotate(by: tiltDegrees * .pi / 180.0)

        // Warm amber glow halo behind each illuminated button.
        let halo = CGGradient(
            colorsSpace: colorSpace,
            colors: [
                rgba(1.0, 0.65, 0.08, isSmall ? 0.58 : 0.48),
                rgba(1.0, 0.55, 0.02, 0.0),
            ] as CFArray,
            locations: [0.0, 1.0]
        )!
        ctx.drawRadialGradient(
            halo,
            startCenter: .zero,
            startRadius: 0,
            endCenter: .zero,
            endRadius: isSmall ? 68 : 62,
            options: [.drawsBeforeStartLocation]
        )

        // Dark recessed button bezel (skip thin dark border at 16px so amber dots pop cleanly).
        let keyRect = CGRect(x: -keyW / 2, y: -keyH / 2, width: keyW, height: keyH)
        let keyPath = CGPath(roundedRect: keyRect, cornerWidth: keyR, cornerHeight: keyR, transform: nil)
        if !isTiny {
            let bezelRect = keyRect.insetBy(dx: -5, dy: -5)
            let bezelPath = CGPath(roundedRect: bezelRect, cornerWidth: keyR + 4, cornerHeight: keyR + 4, transform: nil)
            ctx.addPath(bezelPath)
            ctx.setFillColor(rgba(0.08, 0.09, 0.11, 0.85))
            ctx.fillPath()
        }

        // Illuminated amber LED lens fill (`VisualizerPalette.amberLED`: 1.0, 0.62, 0.04).
        ctx.saveGState()
        ctx.addPath(keyPath)
        ctx.clip()
        let amberGrad = CGGradient(
            colorsSpace: colorSpace,
            colors: [
                rgba(1.0, 0.86, 0.42, 1.0),
                rgba(1.0, 0.64, 0.06, 1.0),
                rgba(0.84, 0.42, 0.01, 1.0),
            ] as CFArray,
            locations: [0.0, 0.50, 1.0]
        )!
        ctx.drawLinearGradient(
            amberGrad,
            start: CGPoint(x: 0, y: keyH / 2),
            end: CGPoint(x: 0, y: -keyH / 2),
            options: []
        )
        ctx.restoreGState()

        if !isSmall {
            ctx.addPath(keyPath)
            ctx.setStrokeColor(rgba(1.0, 0.92, 0.65, 0.55))
            ctx.setLineWidth(2.5)
            ctx.strokePath()
        }

        ctx.restoreGState()
    }

    // 6. Three thumb Shift buttons along the right wing (distinctive Strategic Commander profile).
    let shiftSpecs: [(center: CGPoint, angle: CGFloat)] = [
        (CGPoint(x: 734, y: 556), -18),
        (CGPoint(x: 744, y: 458), -6),
        (CGPoint(x: 714, y: 362), 14),
    ]
    for spec in shiftSpecs {
        ctx.saveGState()
        ctx.translateBy(x: spec.center.x, y: spec.center.y)
        ctx.rotate(by: spec.angle * .pi / 180.0)
        let r = CGRect(x: -24, y: -34, width: 48, height: 68)
        let p = CGPath(roundedRect: r, cornerWidth: 18, cornerHeight: 18, transform: nil)
        ctx.addPath(p)
        ctx.setFillColor(rgba(0.32, 0.36, 0.42, 1.0))
        ctx.fillPath()
        ctx.addPath(p)
        ctx.setStrokeColor(rgba(0.75, 0.82, 0.90, isSmall ? 0.40 : 0.30))
        ctx.setLineWidth(isSmall ? 8 : 3.5)
        ctx.strokePath()
        ctx.restoreGState()
    }

    // 7. Red REC LED indicator on the upper-right shoulder (`VisualizerPalette.recLED`: 0.94, 0.16, 0.12).
    let recCenter = CGPoint(x: 668, y: 716)
    let recRadius: CGFloat = isTiny ? 38 : (isSmall ? 34 : 28)

    ctx.saveGState()
    let redGlow = CGGradient(
        colorsSpace: colorSpace,
        colors: [
            rgba(0.96, 0.18, 0.14, 0.62),
            rgba(0.96, 0.16, 0.12, 0.0),
        ] as CFArray,
        locations: [0.0, 1.0]
    )!
    ctx.drawRadialGradient(
        redGlow,
        startCenter: recCenter,
        startRadius: 0,
        endCenter: recCenter,
        endRadius: recRadius * 2.5,
        options: [.drawsBeforeStartLocation]
    )

    if !isTiny {
        let recBezel = CGRect(
            x: recCenter.x - recRadius - 6,
            y: recCenter.y - recRadius - 6,
            width: (recRadius + 6) * 2,
            height: (recRadius + 6) * 2
        )
        ctx.addEllipse(in: recBezel)
        ctx.setFillColor(rgba(0.08, 0.09, 0.11, 0.85))
        ctx.fillPath()
    }

    let recRect = CGRect(
        x: recCenter.x - recRadius,
        y: recCenter.y - recRadius,
        width: recRadius * 2,
        height: recRadius * 2
    )
    ctx.saveGState()
    ctx.addEllipse(in: recRect)
    ctx.clip()
    let redGrad = CGGradient(
        colorsSpace: colorSpace,
        colors: [
            rgba(1.0, 0.48, 0.42, 1.0),
            rgba(0.94, 0.16, 0.12, 1.0),
            rgba(0.64, 0.06, 0.05, 1.0),
        ] as CFArray,
        locations: [0.0, 0.48, 1.0]
    )!
    ctx.drawRadialGradient(
        redGrad,
        startCenter: CGPoint(x: recCenter.x - 6, y: recCenter.y + 8),
        startRadius: 0,
        endCenter: recCenter,
        endRadius: recRadius,
        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
    )
    ctx.restoreGState()
    ctx.restoreGState()

    // 8. Subtle 3-position profile switch indicator at upper-left (64px+ only for crisp small sizes).
    if !isSmall {
        let pillRect = CGRect(x: 318, y: 750, width: 104, height: 34)
        let pillPath = CGPath(roundedRect: pillRect, cornerWidth: 17, cornerHeight: 17, transform: nil)
        ctx.saveGState()
        ctx.addPath(pillPath)
        ctx.setFillColor(rgba(0.08, 0.095, 0.12, 0.85))
        ctx.fillPath()
        ctx.addPath(pillPath)
        ctx.setStrokeColor(rgba(0.68, 0.74, 0.82, 0.25))
        ctx.setLineWidth(3)
        ctx.strokePath()

        // Active switch notch (position 1, teal accent) + positions 2 and 3.
        for i in 0..<3 {
            let dotCenter = CGPoint(x: 340 + CGFloat(i) * 30, y: 767)
            let dotR: CGFloat = i == 0 ? 9 : 6.5
            ctx.addEllipse(in: CGRect(x: dotCenter.x - dotR, y: dotCenter.y - dotR, width: dotR * 2, height: dotR * 2))
            ctx.setFillColor(i == 0 ? rgba(0.20, 0.82, 0.84, 0.95) : rgba(0.45, 0.50, 0.58, 0.55))
            ctx.fillPath()
        }
        ctx.restoreGState()
    }

    // Subtle specular glass border inside the squircle edge.
    ctx.addPath(tilePath)
    ctx.setStrokeColor(rgba(1.0, 1.0, 1.0, isSmall ? 0.22 : 0.16))
    ctx.setLineWidth(isSmall ? 16 : 6)
    ctx.strokePath()

    ctx.restoreGState() // End squircle clip.
    ctx.restoreGState() // End scale transform.
}

func renderPNG(pixelSize: Int, to url: URL) throws {
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
    guard let ctx = CGContext(
        data: nil,
        width: pixelSize,
        height: pixelSize,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: bitmapInfo
    ) else {
        throw NSError(domain: "generate-app-icon", code: 1, userInfo: [
            NSLocalizedDescriptionKey: "Could not allocate \(pixelSize)x\(pixelSize) CGContext.",
        ])
    }

    ctx.clear(CGRect(x: 0, y: 0, width: pixelSize, height: pixelSize))
    drawAppIcon(in: ctx, pixelSize: pixelSize)

    guard let cgImage = ctx.makeImage() else {
        throw NSError(domain: "generate-app-icon", code: 2, userInfo: [
            NSLocalizedDescriptionKey: "Could not create CGImage for \(pixelSize)x\(pixelSize).",
        ])
    }

    let rep = NSBitmapImageRep(cgImage: cgImage)
    rep.size = NSSize(width: pixelSize, height: pixelSize)
    guard let pngData = rep.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "generate-app-icon", code: 3, userInfo: [
            NSLocalizedDescriptionKey: "Could not encode PNG for \(pixelSize)x\(pixelSize).",
        ])
    }
    try pngData.write(to: url, options: .atomic)
}

func main() throws {
    let options = parseArgs()
    let scriptURL = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
    let repoRoot = scriptURL.deletingLastPathComponent().deletingLastPathComponent()
    let outputURL: URL
    if let outputPath = options.outputPath {
        outputURL = URL(fileURLWithPath: outputPath, relativeTo: URL(fileURLWithPath: FileManager.default.currentDirectoryPath))
            .standardizedFileURL
    } else {
        outputURL = repoRoot.appendingPathComponent("Packaging/OpenSWSC/AppIcon.icns")
    }

    let fm = FileManager.default
    let tempDir = fm.temporaryDirectory.appendingPathComponent("openswsc-icon-\(UUID().uuidString)")
    let iconsetURL = tempDir.appendingPathComponent("AppIcon.iconset")
    try fm.createDirectory(at: iconsetURL, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: tempDir) }

    let entries: [(name: String, pixels: Int)] = [
        ("icon_16x16.png", 16),
        ("icon_16x16@2x.png", 32),
        ("icon_32x32.png", 32),
        ("icon_32x32@2x.png", 64),
        ("icon_128x128.png", 128),
        ("icon_128x128@2x.png", 256),
        ("icon_256x256.png", 256),
        ("icon_256x256@2x.png", 512),
        ("icon_512x512.png", 512),
        ("icon_512x512@2x.png", 1024),
    ]

    for entry in entries {
        try renderPNG(pixelSize: entry.pixels, to: iconsetURL.appendingPathComponent(entry.name))
    }

    if let previewDir = options.previewDir {
        let previewURL = URL(fileURLWithPath: previewDir, relativeTo: URL(fileURLWithPath: fm.currentDirectoryPath))
            .standardizedFileURL
        try fm.createDirectory(at: previewURL, withIntermediateDirectories: true)
        try renderPNG(pixelSize: 1024, to: previewURL.appendingPathComponent("AppIcon-1024.png"))
        try renderPNG(pixelSize: 64, to: previewURL.appendingPathComponent("AppIcon-64.png"))
        try renderPNG(pixelSize: 32, to: previewURL.appendingPathComponent("AppIcon-32.png"))
    }

    try fm.createDirectory(at: outputURL.deletingLastPathComponent(), withIntermediateDirectories: true)

    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
    process.arguments = ["-c", "icns", iconsetURL.path, "-o", outputURL.path]
    try process.run()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else {
        fputs("error: iconutil failed with status \(process.terminationStatus)\n", stderr)
        exit(1)
    }

    print("Generated \(outputURL.path)")
}

do {
    try main()
} catch {
    fputs("error: \(error.localizedDescription)\n", stderr)
    exit(1)
}

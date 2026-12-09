#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation

guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: generate-icon.swift <output.iconset>\n", stderr)
    exit(1)
}

let outputDir = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)

let specs: [(name: String, pixels: Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024)
]

func renderIcon(pixels: Int) -> Data? {
    let size = CGFloat(pixels)
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pixels,
        pixelsHigh: pixels,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else {
        return nil
    }

    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }

    guard let context = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
    NSGraphicsContext.current = context
    let cg = context.cgContext
    cg.setAllowsAntialiasing(true)
    cg.setShouldAntialias(true)

    let inset = size * 0.08
    let cardRect = CGRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
    let cornerRadius = cardRect.width * 0.225
    let cardPath = CGPath(roundedRect: cardRect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)

    // Soft outer drop shadow + gradient background
    cg.saveGState()
    cg.addPath(cardPath)
    cg.clip()

    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let colors = [
        CGColor(red: 0.14, green: 0.52, blue: 0.99, alpha: 1.0),
        CGColor(red: 0.26, green: 0.25, blue: 0.88, alpha: 1.0)
    ] as CFArray
    if let gradient = CGGradient(colorsSpace: colorSpace, colors: colors, locations: [0.0, 1.0]) {
        cg.drawLinearGradient(
            gradient,
            start: CGPoint(x: cardRect.minX, y: cardRect.maxY),
            end: CGPoint(x: cardRect.maxX, y: cardRect.minY),
            options: []
        )
    }

    // Subtle glossy top highlight
    let highlightColors = [
        CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.22),
        CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.0)
    ] as CFArray
    if let highlight = CGGradient(colorsSpace: colorSpace, colors: highlightColors, locations: [0.0, 1.0]) {
        cg.drawLinearGradient(
            highlight,
            start: CGPoint(x: cardRect.midX, y: cardRect.maxY),
            end: CGPoint(x: cardRect.midX, y: cardRect.midY),
            options: []
        )
    }
    cg.restoreGState()

    // Subtle inner rim
    cg.saveGState()
    cg.addPath(cardPath)
    cg.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.24))
    cg.setLineWidth(max(1.0, size * 0.012))
    cg.strokePath()
    cg.restoreGState()

    // Viewfinder corner brackets
    let vfInset = size * 0.27
    let vfRect = CGRect(x: vfInset, y: vfInset, width: size - vfInset * 2, height: size - vfInset * 2)
    let arm = vfRect.width * 0.28
    let strokeWidth = max(1.5, size * 0.055)

    cg.saveGState()
    cg.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.96))
    cg.setLineWidth(strokeWidth)
    cg.setLineCap(.round)
    cg.setLineJoin(.round)

    let brackets = CGMutablePath()
    // Top-left
    brackets.move(to: CGPoint(x: vfRect.minX, y: vfRect.maxY - arm))
    brackets.addLine(to: CGPoint(x: vfRect.minX, y: vfRect.maxY))
    brackets.addLine(to: CGPoint(x: vfRect.minX + arm, y: vfRect.maxY))
    // Top-right
    brackets.move(to: CGPoint(x: vfRect.maxX - arm, y: vfRect.maxY))
    brackets.addLine(to: CGPoint(x: vfRect.maxX, y: vfRect.maxY))
    brackets.addLine(to: CGPoint(x: vfRect.maxX, y: vfRect.maxY - arm))
    // Bottom-left
    brackets.move(to: CGPoint(x: vfRect.minX, y: vfRect.minY + arm))
    brackets.addLine(to: CGPoint(x: vfRect.minX, y: vfRect.minY))
    brackets.addLine(to: CGPoint(x: vfRect.minX + arm, y: vfRect.minY))
    // Bottom-right
    brackets.move(to: CGPoint(x: vfRect.maxX - arm, y: vfRect.minY))
    brackets.addLine(to: CGPoint(x: vfRect.maxX, y: vfRect.minY))
    brackets.addLine(to: CGPoint(x: vfRect.maxX, y: vfRect.minY + arm))

    cg.addPath(brackets)
    cg.strokePath()

    // Center crosshair / capture dot
    let dotRadius = size * 0.075
    let dotRect = CGRect(
        x: size / 2.0 - dotRadius,
        y: size / 2.0 - dotRadius,
        width: dotRadius * 2.0,
        height: dotRadius * 2.0
    )
    cg.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.95))
    cg.fillEllipse(in: dotRect)
    cg.restoreGState()

    return rep.representation(using: .png, properties: [:])
}

for spec in specs {
    guard let pngData = renderIcon(pixels: spec.pixels) else {
        fputs("Failed to render \(spec.name)\n", stderr)
        exit(1)
    }
    let fileURL = outputDir.appendingPathComponent(spec.name)
    try pngData.write(to: fileURL)
}

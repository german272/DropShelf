#!/usr/bin/env swift
// Usage: swift scripts/make-icon.swift <output.icns>
import AppKit
import Foundation

guard CommandLine.arguments.count >= 2 else {
    FileHandle.standardError.write(Data("usage: make-icon.swift <output.icns>\n".utf8))
    exit(2)
}
let outPath = CommandLine.arguments[1]

func fail(_ msg: String) -> Never {
    FileHandle.standardError.write(Data("make-icon: \(msg)\n".utf8))
    exit(1)
}

/// Renders the icon at an exact pixel size.
func render(pixels: Int) -> Data {
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    ), let ctx = NSGraphicsContext(bitmapImageRep: rep) else { fail("cannot create bitmap context") }
    rep.size = NSSize(width: pixels, height: pixels)

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = ctx
    ctx.imageInterpolation = .high

    let s = CGFloat(pixels)
    let inset = s * 0.10
    let rect = NSRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
    let radius = rect.width * 0.225
    let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)

    // Soft drop shadow under the squircle.
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.30)
    shadow.shadowOffset = NSSize(width: 0, height: -s * 0.012)
    shadow.shadowBlurRadius = s * 0.025
    shadow.set()
    NSColor.black.setFill()
    path.fill()
    NSGraphicsContext.restoreGraphicsState()

    // Same indigo -> violet gradient as VolumeMixer and WindowSwitcher.
    let gradient = NSGradient(
        starting: NSColor(red: 0.36, green: 0.40, blue: 0.98, alpha: 1),
        ending: NSColor(red: 0.55, green: 0.30, blue: 0.95, alpha: 1)
    )!
    gradient.draw(in: path, angle: -90)

    // White SF Symbol, centered at ~55% of the icon.
    let target = s * 0.46
    let cfg = NSImage.SymbolConfiguration(pointSize: target, weight: .semibold)
    if let sym = NSImage(systemSymbolName: "tray.and.arrow.down.fill", accessibilityDescription: nil)?
        .withSymbolConfiguration(cfg) {
        let white = NSImage(size: sym.size, flipped: false) { r in
            sym.draw(in: r)
            NSColor.white.set()
            r.fill(using: .sourceAtop)
            return true
        }
        let sz = sym.size
        let scale = min(target / sz.width, target / sz.height)
        let w = sz.width * scale, h = sz.height * scale
        let dest = NSRect(x: (s - w) / 2, y: (s - h) / 2, width: w, height: h)
        white.draw(in: dest, from: .zero, operation: .sourceOver, fraction: 1)
    } else {
        fail("SF Symbol tray.and.arrow.down.fill unavailable")
    }

    NSGraphicsContext.restoreGraphicsState()
    guard let png = rep.representation(using: .png, properties: [:]) else { fail("PNG encode failed") }
    return png
}

let fm = FileManager.default
let iconset = fm.temporaryDirectory.appendingPathComponent("DropShelf-\(UUID().uuidString).iconset")
do {
    try fm.createDirectory(at: iconset, withIntermediateDirectories: true)
    for base in [16, 32, 128, 256, 512] {
        try render(pixels: base).write(to: iconset.appendingPathComponent("icon_\(base)x\(base).png"))
        try render(pixels: base * 2).write(to: iconset.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
    }
} catch {
    fail("writing iconset: \(error)")
}
defer { try? fm.removeItem(at: iconset) }

let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", iconset.path, "-o", outPath]
do { try p.run() } catch { fail("cannot run iconutil: \(error)") }
p.waitUntilExit()
if p.terminationStatus != 0 { fail("iconutil failed (\(p.terminationStatus))") }

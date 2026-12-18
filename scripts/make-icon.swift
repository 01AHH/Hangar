// Draws Hangar's app icon and writes Assets/AppIcon.icns.
// Run from the repo root: swift scripts/make-icon.swift
import AppKit

let accent = NSColor(red: 0.98, green: 0.58, blue: 0.27, alpha: 1)
let accentDeep = NSColor(red: 0.93, green: 0.40, blue: 0.16, alpha: 1)

func drawIcon(size s: CGFloat) -> NSBitmapImageRep {
    let px = Int(s)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let k = s / 1024

    // macOS icon grid: 824pt body inset 100pt, ~185pt corners.
    let body = NSRect(x: 100 * k, y: 100 * k, width: 824 * k, height: 824 * k)
    let tile = NSBezierPath(roundedRect: body, xRadius: 185 * k, yRadius: 185 * k)
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.35)
    shadow.shadowBlurRadius = 18 * k
    shadow.shadowOffset = NSSize(width: 0, height: -8 * k)
    shadow.set()
    NSColor(white: 0.1, alpha: 1).setFill()
    tile.fill()
    NSGraphicsContext.restoreGraphicsState()

    NSGraphicsContext.saveGraphicsState()
    tile.addClip()
    NSGradient(colors: [NSColor(red: 0.17, green: 0.17, blue: 0.19, alpha: 1),
                        NSColor(red: 0.07, green: 0.07, blue: 0.08, alpha: 1)])!.draw(in: body, angle: -90)
    // Warm glow from below, as in Settings.
    NSGradient(colors: [accent.withAlphaComponent(0.30), accent.withAlphaComponent(0)])!
        .draw(fromCenter: NSPoint(x: 512 * k, y: 150 * k), radius: 0,
              toCenter: NSPoint(x: 512 * k, y: 150 * k), radius: 520 * k, options: [])

    // The hangar: an arch with an open door.
    let floorY = 270 * k, left = 250 * k, right = 700 * k, peak = 690 * k
    let midX = (left + right) / 2
    let arch = NSBezierPath()
    arch.move(to: NSPoint(x: left, y: floorY))
    arch.line(to: NSPoint(x: left, y: 470 * k))
    arch.curve(to: NSPoint(x: midX, y: peak),
               controlPoint1: NSPoint(x: left, y: 610 * k), controlPoint2: NSPoint(x: midX - 140 * k, y: peak))
    arch.curve(to: NSPoint(x: right, y: 470 * k),
               controlPoint1: NSPoint(x: midX + 140 * k, y: peak), controlPoint2: NSPoint(x: right, y: 610 * k))
    arch.line(to: NSPoint(x: right, y: floorY))
    arch.close()
    NSGradient(colors: [accent, accentDeep])!.draw(in: arch, angle: -90)

    let door = NSBezierPath(roundedRect: NSRect(x: midX - 115 * k, y: floorY, width: 230 * k, height: 250 * k),
                            xRadius: 26 * k, yRadius: 26 * k)
    NSColor(white: 0.08, alpha: 1).setFill()
    door.fill()
    // Door panels.
    NSColor(white: 1, alpha: 0.10).setFill()
    for i in 1...3 {
        NSRect(x: midX - 115 * k, y: floorY + CGFloat(i) * 62 * k, width: 230 * k, height: 6 * k).fill()
    }

    // The wing: a black pill flush with the right edge, with app icons
    // and their status rings (orange = needs you, green = working).
    let pill = NSRect(x: 790 * k, y: 300 * k, width: 200 * k, height: 420 * k)
    NSColor.black.setFill()
    NSBezierPath(roundedRect: pill, xRadius: 60 * k, yRadius: 60 * k).fill()
    let cx = 852 * k
    let rings: [NSColor?] = [accent, NSColor(red: 0.30, green: 0.84, blue: 0.47, alpha: 1), nil]
    for (i, ring) in rings.enumerated() {
        let cy = pill.maxY - 85 * k - CGFloat(i) * 125 * k
        NSColor(white: 0.88, alpha: 1).setFill()
        NSBezierPath(ovalIn: NSRect(x: cx - 30 * k, y: cy - 30 * k, width: 60 * k, height: 60 * k)).fill()
        if let ring {
            ring.setStroke()
            let r = NSBezierPath(ovalIn: NSRect(x: cx - 44 * k, y: cy - 44 * k, width: 88 * k, height: 88 * k))
            r.lineWidth = 9 * k
            r.stroke()
        }
    }
    NSGraphicsContext.restoreGraphicsState()

    // Hairline edge.
    NSColor.white.withAlphaComponent(0.08).setStroke()
    tile.lineWidth = 2 * k
    tile.stroke()

    NSGraphicsContext.restoreGraphicsState()
    return rep
}

let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let iconset = FileManager.default.temporaryDirectory.appendingPathComponent("Hangar-\(UUID().uuidString).iconset")
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = scale == 1 ? "icon_\(base)x\(base).png" : "icon_\(base)x\(base)@2x.png"
        let data = drawIcon(size: CGFloat(base * scale)).representation(using: .png, properties: [:])!
        try data.write(to: iconset.appendingPathComponent(name))
    }
}
let assets = root.appendingPathComponent("Assets")
try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)
try drawIcon(size: 1024).representation(using: .png, properties: [:])!
    .write(to: assets.appendingPathComponent("AppIcon.png"))
let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", iconset.path, "-o", assets.appendingPathComponent("AppIcon.icns").path]
try p.run(); p.waitUntilExit()
try? FileManager.default.removeItem(at: iconset)
print(p.terminationStatus == 0 ? "Wrote Assets/AppIcon.icns" : "iconutil failed")

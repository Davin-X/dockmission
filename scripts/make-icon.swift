// Redraws assets/AppIcon.icns: swift scripts/make-icon.swift (run from the repo folder). Only after a design change.
import AppKit

func png(_ pixels: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    // drawn on Apple's 1024 grid, where the rounded square is 824 wide
    let scale = NSAffineTransform()
    scale.scale(by: CGFloat(pixels) / 1024)
    scale.concat()
    func color(_ hex: Int, _ alpha: CGFloat = 1) -> NSColor {
        NSColor(red: CGFloat(hex >> 16) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: alpha)
    }
    func rounded(_ rect: NSRect, _ radius: CGFloat) -> NSBezierPath { NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius) }
    func box(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, _ radius: CGFloat, _ fill: NSColor) {
        fill.setFill()
        rounded(NSRect(x: x, y: y, width: width, height: height), radius).fill()
    }
    func gradient(_ path: NSBezierPath, _ bottom: NSColor, _ top: NSColor) { NSGradient(starting: bottom, ending: top)!.draw(in: path, angle: 90) }
    func saved(_ draw: () -> Void) {
        NSGraphicsContext.saveGraphicsState()
        draw()
        NSGraphicsContext.restoreGraphicsState()
    }
    func shadowed(_ path: NSBezierPath, blur: CGFloat, drop: CGFloat, alpha: CGFloat) {
        saved {
            let shadow = NSShadow()
            shadow.shadowColor = NSColor(white: 0, alpha: alpha)
            // shadows ignore the transform, so they are scaled here
            shadow.shadowBlurRadius = blur * CGFloat(pixels) / 1024
            shadow.shadowOffset = NSSize(width: 0, height: -drop * CGFloat(pixels) / 1024)
            shadow.set()
            NSColor.black.setFill()
            path.fill()
        }
    }
    let body = rounded(NSRect(x: 100, y: 100, width: 824, height: 824), 185)
    shadowed(body, blur: 24, drop: 12, alpha: 0.3)
    gradient(body, color(0x12154a), color(0x2f72e8))
    saved {
        body.addClip()
        // soft light from above and a warm glow low down, like a macOS wallpaper
        NSGradient(starting: color(0x9ad8ff, 0.4), ending: color(0x9ad8ff, 0))!
            .draw(fromCenter: NSPoint(x: 330, y: 900), radius: 0, toCenter: NSPoint(x: 330, y: 900), radius: 560, options: [])
        NSGradient(starting: color(0xc56bff, 0.5), ending: color(0xc56bff, 0))!
            .draw(fromCenter: NSPoint(x: 860, y: 220), radius: 0, toCenter: NSPoint(x: 860, y: 220), radius: 520, options: [])
    }

    func window(x: CGFloat, y: CGFloat, tilt: CGFloat, width: CGFloat, height: CGFloat, dark: Bool, content: (NSRect) -> Void) {
        saved {
            let place = NSAffineTransform()
            place.translateX(by: x, yBy: y)
            place.rotate(byDegrees: tilt)
            place.concat()
            let frame = NSRect(x: -width / 2, y: -height / 2, width: width, height: height)
            let shape = rounded(frame, 34)
            shadowed(shape, blur: 56, drop: 24, alpha: 0.45)
            shape.addClip()
            gradient(shape, color(dark ? 0x1d2030 : 0xeef1f7), color(dark ? 0x2b2f45 : 0xffffff))
            let bar = NSRect(x: frame.minX, y: frame.maxY - 82, width: width, height: 82)
            gradient(NSBezierPath(rect: bar), color(dark ? 0x34384f : 0xdfe3ec), color(dark ? 0x454a66 : 0xf6f7fa))
            for (dot, hex) in [0xff5f57, 0xfebc2e, 0x28c840].enumerated() {
                box(frame.minX + 28 + CGFloat(dot) * 56, bar.midY - 20, 40, 40, 20, color(hex))
            }
            content(NSRect(x: frame.minX, y: frame.minY, width: width, height: height - 82))
        }
    }
    window(x: 292, y: 584, tilt: 10, width: 340, height: 310, dark: true) { area in
        for (line, length) in [150, 210, 130].enumerated() {
            box(area.minX + 30, area.maxY - 64 - CGFloat(line) * 62, CGFloat(length), 30, 15, color([0x6ee7a8, 0xaab8e0, 0x7cc4ff][line]))
        }
    }
    window(x: 732, y: 584, tilt: -10, width: 340, height: 310, dark: false) { area in
        // a photo: sky, sun and hills
        gradient(NSBezierPath(rect: area), color(0xffc88a), color(0x6fb6ff))
        box(area.maxX - 110, area.maxY - 100, 64, 64, 32, color(0xfff3c4))
        let hills = NSBezierPath()
        hills.move(to: NSPoint(x: area.minX, y: area.minY))
        hills.line(to: NSPoint(x: area.minX, y: area.minY + 60))
        hills.curve(to: NSPoint(x: area.maxX, y: area.minY + 110), controlPoint1: NSPoint(x: area.minX + 120, y: area.minY + 190),
                    controlPoint2: NSPoint(x: area.maxX - 130, y: area.minY - 10))
        hills.line(to: NSPoint(x: area.maxX, y: area.minY))
        hills.close()
        gradient(hills, color(0x1f7a68), color(0x3fae86))
    }
    window(x: 512, y: 604, tilt: 0, width: 470, height: 390, dark: false) { area in
        box(area.minX, area.minY, 132, area.height, 0, color(0xdbe2f3))
        box(area.minX + 22, area.maxY - 74, 90, 42, 14, color(0x2f6bff))
        box(area.minX + 22, area.maxY - 136, 90, 30, 14, color(0x9aa6c4))
        box(area.minX + 168, area.maxY - 76, 200, 40, 20, color(0x252b45))
        gradient(rounded(NSRect(x: area.minX + 168, y: area.minY + 34, width: 268, height: 170), 26), color(0x2f6bff), color(0x74b2ff))
    }

    // the glass Dock
    let dock = rounded(NSRect(x: 196, y: 164, width: 632, height: 204), 66)
    shadowed(dock, blur: 44, drop: 18, alpha: 0.35)
    gradient(dock, color(0x4a55a8), color(0x7d92de))
    gradient(dock, color(0xffffff, 0.08), color(0xffffff, 0.3))
    color(0xffffff, 0.55).setStroke()
    let rim = rounded(NSRect(x: 198, y: 166, width: 628, height: 200), 64)
    rim.lineWidth = 4
    rim.stroke()
    for (index, pair) in [(0xe8344e, 0xff8a65), (0xf08c00, 0xffd43b), (0x12a150, 0x63e6a0)].enumerated() {
        let tile = rounded(NSRect(x: 220 + CGFloat(index) * 204, y: 186, width: 176, height: 160), 46)
        shadowed(tile, blur: 18, drop: 8, alpha: 0.35)
        gradient(tile, color(pair.0), color(pair.1))
    }
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let files = FileManager.default
let set = files.temporaryDirectory.appending(path: "AppIcon.iconset")
try files.createDirectory(at: set, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    try png(size).write(to: set.appending(path: "icon_\(size)x\(size).png"))
    try png(size * 2).write(to: set.appending(path: "icon_\(size)x\(size)@2x.png"))
}
try files.createDirectory(atPath: "assets", withIntermediateDirectories: true)
let tool = Process()
tool.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
tool.arguments = ["-c", "icns", set.path, "-o", "assets/AppIcon.icns"]
try tool.run()
tool.waitUntilExit()
exit(tool.terminationStatus)

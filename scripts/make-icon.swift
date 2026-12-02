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
    let body = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 185, yRadius: 185)
    NSGradient(starting: NSColor(red: 0.09, green: 0.10, blue: 0.15, alpha: 1),
               ending: NSColor(red: 0.23, green: 0.26, blue: 0.36, alpha: 1))!.draw(in: body, angle: 90)
    // four windows in their seats, one of them chosen
    for (column, row) in [(0, 0), (1, 0), (0, 1), (1, 1)] {
        let seat = NSRect(x: 228 + column * 302, y: 254 + row * 282, width: 266, height: 234)
        let chosen = column == 0 && row == 1
        (chosen ? NSColor(red: 0x3f / 255, green: 0x6f / 255, blue: 0xe8 / 255, alpha: 1) : NSColor(white: 1, alpha: 0.22)).setFill()
        NSBezierPath(roundedRect: seat, xRadius: 38, yRadius: 38).fill()
        NSColor(white: 1, alpha: chosen ? 0.95 : 0.6).setFill()
        NSBezierPath(roundedRect: NSRect(x: seat.minX + 28, y: seat.maxY - 58, width: seat.width - 56, height: 26), xRadius: 13, yRadius: 13).fill()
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

// Draws the app icon. Usage: swift scripts/make-icon.swift Resources/AppIcon.icns
import AppKit

func color(_ hex: Int) -> CGColor {
    CGColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: 1)
}

func draw(_ px: Int) -> Data {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let c = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.scaleBy(x: CGFloat(px) / 1024, y: CGFloat(px) / 1024)
    c.addPath(CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerWidth: 185,
                     cornerHeight: 185, transform: nil))
    c.clip()
    c.setFillColor(color(0x1c0b3a))
    c.fill(CGRect(x: 0, y: 0, width: 1024, height: 1024))

    // Banded sunset.
    c.saveGState()
    c.addEllipse(in: CGRect(x: 232, y: 300, width: 560, height: 560))
    c.clip()
    for (hex, y, height) in [(0xffd23f, 700, 160), (0xff8a3d, 565, 119), (0xff4f6d, 450, 95), (0xc72bd6, 300, 130)] {
        c.setFillColor(color(hex))
        c.fill(CGRect(x: 232, y: y, width: 560, height: height))
    }
    c.restoreGState()

    // Three snapshots standing on a shelf.
    for (x, angle, hex) in [(235.0, 0.10, 0xff4f6d), (420.0, 0.0, 0xffd23f), (615.0, -0.12, 0xc72bd6)] {
        c.saveGState()
        c.translateBy(x: x + 87, y: 372)
        c.rotate(by: angle)
        c.setFillColor(color(0xfff7ea))
        c.fill(CGRect(x: -87, y: -100, width: 174, height: 232))
        c.setFillColor(color(hex))
        c.fill(CGRect(x: -68, y: -46, width: 136, height: 159))
        c.restoreGState()
    }
    c.setFillColor(color(0xfff7ea))
    c.fill(CGRect(x: 180, y: 246, width: 664, height: 30))

    let rep = NSBitmapImageRep(cgImage: c.makeImage()!)
    return rep.representation(using: .png, properties: [:])!
}

let output = URL(fileURLWithPath: CommandLine.arguments[1])
let set = FileManager.default.temporaryDirectory.appendingPathComponent("SnapShelf.iconset")
try? FileManager.default.removeItem(at: set)
try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    try draw(size).write(to: set.appendingPathComponent("icon_\(size)x\(size).png"))
    try draw(size * 2).write(to: set.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
}
let tool = Process()
tool.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
tool.arguments = ["-c", "icns", set.path, "-o", output.path]
try tool.run()
tool.waitUntilExit()
exit(tool.terminationStatus)

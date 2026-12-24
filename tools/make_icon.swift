// Draws the app icon: swift tools/make_icon.swift RecompStudio/Resources/Assets.xcassets/AppIcon.appiconset
import AppKit

let folder = URL(filePath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

func color(_ hex: Int) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
}

func draw(_ pixels: Int) throws -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let transform = NSAffineTransform()
    transform.scale(by: CGFloat(pixels) / 1024)
    transform.concat()

    let plate = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 185, yRadius: 185)
    NSGradient(starting: color(0x14323A), ending: color(0x1E5A5E))!.draw(in: plate, angle: 90)

    // A chip with pins, and an arrow that leaves it: machine code turned into source.
    color(0x8FD6C4).setFill()
    for offset in [0, 110, 220] {
        NSBezierPath(roundedRect: NSRect(x: 230, y: 385 + offset, width: 80, height: 34), xRadius: 12, yRadius: 12).fill()
    }
    NSBezierPath(roundedRect: NSRect(x: 295, y: 332, width: 300, height: 360), xRadius: 44, yRadius: 44).fill()
    color(0x14323A).setFill()
    NSBezierPath(roundedRect: NSRect(x: 345, y: 382, width: 200, height: 260), xRadius: 22, yRadius: 22).fill()

    color(0xFFB454).setStroke()
    let arrow = NSBezierPath()
    arrow.lineWidth = 48
    arrow.lineCapStyle = .round
    arrow.lineJoinStyle = .round
    arrow.move(to: NSPoint(x: 440, y: 512))
    arrow.line(to: NSPoint(x: 785, y: 512))
    arrow.move(to: NSPoint(x: 685, y: 612))
    arrow.line(to: NSPoint(x: 785, y: 512))
    arrow.line(to: NSPoint(x: 685, y: 412))
    arrow.stroke()
    return rep.representation(using: .png, properties: [:])!
}

var images: [[String: String]] = []
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = "icon_\(size)@\(scale)x.png"
        try draw(size * scale).write(to: folder.appending(path: name))
        images.append(["idiom": "mac", "size": "\(size)x\(size)", "scale": "\(scale)x", "filename": name])
    }
}
let contents: [String: Any] = ["images": images, "info": ["author": "xcode", "version": 1]]
try JSONSerialization.data(withJSONObject: contents, options: [.prettyPrinted, .sortedKeys]).write(to: folder.appending(path: "Contents.json"))

// Makes the smaller sizes of the app icon from its largest picture, icon_512@2x.png:
// swift tools/make_icon.swift RecompStudio/Resources/Assets.xcassets/AppIcon.appiconset
import AppKit

let folder = URL(filePath: CommandLine.arguments[1])
let master = NSBitmapImageRep(data: try Data(contentsOf: folder.appending(path: "icon_512@2x.png")))!

func color(_ hex: Int) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
}

/// The name cannot be read at 16 and 32 pixels, so these show only the X, larger. The shapes are those of the largest picture.
func drawSmall() {
    let transform = NSAffineTransform()
    transform.translateX(by: 0, yBy: 1024)
    transform.scaleX(by: 1, yBy: -1)
    transform.concat()
    let plate = NSBezierPath(roundedRect: NSRect(x: 64, y: 64, width: 896, height: 896), xRadius: 202, yRadius: 202)
    NSGradient(starting: color(0x23272A), ending: color(0x0B0D0E))!.draw(in: plate, angle: 90)
    let points: [(CGFloat, CGFloat)] = [(196, 196), (410, 196), (512, 300), (614, 196), (828, 196), (640, 327), (828, 458), (614, 458), (512, 354), (410, 458), (196, 458), (384, 327)]
    let shape = NSBezierPath()
    for (index, point) in points.enumerated() {
        let place = NSPoint(x: 512 + (point.0 - 512) * 1.12, y: 512 + (point.1 - 327) * 1.9)
        if index == 0 { shape.move(to: place) } else { shape.line(to: place) }
    }
    shape.close()
    NSGradient(starting: color(0x7DFF5A), ending: color(0x1FC93A))!.draw(in: shape, angle: 90)
}

func draw(_ pixels: Int) throws -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let context = NSGraphicsContext(bitmapImageRep: rep)!
    context.imageInterpolation = .high
    NSGraphicsContext.current = context
    let transform = NSAffineTransform()
    transform.scale(by: CGFloat(pixels) / 1024)
    transform.concat()
    if pixels <= 32 { drawSmall() } else { master.draw(in: NSRect(x: 0, y: 0, width: 1024, height: 1024)) }
    context.flushGraphics()
    return rep.representation(using: .png, properties: [:])!
}

for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] where size * scale < 1024 {
        try draw(size * scale).write(to: folder.appending(path: "icon_\(size)@\(scale)x.png"))
    }
}

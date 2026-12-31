import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// The name and pictures that a game carries for the menus of the Xbox 360. Nothing in it is kept outside the project of the person who owns the game.
public struct GameCard: Sendable, Equatable {
    /// Often shortened by the publisher, such as initials in place of words.
    public var title: String?
    /// 64 by 64 pixels.
    public var icon: Data?
    /// A larger picture that games from about 2009 on have. It is only read from an unpacked game.
    public var picture: Data?

    public init(title: String? = nil, icon: Data? = nil, picture: Data? = nil) {
        self.title = title
        self.icon = icon
        self.picture = picture
    }
}

/// Draws the picture for the PS5 library: what the game has, and on wish its name in large letters.
enum GameTile {
    static let side = 512

    static func hasPicture(_ card: GameCard?) -> Bool { image(card?.picture) != nil || image(card?.icon) != nil }

    /// Without a picture the name is always there, because the tile would be empty.
    static func draw(_ title: String, _ card: GameCard?, named: Bool) -> Data? {
        guard let context = canvas() else { return nil }
        let side = CGFloat(Self.side), whole = CGRect(x: 0, y: 0, width: side, height: side)
        context.setFillColor(CGColor(srgbRed: 0.06, green: 0.08, blue: 0.14, alpha: 1))
        context.fill(whole)
        var text = CGRect(x: 28, y: 28, width: side - 56, height: side - 56)
        if let picture = image(card?.picture) {
            fill(context, whole, with: picture)
            guard named else { return png(context) }
            shade(context, to: 300)
            text.size.height = 200
        } else if let icon = image(card?.icon) {
            guard named else {
                // Soft at this size, but it fills the tile like every other game's picture.
                fill(context, whole, with: icon)
                return png(context)
            }
            // Too small to fill the tile sharply, so only its colours are the background.
            fill(context, whole, with: blurred(icon) ?? icon)
            context.setFillColor(CGColor(srgbRed: 0.02, green: 0.03, blue: 0.06, alpha: 0.55))
            context.fill(whole)
            context.draw(icon, in: CGRect(x: (side - 224) / 2, y: 252, width: 224, height: 224))
            text.size.height = 196
        }
        write(title.replacingOccurrences(of: " - ", with: "\n"), in: text, context)
        return png(context)
    }

    static func canvas() -> CGContext? {
        let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        context?.interpolationQuality = .high
        return context
    }

    static func png(_ context: CGContext) -> Data? {
        let data = NSMutableData()
        guard let image = context.makeImage(), let writer = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(writer, image, nil)
        return CGImageDestinationFinalize(writer) ? data as Data : nil
    }

    /// Covers the area and cuts off what is too much, equally on both sides.
    static func fill(_ context: CGContext, _ area: CGRect, with image: CGImage) {
        let scale = max(area.width / CGFloat(image.width), area.height / CGFloat(image.height))
        let size = CGSize(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
        context.draw(image, in: CGRect(x: area.midX - size.width / 2, y: area.midY - size.height / 2, width: size.width, height: size.height))
    }

    private static func image(_ data: Data?) -> CGImage? {
        guard let data, let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    /// A few pixels, which become soft areas of colour when they are enlarged.
    private static func blurred(_ image: CGImage) -> CGImage? {
        let context = CGContext(data: nil, width: 5, height: 5, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        context?.interpolationQuality = .high
        context?.draw(image, in: CGRect(x: 0, y: 0, width: 5, height: 5))
        return context?.makeImage()
    }

    private static func shade(_ context: CGContext, to height: CGFloat) {
        let colors = [CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.9), CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0)] as CFArray
        guard let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors, locations: [0, 1]) else { return }
        context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: height), options: [])
    }

    /// The largest letters with which the whole name fits and no word is broken.
    private static func write(_ title: String, in area: CGRect, _ context: CGContext) {
        for size in stride(from: CGFloat(68), through: 14, by: -2) {
            let text = attributed(title, size)
            let words = title.split(whereSeparator: \.isWhitespace).map { CTLineGetTypographicBounds(CTLineCreateWithAttributedString(attributed(String($0), size)), nil, nil, nil) }
            let setter = CTFramesetterCreateWithAttributedString(text)
            var fitted = CFRange()
            let needed = CTFramesetterSuggestFrameSizeWithConstraints(setter, CFRange(), nil, CGSize(width: area.width, height: .greatestFiniteMagnitude), &fitted)
            guard size == 14 || ((words.max() ?? 0) <= area.width && needed.height <= area.height) else { continue }
            let height = min(area.height, ceil(needed.height) + 2)
            let place = CGRect(x: area.minX, y: area.midY - height / 2, width: area.width, height: height)
            context.setShadow(offset: CGSize(width: 0, height: -2), blur: 8, color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.9))
            CTFrameDraw(CTFramesetterCreateFrame(setter, CFRange(), CGPath(rect: place, transform: nil), nil), context)
            return
        }
    }

    private static func attributed(_ text: String, _ size: CGFloat) -> CFAttributedString {
        var centre = CTTextAlignment.center
        let style = withUnsafePointer(to: &centre) { value in
            var setting = CTParagraphStyleSetting(spec: .alignment, valueSize: MemoryLayout<CTTextAlignment>.size, value: value)
            return CTParagraphStyleCreate(&setting, 1)
        }
        let font = CTFontCreateUIFontForLanguage(.emphasizedSystem, size, nil) ?? CTFontCreateWithName("Helvetica-Bold" as CFString, size, nil)
        let values = [kCTFontAttributeName: font, kCTParagraphStyleAttributeName: style, kCTForegroundColorAttributeName: CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)] as [CFString: Any]
        return CFAttributedStringCreate(nil, text as CFString, values as CFDictionary)
    }
}

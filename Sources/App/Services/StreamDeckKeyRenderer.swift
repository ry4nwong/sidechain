import AppKit
import CoreText
import ImageIO
import SidechainControl

/// Draws a key face into the 72 × 72 JPEG a Stream Deck MK.2 key shows.
///
/// Only CoreGraphics, CoreText and ImageIO, and no shared state: every call may run on any
/// queue (the service draws on its upload queue, never on the main thread).
enum StreamDeckKeyRenderer {
    static let side = StreamDeckMK2.keyPixels
    static let jpegQuality = 0.9

    /// The JPEG for a key, already turned the way the device needs it. `pulseOn` is the phase of
    /// a pulsing border.
    static func jpeg(for face: StreamDeckKeyFace, pulseOn: Bool = true) -> [UInt8]? {
        image(for: face, pulseOn: pulseOn, forDevice: true).flatMap(jpeg(from:))
    }

    /// A black key.
    static let blankJPEG: [UInt8] = {
        let blank = StreamDeckKeyFace(title: "", background: [StreamDeckKeyFace.black])
        return jpeg(for: blank) ?? []
    }()

    static func jpeg(from image: CGImage) -> [UInt8]? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil) else { return nil }
        let options = [kCGImageDestinationLossyCompressionQuality: jpegQuality] as CFDictionary
        CGImageDestinationAddImage(destination, image, options)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return [UInt8](data as Data)
    }

    /// The key as a picture. `forDevice` turns it by half a turn (a flip on both axes), which is
    /// how the MK.2 expects it; without it the picture is upright, for previews and checks.
    static func image(for face: StreamDeckKeyFace, pulseOn: Bool = true, forDevice: Bool) -> CGImage? {
        guard let context = makeContext() else { return nil }
        let bounds = CGRect(x: 0, y: 0, width: side, height: side)
        drawBackground(face, in: bounds, context)
        drawBorder(face, pulseOn: pulseOn, in: bounds, context)
        drawText(face, in: bounds, context)
        drawMark(face, in: bounds, context)
        guard let upright = context.makeImage() else { return nil }
        guard forDevice, StreamDeckMK2.flipsImageHorizontally, StreamDeckMK2.flipsImageVertically else { return upright }
        // The finished picture is turned as a whole, pixel for pixel, so the device shows
        // exactly what the upright picture shows.
        guard let turned = makeContext() else { return nil }
        turned.interpolationQuality = .none
        turned.translateBy(x: bounds.width, y: bounds.height)
        turned.scaleBy(x: -1, y: -1)
        turned.draw(upright, in: bounds)
        return turned.makeImage()
    }

    private static func makeContext() -> CGContext? {
        CGContext(
            data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
    }

    // MARK: Parts

    private static let isPad: (StreamDeckKeyFace) -> Bool = { $0.background.count > 1 }

    private static func cgColor(_ c: StreamDeckColor, alpha: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: CGFloat(c.r), green: CGFloat(c.g), blue: CGFloat(c.b), alpha: alpha)
    }

    /// How strongly the key's own colours are drawn.
    private static func strength(_ face: StreamDeckKeyFace) -> Double {
        guard face.dim else { return 1 }
        return isPad(face) ? 0.45 : 0.62
    }

    private static func drawBackground(_ face: StreamDeckKeyFace, in bounds: CGRect, _ context: CGContext) {
        let k = strength(face)
        let colors = face.background.map { cgColor($0.scaled(k)) }
        context.setFillColor(colors.first ?? cgColor(StreamDeckKeyFace.black))
        context.fill(bounds)
        guard colors.count > 1,
            let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors as CFArray, locations: nil)
        else { return }
        // Top-left to bottom-right, as on the scene buttons on screen (y grows upwards here).
        context.drawLinearGradient(
            gradient, start: CGPoint(x: bounds.minX, y: bounds.maxY), end: CGPoint(x: bounds.maxX, y: bounds.minY),
            options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        // A light scrim, so white lettering holds on yellow and white scenes too.
        context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.22))
        context.fill(bounds)
    }

    private static func drawBorder(_ face: StreamDeckKeyFace, pulseOn: Bool, in bounds: CGRect, _ context: CGContext) {
        let color: StreamDeckColor
        switch face.border {
        case .none: return
        case .solid: color = StreamDeckKeyFace.white
        case .pulsing:
            guard pulseOn else { return }
            color = StreamDeckKeyFace.amber
        }
        let width: CGFloat = 5
        let rect = bounds.insetBy(dx: width / 2 + 1, dy: width / 2 + 1)
        context.setStrokeColor(cgColor(color))
        context.setLineWidth(width)
        context.addPath(CGPath(roundedRect: rect, cornerWidth: 9, cornerHeight: 9, transform: nil))
        context.strokePath()
    }

    private static func drawMark(_ face: StreamDeckKeyFace, in bounds: CGRect, _ context: CGContext) {
        guard let mark = face.mark else { return }
        let radius: CGFloat = 5
        let center = CGPoint(x: bounds.maxX - 11, y: bounds.maxY - 11)
        let circle = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
        switch mark {
        case .locked:
            context.setFillColor(cgColor(StreamDeckKeyFace.green))
            context.fillEllipse(in: circle)
        case .searching:
            context.setStrokeColor(cgColor(StreamDeckKeyFace.amber))
            context.setLineWidth(2.5)
            context.strokeEllipse(in: circle.insetBy(dx: 1.25, dy: 1.25))
        }
    }

    // MARK: Text

    /// One line of lettering, measured.
    private struct Line {
        var text: String
        var font: CTFont
        var width: CGFloat
        var capHeight: CGFloat
    }

    private static func measure(_ text: String, size: CGFloat, weight: NSFont.Weight) -> Line {
        let font = NSFont.systemFont(ofSize: size, weight: weight) as CTFont
        let attributed = NSAttributedString(string: text, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
        let width = CGFloat(CTLineGetTypographicBounds(CTLineCreateWithAttributedString(attributed), nil, nil, nil))
        return Line(text: text, font: font, width: width, capHeight: CTFontGetCapHeight(font))
    }

    /// The largest size from `maximum` down to `minimum` at which `text` fits `width`.
    private static func fitted(_ text: String, maximum: CGFloat, minimum: CGFloat, width: CGFloat, weight: NSFont.Weight) -> Line {
        var size = maximum
        var line = measure(text, size: size, weight: weight)
        while line.width > width, size > minimum {
            size = max(minimum, size - 0.5)
            line = measure(text, size: size, weight: weight)
        }
        return line
    }

    /// A long name of several words is set on two lines when that lets it be larger.
    private static func titleLines(_ title: String, hasSubtitle: Bool, width: CGFloat) -> [Line] {
        let maximum: CGFloat = hasSubtitle ? 19 : 21
        let single = fitted(title, maximum: maximum, minimum: 8.5, width: width, weight: .bold)
        let words = title.split(separator: " ").map(String.init)
        guard !hasSubtitle, words.count > 1, CTFontGetSize(single.font) < 14 else { return [single] }
        var best: [Line] = [single]
        var bestSize = CTFontGetSize(single.font)
        for split in 1..<words.count {
            let first = words[..<split].joined(separator: " ")
            let second = words[split...].joined(separator: " ")
            // Both lines at one size: the size at which the wider of the two still fits.
            let firstFit = fitted(first, maximum: 17, minimum: 8.5, width: width, weight: .bold)
            let secondFit = fitted(second, maximum: 17, minimum: 8.5, width: width, weight: .bold)
            let size = min(CTFontGetSize(firstFit.font), CTFontGetSize(secondFit.font))
            guard size > bestSize else { continue }
            bestSize = size
            best = [measure(first, size: size, weight: .bold), measure(second, size: size, weight: .bold)]
        }
        return best
    }

    private static func drawText(_ face: StreamDeckKeyFace, in bounds: CGRect, _ context: CGContext) {
        let title = face.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let subtitle = face.subtitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !title.isEmpty || !subtitle.isEmpty else { return }
        let width = bounds.width - (face.border == .none ? 8 : 16)
        var lines: [Line] = title.isEmpty ? [] : titleLines(title, hasSubtitle: !subtitle.isEmpty, width: width)
        if !subtitle.isEmpty { lines.append(fitted(subtitle, maximum: 12.5, minimum: 8, width: width, weight: .bold)) }

        let gap: CGFloat = 7
        let heights = lines.map(\.capHeight)
        let total = heights.reduce(0, +) + gap * CGFloat(max(0, lines.count - 1))
        // From the top line down; `baseline` is where the current line stands.
        var top = bounds.midY + total / 2
        let pad = isPad(face)
        let color = face.dim ? face.text.scaled(pad ? 0.82 : 0.78) : face.text
        for line in lines {
            let baseline = top - line.capHeight
            let x = bounds.midX - line.width / 2
            if pad {
                draw(
                    line, at: CGPoint(x: x, y: baseline), color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.8), outline: true, context)
            }
            draw(line, at: CGPoint(x: x, y: baseline), color: cgColor(color), outline: false, context)
            top = baseline - gap
        }
    }

    /// `outline` draws only a wide stroke around the letters, to go under the filled text.
    private static func draw(_ line: Line, at point: CGPoint, color: CGColor, outline: Bool, _ context: CGContext) {
        var attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): line.font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
        ]
        if outline {
            attributes[NSAttributedString.Key(kCTStrokeColorAttributeName as String)] = color
            // Percent of the font size; positive = stroke only.
            attributes[NSAttributedString.Key(kCTStrokeWidthAttributeName as String)] = 16.0
        }
        let ctLine = CTLineCreateWithAttributedString(NSAttributedString(string: line.text, attributes: attributes))
        context.setLineJoin(.round)
        context.textPosition = point
        CTLineDraw(ctLine, context)
    }
}

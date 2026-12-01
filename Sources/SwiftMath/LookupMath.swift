import Foundation
import CoreGraphics
#if os(macOS)
import AppKit
#endif

// LOOKUP: not part of SwiftMath. Lookup's one way in: where the fonts are, and a formula typeset into a picture with
// its baseline metrics (SwiftMath's own MTMathImage gives an NSImage without them). Kept in this module so it can
// use SwiftMath's internal typesetter without changing its files.

public enum LookupMath {
    /// The folder holding latinmodern-math.otf and .plist. Nil: "MathFonts" in the app's Resources. Checks that
    /// run without an app bundle set it.
    nonisolated(unsafe) public static var fontsDirectory: URL?   // set once, before any math is drawn

    /// The fonts folder as a bundle (what SwiftMath's font loading asks for).
    static var fontsBundle: Bundle? {
        guard let url = fontsDirectory ?? Bundle.main.resourceURL?.appendingPathComponent("MathFonts") else { return nil }
        return Bundle(url: url)
    }

    /// Whether the math font can be found (nothing is loaded).
    public static var fontsAvailable: Bool {
        fontsBundle?.path(forResource: "latinmodern-math", ofType: "otf") != nil
    }

    /// A typeset formula: the picture, and its size and baseline in points (the picture is `scale` pixels per point).
    public struct Rendered {
        public let image: CGImage
        public let width: CGFloat
        public let ascent: CGFloat
        public let descent: CGFloat
    }

    public enum Failure: Error, Equatable {
        /// SwiftMath can't read it (an unknown command, unbalanced braces…): its message.
        case unreadable(String)
        /// The math font isn't where it should be.
        case noFont
        case cantDraw
    }

    /// Typesets `latex` (math, without `$` delimiters) in Latin Modern at `fontSize` points and `color`; `display`:
    /// display style (bigger operators, limits above and below), else text style. Main thread.
    public static func render(_ latex: String, fontSize: CGFloat, color: CGColor, display: Bool, scale: CGFloat) -> Result<Rendered, Failure> {
        guard fontsAvailable else { return .failure(.noFont) }
        // As TeX sets it: inline math stays near the text's height (fractions a size smaller, limits beside the
        // operator), which suits a one-line label. SwiftMath's default ("readable") makes inline formulas tall.
        if MTLayoutConventions.current != .tex { MTLayoutConventions.current = .tex }
        var error: NSError?
        // SwiftMath reads a formula without delimiters as display math: the style is stated, so inline math is set
        // inline (smaller operators, limits beside them).
        let styled = (display ? "\\displaystyle " : "\\textstyle ") + latex
        guard let list = MTMathListBuilder.build(fromString: styled, error: &error), error == nil else {
            return .failure(.unreadable(error?.localizedDescription ?? "This formula can't be read."))
        }
        guard let font = MTFontManager.fontManager.latinModernFont(withSize: fontSize),
              let typeset = MTTypesetter.createLineForMathList(list, font: font, style: display ? .display : .text) else {
            return .failure(.cantDraw)
        }
        typeset.textColor = MTColor(cgColor: color) ?? .labelColor
        let pad: CGFloat = 1   // a point around it, so antialiased edges aren't cut
        let width = max(1, typeset.width) + 2 * pad, ascent = typeset.ascent + pad, descent = typeset.descent + pad
        let pixelsWide = Int(ceil(width * scale)), pixelsHigh = Int(ceil((ascent + descent) * scale))
        guard pixelsWide > 0, pixelsHigh > 0, pixelsWide * pixelsHigh < 40_000_000,
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: pixelsWide, height: pixelsHigh, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return .failure(.cantDraw)
        }
        context.scaleBy(x: scale, y: scale)
        typeset.position = CGPoint(x: pad, y: descent)   // y goes up; the baseline sits `descent` above the bottom
        typeset.draw(context)
        guard let image = context.makeImage() else { return .failure(.cantDraw) }
        // The pixel rounding goes above: the baseline is exactly `descent` above the bottom, as drawn.
        return .success(Rendered(image: image, width: CGFloat(pixelsWide) / scale, ascent: CGFloat(pixelsHigh) / scale - descent,
                                 descent: descent))
    }
}

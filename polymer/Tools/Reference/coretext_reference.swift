// Renders the CoreText reference images that PolymerText is tuned against.
// Mac only. Run from the repository root: swift Tools/Reference/coretext_reference.swift
// Output: Tests/Reference/Text/*.png and manifest.json.
//
// Base cases: <font>-<size>pt-<scale>x-<theme>.png (light grey on dark, dark grey on light).
// Extra cases (fields beyond the base ones are optional in the manifest):
//   grey     mid-grey text on dark and light ("foreground" is the grey level)
//   colour   coloured text ("foregroundRGB": [r, g, b] in sRGB 0...1)
//   features default features turned off ("features": {"liga": 0, "calt": 0})
//   wrapped  a paragraph wrapped by CTFramesetter to "wrapWidth" points; "lines" gives
//            each line's characters (Unicode scalar offsets) and the pixel origin it is drawn at
import CoreText
import CoreGraphics
import ImageIO
import Foundation
import UniformTypeIdentifiers

let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let fontsDir = root.appendingPathComponent("Tests/Fixtures/Fonts")
let outDir = root.appendingPathComponent("Tests/Reference/Text")
try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

let fonts = ["JetBrainsMono-Regular.ttf", "GeistMono-Regular.otf", "Inter-Regular.otf", "Geist-Regular.otf"]
let sizes: [CGFloat] = [10, 11, 12, 13, 15, 18, 24, 36]
let scales: [CGFloat] = [1, 2]
let text = "Hamburgefonstiv 0123456789 AVAWAy Tracks: 12 of 48, 3:42"
// Themes: (name, background, foreground) in sRGB 0...1.
let themes: [(String, CGFloat, CGFloat)] = [("dark", 0.063, 0.902), ("light", 0.965, 0.110)]
let originX: CGFloat = 8.25   // fractional on purpose: positioning must be exact

func descriptor(_ file: String) -> CTFontDescriptor {
    let url = fontsDir.appendingPathComponent(file)
    guard let descs = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor], let desc = descs.first else {
        fatalError("cannot load \(file)")
    }
    return desc
}

func makeFont(_ file: String, _ px: CGFloat, features: [String: Int]) -> CTFont {
    var desc = descriptor(file)
    if !features.isEmpty {
        let settings = features.sorted { $0.key < $1.key }.map {
            [kCTFontOpenTypeFeatureTag: $0.key, kCTFontOpenTypeFeatureValue: $0.value] as [CFString: Any]
        }
        desc = CTFontDescriptorCreateCopyWithAttributes(desc, [kCTFontFeatureSettingsAttribute: settings] as CFDictionary)
    }
    return CTFontCreateWithFontDescriptor(desc, px, nil)
}

func context(_ width: Int, _ height: Int, background: CGColor) -> CGContext {
    let cs = CGColorSpace(name: CGColorSpace.sRGB)!
    let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setFillColor(background)
    ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
    ctx.setAllowsAntialiasing(true); ctx.setShouldAntialias(true)
    ctx.setAllowsFontSmoothing(true); ctx.setShouldSmoothFonts(true)
    ctx.setAllowsFontSubpixelPositioning(true); ctx.setShouldSubpixelPositionFonts(true)
    ctx.setAllowsFontSubpixelQuantization(false); ctx.setShouldSubpixelQuantizeFonts(false)
    return ctx
}

func write(_ ctx: CGContext, _ name: String) {
    let dest = CGImageDestinationCreateWithURL(outDir.appendingPathComponent(name) as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
    CGImageDestinationFinalize(dest)
}

func attributed(_ s: String, _ font: CTFont, _ fg: CGColor) -> NSAttributedString {
    NSAttributedString(string: s, attributes: [
        NSAttributedString.Key(kCTFontAttributeName as String): font,
        NSAttributedString.Key(kCTForegroundColorAttributeName as String): fg,
    ])
}

/// One single-line image. `rgb` is nil for grey text (then `fg` is the level).
func singleLine(name: String, file: String, size: CGFloat, scale: CGFloat, theme: String, bg: CGFloat, fg: CGFloat,
                rgb: [CGFloat]?, string: String, features: [String: Int]) -> [String: Any] {
    let font = makeFont(file, size * scale, features: features)
    let ascent = CTFontGetAscent(font), descent = CTFontGetDescent(font)
    let color = rgb.map { CGColor(srgbRed: $0[0], green: $0[1], blue: $0[2], alpha: 1) } ?? CGColor(srgbRed: fg, green: fg, blue: fg, alpha: 1)
    let line = CTLineCreateWithAttributedString(attributed(string, font, color))
    let width = Int(ceil(CTLineGetTypographicBounds(line, nil, nil, nil) + 2 * originX * scale))
    let height = Int(ceil(ascent + descent + 8 * scale))
    let baseline = (CGFloat(height) - (ascent + descent)) / 2 + descent
    let ctx = context(width, height, background: CGColor(srgbRed: bg, green: bg, blue: bg, alpha: 1))
    ctx.textPosition = CGPoint(x: originX * scale, y: baseline)
    CTLineDraw(line, ctx)
    write(ctx, name)
    var entry: [String: Any] = ["file": name, "font": file, "pointSize": size, "scale": scale, "theme": theme,
                                "background": bg, "foreground": fg, "text": string,
                                "originX": originX * scale, "baselineFromBottom": baseline, "width": width, "height": height]
    if let rgb { entry["foregroundRGB"] = rgb }
    if !features.isEmpty { entry["features"] = features }
    return entry
}

var manifest: [[String: Any]] = []
for file in fonts {
    let stem = (file as NSString).deletingPathExtension
    for size in sizes {
        for scale in scales {
            for (theme, bg, fg) in themes {
                manifest.append(singleLine(name: "\(stem)-\(Int(size))pt-\(Int(scale))x-\(theme).png", file: file, size: size,
                                           scale: scale, theme: theme, bg: bg, fg: fg, rgb: nil, string: text, features: [:]))
            }
        }
    }
}

// Mid-grey text: checks the luminance rule of stem darkening between the two measured colours.
let greyThemes: [(String, CGFloat, CGFloat)] = [("greydark", 0.063, 0.55), ("greylight", 0.965, 0.45)]
for file in ["Inter-Regular.otf", "JetBrainsMono-Regular.ttf"] {
    let stem = (file as NSString).deletingPathExtension
    for size: CGFloat in [11, 13, 18] {
        for scale in scales {
            for (theme, bg, fg) in greyThemes {
                manifest.append(singleLine(name: "x-grey-\(stem)-\(Int(size))pt-\(Int(scale))x-\(theme).png", file: file, size: size,
                                           scale: scale, theme: theme, bg: bg, fg: fg, rgb: nil, string: text, features: [:]))
            }
        }
    }
}

// Coloured text: an accent on dark glass and a strong colour on light.
let colourThemes: [(String, CGFloat, [CGFloat])] = [("bluedark", 0.063, [0.29, 0.56, 0.98]), ("redlight", 0.965, [0.80, 0.20, 0.12])]
for file in ["Inter-Regular.otf", "GeistMono-Regular.otf"] {
    let stem = (file as NSString).deletingPathExtension
    for size: CGFloat in [12, 15] {
        for scale in scales {
            for (theme, bg, rgb) in colourThemes {
                manifest.append(singleLine(name: "x-colour-\(stem)-\(Int(size))pt-\(Int(scale))x-\(theme).png", file: file, size: size,
                                           scale: scale, theme: theme, bg: bg, fg: 0, rgb: rgb, string: text, features: [:]))
            }
        }
    }
}

// Default features on and off: Inter's raised colon (calt) and JetBrains Mono's code ligatures (calt).
let featureText = "office flow 3:42 a->b c=>d e!=f g<=h"
for file in ["Inter-Regular.otf", "JetBrainsMono-Regular.ttf"] {
    let stem = (file as NSString).deletingPathExtension
    for (label, features) in [("on", [String: Int]()), ("off", ["liga": 0, "calt": 0])] {
        for scale in scales {
            manifest.append(singleLine(name: "x-features-\(label)-\(stem)-13pt-\(Int(scale))x-dark.png", file: file, size: 13,
                                       scale: scale, theme: "dark", bg: 0.063, fg: 0.902, rgb: nil, string: featureText,
                                       features: features))
        }
    }
}

// Wrapped paragraphs: line breaks chosen by CTFramesetter, each line's origin recorded.
let paragraph = "Polymer draws text the way macOS does, with exact positions and no hinting. Long lines wrap at spaces and hyphens: state-of-the-art, well-known; the last word stays."
let wrapWidth: CGFloat = 190
for file in ["Inter-Regular.otf", "Geist-Regular.otf"] {
    let stem = (file as NSString).deletingPathExtension
    for scale in scales {
        for (theme, bg, fg) in themes {
            let size: CGFloat = 13
            let font = makeFont(file, size * scale, features: [:])
            let attr = attributed(paragraph, font, CGColor(srgbRed: fg, green: fg, blue: fg, alpha: 1))
            let setter = CTFramesetterCreateWithAttributedString(attr)
            let frameSize = CTFramesetterSuggestFrameSizeWithConstraints(setter, CFRange(location: 0, length: 0), nil,
                                                                         CGSize(width: wrapWidth * scale, height: .greatestFiniteMagnitude), nil)
            let width = Int(ceil(wrapWidth * scale + 2 * originX * scale))
            let height = Int(ceil(frameSize.height + 8 * scale))
            let ctx = context(width, height, background: CGColor(srgbRed: bg, green: bg, blue: bg, alpha: 1))
            // CTFramesetter puts lines on whole points; the frame starts at a fraction so baselines don't
            // land on whole pixels, where CoreText grid-fits glyphs vertically at small sizes (Docs/ARCHITECTURE.md).
            let rect = CGRect(x: originX * scale, y: 3.7 * scale, width: wrapWidth * scale, height: CGFloat(height) - 8 * scale)
            let frame = CTFramesetterCreateFrame(setter, CFRange(location: 0, length: 0), CGPath(rect: rect, transform: nil), nil)
            let lines = CTFrameGetLines(frame) as! [CTLine]
            var origins = [CGPoint](repeating: .zero, count: lines.count)
            CTFrameGetLineOrigins(frame, CFRange(location: 0, length: 0), &origins)
            var lineEntries: [[String: Any]] = []
            let utf16 = Array(paragraph.utf16)
            for (k, line) in lines.enumerated() {
                // Each line drawn at exactly the origin recorded (CTFrameDraw's own placement can differ by a fraction).
                ctx.textPosition = CGPoint(x: rect.minX + origins[k].x, y: rect.minY + origins[k].y)
                CTLineDraw(line, ctx)
                let r = CTLineGetStringRange(line)
                // Scalar offsets (the paragraph is ASCII, so these equal UTF-16 offsets; checked here).
                precondition(utf16.count == paragraph.unicodeScalars.count)
                lineEntries.append(["start": r.location, "end": r.location + r.length,
                                    "originX": rect.minX + origins[k].x, "baselineFromBottom": rect.minY + origins[k].y])
            }
            let name = "x-wrapped-\(stem)-13pt-\(Int(scale))x-\(theme).png"
            write(ctx, name)
            manifest.append(["file": name, "font": file, "pointSize": size, "scale": scale, "theme": theme,
                             "background": bg, "foreground": fg, "text": paragraph, "wrapWidth": wrapWidth,
                             "originX": rect.minX + origins[0].x, "baselineFromBottom": rect.minY + origins[0].y,
                             "width": width, "height": height, "lines": lineEntries])
        }
    }
}

let json = try JSONSerialization.data(withJSONObject: ["renderer": "CoreText", "fontSmoothing": true, "subpixelPositioning": true, "images": manifest], options: [.prettyPrinted, .sortedKeys])
try json.write(to: outDir.appendingPathComponent("manifest.json"))
print("wrote \(manifest.count) images")

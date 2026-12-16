// Checks for text features (tabular figures, tracking, truncation modes,
// shadows, styled runs) and text field extras (secure entry, select-all on
// focus, focus shortcuts, edit menu, number fields, inline completion).
import Observation
import PolymerBase
import PolymerPlatform
import PolymerText
import PolymerRender
import PolymerUI

/// Reads laid-out glyphs back as text for an ASCII-only font check.
private func spelled(_ line: TextLine, _ font: FontFace) -> String {
    var map: [GlyphID: Character] = [:]
    for v in UInt32(0x20)...0x7E { let ch = Character(Unicode.Scalar(v)!); map[font.glyph(for: Unicode.Scalar(v)!)] = ch }
    map[font.glyph(for: "\u{2026}")] = "…"
    return String(line.glyphs.map { map[$0.glyph] ?? "?" })
}

@Observable
final class TextFeatureModel {
    var secret = "hunter2"
    var filter = "Rock"
    var other = ""
    var volume = 50.0
    var search = ""
}

struct TextFeatureScreen: View {
    let model: TextFeatureModel
    let font: Font
    var body: some View {
        let m = Bindable(model)
        VStack(alignment: .leading, spacing: 6) {
            TextField("Other", text: m.other).accessibilityIdentifier("other").frame(width: 200)
            SecureField("Password", text: m.secret).accessibilityIdentifier("secret").frame(width: 200)
            TextField("Filter", text: m.filter).accessibilityIdentifier("filter").frame(width: 200)
                .selectsAllOnFocus().focusShortcut("f")
            TextField("Volume", value: m.volume, format: .number(precision: 1), in: 0...100, step: 5)
                .accessibilityIdentifier("volume").frame(width: 200)
            TextField("Search", text: m.search)
                .textInputCompletion { t in ["playlist", "playback", "artist"].first { $0.hasPrefix(t) } }
                .accessibilityIdentifier("search").frame(width: 200)
        }
        .font(font)
        .frame(width: 240, height: 160, alignment: .topLeading)
    }
}

/// A demo of the text features, for `polymer render`/`preview` (Customize-ready names, no gimmicks).
public struct TextFeaturesDemo: View {
    let font: Font
    public init(font: Font) { self.font = font }
    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Tabular 1:11.1 / 8:88.8").monospacedDigit()
            Text("Tracking 2 pt").tracking(2)
            Text("A long file name that does not fit.mp3").lineLimit(1).truncationMode(.middle).frame(width: 180)
            Text("A long file name that does not fit.mp3").lineLimit(1).truncationMode(.head).frame(width: 180)
            Text("Shadowed").shadow(color: Color(white: 0, opacity: 0.8), radius: 0, x: 1, y: 1)
            Text("Artist ").foregroundStyle(.white) + Text("Album").foregroundStyle(Color(white: 1, opacity: 0.5))
        }
        .font(font)
        .padding(8)
    }
}

@MainActor
public let textFeatureChecks: [Check] = [
    Check("text.tnum") { c in
        let inter = try TextReference.font(root: c.root, "Inter-Regular.otf")
        let mono = TextStyle(monospacedDigits: true)
        let ones = TextLayout.line("1111", font: inter, pixelSize: 20, style: mono)
        let eights = TextLayout.line("8888", font: inter, pixelSize: 20, style: mono)
        let w = ones[1].x - ones[0].x
        c.expect(w > 0, "digits advance")
        for k in 0..<4 {
            c.expectClose(ones[k].x - ones[0].x, Double(k) * w, tolerance: 1e-9, "tabular 1 at cell \(k)")
            c.expectClose(eights[k].x - eights[0].x, Double(k) * w, tolerance: 1e-9, "tabular 8 at cell \(k)")
        }
        c.expectClose(TextLayout.width(ones), TextLayout.width(eights), tolerance: 1e-9, "tabular widths match")
        let plain1 = TextLayout.width(TextLayout.line("1111", font: inter, pixelSize: 20))
        let plain8 = TextLayout.width(TextLayout.line("8888", font: inter, pixelSize: 20))
        c.note("Inter 1111/8888 at 20 px: plain \(plain1)/\(plain8), tabular \(TextLayout.width(ones))")
        // Fallback (a face without tnum, or one whose digits already match): every digit in an equal cell.
        let geist = try TextReference.font(root: c.root, "Geist-Regular.otf")
        let g = TextLayout.line("1:08", font: geist, pixelSize: 20, style: mono)
        let g2 = TextLayout.line("8:11", font: geist, pixelSize: 20, style: mono)
        c.expectClose(TextLayout.width(g), TextLayout.width(g2), tolerance: 1e-9, "Geist tabular times keep their width")
        // Lines carry the style through wrapping and the default stays untouched.
        let l = TextLayout.lines("1111", font: inter, pixelSize: 20, style: mono)
        c.expectEqual(l[0].glyphs.map(\.x), ones.map(\.x), "lines() lays out tabular figures like line()")
    },

    Check("text.tracking") { c in
        let inter = try TextReference.font(root: c.root, "Inter-Regular.otf")
        let plain = TextLayout.line("Polymer", font: inter, pixelSize: 16)
        let kerned = TextLayout.line("Polymer", font: inter, pixelSize: 16, style: TextStyle(kerning: 1.5))
        let tracked = TextLayout.line("Polymer", font: inter, pixelSize: 16, style: TextStyle(tracking: 2))
        for k in plain.indices {
            c.expectClose(kerned[k].x, plain[k].x + 1.5 * Double(k), tolerance: 1e-9, "kerning moves glyph \(k)")
            c.expectClose(tracked[k].x, plain[k].x + 2 * Double(k), tolerance: 1e-9, "tracking moves glyph \(k)")
        }
        c.expectClose(TextLayout.width(tracked), TextLayout.width(plain) + 2 * Double(plain.count), tolerance: 1e-9,
                      "tracking adds after every glyph")
        // Tracking turns ligatures off; kerning keeps them.
        let fiPlain = TextLayout.line("fi", font: inter, pixelSize: 16)
        let fiKern = TextLayout.line("fi", font: inter, pixelSize: 16, style: TextStyle(kerning: 1))
        let fiTrack = TextLayout.line("fi", font: inter, pixelSize: 16, style: TextStyle(tracking: 1))
        c.expectEqual(fiKern.count, fiPlain.count, "kerning keeps ligatures")
        c.expectEqual(fiTrack.count, 2, "tracking sets f and i apart")
        // Views: .tracking widens the text by the spacing.
        let font = Font(inter, size: 16)
        let a = ViewTree(Text("Polymer").font(font)), b = ViewTree(Text("Polymer").tracking(2).font(font))
        a.update(); b.update()
        c.expect(b.elementTree.contains("Text"), "tracked text is in the tree")
        let wa = a.render().width, wb = b.render().width
        c.expectEqual(wb - wa, 14, "a tracked Text is 7 × 2 points wider")
    },

    Check("text.truncation-modes") { c in
        let face = try TextReference.font(root: c.root, "JetBrainsMono-Regular.ttf")
        let adv = TextLayout.width(TextLayout.line("a", font: face, pixelSize: 10))
        let s = "abcdefghijklmnopqrstuvwxyz"
        func cut(_ m: TextTruncationMode, _ n: Double) -> String {
            spelled(TextLayout.lines(s, font: face, pixelSize: 10, maxWidth: adv * n, lineLimit: 1, truncation: m)[0], face)
        }
        c.expectEqual(cut(.tail, 11), "abcdefghij…", "tail")
        c.expectEqual(cut(.head, 11), "…qrstuvwxyz", "head")
        c.expectEqual(cut(.middle, 11), "abcde…vwxyz", "middle")
        c.expectEqual(cut(.middle, 12), "abcde…uvwxyz", "middle, odd room")
        c.expectEqual(cut(.middle, 40), s, "text that fits is not cut")
        let two = TextLayout.lines("one two three four five six", font: face, pixelSize: 10, maxWidth: adv * 9, lineLimit: 2, truncation: .head)
        c.expectEqual(two.map { spelled($0, face) }, ["one two", "…five six"], "head truncation cuts the last line")
        c.expect(two[1].truncated, "the cut line says so")
    },

    Check("text.shadow") { c in
        let font = Font(try TextReference.font(root: c.root, "Inter-Regular.otf"), size: 20)
        let red = Color(red: 1, green: 0, blue: 0)
        let plain = ViewTree(Text("I").font(font).foregroundStyle(.white).frame(width: 30, height: 30))
        let shadowed = ViewTree(Text("I").font(font).foregroundStyle(.white)
            .shadow(color: red, radius: 0, x: 4, y: 0).frame(width: 30, height: 30))
        let a = plain.render(background: .black), b = shadowed.render(background: .black)
        var redOnly = 0, whiteSame = true
        for y in 0..<30 { for x in 0..<30 {
            let p = b[x, y], q = a[x, y]
            if q.r < 10 && p.r > 200 && p.g < 30 { redOnly += 1 }
            if q.g > 250 && p.g < 250 { whiteSame = false }
        } }
        c.expect(redOnly > 10, "a hard shadow 4 points right shows red pixels beside the stem (\(redOnly))")
        c.expect(whiteSame, "the text itself draws over its shadow")
        let soft = ViewTree(Text("I").font(font).foregroundStyle(.white)
            .shadow(color: red, radius: 4, x: 4, y: 0).frame(width: 30, height: 30)).render(background: .black)
        var partial = 0
        for y in 0..<30 { for x in 0..<30 where soft[x, y].r > 20 && soft[x, y].r < 200 && soft[x, y].g < 30 { partial += 1 } }
        c.expect(partial > 4, "a soft shadow has partly covered pixels (\(partial))")
    },

    Check("text.styled-runs") { c in
        let inter = try TextReference.font(root: c.root, "Inter-Regular.otf")
        let font = Font(inter, size: 16)
        let runs = TextLayout.lines(runs: [TextRun("ab", font: inter, pixelSize: 16), TextRun("cd", font: inter, pixelSize: 16, style: TextStyle(tracking: 3))])
        c.expectEqual(runs[0].glyphs.map(\.run), [0, 0, 1, 1], "glyphs carry their run")
        let ab = TextLayout.width(TextLayout.line("ab", font: inter, pixelSize: 16))
        c.expectClose(runs[0].glyphs[2].x, ab, tolerance: 1e-9, "the second run starts where the first ends")
        // Every later run too (a fallback face switches runs at each space: "암흑 같은 곳" is five).
        let five = TextLayout.lines(runs: ["ab", " ", "cd", " ", "ef"].map { TextRun($0, font: inter, pixelSize: 16) })
        let whole = TextLayout.line("ab cd ef", font: inter, pixelSize: 16)
        c.expectClose(five[0].glyphs[7].x, whole[7].x, tolerance: 0.5, "the fifth run starts where the fourth ends")
        let red = Color(red: 1, green: 0, blue: 0)
        let tree = ViewTree((Text("III").foregroundStyle(red) + Text("III")).font(font).foregroundStyle(.white))
        tree.update()
        c.expect(tree.elementTree.contains("\"IIIIII\""), "the joined text reads as one (\(tree.elementTree))")
        let img = tree.render(background: .black)
        var redLeft = 0, whiteRight = 0
        for y in 0..<img.height { for x in 0..<img.width {
            let p = img[x, y]
            if x < img.width / 2, p.r > 150, p.g < 40 { redLeft += 1 }
            if x >= img.width / 2, p.r > 150, p.g > 150 { whiteRight += 1 }
        } }
        c.expect(redLeft > 5 && whiteRight > 5, "each run keeps its colour (red \(redLeft), white \(whiteRight))")
        // Wrapping and middle truncation across runs.
        let wrapped = TextLayout.lines(runs: [TextRun("one two ", font: inter, pixelSize: 16), TextRun("three four", font: inter, pixelSize: 16)],
                                       maxWidth: 60)
        c.expect(wrapped.count >= 2, "joined runs wrap as one paragraph")
    },

    Check("ui.textfield.extras") { c in
        let font = Font(try TextReference.font(root: c.root, "Geist-Regular.otf"), size: 13)
        let model = TextFeatureModel()
        let clip = InMemoryTextClipboard()
        let tree = ViewTree(TextFeatureScreen(model: model, font: font).environment(\.textClipboard, clip))
        tree.update()

        // Secure entry: bullets in the tree, no copy or cut.
        c.expect(tree.elementTree.contains("\"•••••••\""), "secure field shows bullets")
        c.expect(!tree.elementTree.contains("hunter2"), "secure text stays out of the element tree")
        c.expect(tree.click(id: "secret"), "click focuses the secure field")
        c.expect(tree.key("cmd+a") && tree.key("cmd+c"), "select all and copy handled")
        c.expectEqual(clip.string(), nil, "a secure field never copies")
        c.expect(tree.key("cmd+x"), "cut handled")
        c.expectEqual(model.secret, "hunter2", "a secure field never cuts")

        // Focus shortcut and select-all on focus.
        c.expect(tree.click(id: "other"), "focus the other field")
        c.expect(tree.key("cmd+f"), "Command-F focuses the filter field")
        c.expect(tree.focusedElement?.contains("\"Rock\"") == true, "filter has focus: \(tree.focusedElement ?? "nil")")
        c.expect(tree.key("p"), "typing replaces the selected text")
        tree.update()
        c.expectEqual(model.filter, "p", "select-all on focus")

        // Edit commands through the clipboard.
        c.expect(tree.performTextEdit(.selectAll) && tree.performTextEdit(.copy), "copy via the edit action")
        c.expectEqual(clip.string(), "p", "copied to the clipboard")
        c.expect(tree.click(id: "other"), "focus other")
        c.expect(tree.key("cmd+v"), "paste key")
        tree.update()
        c.expectEqual(model.other, "p", "pasted")
        c.expect(!tree.canPerformTextEdit(.cut), "cut is off with nothing selected")

        // The right-click menu lists the edit actions and runs them.
        c.expect(tree.rightClick(id: "other"), "right-click opens the edit menu")
        let menu = tree.elementTree
        for t in ["Cut", "Copy", "Paste", "Select All"] { c.expect(menu.contains("\"\(t)\""), "menu has \(t)") }
        c.expect(tree.click(text: "Select All"), "click Select All")
        c.expect(!tree.hasOpenContextMenu, "menu closes")
        c.expect(tree.canPerformTextEdit(.cut), "the text is selected")

        // Number field: format, step, clamp.
        c.expect(tree.elementTree.contains("\"50.0\""), "number shown in its format: \(tree.elementTree)")
        c.expect(tree.click(id: "volume"), "focus volume")
        c.expect(tree.key("cmd+a") && tree.key("7") && tree.key("2") && tree.key(".") && tree.key("3") && tree.key("6"), "type 72.36")
        c.expect(tree.key("return"), "return commits")
        tree.update()
        c.expectEqual(model.volume, 72.36, "value parsed")
        c.expect(tree.elementTree.contains("\"72.4\""), "shown with one decimal")
        c.expect(tree.key("up"), "up steps")
        tree.update()
        c.expectClose(model.volume, 77.4, tolerance: 1e-9, "stepped by 5")
        c.expect(tree.key("cmd+a") && tree.key("5") && tree.key("0") && tree.key("0"), "type 500")
        c.expect(tree.click(id: "other"), "leaving commits")
        tree.update()
        c.expectEqual(model.volume, 100, "clamped to the range")
        c.expect(tree.click(id: "volume") && tree.key("cmd+a") && tree.key("x"), "type junk")
        c.expect(tree.key("return"), "commit junk")
        tree.update()
        c.expectEqual(model.volume, 100, "junk keeps the value")
        c.expect(tree.elementTree.contains("\"100.0\""), "and shows it again")

        // Inline completion.
        c.expect(tree.click(id: "search"), "focus search")
        c.expect(tree.key("p") && tree.key("l"), "type pl")
        let img = tree.render(background: .black)
        c.expect(img.width > 0, "renders with the completion")
        c.expect(tree.key("tab"), "tab accepts the completion")
        tree.update()
        c.expectEqual(model.search, "playlist", "completion accepted")
        c.expect(tree.focusedElement?.contains("\"playlist\" focused") == true, "focus stayed in the field: \(tree.focusedElement ?? "nil")")
        c.expect(tree.key("tab"), "tab with nothing to complete moves focus")
        c.expect(tree.focusedElement?.contains("\"playlist\"") != true, "focus moved on")

        let demo = ViewTree(TextFeaturesDemo(font: font))
        let d = demo.render(background: .black)
        c.expect(d.width > 150 && d.height > 60, "text features demo renders")
        try? Platform.files.write(PNG.encode(d), to: PolymerPlatform.Path.join(c.outputDirectory, "text-features.png"))
    },
]

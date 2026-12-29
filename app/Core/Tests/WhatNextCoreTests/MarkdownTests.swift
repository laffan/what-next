import XCTest
@testable import WhatNextCore

final class MarkdownTests: XCTestCase {
    /// Everything with a style, except for the marks themselves
    private func styled(_ text: String, _ style: Markdown.Style) -> [String] {
        var found: [(end: Int, text: String)] = []
        for span in Markdown.spans(in: text) where span.style.contains(style) && !span.style.contains(.mark) {
            let part = (text as NSString).substring(with: span.range)
            if let last = found.last, last.end == span.range.location { found[found.count - 1] = (NSMaxRange(span.range), last.text + part) } else { found.append((NSMaxRange(span.range), part)) }
        }
        return found.map(\.text)
    }

    private func marks(_ text: String) -> String {
        Markdown.spans(in: text).filter { $0.style.contains(.mark) }.map { (text as NSString).substring(with: $0.range) }.joined(separator: "|")
    }

    private func links(_ text: String) -> [String] { Markdown.spans(in: text).compactMap(\.link?.absoluteString) }

    func testEmphasis() {
        XCTAssertEqual(styled("a **bold** and *thin* word", .bold), ["bold"])
        XCTAssertEqual(styled("a **bold** and *thin* word", .italic), ["thin"])
        XCTAssertEqual(marks("a **bold** and *thin* word"), "**|**|*|*")
        XCTAssertEqual(styled("__bold__ and _thin_", .bold), ["bold"])
        XCTAssertEqual(styled("__bold__ and _thin_", .italic), ["thin"])
        XCTAssertEqual(styled("***both***", .bold), ["both"])
        XCTAssertEqual(styled("***both***", .italic), ["both"])
        XCTAssertEqual(styled("**bold with *thin* inside**", .bold), ["bold with ", "thin", " inside"])
        XCTAssertEqual(styled("**bold with *thin* inside**", .italic), ["thin"])
        XCTAssertEqual(styled("~~gone~~ ::look::", .struck), ["gone"])
        XCTAssertEqual(styled("~~gone~~ ::look::", .highlighted), ["look"])
        XCTAssertEqual(styled("👍 **größer** 👍", .bold), ["größer"], "Counted in UTF-16")
    }

    func testWhatIsNotEmphasis() {
        for text in ["2 * 3 * 4", "snake_case_name", "* one", "**", "****", "a ** b ** c", "std::vector::iterator", "**two\nlines**", "", "\n\n", "~~~"] {
            XCTAssertTrue(Markdown.spans(in: text).allSatisfy { $0.style.isSubset(of: .mark) && $0.link == nil }, text)
        }
    }

    func testLines() {
        XCTAssertEqual(styled("# Getting there\nplain", .bold), ["Getting there"])
        XCTAssertEqual(marks("# Getting there\n- one\n  * two\n12. three\n- [x] four\n> said\n---"), "# |- |  * |12. |- [x] |> |---")
        XCTAssertEqual(styled("> said **so**", .quoted), ["said ", "so"])
        XCTAssertEqual(styled("- a **b**\n- *c*", .bold), ["b"])
        XCTAssertEqual(styled("- a **b**\n- *c*", .italic), ["c"])
        XCTAssertEqual(styled("#tag", .bold), [], "A heading needs its space")
        XCTAssertEqual(styled("# One\r\n# Two\r\n", .bold), ["One", "Two"])
    }

    func testCode() {
        XCTAssertEqual(styled("run `ls *a* **b**` now", .code), ["ls *a* **b**"])
        XCTAssertEqual(styled("run `ls *a* **b**` now", .bold), [])
        XCTAssertEqual(styled("```sh\n# no **heading**\n```\n**yes**", .code), ["# no **heading**"])
        XCTAssertEqual(styled("```sh\n# no **heading**\n```\n**yes**", .bold), ["yes"])
    }

    func testLinks() {
        XCTAssertEqual(links("See [the site](example.com/a_b_c) and https://example.org/x_y_z."), ["https://example.com/a_b_c", "https://example.org/x_y_z"])
        XCTAssertEqual(marks("See [the site](example.com)"), "[|](example.com)")
        XCTAssertEqual(styled("https://example.org/x_y_z and _yes_", .italic), ["yes"], "No marks inside an address")
        XCTAssertEqual(links("(https://example.org/)"), ["https://example.org/"])
        XCTAssertEqual(links("[calc](file:///Applications/Calculator.app)"), [], "Never a file on this device")
        XCTAssertEqual(links("[mail](mailto:a@example.com)"), ["mailto:a@example.com"])
    }

    func testPlainText() {
        XCTAssertEqual(Markdown.plain("# Trip\n- **Bring** the [map](https://example.com)\n- [x] `keys`"), "Trip\nBring the map\nkeys")
        XCTAssertEqual(Markdown.plain("2 * 3 = 6, see snake_case"), "2 * 3 = 6, see snake_case")
    }

    /// `|` is the caret, or one of two around the selection.
    private func toggle(_ emphasis: Markdown.Emphasis, _ marked: String) -> String {
        let parts = marked.components(separatedBy: "|")
        let start = parts[0].utf16.count, length = parts.count == 3 ? parts[1].utf16.count : 0
        let (text, selection) = Markdown.toggle(emphasis, in: parts.joined(), at: NSRange(location: start, length: length))
        let string = NSMutableString(string: text)
        if selection.length > 0 { string.insert("|", at: NSMaxRange(selection)) }
        string.insert("|", at: selection.location)
        return string as String
    }

    func testTogglingASelection() {
        for (before, after) in [("a |word| b", "a **|word|** b"), ("|all|", "**|all|**"), ("a| word |b", "a| **word** |b"), ("*|x|*", "***|x|***"), ("👍 |ö| b", "👍 **|ö|** b")] {
            XCTAssertEqual(toggle(.bold, before), after)
        }
        XCTAssertEqual(toggle(.bold, "a **|word|** b"), "a |word| b")
        XCTAssertEqual(toggle(.bold, "a |**word**| b"), "a |word| b", "With its marks selected")
        XCTAssertEqual(toggle(.bold, "***|x|***"), "*|x|*", "Leaves the italics")
        XCTAssertEqual(toggle(.italic, "***|x|***"), "**|x|**", "Leaves the bold")
        XCTAssertEqual(toggle(.italic, "**|x|**"), "***|x|***", "Bold is not italic")
        XCTAssertEqual(toggle(.italic, "*|x|*"), "|x|")
        XCTAssertEqual(toggle(.bold, "a|  |b"), "a|  |b", "Nothing to format")
    }

    func testTogglingLines() {
        XCTAssertEqual(toggle(.bold, "|- one\n\n- two|"), "|- **one**\n\n- **two|**")
        XCTAssertEqual(toggle(.bold, "|- **one**\n\n- **two|**"), "|- one\n\n- two|")
        XCTAssertEqual(toggle(.bold, "- **|one**\n\n- **two|**"), "- |one\n\n- two|")
        XCTAssertEqual(toggle(.bold, "|**one**\ntwo|"), "|**one**\n**two|**", "The rest follows the first")
        XCTAssertEqual(toggle(.italic, "|# One\ntwo| three"), "|# *One*\n*two|* three")
        XCTAssertEqual(toggle(.bold, "# |One|"), "# **|One|**")
        XCTAssertEqual(toggle(.bold, "# **|One|**"), "# |One|")
    }

    func testTogglingAPart() {
        XCTAssertEqual(toggle(.bold, "**one |two| three**"), "one |two| three", "Takes back all of it, instead of doubling the marks")
        XCTAssertEqual(toggle(.bold, "**one tw|o three**"), "one tw|o three")
        XCTAssertEqual(toggle(.bold, "|one **two** three|"), "**|one two three|**", "What was bold becomes part of the whole")
        XCTAssertEqual(toggle(.italic, "**one |two| three**"), "**one *|two|* three**")
        XCTAssertEqual(toggle(.bold, "__|one|__ two"), "|one| two", "Also with underscores")
        XCTAssertEqual(toggle(.italic, "_o|ne_"), "o|ne")
    }

    func testTogglingAtTheCaret() {
        XCTAssertEqual(toggle(.bold, "a | b"), "a **|** b")
        XCTAssertEqual(toggle(.bold, "a **|** b"), "a | b", "Pressed again")
        XCTAssertEqual(toggle(.bold, "a **word|** b"), "a **word**| b", "Goes on past what was written")
        XCTAssertEqual(toggle(.bold, "a wo|rd b"), "a **wo|rd** b")
        XCTAssertEqual(toggle(.bold, "a **wo|rd** b"), "a wo|rd b")
        XCTAssertEqual(toggle(.italic, "a **|** b"), "a ***|*** b")
        XCTAssertEqual(toggle(.italic, "|"), "*|*")
        XCTAssertEqual(toggle(.italic, "*|*"), "|")
        XCTAssertEqual(toggle(.bold, "|word"), "**|word**")
        XCTAssertEqual(toggle(.bold, "word|"), "**word|**")
        XCTAssertEqual(toggle(.bold, "***wo|rd***"), "*wo|rd*")
    }

    /// Any text and any selection, with a generator that gives the same ones each time
    func testTogglingAnything() {
        var seed: UInt64 = 7
        func random(_ limit: Int) -> Int {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Int(seed >> 33) % limit
        }
        let pieces = ["*", "**", "_", "`", "a", "b c", " ", "\n", "\r\n", "- ", "# ", "👍", "é", "[x](y)", "https://a.b", "~~", "::", "```\n"]
        for _ in 0..<4000 {
            let text = (0..<random(12)).map { _ in pieces[random(pieces.count)] }.joined()
            let length = text.utf16.count
            let start = random(length + 1)
            let selection = NSRange(location: start, length: random(length - start + 1))
            let emphasis: Markdown.Emphasis = random(2) == 0 ? .bold : .italic
            let result = Markdown.toggle(emphasis, in: text, at: selection)
            XCTAssertLessThanOrEqual(NSMaxRange(result.selection), result.text.utf16.count, text)
            XCTAssertGreaterThanOrEqual(result.selection.location, 0, text)
            func plain(_ text: String) -> String { text.filter { $0 != "*" && $0 != "_" } }
            XCTAssertEqual(plain(result.text), plain(text), "Only marks may change")
            XCTAssertTrue(Markdown.spans(in: result.text).allSatisfy { NSMaxRange($0.range) <= result.text.utf16.count })
        }
    }

    func testCaretAfterAChange() {
        XCTAssertEqual(Markdown.caret(after: "one two", became: "one"), 3)
        XCTAssertEqual(Markdown.caret(after: "aaa", became: "aa"), 2)
        XCTAssertEqual(Markdown.caret(after: "one four", became: "one two four"), 8)
        XCTAssertEqual(Markdown.caret(after: "", became: "new"), 3)
        XCTAssertEqual(Markdown.caret(after: "gone", became: ""), 0)
        XCTAssertEqual(Markdown.caret(after: "same", became: "same"), 4)
    }
}

import Foundation

/// The Markdown in notes, as in Things: the marks stay in the text, and what they enclose is formatted.
/// Ranges count in UTF-16, as text views do.
public enum Markdown {
    public struct Style: OptionSet, Hashable, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }

        public static let bold = Style(rawValue: 1)
        public static let italic = Style(rawValue: 2)
        public static let code = Style(rawValue: 4)
        public static let struck = Style(rawValue: 8)
        public static let highlighted = Style(rawValue: 16)
        public static let quoted = Style(rawValue: 32)
        /// Asterisks, hashes, bullets and the like, which should not stand out
        public static let mark = Style(rawValue: 64)
    }

    public struct Span: Equatable, Sendable {
        public var range: NSRange
        public var style: Style
        public var link: URL?
    }

    /// What ⌘B and ⌘I put around text
    public enum Emphasis: String, Sendable {
        case bold = "**", italic = "*"

        /// Whether so many asterisks in a row include this one: `*` is italic, `**` bold, and `***` both.
        fileprivate func isIn(_ count: Int) -> Bool { self == .bold ? count >= 2 : count == 1 || count >= 3 }
        fileprivate var style: Style { self == .bold ? .bold : .italic }
    }

    // MARK: Reading

    /// Everything in the text that does not look plain, without overlaps
    public static func spans(in text: String) -> [Span] { read(text as NSString).spans }

    /// The text without its marks, for places that cannot format it
    public static func plain(_ text: String) -> String {
        let string = NSMutableString(string: text)
        for span in spans(in: text).reversed() where span.style.contains(.mark) { string.deleteCharacters(in: span.range) }
        return string as String
    }

    private static func read(_ string: NSString) -> Page {
        var page = Page(string)
        var isFenced = false
        for line in lines(of: string, in: NSRange(location: 0, length: string.length)) {
            if fence.matches(string, line) {
                page.add([.code, .mark], line)
                isFenced.toggle()
            } else if isFenced {
                page.add(.code, line)
            } else if rule.matches(string, line) {
                page.add(.mark, line)
            } else {
                let start = prefix(of: line, in: string)
                let rest = NSRange(location: NSMaxRange(start), length: NSMaxRange(line) - NSMaxRange(start))
                page.add(.mark, start)
                let kind = string.substring(with: start).trimmingCharacters(in: .whitespaces).first
                if kind == "#" { page.add(.bold, rest) }
                if kind == ">" { page.add(.quoted, rest) }
                page.format(rest)
            }
        }
        return page
    }

    private static let fence = Pattern("^\\s*```.*$")
    private static let rule = Pattern("^\\s*(-{3,}|\\*{3,})\\s*$")
    /// Hashes, a quote's angle bracket, or a bullet or number with or without a box to tick
    private static let start = Pattern("^(#{1,6}\\s+(?=\\S)|\\s*>\\s+|\\s*([-*+•]|\\d{1,9}[.)])\\s+(\\[[ xX~]\\]\\s+)?)")

    /// What makes a line a heading, a quote or part of a list. Empty for other lines.
    private static func prefix(of line: NSRange, in string: NSString) -> NSRange {
        start.first(string, line)?.range ?? NSRange(location: line.location, length: 0)
    }

    /// The part of each line in a range, without the line breaks
    private static func lines(of string: NSString, in range: NSRange) -> [NSRange] {
        var found: [NSRange] = []
        var at = range.location
        while at < NSMaxRange(range) {
            var next = 0, end = 0
            string.getLineStart(nil, end: &next, contentsEnd: &end, for: NSRange(location: at, length: 0))
            found.append(NSRange(location: at, length: max(min(end, NSMaxRange(range)) - at, 0)))
            at = next
        }
        return found
    }

    private struct Pattern {
        private let expression: NSRegularExpression

        init(_ pattern: String) { expression = try! NSRegularExpression(pattern: pattern) }

        func first(_ string: NSString, _ range: NSRange) -> NSTextCheckingResult? { expression.firstMatch(in: string as String, range: range) }
        func all(_ string: NSString, _ range: NSRange) -> [NSTextCheckingResult] { expression.matches(in: string as String, range: range) }
        func matches(_ string: NSString, _ range: NSRange) -> Bool { first(string, range) != nil }
    }

    /// The style of every character, while they are being found
    private struct Page {
        let string: NSString
        var styles: [Style]
        var links: [URL?]
        /// Code, addresses and marks that are used already, in which no other mark counts
        var isTaken: [Bool]
        /// What bold and italic marks enclose. `***` is one pair with both.
        var emphasis: [(style: Style, text: NSRange)] = []

        init(_ string: NSString) {
            self.string = string
            styles = Array(repeating: [], count: string.length)
            links = Array(repeating: nil, count: string.length)
            isTaken = Array(repeating: false, count: string.length)
        }

        mutating func add(_ style: Style, _ range: NSRange) {
            for at in range.location..<NSMaxRange(range) { styles[at].formUnion(style) }
        }

        private mutating func take(_ range: NSRange) {
            for at in range.location..<NSMaxRange(range) { isTaken[at] = true }
        }

        private func isFree(_ range: NSRange) -> Bool { !isTaken[range.location..<NSMaxRange(range)].contains(true) }

        private static let code = Pattern("(?<!`)(`+)(?!`)(.+?)(?<!`)\\1(?!`)")
        private static let link = Pattern("(\\[)([^\\[\\]]+)(\\]\\(([^()\\s]+)\\))")
        private static let address = Pattern("\\bhttps?://[^\\s<>]*[^\\s<>.,;:!?'\")\\]*_~]")
        /// Asterisks first, so that `***` is not read as `**` and `*`
        private static let pairs: [(Pattern, Style)] = [
            (star(3), [.bold, .italic]), (star(2), .bold), (star(1), .italic),
            // Not inside words, for names such as snake_case
            (line(3), [.bold, .italic]), (line(2), .bold), (line(1), .italic),
            (Pattern("(?<!~)(~~)(?![\\s~])(.+?)(?<![\\s~])(~~)(?!~)"), .struck),
            (Pattern("(?<![\\w:])(::)(?![\\s:])(.+?)(?<![\\s:])(::)(?![\\w:])"), .highlighted),
        ]

        private static func star(_ count: Int) -> Pattern { Pattern("(?<!\\*)(\\*{\(count)})(?![\\s*])(.+?)(?<![\\s*])(\\*{\(count)})(?!\\*)") }
        private static func line(_ count: Int) -> Pattern { Pattern("(?<![\\w_])(_{\(count)})(?![\\s_])(.+?)(?<![\\s_])(_{\(count)})(?![\\w_])") }

        /// Everything that can be inside a line
        mutating func format(_ range: NSRange) {
            guard range.length > 0 else { return }
            for match in Self.code.all(string, range) {
                let marks = match.range(at: 1).length
                add(.code, match.range)
                add(.mark, NSRange(location: match.range.location, length: marks))
                add(.mark, NSRange(location: NSMaxRange(match.range) - marks, length: marks))
                take(match.range)
            }
            for match in Self.link.all(string, range) where isFree(match.range) {
                for part in [1, 3] {
                    add(.mark, match.range(at: part))
                    take(match.range(at: part))
                }
                point(match.range(at: 2), to: string.substring(with: match.range(at: 4)))
            }
            for match in Self.address.all(string, range) where isFree(match.range) {
                point(match.range, to: string.substring(with: match.range))
                take(match.range)
            }
            for (pattern, style) in Self.pairs {
                for match in pattern.all(string, range) where isFree(match.range(at: 1)) && isFree(match.range(at: 3)) {
                    add(style, match.range(at: 2))
                    // Things colors the marks of a highlight too.
                    if style == .highlighted { add(style, match.range) }
                    if style.isSubset(of: [.bold, .italic]) { emphasis.append((style, match.range(at: 2))) }
                    for part in [1, 3] {
                        add(.mark, match.range(at: part))
                        take(match.range(at: part))
                    }
                }
            }
        }

        private mutating func point(_ range: NSRange, to address: String) {
            // Notes can come from other programs, so a tap never opens a file or a program on this device.
            guard let url = URL(string: address.contains(":") ? address : "https://" + address), let scheme = url.scheme?.lowercased(), scheme != "file" else { return }
            for at in range.location..<NSMaxRange(range) { links[at] = url }
        }

        var spans: [Span] {
            var found: [Span] = []
            for at in styles.indices where !styles[at].isEmpty || links[at] != nil {
                if let last = found.last, NSMaxRange(last.range) == at, last.style == styles[at], last.link == links[at] {
                    found[found.count - 1].range.length += 1
                } else {
                    found.append(Span(range: NSRange(location: at, length: 1), style: styles[at], link: links[at]))
                }
            }
            return found
        }
    }

    // MARK: Writing

    /// ⌘B and ⌘I: formats the selection, or the word at the caret, and takes that back when it is there already.
    /// Beside no word it adds an empty pair to write in, and at the end of formatted text it goes on past it.
    /// - Returns: the new text and what is selected in it
    public static func toggle(_ emphasis: Emphasis, in text: String, at selection: NSRange) -> (text: String, selection: NSRange) {
        let string = text as NSString
        let width = emphasis.rawValue.utf16.count
        let found = read(string).emphasis.filter { $0.style.contains(emphasis.style) }
        let caret = selection.location
        var target = selection
        if selection.length == 0 {
            if emphasis.isIn(min(run(string, endingAt: caret), run(string, from: caret))), !found.contains(where: { $0.text.location == caret || NSMaxRange($0.text) == caret }) {
                let pair = NSRange(location: caret - width, length: width * 2)
                return (string.replacingCharacters(in: pair, with: ""), NSRange(location: pair.location, length: 0))
            }
            if found.contains(where: { $0.style == emphasis.style && NSMaxRange($0.text) == caret }) { return (text, NSRange(location: caret + width, length: 0)) }
            guard let word = word(in: string, at: caret) else {
                return (string.replacingCharacters(in: selection, with: emphasis.rawValue + emphasis.rawValue), NSRange(location: caret + width, length: 0))
            }
            target = word
        }

        // Emphasis ends with its line, so each line in the selection gets its own.
        let pieces = lines(of: string, in: target).compactMap { piece(of: string, $0) }
        let around = pieces.map { piece in
            let inner = trim(string, piece) { $0 == asterisk || $0 == underscore }
            return found.first { inner.length > 0 && NSIntersectionRange($0.text, inner) == inner }?.text
        }
        var edits: [Edit] = []
        func removeMarks(around text: NSRange) {
            edits.append(Edit(at: text.location - width, removed: width))
            edits.append(Edit(at: NSMaxRange(text), removed: width))
        }
        if around.contains(nil) {
            for (piece, _) in zip(pieces, around).filter({ $0.1 == nil }) {
                // What is formatted within it already becomes part of the whole.
                for pair in found where NSIntersectionRange(pair.text, piece) == pair.text { removeMarks(around: pair.text) }
                edits.append(Edit(at: piece.location, added: emphasis.rawValue))
                edits.append(Edit(at: NSMaxRange(piece), added: emphasis.rawValue))
            }
        } else {
            around.compactMap { $0 }.forEach(removeMarks)
        }
        let new = NSMutableString(string: text)
        // From the last to the first, so that the places of the others stay right
        for edit in edits.enumerated().sorted(by: { ($0.element.at, $0.offset) > ($1.element.at, $1.offset) }).map(\.element) {
            new.replaceCharacters(in: NSRange(location: edit.at, length: edit.removed), with: edit.added)
        }
        let start = edits.reduce(selection.location) { $0 + $1.shift(selection.location, isEnd: selection.length == 0 && caret > target.location) }
        let end = edits.reduce(NSMaxRange(selection)) { $0 + $1.shift(NSMaxRange(selection), isEnd: selection.length > 0 || caret > target.location) }
        return (new as String, NSRange(location: start, length: max(end - start, 0)))
    }

    private struct Edit {
        var at: Int
        var removed = 0
        var added = ""

        /// How far this moves a place in the text. The start of a selection goes behind marks added there, and its end stays before them.
        func shift(_ place: Int, isEnd: Bool) -> Int {
            (at < place || (at == place && !isEnd) ? added.utf16.count : 0) - min(max(place - at, 0), removed)
        }
    }

    /// The part of a line to format: not its bullet or hashes, nor the spaces at its ends
    private static func piece(of string: NSString, _ part: NSRange) -> NSRange? {
        let line = string.lineRange(for: NSRange(location: part.location, length: 0))
        let start = max(part.location, NSMaxRange(prefix(of: line, in: string)))
        guard start < NSMaxRange(part) else { return nil }
        let piece = trim(string, NSRange(location: start, length: NSMaxRange(part) - start), isSpace)
        return piece.length > 0 ? piece : nil
    }

    private static func trim(_ string: NSString, _ range: NSRange, _ goes: (unichar) -> Bool) -> NSRange {
        var (start, end) = (range.location, NSMaxRange(range))
        while start < end, goes(string.character(at: start)) { start += 1 }
        while end > start, goes(string.character(at: end - 1)) { end -= 1 }
        return NSRange(location: start, length: end - start)
    }

    /// How many asterisks are in a row there
    private static func run(_ string: NSString, from start: Int) -> Int {
        var at = start
        while at < string.length, string.character(at: at) == asterisk { at += 1 }
        return at - start
    }

    private static func run(_ string: NSString, endingAt end: Int) -> Int {
        var at = end
        while at > 0, string.character(at: at - 1) == asterisk { at -= 1 }
        return end - at
    }

    private static func word(in string: NSString, at caret: Int) -> NSRange? {
        var (start, end) = (caret, caret)
        while start > 0, isLetter(string.character(at: start - 1)) { start -= 1 }
        while end < string.length, isLetter(string.character(at: end)) { end += 1 }
        return end > start ? NSRange(location: start, length: end - start) : nil
    }

    private static let asterisk = unichar(UInt8(ascii: "*"))
    private static let underscore = unichar(UInt8(ascii: "_"))
    private static func isSpace(_ character: unichar) -> Bool { Unicode.Scalar(character).map(CharacterSet.whitespacesAndNewlines.contains) ?? false }
    /// Halves of a character outside the first plane count too, as they are never punctuation.
    private static func isLetter(_ character: unichar) -> Bool { Unicode.Scalar(character).map(CharacterSet.alphanumerics.contains) ?? true }

    /// Where the caret goes when a text changes while it is being written, such as by undoing: behind what is new
    public static func caret(after old: String, became new: String) -> Int {
        let (old, new) = (Array(old.utf16), Array(new.utf16))
        let same = zip(old, new).prefix { $0 == $1 }.count
        let rest = zip(old.reversed(), new.reversed()).prefix { $0 == $1 }.count
        return new.count - min(rest, min(old.count, new.count) - same)
    }
}

import SwiftUI
import WhatNextCore

/// Notes, with the Markdown in them formatted while it is written. The marks stay, as in Things.
struct NotesField: View {
    @Binding var text: String
    /// What Escape does on the Mac. Without this it only ends the writing.
    var escape: (() -> Void)?
    @ScaledMetric(relativeTo: .body) private var size = Metrics.notes

    init(text: Binding<String>, escape: (() -> Void)? = nil) {
        _text = text
        self.escape = escape
    }

    var body: some View {
        NotesEditor(text: $text, size: size, escape: escape)
            .overlay(alignment: .topLeading) {
                if text.isEmpty {
                    Text("Notes").font(.system(size: size)).foregroundStyle(.tertiary).padding(.vertical, NotesView.inset)
                        .allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// SwiftUI's own editor cannot format a part of its text before iOS 26 and macOS 26, so this uses the system's text views.
private struct NotesEditor {
    @Binding var text: String
    var size: CGFloat
    var escape: (() -> Void)?

    @MainActor
    private func update(_ view: NotesView, in environment: EnvironmentValues) {
        func color(_ color: Color) -> PlatformColor {
            let color = color.resolve(in: environment)
            return PlatformColor(red: CGFloat(color.red), green: CGFloat(color.green), blue: CGFloat(color.blue), alpha: CGFloat(color.opacity))
        }
        view.page.changed = { text = $0 }
        view.show(text)
        let look = NotesPage.Look(size: size, text: color(.quiet), aside: color(.secondary), mark: color(.primary.opacity(0.4)),
                                  highlight: color(.yellow.opacity(0.35)))
        if view.page.look != look { view.page.look = look }
        let link = color(.accentColor)
        if view.linkColor != link { view.linkColor = link }
        view.settle()
    }

    @MainActor
    private func fit(_ proposal: ProposedViewSize, _ view: NotesView) -> CGSize {
        // Stacks also ask with no width and with an endless one, to see how flexible this is.
        let width = min(max(proposal.width ?? 300, 0), 10_000)
        return CGSize(width: width, height: view.page.height(in: width) + NotesView.inset * 2)
    }
}

/// The text behind the view on both platforms: it formats the Markdown, and knows how high it gets.
@MainActor
private final class NotesPage: NSObject {
    struct Look: Equatable {
        var size: CGFloat
        var text, aside, mark, highlight: PlatformColor
    }

    let storage = NSTextStorage()
    let container = NotesPage.newContainer()
    let layout = NSLayoutManager()
    /// Another layout of the same text, only to measure it. The one on screen has to keep the width of its view.
    private let ruler = NotesPage.newContainer()
    private let measuring = NSLayoutManager()
    /// Made once for each combination, as this happens with every letter
    private var made: [Markdown.Style: [NSAttributedString.Key: Any]] = [:]

    var changed: (String) -> Void = { _ in }
    var look: Look? {
        didSet {
            made = [:]
            format()
        }
    }

    override init() {
        super.init()
        container.widthTracksTextView = true
        layout.addTextContainer(container)
        measuring.addTextContainer(ruler)
        storage.addLayoutManager(layout)
        storage.addLayoutManager(measuring)
    }

    private static func newContainer() -> NSTextContainer {
        let container = NSTextContainer(size: CGSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        return container
    }

    func height(in width: CGFloat) -> CGFloat {
        #if os(iOS)
        let line = font([]).lineHeight
        #else
        let line = measuring.defaultLineHeight(for: font([]))
        #endif
        guard width > 1 else { return ceil(line) }
        if ruler.size.width != width { ruler.size = CGSize(width: width, height: CGFloat.greatestFiniteMagnitude) }
        measuring.ensureLayout(for: ruler)
        guard measuring.numberOfGlyphs > 0 else { return ceil(line) }
        let end = measuring.lineFragmentRect(forGlyphAt: measuring.numberOfGlyphs - 1, effectiveRange: nil).maxY
        // The empty line after a line break at the end has nothing in it to measure.
        return ceil(storage.string.last?.isNewline == true ? end + line : end)
    }

    // MARK: Markdown

    /// Changes only what looks different from what it should, so that the caret and the layout of the rest stay.
    func format() {
        guard look != nil, storage.length > 0 else { return }
        storage.beginEditing()
        var end = 0
        for span in Markdown.spans(in: storage.string) {
            set(attributes([]), NSRange(location: end, length: span.range.location - end))
            var wanted = attributes(span.style)
            wanted[.link] = span.link
            set(wanted, span.range)
            end = NSMaxRange(span.range)
        }
        set(attributes([]), NSRange(location: end, length: storage.length - end))
        storage.endEditing()
    }

    private func set(_ wanted: [NSAttributedString.Key: Any], _ range: NSRange) {
        guard range.length > 0 else { return }
        var same = NSRange()
        let now = storage.attributes(at: range.location, longestEffectiveRange: &same, in: range)
        if same != range || !NSDictionary(dictionary: now).isEqual(to: wanted) { storage.setAttributes(wanted, range: range) }
    }

    func attributes(_ style: Markdown.Style) -> [NSAttributedString.Key: Any] {
        guard let look else { return [:] }
        if let known = made[style] { return known }
        let isAside = !style.isDisjoint(with: [.quoted, .struck])
        var new: [NSAttributedString.Key: Any] = [.font: font(style), .foregroundColor: style.contains(.mark) ? look.mark : isAside ? look.aside : look.text]
        if style.contains(.struck) { new[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
        if style.contains(.highlighted) { new[.backgroundColor] = look.highlight }
        made[style] = new
        return new
    }

    private func font(_ style: Markdown.Style) -> PlatformFont {
        let size = look?.size ?? Metrics.notes, weight: PlatformFont.Weight = style.contains(.bold) ? .bold : .regular
        let font: PlatformFont = style.contains(.code) ? .monospacedSystemFont(ofSize: size * 0.92, weight: weight) : .systemFont(ofSize: size, weight: weight)
        guard style.contains(.italic) else { return font }
        let plain = font.fontDescriptor
        #if os(iOS)
        return plain.withSymbolicTraits(plain.symbolicTraits.union(.traitItalic)).map { UIFont(descriptor: $0, size: font.pointSize) } ?? font
        #else
        return NSFont(descriptor: plain.withSymbolicTraits(plain.symbolicTraits.union(.italic)), size: font.pointSize) ?? font
        #endif
    }
}

#if os(iOS)
private typealias PlatformFont = UIFont
private typealias PlatformColor = UIColor

extension NotesEditor: UIViewRepresentable {
    func makeUIView(context: Context) -> NotesView { NotesView(page: NotesPage()) }
    func updateUIView(_ view: NotesView, context: Context) { update(view, in: context.environment) }
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: NotesView, context: Context) -> CGSize? { fit(proposal, uiView) }
}

extension NotesPage: UITextViewDelegate, UIGestureRecognizerDelegate {
    func textViewDidChange(_ view: UITextView) {
        // Letters that are still being composed, as in Japanese, keep the look the system gives them.
        if view.markedTextRange == nil {
            format()
            (view as? NotesView)?.settle()
        }
        changed(view.text)
    }

    /// Only a tap on a link, and not while writing, when a tap is for the caret
    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard let view = recognizer.view, !view.isFirstResponder else { return false }
        return link(at: touch.location(in: view)) != nil
    }

    /// The text's own taps, which would start the writing, wait for this one.
    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool { true }

    func link(at point: CGPoint) -> URL? {
        let place = CGPoint(x: point.x, y: point.y - NotesView.inset)
        guard layout.numberOfGlyphs > 0 else { return nil }
        let glyph = layout.glyphIndex(for: place, in: container)
        guard layout.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: container).insetBy(dx: -4, dy: -4).contains(place) else { return nil }
        return storage.attribute(.link, at: layout.characterIndexForGlyph(at: glyph), effectiveRange: nil) as? URL
    }
}

private final class NotesView: UITextView {
    /// Above and below the text, so that a finger finds it
    static let inset: CGFloat = 8
    let page: NotesPage
    var linkColor: UIColor? {
        didSet { linkTextAttributes = [.foregroundColor: linkColor ?? .clear] }
    }

    init(page: NotesPage) {
        self.page = page
        super.init(frame: .zero, textContainer: page.container)
        delegate = page
        isScrollEnabled = false
        backgroundColor = .clear
        textContainerInset = UIEdgeInsets(top: Self.inset, left: 0, bottom: Self.inset, right: 0)
        smartDashesType = .no // Three dashes are a line in Markdown.
        inlinePredictionType = .no // They do not go together with formatting while writing.
        accessibilityLabel = "Notes"
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped))
        tap.delegate = page
        addGestureRecognizer(tap)
    }

    required init?(coder: NSCoder) { fatalError("Not used") }

    /// For changes from elsewhere, such as undoing or a sync
    func show(_ new: String) {
        let old = text ?? ""
        guard new != old, markedTextRange == nil else { return }
        let caret = Markdown.caret(after: old, became: new)
        text = new
        page.format()
        if isFirstResponder { selectedRange = NSRange(location: caret, length: 0) }
        // Shaking still undoes only what was typed here, and those steps no longer fit the text.
        if let own = undoManager, own !== window?.undoManager { own.removeAllActions() }
    }

    /// What is typed next looks plain until it turns out to be something else.
    func settle() {
        if markedTextRange == nil { typingAttributes = page.attributes([]) }
    }

    @objc private func tapped(_ tap: UITapGestureRecognizer) {
        if let link = page.link(at: tap.location(in: self)) { UIApplication.shared.open(link) }
    }

    override var keyCommands: [UIKeyCommand]? { (super.keyCommands ?? []) + Self.commands }

    private static let commands: [UIKeyCommand] = [("Bold", "b"), ("Italic", "i")].map { title, key in
        let command = UIKeyCommand(title: title, action: #selector(emphasize), input: key, modifierFlags: .command)
        command.wantsPriorityOverSystemBehavior = true
        return command
    }

    @objc private func emphasize(_ command: UIKeyCommand) {
        guard markedTextRange == nil else { return }
        let (new, selection) = Markdown.toggle(command.input == "b" ? .bold : .italic, in: text, at: selectedRange)
        if new != text {
            show(new)
            page.changed(new)
        }
        selectedRange = selection
        settle()
    }
}
#else
private typealias PlatformFont = NSFont
private typealias PlatformColor = NSColor

extension NotesEditor: NSViewRepresentable {
    func makeNSView(context: Context) -> NotesView { NotesView(page: NotesPage()) }

    func updateNSView(_ view: NotesView, context: Context) {
        view.escape = escape
        update(view, in: context.environment)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NotesView, context: Context) -> CGSize? { fit(proposal, nsView) }
}

private final class NotesView: NSTextView {
    static let inset: CGFloat = 0
    let page: NotesPage
    var linkColor: NSColor? {
        didSet { linkTextAttributes = [.foregroundColor: linkColor ?? .clear, .cursor: NSCursor.pointingHand] }
    }
    var escape: (() -> Void)?

    init(page: NotesPage) {
        self.page = page
        super.init(frame: .zero, textContainer: page.container)
        // Pasted text comes without its own look. Only the Markdown decides.
        isRichText = false
        usesFontPanel = false
        // Used in Quick Entry. In the main window, ⌘Z goes to the app's history.
        allowsUndo = true
        isVerticallyResizable = false
        isHorizontallyResizable = false
        drawsBackground = false
        focusRingType = .none
        textContainerInset = .zero
        isAutomaticDashSubstitutionEnabled = false // Three dashes are a line in Markdown.
        inlinePredictionType = .no // They do not go together with formatting while writing.
        setAccessibilityLabel("Notes")
    }

    required init?(coder: NSCoder) { fatalError("Not used") }

    override func didChangeText() {
        super.didChangeText()
        // Letters that are still being composed, as in Japanese, keep the look the system gives them.
        if !hasMarkedText() {
            page.format()
            settle()
        }
        page.changed(string)
    }

    /// For changes from elsewhere, such as undoing or a sync
    func show(_ new: String) {
        let old = string
        guard new != old, !hasMarkedText() else { return }
        string = new
        page.format()
        if window?.firstResponder === self { setSelectedRange(NSRange(location: Markdown.caret(after: old, became: new), length: 0)) }
    }

    /// What is typed next looks plain until it turns out to be something else.
    func settle() {
        if !hasMarkedText() { typingAttributes = page.attributes([]) }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let keys = event.modifierFlags.intersection([.command, .shift, .option, .control])
        guard window?.firstResponder === self, keys == .command else { return super.performKeyEquivalent(with: event) }
        switch event.charactersIgnoringModifiers {
        case "b": emphasize(.bold)
        case "i": emphasize(.italic)
        default: return super.performKeyEquivalent(with: event)
        }
        return true
    }

    private func emphasize(_ emphasis: Markdown.Emphasis) {
        guard !hasMarkedText() else { return }
        let (new, selection) = Markdown.toggle(emphasis, in: string, at: selectedRange())
        let all = NSRange(location: 0, length: page.storage.length)
        if new != string, shouldChangeText(in: all, replacementString: new) {
            page.storage.replaceCharacters(in: all, with: new)
            didChangeText()
        }
        setSelectedRange(selection)
        settle()
    }

    /// Escape, which would otherwise offer words to complete
    override func cancelOperation(_ sender: Any?) {
        if let escape { escape() } else { window?.makeFirstResponder(nil) }
    }
}
#endif

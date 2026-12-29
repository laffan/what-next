import SwiftUI

/// The caret in the text that has the keyboard. With it, ↑ and ↓ go through a checklist as if its items were lines of one text.
@MainActor
struct Caret {
    #if os(iOS)
    let text: any UIView & UITextInput
    /// Tells one text from another
    let owner: AnyObject

    static var current: Caret? { AppModel.shared.writing.map(Caret.init) }

    private init(_ text: any UIView & UITextInput) {
        self.text = text
        owner = text
    }

    var content: String? { text.textRange(from: text.beginningOfDocument, to: text.endOfDocument).flatMap { text.text(in: $0) } }
    /// Letters are still being put together, as in Japanese, which can need the arrows.
    var isComposing: Bool { text.markedTextRange != nil }

    /// What the places in the text are measured in
    private var space: UIView { text.textInputView ?? text }

    /// In the window. Of a selection, the end that the arrow starts from.
    func place(down: Bool) -> CGRect { rect(down ? text.selectedTextRange?.end : text.selectedTextRange?.start) }
    private func line(last: Bool) -> CGRect { rect(last ? text.endOfDocument : text.beginningOfDocument) }
    private func rect(_ position: UITextPosition?) -> CGRect { position.map { space.convert(text.caretRect(for: $0), to: nil) } ?? .null }

    func put(x: CGFloat, onLastLine last: Bool) {
        let point = space.convert(CGPoint(x: x, y: line(last: last).midY), from: nil)
        if let place = text.closestPosition(to: point) { text.selectedTextRange = text.textRange(from: place, to: place) }
        // The text can be a scroll view itself.
        var around = text.superview
        while let view = around, !(view is UIScrollView) { around = view.superview }
        if let list = around as? UIScrollView { list.scrollRectToVisible(text.convert(text.bounds, to: list), animated: true) }
    }
    #else
    let text: NSTextView
    /// Tells one text from another. Fields can share a single text view, which then works for one after the other.
    let owner: AnyObject

    static var current: Caret? { (Typing.window?.firstResponder as? NSTextView).map(Caret.init) }

    private init(_ text: NSTextView) {
        self.text = text
        owner = text.delegate ?? text
    }

    var content: String? { text.string }
    /// Letters are still being put together, as in Japanese, which can need the arrows.
    var isComposing: Bool { text.hasMarkedText() }

    private var length: Int { text.string.utf16.count }

    /// On the screen. Of a selection, the end that the arrow starts from.
    func place(down: Bool) -> CGRect { rect(down ? NSMaxRange(text.selectedRange()) : text.selectedRange().location) }
    private func line(last: Bool) -> CGRect { rect(last ? length : 0) }
    private func rect(_ index: Int) -> CGRect { text.firstRect(forCharacterRange: NSRange(location: index, length: 0), actualRange: nil) }

    func put(x: CGFloat, onLastLine last: Bool) {
        guard let window = text.window else { return }
        let point = text.convert(window.convertPoint(fromScreen: CGPoint(x: x, y: line(last: last).midY)), from: nil)
        text.setSelectedRange(NSRange(location: text.characterIndexForInsertion(at: point), length: 0))
        let field = owner as? NSView ?? text
        field.scrollToVisible(field.bounds)
    }
    #endif

    /// Whether the caret is on the last line, or on the first, so that the arrow would leave the text
    func leaves(down: Bool) -> Bool {
        let edge = line(last: down)
        return abs(place(down: down).midY - edge.midY) < max(edge.height, 2) / 2
    }
}

import SwiftUI
import WhatNextCore

#if os(iOS)
/// Has the keyboard while nobody is writing, and handles the plain keys and all arrows.
/// Menus alone are not enough: iPadOS uses the arrows itself, to scroll and to move through the sidebar.
struct ListKeys: UIViewRepresentable {
    var isOn: Bool
    /// The selection. After a click on a row, the keys are for the list again.
    var chosen: Set<String>
    @Environment(AppModel.self) private var model

    func makeUIView(context: Context) -> KeyView { KeyView(model: model) }

    func updateUIView(_ view: KeyView, context: Context) {
        view.isOn = isOn
        view.chosen = chosen
    }
}

final class KeyView: UIView, UIGestureRecognizerDelegate {
    private let model: AppModel
    /// Never recognizes anything. It is only asked before every touch.
    private let watcher = UITapGestureRecognizer()
    var isOn = false {
        didSet { if isOn != oldValue { takeKeyboard() } }
    }
    var chosen: Set<String> = [] {
        didSet { if chosen != oldValue, !chosen.isEmpty { takeKeyboard() } }
    }

    init(model: AppModel) {
        self.model = model
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        watcher.delegate = self
    }

    required init?(coder: NSCoder) { fatalError("Not used") }

    override var canBecomeFirstResponder: Bool { isOn }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        takeKeyboard()
        watcher.view?.removeGestureRecognizer(watcher)
        if window != nil { screenView?.addGestureRecognizer(watcher) }
    }

    /// SwiftUI's taps do not tell which keys are held.
    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive event: UIEvent) -> Bool {
        let keys: [(UIKeyModifierFlags, EventModifiers)] = [(.command, .command), (.shift, .shift), (.alternate, .option)]
        model.heldKeys = EventModifiers(keys.filter { event.modifierFlags.contains($0.0) }.map(\.1))
        return false
    }

    /// Only after the current change to the screen, which may be giving the keyboard to a text field.
    private func takeKeyboard() {
        Task { if isOn, !model.isTyping, window != nil { becomeFirstResponder() } }
    }

    override var keyCommands: [UIKeyCommand]? { isOn ? Self.commands : nil }

    private static let commands: [UIKeyCommand] = {
        let up = UIKeyCommand.inputUpArrow, down = UIKeyCommand.inputDownArrow
        let arrows: [UIKeyModifierFlags] = [[], .shift, .alternate, [.alternate, .shift], .command, [.command, .alternate], [.command, .alternate, .control]]
        let others: [(String, UIKeyModifierFlags)] = [
            (UIKeyCommand.inputLeftArrow, .command), (UIKeyCommand.inputRightArrow, .command), (UIKeyCommand.inputEscape, []),
            ("\r", []), (" ", []), ("\u{8}", []), (UIKeyCommand.inputDelete, []), ("a", .command),
        ]
        return (arrows.flatMap { [(up, $0), (down, $0)] } + others).map { input, flags in
            let command = UIKeyCommand(input: input, modifierFlags: flags, action: #selector(pressed))
            command.wantsPriorityOverSystemBehavior = true
            return command
        }
    }()

    @objc private func pressed(_ command: UIKeyCommand) {
        switch command.input {
        case UIKeyCommand.inputUpArrow: arrow(down: false, command.modifierFlags)
        case UIKeyCommand.inputDownArrow: arrow(down: true, command.modifierFlags)
        case UIKeyCommand.inputLeftArrow: model.goBack()
        case UIKeyCommand.inputRightArrow, "\r": model.openSelection()
        case " ": withAnimation { model.newTodo() }
        case UIKeyCommand.inputEscape: model.escape()
        case "a": model.selectAll()
        default: model.deleteSelection()
        }
    }

    private func arrow(down: Bool, _ flags: UIKeyModifierFlags) {
        let extend = flags.contains(.shift), far = flags.contains(.alternate)
        if flags.contains(.control) {
            model.stepInSidebar(down ? 1 : -1)
        } else if flags.contains(.command) {
            model.move(far ? (down ? .bottom : .top) : (down ? .down : .up))
        } else if far {
            model.jump(toEnd: down, extend: extend)
        } else {
            model.step(down ? 1 : -1, extend: extend)
        }
    }
}
#else
/// Gives the arrow keys to the list, whatever was clicked last. A click in the sidebar would otherwise keep them there.
struct ListKeys: NSViewRepresentable {
    /// Whether the arrow points down, and which of ⇧ and ⌥ are held
    var arrow: (_ down: Bool, _ keys: NSEvent.ModifierFlags) -> Void

    func makeNSView(context: Context) -> KeyView { KeyView(arrow: arrow) }
    func updateNSView(_ view: KeyView, context: Context) { view.arrow = arrow }

    final class KeyView: NSView {
        var arrow: (Bool, NSEvent.ModifierFlags) -> Void
        private var monitor: Any?

        init(arrow: @escaping (Bool, NSEvent.ModifierFlags) -> Void) {
            self.arrow = arrow
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { fatalError("Not used") }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                if let self, takes(event) { return nil }
                return event
            }
        }

        /// Not in a panel, which is a window of its own, and not while writing. With ⌘ or ⌃ the arrows belong to the menus and the system.
        private func takes(_ event: NSEvent) -> Bool {
            let keys = event.modifierFlags.intersection([.command, .control, .option, .shift])
            guard event.window === window, keys.isSubset(of: [.option, .shift]), !(window?.firstResponder is NSTextView) else { return false }
            guard event.specialKey == .upArrow || event.specialKey == .downArrow else { return false }
            arrow(event.specialKey == .downArrow, keys)
            return true
        }
    }
}
#endif

import SwiftUI
import WhatNextCore

#if os(iOS)
/// Has the keyboard while nobody is writing, and handles the plain keys and all arrows.
/// Menus alone are not enough: iPadOS uses the arrows itself, to scroll and to move through the sidebar.
///
/// Being the first responder is not enough either. With a keyboard attached, keys go first to what has the focus, and
/// iPadOS gives that to the chosen row in the sidebar, which takes Space, Return, and ⇧ with an arrow for itself.
/// So this also asks for the focus, which takes it off that row. The system ignores that unless this can have the focus.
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
        isAccessibilityElement = false
        focusEffect = nil
        watcher.delegate = self
        NotificationCenter.default.addObserver(self, selector: #selector(focusMoved), name: UIFocusSystem.didUpdateNotification, object: nil)
    }

    required init?(coder: NSCoder) { fatalError("Not used") }

    override var canBecomeFirstResponder: Bool { isOn }
    override var canBecomeFocused: Bool { isOn }

    /// Lets touches through. Turning off `isUserInteractionEnabled` would do that too, but then this could not have the focus.
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool { false }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        takeKeyboard()
        watcher.view?.removeGestureRecognizer(watcher)
        if window != nil { screenController?.view.addGestureRecognizer(watcher) }
    }

    /// SwiftUI's taps do not tell which keys are held.
    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive event: UIEvent) -> Bool {
        let keys: [(UIKeyModifierFlags, EventModifiers)] = [(.command, .command), (.shift, .shift), (.alternate, .option)]
        model.heldKeys = EventModifiers(keys.filter { event.modifierFlags.contains($0.0) }.map(\.1))
        return false
    }

    /// Only after the current change to the screen, which may be giving the keyboard to a text field.
    private func takeKeyboard() {
        Task {
            guard isOn, !model.isTyping, window != nil else { return }
            becomeFirstResponder()
            UIFocusSystem.focusSystem(for: self)?.requestFocusUpdate(to: self)
        }
    }

    /// A tap in the sidebar gives its row the focus. Only rows beside or in this list: menus have rows too, and need their keys.
    @objc private func focusMoved(_ note: Notification) {
        let context = note.userInfo?[UIFocusSystem.focusUpdateContextUserInfoKey] as? UIFocusUpdateContext
        guard isOn, let row = context?.nextFocusedItem as? UICollectionViewCell, let split = screenController?.splitViewController else { return }
        if row.isDescendant(of: split.view) { takeKeyboard() }
    }

    override var keyCommands: [UIKeyCommand]? { isOn ? Self.commands : nil }

    private static let commands: [UIKeyCommand] = {
        let others: [(String, UIKeyModifierFlags)] = [
            (UIKeyCommand.inputLeftArrow, .command), (UIKeyCommand.inputRightArrow, .command), (UIKeyCommand.inputEscape, []),
            ("\r", []), (" ", []), ("\u{8}", []), (UIKeyCommand.inputDelete, []), ("a", .command),
        ]
        let held: [UIKeyModifierFlags] = [[], .shift, .alternate, [.alternate, .shift], .command, [.command, .alternate], [.command, .alternate, .control]]
        return UIKeyCommand.arrows(#selector(pressed), held: held) + others.map { UIKeyCommand.overSystem($0, $1, #selector(pressed)) }
    }()

    @objc private func pressed(_ command: UIKeyCommand) {
        switch command.input {
        case UIKeyCommand.inputUpArrow, UIKeyCommand.inputDownArrow: model.arrow(command)
        case UIKeyCommand.inputLeftArrow: model.goBack()
        case UIKeyCommand.inputRightArrow, "\r": model.openSelection()
        case " ": withAnimation { model.newTodo() }
        case UIKeyCommand.inputEscape: model.escape()
        case "a": model.selectAll()
        default: model.deleteSelection()
        }
    }
}

/// ↑ and ↓ while a checklist item is written. With ⌘ and ⌥⌘ they move it. Alone they go on to the next one, but only
/// when `AppDelegate` finds the caret at the edge of the text.
/// The text would take them all for its caret. So these belong to the split view around it, and come before the text.
struct LineKeys: UIViewRepresentable {
    func makeUIView(context: Context) -> HolderView { HolderView() }
    func updateUIView(_ view: HolderView, context: Context) {}

    final class HolderView: UIView {
        private let commands = UIKeyCommand.arrows(#selector(UISplitViewController.moveLine), held: [.command, [.command, .alternate]]) + [
            UIKeyCommand.overSystem(UIKeyCommand.inputUpArrow, [], #selector(AppDelegate.lineUp)),
            UIKeyCommand.overSystem(UIKeyCommand.inputDownArrow, [], #selector(AppDelegate.lineDown)),
        ]
        private weak var holder: UISplitViewController?

        init() {
            super.init(frame: .zero)
            isUserInteractionEnabled = false
        }

        required init?(coder: NSCoder) { fatalError("Not used") }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            let split = window == nil ? nil : screenController?.splitViewController
            for command in commands {
                holder?.removeKeyCommand(command)
                split?.addKeyCommand(command)
            }
            holder = split
        }
    }
}

extension UISplitViewController {
    @objc fileprivate func moveLine(_ command: UIKeyCommand) { AppModel.shared.arrow(command) }
}

extension UIKeyCommand {
    /// Before the system uses the key to scroll or to move through the sidebar
    fileprivate static func overSystem(_ input: String, _ flags: UIKeyModifierFlags, _ action: Selector) -> UIKeyCommand {
        let command = UIKeyCommand(input: input, modifierFlags: flags, action: action)
        command.wantsPriorityOverSystemBehavior = true
        return command
    }

    /// ↑ and ↓ with each of these held
    fileprivate static func arrows(_ action: Selector, held: [UIKeyModifierFlags]) -> [UIKeyCommand] {
        held.flatMap { [overSystem(inputUpArrow, $0, action), overSystem(inputDownArrow, $0, action)] }
    }
}

extension AppModel {
    fileprivate func arrow(_ command: UIKeyCommand) {
        let down = command.input == UIKeyCommand.inputDownArrow, flags = command.modifierFlags
        let extend = flags.contains(.shift), far = flags.contains(.alternate)
        if flags.contains(.control) {
            stepInSidebar(down ? 1 : -1)
        } else if flags.contains(.command) {
            move(far ? (down ? .bottom : .top) : (down ? .down : .up))
        } else if far {
            jump(toEnd: down, extend: extend)
        } else {
            step(down ? 1 : -1, extend: extend)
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
            Typing.window = window
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                if let self, takes(event) { return nil }
                return event
            }
        }

        /// Not in a panel, which is a window of its own. With ⌘ or ⌃ the arrows belong to the menus and the system.
        private func takes(_ event: NSEvent) -> Bool {
            let keys = event.modifierFlags.intersection([.command, .control, .option, .shift])
            guard event.window === window, keys.isSubset(of: [.option, .shift]) else { return false }
            guard event.specialKey == .upArrow || event.specialKey == .downArrow else { return false }
            let down = event.specialKey == .downArrow
            // While writing they are for the caret, which can go on to the next checklist item.
            if window?.firstResponder is NSTextView { return keys.isEmpty && AppModel.shared.stepLine(down: down) }
            arrow(down, keys)
            return true
        }
    }
}
#endif

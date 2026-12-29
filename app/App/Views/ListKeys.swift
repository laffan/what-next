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
    /// The ⇧ keys that are down, in case an arrow with ⇧ arrives as the command for the arrow alone.
    private var shifts: Set<UIKeyboardHIDUsage> = []

    init(model: AppModel) {
        self.model = model
        super.init(frame: .zero)
        isAccessibilityElement = false
        watcher.delegate = self
    }

    required init?(coder: NSCoder) { fatalError("Not used") }

    override var canBecomeFirstResponder: Bool { isOn }

    /// Lets touches through. Turning off `isUserInteractionEnabled` would do that too, but the system then drops the keys as well.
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
            let screen = screenController
            (screen?.splitViewController ?? screen)?.view.keepListsFromKeyboard()
            becomeFirstResponder()
        }
    }

    override func resignFirstResponder() -> Bool {
        shifts = [] // Letting go of them may no longer be told here
        return super.resignFirstResponder()
    }

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        shifts.formUnion(Self.shifts(in: presses))
        super.pressesBegan(presses, with: event)
    }

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        shifts.subtract(Self.shifts(in: presses))
        super.pressesEnded(presses, with: event)
    }

    override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        shifts.subtract(Self.shifts(in: presses))
        super.pressesCancelled(presses, with: event)
    }

    private static func shifts(in presses: Set<UIPress>) -> [UIKeyboardHIDUsage] {
        presses.compactMap { $0.key?.keyCode }.filter { $0 == .keyboardLeftShift || $0 == .keyboardRightShift }
    }

    override var keyCommands: [UIKeyCommand]? { isOn ? Self.commands : nil }

    private static let commands: [UIKeyCommand] = {
        let others: [(String, UIKeyModifierFlags)] = [
            (UIKeyCommand.inputLeftArrow, .command), (UIKeyCommand.inputRightArrow, .command), (UIKeyCommand.inputEscape, []),
            ("\r", []), (" ", []), ("\u{8}", []), (UIKeyCommand.inputDelete, []), ("a", .command),
        ]
        return UIKeyCommand.arrows(#selector(pressed)) + others.map { UIKeyCommand.overSystem($0, $1, #selector(pressed)) }
    }()

    @objc private func pressed(_ command: UIKeyCommand) {
        switch command.input {
        case UIKeyCommand.inputUpArrow, UIKeyCommand.inputDownArrow: model.arrow(command, shift: !shifts.isEmpty)
        case UIKeyCommand.inputLeftArrow: model.goBack()
        case UIKeyCommand.inputRightArrow, "\r": model.openSelection()
        case " ": withAnimation { model.newTodo() }
        case UIKeyCommand.inputEscape: model.escape()
        case "a": model.selectAll()
        default: model.deleteSelection()
        }
    }
}

/// The arrows for the list while something else has the keyboard, such as the sidebar.
/// A key goes from what has the keyboard up through everything around it, and never to the list beside it.
/// So these belong to the split view, which is around both. Only the arrows: once one has selected something, `ListKeys` takes over.
struct SidebarKeys: UIViewRepresentable {
    /// Never while writing, as the arrows would no longer move the caret
    var isOn: Bool

    func makeUIView(context: Context) -> HolderView { HolderView() }
    func updateUIView(_ view: HolderView, context: Context) { view.isOn = isOn }

    final class HolderView: UIView {
        var isOn = false {
            didSet { if isOn != oldValue { place() } }
        }
        private let commands = UIKeyCommand.arrows(#selector(UISplitViewController.arrowForList))
        private weak var holder: UISplitViewController?

        init() {
            super.init(frame: .zero)
            isUserInteractionEnabled = false
        }

        required init?(coder: NSCoder) { fatalError("Not used") }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            Task { place() } // Once the split view has this column
        }

        private func place() {
            let split = isOn ? screenController?.splitViewController : nil
            guard split !== holder else { return }
            for command in commands {
                holder?.removeKeyCommand(command)
                split?.addKeyCommand(command)
            }
            holder = split
        }
    }
}

extension UIView {
    /// A tap in the sidebar otherwise gives it the keyboard, as iPadOS wants to move through its rows with the arrows.
    fileprivate func keepListsFromKeyboard() {
        if let list = self as? UICollectionView { list.allowsFocus = false } else { subviews.forEach { $0.keepListsFromKeyboard() } }
    }
}

extension UISplitViewController {
    @objc fileprivate func arrowForList(_ command: UIKeyCommand) { AppModel.shared.arrow(command) }
}

extension UIKeyCommand {
    /// Before the system uses the key to scroll or to move through the sidebar
    fileprivate static func overSystem(_ input: String, _ flags: UIKeyModifierFlags, _ action: Selector) -> UIKeyCommand {
        let command = UIKeyCommand(input: input, modifierFlags: flags, action: action)
        command.wantsPriorityOverSystemBehavior = true
        return command
    }

    /// Those with ⇧ come first, as the ones without it seem to match as well.
    fileprivate static func arrows(_ action: Selector) -> [UIKeyCommand] {
        let held: [UIKeyModifierFlags] = [[.alternate, .shift], .shift, .alternate, [], .command, [.command, .alternate], [.command, .alternate, .control]]
        return held.flatMap { [overSystem(inputUpArrow, $0, action), overSystem(inputDownArrow, $0, action)] }
    }
}

extension AppModel {
    fileprivate func arrow(_ command: UIKeyCommand, shift: Bool = false) {
        let down = command.input == UIKeyCommand.inputDownArrow, flags = command.modifierFlags
        let extend = shift || flags.contains(.shift), far = flags.contains(.alternate)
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

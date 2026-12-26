#if os(iOS)
import SwiftUI
import WhatNextCore

/// Has the keyboard while nobody is writing, and handles the plain keys and all arrows.
/// Menus alone are not enough: iPadOS uses the arrows itself, to scroll and to move through the sidebar.
struct ListKeys: UIViewRepresentable {
    var isOn: Bool
    @Environment(AppModel.self) private var model

    func makeUIView(context: Context) -> KeyView { KeyView(model: model) }
    func updateUIView(_ view: KeyView, context: Context) { view.isOn = isOn }
}

final class KeyView: UIView {
    private let model: AppModel
    var isOn = false {
        didSet { if isOn != oldValue { takeKeyboard() } }
    }

    init(model: AppModel) {
        self.model = model
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
    }

    required init?(coder: NSCoder) { fatalError("Not used") }

    override var canBecomeFirstResponder: Bool { isOn }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        takeKeyboard()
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
#endif

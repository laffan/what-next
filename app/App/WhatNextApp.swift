import SwiftUI
import WhatNextCore

@main
struct WhatNextApp: App {
    @State private var model = AppModel.shared
    @Environment(\.scenePhase) private var phase
    #if os(macOS)
    @NSApplicationDelegateAdaptor(MacAppDelegate.self) private var delegate
    #else
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    #endif

    var body: some Scene {
        #if os(macOS)
        Window("What Next", id: "main") { RootView().environment(model).frame(minWidth: 640, minHeight: 420) }
            .defaultSize(width: 980, height: 700)
            .commands { AppCommands(model: model) }
        Settings { SettingsView().environment(model).frame(width: 460, height: 480) }
        #else
        WindowGroup { RootView().environment(model) }
            .commands { AppCommands(model: model) }
            .backgroundTask(.appRefresh(BackgroundSync.identifier)) {
                await BackgroundSync.schedule()
                await AppModel.shared.syncAndWait()
            }
            .onChange(of: phase) { _, phase in
                if phase == .background { BackgroundSync.schedule() }
            }
        #endif
    }
}

#if os(iOS)
import BackgroundTasks

final class AppDelegate: UIResponder, UIApplicationDelegate {
    /// The system's own Find has the keys ⌘F and ⌘E, and drops others that want them. So these two replace it.
    /// Its own Undo knows only what was typed in one text while that is being written.
    override func buildMenu(with builder: UIMenuBuilder) {
        super.buildMenu(with: builder)
        guard builder.system == .main else { return }
        builder.remove(menu: .undoRedo)
        let steps = [UIKeyCommand(title: "Undo", action: #selector(undoStep), input: "z", modifierFlags: .command),
                     UIKeyCommand(title: "Redo", action: #selector(redoStep), input: "z", modifierFlags: [.command, .shift])]
        for step in steps { step.wantsPriorityOverSystemBehavior = true } // Before the text that is being written
        builder.insertChild(UIMenu(options: .displayInline, children: steps), atStartOfMenu: .edit)
        builder.remove(menu: .find)
        builder.insertChild(UIMenu(options: .displayInline, children: [
            UIKeyCommand(title: "Quick Find…", action: #selector(quickFind), input: "f", modifierFlags: .command),
            UIKeyCommand(title: "This Evening", action: #selector(thisEvening), input: "e", modifierFlags: .command),
        ]), atEndOfMenu: .edit)
    }

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        let model = AppModel.shared
        return switch action {
        case #selector(quickFind): model.panel == nil
        case #selector(thisEvening): model.panel == nil && !model.targets.isEmpty
        // The Post-it has a button for this, which knows what was changed there.
        case #selector(undoStep): model.panel != .postIt && (isTypingInPanel || model.undoManager?.canUndo == true)
        case #selector(redoStep): model.panel != .postIt && (isTypingInPanel || model.undoManager?.canRedo == true)
        // Otherwise the text gets the key, and moves its caret.
        case #selector(lineUp): model.lineBeside(down: false) != nil
        case #selector(lineDown): model.lineBeside(down: true) != nil
        default: super.canPerformAction(action, withSender: sender)
        }
    }

    /// What is typed in a panel is not part of the history, so there these are for the text.
    private var isTypingInPanel: Bool { AppModel.shared.panel != nil && AppModel.shared.isTyping }

    @objc private func undoStep() {
        if isTypingInPanel { UIApplication.shared.sendAction(#selector(UIResponder.undoText), to: nil, from: nil, for: nil) } else { AppModel.shared.undo() }
    }

    @objc private func redoStep() {
        if isTypingInPanel { UIApplication.shared.sendAction(#selector(UIResponder.redoText), to: nil, from: nil, for: nil) } else { AppModel.shared.redo() }
    }

    /// From one checklist item to the next, for `LineKeys`
    @objc func lineUp() { AppModel.shared.stepLine(down: false) }
    @objc func lineDown() { AppModel.shared.stepLine(down: true) }

    @objc private func quickFind() { AppModel.shared.panel = .quickFind }
    @objc private func thisEvening() { AppModel.shared.scheduleEvening() }
}

extension UIResponder {
    /// Sent to nobody in particular, these reach the text that has the keyboard.
    @objc fileprivate func undoText() { undoManager?.undo() }
    @objc fileprivate func redoText() { undoManager?.redo() }
}

@MainActor
enum BackgroundSync {
    nonisolated static let identifier = "sync"

    /// iOS decides the actual time from how often the app is used.
    static func schedule() {
        guard AppModel.shared.connection != nil else { return }
        let request = BGAppRefreshTaskRequest(identifier: identifier)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 30 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }
}
#endif

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var phase
    #if os(iOS)
    @Environment(\.undoManager) private var undoManager
    @Environment(\.horizontalSizeClass) private var width
    #endif

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            Sidebar()
        } detail: {
            NavigationStack {
                if let destination = model.destination {
                    ListScreen(destination: destination).id(destination)
                } else {
                    Text("Choose a list").foregroundStyle(.secondary)
                }
            }
        }
        .sheet(item: $model.panel) { PanelView(panel: $0).environment(model) }
        .alert("Something went wrong", isPresented: Binding(get: { model.message != nil }, set: { if !$0 { model.message = nil } })) {
            Button("OK") {}
        } message: {
            Text(model.message ?? "")
        }
        .onOpenURL { model.open($0) }
        #if os(iOS)
        .onReceive(NotificationCenter.default.publisher(for: UITextField.textDidBeginEditingNotification)) { typing(in: $0.object) }
        .onReceive(NotificationCenter.default.publisher(for: UITextView.textDidBeginEditingNotification)) { typing(in: $0.object) }
        .onReceive(NotificationCenter.default.publisher(for: UITextField.textDidEndEditingNotification)) { _ in model.isTyping = false }
        .onReceive(NotificationCenter.default.publisher(for: UITextView.textDidEndEditingNotification)) { _ in model.isTyping = false }
        .onChange(of: undoManager, initial: true) { model.undoManager = undoManager }
        #endif
        .onAppear {
            #if os(iOS)
            if width == .regular, model.destination == nil { model.destination = .list(.today) }
            #else
            if model.destination == nil { model.destination = .list(.today) }
            #endif
        }
        .task(id: phase) {
            guard phase == .active else { return }
            model.becameActive()
            #if os(iOS)
            await model.poll()
            #endif
        }
    }

    #if os(iOS)
    private func typing(in text: Any?) {
        model.isTyping = true
        model.writing = text as? any UIView & UITextInput
    }
    #endif
}

struct AppCommands: Commands {
    var model: AppModel
    #if os(macOS)
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    #endif

    /// Nothing while a panel is open, so its shortcuts and text fields do not act on the list behind it
    private var ids: [String] { model.panel == nil ? model.targets : [] }

    private func item(_ title: String, _ key: KeyEquivalent, _ modifiers: EventModifiers = .command, _ action: @escaping () -> Void) -> some View {
        Button(title, action: action).keyboardShortcut(key, modifiers: modifiers).disabled(ids.isEmpty)
    }

    /// Keys that a text field or an open panel also uses
    private var busy: Bool { model.isTyping || model.panel != nil }

    private func move(_ title: String, _ key: KeyEquivalent, _ modifiers: EventModifiers, _ step: MoveStep) -> some View {
        Button(title) {
            #if os(macOS)
            if model.movableLine == nil, modifiers == .command, Typing.passes(step == .up ? #selector(NSResponder.moveToBeginningOfDocument(_:)) : #selector(NSResponder.moveToEndOfDocument(_:))) { return }
            #endif
            model.move(step)
        }
        .keyboardShortcut(key, modifiers: modifiers).disabled(model.movableLine == nil && (ids.isEmpty || !model.canMove || busy))
    }

    var body: some Commands {
        #if os(macOS)
        let _ = (MenuBar.shared.openMainWindow = { [openWindow] in openWindow(id: "main") })
        let _ = (MenuBar.shared.openSettingsWindow = { [openSettings] in openSettings() })
        #endif
        CommandGroup(replacing: .newItem) {
            Button("New To-Do") { model.newTodo() }.keyboardShortcut("n")
            Button("New Project") { model.newProject() }.keyboardShortcut("n", modifiers: [.command, .option])
            Button("New Area") { model.newArea() }
            if case .project(let id)? = model.destination {
                Button("New Heading") { model.newHeading(in: id) }.keyboardShortcut("n", modifiers: [.command, .shift])
            }
            Divider()
            Button("Sync Now") { model.sync() }.disabled(model.connection == nil)
        }
        #if os(macOS)
        // The system's own two know only what was typed in one text, while that is being written.
        CommandGroup(replacing: .undoRedo) {
            Button(model.undoTitles.undo) { if !Typing.steps(Selector(("undo:"))), model.panel != .postIt { model.undo() } }.keyboardShortcut("z")
            Button(model.undoTitles.redo) { if !Typing.steps(Selector(("redo:"))), model.panel != .postIt { model.redo() } }.keyboardShortcut("z", modifiers: [.command, .shift])
        }
        CommandGroup(after: .textEditing) {
            Button("Quick Find…") { model.panel = .quickFind }.keyboardShortcut("f")
        }
        #endif
        CommandMenu("Items") {
            item("Mark as Completed", "k") { model.setStatus(.completed, of: ids) }
            item("Mark as Canceled", "k", [.command, .option]) { model.setStatus(.canceled, of: ids) }
            Divider()
            item("Today", "t") { model.schedule(ids, .on(model.snapshot.today)) }
            #if os(macOS)
            item("This Evening", "e") { model.scheduleEvening() }
            #endif
            item("Anytime", "r") { model.schedule(ids, .anytime) }
            item("Someday", "o") { model.schedule(ids, .someday) }
            item("When…", "s") { model.panel = .when(ids) }
            item("Deadline…", "d", [.command, .shift]) { model.panel = .deadline(ids) }
            Divider()
            item("Tags…", "t", [.command, .shift]) { model.panel = .tags(ids) }
            item("Move…", "m", [.command, .shift]) { model.panel = .move(ids) }
            item("Repeat…", "r", [.command, .shift]) { if let id = ids.first, ids.count == 1 { model.panel = .repeating(id) } }
            Divider()
            Button("Close To-Do") { model.closeEditor() }.keyboardShortcut(.return).disabled(model.expanded == nil || model.panel != nil)
            item("Duplicate", "d") { model.duplicate(ids) }
            // Not for an open to-do: there, ⌘⌫ deletes text.
            Button("Move to Trash") { model.deleteSelection() }.keyboardShortcut(.delete).disabled(model.selection.isEmpty || ids.isEmpty)
            Divider()
            move("Move Up", .upArrow, .command, .up)
            move("Move Down", .downArrow, .command, .down)
            move("Move to Top", .upArrow, [.command, .option], .top)
            move("Move to Bottom", .downArrow, [.command, .option], .bottom)
        }
        CommandMenu("Go") {
            Button("Back") {
                #if os(macOS)
                if Typing.passes(#selector(NSResponder.moveToLeftEndOfLine(_:))) { return }
                #endif
                model.goBack()
            }
            .keyboardShortcut(.leftArrow).disabled(model.history.isEmpty || busy)
            Button("Open Selected") {
                #if os(macOS)
                if Typing.passes(#selector(NSResponder.moveToRightEndOfLine(_:))) { return }
                #endif
                model.openSelection()
            }
            .keyboardShortcut(.rightArrow).disabled(model.selection.count != 1 || busy)
            item("Show in Project or Area", "l") { model.showInParent() }
            Button("Previous in Sidebar") { model.stepInSidebar(-1) }.keyboardShortcut(.upArrow, modifiers: [.command, .control, .option]).disabled(busy)
            Button("Next in Sidebar") { model.stepInSidebar(1) }.keyboardShortcut(.downArrow, modifiers: [.command, .control, .option]).disabled(busy)
            Divider()
            ForEach(Array(ListKind.allCases.enumerated()), id: \.element) { index, list in
                Button(list.title) { model.show(.list(list)) }.keyboardShortcut(KeyEquivalent(Character("\(index + 1)")))
            }
            Divider()
            Button("Post-it") { model.panel = .postIt }.keyboardShortcut("8")
        }
    }
}

#if os(macOS)
import AppKit
import Carbon.HIToolbox
import SwiftUI
import WhatNextCore

final class MacAppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        QuickEntry.shared.updateHotKey()
        MenuBar.shared.start()
        Task { await AppModel.shared.poll() }
    }

    // The menu bar, Quick Entry and reminders keep working after the window closes.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// Opening the app once more, from the Finder or Spotlight
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if hasVisibleWindows || sender.windows.contains(where: { $0.isMiniaturized }) { return true }
        MenuBar.shared.showMainWindow()
        return false
    }
}

/// A small floating window that adds a to-do from any app.
@MainActor
final class QuickEntry {
    static let shared = QuickEntry()
    static let settingKey = "quickEntryHotKey"

    private var hotKey: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private var panel: NSPanel?
    private var previousApp: NSRunningApplication?

    func updateHotKey() {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        hotKey = nil
        guard UserDefaults.standard.object(forKey: Self.settingKey) as? Bool ?? true else { return }
        if handler == nil {
            var pressed = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
                // Carbon delivers hot keys on the main thread.
                MainActor.assumeIsolated { QuickEntry.shared.toggle() }
                return noErr
            }, 1, &pressed, nil, &handler)
        }
        let id = EventHotKeyID(signature: 0x574E_5854, id: 1) // "WNXT"
        RegisterEventHotKey(UInt32(kVK_Space), UInt32(controlKey), id, GetApplicationEventTarget(), 0, &hotKey)
    }

    private func toggle() {
        if panel?.isVisible == true { close() } else { open() }
    }

    func open() {
        guard panel?.isVisible != true else { return }
        previousApp = NSWorkspace.shared.frontmostApplication
        let panel = Panel(contentRect: NSRect(x: 0, y: 0, width: 480, height: 200),
                          styleMask: [.titled, .fullSizeContentView, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isReleasedWhenClosed = false
        panel.contentView = NSHostingView(rootView: QuickEntryView(close: { [weak self] in self?.close() }).environment(AppModel.shared))
        panel.center()
        panel.makeKeyAndOrderFront(nil)
        self.panel = panel
    }

    private func close() {
        panel?.close()
        panel = nil
        previousApp?.activate()
    }

    private final class Panel: NSPanel {
        override var canBecomeKey: Bool { true }
    }
}

private struct QuickEntryView: View {
    var close: () -> Void
    @Environment(AppModel.self) private var model
    @State private var title = ""
    @State private var notes = ""
    @State private var when = ""
    @State private var place: String?
    @FocusState private var focused: Bool

    private var day: Day? { DateParser.parse(when, today: model.snapshot.today) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField("New To-Do", text: $title).textFieldStyle(.plain).font(.title3).focused($focused).onSubmit(save)
            NotesField(text: $notes, escape: close)
            HStack {
                Picker("List", selection: $place) {
                    Text("Inbox").tag(String?.none)
                    ForEach(model.snapshot.sidebar) { Text($0.displayTitle).tag(String?.some($0.id)) }
                }
                .labelsHidden().fixedSize()
                TextField("When", text: $when).frame(width: 110).onSubmit(save)
                if let day { Text(day.label(today: model.snapshot.today)).foregroundStyle(.secondary) }
                Spacer()
                Button("Cancel", action: close).keyboardShortcut(.cancelAction)
                Button("Save", action: save).keyboardShortcut(.defaultAction).disabled(title.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 480)
        .onAppear { focused = true }
    }

    private func save() {
        guard !title.isEmpty, when.isEmpty || day != nil else { return }
        let target = model.snapshot[place]
        var item = model.snapshot.newTodo(in: target.map { $0.kind == .area ? .area($0.id) : .project($0.id) } ?? .list(.inbox))
        item.title = title
        item.notes = notes
        if let day { item.schedule(.on(day)) }
        model.add(item)
        close()
    }
}
#endif

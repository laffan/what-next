#if os(macOS)
import AppKit
import Observation
import SwiftUI
import WhatNextCore

/// The app's place in the menu bar, where it goes on after its window closes. It is in the Dock only while a window is open.
///
/// Not SwiftUI's MenuBarExtra: with one of those, macOS 26 quits the app when its icon is turned off in System Settings.
@MainActor
final class MenuBar: NSObject, NSWindowDelegate {
    static let shared = MenuBar()
    static let settingKey = "menuBarShowsNext"

    /// Only SwiftUI can open these. The app's menus hand them over, because they are there from the start.
    var openMainWindow: () -> Void = {}
    var openSettingsWindow: () -> Void = {}

    private var icon: NSStatusItem?
    private var panel: NSPanel?
    private var closed = Date.distantPast

    func start() {
        let icon = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        icon.autosaveName = "what-next"
        icon.button?.image = NSImage(systemSymbolName: "checklist", accessibilityDescription: "What Next")
        icon.button?.setAccessibilityIdentifier("menu-bar-icon")
        icon.button?.target = self
        icon.button?.action = #selector(toggle)
        self.icon = icon
        watch()
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.willCloseNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(windowsChanged), name: name, object: nil)
        }
        // The window that was closed when the app quit may stay closed.
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1))
            MenuBar.shared.updateDock()
        }
    }

    // MARK: The next to-do

    private func watch() {
        withObservationTracking { showNext() } onChange: { Task { @MainActor in MenuBar.shared.watch() } }
    }

    /// Put the next to-do beside the icon, if the setting asks for it.
    func showNext() {
        let next = AppModel.shared.snapshot.next
        guard let button = icon?.button else { return }
        let title = UserDefaults.standard.bool(forKey: Self.settingKey) ? next?.title ?? "" : ""
        // macOS hides an icon that does not fit, so a long title is cut.
        button.title = title.count > 32 ? title.prefix(31).trimmingCharacters(in: .whitespaces) + "…" : title
        button.imagePosition = title.isEmpty ? .imageOnly : .imageLeading
        button.toolTip = title.isEmpty ? "What Next" : title
    }

    // MARK: Today

    @objc private func toggle() {
        // The click that closes the panel by taking its focus is not meant to open it again.
        if panel != nil { close() } else if closed.timeIntervalSinceNow < -0.3 { open() }
    }

    private func open() {
        AppModel.shared.becameActive()
        // It takes the keyboard without bringing the app, and with it the window, to the front.
        let panel = TodayPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.delegate = self
        let glass = NSVisualEffectView()
        glass.material = .popover
        glass.state = .active
        glass.wantsLayer = true
        glass.layer?.cornerRadius = 12
        glass.layer?.masksToBounds = true
        let menu = TodayMenu(resize: { size in Task { @MainActor in MenuBar.shared.place(size) } }).environment(AppModel.shared)
        let content = NSHostingView(rootView: menu.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top))
        content.sizingOptions = [] // The panel follows the size that the view reports.
        content.autoresizingMask = [.width, .height]
        glass.addSubview(content)
        panel.contentView = glass
        self.panel = panel
        place(NSHostingController(rootView: menu).sizeThatFits(in: CGSize(width: 300, height: 2000)))
        panel.makeKeyAndOrderFront(nil)
    }

    /// Under the icon, and always inside the screen
    private func place(_ size: CGSize) {
        guard let panel, let button = icon?.button, let bar = button.window, size.width > 0, size.height > 0 else { return }
        let under = bar.convertToScreen(button.convert(button.bounds, to: nil))
        let screen = (bar.screen ?? NSScreen.main)?.visibleFrame ?? under
        let x = min(max(under.minX, screen.minX + 8), screen.maxX - size.width - 8)
        panel.setFrame(NSRect(x: x, y: under.minY - size.height - 6, width: size.width, height: size.height), display: true)
        panel.invalidateShadow()
    }

    func close() {
        guard let panel else { return }
        self.panel = nil
        closed = .now
        panel.close()
    }

    func windowDidResignKey(_ notification: Notification) { close() }

    private final class TodayPanel: NSPanel {
        override var canBecomeKey: Bool { true }
        /// Escape
        override func cancelOperation(_ sender: Any?) { MenuBar.shared.close() }
    }

    // MARK: Windows and the Dock

    func showMainWindow() { show(openMainWindow) }
    func showSettings() { show(openSettingsWindow) }

    private func show(_ open: () -> Void) {
        close()
        // Without a place in the Dock, windows open behind those of other apps, and there are no menus.
        NSApp.setActivationPolicy(.regular)
        open()
        Task { @MainActor in NSApp.activate(ignoringOtherApps: true) }
    }

    /// Panels do not count: when one closes to make way for the window, the window is not there yet.
    @objc private func windowsChanged(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window.canBecomeMain else { return }
        let closing = notification.name == NSWindow.willCloseNotification ? window : nil
        Task { @MainActor in MenuBar.shared.updateDock(without: closing) }
    }

    private func updateDock(without closing: NSWindow? = nil) {
        guard !NSApp.isHidden else { return }
        let hasWindow = NSApp.windows.contains { $0 !== closing && $0.canBecomeMain && ($0.isVisible || $0.isMiniaturized) }
        // System Settings can turn the icon off. Then the Dock is the only way back to the app.
        let policy: NSApplication.ActivationPolicy = hasWindow || icon?.isVisible != true ? .regular : .accessory
        if NSApp.activationPolicy() != policy { NSApp.setActivationPolicy(policy) }
    }
}

/// Today in short, under the icon in the menu bar. A click on a to-do shows it in the window.
private struct TodayMenu: View {
    var resize: (CGSize) -> Void
    @Environment(AppModel.self) private var model

    var body: some View {
        let rows = model.snapshot.rows(for: .list(.today))
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                Image(systemName: ListKind.today.symbol).foregroundStyle(ListKind.today.color).accessibilityHidden(true)
                Text(ListKind.today.title).fontWeight(.semibold)
                Spacer()
                Menu("More", systemImage: "ellipsis") {
                    Button("Settings…") { MenuBar.shared.showSettings() }
                    Divider()
                    Button("Quit What Next") { NSApp.terminate(nil) }
                }
                .labelStyle(.iconOnly).menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).foregroundStyle(.secondary).fixedSize()
            }
            if rows.isEmpty {
                Text("Nothing more for today.").foregroundStyle(.secondary)
            } else if rows.count > 12 {
                ScrollView { list(rows) }.frame(height: 330)
            } else {
                list(rows)
            }
            Divider()
            HStack {
                Button("New To-Do", systemImage: "plus") {
                    MenuBar.shared.close()
                    QuickEntry.shared.open()
                }
                Spacer()
                Button("Open What Next") { MenuBar.shared.showMainWindow() }
            }
            .buttonStyle(.plain).foregroundStyle(.secondary)
        }
        .font(.system(size: Metrics.events))
        .padding(14).frame(width: 300).fixedSize()
        .onGeometryChange(for: CGSize.self) { $0.size } action: { resize($0) }
    }

    private func list(_ rows: [Row]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(rows) { row in
                if let item = row.item { line(item) } else { Text("This Evening").fontWeight(.semibold).padding(.top, 10).padding(.bottom, 4) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func line(_ item: Item) -> some View {
        HStack(spacing: 9) {
            if item.kind == .project { ProgressCircle(project: item) } else { Checkbox(item: item) { withAnimation { model.toggle(item) } } }
            Button {
                MenuBar.shared.showMainWindow()
                if item.kind == .project {
                    model.show(.project(item.id))
                } else {
                    model.show(.list(.today))
                    model.selection = [item.id]
                }
            } label: {
                HStack(spacing: 6) {
                    Text(item.displayTitle).lineLimit(1).foregroundStyle(item.isOpen ? .primary : .secondary)
                    Spacer(minLength: 0)
                    DeadlineLabel(item: item)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .frame(height: 26)
    }
}
#endif

#if os(iOS)
import SwiftUI
import WhatNextCore

/// What can be done with the chosen to-dos, on one tray at the lower edge of the screen.
struct SelectionTray: View {
    var ids: [String]
    @Environment(AppModel.self) private var model

    var body: some View {
        let items = ids.compactMap(model.item)
        HStack(spacing: 0) {
            if model.destination == .list(.trash) {
                Button { withAnimation { model.putBack(ids) } } label: {
                    Label("Put Back", systemImage: "arrow.uturn.backward").frame(maxWidth: .infinity, minHeight: 52).contentShape(Rectangle())
                }
            } else {
                button("When", "calendar") { model.panel = .when(ids) }
                button("Move", "arrow.right") { model.panel = .move(ids) }
                button("Tags", "tag") { model.panel = .tags(ids) }
                if items.isEmpty || items.contains(where: \.isOpen) {
                    button("Complete", "checkmark") { withAnimation { model.setStatus(.completed, of: ids) } }
                } else {
                    button("Reopen", "arrow.uturn.backward") { withAnimation { model.setStatus(.open, of: ids) } }
                }
                button("Trash", "trash") { withAnimation { model.trash(ids) } }
                Menu { TodoMenu(ids: ids) } label: { icon("More", "ellipsis") }.menuStyle(.button).menuIndicator(.hidden)
            }
        }
        .buttonStyle(.plain).disabled(ids.isEmpty)
        .padding(.horizontal, 8)
        .background(.regularMaterial, in: Capsule())
        .overlay { Capsule().strokeBorder(Color.primary.opacity(0.08)) }
        .shadow(color: .black.opacity(0.12), radius: 8, y: 2)
        .frame(maxWidth: 440)
        .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 12)
        .accessibilityElement(children: .contain).accessibilityIdentifier("selection-tray")
    }

    private func button(_ title: String, _ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { icon(title, symbol) }
    }

    private func icon(_ title: String, _ symbol: String) -> some View {
        Label(title, systemImage: symbol).labelStyle(.iconOnly).font(.system(size: 19))
            .frame(maxWidth: .infinity, minHeight: 52).contentShape(Rectangle())
    }
}
#endif

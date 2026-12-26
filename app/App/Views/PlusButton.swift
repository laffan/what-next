#if os(iOS)
import SwiftUI

/// The big button for a new to-do. A tap adds one at the top of the list. Dragged into the list, it adds one where it is let go.
struct PlusButton: View {
    var add: () -> Void
    /// Where the finger is while it drags the button, in global coordinates. Nil once it is back at the start, which cancels, or gone.
    var drag: (CGPoint?) -> Void
    var drop: () -> Void
    @GestureState private var offset: CGSize? = nil
    /// Whether this touch has left the start, after which coming back is no longer a tap
    @State private var left = false

    private let side: CGFloat = 60

    private func isAway(_ offset: CGSize) -> Bool { hypot(offset.width, offset.height) > side / 2 }

    var body: some View {
        Image(systemName: "plus").font(.system(size: 28, weight: .medium)).foregroundStyle(.white)
            .frame(width: side, height: side)
            .background(Color.blue, in: Circle())
            .shadow(color: .black.opacity(0.25), radius: offset == nil ? 5 : 10, y: 3)
            .scaleEffect(offset == nil ? 1 : 1.1)
            .contentShape(Circle())
            .offset(offset ?? .zero)
            .animation(.spring(duration: 0.3), value: offset == nil)
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .global)
                    .updating($offset) { value, offset, _ in offset = value.translation }
                    .onChanged { value in
                        if isAway(value.translation) { left = true }
                        drag(isAway(value.translation) ? value.location : nil)
                    }
                    .onEnded { value in
                        if isAway(value.translation) { drop() } else if !left { add() }
                    }
            )
            .onChange(of: offset == nil) { _, lifted in
                // The system can take a touch away without ending the gesture. After an end, onEnded goes first.
                if lifted { Task { left = false; drag(nil) } }
            }
            .accessibilityElement()
            .accessibilityLabel("New To-Do")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { add() }
    }
}

/// The plus on the right of the screen's lower edge, and a quiet button on the left.
struct BottomButtons<Leading: View>: View {
    var plus: PlusButton
    @ViewBuilder var leading: Leading

    var body: some View {
        HStack(alignment: .bottom) {
            leading.buttonStyle(.plain)
            Spacer(minLength: 0)
            plus
        }
        .padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 12)
    }
}

/// The label of the quiet button, on a circle of its own because the list scrolls under it
struct RoundLabel: View {
    var title: String
    var symbol: String

    var body: some View {
        Label(title, systemImage: symbol).labelStyle(.iconOnly).font(.system(size: 18))
            .frame(width: 44, height: 44)
            .background(.regularMaterial, in: Circle())
            .contentShape(Circle())
    }
}

/// Space that opens above a row while the plus is over it
struct DropGap: ViewModifier {
    var isOpen: Bool

    func body(content: Content) -> some View {
        content
            .padding(.top, isOpen ? 44 : 0)
            .background(alignment: .top) {
                if isOpen { RoundedRectangle(cornerRadius: 8).fill(Color.blue.opacity(0.15)).frame(height: 36).padding(.top, 4) }
            }
    }
}
#endif

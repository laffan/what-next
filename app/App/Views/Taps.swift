import SwiftUI

/// Where the rows of a list are on screen, in global coordinates. Not observed, so scrolling does not draw anything again.
final class RowFrames<ID: Hashable> {
    private var frames: [ID: CGRect] = [:]

    subscript(id: ID) -> CGRect? {
        get { frames[id] }
        set { frames[id] = newValue }
    }

    /// The row at a height. Rows have some space between them, which belongs to the nearest.
    func nearest(to y: CGFloat) -> ID? {
        let row = frames.min { abs($0.value.midY - y) < abs($1.value.midY - y) }
        return row.flatMap { abs($0.value.midY - y) <= $0.value.height / 2 + 14 ? $0.key : nil }
    }
}

extension View {
    func reportsFrame<ID: Hashable>(of id: ID, to frames: RowFrames<ID>) -> some View {
        onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frames[id] = $0 }
            .onDisappear { frames[id] = nil }
    }

    /// Reports taps anywhere in this view but outside the open to-do, in global coordinates, without taking them from what was tapped.
    /// A tap gesture on a list would keep the buttons and menus in its rows from working.
    func watchesTaps(_ isActive: Bool, outside card: OpenCard, action: @escaping (CGPoint) -> Void) -> some View {
        background {
            GeometryReader { geometry in
                TapWatcher(isActive: isActive, card: card) { point in
                    let origin = geometry.frame(in: .global).origin
                    action(CGPoint(x: origin.x + point.x, y: origin.y + point.y))
                }
            }
        }
    }
}

/// Where the open to-do is at the moment of a tap. `RowFrames` can be behind for a row that has grown or was scrolled.
@MainActor
final class OpenCard {
    // Only those on screen. The list can make a row twice, and then takes one of them away again.
    #if os(iOS)
    fileprivate var areas: Set<UIView> = []

    func contains(_ tap: UIGestureRecognizer) -> Bool { areas.contains { $0.bounds.contains(tap.location(in: $0)) } }
    #else
    fileprivate var areas: Set<NSView> = []

    func contains(_ click: NSEvent) -> Bool { areas.contains { $0.window === click.window && $0.bounds.contains($0.convert(click.locationInWindow, from: nil)) } }
    #endif
}

#if os(iOS)
/// Behind the open to-do, to tell its card where it is
struct CardArea: UIViewRepresentable {
    var card: OpenCard

    func makeUIView(context: Context) -> AreaView { AreaView(card: card) }
    func updateUIView(_ view: AreaView, context: Context) {}

    final class AreaView: UIView {
        /// Which has this view while it is on screen
        private weak var card: OpenCard?

        init(card: OpenCard) {
            self.card = card
            super.init(frame: .zero)
            isUserInteractionEnabled = false
        }

        required init?(coder: NSCoder) { fatalError("Not used") }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window != nil { card?.areas.insert(self) } else { card?.areas.remove(self) }
        }
    }
}

extension UIView {
    /// What controls the whole screen that this view is on
    var screenController: UIViewController? {
        var responder: UIResponder? = self
        while let current = responder, !(current is UIViewController) { responder = current.next }
        return responder as? UIViewController
    }
}

private struct TapWatcher: UIViewRepresentable {
    var isActive: Bool
    var card: OpenCard
    var action: (CGPoint) -> Void

    func makeUIView(context: Context) -> WatcherView { WatcherView(card: card) }

    func updateUIView(_ view: WatcherView, context: Context) {
        view.onTap = action
        view.recognizer.isEnabled = isActive
    }

    final class WatcherView: UIView, UIGestureRecognizerDelegate {
        var onTap: (CGPoint) -> Void = { _ in }
        let recognizer = UITapGestureRecognizer()
        private let card: OpenCard

        init(card: OpenCard) {
            self.card = card
            super.init(frame: .zero)
            isUserInteractionEnabled = false
            recognizer.cancelsTouchesInView = false
            recognizer.delegate = self
            recognizer.addTarget(self, action: #selector(tapped))
        }

        required init?(coder: NSCoder) { fatalError("Not used") }

        /// On the screen's own view: menus and sheets are outside it, so taps in them do not count.
        override func didMoveToWindow() {
            super.didMoveToWindow()
            recognizer.view?.removeGestureRecognizer(recognizer)
            if window != nil { screenController?.view.addGestureRecognizer(recognizer) }
        }

        @objc private func tapped() { if !card.contains(recognizer) { onTap(recognizer.location(in: self)) } }

        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }
}
#else
/// Behind the open to-do, to tell its card where it is
struct CardArea: NSViewRepresentable {
    var card: OpenCard

    func makeNSView(context: Context) -> AreaView { AreaView(card: card) }
    func updateNSView(_ view: AreaView, context: Context) {}

    final class AreaView: NSView {
        /// Which has this view while it is on screen
        private weak var card: OpenCard?

        init(card: OpenCard) {
            self.card = card
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { fatalError("Not used") }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil { card?.areas.insert(self) } else { card?.areas.remove(self) }
        }

        /// Clicks are for the list.
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}

private struct TapWatcher: NSViewRepresentable {
    var isActive: Bool
    var card: OpenCard
    var action: (CGPoint) -> Void

    func makeNSView(context: Context) -> WatcherView { WatcherView(card: card) }

    func updateNSView(_ view: WatcherView, context: Context) {
        view.onTap = action
        view.isActive = isActive
    }

    final class WatcherView: NSView {
        var onTap: (CGPoint) -> Void = { _ in }
        var isActive = false
        private let card: OpenCard
        private var monitor: Any?

        init(card: OpenCard) {
            self.card = card
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { fatalError("Not used") }

        override var isFlipped: Bool { true }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
                if let self, isActive, event.window === window, !card.contains(event) {
                    let point = convert(event.locationInWindow, from: nil)
                    // Afterwards, so that the click still lands on what was under it.
                    if bounds.contains(point) { DispatchQueue.main.async { self.onTap(point) } }
                }
                return event
            }
        }
    }
}
#endif

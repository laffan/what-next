import SwiftUI

/// The row that is being swiped to the left, which chooses it. Only that row is drawn again while it moves.
@MainActor @Observable
final class RowSwipe {
    private(set) var id: String?
    private(set) var offset: CGFloat = 0
    /// Whether letting go now chooses the row
    private(set) var isFar = false

    /// Far enough to mean it
    static let enough: CGFloat = 44

    func begin(_ id: String) { self.id = id }

    func move(_ distance: CGFloat) {
        // It gives way less and less, as there is nothing further to reach.
        offset = min(max(distance, 0), 60) + max(distance - 60, 0) * 0.15
        if isFar != (distance >= Self.enough) { isFar.toggle() }
    }

    func end() {
        id = nil
        offset = 0
        isFar = false
    }
}

/// Lets the rows of a list be chosen by swiping them to the left.
struct SwipeableRows: ViewModifier {
    var swipe: RowSwipe
    /// The item at a point, in global coordinates
    var row: (CGPoint) -> String?
    @Environment(AppModel.self) private var model

    func body(content: Content) -> some View {
        content
            .watchesSwipes(begin: { begin(at: $0) }, move: { swipe.move($0) }, end: { end(done: $0, fast: $1) })
            #if os(iOS)
            .sensoryFeedback(trigger: swipe.isFar) { _, far in far ? .selection : nil }
            #endif
    }

    private func begin(at point: CGPoint) -> Bool {
        guard let id = row(point) else { return false }
        swipe.begin(id)
        return true
    }

    private func end(done: Bool, fast: Bool) {
        guard let id = swipe.id else { return }
        let chosen = done && (swipe.isFar || fast)
        withAnimation(.snappy(duration: 0.25)) {
            swipe.end()
            if chosen { model.toggleSelection(id) }
        }
    }
}

/// Moves a row along with a swipe and shows behind it what letting go does.
struct SwipeToSelect: ViewModifier {
    var id: String
    var swipe: RowSwipe
    @Environment(AppModel.self) private var model

    func body(content: Content) -> some View {
        let offset = swipe.id == id ? swipe.offset : 0
        content
            .offset(x: -offset)
            .background(alignment: .trailing) {
                if offset > 0 {
                    Image(systemName: model.selection.contains(id) ? "circle" : "checkmark.circle.fill").textSize(Metrics.selectMark)
                        .foregroundStyle(swipe.isFar ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.tertiary))
                        .opacity(min(offset / RowSwipe.enough, 1))
                        .accessibilityHidden(true)
                }
            }
    }
}

/// At the end of each row while to-dos are being chosen
struct SelectMark: View {
    var id: String
    @Environment(AppModel.self) private var model

    var body: some View {
        if model.isSelecting {
            let chosen = model.selection.contains(id)
            Image(systemName: chosen ? "checkmark.circle.fill" : "circle").textSize(Metrics.selectMark)
                .foregroundStyle(chosen ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.tertiary))
                .accessibilityHidden(true)
                .transition(.opacity)
        }
    }
}

extension View {
    /// Follows swipes to the left, with a finger or on a trackpad. The list keeps everything else, such as scrolling.
    /// - Parameters:
    ///   - begin: whether there is something to swipe at a point, in global coordinates
    ///   - move: how far to the left the swipe is from its start
    ///   - end: whether it was let go, and with speed. False when it was taken away.
    func watchesSwipes(begin: @escaping (CGPoint) -> Bool, move: @escaping (CGFloat) -> Void, end: @escaping (_ done: Bool, _ fast: Bool) -> Void) -> some View {
        background {
            GeometryReader { geometry in
                SwipeWatcher(begin: { point in
                    let origin = geometry.frame(in: .global).origin
                    return begin(CGPoint(x: origin.x + point.x, y: origin.y + point.y))
                }, move: move, end: end)
            }
        }
    }
}

#if os(iOS)
private struct SwipeWatcher: UIViewRepresentable {
    var begin: (CGPoint) -> Bool
    var move: (CGFloat) -> Void
    var end: (Bool, Bool) -> Void

    func makeUIView(context: Context) -> WatcherView { WatcherView(actions: self) }
    func updateUIView(_ view: WatcherView, context: Context) { view.actions = self }

    final class WatcherView: UIView, UIGestureRecognizerDelegate {
        var actions: SwipeWatcher
        private let recognizer = UIPanGestureRecognizer()
        private var touched: TimeInterval = 0

        init(actions: SwipeWatcher) {
            self.actions = actions
            super.init(frame: .zero)
            isUserInteractionEnabled = false
            recognizer.maximumNumberOfTouches = 1
            recognizer.allowedScrollTypesMask = .continuous // Two fingers on a trackpad
            recognizer.delegate = self
            recognizer.addTarget(self, action: #selector(swiped))
        }

        required init?(coder: NSCoder) { fatalError("Not used") }

        /// On the screen's own view, like the one that watches taps. A gesture of SwiftUI's on the rows would keep the list from scrolling.
        override func didMoveToWindow() {
            super.didMoveToWindow()
            recognizer.view?.removeGestureRecognizer(recognizer)
            guard window != nil else { return }
            var responder: UIResponder? = self
            while let current = responder, !(current is UIViewController) { responder = current.next }
            (responder as? UIViewController)?.view.addGestureRecognizer(recognizer)
        }

        @objc private func swiped() {
            let distance = -recognizer.translation(in: self).x
            switch recognizer.state {
            case .began, .changed: actions.move(distance)
            case .ended: actions.end(true, distance > 20 && recognizer.velocity(in: self).x < -500)
            case .cancelled, .failed: actions.end(false, false)
            default: break
            }
        }

        override func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return true }
            // After half a second the row is lifted, and moving it to the left drags it to the sidebar.
            if pan.numberOfTouches > 0, ProcessInfo.processInfo.systemUptime - touched > 0.45 { return false }
            let speed = pan.velocity(in: self)
            return speed.x < 0 && -speed.x > abs(speed.y) * 1.5 && actions.begin(pan.location(in: self))
        }

        /// The buttons that float over the list are not part of it.
        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            touched = ProcessInfo.processInfo.systemUptime
            var view = touch.view
            while let current = view, !(current is UIScrollView) { view = current.superview }
            return view != nil
        }
    }
}
#else
private struct SwipeWatcher: NSViewRepresentable {
    var begin: (CGPoint) -> Bool
    var move: (CGFloat) -> Void
    var end: (Bool, Bool) -> Void

    func makeNSView(context: Context) -> WatcherView { WatcherView(actions: self) }
    func updateNSView(_ view: WatcherView, context: Context) { view.actions = self }

    final class WatcherView: NSView {
        var actions: SwipeWatcher
        private var monitor: Any?
        private var phase = Phase.ignored
        private var travel = CGSize.zero

        private enum Phase { case ignored, undecided, followed }

        init(actions: SwipeWatcher) {
            self.actions = actions
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { fatalError("Not used") }

        override var isFlipped: Bool { true }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            if phase == .followed { actions.end(false, false) }
            phase = .ignored
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                self?.scrolled(event)
                return event // The list ignores what goes sideways, and needs the beginning and end of every gesture.
            }
        }

        /// Two fingers on a trackpad. A mouse wheel has no phases, and does nothing here.
        private func scrolled(_ event: NSEvent) {
            guard event.window === window, event.momentumPhase.isEmpty else { return }
            if event.phase.contains(.began) {
                phase = .undecided
                travel = .zero
            }
            guard phase != .ignored else { return }
            // Where the fingers go, whichever way the content does
            let sign: CGFloat = event.isDirectionInvertedFromDevice ? 1 : -1
            travel.width += event.scrollingDeltaX * sign
            travel.height += event.scrollingDeltaY * sign
            if phase == .undecided, hypot(travel.width, travel.height) > 5 {
                let point = convert(event.locationInWindow, from: nil)
                let isSwipe = -travel.width > abs(travel.height) * 1.5 && bounds.contains(point) && actions.begin(point)
                phase = isSwipe ? .followed : .ignored
            }
            guard phase == .followed else { return }
            if event.phase.contains(.ended) || event.phase.contains(.cancelled) {
                phase = .ignored
                actions.end(event.phase.contains(.ended), false)
            } else {
                actions.move(-travel.width)
            }
        }
    }
}
#endif

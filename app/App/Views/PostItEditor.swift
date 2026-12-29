import SwiftUI
import WhatNextCore

/// The post-it in the sidebar, as wide as the sidebar is. Choosing it opens the editor.
struct PostItTile: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let marks = model.snapshot.postIt
        Button { model.panel = .postIt } label: {
            PostItMarks(marks: marks)
                .frame(maxWidth: .infinity)
                .background { PaperColor() }
                .clipShape(RoundedRectangle(cornerRadius: 3))
                .shadow(color: .black.opacity(0.15), radius: 3, y: 1)
                .contentShape(Rectangle())
                .accessibilityHidden(true)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Post-it").accessibilityValue(marks.descriptions.joined(separator: ", ")).accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("post-it")
    }
}

private extension [PostItMark] {
    var descriptions: [String] {
        compactMap {
            switch $0.content {
            case .ink: nil
            case .text(let text, _, _): text
            case .picture: "Picture"
            }
        }
    }
}

/// Draw and erase with Apple Pencil, double-tap to write, paste pictures.
/// A tap selects a text or picture, which then has handles to resize, turn and delete it. Another tap edits a text.
struct PostItEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme

    @State private var side: CGFloat = 340
    /// The text being written, which may not be saved yet
    @State private var writing: Writing?
    @State private var selected: String?
    /// Where the item under the finger is until it is let go
    @State private var adjusting: (id: String, place: Placement)?
    /// How it was when the finger came down
    @State private var start: (place: Placement, box: CGSize)?
    /// The size of every item on screen, before turning
    @State private var boxes: [String: CGSize] = [:]
    /// The stroke under the pencil
    @State private var line: [InkPoint] = []
    @State private var erasing = false
    @State private var erased: Set<String> = []
    /// Changes made since the editor opened, which are all that its undo button takes back
    @State private var changes = 0
    @State private var confirmClear = false
    @State private var unreadable = false
    /// The id of the text that has the keyboard, or the paper
    @FocusState private var focused: String?

    private struct Writing: Equatable {
        var id: String
        var text: String
        var room: Double
        var place: Placement
        var position: Double
        /// Everything typed until the text is left is undone together.
        let session = UUID().uuidString
        var isCounted = false

        var mark: PostItMark { PostItMark(.text(text, room: room, place), id: id, position: position) }
    }

    #if os(iOS)
    private let hasPencil = UIDevice.current.userInterfaceIdiom == .pad
    #else
    private let hasPencil = false
    #endif

    private var scale: Double { side / PostIt.side }

    var body: some View {
        Group {
            #if os(macOS)
            // A sheet's toolbar shows only one button besides Done.
            VStack(spacing: 0) {
                sheet(widest: 420)
                HStack(spacing: 14) {
                    actions.labelStyle(.iconOnly).buttonStyle(.borderless)
                    Spacer()
                    Button("Done") { finish(); dismiss() }.keyboardShortcut(.defaultAction)
                }
                .padding([.horizontal, .bottom], 20)
            }
            #else
            NavigationStack {
                sheet(widest: 480).navigationBarTitleDisplayMode(.inline).toolbar { toolbar }
            }
            #endif
        }
        .confirmationDialog("Clear the post-it?", isPresented: $confirmClear) {
            Button("Clear Post-it", role: .destructive) { leave(); remove(Set(model.snapshot.postIt.map(\.id)), "Clear Post-it") }
        }
        .alert("That could not be read as a picture.", isPresented: $unreadable) { Button("OK") {} }
        .onDisappear { finish() }
    }

    private func sheet(widest: CGFloat) -> some View {
        VStack(spacing: 14) {
            paper
            #if os(iOS)
            // The system's own button may read the clipboard without asking first, but not from a toolbar:
            // the glass changes how it looks, and then it is not trusted.
            if writing == nil {
                PasteButton(supportedContentTypes: PictureLoader.types, payloadAction: paste)
                    .buttonBorderShape(.capsule).tint(scheme == .dark ? Color(white: 0.3) : Color(white: 0.45))
            }
            #endif
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { side = min($0 - 32, widest) }
    }

    private var paper: some View {
        let marks = model.snapshot.postIt
        return ZStack(alignment: .topLeading) {
            ZStack(alignment: .topLeading) {
                PaperColor()
                    .onTapGesture(count: 2) { point in write(x: point.x / scale, y: point.y / scale) }
                    .onTapGesture { leave() }
                items(marks.filter(\.isPicture))
                InkView(strokes: marks.compactMap { mark in
                    if case .ink(let points) = mark.content, !erased.contains(mark.id) { points } else { nil }
                })
                InkView(strokes: [line])
                items(marks.filter { !$0.isPicture && $0.id != writing?.id })
                if let writing { field(writing) }
                if marks.isEmpty, writing == nil, line.isEmpty { hint }
            }
            .frame(width: side, height: side)
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .shadow(color: .black.opacity(0.18), radius: 8, y: 3)
            // Outside the clipped paper, so that they can be reached when an item touches the edge.
            if let mark = marks.first(where: { $0.id == selected }), let place = place(of: mark), let box = boxes[mark.id] {
                handles(mark, place, box)
            }
        }
        .frame(width: side, height: side)
        .coordinateSpace(.named("paper"))
        #if os(iOS)
        .modifier(PencilInput { points in
            pencilMoved(points.map { InkPoint(x: $0.location.x / scale, y: $0.location.y / scale, width: 7 + 13 * $0.force) })
        } ended: {
            pencilLifted()
        } toggled: {
            erasing.toggle()
        })
        #else
        .focusable().focused($focused, equals: PostIt.id).focusEffectDisabled()
        .onDeleteCommand { if let selected { remove([selected], "Delete") } }
        .onPasteCommand(of: PictureLoader.types, perform: paste)
        .onAppear { focused = PostIt.id }
        #endif
        .accessibilityElement(children: .contain).accessibilityIdentifier("post-it-paper")
    }

    private var hint: some View {
        #if os(macOS)
        let hint = "Double-click to write, or paste a picture"
        #else
        let hint = hasPencil ? "Draw with Apple Pencil, or double-tap to write" : "Double-tap to write"
        #endif
        return Text(hint)
            .font(.callout).foregroundStyle(Color.ink(scheme).opacity(0.5)).multilineTextAlignment(.center).padding(30)
            .frame(width: side, height: side).allowsHitTesting(false)
    }

    #if os(iOS)
    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .confirmationAction) { Button("Done") { finish(); dismiss() } }
        if hasPencil {
            ToolbarItem(placement: .principal) {
                Picker("Pencil", selection: $erasing) {
                    Label("Draw", systemImage: "pencil.tip").tag(false)
                    Label("Erase", systemImage: "eraser").tag(true)
                }
                .pickerStyle(.segmented).fixedSize()
            }
        }
        ToolbarItemGroup(placement: .topBarLeading) { actions }
    }
    #endif

    @ViewBuilder
    private var actions: some View {
        Button("Undo", systemImage: "arrow.uturn.backward") {
            leave()
            model.undoManager?.undo()
            changes -= 1
        }
        .keyboardShortcut("z").disabled(changes == 0 || model.undoManager?.canUndo != true)
        Button("Add Text", systemImage: "textformat") { write(x: 80, y: 420) }
        #if os(macOS)
        PasteButton(supportedContentTypes: PictureLoader.types, payloadAction: paste)
        #endif
        Button("Clear Post-it", systemImage: "trash") { confirmClear = true }.disabled(model.snapshot.postIt.isEmpty)
    }

    // MARK: Texts and pictures

    private func place(of mark: PostItMark) -> Placement? { adjusting?.id == mark.id ? adjusting?.place : mark.placement }

    private func items(_ marks: [PostItMark]) -> some View {
        ForEach(marks) { mark in
            if let place = place(of: mark) {
                PostItContent(mark: mark, place: place, scale: scale)
                    .onGeometryChange(for: CGSize.self) { $0.size } action: { boxes[mark.id] = $0 }
                    .contentShape(Rectangle())
                    .rotationEffect(.degrees(place.angle)).offset(x: place.x * scale, y: place.y * scale)
                    .onTapGesture { tap(mark) }
                    .gesture(move(mark))
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(mark.isPicture ? "Picture" : [mark].descriptions.joined())
                    .accessibilityAddTraits(selected == mark.id ? [.isButton, .isSelected] : .isButton)
                    .accessibilityHint(selected == mark.id && !mark.isPicture ? "Edits this text" : "Selects this")
            }
        }
    }

    private func tap(_ mark: PostItMark) {
        guard selected == mark.id else {
            finish()
            selected = mark.id
            return
        }
        if !mark.isPicture { edit(mark) }
    }

    /// Nothing written, nothing selected
    private func leave() {
        finish()
        selected = nil
    }

    private func handles(_ mark: PostItMark, _ place: Placement, _ box: CGSize) -> some View {
        let middle = CGPoint(x: place.x * scale + box.width / 2, y: place.y * scale + box.height / 2)
        // A little outside the item, and far enough apart to be hit on a small one
        let half = CGSize(width: max(box.width, 40) / 2 + 9, height: max(box.height, 34) / 2 + 9)
        func corner(_ x: Double, _ y: Double) -> CGPoint {
            let turned = CGPoint(x: x * half.width, y: y * half.height).applying(CGAffineTransform(rotationAngle: place.angle * .pi / 180))
            // Kept in reach when the item sticks out over the edge
            return CGPoint(x: min(max(middle.x + turned.x, -4), side + 4), y: min(max(middle.y + turned.y, -4), side + 4))
        }
        return ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 3).strokeBorder(Color.ink(scheme).opacity(0.45), lineWidth: 1)
                .frame(width: half.width * 2, height: half.height * 2)
                .rotationEffect(.degrees(place.angle)).position(middle)
                .frame(width: side, height: side).clipped()
                .allowsHitTesting(false).accessibilityHidden(true)
            ForEach([-1.0, 1], id: \.self) { x in
                Handle(symbol: nil).gesture(adjust(mark) { start, from, to in (max(length(to), 1) / max(length(from), 12), 0) })
                    .position(corner(x, 1))
                    .accessibilityLabel("Resize").accessibilityHidden(x < 0)
                    .accessibilityAdjustableAction { step in nudge(mark, box, scale: step == .increment ? 1.15 : 1 / 1.15, turn: 0) }
                    .accessibilityIdentifier(x > 0 ? "resize" : "resize-left")
            }
            Handle(symbol: "arrow.clockwise").gesture(adjust(mark) { start, from, to in
                (1, (atan2(to.dy, to.dx) - atan2(from.dy, from.dx)) * 180 / .pi)
            })
            .position(corner(1, -1))
            .accessibilityLabel("Rotate")
            .accessibilityAdjustableAction { step in nudge(mark, box, scale: 1, turn: step == .increment ? 15 : -15) }
            .accessibilityIdentifier("rotate")
            Button { remove([mark.id], "Delete") } label: { Handle(symbol: "xmark") }
                .buttonStyle(.plain).position(corner(-1, -1))
                .accessibilityLabel("Delete").accessibilityIdentifier("delete-item")
        }
        .frame(width: side, height: side)
    }

    private struct Handle: View {
        var symbol: String?

        var body: some View {
            Circle().fill(.white).frame(width: symbol == nil ? 14 : 22, height: symbol == nil ? 14 : 22)
                .overlay { Circle().strokeBorder(.black.opacity(0.35), lineWidth: symbol == nil ? 1.5 : 0.5) }
                .overlay { if let symbol { Image(systemName: symbol).font(.system(size: 11, weight: .bold)).foregroundStyle(.black.opacity(0.75)) } }
                .shadow(color: .black.opacity(0.25), radius: 1.5, y: 0.5)
                .frame(width: 38, height: 38).contentShape(Circle())
        }
    }

    private func length(_ v: CGVector) -> Double { hypot(v.dx, v.dy) }

    /// Follows a handle. `change` gives the scale and turn for where the finger started and where it is, seen from the middle of the item.
    private func adjust(_ mark: PostItMark, _ change: @escaping (Placement, _ from: CGVector, _ to: CGVector) -> (scale: Double, turn: Double)) -> some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .named("paper"))
            .onChanged { value in
                guard let (place, box) = begin(mark) else { return }
                let middle = CGPoint(x: place.x * scale + box.width / 2, y: place.y * scale + box.height / 2)
                func from(_ p: CGPoint) -> CGVector { CGVector(dx: p.x - middle.x, dy: p.y - middle.y) }
                let (grown, turn) = change(place, from(value.startLocation), from(value.location))
                adjusting = (mark.id, adjusted(mark, place, box, grown, turn))
            }
            .onEnded { _ in settle(mark, "Resize") }
    }

    private func move(_ mark: PostItMark) -> some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .named("paper"))
            .onChanged { value in
                guard let (place, box) = begin(mark) else { return }
                if selected != mark.id { leave(); selected = mark.id }
                var moved = place
                // The middle stays on the paper, so nothing is lost over the edge.
                let (w, h) = (box.width / scale / 2, box.height / scale / 2)
                moved.x = min(max(place.x + value.translation.width / scale, -w), PostIt.side - w)
                moved.y = min(max(place.y + value.translation.height / scale, -h), PostIt.side - h)
                adjusting = (mark.id, moved)
            }
            .onEnded { _ in settle(mark, "Move") }
    }

    private func begin(_ mark: PostItMark) -> (place: Placement, box: CGSize)? {
        if start == nil || adjusting?.id != mark.id {
            guard let place = mark.placement, let box = boxes[mark.id] else { return nil }
            start = (place, box)
        }
        return start
    }

    private func adjusted(_ mark: PostItMark, _ place: Placement, _ box: CGSize, _ grown: Double, _ turn: Double) -> Placement {
        place.adjusted(scale: grown, turn: turn, width: box.width / scale, height: box.height / scale,
                       sizes: mark.isPicture ? Placement.pictureSizes : Placement.letterSizes)
    }

    private func settle(_ mark: PostItMark, _ name: String) {
        if let adjusting, adjusting.id == mark.id { save(mark, adjusting.place, name) }
        adjusting = nil
        start = nil
    }

    private func nudge(_ mark: PostItMark, _ box: CGSize, scale: Double, turn: Double) {
        if let place = mark.placement { save(mark, adjusted(mark, place, box, scale, turn), "Resize") }
    }

    private func save(_ mark: PostItMark, _ place: Placement, _ name: String) {
        var mark = mark
        mark.placement = place
        changes += 1
        model.save([mark.item], undo: name)
    }

    private func paste(_ providers: [NSItemProvider]) {
        leave()
        let pictures = providers.prefix(5).map(PictureLoader.load)
        Task {
            for picture in pictures {
                guard let (image, ratio) = await picture.value else {
                    unreadable = true
                    continue
                }
                // Half the paper at most, and each a little further down so that none hides another.
                let width = ratio > 1 ? 500 / ratio : 500
                let step = Double(model.snapshot.postIt.count(where: \.isPicture) % 6) * 40
                let place = Placement(x: (PostIt.side - width) / 2 + step, y: (PostIt.side - width * ratio) / 2 + step, size: width)
                let mark = PostItMark(.picture(image, ratio: ratio, place), position: model.snapshot.endPosition(.checklist))
                changes += 1
                model.save([mark.item], undo: "Paste Picture")
                selected = mark.id
            }
        }
    }

    // MARK: Writing

    private func field(_ now: Writing) -> some View {
        TextField("", text: Binding(get: { writing?.text ?? "" }, set: typed), axis: .vertical)
            .textFieldStyle(.plain).focused($focused, equals: now.id)
            .font(PostItContent.font(now.text, now.place.size * scale)).foregroundStyle(Color.ink(scheme)).tint(Color.ink(scheme))
            .frame(width: now.room * now.place.size / Placement.letters * scale, alignment: .topLeading)
            .fixedSize(horizontal: false, vertical: true)
            .offset(x: now.place.x * scale, y: now.place.y * scale) // Level while it is written, whatever its angle.
            .onSubmit { finish() }
            .accessibilityLabel("Text on the post-it").accessibilityIdentifier("post-it-text")
            // A field for each text, so that going from one straight to another moves the keyboard too
            .task { focused = now.id }
            .id(now.id)
    }

    private func write(x: Double, y: Double) {
        leave()
        // The first line is centered on the tap, and starts where there is room for a word.
        let x = min(max(x, 30), 780)
        writing = Writing(id: Item.newID(), text: "", room: PostItMark.room(x), place: Placement(x: x, y: min(max(y - 50, 20), 880)),
                          position: model.snapshot.endPosition(.checklist))
    }

    private func edit(_ mark: PostItMark) {
        leave()
        guard case .text(let text, let room, let place) = mark.content else { return }
        writing = Writing(id: mark.id, text: text, room: room, place: place, position: mark.position)
    }

    /// Saved with every keystroke, like the rest of the app.
    private func typed(_ text: String) {
        guard var now = writing, now.text != text else { return }
        now.text = String(text.prefix(500))
        if !now.isCounted { changes += 1 }
        now.isCounted = true
        writing = now
        guard !now.text.isEmpty else { return } // Removed when the text is left, if it stays empty.
        model.save([now.mark.item], undo: "Typing", key: now.session)
    }

    private func finish() {
        guard let now = writing else { return }
        writing = nil
        #if os(macOS)
        focused = PostIt.id
        #else
        focused = nil
        #endif
        guard now.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, model.snapshot[now.id] != nil else { return }
        remove([now.id], "Delete Text", counted: false)
    }

    // MARK: Pencil

    private func pencilMoved(_ points: [InkPoint]) {
        if writing != nil || selected != nil { leave() }
        guard !erasing else {
            for mark in model.snapshot.postIt where !erased.contains(mark.id) {
                if points.contains(where: { mark.isInk(within: 14, ofX: $0.x, y: $0.y) }) { erased.insert(mark.id) }
            }
            return
        }
        for point in points {
            // Points closer together than this add size without changing the line.
            if let last = line.last, hypot(point.x - last.x, point.y - last.y) < 3 { continue }
            line.append(point)
        }
    }

    private func pencilLifted() {
        if !erased.isEmpty { remove(erased, "Erase") }
        erased = []
        guard !line.isEmpty else { return }
        changes += 1
        model.save([PostItMark(.ink(line), position: model.snapshot.endPosition(.checklist)).item], undo: "Draw")
        line = []
    }

    private func remove(_ ids: Set<String>, _ name: String, counted: Bool = true) {
        if let selected, ids.contains(selected) { self.selected = nil }
        let gone = model.snapshot.postIt.filter { ids.contains($0.id) }.map { var item = $0.item; item.deleted = true; return item }
        guard !gone.isEmpty else { return }
        if counted { changes += 1 }
        model.save(gone, undo: name)
    }
}

#if os(iOS)
import UIKit.UIGestureRecognizerSubclass

private struct PencilSample {
    var location: CGPoint
    /// From 0 to 1
    var force: Double
}

/// Reports Apple Pencil and leaves fingers to the other gestures. Before iOS 18 a post-it can be read and written on, not drawn on.
private struct PencilInput: ViewModifier {
    var moved: ([PencilSample]) -> Void
    var ended: () -> Void
    /// The double tap on the side of the pencil
    var toggled: () -> Void

    func body(content: Content) -> some View {
        if #available(iOS 18, *) {
            content.gesture(PencilGesture(moved: moved, ended: ended)).onPencilDoubleTap { _ in toggled() }
        } else {
            content
        }
    }
}

@available(iOS 18, *)
private struct PencilGesture: UIGestureRecognizerRepresentable {
    var moved: ([PencilSample]) -> Void
    var ended: () -> Void

    func makeUIGestureRecognizer(context: Context) -> PencilRecognizer {
        let recognizer = PencilRecognizer()
        var types: [UITouch.TouchType] = [.pencil]
        // The simulator has no pencil.
        if ProcessInfo.processInfo.arguments.contains("-uitest-finger-draws") { types.append(.direct) }
        recognizer.allowedTouchTypes = types.map { NSNumber(value: $0.rawValue) }
        return recognizer
    }

    func handleUIGestureRecognizerAction(_ recognizer: PencilRecognizer, context: Context) {
        if recognizer.state == .began || recognizer.state == .changed {
            // Samples are in the recognizer's view, which is not moved or scaled within itself, only offset from this one.
            let (here, there) = (context.converter.localLocation, recognizer.location(in: recognizer.view))
            moved(recognizer.takeSamples().map {
                PencilSample(location: CGPoint(x: $0.location.x - there.x + here.x, y: $0.location.y - there.y + here.y), force: $0.force)
            })
        } else {
            ended()
        }
    }
}

/// Begins at once, so that a stroke never turns into dragging the sheet, and keeps every sample between two frames.
private final class PencilRecognizer: UIGestureRecognizer {
    private var samples: [PencilSample] = []
    private var active: UITouch?

    func takeSamples() -> [PencilSample] {
        defer { samples = [] }
        return samples
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        guard active == nil, let touch = touches.first else { return touches.forEach { ignore($0, for: event) } }
        active = touch
        collect(touch, event)
        state = .began
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let active, touches.contains(active) else { return }
        collect(active, event)
        state = .changed
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        if let active, touches.contains(active) { state = .ended }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        if let active, touches.contains(active) { state = .cancelled }
    }

    override func reset() {
        active = nil
        samples = []
    }

    private func collect(_ touch: UITouch, _ event: UIEvent) {
        for sample in event.coalescedTouches(for: touch) ?? [touch] {
            let force = sample.maximumPossibleForce > 0 ? sample.force / sample.maximumPossibleForce : 0.3
            samples.append(PencilSample(location: sample.preciseLocation(in: view), force: min(max(force, 0), 1)))
        }
    }
}
#endif

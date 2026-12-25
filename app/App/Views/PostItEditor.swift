import SwiftUI
import WhatNextCore

/// The post-it in the sidebar. Choosing it opens the editor.
struct PostItTile: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let marks = model.snapshot.postIt
        Button { model.panel = .postIt } label: {
            PostItMarks(marks: marks)
                .frame(width: 180, height: 180)
                .background { PaperColor() }
                .clipShape(RoundedRectangle(cornerRadius: 3))
                .shadow(color: .black.opacity(0.15), radius: 3, y: 1)
                .contentShape(Rectangle())
                .accessibilityHidden(true)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Post-it").accessibilityValue(marks.texts.joined(separator: ", ")).accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("post-it")
    }
}

private extension [PostItMark] {
    var texts: [String] { compactMap { if case .text(_, _, let text) = $0.content { text } else { nil } } }
}

/// Draw and erase with Apple Pencil, double-tap to write, drag a text to move it.
struct PostItEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme

    /// The text being written, which may not be saved yet
    @State private var writing: Writing?
    @State private var moving: (id: String, by: CGSize)?
    /// The stroke under the pencil
    @State private var line: [InkPoint] = []
    @State private var erasing = false
    @State private var erased: Set<String> = []
    /// Changes made since the editor opened, which are all that its undo button takes back
    @State private var changes = 0
    @State private var confirmClear = false
    /// The id of the text that has the keyboard
    @FocusState private var focused: String?

    private struct Writing: Equatable {
        var id: String
        var x: Double
        var y: Double
        var text: String
        var position: Double
        /// Everything typed until the text is left is undone together.
        let session = UUID().uuidString
        var isCounted = false
    }

    private static let side: CGFloat = {
        #if os(macOS)
        420
        #else
        UIDevice.current.userInterfaceIdiom == .pad ? 520 : 350
        #endif
    }()

    #if os(iOS)
    private let hasPencil = UIDevice.current.userInterfaceIdiom == .pad
    #else
    private let hasPencil = false
    #endif

    var body: some View {
        NavigationStack {
            paper
                .padding(20)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .navigationTitle("Post-it")
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar { toolbar }
        }
        .confirmationDialog("Clear the post-it?", isPresented: $confirmClear) {
            Button("Clear Post-it", role: .destructive) { finish(); remove(Set(model.snapshot.postIt.map(\.id)), "Clear Post-it") }
        }
        .onDisappear { finish() }
    }

    private var paper: some View {
        let marks = model.snapshot.postIt
        let side = Self.side
        let scale = side / PostIt.side
        return ZStack(alignment: .topLeading) {
            PaperColor()
                .onTapGesture(count: 2) { point in write(x: point.x / scale, y: point.y / scale) }
                .onTapGesture { finish() }
            InkView(strokes: marks.compactMap { mark in
                if case .ink(let points) = mark.content, !erased.contains(mark.id) { points } else { nil }
            })
            InkView(strokes: [line])
            ForEach(marks) { mark in
                if case .text(let x, let y, let text) = mark.content, writing?.id != mark.id {
                    let shift = moving?.id == mark.id ? moving!.by : .zero
                    PostItText(text: text, x: x, scale: scale)
                        .contentShape(Rectangle())
                        .offset(x: x * scale + shift.width, y: y * scale + shift.height)
                        .onTapGesture { edit(mark) }
                        .gesture(drag(mark, scale))
                        .accessibilityAddTraits(.isButton).accessibilityHint("Edits this text")
                }
            }
            if let writing { field(writing, scale) }
            if marks.isEmpty, writing == nil, line.isEmpty {
                Text(hasPencil ? "Draw with Apple Pencil, or double-tap to write" : "Double-tap to write")
                    .font(.callout).foregroundStyle(Color.ink(scheme).opacity(0.45)).multilineTextAlignment(.center).padding(30)
                    .frame(width: side, height: side).allowsHitTesting(false)
            }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .shadow(color: .black.opacity(0.18), radius: 8, y: 3)
        #if os(iOS)
        .modifier(PencilInput { points in
            pencilMoved(points.map { InkPoint(x: $0.location.x / scale, y: $0.location.y / scale, width: 7 + 13 * $0.force) })
        } ended: {
            pencilLifted()
        } toggled: {
            erasing.toggle()
        })
        #endif
        .accessibilityElement(children: .contain).accessibilityIdentifier("post-it-paper")
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .confirmationAction) { Button("Done") { finish(); dismiss() } }
        #if os(iOS)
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
        #else
        ToolbarItemGroup(placement: .cancellationAction) { actions }
        #endif
    }

    @ViewBuilder
    private var actions: some View {
        Button("Undo", systemImage: "arrow.uturn.backward") {
            finish()
            model.undoManager?.undo()
            changes -= 1
        }
        .disabled(changes == 0 || model.undoManager?.canUndo != true)
        Button("Add Text", systemImage: "textformat") { write(x: 80, y: 420) }
        Button("Clear Post-it", systemImage: "trash") { confirmClear = true }.disabled(model.snapshot.postIt.isEmpty)
    }

    // MARK: Text

    private func field(_ now: Writing, _ scale: Double) -> some View {
        TextField("", text: Binding(get: { writing?.text ?? "" }, set: typed), axis: .vertical)
            .textFieldStyle(.plain).focused($focused, equals: now.id)
            .font(PostItText.font(now.text, scale)).foregroundStyle(Color.ink(scheme)).tint(Color.ink(scheme))
            .frame(width: PostItText.room(now.x) * scale, alignment: .topLeading)
            .fixedSize(horizontal: false, vertical: true)
            .offset(x: now.x * scale, y: now.y * scale)
            .onSubmit { finish() }
            .accessibilityLabel("Text on the post-it").accessibilityIdentifier("post-it-text")
            // A field for each text, so that going from one straight to another moves the keyboard too
            .task { focused = now.id }
            .id(now.id)
    }

    private func write(x: Double, y: Double) {
        finish()
        // The first line is centered on the tap, and starts where there is room for a word.
        writing = Writing(id: Item.newID(), x: min(max(x, 30), 780), y: min(max(y - 50, 20), 880), text: "", position: model.snapshot.endPosition(.checklist))
    }

    private func edit(_ mark: PostItMark) {
        finish()
        guard case .text(let x, let y, let text) = mark.content else { return }
        writing = Writing(id: mark.id, x: x, y: y, text: text, position: mark.position)
    }

    /// Saved with every keystroke, like the rest of the app.
    private func typed(_ text: String) {
        guard var now = writing, now.text != text else { return }
        now.text = String(text.prefix(500))
        if !now.isCounted { changes += 1 }
        now.isCounted = true
        writing = now
        guard !now.text.isEmpty else { return } // Removed when the text is left, if it stays empty.
        let mark = PostItMark(.text(x: now.x, y: now.y, now.text), id: now.id, position: now.position)
        model.save([mark.item], undo: "Typing", key: now.session)
    }

    private func finish() {
        guard let now = writing else { return }
        writing = nil
        focused = nil
        guard now.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, model.snapshot[now.id] != nil else { return }
        remove([now.id], "Delete Text", counted: false)
    }

    private func drag(_ mark: PostItMark, _ scale: Double) -> some Gesture {
        DragGesture(minimumDistance: 4)
            .onChanged { moving = (mark.id, $0.translation) }
            .onEnded { value in
                moving = nil
                guard case .text(let x, let y, let text) = mark.content else { return }
                let moved = PostItMark(.text(x: min(max(x + value.translation.width / scale, 0), 880), y: min(max(y + value.translation.height / scale, 0), 920), text),
                                       id: mark.id, position: mark.position)
                changes += 1
                model.save([moved.item], undo: "Move Text")
            }
    }

    // MARK: Pencil

    private func pencilMoved(_ points: [InkPoint]) {
        if writing != nil { finish() }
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

import SwiftUI
import WhatNextCore

/// The color of the paper: the usual yellow, and dark gray in dark mode.
struct PaperColor: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View { scheme == .dark ? Color(white: 0.2) : Color(red: 1, green: 0.93, blue: 0.53) }
}

extension Color {
    /// Marks are stored without a color, and drawn in one that reads on the paper of the moment.
    static func ink(_ scheme: ColorScheme) -> Color { scheme == .dark ? Color(white: 0.93) : Color(red: 0.17, green: 0.15, blue: 0.12) }
}

/// The marks on the post-it, at whatever size the square has. The paper itself is up to the caller.
struct PostItMarks: View {
    var marks: [PostItMark]

    var body: some View {
        GeometryReader { place in
            let scale = min(place.size.width, place.size.height) / PostIt.side
            ZStack(alignment: .topLeading) {
                InkView(strokes: marks.compactMap { if case .ink(let points) = $0.content { points } else { nil } })
                ForEach(marks) { mark in
                    if case .text(let x, let y, let text) = mark.content {
                        PostItText(text: text, x: x, scale: scale).offset(x: x * scale, y: y * scale)
                    }
                }
            }
            .frame(width: PostIt.side * scale, height: PostIt.side * scale, alignment: .topLeading)
        }
        .aspectRatio(1, contentMode: .fit)
    }
}

struct InkView: View {
    var strokes: [[InkPoint]]
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Canvas { context, size in
            let scale = min(size.width, size.height) / PostIt.side
            for stroke in strokes { draw(stroke, scale, in: context) }
        }
        .allowsHitTesting(false)
    }

    private func draw(_ points: [InkPoint], _ scale: Double, in context: GraphicsContext) {
        let ink = GraphicsContext.Shading.color(.ink(scheme))
        func at(_ p: InkPoint) -> CGPoint { CGPoint(x: p.x * scale, y: p.y * scale) }
        func middle(_ a: InkPoint, _ b: InkPoint) -> CGPoint { CGPoint(x: (a.x + b.x) / 2 * scale, y: (a.y + b.y) / 2 * scale) }
        guard points.count > 1 else {
            guard let p = points.first else { return }
            let r = p.width * scale / 2
            context.fill(Path(ellipseIn: CGRect(x: p.x * scale - r, y: p.y * scale - r, width: r * 2, height: r * 2)), with: ink)
            return
        }
        // One curve per point, from the middle of the line before it to the middle of the line after it, each with its own width.
        for i in points.indices {
            var path = Path()
            path.move(to: i == 0 ? at(points[0]) : middle(points[i - 1], points[i]))
            path.addQuadCurve(to: i == points.count - 1 ? at(points[i]) : middle(points[i], points[i + 1]), control: at(points[i]))
            context.stroke(path, with: ink, style: StrokeStyle(lineWidth: max(points[i].width * scale, 0.6), lineCap: .round, lineJoin: .round))
        }
    }
}

struct PostItText: View {
    var text: String
    var x: Double
    var scale: Double
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Text(text).font(PostItText.font(text, scale)).foregroundStyle(Color.ink(scheme))
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: PostItText.room(x) * scale, alignment: .topLeading)
            .fixedSize(horizontal: true, vertical: false)
    }

    /// Text wraps at the edge of the paper.
    static func room(_ x: Double) -> Double { max(PostIt.side - x - 40, 120) }

    /// Sized to the paper rather than the reader's text size, so the note looks the same everywhere. Emoji alone are larger.
    static func font(_ text: String, _ scale: Double) -> Font {
        let emoji = !text.isEmpty && text.count <= 3 && text.allSatisfy { c in
            c.unicodeScalars.contains { $0.properties.isEmojiPresentation || $0.value == 0xFE0F }
        }
        return .system(size: (emoji ? 170 : 80) * scale, weight: .medium, design: .rounded)
    }
}

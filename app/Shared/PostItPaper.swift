import ImageIO
import SwiftUI
import WhatNextCore
import WidgetKit

/// The color of the paper: the usual yellow, and dark gold in dark mode.
struct PaperColor: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View { scheme == .dark ? Color(red: 0.38, green: 0.285, blue: 0.055) : Color(red: 1, green: 0.93, blue: 0.53) }
}

extension Color {
    /// Strokes and texts are stored without a color, and drawn in one that reads on the paper of the moment.
    static func ink(_ scheme: ColorScheme) -> Color { scheme == .dark ? Color(red: 1, green: 0.95, blue: 0.82) : Color(red: 0.17, green: 0.15, blue: 0.12) }
}

/// The marks on the post-it, at whatever size the square has. The paper itself is up to the caller.
struct PostItMarks: View {
    var marks: [PostItMark]

    var body: some View {
        GeometryReader { place in
            let scale = min(place.size.width, place.size.height) / PostIt.side
            ZStack(alignment: .topLeading) {
                // Pictures are under the ink, so they can be drawn on.
                items(marks.filter(\.isPicture), scale)
                InkView(strokes: marks.compactMap { if case .ink(let points) = $0.content { points } else { nil } })
                items(marks.filter { !$0.isPicture }, scale)
            }
            .frame(width: PostIt.side * scale, height: PostIt.side * scale, alignment: .topLeading)
        }
        .aspectRatio(1, contentMode: .fit)
    }

    private func items(_ marks: [PostItMark], _ scale: Double) -> some View {
        ForEach(marks) { mark in
            if let place = mark.placement { PostItItem(mark: mark, place: place, scale: scale) }
        }
    }
}

extension PostItMark {
    var isPicture: Bool { if case .picture = content { true } else { false } }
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

/// A text or picture at its size and angle, with its top left corner where it is placed.
struct PostItItem: View {
    var mark: PostItMark
    var place: Placement
    var scale: Double

    var body: some View {
        PostItContent(mark: mark, place: place, scale: scale)
            .rotationEffect(.degrees(place.angle)).offset(x: place.x * scale, y: place.y * scale)
    }
}

/// A text or picture at its size, neither turned nor moved.
struct PostItContent: View {
    var mark: PostItMark
    var place: Placement
    var scale: Double
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        switch mark.content {
        case .ink: EmptyView()
        case .text(let text, let room, _):
            Text(text).font(PostItContent.font(text, place.size * scale)).foregroundStyle(Color.ink(scheme))
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: room * place.size / Placement.letters * scale, alignment: .topLeading)
                .fixedSize(horizontal: true, vertical: false)
        case .picture(let image, let ratio, _):
            if let picture = PictureCache.picture(mark.id, image) {
                Image(decorative: picture, scale: 1).resizable().inTintedWidgets()
                    .frame(width: place.size * scale, height: place.size * ratio * scale)
                    .clipShape(RoundedRectangle(cornerRadius: 12 * scale))
            }
        }
    }

    /// Sized to the paper rather than the reader's text size, so the note looks the same everywhere. Emoji alone are larger.
    static func font(_ text: String, _ size: Double) -> Font {
        let emoji = !text.isEmpty && text.count <= 3 && text.allSatisfy { c in
            c.unicodeScalars.contains { $0.properties.isEmojiPresentation || $0.value == 0xFE0F }
        }
        return .system(size: size * (emoji ? 2.1 : 1), weight: .medium, design: .rounded)
    }
}

private extension Image {
    /// A tinted Home Screen paints widgets in one color, which would leave a picture a plain rectangle.
    @ViewBuilder
    func inTintedWidgets() -> some View {
        if #available(iOS 18, macOS 15, *) { widgetAccentedRenderingMode(.desaturated) } else { self }
    }
}

/// Decoded pictures. A mark's picture never changes, so its id is enough to find it.
enum PictureCache {
    private static let cache = NSCache<NSString, CGImage>()

    static func picture(_ id: String, _ base64: String) -> CGImage? {
        if let known = cache.object(forKey: id as NSString) { return known }
        guard let data = Data(base64Encoded: base64), let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        cache.setObject(image, forKey: id as NSString)
        return image
    }
}

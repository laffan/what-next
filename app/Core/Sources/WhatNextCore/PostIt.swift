import Foundation

/// The post-it: one square of paper that carries pen strokes and short texts.
///
/// Every mark is an item of its own, stored as a checklist line of a to-do that does not exist. Servers and apps
/// that know nothing of the post-it therefore keep and sync its marks, and marks made on two devices are merged.
/// Marks have no color. Whoever draws them picks ink that suits the paper.
public enum PostIt {
    public static let id = "the-post-it"
    /// Marks are placed on a square of this size, whatever size it is shown at.
    public static let side = 1000.0
}

public struct InkPoint: Hashable, Sendable {
    public var x: Double
    public var y: Double
    /// Thickness of the line here, which follows the pressure of the pencil
    public var width: Double

    public init(x: Double, y: Double, width: Double) {
        self.x = x
        self.y = y
        self.width = width
    }
}

public struct PostItMark: Identifiable, Hashable, Sendable {
    public enum Content: Hashable, Sendable {
        case ink([InkPoint])
        /// The top left corner of the text, and the text
        case text(x: Double, y: Double, String)
    }

    public var id: String
    public var position: Double
    public var content: Content

    public init(_ content: Content, id: String = Item.newID(), position: Double) {
        self.id = id
        self.position = position
        self.content = content
    }

    public init?(_ item: Item) {
        guard item.kind == .checklist, item.todo == PostIt.id, !item.deleted else { return nil }
        if let ink = item.extra["ink"]?.string {
            let points = PostItMark.points(ink)
            guard !points.isEmpty else { return nil }
            content = .ink(points)
        } else {
            guard !item.title.isEmpty else { return nil }
            content = .text(x: item.extra["x"]?.double ?? 0, y: item.extra["y"]?.double ?? 0, item.title)
        }
        id = item.id
        position = item.position
    }

    public var item: Item {
        var item = Item(.checklist, id: id)
        item.todo = PostIt.id
        item.position = position
        switch content {
        case .ink(let points):
            // Whole numbers are finer than any screen shows, and keep a stroke small.
            item.extra["ink"] = .string(points.map { "\(Int($0.x.rounded())),\(Int($0.y.rounded())),\(Int($0.width.rounded()))" }.joined(separator: " "))
        case .text(let x, let y, let text):
            item.title = text
            item.extra["x"] = .int(Int(x.rounded()))
            item.extra["y"] = .int(Int(y.rounded()))
        }
        return item
    }

    private static func points(_ text: String) -> [InkPoint] {
        text.split(separator: " ").compactMap { part in
            let n = part.split(separator: ",").compactMap { Double($0) }
            return n.count == 3 && n.allSatisfy(\.isFinite) ? InkPoint(x: n[0], y: n[1], width: n[2]) : nil
        }
    }

    /// Whether an eraser of this radius touches the stroke. Texts are not erased this way.
    public func isInk(within radius: Double, ofX x: Double, y: Double) -> Bool {
        guard case .ink(let points) = content, let first = points.first else { return false }
        return zip([first] + points, points).contains { a, b in
            let (dx, dy) = (b.x - a.x, b.y - a.y)
            let length = dx * dx + dy * dy
            let t = length == 0 ? 0 : min(max(((x - a.x) * dx + (y - a.y) * dy) / length, 0), 1)
            let reach = radius + max(a.width, b.width) / 2
            let (ex, ey) = (a.x + t * dx - x, a.y + t * dy - y)
            return ex * ex + ey * ey <= reach * reach
        }
    }
}

extension Snapshot {
    /// Everything on the post-it, oldest first.
    public var postIt: [PostItMark] { checklist(of: PostIt.id).compactMap(PostItMark.init) }
}

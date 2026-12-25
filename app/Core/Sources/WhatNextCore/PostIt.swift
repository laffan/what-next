import Foundation

/// The post-it: one square of paper that carries pen strokes, short texts and pictures.
///
/// Every mark is an item of its own, stored as a checklist line of a to-do that does not exist. Servers and apps
/// that know nothing of the post-it therefore keep and sync its marks, and marks made on two devices are merged.
/// Strokes and texts have no color. Whoever draws them picks ink that suits the paper.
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

/// Where a text or picture is.
public struct Placement: Hashable, Sendable {
    /// The top left corner, before turning
    public var x: Double
    public var y: Double
    /// The height of the letters of a text, or the width of a picture
    public var size: Double
    /// Degrees clockwise around the middle
    public var angle: Double

    public static let letters = 80.0
    /// Smaller cannot be picked up again, and larger does not fit on the paper.
    public static let letterSizes = 30.0...400.0
    public static let pictureSizes = 80.0...1000.0

    public init(x: Double, y: Double, size: Double = letters, angle: Double = 0) {
        self.x = x
        self.y = y
        self.size = size
        self.angle = angle
    }

    /// Scale and turn around the middle of a box that is `width` by `height` now.
    public func adjusted(scale: Double, turn: Double, width: Double, height: Double, sizes: ClosedRange<Double>) -> Placement {
        var new = self
        new.size = min(max(size * scale, sizes.lowerBound), sizes.upperBound)
        let real = new.size / size
        new.x += width * (1 - real) / 2
        new.y += height * (1 - real) / 2
        new.angle = (angle + turn).remainder(dividingBy: 360)
        // Level and upright are hard to hit by hand.
        let straight = (new.angle / 90).rounded() * 90
        if turn != 0, abs(new.angle - straight) < 4 { new.angle = straight.remainder(dividingBy: 360) }
        return new
    }
}

public struct PostItMark: Identifiable, Hashable, Sendable {
    public enum Content: Hashable, Sendable {
        case ink([InkPoint])
        /// `room` is the width at which the text wraps while its letters have the usual size. It grows with them.
        case text(String, room: Double, Placement)
        /// An encoded image as base64, and its height for a width of 1
        case picture(String, ratio: Double, Placement)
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
            let x = item.extra["x"]?.double ?? 0
            let size = item.extra["size"]?.double ?? Placement.letters
            let place = Placement(x: x, y: item.extra["y"]?.double ?? 0, size: size > 0 ? size : Placement.letters, angle: item.extra["angle"]?.double ?? 0)
            if let image = item.extra["image"]?.string {
                guard let ratio = item.extra["ratio"]?.double, ratio > 0 else { return nil }
                content = .picture(image, ratio: ratio, place)
            } else {
                guard !item.title.isEmpty else { return nil }
                content = .text(item.title, room: item.extra["room"]?.double ?? PostItMark.room(x), place)
            }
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
        case .text(let text, let room, let place):
            item.title = text
            item.extra["room"] = .int(Int(room.rounded()))
            write(place, to: &item)
        case .picture(let image, let ratio, let place):
            item.extra["image"] = .string(image)
            item.extra["ratio"] = .double(ratio)
            write(place, to: &item)
        }
        return item
    }

    private func write(_ place: Placement, to item: inout Item) {
        for (name, value) in [("x", place.x), ("y", place.y), ("size", place.size), ("angle", place.angle)] { item.extra[name] = .int(Int(value.rounded())) }
    }

    /// Where a text or picture is. Strokes have no placement, and ignore a new one.
    public var placement: Placement? {
        get {
            switch content {
            case .ink: nil
            case .text(_, _, let place), .picture(_, _, let place): place
            }
        }
        set {
            guard let newValue else { return }
            switch content {
            case .ink: break
            case .text(let text, let room, _): content = .text(text, room: room, newValue)
            case .picture(let image, let ratio, _): content = .picture(image, ratio: ratio, newValue)
            }
        }
    }

    /// A new text wraps at the edge of the paper.
    public static func room(_ x: Double) -> Double { max(PostIt.side - x - 40, 120) }

    private static func points(_ text: String) -> [InkPoint] {
        text.split(separator: " ").compactMap { part in
            let n = part.split(separator: ",").compactMap { Double($0) }
            return n.count == 3 && n.allSatisfy(\.isFinite) ? InkPoint(x: n[0], y: n[1], width: n[2]) : nil
        }
    }

    /// Whether an eraser of this radius touches the stroke. Texts and pictures are not erased this way.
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

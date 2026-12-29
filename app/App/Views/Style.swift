import SwiftUI
import WhatNextCore

extension ListKind {
    var title: String { rawValue.capitalized }

    var symbol: String {
        switch self {
        case .inbox: "tray"
        case .today: "star.fill"
        case .upcoming: "calendar"
        case .anytime: "square.stack"
        case .someday: "archivebox"
        case .logbook: "checkmark.square"
        case .trash: "trash"
        }
    }

    /// Only Today has a color, so it is the one that stands out.
    var color: Color { self == .today ? .yellow : .secondary }
}

extension Item {
    var displayTitle: String {
        if !title.isEmpty { return title }
        switch kind {
        case .todo: return "New To-Do"
        case .project: return "New Project"
        case .area: return "New Area"
        case .heading: return "New Heading"
        case .tag: return "New Tag"
        case .checklist: return ""
        }
    }
}

extension Day {
    /// "Today", "Tomorrow", "Fri", "14 Aug", "14 Aug 2028"
    func label(today: Day) -> String {
        switch self - today {
        case 0: return "Today"
        case 1: return "Tomorrow"
        case -1: return "Yesterday"
        case 2...6: return date().formatted(.dateTime.weekday(.abbreviated))
        default:
            let sameYear = components.year == today.components.year
            return date().formatted(sameYear ? .dateTime.day().month(.abbreviated) : .dateTime.day().month(.abbreviated).year())
        }
    }

    func countdown(today: Day) -> String {
        let days = self - today
        switch days {
        case 0: return "today"
        case 1: return "1 day left"
        case 2...14: return "\(days) days left"
        case -1: return "1 day ago"
        case ..<(-1): return "\(-days) days ago"
        default: return label(today: today)
        }
    }
}

func timeLabel(_ reminder: String) -> String {
    let parts = reminder.split(separator: ":").compactMap { Int($0) }
    guard parts.count == 2 else { return reminder }
    return Day.today.date(hour: parts[0], minute: parts[1]).formatted(date: .omitted, time: .shortened)
}

extension Color {
    /// For notes and checklists: a little lighter than the title above them, as in Things
    static let quiet = Color.primary.opacity(0.85)

    /// Around what can be ticked. Lighter under the pointer.
    static func outline(hovered: Bool, _ scheme: ColorScheme) -> Color { .secondary.opacity(hovered ? (scheme == .dark ? 0.95 : 0.28) : 0.55) }
}

/// The square that completes a to-do. Dashed while the to-do is in Someday.
struct Checkbox: View {
    var item: Item
    var action: () -> Void
    @State private var hovered = false
    @Environment(\.colorScheme) private var scheme

    /// How far beside the square a tap still counts
    #if os(iOS)
    private let reach: CGFloat = 13
    #else
    private let reach: CGFloat = 6
    #endif

    var body: some View {
        Button(action: action) {
            RoundedRectangle(cornerRadius: 4)
                .strokeBorder(item.isOpen ? Color.outline(hovered: hovered, scheme) : .clear,
                              style: StrokeStyle(lineWidth: 1, dash: item.start == .someday && item.isOpen ? [3, 2] : []))
                .background(item.isOpen ? .clear : Color.accentColor, in: RoundedRectangle(cornerRadius: 4))
                .overlay {
                    if !item.isOpen {
                        Image(systemName: item.status == .completed ? "checkmark" : "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
                    }
                }
                .frame(width: 17, height: 17)
                .padding(reach)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .padding(-reach)
        .accessibilityLabel(item.isOpen ? "Complete \(item.displayTitle)" : "Reopen \(item.displayTitle)")
        .accessibilityIdentifier("checkbox")
    }
}

/// How much of a project is done, drawn as a pie.
struct ProgressCircle: View {
    var project: Item
    /// As large as the symbols in the rows around it, and in line with them
    var isIcon = false
    @Environment(AppModel.self) private var model
    @Environment(\.backgroundProminence) private var prominence

    /// White on the iPad's solid highlight, where gray would not show
    private var color: Color { prominence == .increased ? .white : .secondary }

    private var fraction: Double {
        let done = Double(model.completedCounts[project.id] ?? 0)
        let open = Double(model.snapshot.todos(in: project.id).count(where: \.isOpen))
        return project.isOpen ? (done + open > 0 ? done / (done + open) : 0) : 1
    }

    var body: some View {
        let drawing = Drawing(fraction: fraction, isDashed: project.start == .someday).fill(color).accessibilityLabel("\(Int(fraction * 100)) percent done")
        if isIcon {
            // The symbol is not seen. It gives the drawing the size and the place that the system gives to symbols there.
            Image(systemName: "circle").hidden().overlay { drawing }
        } else {
            drawing.frame(width: 15, height: 15)
        }
    }

    /// A ring with the pie inside. Everything grows with its size.
    private struct Drawing: Shape {
        var fraction: Double
        var isDashed: Bool

        func path(in rect: CGRect) -> Path {
            let center = CGPoint(x: rect.midX, y: rect.midY), radius = min(rect.width, rect.height) / 2, line = radius / 7.5
            let ring = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2).insetBy(dx: line / 2, dy: line / 2)
            var path = Path(ellipseIn: ring).strokedPath(StrokeStyle(lineWidth: line, dash: isDashed ? [line * 3, line * 2] : []))
            guard fraction > 0 else { return path }
            path.move(to: center)
            path.addArc(center: center, radius: radius * 2 / 3, startAngle: .degrees(-90), endAngle: .degrees(-90 + 360 * fraction), clockwise: false)
            path.closeSubpath()
            return path
        }
    }
}

/// To-dos dragged from a list onto the sidebar, carried as text with a prefix so other text is ignored.
enum DraggedItems {
    private static let prefix = "whatnext-items:"
    static func encode(_ ids: [String]) -> String { prefix + ids.joined(separator: ",") }
    static func decode(_ texts: [String]) -> [String] {
        // Each of several dragged rows can name all of them.
        Array(Set(texts.filter { $0.hasPrefix(prefix) }.flatMap { $0.dropFirst(prefix.count).split(separator: ",").map(String.init) }))
    }
}

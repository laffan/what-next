import SwiftUI
import WhatNextCore

extension ListKind {
    var title: String { rawValue.capitalized }

    var symbol: String {
        switch self {
        case .inbox: "tray.fill"
        case .today: "star.fill"
        case .upcoming: "calendar"
        case .anytime: "square.stack.3d.up.fill"
        case .someday: "archivebox.fill"
        case .logbook: "checkmark.square.fill"
        case .trash: "trash.fill"
        }
    }

    var color: Color {
        switch self {
        case .inbox: .blue
        case .today: .yellow
        case .upcoming: .pink
        case .anytime: .teal
        case .someday: .brown
        case .logbook: .green
        case .trash: .gray
        }
    }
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

/// The square that completes a to-do. Dashed while the to-do is in Someday.
struct Checkbox: View {
    var item: Item
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            RoundedRectangle(cornerRadius: 4)
                .strokeBorder(item.isOpen ? Color.secondary.opacity(0.7) : .clear,
                              style: StrokeStyle(lineWidth: 1.3, dash: item.start == .someday && item.isOpen ? [3, 2] : []))
                .background(item.isOpen ? .clear : Color.accentColor, in: RoundedRectangle(cornerRadius: 4))
                .overlay {
                    if !item.isOpen {
                        Image(systemName: item.status == .completed ? "checkmark" : "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
                    }
                }
                .frame(width: 17, height: 17)
                .padding(6)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(-6)
        .accessibilityLabel(item.isOpen ? "Complete \(item.displayTitle)" : "Reopen \(item.displayTitle)")
        .accessibilityIdentifier("checkbox")
    }
}

/// How much of a project is done, drawn as a pie.
struct ProgressCircle: View {
    var project: Item
    @Environment(AppModel.self) private var model

    private var fraction: Double {
        let done = Double(model.completedCounts[project.id] ?? 0)
        let open = Double(model.snapshot.todos(in: project.id).count(where: \.isOpen))
        return project.isOpen ? (done + open > 0 ? done / (done + open) : 0) : 1
    }

    var body: some View {
        Circle()
            .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 1.4, dash: project.start == .someday ? [3, 2] : []))
            .overlay { Pie(fraction: fraction).fill(Color.accentColor).padding(3) }
            .frame(width: 17, height: 17)
            .accessibilityLabel("\(Int(fraction * 100)) percent done")
    }

    private struct Pie: Shape {
        var fraction: Double

        func path(in rect: CGRect) -> Path {
            var path = Path()
            guard fraction > 0 else { return path }
            let center = CGPoint(x: rect.midX, y: rect.midY)
            path.move(to: center)
            path.addArc(center: center, radius: rect.width / 2, startAngle: .degrees(-90), endAngle: .degrees(-90 + 360 * fraction), clockwise: false)
            path.closeSubpath()
            return path
        }
    }
}

struct TagLabel: View {
    var title: String

    var body: some View {
        Text(title).font(.caption).foregroundStyle(.secondary)
            .padding(.horizontal, 7).padding(.vertical, 1)
            .overlay(Capsule().strokeBorder(.secondary.opacity(0.35)))
    }
}

/// To-dos dragged from a list onto the sidebar, carried as text with a prefix so other text is ignored.
enum DraggedItems {
    private static let prefix = "whatnext-items:"
    static func encode(_ ids: [String]) -> String { prefix + ids.joined(separator: ",") }
    static func decode(_ texts: [String]) -> [String] {
        texts.filter { $0.hasPrefix(prefix) }.flatMap { $0.dropFirst(prefix.count).split(separator: ",").map(String.init) }
    }
}

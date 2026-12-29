import SwiftUI

/// Text sizes and spacing, measured from Things. iPhone and iPad share one scale; the Mac has a smaller one.
/// Everything here grows with the system's text size.
enum Metrics {
    #if os(iOS)
    static let title: CGFloat = 26
    /// To-dos, headings and everything else in a list
    static let row: CGFloat = 18
    /// Notes, checklists and dates in an open to-do, very slightly smaller than its title
    static let notes: CGFloat = 16
    static let events: CGFloat = 15
    /// The line under a to-do, dates and deadlines
    static let detail: CGFloat = 14
    static let mark: CGFloat = 12
    static let selectMark: CGFloat = 21
    static let rowHeight: CGFloat = 44
    /// Above and below a checklist item
    static let linePadding: CGFloat = 9.5
    /// Around rows with a second line, which end up a little higher
    static let rowPadding: CGFloat = 6
    /// Space above and below a heading
    static let heading = (above: CGFloat(33), below: CGFloat(12))
    #else
    static let title: CGFloat = 22
    static let row: CGFloat = 14
    static let notes: CGFloat = 12.5
    static let events: CGFloat = 13
    static let detail: CGFloat = 12
    static let mark: CGFloat = 10
    static let selectMark: CGFloat = 16
    static let rowHeight: CGFloat = 28
    static let linePadding: CGFloat = 3.5
    static let rowPadding: CGFloat = 3
    static let heading = (above: CGFloat(30), below: CGFloat(8))
    #endif

    /// How far an open or selected to-do reaches past the text on both sides
    static let bleed: CGFloat = 13

    /// The space beside a list. Lines do not get longer than is comfortable to read.
    static func margin(in width: CGFloat) -> CGFloat {
        #if os(iOS)
        width < 500 ? 17 : max(30, (width - 680) / 2)
        #else
        max(50, (width - 860) / 2)
        #endif
    }
}

extension EnvironmentValues {
    @Entry var listMargin: CGFloat = 17
    @Entry var openCard: OpenCard?
}

extension View {
    /// The system font at one of the sizes above
    func textSize(_ size: CGFloat, _ weight: Font.Weight = .regular) -> some View { modifier(ScaledText(size: size, weight: weight)) }

    /// Room for a finger or the pointer, also with a single line
    func rowHeight() -> some View { modifier(RowHeight()) }

    func plainRow() -> some View { modifier(PlainRow()) }
}

private struct ScaledText: ViewModifier {
    @ScaledMetric private var size: CGFloat
    private var weight: Font.Weight

    init(size: CGFloat, weight: Font.Weight) {
        _size = ScaledMetric(wrappedValue: size, relativeTo: .body)
        self.weight = weight
    }

    func body(content: Content) -> some View { content.font(.system(size: size, weight: weight)) }
}

private struct RowHeight: ViewModifier {
    @ScaledMetric(relativeTo: .body) private var height = Metrics.rowHeight

    func body(content: Content) -> some View { content.padding(.vertical, Metrics.rowPadding).frame(minHeight: height) }
}

private struct PlainRow: ViewModifier {
    @Environment(\.listMargin) private var margin

    func body(content: Content) -> some View {
        content.listRowSeparator(.hidden).listRowInsets(EdgeInsets(top: 0, leading: margin, bottom: 0, trailing: margin))
    }
}

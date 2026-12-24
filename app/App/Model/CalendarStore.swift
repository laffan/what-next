import EventKit
import SwiftUI
import WhatNextCore

struct CalendarEvent: Identifiable, Hashable {
    var id: String
    var title: String
    var start: Date
    var isAllDay: Bool
    var color: Color
}

/// Reads the calendars already set up on this device. Events are shown beside to-dos and never leave the device.
@MainActor @Observable
final class CalendarStore {
    private(set) var access = EKEventStore.authorizationStatus(for: .event)
    private(set) var calendars: [EKCalendar] = []
    private var events: [Day: [CalendarEvent]] = [:]

    @ObservationIgnored private let store = EKEventStore()
    @ObservationIgnored private var observer: NSObjectProtocol?

    var isEnabled = UserDefaults.standard.bool(forKey: "showCalendarEvents") {
        didSet {
            UserDefaults.standard.set(isEnabled, forKey: "showCalendarEvents")
            refresh()
        }
    }

    private var hidden = Set(UserDefaults.standard.stringArray(forKey: "hiddenCalendars") ?? []) {
        didSet {
            UserDefaults.standard.set(Array(hidden), forKey: "hiddenCalendars")
            refresh()
        }
    }

    func isShown(_ calendar: EKCalendar) -> Bool { !hidden.contains(calendar.calendarIdentifier) }

    func setShown(_ calendar: EKCalendar, _ shown: Bool) {
        if shown { hidden.remove(calendar.calendarIdentifier) } else { hidden.insert(calendar.calendarIdentifier) }
    }

    func enable() async {
        _ = try? await store.requestFullAccessToEvents()
        access = EKEventStore.authorizationStatus(for: .event)
        isEnabled = access == .fullAccess
    }

    func events(on day: Day) -> [CalendarEvent] { events[day] ?? [] }

    /// Load today and the week that Upcoming lists day by day.
    func refresh() {
        access = EKEventStore.authorizationStatus(for: .event)
        guard isEnabled, access == .fullAccess else {
            events = [:]
            return
        }
        if observer == nil {
            observer = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            }
        }
        calendars = store.calendars(for: .event).sorted { ($0.source.title, $0.title) < ($1.source.title, $1.title) }
        let shown = calendars.filter(isShown)
        let today = Day.today
        var result: [Day: [CalendarEvent]] = [:]
        if !shown.isEmpty {
            let predicate = store.predicateForEvents(withStart: today.date(), end: (today + 8).date(), calendars: shown)
            for event in store.events(matching: predicate) {
                let first = max(Day(event.startDate), today)
                // An event ending at midnight does not reach into the next day.
                let last = min(max(Day(event.endDate.addingTimeInterval(-1)), first), today + 7)
                for number in first.number...max(first.number, last.number) {
                    let day = Day(number: number)
                    result[day, default: []].append(CalendarEvent(
                        id: "\(event.eventIdentifier ?? UUID().uuidString)-\(event.startDate.timeIntervalSince1970)-\(day)",
                        title: event.title ?? "Untitled", start: event.startDate,
                        isAllDay: event.isAllDay || Day(event.startDate) < day, color: Color(cgColor: event.calendar.cgColor)
                    ))
                }
            }
        }
        events = result.mapValues { $0.sorted { ($0.isAllDay ? 0 : 1, $0.start, $0.title) < ($1.isAllDay ? 0 : 1, $1.start, $1.title) } }
    }
}

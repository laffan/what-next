import UserNotifications
import WhatNextCore

/// Keeps this device's notifications in step with the reminders in the library.
@MainActor
final class ReminderScheduler: NSObject, UNUserNotificationCenterDelegate {
    var onComplete: ((String) -> Void)?
    var onOpen: ((String) -> Void)?

    private let center = UNUserNotificationCenter.current()
    private var scheduled: [String: String] = [:]
    private var work: Task<Void, Never>?
    /// The system keeps at most 64 pending notifications per app.
    private static let limit = 60

    override init() {
        super.init()
        center.delegate = self
        center.setNotificationCategories([
            UNNotificationCategory(identifier: "todo", actions: [UNNotificationAction(identifier: "complete", title: "Mark as Completed")],
                                   intentIdentifiers: []),
        ])
    }

    func schedule(_ snapshot: Snapshot) {
        guard !SharedContainer.isTesting else { return }
        let now = Date()
        let upcoming = snapshot.items.values.compactMap { item -> (Item, Date)? in
            guard item.isTask, item.isOpen, let day = item.startDate, let time = item.reminder?.split(separator: ":").compactMap({ Int($0) }), time.count == 2 else { return nil }
            let date = day.date(hour: time[0], minute: time[1])
            return date > now ? (item, date) : nil
        }.sorted { $0.1 < $1.1 }.prefix(Self.limit)

        let wanted = Dictionary(uniqueKeysWithValues: upcoming.map { ($0.0.id, "\($0.1.timeIntervalSince1970) \($0.0.title)") })
        guard wanted != scheduled else { return }
        scheduled = wanted
        let previous = work
        work = Task {
            await previous?.value
            if !wanted.isEmpty {
                guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else { return }
            }
            center.removeAllPendingNotificationRequests()
            for (item, date) in upcoming {
                let content = UNMutableNotificationContent()
                content.title = item.title.isEmpty ? "New To-Do" : item.title
                content.body = String(Markdown.plain(item.notes).prefix(200))
                content.sound = .default
                content.categoryIdentifier = "todo"
                let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: date)
                let trigger = UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
                try? await center.add(UNNotificationRequest(identifier: item.id, content: content, trigger: trigger))
            }
        }
    }

    // The versions with a completion handler: the async ones finish off the main thread, which UIKit does not allow.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        let id = response.notification.request.identifier
        let complete = response.actionIdentifier == "complete"
        DispatchQueue.main.async {
            MainActor.assumeIsolated { complete ? self.onComplete?(id) : self.onOpen?(id) }
            completionHandler()
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }
}

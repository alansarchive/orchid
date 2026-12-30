import AppKit
import UserNotifications

/// Mac notifications: a minute before a call, with Join on them, and an event's own reminders.
/// macOS shows them also when Orchid is closed.
@MainActor final class Nudges: NSObject, UNUserNotificationCenterDelegate {
    static let shared = Nudges()
    static var calls: Bool { UserDefaults.standard.object(forKey: "nudgeCalls") as? Bool ?? true }
    static var reminders: Bool { UserDefaults.standard.object(forKey: "nudgeReminders") as? Bool ?? true }

    struct Nudge: Hashable { let id: String, at: Date, title: String, body: String, link: String?, account: String? }
    private var planned: [Nudge]?
    private var work: Task<Void, Never>?

    func begin() {
        guard !DemoCalendarSource.isOn else { return }
        let c = UNUserNotificationCenter.current()
        c.delegate = self
        c.setNotificationCategories([UNNotificationCategory(identifier: "call", actions: [UNNotificationAction(identifier: "join", title: "Join", options: [])], intentIdentifiers: [])])
    }

    /// What there is to say in the next two days. The Mac's own calendars already remind you through Calendar.
    static func list(_ events: [CalendarEvent], _ calendars: [CalendarInfo], from now: Date) -> [Nudge] {
        var out: [Nudge] = [], seen: Set<String> = []
        let until = now.addingTimeInterval(2 * 86_400), usual = Dictionary(calendars.map { ($0.id, $0.alerts ?? []) }, uniquingKeysWith: { a, _ in a })
        func add(_ n: Nudge) { if n.at > now, n.at < until, seen.insert("\(n.title)|\(n.at.timeIntervalSince1970)").inserted { out.append(n) } }
        for e in events where !e.cancelled {
            let d = e.details, link = e.call, start = d.start, key = "\(d.eventID ?? e.id)@\(Int(start.timeIntervalSince1970))"
            if calls, !d.allDay, let link {
                add(Nudge(id: key + "#call", at: start.addingTimeInterval(-60), title: e.title, body: "Your \(link.kind.rawValue) starts in a minute", link: link.url.absoluteString, account: d.account))
            }
            if reminders, d.inGoogle {
                for m in Set(d.alerts ?? usual[d.calendarID] ?? []) {
                    let when = m == 0 ? "Now" : "In " + Clock.span(m)
                    add(Nudge(id: key + "#\(m)", at: start.addingTimeInterval(-Double(m) * 60), title: e.title, body: d.allDay ? Day.date(e.day).formatted(.dateTime.weekday(.wide).month().day()) : when + ", at " + Clock.short(Day.split(start).minute),
                              link: link?.url.absoluteString, account: d.account))
                }
            }
        }
        return Array(out.sorted { $0.at < $1.at }.prefix(50))
    }

    func plan(_ events: [CalendarEvent], _ calendars: [CalendarInfo]) {
        guard !DemoCalendarSource.isOn else { return }
        let list = Self.list(events, calendars, from: Date())
        // Asked for the first time only once there's something to say.
        guard list != planned else { return }
        if planned == nil, list.isEmpty { UNUserNotificationCenter.current().removeAllPendingNotificationRequests(); return }
        planned = list
        work?.cancel()
        work = Task {
            let c = UNUserNotificationCenter.current()
            guard (try? await c.requestAuthorization(options: [.alert, .sound])) == true, !Task.isCancelled else { return }
            c.removeAllPendingNotificationRequests()
            for n in list where n.at > Date() {
                if Task.isCancelled { return }
                let say = UNMutableNotificationContent()
                say.title = n.title; say.body = n.body; say.sound = .default
                if let l = n.link { say.categoryIdentifier = "call"; say.userInfo = ["link": l, "account": n.account ?? ""] }
                let at = Day.calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: n.at)
                try? await c.add(UNNotificationRequest(identifier: n.id, content: say, trigger: UNCalendarNotificationTrigger(dateMatching: at, repeats: false)))
            }
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions { [.banner, .sound] }
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let info = response.notification.request.content.userInfo, link = info["link"] as? String, account = info["account"] as? String, join = response.actionIdentifier == "join"
        await MainActor.run {
            if join, let link, let call = CallLink.find(link) { NSWorkspace.shared.open(call.address(as: account?.isEmpty == false ? account : nil)) }
            else { NSApp.activate() }
        }
    }
}

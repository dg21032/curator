import CuratorCore
import Observation
import UserNotifications

/// When somebody likes to post.
struct PostDay: Codable, Hashable {
    var weekday = 1, hour = 18, minute = 0
}

/// Says which set is next, on the day somebody picked. Made and kept on the phone. Only the next three are ever planned, so
/// they stop by themselves when nobody opens the app anymore.
@MainActor
@Observable
final class Reminders: NSObject, @preconcurrency UNUserNotificationCenterDelegate {
    static let shared = Reminders()

    /// The set from a reminder that was tapped.
    var opened: UUID?
    private(set) var isDenied = false
    @ObservationIgnored private var last: [String] = []
    @ObservationIgnored private var work: Task<Void, Never>?
    private static let ids = (0..<3).map { "post-\($0)" }

    /// Asks the first time. False when iOS said no.
    func turnOn() async -> Bool {
        let isOn = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
        isDenied = !isOn
        last = []
        return isOn
    }

    /// Looks again even if nothing changed, because the permission may have, or the last three may have gone by.
    func lookAgain() { last = [] }

    func sync(_ next: PhotoSet?, _ day: PostDay?, lastPosted: Date?) {
        let now = [next?.id.uuidString, next?.title, next.map { "\($0.photos.count)" }, day.map { "\($0)" }, lastPosted.map { "\($0)" }].map { $0 ?? "" }
        guard now != last else { return }
        last = now
        let before = work
        work = Task {
            await before?.value
            let center = UNUserNotificationCenter.current()
            center.removePendingNotificationRequests(withIdentifiers: Self.ids)
            guard let next, let day else { return }
            let status = await center.notificationSettings().authorizationStatus
            isDenied = status == .denied
            guard status == .authorized else { return }
            // Somebody who just posted doesn't need to hear about the next one that evening.
            var from = max(Date(), lastPosted?.addingTimeInterval(3 * 86400) ?? .distantPast)
            for id in Self.ids {
                guard let at = Calendar.current.nextDate(after: from, matching: DateComponents(hour: day.hour, minute: day.minute, weekday: day.weekday), matchingPolicy: .nextTime) else { return }
                let content = UNMutableNotificationContent()
                content.title = "\(next.title) is next"
                content.body = "\(next.photos.count) photos, in the order you chose. Tap to save them."
                content.sound = .default
                content.userInfo = ["set": next.id.uuidString]
                let when = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: at)
                try? await center.add(UNNotificationRequest(identifier: id, content: content, trigger: UNCalendarNotificationTrigger(dateMatching: when, repeats: false)))
                from = at
            }
        }
    }

    // With a completion handler, so iOS gets its answer on the main thread, where it insists on it.
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler done: @escaping () -> Void) {
        opened = (response.notification.request.content.userInfo["set"] as? String).flatMap(UUID.init(uuidString:))
        done()
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification, withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void) { done([.banner]) }
}

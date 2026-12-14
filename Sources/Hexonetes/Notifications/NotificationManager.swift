import AppKit
import UserNotifications

@Observable
final class NotificationManager: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationManager()

    enum Category: String, CaseIterable {
        case appearance, clusterAlert, operation, container

        var title: String {
            switch self {
            case .appearance: "Appearance changes"
            case .clusterAlert: "Cluster alerts (CrashLoop, OOM, NotReady nodes)"
            case .operation: "Operations (apply, scale, delete, drain)"
            case .container: "Docker & containerd"
            }
        }
    }

    struct InAppNotice: Identifiable {
        let id = UUID()
        let title: String
        let body: String
        let date = Date()
        let category: Category
    }

    private(set) var authorized = false
    private(set) var history: [InAppNotice] = []

    private var available: Bool { Bundle.main.bundleIdentifier != nil && Bundle.main.bundleURL.pathExtension == "app" }

    func isEnabled(_ category: Category) -> Bool {
        UserDefaults.standard.object(forKey: "notify.\(category.rawValue)") as? Bool ?? true
    }

    func setEnabled(_ category: Category, _ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: "notify.\(category.rawValue)")
    }

    func setup() {
        guard available else { return }
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
            Task { @MainActor in self.authorized = granted }
        }
    }

    func post(title: String, body: String, category: Category) {
        history.insert(InAppNotice(title: title, body: body, category: category), at: 0)
        if history.count > 200 { history.removeLast(history.count - 200) }
        guard available, isEnabled(category) else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = category == .clusterAlert ? .default : nil
        content.threadIdentifier = category.rawValue
        if let url = AppIconManager.shared.iconFileURL(for: AppIconManager.shared.current),
           let attachment = try? UNNotificationAttachment(identifier: "icon", url: url, options: [UNNotificationAttachmentOptionsTypeHintKey: "public.png"]) {
            content.attachments = [attachment]
        }
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }
}

import Foundation
import UserNotifications

/// Signature de l'app : avec un Apple ID gratuit, elle expire au bout de 7 jours.
/// AltStore et Sideloadly embarquent le profil de signature dans l'app, d'où on lit la date.
enum Signature {
    static var expiryDate: Date? {
        guard let path = Bundle.main.path(forResource: "embedded", ofType: "mobileprovision"),
              let data = FileManager.default.contents(atPath: path) else { return nil }
        // Le profil est un plist entouré d'une signature binaire : on isole la partie XML.
        guard let start = data.range(of: Data("<?xml".utf8)),
              let end = data.range(of: Data("</plist>".utf8), options: [], in: start.lowerBound..<data.endIndex)
        else { return nil }
        let xml = data.subdata(in: start.lowerBound..<end.upperBound)
        let plist = try? PropertyListSerialization.propertyList(from: xml, format: nil) as? [String: Any]
        return plist?["ExpirationDate"] as? Date
    }

    /// Jours restants, arrondis au supérieur ; `nil` si l'app n'est pas signée par un profil (simulateur, etc.).
    static var daysLeft: Int? {
        guard let expiry = expiryDate else { return nil }
        return max(0, Int((expiry.timeIntervalSinceNow / 86_400).rounded(.up)))
    }
}

/// Notification locale la veille de l'expiration, pour penser à rafraîchir l'app dans AltStore.
@MainActor
enum RenewalReminder {
    nonisolated static let defaultsKey = "renewalReminder"
    private static let identifier = "sillon.renewal"

    static var isEnabled: Bool {
        UserDefaults.standard.object(forKey: defaultsKey) as? Bool ?? true
    }

    /// Reprogramme le rappel d'après la date d'expiration actuelle (elle recule à chaque renouvellement).
    static func refresh() async {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [identifier])
        guard isEnabled, let expiry = Signature.expiryDate else { return }

        // Un jour avant l'expiration ; s'il reste moins d'un jour, dans cinq minutes.
        let fireDate = max(expiry.addingTimeInterval(-86_400), Date().addingTimeInterval(300))
        guard fireDate < expiry else { return }

        if await center.notificationSettings().authorizationStatus == .notDetermined {
            _ = try? await center.requestAuthorization(options: [.alert, .sound])
        }
        guard await center.notificationSettings().authorizationStatus == .authorized else { return }

        let content = UNMutableNotificationContent()
        content.title = "Sillon expire bientôt"
        content.body = "Ouvre AltStore, onglet Mes apps, puis Rafraîchir. Si c'est déjà fait, ignore ce message."
        content.sound = .default

        let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: fireDate)
        let trigger = UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
        try? await center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: trigger))
    }
}

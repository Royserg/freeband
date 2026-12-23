#if os(iOS)
import UIKit
import UserNotifications

struct NotificationReadiness {
    var sharing: SharingState = .unknown
    var alerts: UNAuthorizationStatus?
    var refresh: Bool?
    var lowPower = false

    var alertDetail: String {
        switch alerts {
        case .authorized: return String(localized: "Allowed for Find Phone and the morning summary.")
        case .provisional, .ephemeral: return String(localized: "Limited permission. Review notification settings.")
        case .denied: return String(localized: "Off. Tap to open iPhone settings.")
        case .notDetermined: return String(localized: "Tap to allow Find Phone and morning alerts.")
        default: return String(localized: "Checking…")
        }
    }

    var refreshDetail: String {
        if lowPower { return String(localized: "Low Power Mode can delay sync.") }
        switch refresh {
        case true?: return String(localized: "Available. iOS decides when to sync.")
        case false?: return String(localized: "Restricted. Check Settings → General → Background App Refresh.")
        case nil: return String(localized: "Checking…")
        }
    }
}

extension SharingState {
    var detail: String {
        switch self {
        case .authorized: String(localized: "iOS allows sharing with this band.")
        case .unconfirmed: String(localized: "Check Settings → Bluetooth → ⓘ → Share System Notifications.")
        case .offline: String(localized: "Bluetooth is unavailable. Check iPhone settings.")
        case .unknown: String(localized: "No connected band to check. Sync and check Bluetooth sharing.")
        }
    }
}

extension AppModel {
    func readiness(_ id: UUID) async -> NotificationReadiness {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        return NotificationReadiness(sharing: link.sharingState(for: id), alerts: settings.authorizationStatus,
                                     refresh: UIApplication.shared.backgroundRefreshStatus == .available,
                                     lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled)
    }
}
#endif

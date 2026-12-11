// Meeting reminders as user notifications (ADR 0016). The planner in HuskeKit
// decides which reminders should exist; this makes the notification center
// match: add or replace what is planned, remove what no longer is, never show
// the same reminder twice, and clear delivered ones 10 minutes after their
// meeting started.
//
// Reminders are scheduled ahead with time-interval triggers, so the system
// delivers them on time even while Huske sits idle in the menu bar (App Nap
// can delay an app's own timers by minutes).

import AppKit
import Foundation
import HuskeKit
import UserNotifications

@MainActor
final class MeetingNotifier: NSObject {
    /// A reminder or one of its buttons was clicked (`nil` action: the
    /// reminder itself).
    var onAction: ((ReminderAction?, ReminderTarget) -> Void)?

    private(set) var authorization: UNAuthorizationStatus = .notDetermined
    /// Banners leave the screen after a few seconds; alerts stay until
    /// answered. Settings suggests the latter when reminders are banners.
    private(set) var alertStyle: UNAlertStyle = .none
    /// Reminders shown at once because their meeting was found inside the
    /// lead window: never shown again, even before the center reports them
    /// delivered.
    private var firedNow = Set<String>()

    /// Notifications need a real app bundle; `swift run` has none (and
    /// `UNUserNotificationCenter.current()` traps without one).
    static var isSupported: Bool {
        Bundle.main.bundleURL.pathExtension == "app" && Bundle.main.bundleIdentifier != nil
    }

    private var center: UNUserNotificationCenter? {
        Self.isSupported ? UNUserNotificationCenter.current() : nil
    }

    /// Must run before the app finishes launching, so a click that launched
    /// Huske is delivered.
    func becomeDelegate() {
        center?.delegate = self
    }

    func registerCategories() {
        guard let center else { return }
        let categories = ReminderCategory.allCases.map { category in
            UNNotificationCategory(
                identifier: category.rawValue,
                actions: category.actions.map(Self.action),
                intentIdentifiers: [],
                options: [])
        }
        center.setNotificationCategories(Set(categories))
    }

    private static func action(_ action: ReminderAction) -> UNNotificationAction {
        switch action {
        case .joinAndRecord:
            return UNNotificationAction(identifier: action.rawValue, title: "Join and record", options: [.foreground])
        case .join:
            return UNNotificationAction(identifier: action.rawValue, title: "Join", options: [.foreground])
        case .record:
            return UNNotificationAction(identifier: action.rawValue, title: "Record", options: [])
        }
    }

    /// Asks once (the system prompt); afterwards reports the current answer.
    @discardableResult
    func requestAuthorization() async -> UNAuthorizationStatus {
        guard let center else { return .denied }
        let settings = await center.notificationSettings()
        if settings.authorizationStatus == .notDetermined {
            _ = try? await center.requestAuthorization(options: [.alert, .sound])
        }
        await refreshAuthorization()
        return authorization
    }

    func refreshAuthorization() async {
        guard let center else { return }
        let settings = await center.notificationSettings()
        authorization = settings.authorizationStatus
        alertStyle = settings.alertStyle
    }

    /// System Settings → Notifications, on Huske's page when macOS can.
    static func openSettings() {
        var link = "x-apple.systempreferences:com.apple.Notifications-Settings.extension"
        if let id = Bundle.main.bundleIdentifier { link += "?id=\(id)" }
        if let url = URL(string: link) { NSWorkspace.shared.open(url) }
    }

    /// Make pending and delivered meeting reminders match `plan`.
    func reconcile(_ plan: [PlannedReminder]) {
        guard let center else { return }
        Task { @MainActor in
            let pending = await center.pendingNotificationRequests()
                .map(\.identifier)
                .filter { $0.hasPrefix(PlannedReminder.idPrefix) }
            let delivered = await center.deliveredNotifications()
                .filter { $0.request.identifier.hasPrefix(PlannedReminder.idPrefix) }
            let deliveredIDs = Set(delivered.map(\.request.identifier))
            let planned = Set(plan.map(\.id))

            let stale = pending.filter { !planned.contains($0) }
            if !stale.isEmpty { center.removePendingNotificationRequests(withIdentifiers: stale) }

            let now = Date()
            let expired = MeetingReminderPlanner.expired(
                delivered: delivered.map { note in
                    (id: note.request.identifier, start: ReminderTarget(userInfo: note.request.content.userInfo)?.start)
                },
                now: now)
            if !expired.isEmpty { center.removeDeliveredNotifications(withIdentifiers: expired) }

            for reminder in plan where !deliveredIDs.contains(reminder.id) {
                let wait = reminder.fireDate.timeIntervalSince(now)
                if wait <= 0 {
                    // Found inside its lead window: show it now, once.
                    guard !firedNow.contains(reminder.id) else { continue }
                    firedNow.insert(reminder.id)
                }
                let request = UNNotificationRequest(
                    identifier: reminder.id,
                    content: Self.content(for: reminder),
                    trigger: UNTimeIntervalNotificationTrigger(timeInterval: max(1, wait), repeats: false))
                try? await center.add(request)
            }
            // Forget immediate fires whose meeting is long gone.
            firedNow = firedNow.filter { planned.contains($0) || deliveredIDs.contains($0) }
        }
    }

    func removeAll() {
        guard let center else { return }
        Task { @MainActor in
            let pending = await center.pendingNotificationRequests().map(\.identifier)
                .filter { $0.hasPrefix(PlannedReminder.idPrefix) }
            let delivered = await center.deliveredNotifications().map(\.request.identifier)
                .filter { $0.hasPrefix(PlannedReminder.idPrefix) }
            center.removePendingNotificationRequests(withIdentifiers: pending)
            center.removeDeliveredNotifications(withIdentifiers: delivered)
        }
    }

    private static func content(for reminder: PlannedReminder) -> UNNotificationContent {
        let content = UNMutableNotificationContent()
        content.title = reminder.title
        content.body = reminder.body
        content.categoryIdentifier = reminder.category.rawValue
        content.userInfo = reminder.userInfo
        content.sound = .default
        content.threadIdentifier = "huske.meetings"
        return content
    }
}

extension MeetingNotifier: UNUserNotificationCenterDelegate {
    /// Show reminders even while Huske is the frontmost app.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let identifier = response.notification.request.identifier
        guard identifier.hasPrefix(PlannedReminder.idPrefix) else { return }
        let actionID = response.actionIdentifier
        guard actionID != UNNotificationDismissActionIdentifier,
              let target = ReminderTarget(userInfo: response.notification.request.content.userInfo)
        else { return }
        let action = ReminderAction(rawValue: actionID)
        await MainActor.run {
            self.onAction?(action, target)
        }
    }
}

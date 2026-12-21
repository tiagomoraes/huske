// Meeting reminders as user notifications (ADR 0016). The planner in HuskeKit
// decides which reminders should exist; this makes the notification center
// match: add or replace what is planned, remove what no longer is, never show
// the same reminder twice (ReminderLedger, kept across launches), and clear
// delivered ones 10 minutes after their meeting started.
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
    static let ledgerKey = "huskeMeetingReminderLedger"
    /// What was handed to the center and when it shows, so nothing shows twice.
    private var ledger: ReminderLedger = {
        guard let data = UserDefaults.standard.data(forKey: MeetingNotifier.ledgerKey),
              let ledger = try? JSONDecoder().decode(ReminderLedger.self, from: data)
        else { return ReminderLedger() }
        return ledger
    }() {
        didSet {
            guard ledger != oldValue else { return }
            UserDefaults.standard.set(try? JSONEncoder().encode(ledger), forKey: Self.ledgerKey)
        }
    }
    /// Bumped by every reconcile and removeAll: one that finds a newer one
    /// started while it read the center leaves the work to it, so an older
    /// plan (say, from before recording started) never lands last.
    private var generation = 0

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

    /// The buttons, in the category's order: macOS keeps it in the Options
    /// menu and the expanded notification, so "Join and record" leads.
    func registerCategories() {
        guard let center else { return }
        let categories = ReminderCategory.allCases.map { category in
            UNNotificationCategory(
                identifier: category.rawValue,
                actions: category.actions.map { Self.action($0, in: category) },
                intentIdentifiers: [],
                options: [])
        }
        center.setNotificationCategories(Set(categories))
    }

    /// The same identifier means the same act in every category; only the
    /// title changes ("Join only" in a menu, "Join" alone).
    private static func action(_ action: ReminderAction, in category: ReminderCategory) -> UNNotificationAction {
        let title = category.title(of: action)
        switch action {
        case .joinAndRecord, .join:
            return UNNotificationAction(identifier: action.rawValue, title: title, options: [.foreground])
        case .record:
            // Recording needs no window: Huske stays where it is.
            return UNNotificationAction(identifier: action.rawValue, title: title, options: [])
        }
    }

    /// Asks once (the system prompt); afterwards reports the current answer.
    @discardableResult
    func requestAuthorization() async -> UNAuthorizationStatus {
        guard let center else { return .denied }
        if await Self.settings(of: center).status == .notDetermined {
            await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                center.requestAuthorization(options: [.alert, .sound]) { @Sendable _, _ in done.resume() }
            }
        }
        await refreshAuthorization()
        return authorization
    }

    func refreshAuthorization() async {
        guard let center else { return }
        (authorization, alertStyle) = await Self.settings(of: center)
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
        generation += 1
        let mine = generation
        Task { @MainActor in
            let pending = await Self.pendingIDs(in: center)
            let delivered = await Self.delivered(in: center)
            guard mine == generation else { return }
            let planned = Set(plan.map(\.id))

            let stale = pending.filter { !planned.contains($0) }
            if !stale.isEmpty { center.removePendingNotificationRequests(withIdentifiers: stale) }

            let now = Date()
            let expired = MeetingReminderPlanner.expired(delivered: delivered, now: now)
            if !expired.isEmpty { center.removeDeliveredNotifications(withIdentifiers: expired) }

            // Already shown, or in Notification Center: left alone. Due (found
            // after its moment): shown now, once. Otherwise added or replaced,
            // so a pending reminder carries the latest recording state.
            for reminder in ledger.reconcile(plan: plan, delivered: Set(delivered.map(\.id)), now: now) {
                let wait = reminder.fireDate.timeIntervalSince(now)
                let request = UNNotificationRequest(
                    identifier: reminder.id,
                    content: Self.content(for: reminder),
                    trigger: UNTimeIntervalNotificationTrigger(timeInterval: max(1, wait), repeats: false))
                Self.schedule(request, on: center)
            }
        }
    }

    func removeAll() {
        generation += 1
        ledger.removeAll()
        guard let center else { return }
        Task { @MainActor in
            let pending = await Self.pendingIDs(in: center)
            let delivered = await Self.delivered(in: center).map(\.id)
            center.removePendingNotificationRequests(withIdentifiers: pending)
            center.removeDeliveredNotifications(withIdentifiers: delivered)
        }
    }

    // MARK: notification center reads
    //
    // The completion-handler forms, with `@Sendable` handlers that hand back
    // plain values. The async forms would send the center (and get back
    // settings and requests) across isolation, which older SDKs — without
    // Sendable annotations on UserNotifications — reject in Swift 6 mode.
    // `@Sendable` also keeps the handlers off the main actor, so the runtime
    // doesn't trap when the system calls them on its own queue.

    private static func settings(of center: UNUserNotificationCenter) async
        -> (status: UNAuthorizationStatus, style: UNAlertStyle)
    {
        await withCheckedContinuation { done in
            center.getNotificationSettings { @Sendable settings in
                done.resume(returning: (settings.authorizationStatus, settings.alertStyle))
            }
        }
    }

    /// Fire and forget: a failure only means one reminder doesn't show.
    private static func schedule(_ request: UNNotificationRequest, on center: UNUserNotificationCenter) {
        center.add(request, withCompletionHandler: nil)
    }

    /// Identifiers of Huske's pending meeting reminders.
    private static func pendingIDs(in center: UNUserNotificationCenter) async -> [String] {
        await withCheckedContinuation { done in
            center.getPendingNotificationRequests { @Sendable requests in
                done.resume(returning: requests.map(\.identifier).filter { $0.hasPrefix(PlannedReminder.idPrefix) })
            }
        }
    }

    /// Huske's delivered meeting reminders, with their meeting's start.
    private static func delivered(in center: UNUserNotificationCenter) async -> [(id: String, start: Date?)] {
        await withCheckedContinuation { done in
            center.getDeliveredNotifications { @Sendable notes in
                done.resume(returning: notes.compactMap { note -> (id: String, start: Date?)? in
                    let request = note.request
                    guard request.identifier.hasPrefix(PlannedReminder.idPrefix) else { return nil }
                    return (id: request.identifier, start: ReminderTarget(userInfo: request.content.userInfo)?.start)
                })
            }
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

// The calendar in Huske.app (ADR 0016): connects to the Mac's calendars,
// keeps the meetings of the current window, and feeds three things from them —
// the menu bar agenda, the meeting reminders (MeetingNotifier) and the
// snapshot the engine reads to name meetings in transcripts.
//
// Nothing here runs until the person presses Connect (or connected before):
// a fresh install never asks for calendar access by itself.

import AppKit
import Foundation
import HuskeKit
import Observation

@MainActor
@Observable
final class CalendarController {
    static let enabledKey = "huskeCalendarEnabled"
    static let hiddenKey = "huskeCalendarHidden"
    static let onlyWithLinkKey = "huskeCalendarOnlyWithLink"
    static let remindersKey = "huskeMeetingReminders"
    static let leadKey = "huskeMeetingReminderLead"
    static let countdownKey = "huskeMenuBarCountdown"

    // MARK: preferences (UserDefaults)

    /// The person connected the calendar in Huske (and has not disconnected).
    private(set) var enabled = UserDefaults.standard.bool(forKey: CalendarController.enabledKey)

    var hiddenCalendarIDs: Set<String> =
        Set(UserDefaults.standard.stringArray(forKey: CalendarController.hiddenKey) ?? [])
    {
        didSet {
            UserDefaults.standard.set(hiddenCalendarIDs.sorted(), forKey: Self.hiddenKey)
            refresh()
        }
    }

    var onlyWithCallLink = UserDefaults.standard.bool(forKey: CalendarController.onlyWithLinkKey) {
        didSet {
            UserDefaults.standard.set(onlyWithCallLink, forKey: Self.onlyWithLinkKey)
            refresh()
        }
    }

    var remindersEnabled: Bool =
        (UserDefaults.standard.object(forKey: CalendarController.remindersKey) as? Bool) ?? true
    {
        didSet {
            UserDefaults.standard.set(remindersEnabled, forKey: Self.remindersKey)
            if remindersEnabled { Task { await notifier.requestAuthorization() } }
            replan()
        }
    }

    /// Minutes before a meeting; 0 is at its start, the default. A choice
    /// made before "at the start" existed is kept (`integer(forKey:)` can't
    /// tell a stored 0 from nothing stored, hence `object`).
    var reminderLeadMinutes: Int = MeetingReminderPlanner.lead(
        stored: UserDefaults.standard.object(forKey: CalendarController.leadKey) as? Int)
    {
        didSet {
            UserDefaults.standard.set(reminderLeadMinutes, forKey: Self.leadKey)
            replan()
        }
    }

    /// "in 4m · Weekly sync" next to the menu bar mark. Off by default.
    var menuBarCountdown = UserDefaults.standard.bool(forKey: CalendarController.countdownKey) {
        didSet { UserDefaults.standard.set(menuBarCountdown, forKey: Self.countdownKey) }
    }

    // MARK: state

    private(set) var access: CalendarAccess = .notDetermined
    private(set) var calendars: [CalendarInfo] = []
    /// Every event in the window, before preferences.
    private(set) var events: [MeetingEvent] = []
    /// Ticks every 30 s while connected, so countdowns move.
    private(set) var now = Date()
    private(set) var snapshotError: String?

    let notifier = MeetingNotifier()

    @ObservationIgnored private weak var model: AppModel?
    @ObservationIgnored private var source: CalendarSource?
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var wakeObserver: NSObjectProtocol?
    @ObservationIgnored private var lastLoad = Date.distantPast
    @ObservationIgnored private var lastPlan = Date.distantPast
    @ObservationIgnored private var lastPlannedState: RecordingState?
    @ObservationIgnored private var lastSnapshotURL: URL?
    @ObservationIgnored private var started = false
    @ObservationIgnored private var watchingRecording = false

    /// This build can read calendars (a packaged Huske.app; never `swift run`).
    var supported: Bool { previewSupported || isDemo || CalendarSupport.isAvailable }
    @ObservationIgnored private var previewSupported = false
    private var isDemo: Bool { model?.isDemo ?? false }

    // MARK: derived

    var preferences: CalendarPreferences {
        CalendarPreferences(hiddenCalendarIDs: hiddenCalendarIDs, onlyWithCallLink: onlyWithCallLink)
    }

    /// The meetings to show and remind about, earliest first.
    var meetings: [MeetingEvent] {
        guard enabled, access.canRead else { return [] }
        return MeetingAgenda.meetings(events, preferences: preferences)
    }

    /// The meeting happening now, else the next within a day.
    var nextMeeting: MeetingEvent? {
        MeetingAgenda.next(in: meetings, now: now, horizon: 86_400)
    }

    /// Today's meetings after `nextMeeting`.
    var laterToday: [MeetingEvent] {
        let next = nextMeeting
        return MeetingAgenda.restOfDay(in: meetings, now: now).filter { $0.id != next?.id }
    }

    /// The menu bar's countdown text, when switched on and a meeting is within
    /// 15 minutes (or happening).
    var countdownText: String? {
        guard menuBarCountdown, let next = nextMeeting,
              next.start.timeIntervalSince(now) <= 15 * 60
        else { return nil }
        let when = MeetingAgenda.compactCountdown(start: next.start, end: next.end, now: now)
        guard !when.isEmpty else { return nil }
        let title = next.displayTitle
        let short = title.count > 18 ? String(title.prefix(17)) + "…" : title
        return when == "now" ? "now · \(short)" : "in \(when) · \(short)"
    }

    // MARK: lifecycle

    func attach(model: AppModel) {
        self.model = model
        notifier.onAction = { [weak self] action, target in
            self?.perform(action, on: target)
        }
        watchRecordingState()
    }

    /// From bootstrap: resume a calendar connected at an earlier launch.
    func start() {
        guard !started else {
            refresh()
            return
        }
        if isDemo {
            started = true
            enabled = true
            source = StaticCalendarSource.demo()
            access = .granted
            reload()
            startTimer()
            return
        }
        guard supported else {
            access = .unavailable
            return
        }
        notifier.registerCategories()
        let source = EventKitCalendarSource()
        source.setChangeHandler { [weak self] in self?.reload() }
        self.source = source
        access = source.access
        started = true
        if enabled {
            if !access.canRead {
                // Access was taken back in System Settings: forget what we had.
                clearDerivedState()
            } else {
                reload()
            }
            startTimer()
        }
    }

    /// Connect: ask for access (the system prompt, once), then load.
    func connect() async {
        if !started { start() }
        guard let source, supported else { return }
        access = await source.requestAccess()
        guard access.canRead else { return }
        setEnabled(true)
        if remindersEnabled { await notifier.requestAuthorization() }
        reload()
        startTimer()
    }

    func disconnect() {
        setEnabled(false)
        clearDerivedState()
        stopTimer()
    }

    /// The access state may have changed in System Settings.
    func recheckAccess() {
        guard let source else { return }
        let before = access
        access = source.access
        if before != access {
            if access.canRead, enabled { reload() } else if !access.canRead { clearDerivedState() }
        }
    }

    func openPrivacySettings() {
        let link = "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars"
        if let url = URL(string: link) { NSWorkspace.shared.open(url) }
    }

    func openInternetAccounts() {
        let link = "x-apple.systempreferences:com.apple.Internet-Accounts-Settings.extension"
        if let url = URL(string: link) { NSWorkspace.shared.open(url) }
    }

    private func setEnabled(_ value: Bool) {
        enabled = value
        UserDefaults.standard.set(value, forKey: Self.enabledKey)
    }

    private func clearDerivedState() {
        events = []
        calendars = []
        notifier.removeAll()
        if let url = lastSnapshotURL ?? snapshotURL() { CalendarSnapshot.remove(at: url) }
        lastSnapshotURL = nil
    }

    // MARK: loading

    /// Re-read the calendars and the window of events, then refresh outputs.
    func reload() {
        guard let source else { return }
        access = source.access
        guard enabled, access.canRead else { return }
        now = Date()
        let window = CalendarSnapshot.window(around: now)
        calendars = source.calendars()
        events = source.events(from: window.start, to: window.end)
        lastLoad = now
        refresh()
    }

    /// Outputs that depend on events + preferences: the snapshot and the plan.
    func refresh() {
        guard enabled, access.canRead else { return }
        writeSnapshot()
        replan()
    }

    private func startTimer() {
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        timer.tolerance = 5
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.reload() }
        }
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
        if let wakeObserver { NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver) }
        wakeObserver = nil
    }

    private func tick() {
        now = Date()
        guard enabled else { return }
        // The window moves; EventKit change notifications cover edits.
        if now.timeIntervalSince(lastLoad) > 15 * 60 {
            reload()
            return
        }
        // Recording changes re-plan at once (watchRecordingState); this is
        // the backstop.
        if now.timeIntervalSince(lastPlan) > 5 * 60 || recordingState != lastPlannedState {
            replan()
        }
    }

    /// Re-plan the moment recording starts, stops, pauses or resumes, so a
    /// reminder already scheduled shows the right buttons when it fires:
    /// Join and record / Record only / Join only while idle, only Join while
    /// recording. The session's snapshot changes several times a second;
    /// the check is a comparison, and nothing is re-planned unless the
    /// state really moved.
    private func watchRecordingState() {
        guard !watchingRecording, model != nil else { return }
        watchingRecording = true
        withObservationTracking {
            _ = recordingState
        } onChange: { [weak self] in
            // Called before the change lands; look once it has.
            Task { @MainActor in self?.recordingStateMayHaveChanged() }
        }
    }

    private func recordingStateMayHaveChanged() {
        watchingRecording = false
        watchRecordingState()
        guard started, enabled, access.canRead, remindersEnabled,
              recordingState != lastPlannedState
        else { return }
        replan()
    }

    // MARK: reminders

    var recordingState: RecordingState {
        guard let session = model?.session, session.isBusy else { return .idle }
        return session.snapshot?.paused == true ? .paused : .recording
    }

    /// Make the pending reminders match the current meetings and settings.
    func replan() {
        guard !isDemo else { return }
        lastPlan = Date()
        let state = recordingState
        lastPlannedState = state
        guard enabled, access.canRead, remindersEnabled else {
            notifier.removeAll()
            return
        }
        let plan = MeetingReminderPlanner.plan(
            meetings: meetings, now: Date(), leadMinutes: reminderLeadMinutes, recording: state)
        notifier.reconcile(plan)
    }

    /// A reminder (or the menu) asked for something. The event is read again
    /// first: if it moved or was cancelled since the reminder was planned,
    /// nothing happens.
    func perform(_ action: ReminderAction?, on target: ReminderTarget) {
        // A click can be what launched Huske, before start-up reached us.
        if !started { start() }
        reload()
        let current = events.first { $0.id == target.eventID && $0.start == target.start }
        guard let current, current.end > Date(), !current.declined else {
            if action == nil { model?.openMainWindow() }
            return
        }
        perform(action, on: current)
    }

    /// From the menu: act on a meeting already on screen.
    func perform(_ action: ReminderAction?, on meeting: MeetingEvent) {
        switch action {
        case .joinAndRecord?:
            model?.ensureRecording()
            open(meeting.joinURL)
        case .join?:
            open(meeting.joinURL)
        case .record?:
            model?.ensureRecording()
        case nil:
            // A plain click on the reminder: the call if there is one, else
            // Huske. Never a recording — only a button that says so records.
            if let url = meeting.joinURL { open(url) } else { model?.openMainWindow() }
        }
    }

    private func open(_ url: URL?) {
        guard let url, url.scheme?.lowercased() == "https" else { return }
        NSWorkspace.shared.open(url)
    }

    // MARK: engine snapshot

    /// Where the engine reads the snapshot — only known when the engine's
    /// config has the key, i.e. the engine can read it (ADR 0016).
    private func snapshotURL() -> URL? {
        guard let path = model?.config.snapshot?.string("calendar_snapshot_path"), !path.isEmpty
        else { return nil }
        return URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
    }

    /// Whether the engine in use names meetings in transcripts.
    var engineNamesMeetings: Bool {
        model?.config.snapshot?.string("calendar_metadata") != nil
    }

    private func writeSnapshot() {
        guard !isDemo, enabled, access.canRead, let url = snapshotURL() else { return }
        if let previous = lastSnapshotURL, previous != url { CalendarSnapshot.remove(at: previous) }
        let window = CalendarSnapshot.window(around: Date())
        let meetings = MeetingAgenda.snapshotMeetings(events, hiddenCalendarIDs: hiddenCalendarIDs)
        do {
            let data = try CalendarSnapshot.encode(
                meetings: meetings, windowStart: window.start, windowEnd: window.end,
                generatedAt: Date())
            try CalendarSnapshot.write(data, to: url)
            lastSnapshotURL = url
            snapshotError = nil
        } catch {
            snapshotError = error.localizedDescription
        }
    }

    /// Preview/render seam: a fixed calendar, connected or not, with no
    /// reminders and no snapshot.
    func _previewInject(source: StaticCalendarSource, connected: Bool) {
        previewSupported = true
        self.source = source
        started = true
        access = connected ? source.access : .notDetermined
        enabled = connected
        guard connected else { return }
        now = Date()
        let window = CalendarSnapshot.window(around: now)
        calendars = source.calendars()
        events = source.events(from: window.start, to: window.end)
    }

    /// The engine config was (re)loaded: the snapshot path may be new.
    func engineConfigChanged() {
        writeSnapshot()
    }
}

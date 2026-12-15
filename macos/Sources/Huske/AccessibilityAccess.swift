import AppKit
import ApplicationServices
import Observation

/// Huske's Accessibility permission, which speaker names from call windows
/// need (ADR 0015). macOS asks the app that started the engine, so this is the
/// permission `huske-callwatch` runs under, and the app can check it itself.
///
/// macOS gives no callback when the switch in System Settings flips, so after
/// asking, this polls `AXIsProcessTrusted()` until it does (or gives up).
@MainActor
@Observable
final class AccessibilityAccess {
    /// Set once the guide has opened on its own, so it never nags.
    static let offeredKey = "huskeAccessibilityGuideOffered"
    /// Off while rendering screens: a render must not open sheets or write
    /// the user's defaults.
    static var offersOnItsOwn = true

    /// The Accessibility list in System Settings.
    static let settingsURL = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")

    private(set) var trusted: Bool
    /// Asked, and watching for the switch in System Settings.
    private(set) var waiting = false
    /// Asked at least once while this app runs: the first step is done.
    private(set) var asked = false
    /// The guide sheet.
    var guideVisible = false

    @ObservationIgnored private var poll: Task<Void, Never>?

    init() {
        trusted = AXIsProcessTrusted()
    }

    /// Re-read the permission; it can change in System Settings at any time.
    func refresh() {
        trusted = AXIsProcessTrusted()
        if trusted { stopWaiting() }
    }

    /// Put Huske in the Accessibility list, where it shows with its switch
    /// off (macOS also shows its own prompt the first time), open the pane
    /// with that switch, and watch for it.
    func ask() {
        trusted = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        asked = true
        guard !trusted else { return }
        if let url = Self.settingsURL {
            NSWorkspace.shared.open(url)
        }
        startWaiting()
    }

    /// Open the guide on its own, once ever: when names are on and macOS
    /// hasn't allowed them yet. After that, "Allow…" in the warning and the
    /// Calls card asks (`request()`).
    func offerIfNeeded(callNamesOn: Bool) {
        guard Self.offersOnItsOwn, callNamesOn, !trusted, !guideVisible else { return }
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: Self.offeredKey) else { return }
        defaults.set(true, forKey: Self.offeredKey)
        guideVisible = true
    }

    func showGuide() {
        refresh()
        guideVisible = true
    }

    /// "Allow…": ask macOS right away instead of describing where to go —
    /// its own prompt the first time, then the pane with Huske's switch — and
    /// keep the guide open behind System Settings, where it ticks off the
    /// switch and says when it worked.
    func request() {
        refresh()
        guideVisible = true
        guard !trusted else { return }
        ask()
    }

    private func startWaiting() {
        waiting = true
        poll?.cancel()
        poll = Task { [weak self] in
            // Five minutes is plenty to find one switch; a later change is
            // picked up when Huske comes to the front again.
            for _ in 0..<300 {
                try? await Task.sleep(for: .seconds(1))
                guard let self, !Task.isCancelled else { return }
                if AXIsProcessTrusted() {
                    self.trusted = true
                    self.waiting = false
                    // Back from System Settings to the guide that says it worked.
                    if self.guideVisible { NSApp.activate() }
                    return
                }
            }
            self?.waiting = false
        }
    }

    private func stopWaiting() {
        poll?.cancel()
        poll = nil
        waiting = false
    }

    /// Screen renders: a fixed state, no polling, no defaults.
    func _previewInject(trusted: Bool, asked: Bool, waiting: Bool) {
        self.trusted = trusted
        self.asked = asked
        self.waiting = waiting
    }
}

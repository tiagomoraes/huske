// The apps a call can be read from, and how `huske-callwatch` tells which one
// holds the microphone. Pure, so the matching is testable without Core Audio.

import Foundation

/// How an app builds the tree accessibility reads.
public enum TreeEngine: String, Sendable {
    /// A Chromium browser: it builds a page's tree only when asked the way a
    /// screen reader asks (AXEnhancedUserInterface), and asking slows its
    /// window animations, so it is asked only once a window is a call.
    case chromium
    /// Electron or a Chromium web view (Discord, Teams): asked with
    /// AXManualAccessibility before looking, since the call's controls exist
    /// only in the page.
    case electron
    /// WebKit (Safari): builds its tree on its own.
    case webkit
}

public struct CallApp: Sendable, Equatable {
    public let bundleID: String
    public let kind: CallKind
    public let engine: TreeEngine

    public init(_ bundleID: String, _ kind: CallKind, _ engine: TreeEngine) {
        self.bundleID = bundleID
        self.kind = kind
        self.engine = engine
    }
}

public enum CallApps {
    public static let all: [CallApp] = [
        // Google Meet runs in a browser tab.
        CallApp("com.google.Chrome", .meet, .chromium),
        CallApp("com.google.Chrome.beta", .meet, .chromium),
        CallApp("com.google.Chrome.dev", .meet, .chromium),
        CallApp("com.google.Chrome.canary", .meet, .chromium),
        CallApp("company.thebrowser.Browser", .meet, .chromium),  // Arc
        CallApp("company.thebrowser.dia", .meet, .chromium),
        CallApp("com.brave.Browser", .meet, .chromium),
        CallApp("com.microsoft.edgemac", .meet, .chromium),
        CallApp("com.vivaldi.Vivaldi", .meet, .chromium),
        CallApp("com.operasoftware.Opera", .meet, .chromium),
        CallApp("org.chromium.Chromium", .meet, .chromium),
        CallApp("com.apple.Safari", .meet, .webkit),
        // Microsoft Teams: the new app, then the classic one.
        CallApp("com.microsoft.teams2", .teams, .electron),
        CallApp("com.microsoft.teams", .teams, .electron),
        // Discord and its test builds.
        CallApp("com.hnc.Discord", .discord, .electron),
        CallApp("com.hnc.DiscordPTB", .discord, .electron),
        CallApp("com.hnc.DiscordCanary", .discord, .electron),
    ]

    /// Safari's audio runs in WebKit's shared GPU process, not in Safari.
    static let webKitAudio = "com.apple.WebKit.GPU"

    /// The call app a process on the microphone belongs to: the app itself, or
    /// a helper inside it (`com.google.Chrome.helper`, `com.hnc.Discord.helper`).
    /// The longest match wins, so Chrome Beta is not Chrome. `enclosingApp` is
    /// the bundle id of the outermost `.app` the process's binary sits in; it
    /// goes first, since a web view's helper can carry another app's id (Teams
    /// runs Edge's web view).
    public static func app(forAudioProcess bundleID: String, enclosingApp: String? = nil) -> CallApp? {
        if bundleID == webKitAudio { return all.first { $0.bundleID == "com.apple.Safari" } }
        for id in [enclosingApp, bundleID].compactMap({ $0 }) where !id.isEmpty {
            let found = all.filter { id == $0.bundleID || id.hasPrefix($0.bundleID + ".") }
                .max { $0.bundleID.count < $1.bundleID.count }
            if let found { return found }
        }
        return nil
    }

    public static func app(bundleID: String) -> CallApp? { all.first { $0.bundleID == bundleID } }
}

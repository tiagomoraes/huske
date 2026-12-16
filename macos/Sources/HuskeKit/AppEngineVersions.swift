import Foundation

/// The two versions a Huske.app user is running: the app, and the `huske`
/// engine it drives.
///
/// A release ships both with the same number, but they update separately: the
/// app from its download, the engine from uv or Homebrew. So a Mac can run app
/// 0.13.0 over engine 0.18.0. When the sidebar showed only "v0.18.0", the app
/// looked like 0.18.0 too. Every screen that shows a version now shows both,
/// labelled, and this type says whether they differ and which one is behind.
public struct AppEngineVersions: Equatable, Sendable {
    /// Which side is behind, when the two differ.
    public enum Skew: Equatable, Sendable {
        /// Same release, or one side cannot be compared: a development build,
        /// an engine not probed yet, or a version that does not parse.
        case none
        /// The app is older than the engine it drives.
        case appOlder
        /// The engine is older than the app driving it.
        case engineOlder
    }

    /// The app's bundle version. nil for an unstamped development build
    /// (`swift run` has no Info.plist).
    public let app: String?
    /// What the engine reported from `huske --version`. nil until it answers,
    /// or when there is no engine.
    public let engine: String?

    public init(app: String?, engine: String?) {
        self.app = Self.clean(app)
        self.engine = Self.clean(engine)
    }

    /// Compared as versions, never as strings: "0.9.0" sorts above "0.11.0"
    /// lexically. Same numbers with different spelling ("0.18" and "0.18.0")
    /// count as the same release.
    public var skew: Skew {
        guard let app = app.flatMap(EngineVersion.init),
              let engine = engine.flatMap(EngineVersion.init)
        else { return .none }
        if app < engine { return .appOlder }
        if engine < app { return .engineOlder }
        return .none
    }

    /// The app's version as people should read it.
    public var appLabel: String { app ?? "dev build" }

    /// Why the two numbers differ and what to update, or nil when they match.
    ///
    /// - Parameter engineUpgrade: the command that upgrades the engine in use,
    ///   when a package manager owns it (`brew upgrade huske`). Without one
    ///   the advice stays generic rather than naming a command that would
    ///   upgrade some other install.
    public func explanation(engineUpgrade: String? = nil) -> String? {
        guard let app, let engine else { return nil }
        switch skew {
        case .none:
            return nil
        case .appOlder:
            return "This app (\(app)) is older than the engine it drives (\(engine)). "
                + "They update separately. Download the latest Huske.app to get "
                + "everything the engine can do."
        case .engineOlder:
            let how = engineUpgrade.map { "Upgrade it (\($0))" } ?? "Upgrade the engine"
            return "The engine (\(engine)) is older than this app (\(app)). "
                + "They update separately. \(how) to use everything the app offers."
        }
    }

    /// The short version of `explanation`, for a mark beside the older side.
    public var behindNote: String? {
        switch skew {
        case .none: return nil
        case .appOlder: return "Older than the engine"
        case .engineOlder: return "Older than the app"
        }
    }

    private static func clean(_ text: String?) -> String? {
        guard let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty
        else { return nil }
        return trimmed
    }
}

// Which app macOS asks about Accessibility for this process (ADR 0015).
//
// macOS doesn't check a helper's own permission. It checks the app
// "responsible" for it: the one that started the chain of processes. When
// Huske.app starts the engine, that's Huske.app. When `huske run` is started
// from Terminal, it's Terminal. When an old or development copy of Huske
// started the engine, it's that copy. A copy with a different signature from
// the one allowed in System Settings isn't allowed, even though the list shows
// "Huske" switched on. Naming this app is what turns "allow Huske" into
// advice that works.

import Foundation

public struct ResponsibleApp: Equatable, Sendable {
    /// As System Settings lists it ("Huske", "Terminal").
    public let name: String
    /// The `.app` bundle, or the executable when there is no bundle.
    public let path: String
    public let bundleID: String?

    public init(name: String, path: String, bundleID: String?) {
        self.name = name
        self.path = path
        self.bundleID = bundleID
    }

    /// For the helper's JSON lines.
    public var json: [String: Any] {
        var out: [String: Any] = ["name": name, "path": path]
        if let bundleID { out["bundleID"] = bundleID }
        return out
    }

    /// The app responsible for this process, or nil when macOS won't say.
    public static func current() -> ResponsibleApp? {
        guard let pid = responsiblePID(for: getpid()) else { return nil }
        return of(pid: pid)
    }

    /// The process macOS treats as responsible for `pid`. The call is
    /// private, so it is looked up by name and its absence is only a
    /// shorter message.
    static func responsiblePID(for pid: pid_t) -> pid_t? {
        typealias Responsible = @convention(c) (pid_t) -> pid_t
        // RTLD_DEFAULT: every image already loaded.
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid")
        else { return nil }
        let answer = unsafeBitCast(symbol, to: Responsible.self)(pid)
        return answer > 0 ? answer : nil
    }

    static func of(pid: pid_t) -> ResponsibleApp? {
        // PROC_PIDPATHINFO_MAXSIZE is 4 * MAXPATHLEN.
        var buffer = [UInt8](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        let executable = String(decoding: buffer.prefix(Int(length)), as: UTF8.self)
        guard let bundle = appBundle(containing: executable) else {
            return ResponsibleApp(
                name: (executable as NSString).lastPathComponent, path: executable, bundleID: nil)
        }
        // Localized, as System Settings shows it; Finder may keep the ".app".
        var name = FileManager.default.displayName(atPath: bundle)
        if name.lowercased().hasSuffix(".app") { name = String(name.dropLast(4)) }
        return ResponsibleApp(name: name, path: bundle, bundleID: Bundle(path: bundle)?.bundleIdentifier)
    }

    /// The innermost `.app` an executable sits in:
    /// `/Applications/Huske.app/Contents/MacOS/Huske` → `/Applications/Huske.app`.
    public static func appBundle(containing executable: String) -> String? {
        var url = URL(fileURLWithPath: executable).deletingLastPathComponent()
        while url.path != "/" && !url.path.isEmpty {
            if url.pathExtension.lowercased() == "app" { return url.path }
            url.deleteLastPathComponent()
        }
        return nil
    }
}

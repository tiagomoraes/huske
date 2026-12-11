// Copying a call app's windows out of the accessibility tree, read-only:
// nothing is clicked or changed in the app. Ported from Yogurt's helper (MIT,
// https://github.com/frigadehq/yogurt, app/native/yogurt-mac/main.swift).

import AppKit
import ApplicationServices
import HuskeCallNames

/// What one element is asked for, in one call: role, subrole, description,
/// title, value, identifier, DOM classes, children, DOM id.
private let axKeys: [String] = [
    "AXRole", "AXSubrole", "AXDescription", "AXTitle", "AXValue", "AXIdentifier", "AXDOMClassList",
    "AXChildren", "AXDOMIdentifier",
]

func axAttr(_ e: AXUIElement, _ name: String) -> AnyObject? {
    var v: AnyObject?
    return AXUIElementCopyAttributeValue(e, name as CFString, &v) == .success ? v : nil
}

func axText(_ v: AnyObject?) -> String? {
    guard let s = v as? String, !s.isEmpty else { return nil }
    return s.count > 300 ? String(s.prefix(300)) : s
}

func axWindows(_ app: AXUIElement) -> [AXUIElement] { (axAttr(app, "AXWindows") as? [AXUIElement]) ?? [] }

/// Whether a DOM class list holds a class of one of `families` (`page_x1y2z3`).
private func hasFamily(_ classes: [String], _ families: Set<String>) -> Bool {
    guard !families.isEmpty else { return false }
    return classes.contains { c in
        guard let cut = c.firstIndex(of: "_") else { return false }
        return families.contains(String(c[..<cut])) && c.index(after: cut) < c.endIndex
    }
}

/// Copies one element and what is under it, bounded by depth, element count
/// and time: each question to an app can take its messaging timeout, and a
/// partial reading beats none.
struct TreeCopier {
    var budget: Int
    let maxDepth: Int
    let deadline: Date
    /// Class families whose subtree is never copied: what holds no one in the
    /// call (Discord's chat page and server bar).
    var skipFamilies: Set<String> = []
    /// DOM ids whose subtree is never copied (Teams' popup layer).
    var skipIDs: Set<String> = []

    mutating func copy(_ e: AXUIElement, depth: Int = 0) -> AXNode {
        budget -= 1
        if Date() > deadline { budget = 0 }
        var raw: CFArray?
        AXUIElementCopyMultipleAttributeValues(e, axKeys as CFArray, AXCopyMultipleAttributeOptions(rawValue: 0), &raw)
        let vals = (raw as? [AnyObject]) ?? []
        // a missing attribute comes back as an AXValue error: only real values count
        func at(_ i: Int) -> AnyObject? {
            guard i < vals.count else { return nil }
            let v = vals[i]
            if CFGetTypeID(v) == AXValueGetTypeID(), AXValueGetType(v as! AXValue) == .axError { return nil }
            return v
        }
        let role = axText(at(0)) ?? ""
        // what someone types is never copied
        let value = role == "AXTextField" || role == "AXTextArea" ? nil : axText(at(4))
        let classes = (at(6) as? [String]).map { Array($0.prefix(20)) }
        let id = axText(at(5)) ?? axText(at(8))
        var kids: [AXNode]?
        let skipped = hasFamily(classes ?? [], skipFamilies) || id.map(skipIDs.contains) == true
        if !skipped, depth < maxDepth, let children = at(7) as? [AXUIElement], !children.isEmpty {
            var out: [AXNode] = []
            for k in children {
                if budget <= 0 { break }
                out.append(copy(k, depth: depth + 1))
            }
            kids = out
        }
        return AXNode(
            r: role, s: axText(at(1)), d: axText(at(2)), t: axText(at(3)), v: value, i: id,
            c: (classes?.isEmpty ?? true) ? nil : classes, k: kids)
    }
}

// MARK: - Asking for the page's tree

/// Chromium and Electron build a page's tree only when an assistive app asks,
/// the way screen readers do. AXEnhancedUserInterface can slow the app's
/// window animations, so it is turned back off once the call is over and when
/// the watch ends.
@MainActor
final class TreeAsker {
    private var asked = Set<pid_t>()
    private var enhanced = Set<pid_t>()

    func ask(_ app: AXUIElement, pid: pid_t, engine: TreeEngine) {
        guard engine != .webkit, !asked.contains(pid) else { return }
        let manual = AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        var answered = manual != .cannotComplete
        // Electron honours AXManualAccessibility. Chrome and the new Teams (a
        // Chromium web view) can ignore it and show only their own frame.
        if engine == .chromium || manual != .success {
            let e = AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
            if e == .success { enhanced.insert(pid) }
            answered = answered || e != .cannotComplete
        }
        // a busy app (joining a call) can time out: asked again next reading
        if answered { asked.insert(pid) }
    }

    /// Asking a window itself makes a browser build that window's page.
    func ask(windows: [AXUIElement]) {
        for w in windows { AXUIElementSetAttributeValue(w, "AXManualAccessibility" as CFString, kCFBooleanTrue) }
    }

    func reset(_ pid: pid_t) {
        asked.remove(pid)
        if enhanced.remove(pid) != nil {
            AXUIElementSetAttributeValue(
                AXUIElementCreateApplication(pid), "AXEnhancedUserInterface" as CFString, kCFBooleanFalse)
        }
    }

    func resetAll() {
        for pid in asked.union(enhanced) { reset(pid) }
    }
}

// MARK: - Which windows hold the call

/// The labels of a control only a call has (Teams): Leave, Hang up, ... in
/// English, Portuguese and German. Teams' hang-up button also has a DOM id,
/// the same in every language.
private let callControls: Set<String> = [
    "leave", "leave call", "hang up", "end call", "mute mic", "unmute mic", "close participants pane",
    "sair", "sair da chamada", "desligar", "encerrar chamada", "verlassen", "auflegen", "anruf beenden",
]
private let trailingShortcut = try! NSRegularExpression(pattern: #"\s*\([^)]*\)\s*$"#)

private func isCallControl(_ e: AXUIElement) -> Bool {
    if axText(axAttr(e, "AXDOMIdentifier")) == "hangup-button" || axText(axAttr(e, "AXIdentifier")) == "hangup-button" {
        return true
    }
    for key in ["AXDescription", "AXTitle"] {
        guard let s = axText(axAttr(e, key)) else { continue }
        // a label can carry its shortcut: "Leave (⌘⇧H)"
        let plain = trailingShortcut.stringByReplacingMatches(
            in: s, range: NSRange(s.startIndex..., in: s), withTemplate: ""
        ).trimmingCharacters(in: .whitespaces).lowercased()
        if callControls.contains(plain) { return true }
    }
    return false
}

/// Chromium's own search of a page for its buttons, in one call.
private func searchButtons(_ e: AXUIElement) -> (AXError, [AXUIElement]) {
    let predicate: [String: Any] = [
        "AXSearchKey": "AXButtonSearchKey", "AXResultsLimit": 500, "AXDirection": "AXDirectionNext",
        "AXImmediateDescendantsOnly": false, "AXVisibleOnly": false,
    ]
    var found: AnyObject?
    let err = AXUIElementCopyParameterizedAttributeValue(
        e, "AXUIElementsForSearchPredicate" as CFString, predicate as CFTypeRef, &found)
    return (err, (found as? [AXUIElement]) ?? [])
}

/// Whether a window has a button only a call has. A Teams meeting window is a
/// whole web page whose Leave button sits thousands of elements in, so
/// Chromium's own search comes first and a bounded walk is the fallback.
func hasCallControl(_ w: AXUIElement, budget: Int = 1500) -> Bool {
    let (err, buttons) = searchButtons(w)
    if err == .success, buttons.contains(where: isCallControl) { return true }
    var left = budget, queue = [w], pages = 0
    while !queue.isEmpty && left > 0 {
        let e = queue.removeFirst()
        left -= 1
        let role = axText(axAttr(e, "AXRole")) ?? ""
        if role == "AXButton" || role == "AXMenuItem" || role == "AXCheckBox", isCallControl(e) { return true }
        // the window can refuse the search while the page in it answers
        if role == "AXWebArea", err != .success, pages < 2 {
            pages += 1
            if searchButtons(e).1.contains(where: isCallControl) { return true }
        }
        queue.append(contentsOf: (axAttr(e, "AXChildren") as? [AXUIElement]) ?? [])
    }
    return false
}

private let meetTitle = try! NSRegularExpression(pattern: #"\bMeet\b"#)

func isMeetTitle(_ t: String) -> Bool {
    meetTitle.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)) != nil
}

/// The windows of an app that can hold its call.
@MainActor
func callWindows(_ app: AXUIElement, _ callApp: CallApp, asker: TreeAsker) -> [AXUIElement] {
    let all = axWindows(app)
    switch callApp.kind {
    case .meet:
        // a browser: only windows whose front tab is a Meet call
        return all.filter { isMeetTitle(axText(axAttr($0, "AXTitle")) ?? "") }
    case .teams:
        // Teams keeps chat and calendar in windows shaped like the call's: only
        // a window with a call control is a call. Each window is asked for its
        // page first, since the controls exist only there.
        let some = Array(all.prefix(8))
        asker.ask(windows: some)
        return some.filter { hasCallControl($0) }
    case .discord:
        // the main window's sidebar holds the voice channel; the reader tells
        // whether the person is in it
        return Array(all.prefix(2))
    }
}

/// How each app's windows are copied.
func copier(for kind: CallKind, deadline: Date) -> TreeCopier {
    switch kind {
    case .meet:
        return TreeCopier(budget: 4000, maxDepth: 40, deadline: deadline)
    case .teams:
        return TreeCopier(budget: 4000, maxDepth: 40, deadline: deadline, skipIDs: ["fluent-default-layer-host"])
    case .discord:
        return TreeCopier(budget: 3000, maxDepth: 40, deadline: deadline, skipFamilies: ["page", "guilds"])
    }
}

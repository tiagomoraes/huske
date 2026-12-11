// Discord (the desktop app, an Electron window).
//
// Discord writes nobody's name in words next to "speaking". Its voice channel
// list in the sidebar holds one element per person in the channel, and that
// element's DOM classes say who talks. The classes are CSS-module names, a
// family plus a build hash (`voiceUser__07f91`, `usernameSpeaking_YUoOxm`):
// the hash changes between builds, the family does not. Measured from
// Discord's own stylesheets (December 2026):
//
//   voiceUser_*            one person in a voice channel's list
//   username_*             their name's box; it adds usernameSpeaking_* while they talk
//   voiceUserContainer_*   the same person in the compact list; it adds speaking_*
//
// Only the channel the person using Huske is in gets talking marks: Discord
// knows who talks only in a call it is connected to. So the call's people are
// the lists that hold someone talking, or the person themselves (the account
// panel at the bottom of the sidebar says who they are). A DM call draws its
// people in the page, not the sidebar, and is not read yet: its lines stay
// plain `system`.

import Foundation

enum DiscordReader {
    /// One person in a voice channel's list.
    static let userFamilies = ["voiceUser", "voiceUserContainer"]
    /// The person's name box.
    static let nameFamilies = ["username", "usernameSpeaking", "usernameFont"]
    /// What a talking person carries, on themselves or their name box.
    static let talkingFamilies = ["speaking", "usernameSpeaking"]
    /// The account panel at the bottom of the sidebar, and the boxes in it with
    /// the display name and the user name.
    static let panelFamily = "panels"
    static let accountFamily = "accountPopoutButtonWrapper"
    static let accountNameFamilies = ["title", "hovered", "nameTag"]
    /// A voice channel's list of people (`list__07f91`).
    static let listFamily = "list"
    static let listRoles: Set<String> = ["AXList", "list", "AXOutline", "tree", "AXGroup", "group"]

    static func isUser(_ n: AXNode) -> Bool { userFamilies.contains(where: n.hasClass(family:)) }

    /// A Discord name: any characters a person can type, but not a time, a
    /// count, or empty.
    static let notAName = Pattern(#"^\d{1,2}[:.]\d{2}(\s?[AP]M)?$|^\d+$|^[+\-•·]"#, ignoreCase: true)

    static func name(_ text: String) -> String? {
        let name = trimmed(whitespace.replace(nfkc(text), with: " "))
        guard name.count >= 1, name.count <= 60, !notAName.test(name) else { return nil }
        return name
    }

    /// The first words under `root` in a box of one of `families`, or nil.
    static func text(in root: AXNode, families: [String]) -> String? {
        var found: String?
        walk(root) { n, _ in
            guard found == nil, families.contains(where: n.hasClass(family:)) else { return }
            found = firstText(n)
        }
        return found
    }

    /// The first static text under `root` (itself included).
    static func firstText(_ root: AXNode) -> String? {
        var found: String?
        walk(root) { n, _ in
            guard found == nil else { return }
            if staticText.contains(n.r), let t = n.v ?? n.t ?? n.d, let name = name(t) { found = name }
        }
        if found == nil, let t = root.t ?? root.d, let name = name(t) { found = name }
        return found
    }

    /// Who the person using Huske is, by the account panel's words.
    static func account(_ root: AXNode) -> [String] {
        var out: [String] = []
        walk(root) { n, _ in
            guard n.hasClass(family: panelFamily) else { return }
            walk(n) { a, _ in
                guard a.hasClass(family: accountFamily) else { return }
                walk(a) { x, _ in
                    if accountNameFamilies.contains(where: x.hasClass(family:)), let t = firstText(x) { out.append(t) }
                }
            }
        }
        return uniq(out)
    }

    struct Person {
        var name: String
        var speaking: Bool
    }

    static func read(_ windows: [AXWindow], myNames: [String] = []) -> CallReading {
        var order: [ObjectIdentifier] = []
        var lists: [ObjectIdentifier: [Person]] = [:]
        var mine = Set(myNames.map(low))
        for w in windows {
            for a in account(w.tree) { mine.insert(low(a)) }
            walk(w.tree) { n, up in
                guard isUser(n), !up.contains(where: isUser) else { return }
                let named = text(in: n, families: nameFamilies) ?? firstText(n)
                guard let name = named else { return }
                let talking =
                    anyNode(n) { x in talkingFamilies.contains(where: x.hasClass(family:)) }
                // the channel's list (`list_*`), or else the nearest container
                // above the person that holds more than them
                let list =
                    up.last { $0.hasClass(family: listFamily) }
                    ?? up.last { listRoles.contains($0.r) && ($0.k?.count ?? 0) > 1 } ?? up.last ?? n
                let key = ObjectIdentifier(list)
                if lists[key] == nil {
                    order.append(key)
                    lists[key] = []
                }
                lists[key]!.append(Person(name: name, speaking: talking))
            }
        }
        var speaking: [String] = [], participants: [String] = []
        var me: String?
        for key in order {
            guard let people = lists[key] else { continue }
            let mineHere = people.first { mine.contains(low($0.name)) }
            // only the call Discord is connected to marks who talks; a list with
            // nobody talking counts only when the person using Huske is in it
            guard mineHere != nil || people.contains(where: \.speaking) else { continue }
            if let m = mineHere { me = m.name }
            participants.append(contentsOf: people.map(\.name))
            speaking.append(contentsOf: people.filter(\.speaking).map(\.name))
        }
        return CallReading(speaking: uniq(speaking), participants: uniq(participants), me: me)
    }
}

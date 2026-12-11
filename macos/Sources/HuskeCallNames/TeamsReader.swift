// Microsoft Teams (new Teams, com.microsoft.teams2, and classic).
//
// Ported from Yogurt, whose authors measured it on real calls. Who is in the
// call and who is talking come from the tree's shape, the same in every
// language: a tile's own name label, the People panel's element ids, the
// talking class on a tile's last child, the hang-up button's id, and the
// person's own name for their own tile. Teams' words (roster rows "Name,
// Role, Unmuted", "Name, speaking") are extra signals, known in English and
// German only; in another language they read as nothing, never a wrong name.

import Foundation

enum TeamsReader {
    // Teams' words by language: English, then German.
    static let speakingLabels: [Pattern] = [
        Pattern(#"^(.{2,60}?)(?:,\s*|\s+is\s+)(?:speaking|talking)\b"#, ignoreCase: true),
        Pattern(#"\b(?:active speaker|now speaking|speaking now)[:,]?\s+(.{2,60})$"#, ignoreCase: true),
        Pattern(#"^(.{2,60}?),\s*spricht(?:\s+gerade)?(?:,|$)"#, ignoreCase: true),
        Pattern(#"\b(?:aktive[rs]? sprecher(?:in)?|spricht gerade)[:,]?\s+(.{2,60})$"#, ignoreCase: true),
    ]
    /// The state Teams puts after a person in the roster; the role may sit between.
    static let status = Pattern(
        #"^(?:muted|unmuted|mic(?:rophone)? (?:on|off)|video (?:is )?(?:on|off)|camera (?:is )?(?:on|off)|stummgeschaltet|nicht stummgeschaltet|stummschaltung aufgehoben|mikrofon (?:ist )?(?:an|aus|ein)|(?:kamera|video) (?:ist )?(?:an|aus|ein))$"#,
        ignoreCase: true)
    /// The roles Teams puts between the name and the state.
    static let role = Pattern(
        #"^(?:organizer|presenter|guest|external|co-?organizer|attendee|host|co-?host|interpreter|(?:mit)?organisator(?:in)?|referent(?:in)?|gast|extern|teilnehmer(?:in)?|moderator(?:in)?|dolmetscher(?:in)?)$"#,
        ignoreCase: true)
    static let says = Pattern(#"^(?:speaking|talking|active speaker|now speaking|spricht(?: gerade)?)$"#, ignoreCase: true)
    /// "(You)" after the person's own name: Sie and Du in German.
    static let selfTag = "you|me|sie|du|ich|você|eu"
    static let selfLabel = Pattern(#"^\((?:\#(selfTag))\)$"#, ignoreCase: true)
    static let meTag = Pattern(#"^(.{2,60}?)\s*\((?:\#(selfTag))\)"#, ignoreCase: true)
    static let cleanTags = Pattern(
        #"\s*\((?:organizer|presenter|guest|external|organisator(?:in)?|referent(?:in)?|gast|extern|\#(selfTag))\)"#,
        ignoreCase: true)
    static let trailingPunct = Pattern(#"[,.:;]+$"#)
    static let selfWordStart = Pattern(#"^(you|me|sie|du|ich|você)\b"#, ignoreCase: true)
    static let leadingComma = Pattern(#"^\s*,"#)

    static func clean(_ s: String) -> String {
        trimmed(trailingPunct.replace(cleanTags.replace(s, with: ""), with: ""))
    }

    /// The roles a roster row has: the People panel's tree, or a table/list in another build.
    static let rowRoles: Set<String> = ["tree item", "table row", "list item", "row", "AXRow"]
    /// A list that can hold the roster; its name says whether it does.
    static let listRoles: Set<String> = ["tree", "tree table", "table", "list", "list box", "outline", "AXOutline", "AXTable"]
    static let listName = Pattern(
        #"^(?:meeting )?(?:participants|attendees|people|in (?:this|the) meeting|teilnehm(?:er|ende)|personen|in dieser besprechung|participantes|pessoas)(?![\p{L}])"#,
        ignoreCase: true)

    /// New Teams gives the People panel's elements ids of its own, in every
    /// language: a row is "calling-roster-item-<id>", and the person's name is in
    /// "roster-avatar-img-<id>" inside it.
    static let rosterRow = "calling-roster-item-"
    static let rosterName = "roster-avatar-img-"
    static let digitsOrPhone = Pattern(#"[+\d]"#)

    /// A text that can be a person's name: letters, no digits or phone signs, not too long.
    static func nameLike(_ s: String) -> Bool {
        s.count >= 2 && s.count <= 60 && hasLetter.test(s) && !digitsOrPhone.test(s)
    }

    /// The person in a People panel row, by Teams' element ids.
    static func rosterName(_ n: AXNode, _ up: [AXNode]) -> String? {
        guard let id = n.i, id.hasPrefix(rosterName) else { return nil }
        var name = trimmed(nfkc(n.d ?? n.t ?? ""))
        if name.isEmpty {
            walk(n) { x, _ in
                if name.isEmpty, staticText.contains(x.r) { name = trimmed(nfkc(x.v ?? x.t ?? "")) }
            }
        }
        let row = up.reversed().first { $0.i?.hasPrefix(rosterRow) ?? false }
        let said = trimmed(nfkc(row?.t ?? row?.d ?? ""))
        return nameLike(name) && (said == name || said.hasPrefix("\(name),")) ? name : nil
    }

    /// Whether an element sits in the People panel: a row, inside a list named Participants/Attendees/People.
    static func inRoster(_ n: AXNode, _ up: [AXNode]) -> Bool {
        if !rowRoles.contains(n.r) && !up.contains(where: { rowRoles.contains($0.r) }) { return false }
        return up.contains { listRoles.contains($0.r) && listName.test(trimmed($0.d ?? $0.t ?? "")) }
    }

    static let commaSplit = Pattern(#"\s*,\s*"#)

    /// "Dana Smith, Organizer, Unmuted" → Dana Smith
    static func persona(_ label: String) -> (name: String, speaking: Bool)? {
        let fields = commaSplit.split(nfkc(label))
        guard let state = fields.firstIndex(where: { status.test($0) }), state >= 1 else { return nil }
        var before = Array(fields[0..<state])
        while before.count > 1, let last = before.last, role.test(last) { before.removeLast() }
        let name = clean(before.joined(separator: ", "))
        guard name.count >= 2, name.count <= 60 else { return nil }
        return (name, fields.contains { says.test($0) })
    }

    // The call window's video tiles: each tile is a menu item whose label starts
    // with the person's name, then Teams' words, and it holds a label with just
    // the name. A menu that opens is drawn in Fluent's layer host and never read.
    static let tileRoles: Set<String> = ["menu item", "AXMenuItem"]
    /// Teams' talking mark: while someone talks, the last child of their tile
    /// carries this class, and it moves with the purple speaker ring.
    static let talkingClass = "vdi-frame-occlusion"
    static let popups = "fluent-default-layer-host"
    static let bars: Set<String> = ["tool bar", "menu bar", "title bar", "AXToolbar", "AXMenuBar"]
    /// Only a 1:1 call has hold and transfer, so it has exactly one other person.
    static let oneToOneIds: Set<String> = ["hold-button", "transfer-button", "consultative-transfer-button"]
    /// "Anna Becker | Microsoft Teams": a 1:1 call's window is titled with the other person's name.
    static let windowTitle = Pattern(#"^([^|]+?)\s*\|\s*Microsoft Teams(?:\s+[-–—].*)?$"#)
    static let titleBad = Pattern(#"[\d+:/@]"#)

    static func talkingMark(_ tile: AXNode) -> Bool {
        tile.k?.last?.c?.contains(talkingClass) ?? false
    }

    static func titleName(_ title: String?) -> String? {
        guard let m = windowTitle.match(trimmed(nfkc(title ?? ""))), let raw = m[1] else { return nil }
        let name = clean(raw)
        return name.count >= 2 && name.count <= 60 && hasLetter.test(name) && !titleBad.test(name)
            && words(name).count <= 5 ? name : nil
    }

    static let muted = Pattern(#"^(?:muted|stummgeschaltet|mic(?:rophone)? (?:is )?off|mikrofon (?:ist )?aus)$"#, ignoreCase: true)
    static let unmuted = Pattern(
        #"^(?:unmuted|stummschaltung aufgehoben|nicht stummgeschaltet|mic(?:rophone)? (?:is )?on|mikrofon (?:ist )?(?:an|ein))$"#,
        ignoreCase: true)
    /// The last words of every tile.
    static let hint = Pattern(#"^(?:context menu is available|has context menu|kontextmenü ist verfügbar)$"#, ignoreCase: true)
    /// My own tile on a Mac starts with these words: "Myself video, Name, ..., Unmuted, Has context menu".
    static let myself = Pattern(#"^myself video,\s*"#, ignoreCase: true)
    /// Status badges Teams puts before the name. Never a name.
    static let badge = Pattern(
        #"^(?:[^,]*\b(?:network|connection|netzwerk|verbindung)\b[^,]*|[^,]*\bindicator|(?:raised hand|hand raised|pinned|spotlighted))\s*(?:,\s*|$)"#,
        ignoreCase: true)
    /// My own tile's label adds a short word after the name: "Christa, Ich".
    static let ownLabel = Pattern(#"^(.+?),\s*(\p{L}{1,5})$"#)
    static let images: Set<String> = ["image", "AXImage"]
    static let squashChars = Pattern(#"[\s._-]+"#)
    static let leadingBracket = Pattern(#"^\s*\([^()]*\)(?=\s*,)"#)

    struct Tile {
        var name: String
        var speaking: Bool
        var me: Bool
        var muted: Bool?
    }

    static func squash(_ s: String) -> String { squashChars.replace(low(s), with: "") }

    /// Whether a tile's word is my own name: the same, or starting with it, or
    /// the same without its spaces (a login name). `loose` is off where the word
    /// could as well be someone else's name.
    static func isMine(_ word: String, _ mine: [String], loose: Bool) -> Bool {
        let a = whitespace.replace(low(clean(word)), with: " ")
        let named = loose && words(word).allSatisfy { !startsLowercase.test($0) || particles.contains($0) }
        return mine.contains { m in
            let b = whitespace.replace(low(m), with: " ")
            return b.count >= 2 && (a == b || (named && (a.hasPrefix("\(b) ") || squash(a) == squash(b))))
        }
    }

    /// My own tile, known by my own name among its words.
    static func ownTile(_ n: AXNode, _ mine: [String]) -> Tile? {
        let fields = commaSplit.split(nfkc(n.t ?? n.d ?? "")).map(trimmed).filter { !$0.isEmpty }
        guard fields.count >= 3 else { return nil }
        guard let at = fields.indices.first(where: { isMine(fields[$0], mine, loose: $0 > 0 && $0 < fields.count - 1) })
        else { return nil }
        let name = clean(fields[at])
        guard nameLike(name) else { return nil }
        let rest = fields[(at + 1)...]
        let m: Bool? = rest.contains(where: muted.test) ? true : rest.contains(where: unmuted.test) ? false : nil
        return Tile(name: name, speaking: rest.contains(where: says.test), me: true, muted: m)
    }

    /// A video tile's person, or nil when the menu item isn't one.
    static func tile(_ n: AXNode, alone: Bool, mine: [String]) -> Tile? {
        let full = trimmed(nfkc(n.t ?? n.d ?? ""))
        let isMyself = myself.test(full)
        var label = myself.replace(full, with: "")
        while badge.test(label) { label = badge.replace(label, with: "") }
        var inner: [String] = [], heads: [String] = []
        walk(n) { x, _ in
            if x === n { return }
            let said = x.texts.map { trimmed(nfkc($0)) }
            inner.append(contentsOf: said)
            if staticText.contains(x.r) { heads.append(contentsOf: said) }
        }
        // two labels that are each one of the tile's words: a name and a badge,
        // and which is which can't be told without knowing the words
        let ws = commaSplit.split(label)
        let leading = Set(ws.prefix(max(1, ws.count - 1)))
        let twoLabels = uniq(heads.filter { !$0.isEmpty && leading.contains($0) }).count > 1
        for raw in twoLabels ? [] : heads {
            // my own tile: its label is "Name, Ich" and the tile reads "Name, ..."
            var head = raw
            if let own = ownLabel.match(raw), let first = own[1], !label.hasPrefix(raw), label.hasPrefix("\(first),") {
                head = first
            }
            if head.isEmpty || !label.hasPrefix(head) || (head == label && !alone) { continue }
            var rest = String(label.dropFirst(head.count))
            rest = leadingBracket.replace(rest, with: "")
            let run = trimmed(rest.components(separatedBy: ",")[0])
            if !rest.isEmpty, !leadingComma.test(rest), !inner.contains(trimmed(rest)), !inner.contains(run) { continue }
            let name = clean(head)
            if !nameLike(name) { continue }
            let fields = commaSplit.split(rest).filter { !$0.isEmpty }
            let me = isMyself || head != raw || meTag.test(head) || isMine(name, mine, loose: false)
            let m: Bool? = fields.isEmpty ? nil : fields.contains(where: muted.test)
            return Tile(name: name, speaking: fields.contains(where: says.test), me: me, muted: m)
        }
        // no label with the name inside: the name is the first of the tile's
        // words when they end with Teams' context-menu hint
        let fields = commaSplit.split(label)
        if heads.contains(where: { !$0.isEmpty && label.hasPrefix($0) }) || fields.count < 3
            || !hint.test(fields.last ?? "")
        {
            return ownTile(n, mine)
        }
        let name = clean(fields[0])
        guard nameLike(name) else { return nil }
        let rest = fields.dropFirst()
        let own = isMyself || meTag.test(fields[0]) || heads.contains(where: selfLabel.test) || isMine(name, mine, loose: false)
        return Tile(name: name, speaking: rest.contains(where: says.test), me: own, muted: rest.contains(where: muted.test))
    }

    /// What a tile's video image says about mute, by the names among its words.
    static func imageMutes(_ n: AXNode, into: inout [String: Bool]) {
        let fields = commaSplit.split(nfkc(n.t ?? n.d ?? "")).filter { !$0.isEmpty }
        let isMuted = fields.contains(where: muted.test), isUnmuted = fields.contains(where: unmuted.test)
        if isMuted == isUnmuted { return }
        for f in fields { into[low(f)] = isMuted }
    }

    static func read(_ windows: [AXWindow], myNames: [String] = []) -> CallReading {
        var speaking: [String] = [], participants: [String] = []
        var me: String?
        var byMute = false
        for w in windows {
            var call = false, oneToOne = false, unread = false
            var states: [Tile] = []
            var mutes: [String: Bool] = [:]
            walk(w.tree) { n, _ in
                if n.i == "hangup-button" { call = true }
                if let id = n.i, oneToOneIds.contains(id) { oneToOne = true }
            }
            var tiles: [String] = []
            walk(w.tree) { n, up in
                if n.i == popups || up.contains(where: { $0.i == popups }) { return }
                let inStage = call && !up.contains(where: { bars.contains($0.r) })
                if inStage && images.contains(n.r) { imageMutes(n, into: &mutes) }
                var found: Tile?
                if tileRoles.contains(n.r) {
                    found = tile(n, alone: inStage, mine: myNames)
                } else if inStage && images.contains(n.r) {
                    found = ownTile(n, myNames)
                }
                if var t = found {
                    if talkingMark(n) { t.speaking = true }
                    participants.append(t.name)
                    tiles.append(t.name)
                    states.append(t)
                    if t.speaking { speaking.append(t.name) }
                    if t.me { me = t.name }
                } else if inStage && tileRoles.contains(n.r) && (n.t ?? "").components(separatedBy: ",").count >= 3 {
                    // a tile-shaped menu item whose person couldn't be read: who is muted can't be told
                    unread = true
                }
                if let listed = rosterName(n, up) { participants.append(listed) }
                let roster = inRoster(n, up)
                for label in n.texts {
                    for re in speakingLabels {
                        if let m = re.match(label), let raw = m[1] {
                            let name = clean(raw)
                            if name.count >= 2 && !selfWordStart.test(name) { speaking.append(name) }
                        }
                    }
                    if roster, let p = persona(label) {
                        participants.append(p.name)
                        if p.speaking { speaking.append(p.name) }
                    }
                    if roster, let m = meTag.match(label), let raw = m[1] {
                        let name = clean(raw)
                        me = name
                        participants.append(name)
                    }
                }
            }
            // A 1:1 call has one other person, so the call's sound is theirs,
            // marked or not. The title says who; a tile alone does when the title
            // can't. A tile and a title that disagree name nobody.
            if call && oneToOne && speaking.isEmpty {
                let others = uniq(tiles).filter { t in me.map { low(t) != low($0) } ?? true }
                let titled = titleName(w.title)
                var other: String?
                if let titled {
                    other = others.isEmpty || others.contains(where: { low($0) == low(titled) }) ? titled : nil
                } else if others.count == 1 {
                    other = others[0]
                }
                if let other {
                    speaking.append(other)
                    participants.append(other)
                }
            }
            // A meeting marks nobody as talking, only who is muted. A muted person
            // can't be heard, so with exactly one other person not muted, and at
            // least one other muted, the sound is theirs.
            if call && !oneToOne && speaking.isEmpty && !unread {
                for i in states.indices { if let m = mutes[low(states[i].name)] { states[i].muted = m } }
                let others = states.filter { t in !t.me && (me.map { low(t.name) != low($0) } ?? true) }
                let open = others.filter { $0.muted == false }
                if others.count >= 2 && others.allSatisfy({ $0.muted != nil }) && open.count == 1 {
                    speaking.append(open[0].name)
                    byMute = true
                }
            }
        }
        return CallReading(
            speaking: uniq(speaking), participants: uniq(participants.filter { $0.count >= 2 }), me: me, byMute: byMute)
    }
}

// Tree builders for the reader tests. Every name is made up. The Meet and
// Teams shapes are ported from Yogurt's tests (MIT,
// https://github.com/frigadehq/yogurt, app/test/callParse.test.ts), which
// copied them from real calls.

@testable import HuskeCallNames

func node(
    _ r: String, s: String? = nil, d: String? = nil, t: String? = nil, v: String? = nil, i: String? = nil,
    c: [String]? = nil, _ k: AXNode...
) -> AXNode {
    AXNode(r: r, s: s, d: d, t: t, v: v, i: i, c: c, k: k.isEmpty ? nil : k)
}

func nodes(_ r: String, d: String? = nil, t: String? = nil, i: String? = nil, c: [String]? = nil, _ k: [AXNode])
    -> AXNode
{
    AXNode(r: r, d: d, t: t, i: i, c: c, k: k.isEmpty ? nil : k)
}

func win(_ tree: AXNode, _ title: String? = nil) -> AXWindow { AXWindow(title: title, tree: tree) }

func reading(_ speaking: [String], _ participants: [String], me: String? = nil, byMute: Bool = false) -> CallReading {
    CallReading(speaking: speaking, participants: participants, me: me, byMute: byMute)
}

// MARK: - Google Meet

/// A tile: the name text seven levels down, the class marks on the tile itself.
func meetTile(_ name: String, _ classes: [String] = []) -> AXNode {
    var n = node("AXStaticText", v: name)
    for i in 0..<6 { n = node("AXGroup", c: i == 3 ? ["notranslate"] : nil, n) }
    return node("AXGroup", c: ["oZRSLe"] + classes, node("AXGroup", d: "More options for " + name), n)
}

func meetWindow(_ tiles: [AXNode], title: String = "Meet - abc-defg-hij") -> AXWindow {
    // the meeting code and the clock are text too, never people
    var clock = nodes("AXGroup", [node("AXStaticText", v: "abc-defg-hij"), node("AXStaticText", v: "10:42")])
    for _ in 0..<6 { clock = node("AXGroup", clock) }
    let page = node("AXWebArea", t: title, node("AXGroup", nodes("AXGroup", tiles)), clock)
    return win(node("AXWindow", t: title, node("AXGroup", page)), title)
}

// MARK: - Microsoft Teams

let production = "Has control of production tools"

/// A tile in new Teams on a Mac: the classes from AXDOMClassList, and while
/// someone talks an empty group with vdi-frame-occlusion as its last child.
func macTile(_ name: String, talking: Bool) -> AXNode {
    var kids = [
        node("AXGroup", c: ["fui-Primitive", "bkg_ZmZkYTdk"]), node("AXGroup", c: ["fui-Primitive", "___19sw0rl"]),
        node("AXGroup", c: ["fui-Flex", "vdi-occlusion", "___1d0k7eo"]), node("AXStaticText", v: name),
    ]
    if talking { kids.append(node("AXGroup", c: ["fui-Flex", "vdi-frame-occlusion", "___1vvhwjq"])) }
    return nodes("AXMenuItem", d: "\(name), \(production), Context menu is available", c: ["fui-Flex"], kids)
}

func macOwnTile(_ name: String, talking: Bool = false) -> AXNode {
    var kids = [node("AXGroup", c: ["fui-Primitive", "___19sw0rl"]), node("AXStaticText", v: name)]
    if talking { kids.append(node("AXGroup", c: ["fui-Flex", "vdi-frame-occlusion", "___1vvhwjq"])) }
    return nodes("AXMenuItem", d: "Myself video, \(name), \(production), Unmuted, Has context menu", kids)
}

func macStage(_ tiles: [AXNode], title: String = "Weekly review | Microsoft Teams") -> AXWindow {
    win(
        node(
            "AXWindow", t: title,
            node(
                "AXGroup", c: ["BrowserRootView"],
                node(
                    "AXWebArea", t: title,
                    node(
                        "AXToolbar", node("AXButton", d: "People", i: "roster-button"),
                        node("AXButton", d: "Leave", i: "hangup-button")),
                    nodes("AXGroup", tiles)))),
        title)
}

/// A German Teams meeting on Windows: tiles labelled "Name, <title>, stummgeschaltet, …".
let meetingTitle = "Abstimmung Projekt Nordlicht mit Partnern"

func germanMeetingTile(_ name: String, label: String, muted: Bool) -> AXNode {
    node(
        "menu item", t: "\(name), \(meetingTitle), \(muted ? "stummgeschaltet, " : "")Kontextmenü ist verfügbar",
        node("label", t: label))
}

func germanMeeting(_ tiles: [AXNode]) -> AXWindow {
    let title = "\(meetingTitle) | Microsoft Teams"
    let own = node(
        "menu item", t: "Christa, Kamera ist deaktiviert, \(meetingTitle), Kontextmenü ist verfügbar",
        node("label", t: "Christa, Ich"))
    return win(
        nodes(
            "frame", t: title,
            [
                nodes(
                    "panel", i: "app",
                    [
                        node("push button", t: "Stummschalten (Strg+Umschalt+M)", i: "microphone-button"),
                        node("panel", i: "horizontalEnd", node("push button", t: "Verlassen", i: "hangup-button")),
                        own,
                    ] + tiles)
            ]),
        title)
}

/// A 1:1 call: hold and transfer, one tile whose text is just the name.
func oneToOne(_ title: String?, _ tiles: [String]) -> AXWindow {
    let bar = node(
        "tool bar", i: "horizontalMiddleEnd",
        node("push button", t: "Stummschalten (Strg+Umschalt+M)", i: "microphone-button"),
        node("push button", t: "Halten", i: "hold-button"),
        node("push button", t: "Weiterleiten", i: "transfer-button"))
    let stage = nodes("panel", t: "Besprechungsansicht", tiles.map { node("menu item", t: $0, node("label", t: $0)) })
    return win(
        node(
            "frame", t: title,
            node(
                "document web", i: "RootWebArea",
                node(
                    "panel", i: "app", bar,
                    node("panel", i: "horizontalEnd", node("push button", t: "Auflegen", i: "hangup-button")),
                    stage))),
        title)
}

// MARK: - Discord

/// One person in a voice channel's list, as Discord's sidebar draws them.
func voiceUser(_ name: String, speaking: Bool = false, hash: String = "_07f91") -> AXNode {
    let nameClasses = ["username_\(hash)", "usernameFont_\(hash)"] + (speaking ? ["usernameSpeaking_\(hash)"] : [])
    return node(
        "AXGroup", c: ["voiceUser_\(hash)", "clickable_\(hash)"],
        node(
            "AXGroup", c: ["content_\(hash)"],
            node("AXImage", d: name, c: ["userAvatar_\(hash)"]),
            node("AXGroup", c: nameClasses, node("AXStaticText", v: name))))
}

func voiceChannel(_ channel: String, _ people: [AXNode]) -> AXNode {
    node(
        "AXGroup", c: ["containerDefault_abc12"],
        node("AXLink", d: "\(channel) (voice channel)", node("AXStaticText", v: channel)),
        nodes("AXGroup", c: ["list__07f91", "listDefault__07f91"], people))
}

func discordWindow(_ channels: [AXNode], account: String? = "Alex Morgan", username: String = "alexm") -> AXWindow {
    var panel: [AXNode] = []
    if let account {
        panel.append(
            node(
                "AXGroup", c: ["panels_x1y2z3"],
                node(
                    "AXGroup", c: ["accountPopoutButtonWrapper_x1y2z3"],
                    node("AXButton", d: "\(account), Online"),
                    node("AXGroup", c: ["title_x1y2z3"], node("AXStaticText", v: account)),
                    node(
                        "AXGroup", c: ["subtext_x1y2z3"],
                        node("AXGroup", c: ["hovered_x1y2z3"], node("AXStaticText", v: username)),
                        node("AXGroup", c: ["default_x1y2z3"], node("AXStaticText", v: "Online"))))))
    }
    let sidebar = nodes(
        "AXGroup", c: ["sidebar_x1y2z3"],
        [node("AXGroup", d: "Servers", c: ["guilds_x1y2z3"])] + [nodes("AXList", d: "Channels", channels)] + panel)
    let page = node("AXGroup", c: ["page_x1y2z3"], node("AXStaticText", v: "Welcome to #general"))
    return win(node("AXWindow", t: "#general | Test Server - Discord", node("AXWebArea", sidebar, page)))
}

import XCTest

@testable import HuskeCallNames

final class MeetReaderTests: XCTestCase {
    func testReadsEachTileOnceAndTheTalkingClass() {
        let r = readCall(.meet, windows: [meetWindow([meetTile("You"), meetTile("Dana Smith", ["v5h6Xc"]), meetTile("Ann Lee")])])
        XCTAssertEqual(r, reading(["Dana Smith"], ["You", "Dana Smith", "Ann Lee"], me: "You"))
    }

    func testPageWordsAndTheChatPanelAreNeverPeople() {
        var message = node("AXStaticText", v: "lightsage")
        for _ in 0..<7 { message = node("AXGroup", message) }
        let chat = node("AXGroup", d: "In-call messages", node("AXList", d: "Chat messages", message))
        let r = readCall(
            .meet,
            windows: [
                meetWindow([
                    meetTile("You"), meetTile("May Wang", ["v5h6Xc"]), meetTile("reCAPTCHA"), meetTile("Upgrade"), chat,
                ])
            ])
        XCTAssertEqual(r, reading(["May Wang"], ["You", "May Wang"], me: "You"))
    }

    func testAMeetingNamedAfterAChatStillReadsItsTiles() {
        let r = readCall(.meet, windows: [meetWindow([meetTile("Dana Smith", ["v5h6Xc"])], title: "Meet - Weekly chat")])
        XCTAssertEqual(r.participants, ["Dana Smith"])
    }

    func testARenamedClassMarksNobodyAndPresentingIsStillThePerson() {
        let r = readCall(.meet, windows: [meetWindow([meetTile("You", ["zz9"]), meetTile("Dana Smith (Presenting)", ["Abc12"])])])
        XCTAssertEqual(r, reading([], ["You", "Dana Smith"], me: "You"))
        // a class found later can be given
        let later = MeetReader.read([meetWindow([meetTile("Dana Smith", ["Abc12"])])], talkingClasses: ["Abc12"])
        XCTAssertEqual(later.speaking, ["Dana Smith"])
    }

    func testMeetsOwnWordsAreNeverPeople() {
        let ui = [
            "Ready to join?", "In 2 mins", "Looking for others in the call...", "Mon, Nov 16", "Your camera is on.",
            "Background is now blurred", "Presentation is starting...", "Quarterly plan - Google Docs",
            "Alex Doe has left the meeting", "No one else is in this meeting", "Meet", "Reframe",
            "Turn off camera (⌘ + e)", "Chat / People panel is open", "IN THE MEETING", "Contributors", "Admit",
            "Hands raised", "Meeting host", "Co-host", "2",
            // Portuguese
            "Pessoas", "Na reunião", "Aguardando para participar", "Organizador da reunião", "Legendas",
        ]
        let r = readCall(.meet, windows: [meetWindow([meetTile("Dana Smith")] + ui.map { meetTile($0) })])
        XCTAssertEqual(r.participants, ["Dana Smith"])
    }

    func testANameInAToastOrStatusAreaIsNotATile() {
        let toast = node("AXGroup", s: "AXApplicationStatus", meetTile("Ann Lee"))
        let alert = node("alert", meetTile("Bo Park"))
        XCTAssertEqual(readCall(.meet, windows: [meetWindow([meetTile("Dana Smith"), toast, alert])]).participants, ["Dana Smith"])
    }

    func testRealNamesOfEveryShapeCount() {
        let names = [
            "Dana Smith", "Ana María de la Cruz", "Mary-Jane O'Neil", "J. R. Smith", "Ludwig van Beethoven", "李雷", "jiwon",
            "Ann Lee (Presenting)", "João da Silva (Apresentando)",
        ]
        XCTAssertEqual(
            readCall(.meet, windows: [meetWindow(names.map { meetTile($0) })]).participants,
            [
                "Dana Smith", "Ana María de la Cruz", "Mary-Jane O'Neil", "J. R. Smith", "Ludwig van Beethoven", "李雷", "jiwon",
                "Ann Lee", "João da Silva",
            ])
    }

    func testYouAfterANameMarksMyOwnTile() {
        let r = readCall(.meet, windows: [meetWindow([meetTile("Theo Lane (You)", ["v5h6Xc"]), meetTile("Dana Smith", ["v5h6Xc"])])])
        XCTAssertEqual(r, reading(["Theo Lane", "Dana Smith"], ["Theo Lane", "Dana Smith"], me: "Theo Lane"))
        // Portuguese Meet
        let pt = readCall(.meet, windows: [meetWindow([meetTile("Tiago Lima (Você)"), meetTile("Ana Souza", ["v5h6Xc"])])])
        XCTAssertEqual(pt, reading(["Ana Souza"], ["Tiago Lima", "Ana Souza"], me: "Tiago Lima"))
    }

    func testTheMeetingsNameInTheNewTitleIsNoOne() {
        // "Meet: <name>" in the window title, and the same name in a heading on the page
        var heading = node("AXStaticText", v: "Acme <> Contoso")
        heading = node("AXHeading", t: "Acme <> Contoso", heading)
        for _ in 0..<6 { heading = node("AXGroup", heading) }
        let title = "Meet: Acme <> Contoso - Camera and microphone recording - Google Chrome - Alex (Work)"
        let r = readCall(.meet, windows: [meetWindow([meetTile("Dana Smith", ["v5h6Xc"]), heading], title: title)])
        XCTAssertEqual(r, reading(["Dana Smith"], ["Dana Smith"]))
        var plain = node("AXStaticText", v: "Weekly Sync")
        for _ in 0..<7 { plain = node("AXGroup", plain) }
        let named = readCall(.meet, windows: [meetWindow([meetTile("Dana Smith"), plain], title: "Meet: Weekly Sync - Google Chrome")])
        XCTAssertEqual(named.participants, ["Dana Smith"])
    }

    func testMyOwnTileIsKnownByMyNameWhenMeetDoesNotSay() {
        let window = meetWindow([meetTile("Alex Morgan"), meetTile("Dana Smith", ["v5h6Xc"])])
        XCTAssertEqual(readCall(.meet, windows: [window], myNames: ["alex morgan"]).me, "Alex Morgan")
        XCTAssertNil(readCall(.meet, windows: [window]).me)
    }

    func testOnlyWindowsShowingAMeetCallAreRead() {
        XCTAssertEqual(readCall(.meet, windows: [meetWindow([meetTile("Dana Smith", ["v5h6Xc"])], title: "Inbox - Gmail")]).participants, [])
    }
}

final class TeamsReaderTests: XCTestCase {
    func testReadsSpeakingLabelsRosterRowsAndYou() {
        let tree = node(
            "AXWindow",
            node("AXGroup", d: "Dana Smith, speaking"),
            node(
                "AXOutline", d: "Participants",
                node("AXRow", d: "Dana Smith, unmuted, video on", node("AXStaticText", v: "Dana Smith")),
                node("AXRow", d: "Ann Lee, muted"),
                node("AXRow", d: "Alex Morgan (You)")),
            node("AXButton", d: "Leave"))
        XCTAssertEqual(
            readCall(.teams, windows: [win(tree, "Weekly sync | Microsoft Teams")]),
            reading(["Dana Smith"], ["Dana Smith", "Ann Lee", "Alex Morgan"], me: "Alex Morgan"))
    }

    func testNeverTakesYouOrTheAppsWordsForAPerson() {
        let tree = node("AXWindow", node("AXStaticText", v: "You are speaking"), node("AXButton", d: "Mic on"))
        XCTAssertEqual(readCall(.teams, windows: [win(tree)]), reading([], []))
    }

    func testNeverTakesAChatLineForAPerson() {
        let tree = node(
            "frame",
            node("list", t: "Chat", node("list item", t: "Dana Smith, muted"), node("list item", t: "Dana Smith (you)")),
            node("section", t: "Ann Lee, Organizer, Unmuted"))
        XCTAssertEqual(readCall(.teams, windows: [win(tree)]), reading([], []))
    }

    func testRosterRowsWithRolesAndACommaInAName() {
        let tree = node(
            "frame",
            node(
                "tree", t: "Attendees",
                node("tree item", t: "Dana Smith (You), Organizer, Unmuted"),
                node("tree item", t: "Alex Morgan, Presenter, Muted"),
                node("tree item", t: "Smith, Sam, Guest, Unmuted"),
                node("tree item", t: "In this meeting, 3 total")))
        XCTAssertEqual(
            readCall(.teams, windows: [win(tree)]),
            reading([], ["Dana Smith", "Alex Morgan", "Smith, Sam"], me: "Dana Smith"))
    }

    func testTheTalkingMarkOnAMac() {
        let sharing = win(node("AXWindow", s: "AXDialog", t: "Window", node("AXButton", i: "WindowSharingSessionButton")), "Window")
        let r = readCall(
            .teams,
            windows: [sharing, macStage([macOwnTile("Alex Morgan"), macTile("Dana Smith", talking: true), macTile("Ann Lee", talking: false)])])
        XCTAssertEqual(r, reading(["Dana Smith"], ["Alex Morgan", "Dana Smith", "Ann Lee"], me: "Alex Morgan"))
        XCTAssertEqual(readCall(.teams, windows: [sharing]), reading([], []))
    }

    func testTheClassCountsOnlyOnATilesLastChild() {
        let elsewhere = node("AXGroup", c: ["fui-Flex", "vdi-frame-occlusion"], node("AXStaticText", v: "Weekly review"))
        let r = readCall(.teams, windows: [macStage([elsewhere, macTile("Ann Lee", talking: false), macTile("Bo Park", talking: false)])])
        XCTAssertEqual(r.speaking, [])
    }

    func testThePoorNetworkBadgeIsNeverMyName() {
        let badge = node(
            "AXMenuItem", d: "Myself video, Bad network connection indicator, Alex Morgan, \(production), Muted, Has context menu",
            node("AXGroup", c: ["fui-Primitive"]), node("AXStaticText", v: "Alex Morgan"))
        let r = readCall(.teams, windows: [macStage([badge, macTile("Dana Smith", talking: true)])])
        XCTAssertEqual(r.me, "Alex Morgan")
        XCTAssertEqual(r.participants, ["Alex Morgan", "Dana Smith"])
    }

    func testMyOwnTileIsKnownByMyNameInAnyLanguage() {
        // Dutch: no word the reader knows, so my tile is mine only by my name
        let own = node(
            "AXMenuItem", d: "Video over mezelf, Alex Morgan, Niet gedempt, Heeft contextmenu",
            node("AXGroup", c: ["fui-Primitive"]), node("AXStaticText", v: "Alex Morgan"))
        let other = node(
            "AXMenuItem", d: "Test Gast Niet-geverifieerd, Contextmenu beschikbaar",
            node("AXStaticText", v: "Test Gast"), node("AXStaticText", v: "Niet-geverifieerd"),
            node("AXGroup", c: ["fui-Flex", "vdi-frame-occlusion"]))
        let window = win(
            node(
                "AXWindow",
                node(
                    "AXWebArea", node("AXToolbar", node("AXButton", d: "Verlaten", i: "hangup-button")),
                    node("AXGroup", own, other))))
        XCTAssertEqual(
            readCall(.teams, windows: [window], myNames: ["Alex Morgan"]),
            reading(["Test Gast"], ["Alex Morgan", "Test Gast"], me: "Alex Morgan"))
        // a first name or a login name is mine too
        XCTAssertEqual(readCall(.teams, windows: [window], myNames: ["alexmorgan"]).me, "Alex Morgan")
        // not known: left out, so my own tile lit can never name the other side's lines
        XCTAssertEqual(readCall(.teams, windows: [window]), reading(["Test Gast"], ["Test Gast"]))
    }

    func testGermanTilesFromTheirLabelAndPopupsIgnored() {
        let stage = nodes(
            "panel", t: "Besprechungsansicht, 4 Personen",
            [
                node("menu item", t: "Anna Becker, Video ist aus, Kontextmenü ist verfügbar", node("label", t: "Anna Becker")),
                node("menu item", t: "Jonas Weber, Video ist aus, Kontextmenü ist verfügbar", node("label", t: "Jonas Weber")),
            ])
        let popups = node(
            "panel", i: "fluent-default-layer-host",
            node("menu", node("menu item", t: "Einstellungen, Strg+Komma", node("label", t: "Einstellungen"))))
        let window = win(
            node(
                "frame", t: "Anna Becker, Jonas Weber | Microsoft Teams",
                node("panel", i: "app", node("push button", t: "Verlassen", i: "hangup-button"), stage), popups))
        let r = readCall(.teams, windows: [window])
        XCTAssertEqual(r.participants, ["Anna Becker", "Jonas Weber"])
        XCTAssertEqual(r.speaking, [])
    }

    func testAOneToOneCallNamesTheOtherPerson() {
        XCTAssertEqual(
            readCall(.teams, windows: [oneToOne("Anna Becker | Microsoft Teams", ["Anna Becker"])]),
            reading(["Anna Becker"], ["Anna Becker"]))
        XCTAssertEqual(readCall(.teams, windows: [oneToOne("Anna Becker | Microsoft Teams", [])]).speaking, ["Anna Becker"])
        XCTAssertEqual(readCall(.teams, windows: [oneToOne(nil, ["Anna Becker"])]).speaking, ["Anna Becker"])
        // a tile and a title that disagree, or a title that is no name, name nobody
        XCTAssertEqual(readCall(.teams, windows: [oneToOne("Anna Becker | Microsoft Teams", ["Jonas Weber"])]).speaking, [])
        XCTAssertEqual(readCall(.teams, windows: [oneToOne("Planung Q3 2027 | Microsoft Teams", [])]).speaking, [])
        XCTAssertEqual(readCall(.teams, windows: [oneToOne(nil, ["Anna Becker", "Jonas Weber"])]).speaking, [])
    }

    func testAMeetingMarkingNobodyNamesTheOnlyOneNotMuted() {
        let anna = germanMeetingTile("Anna Becker", label: "Anna Becker", muted: true)
        let jonas = germanMeetingTile("Jonas Weber (Contoso GmbH)", label: "Jonas Weber", muted: true)
        let lena = germanMeetingTile("Lena Hoffmann (Extern)", label: "Lena Hoffmann", muted: false)
        XCTAssertEqual(
            readCall(.teams, windows: [germanMeeting([anna, jonas, lena])]),
            reading(["Lena Hoffmann"], ["Christa", "Anna Becker", "Jonas Weber", "Lena Hoffmann"], me: "Christa", byMute: true))
        let tom = germanMeetingTile("Tom Krause", label: "Tom Krause", muted: false)
        XCTAssertEqual(readCall(.teams, windows: [germanMeeting([anna, lena, tom])]).speaking, [])
        XCTAssertEqual(readCall(.teams, windows: [germanMeeting([anna, jonas])]).speaking, [])
        XCTAssertEqual(readCall(.teams, windows: [germanMeeting([lena])]).speaking, [])
    }

    func testThePeoplePanelByTeamsElementIds() {
        func row(_ name: String, _ id: String) -> AXNode {
            node(
                "tree item", t: "\(name), Niet gedempt",
                node(
                    "panel", t: "\(name), Niet gedempt", i: "calling-roster-item-8:\(id)",
                    node("panel", d: name, i: "roster-avatar-img-8:\(id)", node("label", t: name))))
        }
        let panel = node("tree", t: "Deelnemers", node("tree item", t: "2"), row("Alex Morgan", "orgid:1"), row("Test Gast", "teamsvisitor:2"))
        let window = win(node("frame", node("push button", t: "Verlaten", i: "hangup-button"), panel))
        XCTAssertEqual(readCall(.teams, windows: [window]).participants, ["Alex Morgan", "Test Gast"])
    }
}

final class DiscordReaderTests: XCTestCase {
    func testTheChannelImInGivesThePeopleAndWhoTalks() {
        let mine = voiceChannel("Standup", [voiceUser("Alex Morgan"), voiceUser("Dana Smith", speaking: true), voiceUser("Ann Lee")])
        let other = voiceChannel("Gaming", [voiceUser("Bo Park"), voiceUser("Cy Young")])
        let r = readCall(.discord, windows: [discordWindow([other, mine])])
        XCTAssertEqual(r, reading(["Dana Smith"], ["Alex Morgan", "Dana Smith", "Ann Lee"], me: "Alex Morgan"))
    }

    func testNobodyTalkingStillGivesMyChannel() {
        let mine = voiceChannel("Standup", [voiceUser("Alex Morgan"), voiceUser("Dana Smith")])
        XCTAssertEqual(
            readCall(.discord, windows: [discordWindow([mine])]),
            reading([], ["Alex Morgan", "Dana Smith"], me: "Alex Morgan"))
    }

    func testOtherChannelsAreNoCall() {
        // people sit in a voice channel, but I'm not in it, and Discord marks nobody there
        let other = voiceChannel("Gaming", [voiceUser("Bo Park"), voiceUser("Cy Young")])
        XCTAssertEqual(readCall(.discord, windows: [discordWindow([other])]), reading([], []))
    }

    func testANicknameUnknownToMeStillFindsTheCallByWhoTalks() {
        // my server nickname differs from my account's name: the channel with someone talking is the call
        let mine = voiceChannel("Standup", [voiceUser("Lex"), voiceUser("Dana Smith", speaking: true)])
        let r = readCall(.discord, windows: [discordWindow([mine])])
        XCTAssertEqual(r, reading(["Dana Smith"], ["Lex", "Dana Smith"]))
        // a name given in Settings finds me
        XCTAssertEqual(readCall(.discord, windows: [discordWindow([mine])], myNames: ["Lex"]).me, "Lex")
    }

    func testTheUsernameInTheAccountPanelIsMeToo() {
        let mine = voiceChannel("Standup", [voiceUser("alexm"), voiceUser("Dana Smith")])
        XCTAssertEqual(readCall(.discord, windows: [discordWindow([mine])]).me, "alexm")
    }

    func testAnotherBuildsHashAndTheCompactList() {
        let mine = voiceChannel("Standup", [voiceUser("Alex Morgan", hash: "YUoOxm"), voiceUser("Dana Smith", speaking: true, hash: "YUoOxm")])
        XCTAssertEqual(readCall(.discord, windows: [discordWindow([mine])]).speaking, ["Dana Smith"])
        // the compact list: the person's container carries speaking_
        let compact = node(
            "AXGroup", c: ["list__07f91"],
            node("AXGroup", c: ["voiceUserContainer_adebba", "speaking_adebba"], node("AXGroup", c: ["username_adebba"], node("AXStaticText", v: "Dana Smith"))),
            node("AXGroup", c: ["voiceUserContainer_adebba"], node("AXGroup", c: ["username_adebba"], node("AXStaticText", v: "Alex Morgan"))))
        XCTAssertEqual(readCall(.discord, windows: [discordWindow([compact])]), reading(["Dana Smith"], ["Dana Smith", "Alex Morgan"], me: "Alex Morgan"))
    }

    func testDigitsAndSymbolsInNamesAreKept() {
        let mine = voiceChannel("Standup", [voiceUser("Alex Morgan"), voiceUser("xX_dana99_Xx", speaking: true)])
        XCTAssertEqual(readCall(.discord, windows: [discordWindow([mine])]).speaking, ["xX_dana99_Xx"])
    }

    func testAClassWithoutABuildHashIsNoMark() {
        XCTAssertFalse(node("AXGroup", c: ["speaking_"]).hasClass(family: "speaking"))
        XCTAssertFalse(node("AXGroup", c: ["speakingIndicator_abc"]).hasClass(family: "speaking"))
        XCTAssertTrue(node("AXGroup", c: ["speaking__07f91"]).hasClass(family: "speaking"))
    }
}

final class CallAppsTests: XCTestCase {
    func testHelpersBelongToTheirApp() {
        XCTAssertEqual(CallApps.app(forAudioProcess: "com.google.Chrome.helper")?.bundleID, "com.google.Chrome")
        XCTAssertEqual(CallApps.app(forAudioProcess: "com.google.Chrome.beta.helper")?.bundleID, "com.google.Chrome.beta")
        XCTAssertEqual(CallApps.app(forAudioProcess: "com.hnc.Discord.helper")?.kind, .discord)
        XCTAssertEqual(CallApps.app(forAudioProcess: "com.microsoft.teams2")?.kind, .teams)
        XCTAssertEqual(CallApps.app(forAudioProcess: "com.microsoft.teams2.helper")?.bundleID, "com.microsoft.teams2")
        XCTAssertEqual(CallApps.app(forAudioProcess: "com.microsoft.teams")?.bundleID, "com.microsoft.teams")
    }

    func testTheEnclosingAppGoesFirst() {
        // a web view's helper carries Edge's id inside Teams
        let app = CallApps.app(forAudioProcess: "com.microsoft.edgemac.helper", enclosingApp: "com.microsoft.teams2")
        XCTAssertEqual(app?.kind, .teams)
        XCTAssertEqual(CallApps.app(forAudioProcess: "com.microsoft.edgemac.helper")?.kind, .meet)
    }

    func testSafarisAudioAndUnknownApps() {
        XCTAssertEqual(CallApps.app(forAudioProcess: "com.apple.WebKit.GPU")?.bundleID, "com.apple.Safari")
        XCTAssertNil(CallApps.app(forAudioProcess: "us.zoom.xos"))
        XCTAssertNil(CallApps.app(forAudioProcess: "com.hnc.Discordant"))
        XCTAssertNil(CallApps.app(forAudioProcess: ""))
    }
}

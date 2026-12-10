import AppKit
import XCTest

final class CharacterVoiceTests: XCTestCase {
    private let dock = SnowSurface(
        id: "dock", kind: .dock, start: CGPoint(x: 50, y: 60), end: CGPoint(x: 750, y: 60), visible: [50...750], maxDepth: 16
    )

    private func character(_ id: String, name: String = "", tone: CharacterTone = .basic, lines: [String] = []) -> SnowCharacter {
        SnowCharacter(id: id, size: CGSize(width: 60, height: 80), name: name, tone: tone, lines: lines)
    }

    /// Everything said, per character ID, with "snowman" for snowmen. Nothing falls, so only the characters make noise.
    private func listen(to simulation: SnowSimulation, seconds: Int) -> [String: [String]] {
        var heard: [String: [String]] = [:]
        var last: [Int: String] = [:]
        for _ in 0..<(60 * seconds) {
            simulation.step(1.0 / 60, surfaces: [dock])
            for snowman in simulation.snowmen {
                if let text = snowman.speech?.text, text != last[snowman.id] { heard[snowman.character?.id ?? "snowman", default: []].append(text) }
                last[snowman.id] = snowman.speech?.text
            }
        }
        return heard
    }

    private func makeSimulation(_ characters: [SnowCharacter]) -> SnowSimulation {
        let simulation = SnowSimulation(size: CGSize(width: 800, height: 400), seed: 7)
        simulation.isSnowing = false
        simulation.characters = characters
        return simulation
    }

    func testOwnLineIsAllItEverSays() throws {
        let simulation = makeSimulation([character("usagi", name: "우사기", tone: .polite, lines: ["우라!"]), character("friend")])
        var heard = listen(to: simulation, seconds: 120)
        simulation.welcome(Snowman(id: 900, position: CGPoint(x: 400, y: 60), radius: 24, support: "dock"))
        heard.merge(listen(to: simulation, seconds: 60)) { $0 + $1 }

        // Picked up, dropped and thrown off.
        let usagi = try XCTUnwrap(simulation.snowmen.first { $0.character?.id == "usagi" })
        simulation.pointer = SnowPointer(position: CGPoint(x: usagi.position.x, y: usagi.position.y + 40), isPressed: true)
        heard.merge(listen(to: simulation, seconds: 1)) { $0 + $1 }
        simulation.pointer = SnowPointer(position: CGPoint(x: usagi.position.x, y: 300), isPressed: true)
        heard.merge(listen(to: simulation, seconds: 1)) { $0 + $1 }
        simulation.pointer = nil
        heard.merge(listen(to: simulation, seconds: 4)) { $0 + $1 }
        simulation.tossBodies(from: "dock", direction: 1)
        heard.merge(listen(to: simulation, seconds: 4)) { $0 + $1 }

        XCTAssertGreaterThan(try XCTUnwrap(heard["usagi"]).count, 5)
        XCTAssertEqual(Set(try XCTUnwrap(heard["usagi"])), ["우라!"])
        XCTAssertFalse(try XCTUnwrap(heard["friend"]).contains("우라!"))
    }

    func testOthersAnswerOwnLinesAndUseTheName() throws {
        let simulation = makeSimulation([character("usagi", name: "우사기", lines: ["우라!"]), character("friend", tone: .shy)])
        let heard = try XCTUnwrap(listen(to: simulation, seconds: 240)["friend"])
        XCTAssertTrue(heard.contains { line in SnowmanChat.replies.contains { $0.shy == line } })
        XCTAssertTrue(heard.contains { $0.hasPrefix("우사기야, ") })
    }

    func testTwoWithOneLineEachStillFinishTheirTalk() {
        let simulation = makeSimulation([character("a", lines: ["우라!"]), character("b", lines: ["야하!"])])
        var cheered = false
        for _ in 0..<(60 * 60) {
            simulation.step(1.0 / 60, surfaces: [dock])
            if simulation.snowmen.contains(where: { $0.cheer > 0 }) { cheered = true }
        }
        XCTAssertTrue(cheered)
    }

    func testSeveralOwnLinesDoNotRepeatRightAway() {
        var random = SeededGenerator(state: 3)
        var snowman = Snowman(id: 1, position: .zero, radius: 30)
        snowman.character = character("a", lines: ["하나", "둘", "셋"])
        var previous: String?
        for _ in 0..<50 {
            let line = snowman.line(for: .thought, random: &random)
            XCTAssertNotEqual(line, previous)
            snowman.say(line)
            previous = line
        }
    }

    func testToneDecidesWhatIsSaid() throws {
        for tone in CharacterTone.allCases {
            let alone = makeSimulation([character("a", tone: tone)])
            let known = Set(CharacterMoment.allCases.flatMap(tone.lines))
            XCTAssertEqual(Set(try XCTUnwrap(listen(to: alone, seconds: 90)["a"])).subtracting(known), [])
        }
        let pair = makeSimulation([character("a", tone: .polite), character("b", tone: .cool)])
        let heard = listen(to: pair, seconds: 180)
        for (id, tone) in [("a", CharacterTone.polite), ("b", .cool)] {
            let scripted = Set(SnowmanChat.toneDialogues.flatMap { $0 }.map { $0[tone] })
            let said = Set(try XCTUnwrap(heard[id]))
            XCTAssertFalse(said.isDisjoint(with: scripted))
            XCTAssertEqual(said.subtracting(scripted).subtracting(CharacterMoment.allCases.flatMap(tone.lines)), [])
        }
    }

    func testDefaultCharactersTalkAsBefore() throws {
        let heard = listen(to: makeSimulation([character("a"), character("b")]), seconds: 120)
        let known = Set(SnowmanChat.characterDialogues.flatMap { $0 } + SnowmanChat.characterThoughts + SnowmanChat.arrivals + SnowmanChat.landed)
        XCTAssertEqual(Set(heard.values.flatMap { $0 }).subtracting(known), [])
        XCTAssertFalse(Set(heard.values.flatMap { $0 }).isDisjoint(with: SnowmanChat.characterDialogues.flatMap { $0 }))
    }

    func testNamesAreCalledWithTheRightParticle() {
        XCTAssertEqual(CharacterTone.basic.address("우사기"), "우사기야, ")
        XCTAssertEqual(CharacterTone.basic.address("길동"), "길동아, ")
        XCTAssertEqual(CharacterTone.basic.address("길동".decomposedStringWithCanonicalMapping), "길동아, ")
        XCTAssertEqual(CharacterTone.basic.address("Momo"), "Momo, ")
        XCTAssertEqual(CharacterTone.polite.address("우사기"), "우사기 님, ")
    }

    func testToneLinesDoNotEndStiffly() {
        let scripted = (SnowmanChat.toneDialogues + SnowmanChat.toneGreetings).flatMap { $0 } + SnowmanChat.openers + SnowmanChat.replies
        for tone in CharacterTone.allCases {
            let all = CharacterMoment.allCases.flatMap(tone.lines) + scripted.map { $0[tone] } + [tone.introduction("우사기")]
            XCTAssertEqual(all.filter { $0.isEmpty || $0.hasSuffix(".") }, [])
        }
    }

    // MARK: - Saving

    private func temporaryFolder(json: String) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("SnowWorldTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        try Data(json.utf8).write(to: folder.appendingPathComponent("characters.json"))
        let bitmap = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 20, pixelsHigh: 20, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        for id in ["A", "B"] {
            try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: folder.appendingPathComponent("\(id).png"))
        }
        return folder
    }

    @MainActor
    func testCharactersSavedBeforeVoicesStillLoadAndKeepTheirLook() throws {
        let folder = try temporaryFolder(json: """
        [{"id":"A","height":120,"isFlipped":true,"isShown":true},{"id":"B","height":60.5,"isFlipped":false,"isShown":false}]
        """)
        let store = CharacterStore(folder: folder)
        XCTAssertEqual(store.characters, [
            CustomCharacter(id: "A", height: 120, isFlipped: true), CustomCharacter(id: "B", height: 60.5, isShown: false),
        ])

        var changed = store.characters[0]
        changed.name = "우사기"
        changed.tone = .cool
        changed.lines = ["우라!"]
        store.update(changed)
        let reopened = CharacterStore(folder: folder)
        XCTAssertEqual(reopened.characters, store.characters)
        let shown = try XCTUnwrap(reopened.visible.first)
        XCTAssertEqual([shown.name, shown.tone.rawValue] + shown.lines, ["우사기", "cool", "우라!"])
    }

    @MainActor
    func testAnUnknownToneDoesNotLoseTheList() throws {
        let folder = try temporaryFolder(json: """
        [{"id":"A","height":96,"isFlipped":false,"isShown":true,"name":"모모","tone":"pirate","lines":null},{"id":"B"}]
        """)
        XCTAssertEqual(CharacterStore(folder: folder).characters, [CustomCharacter(id: "A", name: "모모"), CustomCharacter(id: "B")])
    }

    func testTypedTextBecomesLines() {
        XCTAssertEqual(CustomCharacter.lines(from: "  우라! \n\n\t\n야하 "), ["우라!", "야하"])
        XCTAssertEqual(CustomCharacter.lines(from: " \n"), [])
        XCTAssertEqual(CustomCharacter.lines(from: String(repeating: "아", count: 200)).first?.count, CustomCharacter.lineLimit)
        XCTAssertEqual(CustomCharacter.clean(name: " 우사기 "), "우사기")
    }
}

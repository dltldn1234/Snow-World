import CoreGraphics
import XCTest

final class SnowSimulationTests: XCTestCase {
    private let size = CGSize(width: 800, height: 400)

    private func surface(
        _ id: String = "window", x: ClosedRange<CGFloat> = 200...600, y: CGFloat = 200,
        kind: SnowSurface.Kind = .window, visible: [ClosedRange<CGFloat>]? = nil
    ) -> SnowSurface {
        SnowSurface(
            id: id, kind: kind, start: CGPoint(x: x.lowerBound, y: y), end: CGPoint(x: x.upperBound, y: y),
            visible: visible ?? [x], maxDepth: 16
        )
    }

    private func run(_ simulation: SnowSimulation, seconds: Double, surfaces: [SnowSurface]) {
        for _ in 0..<Int(seconds * 60) { simulation.step(1.0 / 60, surfaces: surfaces) }
    }

    private func makeSimulation() -> SnowSimulation {
        let simulation = SnowSimulation(size: size, seed: 7)
        simulation.intensity = 1
        return simulation
    }

    func testSnowLandsOnWindowAndDockBelow() throws {
        let simulation = makeSimulation()
        run(simulation, seconds: 90, surfaces: [surface(), surface("dock", x: 50...750, y: 60, kind: .dock)])
        let window = try XCTUnwrap(simulation.piles["window"])
        let dock = try XCTUnwrap(simulation.piles["dock"])
        XCTAssertGreaterThan(window.volume, 100)
        XCTAssertGreaterThan(dock.volume, 100)
    }

    func testOverlappingSurfacesFillEvenly() throws {
        let simulation = makeSimulation()
        let stacked = [
            surface("back", x: 0...800, y: 300), surface("front", x: 0...800, y: 220),
            surface("dock", x: 0...800, y: 60, kind: .dock),
        ]
        run(simulation, seconds: 25, surfaces: stacked)
        let volumes = try ["back", "front", "dock"].map { try XCTUnwrap(simulation.piles[$0]).volume }
        XCTAssertGreaterThan(try XCTUnwrap(volumes.min()), try XCTUnwrap(volumes.max()) * 0.6)
    }

    func testSnowLiesEvenly() throws {
        let simulation = makeSimulation()
        run(simulation, seconds: 60, surfaces: [surface()])
        let middle = try XCTUnwrap(simulation.piles["window"]).depths.dropFirst(10).dropLast(10)
        let average = middle.reduce(0, +) / CGFloat(middle.count)
        XCTAssertGreaterThan(try XCTUnwrap(middle.min()), average * 0.6)
        XCTAssertLessThan(try XCTUnwrap(middle.max()), average * 1.4)
    }

    func testDepthNeverExceedsLimit() throws {
        let simulation = makeSimulation()
        run(simulation, seconds: 900, surfaces: [surface()])
        XCTAssertLessThanOrEqual(try XCTUnwrap(simulation.piles["window"]?.depths.max()), 16.5)
    }

    func testPileFollowsMovedWindowOnTheSameStep() throws {
        let simulation = makeSimulation()
        run(simulation, seconds: 60, surfaces: [surface()])
        let before = try XCTUnwrap(simulation.piles["window"])
        simulation.step(1.0 / 60, surfaces: [surface(x: 205...605, y: 230)])
        let after = try XCTUnwrap(simulation.piles["window"])
        XCTAssertEqual(after.surface.start, CGPoint(x: 205, y: 230))
        XCTAssertEqual(after.volume, before.volume, accuracy: before.volume * 0.05)
    }

    func testCoveredPartCollectsNothing() throws {
        let simulation = makeSimulation()
        run(simulation, seconds: 60, surfaces: [surface(visible: [200...400])])
        let pile = try XCTUnwrap(simulation.piles["window"])
        let covered = pile.depths.indices.filter { pile.x(ofCell: $0) > 440 }.map { pile.depths[$0] }
        XCTAssertEqual(covered.max(), 0)
    }

    func testClosingWindowDropsSnowOntoDock() throws {
        let simulation = makeSimulation()
        let dock = surface("dock", x: 50...750, y: 60, kind: .dock)
        run(simulation, seconds: 60, surfaces: [surface(), dock])
        simulation.isSnowing = false
        run(simulation, seconds: 10, surfaces: [surface(), dock])
        let before = try XCTUnwrap(simulation.piles["dock"]).volume
        simulation.step(1.0 / 60, surfaces: [dock])
        XCTAssertFalse(simulation.slabs.isEmpty)
        run(simulation, seconds: 3, surfaces: [dock])
        XCTAssertTrue(simulation.slabs.isEmpty)
        XCTAssertGreaterThan(try XCTUnwrap(simulation.piles["dock"]).volume, before)
        XCTAssertTrue(simulation.particles.isEmpty)
    }

    func testBrushClearsSnow() throws {
        let simulation = makeSimulation()
        run(simulation, seconds: 60, surfaces: [surface()])
        simulation.brush(at: CGPoint(x: 400, y: 200), radius: 40)
        let pile = try XCTUnwrap(simulation.piles["window"])
        for index in pile.depths.indices where abs(pile.x(ofCell: index) - 400) < 38 {
            XCTAssertEqual(pile.depths[index], 0)
        }
    }

    private func swing(_ simulation: SnowSimulation, amplitude: CGFloat, frequency: Double) {
        for frame in 0..<120 {
            let offset = amplitude * CGFloat(sin(Double(frame) / 60 * frequency * 2 * .pi))
            simulation.step(1.0 / 60, surfaces: [surface(x: (200 + offset)...(600 + offset))])
        }
    }

    func testHardShakingThrowsSnowOff() throws {
        let simulation = makeSimulation()
        simulation.isMouseDown = true
        run(simulation, seconds: 90, surfaces: [surface()])
        let before = try XCTUnwrap(simulation.piles["window"]).volume
        swing(simulation, amplitude: 70, frequency: 3)
        XCTAssertLessThan(try XCTUnwrap(simulation.piles["window"]).volume, before * 0.3)
    }

    func testGentleMovementKeepsSnow() throws {
        let simulation = makeSimulation()
        run(simulation, seconds: 90, surfaces: [surface()])
        let before = try XCTUnwrap(simulation.piles["window"]).volume
        swing(simulation, amplitude: 60, frequency: 0.5)
        XCTAssertGreaterThan(try XCTUnwrap(simulation.piles["window"]).volume, before * 0.95)
    }

    func testStartsWithoutAnySnow() throws {
        let simulation = makeSimulation()
        simulation.step(1.0 / 60, surfaces: [surface()])
        XCTAssertEqual(try XCTUnwrap(simulation.piles["window"]).volume, 0)
    }

    private var dockAndGround: [SnowSurface] {
        [surface("dock", x: 100...700, y: 60, kind: .dock), surface("ground", x: 0...800, y: 0, kind: .ground)]
    }

    private func press(_ simulation: SnowSimulation, from start: CGPoint, toX end: CGFloat, frames: Int = 60) {
        for frame in 0...frames {
            let x = start.x + (end - start.x) * CGFloat(frame) / CGFloat(frames)
            simulation.pointer = SnowPointer(position: CGPoint(x: x, y: start.y), isPressed: true)
            simulation.step(1.0 / 60, surfaces: dockAndGround)
        }
    }

    func testPressingAndSweepingDockSnowRollsAGrowingBall() throws {
        let simulation = makeSimulation()
        run(simulation, seconds: 120, surfaces: dockAndGround)
        let before = try XCTUnwrap(simulation.piles["dock"]).volume
        press(simulation, from: CGPoint(x: 200, y: 66), toX: 350)
        let small = try XCTUnwrap(simulation.balls.first).radius
        press(simulation, from: CGPoint(x: 350, y: 66), toX: 550)
        XCTAssertEqual(simulation.balls.count, 1)
        let ball = try XCTUnwrap(simulation.balls.first)
        XCTAssertGreaterThan(small, 8)
        XCTAssertGreaterThan(ball.radius, small + 3)
        XCTAssertNotEqual(ball.rotation, 0)
        XCTAssertLessThan(try XCTUnwrap(simulation.piles["dock"]).volume, before * 0.75)
    }

    func testBallRolledOffTheDockFallsToTheGround() throws {
        let simulation = makeSimulation()
        run(simulation, seconds: 120, surfaces: dockAndGround)
        press(simulation, from: CGPoint(x: 500, y: 66), toX: 740)
        simulation.pointer = SnowPointer(position: .zero, isPressed: false)
        run(simulation, seconds: 4, surfaces: dockAndGround)
        XCTAssertEqual(try XCTUnwrap(simulation.balls.first).support, "ground")
    }

    func testPressAwayFromSnowDoesNothing() {
        let simulation = makeSimulation()
        run(simulation, seconds: 60, surfaces: dockAndGround)
        XCTAssertFalse(simulation.canGrab(at: CGPoint(x: 400, y: 200)))
        press(simulation, from: CGPoint(x: 300, y: 200), toX: 500)
        XCTAssertTrue(simulation.balls.isEmpty)
    }

    func testDockUnderAWideWindowStillCollectsSnow() throws {
        let simulation = makeSimulation()
        run(simulation, seconds: 90, surfaces: [surface(x: 0...800), surface("dock", x: 100...700, y: 60, kind: .dock)])
        XCTAssertGreaterThan(try XCTUnwrap(simulation.piles["dock"]).volume, 1000)
        XCTAssertGreaterThan(try XCTUnwrap(simulation.piles["window"]).volume, 1000)
    }

    func testBallsPushEachOtherInsteadOfOverlapping() {
        let simulation = makeSimulation()
        run(simulation, seconds: 120, surfaces: dockAndGround)
        press(simulation, from: CGPoint(x: 150, y: 66), toX: 350)
        simulation.pointer = SnowPointer(position: .zero, isPressed: false)
        run(simulation, seconds: 5, surfaces: dockAndGround)
        press(simulation, from: CGPoint(x: 600, y: 66), toX: 350)
        simulation.pointer = SnowPointer(position: .zero, isPressed: false)
        run(simulation, seconds: 5, surfaces: dockAndGround)
        let onDock = simulation.balls.filter { $0.support == "dock" }
        for (index, ball) in onDock.enumerated() {
            for other in onDock.dropFirst(index + 1) {
                let reach = 2 * (ball.radius * other.radius).squareRoot()
                XCTAssertGreaterThan(abs(ball.position.x - other.position.x), reach - 1)
            }
        }
        XCTAssertEqual(simulation.balls.count, 2)
    }

    // MARK: - Rolling on windows, stacking, breaking

    private func simulationWithBalls(_ balls: [Snowball]) -> SnowSimulation {
        let simulation = makeSimulation()
        simulation.isSnowing = false
        simulation.step(1.0 / 60, surfaces: dockAndGround)
        simulation.balls = balls
        return simulation
    }

    func testSnowRollsOnWindowsAndIcons() throws {
        for kind in [SnowSurface.Kind.window, .icon] {
            let simulation = makeSimulation()
            let target = surface(kind: kind)
            run(simulation, seconds: 60, surfaces: [target])
            for frame in 0...60 {
                simulation.pointer = SnowPointer(position: CGPoint(x: 250 + CGFloat(frame) * 4, y: 207), isPressed: true)
                simulation.step(1.0 / 60, surfaces: [target])
            }
            XCTAssertGreaterThan(try XCTUnwrap(simulation.balls.first).radius, 12)
        }
    }

    func testFullyGrownBallStillClearsSnow() throws {
        let simulation = makeSimulation()
        run(simulation, seconds: 120, surfaces: dockAndGround)
        simulation.balls = [Snowball(id: 99, position: CGPoint(x: 200, y: 106), radius: simulation.biggestBall, support: "dock")]
        press(simulation, from: CGPoint(x: 200, y: 100), toX: 600)
        let pile = try XCTUnwrap(simulation.piles["dock"])
        let track = pile.depths.indices.filter { (300...500).contains(pile.x(ofCell: $0)) }.map { pile.depths[$0] }
        XCTAssertLessThan(track.reduce(0, +) / CGFloat(track.count), 5)
    }

    func testThreeStackedBallsBecomeASnowman() {
        let simulation = simulationWithBalls([
            Snowball(id: 101, position: CGPoint(x: 400, y: 90), radius: 30, support: "dock"),
            Snowball(id: 102, position: CGPoint(x: 405, y: 150), radius: 22),
        ])
        run(simulation, seconds: 1, surfaces: dockAndGround)
        XCTAssertEqual(simulation.balls.last?.restsOn, 101)
        XCTAssertTrue(simulation.snowmen.isEmpty)
        simulation.balls.append(Snowball(id: 103, position: CGPoint(x: 396, y: 190), radius: 16))
        run(simulation, seconds: 1, surfaces: dockAndGround)
        XCTAssertEqual(simulation.snowmen.count, 1)
        XCTAssertTrue(simulation.balls.isEmpty)
        XCTAssertNotNil(simulation.snowmen.first?.speech)
    }

    func testABallKeepsGrowingPastWhereItUsedToStop() throws {
        let simulation = makeSimulation()
        run(simulation, seconds: 120, surfaces: dockAndGround)
        simulation.isSnowing = false
        simulation.balls = [Snowball(id: 99, position: CGPoint(x: 150, y: 106), radius: 46, support: "dock")]
        for _ in 0..<3 {
            press(simulation, from: CGPoint(x: 150, y: 100), toX: 650, frames: 90)
            press(simulation, from: CGPoint(x: 650, y: 100), toX: 150, frames: 90)
        }
        let ball = try XCTUnwrap(simulation.balls.first)
        XCTAssertGreaterThan(ball.radius, 50)
        XCTAssertLessThanOrEqual(ball.radius, simulation.biggestBall)
    }

    func testASnowmanIsAsBigAsTheBallsItWasMadeOf() throws {
        var sizes: [CGFloat] = []
        for radii in [[10.0, 8, 6], [30, 22, 16], [70, 55, 40]] as [[CGFloat]] {
            let bottom = 60 + radii[0]
            let simulation = simulationWithBalls([
                Snowball(id: 101, position: CGPoint(x: 400, y: bottom), radius: radii[0], support: "dock"),
                Snowball(id: 102, position: CGPoint(x: 400, y: bottom + radii[0] + radii[1] + 4), radius: radii[1]),
            ])
            run(simulation, seconds: 1, surfaces: dockAndGround)
            let middle = try XCTUnwrap(simulation.balls.last)
            simulation.balls.append(Snowball(id: 103, position: CGPoint(x: 400, y: middle.position.y + middle.radius + radii[2] + 4), radius: radii[2]))
            run(simulation, seconds: 1, surfaces: dockAndGround)
            let snowman = try XCTUnwrap(simulation.snowmen.first, "\(radii)")
            XCTAssertEqual(snowman.radius, radii[0], accuracy: 0.5, "\(radii)")
            sizes.append(snowman.height)
        }
        XCTAssertEqual(sizes, sizes.sorted())
        XCTAssertGreaterThan(sizes[2], sizes[0] * 5)
    }

    func testBallBreaksAfterALongFallButNotAShortOne() {
        let high = simulationWithBalls([Snowball(id: 101, position: CGPoint(x: 400, y: 390), radius: 20)])
        run(high, seconds: 2, surfaces: dockAndGround)
        XCTAssertTrue(high.balls.isEmpty)
        let low = simulationWithBalls([Snowball(id: 101, position: CGPoint(x: 400, y: 140), radius: 20)])
        run(low, seconds: 2, surfaces: dockAndGround)
        XCTAssertEqual(low.balls.count, 1)
    }

    func testBallBreaksWhenThrownAtAWall() {
        let simulation = simulationWithBalls([
            Snowball(id: 101, position: CGPoint(x: 650, y: 200), radius: 20, velocity: CGVector(dx: 1500, dy: 100)),
        ])
        run(simulation, seconds: 0.2, surfaces: dockAndGround)
        XCTAssertTrue(simulation.balls.isEmpty)
        XCTAssertTrue(simulation.particles.contains(where: \.isClump))
    }

    func testSnowmenTalkToEachOther() {
        let simulation = simulationWithBalls([])
        simulation.snowmen = [
            Snowman(id: 1, position: CGPoint(x: 250, y: 60), radius: 24, support: "dock"),
            Snowman(id: 2, position: CGPoint(x: 550, y: 60), radius: 24, support: "dock"),
        ]
        var speakers: Set<Int> = []
        for _ in 0..<(60 * 20) {
            simulation.step(1.0 / 60, surfaces: dockAndGround)
            for snowman in simulation.snowmen where snowman.speech != nil { speakers.insert(snowman.id) }
        }
        XCTAssertEqual(speakers, [1, 2])
        XCTAssertGreaterThan(simulation.snowmen[0].facing, 0)
        XCTAssertLessThan(simulation.snowmen[1].facing, 0)
    }

    private func click(_ simulation: SnowSimulation, at point: CGPoint, times: Int, gap: Double) {
        for _ in 0..<times {
            simulation.pointer = SnowPointer(position: point, isPressed: true)
            run(simulation, seconds: gap / 2, surfaces: dockAndGround)
            simulation.pointer = SnowPointer(position: point, isPressed: false)
            run(simulation, seconds: gap / 2, surfaces: dockAndGround)
        }
        simulation.pointer = nil
    }

    private func snowmanToClick(_ simulation: SnowSimulation, _ id: Int) throws -> CGPoint {
        let snowman = try XCTUnwrap(simulation.snowmen.first { $0.id == id })
        return CGPoint(x: snowman.position.x, y: snowman.position.y + 30)
    }

    func testSevenQuickClicksMakeAGiantForAWhile() throws {
        let simulation = simulationWithBalls([])
        simulation.snowmen = [
            Snowman(id: 1, position: CGPoint(x: 250, y: 60), radius: 24, support: "dock"),
            Snowman(id: 2, position: CGPoint(x: 550, y: 60), radius: 24, support: "dock"),
        ]
        run(simulation, seconds: 0.5, surfaces: dockAndGround)
        click(simulation, at: try snowmanToClick(simulation, 1), times: SnowSimulation.giantTaps, gap: 0.2)
        XCTAssertEqual(simulation.snowmen.filter(\.isGiant).map(\.id), [1])
        XCTAssertGreaterThan(simulation.quake, 0)
        run(simulation, seconds: 3, surfaces: dockAndGround)
        let giant = try XCTUnwrap(simulation.snowmen.first { $0.id == 1 })
        XCTAssertGreaterThan(giant.height, size.height / 3 * 0.9)
        XCTAssertEqual(giant.support, "dock")

        // Too heavy to lift, and the only giant.
        click(simulation, at: try snowmanToClick(simulation, 1), times: 1, gap: 0.2)
        XCTAssertEqual(simulation.snowmen.first { $0.id == 1 }?.support, "dock")
        XCTAssertNotNil(simulation.snowmen.first { $0.id == 1 }?.speech)
        click(simulation, at: try snowmanToClick(simulation, 2), times: SnowSimulation.giantTaps, gap: 0.2)
        XCTAssertEqual(simulation.snowmen.filter(\.isGiant).map(\.id), [1])

        run(simulation, seconds: 32, surfaces: dockAndGround)
        let back = try XCTUnwrap(simulation.snowmen.first { $0.id == 1 })
        XCTAssertFalse(back.isGiant)
        XCTAssertEqual(back.radius, 24)
        XCTAssertEqual(back.support, "dock")
    }

    func testSlowClicksMakeNoGiant() throws {
        let simulation = simulationWithBalls([])
        simulation.snowmen = [Snowman(id: 1, position: CGPoint(x: 250, y: 60), radius: 24, support: "dock")]
        run(simulation, seconds: 0.5, surfaces: dockAndGround)
        click(simulation, at: try snowmanToClick(simulation, 1), times: SnowSimulation.giantTaps, gap: 0.8)
        XCTAssertFalse(simulation.snowmen.contains(where: \.isGiant))
    }

    func testNewSnowmanIsGreetedAndBothCheer() {
        let simulation = simulationWithBalls([])
        simulation.snowmen = [
            Snowman(id: 1, position: CGPoint(x: 250, y: 60), radius: 24, support: "dock"),
            Snowman(id: 2, position: CGPoint(x: 550, y: 60), radius: 24, support: "dock"),
        ]
        simulation.chat.snowmanArrived(2)
        var firstLine: String?
        var cheered: Set<Int> = []
        for _ in 0..<(60 * 25) {
            simulation.step(1.0 / 60, surfaces: dockAndGround)
            firstLine = firstLine ?? simulation.snowmen[0].speech?.text
            for snowman in simulation.snowmen where snowman.cheer > 0 { cheered.insert(snowman.id) }
        }
        XCTAssertTrue(SnowmanChat.greetings.contains { $0.first == firstLine })
        XCTAssertEqual(cheered, [1, 2])
    }

    func testHiddenSnowmanStaysOutOfConversations() {
        let simulation = simulationWithBalls([])
        simulation.snowmen = [
            Snowman(id: 1, position: CGPoint(x: 250, y: 60), radius: 24, support: "dock"),
            Snowman(id: 2, position: CGPoint(x: 550, y: 60), radius: 24, support: "dock"),
        ]
        var surfaces = dockAndGround
        for index in surfaces.indices { surfaces[index].cover = [CGRect(x: 450, y: 80, width: 300, height: 300)] }
        for _ in 0..<(60 * 20) {
            simulation.step(1.0 / 60, surfaces: surfaces)
            XCTAssertNil(simulation.snowmen.first { $0.id == 2 }?.speech)
            XCTAssertFalse(simulation.chat.isTalking)
        }
    }

    func testHeldBallIsPulledDownPastAWindowButNotTheDock() throws {
        let simulation = simulationWithBalls([Snowball(id: 101, position: CGPoint(x: 400, y: 320), radius: 20, support: "window")])
        let surfaces = [surface(y: 300)] + dockAndGround
        simulation.step(1.0 / 60, surfaces: surfaces)
        simulation.balls = [Snowball(id: 101, position: CGPoint(x: 400, y: 320), radius: 20, support: "window")]
        for frame in 0...60 {
            simulation.pointer = SnowPointer(position: CGPoint(x: 400, y: 320 - CGFloat(frame) * 3), isPressed: true)
            simulation.step(1.0 / 60, surfaces: surfaces)
        }
        XCTAssertEqual(try XCTUnwrap(simulation.balls.first).position.y, 140, accuracy: 8)
        for _ in 0..<30 {
            simulation.pointer = SnowPointer(position: CGPoint(x: 400, y: 5), isPressed: true)
            simulation.step(1.0 / 60, surfaces: surfaces)
        }
        XCTAssertEqual(simulation.balls.first?.support, "dock")
    }

    func testSnowmanWaitsForAWindowThatIsAway() throws {
        let simulation = simulationWithBalls([])
        run(simulation, seconds: 0.1, surfaces: [surface(y: 300)] + dockAndGround)
        simulation.snowmen = [Snowman(id: 1, position: CGPoint(x: 400, y: 300), radius: 24, support: "window")]
        var away = surface(y: 300)
        away.isAway = true
        run(simulation, seconds: 3, surfaces: [away] + dockAndGround)
        XCTAssertNil(simulation.piles["window"])
        run(simulation, seconds: 0.5, surfaces: [surface(x: 250...650, y: 340)] + dockAndGround)
        let snowman = try XCTUnwrap(simulation.snowmen.first)
        XCTAssertEqual(snowman.support, "window")
        XCTAssertEqual(snowman.position.x, 450, accuracy: 1)
        XCTAssertEqual(snowman.position.y, 340, accuracy: 3)
    }

    func testLinesDoNotEndStiffly() {
        let all = (SnowmanChat.dialogues + SnowmanChat.greetings).flatMap { $0 } + SnowmanChat.thoughts
            + SnowmanChat.births + SnowmanChat.unwrapped + SnowmanChat.lifted + SnowmanChat.landed + SnowmanChat.tossed
        XCTAssertEqual(all.filter { $0.hasSuffix(".") }, [])
    }

    func testDroppedBallFallsInFrontOfWindowsAndRestsBehindThem() throws {
        let simulation = simulationWithBalls([Snowball(id: 101, position: CGPoint(x: 400, y: 150), radius: 20)])
        var surfaces = dockAndGround
        for index in surfaces.indices { surfaces[index].cover = [CGRect(x: 200, y: 90, width: 400, height: 300)] }
        simulation.step(1.0 / 60, surfaces: surfaces)
        XCTAssertTrue(simulation.cover(for: simulation.base(of: try XCTUnwrap(simulation.balls.first))).isEmpty)
        run(simulation, seconds: 2, surfaces: surfaces)
        XCTAssertFalse(simulation.cover(for: simulation.base(of: try XCTUnwrap(simulation.balls.first))).isEmpty)
    }

    func testSnowmanSlidesOutAndBackWithItsWindow() throws {
        let simulation = simulationWithBalls([])
        run(simulation, seconds: 0.1, surfaces: [surface(y: 300)] + dockAndGround)
        simulation.snowmen = [Snowman(id: 1, position: CGPoint(x: 400, y: 300), radius: 24, support: "window")]
        simulation.balls = [Snowball(id: 101, position: CGPoint(x: 500, y: 320), radius: 20, support: "window")]
        // Slides off the left edge and returns, as when switching Spaces.
        for step in Array(0...30) + Array((0...30).reversed()) {
            let offset = CGFloat(step) * -40
            var window = surface(x: (200 + offset)...(600 + offset), y: 300)
            window.isAway = window.end.x <= 0
            simulation.step(1.0 / 60, surfaces: [window] + dockAndGround)
        }
        let snowman = try XCTUnwrap(simulation.snowmen.first), ball = try XCTUnwrap(simulation.balls.first)
        XCTAssertEqual(snowman.support, "window")
        XCTAssertEqual(snowman.position.x, 400, accuracy: 1)
        XCTAssertEqual(ball.support, "window")
        XCTAssertEqual(ball.position.x, 500, accuracy: 1)
    }

    func testClosingAnAwayWindowRemovesOnlyWhatStoodOnIt() {
        let simulation = simulationWithBalls([])
        run(simulation, seconds: 0.1, surfaces: [surface(y: 300)] + dockAndGround)
        simulation.snowmen = [Snowman(id: 1, position: CGPoint(x: 300, y: 300), radius: 24, support: "window")]
        var stacked = Snowball(id: 102, position: CGPoint(x: 500, y: 350), radius: 14)
        stacked.restsOn = 101
        simulation.balls = [
            Snowball(id: 101, position: CGPoint(x: 500, y: 320), radius: 20, support: "window"),
            stacked,
            Snowball(id: 103, position: CGPoint(x: 700, y: 500), radius: 20)
        ]
        var away = surface(y: 300)
        away.isAway = true
        simulation.step(1.0 / 60, surfaces: [away] + dockAndGround)
        XCTAssertEqual(simulation.balls.count, 3)
        simulation.step(1.0 / 60, surfaces: dockAndGround)
        XCTAssertEqual(simulation.balls.map(\.id), [103])
        XCTAssertTrue(simulation.snowmen.isEmpty)
    }

    /// Two windows with settled snow, and nothing more falling from the sky.
    private func snowedIn() -> (simulation: SnowSimulation, windows: [SnowSurface]) {
        let simulation = makeSimulation()
        let windows = [surface("a", x: 100...400, y: 300), surface("b", x: 420...700, y: 250)]
        run(simulation, seconds: 60, surfaces: windows + dockAndGround)
        simulation.isSnowing = false
        run(simulation, seconds: 10, surfaces: windows + dockAndGround)
        return (simulation, windows)
    }

    func testSnowDropsInPlaceWhenAllWindowsLeave() throws {
        let (simulation, windows) = snowedIn()
        simulation.snowmen = [Snowman(id: 1, position: CGPoint(x: 250, y: 300), radius: 24, support: "a")]
        let lying = windows.reduce(0) { $0 + (simulation.piles[$1.id]?.volume ?? 0) }
        simulation.step(1.0 / 60, surfaces: dockAndGround)
        XCTAssertEqual(simulation.slabs.reduce(0) { $0 + $1.pile.volume }, lying, accuracy: lying * 0.05)
        for slab in simulation.slabs {
            XCTAssertEqual(slab.pile.surface.start.y, slab.origin == "a" ? 300 : 250, accuracy: 3)
        }
        run(simulation, seconds: 0.25, surfaces: dockAndGround)
        XCTAssertLessThan(try XCTUnwrap(simulation.snowmen.first).position.y, 285)
        run(simulation, seconds: 2, surfaces: dockAndGround)
        XCTAssertTrue(simulation.slabs.isEmpty)
        // It fell, so the windows come back bare.
        simulation.step(1.0 / 60, surfaces: windows + dockAndGround)
        XCTAssertEqual(simulation.piles["a"]?.volume, 0)
    }

    func testSnowStaysBehindWhenAWindowIsMinimized() throws {
        let (simulation, windows) = snowedIn()
        var sinking = windows[0]
        for step in [4, 9, 13, 8] as [CGFloat] {
            sinking.start.y -= step
            sinking.end.y -= step
            simulation.step(1.0 / 60, surfaces: [sinking, windows[1]] + dockAndGround)
        }
        XCTAssertEqual(try XCTUnwrap(simulation.piles["a"]).volume, 0)
        XCTAssertGreaterThan(try XCTUnwrap(simulation.slabs.map(\.pile.surface.start.y).max()), 290)
        XCTAssertFalse(simulation.slabs.contains { $0.origin == "b" })
    }

    func testSnowStaysOnAWindowDraggedDown() throws {
        let (simulation, windows) = snowedIn()
        var dragged = windows[0]
        simulation.isMouseDown = true
        for frame in 0..<12 {
            // The last steps arrive just after the button is let go.
            if frame == 10 { simulation.isMouseDown = false }
            dragged.start.y -= 14
            dragged.end.y -= 14
            simulation.step(1.0 / 60, surfaces: [dragged, windows[1]] + dockAndGround)
        }
        run(simulation, seconds: 0.5, surfaces: [dragged, windows[1]] + dockAndGround)
        XCTAssertTrue(simulation.slabs.isEmpty)
        XCTAssertGreaterThan(try XCTUnwrap(simulation.piles["a"]).volume, 100)
    }

    func testSlabsLandingOnTopOfEachOtherStopAtTheDock() {
        let simulation = makeSimulation()
        func deep(_ id: String, _ kind: SnowSurface.Kind, y: CGFloat) -> SnowSurface {
            SnowSurface(id: id, kind: kind, start: CGPoint(x: 50, y: y), end: CGPoint(x: 750, y: y), visible: [50...750], maxDepth: 32)
        }
        let dockAndGround = [deep("dock", .dock, y: 60), surface("ground", x: 0...800, y: 0, kind: .ground)]
        let windows = (0..<6).map { deep("w\($0)", .window, y: 260 + CGFloat($0) * 11) }
        run(simulation, seconds: 45, surfaces: windows + dockAndGround)
        simulation.step(1.0 / 60, surfaces: dockAndGround)
        XCTAssertGreaterThan(simulation.slabs.count, 10)
        for _ in 0..<120 {
            simulation.step(1.0 / 60, surfaces: dockAndGround)
            for slab in simulation.slabs { XCTAssertGreaterThanOrEqual(slab.pile.surface.start.y, 60) }
        }
        XCTAssertTrue(simulation.slabs.isEmpty)
    }

    private func walker(on surfaces: [SnowSurface], seconds: Double = 4) throws -> SnowSimulation {
        let simulation = simulationWithBalls([])
        simulation.characters = [SnowCharacter(id: "friend", size: CGSize(width: 60, height: 80))]
        run(simulation, seconds: seconds, surfaces: surfaces)
        XCTAssertNotNil(try XCTUnwrap(simulation.snowmen.first).support)
        return simulation
    }

    func testCharacterFallsFromTheSkyWithoutBreakingAndWalks() throws {
        let simulation = try walker(on: dockAndGround)
        var places: [CGFloat] = []
        for _ in 0..<(60 * 60) {
            simulation.step(1.0 / 60, surfaces: dockAndGround)
            let friend = try XCTUnwrap(simulation.snowmen.first)
            XCTAssertEqual(friend.support, "dock")
            places.append(friend.position.x)
        }
        XCTAssertGreaterThan(try XCTUnwrap(places.max()) - places.min()!, 60)
        for (a, b) in zip(places, places.dropFirst()) { XCTAssertLessThan(abs(a - b), 1.5) }
    }

    func testCharacterTurnsBackBeforeAWindowInFront() throws {
        let simulation = try walker(on: dockAndGround)
        var surfaces = dockAndGround
        let x = try XCTUnwrap(simulation.snowmen.first).position.x
        let free = max(x - 80, 50)...min(x + 80, 750)
        surfaces[0].visible = [free]
        for _ in 0..<(60 * 60) {
            simulation.step(1.0 / 60, surfaces: surfaces)
            XCTAssertTrue(free.contains(try XCTUnwrap(simulation.snowmen.first).position.x))
        }
    }

    func testCharacterComesBackWhenItsWindowClosesOrLeaves() throws {
        let simulation = try walker(on: dockAndGround)
        run(simulation, seconds: 0.1, surfaces: [surface(y: 300)] + dockAndGround)
        simulation.snowmen[0].support = "window"
        simulation.snowmen[0].position = CGPoint(x: 400, y: 300)
        var away = surface(y: 300)
        away.isAway = true
        run(simulation, seconds: 5, surfaces: [away] + dockAndGround)
        XCTAssertEqual(simulation.snowmen.first?.support, "dock")
        simulation.characters = []
        run(simulation, seconds: 0.1, surfaces: dockAndGround)
        XCTAssertTrue(simulation.snowmen.isEmpty)
    }

    /// A white face with a black outline on a white page, off center.
    private func drawing(background: CGColor?) throws -> CGImage {
        let context = try XCTUnwrap(CGContext(
            data: nil, width: 200, height: 160, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        if let background { context.setFillColor(background); context.fill(CGRect(x: 0, y: 0, width: 200, height: 160)) }
        let face = CGRect(x: 60, y: 40, width: 100, height: 80)
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fillEllipse(in: face)
        context.setStrokeColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
        context.setLineWidth(5)
        context.strokeEllipse(in: face)
        return try XCTUnwrap(context.makeImage())
    }

    func testBackgroundIsRemovedButTheSameColorInsideStays() throws {
        for background in [CGColor(red: 1, green: 1, blue: 1, alpha: 1), CGColor(red: 0.6, green: 0.8, blue: 0.9, alpha: 1), nil] {
            let cutout = try XCTUnwrap(CharacterImage.cutout(from: drawing(background: background)))
            XCTAssertEqual(Double(cutout.width), 105, accuracy: 3)
            XCTAssertEqual(Double(cutout.height), 85, accuracy: 3)
            let pixels = try XCTUnwrap(CharacterImage.Pixels(cutout))
            XCTAssertEqual(pixels.alpha(0, 0), 0)
            XCTAssertEqual(pixels.alpha(cutout.width / 2, cutout.height / 2), 255)
        }
    }

    // MARK: - Presents

    private func simulationWithLandedGift() throws -> SnowSimulation {
        let simulation = simulationWithBalls([])
        XCTAssertTrue(simulation.dropGift(at: CGPoint(x: 400, y: 350)))
        run(simulation, seconds: 4, surfaces: dockAndGround)
        XCTAssertEqual(try XCTUnwrap(simulation.gifts.first).support, "dock")
        return simulation
    }

    func testClickingAGiftReleasesOneSnowman() throws {
        let simulation = try simulationWithLandedGift()
        run(simulation, seconds: 5, surfaces: dockAndGround)
        XCTAssertTrue(simulation.snowmen.isEmpty)
        let gift = try XCTUnwrap(simulation.gifts.first)
        let point = CGPoint(x: gift.position.x, y: gift.position.y + 15)
        XCTAssertTrue(simulation.canGrab(at: point))
        for isPressed in [true, false, true, false] {
            simulation.pointer = SnowPointer(position: point, isPressed: isPressed)
            run(simulation, seconds: 0.1, surfaces: dockAndGround)
        }
        simulation.pointer = nil
        run(simulation, seconds: 1.2, surfaces: dockAndGround)
        XCTAssertEqual(simulation.snowmen.count, 1)
        XCTAssertEqual(simulation.snowmen.first?.support, "dock")
        XCTAssertTrue(SnowmanChat.unwrapped.contains(try XCTUnwrap(simulation.snowmen.first?.speech).text))
        run(simulation, seconds: 1.5, surfaces: dockAndGround)
        XCTAssertTrue(simulation.gifts.isEmpty)
        XCTAssertEqual(simulation.snowmen.count, 1)
    }

    func testGiftCannotBeOpenedInTheAirOrBehindAWindow() throws {
        let simulation = simulationWithBalls([])
        simulation.dropGift(at: CGPoint(x: 400, y: 350))
        XCTAssertNil(simulation.gift(at: CGPoint(x: 400, y: 365)))

        let landed = try simulationWithLandedGift()
        let gift = try XCTUnwrap(landed.gifts.first)
        var covered = dockAndGround
        for index in covered.indices { covered[index].cover = [CGRect(x: 300, y: 0, width: 200, height: 300)] }
        run(landed, seconds: 0.1, surfaces: covered)
        XCTAssertNil(landed.gift(at: CGPoint(x: gift.position.x, y: gift.position.y + 15)))
        XCTAssertFalse(landed.dropGift(at: CGPoint(x: 400, y: 250)))
    }

    func testGiftFallsOnWhenItsWindowCloses() throws {
        let simulation = simulationWithBalls([])
        let surfaces = [surface()] + dockAndGround
        run(simulation, seconds: 0.1, surfaces: surfaces)
        simulation.dropGift(at: CGPoint(x: 400, y: 350))
        run(simulation, seconds: 3, surfaces: surfaces)
        XCTAssertEqual(simulation.gifts.first?.support, "window")
        run(simulation, seconds: 2, surfaces: dockAndGround)
        XCTAssertEqual(simulation.gifts.first?.support, "dock")
    }

    func testUnopenedGiftsAreLimited() {
        let simulation = simulationWithBalls([])
        let dropped = (0..<10).filter { _ in simulation.dropGift(at: CGPoint(x: 400, y: 350)) }
        XCTAssertEqual(dropped.count, SnowSimulation.maxGifts)
    }
}

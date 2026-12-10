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
        // The window shelters the part of the Dock beneath it.
        let sheltered = dock.depths.indices.filter { (300...500).contains(dock.x(ofCell: $0)) }.map { dock.depths[$0] }
        let open = dock.depths.indices.filter { (80...160).contains(dock.x(ofCell: $0)) }.map { dock.depths[$0] }
        XCTAssertGreaterThan(open.reduce(0, +) / CGFloat(open.count), sheltered.reduce(0, +) / CGFloat(sheltered.count))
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
        XCTAssertTrue(simulation.particles.contains(where: \.isClump))
        run(simulation, seconds: 3, surfaces: [dock])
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
}

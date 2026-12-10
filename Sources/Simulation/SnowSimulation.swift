import CoreGraphics
import Foundation

/// An edge snow can land on. Coordinates are points with a bottom-left origin.
struct SnowSurface: Equatable {
    enum Kind { case window, dock, icon, ledge, ground }

    let id: String
    let kind: Kind
    var start: CGPoint
    var end: CGPoint
    /// Parts of the edge, in absolute x, that nothing in front covers.
    var visible: [ClosedRange<CGFloat>]
    let maxDepth: CGFloat

    var width: CGFloat { end.x - start.x }

    func baseline(at x: CGFloat) -> CGFloat {
        guard width > 0 else { return start.y }
        return start.y + (end.y - start.y) * (x - start.x) / width
    }

    func isVisible(at x: CGFloat) -> Bool { visible.contains { $0.contains(x) } }
}

/// Snow resting on one surface, stored relative to it so that it travels with the surface.
struct SnowPile {
    static let targetCellWidth: CGFloat = 4

    fileprivate(set) var surface: SnowSurface
    fileprivate(set) var depths: [CGFloat]
    /// Changes whenever `depths` does, so a renderer can skip unchanged piles.
    fileprivate(set) var revision = 0
    fileprivate var previousSurface: SnowSurface
    fileprivate var capacity: [CGFloat]
    fileprivate var overflow: CGFloat = 0
    /// Smoothed, because window positions arrive in uneven steps.
    fileprivate var velocity: CGVector = .zero
    fileprivate var lastSwing: (direction: CGFloat, time: CGFloat)?

    var cellWidth: CGFloat { surface.width / CGFloat(depths.count) }
    var volume: CGFloat { depths.reduce(0, +) * cellWidth }

    fileprivate init(surface: SnowSurface) {
        self.surface = surface
        previousSurface = surface
        let count = Self.cellCount(for: surface)
        depths = Array(repeating: 0, count: count)
        capacity = Self.capacity(for: surface, count: count)
    }

    func x(ofCell index: Int) -> CGFloat { surface.start.x + (CGFloat(index) + 0.5) * cellWidth }

    fileprivate func cell(at x: CGFloat) -> Int {
        min(max(Int((x - surface.start.x) / cellWidth), 0), depths.count - 1)
    }

    fileprivate mutating func follow(_ next: SnowSurface) {
        previousSurface = surface
        surface = next
        let count = Self.cellCount(for: next)
        guard count != depths.count else { return }
        // Keep snow in place on screen when the left edge is the one being dragged.
        let resizedFromLeft = abs(next.end.x - previousSurface.end.x) < 0.5
        let change = count - depths.count
        if change > 0 {
            let empty = [CGFloat](repeating: 0, count: change)
            depths = resizedFromLeft ? empty + depths : depths + empty
        } else {
            depths = Array(resizedFromLeft ? depths.suffix(count) : depths.prefix(count))
        }
        capacity = Self.capacity(for: next, count: count)
        revision += 1
    }

    private static func cellCount(for surface: SnowSurface) -> Int {
        max(1, Int(surface.width / targetCellWidth))
    }

    /// Uneven mounds that taper to nothing at the ends, where snow would roll off.
    private static func capacity(for surface: SnowSurface, count: Int) -> [CGFloat] {
        let seed = CGFloat(surface.id.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) % 997 })
        let cell = surface.width / CGFloat(count)
        return (0..<count).map { index in
            let x = (CGFloat(index) + 0.5) * cell
            let wave = 0.5 * sin(x / 37 + seed) + 0.3 * sin(x / 17 + seed * 2) + 0.2 * sin(x / 71 + seed * 3)
            let mound = surface.maxDepth * (0.81 + 0.19 * wave)
            guard surface.kind != .ground else { return mound }
            let edge = min(min(x, surface.width - x) / (surface.maxDepth * 2.2), 1)
            return mound * sqrt(1 - (1 - edge) * (1 - edge))
        }
    }
}

struct SnowPointer {
    var position: CGPoint
    var isPressed: Bool
}

struct SnowParticle {
    fileprivate(set) var position: CGPoint
    fileprivate(set) var velocity: CGVector
    let radius: CGFloat
    /// Clumps broke off a pile: they accelerate under gravity instead of drifting.
    let isClump: Bool
    fileprivate let phase: CGFloat
    /// Falls nearer the viewer, in front of windows and the cabin, and lands on the Dock or ground.
    fileprivate let isForeground: Bool
    /// The pile it was shaken from, which it falls past instead of landing on again.
    fileprivate let origin: String?
}

/// Snow that falls, lands, piles up, slides and drops. Independent of any UI.
final class SnowSimulation {
    var size: CGSize
    var intensity: CGFloat = 0.72
    var isSnowing = true
    var accumulates = true {
        didSet { if !accumulates { piles.removeAll(); dormant.removeAll(); balls.removeAll() } }
    }

    private(set) var particles: [SnowParticle] = []
    private(set) var piles: [String: SnowPile] = [:]
    private(set) var balls: [Snowball] = []
    var pointer: SnowPointer?

    private var heldBall: Int?
    private var wasPressed = false
    private var nextBallID = 0

    /// Piles of windows that are minimized or on another Space, restored when they return.
    private var dormant: [String: SnowPile] = [:]
    private var time: CGFloat = 0
    private var pendingFlakes: CGFloat = 0
    private var clumpCount = 0
    private var random: SeededGenerator

    private static let gravity: CGFloat = 900
    private static let maxParticles = 1000
    private static let maxClumps = 220
    private static let maxSlopeStep: CGFloat = 2.6
    private static let swingSpeed: CGFloat = 350

    init(size: CGSize, seed: UInt64 = .random(in: 1...UInt64.max)) {
        self.size = size
        random = SeededGenerator(state: seed)
    }

    func step(_ elapsed: TimeInterval, surfaces: [SnowSurface]) {
        let dt = CGFloat(min(max(elapsed, 0), 1.0 / 20.0))
        guard dt > 0 else { return }
        time += dt
        clumpCount = particles.lazy.filter(\.isClump).count
        if accumulates {
            follow(surfaces)
            for id in piles.keys.sorted() { settle(id, dt: dt) }
            updateBalls(dt)
        }
        emit(dt)
        moveParticles(dt)
    }

    /// Knocks snow off around a point, for brushing with the mouse.
    func brush(at point: CGPoint, radius: CGFloat) {
        for id in piles.keys.sorted() {
            guard var pile = piles[id] else { continue }
            var removed: CGFloat = 0
            for index in pile.depths.indices where pile.depths[index] > 0.2 {
                let x = pile.x(ofCell: index)
                guard hypot(x - point.x, pile.surface.baseline(at: x) - point.y) <= radius else { continue }
                removed += pile.depths[index] * pile.cellWidth
                pile.depths[index] = 0
            }
            guard removed > 0 else { continue }
            pile.revision += 1
            piles[id] = pile
            for _ in 0..<min(8, Int(removed / 40) + 1) {
                let x = point.x + value(-radius, radius)
                dropClump(at: CGPoint(x: x, y: point.y - 4), velocity: CGVector(dx: value(-90, 90), dy: value(20, 110)))
            }
        }
    }

    // MARK: - Snowballs

    /// Whether a press here would pick up a ball or start one from settled snow.
    /// Window tops are excluded, since pressing there is how windows are moved and resized.
    func canGrab(at point: CGPoint) -> Bool { ball(at: point) != nil || rollablePile(at: point) != nil }

    private func ball(at point: CGPoint) -> Int? {
        balls.lastIndex { hypot($0.position.x - point.x, $0.position.y - point.y) <= $0.radius + 3 }
    }

    private func rollablePile(at point: CGPoint) -> String? {
        piles.first { _, pile in
            guard pile.surface.kind == .dock || pile.surface.kind == .ground,
                  point.x >= pile.surface.start.x, point.x <= pile.surface.end.x,
                  pile.surface.isVisible(at: point.x) else { return false }
            let depth = pile.depths[pile.cell(at: point.x)]
            let height = point.y - pile.surface.baseline(at: point.x)
            return depth > 2 && height >= -2 && height <= depth + 5
        }?.key
    }

    private func updateBalls(_ dt: CGFloat) {
        let isPressed = pointer?.isPressed ?? false
        if let pointer, isPressed, !wasPressed { grab(at: pointer.position) }
        if !isPressed { heldBall = nil }
        wasPressed = isPressed

        for index in balls.indices {
            var ball = balls[index]
            if ball.id == heldBall, let pointer {
                drag(&ball, to: pointer.position, dt: dt)
            } else if let id = ball.support, let pile = piles[id] {
                ball.position.x += pile.surface.start.x - pile.previousSurface.start.x
                ball.velocity.dx *= exp(-1.5 * dt)
                if abs(ball.velocity.dx) < 4 { ball.velocity.dx = 0 }
                roll(&ball, by: ball.velocity.dx * dt, on: id)
            } else {
                ball.support = nil
                fall(&ball, dt: dt)
            }
            if ball.position.x < ball.radius || ball.position.x > size.width - ball.radius {
                ball.position.x = min(max(ball.position.x, ball.radius), max(ball.radius, size.width - ball.radius))
                ball.velocity.dx *= -0.35
            }
            // Forgotten balls melt away.
            ball.idleTime = ball.id == heldBall || ball.velocity.dx != 0 ? 0 : ball.idleTime + dt
            if ball.idleTime > 180 { ball.radius -= dt * 0.5 }
            balls[index] = ball
        }
        separateBalls()
        balls.removeAll { $0.radius < 3 || $0.position.y < -200 }
    }

    /// Balls on the same surface push each other along instead of overlapping.
    private func separateBalls() {
        for first in balls.indices {
            for second in balls.indices where second > first {
                guard let id = balls[first].support, id == balls[second].support else { continue }
                // How far apart two circles of different size stand when they touch on a flat floor.
                let reach = 2 * (balls[first].radius * balls[second].radius).squareRoot()
                let gap = balls[second].position.x - balls[first].position.x
                let overlap = reach - abs(gap)
                guard overlap > 0 else { continue }
                let direction: CGFloat = gap >= 0 ? 1 : -1
                let firstShare: CGFloat = balls[first].id == heldBall ? 0 : balls[second].id == heldBall ? 1 : 0.5
                let shared = (balls[first].velocity.dx + balls[second].velocity.dx) / 2
                for (index, push) in [(first, -direction * overlap * firstShare), (second, direction * overlap * (1 - firstShare))] {
                    balls[index].position.x += push
                    balls[index].rotation -= push / balls[index].radius
                    if balls[index].id != heldBall { balls[index].velocity.dx = shared }
                }
            }
        }
    }

    private func grab(at point: CGPoint) {
        if let index = ball(at: point) {
            heldBall = balls[index].id
            return
        }
        guard let id = rollablePile(at: point), let pile = piles[id] else { return }
        if balls.count >= 8 { balls.removeFirst() }
        nextBallID += 1
        let radius: CGFloat = 5
        balls.append(Snowball(
            id: nextBallID, position: CGPoint(x: point.x, y: pile.surface.baseline(at: point.x) + radius),
            radius: radius, support: id
        ))
        heldBall = nextBallID
    }

    private func drag(_ ball: inout Snowball, to target: CGPoint, dt: CGFloat) {
        let before = ball.position
        if let id = ball.support, let surface = piles[id]?.surface,
           target.y < surface.baseline(at: ball.position.x) + ball.radius * 2 + 45 {
            let step = min(max(target.x - ball.position.x, -2200 * dt), 2200 * dt)
            roll(&ball, by: step, on: id)
        } else {
            ball.support = nil
            let pull = min(1, dt * 20)
            ball.position.x += (target.x - ball.position.x) * pull
            ball.position.y += (target.y - ball.position.y) * pull
            if let landing = support(for: ball, from: before.y) { rest(&ball, on: landing) }
        }
        let blend = min(1, dt * 14)
        ball.velocity.dx += ((ball.position.x - before.x) / dt - ball.velocity.dx) * blend
        ball.velocity.dy += ((ball.position.y - before.y) / dt - ball.velocity.dy) * blend
        ball.velocity.dx = min(max(ball.velocity.dx, -1400), 1400)
        ball.velocity.dy = min(max(ball.velocity.dy, -1400), 1400)
    }

    /// Turns the ball and packs the snow under it onto it, leaving a track behind.
    private func roll(_ ball: inout Snowball, by distance: CGFloat, on id: String) {
        guard var pile = piles[id] else { return }
        let from = ball.position.x
        ball.position.x += distance
        ball.rotation -= distance / ball.radius
        guard ball.position.x >= pile.surface.start.x, ball.position.x <= pile.surface.end.x else {
            ball.support = nil
            ball.velocity.dy = 0
            return
        }
        if abs(distance) > 0.1, ball.radius < Snowball.maxRadius {
            let reach = max(4, ball.radius * 0.4)
            let first = pile.cell(at: min(from, ball.position.x) - reach)
            let last = pile.cell(at: max(from, ball.position.x) + reach)
            var picked: CGFloat = 0
            for index in first...last where pile.depths[index] > 0.3 {
                let taken = pile.depths[index] * 0.6
                pile.depths[index] -= taken
                picked += taken * pile.cellWidth
            }
            if picked > 0 {
                ball.gain(area: picked * 0.6)
                pile.revision += 1
                piles[id] = pile
            }
        }
        rest(&ball, on: id)
    }

    private func rest(_ ball: inout Snowball, on id: String) {
        guard let pile = piles[id] else { return }
        ball.support = id
        ball.position.y = ballFloor(of: pile, at: ball.position.x) + ball.radius
    }

    /// Balls press partway into the snow.
    private func ballFloor(of pile: SnowPile, at x: CGFloat) -> CGFloat {
        pile.surface.baseline(at: x) + pile.depths[pile.cell(at: x)] * 0.3
    }

    private func fall(_ ball: inout Snowball, dt: CGFloat) {
        let previousY = ball.position.y
        ball.velocity.dy = max(ball.velocity.dy - Self.gravity * 1.6 * dt, -1600)
        ball.position.x += ball.velocity.dx * dt
        ball.position.y += ball.velocity.dy * dt
        ball.rotation -= ball.velocity.dx * dt / ball.radius
        guard let id = support(for: ball, from: previousY) else { return }
        let impact = -ball.velocity.dy
        rest(&ball, on: id)
        guard impact > 260 else { ball.velocity.dy = 0; return }
        for _ in 0..<min(10, Int(impact / 90)) {
            let spot = CGPoint(x: ball.position.x + value(-ball.radius, ball.radius), y: ball.position.y - ball.radius + 5)
            dropClump(at: spot, velocity: CGVector(dx: value(-130, 130), dy: value(60, 190)))
        }
        ball.velocity.dy = impact * 0.18
        ball.support = nil
        ball.position.y += 0.5
    }

    private func support(for ball: Snowball, from previousY: CGFloat) -> String? {
        let x = ball.position.x
        return piles.compactMap { id, pile -> (id: String, floor: CGFloat)? in
            guard x >= pile.surface.start.x, x <= pile.surface.end.x, pile.surface.isVisible(at: x) else { return nil }
            let floor = ballFloor(of: pile, at: x)
            guard ball.position.y - ball.radius <= floor, previousY - ball.radius >= floor - 1 else { return nil }
            return (id, floor)
        }.max { $0.floor < $1.floor }?.id
    }

    // MARK: - Surfaces

    private func follow(_ surfaces: [SnowSurface]) {
        let usable = surfaces.filter { $0.width >= SnowPile.targetCellWidth }
        let ids = Set(usable.map(\.id))
        let lost = piles.keys.filter { !ids.contains($0) }.sorted()
        for id in lost {
            guard let pile = piles.removeValue(forKey: id) else { continue }
            // Several at once means a Space switch, where nothing should visibly fall.
            if lost.count == 1 { collapse(pile) }
            dormant[id] = pile
        }
        if dormant.count > 64 { dormant.removeAll() }

        for surface in usable {
            if piles[surface.id] != nil {
                piles[surface.id]?.follow(surface)
            } else {
                var pile = dormant.removeValue(forKey: surface.id) ?? SnowPile(surface: surface)
                pile.follow(surface)
                pile.previousSurface = surface
                piles[surface.id] = pile
            }
        }
    }

    private func collapse(_ pile: SnowPile) {
        let stride = max(1, pile.depths.count / 40)
        for index in Swift.stride(from: 0, to: pile.depths.count, by: stride) where pile.depths[index] > 1 {
            let x = pile.x(ofCell: index)
            guard pile.surface.isVisible(at: x) else { continue }
            dropClump(at: CGPoint(x: x, y: pile.surface.baseline(at: x)), velocity: CGVector(dx: value(-15, 15), dy: 0))
        }
    }

    private func settle(_ id: String, dt: CGFloat) {
        guard var pile = piles[id] else { return }
        var changed = false

        // Steep steps slump toward the lower side.
        for index in 0..<(pile.depths.count - 1) {
            let difference = pile.depths[index] - pile.depths[index + 1]
            let excess = abs(difference) - Self.maxSlopeStep
            guard excess > 0.01 else { continue }
            let moved = (difference > 0 ? excess : -excess) * 0.25
            pile.depths[index] -= moved
            pile.depths[index + 1] += moved
            changed = true
        }
        for index in pile.depths.indices where pile.depths[index] > pile.capacity[index] + 0.05 {
            pile.depths[index] -= (pile.depths[index] - pile.capacity[index]) * min(1, dt * 3)
            changed = true
        }

        if shake(&pile, id: id, dt: dt) { changed = true }
        if changed { pile.revision += 1 }
        piles[id] = pile
    }

    /// Snow keeps moving when the window under it reverses, so each hard swing throws some off.
    private func shake(_ pile: inout SnowPile, id: String, dt: CGFloat) -> Bool {
        guard pile.surface.kind == .window, abs(pile.surface.width - pile.previousSurface.width) < 0.5 else {
            pile.velocity = .zero
            return false
        }
        let blend = min(1, dt * 24)
        pile.velocity.dx += ((pile.surface.start.x - pile.previousSurface.start.x) / dt - pile.velocity.dx) * blend
        pile.velocity.dy += ((pile.surface.start.y - pile.previousSurface.start.y) / dt - pile.velocity.dy) * blend

        let speed = pile.velocity.dx
        guard abs(speed) > Self.swingSpeed else { return false }
        let direction: CGFloat = speed > 0 ? 1 : -1
        defer { pile.lastSwing = (direction, time) }
        guard let last = pile.lastSwing, last.direction != direction, time - last.time < 0.5 else { return false }

        let share = min(0.5, 0.2 + abs(speed) / 5000)
        var thrown = 0
        let stride = max(1, pile.depths.count / 45)
        for index in pile.depths.indices where pile.depths[index] > 0.3 {
            let lost = pile.depths[index] * min(1, share * value(0.5, 1.5))
            let x = pile.x(ofCell: index)
            let top = pile.surface.baseline(at: x) + pile.depths[index]
            pile.depths[index] -= lost
            guard index % stride == 0, lost > 0.4, pile.surface.isVisible(at: x) else { continue }
            thrown += 1
            // Thrown the way the window was going before it turned.
            let toss = CGVector(dx: last.direction * value(80, 320), dy: value(60, 260))
            dropClump(at: CGPoint(x: x, y: top + 3), velocity: toss, origin: id)
        }
        return thrown > 0
    }

    // MARK: - Particles

    private func emit(_ dt: CGFloat) {
        guard isSnowing else { return }
        // Snowfall swells and eases over minutes, as real weather does.
        let weather = 0.9 + 0.3 * sin(time * 0.045) + 0.2 * sin(time * 0.017 + 2)
        pendingFlakes += (14 + intensity * 56) * weather * size.width / 2000 * dt
        while pendingFlakes >= 1 {
            pendingFlakes -= 1
            guard particles.count < Self.maxParticles else { continue }
            let radius = 1.1 + pow(value(0, 1), 1.6) * 2.3
            particles.append(SnowParticle(
                position: CGPoint(x: value(-30, size.width + 30), y: size.height + radius * 2),
                velocity: CGVector(dx: 0, dy: -terminalSpeed(radius)),
                radius: radius,
                isClump: false,
                phase: value(0, 2 * .pi),
                isForeground: value(0, 1) < 0.45,
                origin: nil
            ))
        }
    }

    private func moveParticles(_ dt: CGFloat) {
        let wind = sin(time * 0.21) * 12 + sin(time * 0.083 + 1) * 9
        let targets = piles.keys.sorted()
        var survivors: [SnowParticle] = []
        survivors.reserveCapacity(particles.count)
        let moving = particles
        particles.removeAll(keepingCapacity: true)

        for var particle in moving {
            let previousY = particle.position.y
            if particle.isClump {
                particle.velocity.dy = max(particle.velocity.dy - Self.gravity * dt, -1100)
            } else {
                particle.velocity.dx = wind + sin(time * 1.3 + particle.phase) * 13
            }
            particle.position.x += particle.velocity.dx * dt
            particle.position.y += particle.velocity.dy * dt

            if let id = landing(of: particle, from: previousY, in: targets) {
                deposit(particle, on: id)
            } else if particle.position.y > -10 {
                survivors.append(particle)
            }
        }
        // `deposit` may have added clumps that slid off an edge.
        particles = survivors + particles
    }

    /// The highest pile whose top the particle crossed, allowing for the surface itself moving.
    private func landing(of particle: SnowParticle, from previousY: CGFloat, in ids: [String]) -> String? {
        guard particle.velocity.dy < 0 else { return nil }
        let x = particle.position.x
        var best: (id: String, top: CGFloat)?
        for id in ids {
            guard id != particle.origin, let pile = piles[id], x >= pile.surface.start.x, x <= pile.surface.end.x else { continue }
            if particle.isForeground, pile.surface.kind != .dock, pile.surface.kind != .ground { continue }
            let depth = pile.depths[pile.cell(at: x)]
            let top = pile.surface.baseline(at: x) + depth
            guard particle.position.y <= top,
                  previousY >= pile.previousSurface.start.y + top - pile.surface.start.y - 0.5,
                  pile.surface.isVisible(at: x) else { continue }
            if top > best?.top ?? -.infinity { best = (id, top) }
        }
        return best?.id
    }

    private func deposit(_ particle: SnowParticle, on id: String) {
        guard var pile = piles[id] else { return }
        let center = pile.cell(at: particle.position.x)
        let area = particle.radius * particle.radius * 3.4
        let weights: [CGFloat] = [0.2, 0.17, 0.12, 0.07, 0.04]
        for offset in -4...4 {
            let index = center + offset
            let amount = area * weights[abs(offset)] / pile.cellWidth
            guard pile.depths.indices.contains(index) else { pile.overflow += amount * pile.cellWidth; continue }
            let room = max(0, 1 - pile.depths[index] / max(pile.capacity[index], 0.01))
            pile.depths[index] += min(amount * min(1, room * 2), max(0, pile.capacity[index] - pile.depths[index]))
            pile.overflow += amount * pile.cellWidth * (1 - min(1, room * 2))
        }
        pile.revision += 1

        // What no longer fits rolls off the nearer end and falls.
        if pile.overflow > 50 {
            pile.overflow = 0
            if pile.surface.kind != .ground {
                let goesLeft = particle.position.x - pile.surface.start.x < pile.surface.width * 0.5
                let edge = goesLeft ? pile.surface.start : pile.surface.end
                if pile.surface.isVisible(at: edge.x) {
                    dropClump(at: CGPoint(x: edge.x + (goesLeft ? -4 : 4), y: edge.y), velocity: CGVector(dx: goesLeft ? -22 : 22, dy: 0))
                }
            }
        }
        piles[id] = pile
    }

    private func dropClump(at position: CGPoint, velocity: CGVector, origin: String? = nil) {
        guard clumpCount < Self.maxClumps else { return }
        clumpCount += 1
        particles.append(SnowParticle(
            position: position, velocity: velocity, radius: value(1.8, 3.8),
            isClump: true, phase: 0, isForeground: false, origin: origin
        ))
    }

    private func terminalSpeed(_ radius: CGFloat) -> CGFloat { 34 + radius * 24 }

    private func value(_ lower: CGFloat, _ upper: CGFloat) -> CGFloat {
        CGFloat.random(in: lower...upper, using: &random)
    }
}

private struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

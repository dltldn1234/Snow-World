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
    /// Windows in front of this surface, front to back. They hide whatever stands on it.
    var cover: [CGRect] = []
    /// On another Space: everything on it waits, out of sight, until it returns.
    var isAway = false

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

    var surface: SnowSurface
    var depths: [CGFloat]
    /// Changes whenever `depths` does, so a renderer can skip unchanged piles.
    var revision = 0
    var previousSurface: SnowSurface
    var capacity: [CGFloat]
    var overflow: CGFloat = 0
    /// Smoothed, because window positions arrive in uneven steps.
    var velocity: CGVector = .zero
    var lastSwing: (direction: CGFloat, time: CGFloat)?
    /// Where the surface last held still, to notice when it drops away.
    var restingY: CGFloat = 0

    var cellWidth: CGFloat { surface.width / CGFloat(depths.count) }
    var volume: CGFloat { depths.reduce(0, +) * cellWidth }

    init(surface: SnowSurface) {
        self.surface = surface
        previousSurface = surface
        restingY = surface.start.y
        let count = Self.cellCount(for: surface)
        depths = Array(repeating: 0, count: count)
        capacity = Self.capacity(for: surface, count: count)
    }

    func x(ofCell index: Int) -> CGFloat { surface.start.x + (CGFloat(index) + 0.5) * cellWidth }

    func cell(at x: CGFloat) -> Int {
        min(max(Int((x - surface.start.x) / cellWidth), 0), depths.count - 1)
    }

    mutating func follow(_ next: SnowSurface) {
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

    /// A nearly level blanket that tapers to nothing at the ends, where snow would roll off.
    private static func capacity(for surface: SnowSurface, count: Int) -> [CGFloat] {
        let seed = CGFloat(surface.id.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) % 997 })
        let cell = surface.width / CGFloat(count)
        return (0..<count).map { index in
            let x = (CGFloat(index) + 0.5) * cell
            let wave = 0.6 * sin(x / 97 + seed) + 0.4 * sin(x / 53 + seed * 2)
            let mound = surface.maxDepth * (0.94 + 0.06 * wave)
            guard surface.kind != .ground else { return mound }
            let edge = min(min(x, surface.width - x) / (surface.maxDepth * 0.7), 1)
            return mound * sqrt(1 - (1 - edge) * (1 - edge))
        }
    }
}

struct SnowPointer {
    var position: CGPoint
    var isPressed: Bool
}

struct SnowParticle {
    var position: CGPoint
    var velocity: CGVector
    let radius: CGFloat
    /// Clumps broke off a pile: they accelerate under gravity instead of drifting.
    let isClump: Bool
    let phase: CGFloat
    /// The pile it was shaken from, which it falls past instead of landing on again.
    let origin: String?
}

/// Snow that falls, lands, piles up, slides and drops. Independent of any UI.
final class SnowSimulation {
    var size: CGSize
    var intensity: CGFloat = 0.72
    var isSnowing = true
    var accumulates = true {
        didSet { if !accumulates { piles.removeAll(); dormant.removeAll(); slabs.removeAll(); balls.removeAll(); snowmen.removeAll(); gifts.removeAll() } }
    }

    private(set) var particles: [SnowParticle] = []
    var piles: [String: SnowPile] = [:]
    var pointer: SnowPointer?
    /// Windows are only shaken by hand. Switching Spaces moves them just as fast.
    var isMouseDown = false

    // Used by the snowball extension.
    var balls: [Snowball] = []
    var snowmen: [Snowman] = []
    var gifts: [Gift] = []
    /// Characters that should be out and about.
    var characters: [SnowCharacter] = []
    var chat = SnowmanChat()
    var heldBall: Int?
    /// Every window on screen, front to back.
    private(set) var windows: [CGRect] = []
    private(set) var away: Set<String> = []
    var heldSnowman: Int?
    /// Time left shaking the screen, after a snowman became a giant.
    var quake: CGFloat = 0
    var grabOffset: CGVector = .zero
    var wasPressed = false
    var nextBodyID = 0

    /// Snow whose window left from under it, still in one piece while it falls.
    var slabs: [SnowSlab] = []
    private var mouseUpTime: CGFloat = 0

    /// Piles of windows on another Space, restored when they return.
    private var dormant: [String: SnowPile] = [:]
    private var time: CGFloat = 0
    private var pendingFlakes: CGFloat = 0
    private var clumpCount = 0
    private var smoothingDelay: CGFloat = 0
    var random: SeededGenerator

    private static let gravity: CGFloat = 900
    private static let maxParticles = 1000
    private static let maxClumps = 320
    private static let maxSlopeStep: CGFloat = 2.6
    private static let swingSpeed: CGFloat = 350

    init(size: CGSize, seed: UInt64 = .random(in: 1...UInt64.max)) {
        self.size = size
        random = SeededGenerator(state: seed)
    }

    /// Whether anything falls or rolls fast enough to look choppy at a low frame rate.
    var hasFastMotion: Bool {
        !slabs.isEmpty || clumpCount > 8
            || balls.contains { $0.velocity.dx != 0 || ($0.support == nil && $0.restsOn == nil) }
            || snowmen.contains { $0.support == nil }
            || gifts.contains { $0.support == nil || $0.opening != nil }
            || isResizingGiant
    }

    func step(_ elapsed: TimeInterval, surfaces: [SnowSurface]) {
        let dt = CGFloat(min(max(elapsed, 0), 1.0 / 20.0))
        guard dt > 0 else { return }
        time += dt
        windows = surfaces.first { $0.kind == .ground }?.cover ?? []
        clumpCount = particles.lazy.filter(\.isClump).count
        mouseUpTime = isMouseDown ? 0 : mouseUpTime + dt
        if accumulates {
            follow(surfaces)
            updateSlabs(dt)
            smoothingDelay -= dt
            let smooths = smoothingDelay <= 0
            if smooths { smoothingDelay = 0.1 }
            for id in piles.keys.sorted() { settle(id, dt: dt, smooths: smooths) }
            updateBodies(dt)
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

    // MARK: - Surfaces

    private func follow(_ surfaces: [SnowSurface]) {
        let usable = surfaces.filter { $0.width >= SnowPile.targetCellWidth && !$0.isAway }
        let ids = Set(usable.map(\.id))
        let nowAway = Set(surfaces.filter(\.isAway).map(\.id))
        // Closed while out of sight: what stood there is gone with it.
        for id in away where !nowAway.contains(id) && !ids.contains(id) { removeBodies(on: id) }
        away = nowAway
        let lost = piles.keys.filter { !ids.contains($0) }.sorted()
        for id in lost {
            guard let pile = piles.removeValue(forKey: id) else { continue }
            if away.contains(id) || (pile.surface.kind != .window && lost.count > 1) {
                dormant[id] = pile
            } else {
                drop(pile)
            }
        }
        if dormant.count > 64 { dormant.removeAll() }

        for surface in usable {
            if piles[surface.id] != nil {
                piles[surface.id]?.follow(surface)
                dropIfFloorFell(surface.id)
            } else {
                var pile = dormant.removeValue(forKey: surface.id) ?? SnowPile(surface: surface)
                moveBodies(on: surface.id, by: surface.start.x - pile.surface.start.x)
                pile.follow(surface)
                pile.previousSurface = surface
                pile.restingY = surface.start.y
                piles[surface.id] = pile
            }
        }
    }

    /// A window that sinks quickly without being dragged is being minimized. Its snow stays behind in the air.
    private func dropIfFloorFell(_ id: String) {
        guard var pile = piles[id], pile.surface.kind == .window else { return }
        let y = pile.surface.start.y
        // A dragged window may still catch up with the pointer just after it is let go.
        if mouseUpTime < 0.05 || abs(y - pile.previousSurface.start.y) < 1 || y > pile.restingY { pile.restingY = y }
        if pile.restingY - y > 12 {
            var left = pile
            left.surface.start.y = pile.restingY
            left.surface.end.y = pile.restingY
            drop(left)
            releaseBodies(from: id)
            pile.depths = Array(repeating: 0, count: pile.depths.count)
            pile.revision += 1
            pile.restingY = y
        }
        piles[id] = pile
    }

    private func settle(_ id: String, dt: CGFloat, smooths: Bool) {
        guard var pile = piles[id] else { return }
        var changed = false

        // Snow must not seep into the part hidden behind another window.
        let shown = pile.depths.indices.map { pile.surface.isVisible(at: pile.x(ofCell: $0)) }

        // Fresh snow evens itself out, a little at a time.
        if smooths, pile.depths.count > 2 {
            let old = pile.depths
            for index in old.indices {
                guard shown[index] else { continue }
                let left = index > 0 && shown[index - 1] ? old[index - 1] : old[index]
                let right = index + 1 < old.count && shown[index + 1] ? old[index + 1] : old[index]
                let shift = ((left + right) / 2 - old[index]) * 0.3
                guard abs(shift) > 0.004 else { continue }
                pile.depths[index] += shift
                changed = true
            }
        }

        // Steep steps slump toward the lower side.
        for index in 0..<(pile.depths.count - 1) where shown[index] && shown[index + 1] {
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
        guard isMouseDown else {
            pile.velocity = .zero
            pile.lastSwing = nil
            return false
        }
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

        tossBodies(from: id, direction: last.direction)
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

            if let landing = landing(of: particle, from: previousY, in: targets) {
                deposit(particle, on: landing.id, sharing: landing.sharing)
            } else if particle.position.y > -10 {
                survivors.append(particle)
            }
        }
        // `deposit` may have added clumps that slid off an edge.
        particles = survivors + particles
    }

    /// The highest pile whose top the particle crossed, allowing for the surface itself moving.
    ///
    /// Windows overlap in depth, not height: a flake above the back one may be falling in front of it.
    /// So each flake picks evenly among the surfaces still below it, and none shelters the others.
    private func landing(of particle: SnowParticle, from previousY: CGFloat, in ids: [String]) -> (id: String, sharing: Int)? {
        guard particle.velocity.dy < 0 else { return nil }
        let x = particle.position.x
        var crossed: (id: String, top: CGFloat)?
        var tops: [CGFloat] = []
        for id in ids {
            guard id != particle.origin, let pile = piles[id],
                  x >= pile.surface.start.x, x <= pile.surface.end.x, pile.surface.isVisible(at: x) else { continue }
            let top = pile.surface.baseline(at: x) + pile.depths[pile.cell(at: x)]
            tops.append(top)
            guard particle.position.y <= top,
                  previousY >= pile.previousSurface.start.y + top - pile.surface.start.y - 0.5 else { continue }
            if top > crossed?.top ?? -.infinity { crossed = (id, top) }
        }
        guard let crossed else { return nil }
        if particle.isClump { return (crossed.id, 1) }
        let remaining = tops.filter { $0 <= crossed.top }.count
        guard value(0, 1) * CGFloat(remaining) <= 1 else { return nil }
        return (crossed.id, tops.count)
    }

    private func deposit(_ particle: SnowParticle, on id: String, sharing: Int) {
        guard var pile = piles[id] else { return }
        let center = pile.cell(at: particle.position.x)
        // Flakes are split between stacked surfaces, so each one counts for more and all fill at the same pace.
        let area = particle.radius * particle.radius * 3.4 * CGFloat(min(sharing, 6))
        let reach = 9
        for offset in -reach...reach {
            let index = center + offset
            let weight = CGFloat(reach + 1 - abs(offset)) / CGFloat((reach + 1) * (reach + 1))
            let amount = area * weight / pile.cellWidth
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

    func dropClump(at position: CGPoint, velocity: CGVector, radius: CGFloat? = nil, origin: String? = nil) {
        guard clumpCount < Self.maxClumps else { return }
        clumpCount += 1
        particles.append(SnowParticle(
            position: position, velocity: velocity, radius: radius ?? value(1.8, 3.8),
            isClump: true, phase: 0, origin: origin
        ))
    }

    private func terminalSpeed(_ radius: CGFloat) -> CGFloat { 34 + radius * 24 }

    func value(_ lower: CGFloat, _ upper: CGFloat) -> CGFloat {
        CGFloat.random(in: lower...upper, using: &random)
    }
}

struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

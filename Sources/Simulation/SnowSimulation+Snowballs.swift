import CoreGraphics
import Foundation

/// Rolling, stacking, throwing and breaking snowballs, and the snowmen they become.
extension SnowSimulation {
    private static let maxBalls = 12
    private static let maxSnowmen = 8
    private static let ballGravity: CGFloat = 1440
    /// Impact speeds that break a ball or a snowman: roughly a 200 point drop.
    private static let breakingSpeed: CGFloat = 760
    private static let maxThrow: CGFloat = 2000

    // MARK: - Picking up

    /// Whether a press here would pick something up or start a ball from settled snow.
    func canGrab(at point: CGPoint) -> Bool {
        gift(at: point) != nil || snowman(at: point) != nil || ball(at: point) != nil || rollablePile(at: point) != nil
    }

    private func snowman(at point: CGPoint) -> Int? {
        snowmen.lastIndex { $0.contains(point) && !isHidden($0.support, at: point) }
    }

    private func ball(at point: CGPoint) -> Int? {
        balls.lastIndex {
            hypot($0.position.x - point.x, $0.position.y - point.y) <= $0.radius + 3 && !isHidden(base(of: $0), at: point)
        }
    }

    /// The surface under a ball, or under the stack it is part of.
    func base(of ball: Snowball) -> String? {
        var current = ball
        for _ in 0..<3 {
            guard let lower = balls.first(where: { $0.id == current.restsOn }) else { break }
            current = lower
        }
        return current.support
    }

    /// Windows in front of something standing on a surface. Things dropped or thrown fall in front of them all.
    func cover(for support: String?) -> [CGRect] {
        guard let support, let surface = piles[support]?.surface else { return [] }
        return surface.cover
    }

    /// Whether a window is in front of this point of something standing on a surface.
    func isHidden(_ support: String?, at point: CGPoint) -> Bool {
        if let support, away.contains(support) { return true }
        return cover(for: support).contains { $0.contains(point) }
    }

    func removeBodies(on id: String) {
        // Found first: looking up a stack reads `balls`, which must not happen while removing from it.
        let removed = Set(balls.filter { base(of: $0) == id && $0.id != heldBall }.map(\.id))
        balls.removeAll { removed.contains($0.id) }
        snowmen.removeAll { $0.support == id && $0.id != heldSnowman }
        gifts.removeAll { $0.support == id }
    }

    /// Keeps things in place on a window that moved while it was out of sight.
    func moveBodies(on id: String, by distance: CGFloat) {
        guard distance != 0 else { return }
        let moved = Set(balls.filter { base(of: $0) == id }.map(\.id))
        for index in balls.indices where moved.contains(balls[index].id) { balls[index].position.x += distance }
        for index in snowmen.indices where snowmen[index].support == id { snowmen[index].position.x += distance }
        for index in gifts.indices where gifts[index].support == id { gifts[index].position.x += distance }
    }

    private func rollablePile(at point: CGPoint) -> String? {
        piles.first { _, pile in
            guard pile.surface.kind != .ledge,
                  point.x >= pile.surface.start.x, point.x <= pile.surface.end.x,
                  pile.surface.isVisible(at: point.x) else { return false }
            let depth = pile.depths[pile.cell(at: point.x)]
            let height = point.y - pile.surface.baseline(at: point.x)
            // Just above a window's edge is where it is resized, so leave that to the window.
            let lowest: CGFloat = pile.surface.kind == .window ? 4 : -4
            return depth > 1 && height >= lowest && height <= max(depth, 6) + 5
        }?.key
    }

    private func grab(at point: CGPoint) {
        if let index = gift(at: point) {
            gifts[index].opening = 0
            return
        }
        if let index = snowman(at: point) {
            if tap(index) { return }
            if snowmen[index].isGiant {
                // Far too heavy to lift.
                snowmen[index].say(snowmen[index].line(for: .heavy, random: &random))
                return
            }
            heldSnowman = snowmen[index].id
            grabOffset = CGVector(dx: snowmen[index].position.x - point.x, dy: snowmen[index].position.y - point.y)
            snowmen[index].support = nil
            if snowmen[index].taps <= 1 { snowmen[index].say(snowmen[index].line(for: .lifted, random: &random)) }
            return
        }
        if let index = ball(at: point) {
            heldBall = balls[index].id
            balls[index].restsOn = nil
            grabOffset = CGVector(dx: balls[index].position.x - point.x, dy: balls[index].position.y - point.y)
            return
        }
        guard let id = rollablePile(at: point), let pile = piles[id] else { return }
        if balls.count >= Self.maxBalls { balls.removeFirst() }
        nextBodyID += 1
        let radius: CGFloat = 5
        balls.append(Snowball(
            id: nextBodyID, position: CGPoint(x: point.x, y: pile.surface.baseline(at: point.x) + radius),
            radius: radius, support: id
        ))
        heldBall = nextBodyID
        grabOffset = .zero
    }

    private func release() {
        if let index = balls.firstIndex(where: { $0.id == heldBall }), balls[index].support == nil,
           hypot(balls[index].velocity.dx, balls[index].velocity.dy) < 450,
           let lower = stackTarget(for: balls[index], tolerance: 1.1) {
            // Let go above another ball: settle onto it rather than just missing.
            balls[index].position.x += (balls[lower].position.x - balls[index].position.x) * 0.8
            balls[index].velocity = .zero
        }
        heldBall = nil
        heldSnowman = nil
    }

    // MARK: - Each step

    func updateBodies(_ dt: CGFloat) {
        let isPressed = pointer?.isPressed ?? false
        if let pointer, isPressed, !wasPressed { grab(at: pointer.position) }
        if !isPressed, wasPressed { release() }
        wasPressed = isPressed

        updateBalls(dt)
        separateBalls()
        bringStacksToLife()
        updateGifts(dt)
        updateCharacters(dt)
        updateGiants(dt)
        updateSnowmen(dt)
        // Only those in plain sight and standing still chat, so nobody seems to talk to thin air.
        let busy = snowmen.filter { $0.id == heldSnowman || $0.support == nil || isHidden($0.support, at: CGPoint(x: $0.position.x, y: $0.position.y + $0.height * 0.85)) }
        chat.update(dt, snowmen: &snowmen, busy: Set(busy.map(\.id)), random: &random)
    }

    private func updateBalls(_ dt: CGFloat) {
        var broken: Set<Int> = []
        for index in balls.indices {
            var ball = balls[index]
            if ball.id != heldBall, let base = base(of: ball), away.contains(base) { continue }
            var impact: CGFloat = 0
            if ball.id == heldBall, let pointer {
                drag(&ball, to: pointer.position, dt: dt)
            } else if let lowerID = ball.restsOn {
                if let lower = balls.first(where: { $0.id == lowerID }), lowerID != heldBall {
                    ball.position.x = lower.position.x + (ball.position.x - lower.position.x) * exp(-8 * dt)
                    ball.position.y = lower.position.y + (lower.radius + ball.radius) * 0.9
                } else {
                    ball.restsOn = nil
                    ball.velocity = .zero
                }
            } else if let id = ball.support, let pile = piles[id] {
                ball.position.x += drift(of: pile)
                ball.velocity.dx *= exp(-1.5 * dt)
                if abs(ball.velocity.dx) < 4 { ball.velocity.dx = 0 }
                roll(&ball, by: ball.velocity.dx * dt, on: id)
            } else {
                ball.support = nil
                impact = fall(&ball, dt: dt)
            }

            // A window may carry its balls off the screen; only those moving by themselves meet the wall.
            let isCarried = ball.id != heldBall && ball.velocity.dx == 0 && base(of: ball) != nil
            if !isCarried, ball.position.x < ball.radius || ball.position.x > size.width - ball.radius {
                impact = max(impact, abs(ball.velocity.dx))
                ball.position.x = min(max(ball.position.x, ball.radius), max(ball.radius, size.width - ball.radius))
                ball.velocity.dx *= -0.35
            }
            // Forgotten balls melt away.
            ball.idleTime = ball.id == heldBall || ball.velocity.dx != 0 ? 0 : ball.idleTime + dt
            if ball.idleTime > 240 { ball.radius -= dt * 0.5 }
            balls[index] = ball
            if impact > Self.breakingSpeed {
                broken.insert(ball.id)
                shatter(at: ball.position, radius: ball.radius, velocity: ball.velocity)
            }
        }
        if let held = heldBall, broken.contains(held) { heldBall = nil }
        balls.removeAll { broken.contains($0.id) || $0.radius < 3 || $0.position.y < -200 }
    }

    /// How far a surface carried what stands on it; resizing moves an edge, not the contents.
    func drift(of pile: SnowPile) -> CGFloat {
        guard abs(pile.surface.width - pile.previousSurface.width) < 0.5 else { return 0 }
        return pile.surface.start.x - pile.previousSurface.start.x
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

    private func drag(_ ball: inout Snowball, to pointer: CGPoint, dt: CGFloat) {
        let before = ball.position
        let target = CGPoint(x: pointer.x + grabOffset.dx, y: pointer.y + grabOffset.dy)
        // Pulling below the edge of a window or icon takes the ball down past it. The Dock and ground are solid.
        let opened = Set(piles.values.map(\.surface).filter {
            $0.kind != .dock && $0.kind != .ground && pointer.y < $0.baseline(at: ball.position.x) - 14
        }.map(\.id))
        if let id = ball.support, let surface = piles[id]?.surface, !opened.contains(id),
           target.y < surface.baseline(at: ball.position.x) + ball.radius + 22 {
            let step = min(max(target.x - ball.position.x, -9000 * dt), 9000 * dt)
            roll(&ball, by: step, on: id)
        } else {
            ball.support = nil
            let pull = 1 - exp(-60 * dt)
            ball.position.x += (target.x - ball.position.x) * pull
            ball.position.y += (target.y - ball.position.y) * pull
            let landing = support(atX: ball.position.x, bottom: ball.position.y - ball.radius, previousBottom: before.y - ball.radius, passing: opened)
            if let landing { rest(&ball, on: landing) }
        }
        ball.velocity = smoothed(ball.velocity, from: before, to: ball.position, dt: dt)
    }

    private func smoothed(_ velocity: CGVector, from: CGPoint, to: CGPoint, dt: CGFloat) -> CGVector {
        let blend = min(1, dt * 14)
        func mix(_ old: CGFloat, _ distance: CGFloat) -> CGFloat {
            min(max(old + (distance / dt - old) * blend, -Self.maxThrow), Self.maxThrow)
        }
        return CGVector(dx: mix(velocity.dx, to.x - from.x), dy: mix(velocity.dy, to.y - from.y))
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
        if abs(distance) > 0.1 {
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
                if ball.radius < biggestBall {
                    ball.gain(area: picked * 0.7, upTo: biggestBall)
                } else if picked > 12 {
                    // As big as the screen allows: it ploughs the snow out of the way instead.
                    let ahead: CGFloat = distance > 0 ? 1 : -1
                    let spot = CGPoint(x: ball.position.x + ahead * ball.radius * 0.7, y: pile.surface.baseline(at: ball.position.x) + 8)
                    dropClump(at: spot, velocity: CGVector(dx: ahead * value(60, 220), dy: value(90, 240)))
                }
                pile.revision += 1
                piles[id] = pile
            }
        }
        rest(&ball, on: id)
    }

    private func rest(_ ball: inout Snowball, on id: String) {
        guard let pile = piles[id] else { return }
        ball.support = id
        ball.passing = nil
        ball.position.y = floor(of: pile, at: ball.position.x) + ball.radius
    }

    /// Heavy things press partway into the snow.
    func floor(of pile: SnowPile, at x: CGFloat) -> CGFloat {
        pile.surface.baseline(at: x) + pile.depths[pile.cell(at: x)] * 0.3
    }

    /// Returns the speed of an impact, or zero while still in the air.
    private func fall(_ ball: inout Snowball, dt: CGFloat) -> CGFloat {
        let previousBottom = ball.position.y - ball.radius
        ball.velocity.dy = max(ball.velocity.dy - Self.ballGravity * dt, -2400)
        ball.position.x += ball.velocity.dx * dt
        ball.position.y += ball.velocity.dy * dt
        ball.rotation -= ball.velocity.dx * dt / ball.radius
        let impact = -ball.velocity.dy

        if impact > 0, let lower = stackTarget(for: ball, tolerance: 0.75),
           ball.position.y - ball.radius <= balls[lower].position.y + balls[lower].radius * 0.8 {
            ball.velocity = .zero
            if impact <= Self.breakingSpeed {
                ball.restsOn = balls[lower].id
                ball.passing = nil
                balls[lower].velocity.dx = 0
            }
            return impact
        }
        guard let id = support(atX: ball.position.x, bottom: ball.position.y - ball.radius, previousBottom: previousBottom, passing: Set([ball.passing].compactMap { $0 })) else { return 0 }
        rest(&ball, on: id)
        guard impact > 260 else { ball.velocity.dy = 0; return impact }
        for _ in 0..<min(8, Int(impact / 90)) {
            let spot = CGPoint(x: ball.position.x + value(-ball.radius, ball.radius), y: ball.position.y - ball.radius + 5)
            dropClump(at: spot, velocity: CGVector(dx: value(-130, 130), dy: value(60, 190)))
        }
        ball.velocity.dy = impact * 0.18
        ball.support = nil
        ball.position.y += 0.5
        return impact
    }

    /// The top of a stack this ball is above and could rest on.
    private func stackTarget(for ball: Snowball, tolerance: CGFloat) -> Int? {
        balls.indices.filter { index in
            let lower = balls[index]
            return lower.id != ball.id && lower.id != heldBall
                && (lower.support != nil || lower.restsOn != nil)
                && !isHidden(base(of: lower), at: lower.position)
                && ball.radius <= lower.radius * 1.5
                && abs(lower.position.x - ball.position.x) < lower.radius * tolerance
                && ball.position.y > lower.position.y + lower.radius * 0.35
                && !balls.contains { $0.restsOn == lower.id }
        }.max { balls[$0].position.y < balls[$1].position.y }
    }

    func support(atX x: CGFloat, bottom: CGFloat, previousBottom: CGFloat, passing: Set<String>) -> String? {
        piles.compactMap { id, pile -> (id: String, floor: CGFloat)? in
            guard !passing.contains(id), x >= pile.surface.start.x, x <= pile.surface.end.x, pile.surface.isVisible(at: x) else { return nil }
            let floor = floor(of: pile, at: x)
            guard bottom <= floor, previousBottom >= floor - 1 else { return nil }
            return (id, floor)
        }.max { $0.floor < $1.floor }?.id
    }

    /// Bursts into loose snow, which lands and settles like any other.
    private func shatter(at position: CGPoint, radius: CGFloat, velocity: CGVector) {
        for _ in 0..<Int(12 + radius * 0.9) {
            let angle = value(0, 2 * .pi)
            let distance = radius * value(0, 0.9)
            let spot = CGPoint(x: position.x + cos(angle) * distance, y: position.y + sin(angle) * distance)
            let burst = value(60, 330)
            dropClump(
                at: spot,
                velocity: CGVector(dx: cos(angle) * burst + velocity.dx * 0.3, dy: abs(sin(angle)) * burst + 40),
                radius: value(2, 3 + radius * 0.09)
            )
        }
    }

    /// A ball any bigger would no longer fit between the floor and the top of the screen.
    var biggestBall: CGFloat { max(10, min(size.width, size.height) / 2) }

    // MARK: - Snowmen

    private func bringStacksToLife() {
        for top in balls {
            guard let middle = balls.first(where: { $0.id == top.restsOn }),
                  let bottom = balls.first(where: { $0.id == middle.restsOn }),
                  let support = bottom.support, let pile = piles[support] else { continue }
            let parts = [top.id, middle.id, bottom.id]
            balls.removeAll { parts.contains($0.id) }
            nextBodyID += 1
            // As big as the balls it was made of, however big or small they were.
            let radius = max(bottom.radius, middle.radius, top.radius)
            var snowman = Snowman(
                id: nextBodyID, position: CGPoint(x: bottom.position.x, y: floor(of: pile, at: bottom.position.x)),
                radius: radius, support: support
            )
            snowman.say(pick(SnowmanChat.births))
            welcome(snowman)
            return
        }
    }

    /// Adds a snowman in a burst of snow. The oldest makes room if there are too many.
    func welcome(_ snowman: Snowman) {
        if snowmen.filter({ $0.character == nil }).count >= Self.maxSnowmen,
           let oldest = snowmen.firstIndex(where: { $0.character == nil && $0.id != heldSnowman && !$0.isGiant }) { snowmen.remove(at: oldest) }
        snowmen.append(snowman)
        chat.snowmanArrived(snowman.id)
        for step in 0..<26 {
            let angle = CGFloat(step) / 26 * 2 * .pi
            let center = CGPoint(x: snowman.position.x, y: snowman.position.y + snowman.height * 0.5)
            dropClump(at: center, velocity: CGVector(dx: cos(angle) * value(140, 260), dy: sin(angle) * 200 + 160), radius: value(1.5, 3))
        }
    }

    private func updateSnowmen(_ dt: CGFloat) {
        var broken: Set<Int> = []
        for index in snowmen.indices {
            var snowman = snowmen[index]
            if snowman.id != heldSnowman, let id = snowman.support, away.contains(id) { continue }
            var impact: CGFloat = 0
            snowman.age += dt
            snowman.cheer = max(0, snowman.cheer - dt)
            let before = snowman.position
            if snowman.id == heldSnowman, let pointer {
                let pull = 1 - exp(-50 * dt)
                snowman.position.x += (pointer.position.x + grabOffset.dx - before.x) * pull
                snowman.position.y = max(0, before.y + (pointer.position.y + grabOffset.dy - before.y) * pull)
                snowman.velocity = smoothed(snowman.velocity, from: before, to: snowman.position, dt: dt)
            } else if let id = snowman.support, let pile = piles[id],
                      snowman.position.x >= pile.surface.start.x - 1, snowman.position.x <= pile.surface.end.x + 1 {
                snowman.position.x += drift(of: pile)
                walk(&snowman, on: pile.surface, dt: dt)
                snowman.position.y = floor(of: pile, at: snowman.position.x)
                snowman.velocity = .zero
            } else {
                snowman.support = nil
                snowman.velocity.dy = max(snowman.velocity.dy - Self.ballGravity * dt, snowman.character == nil ? -2400 : -1000)
                snowman.position.x += snowman.velocity.dx * dt
                snowman.position.y += snowman.velocity.dy * dt
                if let id = support(atX: snowman.position.x, bottom: snowman.position.y, previousBottom: before.y, passing: Set([snowman.passing].compactMap { $0 })), snowman.velocity.dy <= 0 {
                    impact = -snowman.velocity.dy
                    snowman.support = id
                    snowman.passing = nil
                    snowman.velocity = .zero
                    // One that just hopped out of a present is still introducing itself.
                    if impact > 150, snowman.age > 1 { snowman.say(snowman.line(for: .landed, random: &random)) }
                    if snowman.character != nil, impact > 400 { plop(&snowman, on: id) }
                }
            }
            let limit = snowman.radius
            if snowman.support == nil, snowman.position.x < limit || snowman.position.x > size.width - limit {
                impact = max(impact, abs(snowman.velocity.dx))
                snowman.position.x = min(max(snowman.position.x, limit), max(limit, size.width - limit))
                snowman.velocity.dx *= -0.3
            }
            snowmen[index] = snowman
            if impact > Self.breakingSpeed, snowman.character == nil, !snowman.isGiant {
                broken.insert(snowman.id)
                for (height, scale) in [(1.0, 1.0), (2.46, 0.74), (3.56, 0.54)] as [(CGFloat, CGFloat)] {
                    let center = CGPoint(x: snowman.position.x, y: snowman.position.y + snowman.radius * height)
                    shatter(at: center, radius: snowman.radius * scale, velocity: snowman.velocity)
                }
            }
        }
        if let held = heldSnowman, broken.contains(held) { heldSnowman = nil }
        snowmen.removeAll { broken.contains($0.id) || $0.position.y < -400 }
    }

    /// A character lands on its bottom and snow puffs up around it.
    private func plop(_ snowman: inout Snowman, on id: String) {
        snowman.stun = Snowman.stunDuration
        for _ in 0..<14 {
            let side: CGFloat = value(0, 1) < 0.5 ? -1 : 1
            dropClump(
                at: CGPoint(x: snowman.position.x + side * snowman.radius * value(0.3, 1), y: snowman.position.y + 8),
                velocity: CGVector(dx: side * value(40, 190), dy: value(90, 260)), radius: value(1.5, 3.4), origin: nil
            )
        }
    }

    /// Lets whatever stands on a surface fall past it.
    func releaseBodies(from id: String) {
        for index in balls.indices where balls[index].support == id && balls[index].id != heldBall {
            balls[index].support = nil
            balls[index].passing = id
            balls[index].velocity = .zero
        }
        for index in snowmen.indices where snowmen[index].support == id && snowmen[index].id != heldSnowman {
            snowmen[index].support = nil
            snowmen[index].passing = id
            snowmen[index].velocity = .zero
        }
        for index in gifts.indices where gifts[index].support == id {
            gifts[index].support = nil
            gifts[index].passing = id
        }
    }

    /// A hard shake throws off whatever stands on the window, too.
    func tossBodies(from id: String, direction: CGFloat) {
        for index in balls.indices where balls[index].support == id && balls[index].id != heldBall {
            balls[index].support = nil
            balls[index].passing = id
            balls[index].velocity = CGVector(dx: direction * value(120, 380), dy: value(160, 330))
        }
        for index in snowmen.indices where snowmen[index].support == id && !snowmen[index].isGiant {
            snowmen[index].support = nil
            snowmen[index].passing = id
            snowmen[index].velocity = CGVector(dx: direction * value(80, 260), dy: value(200, 340))
            snowmen[index].say(snowmen[index].line(for: .tossed, random: &random))
        }
        for index in gifts.indices where gifts[index].support == id {
            gifts[index].support = nil
            gifts[index].passing = id
            gifts[index].velocity = CGVector(dx: direction * value(80, 260), dy: value(200, 340))
        }
    }

    func pick(_ lines: [String]) -> String { lines.randomElement(using: &random) ?? "" }
}

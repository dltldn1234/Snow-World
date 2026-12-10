import CoreGraphics

/// A present from Santa. It floats down on a parachute and waits to be opened.
struct Gift {
    static let size = CGSize(width: 46, height: 46)
    /// How long it rattles before the lid comes off, and how long the empty box stays after that.
    static let rattle: CGFloat = 0.6
    static let farewell: CGFloat = 1.3

    let id: Int
    /// Bottom center.
    var position: CGPoint
    var velocity: CGVector = .zero
    var support: String?
    var passing: String?
    var age: CGFloat = 0
    /// Folded up on the first landing.
    var hasParachute = true
    var landedTime: CGFloat = 0
    /// Time since it was clicked.
    var opening: CGFloat?

    func contains(_ point: CGPoint) -> Bool {
        abs(point.x - position.x) <= Self.size.width / 2 + 3 && point.y >= position.y - 2 && point.y <= position.y + Self.size.height + 3
    }
}

/// Presents that Santa drops and the snowmen inside them.
extension SnowSimulation {
    static let maxGifts = 6

    /// Drops a present unless it would fall unseen, land nowhere or add to too many unopened ones.
    @discardableResult
    func dropGift(at point: CGPoint) -> Bool {
        let half = Gift.size.width / 2
        let box = CGRect(x: point.x - half, y: point.y, width: half * 2, height: Gift.size.height)
        guard accumulates, gifts.count < Self.maxGifts, point.x > half * 2, point.x < size.width - half * 2,
              !windows.contains(where: { $0.intersects(box) }),
              piles.values.contains(where: {
                  $0.surface.start.x <= point.x - half && $0.surface.end.x >= point.x + half
                      && $0.surface.isVisible(at: point.x) && $0.surface.baseline(at: point.x) < point.y
              }) else { return false }
        nextBodyID += 1
        gifts.append(Gift(id: nextBodyID, position: point))
        return true
    }

    /// The closed present under a point. One still in the air cannot be opened.
    func gift(at point: CGPoint) -> Int? {
        gifts.lastIndex { $0.support != nil && $0.opening == nil && $0.contains(point) && !isHidden($0.support, at: point) }
    }

    /// Windows in front of a present. In the air it stays behind all of them, like Santa.
    func cover(for gift: Gift) -> [CGRect] { gift.support == nil ? windows : cover(for: gift.support) }

    func updateGifts(_ dt: CGFloat) {
        var opened: [Gift] = []
        for index in gifts.indices {
            var gift = gifts[index]
            if let id = gift.support, away.contains(id) { continue }
            gift.age += dt
            if let time = gift.opening {
                gift.opening = time + dt
                if time < Gift.rattle, time + dt >= Gift.rattle { opened.append(gift) }
            }
            if let id = gift.support, let pile = piles[id],
               gift.position.x >= pile.surface.start.x - 1, gift.position.x <= pile.surface.end.x + 1 {
                gift.landedTime += dt
                gift.position.x += drift(of: pile)
                gift.position.y = floor(of: pile, at: gift.position.x)
            } else {
                fall(&gift, dt: dt)
            }
            gifts[index] = gift
        }
        gifts.removeAll { $0.position.y < -200 || ($0.opening ?? 0) > Gift.rattle + Gift.farewell }
        for gift in opened { release(from: gift) }
    }

    private func fall(_ gift: inout Gift, dt: CGFloat) {
        let before = gift.position.y
        gift.support = nil
        if gift.hasParachute {
            gift.velocity = CGVector(dx: 16 * sin(gift.age * 1.8), dy: max(gift.velocity.dy - 400 * dt, -135))
        } else {
            gift.velocity.dy = max(gift.velocity.dy - 1440 * dt, -1200)
        }
        let half = Gift.size.width / 2
        gift.position.x = min(max(gift.position.x + gift.velocity.dx * dt, half), max(half, size.width - half))
        gift.position.y += gift.velocity.dy * dt
        guard gift.velocity.dy <= 0,
              let id = support(atX: gift.position.x, bottom: gift.position.y, previousBottom: before, passing: Set([gift.passing].compactMap { $0 })) else { return }
        for _ in 0..<6 {
            dropClump(
                at: CGPoint(x: gift.position.x + value(-half, half), y: gift.position.y + 6),
                velocity: CGVector(dx: value(-110, 110), dy: value(50, 150)), radius: value(1.5, 3)
            )
        }
        gift.support = id
        gift.passing = nil
        gift.velocity = .zero
        gift.hasParachute = false
        gift.landedTime = 0
    }

    /// A snowman jumps out of the box.
    private func release(from gift: Gift) {
        nextBodyID += 1
        var snowman = Snowman(
            id: nextBodyID, position: CGPoint(x: gift.position.x, y: gift.position.y + 6), radius: value(20, 27),
            velocity: CGVector(dx: 0, dy: 360)
        )
        snowman.say(pick(SnowmanChat.unwrapped))
        welcome(snowman)
    }
}

import CoreGraphics

/// A hidden treat: clicking a snowman or character seven times in quick succession makes it a giant for a while.
extension SnowSimulation {
    static let giantTaps = 7
    static let giantDuration: CGFloat = 30
    static let quakeDuration: CGFloat = 0.6
    private static let tapGap: CGFloat = 0.5

    /// Counts a click on a snowman. Returns whether that made it a giant.
    func tap(_ index: Int) -> Bool {
        let isQuick = snowmen[index].age - snowmen[index].lastTap < Self.tapGap
        snowmen[index].taps = isQuick ? snowmen[index].taps + 1 : 1
        snowmen[index].lastTap = snowmen[index].age
        // One giant at a time is plenty on a desktop.
        guard snowmen[index].taps >= Self.giantTaps, !snowmen.contains(where: \.isGiant) else { return false }
        snowmen[index].taps = 0
        snowmen[index].base = snowmen[index].radius
        snowmen[index].giantTime = Self.giantDuration
        snowmen[index].say(snowmen[index].line(for: .grown, random: &random))
        quake = Self.quakeDuration
        let giant = snowmen[index]
        for step in 0..<34 {
            let side: CGFloat = step % 2 == 0 ? -1 : 1
            dropClump(
                at: CGPoint(x: giant.position.x + side * giant.radius * value(0.2, 1.2), y: giant.position.y + 6),
                velocity: CGVector(dx: side * value(60, 320), dy: value(160, 420)), radius: value(1.5, 3.6), origin: nil
            )
        }
        var amazed = 0
        for other in snowmen.indices where other != index && amazed < 2 && snowmen[other].support != nil {
            snowmen[other].say(snowmen[other].line(for: .amazed, random: &random))
            snowmen[other].facing = snowmen[other].position.x < giant.position.x ? 1 : -1
            amazed += 1
        }
        return true
    }

    /// Grows a new giant, and shrinks it back once its time is up.
    func updateGiants(_ dt: CGFloat) {
        quake = max(0, quake - dt)
        for index in snowmen.indices {
            guard let base = snowmen[index].base else { continue }
            var snowman = snowmen[index]
            let wasGiant = snowman.giantTime > 0
            snowman.giantTime = max(0, snowman.giantTime - dt)
            if wasGiant, snowman.giantTime == 0 { snowman.say(snowman.line(for: .shrunk, random: &random)) }
            let goal = snowman.giantTime > 0 ? base * giantScale(of: snowman, base: base) : base
            snowman.radius += (goal - snowman.radius) * (1 - exp(-(snowman.giantTime > 0 ? 2.5 : 1) * dt))
            if snowman.giantTime == 0, abs(snowman.radius - base) < 0.2 {
                snowman.radius = base
                snowman.base = nil
            }
            snowmen[index] = snowman
        }
    }

    /// A third of the screen high: big enough to surprise, small enough to leave room for work.
    func giantScale(of snowman: Snowman, base: CGFloat) -> CGFloat {
        let height = snowman.character?.size.height ?? base * 4.1
        return min(max(size.height / 3 / height, 2), 12)
    }

    /// Still growing or shrinking, which looks best at full frame rate.
    var isResizingGiant: Bool {
        quake > 0 || snowmen.contains { $0.isGiant && ($0.giantTime == 0 || $0.giantTime > Self.giantDuration - 2) }
    }
}

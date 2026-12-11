import CoreGraphics

/// A picture the user added, as the simulation sees it.
struct SnowCharacter: Equatable {
    let id: String
    var size: CGSize
    var name = ""
    var tone = CharacterTone.basic
    /// Written by the user. If there are any, it says nothing else.
    var lines: [String] = []
}

/// Characters share everything with snowmen except that they walk about and never break.
extension SnowSimulation {
    private static let walkingSpeed: CGFloat = 34
    /// How long a character stays with a window that went to another Space before it comes back by itself.
    private static let patience: CGFloat = 1.5

    /// Adds newly chosen characters, which drop in from the sky, and drops those no longer wanted.
    func updateCharacters(_ dt: CGFloat) {
        snowmen.removeAll { snowman in
            guard let id = snowman.character?.id else { return false }
            return !characters.contains { $0.id == id }
        }
        for (order, character) in characters.enumerated() {
            guard let index = snowmen.firstIndex(where: { $0.character?.id == character.id }) else {
                nextBodyID += 1
                var new = Snowman(id: nextBodyID, position: entrance(order), radius: character.size.width / 2)
                new.character = character
                new.say(new.line(for: .arrival, random: &random))
                snowmen.append(new)
                continue
            }
            if snowmen[index].character != character {
                snowmen[index].character = character
                if let base = snowmen[index].base {
                    snowmen[index].radius *= character.size.width / 2 / base
                    snowmen[index].base = character.size.width / 2
                } else {
                    snowmen[index].radius = character.size.width / 2
                }
            }
            snowmen[index].stun = max(0, snowmen[index].stun - dt)
            guard let support = snowmen[index].support, away.contains(support), snowmen[index].id != heldSnowman else {
                snowmen[index].awayTime = 0
                continue
            }
            snowmen[index].awayTime += dt
            if snowmen[index].awayTime > Self.patience {
                snowmen[index].support = nil
                snowmen[index].velocity = .zero
                snowmen[index].position = entrance(order)
            }
        }
    }

    private func entrance(_ order: Int) -> CGPoint {
        CGPoint(x: size.width * value(0.12, 0.88), y: size.height + 20 + CGFloat(order) * 160)
    }

    /// Strolls along a surface, resting now and then and turning back where it ends or a window covers it.
    func walk(_ snowman: inout Snowman, on surface: SnowSurface, dt: CGFloat) {
        guard snowman.character != nil else { return }
        guard snowman.speech == nil, !snowman.isListening, snowman.cheer <= 0, snowman.stun <= 0 else {
            snowman.pace = 0
            snowman.moodTime = min(snowman.moodTime, 1)
            return
        }
        snowman.moodTime -= dt
        if snowman.moodTime <= 0 {
            let rests = snowman.pace != 0
            snowman.pace = rests ? 0 : (value(0, 1) < 0.5 ? -1 : 1) * value(0.7, 1.2)
            snowman.moodTime = rests ? value(2, 6) : value(3, 9)
        }
        guard snowman.pace != 0 else { return }
        func canStand(_ x: CGFloat) -> Bool {
            let margin = min(snowman.radius * 0.7, surface.width / 2)
            return x >= surface.start.x + margin && x <= surface.end.x - margin && surface.isVisible(at: x)
        }
        let next = snowman.position.x + snowman.pace * Self.walkingSpeed * dt
        let ahead = next + (snowman.pace > 0 ? 1 : -1) * snowman.radius * 0.5
        if canStand(next), surface.isVisible(at: ahead) || !surface.isVisible(at: snowman.position.x) {
            snowman.position.x = next
            snowman.facing = snowman.pace > 0 ? 1 : -1
        } else if canStand(snowman.position.x - snowman.pace * 4) {
            snowman.pace = -snowman.pace
        } else {
            // Too narrow to walk on, or dropped right at the edge: edge back toward the middle.
            let middle = (surface.start.x + surface.end.x) / 2
            let distance = middle - snowman.position.x
            if abs(distance) > 2 { snowman.position.x += (distance > 0 ? 1 : -1) * Self.walkingSpeed * 0.5 * dt } else { snowman.pace = 0 }
        }
    }
}

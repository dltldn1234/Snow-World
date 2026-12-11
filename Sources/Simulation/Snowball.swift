import CoreGraphics

/// A ball rolled out of settled snow. It grows by picking up what it rolls over.
struct Snowball {
    let id: Int
    var position: CGPoint
    var radius: CGFloat
    var velocity: CGVector = .zero
    var rotation: CGFloat = 0
    /// The surface it rests on, or nil while it falls, is carried or sits on another ball.
    var support: String?
    /// The ball it is stacked on.
    var restsOn: Int?
    /// A surface it was thrown from, which it falls past.
    var passing: String?
    var idleTime: CGFloat = 0

    /// No size of its own to stop at: only the screen it has to fit on.
    mutating func gain(area: CGFloat, upTo limit: CGFloat) {
        radius = min(max(radius, limit), ((radius * radius * .pi + area) / .pi).squareRoot())
    }
}

/// Three stacked balls come to life. Also stands in for characters the user added.
struct Snowman {
    let id: Int
    /// Bottom center.
    var position: CGPoint
    /// Radius of the lowest ball; everything else is proportional to it. Half the width of a character.
    var radius: CGFloat
    var velocity: CGVector = .zero
    var support: String?
    var passing: String?
    var age: CGFloat = 0
    /// -1 looks left, 1 looks right.
    var facing: CGFloat = 0
    var speech: Speech?
    private(set) var lastLine: String?
    /// Someone is talking to it.
    var isListening = false
    /// Time left hopping for joy after a chat.
    var cheer: CGFloat = 0
    static let cheerDuration: CGFloat = 1.8

    struct Speech: Equatable {
        let text: String
        var remaining: CGFloat
    }

    var character: SnowCharacter?
    /// Walking speed and direction of a character; zero while it rests.
    var pace: CGFloat = 0
    /// Time until it changes its mind about walking.
    var moodTime: CGFloat = 1
    /// Time left sitting in the snow after a hard landing.
    var stun: CGFloat = 0
    static let stunDuration: CGFloat = 1.1
    var awayTime: CGFloat = 0
    /// Its own radius while it is a giant or shrinks back; `radius` is then the size it has grown to.
    var base: CGFloat?
    /// Time left as a giant.
    var giantTime: CGFloat = 0
    /// Quick clicks in a row, and its age at the last one.
    var taps = 0
    var lastTap: CGFloat = -1

    var isGiant: Bool { base != nil }
    /// How much bigger than its own size it is now.
    var scale: CGFloat { base.map { radius / $0 } ?? 1 }
    var height: CGFloat { character.map { $0.size.height * scale } ?? radius * 4.1 }

    func contains(_ point: CGPoint) -> Bool {
        abs(point.x - position.x) <= radius && point.y >= position.y - 2 && point.y <= position.y + height
    }

    mutating func say(_ text: String) {
        lastLine = text
        speech = Speech(text: text, remaining: 1.8 + CGFloat(text.count) * 0.09)
    }
}

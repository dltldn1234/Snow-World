import CoreGraphics

/// A ball rolled out of settled snow. It grows by picking up what it rolls over.
struct Snowball {
    static let maxRadius: CGFloat = 44

    let id: Int
    var position: CGPoint
    var radius: CGFloat
    var velocity: CGVector = .zero
    var rotation: CGFloat = 0
    /// The surface it rests on, or nil while it falls or is carried.
    var support: String?
    var idleTime: CGFloat = 0

    mutating func gain(area: CGFloat) {
        radius = min(Self.maxRadius, ((radius * radius * .pi + area) / .pi).squareRoot())
    }
}

import QuartzCore

/// Holds something drawn in the view's coordinates and cuts away what windows in front of it cover.
@MainActor
final class ClippedLayer {
    let layer = CALayer()
    private let shape = CAShapeLayer()

    func update(box: CGRect, behind covers: [CGRect]) {
        // Children keep using the parent's coordinates.
        layer.bounds = box
        layer.position = CGPoint(x: box.midX, y: box.midY)
        let hits = covers.filter { $0.intersects(box) }
        guard !hits.isEmpty else {
            if layer.mask != nil { layer.mask = nil }
            return
        }
        shape.path = CGPath.visible(in: box, behind: hits)
        if layer.mask == nil { layer.mask = shape }
    }
}

extension CGPath {
    /// What is left of a rectangle behind windows with rounded corners.
    static func visible(in box: CGRect, behind covers: [CGRect]) -> CGPath {
        covers.reduce(CGPath(rect: box, transform: nil)) { rest, cover in
            let corner = min(10, cover.width / 2, cover.height / 2)
            return rest.subtracting(CGPath(roundedRect: cover, cornerWidth: corner, cornerHeight: corner, transform: nil))
        }
    }
}

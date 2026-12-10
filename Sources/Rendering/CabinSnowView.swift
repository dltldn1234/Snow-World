import SwiftUI

/// Snow inside the preview window, landing on the cabin in the WinterNight image.
struct CabinSnowView: View {
    @ObservedObject var settings: SnowSettings
    @State private var simulation = SnowSimulation(size: CGSize(width: 1280, height: 720))

    /// Left end, right end and depth, normalized to the image with a top-left origin.
    private static let ledges: [(name: String, start: CGPoint, end: CGPoint, depth: CGFloat)] = [
        ("chimney", CGPoint(x: 0.163, y: 0.449), CGPoint(x: 0.202, y: 0.449), 6),
        ("back-roof", CGPoint(x: 0.128, y: 0.514), CGPoint(x: 0.163, y: 0.509), 5),
        ("ridge", CGPoint(x: 0.202, y: 0.498), CGPoint(x: 0.266, y: 0.479), 7),
        ("gable", CGPoint(x: 0.272, y: 0.481), CGPoint(x: 0.331, y: 0.631), 5),
        ("porch", CGPoint(x: 0.198, y: 0.613), CGPoint(x: 0.334, y: 0.636), 7),
        ("left-railing", CGPoint(x: 0.186, y: 0.748), CGPoint(x: 0.229, y: 0.748), 4),
        ("right-railing", CGPoint(x: 0.316, y: 0.752), CGPoint(x: 0.357, y: 0.753), 4),
    ]

    var body: some View {
        GeometryReader { geometry in
            let surfaces = Self.surfaces(in: geometry.size)
            SnowLayer(simulation: simulation, settings: settings, surfaces: { surfaces })
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 3).onChanged { value in
                    simulation.brush(at: CGPoint(x: value.location.x, y: geometry.size.height - value.location.y), radius: 34)
                })
        }
        .accessibilityHidden(true)
    }

    private static func surfaces(in size: CGSize) -> [SnowSurface] {
        let ground = SnowSurface(
            id: "ground", kind: .ground, start: .zero, end: CGPoint(x: size.width, y: 0),
            visible: [0...max(size.width, 0)], maxDepth: 34
        )
        return [ground] + ledges.map { ledge in
            let start = scenePoint(ledge.start, in: size)
            let end = scenePoint(ledge.end, in: size)
            return SnowSurface(id: ledge.name, kind: .ledge, start: start, end: end, visible: [start.x...end.x], maxDepth: ledge.depth)
        }
    }

    /// Matches the background's `scaledToFill` crop, flipped to a bottom-left origin.
    private static func scenePoint(_ point: CGPoint, in size: CGSize) -> CGPoint {
        let image = CGSize(width: 3840, height: 2160)
        let scale = max(size.width / image.width, size.height / image.height)
        return CGPoint(
            x: size.width * 0.5 + (point.x - 0.5) * image.width * scale,
            y: size.height * 0.5 - (point.y - 0.5) * image.height * scale
        )
    }
}

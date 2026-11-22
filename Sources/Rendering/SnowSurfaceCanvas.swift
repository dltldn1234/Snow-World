import SwiftUI

struct SnowSurfaceCanvas: View {
    let isEnabled: Bool
    let intensity: Double
    @State private var startedAt = Date()
    @State private var brushPoint: CGPoint?
    @State private var brushRadius: CGFloat = 52
    @State private var clearedAt: Date?

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                TimelineView(.animation(minimumInterval: 1.0 / 24.0, paused: !isEnabled)) { timeline in
                    Canvas { context, size in
                        let elapsed = max(0, timeline.date.timeIntervalSince(startedAt))
                        let reveal = min(elapsed / 40, 1)
                        let white = Color(red: 0.92, green: 0.97, blue: 1)
                        let shadow = Color(red: 0.68, green: 0.83, blue: 0.94)

                        // Accumulation follows fixed ledges and roof lines in this illustrated scene.
                        let ledges: [(CGPoint, CGPoint, CGFloat)] = [
                            (CGPoint(x: 0.055, y: 0.605), CGPoint(x: 0.355, y: 0.605), 8),
                            (CGPoint(x: 0.07, y: 0.405), CGPoint(x: 0.33, y: 0.405), 7),
                            (CGPoint(x: 0.40, y: 0.35), CGPoint(x: 0.565, y: 0.22), 10),
                            (CGPoint(x: 0.565, y: 0.22), CGPoint(x: 0.74, y: 0.35), 10),
                            (CGPoint(x: 0.81, y: 0.50), CGPoint(x: 0.97, y: 0.50), 6),
                        ]
                        for (index, ledge) in ledges.enumerated() {
                            let x1 = ledge.0.x * size.width
                            let y1 = ledge.0.y * size.height
                            let x2 = ledge.1.x * size.width
                            let y2 = ledge.1.y * size.height
                            let dx = x2 - x1
                            let dy = y2 - y1
                            let length = hypot(dx, dy)
                            let progress = min(max((reveal - Double(index) * 0.1) / 0.8, 0), 1)
                            let line = Path { path in
                                path.move(to: CGPoint(x: x1, y: y1 - ledge.2 * progress))
                                path.addLine(to: CGPoint(x: x2, y: y2 - ledge.2 * progress))
                            }
                            context.stroke(line, with: .color(shadow.opacity(0.52)), lineWidth: 4 + ledge.2 * progress)
                            context.stroke(line, with: .color(white.opacity(0.92)), lineWidth: 2 + ledge.2 * progress)

                            // Small clumps migrate toward the lower end of a sloped surface, mimicking gravity.
                            let clumpCount = Int(length / 34)
                            for clump in 0..<clumpCount {
                                let seed = Double(clump) * 1.71 + Double(index) * 3.17
                                let fraction = (Double(clump) + 0.5 + sin(elapsed * 0.4 + seed) * 0.04).truncatingRemainder(dividingBy: 1)
                                let gravityShift = dy > 0 ? min(elapsed / 60, 0.08) : 0
                                let t = min(0.99, max(0.01, fraction * (1 - gravityShift) + gravityShift))
                                let center = CGPoint(x: x1 + dx * t, y: y1 + dy * t - ledge.2 * progress - 3)
                                let radius = CGFloat(2.2 + (seed.truncatingRemainder(dividingBy: 2))) * progress
                                if let brushPoint, hypot(center.x - brushPoint.x, center.y - brushPoint.y) < brushRadius {
                                    continue
                                }
                                context.fill(Path(ellipseIn: CGRect(x: center.x-radius, y: center.y-radius, width: radius*2, height: radius*2)), with: .color(white.opacity(0.95)))
                            }
                        }

                        // Gathered snow at the bottom of the scene.
                        if isEnabled {
                            let baseHeight = size.height * CGFloat(0.025 + intensity * 0.025 + reveal * 0.045)
                            var drift = Path()
                            drift.move(to: CGPoint(x: 0, y: size.height))
                            let steps = max(1, Int(size.width / 14))
                            for step in 0...steps {
                                let x = CGFloat(step) / CGFloat(steps) * size.width
                                let wave = sin(Double(step) * 0.27) * 0.006 + sin(Double(step) * 0.071 + 1.4) * 0.009
                                let y = size.height - baseHeight * CGFloat(1 + wave)
                                drift.addLine(to: CGPoint(x: x, y: y))
                            }
                            drift.addLine(to: CGPoint(x: size.width, y: size.height))
                            drift.closeSubpath()
                            context.fill(drift, with: .linearGradient(Gradient(colors: [white.opacity(0.85), .white]), startPoint: CGPoint(x: 0, y: size.height - baseHeight), endPoint: CGPoint(x: 0, y: size.height)))
                        }
                    }
                    .allowsHitTesting(false)
                }

                if let brushPoint {
                    Circle()
                        .stroke(.white.opacity(0.78), lineWidth: 1.5)
                        .background(Circle().fill(.white.opacity(0.08)))
                        .frame(width: brushRadius * 2, height: brushRadius * 2)
                        .position(brushPoint)
                        .allowsHitTesting(false)
                }

                if let clearedAt, Date().timeIntervalSince(clearedAt) < 2.2 {
                    Text("눈을 쓸어냈어요")
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(.black.opacity(0.38), in: Capsule())
                        .frame(maxHeight: .infinity, alignment: .bottom)
                        .padding(.bottom, 90)
                        .transition(.opacity)
                        .allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { value in brushPoint = value.location }
                .onEnded { _ in
                    brushPoint = nil
                    withAnimation(.easeInOut(duration: 0.18)) { clearedAt = Date() }
                })
            .onAppear { brushRadius = min(geometry.size.width, geometry.size.height) * 0.045 }
        }
        .accessibilityHidden(true)
    }
}

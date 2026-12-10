import SwiftUI

private struct SnowLedge {
    let start: CGPoint
    let end: CGPoint
    let thickness: CGFloat
}

struct SnowSurfaceCanvas: View {
    let isEnabled: Bool
    let intensity: Double

    @State private var startedAt = Date()
    @State private var brushPoint: CGPoint?
    @State private var brushRadius: CGFloat = 52
    @State private var clearedCells: Set<Int> = []

    private let ledges: [SnowLedge] = [
        SnowLedge(start: CGPoint(x: 0.055, y: 0.605), end: CGPoint(x: 0.355, y: 0.605), thickness: 8),
        SnowLedge(start: CGPoint(x: 0.07, y: 0.405), end: CGPoint(x: 0.33, y: 0.405), thickness: 7),
        SnowLedge(start: CGPoint(x: 0.40, y: 0.35), end: CGPoint(x: 0.565, y: 0.22), thickness: 10),
        SnowLedge(start: CGPoint(x: 0.565, y: 0.22), end: CGPoint(x: 0.74, y: 0.35), thickness: 10),
        SnowLedge(start: CGPoint(x: 0.81, y: 0.50), end: CGPoint(x: 0.97, y: 0.50), thickness: 6),
    ]

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                TimelineView(.animation(minimumInterval: 1.0 / 24.0, paused: !isEnabled)) { timeline in
                    Canvas { context, size in
                        let elapsed = max(0, timeline.date.timeIntervalSince(startedAt))
                        let growth = min(elapsed / 210, 1)
                        let snow = Color(red: 0.93, green: 0.975, blue: 1)
                        let blueShade = Color(red: 0.69, green: 0.83, blue: 0.94)

                        for (ledgeIndex, ledge) in ledges.enumerated() {
                            let x1 = ledge.start.x * size.width
                            let y1 = ledge.start.y * size.height
                            let x2 = ledge.end.x * size.width
                            let y2 = ledge.end.y * size.height
                            let dx = x2 - x1
                            let dy = y2 - y1
                            let length = hypot(dx, dy)
                            let progress = min(max((growth - Double(ledgeIndex) * 0.08) / 0.72, 0), 1)
                            let samples = max(16, Int(length / 8))

                            for sample in 0..<samples {
                                let t0 = CGFloat(sample) / CGFloat(samples)
                                let t1 = CGFloat(sample + 1) / CGFloat(samples)
                                let tm = (t0 + t1) * 0.5
                                let centerX = x1 + dx * tm
                                let centerY = y1 + dy * tm - ledge.thickness * progress
                                let cellID = ledgeIndex * 10_000 + sample
                                guard !clearedCells.contains(cellID), progress > 0 else { continue }

                                var segment = Path()
                                segment.move(to: CGPoint(x: x1 + dx * t0, y: y1 + dy * t0 - ledge.thickness * progress))
                                segment.addLine(to: CGPoint(x: x1 + dx * t1, y: y1 + dy * t1 - ledge.thickness * progress))
                                context.stroke(segment, with: .color(blueShade.opacity(0.58)), lineWidth: 3 + ledge.thickness * progress)
                                context.stroke(segment, with: .color(snow.opacity(0.96)), lineWidth: 1.5 + ledge.thickness * progress)

                                // Snow clumps creep down the sloped roofs under gravity.
                                let gravity = dy > 0 ? min(elapsed / 35, 0.13) : min(elapsed / 120, 0.035)
                                let oscillation = sin(elapsed * 0.65 + Double(sample) * 0.37) * 0.008
                                let slide = min(0.16, gravity + abs(oscillation))
                                let cx = centerX + (dx >= 0 ? 1 : -1) * slide * 9
                                let cy = centerY + (dy > 0 ? 1 : -1) * slide * 5
                                let radius = CGFloat(1.2 + Double(sample % 3)) * progress
                                context.fill(
                                    Path(ellipseIn: CGRect(x: cx-radius, y: cy-radius, width: radius*2, height: radius*2)),
                                    with: .color(snow.opacity(0.9))
                                )
                            }
                        }

                        if isEnabled {
                            let driftHeight = size.height * CGFloat(0.035 + intensity * 0.018 + growth * 0.045)
                            var drift = Path()
                            drift.move(to: CGPoint(x: 0, y: size.height))
                            let steps = max(1, Int(size.width / 14))
                            for step in 0...steps {
                                let x = CGFloat(step) / CGFloat(steps) * size.width
                                let wave = sin(Double(step) * 0.27) * 0.006 + sin(Double(step) * 0.071 + 1.4) * 0.009
                                drift.addLine(to: CGPoint(x: x, y: size.height - driftHeight * CGFloat(1 + wave)))
                            }
                            drift.addLine(to: CGPoint(x: size.width, y: size.height))
                            drift.closeSubpath()
                            context.fill(
                                drift,
                                with: .linearGradient(
                                    Gradient(colors: [snow.opacity(0.78), .white]),
                                    startPoint: CGPoint(x: 0, y: size.height - driftHeight),
                                    endPoint: CGPoint(x: 0, y: size.height)
                                )
                            )
                        }
                    }
                    .allowsHitTesting(false)
                }

                if let brushPoint {
                    Circle()
                        .stroke(.white.opacity(0.82), lineWidth: 1.5)
                        .background(Circle().fill(.white.opacity(0.08)))
                        .frame(width: brushRadius * 2, height: brushRadius * 2)
                        .position(brushPoint)
                        .allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 3)
                    .onChanged { value in
                        brushPoint = value.location
                        clearSnow(around: value.location, size: geometry.size, persist: false)
                    }
                    .onEnded { value in
                        clearSnow(around: value.location, size: geometry.size, persist: true)
                        brushPoint = nil
                    }
            )
            .onAppear {
                brushRadius = min(geometry.size.width, geometry.size.height) * 0.045
                clearedCells = Set(UserDefaults.standard.array(forKey: "snow.clearedCells") as? [Int] ?? [])
            }
        }
        .accessibilityHidden(true)
    }

    private func clearSnow(around point: CGPoint, size: CGSize, persist: Bool) {
        for (ledgeIndex, ledge) in ledges.enumerated() {
            let start = CGPoint(x: ledge.start.x * size.width, y: ledge.start.y * size.height)
            let end = CGPoint(x: ledge.end.x * size.width, y: ledge.end.y * size.height)
            let dx = end.x - start.x
            let dy = end.y - start.y
            let length = hypot(dx, dy)
            let samples = max(16, Int(length / 8))
            for sample in 0..<samples {
                let t = (CGFloat(sample) + 0.5) / CGFloat(samples)
                let center = CGPoint(x: start.x + dx*t, y: start.y + dy*t - ledge.thickness)
                if hypot(center.x - point.x, center.y - point.y) <= brushRadius {
                    clearedCells.insert(ledgeIndex * 10_000 + sample)
                }
            }
        }
        if persist { UserDefaults.standard.set(Array(clearedCells), forKey: "snow.clearedCells") }
    }
}

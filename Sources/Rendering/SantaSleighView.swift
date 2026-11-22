import SwiftUI

struct SantaSleighView: View {
    let isEnabled: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !isEnabled)) { timeline in
            GeometryReader { geometry in
                let cycle = timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 42)
                let active = cycle < 13
                let progress = min(max(cycle / 13, 0), 1)
                let x = CGFloat(-0.28 + progress * 1.56) * geometry.size.width
                let y = geometry.size.height * 0.21 + CGFloat(sin(cycle * 1.4)) * 9

                if active {
                    SantaSparkleTrail(progress: progress)
                        .frame(width: 150, height: 34)
                        .position(x: x - 90, y: y + 10)

                    HStack(spacing: -3) {
                        Text("🦌")
                            .font(.system(size: 43))
                        Text("🛷")
                            .font(.system(size: 40))
                        Text("🎅🏻")
                            .font(.system(size: 35))
                    }
                    .shadow(color: .black.opacity(0.24), radius: 8, y: 4)
                    .position(x: x, y: y)
                    .accessibilityLabel("산타와 루돌프가 썰매를 타고 지나가고 있어요")
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(!isEnabled)
    }
}

private struct SantaSparkleTrail: View {
    let progress: Double

    var body: some View {
        Canvas { context, size in
            for index in 0..<16 {
                let t = Double(index) / 16
                let x = size.width * CGFloat(t)
                let y = size.height * CGFloat(0.5 + sin(t * 11 + progress * 8) * 0.22)
                let radius = CGFloat(1 + (index % 3))
                let rect = CGRect(x: x, y: y, width: radius * 2, height: radius * 2)
                context.fill(Path(ellipseIn: rect), with: .color(.white.opacity(0.58 * (1 - t))))
            }
        }
    }
}

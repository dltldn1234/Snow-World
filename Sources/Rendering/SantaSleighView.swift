import SwiftUI

/// Santa crosses the sky now and then, and is absent the rest of the time.
struct SantaSleighView: View {
    let isEnabled: Bool
    /// Santa waits for the desktop to be in view instead of flying unseen behind a full-screen app.
    var isInView: () -> Bool = { true }
    /// Window frames from the bottom left of the view. Santa passes behind them.
    var windows: () -> [CGRect] = { [] }
    /// Drops a present from the sleigh, given as a fraction of the view from its top left. False if there is no good spot.
    var dropGift: (CGPoint) -> Bool = { _ in false }
    @State private var flight: SantaFlight?

    private static let firstDelay: Double = 8
    private static let pause: ClosedRange<Double> = 70...130

    var body: some View {
        GeometryReader { geometry in
            if let flight {
                TimelineView(.animation) { timeline in
                    SantaFlightFrame(flight: flight, time: timeline.date.timeIntervalSince(flight.startedAt), size: geometry.size)
                        .mask { Path(sky(in: geometry.size)) }
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .task(id: isEnabled) {
            flight = nil
            guard isEnabled else { return }
            var delay = Self.firstDelay
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                guard !Task.isCancelled else { return }
                guard isInView() else { delay = 5; continue }
                let next = SantaFlight()
                flight = next
                await dropGifts(during: next)
                guard !Task.isCancelled else { return }
                flight = nil
                delay = .random(in: Self.pause)
            }
        }
    }
}

private extension SantaSleighView {
    /// Lasts as long as the flight. A present waits for the next clear spot if a window is in the way.
    @MainActor
    func dropGifts(during flight: SantaFlight) async {
        var times = [Double.random(in: 2.5...5.5)]
        if Bool.random() { times.append(.random(in: 6.5...9)) }
        while !Task.isCancelled {
            let time = Date().timeIntervalSince(flight.startedAt)
            guard time < SantaFlight.duration + SantaFlight.sparkleLife else { return }
            if let next = times.first, time >= next, time < 10.2,
               dropGift(flight.position(at: time, in: CGSize(width: 1, height: 1))) { times.removeFirst() }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
    }

    func sky(in size: CGSize) -> CGPath {
        let covers = windows().map { CGRect(x: $0.minX, y: size.height - $0.maxY, width: $0.width, height: $0.height) }
        return .visible(in: CGRect(origin: .zero, size: size), behind: covers)
    }
}

private struct SantaFlight {
    static let duration: Double = 12
    static let sparkleLife: Double = 2.2

    let startedAt = Date()
    let goesRight = Bool.random()
    let altitude = Double.random(in: 0.13...0.17)
    let climb = Double.random(in: 0.07...0.13)

    /// A shallow arc that starts and ends off screen, in a top-left origin.
    func position(at time: Double, in size: CGSize) -> CGPoint {
        let progress = time / Self.duration
        let across = -0.16 + progress * 1.32
        let x = (goesRight ? across : 1 - across) * size.width
        let arc = altitude + climb * (0.5 - sin(progress * .pi)) + 0.006 * sin(time * 2.1)
        return CGPoint(x: x, y: arc * size.height)
    }

    /// Nose up while climbing, down while descending.
    func tilt(at time: Double, in size: CGSize) -> Double {
        let a = position(at: time - 0.05, in: size), b = position(at: time + 0.05, in: size)
        return atan2(b.y - a.y, abs(b.x - a.x))
    }
}

private struct SantaFlightFrame: View {
    let flight: SantaFlight
    let time: Double
    let size: CGSize

    private static let aspect: CGFloat = 580.0 / 305.0
    private static let sparkleRate: Double = 46

    var body: some View {
        let width = min(max(size.width * 0.15, 170), 290)
        let tilt = flight.tilt(at: time, in: size)
        ZStack {
            Canvas { context, _ in drawSparkles(in: &context, sleighWidth: width) }
            if time <= SantaFlight.duration {
                Image("SantaSleigh")
                    .resizable()
                    .frame(width: width, height: width / Self.aspect)
                    .rotationEffect(.radians(tilt))
                    .scaleEffect(x: flight.goesRight ? 1 : -1, y: 1)
                    .position(flight.position(at: time, in: size))
            }
        }
    }

    /// Dust shed from the runners: each grain stays where it was dropped, sinks and fades.
    private func drawSparkles(in context: inout GraphicsContext, sleighWidth: CGFloat) {
        let first = max(0, Int((time - SantaFlight.sparkleLife) * Self.sparkleRate))
        let last = Int(min(time, SantaFlight.duration) * Self.sparkleRate)
        guard first <= last else { return }
        let heading: CGFloat = flight.goesRight ? 1 : -1
        for index in first...last {
            let born = Double(index) / Self.sparkleRate
            let age = time - born
            let life = age / SantaFlight.sparkleLife
            guard life >= 0, life < 1 else { continue }
            let origin = flight.position(at: born, in: size)
            let a = noise(index, 1), b = noise(index, 2), c = noise(index, 3)
            let x = origin.x - heading * sleighWidth * (0.2 + 0.28 * a) + (b - 0.5) * 18 * age
            let y = origin.y + sleighWidth * (0.2 + 0.05 * (b - 0.5)) + 9 * age * age + (c - 0.5) * 16 * age
            let radius = (0.7 + 1.7 * c) * (1 - 0.5 * life)
            let twinkle = 0.65 + 0.35 * sin(time * 11 + Double(index))
            let color = a > 0.6 ? Color(red: 1, green: 0.88, blue: 0.62) : Color(red: 0.9, green: 0.96, blue: 1)
            let dot = CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2)
            context.fill(Path(ellipseIn: dot.insetBy(dx: -radius, dy: -radius)), with: .color(color.opacity(0.18 * (1 - life))))
            context.fill(Path(ellipseIn: dot), with: .color(color.opacity((1 - life) * twinkle)))
        }
    }

    private func noise(_ index: Int, _ salt: Int) -> Double {
        let value = sin(Double(index) * 12.9898 + Double(salt) * 78.233) * 43758.5453
        return value - value.rounded(.down)
    }
}

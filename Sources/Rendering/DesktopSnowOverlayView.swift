import AppKit
import SwiftUI

struct DesktopSnowOverlayView: View {
    let screen: NSScreen
    @ObservedObject var surfaceService: DesktopSurfaceService
    @ObservedObject var settings: SnowSettings
    @State private var clearedCells: Set<String> = []
    @State private var brushPoint: CGPoint?
    @State private var startedAt = Date()

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                TimelineView(.animation(minimumInterval: 1.0 / 12.0)) { timeline in
                    Canvas { context, _ in
                        let elapsed = max(0, timeline.date.timeIntervalSince(startedAt))
                        let accumulationDuration = 360 - settings.intensity * 240
                        let buildup = min(elapsed / accumulationDuration, 1)
                        let snow = Color(red: 0.94, green: 0.98, blue: 1)
                        let shade = Color(red: 0.69, green: 0.83, blue: 0.94)

                        if settings.accumulatesSnow {
                        for surface in surfaceService.surfaces(on: screen) {
                            let x1 = surface.start.x - screen.frame.minX
                            let x2 = surface.end.x - screen.frame.minX
                            let y = screen.frame.maxY - surface.start.y
                            let width = x2 - x1
                            guard width > 2 else { continue }
                            let cellCount = max(1, Int(width / 12))
                            let thickness = CGFloat(2 + buildup * 8)
                            for cell in 0..<cellCount where !clearedCells.contains("\(surface.id):\(cell)") {
                                let left = x1 + width * CGFloat(cell) / CGFloat(cellCount)
                                let right = x1 + width * CGFloat(cell + 1) / CGFloat(cellCount)
                                let rect = CGRect(x: left, y: y - thickness, width: max(1, right - left), height: thickness + 3)
                                context.fill(Path(roundedRect: rect, cornerRadius: thickness * 0.55), with: .color(shade.opacity(0.65)))
                                var highlight = Path()
                                highlight.move(to: CGPoint(x: left, y: y - thickness + 1))
                                highlight.addLine(to: CGPoint(x: right, y: y - thickness + 1))
                                context.stroke(highlight, with: .color(snow.opacity(0.98)), lineWidth: 2 + buildup * 2)

                                // Occasional clumps pass the edge and fall under gravity.
                                let phase = (elapsed + Double(cell) * 1.73 + Double(surface.id.count))
                                    .truncatingRemainder(dividingBy: 13)
                                if phase > 9, cell.isMultiple(of: 5) {
                                    let fallTime = phase - 9
                                    let fallY = y + CGFloat(fallTime * fallTime * 2.1)
                                    let radius = CGFloat(1.5 + Double(cell % 3))
                                    let clump = CGRect(x: (left + right) * 0.5 - radius, y: fallY, width: radius * 2, height: radius * 2)
                                    context.fill(Path(ellipseIn: clump), with: .color(snow.opacity(max(0.15, 0.85 - fallTime * 0.12))))
                                }
                            }
                        }
                        }
                    }
                    .allowsHitTesting(false)
                }

                SnowfallCanvas(isActive: settings.isSnowing, intensity: settings.intensity)
                SantaSleighView(isEnabled: settings.santaEventEnabled)

                if screen == NSScreen.main, settings.desktopInteractionModeEnabled {
                    SnowballPlayground()
                }

                if let brushPoint, settings.desktopInteractionModeEnabled {
                    Circle()
                        .stroke(.white.opacity(0.88), lineWidth: 2)
                        .background(Circle().fill(.white.opacity(0.13)))
                        .frame(width: 96, height: 96)
                        .position(brushPoint)
                        .allowsHitTesting(false)
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .contentShape(Rectangle())
            .simultaneousGesture(
                brushGesture,
                including: settings.desktopInteractionModeEnabled ? .all : .none
            )
            .onAppear {
                clearedCells = Set(UserDefaults.standard.stringArray(forKey: "desktop.clearedSurfaceCells") ?? [])
            }
        }
        .frame(width: screen.frame.width, height: screen.frame.height)
        .background(Color.clear)
        .accessibilityHidden(true)
    }

    private func clearSnow(at location: CGPoint, radius: CGFloat, persist: Bool) {
        let point = CGPoint(x: screen.frame.minX + location.x, y: screen.frame.maxY - location.y)
        for surface in surfaceService.surfaces(on: screen) {
            let width = surface.end.x - surface.start.x
            guard width > 2 else { continue }
            let cellCount = max(1, Int(width / 12))
            for cell in 0..<cellCount {
                let x = surface.start.x + width * (CGFloat(cell) + 0.5) / CGFloat(cellCount)
                let distance = hypot(x - point.x, (surface.start.y - point.y) * 1.3)
                if distance <= radius { clearedCells.insert("\(surface.id):\(cell)") }
            }
        }
        if persist { UserDefaults.standard.set(Array(clearedCells), forKey: "desktop.clearedSurfaceCells") }
    }

    private var brushGesture: some Gesture {
        DragGesture(minimumDistance: 2)
            .onChanged { value in
                brushPoint = value.location
                clearSnow(at: value.location, radius: 44, persist: false)
            }
            .onEnded { value in
                clearSnow(at: value.location, radius: 52, persist: true)
                brushPoint = nil
            }
    }
}

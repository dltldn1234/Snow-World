import SwiftUI

struct DesktopSnowOverlayView: View {
    let screenSize: CGSize
    let showsEvents: Bool
    let isInView: () -> Bool
    let surfaces: () -> [SnowSurface]
    @ObservedObject var settings: SnowSettings
    @State private var simulation: SnowSimulation

    init(screenSize: CGSize, showsEvents: Bool, settings: SnowSettings, isInView: @escaping () -> Bool, surfaces: @escaping () -> [SnowSurface]) {
        self.screenSize = screenSize
        self.showsEvents = showsEvents
        self.settings = settings
        self.isInView = isInView
        self.surfaces = surfaces
        _simulation = State(initialValue: SnowSimulation(size: screenSize))
    }

    var body: some View {
        ZStack {
            if showsEvents { SantaSleighView(isEnabled: settings.santaEventEnabled, isInView: isInView, windows: { simulation.windows }) }
            SnowLayer(
                simulation: simulation, settings: settings, surfaces: surfaces,
                isInView: isInView, rollsSnow: settings.desktopInteractionModeEnabled
            )
        }
        .frame(width: screenSize.width, height: screenSize.height)
        .accessibilityHidden(true)
    }
}

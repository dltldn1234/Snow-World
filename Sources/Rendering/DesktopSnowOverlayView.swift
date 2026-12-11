import SwiftUI

struct DesktopSnowOverlayView: View {
    let screenSize: CGSize
    let showsEvents: Bool
    let isInView: () -> Bool
    let surfaces: () -> [SnowSurface]
    @ObservedObject var settings: SnowSettings
    @ObservedObject var characters: CharacterStore
    @State private var simulation: SnowSimulation

    init(screenSize: CGSize, showsEvents: Bool, settings: SnowSettings, characters: CharacterStore, isInView: @escaping () -> Bool, surfaces: @escaping () -> [SnowSurface]) {
        self.screenSize = screenSize
        self.showsEvents = showsEvents
        self.settings = settings
        self.characters = characters
        self.isInView = isInView
        self.surfaces = surfaces
        _simulation = State(initialValue: SnowSimulation(size: screenSize))
    }

    var body: some View {
        ZStack {
            if showsEvents {
                SantaSleighView(
                    isEnabled: settings.santaEventEnabled, isInView: isInView, windows: { simulation.windows },
                    dropGift: { place in
                        // Without the mouse there would be no way to open it.
                        guard settings.desktopInteractionModeEnabled else { return false }
                        return simulation.dropGift(at: CGPoint(x: place.x * screenSize.width, y: (1 - place.y) * screenSize.height - 70))
                    }
                )
            }
            SnowLayer(
                simulation: simulation, settings: settings, surfaces: surfaces,
                isInView: isInView, rollsSnow: settings.desktopInteractionModeEnabled,
                characters: showsEvents ? characters.visible : [],
                characterImage: { [characters] id, isLarge in
                    guard let image = characters.image(id, isLarge: isLarge) else { return nil }
                    return (image, characters.characters.first { $0.id == id }?.isFlipped ?? false)
                }
            )
        }
        .frame(width: screenSize.width, height: screenSize.height)
        .accessibilityHidden(true)
    }
}

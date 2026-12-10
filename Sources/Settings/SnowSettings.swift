import Combine
import Foundation

@MainActor
final class SnowSettings: ObservableObject {
    private let defaults = UserDefaults.standard

    @Published var isSnowing: Bool {
        didSet { defaults.set(isSnowing, forKey: Key.isSnowing) }
    }

    @Published var accumulatesSnow: Bool {
        didSet { defaults.set(accumulatesSnow, forKey: Key.accumulatesSnow) }
    }

    @Published var intensity: Double {
        didSet { defaults.set(intensity, forKey: Key.intensity) }
    }

    @Published var santaEventEnabled: Bool {
        didSet { defaults.set(santaEventEnabled, forKey: Key.santaEventEnabled) }
    }

    @Published var desktopOverlayEnabled: Bool {
        didSet { defaults.set(desktopOverlayEnabled, forKey: Key.desktopOverlayEnabled) }
    }

    @Published var desktopInteractionModeEnabled: Bool {
        didSet { defaults.set(desktopInteractionModeEnabled, forKey: Key.desktopInteractionModeEnabled) }
    }

    @Published var sidePanelEnabled: Bool {
        didSet { defaults.set(sidePanelEnabled, forKey: Key.sidePanelEnabled) }
    }

    init() {
        isSnowing = defaults.object(forKey: Key.isSnowing) as? Bool ?? true
        accumulatesSnow = defaults.object(forKey: Key.accumulatesSnow) as? Bool ?? true
        intensity = defaults.object(forKey: Key.intensity) as? Double ?? 0.72
        santaEventEnabled = defaults.object(forKey: Key.santaEventEnabled) as? Bool ?? true
        desktopOverlayEnabled = defaults.object(forKey: Key.desktopOverlayEnabled) as? Bool ?? true
        desktopInteractionModeEnabled = defaults.object(forKey: Key.desktopInteractionModeEnabled) as? Bool ?? true
        sidePanelEnabled = defaults.object(forKey: Key.sidePanelEnabled) as? Bool ?? true
    }

    private enum Key {
        static let isSnowing = "snow.isSnowing"
        static let accumulatesSnow = "snow.accumulatesSnow"
        static let intensity = "snow.intensity"
        static let santaEventEnabled = "snow.santaEventEnabled"
        static let desktopOverlayEnabled = "snow.desktopOverlayEnabled"
        static let desktopInteractionModeEnabled = "snow.desktopInteractionModeEnabled"
        static let sidePanelEnabled = "app.sidePanelEnabled"
    }
}

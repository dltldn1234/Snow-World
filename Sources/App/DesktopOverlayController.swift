import AppKit
import Combine
import SwiftUI

@MainActor
final class DesktopOverlayController: ObservableObject {
    @Published private(set) var accessibilityPermissionGranted = false
    @Published private(set) var surfaceCount = 0
    @Published private(set) var wallpaperStatus: String?

    let characters = CharacterStore()
    private let surfaceService = DesktopSurfaceService()
    private var panels: [UInt32: (panel: NSPanel, frame: CGRect)] = [:]
    private var observers: [NSObjectProtocol] = []
    private weak var settings: SnowSettings?
    private var timer: Timer?
    private static let promptedKey = "app.promptedForAccessibility"

    func start(settings: SnowSettings) {
        self.settings = settings
        refresh()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        guard observers.isEmpty else { return }
        // React at once when windows switch, or when entering or leaving a full-screen Space.
        let changes = [
            NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didActivateApplicationNotification,
            NSWorkspace.didHideApplicationNotification, NSWorkspace.didUnhideApplicationNotification,
        ]
        for name in changes {
            observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    self?.surfaceService.windowsMayHaveChanged(isSpaceChange: name == NSWorkspace.activeSpaceDidChangeNotification)
                    self?.refresh()
                }
            })
        }
    }

    func applyWinterWallpaper() {
        do {
            try DesktopWallpaperInstaller.applyWinterWallpaper()
            wallpaperStatus = "4K 겨울 배경화면을 적용했어요."
        } catch {
            wallpaperStatus = "배경화면 적용 실패: \(error.localizedDescription)"
        }
    }

    func requestAccessibilityPermission() {
        surfaceService.requestAccessibilityPermission()
        refresh()
    }

    func refresh() {
        guard let settings else { return }
        guard settings.desktopOverlayEnabled else {
            closePanels()
            return
        }
        // Ask once ever; after that it is up to the menu item.
        if !UserDefaults.standard.bool(forKey: Self.promptedKey) {
            UserDefaults.standard.set(true, forKey: Self.promptedKey)
            surfaceService.requestAccessibilityPermission()
        }
        surfaceService.refresh()
        // Publishing an unchanged value would still redraw every observer.
        if accessibilityPermissionGranted != surfaceService.accessibilityPermissionGranted {
            accessibilityPermissionGranted = surfaceService.accessibilityPermissionGranted
        }
        if surfaceCount != surfaceService.surfaceCount { surfaceCount = surfaceService.surfaceCount }
        synchronizePanels(settings: settings)
    }

    private func synchronizePanels(settings: SnowSettings) {
        let activeIDs = Set(NSScreen.screens.map(desktopScreenID))
        for id in panels.keys.filter({ !activeIDs.contains($0) }) {
            panels.removeValue(forKey: id)?.panel.close()
        }

        for (index, screen) in NSScreen.screens.enumerated() {
            let id = desktopScreenID(screen)
            if let existing = panels[id], existing.frame != screen.frame {
                existing.panel.close()
                panels[id] = nil
            }
            let panel = panels[id]?.panel ?? makePanel(for: screen, id: id, showsEvents: index == 0, settings: settings)

            // Never taken off screen: putting it back would lag behind the desktop sliding into view.
            // The snow itself pauses while a full-screen app fills the display.
            if !panel.isVisible { panel.orderFrontRegardless() }
        }
    }

    private func makePanel(for screen: NSScreen, id: UInt32, showsEvents: Bool, settings: SnowSettings) -> NSPanel {
        let frame = screen.frame
        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.identifier = NSUserInterfaceItemIdentifier("SnowWorldOverlay-\(id)")
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        // SnowLayerView lifts this only while the pointer is on snow that can be rolled.
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
        let service = surfaceService
        panel.contentView = NSHostingView(rootView: DesktopSnowOverlayView(
            screenSize: frame.size, showsEvents: showsEvents, settings: settings, characters: characters,
            isInView: { [weak panel] in MainActor.assumeIsolated { service.isDesktopInView(on: frame, overlay: panel?.windowNumber ?? 0) } },
            surfaces: { [weak panel] in MainActor.assumeIsolated { service.surfaces(on: frame, overlay: panel?.windowNumber ?? 0) } }
        ))
        panel.setFrame(frame, display: false)
        panels[id] = (panel, frame)
        return panel
    }

    private func closePanels() {
        for entry in panels.values { entry.panel.close() }
        panels.removeAll()
    }
}

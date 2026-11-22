import AppKit
import Combine
import SwiftUI

@MainActor
final class DesktopOverlayController: ObservableObject {
    @Published private(set) var accessibilityPermissionGranted = false
    @Published private(set) var surfaceCount = 0
    @Published private(set) var wallpaperStatus: String?

    private let surfaceService = DesktopSurfaceService()
    private var panels: [UInt32: NSPanel] = [:]
    private weak var settings: SnowSettings?
    private var timer: Timer?
    private var promptedForAccessibility = false

    func start(settings: SnowSettings) {
        self.settings = settings
        refresh()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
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
        promptedForAccessibility = true
        surfaceService.start(promptForAccessibility: true)
        accessibilityPermissionGranted = surfaceService.accessibilityPermissionGranted
        surfaceCount = surfaceService.surfaces.count
        refresh()
    }

    func refresh() {
        guard let settings else { return }
        guard settings.desktopOverlayEnabled else {
            closePanels()
            surfaceService.stop()
            return
        }

        if panels.isEmpty {
            surfaceService.start(promptForAccessibility: !promptedForAccessibility)
            promptedForAccessibility = true
        } else {
            surfaceService.refresh()
        }
        accessibilityPermissionGranted = surfaceService.accessibilityPermissionGranted
        surfaceCount = surfaceService.surfaces.count
        synchronizePanels(settings: settings)
    }

    private func synchronizePanels(settings: SnowSettings) {
        let activeIDs = Set(NSScreen.screens.map(desktopScreenID))
        for id in panels.keys.filter({ !activeIDs.contains($0) }) {
            panels[id]?.close()
            panels.removeValue(forKey: id)
        }

        for screen in NSScreen.screens {
            let id = desktopScreenID(screen)
            let panel: NSPanel
            if let existing = panels[id] {
                panel = existing
                panel.setFrame(screen.frame, display: false)
            } else {
                panel = NSPanel(
                    contentRect: screen.frame,
                    styleMask: [.borderless, .nonactivatingPanel],
                    backing: .buffered,
                    defer: false
                )
                panel.identifier = NSUserInterfaceItemIdentifier("SnowWorldOverlay-\(id)")
                panel.level = .floating
                panel.isOpaque = false
                panel.backgroundColor = .clear
                panel.hasShadow = false
                panel.hidesOnDeactivate = false
                panel.isReleasedWhenClosed = false
                panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]
                panel.ignoresMouseEvents = !settings.desktopInteractionModeEnabled
                panel.acceptsMouseMovedEvents = true
                panel.contentView = NSHostingView(rootView: DesktopSnowOverlayView(screen: screen, surfaceService: surfaceService, settings: settings))
                panels[id] = panel
                panel.orderFrontRegardless()
            }
            panel.ignoresMouseEvents = !settings.desktopInteractionModeEnabled
        }
    }

    private func closePanels() {
        for panel in panels.values { panel.close() }
        panels.removeAll()
    }
}

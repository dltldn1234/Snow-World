import AppKit
import SwiftUI

/// Windows opened from the side panel and the menu. Each exists once and comes forward when asked for again.
@MainActor
final class AppWindows {
    enum Kind: String {
        case characters, snow
    }

    private let settings: SnowSettings
    private let overlayController: DesktopOverlayController
    private var windows: [Kind: NSWindow] = [:]

    init(settings: SnowSettings, overlayController: DesktopOverlayController) {
        self.settings = settings
        self.overlayController = overlayController
    }

    func show(_ kind: Kind) {
        let window = windows[kind] ?? make(kind)
        windows[kind] = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    private func make(_ kind: Kind) -> NSWindow {
        let window: NSWindow
        switch kind {
        case .characters:
            window = NSWindow(contentViewController: NSHostingController(rootView: CharactersView(store: overlayController.characters)))
            window.title = "내 캐릭터"
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            window.setContentSize(CGSize(width: 560, height: 480))
        case .snow:
            window = NSWindow(contentViewController: NSHostingController(rootView: SnowSettingsView(settings: settings)))
            window.title = "눈 설정"
            window.styleMask = [.titled, .closable, .miniaturizable]
            // Sized now rather than on first display, so that it can be centered.
            if let view = window.contentView { window.setContentSize(view.fittingSize) }
        }
        window.isReleasedWhenClosed = false
        // Opens on the desktop in use rather than switching to the one it was last on.
        window.collectionBehavior.insert(.moveToActiveSpace)
        window.center()
        return window
    }
}

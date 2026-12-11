import AppKit
import SwiftUI

@main
struct SnowWorldApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        MenuBarExtra("Snow World", systemImage: "snowflake") {
            SnowMenu(settings: delegate.settings, overlayController: delegate.overlayController, updater: delegate.updater, windows: delegate.windows)
        }
        .menuBarExtraStyle(.menu)

        Window("Snow World", id: SnowMenu.windowID) {
            DesktopPreviewView(settings: delegate.settings, overlayController: delegate.overlayController)
                .frame(minWidth: 900, minHeight: 560)
        }
        .defaultSize(width: 1280, height: 720)
    }
}

/// Runs the desktop snow from launch, without needing a window.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let settings = SnowSettings()
    let overlayController = DesktopOverlayController()
    let updater = AppUpdater()
    private(set) lazy var windows = AppWindows(settings: settings, overlayController: overlayController)
    private lazy var sidePanel = SidePanelController(windows: windows)

    func applicationDidFinishLaunching(_ notification: Notification) {
        overlayController.start(settings: settings)
        sidePanel.start(settings: settings)
        LaunchAtLogin.enableOnFirstInstalledLaunch()
        updater.start()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// A `.snowcharacter` file opened in Finder joins the user's characters.
    func application(_ application: NSApplication, open urls: [URL]) {
        let files = urls.filter { $0.isFileURL && $0.pathExtension.lowercased() == SharedCharacter.fileExtension }
        guard !files.isEmpty else { return }
        windows.show(.characters)
        Task { await overlayController.characters.add(files) }
    }
}

private struct SnowMenu: View {
    static let windowID = "main"

    @ObservedObject var settings: SnowSettings
    @ObservedObject var overlayController: DesktopOverlayController
    @ObservedObject var updater: AppUpdater
    let windows: AppWindows
    @Environment(\.openWindow) private var openWindow
    @State private var launchesAtLogin = LaunchAtLogin.isEnabled

    var body: some View {
        Toggle("눈 내리기", isOn: $settings.isSnowing)
        Toggle("눈 쌓기", isOn: $settings.accumulatesSnow)
        Toggle("마우스로 눈 굴리기", isOn: $settings.desktopInteractionModeEnabled)
        Toggle("산타 썰매 이벤트", isOn: $settings.santaEventEnabled)
        Toggle("데스크탑 위에 눈 표시", isOn: $settings.desktopOverlayEnabled)
        Toggle("사이드 패널 표시", isOn: $settings.sidePanelEnabled)

        Divider()

        Button("내 캐릭터…") { windows.show(.characters) }
        Button("눈 설정…") { windows.show(.snow) }
        Button("4K 겨울 배경화면 적용") { overlayController.applyWinterWallpaper() }
        if let status = overlayController.wallpaperStatus { Text(status) }
        if !overlayController.accessibilityPermissionGranted {
            Button("Dock과 아이콘을 정확히 인식하도록 권한 허용…") { overlayController.requestAccessibilityPermission() }
        }
        Button("Snow World 창 열기") {
            openWindow(id: Self.windowID)
            NSApp.activate(ignoringOtherApps: true)
        }

        Divider()

        if let status = updater.status { Text(status) }
        if updater.releasePage != nil {
            Button("새 버전 받으러 가기…") { updater.openReleasePage() }
        }
        Toggle("로그인 시 자동 실행", isOn: Binding(
            get: { launchesAtLogin },
            set: { LaunchAtLogin.set($0); launchesAtLogin = LaunchAtLogin.isEnabled }
        ))
        .onAppear { launchesAtLogin = LaunchAtLogin.isEnabled }
        Button("Snow World 종료") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }
}

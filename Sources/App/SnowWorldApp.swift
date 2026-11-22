import SwiftUI
import AppKit

@main
struct SnowWorldApp: App {
    @StateObject private var settings = SnowSettings()
    @StateObject private var overlayController = DesktopOverlayController()

    var body: some Scene {
        WindowGroup("Snow World") {
            DesktopPreviewView(settings: settings, overlayController: overlayController)
                .frame(minWidth: 900, minHeight: 560)
        }
        .defaultSize(width: 1280, height: 720)

        MenuBarExtra("Snow World", systemImage: "snowflake") {
            Button("4K 겨울 배경화면 적용") { overlayController.applyWinterWallpaper() }
            if let status = overlayController.wallpaperStatus {
                Text(status).font(.caption2).foregroundStyle(.secondary)
            }
            Button("Snow World 창 열기") {
                NSApp.activate(ignoringOtherApps: true)
                for window in NSApp.windows where window.canBecomeKey {
                    window.makeKeyAndOrderFront(nil)
                }
            }

            Divider()

            Toggle("눈 내리기", isOn: $settings.isSnowing)
            Toggle("바닥에 눈 쌓기", isOn: $settings.accumulatesSnow)
            Toggle("산타 썰매 이벤트", isOn: $settings.santaEventEnabled)
            Divider()
            Toggle("데스크탑 위에 눈 표시", isOn: $settings.desktopOverlayEnabled)
                .onChange(of: settings.desktopOverlayEnabled) { _ in overlayController.refresh() }
            Toggle("마우스로 눈 만지기", isOn: $settings.desktopInteractionModeEnabled)
                .disabled(!settings.desktopOverlayEnabled)
                .onChange(of: settings.desktopInteractionModeEnabled) { _ in overlayController.refresh() }
            Button("접근성 권한 요청…") { overlayController.requestAccessibilityPermission() }
            Text(settings.desktopInteractionModeEnabled ? "조작 모드에서는 다른 앱 클릭이 막혀요." : "기본 모드는 앱 클릭을 통과시켜요.")
                .font(.caption2)
                .foregroundStyle(.secondary)

            Divider()

            Button("Snow World 종료") {
                NSApp.terminate(nil)
            }
            .keyboardShortcut("q")
        }
        .menuBarExtraStyle(.menu)
    }
}

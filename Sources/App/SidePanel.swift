import AppKit
import Combine
import SwiftUI

/// A handle on the left edge of the main screen that slides out a panel of buttons.
@MainActor
final class SidePanelController: ObservableObject {
    @Published private(set) var isOpen = false

    static let handleSize = CGSize(width: 26, height: 64)
    static let openSize = CGSize(width: 220, height: 190)
    static let slide = 0.32

    private let windows: AppWindows
    private var panel: NSPanel?
    private var monitors: [Any] = []
    private var subscriptions: Set<AnyCancellable> = []
    private var shrinking: Task<Void, Never>?

    init(windows: AppWindows) {
        self.windows = windows
    }

    func start(settings: SnowSettings) {
        settings.$sidePanelEnabled
            .sink { [weak self] isEnabled in self?.setShown(isEnabled) }
            .store(in: &subscriptions)
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .sink { [weak self] _ in self?.place() }
            .store(in: &subscriptions)
    }

    func show(_ kind: AppWindows.Kind) { windows.show(kind) }

    func open() {
        guard !isOpen else { return }
        shrinking?.cancel()
        isOpen = true
        place()
        // A click anywhere else puts it away.
        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown]
        let outside = NSEvent.addGlobalMonitorForEvents(matching: clicks) { [weak self] _ in
            MainActor.assumeIsolated { self?.close() }
        }
        let inside = NSEvent.addLocalMonitorForEvents(matching: clicks) { [weak self] event in
            MainActor.assumeIsolated { if event.window !== self?.panel { self?.close() } }
            return event
        }
        monitors = [outside, inside].compactMap { $0 }
    }

    func close() {
        guard isOpen else { return }
        isOpen = false
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        // Keeps its room until the panel has slid out, then takes up no more than the handle.
        shrinking = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(Self.slide * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.place()
        }
    }

    private func setShown(_ isShown: Bool) {
        guard isShown else {
            close()
            shrinking?.cancel()
            panel?.close()
            panel = nil
            return
        }
        guard panel == nil else { return }
        let new = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        // Above the falling snow.
        new.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
        new.isOpaque = false
        new.backgroundColor = .clear
        new.hasShadow = false
        new.hidesOnDeactivate = false
        new.isReleasedWhenClosed = false
        new.animationBehavior = .none
        new.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
        new.contentView = FirstClickHostingView(rootView: SidePanelView(controller: self))
        panel = new
        place()
        new.orderFrontRegardless()
    }

    private func place() {
        guard let panel, let screen = NSScreen.screens.first else { return }
        let area = screen.visibleFrame
        let size = isOpen ? Self.openSize : Self.handleSize
        panel.setFrame(CGRect(x: area.minX, y: (area.midY - size.height / 2).rounded(), width: size.width, height: size.height), display: true)
    }
}

/// Buttons work on the first click although the panel never becomes the active window.
private final class FirstClickHostingView: NSHostingView<SidePanelView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private struct SidePanelView: View {
    @ObservedObject var controller: SidePanelController

    private static let navy = Color(red: 0.047, green: 0.267, blue: 0.486)
    private static let rim = Color(red: 0.216, green: 0.541, blue: 0.867)

    var body: some View {
        ZStack(alignment: .leading) {
            handle.offset(x: controller.isOpen ? -SidePanelController.handleSize.width - 4 : 0)
            buttons.offset(x: controller.isOpen ? 12 : -SidePanelController.openSize.width)
        }
        // The window changes size around this fixed layout, so the handle does not jump.
        .frame(width: SidePanelController.openSize.width, height: SidePanelController.openSize.height, alignment: .leading)
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .leading)
        .animation(.spring(response: SidePanelController.slide, dampingFraction: 0.86), value: controller.isOpen)
        .foregroundStyle(.white)
    }

    private var handle: some View {
        Button { controller.open() } label: {
            Image(systemName: "snowflake")
                .font(.system(size: 15, weight: .medium))
                .frame(width: SidePanelController.handleSize.width, height: SidePanelController.handleSize.height)
                .background(Self.navy, in: HandleShape())
                .overlay(HandleShape().stroke(Self.rim.opacity(0.7), lineWidth: 1))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Snow World 패널 열기")
        .accessibilityHidden(controller.isOpen)
    }

    private var buttons: some View {
        VStack(spacing: 8) {
            HStack {
                Text("Snow World").font(.system(size: 14, weight: .semibold))
                Spacer()
                Button { controller.close() } label: {
                    Image(systemName: "chevron.left").frame(width: 24, height: 24).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("패널 닫기")
            }
            Button { controller.show(.characters) } label: { Label("내 캐릭터", systemImage: "face.smiling") }
            Button { controller.show(.snow) } label: { Label("눈 설정", systemImage: "snowflake") }
        }
        .buttonStyle(PanelButtonStyle())
        .padding(14)
        .frame(width: 196)
        .background(Self.navy, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Self.rim, lineWidth: 1))
        .accessibilityHidden(!controller.isOpen)
    }
}

/// Rounded only on the side facing the screen.
private struct HandleShape: Shape {
    func path(in rect: CGRect) -> Path {
        let corner: CGFloat = 12, box = rect.insetBy(dx: 0, dy: 0.5)
        var path = Path()
        path.move(to: CGPoint(x: box.minX, y: box.minY))
        path.addArc(tangent1End: CGPoint(x: box.maxX - 0.5, y: box.minY), tangent2End: CGPoint(x: box.maxX - 0.5, y: box.maxY), radius: corner)
        path.addArc(tangent1End: CGPoint(x: box.maxX - 0.5, y: box.maxY), tangent2End: CGPoint(x: box.minX, y: box.maxY), radius: corner)
        path.addLine(to: CGPoint(x: box.minX, y: box.maxY))
        return path
    }
}

private struct PanelButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Row(configuration: configuration) }

    private struct Row: View {
        let configuration: Configuration
        @State private var isHovered = false

        var body: some View {
            configuration.label
                .font(.system(size: 13, weight: .medium))
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
                .background(
                    isHovered || configuration.isPressed ? Color(red: 0.216, green: 0.541, blue: 0.867) : Color(red: 0.094, green: 0.373, blue: 0.647),
                    in: RoundedRectangle(cornerRadius: 12)
                )
                .contentShape(Rectangle())
                .scaleEffect(configuration.isPressed ? 0.98 : 1)
                .onHover { isHovered = $0 }
        }
    }
}

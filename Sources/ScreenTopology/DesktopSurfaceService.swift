import AppKit
import ApplicationServices
import QuartzCore

/// Finds what snow can land on: window tops, the Dock, desktop icons and the bottom of the screen.
@MainActor
final class DesktopSurfaceService {
    private struct WindowFrame: Equatable {
        let id: String
        let number: Int
        let pid: pid_t
        let rect: CGRect
    }

    private(set) var accessibilityPermissionGranted = false
    var surfaceCount: Int { windows.count + widgets.count + icons.count + (dockFrame == nil ? 0 : 1) }

    /// Front to back, in AppKit screen coordinates.
    private var windows: [WindowFrame] = []
    /// Desktop widgets, which sit behind every window.
    private var widgets: [WindowFrame] = []
    /// Windows that left the screen but still exist.
    private var awayWindows: [WindowFrame] = []
    /// Set by a click on the wallpaper, which slides all windows aside. The window list reports that only once it is over.
    private var windowsLeaveUntil: CFTimeInterval = 0
    private var pressOnWallpaper: CGPoint?
    private var wasPressed = false
    private var dockFrame: CGRect?
    private var dockWindows: Set<Int> = []
    /// Where this app's own windows are right now. The overlay slides along when switching to or from full screen.
    private var ownWindows: [Int: CGRect] = [:]
    private var icons: [CGRect] = []
    private var lastWindowRead: CFTimeInterval = 0
    private var lastWindowChange: CFTimeInterval = 0
    private var lastAwayCheck: CFTimeInterval = 0
    private var lastSlowScan: CFTimeInterval = 0
    private var isScanning = false
    private let scanQueue = DispatchQueue(label: "SnowWorld.accessibility", qos: .utility)

    func requestAccessibilityPermission() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    /// Slow-changing state. Window positions are read per frame in `surfaces(on:)`.
    func refresh() {
        readWindows()
        let now = CACurrentMediaTime()
        guard !isScanning, now - lastSlowScan > 2 else { return }
        lastSlowScan = now
        let isTrusted = AXIsProcessTrusted()
        accessibilityPermissionGranted = isTrusted
        isScanning = true
        let measuredDock = measureDock()
        let primaryTop = Self.primaryTop
        let dockScreen = NSScreen.screens.first { $0.visibleFrame.minY - $0.frame.minY > 20 }
        let dockArea = dockScreen.map { (screen: $0.frame, height: $0.visibleFrame.minY - $0.frame.minY) }
        // These calls wait on other processes, so they must not run on the animation thread.
        scanQueue.async { [weak self] in
            var dock = measuredDock
            if dock == nil, isTrusted { dock = AccessibilityScanner.dockFrame(primaryTop: primaryTop) }
            if dock == nil, let dockArea { dock = Self.estimatedDockFrame(on: dockArea.screen, height: dockArea.height) }
            let icons = isTrusted ? AccessibilityScanner.desktopIconFrames(primaryTop: primaryTop) : []
            Task { @MainActor [dock] in
                guard let self else { return }
                self.isScanning = false
                self.dockFrame = dock
                self.icons = icons
            }
        }
    }

    /// Whether the desktop can be seen, checked every frame so that snow returns together with it.
    func isDesktopInView(on screenFrame: CGRect, overlay: Int) -> Bool {
        readWindowsIfNeeded()
        // The overlay does not join full-screen Spaces, so it leaves the list there, however the app splits up its windows.
        guard ownWindows[overlay] != nil, let screen = NSScreen.screens.first(where: { $0.frame == screenFrame }) else { return false }
        return !isFilledByFullScreenApp(screen)
    }

    /// Whether ordinary app windows fill the display, as in full screen or a full-screen split.
    private func isFilledByFullScreenApp(_ screen: NSScreen) -> Bool {
        let frame = screen.frame
        let topInset = max(screen.safeAreaInsets.top, frame.maxY - screen.visibleFrame.maxY)
        var uncovered = [frame.minX...frame.maxX]
        for window in windows {
            guard window.rect.intersects(frame),
                  window.rect.minY <= frame.minY + 1, window.rect.maxY >= frame.maxY - topInset - 1,
                  NSRunningApplication(processIdentifier: window.pid)?.activationPolicy == .regular else { continue }
            uncovered = Self.subtract(window.rect.minX...window.rect.maxX, from: uncovered)
        }
        return uncovered.reduce(0) { $0 + $1.upperBound - $1.lowerBound } < frame.width * 0.02
    }

    /// Surfaces in the screen's own coordinates.
    func surfaces(on screenFrame: CGRect, overlay: Int) -> [SnowSurface] {
        readWindowsIfNeeded()
        // Positions relative to the overlay stay put while both slide together.
        let slide = ownWindows[overlay].map { CGVector(dx: $0.minX - screenFrame.minX, dy: $0.minY - screenFrame.minY) } ?? .zero
        func settled(_ frames: [WindowFrame]) -> [WindowFrame] {
            slide == .zero ? frames : frames.map {
                WindowFrame(id: $0.id, number: $0.number, pid: $0.pid, rect: $0.rect.offsetBy(dx: -slide.dx, dy: -slide.dy))
            }
        }
        var result: [SnowSurface] = []
        // Display-sized windows here are transparent helpers, which hide nothing.
        let opaque = windows.filter { window in
            !NSScreen.screens.contains { window.rect.insetBy(dx: -1, dy: -1).contains($0.frame) }
        }
        let areLeaving = CACurrentMediaTime() < windowsLeaveUntil
        let solid = areLeaving ? [] : settled(opaque)

        func add(_ id: String, _ kind: SnowSurface.Kind, _ left: CGFloat, _ right: CGFloat, _ y: CGFloat, depth: CGFloat, behind covers: ArraySlice<WindowFrame>, isAway: Bool = false) {
            guard right - left > 12 else { return }
            let isOnScreen = right > screenFrame.minX && left < screenFrame.maxX && y >= screenFrame.minY && y < screenFrame.maxY
            // Windows slide out of view when switching Spaces. Nothing on them should fall off.
            guard isOnScreen || kind == .window else { return }
            var visible = [left...right]
            for cover in covers where cover.rect.minY <= y + 4 && cover.rect.maxY >= y - 1 {
                visible = Self.subtract(cover.rect.minX...cover.rect.maxX, from: visible)
            }
            let origin = screenFrame.origin
            result.append(SnowSurface(
                id: id, kind: kind,
                start: CGPoint(x: left - origin.x, y: y - origin.y),
                end: CGPoint(x: right - origin.x, y: y - origin.y),
                visible: visible.map { ($0.lowerBound - origin.x)...($0.upperBound - origin.x) },
                maxDepth: depth,
                cover: (kind == .dock ? solid[...] : covers).map { $0.rect.offsetBy(dx: -origin.x, dy: -origin.y) },
                isAway: isAway || !isOnScreen
            ))
        }

        for (index, window) in solid.enumerated() {
            // Inset past the rounded corners, where snow would hang in the air.
            add(window.id, .window, window.rect.minX + 9, window.rect.maxX - 9, window.rect.maxY, depth: 32, behind: solid.prefix(index))
        }
        for window in awayWindows + (areLeaving ? opaque : []) {
            add(window.id, .window, window.rect.minX + 9, window.rect.maxX - 9, window.rect.maxY, depth: 32, behind: [], isAway: true)
        }
        if let dock = dockFrame, dock.intersects(screenFrame) {
            add("dock", .dock, dock.minX + 18, dock.maxX - 18, dock.maxY, depth: 28, behind: [])
        }
        for widget in settled(widgets) {
            add(widget.id, .icon, widget.rect.minX + 16, widget.rect.maxX - 16, widget.rect.maxY - 8, depth: 16, behind: solid[...])
        }
        for icon in icons {
            add("icon-\(Int(icon.minX))-\(Int(icon.minY))", .icon, icon.minX + 4, icon.maxX - 4, icon.maxY, depth: 14, behind: solid[...])
        }
        add("ground", .ground, screenFrame.minX, screenFrame.maxX, screenFrame.minY, depth: 36, behind: solid[...])
        if let dock = dockFrame, dock.intersects(screenFrame), let last = result.indices.last, result[last].kind == .ground {
            let hidden = (dock.minX - screenFrame.minX)...(dock.maxX - screenFrame.minX)
            result[last].visible = Self.subtract(hidden, from: result[last].visible)
        }
        // Snow in a sliver between two windows looks like a stray speck.
        for index in result.indices { result[index].visible.removeAll { $0.upperBound - $0.lowerBound < 24 } }
        return result
    }

    // MARK: - Windows

    /// Every frame while something moves or a mouse button is down, otherwise about 15 times a second.
    private func readWindowsIfNeeded() {
        let now = CACurrentMediaTime()
        watchWallpaperClicks(now)
        let isActive = wasPressed || now - lastWindowChange < 0.6
        guard now - lastWindowRead >= (isActive ? 0.004 : 1.0 / 20) else { return }
        readWindows()
    }

    private func watchWallpaperClicks(_ now: CFTimeInterval) {
        let isPressed = NSEvent.pressedMouseButtons & 1 != 0
        defer { wasPressed = isPressed }
        guard isPressed != wasPressed else { return }
        // Whatever a click does to windows happens in the moments after it.
        lastWindowChange = now
        let point = NSEvent.mouseLocation
        if isPressed {
            pressOnWallpaper = !windows.isEmpty && revealsDesktopOnClick && isWallpaper(at: point) ? point : nil
        } else if let start = pressOnWallpaper {
            pressOnWallpaper = nil
            if hypot(point.x - start.x, point.y - start.y) < 4 { windowsLeaveUntil = now + 0.7 }
        }
    }

    private var revealsDesktopOnClick: Bool {
        UserDefaults(suiteName: "com.apple.WindowManager")?.object(forKey: "EnableStandardClickToShowDesktop") as? Bool ?? true
    }

    private func isWallpaper(at point: CGPoint) -> Bool {
        if dockFrame?.contains(point) == true || widgets.contains(where: { $0.rect.contains(point) }) { return false }
        // An icon's name below it is part of it.
        if icons.contains(where: { $0.insetBy(dx: -12, dy: 0).union($0.offsetBy(dx: 0, dy: -36)).contains(point) }) { return false }
        let number = NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: 0)
        let info = CGWindowListCopyWindowInfo(.optionIncludingWindow, CGWindowID(max(number, 0))) as? [[String: Any]]
        return (info?.first?[kCGWindowLayer as String] as? Int ?? 0) < 0
    }

    /// Reads window positions at the next frame, for changes announced by the system.
    func windowsMayHaveChanged() {
        lastWindowRead = 0
        lastWindowChange = CACurrentMediaTime()
    }

    private func readWindows() {
        let now = CACurrentMediaTime()
        lastWindowRead = now
        let entries = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? []
        let primaryTop = Self.primaryTop
        let dockLevel = Int(CGWindowLevelForKey(.dockWindow))
        dockWindows = Set(entries.compactMap { $0[kCGWindowLayer as String] as? Int == dockLevel ? $0[kCGWindowNumber as String] as? Int : nil })
        let ownPID = getpid()
        ownWindows = entries.reduce(into: [:]) { result, item in
            guard item[kCGWindowOwnerPID as String] as? pid_t == ownPID, let number = item[kCGWindowNumber as String] as? Int,
                  let bounds = item[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: bounds) else { return }
            result[number] = Self.flip(rect, primaryTop: primaryTop)
        }
        // The snow overlay sits above layer 0, so it never counts as a window here.
        let updated = Self.frames(in: entries, primaryTop: primaryTop) { $0 == 0 }
        let iconLevel = Int(CGWindowLevelForKey(.desktopIconWindow))
        let updatedWidgets = Self.frames(in: entries, primaryTop: primaryTop) { $0 > iconLevel && $0 < iconLevel + 10 }
            .filter { $0.rect.width < 900 && $0.rect.height >= 100 }
        if Set(updated.map(\.number)) != Set(windows.map(\.number)) {
            // The slide is over, or never was one.
            windowsLeaveUntil = 0
            let shown = Set(updated.map(\.number))
            let candidates = (windows + awayWindows).filter { !shown.contains($0.number) }
            awayWindows = Self.existing(candidates)
        } else if !awayWindows.isEmpty, now - lastAwayCheck > 1 {
            lastAwayCheck = now
            awayWindows = Self.existing(awayWindows)
        }
        if updated != windows || updatedWidgets != widgets {
            windows = updated
            widgets = updatedWidgets
            lastWindowChange = now
        }
    }

    private static func existing(_ windows: [WindowFrame]) -> [WindowFrame] {
        guard !windows.isEmpty else { return [] }
        let all = CGWindowListCopyWindowInfo(.optionAll, kCGNullWindowID) as? [[String: Any]] ?? []
        let numbers = Set(all.compactMap { $0[kCGWindowNumber as String] as? Int })
        return windows.filter { numbers.contains($0.number) }
    }

    private static func frames(in entries: [[String: Any]], primaryTop: CGFloat, where isIncluded: (Int) -> Bool) -> [WindowFrame] {
        entries.compactMap { item in
            guard let layer = item[kCGWindowLayer as String] as? Int, isIncluded(layer),
                  (item[kCGWindowAlpha as String] as? Double ?? 1) > 0.05,
                  let number = item[kCGWindowNumber as String] as? Int,
                  let pid = item[kCGWindowOwnerPID as String] as? pid_t,
                  let bounds = item[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: bounds),
                  rect.width >= 100, rect.height >= 60 else { return nil }
            return WindowFrame(id: "window-\(number)", number: number, pid: pid, rect: flip(rect, primaryTop: primaryTop))
        }
    }

    // MARK: - Dock

    /// The Dock's window spans the display, but only its visible bar takes clicks, so asking which window is
    /// under a few points finds the bar's exact edges. Needs no permission.
    private func measureDock() -> CGRect? {
        guard !dockWindows.isEmpty,
              let screen = NSScreen.screens.first(where: { $0.visibleFrame.minY - $0.frame.minY > 20 }) else { return nil }
        let frame = screen.frame
        let height = screen.visibleFrame.minY - frame.minY
        // Magnified icons would be measured too.
        if let dockFrame, dockFrame.insetBy(dx: 0, dy: -60).contains(NSEvent.mouseLocation) { return dockFrame }
        func isDock(_ x: CGFloat, _ y: CGFloat) -> Bool {
            dockWindows.contains(NSWindow.windowNumber(at: CGPoint(x: x, y: y), belowWindowWithWindowNumber: 0))
        }
        /// Narrows down where the bar ends between a point on it and one beyond it.
        func edge(from inside: CGFloat, to outside: CGFloat, _ test: (CGFloat) -> Bool) -> CGFloat {
            if test(outside) { return outside }
            var inside = inside, outside = outside
            while abs(outside - inside) > 0.5 {
                let middle = (inside + outside) / 2
                if test(middle) { inside = middle } else { outside = middle }
            }
            return inside
        }
        let y = frame.minY + height / 2
        guard isDock(frame.midX, y) else { return nil }
        let left = edge(from: frame.midX, to: frame.minX + 1) { isDock($0, y) }
        let right = edge(from: frame.midX, to: frame.maxX - 1) { isDock($0, y) }
        let top = edge(from: y, to: frame.minY + height + 30) { isDock(frame.midX, $0) }
        guard right - left > 80 else { return nil }
        return CGRect(x: left, y: frame.minY, width: right - left, height: top - frame.minY)
    }

    /// Without accessibility access only the Dock's height is known, so its width comes from the number of tiles.
    private nonisolated static func estimatedDockFrame(on screen: CGRect, height: CGFloat) -> CGRect {
        let dock = UserDefaults(suiteName: "com.apple.dock")
        let pinned = dock?.array(forKey: "persistent-apps") as? [[String: Any]] ?? []
        let pinnedIDs = Set(pinned.compactMap { ($0["tile-data"] as? [String: Any])?["bundle-identifier"] as? String })
        let running = NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && $0.bundleIdentifier != "com.apple.finder" && !pinnedIDs.contains($0.bundleIdentifier ?? "")
        }
        let others = dock?.array(forKey: "persistent-others")?.count ?? 0
        let tiles = CGFloat(pinned.count + others + running.count + 2) // Finder and Trash
        let width = min(tiles * (height - 14) + 20, screen.width - 16)
        return CGRect(x: screen.midX - width / 2, y: screen.minY, width: width, height: height - 4)
    }

    // MARK: - Geometry

    /// Window and accessibility coordinates start at the top of the primary display; AppKit's at its bottom.
    private static var primaryTop: CGFloat { NSScreen.screens.first?.frame.maxY ?? 0 }

    fileprivate nonisolated static func flip(_ rect: CGRect, primaryTop: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: primaryTop - rect.maxY, width: rect.width, height: rect.height)
    }

    private static func subtract(_ covered: ClosedRange<CGFloat>, from spans: [ClosedRange<CGFloat>]) -> [ClosedRange<CGFloat>] {
        spans.flatMap { span -> [ClosedRange<CGFloat>] in
            guard covered.lowerBound < span.upperBound, covered.upperBound > span.lowerBound else { return [span] }
            var rest: [ClosedRange<CGFloat>] = []
            if covered.lowerBound > span.lowerBound { rest.append(span.lowerBound...covered.lowerBound) }
            if covered.upperBound < span.upperBound { rest.append(covered.upperBound...span.upperBound) }
            return rest
        }
    }
}

private enum AccessibilityScanner {
    static func dockFrame(primaryTop: CGFloat) -> CGRect? {
        guard let dock = application("com.apple.dock"),
              let list = children(dock).first(where: { role($0) == kAXListRole }),
              let rect = frame(list) else { return nil }
        return DesktopSurfaceService.flip(rect, primaryTop: primaryTop)
    }

    /// The desktop is a scroll area directly under Finder, separate from its windows.
    static func desktopIconFrames(primaryTop: CGFloat) -> [CGRect] {
        guard let finder = application("com.apple.finder") else { return [] }
        let desktops = children(finder).filter { role($0) == kAXScrollAreaRole }
        let items = desktops.flatMap(children).flatMap { role($0) == kAXImageRole ? [$0] : children($0) }
        return items.prefix(150).compactMap { item in
            guard role(item) == kAXImageRole, var rect = frame(item), rect.width > 20, rect.height > 20 else { return nil }
            // The picture of a folder starts a little below the top of its square.
            if (attribute(item, kAXURLAttribute) as? URL)?.hasDirectoryPath == true {
                let gap = min(rect.width, rect.height) * 0.12
                rect.origin.y += gap
                rect.size.height -= gap
            }
            return DesktopSurfaceService.flip(rect, primaryTop: primaryTop)
        }
    }

    private static func application(_ bundleID: String) -> AXUIElement? {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first else { return nil }
        let element = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(element, 0.5)
        return element
    }

    private static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }

    private static func children(_ element: AXUIElement) -> [AXUIElement] {
        attribute(element, kAXChildrenAttribute) as? [AXUIElement] ?? []
    }

    private static func role(_ element: AXUIElement) -> String? { attribute(element, kAXRoleAttribute) as? String }

    private static func frame(_ element: AXUIElement) -> CGRect? {
        guard let position = attribute(element, kAXPositionAttribute), let size = attribute(element, kAXSizeAttribute),
              CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
        var rect = CGRect.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &rect.origin),
              AXValueGetValue(size as! AXValue, .cgSize, &rect.size) else { return nil }
        return rect
    }
}

func desktopScreenID(_ screen: NSScreen) -> UInt32 {
    (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
}

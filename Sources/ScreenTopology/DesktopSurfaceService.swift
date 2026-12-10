import AppKit
import ApplicationServices
import QuartzCore

/// Finds what snow can land on: window tops, the Dock, desktop icons and the bottom of the screen.
@MainActor
final class DesktopSurfaceService {
    private(set) var accessibilityPermissionGranted = false
    var surfaceCount: Int { windows.count + widgets.count + icons.count + (dockFrame == nil ? 0 : 1) }

    /// Front to back, in AppKit screen coordinates.
    private var windows: [WindowFrame] = []
    /// Desktop widgets, which sit behind every window.
    private var widgets: [WindowFrame] = []
    /// Windows that went to another Space. Their snow waits for them.
    private var awayWindows: [WindowFrame] = []
    /// Show Desktop has pushed the windows aside, or is about to.
    private var isShowingDesktop = false
    private var lastSpaceChange: CFTimeInterval = 0
    private let reader = WindowReader()
    private var regularApps: [pid_t: (isRegular: Bool, time: CFTimeInterval)] = [:]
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
                  isRegularApp(window.pid) else { continue }
            uncovered = Self.subtract(window.rect.minX...window.rect.maxX, from: uncovered)
        }
        return uncovered.reduce(0) { $0 + $1.upperBound - $1.lowerBound } < frame.width * 0.02
    }

    /// Remembered for a while, because looking it up can take long while apps are launching.
    private func isRegularApp(_ pid: pid_t) -> Bool {
        let now = CACurrentMediaTime()
        if let known = regularApps[pid], now - known.time < 5 { return known.isRegular }
        let isRegular = NSRunningApplication(processIdentifier: pid)?.activationPolicy == .regular
        regularApps[pid] = (isRegular, now)
        return isRegular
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
        let solid = settled(opaque)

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

        // Windows pushed aside still hide what is behind them, but leave their snow in the air.
        for (index, window) in solid.enumerated() where !isShowingDesktop {
            // Inset past the rounded corners, where snow would hang in the air.
            add(window.id, .window, window.rect.minX + 9, window.rect.maxX - 9, window.rect.maxY, depth: 32, behind: solid.prefix(index))
        }
        for window in awayWindows {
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

    /// Every frame while something moves or a mouse button is down, otherwise about 30 times a second.
    private func readWindowsIfNeeded() {
        let now = CACurrentMediaTime()
        let isPressed = NSEvent.pressedMouseButtons & 1 != 0
        // Whatever a click does to windows happens in the moments after it.
        if isPressed != wasPressed { lastWindowChange = now }
        wasPressed = isPressed
        let isActive = isPressed || now - lastWindowChange < 0.6
        if now - lastWindowRead >= (isActive ? 0.004 : 1.0 / 30) { readWindows() } else { applyFinishedRead() }
    }

    /// Reads window positions at the next frame, for changes announced by the system.
    func windowsMayHaveChanged(isSpaceChange: Bool = false) {
        lastWindowRead = 0
        lastWindowChange = CACurrentMediaTime()
        if isSpaceChange { lastSpaceChange = lastWindowChange }
    }

    private func readWindows() {
        applyFinishedRead()
        let now = CACurrentMediaTime()
        let checksAway = !awayWindows.isEmpty && now - lastAwayCheck > 1
        guard reader.start(primaryTop: Self.primaryTop, listsAll: checksAway) else { return }
        lastWindowRead = now
        if checksAway { lastAwayCheck = now }
        // Snow on a dragged window should move in the same frame. Otherwise the next one is soon enough,
        // and the system may take hundreds of milliseconds to answer during transitions.
        guard wasPressed else { return }
        reader.wait(milliseconds: 3)
        applyFinishedRead()
    }

    private func applyFinishedRead() {
        guard let read = reader.take() else { return }
        let now = CACurrentMediaTime()
        let hadOverlay = !ownWindows.isEmpty
        ownWindows = read.ownWindows
        dockWindows = read.dockWindows
        if let existing = read.existing {
            let shown = Set(read.windows.map(\.number))
            let vanished = windows.filter { !shown.contains($0.number) }
            // Hidden or minimized windows vanish where they stand; those of another Space slide out first.
            let isSpaceChange = now - lastSpaceChange < 0.5 || !hadOverlay || ownWindows.isEmpty
                || (vanished.count > 1 && NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
            let moved = vanished.filter { isSpaceChange || !Self.isMostlyOnScreen($0.rect) }
            awayWindows = (moved + awayWindows).filter { !shown.contains($0.number) && existing.contains($0.number) }
        }
        if read.windows != windows || read.widgets != widgets || read.isShowingDesktop != isShowingDesktop {
            windows = read.windows
            widgets = read.widgets
            isShowingDesktop = read.isShowingDesktop
            lastWindowChange = now
        }
    }

    private static func isMostlyOnScreen(_ rect: CGRect) -> Bool {
        NSScreen.screens.contains { $0.frame.intersection(rect).width > rect.width / 2 }
    }

    // MARK: - Dock

    /// The Dock's window spans the display, but only its visible bar takes clicks, so asking which window is
    /// under a few points finds the bar's exact edges. Needs no permission.
    private func measureDock() -> CGRect? {
        // The system answers slowly while windows are in motion, which would hold up the snow.
        if dockFrame != nil, CACurrentMediaTime() - lastWindowChange < 0.6 { return dockFrame }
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

private struct WindowFrame: Equatable, Sendable {
    let id: String
    let number: Int
    let pid: pid_t
    let rect: CGRect
}

/// Asks the system for its windows away from the main thread, one request at a time.
private final class WindowReader: @unchecked Sendable {
    struct Result: Sendable {
        var windows: [WindowFrame] = []
        var widgets: [WindowFrame] = []
        var ownWindows: [Int: CGRect] = [:]
        var dockWindows: Set<Int> = []
        var isShowingDesktop = false
        /// Every window there is, shown or not. Only listed when windows came or went, or on request.
        var existing: Set<Int>?
    }

    private let queue = DispatchQueue(label: "SnowWorld.windows", qos: .userInteractive)
    private let lock = NSLock()
    private var isBusy = false
    private var result: Result?
    private var finished = DispatchSemaphore(value: 0)
    /// Only used on `queue`.
    private var lastNumbers: Set<Int> = []

    /// Returns false while an earlier request is unanswered or its result has not been taken.
    func start(primaryTop: CGFloat, listsAll: Bool) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !isBusy, result == nil else { return false }
        isBusy = true
        let finished = DispatchSemaphore(value: 0)
        self.finished = finished
        queue.async { [self] in
            let new = read(primaryTop: primaryTop, listsAll: listsAll)
            lock.lock()
            result = new
            isBusy = false
            lock.unlock()
            finished.signal()
        }
        return true
    }

    func wait(milliseconds: Int) { _ = finished.wait(timeout: .now() + .milliseconds(milliseconds)) }

    func take() -> Result? {
        lock.lock()
        defer { lock.unlock() }
        defer { result = nil }
        return result
    }

    private func read(primaryTop: CGFloat, listsAll: Bool) -> Result {
        let entries = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? []
        let dockLevel = Int(CGWindowLevelForKey(.dockWindow))
        let iconLevel = Int(CGWindowLevelForKey(.desktopIconWindow))
        let ownPID = getpid()
        var new = Result()
        for item in entries {
            guard let number = item[kCGWindowNumber as String] as? Int, let layer = item[kCGWindowLayer as String] as? Int else { continue }
            if layer == dockLevel { new.dockWindows.insert(number) }
            // The window manager covers the display with a helper for as long as Show Desktop lasts.
            if layer > 0, layer < dockLevel, item[kCGWindowOwnerName as String] as? String == "WindowManager" { new.isShowingDesktop = true }
            if item[kCGWindowOwnerPID as String] as? pid_t == ownPID, let bounds = item[kCGWindowBounds as String] as? NSDictionary,
               let rect = CGRect(dictionaryRepresentation: bounds) {
                new.ownWindows[number] = DesktopSurfaceService.flip(rect, primaryTop: primaryTop)
            }
        }
        // The snow overlay sits above layer 0, so it never counts as a window here.
        new.windows = Self.frames(in: entries, primaryTop: primaryTop) { $0 == 0 }
        new.widgets = Self.frames(in: entries, primaryTop: primaryTop) { $0 > iconLevel && $0 < iconLevel + 10 }
            .filter { $0.rect.width < 900 && $0.rect.height >= 100 }
        let numbers = Set(new.windows.map(\.number))
        if listsAll || numbers != lastNumbers {
            let all = CGWindowListCopyWindowInfo(.optionAll, kCGNullWindowID) as? [[String: Any]] ?? []
            new.existing = Set(all.compactMap { $0[kCGWindowNumber as String] as? Int })
        }
        lastNumbers = numbers
        return new
    }

    private static func frames(in entries: [[String: Any]], primaryTop: CGFloat, where isIncluded: (Int) -> Bool) -> [WindowFrame] {
        entries.compactMap { item in
            guard let layer = item[kCGWindowLayer as String] as? Int, isIncluded(layer),
                  (item[kCGWindowAlpha as String] as? Double ?? 1) > 0.5, // Closing windows fade out.
                  let number = item[kCGWindowNumber as String] as? Int,
                  let pid = item[kCGWindowOwnerPID as String] as? pid_t,
                  let bounds = item[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: bounds),
                  rect.width >= 100, rect.height >= 60 else { return nil }
            return WindowFrame(id: "window-\(number)", number: number, pid: pid, rect: DesktopSurfaceService.flip(rect, primaryTop: primaryTop))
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

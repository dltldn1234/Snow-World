import AppKit
import ApplicationServices
import Combine
import CoreGraphics
import Foundation

struct DesktopSurface: Identifiable, Equatable {
    let id: String
    let start: CGPoint
    let end: CGPoint
    let source: String
}

@MainActor
final class DesktopSurfaceService: ObservableObject {
    @Published private(set) var surfaces: [DesktopSurface] = []
    @Published private(set) var accessibilityPermissionGranted = false
    @Published private(set) var lastUpdated = Date()

    private var refreshTimer: Timer?
    private var lastSignature = ""
    private var lastFinderScan = Date.distantPast
    private var finderSurfaceCache: [DesktopSurface] = []

    func start(promptForAccessibility: Bool = false) {
        if promptForAccessibility {
            let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(options)
        }
        refresh()
    }

    func stop() {
        refreshTimer?.invalidate()
        refreshTimer = nil
    }

    func refresh() {
        accessibilityPermissionGranted = AXIsProcessTrusted()
        let screenFrames = NSScreen.screens.map(\.frame)
        let mainTop = NSScreen.screens.first?.frame.maxY ?? 0
        let entries = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]) ?? []

        var frames: [(rect: CGRect, owner: String, id: String)] = []
        for item in entries {
            let pid = (item[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value
            let layer = (item[kCGWindowLayer as String] as? NSNumber)?.intValue ?? 0
            let owner = item[kCGWindowOwnerName as String] as? String ?? "Unknown"
            // The snow overlay floats above layer 0, so this keeps Snow World's main window but skips the overlay.
            guard layer == 0 || owner == "Dock" else { continue }
            guard let bounds = item[kCGWindowBounds as String] as? [String: Any],
                  let x = (bounds["X"] as? NSNumber)?.doubleValue,
                  let y = (bounds["Y"] as? NSNumber)?.doubleValue,
                  let width = (bounds["Width"] as? NSNumber)?.doubleValue,
                  let height = (bounds["Height"] as? NSNumber)?.doubleValue,
                  width >= 100, height >= 60 else { continue }

            // CGWindow coordinates start at the top of the primary display; AppKit uses bottom-left.
            let rect = CGRect(x: x, y: mainTop - y - height, width: width, height: height).standardized
            guard screenFrames.contains(where: { $0.intersects(rect) }) else { continue }
            // The Dock and some utilities own transparent windows that span a whole display.
            // Treating them as opaque would hide every window behind them from the snow.
            guard !screenFrames.contains(where: { rect.insetBy(dx: -1, dy: -1).contains($0) }) else { continue }
            let windowID = (item[kCGWindowNumber as String] as? NSNumber)?.stringValue ?? "window"
            frames.append((rect, owner, "\(pid ?? 0)-\(windowID)"))
        }

        var updated: [DesktopSurface] = []
        for (index, item) in frames.enumerated() {
            var visibleSpans: [(CGFloat, CGFloat)] = [(item.rect.minX, item.rect.maxX)]
            let edgeY = item.rect.maxY
            for covering in frames.prefix(index).map(\.rect) where covering.minY <= edgeY && covering.maxY >= edgeY - 3 {
                visibleSpans = visibleSpans.flatMap { subtract(covering.minX...covering.maxX, from: $0) }
            }
            for (segmentIndex, span) in visibleSpans.enumerated() where span.1 - span.0 > 18 {
                let start = CGPoint(x: span.0, y: edgeY)
                let end = CGPoint(x: span.1, y: edgeY)
                for screen in NSScreen.screens where screen.frame.intersects(CGRect(x: span.0, y: edgeY - 4, width: span.1 - span.0, height: 8)) {
                    updated.append(DesktopSurface(id: "\(item.id)-\(segmentIndex)-\(screenID(screen))", start: start, end: end, source: item.owner))
                }
            }
        }

        if accessibilityPermissionGranted {
            if Date().timeIntervalSince(lastFinderScan) >= 4 {
                finderSurfaceCache = finderIconSurfaces(mainTop: mainTop, screens: NSScreen.screens)
                lastFinderScan = Date()
            }
        } else {
            finderSurfaceCache.removeAll()
        }
        updated.append(contentsOf: finderSurfaceCache)

        let signature = updated.map { "\($0.id):\(Int($0.start.x)),\(Int($0.start.y)),\(Int($0.end.x))" }.joined(separator: "|")
        if signature != lastSignature {
            surfaces = updated
            lastSignature = signature
        }
        lastUpdated = Date()
    }

    func surfaces(on screen: NSScreen) -> [DesktopSurface] {
        surfaces.filter { screen.frame.intersects(CGRect(x: min($0.start.x, $0.end.x), y: $0.start.y - 12, width: abs($0.end.x - $0.start.x), height: 24)) }
    }

    private func subtract(_ covered: ClosedRange<CGFloat>, from span: (CGFloat, CGFloat)) -> [(CGFloat, CGFloat)] {
        guard covered.lowerBound < span.1, covered.upperBound > span.0 else { return [span] }
        var result: [(CGFloat, CGFloat)] = []
        if covered.lowerBound > span.0 { result.append((span.0, min(covered.lowerBound, span.1))) }
        if covered.upperBound < span.1 { result.append((max(covered.upperBound, span.0), span.1)) }
        return result
    }

    private func screenID(_ screen: NSScreen) -> String {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.stringValue ?? "display"
    }

    private func finderIconSurfaces(mainTop: CGFloat, screens: [NSScreen]) -> [DesktopSurface] {
        guard let finder = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first else { return [] }
        let app = AXUIElementCreateApplication(finder.processIdentifier)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value) == .success,
              let windows = value as? [AXUIElement] else { return [] }

        var found: [DesktopSurface] = []
        var visited = 0
        func visit(_ element: AXUIElement, depth: Int) {
            guard depth <= 7, visited < 500 else { return }
            visited += 1
            var roleValue: CFTypeRef?
            _ = AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &roleValue)
            let role = roleValue as? String ?? ""
            if role == "AXIcon" || role == "AXCell" {
                if let rect = accessibilityRect(element) {
                    let top = CGPoint(x: rect.minX, y: mainTop - rect.minY)
                    let bottom = CGPoint(x: rect.maxX, y: mainTop - rect.minY)
                    for screen in screens where screen.frame.contains(top) {
                        found.append(DesktopSurface(id: "finder-\(found.count)-\(screenID(screen))", start: top, end: bottom, source: "Finder"))
                    }
                }
            }
            var childrenValue: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &childrenValue) == .success,
                  let children = childrenValue as? [AXUIElement] else { return }
            for child in children { visit(child, depth: depth + 1) }
        }
        for window in windows { visit(window, depth: 0) }
        return found
    }

    private func accessibilityRect(_ element: AXUIElement) -> CGRect? {
        var positionValue: CFTypeRef?
        var sizeValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &positionValue) == .success,
              AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &sizeValue) == .success,
              let position = positionValue, let size = sizeValue,
              CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero
        var dimensions = CGSize.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &point),
              AXValueGetValue(size as! AXValue, .cgSize, &dimensions),
              dimensions.width > 12, dimensions.height > 12 else { return nil }
        return CGRect(origin: point, size: dimensions)
    }
}

func desktopScreenID(_ screen: NSScreen) -> UInt32 {
    (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
}

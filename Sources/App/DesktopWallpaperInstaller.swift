import AppKit
import Foundation

@MainActor
enum DesktopWallpaperInstaller {
    static func applyWinterWallpaper() throws {
        guard let image = NSImage(named: NSImage.Name("WinterNight")),
              let tiff = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiff),
              let jpeg = bitmap.representation(using: .jpeg, properties: [.compressionFactor: 0.9]) else {
            throw WallpaperError.backgroundImageUnavailable
        }

        let appSupport = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        ).appendingPathComponent("Snow World", isDirectory: true)
        try FileManager.default.createDirectory(at: appSupport, withIntermediateDirectories: true)
        // macOS caches wallpapers by path, so a changed image needs a new name.
        let wallpaperURL = appSupport.appendingPathComponent("winter-night-4k-v2.jpg")
        try jpeg.write(to: wallpaperURL, options: .atomic)

        for screen in NSScreen.screens {
            let options = NSWorkspace.shared.desktopImageOptions(for: screen) ?? [:]
            try NSWorkspace.shared.setDesktopImageURL(wallpaperURL, for: screen, options: options)
        }
    }

    private enum WallpaperError: Error {
        case backgroundImageUnavailable
    }
}

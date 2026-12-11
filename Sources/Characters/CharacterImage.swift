import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import Vision

/// Turns a picture into a cutout: no background, no empty margin. Everything happens on this Mac.
enum CharacterImage {
    static let maxPixels = 640
    /// Kept as well for a character drawn big, as a giant.
    static let largePixels = 1600

    static func load(_ url: URL, maxPixels: Int = maxPixels) -> CGImage? {
        CGImageSourceCreateWithURL(url as CFURL, nil).flatMap { load($0, maxPixels: maxPixels) }
    }

    /// A picture carried inside another file, such as a shared character.
    static func load(_ data: Data, maxPixels: Int = maxPixels) -> CGImage? {
        CGImageSourceCreateWithData(data as CFData, nil).flatMap { load($0, maxPixels: maxPixels) }
    }

    private static func load(_ source: CGImageSource, maxPixels: Int) -> CGImage? {
        CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixels,
        ] as CFDictionary)
    }

    /// A smaller copy, for everyday drawing.
    static func shrunk(_ image: CGImage, to maxPixels: Int) -> CGImage? {
        let scale = CGFloat(maxPixels) / CGFloat(max(image.width, image.height))
        guard scale < 1 else { return image }
        let width = max(1, Int((CGFloat(image.width) * scale).rounded()))
        let height = max(1, Int((CGFloat(image.height) * scale).rounded()))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                  space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }

    static func cutout(from image: CGImage) -> CGImage? {
        guard var pixels = Pixels(image) else { return nil }
        if !pixels.hasTransparency, !pixels.removePlainBackground(),
           let subject = subject(of: image), let lifted = Pixels(subject), lifted.hasTransparency {
            pixels = lifted
        }
        return pixels.trimmed()
    }

    /// The main subject of a photo, as found by the system.
    private static func subject(of image: CGImage) -> CGImage? {
        guard #available(macOS 14.0, *) else { return nil }
        let request = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(cgImage: image)
        guard (try? handler.perform([request])) != nil, let result = request.results?.first, !result.allInstances.isEmpty,
              let buffer = try? result.generateMaskedImage(ofInstances: result.allInstances, from: handler, croppedToInstancesExtent: false) else { return nil }
        let picture = CIImage(cvPixelBuffer: buffer)
        return CIContext().createCGImage(picture, from: picture.extent)
    }

    /// Premultiplied RGBA, top row first.
    struct Pixels {
        let width: Int
        let height: Int
        private(set) var data: [UInt8]

        init?(_ image: CGImage) {
            width = image.width
            height = image.height
            data = [UInt8](repeating: 0, count: width * height * 4)
            guard width > 0, height > 0 else { return nil }
            let size = CGRect(x: 0, y: 0, width: width, height: height)
            let isDrawn = data.withUnsafeMutableBytes { bytes -> Bool in
                guard let context = Self.context(bytes.baseAddress, size.width, size.height) else { return false }
                context.draw(image, in: size)
                return true
            }
            guard isDrawn else { return nil }
        }

        private static func context(_ bytes: UnsafeMutableRawPointer?, _ width: CGFloat, _ height: CGFloat) -> CGContext? {
            CGColorSpace(name: CGColorSpace.sRGB).flatMap {
                CGContext(
                    data: bytes, width: Int(width), height: Int(height), bitsPerComponent: 8, bytesPerRow: Int(width) * 4,
                    space: $0, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                )
            }
        }

        func alpha(_ x: Int, _ y: Int) -> UInt8 { data[(y * width + x) * 4 + 3] }

        var hasTransparency: Bool {
            let clear = stride(from: 3, to: data.count, by: 4).lazy.filter { data[$0] < 128 }.count
            return clear * 100 > width * height
        }

        private var border: [Int] {
            (0..<width).flatMap { [$0, (height - 1) * width + $0] } + (0..<height).flatMap { [$0 * width, $0 * width + width - 1] }
        }

        private func distance(_ pixel: Int, _ color: [Int]) -> Int {
            (0..<3).map { abs(Int(data[pixel * 4 + $0]) - color[$0]) }.max() ?? 0
        }

        /// Clears a background of one color, working inward from the edges so that the same color inside an outline stays.
        mutating func removePlainBackground() -> Bool {
            let border = border
            let background = (0..<3).map { channel in border.map { Int(data[$0 * 4 + channel]) }.sorted()[border.count / 2] }
            let plain = border.filter { distance($0, background) < 24 }
            guard plain.count * 10 > border.count * 7 else { return false }

            var isCleared = [Bool](repeating: false, count: width * height)
            var queue = plain
            for pixel in plain { isCleared[pixel] = true }
            var next = 0
            var edge: Set<Int> = []
            while next < queue.count {
                let pixel = queue[next]
                next += 1
                for neighbor in neighbors(of: pixel) where !isCleared[neighbor] {
                    if distance(neighbor, background) < 24 {
                        isCleared[neighbor] = true
                        queue.append(neighbor)
                    } else {
                        edge.insert(neighbor)
                    }
                }
            }
            let cleared = Set(queue).count
            guard cleared * 100 > width * height * 3, cleared * 100 < width * height * 98 else { return false }
            // The outline was blended with the background; take that share out again to avoid a pale rim.
            for pixel in edge where !isCleared[pixel] {
                let opacity = min(1, Double(distance(pixel, background)) / 130)
                for channel in 0..<3 {
                    let color = Double(data[pixel * 4 + channel]) - (1 - opacity) * Double(background[channel])
                    data[pixel * 4 + channel] = UInt8(min(max(color, 0), opacity * 255))
                }
                data[pixel * 4 + 3] = UInt8(opacity * 255)
            }
            for pixel in queue { for channel in 0..<4 { data[pixel * 4 + channel] = 0 } }
            return true
        }

        private func neighbors(of pixel: Int) -> [Int] {
            let x = pixel % width
            var result: [Int] = []
            if x > 0 { result.append(pixel - 1) }
            if x < width - 1 { result.append(pixel + 1) }
            if pixel >= width { result.append(pixel - width) }
            if pixel < width * (height - 1) { result.append(pixel + width) }
            return result
        }

        func trimmed() -> CGImage? {
            var left = width, right = -1, top = height, bottom = -1
            for y in 0..<height {
                for x in 0..<width where alpha(x, y) > 24 {
                    left = min(left, x)
                    right = max(right, x)
                    top = min(top, y)
                    bottom = max(bottom, y)
                }
            }
            guard right - left >= 8, bottom - top >= 8 else { return nil }
            var copy = data
            let image = copy.withUnsafeMutableBytes { Self.context($0.baseAddress, CGFloat(width), CGFloat(height))?.makeImage() }
            return image?.cropping(to: CGRect(x: left, y: top, width: right - left + 1, height: bottom - top + 1))
        }
    }
}

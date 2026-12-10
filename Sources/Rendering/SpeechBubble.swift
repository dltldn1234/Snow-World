import AppKit

/// What a snowman or character says, placed where it covers no window in use.
@MainActor
final class SpeechBubble {
    let layer = CALayer()
    private let shape = CAShapeLayer()
    private let label = CATextLayer()
    private var shownText: String?
    private var size: CGSize = .zero

    init(scale: CGFloat) {
        shape.fillColor = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.97)
        shape.strokeColor = CGColor(srgbRed: 0.35, green: 0.48, blue: 0.64, alpha: 0.5)
        shape.lineWidth = 1
        label.contentsScale = scale
        label.isWrapped = true
        label.alignmentMode = .center
        layer.addSublayer(shape)
        layer.addSublayer(label)
        layer.isHidden = true
    }

    private enum Tail { case down(CGFloat), left, right }

    func update(_ snowman: Snowman, isAway: Bool, behind covers: [CGRect], windows: [CGRect], in screenSize: CGSize) {
        guard let speech = snowman.speech, !isAway else {
            layer.isHidden = true
            shownText = nil
            return
        }
        if shownText != speech.text { layout(speech.text) }
        guard let spot = place(for: snowman, behind: covers, windows: windows, in: screenSize) else {
            layer.isHidden = true
            return
        }
        layer.position = spot.position
        layer.opacity = Float(min(1, speech.remaining / 0.25))
        layer.isHidden = false
        draw(tail: spot.tail)
    }

    /// Above the head if that covers no window, otherwise beside the snowman, otherwise nowhere.
    private func place(for snowman: Snowman, behind covers: [CGRect], windows: [CGRect], in screenSize: CGSize) -> (position: CGPoint, tail: Tail)? {
        let width = size.width, height = size.height
        let half = width / 2 + 6
        let isCharacter = snowman.character != nil
        let aboveX = min(max(snowman.position.x, half), max(half, screenSize.width - half))
        let tailX = min(max(snowman.position.x - aboveX, -width / 2 + 14), width / 2 - 14)
        var places: [(position: CGPoint, tail: Tail)] = [
            (CGPoint(x: aboveX, y: snowman.position.y + snowman.height + (isCharacter ? 4 : snowman.radius * 0.55) + 9), .down(tailX)),
        ]
        let aside = snowman.radius * (isCharacter ? 1.05 : 1.75) + 10 + width / 2
        for level in [0.8, 0.5, 0.25] as [CGFloat] {
            let y = snowman.position.y + snowman.height * level - height / 2
            places.append((CGPoint(x: snowman.position.x + aside, y: y), .left))
            places.append((CGPoint(x: snowman.position.x - aside, y: y), .right))
        }
        let screen = CGRect(x: 4, y: 0, width: screenSize.width - 8, height: screenSize.height - 28)
        func fits(_ place: (position: CGPoint, tail: Tail), _ obstacles: [CGRect]) -> Bool {
            let box = CGRect(x: place.position.x - width / 2, y: place.position.y, width: width, height: height)
            return screen.contains(box) && !obstacles.contains { $0.intersects(box) }
        }
        // Background windows are worth avoiding too, but only those in front rule a place out.
        return places.first { fits($0, windows) } ?? places.first { fits($0, covers + windows.prefix(1)) }
    }

    private func layout(_ text: String) {
        shownText = text
        let base = NSFont.systemFont(ofSize: 13, weight: .semibold)
        let font = base.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: 13) } ?? base
        let string = NSAttributedString(string: text, attributes: [
            .font: font, .foregroundColor: NSColor(srgbRed: 0.14, green: 0.2, blue: 0.3, alpha: 1),
        ])
        let fit = string.boundingRect(with: CGSize(width: 200, height: 200), options: [.usesLineFragmentOrigin, .usesFontLeading])
        let textSize = CGSize(width: ceil(fit.width) + 4, height: ceil(fit.height) + 2)
        size = CGSize(width: max(44, textSize.width + 22), height: textSize.height + 14)
        label.string = string
        label.frame = CGRect(x: -textSize.width / 2, y: 7, width: textSize.width, height: textSize.height)
    }

    private func draw(tail: Tail) {
        let left = -size.width / 2, right = size.width / 2, top = size.height
        let corner = min(13, top / 2 - 0.5)
        let body = CGPath(roundedRect: CGRect(x: left, y: 0, width: right - left, height: top), cornerWidth: corner, cornerHeight: corner, transform: nil)
        let point = CGMutablePath()
        switch tail {
        case .down(let x): point.addLines(between: [CGPoint(x: x - 6, y: 1), CGPoint(x: x, y: -8), CGPoint(x: x + 6, y: 1)])
        case .left: point.addLines(between: [CGPoint(x: left + 1, y: top / 2 + 5), CGPoint(x: left - 8, y: top / 2), CGPoint(x: left + 1, y: top / 2 - 5)])
        case .right: point.addLines(between: [CGPoint(x: right - 1, y: top / 2 + 5), CGPoint(x: right + 8, y: top / 2), CGPoint(x: right - 1, y: top / 2 - 5)])
        }
        point.closeSubpath()
        shape.path = body.union(point)
    }
}

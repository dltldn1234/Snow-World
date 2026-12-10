import AppKit

/// A wrapped present: parachute in the air, an inviting wiggle on the ground, confetti when opened.
@MainActor
final class GiftLayer {
    let clip = ClippedLayer()
    private let figure = CALayer()
    private let parachute = CALayer()
    private let lid = CALayer()
    private let confetti: [CALayer]

    private static let palettes: [(paper: CGColor, shade: CGColor, ribbon: CGColor)] = [
        (color(0.84, 0.16, 0.2), color(0.7, 0.1, 0.15), color(1, 0.86, 0.45)),
        (color(0.13, 0.52, 0.36), color(0.08, 0.41, 0.28), color(0.95, 0.27, 0.3)),
        (color(0.2, 0.43, 0.78), color(0.14, 0.33, 0.64), color(0.96, 0.98, 1)),
        (color(0.56, 0.34, 0.76), color(0.45, 0.25, 0.64), color(1, 0.78, 0.86)),
    ]

    private static func color(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat) -> CGColor {
        CGColor(srgbRed: red, green: green, blue: blue, alpha: 1)
    }

    init(id: Int) {
        let colors = Self.palettes[id % Self.palettes.count]
        confetti = (0..<26).map { index in
            let piece = CALayer()
            let palette = Self.palettes[index % Self.palettes.count]
            piece.backgroundColor = index.isMultiple(of: 2) ? palette.ribbon : palette.paper
            piece.bounds = CGRect(x: 0, y: 0, width: 5, height: 8)
            piece.cornerRadius = 1
            piece.opacity = 0
            return piece
        }

        addParachute(colors.paper)
        figure.addSublayer(parachute)
        // Box 40 wide and 28 high; the lid sits on top of it.
        add(CGPath(roundedRect: CGRect(x: -20, y: 0, width: 40, height: 29), cornerWidth: 2.5, cornerHeight: 2.5, transform: nil), colors.paper, to: figure)
        add(CGPath(rect: CGRect(x: -20, y: 25, width: 40, height: 3), transform: nil), colors.shade, to: figure)
        add(CGPath(rect: CGRect(x: -4, y: 0, width: 8, height: 28), transform: nil), colors.ribbon, to: figure)

        add(CGPath(roundedRect: CGRect(x: -23, y: 0, width: 46, height: 9), cornerWidth: 2.5, cornerHeight: 2.5, transform: nil), colors.paper, to: lid)
        add(CGPath(rect: CGRect(x: -4, y: 0, width: 8, height: 9), transform: nil), colors.ribbon, to: lid)
        for side in [-1, 1] as [CGFloat] {
            let loop = CGMutablePath()
            loop.move(to: CGPoint(x: 0, y: 9))
            loop.addCurve(to: CGPoint(x: 0, y: 9), control1: CGPoint(x: side * 24, y: 8), control2: CGPoint(x: side * 13, y: 27))
            add(loop, colors.ribbon, to: lid)
        }
        add(CGPath(ellipseIn: CGRect(x: -3.5, y: 7, width: 7, height: 6), transform: nil), colors.ribbon, to: lid)
        figure.addSublayer(lid)
        clip.layer.addSublayer(figure)
        for piece in confetti { clip.layer.addSublayer(piece) }
    }

    private func add(_ path: CGPath, _ color: CGColor, to parent: CALayer) {
        let shape = CAShapeLayer()
        shape.path = path
        shape.fillColor = color
        parent.addSublayer(shape)
    }

    /// Anchored at the bow, so it can fold down onto the box.
    private func addParachute(_ color: CGColor) {
        let white = Self.color(0.97, 0.98, 1)
        let strings = CGMutablePath()
        for x in [-34, -11, 11, 34] as [CGFloat] {
            strings.move(to: .zero)
            strings.addLine(to: CGPoint(x: x, y: 40))
        }
        let lines = CAShapeLayer()
        lines.path = strings
        lines.strokeColor = CGColor(srgbRed: 0.85, green: 0.9, blue: 0.96, alpha: 0.85)
        lines.lineWidth = 0.8
        parachute.addSublayer(lines)
        // Nested domes of shrinking width leave curved stripes.
        for (width, paint) in [(34, color), (22.5, white), (11, color)] as [(CGFloat, CGColor)] {
            let dome = CGMutablePath()
            dome.move(to: CGPoint(x: -width, y: 40))
            dome.addCurve(to: CGPoint(x: width, y: 40), control1: CGPoint(x: -width, y: 79), control2: CGPoint(x: width, y: 79))
            dome.addQuadCurve(to: CGPoint(x: -width, y: 40), control: CGPoint(x: 0, y: 45))
            add(dome, paint, to: parachute)
        }
        parachute.position = CGPoint(x: 0, y: 38)
    }

    func update(_ gift: Gift, isAway: Bool, behind covers: [CGRect]) {
        clip.layer.isHidden = isAway
        clip.update(box: CGRect(x: gift.position.x - 130, y: gift.position.y - 10, width: 260, height: 230), behind: covers)

        let opened = gift.opening.map { $0 - Gift.rattle }
        var tilt: CGFloat = 0, hop: CGFloat = 0
        if gift.support == nil {
            tilt = gift.hasParachute ? 0.13 * sin(gift.age * 1.8 + 1) : 0.1 * sin(gift.age * 12)
        } else if let time = gift.opening, time < Gift.rattle {
            let strength = time / Gift.rattle
            tilt = 0.16 * strength * sin(time * 48)
            hop = 3 * strength * abs(sin(time * 24))
        } else if opened == nil {
            // Now and then it hops, as if something inside wants out.
            let beat = gift.landedTime.truncatingRemainder(dividingBy: 4.5) - 3.6
            if beat > 0 {
                tilt = 0.09 * sin(beat * 28) * (1 - beat / 0.9)
                hop = 4 * abs(sin(beat * 14)) * (1 - beat / 0.9)
            }
        }
        let grow = min(1, 0.3 + gift.age * 3)
        figure.position = CGPoint(x: gift.position.x, y: gift.position.y + hop)
        figure.setAffineTransform(CGAffineTransform(rotationAngle: tilt).scaledBy(x: grow, y: grow))

        let folded = gift.hasParachute ? 0 : min(gift.landedTime / 0.5, 1)
        // Stays hidden once folded, even if the present falls again.
        parachute.opacity = Float(1 - folded)
        parachute.setAffineTransform(CGAffineTransform(rotationAngle: -folded * 0.9).scaledBy(x: 1 + folded * 0.2, y: 1 - folded * 0.8))
        if folded >= 1 { parachute.isHidden = true }

        let flight = max(0, opened ?? 0)
        lid.position = CGPoint(x: 58 * flight, y: 27 + 300 * flight - 420 * flight * flight)
        lid.setAffineTransform(CGAffineTransform(rotationAngle: -5 * flight))
        figure.opacity = Float(min(1, max(0, (Gift.farewell - flight) / 0.4)))
        for (index, piece) in confetti.enumerated() {
            guard let opened, opened > 0 else { piece.opacity = 0; continue }
            let spread = CGFloat(index) / CGFloat(confetti.count - 1) * 2 - 1
            let kick = 200 + CGFloat((index * 37) % 120)
            piece.opacity = Float(min(1, max(0, (Gift.farewell - opened) / 0.5)))
            piece.position = CGPoint(
                x: gift.position.x + spread * 105 * (1 - exp(-2.6 * opened)) + 4 * sin(opened * 9 + CGFloat(index)),
                y: gift.position.y + 30 + kick * opened - 230 * opened * opened
            )
            piece.setAffineTransform(CGAffineTransform(rotationAngle: opened * (4 + CGFloat(index % 5))).scaledBy(x: 1, y: cos(opened * 11 + CGFloat(index))))
        }
    }
}

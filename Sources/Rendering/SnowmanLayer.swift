import AppKit

/// One snowman and its speech bubble. Drawn for a body radius of 30, then scaled.
@MainActor
final class SnowmanLayer {
    let figure = CALayer()
    let bubble = CALayer()

    private static let unit: CGFloat = 30
    private let head = CALayer()
    private let face = CALayer()
    private let nose = CAShapeLayer()
    private let eyes: [CAShapeLayer]
    private let mouth = CAShapeLayer()
    private let arms: [CAShapeLayer]
    private let bubbleShape = CAShapeLayer()
    private let bubbleText = CATextLayer()
    private var shownText: String?
    private var bubbleSize: CGSize = .zero
    private var facing: CGFloat = 0

    private static let dark = CGColor(srgbRed: 0.13, green: 0.15, blue: 0.2, alpha: 1)
    private static let wood = CGColor(srgbRed: 0.36, green: 0.24, blue: 0.16, alpha: 1)
    private static let scarves = [
        CGColor(srgbRed: 0.84, green: 0.2, blue: 0.22, alpha: 1), CGColor(srgbRed: 0.18, green: 0.48, blue: 0.82, alpha: 1),
        CGColor(srgbRed: 0.16, green: 0.6, blue: 0.4, alpha: 1), CGColor(srgbRed: 0.95, green: 0.66, blue: 0.18, alpha: 1),
        CGColor(srgbRed: 0.56, green: 0.34, blue: 0.78, alpha: 1),
    ]

    init(id: Int, scale: CGFloat) {
        let unit = Self.unit
        eyes = [CAShapeLayer(), CAShapeLayer()]
        arms = [CAShapeLayer(), CAShapeLayer()]
        let scarf = Self.scarves[id % Self.scarves.count]
        let middleY = unit * 2.46, headY = unit * 3.56, headRadius = unit * 0.54

        for (index, arm) in arms.enumerated() {
            let side: CGFloat = index == 0 ? -1 : 1
            let path = CGMutablePath()
            path.move(to: .zero)
            path.addLine(to: CGPoint(x: side * 27, y: 13))
            path.move(to: CGPoint(x: side * 18, y: 8.7))
            path.addLine(to: CGPoint(x: side * 22, y: 18))
            path.move(to: CGPoint(x: side * 20, y: 9.6))
            path.addLine(to: CGPoint(x: side * 28, y: 6))
            arm.path = path
            arm.strokeColor = Self.wood
            arm.lineWidth = 2.4
            arm.lineCap = .round
            arm.position = CGPoint(x: side * unit * 0.6, y: middleY + 3)
            figure.addSublayer(arm)
        }
        Self.addBall(to: figure, center: CGPoint(x: 0, y: unit), radius: unit)
        Self.addBall(to: figure, center: CGPoint(x: 0, y: middleY), radius: unit * 0.74)
        for y in [middleY + 5, middleY - 5, unit * 1.45] { figure.addSublayer(Self.dot(at: CGPoint(x: 0, y: y), radius: 2, color: Self.dark)) }

        let neckY = unit * 3.06
        let wrap = CAShapeLayer()
        let wrapPath = CGMutablePath()
        wrapPath.addRoundedRect(in: CGRect(x: 4, y: neckY - 19, width: 7.5, height: 20), cornerWidth: 2.5, cornerHeight: 2.5)
        wrapPath.addRoundedRect(in: CGRect(x: -16, y: neckY - 4, width: 32, height: 8.5), cornerWidth: 4.2, cornerHeight: 4.2)
        wrap.path = wrapPath
        wrap.fillColor = scarf

        // The head turns about the neck.
        head.position = CGPoint(x: 0, y: neckY)
        figure.addSublayer(head)
        figure.addSublayer(wrap)
        let headCenter = CGPoint(x: 0, y: headY - neckY)
        Self.addBall(to: head, center: headCenter, radius: headRadius)
        face.position = headCenter
        head.addSublayer(face)
        for (index, eye) in eyes.enumerated() {
            eye.path = CGPath(ellipseIn: CGRect(x: -1.9, y: -2.2, width: 3.8, height: 4.4), transform: nil)
            eye.fillColor = Self.dark
            eye.position = CGPoint(x: index == 0 ? -5.5 : 5.5, y: 4)
            face.addSublayer(eye)
        }
        mouth.fillColor = nil
        mouth.strokeColor = Self.dark
        mouth.lineWidth = 1.5
        mouth.lineCap = .round
        face.addSublayer(mouth)
        nose.fillColor = CGColor(srgbRed: 0.97, green: 0.5, blue: 0.14, alpha: 1)
        face.addSublayer(nose)
        addHat(style: id % 3, color: scarf, top: headCenter.y + headRadius)

        bubbleShape.fillColor = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.97)
        bubbleShape.strokeColor = CGColor(srgbRed: 0.35, green: 0.48, blue: 0.64, alpha: 0.5)
        bubbleShape.lineWidth = 1
        bubbleText.contentsScale = scale
        bubbleText.isWrapped = true
        bubbleText.alignmentMode = .center
        bubble.addSublayer(bubbleShape)
        bubble.addSublayer(bubbleText)
        bubble.isHidden = true
    }

    func removeFromSuperlayers() {
        figure.removeFromSuperlayer()
        bubble.removeFromSuperlayer()
    }

    func update(_ snowman: Snowman, isHidden: Bool, in size: CGSize) {
        figure.isHidden = isHidden
        let time = snowman.age
        let isTalking = snowman.speech != nil
        facing += (snowman.facing - facing) * 0.12

        // Pops into being, then breathes slightly.
        let pop = min(time / 0.5, 1) - 1
        let grow = max(0.01, 1 + 2.7 * pop * pop * pop + 1.7 * pop * pop)
        let breath = 1 + 0.012 * sin(time * 2.2)
        let scale = snowman.radius / Self.unit * grow
        let sway = snowman.support == nil ? 0.12 * sin(time * 11) : 0
        figure.position = snowman.position
        figure.setAffineTransform(CGAffineTransform(rotationAngle: sway).scaledBy(x: scale / breath, y: scale * breath))

        head.setAffineTransform(CGAffineTransform(rotationAngle: -facing * 0.05 + (isTalking ? 0.06 * sin(time * 7) : 0.015 * sin(time * 1.3))))
        face.position.x = facing * 4
        let wave: CGFloat = snowman.support == nil ? 0.6 + 0.3 * sin(time * 16) : isTalking ? 0.2 + 0.28 * sin(time * 6) : 0.03 * sin(time * 1.7)
        arms[0].setAffineTransform(CGAffineTransform(rotationAngle: -wave))
        arms[1].setAffineTransform(CGAffineTransform(rotationAngle: wave))

        let blinks = (time + snowman.radius).truncatingRemainder(dividingBy: 3.7) < 0.13
        for eye in eyes { eye.setAffineTransform(CGAffineTransform(scaleX: 1, y: blinks ? 0.12 : 1)) }

        let tip = facing * 13
        let carrot = CGMutablePath()
        // Wound the same way as the circle on either side, so the overlap stays filled.
        carrot.move(to: CGPoint(x: 0, y: tip > 0 ? -2.6 : 2.4))
        carrot.addLine(to: CGPoint(x: tip, y: -1.4))
        carrot.addLine(to: CGPoint(x: 0, y: tip > 0 ? 2.4 : -2.6))
        carrot.closeSubpath()
        carrot.addEllipse(in: CGRect(x: -2.6, y: -2.7, width: 5.2, height: 5.2))
        nose.path = carrot

        let opening: CGFloat = isTalking ? 1.5 + 1.5 * abs(sin(time * 10)) : 0
        let smile = CGMutablePath()
        smile.move(to: CGPoint(x: -4.5, y: -6))
        smile.addQuadCurve(to: CGPoint(x: 4.5, y: -6), control: CGPoint(x: 0, y: -10 - opening))
        if opening > 0 { smile.addQuadCurve(to: CGPoint(x: -4.5, y: -6), control: CGPoint(x: 0, y: -8)) }
        mouth.path = smile
        mouth.fillColor = opening > 0 ? Self.dark : nil

        updateBubble(snowman, isHidden: isHidden, in: size)
    }

    private func updateBubble(_ snowman: Snowman, isHidden: Bool, in size: CGSize) {
        guard let speech = snowman.speech, !isHidden else {
            bubble.isHidden = true
            shownText = nil
            return
        }
        let anchor = CGPoint(x: snowman.position.x, y: snowman.position.y + snowman.height + snowman.radius * 0.55)
        if shownText != speech.text { layoutBubble(speech.text) }
        let half = bubbleSize.width / 2 + 6
        let x = min(max(anchor.x, half), max(half, size.width - half))
        // Beside the head instead of above it when there is no room at the top.
        let y = min(anchor.y + 9, size.height - bubbleSize.height - 46)
        bubble.position = CGPoint(x: x, y: y)
        bubble.opacity = Float(min(1, speech.remaining / 0.25))
        bubble.isHidden = false
        drawBubble(tailX: min(max(anchor.x - x, -bubbleSize.width / 2 + 14), bubbleSize.width / 2 - 14))
    }

    private func layoutBubble(_ text: String) {
        shownText = text
        let base = NSFont.systemFont(ofSize: 13, weight: .semibold)
        let font = base.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: 13) } ?? base
        let string = NSAttributedString(string: text, attributes: [
            .font: font, .foregroundColor: NSColor(srgbRed: 0.14, green: 0.2, blue: 0.3, alpha: 1),
        ])
        let fit = string.boundingRect(with: CGSize(width: 200, height: 200), options: [.usesLineFragmentOrigin, .usesFontLeading])
        let textSize = CGSize(width: ceil(fit.width) + 4, height: ceil(fit.height) + 2)
        bubbleSize = CGSize(width: max(44, textSize.width + 22), height: textSize.height + 14)
        bubbleText.string = string
        bubbleText.frame = CGRect(x: -textSize.width / 2, y: 7, width: textSize.width, height: textSize.height)
    }

    private func drawBubble(tailX: CGFloat) {
        let left = -bubbleSize.width / 2, right = bubbleSize.width / 2, top = bubbleSize.height
        let corner = min(13, top / 2)
        let path = CGMutablePath()
        path.move(to: CGPoint(x: tailX - 6, y: 0))
        path.addLine(to: CGPoint(x: tailX, y: -8))
        path.addLine(to: CGPoint(x: tailX + 6, y: 0))
        path.addArc(tangent1End: CGPoint(x: right, y: 0), tangent2End: CGPoint(x: right, y: top), radius: corner)
        path.addArc(tangent1End: CGPoint(x: right, y: top), tangent2End: CGPoint(x: left, y: top), radius: corner)
        path.addArc(tangent1End: CGPoint(x: left, y: top), tangent2End: CGPoint(x: left, y: 0), radius: corner)
        path.addArc(tangent1End: CGPoint(x: left, y: 0), tangent2End: CGPoint(x: tailX - 6, y: 0), radius: corner)
        path.closeSubpath()
        bubbleShape.path = path
    }

    private func addHat(style: Int, color: CGColor, top: CGFloat) {
        let hat = CAShapeLayer(), band = CAShapeLayer()
        let shape = CGMutablePath(), trim = CGMutablePath()
        switch style {
        case 0: // Top hat
            shape.addRoundedRect(in: CGRect(x: -15, y: top - 5, width: 30, height: 4), cornerWidth: 2, cornerHeight: 2)
            shape.addRoundedRect(in: CGRect(x: -9.5, y: top - 3, width: 19, height: 17), cornerWidth: 2, cornerHeight: 2)
            trim.addRect(CGRect(x: -9.5, y: top - 1, width: 19, height: 4))
            hat.fillColor = Self.dark
            band.fillColor = color
        case 1: // Knitted hat with a bobble
            shape.move(to: CGPoint(x: -13, y: top - 5))
            shape.addCurve(to: CGPoint(x: 13, y: top - 5), control1: CGPoint(x: -11, y: top + 15), control2: CGPoint(x: 11, y: top + 15))
            shape.closeSubpath()
            trim.addRoundedRect(in: CGRect(x: -14.5, y: top - 8, width: 29, height: 6), cornerWidth: 3, cornerHeight: 3)
            trim.addEllipse(in: CGRect(x: -4.5, y: top + 7, width: 9, height: 9))
            hat.fillColor = color
            band.fillColor = CGColor(srgbRed: 1, green: 0.97, blue: 0.92, alpha: 1)
        default: // Earmuffs
            shape.addArc(center: CGPoint(x: 0, y: top - 16), radius: 18, startAngle: 0, endAngle: .pi, clockwise: false)
            trim.addEllipse(in: CGRect(x: -22, y: top - 22, width: 9, height: 13))
            trim.addEllipse(in: CGRect(x: 13, y: top - 22, width: 9, height: 13))
            hat.fillColor = nil
            hat.strokeColor = Self.dark
            hat.lineWidth = 2.4
            band.fillColor = color
        }
        hat.path = shape
        band.path = trim
        head.addSublayer(hat)
        head.addSublayer(band)
    }

    private static func addBall(to parent: CALayer, center: CGPoint, radius: CGFloat) {
        for image in [SnowLayerView.ballTexture, SnowLayerView.ballShading] {
            let layer = CALayer()
            layer.contents = image
            layer.bounds = CGRect(x: 0, y: 0, width: radius * 2, height: radius * 2)
            layer.position = center
            parent.addSublayer(layer)
        }
    }

    private static func dot(at center: CGPoint, radius: CGFloat, color: CGColor) -> CAShapeLayer {
        let layer = CAShapeLayer()
        layer.path = CGPath(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2), transform: nil)
        layer.fillColor = color
        return layer
    }
}

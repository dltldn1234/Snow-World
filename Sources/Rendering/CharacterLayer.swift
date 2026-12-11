import AppKit

/// A walking picture and its speech bubble. One still image is brought to life by tilting, bouncing and squashing it.
@MainActor
final class CharacterLayer {
    let clip = ClippedLayer()
    let bubble: SpeechBubble
    private let picture = CALayer()
    private let hearts: [CAShapeLayer]
    private var turn: CGFloat = 1
    private var stride: CGFloat = 0
    private var lastAge: CGFloat = 0

    init(scale: CGFloat) {
        bubble = SpeechBubble(scale: scale)
        hearts = (0..<3).map { _ in
            let heart = CAShapeLayer()
            heart.path = SnowmanLayer.heartPath
            heart.fillColor = SnowmanLayer.heartColor
            heart.opacity = 0
            return heart
        }
        picture.anchorPoint = CGPoint(x: 0.5, y: 0)
        picture.contentsGravity = .resize
        picture.minificationFilter = .trilinear
        clip.layer.addSublayer(picture)
        for heart in hearts { clip.layer.addSublayer(heart) }
    }

    func removeFromSuperlayers() {
        clip.layer.removeFromSuperlayer()
        bubble.layer.removeFromSuperlayer()
    }

    func update(_ snowman: Snowman, image: CGImage?, isFlipped: Bool, isAway: Bool, behind covers: [CGRect], windows: [CGRect], in size: CGSize) {
        guard let own = snowman.character?.size else { return }
        let body = CGSize(width: own.width * snowman.scale, height: own.height * snowman.scale)
        clip.layer.isHidden = isAway
        let reach = max(body.width, body.height) * 0.9 + 20
        clip.update(
            box: CGRect(x: snowman.position.x - reach, y: snowman.position.y - 12, width: reach * 2, height: body.height * 1.6 + 60),
            behind: covers
        )
        if picture.contents == nil || (picture.contents as! CGImage?) !== image { picture.contents = image }
        picture.bounds = CGRect(origin: .zero, size: body)

        let time = snowman.age
        let dt = min(max(time - lastAge, 0), 0.1)
        lastAge = time
        let isAirborne = snowman.support == nil
        let isWalking = !isAirborne && snowman.pace != 0
        stride += isWalking ? abs(snowman.pace) * 9 * dt : 0
        // Turns around like a sheet of paper.
        if snowman.facing != 0 { turn += ((snowman.facing > 0 ? 1 : -1) - turn) * (1 - exp(-10 * dt)) }
        let mirrored = (abs(turn) < 0.08 ? 0.08 * (turn < 0 ? -1 : 1) : turn) * (isFlipped ? -1 : 1)

        var tilt: CGFloat = 0, lift: CGFloat = 0, squash: CGFloat = 0.012 * sin(time * 2.4)
        if isAirborne {
            tilt = 0.16 * sin(time * 9)
            squash = -0.05
        } else if snowman.stun > 0 {
            // Flattened on impact, then shakes the snow off.
            let passed = 1 - snowman.stun / Snowman.stunDuration
            squash = 0.34 * exp(-5 * passed) * cos(passed * 13)
            lift = -body.height * 0.02 * (1 - passed)
            tilt = passed > 0.5 ? 0.09 * sin(time * 30) * (1 - passed) * 2 : 0
        } else if isWalking {
            tilt = 0.09 * sin(stride)
            lift = abs(sin(stride)) * body.height * 0.045
        } else if snowman.cheer > 0 {
            let cheered = 1 - snowman.cheer / Snowman.cheerDuration
            lift = abs(sin(cheered * .pi * 4)) * (1 - cheered * 0.5) * body.height * 0.16
        } else if snowman.speech != nil {
            squash = 0.03 * sin(time * 11)
            tilt = 0.035 * sin(time * 5)
        } else if snowman.isListening {
            tilt = 0.05 * sin(time * 3)
        }
        picture.position = CGPoint(x: snowman.position.x, y: snowman.position.y + lift)
        picture.setAffineTransform(CGAffineTransform(rotationAngle: tilt).scaledBy(x: mirrored * (1 + squash), y: 1 - squash))

        let cheered = 1 - snowman.cheer / Snowman.cheerDuration
        for (index, heart) in hearts.enumerated() {
            let progress = min(max(cheered * 1.4 - CGFloat(index) * 0.2, 0), 1)
            heart.opacity = snowman.cheer > 0 && !isAirborne ? Float(sin(progress * .pi)) : 0
            heart.position = CGPoint(
                x: snowman.position.x + CGFloat(index - 1) * 16 + 4 * sin(progress * 6),
                y: snowman.position.y + body.height * 1.08 + progress * 30
            )
        }
        bubble.update(snowman, isAway: isAway, behind: covers, windows: windows, in: size)
    }
}

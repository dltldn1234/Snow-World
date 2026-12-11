import AppKit
import SwiftUI

/// Draws a `SnowSimulation` with Core Animation, so moving a pile costs the GPU a translation, not a redraw.
final class SnowLayerView: NSView {
    let simulation: SnowSimulation
    /// Supplies the current surfaces each frame, in this view's coordinates.
    var surfaces: () -> [SnowSurface] = { [] }
    /// Lets the mouse roll snow, for a click-through overlay window.
    var isInView: (() -> Bool)?
    var rollsSnow = false

    private final class PileLayer {
        let body = CAShapeLayer()
        let shade = CAShapeLayer()
        var revision = -1
        var surface: SnowSurface?
    }

    @MainActor
    private final class BallLayer {
        let clip = ClippedLayer()
        let texture = CALayer()
        let shading = CALayer()
    }

    private var ballLayers: [Int: BallLayer] = [:]
    private var slabLayers: [Int: (clip: ClippedLayer, piece: PileLayer)] = [:]
    private var snowmanLayers: [Int: SnowmanLayer] = [:]
    private var giftLayers: [Int: GiftLayer] = [:]
    private var characterLayers: [Int: CharacterLayer] = [:]
    /// The picture of a character, and whether it faces left.
    var characterImage: (String, Bool) -> (image: CGImage, isFlipped: Bool)? = { _, _ in nil }
    private let bubbleContainer = CALayer()
    private var flakeLayers: [CALayer] = []
    private var pileLayers: [String: PileLayer] = [:]
    private let pileContainer = CALayer()
    private let flakeContainer = CALayer()
    private var link: AnyObject?
    private var timer: Timer?
    private var lastFrame: CFTimeInterval?

    init(simulation: SnowSimulation) {
        self.simulation = simulation
        super.init(frame: CGRect(origin: .zero, size: simulation.size))
        wantsLayer = true
        layer?.masksToBounds = true
        layer?.addSublayer(pileContainer)
        layer?.addSublayer(flakeContainer)
        layer?.addSublayer(bubbleContainer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        stop()
        if window != nil { start() }
    }

    private func start() {
        if #available(macOS 14.0, *) {
            let link = displayLink(target: self, selector: #selector(frameFired))
            link.add(to: .main, forMode: .common)
            self.link = link
        } else {
            let timer = Timer(timeInterval: 1.0 / 60, target: self, selector: #selector(frameFired), userInfo: nil, repeats: true)
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        }
    }

    private func stop() {
        if #available(macOS 14.0, *) { (link as? CADisplayLink)?.invalidate() }
        link = nil
        timer?.invalidate()
        timer = nil
        lastFrame = nil
    }

    @objc private func frameFired() {
        guard let window, window.isVisible, bounds.width > 0,
              isInView?() ?? window.occlusionState.contains(.visible) else {
            // The snow waits behind a full-screen app.
            lastFrame = nil
            if isInView != nil, layer?.isHidden == false {
                layer?.isHidden = true
                simulation.pointer = nil
                window?.ignoresMouseEvents = true
            }
            return
        }
        if layer?.isHidden == true { layer?.isHidden = false }
        let now = frameTime
        defer { lastFrame = now }
        guard let lastFrame else { return }
        simulation.size = bounds.size
        simulation.isMouseDown = NSEvent.pressedMouseButtons & 1 != 0
        updatePointer()
        updateFrameRate()
        simulation.step(now - lastFrame, surfaces: surfaces())
        render()
    }

    /// The window takes clicks only while the pointer is on rollable snow or a ball; all others pass through.
    private func updatePointer() {
        guard rollsSnow, let window else {
            if simulation.pointer != nil { simulation.pointer = nil; window?.ignoresMouseEvents = true }
            return
        }
        let location = convert(window.convertPoint(fromScreen: NSEvent.mouseLocation), from: nil)
        let isPressed = NSEvent.pressedMouseButtons & 1 != 0
        if !isPressed {
            let passesThrough = !simulation.canGrab(at: location)
            if window.ignoresMouseEvents != passesThrough { window.ignoresMouseEvents = passesThrough }
        }
        // A press that began elsewhere belongs to another app, even if it is dragged across snow.
        simulation.pointer = SnowPointer(position: location, isPressed: isPressed && !window.ignoresMouseEvents)
    }

    /// When this frame will be on screen. The time of the call varies, which would make fast things judder.
    private var frameTime: CFTimeInterval {
        if #available(macOS 14.0, *), let link = link as? CADisplayLink { return link.targetTimestamp }
        return CACurrentMediaTime()
    }

    /// Full refresh rate only while something moves fast or is being dragged, to save energy.
    private func updateFrameRate() {
        guard #available(macOS 14.0, *), let link = link as? CADisplayLink else { return }
        let isFast = NSEvent.pressedMouseButtons != 0 || simulation.hasFastMotion
        let rate: Float = isFast ? 120 : 60
        if link.preferredFrameRateRange.preferred != rate {
            link.preferredFrameRateRange = CAFrameRateRange(minimum: isFast ? 80 : 30, maximum: rate, preferred: rate)
        }
    }

    private func render() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        renderPiles()
        renderSlabs()
        renderBalls()
        renderSnowmen()
        renderGifts()
        renderParticles()
        // The screen shakes for a moment as a giant stands up.
        let quake = simulation.quake / SnowSimulation.quakeDuration
        let shake = quake > 0 ? sin(simulation.quake * 70) * 7 * quake : 0
        if layer?.sublayerTransform.m41 != shake { layer?.sublayerTransform = CATransform3DMakeTranslation(shake, 0, 0) }
        CATransaction.commit()
    }

    private func renderParticles() {
        let particles = simulation.particles
        let windows = simulation.windows
        while flakeLayers.count < particles.count {
            let layer = CALayer()
            layer.contents = Self.flakeImage
            flakeContainer.addSublayer(layer)
            flakeLayers.append(layer)
        }
        for (index, layer) in flakeLayers.enumerated() {
            guard index < particles.count else {
                if !layer.isHidden { layer.isHidden = true }
                continue
            }
            let particle = particles[index]
            let diameter = particle.radius * 2.6
            // Snow falls behind windows. Thrown clumps may cross the ones in the background, never the one in use.
            let covers = particle.isClump ? windows.prefix(1) : windows[...]
            layer.isHidden = covers.contains { $0.contains(particle.position) }
            if layer.isHidden { continue }
            layer.position = particle.position
            if layer.bounds.width != diameter { layer.bounds = CGRect(x: 0, y: 0, width: diameter, height: diameter) }
            layer.opacity = particle.isClump ? 1 : Float(min(0.95, 0.4 + particle.radius * 0.17))
        }
    }

    private func renderBalls() {
        let ids = Set(simulation.balls.map(\.id))
        for (id, layers) in ballLayers where !ids.contains(id) {
            layers.clip.layer.removeFromSuperlayer()
            ballLayers[id] = nil
        }
        for ball in simulation.balls {
            let layers = ballLayers[ball.id] ?? makeBallLayer(ball.id)
            let base = simulation.base(of: ball)
            let isHeld = ball.id == simulation.heldBall
            layers.clip.layer.isHidden = !isHeld && base.map(simulation.away.contains) == true
            layers.clip.layer.zPosition = isHeld ? 1 : 0
            let reach = ball.radius + 2
            let box = CGRect(x: ball.position.x - reach, y: ball.position.y - reach, width: reach * 2, height: reach * 2)
            layers.clip.update(box: box, behind: isHeld ? [] : simulation.cover(for: base))
            let bounds = CGRect(x: 0, y: 0, width: ball.radius * 2, height: ball.radius * 2)
            for layer in [layers.texture, layers.shading] {
                layer.bounds = bounds
                layer.position = ball.position
            }
            // Only the surface turns; the light stays where it is.
            layers.texture.setAffineTransform(CGAffineTransform(rotationAngle: ball.rotation))
        }
    }

    private func renderSnowmen() {
        let ids = Set(simulation.snowmen.map(\.id))
        for (id, layer) in snowmanLayers where !ids.contains(id) {
            layer.removeFromSuperlayers()
            snowmanLayers[id] = nil
        }
        for (id, layer) in characterLayers where !ids.contains(id) {
            layer.removeFromSuperlayers()
            characterLayers[id] = nil
        }
        for snowman in simulation.snowmen {
            if let character = snowman.character {
                renderCharacter(snowman, character)
                continue
            }
            let layer = snowmanLayers[snowman.id] ?? {
                let new = SnowmanLayer(id: snowman.id, scale: window?.backingScaleFactor ?? 2)
                pileContainer.addSublayer(new.clip.layer)
                bubbleContainer.addSublayer(new.bubble.layer)
                snowmanLayers[snowman.id] = new
                return new
            }()
            let isHeld = snowman.id == simulation.heldSnowman
            layer.update(
                snowman, isAway: !isHeld && snowman.support.map(simulation.away.contains) == true,
                behind: isHeld ? [] : simulation.cover(for: snowman.support), windows: simulation.windows, in: bounds.size
            )
        }
    }

    private func renderGifts() {
        let ids = Set(simulation.gifts.map(\.id))
        for (id, layer) in giftLayers where !ids.contains(id) {
            layer.clip.layer.removeFromSuperlayer()
            giftLayers[id] = nil
        }
        for gift in simulation.gifts {
            let layer = giftLayers[gift.id] ?? {
                let new = GiftLayer(id: gift.id)
                // In front of the snowman that climbs out of it.
                new.clip.layer.zPosition = 0.5
                pileContainer.addSublayer(new.clip.layer)
                giftLayers[gift.id] = new
                return new
            }()
            layer.update(gift, isAway: gift.support.map(simulation.away.contains) == true, behind: simulation.cover(for: gift))
        }
    }

    private func renderCharacter(_ snowman: Snowman, _ character: SnowCharacter) {
        let layer = characterLayers[snowman.id] ?? {
            let new = CharacterLayer(scale: window?.backingScaleFactor ?? 2)
            pileContainer.addSublayer(new.clip.layer)
            bubbleContainer.addSublayer(new.bubble.layer)
            characterLayers[snowman.id] = new
            return new
        }()
        let isHeld = snowman.id == simulation.heldSnowman
        let look = characterImage(character.id, snowman.scale > 1.5)
        layer.update(
            snowman, image: look?.image, isFlipped: look?.isFlipped ?? false,
            isAway: !isHeld && snowman.support.map(simulation.away.contains) == true,
            behind: isHeld ? [] : simulation.cover(for: snowman.support), windows: simulation.windows, in: bounds.size
        )
    }

    private func makeBallLayer(_ id: Int) -> BallLayer {
        let layers = BallLayer()
        layers.texture.contents = Self.ballTexture
        layers.shading.contents = Self.ballShading
        layers.clip.layer.addSublayer(layers.texture)
        layers.clip.layer.addSublayer(layers.shading)
        pileContainer.addSublayer(layers.clip.layer)
        ballLayers[id] = layers
        return layers
    }

    private func renderPiles() {
        for (id, layers) in pileLayers where simulation.piles[id] == nil {
            layers.body.removeFromSuperlayer()
            pileLayers[id] = nil
        }
        for (id, pile) in simulation.piles {
            let layers = pileLayers[id] ?? {
                let new = makePileLayer()
                pileContainer.insertSublayer(new.body, at: 0)
                pileLayers[id] = new
                return new
            }()
            layers.body.position = pile.surface.start
            if layers.revision != pile.revision || needsNewPath(from: layers.surface, to: pile.surface) {
                let cells = visibleRuns(of: pile)
                layers.body.path = path(for: pile, runs: cells, scale: 1)
                layers.shade.path = path(for: pile, runs: cells, scale: 0.42)
                layers.revision = pile.revision
            }
            layers.surface = pile.surface
        }
    }

    private func renderSlabs() {
        let ids = Set(simulation.slabs.map(\.id))
        for (id, layers) in slabLayers where !ids.contains(id) {
            layers.clip.layer.removeFromSuperlayer()
            slabLayers[id] = nil
        }
        for slab in simulation.slabs {
            let layers = slabLayers[slab.id] ?? {
                let new = (clip: ClippedLayer(), piece: makePileLayer())
                new.piece.body.path = path(for: slab.pile, runs: [0..<slab.pile.depths.count], scale: 1)
                new.piece.shade.path = path(for: slab.pile, runs: [0..<slab.pile.depths.count], scale: 0.42)
                new.clip.layer.addSublayer(new.piece.body)
                pileContainer.addSublayer(new.clip.layer)
                slabLayers[slab.id] = new
                return new
            }()
            let surface = slab.pile.surface
            layers.piece.body.position = surface.start
            let box = CGRect(x: surface.start.x - 1, y: surface.start.y - 3, width: surface.width + 2, height: surface.maxDepth + 8)
            // Like loose clumps, it never crosses the window in use.
            layers.clip.update(box: box, behind: Array(simulation.windows.prefix(1)))
        }
    }

    private func makePileLayer() -> PileLayer {
        let layers = PileLayer()
        layers.body.fillColor = CGColor(srgbRed: 0.965, green: 0.985, blue: 1, alpha: 1)
        layers.body.strokeColor = CGColor(srgbRed: 0.55, green: 0.68, blue: 0.82, alpha: 0.45)
        layers.body.lineWidth = 0.5
        layers.shade.fillColor = CGColor(srgbRed: 0.68, green: 0.80, blue: 0.92, alpha: 0.5)
        layers.body.addSublayer(layers.shade)
        return layers
    }

    /// A pure translation keeps its path; resizing or a change in what covers the surface does not.
    private func needsNewPath(from old: SnowSurface?, to new: SnowSurface) -> Bool {
        guard let old, old.visible.count == new.visible.count, abs(old.width - new.width) < 0.01 else { return true }
        return zip(old.visible, new.visible).contains {
            abs(($0.lowerBound - old.start.x) - ($1.lowerBound - new.start.x)) > 0.01
                || abs(($0.upperBound - old.start.x) - ($1.upperBound - new.start.x)) > 0.01
        }
    }

    private func visibleRuns(of pile: SnowPile) -> [Range<Int>] {
        var runs: [Range<Int>] = []
        var start: Int?
        for index in pile.depths.indices {
            let shown = pile.depths[index] > 0.25 && pile.surface.isVisible(at: pile.x(ofCell: index))
            if shown, start == nil { start = index }
            if !shown, let first = start { runs.append(first..<index); start = nil }
        }
        if let first = start { runs.append(first..<pile.depths.count) }
        return runs
    }

    private func path(for pile: SnowPile, runs: [Range<Int>], scale: CGFloat) -> CGPath {
        let path = CGMutablePath()
        let cell = pile.cellWidth
        let slope = pile.surface.width > 0 ? (pile.surface.end.y - pile.surface.start.y) / pile.surface.width : 0
        func base(_ x: CGFloat) -> CGFloat { slope * x - 1.5 }
        func top(_ index: Int) -> CGPoint {
            let x = (CGFloat(index) + 0.5) * cell
            return CGPoint(x: x, y: slope * x + pile.depths[index] * scale)
        }
        for run in runs {
            let left = CGFloat(run.lowerBound) * cell
            let right = CGFloat(run.upperBound) * cell
            path.move(to: CGPoint(x: left, y: base(left)))
            path.addLine(to: CGPoint(x: left, y: slope * left + pile.depths[run.lowerBound] * scale * 0.6))
            for index in run.dropLast() {
                let current = top(index), next = top(index + 1)
                path.addQuadCurve(to: CGPoint(x: (current.x + next.x) / 2, y: (current.y + next.y) / 2), control: current)
            }
            let last = run.upperBound - 1
            path.addQuadCurve(to: CGPoint(x: right, y: slope * right + pile.depths[last] * scale * 0.6), control: top(last))
            path.addLine(to: CGPoint(x: right, y: base(right)))
            path.closeSubpath()
        }
        return path
    }

    private static func drawImage(side: Int, _ draw: (CGContext, CGFloat) -> Void) -> CGImage? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB), let context = CGContext(
            data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        draw(context, CGFloat(side))
        return context.makeImage()
    }

    /// A slightly lumpy white disc with packed-snow dents that make the rolling visible.
    static let ballTexture = drawImage(side: 192) { context, side in
        let center = side / 2
        let outline = CGMutablePath()
        for step in 0..<72 {
            let angle = CGFloat(step) / 72 * 2 * .pi
            let radius = center * (0.965 + 0.018 * sin(angle * 5 + 1) + 0.014 * sin(angle * 9))
            let point = CGPoint(x: center + cos(angle) * radius, y: center + sin(angle) * radius)
            if step == 0 { outline.move(to: point) } else { outline.addLine(to: point) }
        }
        outline.closeSubpath()
        context.addPath(outline)
        context.clip()
        context.setFillColor(CGColor(srgbRed: 0.97, green: 0.985, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: side, height: side))
        for index in 0..<46 {
            let angle = CGFloat(index) * 2.39996
            let distance = center * 0.95 * (CGFloat(index) / 46).squareRoot()
            let width = 5 + CGFloat((index * 7) % 13)
            let dent = CGRect(x: center + cos(angle) * distance - width / 2, y: center + sin(angle) * distance - width / 3, width: width, height: width * 0.62)
            context.setFillColor(CGColor(srgbRed: 0.66, green: 0.78, blue: 0.9, alpha: index.isMultiple(of: 3) ? 0.34 : 0.17))
            context.fillEllipse(in: dent)
        }
    }

    /// Light from the upper left, cool shadow at the lower right.
    static let ballShading = drawImage(side: 192) { context, side in
        guard let space = context.colorSpace, let gradient = CGGradient(
            colorSpace: space,
            colorComponents: [1, 1, 1, 0.5, 0.8, 0.89, 0.97, 0.05, 0.36, 0.5, 0.68, 0.55],
            locations: [0, 0.45, 1], count: 3
        ) else { return }
        context.addEllipse(in: CGRect(x: 0, y: 0, width: side, height: side).insetBy(dx: side * 0.02, dy: side * 0.02))
        context.clip()
        context.drawRadialGradient(
            gradient, startCenter: CGPoint(x: side * 0.36, y: side * 0.68), startRadius: 0,
            endCenter: CGPoint(x: side * 0.45, y: side * 0.56), endRadius: side * 0.62, options: .drawsAfterEndLocation
        )
    }

    /// A soft dot with a faint cool rim, so flakes still read against white windows.
    private static let flakeImage: CGImage? = {
        let side = 32
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let context = CGContext(
            data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ), let gradient = CGGradient(
            colorSpace: space,
            colorComponents: [1, 1, 1, 1, 1, 1, 1, 0.95, 0.72, 0.83, 0.94, 0.4, 0.72, 0.83, 0.94, 0],
            locations: [0, 0.5, 0.78, 1], count: 4
        ) else { return nil }
        let center = CGPoint(x: side / 2, y: side / 2)
        context.drawRadialGradient(gradient, startCenter: center, startRadius: 0, endCenter: center, endRadius: CGFloat(side) / 2, options: [])
        return context.makeImage()
    }()
}

struct SnowLayer: NSViewRepresentable {
    let simulation: SnowSimulation
    @ObservedObject var settings: SnowSettings
    let surfaces: () -> [SnowSurface]
    /// Replaces the window's own visibility, which the system reports late when switching Spaces.
    var isInView: (() -> Bool)?
    var rollsSnow = false
    var characters: [SnowCharacter] = []
    var characterImage: (String, Bool) -> (image: CGImage, isFlipped: Bool)? = { _, _ in nil }

    func makeNSView(context: Context) -> SnowLayerView { SnowLayerView(simulation: simulation) }

    func updateNSView(_ view: SnowLayerView, context: Context) {
        view.surfaces = surfaces
        view.isInView = isInView
        view.rollsSnow = rollsSnow
        view.characterImage = characterImage
        simulation.characters = characters
        simulation.isSnowing = settings.isSnowing
        simulation.intensity = CGFloat(settings.intensity)
        if simulation.accumulates != settings.accumulatesSnow { simulation.accumulates = settings.accumulatesSnow }
    }
}

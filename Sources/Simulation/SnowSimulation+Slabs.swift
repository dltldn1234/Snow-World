import CoreGraphics

/// A piece of a pile that keeps its shape while it falls.
struct SnowSlab {
    let id: Int
    /// The surface it lay on, which it falls past.
    let origin: String
    var pile: SnowPile
    var speed: CGFloat
}

extension SnowSimulation {
    private static let slabGravity: CGFloat = 2400

    /// Leaves a pile in the air where it is, cracked into pieces that fall almost together.
    func drop(_ pile: SnowPile) {
        let cell = pile.cellWidth
        func isLoose(_ index: Int) -> Bool {
            pile.depths[index] > 0.25 && pile.surface.isVisible(at: pile.x(ofCell: index))
        }
        var start = 0
        while start < pile.depths.count {
            guard isLoose(start) else { start += 1; continue }
            let longest = min(start + Int(value(16, 40)), pile.depths.count)
            let end = (start..<longest).first { !isLoose($0) } ?? longest
            let left = pile.surface.start.x + CGFloat(start) * cell
            let right = pile.surface.start.x + CGFloat(end) * cell
            nextBodyID += 1
            var piece = SnowPile(surface: SnowSurface(
                id: "slab-\(nextBodyID)", kind: .ledge,
                start: CGPoint(x: left, y: pile.surface.baseline(at: left)),
                end: CGPoint(x: right, y: pile.surface.baseline(at: right)),
                visible: [left...right], maxDepth: pile.surface.maxDepth
            ))
            piece.depths = Array(pile.depths[start..<end])
            slabs.append(SnowSlab(id: nextBodyID, origin: pile.surface.id, pile: piece, speed: value(0, 70)))
            start = end
        }
    }

    func updateSlabs(_ dt: CGFloat) {
        var falling: [SnowSlab] = []
        for var slab in slabs {
            let before = slab.pile.surface.start.y
            slab.speed = min(slab.speed + Self.slabGravity * dt, 2400)
            slab.pile.surface.start.y -= slab.speed * dt
            slab.pile.surface.end.y -= slab.speed * dt
            let bottom = slab.pile.surface.start.y
            let middle = (slab.pile.surface.start.x + slab.pile.surface.end.x) / 2
            // Pieces that landed a moment ago may have raised the floor past this one.
            if let id = support(atX: middle, bottom: bottom, previousBottom: before + 12, passing: [slab.origin]) {
                land(slab, on: id)
            } else if bottom > -60 {
                falling.append(slab)
            }
        }
        slabs = falling
    }

    /// Breaks apart: most of it stays where it fell, the rest sprays up.
    private func land(_ slab: SnowSlab, on id: String) {
        guard var pile = piles[id] else { return }
        for index in slab.pile.depths.indices {
            let x = slab.pile.x(ofCell: index)
            guard x >= pile.surface.start.x, x <= pile.surface.end.x, pile.surface.isVisible(at: x) else { continue }
            let cell = pile.cell(at: x)
            let room = max(0, pile.capacity[cell] - pile.depths[cell])
            pile.depths[cell] += min(slab.pile.depths[index] * 0.7, room)
        }
        pile.revision += 1
        piles[id] = pile
        let force = min(slab.speed / 1400, 1)
        for _ in 0..<max(2, Int(slab.pile.surface.width / 14)) {
            let x = value(slab.pile.surface.start.x, slab.pile.surface.end.x)
            let top = pile.surface.baseline(at: x) + pile.depths[pile.cell(at: x)]
            dropClump(
                at: CGPoint(x: x, y: top + 3),
                velocity: CGVector(dx: value(-170, 170) * force, dy: value(90, 330) * force), radius: value(1.6, 4)
            )
        }
    }
}

use super::{Kind, Pile, Simulation, Surface, SurfaceId};
use crate::geometry::pt;

/// A piece of a pile that keeps its shape while it falls.
#[derive(Clone, Debug)]
pub struct Slab {
    pub id: u32,
    /// The surface it lay on, which it falls past.
    origin: SurfaceId,
    pub pile: Pile,
    speed: f64,
}

impl Simulation {
    /// Leaves a pile in the air where it is, cracked into pieces that fall almost together.
    pub(super) fn drop_pile(&mut self, pile: &Pile) {
        let cell = pile.cell_width();
        let is_loose = |i: usize| pile.depths[i] > 0.25 && pile.surface.is_visible(pile.x_of(i));
        let mut start = 0;
        while start < pile.depths.len() {
            if !is_loose(start) {
                start += 1;
                continue;
            }
            let longest = (start + self.value(16.0, 40.0) as usize).min(pile.depths.len());
            let end = (start..longest).find(|&i| !is_loose(i)).unwrap_or(longest);
            let (left, right) = (pile.surface.left + start as f64 * cell, pile.surface.left + end as f64 * cell);
            let id = self.new_id();
            let mut piece = Pile::new(Surface {
                id: id as u64,
                kind: Kind::Piece,
                left,
                right,
                y: pile.surface.y,
                visible: vec![(left, right)],
                max_depth: pile.surface.max_depth,
                cover: vec![],
                is_away: false,
            });
            piece.depths = pile.depths[start..end].to_vec();
            let speed = self.value(0.0, 70.0);
            self.slabs.push(Slab { id, origin: pile.surface.id, pile: piece, speed });
            start = end;
        }
    }

    pub(super) fn update_slabs(&mut self, dt: f64) {
        for mut slab in std::mem::take(&mut self.slabs) {
            let before = slab.pile.surface.y;
            slab.speed = (slab.speed + 2400.0 * dt).min(2400.0);
            slab.pile.surface.y -= slab.speed * dt;
            let bottom = slab.pile.surface.y;
            let middle = (slab.pile.surface.left + slab.pile.surface.right) / 2.0;
            // Pieces that landed a moment ago may have raised the floor past this one.
            if let Some(id) = self.support(middle, bottom, before + 12.0, &[slab.origin]) {
                self.land(slab, id);
            } else if bottom > -60.0 {
                self.slabs.push(slab);
            }
        }
    }

    /// Breaks apart: most of it stays where it fell, the rest sprays up.
    fn land(&mut self, slab: Slab, id: SurfaceId) {
        let Some(mut pile) = self.piles.remove(&id) else { return };
        for (i, depth) in slab.pile.depths.iter().enumerate() {
            let x = slab.pile.x_of(i);
            if pile.surface.spans(x) && pile.surface.is_visible(x) {
                let cell = pile.cell_at(x);
                pile.depths[cell] += (depth * 0.7).min((pile.capacity[cell] - pile.depths[cell]).max(0.0));
            }
        }
        pile.revision += 1;
        let force = (slab.speed / 1400.0).min(1.0);
        for _ in 0..((slab.pile.surface.width() / 14.0) as usize).max(2) {
            let x = self.value(slab.pile.surface.left, slab.pile.surface.right);
            let top = pile.surface.y + pile.depths[pile.cell_at(x)];
            let velocity = pt(self.value(-170.0, 170.0) * force, self.value(90.0, 330.0) * force);
            let radius = self.value(1.6, 4.0);
            self.drop_clump(pt(x, top + 3.0), velocity, Some(radius), None);
        }
        self.piles.insert(id, pile);
    }
}

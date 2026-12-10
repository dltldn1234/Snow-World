//! Small pictures painted in code, as premultiplied BGRA for the graphics card.

pub struct Texture {
    pub side: u32,
    pub pixels: Vec<u8>,
}

/// Calls `color` with each pixel's offset from the center, as a fraction of the half side and y pointing up.
fn paint(side: u32, color: impl Fn(f64, f64) -> ([f64; 3], f64)) -> Texture {
    let half = side as f64 / 2.0;
    let mut pixels = Vec::with_capacity((side * side * 4) as usize);
    for row in 0..side {
        for column in 0..side {
            let (rgb, alpha) = color((column as f64 + 0.5 - half) / half, (half - row as f64 - 0.5) / half);
            let alpha = alpha.clamp(0.0, 1.0);
            for channel in [rgb[2], rgb[1], rgb[0], 1.0] {
                pixels.push((channel.clamp(0.0, 1.0) * alpha * 255.0).round() as u8);
            }
        }
    }
    Texture { side, pixels }
}

fn mix(from: [f64; 3], to: [f64; 3], share: f64) -> [f64; 3] {
    std::array::from_fn(|i| from[i] + (to[i] - from[i]) * share)
}

/// Blends between colors at given distances.
fn gradient(stops: &[(f64, [f64; 3], f64)], at: f64) -> ([f64; 3], f64) {
    let Some(next) = stops.iter().position(|s| s.0 >= at) else {
        let last = stops[stops.len() - 1];
        return (last.1, last.2);
    };
    if next == 0 {
        return (stops[0].1, stops[0].2);
    }
    let (a, b) = (stops[next - 1], stops[next]);
    let share = (at - a.0) / (b.0 - a.0);
    (mix(a.1, b.1, share), a.2 + (b.2 - a.2) * share)
}

/// A soft dot with a faint cool rim, so flakes still read against white windows.
pub fn flake() -> Texture {
    const RIM: [f64; 3] = [0.72, 0.83, 0.94];
    let stops = [(0.0, [1.0; 3], 1.0), (0.5, [1.0; 3], 0.95), (0.78, RIM, 0.4), (1.0, RIM, 0.0)];
    paint(32, |x, y| gradient(&stops, x.hypot(y)))
}

/// A slightly lumpy white disc with packed-snow dents that make the rolling visible.
pub fn ball() -> Texture {
    let dents: Vec<(f64, f64, f64, f64)> = (0..46)
        .map(|i| {
            let (angle, distance) = (i as f64 * 2.39996, 0.95 * (i as f64 / 46.0).sqrt());
            let width = (5.0 + ((i * 7) % 13) as f64) / 96.0;
            (angle.cos() * distance, angle.sin() * distance, width / 2.0, if i % 3 == 0 { 0.34 } else { 0.17 })
        })
        .collect();
    paint(192, |x, y| {
        let angle = y.atan2(x);
        let outline = 0.965 + 0.018 * (angle * 5.0 + 1.0).sin() + 0.014 * (angle * 9.0).sin();
        let mut color = [0.97, 0.985, 1.0];
        for &(cx, cy, reach, strength) in &dents {
            let inside = ((1.0 - ((x - cx) / reach).hypot((y - cy) / (reach * 0.62))) * reach * 96.0).clamp(0.0, 1.0);
            color = mix(color, [0.66, 0.78, 0.9], strength * inside);
        }
        (color, (outline - x.hypot(y)) * 96.0)
    })
}

/// Light from the upper left, cool shadow at the lower right.
pub fn ball_shading() -> Texture {
    let stops = [(0.0, [1.0; 3], 0.5), (0.45, [0.8, 0.89, 0.97], 0.05), (1.0, [0.36, 0.5, 0.68], 0.55)];
    paint(192, |x, y| {
        let (color, alpha) = gradient(&stops, (x + 0.2).hypot(y - 0.25) / 1.24);
        (color, alpha * ((0.96 - x.hypot(y)) * 96.0).clamp(0.0, 1.0))
    })
}

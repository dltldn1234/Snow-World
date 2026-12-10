/// Points with a bottom-left origin, as in the macOS app.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Point {
    pub x: f64,
    pub y: f64,
}

pub const fn pt(x: f64, y: f64) -> Point {
    Point { x, y }
}

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Rect {
    pub left: f64,
    pub bottom: f64,
    pub right: f64,
    pub top: f64,
}

impl Rect {
    pub const fn new(x: f64, y: f64, width: f64, height: f64) -> Self {
        Rect { left: x, bottom: y, right: x + width, top: y + height }
    }

    pub fn width(&self) -> f64 {
        self.right - self.left
    }

    pub fn height(&self) -> f64 {
        self.top - self.bottom
    }

    pub fn contains(&self, p: Point) -> bool {
        p.x >= self.left && p.x < self.right && p.y >= self.bottom && p.y < self.top
    }

    pub fn intersects(&self, other: &Rect) -> bool {
        self.left < other.right && other.left < self.right && self.bottom < other.top && other.bottom < self.top
    }
}

pub type Span = (f64, f64);

pub fn subtract(covered: Span, spans: Vec<Span>) -> Vec<Span> {
    let mut rest = Vec::with_capacity(spans.len() + 1);
    for span in spans {
        if covered.0 >= span.1 || covered.1 <= span.0 {
            rest.push(span);
            continue;
        }
        if covered.0 > span.0 {
            rest.push((span.0, covered.0));
        }
        if covered.1 < span.1 {
            rest.push((covered.1, span.1));
        }
    }
    rest
}

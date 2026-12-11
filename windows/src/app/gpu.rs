//! A see-through window drawn by the graphics card: Direct2D on a DirectComposition swap chain.

use snow_core::geometry::{Mat, Point, Rect};
use std::mem::ManuallyDrop;
use windows::{
    core::{w, Interface, Result},
    Win32::{
        Foundation::{HMODULE, HWND},
        Graphics::{
            Direct2D::{Common::*, *},
            Direct3D::{D3D_DRIVER_TYPE_HARDWARE, D3D_DRIVER_TYPE_WARP},
            Direct3D11::*,
            DirectComposition::*,
            DirectWrite::*,
            Dxgi::{Common::*, *},
        },
    },
};
use windows_numerics::{Matrix3x2, Vector2};

pub type Color = [f32; 4];

pub const fn rgb(r: f32, g: f32, b: f32) -> Color {
    [r, g, b, 1.0]
}

/// Direct2D keeps the textures of layers and effects for reuse, by default without a limit.
const TEXTURE_CACHE: u64 = 24 << 20;

pub struct Gpu {
    d3d: ID3D11Device,
    factory: ID2D1Factory1,
    device: ID2D1Device,
    composition: IDCompositionDevice,
    write: IDWriteFactory,
    round: ID2D1StrokeStyle1,
}

impl Gpu {
    pub fn new() -> Result<Self> {
        unsafe {
            let mut d3d = None;
            let mut create = |kind| {
                let flags = D3D11_CREATE_DEVICE_BGRA_SUPPORT;
                let module = HMODULE::default();
                D3D11CreateDevice(None, kind, module, flags, None, D3D11_SDK_VERSION, Some(&mut d3d), None, None)
            };
            create(D3D_DRIVER_TYPE_HARDWARE).or_else(|_| create(D3D_DRIVER_TYPE_WARP))?;
            let d3d: ID3D11Device = d3d.ok_or_else(windows::core::Error::empty)?;
            let dxgi: IDXGIDevice = d3d.cast()?;
            let factory: ID2D1Factory1 = D2D1CreateFactory(D2D1_FACTORY_TYPE_SINGLE_THREADED, None)?;
            let round = factory.CreateStrokeStyle(
                &D2D1_STROKE_STYLE_PROPERTIES1 {
                    startCap: D2D1_CAP_STYLE_ROUND,
                    endCap: D2D1_CAP_STYLE_ROUND,
                    dashCap: D2D1_CAP_STYLE_ROUND,
                    lineJoin: D2D1_LINE_JOIN_ROUND,
                    miterLimit: 10.0,
                    ..Default::default()
                },
                None,
            )?;
            let device = factory.CreateDevice(&dxgi)?;
            device.SetMaximumTextureMemory(TEXTURE_CACHE);
            Ok(Gpu {
                device,
                composition: DCompositionCreateDevice(&dxgi)?,
                write: DWriteCreateFactory(DWRITE_FACTORY_TYPE_SHARED)?,
                factory,
                d3d,
                round,
            })
        }
    }

    /// Gives back what the drawing no longer needs, after the snow was hidden.
    pub fn trim(&self) {
        unsafe {
            self.device.ClearResources(0);
            if let Ok(context) = self.d3d.GetImmediateContext() {
                context.ClearState();
                context.Flush();
            }
            if let Ok(dxgi) = self.d3d.cast::<IDXGIDevice3>() {
                dxgi.Trim();
            }
        }
    }

    /// Text wrapped to a width, with its size.
    pub fn text(&self, text: &str, size: f32, width: f32, is_centered: bool) -> Result<Text> {
        unsafe {
            let format = self.write.CreateTextFormat(
                w!("Malgun Gothic"),
                None,
                DWRITE_FONT_WEIGHT_SEMI_BOLD,
                DWRITE_FONT_STYLE_NORMAL,
                DWRITE_FONT_STRETCH_NORMAL,
                size,
                w!("ko-kr"),
            )?;
            if is_centered {
                format.SetTextAlignment(DWRITE_TEXT_ALIGNMENT_CENTER)?;
            }
            let wide: Vec<u16> = text.encode_utf16().collect();
            let layout = self.write.CreateTextLayout(&wide, &format, width, 400.0)?;
            let mut metrics = DWRITE_TEXT_METRICS::default();
            layout.GetMetrics(&mut metrics)?;
            let (width, height) = (metrics.width.ceil(), metrics.height.ceil());
            layout.SetMaxWidth(width + 1.0)?;
            Ok(Text { layout, width: width as f64, height: height as f64 })
        }
    }

    pub fn path(&self, draw: impl FnOnce(&mut Pen)) -> Result<ID2D1PathGeometry> {
        unsafe {
            let path: ID2D1PathGeometry = self.factory.CreatePathGeometry()?.cast()?;
            let sink = path.Open()?;
            sink.SetFillMode(D2D1_FILL_MODE_WINDING);
            let mut pen = Pen { sink, is_open: false };
            draw(&mut pen);
            pen.end(D2D1_FIGURE_END_OPEN);
            pen.sink.Close()?;
            Ok(path)
        }
    }
}

pub struct Text {
    layout: IDWriteTextLayout,
    pub width: f64,
    pub height: f64,
}

pub struct Pen {
    sink: ID2D1GeometrySink,
    is_open: bool,
}

fn vector(x: f64, y: f64) -> Vector2 {
    Vector2 { X: x as f32, Y: y as f32 }
}

impl Pen {
    fn end(&mut self, how: D2D1_FIGURE_END) {
        if std::mem::take(&mut self.is_open) {
            unsafe { self.sink.EndFigure(how) }
        }
    }

    pub fn start(&mut self, x: f64, y: f64) {
        self.end(D2D1_FIGURE_END_OPEN);
        self.is_open = true;
        unsafe { self.sink.BeginFigure(vector(x, y), D2D1_FIGURE_BEGIN_FILLED) }
    }

    pub fn line(&mut self, x: f64, y: f64) {
        unsafe { self.sink.AddLine(vector(x, y)) }
    }

    pub fn quad(&mut self, control: (f64, f64), x: f64, y: f64) {
        let segment = D2D1_QUADRATIC_BEZIER_SEGMENT { point1: vector(control.0, control.1), point2: vector(x, y) };
        unsafe { self.sink.AddQuadraticBezier(&segment) }
    }

    pub fn cubic(&mut self, first: (f64, f64), second: (f64, f64), x: f64, y: f64) {
        let segment = D2D1_BEZIER_SEGMENT {
            point1: vector(first.0, first.1),
            point2: vector(second.0, second.1),
            point3: vector(x, y),
        };
        unsafe { self.sink.AddBezier(&segment) }
    }

    pub fn close(&mut self) {
        self.end(D2D1_FIGURE_END_CLOSED);
    }
}

/// The drawing surface of one window.
pub struct Canvas {
    context: ID2D1DeviceContext,
    brush: ID2D1SolidColorBrush,
    swap: IDXGISwapChain1,
    _target: IDCompositionTarget,
    _visual: IDCompositionVisual,
    height: f64,
    scale: f64,
}

impl Canvas {
    /// `width` and `height` are in pixels.
    pub fn new(gpu: &Gpu, window: HWND, width: i32, height: i32, scale: f64) -> Result<Self> {
        unsafe {
            let dxgi: IDXGIDevice = gpu.d3d.cast()?;
            let factory: IDXGIFactory2 = dxgi.GetAdapter()?.GetParent()?;
            let swap = factory.CreateSwapChainForComposition(
                &gpu.d3d,
                &DXGI_SWAP_CHAIN_DESC1 {
                    Width: width.max(1) as u32,
                    Height: height.max(1) as u32,
                    Format: DXGI_FORMAT_B8G8R8A8_UNORM,
                    SampleDesc: DXGI_SAMPLE_DESC { Count: 1, Quality: 0 },
                    BufferUsage: DXGI_USAGE_RENDER_TARGET_OUTPUT,
                    BufferCount: 2,
                    Scaling: DXGI_SCALING_STRETCH,
                    SwapEffect: DXGI_SWAP_EFFECT_FLIP_SEQUENTIAL,
                    AlphaMode: DXGI_ALPHA_MODE_PREMULTIPLIED,
                    ..Default::default()
                },
                None,
            )?;
            let context = gpu.device.CreateDeviceContext(D2D1_DEVICE_CONTEXT_OPTIONS_NONE)?;
            let surface: IDXGISurface = swap.GetBuffer(0)?;
            let properties = D2D1_BITMAP_PROPERTIES1 {
                pixelFormat: FORMAT,
                dpiX: 96.0,
                dpiY: 96.0,
                bitmapOptions: D2D1_BITMAP_OPTIONS_TARGET | D2D1_BITMAP_OPTIONS_CANNOT_DRAW,
                ..Default::default()
            };
            let bitmap = context.CreateBitmapFromDxgiSurface(&surface, Some(&properties))?;
            context.SetTarget(&bitmap);
            // Subpixel text needs an opaque background.
            context.SetTextAntialiasMode(D2D1_TEXT_ANTIALIAS_MODE_GRAYSCALE);
            let brush = context.CreateSolidColorBrush(&color([1.0; 4]), None)?;

            let target = gpu.composition.CreateTargetForHwnd(window, true)?;
            let visual = gpu.composition.CreateVisual()?;
            visual.SetContent(&swap)?;
            target.SetRoot(&visual)?;
            gpu.composition.Commit()?;
            Ok(Canvas { context, brush, swap, _target: target, _visual: visual, height: height as f64, scale })
        }
    }

    /// Makes a picture from premultiplied BGRA pixels.
    pub fn bitmap(&self, width: u32, height: u32, pixels: &[u8]) -> Result<ID2D1Bitmap1> {
        assert!(pixels.len() >= (width * height * 4) as usize);
        let properties =
            D2D1_BITMAP_PROPERTIES1 { pixelFormat: FORMAT, dpiX: 96.0, dpiY: 96.0, ..Default::default() };
        let size = D2D_SIZE_U { width, height };
        unsafe { self.context.CreateBitmap(size, Some(pixels.as_ptr().cast()), width * 4, &properties) }
    }

    pub fn picture(&self, picture: &image::RgbaImage) -> Result<ID2D1Bitmap1> {
        let premultiply = |value: u8, alpha: u8| ((value as u32 * alpha as u32 + 127) / 255) as u8;
        let pixels: Vec<u8> = picture
            .pixels()
            .flat_map(|p| [premultiply(p[2], p[3]), premultiply(p[1], p[3]), premultiply(p[0], p[3]), p[3]])
            .collect();
        self.bitmap(picture.width(), picture.height(), &pixels)
    }

    /// Clears the window, draws in points and shows the result. `is_y_up` puts the origin at the bottom left.
    pub fn draw(&self, gpu: &Gpu, is_y_up: bool, draw: impl FnOnce(&mut Painter) -> Result<()>) -> Result<()> {
        let s = self.scale;
        let base =
            if is_y_up { Mat([s, 0.0, 0.0, -s, 0.0, self.height]) } else { Mat([s, 0.0, 0.0, s, 0.0, 0.0]) };
        unsafe {
            self.context.BeginDraw();
            self.context.Clear(Some(&color([0.0; 4])));
            let mut painter =
                Painter { gpu, context: &self.context, brush: &self.brush, base, now: base, is_y_up, opacity: 1.0 };
            painter.reset();
            let drawn = draw(&mut painter);
            self.context.EndDraw(None, None)?;
            drawn?;
            self.swap.Present(0, DXGI_PRESENT(0)).ok()
        }
    }
}

const FORMAT: D2D1_PIXEL_FORMAT =
    D2D1_PIXEL_FORMAT { format: DXGI_FORMAT_B8G8R8A8_UNORM, alphaMode: D2D1_ALPHA_MODE_PREMULTIPLIED };

fn color(c: Color) -> D2D1_COLOR_F {
    D2D1_COLOR_F { r: c[0], g: c[1], b: c[2], a: c[3] }
}

fn rect(r: &Rect) -> D2D_RECT_F {
    D2D_RECT_F { left: r.left as f32, top: r.bottom as f32, right: r.right as f32, bottom: r.top as f32 }
}

fn rounded(r: &Rect, corner: f64) -> D2D1_ROUNDED_RECT {
    let corner = corner.min(r.width() / 2.0).min(r.height() / 2.0) as f32;
    D2D1_ROUNDED_RECT { rect: rect(r), radiusX: corner, radiusY: corner }
}

pub struct Painter<'a> {
    pub gpu: &'a Gpu,
    context: &'a ID2D1DeviceContext,
    brush: &'a ID2D1SolidColorBrush,
    base: Mat,
    now: Mat,
    is_y_up: bool,
    /// Applies to everything drawn until it is changed.
    pub opacity: f64,
}

impl Painter<'_> {
    fn apply(&self, mat: Mat) {
        let [a, b, c, d, e, f] = mat.0.map(|v| v as f32);
        unsafe { self.context.SetTransform(&Matrix3x2 { M11: a, M12: b, M21: c, M22: d, M31: e, M32: f }) }
    }

    /// Draws in the coordinates of something placed in the window.
    pub fn enter(&mut self, mat: Mat) {
        self.now = mat.then(self.base);
        self.apply(self.now);
    }

    /// Moves everything drawn after it sideways, in points.
    pub fn shift(&mut self, dx: f64) {
        self.base.0[4] += dx * self.base.0[0];
        self.reset();
    }

    pub fn reset(&mut self) {
        self.enter(Mat::IDENTITY);
    }

    fn paint(&self, c: Color) -> &ID2D1SolidColorBrush {
        unsafe { self.brush.SetColor(&color([c[0], c[1], c[2], c[3] * self.opacity as f32])) };
        self.brush
    }

    pub fn rect(&self, r: Rect, corner: f64, c: Color) {
        unsafe { self.context.FillRoundedRectangle(&rounded(&r, corner), self.paint(c)) }
    }

    pub fn outline(&self, r: Rect, corner: f64, c: Color, width: f32) {
        unsafe { self.context.DrawRoundedRectangle(&rounded(&r, corner), self.paint(c), width, None) }
    }

    pub fn ellipse(&self, center: Point, rx: f64, ry: f64, c: Color) {
        let shape = D2D1_ELLIPSE { point: vector(center.x, center.y), radiusX: rx as f32, radiusY: ry as f32 };
        unsafe { self.context.FillEllipse(&shape, self.paint(c)) }
    }

    pub fn fill(&self, path: &ID2D1PathGeometry, c: Color) {
        unsafe { self.context.FillGeometry(path, self.paint(c), None) }
    }

    pub fn stroke(&self, path: &ID2D1PathGeometry, c: Color, width: f32) {
        unsafe { self.context.DrawGeometry(path, self.paint(c), width, &self.gpu.round) }
    }

    /// Pictures and text stay upright whichever way y points.
    fn upright(&self, center: Point) {
        let flip = if self.is_y_up { -1.0 } else { 1.0 };
        self.apply(Mat([1.0, 0.0, 0.0, flip, center.x, center.y]).then(self.now));
    }

    pub fn image(&self, bitmap: &ID2D1Bitmap1, center: Point, width: f64, height: f64, is_fine: bool) {
        self.upright(center);
        let target = rect(&Rect::new(-width / 2.0, -height / 2.0, width, height));
        let mode = if is_fine {
            D2D1_INTERPOLATION_MODE_HIGH_QUALITY_CUBIC
        } else {
            D2D1_INTERPOLATION_MODE_MULTI_SAMPLE_LINEAR
        };
        unsafe { self.context.DrawBitmap(bitmap, Some(&target), self.opacity as f32, mode, None, None) }
        self.apply(self.now);
    }

    pub fn text(&self, text: &Text, center: Point, c: Color) {
        self.upright(center);
        let origin = vector(-text.width / 2.0, -text.height / 2.0);
        let options = D2D1_DRAW_TEXT_OPTIONS_ENABLE_COLOR_FONT;
        unsafe { self.context.DrawTextLayout(origin, &text.layout, self.paint(c), options) }
        self.apply(self.now);
    }

    /// Draws something inside a box, cutting away what windows with rounded corners in front of it cover.
    pub fn behind(
        &mut self,
        space: Rect,
        covers: &[Rect],
        draw: impl FnOnce(&mut Self) -> Result<()>,
    ) -> Result<()> {
        let hits: Vec<&Rect> = covers.iter().filter(|c| c.intersects(&space)).collect();
        if hits.is_empty() {
            let result = draw(self);
            self.reset();
            return result;
        }
        unsafe {
            let mut rest: ID2D1Geometry = self.gpu.factory.CreateRectangleGeometry(&rect(&space))?.cast()?;
            for cover in hits {
                let window = self.gpu.factory.CreateRoundedRectangleGeometry(&rounded(cover, 8.0))?;
                let next: ID2D1PathGeometry = self.gpu.factory.CreatePathGeometry()?.cast()?;
                let sink = next.Open()?;
                rest.CombineWithGeometry(&window, D2D1_COMBINE_MODE_EXCLUDE, None, 0.25, &sink)?;
                sink.Close()?;
                rest = next.cast()?;
            }
            self.reset();
            let mut layer = D2D1_LAYER_PARAMETERS1 {
                contentBounds: rect(&space),
                geometricMask: ManuallyDrop::new(Some(rest)),
                maskAntialiasMode: D2D1_ANTIALIAS_MODE_PER_PRIMITIVE,
                maskTransform: Matrix3x2 { M11: 1.0, M12: 0.0, M21: 0.0, M22: 1.0, M31: 0.0, M32: 0.0 },
                opacity: 1.0,
                opacityBrush: ManuallyDrop::new(None),
                layerOptions: D2D1_LAYER_OPTIONS1_NONE,
            };
            self.context.PushLayer(&layer, None);
            let result = draw(self);
            self.context.PopLayer();
            ManuallyDrop::drop(&mut layer.geometricMask);
            self.reset();
            result
        }
    }
}

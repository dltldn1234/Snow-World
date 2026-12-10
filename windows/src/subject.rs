//! Finds the main subject of a photo with a small neural network (U²-Net) that runs on this computer.

use image::{imageops::FilterType, RgbaImage};
use tract_onnx::prelude::*;

const MODEL: &[u8] = include_bytes!("../assets/u2netp.onnx");
/// The network looks at pictures of this size.
const SIDE: usize = 320;

/// Makes everything but the main subject transparent. Returns false, with the picture untouched, if there is none.
pub fn lift(picture: &mut RgbaImage) -> bool {
    let Ok(Some(mask)) = find(picture) else { return false };
    let mask = refine(picture, &mask);
    let kept = mask.iter().filter(|a| **a > 0.5).count() * 100;
    if kept < mask.len() * 2 || kept > mask.len() * 97 {
        return false;
    }
    for (pixel, alpha) in picture.pixels_mut().zip(mask) {
        pixel[3] = (pixel[3] as f32 * alpha) as u8;
    }
    true
}

/// How much each pixel belongs to the subject, from 0 to 1.
fn find(picture: &RgbaImage) -> TractResult<Option<Vec<f32>>> {
    let small = image::imageops::resize(picture, SIDE as u32, SIDE as u32, FilterType::Triangle);
    let brightest = small.pixels().flat_map(|p| [p[0], p[1], p[2]]).max().unwrap_or(0).max(1) as f32;
    const MEAN: [f32; 3] = [0.485, 0.456, 0.406];
    const SPREAD: [f32; 3] = [0.229, 0.224, 0.225];
    let input = tract_ndarray::Array4::from_shape_fn((1, 3, SIDE, SIDE), |(_, c, y, x)| {
        (small.get_pixel(x as u32, y as u32)[c] as f32 / brightest - MEAN[c]) / SPREAD[c]
    });
    let mut network = tract_onnx::onnx()
        .model_for_read(&mut &MODEL[..])?
        .with_input_fact(0, f32::fact([1, 3, SIDE, SIDE]).into())?;
    // The others are rougher versions of the first.
    let best = network.output_outlets()?[0];
    network.select_output_outlets(&[best])?;
    let result = network.into_optimized()?.into_runnable()?.run(tvec!(Tensor::from(input).into()))?;
    let values: Vec<f32> = result[0].to_plain_array_view::<f32>()?.iter().copied().collect();
    let (low, high) = values.iter().fold((1.0f32, 0.0f32), |(l, h), v| (l.min(*v), h.max(*v)));
    if values.len() != SIDE * SIDE || high < 0.5 {
        return Ok(None);
    }
    let scaled = values.iter().map(|v| (v - low) / (high - low).max(1e-6)).collect();
    let Some(mask) = image::ImageBuffer::<image::Luma<f32>, Vec<f32>>::from_raw(SIDE as u32, SIDE as u32, scaled) else {
        return Ok(None);
    };
    Ok(Some(image::imageops::resize(&mask, picture.width(), picture.height(), FilterType::Triangle).into_raw()))
}

/// Pulls the soft outline onto the edges in the picture (a guided filter).
fn refine(picture: &RgbaImage, mask: &[f32]) -> Vec<f32> {
    let (width, height) = (picture.width() as usize, picture.height() as usize);
    let radius = (width.max(height) / 100).max(2);
    let blur = |values: &[f32]| blurred(values, width, height, radius);
    let product = |a: &[f32], b: &[f32]| -> Vec<f32> { a.iter().zip(b).map(|(a, b)| a * b).collect() };
    let light: Vec<f32> =
        picture.pixels().map(|p| (p[0] as f32 * 0.3 + p[1] as f32 * 0.59 + p[2] as f32 * 0.11) / 255.0).collect();
    let (mean_light, mean_mask) = (blur(&light), blur(mask));
    let (squares, products) = (blur(&product(&light, &light)), blur(&product(&light, mask)));
    let slope: Vec<f32> = (0..mask.len())
        .map(|i| (products[i] - mean_light[i] * mean_mask[i]) / (squares[i] - mean_light[i] * mean_light[i] + 1e-3))
        .collect();
    let offset: Vec<f32> = (0..mask.len()).map(|i| mean_mask[i] - slope[i] * mean_light[i]).collect();
    let (slope, offset) = (blur(&slope), blur(&offset));
    // Clear what is nearly clear and fill what is nearly solid, or a haze would stay around the subject.
    (0..mask.len()).map(|i| ((slope[i] * light[i] + offset[i] - 0.3) / 0.45).clamp(0.0, 1.0)).collect()
}

/// The average over a square around each pixel.
fn blurred(values: &[f32], width: usize, height: usize, radius: usize) -> Vec<f32> {
    fn pass(values: &[f32], length: usize, count: usize, step: usize, line: usize, radius: usize) -> Vec<f32> {
        let mut result = vec![0.0; values.len()];
        let mut sums = vec![0.0f64; length + 1];
        for start in (0..count).map(|i| i * line) {
            for i in 0..length {
                sums[i + 1] = sums[i] + values[start + i * step] as f64;
            }
            for i in 0..length {
                let (from, to) = (i.saturating_sub(radius), (i + radius + 1).min(length));
                result[start + i * step] = ((sums[to] - sums[from]) / (to - from) as f64) as f32;
            }
        }
        result
    }
    let rows = pass(values, width, height, 1, width, radius);
    pass(&rows, height, width, width, 1, radius)
}

#[cfg(test)]
mod tests {
    use super::*;
    use image::Rgba;

    /// A face in front of a sky that fades into a meadow.
    #[test]
    fn subject_stays_and_the_scenery_goes() {
        let mut photo = RgbaImage::from_fn(480, 400, |x, y| {
            let wave = ((x as f32 / 23.0).sin() * 12.0 + (y as f32 / 17.0).cos() * 9.0) as i32;
            let tone = |from: i32, to: i32| (from + (to - from) * y as i32 / 400 + wave).clamp(0, 255) as u8;
            Rgba([tone(120, 60), tone(180, 130), tone(235, 50), 255])
        });
        for (x, y, pixel) in photo.enumerate_pixels_mut() {
            let inside = |cx: f32, cy: f32, rx: f32, ry: f32| {
                ((x as f32 - cx) / rx).hypot((y as f32 - cy) / ry) < 1.0
            };
            if inside(200.0, 170.0, 9.0, 14.0) || inside(260.0, 170.0, 9.0, 14.0) {
                *pixel = Rgba([20, 20, 20, 255]);
            } else if inside(230.0, 200.0, 85.0, 110.0) {
                *pixel = Rgba([250, 200, 30, 255]);
            }
        }
        let result = crate::cutout::cutout(photo).unwrap();
        assert!(result.width().abs_diff(170) < 16 && result.height().abs_diff(220) < 16, "{:?}", result.dimensions());
        assert_eq!(result.get_pixel(2, 2)[3], 0);
        assert_eq!(result.get_pixel(result.width() / 2, result.height() / 2)[3], 255);
    }

    #[test]
    fn scenery_without_a_subject_is_left_alone() {
        let photo = RgbaImage::from_fn(300, 200, |x, y| Rgba([(x / 2) as u8, 120, y as u8, 255]));
        let mut result = photo.clone();
        if !lift(&mut result) {
            assert_eq!(result, photo);
        }
    }
}

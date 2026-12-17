//! Turns a picture into a cutout: no background, no empty margin. Everything happens on this computer.

use image::{imageops::FilterType, DynamicImage, ImageDecoder, ImageReader, RgbaImage};
use std::path::Path;

pub const MAX_PIXELS: u32 = 640;
/// Kept as well for a character drawn big, as a giant.
pub const LARGE_PIXELS: u32 = 1600;

pub fn load(path: &Path, max_pixels: u32) -> Option<RgbaImage> {
    prepare(ImageReader::open(path).ok()?, max_pixels)
}

/// The same, for a picture that is already in memory.
pub fn load_bytes(bytes: &[u8], max_pixels: u32) -> Option<RgbaImage> {
    prepare(ImageReader::new(std::io::Cursor::new(bytes)), max_pixels)
}

fn prepare<R: std::io::BufRead + std::io::Seek>(reader: ImageReader<R>, max_pixels: u32) -> Option<RgbaImage> {
    let mut decoder = reader.with_guessed_format().ok()?.into_decoder().ok()?;
    let orientation = decoder.orientation().ok()?;
    let mut picture = DynamicImage::from_decoder(decoder).ok()?;
    picture.apply_orientation(orientation);
    if picture.width().max(picture.height()) > max_pixels {
        picture = picture.resize(max_pixels, max_pixels, FilterType::CatmullRom);
    }
    Some(picture.into_rgba8())
}

/// A smaller copy, for everyday drawing.
pub fn shrunk(picture: &RgbaImage, max_pixels: u32) -> RgbaImage {
    let longest = picture.width().max(picture.height());
    if longest <= max_pixels {
        return picture.clone();
    }
    let size = |v: u32| ((v as u64 * max_pixels as u64 / longest as u64) as u32).max(1);
    image::imageops::resize(picture, size(picture.width()), size(picture.height()), FilterType::CatmullRom)
}

pub fn cutout(mut picture: RgbaImage) -> Option<RgbaImage> {
    let clear = picture.pixels().filter(|p| p[3] < 128).count();
    if clear * 100 <= picture.pixels().len() && !remove_plain_background(&mut picture) {
        // Without a recognizable subject the picture stays as it is.
        crate::subject::lift(&mut picture);
    }
    trimmed(&picture)
}

/// Clears a background of one color, working inward from the edges so that the same color inside an outline stays.
fn remove_plain_background(picture: &mut RgbaImage) -> bool {
    let (width, height) = picture.dimensions();
    let border: Vec<(u32, u32)> = (0..width)
        .flat_map(|x| [(x, 0), (x, height - 1)])
        .chain((0..height).flat_map(|y| [(0, y), (width - 1, y)]))
        .collect();
    let background: [u8; 3] = std::array::from_fn(|channel| {
        let mut values: Vec<u8> = border.iter().map(|&(x, y)| picture.get_pixel(x, y)[channel]).collect();
        values.sort_unstable();
        values[values.len() / 2]
    });
    let distance = |p: &image::Rgba<u8>| (0..3).map(|c| p[c].abs_diff(background[c])).max().unwrap_or(0);

    let total = (width * height) as usize;
    let index = |x: u32, y: u32| (y * width + x) as usize;
    let mut is_cleared = vec![false; total];
    let mut queue = vec![];
    let plain = border.iter().filter(|&&(x, y)| distance(picture.get_pixel(x, y)) < 24);
    let mut plain_count = 0;
    for &(x, y) in plain {
        plain_count += 1;
        if !std::mem::replace(&mut is_cleared[index(x, y)], true) {
            queue.push((x, y));
        }
    }
    if plain_count * 10 <= border.len() * 7 {
        return false;
    }
    let mut edge = vec![false; total];
    let mut next = 0;
    while next < queue.len() {
        let (x, y) = queue[next];
        next += 1;
        for (nx, ny) in [(x.wrapping_sub(1), y), (x + 1, y), (x, y.wrapping_sub(1)), (x, y + 1)] {
            if nx >= width || ny >= height || is_cleared[index(nx, ny)] {
                continue;
            }
            if distance(picture.get_pixel(nx, ny)) < 24 {
                is_cleared[index(nx, ny)] = true;
                queue.push((nx, ny));
            } else {
                edge[index(nx, ny)] = true;
            }
        }
    }
    if queue.len() * 100 <= total * 3 || queue.len() * 100 >= total * 98 {
        return false;
    }
    for (x, y, pixel) in picture.enumerate_pixels_mut() {
        if is_cleared[index(x, y)] {
            *pixel = image::Rgba([0; 4]);
        } else if edge[index(x, y)] {
            // The outline was blended with the background; take that share out again to avoid a pale rim.
            let opacity = (distance(pixel) as f64 / 130.0).min(1.0);
            for channel in 0..3 {
                let own = (pixel[channel] as f64 - (1.0 - opacity) * background[channel] as f64) / opacity;
                pixel[channel] = own.clamp(0.0, 255.0) as u8;
            }
            pixel[3] = (opacity * 255.0) as u8;
        }
    }
    true
}

fn trimmed(picture: &RgbaImage) -> Option<RgbaImage> {
    let (mut left, mut top, mut right, mut bottom) = (u32::MAX, u32::MAX, 0, 0);
    for (x, y, _) in picture.enumerate_pixels().filter(|(_, _, p)| p[3] > 24) {
        (left, right) = (left.min(x), right.max(x));
        (top, bottom) = (top.min(y), bottom.max(y));
    }
    if left == u32::MAX || right - left < 8 || bottom - top < 8 {
        return None;
    }
    Some(image::imageops::crop_imm(picture, left, top, right - left + 1, bottom - top + 1).to_image())
}

#[cfg(test)]
mod tests {
    use super::*;
    use image::Rgba;

    /// A white face with a black outline, off center.
    fn drawing(background: [u8; 4]) -> RgbaImage {
        RgbaImage::from_fn(200, 160, |x, y| {
            let r = ((x as f64 - 110.0) / 50.0).hypot((y as f64 - 80.0) / 40.0);
            Rgba(if r < 0.92 { [255; 4] } else if r < 1.0 { [0, 0, 0, 255] } else { background })
        })
    }

    #[test]
    fn background_goes_but_the_same_color_inside_stays() {
        for background in [[255; 4], [150, 200, 230, 255], [0; 4]] {
            let result = cutout(drawing(background)).unwrap();
            assert!(result.width().abs_diff(100) <= 2 && result.height().abs_diff(80) <= 2);
            assert_eq!(result.get_pixel(0, 0)[3], 0);
            assert_eq!(*result.get_pixel(50, 40), Rgba([255; 4]));
        }
    }
}

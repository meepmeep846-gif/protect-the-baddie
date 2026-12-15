//! Image textures: pixels, PNG/JPEG decoding, generated patterns, sampling and painting.

use glam::{Vec2, Vec3};
use serde::{Deserialize, Deserializer, Serialize, Serializer};
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Arc, OnceLock};

/// RGBA8 pixels (sRGB), rows from the top.
pub struct Image {
    pub w: u32,
    pub h: u32,
    pub rgba: Vec<u8>,
    /// The PNG of these pixels in base64, made when a project is saved.
    png: OnceLock<String>,
}

impl Clone for Image {
    fn clone(&self) -> Self {
        Self::new(self.w, self.h, self.rgba.clone())
    }
}

impl std::fmt::Debug for Image {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(f, "Image({}×{})", self.w, self.h)
    }
}

impl Image {
    pub fn new(w: u32, h: u32, rgba: Vec<u8>) -> Self {
        debug_assert_eq!(rgba.len(), (w * h * 4) as usize);
        Self {
            w,
            h,
            rgba,
            png: OnceLock::new(),
        }
    }

    /// Pixels to change; forgets the saved PNG.
    pub fn pixels_mut(&mut self) -> &mut [u8] {
        self.png = OnceLock::new();
        &mut self.rgba
    }

    pub fn png(&self) -> Vec<u8> {
        crate::formats::write_png(self.w, self.h, &self.rgba)
    }

    fn png_base64(&self) -> &str {
        self.png.get_or_init(|| base64_encode(&self.png()))
    }

    /// Decodes a PNG or JPEG file.
    pub fn decode(bytes: &[u8]) -> Option<Image> {
        if bytes.starts_with(&[0x89, b'P', b'N', b'G']) {
            decode_png(bytes)
        } else if bytes.starts_with(&[0xFF, 0xD8]) {
            decode_jpeg(bytes)
        } else {
            None
        }
    }

    /// Bilinear, repeating lookup in linear color (0..1).
    pub fn sample_linear(&self, uv: Vec2) -> Vec3 {
        let (w, h) = (self.w as f32, self.h as f32);
        let x = (uv.x - uv.x.floor()) * w - 0.5;
        let y = (1.0 - (uv.y - uv.y.floor())) * h - 0.5;
        let (x0, y0) = (x.floor(), y.floor());
        let (fx, fy) = (x - x0, y - y0);
        let px = |xi: f32, yi: f32| {
            let xi = (xi as i64).rem_euclid(self.w as i64) as usize;
            let yi = (yi as i64).rem_euclid(self.h as i64) as usize;
            let i = (yi * self.w as usize + xi) * 4;
            Vec3::new(
                srgb_to_linear(self.rgba[i]),
                srgb_to_linear(self.rgba[i + 1]),
                srgb_to_linear(self.rgba[i + 2]),
            )
        };
        let top = px(x0, y0).lerp(px(x0 + 1.0, y0), fx);
        let bottom = px(x0, y0 + 1.0).lerp(px(x0 + 1.0, y0 + 1.0), fx);
        top.lerp(bottom, fy)
    }

    /// Paints a soft round dab at `uv` (radius in pixels), blending `color` (sRGB 0..1).
    /// `strength` 0..1; `erase_to` paints toward that color instead when given.
    pub fn dab(&mut self, uv: Vec2, radius_px: f32, color: [f32; 3], strength: f32, hardness: f32) {
        let (w, h) = (self.w as i64, self.h as i64);
        let cx = (uv.x - uv.x.floor()) * self.w as f32;
        let cy = (1.0 - (uv.y - uv.y.floor())) * self.h as f32;
        let r = radius_px.max(0.5);
        let rgba = self.pixels_mut();
        let x0 = (cx - r).floor() as i64;
        let x1 = (cx + r).ceil() as i64;
        let y0 = (cy - r).floor() as i64;
        let y1 = (cy + r).ceil() as i64;
        let target = color.map(|c| c.clamp(0.0, 1.0) * 255.0);
        for y in y0..=y1 {
            for x in x0..=x1 {
                let d = ((x as f32 + 0.5 - cx).powi(2) + (y as f32 + 0.5 - cy).powi(2)).sqrt() / r;
                if d >= 1.0 {
                    continue;
                }
                let soft = if d <= hardness {
                    1.0
                } else {
                    let t = (d - hardness) / (1.0 - hardness).max(1e-4);
                    1.0 - t * t * (3.0 - 2.0 * t)
                };
                let a = (soft * strength).clamp(0.0, 1.0);
                // Wrap around the edges so seams of tiling textures paint across.
                let (xi, yi) = (x.rem_euclid(w) as usize, y.rem_euclid(h) as usize);
                let i = (yi * w as usize + xi) * 4;
                for k in 0..3 {
                    let c = rgba[i + k] as f32;
                    rgba[i + k] = (c + (target[k] - c) * a).round() as u8;
                }
                rgba[i + 3] = 255;
            }
        }
    }
}

/// A texture in the scene: an image with a name. `rev` changes whenever the pixels do.
#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct Texture {
    pub id: u64,
    pub name: String,
    #[serde(serialize_with = "ser_image", deserialize_with = "de_image")]
    pub image: Arc<Image>,
    #[serde(skip, default = "next_rev")]
    pub rev: u64,
}

impl Texture {
    pub fn new(id: u64, name: &str, image: Image) -> Self {
        Self {
            id,
            name: name.to_string(),
            image: Arc::new(image),
            rev: next_rev(),
        }
    }

    /// The pixels to change (copied first if an undo step still shares them).
    pub fn image_mut(&mut self) -> &mut Image {
        self.rev = next_rev();
        Arc::make_mut(&mut self.image)
    }
}

static REV: AtomicU64 = AtomicU64::new(1);
pub fn next_rev() -> u64 {
    REV.fetch_add(1, Ordering::Relaxed)
}

fn ser_image<S: Serializer>(img: &Arc<Image>, s: S) -> Result<S::Ok, S::Error> {
    s.serialize_str(img.png_base64())
}

fn de_image<'de, D: Deserializer<'de>>(d: D) -> Result<Arc<Image>, D::Error> {
    let s = String::deserialize(d)?;
    let bytes = crate::formats::base64_decode(&s)
        .ok_or_else(|| serde::de::Error::custom("bad image data"))?;
    let img = Image::decode(&bytes).ok_or_else(|| serde::de::Error::custom("bad image"))?;
    Ok(Arc::new(img))
}

pub fn base64_encode(data: &[u8]) -> String {
    const T: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    let mut out = String::with_capacity(data.len().div_ceil(3) * 4);
    for chunk in data.chunks(3) {
        let b = [
            chunk[0],
            *chunk.get(1).unwrap_or(&0),
            *chunk.get(2).unwrap_or(&0),
        ];
        let n = (b[0] as u32) << 16 | (b[1] as u32) << 8 | b[2] as u32;
        for k in 0..4 {
            if k <= chunk.len() {
                out.push(T[(n >> (18 - 6 * k) & 63) as usize] as char);
            } else {
                out.push('=');
            }
        }
    }
    out
}

pub fn srgb_to_linear(c: u8) -> f32 {
    let c = c as f32 / 255.0;
    if c <= 0.04045 {
        c / 12.92
    } else {
        ((c + 0.055) / 1.055).powf(2.4)
    }
}

fn decode_png(bytes: &[u8]) -> Option<Image> {
    let mut dec = png::Decoder::new(std::io::Cursor::new(bytes));
    dec.set_transformations(png::Transformations::EXPAND | png::Transformations::STRIP_16);
    let mut reader = dec.read_info().ok()?;
    let mut buf = vec![0; reader.output_buffer_size()?];
    let info = reader.next_frame(&mut buf).ok()?;
    let (w, h) = (info.width, info.height);
    let px = (w * h) as usize;
    let rgba = match info.color_type {
        png::ColorType::Rgba => buf[..px * 4].to_vec(),
        png::ColorType::Rgb => buf[..px * 3]
            .chunks(3)
            .flat_map(|c| [c[0], c[1], c[2], 255])
            .collect(),
        png::ColorType::GrayscaleAlpha => buf[..px * 2]
            .chunks(2)
            .flat_map(|c| [c[0], c[0], c[0], c[1]])
            .collect(),
        png::ColorType::Grayscale => buf[..px].iter().flat_map(|&g| [g, g, g, 255]).collect(),
        png::ColorType::Indexed => return None,
    };
    Some(Image::new(w, h, rgba))
}

fn decode_jpeg(bytes: &[u8]) -> Option<Image> {
    let mut dec = jpeg_decoder::Decoder::new(std::io::Cursor::new(bytes));
    let pixels = dec.decode().ok()?;
    let info = dec.info()?;
    let (w, h) = (info.width as u32, info.height as u32);
    let rgba = match info.pixel_format {
        jpeg_decoder::PixelFormat::RGB24 => pixels
            .chunks(3)
            .flat_map(|c| [c[0], c[1], c[2], 255])
            .collect(),
        jpeg_decoder::PixelFormat::L8 => pixels.iter().flat_map(|&g| [g, g, g, 255]).collect(),
        jpeg_decoder::PixelFormat::L16 => pixels
            .chunks(2)
            .flat_map(|c| [c[0], c[0], c[0], 255])
            .collect(),
        jpeg_decoder::PixelFormat::CMYK32 => pixels
            .chunks(4)
            .flat_map(|c| {
                let k = 255 - c[3] as u32;
                let f = |v: u8| ((255 - v as u32) * k / 255) as u8;
                [f(c[0]), f(c[1]), f(c[2]), 255]
            })
            .collect(),
    };
    Some(Image::new(w, h, rgba))
}

// ----------------------------------------------------------------------
// Generated textures

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Pattern {
    /// Blank canvas for painting.
    Blank,
    /// Colored squares with grid lines, to check UVs.
    UvGrid,
    Checker,
    Noise,
    Bricks,
    Wood,
}

impl Pattern {
    pub const ALL: [Pattern; 6] = [
        Pattern::Blank,
        Pattern::UvGrid,
        Pattern::Checker,
        Pattern::Noise,
        Pattern::Bricks,
        Pattern::Wood,
    ];
    pub fn label(self) -> &'static str {
        match self {
            Pattern::Blank => "Blank (for painting)",
            Pattern::UvGrid => "UV grid (check unwrap)",
            Pattern::Checker => "Checker",
            Pattern::Noise => "Noise",
            Pattern::Bricks => "Bricks",
            Pattern::Wood => "Wood",
        }
    }
    pub fn name(self) -> &'static str {
        match self {
            Pattern::Blank => "Paint",
            Pattern::UvGrid => "UV Grid",
            Pattern::Checker => "Checker",
            Pattern::Noise => "Noise",
            Pattern::Bricks => "Bricks",
            Pattern::Wood => "Wood",
        }
    }
}

fn hash2(x: i32, y: i32, seed: u32) -> f32 {
    let mut h = (x as u32).wrapping_mul(374_761_393)
        ^ (y as u32).wrapping_mul(668_265_263)
        ^ seed.wrapping_mul(2_246_822_519);
    h = (h ^ (h >> 13)).wrapping_mul(1_274_126_177);
    (h ^ (h >> 16)) as f32 / u32::MAX as f32
}

/// Smooth value noise that tiles with period `period` cells.
fn tile_noise(u: f32, v: f32, period: i32, seed: u32) -> f32 {
    let (x, y) = (u * period as f32, v * period as f32);
    let (x0, y0) = (x.floor() as i32, y.floor() as i32);
    let (fx, fy) = (x - x0 as f32, y - y0 as f32);
    let s = |t: f32| t * t * (3.0 - 2.0 * t);
    let g = |a: i32, b: i32| hash2(a.rem_euclid(period), b.rem_euclid(period), seed);
    let top = g(x0, y0) + (g(x0 + 1, y0) - g(x0, y0)) * s(fx);
    let bot = g(x0, y0 + 1) + (g(x0 + 1, y0 + 1) - g(x0, y0 + 1)) * s(fx);
    top + (bot - top) * s(fy)
}

fn fbm(u: f32, v: f32, base: i32, seed: u32) -> f32 {
    let mut sum = 0.0;
    let mut amp = 0.5;
    let mut p = base;
    for o in 0..5 {
        sum += tile_noise(u, v, p, seed + o) * amp;
        amp *= 0.5;
        p *= 2;
    }
    sum / 0.96875
}

fn mix(a: [f32; 3], b: [f32; 3], t: f32) -> [f32; 3] {
    [
        a[0] + (b[0] - a[0]) * t,
        a[1] + (b[1] - a[1]) * t,
        a[2] + (b[2] - a[2]) * t,
    ]
}

/// Makes a square texture of the pattern, using colors `a` and `b` (sRGB 0..1) where it has two.
pub fn generate(p: Pattern, size: u32, a: [f32; 3], b: [f32; 3]) -> Image {
    let n = size.max(8);
    let mut rgba = Vec::with_capacity((n * n * 4) as usize);
    let hue = |h: f32| {
        let k = |o: f32| {
            let x = ((h * 6.0 + o) % 6.0 - 3.0).abs() - 1.0;
            0.35 + 0.5 * x.clamp(0.0, 1.0)
        };
        [k(0.0), k(4.0), k(2.0)]
    };
    for y in 0..n {
        for x in 0..n {
            let u = (x as f32 + 0.5) / n as f32;
            let v = 1.0 - (y as f32 + 0.5) / n as f32;
            let c = match p {
                Pattern::Blank => a,
                Pattern::UvGrid => {
                    let (cx, cy) = ((u * 8.0) as i32, (v * 8.0) as i32);
                    let base = hue((cx as f32 + cy as f32 * 3.0) / 24.0 % 1.0);
                    let dark = if (cx + cy) % 2 == 0 { 1.0 } else { 0.8 };
                    let fu = (u * 8.0).fract();
                    let fv = (v * 8.0).fract();
                    let line = fu < 0.02 || fu > 0.98 || fv < 0.02 || fv > 0.98;
                    let fine = (u * 32.0).fract() < 0.04 || (v * 32.0).fract() < 0.04;
                    if line {
                        [0.08, 0.08, 0.08]
                    } else if fine {
                        base.map(|c| c * 0.75 * dark)
                    } else {
                        base.map(|c| c * dark)
                    }
                }
                Pattern::Checker => {
                    if ((u * 8.0) as i32 + (v * 8.0) as i32) % 2 == 0 {
                        a
                    } else {
                        b
                    }
                }
                Pattern::Noise => mix(a, b, fbm(u, v, 4, 7)),
                Pattern::Bricks => {
                    let rows = 8.0;
                    let row = (v * rows).floor();
                    let shift = if row as i32 % 2 == 0 { 0.0 } else { 0.5 };
                    let bu = u * 4.0 + shift;
                    let (fu, fv) = (bu.fract(), (v * rows).fract());
                    let mortar = fu < 0.04 || fv < 0.08;
                    let tint = 0.85
                        + 0.3 * hash2(bu.floor() as i32, row as i32, 3)
                        + 0.15 * (fbm(u, v, 16, 9) - 0.5);
                    if mortar {
                        b
                    } else {
                        a.map(|c| (c * tint).min(1.0))
                    }
                }
                Pattern::Wood => {
                    let warp = fbm(u, v, 2, 5) * 0.6;
                    let ring = ((u * 6.0 + warp * 4.0 + fbm(u, v, 8, 11) * 0.3)
                        * std::f32::consts::TAU)
                        .sin();
                    let t = (ring * 0.5 + 0.5).powf(2.0) * 0.8 + fbm(u, v, 32, 13) * 0.2;
                    mix(a, b, t)
                }
            };
            rgba.extend_from_slice(&[
                (c[0].clamp(0.0, 1.0) * 255.0) as u8,
                (c[1].clamp(0.0, 1.0) * 255.0) as u8,
                (c[2].clamp(0.0, 1.0) * 255.0) as u8,
                255,
            ]);
        }
    }
    Image::new(n, n, rgba)
}

/// Default colors for a pattern.
pub fn default_colors(p: Pattern) -> ([f32; 3], [f32; 3]) {
    match p {
        Pattern::Blank => ([0.85, 0.85, 0.85], [0.0; 3]),
        Pattern::UvGrid => ([1.0; 3], [0.0; 3]),
        Pattern::Checker => ([0.9, 0.9, 0.9], [0.15, 0.15, 0.15]),
        Pattern::Noise => ([0.25, 0.3, 0.2], [0.65, 0.6, 0.45]),
        Pattern::Bricks => ([0.62, 0.25, 0.17], [0.78, 0.76, 0.72]),
        Pattern::Wood => ([0.55, 0.35, 0.18], [0.32, 0.18, 0.08]),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn png_round_trip_and_base64() {
        let img = generate(Pattern::Checker, 16, [1.0, 0.0, 0.0], [0.0, 0.0, 1.0]);
        let back = Image::decode(&img.png()).unwrap();
        assert_eq!((back.w, back.h), (16, 16));
        assert_eq!(back.rgba, img.rgba);
        assert_eq!(base64_encode(b"hello"), "aGVsbG8=");
        assert_eq!(base64_encode(b"hi"), "aGk=");
        let t = Texture::new(1, "t", img);
        let js = serde_json::to_string(&t).unwrap();
        let t2: Texture = serde_json::from_str(&js).unwrap();
        assert_eq!(t2.image.rgba, t.image.rgba);
    }

    #[test]
    fn patterns_tile_and_sample() {
        for p in Pattern::ALL {
            let img = generate(p, 32, [0.5, 0.5, 0.5], [0.1, 0.1, 0.1]);
            assert_eq!(img.rgba.len(), 32 * 32 * 4);
        }
        let img = generate(Pattern::Checker, 16, [1.0; 3], [0.0; 3]);
        let a = img.sample_linear(Vec2::new(0.03, 0.03));
        let b = img.sample_linear(Vec2::new(1.03, -0.97));
        assert!((a - b).length() < 1e-4, "repeats");
    }

    #[test]
    fn dabs_paint_softly() {
        let mut img = Image::new(32, 32, [0, 0, 0, 255].repeat(32 * 32));
        img.dab(Vec2::new(0.5, 0.5), 6.0, [1.0, 1.0, 1.0], 1.0, 0.5);
        let at = |x: usize, y: usize| img.rgba[(y * 32 + x) * 4];
        assert_eq!(at(16, 16), 255);
        assert!(at(21, 16) > 0 && at(21, 16) < 255);
        assert_eq!(at(0, 0), 0);
    }
}

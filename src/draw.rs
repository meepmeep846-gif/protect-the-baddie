//! 2D drawing and animation, like Blender's Grease Pencil: strokes with pressure on layers,
//! keyframes that hold until the next one, materials with a line and/or fill color, and the
//! geometry behind it (stroke meshes, fills, the fill bucket, inbetweens) plus PNG/SVG export.
//!
//! Coordinates are canvas pixels: (0, 0) is the top left of the camera frame, y points down.

use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;
use std::sync::Arc;

/// sRGB color with straight (not premultiplied) alpha.
pub type Color = [u8; 4];

#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize)]
pub struct Point {
    pub x: f32,
    pub y: f32,
    /// 0..1, scales the line width.
    pub pressure: f32,
}

impl Point {
    pub fn new(x: f32, y: f32, pressure: f32) -> Self {
        Self { x, y, pressure }
    }
    fn xy(&self) -> (f32, f32) {
        (self.x, self.y)
    }
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct Stroke {
    pub points: Vec<Point>,
    /// Half the line width at full pressure, in canvas pixels.
    pub radius: f32,
    pub material: usize,
    /// The last point joins the first (shapes and fills).
    #[serde(default)]
    pub cyclic: bool,
    /// An area made by the fill bucket or a filled shape: painted in the material's fill color
    /// (or its line color when it has none), without a line.
    #[serde(default)]
    pub is_fill: bool,
    #[serde(skip)]
    pub selected: bool,
    /// Triangles of the fill, made when first needed.
    #[serde(skip)]
    fill_tris: Option<Arc<Vec<[u32; 3]>>>,
}

impl Stroke {
    pub fn new(points: Vec<Point>, radius: f32, material: usize, cyclic: bool) -> Self {
        Self {
            points,
            radius,
            material,
            cyclic,
            is_fill: false,
            selected: false,
            fill_tris: None,
        }
    }

    /// A filled area with the given outline.
    pub fn area(points: Vec<(f32, f32)>, material: usize) -> Self {
        let mut s = Self::new(
            points
                .into_iter()
                .map(|(x, y)| Point::new(x, y, 1.0))
                .collect(),
            0.5,
            material,
            true,
        );
        s.is_fill = true;
        s
    }

    /// What to paint: (fill color, line color).
    pub fn paints(&self, m: &Material) -> (Option<Color>, Option<Color>) {
        if self.is_fill {
            (Some(m.fill_color()), None)
        } else if self.cyclic {
            (
                m.fill,
                m.stroke.or(if m.fill.is_none() {
                    Some(m.line_color())
                } else {
                    None
                }),
            )
        } else {
            (None, Some(m.line_color()))
        }
    }

    /// Call after changing the points.
    pub fn changed(&mut self) {
        self.fill_tris = None;
    }

    /// Triangles that fill the outline (indices into `points`).
    pub fn fill_triangles(&mut self) -> Arc<Vec<[u32; 3]>> {
        if self.fill_tris.is_none() {
            let pts: Vec<(f32, f32)> = self.points.iter().map(Point::xy).collect();
            self.fill_tris = Some(Arc::new(triangulate(&pts)));
        }
        self.fill_tris.clone().unwrap_or_default()
    }

    pub fn bounds(&self) -> Option<Rect> {
        let mut r = Rect::empty();
        for p in &self.points {
            r.add(p.x, p.y);
        }
        (!r.is_empty()).then(|| r.grow(self.radius))
    }

    /// Distance from `(x, y)` to the line (0 inside a closed fill when `inside_counts`).
    pub fn distance(&self, x: f32, y: f32, inside_counts: bool) -> f32 {
        if inside_counts && self.cyclic && self.points.len() >= 3 {
            let pts: Vec<(f32, f32)> = self.points.iter().map(Point::xy).collect();
            if point_in_polygon(&pts, x, y) {
                return 0.0;
            }
        }
        let n = self.points.len();
        if n == 0 {
            return f32::INFINITY;
        }
        if n == 1 {
            return dist((x, y), self.points[0].xy());
        }
        let segs = if self.cyclic { n } else { n - 1 };
        (0..segs)
            .map(|i| seg_dist((x, y), self.points[i].xy(), self.points[(i + 1) % n].xy()))
            .fold(f32::INFINITY, f32::min)
    }

    pub fn transform(&mut self, f: impl Fn(f32, f32) -> (f32, f32)) {
        for p in &mut self.points {
            (p.x, p.y) = f(p.x, p.y);
        }
        self.changed();
    }
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Material {
    pub name: String,
    /// Line color; `None` draws no line.
    pub stroke: Option<Color>,
    /// Fill color for closed strokes; `None` leaves them open.
    pub fill: Option<Color>,
}

impl Material {
    fn new(name: &str, stroke: Option<Color>, fill: Option<Color>) -> Self {
        Self {
            name: name.into(),
            stroke,
            fill,
        }
    }
    /// The color a line drawn with this material gets.
    pub fn line_color(&self) -> Color {
        self.stroke.or(self.fill).unwrap_or([0, 0, 0, 255])
    }
    /// The color a fill made with this material gets.
    pub fn fill_color(&self) -> Color {
        self.fill.or(self.stroke).unwrap_or([0, 0, 0, 255])
    }
}

#[derive(Clone, Debug, Default, Serialize, Deserialize)]
pub struct Frame {
    pub strokes: Vec<Stroke>,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct Layer {
    pub name: String,
    pub visible: bool,
    pub locked: bool,
    pub opacity: f32,
    /// Show the keyframes before and after as onion skin.
    pub onion: bool,
    /// Keyframes: each one shows until the next.
    pub frames: BTreeMap<i32, Frame>,
}

impl Layer {
    pub fn new(name: &str) -> Self {
        Self {
            name: name.into(),
            visible: true,
            locked: false,
            opacity: 1.0,
            onion: true,
            frames: BTreeMap::new(),
        }
    }
    /// The keyframe shown at `frame`.
    pub fn key_at(&self, frame: i32) -> Option<i32> {
        self.frames.range(..=frame).next_back().map(|(k, _)| *k)
    }
    pub fn frame_at(&self, frame: i32) -> Option<&Frame> {
        self.key_at(frame).and_then(|k| self.frames.get(&k))
    }
    pub fn next_key(&self, frame: i32) -> Option<i32> {
        self.frames
            .range(frame.saturating_add(1)..)
            .next()
            .map(|(k, _)| *k)
    }
}

#[derive(Clone, Debug, Serialize, Deserialize)]
#[serde(default)]
pub struct Drawing {
    /// Size of the camera frame in pixels.
    pub width: u32,
    pub height: u32,
    pub background: Color,
    pub fps: u32,
    pub start: i32,
    pub end: i32,
    pub frame: i32,
    /// Bottom to top.
    pub layers: Vec<Layer>,
    pub active_layer: usize,
    pub materials: Vec<Material>,
    pub active_material: usize,
    /// How many keyframes before / after show as onion skin.
    pub onion_before: u32,
    pub onion_after: u32,
    pub onion: bool,
}

impl Default for Drawing {
    fn default() -> Self {
        let mut lines = Layer::new("Lines");
        lines.frames.insert(1, Frame::default());
        let mut fills = Layer::new("Fills");
        fills.frames.insert(1, Frame::default());
        let s = |r, g, b| Some([r, g, b, 255]);
        Self {
            width: 1920,
            height: 1080,
            background: [255, 255, 255, 255],
            fps: 24,
            start: 1,
            end: 48,
            frame: 1,
            layers: vec![fills, lines],
            active_layer: 1,
            materials: vec![
                Material::new("Black", s(20, 20, 22), None),
                Material::new("White", s(250, 250, 250), None),
                Material::new("Red", s(230, 50, 45), None),
                Material::new("Orange", s(255, 150, 50), None),
                Material::new("Yellow", s(250, 215, 50), None),
                Material::new("Green", s(60, 180, 75), None),
                Material::new("Blue", s(45, 110, 230), None),
                Material::new("Purple", s(145, 80, 210), None),
                Material::new("Grey", s(128, 128, 132), None),
                Material::new("Skin", None, s(245, 205, 170)),
                Material::new("Red fill", None, s(240, 90, 80)),
                Material::new("Yellow fill", None, s(255, 225, 110)),
                Material::new("Green fill", None, s(120, 200, 120)),
                Material::new("Blue fill", None, s(110, 160, 240)),
                Material::new("Grey fill", None, s(200, 200, 205)),
                Material::new("Black + white", s(20, 20, 22), s(250, 250, 250)),
            ],
            active_material: 0,
            onion_before: 1,
            onion_after: 1,
            onion: false,
        }
    }
}

impl Drawing {
    pub fn material(&self, i: usize) -> &Material {
        static FALLBACK: std::sync::OnceLock<Material> = std::sync::OnceLock::new();
        self.materials
            .get(i)
            .unwrap_or_else(|| FALLBACK.get_or_init(|| Material::new("Missing", None, None)))
    }

    pub fn frames_total(&self) -> i32 {
        (self.end - self.start + 1).max(1)
    }

    /// Keeps indices and ranges valid (after loading or deleting).
    pub fn fix(&mut self) {
        if self.layers.is_empty() {
            self.layers.push(Layer::new("Lines"));
        }
        if self.materials.is_empty() {
            self.materials
                .push(Material::new("Black", Some([20, 20, 22, 255]), None));
        }
        self.active_layer = self.active_layer.min(self.layers.len() - 1);
        self.active_material = self.active_material.min(self.materials.len() - 1);
        self.width = self.width.clamp(16, 8192);
        self.height = self.height.clamp(16, 8192);
        self.fps = self.fps.clamp(1, 120);
        if self.end < self.start {
            self.end = self.start;
        }
    }

    /// All keyframe numbers of all layers, sorted.
    pub fn all_keys(&self) -> Vec<i32> {
        let mut k: Vec<i32> = self
            .layers
            .iter()
            .flat_map(|l| l.frames.keys().copied())
            .collect();
        k.sort_unstable();
        k.dedup();
        k
    }

    /// The frame a layer is drawn into at the current frame, made if needed: drawing where a
    /// layer only holds an earlier keyframe starts a new one (a copy of it if `additive`).
    pub fn frame_for_drawing(&mut self, layer: usize, additive: bool) -> &mut Frame {
        let f = self.frame;
        let l = &mut self.layers[layer];
        if !l.frames.contains_key(&f) {
            let copy = if additive {
                l.frame_at(f).cloned().unwrap_or_default()
            } else {
                Frame::default()
            };
            l.frames.insert(f, copy);
        }
        l.frames.get_mut(&f).expect("just made")
    }

    /// Strokes of every layer shown now, bottom first: (layer, stroke).
    pub fn visible_strokes(&self) -> Vec<(usize, &Stroke)> {
        let mut out = Vec::new();
        for (li, l) in self.layers.iter().enumerate() {
            if !l.visible {
                continue;
            }
            if let Some(fr) = l.frame_at(self.frame) {
                out.extend(fr.strokes.iter().map(|s| (li, s)));
            }
        }
        out
    }

    /// Makes inbetween keyframes on `layer` between the keyframes around the current frame.
    /// Returns how many frames were made.
    pub fn interpolate(&mut self, layer: usize, ease: bool) -> usize {
        let f = self.frame;
        let Some(l) = self.layers.get_mut(layer) else {
            return 0;
        };
        let Some(a) = l.key_at(f) else { return 0 };
        let Some(b) = l.next_key(f) else { return 0 };
        if b - a < 2 {
            return 0;
        }
        let (fa, fb) = (l.frames[&a].clone(), l.frames[&b].clone());
        for k in a + 1..b {
            let mut t = (k - a) as f32 / (b - a) as f32;
            if ease {
                t = t * t * (3.0 - 2.0 * t);
            }
            l.frames.insert(k, inbetween(&fa, &fb, t));
        }
        (b - a - 1) as usize
    }
}

// ----------------------------------------------------------------------
// Geometry

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Rect {
    pub x0: f32,
    pub y0: f32,
    pub x1: f32,
    pub y1: f32,
}

impl Rect {
    pub fn empty() -> Self {
        Self {
            x0: f32::INFINITY,
            y0: f32::INFINITY,
            x1: f32::NEG_INFINITY,
            y1: f32::NEG_INFINITY,
        }
    }
    pub fn add(&mut self, x: f32, y: f32) {
        self.x0 = self.x0.min(x);
        self.y0 = self.y0.min(y);
        self.x1 = self.x1.max(x);
        self.y1 = self.y1.max(y);
    }
    pub fn union(&mut self, o: Rect) {
        self.add(o.x0, o.y0);
        self.add(o.x1, o.y1);
    }
    pub fn is_empty(&self) -> bool {
        self.x0 > self.x1
    }
    pub fn grow(self, d: f32) -> Self {
        Self {
            x0: self.x0 - d,
            y0: self.y0 - d,
            x1: self.x1 + d,
            y1: self.y1 + d,
        }
    }
    pub fn center(&self) -> (f32, f32) {
        ((self.x0 + self.x1) * 0.5, (self.y0 + self.y1) * 0.5)
    }
}

fn dist(a: (f32, f32), b: (f32, f32)) -> f32 {
    ((a.0 - b.0).powi(2) + (a.1 - b.1).powi(2)).sqrt()
}

fn seg_dist(p: (f32, f32), a: (f32, f32), b: (f32, f32)) -> f32 {
    let (dx, dy) = (b.0 - a.0, b.1 - a.1);
    let l2 = dx * dx + dy * dy;
    let t = if l2 > 0.0 {
        (((p.0 - a.0) * dx + (p.1 - a.1) * dy) / l2).clamp(0.0, 1.0)
    } else {
        0.0
    };
    dist(p, (a.0 + dx * t, a.1 + dy * t))
}

pub fn point_in_polygon(pts: &[(f32, f32)], x: f32, y: f32) -> bool {
    let mut inside = false;
    let n = pts.len();
    let mut j = n.wrapping_sub(1);
    for i in 0..n {
        let (xi, yi) = pts[i];
        let (xj, yj) = pts[j];
        if (yi > y) != (yj > y) && x < (xj - xi) * (y - yi) / (yj - yi) + xi {
            inside = !inside;
        }
        j = i;
    }
    inside
}

/// How strongly pressure thins a line (a light pressure still leaves a visible line).
pub fn width_at(radius: f32, pressure: f32) -> f32 {
    radius * (0.15 + 0.85 * pressure.clamp(0.0, 1.0))
}

/// Triangles for a line with round ends and round sharp corners, in canvas coordinates.
#[allow(clippy::needless_range_loop)]
pub fn line_mesh(s: &Stroke, pos: &mut Vec<(f32, f32)>, idx: &mut Vec<u32>) {
    let pts = &s.points;
    let n = pts.len();
    if n == 0 {
        return;
    }
    let disc = |pos: &mut Vec<(f32, f32)>, idx: &mut Vec<u32>, c: (f32, f32), r: f32| {
        let seg = ((r * 1.2).sqrt() * 4.0).clamp(8.0, 32.0) as u32;
        let base = pos.len() as u32;
        pos.push(c);
        for k in 0..seg {
            let a = k as f32 / seg as f32 * std::f32::consts::TAU;
            pos.push((c.0 + r * a.cos(), c.1 + r * a.sin()));
        }
        for k in 0..seg {
            idx.extend([base, base + 1 + k, base + 1 + (k + 1) % seg]);
        }
    };
    if n == 1 {
        disc(pos, idx, pts[0].xy(), width_at(s.radius, pts[0].pressure));
        return;
    }
    let closed = s.cyclic && n >= 3;
    let get = |i: isize| -> &Point {
        let i = if closed {
            i.rem_euclid(n as isize) as usize
        } else {
            i.clamp(0, n as isize - 1) as usize
        };
        &pts[i]
    };
    let base = pos.len() as u32;
    let count = if closed { n + 1 } else { n };
    for i in 0..count {
        let i = i as isize;
        let p = get(i);
        let a = get(i - 1);
        let b = get(i + 1);
        let (mut tx, mut ty) = (b.x - a.x, b.y - a.y);
        let l = (tx * tx + ty * ty).sqrt();
        if l < 1e-6 {
            (tx, ty) = (1.0, 0.0);
        } else {
            (tx, ty) = (tx / l, ty / l);
        }
        let r = width_at(s.radius, p.pressure);
        pos.push((p.x - ty * r, p.y + tx * r));
        pos.push((p.x + ty * r, p.y - tx * r));
    }
    for i in 0..count as u32 - 1 {
        let k = base + i * 2;
        idx.extend([k, k + 1, k + 2, k + 1, k + 3, k + 2]);
    }
    // Round ends and rounded sharp corners.
    for i in 0..n {
        let corner = if (i == 0 || i == n - 1) && !closed {
            true
        } else {
            let (a, p, b) = (get(i as isize - 1), &pts[i], get(i as isize + 1));
            let (ux, uy) = (p.x - a.x, p.y - a.y);
            let (vx, vy) = (b.x - p.x, b.y - p.y);
            let lu = (ux * ux + uy * uy).sqrt();
            let lv = (vx * vx + vy * vy).sqrt();
            lu > 1e-6 && lv > 1e-6 && (ux * vx + uy * vy) / (lu * lv) < 0.85
        };
        if corner {
            disc(pos, idx, pts[i].xy(), width_at(s.radius, pts[i].pressure));
        }
    }
}

/// The outline of a line as one polygon (for SVG): the left side, a round end, the right side
/// back, a round start.
#[allow(clippy::needless_range_loop)]
pub fn line_outline(s: &Stroke) -> Vec<(f32, f32)> {
    let pts = &s.points;
    let n = pts.len();
    let r0 = |p: &Point| width_at(s.radius, p.pressure);
    if n == 0 {
        return Vec::new();
    }
    let circle = |c: &Point, a0: f32, steps: usize| -> Vec<(f32, f32)> {
        (0..=steps)
            .map(|k| {
                let a = a0 + std::f32::consts::PI * k as f32 / steps as f32;
                (c.x + r0(c) * a.cos(), c.y + r0(c) * a.sin())
            })
            .collect()
    };
    if n == 1 {
        let mut v = circle(&pts[0], 0.0, 12);
        v.extend(circle(&pts[0], std::f32::consts::PI, 12));
        return v;
    }
    let normal = |i: usize| -> (f32, f32) {
        let a = &pts[i.saturating_sub(1)];
        let b = &pts[(i + 1).min(n - 1)];
        let (tx, ty) = (b.x - a.x, b.y - a.y);
        let l = (tx * tx + ty * ty).sqrt().max(1e-6);
        (-ty / l, tx / l)
    };
    let mut left = Vec::with_capacity(n * 2 + 26);
    for i in 0..n {
        let (nx, ny) = normal(i);
        let r = r0(&pts[i]);
        left.push((pts[i].x + nx * r, pts[i].y + ny * r));
    }
    let (nx, ny) = normal(n - 1);
    left.extend(circle(&pts[n - 1], ny.atan2(nx), 10));
    for i in (0..n).rev() {
        let (nx, ny) = normal(i);
        let r = r0(&pts[i]);
        left.push((pts[i].x - nx * r, pts[i].y - ny * r));
    }
    let (nx, ny) = normal(0);
    left.extend(circle(&pts[0], (-ny).atan2(-nx), 10));
    left
}

fn signed_area(p: &[(f32, f32)]) -> f32 {
    let n = p.len();
    (0..n)
        .map(|i| {
            let (a, b) = (p[i], p[(i + 1) % n]);
            a.0 * b.1 - b.0 * a.1
        })
        .sum::<f32>()
        * 0.5
}

/// Ear clipping. Works for any simple polygon; falls back to a fan where it gets stuck
/// (self-crossing outlines).
pub fn triangulate(pts: &[(f32, f32)]) -> Vec<[u32; 3]> {
    let mut idx: Vec<u32> = Vec::with_capacity(pts.len());
    for (i, p) in pts.iter().enumerate() {
        if idx.last().is_none_or(|&l| dist(pts[l as usize], *p) > 1e-4) {
            idx.push(i as u32);
        }
    }
    while idx.len() > 3 && dist(pts[idx[0] as usize], pts[*idx.last().unwrap() as usize]) <= 1e-4 {
        idx.pop();
    }
    let mut out = Vec::new();
    if idx.len() < 3 {
        return out;
    }
    let poly: Vec<(f32, f32)> = idx.iter().map(|&i| pts[i as usize]).collect();
    let ccw = signed_area(&poly) > 0.0;
    let cross = |a: (f32, f32), b: (f32, f32), c: (f32, f32)| {
        (b.0 - a.0) * (c.1 - a.1) - (b.1 - a.1) * (c.0 - a.0)
    };
    let convex = |a, b, c| {
        let k = cross(a, b, c);
        if ccw {
            k > 0.0
        } else {
            k < 0.0
        }
    };
    let inside = |p: (f32, f32), a, b, c| {
        let d1 = cross(a, b, p);
        let d2 = cross(b, c, p);
        let d3 = cross(c, a, p);
        let neg = d1 < 0.0 || d2 < 0.0 || d3 < 0.0;
        let pos = d1 > 0.0 || d2 > 0.0 || d3 > 0.0;
        !(neg && pos)
    };
    let mut guard = 0;
    while idx.len() > 3 && guard < 100_000 {
        guard += 1;
        let m = idx.len();
        let mut clipped = false;
        for i in 0..m {
            let (ia, ib, ic) = (idx[(i + m - 1) % m], idx[i], idx[(i + 1) % m]);
            let (a, b, c) = (pts[ia as usize], pts[ib as usize], pts[ic as usize]);
            if !convex(a, b, c) {
                continue;
            }
            let blocked = idx.iter().any(|&j| {
                j != ia && j != ib && j != ic && {
                    let p = pts[j as usize];
                    p != a && p != b && p != c && inside(p, a, b, c)
                }
            });
            if blocked {
                continue;
            }
            out.push([ia, ib, ic]);
            idx.remove(i);
            clipped = true;
            break;
        }
        if !clipped {
            // Self-crossing: fan out the rest.
            for k in 1..idx.len() - 1 {
                out.push([idx[0], idx[k], idx[k + 1]]);
            }
            return out;
        }
    }
    if idx.len() == 3 {
        out.push([idx[0], idx[1], idx[2]]);
    }
    out
}

/// Smooths a freehand line a little (ends stay put).
pub fn smooth(points: &mut [Point], amount: f32, passes: usize) {
    let n = points.len();
    if n < 3 || amount <= 0.0 {
        return;
    }
    for _ in 0..passes {
        let old = points.to_vec();
        for i in 1..n - 1 {
            let (a, b) = (&old[i - 1], &old[i + 1]);
            let p = &mut points[i];
            p.x += ((a.x + b.x) * 0.5 - p.x) * amount;
            p.y += ((a.y + b.y) * 0.5 - p.y) * amount;
            p.pressure += ((a.pressure + b.pressure) * 0.5 - p.pressure) * amount * 0.5;
        }
    }
}

/// Drops points that add almost nothing (Ramer–Douglas–Peucker).
pub fn simplify(points: &[Point], tolerance: f32) -> Vec<Point> {
    let n = points.len();
    if n < 3 {
        return points.to_vec();
    }
    let mut keep = vec![false; n];
    keep[0] = true;
    keep[n - 1] = true;
    let mut stack = vec![(0, n - 1)];
    while let Some((a, b)) = stack.pop() {
        let mut best = (0.0, 0);
        for i in a + 1..b {
            let d = seg_dist(points[i].xy(), points[a].xy(), points[b].xy());
            // Keep pressure changes too.
            let pa = points[a].pressure
                + (points[b].pressure - points[a].pressure) * (i - a) as f32 / (b - a) as f32;
            let d = d.max((points[i].pressure - pa).abs() * 8.0 * tolerance);
            if d > best.0 {
                best = (d, i);
            }
        }
        if best.0 > tolerance {
            keep[best.1] = true;
            stack.push((a, best.1));
            stack.push((best.1, b));
        }
    }
    points
        .iter()
        .zip(keep)
        .filter_map(|(p, k)| k.then_some(*p))
        .collect()
}

/// Evenly spaced copy of a line with `count` points.
fn resample(points: &[Point], count: usize) -> Vec<Point> {
    if points.is_empty() || count == 0 {
        return Vec::new();
    }
    if points.len() == 1 || count == 1 {
        return vec![points[0]; count];
    }
    let mut lens = vec![0.0];
    for w in points.windows(2) {
        lens.push(lens.last().unwrap() + dist(w[0].xy(), w[1].xy()));
    }
    let total = *lens.last().unwrap();
    let mut out = Vec::with_capacity(count);
    let mut j = 0;
    for k in 0..count {
        let d = total * k as f32 / (count - 1) as f32;
        while j + 2 < points.len() && lens[j + 1] < d {
            j += 1;
        }
        let seg = (lens[j + 1] - lens[j]).max(1e-6);
        let t = ((d - lens[j]) / seg).clamp(0.0, 1.0);
        let (a, b) = (points[j], points[j + 1]);
        out.push(Point::new(
            a.x + (b.x - a.x) * t,
            a.y + (b.y - a.y) * t,
            a.pressure + (b.pressure - a.pressure) * t,
        ));
    }
    out
}

/// A frame between `a` (t = 0) and `b` (t = 1): strokes are paired in order.
pub fn inbetween(a: &Frame, b: &Frame, t: f32) -> Frame {
    let mut strokes = Vec::new();
    for (sa, sb) in a.strokes.iter().zip(&b.strokes) {
        let count = sa.points.len().max(sb.points.len()).max(2);
        let pa = resample(&sa.points, count);
        let pb = resample(&sb.points, count);
        let points = pa
            .iter()
            .zip(&pb)
            .map(|(p, q)| {
                Point::new(
                    p.x + (q.x - p.x) * t,
                    p.y + (q.y - p.y) * t,
                    p.pressure + (q.pressure - p.pressure) * t,
                )
            })
            .collect();
        strokes.push(Stroke::new(
            points,
            sa.radius + (sb.radius - sa.radius) * t,
            if t < 0.5 { sa.material } else { sb.material },
            sa.cyclic && sb.cyclic,
        ));
        if let Some(last) = strokes.last_mut() {
            last.is_fill = sa.is_fill && sb.is_fill;
        }
    }
    Frame { strokes }
}

/// Removes the points within `r` of (x, y); a line that loses points in the middle splits in
/// two. Returns whether anything changed.
pub fn erase_points(strokes: &mut Vec<Stroke>, x: f32, y: f32, r: f32) -> bool {
    let mut changed = false;
    let mut out = Vec::with_capacity(strokes.len());
    for s in strokes.drain(..) {
        let hit = |p: &Point| dist((p.x, p.y), (x, y)) <= r + width_at(s.radius, p.pressure) * 0.5;
        if !s.points.iter().any(hit) {
            out.push(s);
            continue;
        }
        changed = true;
        if s.cyclic {
            // A shape or fill loses its outline: take it away whole.
            continue;
        }
        let mut piece: Vec<Point> = Vec::new();
        for p in &s.points {
            if hit(p) {
                if piece.len() >= 2 {
                    out.push(Stroke::new(
                        std::mem::take(&mut piece),
                        s.radius,
                        s.material,
                        false,
                    ));
                }
                piece.clear();
            } else {
                piece.push(*p);
            }
        }
        if piece.len() >= 2 {
            out.push(Stroke::new(piece, s.radius, s.material, false));
        }
    }
    *strokes = out;
    changed
}

/// The fill bucket: finds the area around (x, y) closed by the given lines (gaps up to `gap`
/// pixels are closed too) and returns its outline. `None` if the area is open to the edge of
/// `area`.
pub fn fill_area(
    lines: &[&Stroke],
    area: Rect,
    x: f32,
    y: f32,
    gap: f32,
    max_cells: usize,
) -> Option<Vec<(f32, f32)>> {
    let w_px = (area.x1 - area.x0).max(1.0);
    let h_px = (area.y1 - area.y0).max(1.0);
    let cell = ((w_px * h_px) / max_cells as f32).sqrt().max(0.5);
    let w = (w_px / cell).ceil() as usize + 2;
    let h = (h_px / cell).ceil() as usize + 2;
    let to_cell = |px: f32, py: f32| -> (f32, f32) {
        ((px - area.x0) / cell + 1.0, (py - area.y0) / cell + 1.0)
    };
    let mut wall = vec![false; w * h];
    let mut stamp = |cx: f32, cy: f32, r: f32| {
        let r = r.max(0.75);
        let (x0, x1) = (
            (cx - r).floor().max(0.0) as usize,
            ((cx + r).ceil() as usize).min(w - 1),
        );
        let (y0, y1) = (
            (cy - r).floor().max(0.0) as usize,
            ((cy + r).ceil() as usize).min(h - 1),
        );
        for yy in y0..=y1 {
            for xx in x0..=x1 {
                let (dx, dy) = (xx as f32 + 0.5 - cx, yy as f32 + 0.5 - cy);
                if dx * dx + dy * dy <= r * r {
                    wall[yy * w + xx] = true;
                }
            }
        }
    };
    let mut segment = |a: (f32, f32, f32), b: (f32, f32, f32)| {
        let (ax, ay) = to_cell(a.0, a.1);
        let (bx, by) = to_cell(b.0, b.1);
        let steps = (((bx - ax).powi(2) + (by - ay).powi(2)).sqrt() * 2.0)
            .ceil()
            .max(1.0) as usize;
        for k in 0..=steps {
            let t = k as f32 / steps as f32;
            let r = a.2 + (b.2 - a.2) * t;
            stamp(ax + (bx - ax) * t, ay + (by - ay) * t, r / cell);
        }
    };
    let mut ends: Vec<(f32, f32)> = Vec::new();
    for s in lines {
        let n = s.points.len();
        let at = |i: usize| {
            let p = &s.points[i];
            (p.x, p.y, width_at(s.radius, p.pressure))
        };
        if n == 1 {
            segment(at(0), at(0));
        }
        let segs = if s.cyclic { n } else { n.saturating_sub(1) };
        for i in 0..segs {
            segment(at(i), at((i + 1) % n));
        }
        if !s.cyclic && n >= 1 {
            ends.push((s.points[0].x, s.points[0].y));
            ends.push((s.points[n - 1].x, s.points[n - 1].y));
        }
    }
    // Close small gaps: join each open end to the nearest other end close enough.
    if gap > 0.0 {
        for (i, a) in ends.iter().enumerate() {
            let best = ends
                .iter()
                .enumerate()
                .filter(|(j, _)| *j != i)
                .map(|(_, b)| (dist((a.0, a.1), (b.0, b.1)), b))
                .filter(|(d, _)| *d > 0.5 && *d <= gap)
                .min_by(|x, y| x.0.total_cmp(&y.0));
            if let Some((_, b)) = best {
                segment((a.0, a.1, 0.75 * cell), (b.0, b.1, 0.75 * cell));
            }
        }
    }
    let (sx, sy) = to_cell(x, y);
    let (sx, sy) = (sx as isize, sy as isize);
    if sx <= 0 || sy <= 0 || sx as usize >= w - 1 || sy as usize >= h - 1 {
        return None;
    }
    let start = sy as usize * w + sx as usize;
    if wall[start] {
        return None;
    }
    // Flood fill; touching the border means the area is open.
    let mut region = vec![false; w * h];
    let mut stack = vec![start];
    region[start] = true;
    while let Some(i) = stack.pop() {
        let (cx, cy) = (i % w, i / w);
        if cx == 0 || cy == 0 || cx == w - 1 || cy == h - 1 {
            return None;
        }
        for j in [i - 1, i + 1, i - w, i + w] {
            if !wall[j] && !region[j] {
                region[j] = true;
                stack.push(j);
            }
        }
    }
    // Reach in under the lines a little, so no seam shows between fill and line.
    let grow = 2;
    for _ in 0..grow {
        let old = region.clone();
        for yy in 1..h - 1 {
            for xx in 1..w - 1 {
                let i = yy * w + xx;
                if !old[i] && (old[i - 1] || old[i + 1] || old[i - w] || old[i + w]) {
                    region[i] = true;
                }
            }
        }
    }
    let contour = trace(&region, w, h)?;
    let pts: Vec<Point> = contour
        .iter()
        .map(|&(cx, cy)| {
            Point::new(
                area.x0 + (cx as f32 + 0.5 - 1.0) * cell,
                area.y0 + (cy as f32 + 0.5 - 1.0) * cell,
                1.0,
            )
        })
        .collect();
    let mut closed = pts.clone();
    closed.push(pts[0]);
    let mut simple = simplify(&closed, cell * 0.7);
    simple.pop();
    if simple.len() < 3 {
        return None;
    }
    Some(simple.iter().map(|p| (p.x, p.y)).collect())
}

/// Outer boundary of the set cells, by Moore-neighbor tracing (clockwise, y down).
fn trace(mask: &[bool], w: usize, h: usize) -> Option<Vec<(usize, usize)>> {
    let first = mask.iter().position(|&m| m)?;
    let at = |x: isize, y: isize| -> bool {
        x >= 0
            && y >= 0
            && (x as usize) < w
            && (y as usize) < h
            && mask[y as usize * w + x as usize]
    };
    const DIRS: [(isize, isize); 8] = [
        (-1, 0),
        (-1, -1),
        (0, -1),
        (1, -1),
        (1, 0),
        (1, 1),
        (0, 1),
        (-1, 1),
    ];
    let s = ((first % w) as isize, (first / w) as isize);
    let mut c = s;
    let mut back = 0usize; // west of the first cell is outside
    let mut out = vec![(s.0 as usize, s.1 as usize)];
    let mut second: Option<(isize, isize)> = None;
    for _ in 0..(w * h * 4) {
        let mut next = None;
        for i in 1..=8 {
            let d = (back + i) % 8;
            let n = (c.0 + DIRS[d].0, c.1 + DIRS[d].1);
            if at(n.0, n.1) {
                let prev = (c.0 + DIRS[(d + 7) % 8].0, c.1 + DIRS[(d + 7) % 8].1);
                let rel = (prev.0 - n.0, prev.1 - n.1);
                back = DIRS.iter().position(|&v| v == rel).unwrap_or(0);
                next = Some(n);
                break;
            }
        }
        let Some(n) = next else {
            return Some(out); // a single cell
        };
        if c == s {
            match second {
                None => second = Some(n),
                Some(sec) if sec == n => break,
                _ => {}
            }
        }
        c = n;
        if c != s {
            out.push((c.0 as usize, c.1 as usize));
        }
    }
    Some(out)
}

// ----------------------------------------------------------------------
// Export

/// Every triangle of the frame, in drawing order: (positions, color with layer opacity).
pub fn frame_triangles(d: &mut Drawing, frame: i32) -> Vec<([(f32, f32); 3], Color)> {
    let mut tris = Vec::new();
    let materials = d.materials.clone();
    for l in &mut d.layers {
        if !l.visible {
            continue;
        }
        let Some(k) = l.key_at(frame) else { continue };
        let opacity = l.opacity;
        let Some(fr) = l.frames.get_mut(&k) else {
            continue;
        };
        for s in &mut fr.strokes {
            let m = materials.get(s.material).cloned().unwrap_or(Material::new(
                "",
                Some([0, 0, 0, 255]),
                None,
            ));
            let with_opacity = |c: Color| [c[0], c[1], c[2], (c[3] as f32 * opacity).round() as u8];
            let (fill, line) = s.paints(&m);
            if let Some(fill) = fill.filter(|_| s.points.len() >= 3) {
                let t = s.fill_triangles();
                for tri in t.iter() {
                    let p = |i: u32| s.points[i as usize].xy();
                    tris.push(([p(tri[0]), p(tri[1]), p(tri[2])], with_opacity(fill)));
                }
            }
            if let Some(c) = line {
                let (mut pos, mut idx) = (Vec::new(), Vec::new());
                line_mesh(s, &mut pos, &mut idx);
                for t in idx.chunks_exact(3) {
                    tris.push((
                        [pos[t[0] as usize], pos[t[1] as usize], pos[t[2] as usize]],
                        with_opacity(c),
                    ));
                }
            }
        }
    }
    tris
}

/// Renders a frame to RGBA pixels (straight alpha) at the drawing's size, scaled by `scale`.
pub fn render_rgba(
    d: &mut Drawing,
    frame: i32,
    scale: f32,
    transparent: bool,
) -> (u32, u32, Vec<u8>) {
    let w = ((d.width as f32 * scale).round() as u32).max(1);
    let h = ((d.height as f32 * scale).round() as u32).max(1);
    let mut px = vec![0f32; (w * h * 4) as usize];
    if !transparent {
        let b = d.background;
        for c in px.chunks_exact_mut(4) {
            c[0] = b[0] as f32 / 255.0;
            c[1] = b[1] as f32 / 255.0;
            c[2] = b[2] as f32 / 255.0;
            c[3] = b[3] as f32 / 255.0;
        }
    }
    // Four samples per pixel for smooth edges.
    const SAMPLES: [(f32, f32); 4] = [
        (0.375, 0.125),
        (0.875, 0.375),
        (0.125, 0.625),
        (0.625, 0.875),
    ];
    for (tri, color) in frame_triangles(d, frame) {
        let p: Vec<(f32, f32)> = tri.iter().map(|&(x, y)| (x * scale, y * scale)).collect();
        let area = (p[1].0 - p[0].0) * (p[2].1 - p[0].1) - (p[1].1 - p[0].1) * (p[2].0 - p[0].0);
        if area.abs() < 1e-6 {
            continue;
        }
        let x0 = p
            .iter()
            .map(|q| q.0)
            .fold(f32::INFINITY, f32::min)
            .floor()
            .max(0.0) as u32;
        let x1 = (p
            .iter()
            .map(|q| q.0)
            .fold(f32::NEG_INFINITY, f32::max)
            .ceil() as i64)
            .clamp(0, w as i64) as u32;
        let y0 = p
            .iter()
            .map(|q| q.1)
            .fold(f32::INFINITY, f32::min)
            .floor()
            .max(0.0) as u32;
        let y1 = (p
            .iter()
            .map(|q| q.1)
            .fold(f32::NEG_INFINITY, f32::max)
            .ceil() as i64)
            .clamp(0, h as i64) as u32;
        let edge = |a: (f32, f32), b: (f32, f32), x: f32, y: f32| {
            (b.0 - a.0) * (y - a.1) - (b.1 - a.1) * (x - a.0)
        };
        let src = [
            color[0] as f32 / 255.0,
            color[1] as f32 / 255.0,
            color[2] as f32 / 255.0,
            color[3] as f32 / 255.0,
        ];
        for y in y0..y1 {
            for x in x0..x1 {
                let mut hits = 0;
                for (sx, sy) in SAMPLES {
                    let (fx, fy) = (x as f32 + sx, y as f32 + sy);
                    let e0 = edge(p[0], p[1], fx, fy);
                    let e1 = edge(p[1], p[2], fx, fy);
                    let e2 = edge(p[2], p[0], fx, fy);
                    if (e0 >= 0.0 && e1 >= 0.0 && e2 >= 0.0)
                        || (e0 <= 0.0 && e1 <= 0.0 && e2 <= 0.0)
                    {
                        hits += 1;
                    }
                }
                if hits == 0 {
                    continue;
                }
                let a = src[3] * hits as f32 / 4.0;
                let i = ((y * w + x) * 4) as usize;
                let da = px[i + 3];
                let out_a = a + da * (1.0 - a);
                if out_a > 0.0 {
                    for c in 0..3 {
                        px[i + c] = (src[c] * a + px[i + c] * da * (1.0 - a)) / out_a;
                    }
                }
                px[i + 3] = out_a;
            }
        }
    }
    let bytes = px
        .iter()
        .map(|v| (v.clamp(0.0, 1.0) * 255.0).round() as u8)
        .collect();
    (w, h, bytes)
}

/// The animation as an animated PNG (plays in browsers and on iPhone / iPad), at most
/// `max_side` pixels wide or high. Frames where nothing changes are stored once and shown longer.
pub fn to_apng(d: &mut Drawing, max_side: u32) -> Result<Vec<u8>, png::EncodingError> {
    let scale = (max_side as f32 / d.width.max(d.height) as f32).min(1.0);
    let w = ((d.width as f32 * scale).round() as u32).max(1);
    let h = ((d.height as f32 * scale).round() as u32).max(1);
    let (start, end) = (d.start, d.end);
    let mut cuts = vec![start];
    cuts.extend(d.all_keys().into_iter().filter(|&k| k > start && k <= end));
    let mut out = Vec::new();
    {
        let mut enc = png::Encoder::new(&mut out, w, h);
        enc.set_color(png::ColorType::Rgba);
        enc.set_depth(png::BitDepth::Eight);
        enc.set_animated(cuts.len() as u32, 0)?;
        let mut writer = enc.write_header()?;
        for (i, &f) in cuts.iter().enumerate() {
            let next = cuts.get(i + 1).copied().unwrap_or(end + 1);
            let len = (next - f).clamp(1, u16::MAX as i32) as u16;
            writer.set_frame_delay(len, d.fps.min(u16::MAX as u32) as u16)?;
            let (_, _, px) = render_rgba(d, f, scale, false);
            writer.write_image_data(&px)?;
        }
        writer.finish()?;
    }
    Ok(out)
}

fn hex(c: Color) -> String {
    format!("#{:02x}{:02x}{:02x}", c[0], c[1], c[2])
}

fn svg_path(pts: &[(f32, f32)]) -> String {
    let mut d = String::new();
    for (i, (x, y)) in pts.iter().enumerate() {
        d += &format!("{}{:.1} {:.1} ", if i == 0 { "M" } else { "L" }, x, y);
    }
    d.push('Z');
    d
}

fn svg_frame(d: &mut Drawing, layer: usize, key: i32) -> String {
    let materials = d.materials.clone();
    let mut out = String::new();
    let Some(fr) = d.layers[layer].frames.get_mut(&key) else {
        return out;
    };
    for s in &mut fr.strokes {
        let m = materials.get(s.material).cloned().unwrap_or(Material::new(
            "",
            Some([0, 0, 0, 255]),
            None,
        ));
        let alpha = |c: Color| {
            if c[3] < 255 {
                format!(" fill-opacity=\"{:.3}\"", c[3] as f32 / 255.0)
            } else {
                String::new()
            }
        };
        let (fill, line) = s.paints(&m);
        if let Some(f) = fill {
            let pts: Vec<(f32, f32)> = s.points.iter().map(Point::xy).collect();
            out += &format!(
                "<path d=\"{}\" fill=\"{}\"{}/>\n",
                svg_path(&pts),
                hex(f),
                alpha(f)
            );
        }
        if let Some(c) = line {
            if s.cyclic {
                let pts: Vec<(f32, f32)> = s.points.iter().map(Point::xy).collect();
                let avg = s
                    .points
                    .iter()
                    .map(|p| width_at(s.radius, p.pressure))
                    .sum::<f32>()
                    / s.points.len().max(1) as f32;
                let opacity = if c[3] < 255 {
                    format!(" stroke-opacity=\"{:.3}\"", c[3] as f32 / 255.0)
                } else {
                    String::new()
                };
                out += &format!(
                    "<path d=\"{}\" fill=\"none\" stroke=\"{}\" stroke-width=\"{:.2}\" stroke-linejoin=\"round\"{opacity}/>\n",
                    svg_path(&pts),
                    hex(c),
                    avg * 2.0,
                );
            } else {
                out += &format!(
                    "<path d=\"{}\" fill=\"{}\"{}/>\n",
                    svg_path(&line_outline(s)),
                    hex(c),
                    alpha(c)
                );
            }
        }
    }
    out
}

/// The current frame as SVG, or with `animated` every frame, played in a loop (SMIL).
pub fn to_svg(d: &mut Drawing, animated: bool) -> String {
    let mut out = format!(
        "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"{w}\" height=\"{h}\" viewBox=\"0 0 {w} {h}\">\n<rect width=\"{w}\" height=\"{h}\" fill=\"{bg}\"/>\n",
        w = d.width,
        h = d.height,
        bg = hex(d.background)
    );
    let total = d.frames_total() as f32;
    let dur = total / d.fps as f32;
    for li in 0..d.layers.len() {
        let l = &d.layers[li];
        if !l.visible {
            continue;
        }
        out += &format!("<g opacity=\"{:.3}\">\n", l.opacity);
        if animated {
            let keys: Vec<i32> = l.frames.keys().copied().collect();
            for (ki, &k) in keys.iter().enumerate() {
                let from = k.max(d.start);
                let to = keys
                    .get(ki + 1)
                    .copied()
                    .unwrap_or(d.end + 1)
                    .min(d.end + 1);
                if to <= from || from > d.end {
                    continue;
                }
                let t0 = (from - d.start) as f32 / total;
                let t1 = (to - d.start) as f32 / total;
                let anim = if t0 <= 0.0 && t1 >= 1.0 {
                    String::new()
                } else if t0 <= 0.0 {
                    format!("<animate attributeName=\"display\" values=\"inline;none\" keyTimes=\"0;{t1:.5}\" dur=\"{dur:.3}s\" calcMode=\"discrete\" repeatCount=\"indefinite\"/>")
                } else if t1 >= 1.0 {
                    format!("<animate attributeName=\"display\" values=\"none;inline\" keyTimes=\"0;{t0:.5}\" dur=\"{dur:.3}s\" calcMode=\"discrete\" repeatCount=\"indefinite\"/>")
                } else {
                    format!("<animate attributeName=\"display\" values=\"none;inline;none\" keyTimes=\"0;{t0:.5};{t1:.5}\" dur=\"{dur:.3}s\" calcMode=\"discrete\" repeatCount=\"indefinite\"/>")
                };
                out += &format!("<g>{anim}\n{}</g>\n", svg_frame(d, li, k));
            }
        } else if let Some(k) = d.layers[li].key_at(d.frame) {
            out += &svg_frame(d, li, k);
        }
        out += "</g>\n";
    }
    out += "</svg>\n";
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    fn line(pts: &[(f32, f32)]) -> Stroke {
        Stroke::new(
            pts.iter().map(|&(x, y)| Point::new(x, y, 1.0)).collect(),
            4.0,
            0,
            false,
        )
    }

    #[test]
    fn keyframes_hold_until_the_next() {
        let mut l = Layer::new("L");
        l.frames.insert(1, Frame::default());
        l.frames.insert(10, Frame::default());
        assert_eq!(l.key_at(0), None);
        assert_eq!(l.key_at(5), Some(1));
        assert_eq!(l.key_at(10), Some(10));
        assert_eq!(l.key_at(99), Some(10));
        assert_eq!(l.next_key(1), Some(10));
        assert_eq!(l.next_key(10), None);
    }

    #[test]
    fn drawing_makes_a_keyframe_where_needed() {
        let mut d = Drawing {
            frame: 5,
            ..Default::default()
        };
        d.frame_for_drawing(1, false)
            .strokes
            .push(line(&[(0.0, 0.0), (10.0, 0.0)]));
        assert!(d.layers[1].frames.contains_key(&5));
        d.frame = 8;
        assert_eq!(
            d.frame_for_drawing(1, true).strokes.len(),
            1,
            "additive copies"
        );
    }

    #[test]
    fn triangulates_concave_shapes() {
        // An L shape: area 3.
        let l = [
            (0.0, 0.0),
            (2.0, 0.0),
            (2.0, 1.0),
            (1.0, 1.0),
            (1.0, 2.0),
            (0.0, 2.0),
        ];
        let t = triangulate(&l);
        assert_eq!(t.len(), 4);
        let area: f32 = t
            .iter()
            .map(|t| {
                let (a, b, c) = (l[t[0] as usize], l[t[1] as usize], l[t[2] as usize]);
                ((b.0 - a.0) * (c.1 - a.1) - (b.1 - a.1) * (c.0 - a.0)).abs() * 0.5
            })
            .sum();
        assert!((area - 3.0).abs() < 1e-4);
    }

    #[test]
    fn line_mesh_has_triangles() {
        let s = line(&[(0.0, 0.0), (10.0, 0.0), (10.0, 10.0)]);
        let (mut p, mut i) = (Vec::new(), Vec::new());
        line_mesh(&s, &mut p, &mut i);
        assert!(i.len() >= 12 && i.len() % 3 == 0);
        assert!(i.iter().all(|&k| (k as usize) < p.len()));
    }

    #[test]
    fn bucket_fills_a_closed_square_and_not_an_open_one() {
        let sq = line(&[
            (10.0, 10.0),
            (90.0, 10.0),
            (90.0, 90.0),
            (10.0, 90.0),
            (10.0, 10.0),
        ]);
        let area = Rect {
            x0: 0.0,
            y0: 0.0,
            x1: 100.0,
            y1: 100.0,
        };
        let out = fill_area(&[&sq], area, 50.0, 50.0, 0.0, 40_000).expect("closed");
        let a = signed_area(&out).abs();
        assert!(a > 70.0 * 70.0 && a < 84.0 * 84.0, "area {a}");
        // Open on one side: leaks.
        let open = line(&[(10.0, 10.0), (90.0, 10.0), (90.0, 90.0), (10.0, 90.0)]);
        assert!(fill_area(&[&open], area, 50.0, 50.0, 0.0, 40_000).is_none());
        // ...unless the gap is closed.
        assert!(fill_area(&[&open], area, 50.0, 50.0, 90.0, 40_000).is_some());
    }

    #[test]
    fn eraser_splits_lines() {
        let mut v = vec![line(&[
            (0.0, 0.0),
            (10.0, 0.0),
            (20.0, 0.0),
            (30.0, 0.0),
            (40.0, 0.0),
        ])];
        assert!(erase_points(&mut v, 20.0, 0.0, 1.0));
        assert_eq!(v.len(), 2);
        assert!(!erase_points(&mut v, 20.0, 50.0, 1.0));
    }

    #[test]
    fn inbetweens_move_halfway() {
        let a = Frame {
            strokes: vec![line(&[(0.0, 0.0), (10.0, 0.0)])],
        };
        let b = Frame {
            strokes: vec![line(&[(0.0, 20.0), (10.0, 20.0), (20.0, 20.0)])],
        };
        let m = inbetween(&a, &b, 0.5);
        assert_eq!(m.strokes.len(), 1);
        assert!(m.strokes[0]
            .points
            .iter()
            .all(|p| (p.y - 10.0).abs() < 1e-4));
        let mut d = Drawing::default();
        d.layers[1].frames.insert(10, b);
        d.layers[1].frames.insert(1, a);
        d.frame = 1;
        assert_eq!(d.interpolate(1, false), 8);
        assert!(d.layers[1].frames.contains_key(&5));
    }

    #[test]
    fn exports() {
        let mut d = Drawing {
            width: 40,
            height: 30,
            ..Default::default()
        };
        d.layers[1]
            .frames
            .get_mut(&1)
            .unwrap()
            .strokes
            .push(line(&[(5.0, 15.0), (35.0, 15.0)]));
        let (w, h, px) = render_rgba(&mut d, 1, 1.0, false);
        assert_eq!((w, h), (40, 30));
        let at = |x: u32, y: u32| px[((y * w + x) * 4) as usize];
        assert!(at(20, 15) < 60, "line is dark");
        assert_eq!(at(20, 2), 255, "background is white");
        let svg = to_svg(&mut d, false);
        assert!(svg.starts_with("<svg") && svg.contains("<path"));
        d.layers[1].frames.insert(10, Frame::default());
        let anim = to_svg(&mut d, true);
        assert!(anim.contains("<animate"));
        let apng = to_apng(&mut d, 20).unwrap();
        let reader = png::Decoder::new(std::io::Cursor::new(apng))
            .read_info()
            .unwrap();
        let info = reader.info();
        assert_eq!((info.width, info.height), (20, 15));
        assert_eq!(info.animation_control.map(|a| a.num_frames), Some(2));
    }

    #[test]
    fn simplify_keeps_corners() {
        let pts: Vec<Point> = (0..=20)
            .map(|i| Point::new(i as f32, 0.0, 1.0))
            .chain((1..=20).map(|i| Point::new(20.0, i as f32, 1.0)))
            .collect();
        let s = simplify(&pts, 0.5);
        assert_eq!(s.len(), 3);
    }
}

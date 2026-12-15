//! Texture painting in 3D. The brush is a sphere around the point under the pencil: every texel
//! whose spot on the surface lies inside it is painted, on every face the sphere touches. So a
//! stroke runs on across UV seams and islands, like Blender's projection painting.

use std::collections::HashMap;

use glam::{Vec2, Vec3};
use serde::{Deserialize, Serialize};

use crate::mesh::Mesh;
use crate::texture::Image;

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub enum PaintTool {
    /// Paint the color.
    Draw,
    /// Soften: blend each texel with its neighbors.
    Blur,
    /// Pick up the color under the pencil.
    Sample,
}

impl PaintTool {
    pub const ALL: [PaintTool; 3] = [PaintTool::Draw, PaintTool::Blur, PaintTool::Sample];

    pub fn name(self) -> &'static str {
        match self {
            PaintTool::Draw => "Draw",
            PaintTool::Blur => "Soften",
            PaintTool::Sample => "Sample color",
        }
    }

    pub fn tip(self) -> &'static str {
        match self {
            PaintTool::Draw => "Paint with the color.",
            PaintTool::Blur => "Blur what is painted.",
            PaintTool::Sample => "Tap the model to pick up its color.",
        }
    }
}

/// What one dab does.
#[derive(Clone, Copy, Debug)]
pub struct PaintDab {
    /// Center and radius in object space.
    pub center: Vec3,
    pub radius: f32,
    /// Direction the view looks along (object space): faces turned away are not painted.
    pub view_dir: Vec3,
    pub color: [f32; 3],
    pub strength: f32,
    /// 0: soft edge all the way, 1: hard edge.
    pub hardness: f32,
    pub blur: bool,
}

struct PTri {
    p: [Vec3; 3],
    uv: [Vec2; 3],
    n: Vec3,
}

/// A mesh prepared for painting: its triangles with UVs, in a grid for finding them quickly.
pub struct PaintMesh {
    tris: Vec<PTri>,
    cell: f32,
    grid: HashMap<(i32, i32, i32), Vec<u32>>,
    /// Triangles too big for the grid; always looked at.
    big: Vec<u32>,
}

impl PaintMesh {
    pub fn new(mesh: &Mesh) -> PaintMesh {
        let mut tris = Vec::new();
        let corner_uv = mesh.corner_uvs();
        for t in mesh.triangles() {
            let f = t.face as usize;
            let p = t.v.map(|i| mesh.positions[i as usize]);
            let uv = t.v.map(|i| {
                let c = mesh.faces[f].iter().position(|&x| x == i).unwrap_or(0);
                corner_uv(f, c)
            });
            let n = (p[1] - p[0]).cross(p[2] - p[0]);
            if n.length_squared() < 1e-20 {
                continue;
            }
            tris.push(PTri {
                p,
                uv,
                n: n.normalize(),
            });
        }
        let (lo, hi) = tris.iter().flat_map(|t| t.p).fold(
            (Vec3::splat(f32::MAX), Vec3::splat(f32::MIN)),
            |(a, b), p| (a.min(p), b.max(p)),
        );
        let diag = (hi - lo).length().max(1e-3);
        let cell = (diag / 48.0).max(1e-4);
        let key = |p: Vec3| {
            (
                (p.x / cell).floor() as i32,
                (p.y / cell).floor() as i32,
                (p.z / cell).floor() as i32,
            )
        };
        let mut grid: HashMap<(i32, i32, i32), Vec<u32>> = HashMap::new();
        let mut big = Vec::new();
        for (i, t) in tris.iter().enumerate() {
            let a = key(t.p[0].min(t.p[1]).min(t.p[2]));
            let b = key(t.p[0].max(t.p[1]).max(t.p[2]));
            let n = (b.0 - a.0 + 1) as i64 * (b.1 - a.1 + 1) as i64 * (b.2 - a.2 + 1) as i64;
            if n > 64 {
                big.push(i as u32);
                continue;
            }
            for x in a.0..=b.0 {
                for y in a.1..=b.1 {
                    for z in a.2..=b.2 {
                        grid.entry((x, y, z)).or_default().push(i as u32);
                    }
                }
            }
        }
        PaintMesh {
            tris,
            cell,
            grid,
            big,
        }
    }

    /// The nearest hit along a ray: (distance, point, texture coordinate).
    pub fn raycast(&self, o: Vec3, d: Vec3) -> Option<(f32, Vec3, Vec2)> {
        let mut best: Option<(f32, Vec3, Vec2)> = None;
        for t in &self.tris {
            let e1 = t.p[1] - t.p[0];
            let e2 = t.p[2] - t.p[0];
            let h = d.cross(e2);
            let a = e1.dot(h);
            if a.abs() < 1e-12 {
                continue;
            }
            let f = 1.0 / a;
            let s = o - t.p[0];
            let u = f * s.dot(h);
            if !(0.0..=1.0).contains(&u) {
                continue;
            }
            let q = s.cross(e1);
            let v = f * d.dot(q);
            if v < 0.0 || u + v > 1.0 {
                continue;
            }
            let dist = f * e2.dot(q);
            if dist > 1e-6 && best.is_none_or(|b| dist < b.0) {
                let uv = t.uv[0] * (1.0 - u - v) + t.uv[1] * u + t.uv[2] * v;
                best = Some((dist, o + d * dist, uv));
            }
        }
        best
    }

    fn near(&self, c: Vec3, r: f32) -> Vec<u32> {
        let cell = self.cell;
        let k = |v: f32| (v / cell).floor() as i32;
        let (a, b) = (c - Vec3::splat(r), c + Vec3::splat(r));
        let mut out: Vec<u32> = self.big.clone();
        let span = (k(b.x) - k(a.x) + 1) as i64
            * (k(b.y) - k(a.y) + 1) as i64
            * (k(b.z) - k(a.z) + 1) as i64;
        if span > 20_000 {
            return (0..self.tris.len() as u32).collect();
        }
        for x in k(a.x)..=k(b.x) {
            for y in k(a.y)..=k(b.y) {
                for z in k(a.z)..=k(b.z) {
                    if let Some(l) = self.grid.get(&(x, y, z)) {
                        out.extend_from_slice(l);
                    }
                }
            }
        }
        out.sort_unstable();
        out.dedup();
        out
    }

    /// Paints one dab into `img`. Returns the rectangle of texels it changed, if any, as
    /// `[x0, y0, x1, y1]` with the ends exclusive.
    pub fn dab(&self, img: &mut Image, dab: &PaintDab) -> Option<[u32; 4]> {
        let (w, h) = (img.w as i64, img.h as i64);
        if w == 0 || h == 0 || dab.radius <= 0.0 {
            return None;
        }
        // First find the texels to paint and how strongly, then paint them all. Blurring reads
        // the texels as they were before this dab, so it needs no copy of the whole image.
        let hits = SEEN.with(|seen| {
            let mut seen = seen.borrow_mut();
            let (marks, stamp) = &mut *seen;
            if marks.len() != (w * h) as usize || *stamp == u32::MAX {
                marks.clear();
                marks.resize((w * h) as usize, 0);
                *stamp = 0;
            }
            *stamp += 1;
            self.dab_texels(w, h, dab, marks, *stamp)
        });
        if hits.is_empty() {
            return None;
        }
        let target = dab.color.map(|c| c.clamp(0.0, 1.0) * 255.0);
        let goals: Vec<[f32; 3]> = if dab.blur {
            let src = &img.rgba;
            hits.iter()
                .map(|&(i, _)| {
                    let (xi, yi) = (i as i64 % w, i as i64 / w);
                    let mut sum = [0.0f32; 3];
                    for (dx, dy) in [(0, 0), (-1, 0), (1, 0), (0, -1), (0, 1)] {
                        let j = ((((yi + dy).rem_euclid(h)) * w + (xi + dx).rem_euclid(w)) * 4)
                            as usize;
                        for k in 0..3 {
                            sum[k] += src[j + k] as f32;
                        }
                    }
                    sum.map(|s| s / 5.0)
                })
                .collect()
        } else {
            Vec::new()
        };
        let mut rect = [u32::MAX, u32::MAX, 0, 0];
        let rgba = img.pixels_mut();
        for (n, &(t, a)) in hits.iter().enumerate() {
            let (x, y) = (t % w as u32, t / w as u32);
            rect = [
                rect[0].min(x),
                rect[1].min(y),
                rect[2].max(x + 1),
                rect[3].max(y + 1),
            ];
            let goal = if dab.blur { goals[n] } else { target };
            let i = t as usize * 4;
            for k in 0..3 {
                let c = rgba[i + k] as f32;
                rgba[i + k] = (c + (goal[k] - c) * a).round() as u8;
            }
            rgba[i + 3] = 255;
        }
        Some(rect)
    }

    /// The texels one dab paints, each once (the first face to reach a texel owns it), with
    /// how much paint each gets. `marks[texel] == stamp` marks a texel already taken.
    fn dab_texels(
        &self,
        w: i64,
        h: i64,
        dab: &PaintDab,
        marks: &mut [u32],
        stamp: u32,
    ) -> Vec<(u32, f32)> {
        let (wf, hf) = (w as f32, h as f32);
        // Texel position (x right, y down from the top) of a texture coordinate.
        let to_px = |uv: Vec2| Vec2::new(uv.x * wf, (1.0 - uv.y) * hf);
        let mut out = Vec::new();
        let mut budget: i64 = 4_000_000;
        for ti in self.near(dab.center, dab.radius) {
            let t = &self.tris[ti as usize];
            if t.n.dot(dab.view_dir) > 0.2 {
                continue;
            }
            if closest_on_tri(dab.center, &t.p).distance(dab.center) >= dab.radius {
                continue;
            }
            let q = t.uv.map(to_px);
            let area = (q[1] - q[0]).perp_dot(q[2] - q[0]);
            if area.abs() < 1e-9 {
                continue;
            }
            // The brush circle on the triangle's plane, mapped to texels, bounds the texels to visit.
            let e1 = (t.p[1] - t.p[0]).normalize();
            let e2 = t.n.cross(e1);
            let on_plane = dab.center - t.n * t.n.dot(dab.center - t.p[0]);
            let px_of = |p: Vec3| {
                let l = bary(p, &t.p);
                q[0] * l[0] + q[1] * l[1] + q[2] * l[2]
            };
            let pc = px_of(on_plane);
            let j1 = px_of(on_plane + e1) - pc;
            let j2 = px_of(on_plane + e2) - pc;
            let half = Vec2::new(j1.x.hypot(j2.x), j1.y.hypot(j2.y)) * dab.radius;
            let tlo = q[0].min(q[1]).min(q[2]);
            let thi = q[0].max(q[1]).max(q[2]);
            let lo = tlo.max(pc - half) - Vec2::splat(1.0);
            let hi = thi.min(pc + half) + Vec2::splat(1.0);
            if lo.x > hi.x || lo.y > hi.y {
                continue;
            }
            let longest = (q[1] - q[0])
                .length()
                .max((q[2] - q[1]).length())
                .max((q[0] - q[2]).length());
            // Let texels just outside the triangle count, so its edges leave no gaps.
            let eps = 1.2 / longest.max(1.0);
            for y in lo.y.floor() as i64..=hi.y.ceil() as i64 {
                for x in lo.x.floor() as i64..=hi.x.ceil() as i64 {
                    budget -= 1;
                    if budget < 0 {
                        return out;
                    }
                    let c = Vec2::new(x as f32 + 0.5, y as f32 + 0.5);
                    let l1 = (c - q[0]).perp_dot(q[2] - q[0]) / area;
                    let l2 = (q[1] - q[0]).perp_dot(c - q[0]) / area;
                    let l0 = 1.0 - l1 - l2;
                    if l0 < -eps || l1 < -eps || l2 < -eps {
                        continue;
                    }
                    let (xi, yi) = (x.rem_euclid(w), y.rem_euclid(h));
                    let texel = (yi * w + xi) as usize;
                    if marks[texel] == stamp {
                        continue;
                    }
                    marks[texel] = stamp;
                    let p = t.p[0] * l0 + t.p[1] * l1 + t.p[2] * l2;
                    let d = p.distance(dab.center) / dab.radius;
                    if d >= 1.0 {
                        continue;
                    }
                    let soft = if d <= dab.hardness {
                        1.0
                    } else {
                        let s = (d - dab.hardness) / (1.0 - dab.hardness).max(1e-4);
                        1.0 - s * s * (3.0 - 2.0 * s)
                    };
                    let a = (soft * dab.strength).clamp(0.0, 1.0);
                    if a <= 0.0 {
                        continue;
                    }
                    out.push((texel as u32, a));
                }
            }
        }
        out
    }
}

thread_local! {
    /// Which texels the current dab has taken: a mark per texel, and the current dab's stamp.
    static SEEN: std::cell::RefCell<(Vec<u32>, u32)> = const { std::cell::RefCell::new((Vec::new(), 0)) };
}

/// Barycentric coordinates of `p` (projected onto the triangle's plane).
fn bary(p: Vec3, t: &[Vec3; 3]) -> [f32; 3] {
    let v0 = t[1] - t[0];
    let v1 = t[2] - t[0];
    let v2 = p - t[0];
    let d00 = v0.dot(v0);
    let d01 = v0.dot(v1);
    let d11 = v1.dot(v1);
    let d20 = v2.dot(v0);
    let d21 = v2.dot(v1);
    let den = d00 * d11 - d01 * d01;
    if den.abs() < 1e-20 {
        return [1.0, 0.0, 0.0];
    }
    let v = (d11 * d20 - d01 * d21) / den;
    let w = (d00 * d21 - d01 * d20) / den;
    [1.0 - v - w, v, w]
}

/// The point of a triangle closest to `p`.
fn closest_on_tri(p: Vec3, t: &[Vec3; 3]) -> Vec3 {
    let (a, b, c) = (t[0], t[1], t[2]);
    let ab = b - a;
    let ac = c - a;
    let ap = p - a;
    let d1 = ab.dot(ap);
    let d2 = ac.dot(ap);
    if d1 <= 0.0 && d2 <= 0.0 {
        return a;
    }
    let bp = p - b;
    let d3 = ab.dot(bp);
    let d4 = ac.dot(bp);
    if d3 >= 0.0 && d4 <= d3 {
        return b;
    }
    let vc = d1 * d4 - d3 * d2;
    if vc <= 0.0 && d1 >= 0.0 && d3 <= 0.0 {
        return a + ab * (d1 / (d1 - d3));
    }
    let cp = p - c;
    let d5 = ab.dot(cp);
    let d6 = ac.dot(cp);
    if d6 >= 0.0 && d5 <= d6 {
        return c;
    }
    let vb = d5 * d2 - d1 * d6;
    if vb <= 0.0 && d2 >= 0.0 && d6 <= 0.0 {
        return a + ac * (d2 / (d2 - d6));
    }
    let va = d3 * d6 - d5 * d4;
    if va <= 0.0 && (d4 - d3) >= 0.0 && (d5 - d6) >= 0.0 {
        return b + (c - b) * ((d4 - d3) / ((d4 - d3) + (d5 - d6)));
    }
    let den = 1.0 / (va + vb + vc);
    a + ab * (vb * den) + ac * (vc * den)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn painted(img: &Image) -> usize {
        img.rgba.chunks(4).filter(|p| p[0] > 128).count()
    }

    #[test]
    fn paints_across_a_seam() {
        // A cube unwrapped into separate islands: a dab on an edge paints both faces.
        let mut m = Mesh::cube(2.0);
        let all: Vec<usize> = (0..6).collect();
        m.smart_project(&all, 66.0);
        let pm = PaintMesh::new(&m);
        let mut img = Image::new(128, 128, vec![0; 128 * 128 * 4]);
        // The top front edge, seen from the front and above.
        let center = Vec3::new(0.0, -1.0, 1.0);
        let view_dir = Vec3::new(0.0, 1.0, -1.0).normalize();
        let dab = PaintDab {
            center,
            radius: 0.4,
            view_dir,
            color: [1.0, 1.0, 1.0],
            strength: 1.0,
            hardness: 0.9,
            blur: false,
        };
        assert!(pm.dab(&mut img, &dab).is_some());
        let n = painted(&img);
        // Two quarter discs of radius 0.4 (in a 2 m face mapped to a share of 128 px).
        assert!(n > 20, "{n}");
        // Every painted texel belongs to the top or front face.
        let (w, h) = (img.w as f32, img.h as f32);
        for (k, px) in img.rgba.chunks(4).enumerate() {
            if px[0] <= 128 {
                continue;
            }
            let uv = Vec2::new(
                ((k % 128) as f32 + 0.5) / w,
                1.0 - ((k / 128) as f32 + 0.5) / h,
            );
            let on = pm.tris.iter().any(|t| {
                (t.n.z > 0.9 || t.n.y < -0.9) && {
                    let q = t.uv;
                    let area = (q[1] - q[0]).perp_dot(q[2] - q[0]);
                    let l1 = (uv - q[0]).perp_dot(q[2] - q[0]) / area;
                    let l2 = (q[1] - q[0]).perp_dot(uv - q[0]) / area;
                    l1 > -0.03 && l2 > -0.03 && 1.0 - l1 - l2 > -0.03
                }
            });
            assert!(on, "texel {k} at {uv:?}");
        }
        // Both faces got paint: some painted texel lies in each face's island.
        for want in [Vec3::Z, Vec3::NEG_Y] {
            let hit = img.rgba.chunks(4).enumerate().any(|(k, px)| {
                px[0] > 128 && {
                    let uv = Vec2::new(
                        ((k % 128) as f32 + 0.5) / w,
                        1.0 - ((k / 128) as f32 + 0.5) / h,
                    );
                    pm.tris.iter().any(|t| {
                        t.n.dot(want) > 0.9 && {
                            let q = t.uv;
                            let area = (q[1] - q[0]).perp_dot(q[2] - q[0]);
                            let l1 = (uv - q[0]).perp_dot(q[2] - q[0]) / area;
                            let l2 = (q[1] - q[0]).perp_dot(uv - q[0]) / area;
                            l1 >= 0.0 && l2 >= 0.0 && 1.0 - l1 - l2 >= 0.0
                        }
                    })
                }
            });
            assert!(hit, "no paint on the face facing {want:?}");
        }
    }

    #[test]
    fn back_faces_and_far_texels_stay_clean() {
        let mut m = Mesh::cube(2.0);
        let all: Vec<usize> = (0..6).collect();
        m.smart_project(&all, 66.0);
        let pm = PaintMesh::new(&m);
        let mut img = Image::new(64, 64, vec![0; 64 * 64 * 4]);
        // Looking down at the top: only the top face may be painted.
        let dab = PaintDab {
            center: Vec3::new(0.0, 0.0, 1.0),
            radius: 0.3,
            view_dir: Vec3::NEG_Z,
            color: [1.0, 1.0, 1.0],
            strength: 1.0,
            hardness: 1.0,
            blur: false,
        };
        assert!(pm.dab(&mut img, &dab).is_some());
        let n = painted(&img);
        assert!(n > 4, "{n}");
        // The top face covers less than a sixth of the image; a 0.3 m dab on a 2 m face much less.
        assert!(n < 64 * 64 / 20, "{n}");
        // Hit test: straight down onto the top.
        let (d, p, _) = pm.raycast(Vec3::new(0.2, 0.3, 5.0), Vec3::NEG_Z).unwrap();
        assert!((d - 4.0).abs() < 1e-4 && (p.z - 1.0).abs() < 1e-4);
    }

    #[test]
    fn blur_softens_an_edge() {
        let m = {
            let mut m = Mesh::plane(2.0, 1);
            m.uvs = vec![vec![
                Vec2::new(0.0, 0.0),
                Vec2::new(1.0, 0.0),
                Vec2::new(1.0, 1.0),
                Vec2::new(0.0, 1.0),
            ]];
            m
        };
        let pm = PaintMesh::new(&m);
        // Left half white, right half black.
        let mut rgba = vec![0u8; 32 * 32 * 4];
        for y in 0..32 {
            for x in 0..16 {
                let i = (y * 32 + x) * 4;
                rgba[i..i + 4].copy_from_slice(&[255, 255, 255, 255]);
            }
        }
        let mut img = Image::new(32, 32, rgba);
        let normal = pm.tris[0].n;
        let dab = PaintDab {
            center: Vec3::ZERO,
            radius: 0.5,
            view_dir: -normal,
            color: [0.0; 3],
            strength: 1.0,
            hardness: 1.0,
            blur: true,
        };
        assert!(pm.dab(&mut img, &dab).is_some());
        let at = |x: usize, y: usize| img.rgba[(y * 32 + x) * 4];
        assert!(
            at(15, 16) < 255 && at(16, 16) > 0,
            "{} {}",
            at(15, 16),
            at(16, 16)
        );
        assert_eq!(at(2, 2), 255);
    }
}

#[cfg(test)]
mod bench {
    use super::*;
    use crate::texture::{self, Pattern};

    #[test]
    #[ignore]
    fn bench_paint() {
        let t = |name: &str, n: u32, f: &mut dyn FnMut()| {
            let s = std::time::Instant::now();
            for _ in 0..n {
                f();
            }
            println!(
                "{name}: {:.3} ms",
                s.elapsed().as_secs_f64() * 1000.0 / n as f64
            );
        };
        for (label, mut mesh) in [
            ("cube", Mesh::cube(2.0)),
            ("ball5", Mesh::quad_sphere(1.0, 5)),
        ] {
            let all: Vec<usize> = (0..mesh.faces.len()).collect();
            mesh.smart_project(&all, 66.0);
            let mut img = texture::generate(Pattern::Blank, 1024, [1.0; 3], [1.0; 3]);
            let mut pm = None;
            t(&format!("{label} PaintMesh::new"), 3, &mut || {
                pm = Some(PaintMesh::new(&mesh))
            });
            let pm = pm.unwrap();
            println!("{label}: {} tris", pm.tris.len());
            let o = Vec3::new(0.3, -5.0, 0.2);
            t(&format!("{label} raycast"), 50, &mut || {
                std::hint::black_box(pm.raycast(o, Vec3::Y));
            });
            let hit = pm.raycast(o, Vec3::Y).unwrap().1;
            for r in [0.1f32, 0.3] {
                for blur in [false, true] {
                    let mut k = 0;
                    t(&format!("{label} dab r={r} blur={blur}"), 40, &mut || {
                        k += 1;
                        let dab = PaintDab {
                            center: hit + Vec3::new(k as f32 * 0.002, 0.0, 0.0),
                            radius: r,
                            view_dir: Vec3::Y,
                            color: [1.0, 0.0, 0.0],
                            strength: 0.3,
                            hardness: 0.5,
                            blur,
                        };
                        pm.dab(&mut img, &dab);
                    });
                }
            }
            t(&format!("{label} png"), 2, &mut || {
                std::hint::black_box(img.png());
            });
        }
    }
}

#[cfg(test)]
mod same_as_before {
    use super::*;
    use crate::texture::{self, Pattern};

    /// The original dab, kept to check that the faster one paints exactly the same texels.
    fn dab_reference(pm: &PaintMesh, img: &mut Image, dab: &PaintDab) -> bool {
        let (w, h) = (img.w as i64, img.h as i64);
        if w == 0 || h == 0 || dab.radius <= 0.0 {
            return false;
        }
        let (wf, hf) = (w as f32, h as f32);
        // Texel position (x right, y down from the top) of a texture coordinate.
        let to_px = |uv: Vec2| Vec2::new(uv.x * wf, (1.0 - uv.y) * hf);
        let target = dab.color.map(|c| c.clamp(0.0, 1.0) * 255.0);
        let src = dab.blur.then(|| img.rgba.clone());
        let rgba = img.pixels_mut();
        let mut done: std::collections::HashSet<(i64, i64)> = std::collections::HashSet::new();
        let mut changed = false;
        let mut budget: i64 = 4_000_000;
        for ti in pm.near(dab.center, dab.radius) {
            let t = &pm.tris[ti as usize];
            if t.n.dot(dab.view_dir) > 0.2 {
                continue;
            }
            if closest_on_tri(dab.center, &t.p).distance(dab.center) >= dab.radius {
                continue;
            }
            let q = t.uv.map(to_px);
            let area = (q[1] - q[0]).perp_dot(q[2] - q[0]);
            if area.abs() < 1e-9 {
                continue;
            }
            // The brush circle on the triangle's plane, mapped to texels, bounds the texels to visit.
            let e1 = (t.p[1] - t.p[0]).normalize();
            let e2 = t.n.cross(e1);
            let on_plane = dab.center - t.n * t.n.dot(dab.center - t.p[0]);
            let px_of = |p: Vec3| {
                let l = bary(p, &t.p);
                q[0] * l[0] + q[1] * l[1] + q[2] * l[2]
            };
            let pc = px_of(on_plane);
            let j1 = px_of(on_plane + e1) - pc;
            let j2 = px_of(on_plane + e2) - pc;
            let half = Vec2::new(j1.x.hypot(j2.x), j1.y.hypot(j2.y)) * dab.radius;
            let tlo = q[0].min(q[1]).min(q[2]);
            let thi = q[0].max(q[1]).max(q[2]);
            let lo = tlo.max(pc - half) - Vec2::splat(1.0);
            let hi = thi.min(pc + half) + Vec2::splat(1.0);
            if lo.x > hi.x || lo.y > hi.y {
                continue;
            }
            let longest = (q[1] - q[0])
                .length()
                .max((q[2] - q[1]).length())
                .max((q[0] - q[2]).length());
            // Let texels just outside the triangle count, so its edges leave no gaps.
            let eps = 1.2 / longest.max(1.0);
            for y in lo.y.floor() as i64..=hi.y.ceil() as i64 {
                for x in lo.x.floor() as i64..=hi.x.ceil() as i64 {
                    budget -= 1;
                    if budget < 0 {
                        return changed;
                    }
                    let c = Vec2::new(x as f32 + 0.5, y as f32 + 0.5);
                    let l1 = (c - q[0]).perp_dot(q[2] - q[0]) / area;
                    let l2 = (q[1] - q[0]).perp_dot(c - q[0]) / area;
                    let l0 = 1.0 - l1 - l2;
                    if l0 < -eps || l1 < -eps || l2 < -eps {
                        continue;
                    }
                    let (xi, yi) = (x.rem_euclid(w), y.rem_euclid(h));
                    if !done.insert((xi, yi)) {
                        continue;
                    }
                    let p = t.p[0] * l0 + t.p[1] * l1 + t.p[2] * l2;
                    let d = p.distance(dab.center) / dab.radius;
                    if d >= 1.0 {
                        continue;
                    }
                    let soft = if d <= dab.hardness {
                        1.0
                    } else {
                        let s = (d - dab.hardness) / (1.0 - dab.hardness).max(1e-4);
                        1.0 - s * s * (3.0 - 2.0 * s)
                    };
                    let a = (soft * dab.strength).clamp(0.0, 1.0);
                    if a <= 0.0 {
                        continue;
                    }
                    let i = ((yi * w + xi) * 4) as usize;
                    let goal = match &src {
                        Some(src) => {
                            let mut sum = [0.0f32; 3];
                            for (dx, dy) in [(0, 0), (-1, 0), (1, 0), (0, -1), (0, 1)] {
                                let j = ((((yi + dy).rem_euclid(h)) * w + (xi + dx).rem_euclid(w))
                                    * 4) as usize;
                                for k in 0..3 {
                                    sum[k] += src[j + k] as f32;
                                }
                            }
                            sum.map(|s| s / 5.0)
                        }
                        None => target,
                    };
                    for k in 0..3 {
                        let c = rgba[i + k] as f32;
                        rgba[i + k] = (c + (goal[k] - c) * a).round() as u8;
                    }
                    rgba[i + 3] = 255;
                    changed = true;
                }
            }
        }
        changed
    }

    #[test]
    fn dab_matches_reference() {
        let mut seed = 7u32;
        let mut rnd = move || {
            seed = seed.wrapping_mul(1664525).wrapping_add(1013904223);
            (seed >> 8) as f32 / (1u32 << 24) as f32
        };
        for mut mesh in [
            Mesh::cube(2.0),
            Mesh::quad_sphere(1.0, 3),
            Mesh::torus(1.0, 0.35, 20, 10),
        ] {
            let all: Vec<usize> = (0..mesh.faces.len()).collect();
            mesh.smart_project(&all, 66.0);
            let pm = PaintMesh::new(&mesh);
            let mut a = texture::generate(Pattern::Checker, 256, [0.9, 0.8, 0.1], [0.1, 0.2, 0.7]);
            let mut b = a.clone();
            for n in 0..150 {
                let o = Vec3::new(rnd() * 2.0 - 1.0, -5.0, rnd() * 2.0 - 1.0);
                let Some((_, hit, _)) = pm.raycast(o, Vec3::Y) else {
                    continue;
                };
                let dab = PaintDab {
                    center: hit,
                    radius: 0.05 + rnd() * 0.5,
                    view_dir: Vec3::Y,
                    color: [rnd(), rnd(), rnd()],
                    strength: 0.1 + rnd() * 0.9,
                    hardness: rnd(),
                    blur: n % 3 == 0,
                };
                let before = b.rgba.clone();
                let changed = dab_reference(&pm, &mut a, &dab);
                let rect = pm.dab(&mut b, &dab);
                assert_eq!(a.rgba, b.rgba, "dab {n}");
                assert_eq!(changed, rect.is_some());
                // Every changed texel lies inside the reported rectangle.
                if let Some([x0, y0, x1, y1]) = rect {
                    for (i, (p, q)) in before.chunks(4).zip(b.rgba.chunks(4)).enumerate() {
                        if p != q {
                            let (x, y) = (i as u32 % b.w, i as u32 / b.w);
                            assert!(x >= x0 && x < x1 && y >= y0 && y < y1);
                        }
                    }
                }
            }
        }
    }
}

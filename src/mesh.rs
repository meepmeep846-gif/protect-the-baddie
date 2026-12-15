//! Polygon mesh: positions plus n-gon faces, with primitives and edit operations.
//!
//! Coordinates are Z-up (X right, Y forward/back, Z up), matching common DCC conventions.

use glam::{Vec2, Vec3};
use serde::{Deserialize, Serialize};
use std::collections::{HashMap, HashSet};
use std::f32::consts::{PI, TAU};

#[derive(Clone, Debug, Default, Serialize, Deserialize)]
pub struct Mesh {
    pub positions: Vec<Vec3>,
    /// Each face is a loop of vertex indices, counter-clockwise when seen from the outside.
    pub faces: Vec<Vec<u32>>,
    /// Texture coordinates per face corner, parallel to `faces` (see `has_uvs`).
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub uvs: Vec<Vec<Vec2>>,
    /// Edges marked as UV seams (where Unwrap may cut the surface).
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub seams: Vec<[u32; 2]>,
}

/// A triangle of a mesh, remembering the polygon it came from.
#[derive(Clone, Copy, Debug)]
pub struct Tri {
    pub v: [u32; 3],
    pub face: u32,
}

fn edge_key(a: u32, b: u32) -> (u32, u32) {
    if a < b {
        (a, b)
    } else {
        (b, a)
    }
}

impl Mesh {
    // ------------------------------------------------------------------
    // Primitives

    pub fn cube(size: f32) -> Self {
        let h = size * 0.5;
        let positions = vec![
            Vec3::new(-h, -h, -h),
            Vec3::new(h, -h, -h),
            Vec3::new(h, h, -h),
            Vec3::new(-h, h, -h),
            Vec3::new(-h, -h, h),
            Vec3::new(h, -h, h),
            Vec3::new(h, h, h),
            Vec3::new(-h, h, h),
        ];
        let faces = vec![
            vec![0, 3, 2, 1], // bottom (-Z)
            vec![4, 5, 6, 7], // top (+Z)
            vec![0, 1, 5, 4], // front (-Y)
            vec![1, 2, 6, 5], // right (+X)
            vec![2, 3, 7, 6], // back (+Y)
            vec![3, 0, 4, 7], // left (-X)
        ];
        Self {
            positions,
            faces,
            ..Default::default()
        }
    }

    /// An evenly divided all-quad sphere (a subdivided cube pushed out to a sphere): the best
    /// starting shape for sculpting, with no poles. `level` doubles the resolution each step
    /// (level 6 = 24 576 faces).
    pub fn quad_sphere(radius: f32, level: u32) -> Self {
        let mut m = Mesh::cube(2.0);
        for _ in 0..level.min(8) {
            m = m.catmull_clark();
        }
        for p in &mut m.positions {
            *p = p.normalize_or_zero() * radius;
        }
        m
    }

    pub fn plane(size: f32, subdivisions: u32) -> Self {
        let n = subdivisions.max(1) + 1;
        Self::grid(size, size, n, n)
    }

    /// A flat grid in the XY plane with `nx` × `ny` vertices.
    pub fn grid(size_x: f32, size_y: f32, nx: u32, ny: u32) -> Self {
        let nx = nx.max(2);
        let ny = ny.max(2);
        let mut positions = Vec::new();
        for j in 0..ny {
            for i in 0..nx {
                let u = i as f32 / (nx - 1) as f32 - 0.5;
                let v = j as f32 / (ny - 1) as f32 - 0.5;
                positions.push(Vec3::new(u * size_x, v * size_y, 0.0));
            }
        }
        let mut faces = Vec::new();
        for j in 0..ny - 1 {
            for i in 0..nx - 1 {
                let a = j * nx + i;
                faces.push(vec![a, a + 1, a + 1 + nx, a + nx]);
            }
        }
        Self {
            positions,
            faces,
            ..Default::default()
        }
    }

    pub fn uv_sphere(radius: f32, segments: u32, rings: u32) -> Self {
        let segments = segments.max(3);
        let rings = rings.max(2);
        let mut positions = vec![Vec3::new(0.0, 0.0, -radius)];
        for r in 1..rings {
            let phi = PI * r as f32 / rings as f32 - PI / 2.0;
            for s in 0..segments {
                let theta = TAU * s as f32 / segments as f32;
                positions.push(Vec3::new(
                    radius * phi.cos() * theta.cos(),
                    radius * phi.cos() * theta.sin(),
                    radius * phi.sin(),
                ));
            }
        }
        positions.push(Vec3::new(0.0, 0.0, radius));
        let top = positions.len() as u32 - 1;
        let ring = |r: u32, s: u32| 1 + (r - 1) * segments + (s % segments);
        let mut faces = Vec::new();
        for s in 0..segments {
            faces.push(vec![0, ring(1, s + 1), ring(1, s)]);
        }
        for r in 1..rings - 1 {
            for s in 0..segments {
                faces.push(vec![
                    ring(r, s),
                    ring(r, s + 1),
                    ring(r + 1, s + 1),
                    ring(r + 1, s),
                ]);
            }
        }
        for s in 0..segments {
            faces.push(vec![ring(rings - 1, s), ring(rings - 1, s + 1), top]);
        }
        Self {
            positions,
            faces,
            ..Default::default()
        }
    }

    pub fn ico_sphere(radius: f32, subdivisions: u32) -> Self {
        let t = (1.0 + 5f32.sqrt()) / 2.0;
        let mut positions: Vec<Vec3> = [
            (-1.0, t, 0.0),
            (1.0, t, 0.0),
            (-1.0, -t, 0.0),
            (1.0, -t, 0.0),
            (0.0, -1.0, t),
            (0.0, 1.0, t),
            (0.0, -1.0, -t),
            (0.0, 1.0, -t),
            (t, 0.0, -1.0),
            (t, 0.0, 1.0),
            (-t, 0.0, -1.0),
            (-t, 0.0, 1.0),
        ]
        .iter()
        .map(|&(x, y, z)| Vec3::new(x, y, z).normalize() * radius)
        .collect();
        let mut tris: Vec<[u32; 3]> = vec![
            [0, 11, 5],
            [0, 5, 1],
            [0, 1, 7],
            [0, 7, 10],
            [0, 10, 11],
            [1, 5, 9],
            [5, 11, 4],
            [11, 10, 2],
            [10, 7, 6],
            [7, 1, 8],
            [3, 9, 4],
            [3, 4, 2],
            [3, 2, 6],
            [3, 6, 8],
            [3, 8, 9],
            [4, 9, 5],
            [2, 4, 11],
            [6, 2, 10],
            [8, 6, 7],
            [9, 8, 1],
        ];
        for _ in 0..subdivisions.min(6) {
            let mut mids: HashMap<(u32, u32), u32> = HashMap::new();
            let mut mid = |a: u32, b: u32, positions: &mut Vec<Vec3>| -> u32 {
                *mids.entry(edge_key(a, b)).or_insert_with(|| {
                    let p = ((positions[a as usize] + positions[b as usize]) * 0.5).normalize()
                        * radius;
                    positions.push(p);
                    positions.len() as u32 - 1
                })
            };
            let mut next = Vec::with_capacity(tris.len() * 4);
            for [a, b, c] in tris {
                let ab = mid(a, b, &mut positions);
                let bc = mid(b, c, &mut positions);
                let ca = mid(c, a, &mut positions);
                next.extend_from_slice(&[[a, ab, ca], [b, bc, ab], [c, ca, bc], [ab, bc, ca]]);
            }
            tris = next;
        }
        let faces = tris.into_iter().map(|t| t.to_vec()).collect();
        Self {
            positions,
            faces,
            ..Default::default()
        }
    }

    pub fn cylinder(radius: f32, depth: f32, segments: u32) -> Self {
        Self::cone_like(radius, radius, depth, segments)
    }

    pub fn cone(radius: f32, depth: f32, segments: u32) -> Self {
        let segments = segments.max(3);
        let h = depth * 0.5;
        let mut positions = Vec::new();
        for s in 0..segments {
            let a = TAU * s as f32 / segments as f32;
            positions.push(Vec3::new(radius * a.cos(), radius * a.sin(), -h));
        }
        positions.push(Vec3::new(0.0, 0.0, h));
        let apex = segments;
        let mut faces = vec![(0..segments).rev().collect::<Vec<_>>()];
        for s in 0..segments {
            faces.push(vec![s, (s + 1) % segments, apex]);
        }
        Self {
            positions,
            faces,
            ..Default::default()
        }
    }

    fn cone_like(r_bottom: f32, r_top: f32, depth: f32, segments: u32) -> Self {
        let segments = segments.max(3);
        let h = depth * 0.5;
        let mut positions = Vec::new();
        for (r, z) in [(r_bottom, -h), (r_top, h)] {
            for s in 0..segments {
                let a = TAU * s as f32 / segments as f32;
                positions.push(Vec3::new(r * a.cos(), r * a.sin(), z));
            }
        }
        let mut faces = vec![
            (0..segments).rev().collect::<Vec<_>>(),
            (segments..2 * segments).collect::<Vec<_>>(),
        ];
        for s in 0..segments {
            let n = (s + 1) % segments;
            faces.push(vec![s, n, n + segments, s + segments]);
        }
        Self {
            positions,
            faces,
            ..Default::default()
        }
    }

    pub fn torus(major: f32, minor: f32, major_segments: u32, minor_segments: u32) -> Self {
        let ms = major_segments.max(3);
        let ns = minor_segments.max(3);
        let mut positions = Vec::new();
        for i in 0..ms {
            let u = TAU * i as f32 / ms as f32;
            for j in 0..ns {
                let v = TAU * j as f32 / ns as f32;
                let r = major + minor * v.cos();
                positions.push(Vec3::new(r * u.cos(), r * u.sin(), minor * v.sin()));
            }
        }
        let idx = |i: u32, j: u32| (i % ms) * ns + (j % ns);
        let mut faces = Vec::new();
        for i in 0..ms {
            for j in 0..ns {
                faces.push(vec![
                    idx(i, j),
                    idx(i + 1, j),
                    idx(i + 1, j + 1),
                    idx(i, j + 1),
                ]);
            }
        }
        Self {
            positions,
            faces,
            ..Default::default()
        }
    }

    /// A sphere stretched along Z into a pill shape.
    pub fn capsule(radius: f32, depth: f32, segments: u32, rings: u32) -> Self {
        let mut m = Self::uv_sphere(radius, segments, rings.max(2) * 2);
        let half = depth * 0.5;
        for p in &mut m.positions {
            if p.z > 1e-5 {
                p.z += half;
            } else if p.z < -1e-5 {
                p.z -= half;
            }
        }
        m
    }

    // ------------------------------------------------------------------
    // Architecture: walls, openings, stairs, columns, roofs. They stand on z = 0.

    /// A 2D outline (x, z) pushed `width` deep along Y, centered on y = 0. Closed, normals out.
    pub fn prism(profile: &[Vec2], width: f32) -> Self {
        let mut pts: Vec<Vec2> = profile.to_vec();
        let area: f32 = (0..pts.len())
            .map(|i| pts[i].perp_dot(pts[(i + 1) % pts.len()]))
            .sum();
        if area < 0.0 {
            pts.reverse();
        }
        let n = pts.len() as u32;
        let h = width.abs().max(1e-4) * 0.5;
        let mut positions = Vec::with_capacity(pts.len() * 2);
        for y in [-h, h] {
            positions.extend(pts.iter().map(|p| Vec3::new(p.x, y, p.y)));
        }
        let mut faces = vec![(0..n).collect::<Vec<_>>(), (n..2 * n).rev().collect()];
        for i in 0..n {
            let j = (i + 1) % n;
            faces.push(vec![i, i + n, j + n, j]);
        }
        Self {
            positions,
            faces,
            ..Default::default()
        }
    }

    /// A straight wall, `length` along X, `thickness` along Y.
    pub fn wall(length: f32, height: f32, thickness: f32) -> Self {
        let l = length * 0.5;
        Self::prism(
            &[
                Vec2::new(-l, 0.0),
                Vec2::new(l, 0.0),
                Vec2::new(l, height),
                Vec2::new(-l, height),
            ],
            thickness,
        )
    }

    /// A wall with a rectangular window hole (`open_w` × `open_h`, centered, on a sill).
    pub fn wall_window(length: f32, height: f32, thickness: f32, open_w: f32, open_h: f32) -> Self {
        let l = length * 0.5;
        let ow = (open_w * 0.5).clamp(0.01, (l - 0.02).max(0.01));
        let oh = open_h.clamp(0.02, (height - 0.04).max(0.02));
        let sill = ((height - oh) * 0.5).clamp(0.02, 0.9_f32.max(0.02));
        let sill = sill.min(height - oh - 0.02).max(0.02);
        let outer = [
            Vec2::new(-l, 0.0),
            Vec2::new(l, 0.0),
            Vec2::new(l, height),
            Vec2::new(-l, height),
        ];
        let inner = [
            Vec2::new(-ow, sill),
            Vec2::new(ow, sill),
            Vec2::new(ow, sill + oh),
            Vec2::new(-ow, sill + oh),
        ];
        Self::frame(&outer, &inner, thickness)
    }

    /// A solid with an outer and an inner outline (both counter-clockwise, 4 corners each):
    /// a slab with a hole through it.
    pub fn frame(outer: &[Vec2; 4], inner: &[Vec2; 4], thickness: f32) -> Self {
        let h = thickness.abs().max(1e-4) * 0.5;
        let mut positions = Vec::with_capacity(16);
        // 0..4 outer front, 4..8 inner front, 8..12 outer back, 12..16 inner back
        for y in [-h, h] {
            positions.extend(outer.iter().map(|p| Vec3::new(p.x, y, p.y)));
            positions.extend(inner.iter().map(|p| Vec3::new(p.x, y, p.y)));
        }
        let mut faces = Vec::with_capacity(16);
        for k in 0..4u32 {
            let n = (k + 1) % 4;
            // Front ring (normal -Y) and back ring (normal +Y).
            faces.push(vec![k, n, 4 + n, 4 + k]);
            faces.push(vec![8 + k, 12 + k, 12 + n, 8 + n]);
            // Outside and inside of the hole.
            faces.push(vec![k, 8 + k, 8 + n, n]);
            faces.push(vec![4 + k, 4 + n, 12 + n, 12 + k]);
        }
        Self {
            positions,
            faces,
            ..Default::default()
        }
    }

    /// A wall with a door opening (`open_w` wide, `open_h` high) at the bottom middle.
    pub fn wall_door(length: f32, height: f32, thickness: f32, open_w: f32, open_h: f32) -> Self {
        let l = length * 0.5;
        let ow = (open_w * 0.5).clamp(0.01, (l - 0.02).max(0.01));
        let oh = open_h.clamp(0.02, (height - 0.02).max(0.02));
        Self::prism(
            &[
                Vec2::new(-l, 0.0),
                Vec2::new(-ow, 0.0),
                Vec2::new(-ow, oh),
                Vec2::new(ow, oh),
                Vec2::new(ow, 0.0),
                Vec2::new(l, 0.0),
                Vec2::new(l, height),
                Vec2::new(-l, height),
            ],
            thickness,
        )
    }

    /// A wall with a round-topped arch opening: `span` wide, straight sides up to `spring`.
    pub fn arch(
        length: f32,
        height: f32,
        thickness: f32,
        span: f32,
        spring: f32,
        segments: u32,
    ) -> Self {
        let l = length * 0.5;
        let r = (span * 0.5).clamp(0.01, (l - 0.02).max(0.01));
        let spring = spring.clamp(0.0, (height - r - 0.02).max(0.0));
        let segs = segments.clamp(2, 64);
        let mut pts = vec![Vec2::new(-l, 0.0), Vec2::new(-r, 0.0)];
        for s in 0..=segs {
            let a = PI * (1.0 - s as f32 / segs as f32);
            pts.push(Vec2::new(r * a.cos(), spring + r * a.sin()));
        }
        pts.extend([
            Vec2::new(r, 0.0),
            Vec2::new(l, 0.0),
            Vec2::new(l, height),
            Vec2::new(-l, height),
        ]);
        Self::prism(&pts, thickness)
    }

    /// A straight flight of `steps` stairs rising along +X: `run` long, `height` high,
    /// `width` wide.
    pub fn stairs(steps: u32, run: f32, height: f32, width: f32) -> Self {
        let n = steps.clamp(1, 200);
        let d = run / n as f32;
        let h = height / n as f32;
        let x0 = -run * 0.5;
        let mut pts = vec![
            Vec2::new(x0, 0.0),
            Vec2::new(x0 + run, 0.0),
            Vec2::new(x0 + run, height),
        ];
        for k in 1..=n {
            let x = x0 + run - k as f32 * d;
            pts.push(Vec2::new(x, height - (k - 1) as f32 * h));
            if k < n {
                pts.push(Vec2::new(x, height - k as f32 * h));
            }
        }
        Self::prism(&pts, width)
    }

    /// A surface of revolution around Z through the (radius, z) points, bottom to top, with
    /// flat caps.
    pub fn lathe(profile: &[Vec2], segments: u32) -> Self {
        let seg = segments.max(3);
        let mut positions = Vec::with_capacity(profile.len() * seg as usize);
        for p in profile {
            for s in 0..seg {
                let a = TAU * s as f32 / seg as f32;
                positions.push(Vec3::new(p.x * a.cos(), p.x * a.sin(), p.y));
            }
        }
        let rings = profile.len() as u32;
        let mut faces = vec![(0..seg).rev().collect::<Vec<_>>()];
        for r in 0..rings.saturating_sub(1) {
            let (lo, hi) = (r * seg, (r + 1) * seg);
            for s in 0..seg {
                let n = (s + 1) % seg;
                faces.push(vec![lo + s, lo + n, hi + n, hi + s]);
            }
        }
        let top = (rings - 1) * seg;
        faces.push((top..top + seg).collect());
        Self {
            positions,
            faces,
            ..Default::default()
        }
    }

    /// A classical column: square-ish base, round shaft, capital.
    pub fn column(diameter: f32, height: f32, segments: u32) -> Self {
        let r = diameter * 0.5;
        let h = height.max(0.05);
        let b = (h * 0.06).min(r);
        Self::lathe(
            &[
                Vec2::new(r * 1.35, 0.0),
                Vec2::new(r * 1.35, b),
                Vec2::new(r * 1.05, b * 1.5),
                Vec2::new(r, b * 2.0),
                Vec2::new(r * 0.9, h - b * 2.0),
                Vec2::new(r * 1.05, h - b * 1.5),
                Vec2::new(r * 1.35, h - b),
                Vec2::new(r * 1.35, h),
            ],
            segments,
        )
    }

    /// A gable roof: `span` across X, `length` along Y, ridge `rise` above the eaves.
    pub fn gable_roof(span: f32, length: f32, rise: f32) -> Self {
        let s = span * 0.5;
        Self::prism(
            &[
                Vec2::new(-s, 0.0),
                Vec2::new(s, 0.0),
                Vec2::new(0.0, rise.max(0.01)),
            ],
            length,
        )
    }

    /// A flat floor slab, `size_x` × `size_y`, `thickness` thick, standing on z = 0.
    pub fn slab(size_x: f32, size_y: f32, thickness: f32) -> Self {
        let l = size_x * 0.5;
        Self::prism(
            &[
                Vec2::new(-l, 0.0),
                Vec2::new(l, 0.0),
                Vec2::new(l, thickness.max(1e-4)),
                Vec2::new(-l, thickness.max(1e-4)),
            ],
            size_y,
        )
    }

    /// Gives an open surface (or any mesh) thickness: an offset copy along the vertex normals,
    /// joined to the original along the open borders.
    pub fn solidify(&self, thickness: f32) -> Mesh {
        let normals = self.vertex_normals();
        let n = self.positions.len() as u32;
        let mut out = Mesh {
            positions: self.positions.clone(),
            faces: self.faces.clone(),
            ..Default::default()
        };
        out.positions.extend(
            self.positions
                .iter()
                .zip(&normals)
                .map(|(&p, &nr)| p - nr * thickness),
        );
        for f in &self.faces {
            out.faces.push(f.iter().rev().map(|&i| i + n).collect());
        }
        // Border edges are used by exactly one face.
        let mut count: HashMap<(u32, u32), u32> = HashMap::new();
        let face_edges = || {
            self.faces
                .iter()
                .flat_map(|f| (0..f.len()).map(move |i| (f[i], f[(i + 1) % f.len()])))
        };
        for (a, b) in face_edges() {
            *count.entry(edge_key(a, b)).or_default() += 1;
        }
        for (a, b) in face_edges() {
            if count[&edge_key(a, b)] == 1 {
                out.faces.push(vec![b, a, a + n, b + n]);
            }
        }
        if thickness < 0.0 {
            for f in &mut out.faces {
                f.reverse();
            }
        }
        out
    }

    // ------------------------------------------------------------------
    // Queries

    pub fn face_normal(&self, f: usize) -> Vec3 {
        newell_normal(self.faces[f].iter().map(|&i| self.positions[i as usize]))
    }

    pub fn face_center(&self, f: usize) -> Vec3 {
        let face = &self.faces[f];
        face.iter()
            .map(|&i| self.positions[i as usize])
            .sum::<Vec3>()
            / face.len().max(1) as f32
    }

    pub fn triangles(&self) -> Vec<Tri> {
        let mut out = Vec::with_capacity(self.faces.len() * 2);
        for (fi, face) in self.faces.iter().enumerate() {
            if face.len() < 3 {
                continue;
            }
            if face.len() == 3 {
                out.push(Tri {
                    v: [face[0], face[1], face[2]],
                    face: fi as u32,
                });
                continue;
            }
            triangulate_each(&self.positions, face, |t| {
                out.push(Tri {
                    v: t,
                    face: fi as u32,
                })
            });
        }
        out
    }

    /// Unique undirected edges.
    pub fn edges(&self) -> Vec<(u32, u32)> {
        // Sorted and unique, as a BTreeSet would give, but several times faster.
        let mut all = Vec::with_capacity(self.faces.iter().map(|f| f.len()).sum());
        for face in &self.faces {
            for i in 0..face.len() {
                all.push(edge_key(face[i], face[(i + 1) % face.len()]));
            }
        }
        all.sort_unstable();
        all.dedup();
        all
    }

    pub fn bounds(&self) -> Option<(Vec3, Vec3)> {
        let mut it = self.positions.iter();
        let first = *it.next()?;
        Some(it.fold((first, first), |(mn, mx), &p| (mn.min(p), mx.max(p))))
    }

    /// Area-weighted per-vertex normals.
    pub fn vertex_normals(&self) -> Vec<Vec3> {
        let mut normals = vec![Vec3::ZERO; self.positions.len()];
        for face in &self.faces {
            let n = newell_normal(face.iter().map(|&i| self.positions[i as usize]));
            for &i in face {
                normals[i as usize] += n;
            }
        }
        for n in &mut normals {
            *n = n.try_normalize().unwrap_or(Vec3::Z);
        }
        normals
    }

    /// Ray intersection in mesh space; returns (distance, face index).
    pub fn raycast(&self, origin: Vec3, dir: Vec3) -> Option<(f32, usize)> {
        let mut best: Option<(f32, usize)> = None;
        let dd = dir.length_squared();
        if dd <= 0.0 {
            return None;
        }
        for (fi, face) in self.faces.iter().enumerate() {
            if face.len() < 3 {
                continue;
            }
            // Skip a face whose bounding sphere the ray's line misses: its triangles lie
            // inside that sphere, so none of them could be hit. Same result, far less work.
            let mut c = Vec3::ZERO;
            for &i in face {
                c += self.positions[i as usize];
            }
            c /= face.len() as f32;
            let r2 = face
                .iter()
                .map(|&i| self.positions[i as usize].distance_squared(c))
                .fold(0.0f32, f32::max);
            let oc = c - origin;
            let miss2 = (oc - dir * (oc.dot(dir) / dd)).length_squared();
            // Generous slack for rounding: only faces clearly off the line are skipped.
            if miss2 > r2 * 1.01 + 1e-6 * (oc.length_squared() + r2) + 1e-12 {
                continue;
            }
            triangulate_each(&self.positions, face, |v| {
                let [a, b, c] = v.map(|i| self.positions[i as usize]);
                if let Some(d) = ray_triangle(origin, dir, a, b, c) {
                    if best.is_none_or(|(bd, _)| d < bd) {
                        best = Some((d, fi));
                    }
                }
            });
        }
        best
    }

    // ------------------------------------------------------------------
    // Cleanup helpers

    /// Removes vertices not referenced by any face. Returns old->new index map.
    pub fn remove_unused_vertices(&mut self) -> Vec<Option<u32>> {
        let mut used = vec![false; self.positions.len()];
        for face in &self.faces {
            for &i in face {
                used[i as usize] = true;
            }
        }
        self.compact(&used)
    }

    fn compact(&mut self, keep: &[bool]) -> Vec<Option<u32>> {
        let mut remap = vec![None; self.positions.len()];
        let mut new_pos = Vec::new();
        for (i, &k) in keep.iter().enumerate() {
            if k {
                remap[i] = Some(new_pos.len() as u32);
                new_pos.push(self.positions[i]);
            }
        }
        self.positions = new_pos;
        self.retain_faces(|f| f.iter().all(|&i| remap[i as usize].is_some()));
        self.seams
            .retain(|e| remap[e[0] as usize].is_some() && remap[e[1] as usize].is_some());
        for e in &mut self.seams {
            *e = [remap[e[0] as usize].unwrap(), remap[e[1] as usize].unwrap()];
        }
        for f in &mut self.faces {
            for i in f.iter_mut() {
                *i = remap[*i as usize].unwrap();
            }
        }
        remap
    }

    /// Removes repeated consecutive indices and degenerate faces.
    pub(crate) fn clean_faces(&mut self) {
        let has_uvs = self.has_uvs();
        for (fi, f) in self.faces.iter_mut().enumerate() {
            // Drop repeated corners (and their texture coordinates with them).
            let n = f.len();
            let keep: Vec<bool> = (0..n)
                .map(|i| n <= 1 || (i + 1 == n || f[i] != f[i + 1]) && (i + 1 < n || f[i] != f[0]))
                .collect();
            if keep.iter().all(|&k| k) {
                continue;
            }
            let mut i = 0;
            f.retain(|_| {
                i += 1;
                keep[i - 1]
            });
            if has_uvs {
                let mut j = 0;
                self.uvs[fi].retain(|_| {
                    j += 1;
                    keep[j - 1]
                });
            }
        }
        self.retain_faces(|f| {
            let unique: HashSet<_> = f.iter().collect();
            f.len() >= 3 && unique.len() == f.len()
        });
    }

    /// Keeps the faces for which `keep` is true, with their texture coordinates.
    pub fn retain_faces(&mut self, mut keep: impl FnMut(&Vec<u32>) -> bool) {
        let has_uvs = self.has_uvs();
        let flags: Vec<bool> = self.faces.iter().map(&mut keep).collect();
        let mut i = 0;
        self.faces.retain(|_| {
            i += 1;
            flags[i - 1]
        });
        if has_uvs {
            let mut j = 0;
            self.uvs.retain(|_| {
                j += 1;
                flags[j - 1]
            });
        } else {
            self.uvs.clear();
        }
    }

    /// True when every face has a texture coordinate per corner.
    pub fn has_uvs(&self) -> bool {
        self.uvs.len() == self.faces.len()
            && !self.faces.is_empty()
            && self
                .uvs
                .iter()
                .zip(&self.faces)
                .all(|(u, f)| u.len() == f.len())
    }

    pub fn append(&mut self, other: &Mesh) {
        // Keep texture coordinates when both parts have them (or this one is empty).
        let keep_uvs = other.has_uvs() && (self.faces.is_empty() || self.has_uvs());
        if keep_uvs {
            self.uvs.truncate(self.faces.len());
            self.uvs.extend(other.uvs.iter().cloned());
        } else {
            self.uvs.clear();
        }
        let base = self.positions.len() as u32;
        self.seams
            .extend(other.seams.iter().map(|e| [e[0] + base, e[1] + base]));
        self.positions.extend_from_slice(&other.positions);
        self.faces.extend(
            other
                .faces
                .iter()
                .map(|f| f.iter().map(|&i| i + base).collect::<Vec<_>>()),
        );
    }

    pub fn transform(&mut self, m: glam::Mat4) {
        for p in &mut self.positions {
            *p = m.transform_point3(*p);
        }
        if m.determinant() < 0.0 {
            for f in &mut self.faces {
                f.reverse();
            }
            for u in &mut self.uvs {
                u.reverse();
            }
        }
    }

    // ------------------------------------------------------------------
    // Edit operations. `sel` is the set of selected vertex indices.

    pub fn selected_faces(&self, sel: &HashSet<u32>) -> Vec<usize> {
        (0..self.faces.len())
            .filter(|&f| self.faces[f].iter().all(|i| sel.contains(i)))
            .collect()
    }

    /// Extrudes the region made of the selected faces. If no face is fully selected,
    /// extrudes selected edges (on boundaries) or isolated vertices.
    /// Returns the new selection.
    pub fn extrude(&mut self, sel: &HashSet<u32>, distance: f32) -> HashSet<u32> {
        let faces = self.selected_faces(sel);
        if faces.is_empty() {
            return self.extrude_edges(sel, distance);
        }
        let face_set: HashSet<usize> = faces.iter().copied().collect();
        // Count directed edges of the region to find its boundary.
        let mut edge_count: HashMap<(u32, u32), u32> = HashMap::new();
        for &f in &faces {
            let face = &self.faces[f];
            for i in 0..face.len() {
                *edge_count
                    .entry(edge_key(face[i], face[(i + 1) % face.len()]))
                    .or_default() += 1;
            }
        }
        // Average normal for the extrusion direction.
        let mut normal = Vec3::ZERO;
        for &f in &faces {
            normal += self.face_normal(f);
        }
        let normal = normal.try_normalize().unwrap_or(Vec3::Z);

        // Duplicate region vertices.
        let mut dup: HashMap<u32, u32> = HashMap::new();
        for &f in &faces {
            for &i in &self.faces[f].clone() {
                dup.entry(i).or_insert_with(|| {
                    self.positions
                        .push(self.positions[i as usize] + normal * distance);
                    self.positions.len() as u32 - 1
                });
            }
        }
        let mut side_faces = Vec::new();
        for &f in &faces {
            let face = self.faces[f].clone();
            for i in 0..face.len() {
                let a = face[i];
                let b = face[(i + 1) % face.len()];
                if edge_count[&edge_key(a, b)] == 1 {
                    side_faces.push(vec![a, b, dup[&b], dup[&a]]);
                }
            }
        }
        for f in 0..self.faces.len() {
            if face_set.contains(&f) {
                for i in self.faces[f].iter_mut() {
                    *i = dup[i];
                }
            }
        }
        self.faces.extend(side_faces);
        let new_sel: Vec<u32> = dup.values().copied().collect();
        let remap = self.remove_unused_vertices();
        new_sel
            .into_iter()
            .filter_map(|i| remap[i as usize])
            .collect()
    }

    fn extrude_edges(&mut self, sel: &HashSet<u32>, distance: f32) -> HashSet<u32> {
        // Edges with both ends selected.
        let edges: Vec<(u32, u32)> = self
            .directed_edges()
            .into_iter()
            .filter(|(a, b)| sel.contains(a) && sel.contains(b))
            .collect();
        let normal = {
            let mut n = Vec3::ZERO;
            for (fi, f) in self.faces.iter().enumerate() {
                if f.iter().any(|i| sel.contains(i)) {
                    n += self.face_normal(fi);
                }
            }
            n.try_normalize().unwrap_or(Vec3::Z)
        };
        let mut dup: HashMap<u32, u32> = HashMap::new();
        let mut targets: Vec<u32> = sel.iter().copied().collect();
        targets.sort();
        for i in targets {
            self.positions
                .push(self.positions[i as usize] + normal * distance);
            dup.insert(i, self.positions.len() as u32 - 1);
        }
        for (a, b) in edges {
            // Use reverse orientation of the existing face so normals stay consistent.
            self.faces.push(vec![b, a, dup[&a], dup[&b]]);
        }
        dup.values().copied().collect()
    }

    /// Directed edges, keeping one direction per undirected edge (the first seen in a face).
    fn directed_edges(&self) -> Vec<(u32, u32)> {
        let mut seen = HashSet::new();
        let mut out = Vec::new();
        for f in &self.faces {
            for i in 0..f.len() {
                let (a, b) = (f[i], f[(i + 1) % f.len()]);
                if seen.insert(edge_key(a, b)) {
                    out.push((a, b));
                }
            }
        }
        out
    }

    /// Insets each selected face individually. Returns the new selection (inner faces).
    pub fn inset(&mut self, sel: &HashSet<u32>, thickness: f32, depth: f32) -> HashSet<u32> {
        let faces = self.selected_faces(sel);
        let mut new_sel = HashSet::new();
        let mut new_faces = Vec::new();
        let t = thickness.clamp(0.0, 1.0);
        for &f in &faces {
            let face = self.faces[f].clone();
            let c = self.face_center(f);
            let n = self.face_normal(f);
            let inner: Vec<u32> = face
                .iter()
                .map(|&i| {
                    let p = self.positions[i as usize];
                    self.positions.push(p + (c - p) * t + n * depth);
                    self.positions.len() as u32 - 1
                })
                .collect();
            for k in 0..face.len() {
                let k1 = (k + 1) % face.len();
                new_faces.push(vec![face[k], face[k1], inner[k1], inner[k]]);
            }
            new_sel.extend(inner.iter().copied());
            self.faces[f] = inner;
        }
        self.faces.extend(new_faces);
        new_sel
    }

    /// Deletes selected vertices and every face using them.
    pub fn delete_vertices(&mut self, sel: &HashSet<u32>) {
        let keep: Vec<bool> = (0..self.positions.len() as u32)
            .map(|i| !sel.contains(&i))
            .collect();
        self.compact(&keep);
    }

    /// Deletes fully-selected faces, then any vertex left unused.
    pub fn delete_faces(&mut self, sel: &HashSet<u32>) {
        let faces: HashSet<usize> = self.selected_faces(sel).into_iter().collect();
        let mut idx = 0;
        self.faces.retain(|_| {
            let keep = !faces.contains(&idx);
            idx += 1;
            keep
        });
        self.remove_unused_vertices();
    }

    /// Merges the selected vertices into one at their center. Returns the merged vertex.
    pub fn merge_at_center(&mut self, sel: &HashSet<u32>) -> Option<u32> {
        if sel.len() < 2 {
            return None;
        }
        let c = sel
            .iter()
            .map(|&i| self.positions[i as usize])
            .sum::<Vec3>()
            / sel.len() as f32;
        let target = *sel.iter().min().unwrap();
        self.positions[target as usize] = c;
        for f in &mut self.faces {
            for i in f.iter_mut() {
                if sel.contains(i) {
                    *i = target;
                }
            }
        }
        self.clean_faces();
        let keep: Vec<bool> = (0..self.positions.len() as u32)
            .map(|i| i == target || !sel.contains(&i))
            .collect();
        let remap = self.compact(&keep);
        remap[target as usize]
    }

    /// Merges vertices closer than `dist`. Returns how many were removed.
    pub fn merge_by_distance(&mut self, dist: f32) -> usize {
        let n = self.positions.len();
        let cell = dist.max(1e-6);
        let mut grid: HashMap<(i64, i64, i64), Vec<u32>> = HashMap::new();
        let mut target: Vec<u32> = (0..n as u32).collect();
        for i in 0..n {
            let p = self.positions[i];
            let key = (
                (p.x / cell).floor() as i64,
                (p.y / cell).floor() as i64,
                (p.z / cell).floor() as i64,
            );
            let mut found = None;
            'search: for dx in -1..=1 {
                for dy in -1..=1 {
                    for dz in -1..=1 {
                        if let Some(list) = grid.get(&(key.0 + dx, key.1 + dy, key.2 + dz)) {
                            for &j in list {
                                if self.positions[j as usize].distance(p) <= dist {
                                    found = Some(j);
                                    break 'search;
                                }
                            }
                        }
                    }
                }
            }
            match found {
                Some(j) => target[i] = j,
                None => grid.entry(key).or_default().push(i as u32),
            }
        }
        let removed = target
            .iter()
            .enumerate()
            .filter(|(i, t)| *i as u32 != **t)
            .count();
        if removed == 0 {
            return 0;
        }
        for f in &mut self.faces {
            for i in f.iter_mut() {
                *i = target[*i as usize];
            }
        }
        self.clean_faces();
        self.remove_unused_vertices();
        removed
    }

    /// Creates a face from the selected vertices (ordered around their center).
    pub fn fill(&mut self, sel: &HashSet<u32>, view_dir: Vec3) -> bool {
        if sel.len() < 3 {
            return false;
        }
        let ids: Vec<u32> = sel.iter().copied().collect();
        let pts: Vec<Vec3> = ids.iter().map(|&i| self.positions[i as usize]).collect();
        let c = pts.iter().sum::<Vec3>() / pts.len() as f32;
        // Best-fit normal: sum of cross products of consecutive radial vectors (order-independent fallback).
        let mut n = Vec3::ZERO;
        for i in 0..pts.len() {
            for j in i + 1..pts.len() {
                let cr = (pts[i] - c).cross(pts[j] - c);
                n += if cr.dot(n) < 0.0 { -cr } else { cr };
            }
        }
        let n = n.try_normalize().unwrap_or(-view_dir);
        let u = (pts[0] - c)
            .reject_from(n)
            .try_normalize()
            .unwrap_or(n.any_orthonormal_vector());
        let v = n.cross(u);
        let mut order: Vec<(f32, u32)> = ids
            .iter()
            .zip(&pts)
            .map(|(&i, &p)| ((p - c).dot(v).atan2((p - c).dot(u)), i))
            .collect();
        order.sort_by(|a, b| a.0.total_cmp(&b.0));
        let mut face: Vec<u32> = order.into_iter().map(|(_, i)| i).collect();
        // Make the new face point toward the viewer.
        if n.dot(-view_dir) < 0.0 {
            face.reverse();
        }
        self.faces.push(face);
        true
    }

    pub fn flip_faces(&mut self, sel: &HashSet<u32>) {
        for f in self.selected_faces(sel) {
            self.faces[f].reverse();
        }
    }

    /// Makes face winding consistent and pointing outward (per connected component).
    pub fn recalculate_normals(&mut self) {
        let nf = self.faces.len();
        let mut edge_faces: HashMap<(u32, u32), Vec<usize>> = HashMap::new();
        for (fi, f) in self.faces.iter().enumerate() {
            for i in 0..f.len() {
                edge_faces
                    .entry(edge_key(f[i], f[(i + 1) % f.len()]))
                    .or_default()
                    .push(fi);
            }
        }
        let mut visited = vec![false; nf];
        for start in 0..nf {
            if visited[start] {
                continue;
            }
            let mut component = vec![start];
            visited[start] = true;
            let mut stack = vec![start];
            while let Some(f) = stack.pop() {
                let face = self.faces[f].clone();
                for i in 0..face.len() {
                    let (a, b) = (face[i], face[(i + 1) % face.len()]);
                    for &g in &edge_faces[&edge_key(a, b)] {
                        if visited[g] {
                            continue;
                        }
                        // Neighbor must traverse the shared edge as b -> a.
                        let gf = &self.faces[g];
                        let same_dir =
                            (0..gf.len()).any(|k| gf[k] == a && gf[(k + 1) % gf.len()] == b);
                        if same_dir {
                            self.faces[g].reverse();
                        }
                        visited[g] = true;
                        component.push(g);
                        stack.push(g);
                    }
                }
            }
            // Signed volume tells whether the component points inward.
            let mut volume = 0.0;
            for &f in &component {
                for t in triangulate_polygon(&self.positions, &self.faces[f]) {
                    let [a, b, c] = t.map(|i| self.positions[i as usize]);
                    volume += a.dot(b.cross(c));
                }
            }
            if volume < 0.0 {
                for &f in &component {
                    self.faces[f].reverse();
                }
            }
        }
    }

    /// Splits selected faces: each edge gets a midpoint and each face a center point.
    /// Neighboring faces receive the edge midpoints too, so no cracks appear.
    pub fn subdivide_selected(&mut self, sel: &HashSet<u32>) -> HashSet<u32> {
        let faces = self.selected_faces(sel);
        if faces.is_empty() {
            return sel.clone();
        }
        let face_set: HashSet<usize> = faces.iter().copied().collect();
        let mut mids: HashMap<(u32, u32), u32> = HashMap::new();
        for &f in &faces {
            let face = self.faces[f].clone();
            for i in 0..face.len() {
                let (a, b) = (face[i], face[(i + 1) % face.len()]);
                mids.entry(edge_key(a, b)).or_insert_with(|| {
                    self.positions
                        .push((self.positions[a as usize] + self.positions[b as usize]) * 0.5);
                    self.positions.len() as u32 - 1
                });
            }
        }
        let mut new_sel: HashSet<u32> = sel.clone();
        new_sel.extend(mids.values().copied());
        let mut out = Vec::new();
        for (fi, face) in self.faces.iter().enumerate() {
            if face_set.contains(&fi) {
                let c = face
                    .iter()
                    .map(|&i| self.positions[i as usize])
                    .sum::<Vec3>()
                    / face.len() as f32;
                self.positions.push(c);
                let ci = self.positions.len() as u32 - 1;
                new_sel.insert(ci);
                let n = face.len();
                for i in 0..n {
                    let prev = face[(i + n - 1) % n];
                    let cur = face[i];
                    let next = face[(i + 1) % n];
                    out.push(vec![
                        cur,
                        mids[&edge_key(cur, next)],
                        ci,
                        mids[&edge_key(prev, cur)],
                    ]);
                }
            } else {
                // Insert midpoints of split edges into neighbors.
                let mut nf = Vec::with_capacity(face.len());
                for i in 0..face.len() {
                    let (a, b) = (face[i], face[(i + 1) % face.len()]);
                    nf.push(a);
                    if let Some(&m) = mids.get(&edge_key(a, b)) {
                        nf.push(m);
                    }
                }
                out.push(nf);
            }
        }
        self.faces = out;
        new_sel
    }

    /// One level of Catmull–Clark subdivision on the whole mesh.
    pub fn catmull_clark(&self) -> Mesh {
        let nv = self.positions.len();
        let face_points: Vec<Vec3> = (0..self.faces.len()).map(|f| self.face_center(f)).collect();
        let mut edge_faces: HashMap<(u32, u32), Vec<usize>> = HashMap::new();
        for (fi, f) in self.faces.iter().enumerate() {
            for i in 0..f.len() {
                edge_faces
                    .entry(edge_key(f[i], f[(i + 1) % f.len()]))
                    .or_default()
                    .push(fi);
            }
        }
        let mut positions: Vec<Vec3> = Vec::with_capacity(nv + edge_faces.len() + self.faces.len());
        // Vertex points computed below; placeholder for now.
        positions.extend_from_slice(&self.positions);
        let mut edge_index: HashMap<(u32, u32), u32> = HashMap::new();
        let mut edge_list: Vec<(u32, u32)> = edge_faces.keys().copied().collect();
        edge_list.sort();
        for &(a, b) in &edge_list {
            let fs = &edge_faces[&(a, b)];
            let pa = self.positions[a as usize];
            let pb = self.positions[b as usize];
            let p = if fs.len() == 2 {
                (pa + pb + face_points[fs[0]] + face_points[fs[1]]) * 0.25
            } else {
                (pa + pb) * 0.5
            };
            edge_index.insert((a, b), positions.len() as u32);
            positions.push(p);
        }
        let face_base = positions.len() as u32;
        positions.extend_from_slice(&face_points);

        // Vertex points.
        let mut v_faces: Vec<Vec<usize>> = vec![Vec::new(); nv];
        for (fi, f) in self.faces.iter().enumerate() {
            for &i in f {
                v_faces[i as usize].push(fi);
            }
        }
        let mut v_edges: Vec<Vec<(u32, u32)>> = vec![Vec::new(); nv];
        for &(a, b) in &edge_list {
            v_edges[a as usize].push((a, b));
            v_edges[b as usize].push((a, b));
        }
        for v in 0..nv {
            let p = self.positions[v];
            let edges = &v_edges[v];
            if edges.is_empty() {
                continue;
            }
            let boundary: Vec<&(u32, u32)> =
                edges.iter().filter(|e| edge_faces[*e].len() != 2).collect();
            positions[v] = if !boundary.is_empty() {
                if boundary.len() == 2 {
                    let m: Vec3 = boundary
                        .iter()
                        .map(|&&(a, b)| {
                            self.positions[if a as usize == v { b } else { a } as usize]
                        })
                        .sum();
                    (m + p * 6.0) / 8.0
                } else {
                    p
                }
            } else {
                let n = edges.len() as f32;
                let f = v_faces[v].iter().map(|&fi| face_points[fi]).sum::<Vec3>()
                    / v_faces[v].len() as f32;
                let r = edges
                    .iter()
                    .map(|&(a, b)| (self.positions[a as usize] + self.positions[b as usize]) * 0.5)
                    .sum::<Vec3>()
                    / n;
                (f + 2.0 * r + (n - 3.0) * p) / n
            };
        }

        let mut faces = Vec::with_capacity(self.faces.iter().map(|f| f.len()).sum());
        let has_uvs = self.has_uvs();
        let mut uvs: Vec<Vec<Vec2>> = Vec::new();
        for (fi, f) in self.faces.iter().enumerate() {
            let n = f.len();
            let ci = face_base + fi as u32;
            if has_uvs {
                // Texture coordinates are subdivided linearly, face by face.
                let fu = &self.uvs[fi];
                let center = fu.iter().copied().sum::<Vec2>() / n as f32;
                for i in 0..n {
                    let (prev, cur, next) = (fu[(i + n - 1) % n], fu[i], fu[(i + 1) % n]);
                    uvs.push(vec![cur, (cur + next) * 0.5, center, (prev + cur) * 0.5]);
                }
            }
            for i in 0..n {
                let prev = f[(i + n - 1) % n];
                let cur = f[i];
                let next = f[(i + 1) % n];
                faces.push(vec![
                    cur,
                    edge_index[&edge_key(cur, next)],
                    ci,
                    edge_index[&edge_key(prev, cur)],
                ]);
            }
        }
        let mut m = Mesh {
            positions,
            faces,
            uvs,
            ..Default::default()
        };
        m.remove_unused_vertices();
        m
    }

    /// Mirrors the mesh across local X=0 and welds vertices on the plane.
    pub fn mirrored_x(&self, merge: f32) -> Mesh {
        let n = self.positions.len() as u32;
        let mut m = self.clone();
        let mut map: Vec<u32> = Vec::with_capacity(n as usize);
        for i in 0..n {
            let p = self.positions[i as usize];
            if p.x.abs() <= merge {
                map.push(i);
            } else {
                m.positions.push(Vec3::new(-p.x, p.y, p.z));
                map.push(m.positions.len() as u32 - 1);
            }
        }
        for f in &self.faces {
            let mut nf: Vec<u32> = f.iter().map(|&i| map[i as usize]).collect();
            nf.reverse();
            m.faces.push(nf);
        }
        if self.has_uvs() {
            m.uvs
                .extend(self.uvs.iter().map(|u| u.iter().rev().copied().collect()));
        }
        // Faces lying fully on the plane would be duplicated; drop the duplicates.
        let mut seen = HashSet::new();
        m.retain_faces(|f| {
            let mut k = f.clone();
            k.sort();
            seen.insert(k)
        });
        m
    }

    /// Smoothes selected vertices toward the average of their neighbors.
    pub fn smooth_vertices(&mut self, sel: &HashSet<u32>, factor: f32, iterations: u32) {
        let mut neighbors: Vec<HashSet<u32>> = vec![HashSet::new(); self.positions.len()];
        for (a, b) in self.edges() {
            neighbors[a as usize].insert(b);
            neighbors[b as usize].insert(a);
        }
        for _ in 0..iterations {
            let old = self.positions.clone();
            for &v in sel {
                let ns = &neighbors[v as usize];
                if ns.is_empty() {
                    continue;
                }
                let avg = ns.iter().map(|&n| old[n as usize]).sum::<Vec3>() / ns.len() as f32;
                self.positions[v as usize] = old[v as usize].lerp(avg, factor);
            }
        }
    }

    /// Converts all faces to triangles.
    pub fn triangulate(&mut self, sel: &HashSet<u32>) {
        let selected: HashSet<usize> = self.selected_faces(sel).into_iter().collect();
        let mut out = Vec::new();
        for (fi, f) in self.faces.iter().enumerate() {
            if f.len() > 3 && selected.contains(&fi) {
                out.extend(
                    triangulate_polygon(&self.positions, f)
                        .into_iter()
                        .map(|t| t.to_vec()),
                );
            } else {
                out.push(f.clone());
            }
        }
        self.faces = out;
    }

    // ------------------------------------------------------------------
    // OBJ (Y-up on disk, converted to/from Z-up)

    pub fn write_obj(
        &self,
        out: &mut String,
        name: &str,
        xform: glam::Mat4,
        offsets: &mut [u32; 2],
    ) {
        use std::fmt::Write;
        let _ = writeln!(out, "o {}", name.replace(char::is_whitespace, "_"));
        for p in &self.positions {
            let w = xform.transform_point3(*p);
            let _ = writeln!(out, "v {:.6} {:.6} {:.6}", w.x, w.z, -w.y);
        }
        let has_uv = self.has_uvs();
        if has_uv {
            for f in &self.uvs {
                for u in f {
                    let _ = writeln!(out, "vt {:.6} {:.6}", u.x, u.y);
                }
            }
        }
        let flip = xform.determinant() < 0.0;
        let mut t = offsets[1];
        for f in &self.faces {
            let _ = write!(out, "f");
            let order: Vec<usize> = if flip {
                (0..f.len()).rev().collect()
            } else {
                (0..f.len()).collect()
            };
            for c in order {
                let v = f[c] + 1 + offsets[0];
                if has_uv {
                    let _ = write!(out, " {}/{}", v, t + c as u32 + 1);
                } else {
                    let _ = write!(out, " {v}");
                }
            }
            t += f.len() as u32;
            let _ = writeln!(out);
        }
        offsets[0] += self.positions.len() as u32;
        if has_uv {
            offsets[1] = t;
        }
    }

    /// Parses an OBJ file into named meshes (one per `o`/`g`, or a single mesh), with UVs
    /// when every face of a mesh has them.
    pub fn parse_obj(text: &str) -> Vec<(String, Mesh)> {
        type Group = (String, Vec<Vec<u32>>, Vec<Option<Vec<Vec2>>>);
        let mut all_pos: Vec<Vec3> = Vec::new();
        let mut all_uv: Vec<Vec2> = Vec::new();
        let mut groups: Vec<Group> = vec![("Imported".to_string(), Vec::new(), Vec::new())];
        for line in text.lines() {
            let line = line.trim();
            let mut parts = line.split_whitespace();
            match parts.next() {
                Some("v") => {
                    let c: Vec<f32> = parts.take(3).filter_map(|s| s.parse().ok()).collect();
                    if c.len() == 3 {
                        all_pos.push(Vec3::new(c[0], -c[2], c[1]));
                    }
                }
                Some("vt") => {
                    let c: Vec<f32> = parts.take(2).filter_map(|s| s.parse().ok()).collect();
                    all_uv.push(Vec2::new(
                        c.first().copied().unwrap_or(0.0),
                        c.get(1).copied().unwrap_or(0.0),
                    ));
                }
                Some("o") | Some("g") => {
                    let name = parts.collect::<Vec<_>>().join(" ");
                    let name = if name.is_empty() {
                        "Imported".to_string()
                    } else {
                        name
                    };
                    if groups.last().is_some_and(|g| g.1.is_empty()) {
                        groups.last_mut().unwrap().0 = name;
                    } else {
                        groups.push((name, Vec::new(), Vec::new()));
                    }
                }
                Some("f") => {
                    let n = all_pos.len() as i64;
                    let nt = all_uv.len() as i64;
                    let resolve = |s: &str, n: i64| -> Option<usize> {
                        let i = s.parse::<i64>().ok()?;
                        let i = if i < 0 { n + i } else { i - 1 };
                        (i >= 0 && i < n).then_some(i as usize)
                    };
                    let mut face = Vec::new();
                    let mut uv = Some(Vec::new());
                    for corner in parts {
                        let mut it = corner.split('/');
                        let Some(v) = it.next().and_then(|s| resolve(s, n)) else {
                            continue;
                        };
                        face.push(v as u32);
                        match it.next().and_then(|s| resolve(s, nt)) {
                            Some(t) => {
                                if let Some(uv) = uv.as_mut() {
                                    uv.push(all_uv[t]);
                                }
                            }
                            None => uv = None,
                        }
                    }
                    if face.len() >= 3 {
                        let g = groups.last_mut().unwrap();
                        g.1.push(face);
                        g.2.push(uv);
                    }
                }
                _ => {}
            }
        }
        groups
            .into_iter()
            .filter(|g| !g.1.is_empty())
            .map(|(name, faces, uvs)| {
                let uvs: Vec<Vec<Vec2>> = if uvs.iter().all(|u| u.is_some()) {
                    uvs.into_iter().flatten().collect()
                } else {
                    Vec::new()
                };
                let mut m = Mesh {
                    positions: all_pos.clone(),
                    faces,
                    uvs,
                    ..Default::default()
                };
                m.remove_unused_vertices();
                (name, m)
            })
            .collect()
    }
}

/// Newell's method: robust normal for any (possibly non-planar) polygon.
pub fn newell_normal(mut points: impl Iterator<Item = Vec3>) -> Vec3 {
    // Streams the edges (same order and arithmetic as indexing p[i], p[i + 1 mod n]) without
    // collecting the points: this runs for every face, many times per edit.
    let mut n = Vec3::ZERO;
    let mut add = |a: Vec3, b: Vec3| {
        n.x += (a.y - b.y) * (a.z + b.z);
        n.y += (a.z - b.z) * (a.x + b.x);
        n.z += (a.x - b.x) * (a.y + b.y);
    };
    if let Some(first) = points.next() {
        let mut prev = first;
        for p in points {
            add(prev, p);
            prev = p;
        }
        add(prev, first);
    }
    n.try_normalize().unwrap_or(Vec3::Z)
}

/// Ear-clipping triangulation of a polygon (handles concave faces); falls back to a fan.
pub fn triangulate_polygon(positions: &[Vec3], face: &[u32]) -> Vec<[u32; 3]> {
    let mut out = Vec::with_capacity(face.len().saturating_sub(2));
    triangulate_each(positions, face, |t| out.push(t));
    out
}

/// Faces up to this many corners are triangulated without touching the heap.
const SMALL_FACE: usize = 16;

/// [`triangulate_polygon`], handing each triangle to `emit` instead of collecting them.
pub fn triangulate_each(positions: &[Vec3], face: &[u32], mut emit: impl FnMut([u32; 3])) {
    let n = face.len();
    if n < 3 {
        return;
    }
    if n == 3 {
        emit([face[0], face[1], face[2]]);
        return;
    }
    let normal = newell_normal(face.iter().map(|&i| positions[i as usize]));
    let u = normal.any_orthonormal_vector();
    let v = normal.cross(u);
    let project = |i: u32| {
        let p = positions[i as usize];
        Vec2::new(p.dot(u), p.dot(v))
    };
    if n <= SMALL_FACE {
        let mut pts = [Vec2::ZERO; SMALL_FACE];
        let mut idx = [0usize; SMALL_FACE];
        for k in 0..n {
            pts[k] = project(face[k]);
            idx[k] = k;
        }
        clip_ears(face, &pts[..n], &mut SmallIdx { idx, len: n }, &mut emit);
    } else {
        let pts: Vec<Vec2> = face.iter().map(|&i| project(i)).collect();
        let mut idx: Vec<usize> = (0..n).collect();
        clip_ears(face, &pts, &mut idx, &mut emit);
    }
}

/// The corner list ear clipping shrinks: a Vec, or a fixed array for small faces.
trait IdxList {
    fn as_slice(&self) -> &[usize];
    fn remove(&mut self, k: usize);
}

impl IdxList for Vec<usize> {
    fn as_slice(&self) -> &[usize] {
        self
    }
    fn remove(&mut self, k: usize) {
        Vec::remove(self, k);
    }
}

struct SmallIdx {
    idx: [usize; SMALL_FACE],
    len: usize,
}

impl IdxList for SmallIdx {
    fn as_slice(&self) -> &[usize] {
        &self.idx[..self.len]
    }
    fn remove(&mut self, k: usize) {
        self.idx.copy_within(k + 1..self.len, k);
        self.len -= 1;
    }
}

fn clip_ears(face: &[u32], pts: &[Vec2], idx: &mut impl IdxList, emit: &mut impl FnMut([u32; 3])) {
    let n = face.len();
    let cross = |a: Vec2, b: Vec2, c: Vec2| (b - a).perp_dot(c - a);
    let mut guard = 0;
    while idx.as_slice().len() > 3 && guard < n * n {
        guard += 1;
        let m = idx.as_slice().len();
        let mut clipped = false;
        for k in 0..m {
            let ids = idx.as_slice();
            let (ia, ib, ic) = (ids[(k + m - 1) % m], ids[k], ids[(k + 1) % m]);
            let (a, b, c) = (pts[ia], pts[ib], pts[ic]);
            if cross(a, b, c) <= 1e-12 {
                continue;
            }
            let inside = ids.iter().any(|&j| {
                j != ia
                    && j != ib
                    && j != ic
                    && cross(a, b, pts[j]) > 0.0
                    && cross(b, c, pts[j]) > 0.0
                    && cross(c, a, pts[j]) > 0.0
            });
            if inside {
                continue;
            }
            emit([face[ia], face[ib], face[ic]]);
            idx.remove(k);
            clipped = true;
            break;
        }
        if !clipped {
            break;
        }
    }
    let ids = idx.as_slice();
    if ids.len() == 3 {
        emit([face[ids[0]], face[ids[1]], face[ids[2]]]);
    } else {
        // Degenerate polygon: fan the remainder.
        for k in 1..ids.len() - 1 {
            emit([face[ids[0]], face[ids[k]], face[ids[k + 1]]]);
        }
    }
}

/// Möller–Trumbore, two-sided.
pub fn ray_triangle(o: Vec3, d: Vec3, a: Vec3, b: Vec3, c: Vec3) -> Option<f32> {
    let e1 = b - a;
    let e2 = c - a;
    let p = d.cross(e2);
    let det = e1.dot(p);
    if det.abs() < 1e-12 {
        return None;
    }
    let inv = 1.0 / det;
    let s = o - a;
    let u = s.dot(p) * inv;
    if !(0.0..=1.0).contains(&u) {
        return None;
    }
    let q = s.cross(e1);
    let v = d.dot(q) * inv;
    if v < 0.0 || u + v > 1.0 {
        return None;
    }
    let t = e2.dot(q) * inv;
    (t > 1e-6).then_some(t)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn all(m: &Mesh) -> HashSet<u32> {
        (0..m.positions.len() as u32).collect()
    }

    fn is_closed(m: &Mesh) -> bool {
        let mut count: HashMap<(u32, u32), i32> = HashMap::new();
        for f in &m.faces {
            for i in 0..f.len() {
                *count.entry((f[i], f[(i + 1) % f.len()])).or_default() += 1;
            }
        }
        count
            .iter()
            .all(|(&(a, b), &c)| c == 1 && count.get(&(b, a)) == Some(&1))
    }

    fn volume(m: &Mesh) -> f32 {
        m.triangles()
            .iter()
            .map(|t| {
                let [a, b, c] = t.v.map(|i| m.positions[i as usize]);
                a.dot(b.cross(c)) / 6.0
            })
            .sum()
    }

    #[test]
    fn architecture_pieces_are_closed_and_point_out() {
        let pieces = [
            ("wall", Mesh::wall(4.0, 2.5, 0.2), 4.0 * 2.5 * 0.2),
            (
                "window",
                Mesh::wall_window(4.0, 2.5, 0.2, 1.2, 1.2),
                (4.0 * 2.5 - 1.2 * 1.2) * 0.2,
            ),
            (
                "door",
                Mesh::wall_door(4.0, 2.5, 0.2, 1.0, 2.1),
                (4.0 * 2.5 - 1.0 * 2.1) * 0.2,
            ),
            (
                "stairs",
                Mesh::stairs(4, 2.0, 2.0, 1.0),
                2.0 * 2.0 * 1.0 * 5.0 / 8.0,
            ),
            (
                "roof",
                Mesh::gable_roof(4.0, 5.0, 1.5),
                4.0 * 1.5 * 0.5 * 5.0,
            ),
            ("slab", Mesh::slab(4.0, 3.0, 0.2), 4.0 * 3.0 * 0.2),
        ];
        for (name, m, expected) in pieces {
            assert!(is_closed(&m), "{name} is not closed");
            let v = volume(&m);
            assert!(
                (v - expected).abs() < 1e-3,
                "{name}: volume {v}, expected {expected}"
            );
        }
        for m in [
            Mesh::arch(4.0, 3.0, 0.3, 1.6, 1.2, 12),
            Mesh::column(0.5, 3.0, 16),
        ] {
            assert!(is_closed(&m));
            assert!(volume(&m) > 0.0);
        }
    }

    #[test]
    fn solidify_closes_a_plane() {
        let m = Mesh::plane(2.0, 2).solidify(0.1);
        assert!(is_closed(&m));
        assert!((volume(&m) - 0.4).abs() < 1e-3);
        let m = Mesh::plane(2.0, 1).solidify(-0.1);
        assert!(is_closed(&m));
        assert!((volume(&m) - 0.4).abs() < 1e-3);
    }

    #[test]
    fn primitives_are_closed() {
        assert!(is_closed(&Mesh::cube(2.0)));
        assert!(is_closed(&Mesh::uv_sphere(1.0, 16, 8)));
        assert!(is_closed(&Mesh::ico_sphere(1.0, 2)));
        assert!(is_closed(&Mesh::cylinder(1.0, 2.0, 12)));
        assert!(is_closed(&Mesh::cone(1.0, 2.0, 12)));
        assert!(is_closed(&Mesh::torus(1.0, 0.25, 24, 12)));
    }

    #[test]
    fn cube_normals_point_out() {
        let m = Mesh::cube(2.0);
        for f in 0..m.faces.len() {
            assert!(m.face_normal(f).dot(m.face_center(f)) > 0.0);
        }
        for s in [Mesh::uv_sphere(1.0, 8, 4), Mesh::ico_sphere(1.0, 1)] {
            for f in 0..s.faces.len() {
                assert!(s.face_normal(f).dot(s.face_center(f)) > 0.0, "face {f}");
            }
        }
    }

    #[test]
    fn extrude_top_face_keeps_mesh_closed() {
        let mut m = Mesh::cube(2.0);
        let sel: HashSet<u32> = [4, 5, 6, 7].into_iter().collect();
        let new_sel = m.extrude(&sel, 1.0);
        assert_eq!(new_sel.len(), 4);
        assert_eq!(m.positions.len(), 12);
        assert_eq!(m.faces.len(), 10);
        assert!(is_closed(&m));
        for &i in &new_sel {
            assert!((m.positions[i as usize].z - 2.0).abs() < 1e-5);
        }
    }

    #[test]
    fn catmull_clark_cube() {
        let m = Mesh::cube(2.0).catmull_clark();
        assert_eq!(m.positions.len(), 26);
        assert_eq!(m.faces.len(), 24);
        assert!(is_closed(&m));
    }

    #[test]
    fn subdivide_and_inset_stay_closed() {
        let mut m = Mesh::cube(2.0);
        let sel: HashSet<u32> = [4, 5, 6, 7].into_iter().collect();
        m.subdivide_selected(&sel);
        assert!(is_closed(&m));
        let mut m2 = Mesh::cube(2.0);
        m2.inset(&sel, 0.3, 0.0);
        assert!(is_closed(&m2));
        assert_eq!(m2.faces.len(), 10);
    }

    #[test]
    fn merge_and_mirror() {
        let mut m = Mesh::cube(2.0);
        let sel: HashSet<u32> = [4, 5].into_iter().collect();
        m.merge_at_center(&sel);
        assert_eq!(m.positions.len(), 7);
        let mut half = Mesh::grid(1.0, 1.0, 2, 2);
        for p in &mut half.positions {
            p.x += 0.5;
        }
        let mirrored = half.mirrored_x(1e-4);
        assert_eq!(mirrored.positions.len(), 6);
        assert_eq!(mirrored.faces.len(), 2);
    }

    #[test]
    fn recalc_normals_fixes_flipped_face() {
        let mut m = Mesh::cube(2.0);
        m.faces[1].reverse();
        m.recalculate_normals();
        assert!(is_closed(&m));
        for f in 0..m.faces.len() {
            assert!(m.face_normal(f).dot(m.face_center(f)) > 0.0);
        }
    }

    #[test]
    fn obj_roundtrip() {
        let m = Mesh::cube(2.0);
        let mut s = String::new();
        let mut off = [0, 0];
        m.write_obj(&mut s, "Cube", glam::Mat4::IDENTITY, &mut off);
        let parsed = Mesh::parse_obj(&s);
        assert_eq!(parsed.len(), 1);
        assert_eq!(parsed[0].1.positions.len(), 8);
        assert_eq!(parsed[0].1.faces.len(), 6);
        assert!((parsed[0].1.positions[6] - m.positions[6]).length() < 1e-5);
        assert!(!parsed[0].1.has_uvs());
        // With UVs.
        let mut m = Mesh::cube(2.0);
        m.uvs = m.auto_uvs();
        let mut s = String::new();
        let mut off = [0, 0];
        m.write_obj(&mut s, "Cube", glam::Mat4::IDENTITY, &mut off);
        let parsed = &Mesh::parse_obj(&s)[0].1;
        assert!(parsed.has_uvs());
        assert_eq!(off[1], 24);
        for f in 0..6 {
            for c in 0..4 {
                assert!((parsed.uvs[f][c] - m.uvs[f][c]).length() < 1e-5);
            }
        }
    }

    #[test]
    fn raycast_hits_cube() {
        let m = Mesh::cube(2.0);
        let hit = m.raycast(Vec3::new(0.0, 0.0, 5.0), Vec3::NEG_Z).unwrap();
        assert!((hit.0 - 4.0).abs() < 1e-5);
        assert_eq!(hit.1, 1);
        let _ = all(&m);
    }

    /// The fast paths of `edges` and `raycast` must give exactly what the plain
    /// versions give, on meshes with triangles, quads, small and large n-gons.
    #[test]
    fn fast_paths_match_reference() {
        let star: Vec<Vec2> = (0..14)
            .map(|i| {
                let a = i as f32 / 14.0 * TAU;
                let r = if i % 2 == 0 { 1.0 } else { 0.45 };
                Vec2::new(a.cos() * r, a.sin() * r)
            })
            .collect();
        let mut seed = 12345u32;
        let mut rnd = move || {
            seed = seed.wrapping_mul(1664525).wrapping_add(1013904223);
            (seed >> 8) as f32 / (1u32 << 24) as f32 * 2.0 - 1.0
        };
        let mut meshes = vec![
            Mesh::cube(1.5),
            Mesh::quad_sphere(1.0, 4),
            Mesh::ico_sphere(1.2, 2),
            Mesh::cylinder(0.8, 2.0, 40),
            Mesh::prism(&star, 0.5),
            Mesh::torus(1.0, 0.3, 24, 12),
        ];
        let mut bumpy = Mesh::quad_sphere(1.0, 3);
        for p in &mut bumpy.positions {
            *p += Vec3::new(rnd(), rnd(), rnd()) * 0.05;
        }
        meshes.push(bumpy);
        for m in &meshes {
            let want: Vec<(u32, u32)> = m
                .faces
                .iter()
                .flat_map(|f| (0..f.len()).map(move |i| edge_key(f[i], f[(i + 1) % f.len()])))
                .collect::<std::collections::BTreeSet<_>>()
                .into_iter()
                .collect();
            assert_eq!(m.edges(), want);
            let tris = m.triangles();
            for _ in 0..300 {
                let o = Vec3::new(rnd(), rnd(), rnd()) * 4.0;
                let d = Vec3::new(rnd(), rnd(), rnd()) - o * 0.2;
                let mut want: Option<(f32, usize)> = None;
                for t in &tris {
                    let [a, b, c] = t.v.map(|i| m.positions[i as usize]);
                    if let Some(dist) = ray_triangle(o, d, a, b, c) {
                        if want.is_none_or(|(bd, _)| dist < bd) {
                            want = Some((dist, t.face as usize));
                        }
                    }
                }
                assert_eq!(m.raycast(o, d), want);
            }
        }
    }
}

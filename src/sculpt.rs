//! Sculpt mode: brushes that push, pull, smooth and grab the surface of a dense mesh.
//!
//! A [`SculptSession`] keeps everything a stroke needs to be fast on big meshes (tens of
//! thousands of vertices on an iPad): a bounding volume hierarchy over the triangles for
//! raycasts and brush-radius queries, vertex adjacency for smoothing, and per-vertex normals that
//! are updated only where the brush touched. The session edits its own copy of the positions and
//! writes them back to the object when a stroke ends.

use std::sync::Arc;

use glam::Vec3;
use serde::{Deserialize, Serialize};

use crate::mesh::{ray_triangle, Mesh};
use crate::render::MeshGpuData;

#[derive(Clone, Copy, PartialEq, Eq, Debug, Serialize, Deserialize)]
pub enum Brush {
    Draw,
    Clay,
    Inflate,
    Smooth,
    Flatten,
    Pinch,
    Crease,
    Grab,
    SnakeHook,
    Mask,
}

impl Brush {
    pub const ALL: [Brush; 10] = [
        Brush::Draw,
        Brush::Clay,
        Brush::Inflate,
        Brush::Smooth,
        Brush::Flatten,
        Brush::Pinch,
        Brush::Crease,
        Brush::Grab,
        Brush::SnakeHook,
        Brush::Mask,
    ];

    pub fn index(self) -> usize {
        Self::ALL.iter().position(|&b| b == self).unwrap_or(0)
    }

    pub fn name(self) -> &'static str {
        match self {
            Brush::Draw => "Draw",
            Brush::Clay => "Clay",
            Brush::Inflate => "Inflate",
            Brush::Smooth => "Smooth",
            Brush::Flatten => "Flatten",
            Brush::Pinch => "Pinch",
            Brush::Crease => "Crease",
            Brush::Grab => "Grab",
            Brush::SnakeHook => "Snake Hook",
            Brush::Mask => "Mask",
        }
    }

    pub fn icon(self) -> &'static str {
        match self {
            Brush::Draw => "✏",
            Brush::Clay => "▰",
            Brush::Inflate => "◉",
            Brush::Smooth => "≈",
            Brush::Flatten => "▬",
            Brush::Pinch => "⊳⊲",
            Brush::Crease => "⌄",
            Brush::Grab => "✋",
            Brush::SnakeHook => "〰",
            Brush::Mask => "▒",
        }
    }

    pub fn tip(self) -> &'static str {
        match self {
            Brush::Draw => "Raises the surface along the stroke (inverted: digs in).",
            Brush::Clay => "Builds up flat layers of clay (inverted: carves them away).",
            Brush::Inflate => "Swells the surface outwards along its normals (inverted: deflates).",
            Brush::Smooth => "Evens out bumps and noise.",
            Brush::Flatten => "Pushes the surface onto a flat plane (inverted: exaggerates).",
            Brush::Pinch => "Pulls the surface towards the stroke, sharpening ridges (inverted: spreads).",
            Brush::Crease => "Cuts a sharp groove (inverted: a sharp ridge).",
            Brush::Grab => "Drags a whole region of the surface with the pencil.",
            Brush::SnakeHook => "Pulls the surface out along the stroke: horns, tentacles, spikes.",
            Brush::Mask => "Paints a mask (dark) that protects the surface from the other brushes (inverted: erases it).",
        }
    }

    pub fn can_invert(self) -> bool {
        !matches!(self, Brush::Smooth | Brush::Grab | Brush::SnakeHook)
    }

    fn default_strength(self) -> f32 {
        match self {
            Brush::Draw => 0.5,
            Brush::Clay => 0.5,
            Brush::Inflate => 0.5,
            Brush::Smooth => 0.5,
            Brush::Flatten => 0.5,
            Brush::Pinch => 0.5,
            Brush::Crease => 0.5,
            Brush::Grab => 1.0,
            Brush::SnakeHook => 1.0,
            Brush::Mask => 0.8,
        }
    }
}

#[derive(Clone, Debug, Serialize, Deserialize)]
#[serde(default)]
pub struct BrushSettings {
    pub brush: Brush,
    /// Brush radius in screen points.
    pub radius: f32,
    /// Strength per brush, 0..1 (indexed by [`Brush::index`]). A list rather than an array, so
    /// settings saved before a brush existed still load.
    pub strength: Vec<f32>,
    pub pressure_radius: bool,
    pub pressure_strength: bool,
    /// Pressure response: values above 1 need a firmer press, below 1 a lighter one.
    pub pressure_curve: f32,
    pub invert: bool,
    /// Mirror strokes across the object's local X, Y and Z planes.
    pub symmetry: [bool; 3],
    /// Stroke stabilizer, 0..1: the brush trails behind the pencil on a string.
    pub stabilizer: f32,
    /// Smoothing added to every dab of the other brushes, 0..1.
    pub auto_smooth: f32,
    /// Only affect the side of the surface that faces the camera.
    pub front_only: bool,
    /// Let a single finger sculpt too (without an Apple Pencil). Otherwise fingers only navigate.
    pub finger_sculpt: bool,
}

impl Default for BrushSettings {
    fn default() -> Self {
        Self {
            brush: Brush::Draw,
            radius: 50.0,
            strength: Brush::ALL.map(Brush::default_strength).to_vec(),
            pressure_radius: false,
            pressure_strength: true,
            pressure_curve: 1.0,
            invert: false,
            symmetry: [true, false, false],
            stabilizer: 0.2,
            auto_smooth: 0.0,
            front_only: true,
            finger_sculpt: false,
        }
    }
}

impl BrushSettings {
    fn fill_strengths(&mut self) {
        while self.strength.len() < Brush::ALL.len() {
            self.strength
                .push(Brush::ALL[self.strength.len()].default_strength());
        }
    }

    pub fn strength(&self, brush: Brush) -> f32 {
        self.strength
            .get(brush.index())
            .copied()
            .unwrap_or_else(|| brush.default_strength())
    }

    pub fn strength_mut(&mut self) -> &mut f32 {
        self.fill_strengths();
        &mut self.strength[self.brush.index()]
    }

    /// Applies the pressure curve to a raw 0..1 pressure.
    pub fn shape_pressure(&self, p: f32) -> f32 {
        p.clamp(0.0, 1.0).powf(self.pressure_curve.clamp(0.2, 5.0))
    }
}

/// One brush application ("dab"), in the object's local space.
#[derive(Clone, Copy, Debug)]
pub struct Dab {
    pub center: Vec3,
    pub radius: f32,
    /// 0..1 (strength setting × pressure).
    pub strength: f32,
    /// Direction the camera looks along.
    pub view_dir: Vec3,
    pub invert: bool,
}

/// The region a Grab stroke holds on to.
pub struct GrabState {
    /// (vertex, weight, position at the start, symmetry mirror).
    verts: Vec<(u32, f32, Vec3, Vec3)>,
}

// ----------------------------------------------------------------------
// Bounding volume hierarchy over triangles

#[derive(Clone, Copy)]
struct Node {
    min: Vec3,
    max: Vec3,
    /// Leaf: first index into `order`. Inner: left child.
    a: u32,
    /// Leaf: triangle count. Inner: right child.
    b: u32,
    leaf: bool,
}

struct Bvh {
    nodes: Vec<Node>,
    /// Triangle indices, grouped by leaf.
    order: Vec<u32>,
    parent: Vec<u32>,
    tri_leaf: Vec<u32>,
}

const LEAF_SIZE: usize = 8;
const NO_PARENT: u32 = u32::MAX;

impl Bvh {
    fn build(positions: &[Vec3], tris: &[[u32; 3]]) -> Self {
        let centroids: Vec<Vec3> = tris
            .iter()
            .map(|t| {
                (positions[t[0] as usize] + positions[t[1] as usize] + positions[t[2] as usize])
                    / 3.0
            })
            .collect();
        let mut order: Vec<u32> = (0..tris.len() as u32).collect();
        let mut nodes: Vec<Node> = Vec::with_capacity(tris.len() / 4 + 1);
        let mut parent: Vec<u32> = Vec::new();
        let empty = Node {
            min: Vec3::ZERO,
            max: Vec3::ZERO,
            a: 0,
            b: 0,
            leaf: true,
        };
        nodes.push(empty);
        parent.push(NO_PARENT);
        // (node, start, end)
        let mut stack = vec![(0usize, 0usize, order.len())];
        while let Some((ni, start, end)) = stack.pop() {
            let count = end - start;
            if count <= LEAF_SIZE {
                nodes[ni] = Node {
                    a: start as u32,
                    b: count as u32,
                    ..empty
                };
                continue;
            }
            let (mut cmin, mut cmax) = (Vec3::splat(f32::MAX), Vec3::splat(f32::MIN));
            for &t in &order[start..end] {
                let c = centroids[t as usize];
                cmin = cmin.min(c);
                cmax = cmax.max(c);
            }
            let ext = cmax - cmin;
            let axis = if ext.x >= ext.y && ext.x >= ext.z {
                0
            } else if ext.y >= ext.z {
                1
            } else {
                2
            };
            let mid = start + count / 2;
            order[start..end].select_nth_unstable_by(count / 2, |&x, &y| {
                centroids[x as usize][axis].total_cmp(&centroids[y as usize][axis])
            });
            let left = nodes.len();
            nodes.push(empty);
            nodes.push(empty);
            parent.push(ni as u32);
            parent.push(ni as u32);
            nodes[ni] = Node {
                a: left as u32,
                b: left as u32 + 1,
                leaf: false,
                ..empty
            };
            stack.push((left, start, mid));
            stack.push((left + 1, mid, end));
        }
        let mut tri_leaf = vec![0u32; tris.len()];
        for (i, n) in nodes.iter().enumerate() {
            if n.leaf {
                for &t in &order[n.a as usize..(n.a + n.b) as usize] {
                    tri_leaf[t as usize] = i as u32;
                }
            }
        }
        let mut bvh = Self {
            nodes,
            order,
            parent,
            tri_leaf,
        };
        bvh.refit_all(positions, tris);
        bvh
    }

    fn leaf_bounds(&self, n: &Node, positions: &[Vec3], tris: &[[u32; 3]]) -> (Vec3, Vec3) {
        let (mut mn, mut mx) = (Vec3::splat(f32::MAX), Vec3::splat(f32::MIN));
        for &t in &self.order[n.a as usize..(n.a + n.b) as usize] {
            for &v in &tris[t as usize] {
                let p = positions[v as usize];
                mn = mn.min(p);
                mx = mx.max(p);
            }
        }
        (mn, mx)
    }

    fn refit_all(&mut self, positions: &[Vec3], tris: &[[u32; 3]]) {
        // Children always come after their parent, so a reverse pass sees children first.
        for i in (0..self.nodes.len()).rev() {
            let n = self.nodes[i];
            let (mn, mx) = if n.leaf {
                self.leaf_bounds(&n, positions, tris)
            } else {
                let (l, r) = (self.nodes[n.a as usize], self.nodes[n.b as usize]);
                (l.min.min(r.min), l.max.max(r.max))
            };
            self.nodes[i].min = mn;
            self.nodes[i].max = mx;
        }
    }

    /// Updates the bounds of the leaves holding `tris_changed`, and their ancestors.
    fn refit(
        &mut self,
        positions: &[Vec3],
        tris: &[[u32; 3]],
        tris_changed: &[u32],
        stamp: &mut Stamp,
    ) {
        stamp.next();
        let mut dirty: Vec<u32> = Vec::new();
        for &t in tris_changed {
            let leaf = self.tri_leaf[t as usize];
            if stamp.mark(leaf) {
                let n = self.nodes[leaf as usize];
                let (mn, mx) = self.leaf_bounds(&n, positions, tris);
                self.nodes[leaf as usize].min = mn;
                self.nodes[leaf as usize].max = mx;
                dirty.push(leaf);
            }
        }
        // Walk up, level by level, refitting each ancestor once.
        while !dirty.is_empty() {
            stamp.next();
            let mut up = Vec::new();
            for n in dirty {
                let p = self.parent[n as usize];
                if p != NO_PARENT && stamp.mark(p) {
                    let pn = self.nodes[p as usize];
                    let (l, r) = (self.nodes[pn.a as usize], self.nodes[pn.b as usize]);
                    self.nodes[p as usize].min = l.min.min(r.min);
                    self.nodes[p as usize].max = l.max.max(r.max);
                    up.push(p);
                }
            }
            dirty = up;
        }
    }
}

/// Marks items as seen without clearing an array between passes.
struct Stamp {
    seen: Vec<u32>,
    id: u32,
}

impl Stamp {
    fn new(n: usize) -> Self {
        Self {
            seen: vec![0; n],
            id: 0,
        }
    }
    fn next(&mut self) {
        self.id = self.id.wrapping_add(1);
        if self.id == 0 {
            self.seen.fill(0);
            self.id = 1;
        }
    }
    /// Marks `i`; returns false if it was already marked in this pass.
    fn mark(&mut self, i: u32) -> bool {
        let i = i as usize;
        if i >= self.seen.len() {
            self.seen.resize(i + 1, 0);
        }
        if self.seen[i] == self.id {
            false
        } else {
            self.seen[i] = self.id;
            true
        }
    }
}

fn ray_box(o: Vec3, inv_d: Vec3, mn: Vec3, mx: Vec3, max_t: f32) -> bool {
    let t1 = (mn - o) * inv_d;
    let t2 = (mx - o) * inv_d;
    let tmin = t1.min(t2).max_element();
    let tmax = t1.max(t2).min_element();
    tmax >= tmin.max(0.0) && tmin <= max_t
}

fn sphere_box(c: Vec3, r2: f32, mn: Vec3, mx: Vec3) -> bool {
    let q = c.clamp(mn, mx);
    q.distance_squared(c) <= r2
}

/// Smooth brush falloff: 1 at the center, 0 at the rim.
fn falloff(x: f32) -> f32 {
    let x = x.clamp(0.0, 1.0);
    1.0 - x * x * (3.0 - 2.0 * x)
}

// ----------------------------------------------------------------------

pub struct SculptSession {
    pub object: u64,
    pub positions: Vec<Vec3>,
    normals: Vec<Vec3>,
    tri_normals: Vec<Vec3>,
    tris: Vec<[u32; 3]>,
    indices: Arc<Vec<u32>>,
    vt_off: Vec<u32>,
    vt: Vec<u32>,
    nb_off: Vec<u32>,
    nb: Vec<u32>,
    bvh: Bvh,
    vstamp: Stamp,
    tstamp: Stamp,
    nstamp: Stamp,
    face_count: usize,
    gpu: Option<Arc<MeshGpuData>>,
    /// Per-vertex mask, 0 (free) .. 1 (fully protected from brushes).
    mask: Vec<f32>,
    has_mask: bool,
}

/// Compressed adjacency lists: `off[i]..off[i+1]` indexes `list` for item i.
fn csr(n: usize, pairs: impl Iterator<Item = (u32, u32)> + Clone) -> (Vec<u32>, Vec<u32>) {
    let mut off = vec![0u32; n + 1];
    for (a, _) in pairs.clone() {
        off[a as usize + 1] += 1;
    }
    for i in 0..n {
        off[i + 1] += off[i];
    }
    let mut fill = off.clone();
    let mut list = vec![0u32; off[n] as usize];
    for (a, b) in pairs {
        let k = &mut fill[a as usize];
        list[*k as usize] = b;
        *k += 1;
    }
    (off, list)
}

impl SculptSession {
    pub fn new(object: u64, mesh: &Mesh) -> Self {
        let tris: Vec<[u32; 3]> = mesh.triangles().into_iter().map(|t| t.v).collect();
        let n = mesh.positions.len();
        let (vt_off, vt) = csr(
            n,
            tris.iter()
                .enumerate()
                .flat_map(|(ti, t)| t.iter().map(move |&v| (v, ti as u32))),
        );
        let edges = mesh.edges();
        let (nb_off, nb) = csr(n, edges.iter().flat_map(|&(a, b)| [(a, b), (b, a)]));
        let indices = Arc::new(tris.iter().flatten().copied().collect::<Vec<u32>>());
        let bvh = Bvh::build(&mesh.positions, &tris);
        let mut s = Self {
            object,
            positions: mesh.positions.clone(),
            normals: vec![Vec3::Z; n],
            tri_normals: vec![Vec3::Z; tris.len()],
            vstamp: Stamp::new(n),
            tstamp: Stamp::new(tris.len()),
            nstamp: Stamp::new(bvh.nodes.len()),
            tris,
            indices,
            vt_off,
            vt,
            nb_off,
            nb,
            bvh,
            face_count: mesh.faces.len(),
            gpu: None,
            mask: vec![0.0; n],
            has_mask: false,
        };
        s.recompute_all_normals();
        s
    }

    /// Whether `mesh` has the same topology this session was built for.
    pub fn matches(&self, mesh: &Mesh) -> bool {
        mesh.positions.len() == self.positions.len() && mesh.faces.len() == self.face_count
    }

    /// Takes over changed positions (after undo/redo) without rebuilding the topology.
    pub fn reload_positions(&mut self, mesh: &Mesh) {
        self.positions.copy_from_slice(&mesh.positions);
        self.recompute_all_normals();
        self.bvh.refit_all(&self.positions, &self.tris);
        self.gpu = None;
    }

    pub fn write_back(&self, mesh: &mut Mesh) {
        if mesh.positions.len() == self.positions.len() {
            mesh.positions.copy_from_slice(&self.positions);
        }
    }

    pub fn vertex_count(&self) -> usize {
        self.positions.len()
    }

    pub fn triangle_count(&self) -> usize {
        self.tris.len()
    }

    pub fn face_count(&self) -> usize {
        self.face_count
    }

    /// Geometry for the renderer; rebuilt only after the surface changed.
    pub fn gpu(&mut self) -> Arc<MeshGpuData> {
        if self.gpu.is_none() {
            self.gpu = Some(Arc::new(MeshGpuData::indexed(
                &self.positions,
                &self.normals,
                self.has_mask.then_some(self.mask.as_slice()),
                self.indices.clone(),
            )));
        }
        self.gpu.clone().unwrap()
    }

    fn tri_normal(&self, t: usize) -> Vec3 {
        let [a, b, c] = self.tris[t].map(|i| self.positions[i as usize]);
        (b - a).cross(c - a)
    }

    fn recompute_all_normals(&mut self) {
        for t in 0..self.tris.len() {
            self.tri_normals[t] = self.tri_normal(t);
        }
        for v in 0..self.positions.len() {
            self.normals[v] = self.vertex_normal(v);
        }
    }

    fn vertex_normal(&self, v: usize) -> Vec3 {
        let (a, b) = (self.vt_off[v] as usize, self.vt_off[v + 1] as usize);
        self.vt[a..b]
            .iter()
            .map(|&t| self.tri_normals[t as usize])
            .sum::<Vec3>()
            .try_normalize()
            .unwrap_or(Vec3::Z)
    }

    fn neighbors(&self, v: u32) -> &[u32] {
        &self.nb[self.nb_off[v as usize] as usize..self.nb_off[v as usize + 1] as usize]
    }

    /// Recomputes normals around moved vertices and refits the BVH.
    fn after_move(&mut self, moved: &[u32]) {
        if moved.is_empty() {
            return;
        }
        self.tstamp.next();
        let mut tris = Vec::new();
        for &v in moved {
            let (a, b) = (
                self.vt_off[v as usize] as usize,
                self.vt_off[v as usize + 1] as usize,
            );
            for k in a..b {
                let t = self.vt[k];
                if self.tstamp.mark(t) {
                    tris.push(t);
                }
            }
        }
        for &t in &tris {
            self.tri_normals[t as usize] = self.tri_normal(t as usize);
        }
        self.vstamp.next();
        for &t in &tris {
            for v in self.tris[t as usize] {
                if self.vstamp.mark(v) {
                    self.normals[v as usize] = self.vertex_normal(v as usize);
                }
            }
        }
        self.bvh
            .refit(&self.positions, &self.tris, &tris, &mut self.nstamp);
        self.gpu = None;
    }

    /// Closest hit along a ray (local space): (distance, point, surface normal).
    pub fn raycast(&self, origin: Vec3, dir: Vec3) -> Option<(f32, Vec3, Vec3)> {
        if self.tris.is_empty() {
            return None;
        }
        // Avoid 0 × ∞ = NaN in the slab test for rays parallel to an axis.
        let safe = |d: f32| {
            if d.abs() < 1e-12 {
                1e-12f32.copysign(d)
            } else {
                d
            }
        };
        let inv = Vec3::ONE / Vec3::new(safe(dir.x), safe(dir.y), safe(dir.z));
        let mut best: Option<(f32, usize)> = None;
        let mut stack = vec![0u32];
        while let Some(ni) = stack.pop() {
            let n = self.bvh.nodes[ni as usize];
            let max_t = best.map_or(f32::MAX, |b| b.0);
            if !ray_box(origin, inv, n.min, n.max, max_t) {
                continue;
            }
            if n.leaf {
                for &t in &self.bvh.order[n.a as usize..(n.a + n.b) as usize] {
                    let [a, b, c] = self.tris[t as usize].map(|i| self.positions[i as usize]);
                    if let Some(d) = ray_triangle(origin, dir, a, b, c) {
                        if best.is_none_or(|(bd, _)| d < bd) {
                            best = Some((d, t as usize));
                        }
                    }
                }
            } else {
                stack.push(n.a);
                stack.push(n.b);
            }
        }
        best.map(|(d, t)| {
            let n = self.tri_normals[t].try_normalize().unwrap_or(-dir);
            (d, origin + dir * d, n)
        })
    }

    /// Vertices within `radius` of `center`, with their brush weights.
    fn query(&mut self, center: Vec3, radius: f32, view_dir: Option<Vec3>) -> Vec<(u32, f32)> {
        let r2 = radius * radius;
        let mut out = Vec::new();
        self.vstamp.next();
        let mut stack = vec![0u32];
        while let Some(ni) = stack.pop() {
            let n = self.bvh.nodes[ni as usize];
            if !sphere_box(center, r2, n.min, n.max) {
                continue;
            }
            if n.leaf {
                for &t in &self.bvh.order[n.a as usize..(n.a + n.b) as usize] {
                    for v in self.tris[t as usize] {
                        if !self.vstamp.mark(v) {
                            continue;
                        }
                        let d2 = self.positions[v as usize].distance_squared(center);
                        if d2 >= r2 {
                            continue;
                        }
                        if let Some(vd) = view_dir {
                            // Skip the far side of thin parts (normals facing away from the eye).
                            if self.normals[v as usize].dot(vd) > 0.25 {
                                continue;
                            }
                        }
                        out.push((v, falloff(d2.sqrt() / radius)));
                        // (The mask is applied by the brushes, so the Mask brush can see it.)
                    }
                }
            } else {
                stack.push(n.a);
                stack.push(n.b);
            }
        }
        out
    }

    fn neighbor_average(&self, v: u32) -> Vec3 {
        let nb = self.neighbors(v);
        if nb.is_empty() {
            return self.positions[v as usize];
        }
        nb.iter().map(|&n| self.positions[n as usize]).sum::<Vec3>() / nb.len() as f32
    }

    /// Applies one dab of `brush`, mirrored according to `symmetry`.
    pub fn apply(&mut self, brush: Brush, dab: Dab, settings: &BrushSettings) {
        for m in mirrors(settings.symmetry) {
            let d = Dab {
                center: dab.center * m,
                view_dir: dab.view_dir * m,
                ..dab
            };
            self.apply_one(brush, d, settings);
        }
    }

    fn apply_one(&mut self, brush: Brush, dab: Dab, settings: &BrushSettings) {
        let view = settings.front_only.then_some(dab.view_dir);
        let mut verts = self.query(dab.center, dab.radius, view);
        if verts.is_empty() {
            return;
        }
        if brush == Brush::Mask {
            let amount = dab.strength.clamp(0.0, 1.0) * if dab.invert { -1.0 } else { 1.0 };
            for &(v, w) in &verts {
                let m = &mut self.mask[v as usize];
                *m = (*m + amount * w).clamp(0.0, 1.0);
            }
            self.has_mask = true;
            self.gpu = None;
            return;
        }
        self.apply_mask(&mut verts);
        let r = dab.radius;
        let s = dab.strength.clamp(0.0, 1.0);
        let sign = if dab.invert && brush.can_invert() {
            -1.0
        } else {
            1.0
        };

        // Area normal and center: the average surface under the brush.
        let (mut an, mut ac, mut wsum) = (Vec3::ZERO, Vec3::ZERO, 0.0);
        for &(v, w) in &verts {
            an += self.normals[v as usize] * w;
            ac += self.positions[v as usize] * w;
            wsum += w;
        }
        let an = an.try_normalize().unwrap_or(-dab.view_dir);
        let ac = if wsum > 0.0 { ac / wsum } else { dab.center };

        let mut new_pos: Vec<(u32, Vec3)> = Vec::with_capacity(verts.len());
        for &(v, w) in &verts {
            let p = self.positions[v as usize];
            let n = self.normals[v as usize];
            let q = match brush {
                Brush::Draw => p + an * (sign * s * r * 0.05 * w),
                Brush::Inflate => p + n * (sign * s * r * 0.04 * w),
                Brush::Clay => {
                    // A plane slightly above (or below) the surface; points under it rise to it.
                    let plane = ac + an * (sign * r * 0.12 * s);
                    let d = (plane - p).dot(an);
                    if d * sign > 0.0 {
                        p + an * (d * w * 0.5)
                    } else {
                        p
                    }
                }
                Brush::Flatten => {
                    let d = (ac - p).dot(an);
                    p + an * (d * w * s * 0.35 * sign)
                }
                Brush::Pinch => {
                    let mut t = dab.center - p;
                    t -= an * t.dot(an);
                    p + t * (sign * s * 0.2 * w)
                }
                Brush::Crease => {
                    let mut t = dab.center - p;
                    t -= an * t.dot(an);
                    p - an * (sign * s * r * 0.04 * w) + t * (s * 0.18 * w)
                }
                Brush::Smooth => {
                    let avg = self.neighbor_average(v);
                    p + (avg - p) * (s * w).min(1.0)
                }
                Brush::Grab | Brush::SnakeHook | Brush::Mask => p,
            };
            new_pos.push((v, q));
        }
        for &(v, q) in &new_pos {
            self.positions[v as usize] = q;
        }
        if settings.auto_smooth > 0.0 && brush != Brush::Smooth {
            let a = settings.auto_smooth.clamp(0.0, 1.0);
            let smoothed: Vec<(u32, Vec3)> = verts
                .iter()
                .map(|&(v, w)| {
                    let p = self.positions[v as usize];
                    (v, p + (self.neighbor_average(v) - p) * (a * w).min(1.0))
                })
                .collect();
            for (v, q) in smoothed {
                self.positions[v as usize] = q;
            }
        }
        let moved: Vec<u32> = verts.iter().map(|&(v, _)| v).collect();
        self.after_move(&moved);
    }

    /// Scales brush weights by how unmasked each vertex is.
    fn apply_mask(&self, verts: &mut [(u32, f32)]) {
        if self.has_mask {
            for (v, w) in verts.iter_mut() {
                *w *= 1.0 - self.mask[*v as usize];
            }
        }
    }

    pub fn has_mask(&self) -> bool {
        self.has_mask && self.mask.iter().any(|&m| m > 0.0)
    }

    pub fn clear_mask(&mut self) {
        self.mask.fill(0.0);
        self.has_mask = false;
        self.gpu = None;
    }

    pub fn invert_mask(&mut self) {
        for m in &mut self.mask {
            *m = 1.0 - *m;
        }
        self.has_mask = true;
        self.gpu = None;
    }

    /// Captures the region under the brush for a Grab stroke.
    pub fn grab_begin(&mut self, center: Vec3, radius: f32, settings: &BrushSettings) -> GrabState {
        let mut verts = Vec::new();
        for m in mirrors(settings.symmetry) {
            let mut found = self.query(center * m, radius, None);
            self.apply_mask(&mut found);
            for (v, w) in found {
                verts.push((v, w, self.positions[v as usize], m));
            }
        }
        GrabState { verts }
    }

    /// Snake Hook: moves the surface around `center` by `delta` (local space), in steps that
    /// follow the tip as it is pulled out.
    pub fn snake_hook(
        &mut self,
        center: Vec3,
        radius: f32,
        delta: Vec3,
        strength: f32,
        settings: &BrushSettings,
    ) {
        // Long moves in small steps, so the pulled part stays round instead of tearing.
        let steps = ((delta.length() / (radius * 0.2).max(1e-6)).ceil() as usize).clamp(1, 32);
        let step = delta / steps as f32;
        let mut c = center;
        let s = strength.clamp(0.0, 1.0);
        for _ in 0..steps {
            let mut moved = Vec::new();
            for m in mirrors(settings.symmetry) {
                let mut verts = self.query(c * m, radius, None);
                self.apply_mask(&mut verts);
                for (v, w) in verts {
                    self.positions[v as usize] += step * m * (w * s);
                    moved.push(v);
                }
            }
            if settings.auto_smooth > 0.0 {
                let a = settings.auto_smooth.clamp(0.0, 1.0) * 0.5;
                let smoothed: Vec<(u32, Vec3)> = moved
                    .iter()
                    .map(|&v| {
                        let p = self.positions[v as usize];
                        (v, p + (self.neighbor_average(v) - p) * a)
                    })
                    .collect();
                for (v, q) in smoothed {
                    self.positions[v as usize] = q;
                }
            }
            self.after_move(&moved);
            c += step * s;
        }
    }

    /// Moves the grabbed region by `delta` (local space) from where it started.
    pub fn grab_update(&mut self, grab: &GrabState, delta: Vec3, strength: f32) {
        // A vertex grabbed by more than one mirror takes the strongest pull.
        for &(v, _, start, _) in &grab.verts {
            self.positions[v as usize] = start;
        }
        let mut best: Vec<(u32, Vec3, f32)> = Vec::with_capacity(grab.verts.len());
        self.vstamp.next();
        for &(v, w, start, m) in &grab.verts {
            let target = start + delta * m * w * strength;
            if self.vstamp.mark(v) {
                best.push((v, target, w));
            } else if let Some(b) = best.iter_mut().find(|b| b.0 == v) {
                if w > b.2 {
                    *b = (v, target, w);
                }
            }
        }
        for &(v, q, _) in &best {
            self.positions[v as usize] = q;
        }
        let moved: Vec<u32> = best.iter().map(|b| b.0).collect();
        self.after_move(&moved);
    }
}

/// The sign vectors of all mirror copies enabled by `sym` (always includes the identity).
fn mirrors(sym: [bool; 3]) -> Vec<Vec3> {
    let mut out = vec![Vec3::ONE];
    for (axis, &on) in sym.iter().enumerate() {
        if on {
            let extra: Vec<Vec3> = out
                .iter()
                .map(|m| {
                    let mut m = *m;
                    m[axis] = -m[axis];
                    m
                })
                .collect();
            out.extend(extra);
        }
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn raycast_hits_sphere_front() {
        let mesh = Mesh::quad_sphere(1.0, 3);
        let s = SculptSession::new(1, &mesh);
        let (t, p, n) = s.raycast(Vec3::new(0.0, -5.0, 0.0), Vec3::Y).expect("hit");
        assert!((t - 4.0).abs() < 0.05, "t = {t}");
        assert!((p.y + 1.0).abs() < 0.05);
        assert!(n.y < -0.9);
    }

    #[test]
    fn draw_raises_and_bvh_follows() {
        let mesh = Mesh::quad_sphere(1.0, 4);
        let mut s = SculptSession::new(1, &mesh);
        let settings = BrushSettings {
            symmetry: [false; 3],
            ..Default::default()
        };
        let dab = Dab {
            center: Vec3::new(0.0, -1.0, 0.0),
            radius: 0.4,
            strength: 1.0,
            view_dir: Vec3::Y,
            invert: false,
        };
        for _ in 0..20 {
            s.apply(Brush::Draw, dab, &settings);
        }
        let (t, p, _) = s.raycast(Vec3::new(0.0, -5.0, 0.0), Vec3::Y).unwrap();
        assert!(p.y < -1.2, "surface should bulge out, got {p:?} at t {t}");
        // Away from the brush nothing moved.
        let far = s.raycast(Vec3::new(0.0, 5.0, 0.0), -Vec3::Y).unwrap();
        assert!((far.1.y - 1.0).abs() < 0.05);
    }

    #[test]
    fn symmetry_mirrors_dabs() {
        let mesh = Mesh::quad_sphere(1.0, 4);
        let mut s = SculptSession::new(1, &mesh);
        let settings = BrushSettings::default(); // X symmetry on
        let dab = Dab {
            center: Vec3::new(1.0, 0.0, 0.0),
            radius: 0.3,
            strength: 1.0,
            view_dir: -Vec3::X,
            invert: false,
        };
        for _ in 0..10 {
            s.apply(Brush::Draw, dab, &settings);
        }
        let right = s.raycast(Vec3::new(5.0, 0.0, 0.0), -Vec3::X).unwrap().1;
        let left = s.raycast(Vec3::new(-5.0, 0.0, 0.0), Vec3::X).unwrap().1;
        assert!(right.x > 1.1 && left.x < -1.1, "{right:?} {left:?}");
        assert!((right.x + left.x).abs() < 1e-3);
    }

    #[test]
    fn smooth_reduces_noise() {
        let mut mesh = Mesh::quad_sphere(1.0, 4);
        for (i, p) in mesh.positions.iter_mut().enumerate() {
            *p *= 1.0 + if i % 2 == 0 { 0.05 } else { -0.05 };
        }
        let mut s = SculptSession::new(1, &mesh);
        let settings = BrushSettings {
            symmetry: [false; 3],
            front_only: false,
            ..Default::default()
        };
        let spread = |s: &SculptSession| {
            let r: Vec<f32> = s.positions.iter().map(|p| p.length()).collect();
            let mean = r.iter().sum::<f32>() / r.len() as f32;
            r.iter().map(|x| (x - mean).abs()).sum::<f32>() / r.len() as f32
        };
        let before = spread(&s);
        let dab = Dab {
            center: Vec3::ZERO,
            radius: 3.0,
            strength: 1.0,
            view_dir: Vec3::Y,
            invert: false,
        };
        s.apply(Brush::Smooth, dab, &settings);
        assert!(spread(&s) < before * 0.6);
    }

    #[test]
    fn mask_protects_surface() {
        let mesh = Mesh::quad_sphere(1.0, 4);
        let mut s = SculptSession::new(1, &mesh);
        let settings = BrushSettings {
            symmetry: [false; 3],
            ..Default::default()
        };
        let dab = Dab {
            center: Vec3::new(0.0, -1.0, 0.0),
            radius: 0.5,
            strength: 1.0,
            view_dir: Vec3::Y,
            invert: false,
        };
        for _ in 0..10 {
            s.apply(Brush::Mask, dab, &settings);
        }
        assert!(s.has_mask());
        let before = s.positions.clone();
        let draw = Dab { radius: 0.3, ..dab };
        for _ in 0..10 {
            s.apply(Brush::Draw, draw, &settings);
        }
        assert_eq!(before, s.positions, "a fully masked area must not move");
        s.invert_mask();
        s.apply(Brush::Draw, draw, &settings);
        assert_ne!(before, s.positions, "after inverting, the area is free");
        s.clear_mask();
        assert!(!s.has_mask());
    }

    #[test]
    fn snake_hook_pulls_out_a_horn() {
        let mesh = Mesh::quad_sphere(1.0, 4);
        let mut s = SculptSession::new(1, &mesh);
        let settings = BrushSettings {
            symmetry: [false; 3],
            ..Default::default()
        };
        let mut c = Vec3::new(0.0, 0.0, 1.0);
        for _ in 0..10 {
            let d = Vec3::new(0.0, 0.0, 0.15);
            s.snake_hook(c, 0.35, d, 1.0, &settings);
            c += d;
        }
        let top = s.raycast(Vec3::new(0.0, 0.0, 9.0), -Vec3::Z).unwrap().1;
        assert!(top.z > 2.0, "the tip should be pulled far out: {top:?}");
        let side = s.raycast(Vec3::new(9.0, 0.0, 0.0), -Vec3::X).unwrap().1;
        assert!((side.x - 1.0).abs() < 0.05, "the rest stays put: {side:?}");
    }

    #[test]
    fn grab_moves_region() {
        let mesh = Mesh::quad_sphere(1.0, 4);
        let mut s = SculptSession::new(1, &mesh);
        let settings = BrushSettings {
            symmetry: [false; 3],
            ..Default::default()
        };
        let g = s.grab_begin(Vec3::new(0.0, 0.0, 1.0), 0.5, &settings);
        s.grab_update(&g, Vec3::new(0.0, 0.0, 1.0), 1.0);
        let top = s.raycast(Vec3::new(0.0, 0.0, 5.0), -Vec3::Z).unwrap().1;
        assert!(top.z > 1.8, "{top:?}");
        let mut out = Mesh::quad_sphere(1.0, 4);
        s.write_back(&mut out);
        assert_eq!(out.positions, s.positions);
    }
}

#[cfg(test)]
mod bench {
    use super::*;

    /// Rough cost of a dab on a dense mesh: `cargo test --release bench_dabs -- --ignored --nocapture`.
    #[test]
    #[ignore]
    fn bench_dabs() {
        for level in [6, 7] {
            let mesh = Mesh::quad_sphere(1.0, level);
            let t = std::time::Instant::now();
            let mut s = SculptSession::new(1, &mesh);
            let build = t.elapsed();
            let settings = BrushSettings::default();
            let t = std::time::Instant::now();
            let n = 500;
            for i in 0..n {
                let a = i as f32 * 0.01;
                let (o, d) = (Vec3::new(a.sin() * 0.5, -5.0, a.cos() * 0.5), Vec3::Y);
                let (_, hit, _) = s.raycast(o, d).unwrap();
                let dab = Dab {
                    center: hit,
                    radius: 0.15,
                    strength: 0.5,
                    view_dir: d,
                    invert: false,
                };
                s.apply(Brush::Draw, dab, &settings);
            }
            let per = t.elapsed() / n;
            let t = std::time::Instant::now();
            let _ = s.gpu();
            println!(
                "level {level}: {} verts, build {build:?}, {per:?} per raycast+dab (X mirror), gpu {:?}",
                s.vertex_count(),
                t.elapsed()
            );
        }
    }
}

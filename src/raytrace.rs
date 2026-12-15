//! "Render Image": a small progressive path tracer on the CPU, in the spirit of Blender's Cycles.
//!
//! It traces the scene's meshes (through a BVH) with the materials' color, roughness and
//! metallic values, lights from the light objects (with soft shadows from their size), light
//! bouncing between surfaces and a world (sky) color. Each call to [`RenderJob::step`] adds a
//! slice of samples, so the app stays responsive and the picture gets cleaner over time.

use crate::scene::{LightKind, ObjectKind, Scene};
use glam::{Mat4, Vec2, Vec3};
use std::sync::Arc;

#[derive(Clone, Debug, PartialEq)]
pub struct RenderSettings {
    pub width: u32,
    pub height: u32,
    pub samples: u32,
    pub bounces: u32,
    /// Color of the sky / background light (linear) and its strength.
    pub world: [f32; 3],
    pub world_strength: f32,
    /// Exposure in stops.
    pub exposure: f32,
    /// Show the background as transparent in the saved image.
    pub transparent: bool,
}

impl Default for RenderSettings {
    fn default() -> Self {
        Self {
            width: 960,
            height: 540,
            samples: 32,
            bounces: 3,
            world: [0.55, 0.65, 0.8],
            world_strength: 0.4,
            exposure: 0.0,
            transparent: false,
        }
    }
}

/// Where the picture is seen from.
#[derive(Clone, Copy, Debug)]
pub struct View {
    pub eye: Vec3,
    pub forward: Vec3,
    pub up: Vec3,
    /// Vertical field of view, radians.
    pub fov_y: f32,
    /// Orthographic: half height of the view in meters (0 = perspective).
    pub ortho_half: f32,
}

#[derive(Clone, Copy)]
struct Mat {
    albedo: Vec3,
    rough: f32,
    metal: f32,
    /// Index into `RenderJob::images`: the color comes from this image.
    tex: Option<u32>,
}

#[derive(Clone, Copy)]
struct Tri {
    v0: Vec3,
    e1: Vec3,
    e2: Vec3,
    n: [Vec3; 3],
    uv: [Vec2; 3],
    mat: u32,
}

#[derive(Clone, Copy)]
struct Light {
    kind: LightKind,
    pos: Vec3,
    /// Direction the light points to (sun, spot, area).
    dir: Vec3,
    /// Area light edges (half sizes).
    u: Vec3,
    v: Vec3,
    color: Vec3,
    radius: f32,
    cos_outer: f32,
    cos_inner: f32,
}

#[derive(Clone, Copy, Default)]
struct Node {
    lo: Vec3,
    hi: Vec3,
    /// Leaf: first triangle; inner: index of the left child (right = left + 1).
    start: u32,
    count: u32,
}

struct Bvh {
    nodes: Vec<Node>,
    tris: Vec<Tri>,
}

fn srgb_to_linear(c: f32) -> f32 {
    if c <= 0.04045 {
        c / 12.92
    } else {
        ((c + 0.055) / 1.055).powf(2.4)
    }
}

fn linear_to_srgb(c: f32) -> f32 {
    if c <= 0.003_130_8 {
        c * 12.92
    } else {
        1.055 * c.powf(1.0 / 2.4) - 0.055
    }
}

impl Bvh {
    fn build(mut tris: Vec<Tri>) -> Bvh {
        let mut nodes = vec![Node::default()];
        let bounds = |t: &[Tri]| {
            let mut lo = Vec3::splat(f32::MAX);
            let mut hi = Vec3::splat(f32::MIN);
            for t in t {
                for p in [t.v0, t.v0 + t.e1, t.v0 + t.e2] {
                    lo = lo.min(p);
                    hi = hi.max(p);
                }
            }
            (lo, hi)
        };
        let mut stack = vec![(0usize, 0usize, tris.len())];
        while let Some((ni, start, end)) = stack.pop() {
            let (lo, hi) = bounds(&tris[start..end]);
            nodes[ni].lo = lo;
            nodes[ni].hi = hi;
            let n = end - start;
            if n <= 4 {
                nodes[ni].start = start as u32;
                nodes[ni].count = n as u32;
                continue;
            }
            let centroid = |t: &Tri| t.v0 + (t.e1 + t.e2) / 3.0;
            let (mut clo, mut chi) = (Vec3::splat(f32::MAX), Vec3::splat(f32::MIN));
            for t in &tris[start..end] {
                clo = clo.min(centroid(t));
                chi = chi.max(centroid(t));
            }
            let ext = chi - clo;
            let axis = if ext.x >= ext.y && ext.x >= ext.z {
                0
            } else if ext.y >= ext.z {
                1
            } else {
                2
            };
            let mid = start + n / 2;
            tris[start..end].select_nth_unstable_by(n / 2, |a, b| {
                centroid(a)[axis].total_cmp(&centroid(b)[axis])
            });
            let left = nodes.len();
            nodes.push(Node::default());
            nodes.push(Node::default());
            nodes[ni].start = left as u32;
            nodes[ni].count = 0;
            stack.push((left, start, mid));
            stack.push((left + 1, mid, end));
        }
        Bvh { nodes, tris }
    }

    fn hit_box(n: &Node, o: Vec3, inv: Vec3, tmax: f32) -> Option<f32> {
        let t0 = (n.lo - o) * inv;
        let t1 = (n.hi - o) * inv;
        let tn = t0.min(t1).max_element().max(0.0);
        let tf = t0.max(t1).min_element().min(tmax);
        (tn <= tf).then_some(tn)
    }

    /// Nearest hit: (distance, triangle, barycentric u, v).
    fn trace(&self, o: Vec3, d: Vec3, tmax: f32, any: bool) -> Option<(f32, u32, f32, f32)> {
        if self.tris.is_empty() {
            return None;
        }
        let inv = Vec3::ONE / d;
        let mut best: Option<(f32, u32, f32, f32)> = None;
        let mut limit = tmax;
        let mut stack = [0u32; 64];
        let mut sp = 1;
        while sp > 0 {
            sp -= 1;
            let n = &self.nodes[stack[sp] as usize];
            if Self::hit_box(n, o, inv, limit).is_none() {
                continue;
            }
            if n.count > 0 {
                for i in n.start..n.start + n.count {
                    let t = &self.tris[i as usize];
                    let p = d.cross(t.e2);
                    let det = t.e1.dot(p);
                    if det.abs() < 1e-12 {
                        continue;
                    }
                    let id = 1.0 / det;
                    let s = o - t.v0;
                    let u = s.dot(p) * id;
                    if !(0.0..=1.0).contains(&u) {
                        continue;
                    }
                    let q = s.cross(t.e1);
                    let v = d.dot(q) * id;
                    if v < 0.0 || u + v > 1.0 {
                        continue;
                    }
                    let dist = t.e2.dot(q) * id;
                    if dist > 1e-4 && dist < limit {
                        limit = dist;
                        best = Some((dist, i, u, v));
                        if any {
                            return best;
                        }
                    }
                }
            } else if sp + 2 <= stack.len() {
                let (l, r) = (n.start, n.start + 1);
                let dl = Self::hit_box(&self.nodes[l as usize], o, inv, limit);
                let dr = Self::hit_box(&self.nodes[r as usize], o, inv, limit);
                // Visit the nearer child first.
                match (dl, dr) {
                    (Some(a), Some(b)) if a < b => {
                        stack[sp] = r;
                        stack[sp + 1] = l;
                        sp += 2;
                    }
                    (Some(_), Some(_)) => {
                        stack[sp] = l;
                        stack[sp + 1] = r;
                        sp += 2;
                    }
                    (Some(_), None) => {
                        stack[sp] = l;
                        sp += 1;
                    }
                    (None, Some(_)) => {
                        stack[sp] = r;
                        sp += 1;
                    }
                    (None, None) => {}
                }
            }
        }
        best
    }
}

struct Rng(u64);

impl Rng {
    fn new(seed: u64) -> Rng {
        Rng(seed.wrapping_mul(0x9E37_79B9_7F4A_7C15) ^ 0xD1B5_4A32_D192_ED03)
    }
    fn f(&mut self) -> f32 {
        self.0 ^= self.0 << 13;
        self.0 ^= self.0 >> 7;
        self.0 ^= self.0 << 17;
        (self.0 >> 40) as f32 / (1u64 << 24) as f32
    }
}

fn basis(n: Vec3) -> (Vec3, Vec3) {
    n.any_orthonormal_pair()
}

fn cosine_dir(n: Vec3, r: &mut Rng) -> Vec3 {
    let (a, b) = basis(n);
    let (u1, u2) = (r.f(), r.f());
    let rr = u1.sqrt();
    let phi = std::f32::consts::TAU * u2;
    (a * rr * phi.cos() + b * rr * phi.sin() + n * (1.0 - u1).max(0.0).sqrt()).normalize()
}

fn lum(c: Vec3) -> f32 {
    c.dot(Vec3::new(0.2126, 0.7152, 0.0722))
}

pub struct RenderJob {
    pub settings: RenderSettings,
    view: View,
    bvh: Bvh,
    mats: Vec<Mat>,
    images: Vec<Arc<crate::texture::Image>>,
    lights: Vec<Light>,
    accum: Vec<Vec3>,
    alpha: Vec<f32>,
    /// Finished passes over the whole image.
    pub pass: u32,
    /// Next pixel of the current pass.
    cursor: usize,
    pub had_lights: bool,
}

impl RenderJob {
    pub fn new(scene: &Scene, view: View, settings: RenderSettings) -> RenderJob {
        let mut tris = Vec::new();
        let mut mats = Vec::new();
        let mut images: Vec<Arc<crate::texture::Image>> = Vec::new();
        let mut lights = Vec::new();
        for o in &scene.objects {
            if !o.visible {
                continue;
            }
            let m = o.transform.matrix();
            match &o.kind {
                ObjectKind::Mesh => {
                    let mesh = scene.final_mesh(o);
                    let normals = if o.smooth {
                        Some(mesh.vertex_normals())
                    } else {
                        None
                    };
                    let nm = m.inverse().transpose();
                    let flip = m.determinant() < 0.0;
                    let c = o.material.color;
                    mats.push(Mat {
                        albedo: Vec3::new(
                            srgb_to_linear(c[0]),
                            srgb_to_linear(c[1]),
                            srgb_to_linear(c[2]),
                        ),
                        rough: o.material.roughness.clamp(0.02, 1.0),
                        metal: o.material.metallic.clamp(0.0, 1.0),
                        tex: scene.texture(o.material.texture).map(|t| {
                            images.push(t.image.clone());
                            images.len() as u32 - 1
                        }),
                    });
                    let textured = mats.last().is_some_and(|m| m.tex.is_some());
                    let mi = mats.len() as u32 - 1;
                    let corner_uv = mesh.corner_uvs();
                    for t in mesh.triangles() {
                        let mut idx = t.v;
                        if flip {
                            idx.swap(1, 2);
                        }
                        let p = idx.map(|i| m.transform_point3(mesh.positions[i as usize]));
                        let fn_ = (p[1] - p[0]).cross(p[2] - p[0]).normalize_or_zero();
                        if fn_ == Vec3::ZERO {
                            continue;
                        }
                        let n = match &normals {
                            Some(ns) => {
                                idx.map(|i| nm.transform_vector3(ns[i as usize]).normalize_or(fn_))
                            }
                            None => [fn_; 3],
                        };
                        let f = t.face as usize;
                        let uv = if textured {
                            idx.map(|i| {
                                let c = mesh.faces[f].iter().position(|&x| x == i).unwrap_or(0);
                                corner_uv(f, c)
                            })
                        } else {
                            [Vec2::ZERO; 3]
                        };
                        tris.push(Tri {
                            v0: p[0],
                            e1: p[1] - p[0],
                            e2: p[2] - p[0],
                            n,
                            uv,
                            mat: mi,
                        });
                    }
                }
                ObjectKind::Light(l) => {
                    let c = Vec3::from(l.color) * l.power.max(0.0);
                    let dir = m.transform_vector3(-Vec3::Z).normalize_or(-Vec3::Z);
                    let half = (l.spot_angle.clamp(1.0, 179.0) * 0.5).to_radians();
                    lights.push(Light {
                        kind: l.kind,
                        pos: m.transform_point3(Vec3::ZERO),
                        dir,
                        u: m.transform_vector3(Vec3::X * 0.5),
                        v: m.transform_vector3(Vec3::Y * 0.5),
                        color: c,
                        radius: l.radius.max(0.0),
                        cos_outer: half.cos(),
                        cos_inner: (half * (1.0 - l.spot_blend.clamp(0.0, 1.0))).cos(),
                    });
                }
                ObjectKind::Camera(_) | ObjectKind::Armature(_) => {}
            }
        }
        let had_lights = !lights.is_empty();
        if !had_lights {
            // Without lights, a soft sun so the picture is not just sky light.
            lights.push(Light {
                kind: LightKind::Sun,
                pos: Vec3::ZERO,
                dir: Vec3::new(-0.4, 0.3, -1.0).normalize(),
                u: Vec3::X,
                v: Vec3::Y,
                color: Vec3::splat(3.0),
                radius: 2.0,
                cos_outer: 0.0,
                cos_inner: 0.0,
            });
        }
        let n = (settings.width * settings.height) as usize;
        RenderJob {
            view,
            bvh: Bvh::build(tris),
            mats,
            images,
            lights,
            accum: vec![Vec3::ZERO; n],
            alpha: vec![0.0; n],
            pass: 0,
            cursor: 0,
            settings,
            had_lights,
        }
    }

    pub fn done(&self) -> bool {
        self.pass >= self.settings.samples
    }

    /// Progress 0..1.
    pub fn progress(&self) -> f32 {
        let n = self.accum.len().max(1) as f32;
        ((self.pass as f32 + self.cursor as f32 / n) / self.settings.samples.max(1) as f32).min(1.0)
    }

    /// Traces about `budget` samples (one camera ray each, with its bounces).
    pub fn step(&mut self, budget: usize) {
        let (w, h) = (self.settings.width as usize, self.settings.height as usize);
        let mut left = budget;
        while left > 0 && !self.done() {
            let i = self.cursor;
            let (x, y) = (i % w, i / w);
            let mut rng =
                Rng::new(((self.pass as u64) << 32) ^ (i as u64).wrapping_mul(2_654_435_761));
            let (o, d) = self.camera_ray(x as f32 + rng.f(), y as f32 + rng.f(), w, h);
            let (c, a) = self.radiance(o, d, &mut rng);
            self.accum[i] += c;
            self.alpha[i] += a;
            self.cursor += 1;
            if self.cursor >= w * h {
                self.cursor = 0;
                self.pass += 1;
            }
            left -= 1;
        }
    }

    fn camera_ray(&self, x: f32, y: f32, w: usize, h: usize) -> (Vec3, Vec3) {
        let v = &self.view;
        let right = v.forward.cross(v.up).normalize();
        let up = right.cross(v.forward);
        let aspect = w as f32 / h as f32;
        let sx = (x / w as f32) * 2.0 - 1.0;
        let sy = 1.0 - (y / h as f32) * 2.0;
        if v.ortho_half > 0.0 {
            let o = v.eye + right * sx * v.ortho_half * aspect + up * sy * v.ortho_half
                - v.forward * 1000.0;
            (o, v.forward)
        } else {
            let t = (v.fov_y * 0.5).tan();
            let d = (v.forward + right * sx * t * aspect + up * sy * t).normalize();
            (v.eye, d)
        }
    }

    fn world(&self, d: Vec3) -> Vec3 {
        let w = Vec3::from(self.settings.world) * self.settings.world_strength;
        // A gentle gradient: lighter toward the horizon, darker below.
        let k = 0.75 + 0.25 * d.z.clamp(-1.0, 1.0);
        w * k
    }

    /// Light arriving at `p` (normal `n`) from all lights, through `brdf`.
    fn direct(&self, p: Vec3, n: Vec3, wo: Vec3, m: &Mat, rng: &mut Rng) -> Vec3 {
        let mut sum = Vec3::ZERO;
        for l in &self.lights {
            let (wi, dist, li) = match l.kind {
                LightKind::Sun => {
                    // A cone of directions for soft shadows (radius = angle in degrees).
                    let spread = (l.radius.to_radians() * 0.5).tan();
                    let (a, b) = basis(-l.dir);
                    let r = rng.f().sqrt() * spread;
                    let phi = std::f32::consts::TAU * rng.f();
                    let wi = (-l.dir + a * r * phi.cos() + b * r * phi.sin()).normalize();
                    (wi, f32::MAX, l.color)
                }
                LightKind::Point | LightKind::Spot => {
                    let (a, b) = basis(Vec3::Z);
                    let off = (a * (rng.f() * 2.0 - 1.0)
                        + b * (rng.f() * 2.0 - 1.0)
                        + Vec3::Z * (rng.f() * 2.0 - 1.0))
                        * l.radius;
                    let to = l.pos + off - p;
                    let d2 = to.length_squared().max(1e-4);
                    let dist = d2.sqrt();
                    let wi = to / dist;
                    let mut li = l.color / (4.0 * std::f32::consts::PI * d2);
                    if l.kind == LightKind::Spot {
                        let c = (-wi).dot(l.dir);
                        let t = ((c - l.cos_outer) / (l.cos_inner - l.cos_outer).max(1e-4))
                            .clamp(0.0, 1.0);
                        li *= t * t * (3.0 - 2.0 * t);
                    }
                    (wi, dist, li)
                }
                LightKind::Area => {
                    let q = l.pos + l.u * (rng.f() * 2.0 - 1.0) + l.v * (rng.f() * 2.0 - 1.0);
                    let to = q - p;
                    let d2 = to.length_squared().max(1e-4);
                    let dist = d2.sqrt();
                    let wi = to / dist;
                    let cos_l = (-wi).dot(l.dir);
                    if cos_l <= 0.0 {
                        continue;
                    }
                    // Power spread over a one-sided Lambert emitter.
                    (wi, dist, l.color * cos_l / (std::f32::consts::PI * d2))
                }
            };
            let cos = n.dot(wi);
            if cos <= 0.0 || li == Vec3::ZERO {
                continue;
            }
            if self
                .bvh
                .trace(p + n * 1e-3, wi, dist - 2e-3, true)
                .is_some()
            {
                continue;
            }
            sum += li * brdf(m, n, wo, wi) * cos;
        }
        sum
    }

    /// Returns the color seen along a camera ray, and whether it hit something (alpha).
    fn radiance(&self, mut o: Vec3, mut d: Vec3, rng: &mut Rng) -> (Vec3, f32) {
        let mut out = Vec3::ZERO;
        let mut through = Vec3::ONE;
        let mut alpha = 0.0;
        for bounce in 0..=self.settings.bounces {
            let Some((t, ti, u, v)) = self.bvh.trace(o, d, f32::MAX, false) else {
                out += through * self.world(d);
                break;
            };
            if bounce == 0 {
                alpha = 1.0;
            }
            let tri = &self.bvh.tris[ti as usize];
            let mut m = self.mats[tri.mat as usize];
            if let Some(ti) = m.tex {
                let uv = tri.uv[0] * (1.0 - u - v) + tri.uv[1] * u + tri.uv[2] * v;
                m.albedo = self.images[ti as usize].sample_linear(uv);
            }
            let p = o + d * t;
            let geo = tri.e1.cross(tri.e2).normalize_or_zero();
            let mut n = (tri.n[0] * (1.0 - u - v) + tri.n[1] * u + tri.n[2] * v).normalize_or(geo);
            // Seen from behind: use the side facing the viewer.
            if geo.dot(d) > 0.0 {
                n = -n;
            }
            let wo = -d;
            out += through * self.direct(p, n, wo, &m, rng);
            if bounce == self.settings.bounces {
                break;
            }
            // Choose the next direction: glossy reflection or diffuse.
            let f0 = Vec3::splat(0.04).lerp(m.albedo, m.metal);
            let spec_w = lum(f0) + (1.0 - lum(f0)) * 0.25 * (1.0 - m.rough);
            let diff_w = (1.0 - m.metal) * lum(m.albedo);
            let p_spec = (spec_w / (spec_w + diff_w).max(1e-4)).clamp(0.05, 0.95);
            if rng.f() < p_spec {
                let r = (d - 2.0 * d.dot(n) * n).normalize();
                let lobe = m.rough * m.rough;
                let dir = (r + cosine_dir(r, rng) * lobe).normalize();
                if dir.dot(n) <= 0.0 {
                    break;
                }
                let fres = f0 + (Vec3::ONE - f0) * (1.0 - n.dot(wo).max(0.0)).powi(5);
                through *= fres / p_spec;
                d = dir;
            } else {
                d = cosine_dir(n, rng);
                through *= (1.0 - m.metal) * m.albedo / (1.0 - p_spec);
            }
            o = p + n * 1e-3;
            if bounce >= 2 {
                let keep = through.max_element().clamp(0.05, 0.95);
                if rng.f() > keep {
                    break;
                }
                through /= keep;
            }
        }
        // Clamp fireflies.
        let l = out.max_element();
        if l > 20.0 {
            out *= 20.0 / l;
        }
        (out, alpha)
    }

    /// The picture so far as sRGB bytes (RGBA).
    pub fn rgba(&self) -> Vec<u8> {
        let n = self.accum.len();
        let samples = |i: usize| self.pass as f32 + if i < self.cursor { 1.0 } else { 0.0 };
        let gain = 2f32.powf(self.settings.exposure);
        let mut out = Vec::with_capacity(n * 4);
        for i in 0..n {
            let s = samples(i).max(1.0);
            let c = self.accum[i] / s * gain;
            // Filmic-like tone curve (ACES fit).
            let tm =
                |x: f32| ((x * (2.51 * x + 0.03)) / (x * (2.43 * x + 0.59) + 0.14)).clamp(0.0, 1.0);
            for k in 0..3 {
                out.push((linear_to_srgb(tm(c[k])) * 255.0 + 0.5) as u8);
            }
            let a = if self.settings.transparent {
                (self.alpha[i] / s).clamp(0.0, 1.0)
            } else {
                1.0
            };
            out.push((a * 255.0 + 0.5) as u8);
        }
        out
    }
}

/// Diffuse plus a normalized glossy lobe (Blinn-Phong with Schlick Fresnel).
fn brdf(m: &Mat, n: Vec3, wo: Vec3, wi: Vec3) -> Vec3 {
    let h = (wo + wi).normalize_or_zero();
    let f0 = Vec3::splat(0.04).lerp(m.albedo, m.metal);
    let fres = f0 + (Vec3::ONE - f0) * (1.0 - wi.dot(h).max(0.0)).powi(5);
    let a = m.rough * m.rough;
    let e = (2.0 / (a * a).max(1e-4) - 2.0).clamp(1.0, 4000.0);
    let spec = fres * (e + 2.0) / (2.0 * std::f32::consts::PI) * n.dot(h).max(0.0).powf(e);
    let diff = (Vec3::ONE - fres) * (1.0 - m.metal) * m.albedo / std::f32::consts::PI;
    diff + spec
}

/// The render view of a camera object (looks along its local -Z, up is local +Y).
pub fn camera_view(model: Mat4, fov_deg: f32) -> View {
    View {
        eye: model.transform_point3(Vec3::ZERO),
        forward: model.transform_vector3(-Vec3::Z).normalize_or(Vec3::Y),
        up: model.transform_vector3(Vec3::Y).normalize_or(Vec3::Z),
        fov_y: fov_deg.clamp(1.0, 170.0).to_radians(),
        ortho_half: 0.0,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::mesh::Mesh;
    use crate::scene::{LightData, Transform};

    fn view() -> View {
        View {
            eye: Vec3::new(0.0, -8.0, 3.0),
            forward: Vec3::new(0.0, 8.0, -2.5).normalize(),
            up: Vec3::Z,
            fov_y: 40f32.to_radians(),
            ortho_half: 0.0,
        }
    }

    fn scene(light: bool) -> Scene {
        let mut s = Scene::starter();
        s.add("Floor", Mesh::plane(20.0, 1), Transform::default());
        if light {
            s.add_special(
                ObjectKind::Light(LightData {
                    kind: LightKind::Sun,
                    power: 3.0,
                    radius: 1.0,
                    ..Default::default()
                }),
                Transform {
                    location: Vec3::new(0.0, 0.0, 6.0),
                    rotation: glam::Quat::from_rotation_x(0.6),
                    ..Default::default()
                },
            );
        }
        s
    }

    #[test]
    fn renders_a_lit_cube_with_a_shadow() {
        let settings = RenderSettings {
            width: 48,
            height: 32,
            samples: 4,
            ..Default::default()
        };
        let mut job = RenderJob::new(&scene(true), view(), settings);
        assert!(job.had_lights);
        while !job.done() {
            job.step(1000);
        }
        let img = job.rgba();
        assert_eq!(img.len(), 48 * 32 * 4);
        let px = |x: usize, y: usize| {
            let i = (y * 48 + x) * 4;
            img[i] as u32 + img[i + 1] as u32 + img[i + 2] as u32
        };
        // The cube (center) is lit, the image has light and dark parts.
        assert!(px(24, 16) > 60, "cube {}", px(24, 16));
        let max = (0..48 * 32).map(|i| px(i % 48, i / 48)).max().unwrap();
        let min = (0..48 * 32).map(|i| px(i % 48, i / 48)).min().unwrap();
        assert!(max > min + 100, "{min}..{max}");
    }

    #[test]
    fn no_lights_uses_a_default_sun() {
        let settings = RenderSettings {
            width: 8,
            height: 8,
            samples: 1,
            ..Default::default()
        };
        let mut job = RenderJob::new(&scene(false), view(), settings);
        assert!(!job.had_lights);
        job.step(64);
        assert!(job.done());
        assert!(job.progress() >= 1.0);
    }
}

#[cfg(test)]
mod preview {
    use super::*;
    use crate::mesh::Mesh;
    use crate::scene::{LightData, Transform};

    /// Writes a sample render to the PNG named in RENDER_OUT (run with --ignored).
    #[test]
    #[ignore]
    fn write_preview() {
        let Ok(path) = std::env::var("RENDER_OUT") else {
            return;
        };
        let mut s = Scene::starter();
        s.objects[0].material.color = [0.8, 0.25, 0.2];
        let ball = s.add(
            "Ball",
            Mesh::uv_sphere(1.0, 48, 24),
            Transform {
                location: Vec3::new(2.6, 0.8, 1.0),
                ..Default::default()
            },
        );
        let b = s.get_mut(ball).unwrap();
        b.smooth = true;
        b.material.color = [0.9, 0.9, 0.92];
        b.material.metallic = 1.0;
        b.material.roughness = 0.15;
        s.add("Floor", Mesh::plane(30.0, 1), Transform::default());
        s.add_special(
            ObjectKind::Light(LightData {
                kind: LightKind::Area,
                power: 600.0,
                ..Default::default()
            }),
            Transform {
                location: Vec3::new(-2.0, -2.0, 5.0),
                rotation: glam::Quat::from_rotation_x(0.4),
                scale: Vec3::splat(2.0),
            },
        );
        let view = View {
            eye: Vec3::new(3.0, -9.0, 4.0),
            forward: (Vec3::new(1.0, 0.5, 0.8) - Vec3::new(3.0, -9.0, 4.0)).normalize(),
            up: Vec3::Z,
            fov_y: 35f32.to_radians(),
            ortho_half: 0.0,
        };
        let mut job = RenderJob::new(
            &s,
            view,
            RenderSettings {
                width: 480,
                height: 270,
                samples: 48,
                ..Default::default()
            },
        );
        while !job.done() {
            job.step(100_000);
        }
        let img = job.rgba();
        let file = std::fs::File::create(path).unwrap();
        let mut enc = png::Encoder::new(file, 480, 270);
        enc.set_color(png::ColorType::Rgba);
        enc.set_depth(png::BitDepth::Eight);
        enc.write_header().unwrap().write_image_data(&img).unwrap();
    }
}

//! The modifier stack: non-destructive operations that run on an object's mesh, in order,
//! every time it changes (Array, Bevel, Solidify, Displace, Screw, Simple Deform, …).

use crate::mesh::Mesh;
use glam::{Quat, Vec3};
use serde::{Deserialize, Serialize};
use std::collections::{HashMap, HashSet};

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub enum DeformMode {
    Twist,
    Bend,
    Taper,
    Stretch,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(tag = "type")]
pub enum Modifier {
    /// Mirrors across the chosen axes (through the object's origin).
    Mirror {
        axes: [bool; 3],
        merge: f32,
    },
    /// Copies in a row; `relative` measures the offset in object sizes.
    Array {
        count: u32,
        offset: Vec3,
        relative: bool,
        merge: bool,
    },
    /// Chamfers every edge sharper than `angle` degrees.
    Bevel {
        width: f32,
        angle: f32,
    },
    Solidify {
        thickness: f32,
    },
    Smooth {
        factor: f32,
        repeat: u32,
    },
    /// Pushes the surface in and out along its normals with a noise pattern.
    Displace {
        strength: f32,
        size: f32,
        seed: u32,
    },
    /// Turns open edges around the Z axis (with optional rise per turn).
    Screw {
        angle: f32,
        steps: u32,
        height: f32,
    },
    SimpleDeform {
        mode: DeformMode,
        amount: f32,
        axis: usize,
    },
    /// Pulls the shape toward a sphere.
    Cast {
        factor: f32,
    },
    /// Fewer vertices by joining the ones that lie close together.
    Decimate {
        ratio: f32,
    },
    Weld {
        distance: f32,
    },
    Triangulate,
    /// A frame of thin bars along every edge.
    Wireframe {
        thickness: f32,
    },
}

impl Modifier {
    pub const MENU: [&'static str; 13] = [
        "Mirror",
        "Array",
        "Bevel",
        "Solidify",
        "Smooth",
        "Displace",
        "Screw",
        "Simple Deform",
        "Cast",
        "Decimate",
        "Weld",
        "Triangulate",
        "Wireframe",
    ];

    /// A new modifier with useful defaults, by its menu name.
    pub fn new(name: &str) -> Option<Modifier> {
        Some(match name {
            "Mirror" => Modifier::Mirror {
                axes: [true, false, false],
                merge: 0.001,
            },
            "Array" => Modifier::Array {
                count: 3,
                offset: Vec3::X,
                relative: true,
                merge: false,
            },
            "Bevel" => Modifier::Bevel {
                width: 0.05,
                angle: 30.0,
            },
            "Solidify" => Modifier::Solidify { thickness: 0.1 },
            "Smooth" => Modifier::Smooth {
                factor: 0.5,
                repeat: 2,
            },
            "Displace" => Modifier::Displace {
                strength: 0.2,
                size: 0.5,
                seed: 1,
            },
            "Screw" => Modifier::Screw {
                angle: 360.0,
                steps: 16,
                height: 0.0,
            },
            "Simple Deform" => Modifier::SimpleDeform {
                mode: DeformMode::Twist,
                amount: 45.0,
                axis: 2,
            },
            "Cast" => Modifier::Cast { factor: 0.5 },
            "Decimate" => Modifier::Decimate { ratio: 0.5 },
            "Weld" => Modifier::Weld { distance: 0.001 },
            "Triangulate" => Modifier::Triangulate,
            "Wireframe" => Modifier::Wireframe { thickness: 0.02 },
            _ => return None,
        })
    }

    pub fn name(&self) -> &'static str {
        match self {
            Modifier::Mirror { .. } => "Mirror",
            Modifier::Array { .. } => "Array",
            Modifier::Bevel { .. } => "Bevel",
            Modifier::Solidify { .. } => "Solidify",
            Modifier::Smooth { .. } => "Smooth",
            Modifier::Displace { .. } => "Displace",
            Modifier::Screw { .. } => "Screw",
            Modifier::SimpleDeform { .. } => "Simple Deform",
            Modifier::Cast { .. } => "Cast",
            Modifier::Decimate { .. } => "Decimate",
            Modifier::Weld { .. } => "Weld",
            Modifier::Triangulate => "Triangulate",
            Modifier::Wireframe { .. } => "Wireframe",
        }
    }

    /// Runs the modifier. Results are capped so a slider cannot freeze the app.
    pub fn apply(&self, mesh: Mesh) -> Mesh {
        const MAX_VERTS: usize = 400_000;
        match self {
            Modifier::Mirror { axes, merge } => {
                let mut m = mesh;
                for (k, &on) in axes.iter().enumerate() {
                    if !on {
                        continue;
                    }
                    // Bring axis k to X, mirror across X, and put it back.
                    let swap = match k {
                        0 => glam::Mat4::IDENTITY,
                        1 => glam::Mat4::from_cols(
                            glam::Vec4::Y,
                            glam::Vec4::X,
                            glam::Vec4::Z,
                            glam::Vec4::W,
                        ),
                        _ => glam::Mat4::from_cols(
                            glam::Vec4::Z,
                            glam::Vec4::Y,
                            glam::Vec4::X,
                            glam::Vec4::W,
                        ),
                    };
                    m.transform(swap);
                    m = m.mirrored_x(*merge);
                    m.transform(swap);
                }
                m
            }
            Modifier::Array {
                count,
                offset,
                relative,
                merge,
            } => {
                let count = (*count).clamp(1, 1000) as usize;
                let count = count.min((MAX_VERTS / mesh.positions.len().max(1)).max(1));
                let step = if *relative {
                    let size = mesh.bounds().map_or(Vec3::ONE, |(a, b)| b - a);
                    *offset * size
                } else {
                    *offset
                };
                let mut out = Mesh::default();
                for k in 0..count {
                    let mut copy = mesh.clone();
                    let d = step * k as f32;
                    for p in &mut copy.positions {
                        *p += d;
                    }
                    out.append(&copy);
                }
                if *merge {
                    out.merge_by_distance(1e-4);
                }
                out
            }
            Modifier::Bevel { width, angle } => {
                let mut m = mesh;
                let edges = m.sharp_edges(*angle);
                m.bevel_edges(&edges, *width);
                m
            }
            Modifier::Solidify { thickness } => mesh.solidify(*thickness),
            Modifier::Smooth { factor, repeat } => {
                let mut m = mesh;
                let all: HashSet<u32> = (0..m.positions.len() as u32).collect();
                m.smooth_vertices(&all, *factor, (*repeat).min(100));
                m
            }
            Modifier::Displace {
                strength,
                size,
                seed,
            } => {
                let mut m = mesh;
                let normals = m.vertex_normals();
                let s = 1.0 / size.max(1e-3);
                let off = Vec3::new(*seed as f32 * 17.3, *seed as f32 * 5.1, *seed as f32 * 11.7);
                for (p, n) in m.positions.iter_mut().zip(normals) {
                    let v = fbm(*p * s + off) * 2.0 - 1.0;
                    *p += n * v * *strength;
                }
                m
            }
            Modifier::Screw {
                angle,
                steps,
                height,
            } => screw(&mesh, *angle, (*steps).clamp(1, 512), *height),
            Modifier::SimpleDeform { mode, amount, axis } => {
                simple_deform(mesh, *mode, *amount, (*axis).min(2))
            }
            Modifier::Cast { factor } => {
                let mut m = mesh;
                if let Some((a, b)) = m.bounds() {
                    let c = (a + b) * 0.5;
                    let r = m.positions.iter().map(|p| p.distance(c)).sum::<f32>()
                        / m.positions.len().max(1) as f32;
                    for p in &mut m.positions {
                        let target = c + (*p - c).normalize_or_zero() * r;
                        *p = p.lerp(target, *factor);
                    }
                }
                m
            }
            Modifier::Decimate { ratio } => decimate(mesh, *ratio),
            Modifier::Weld { distance } => {
                let mut m = mesh;
                m.merge_by_distance(distance.max(0.0));
                m
            }
            Modifier::Triangulate => {
                let mut m = mesh;
                let all: HashSet<u32> = (0..m.positions.len() as u32).collect();
                m.triangulate(&all);
                m
            }
            Modifier::Wireframe { thickness } => wireframe(&mesh, *thickness, MAX_VERTS),
        }
    }
}

/// A modifier in an object's stack; switched off ones are skipped.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Slot {
    pub on: bool,
    pub m: Modifier,
}

// ----------------------------------------------------------------------

fn hash3(x: i32, y: i32, z: i32) -> f32 {
    let mut h = (x as u32).wrapping_mul(0x8da6_b343)
        ^ (y as u32).wrapping_mul(0xd816_3841)
        ^ (z as u32).wrapping_mul(0xcb1a_b31f);
    h ^= h >> 13;
    h = h.wrapping_mul(0x5bd1_e995);
    h ^= h >> 15;
    (h & 0xffff) as f32 / 65535.0
}

/// Smooth value noise in 0..1.
fn noise(p: Vec3) -> f32 {
    let i = p.floor();
    let f = p - i;
    let u = f * f * (Vec3::splat(3.0) - 2.0 * f);
    let (x, y, z) = (i.x as i32, i.y as i32, i.z as i32);
    let mut acc = 0.0;
    for dz in 0..2 {
        for dy in 0..2 {
            for dx in 0..2 {
                let w = (if dx == 1 { u.x } else { 1.0 - u.x })
                    * (if dy == 1 { u.y } else { 1.0 - u.y })
                    * (if dz == 1 { u.z } else { 1.0 - u.z });
                acc += w * hash3(x + dx, y + dy, z + dz);
            }
        }
    }
    acc
}

fn fbm(p: Vec3) -> f32 {
    noise(p) * 0.6 + noise(p * 2.03) * 0.28 + noise(p * 4.1) * 0.12
}

fn screw(mesh: &Mesh, angle: f32, steps: u32, height: f32) -> Mesh {
    let ef = mesh.edge_faces();
    let open: Vec<(u32, u32)> = {
        let mut set: Vec<(u32, u32)> = mesh
            .edges()
            .into_iter()
            .filter(|e| ef.get(e).is_none_or(|f| f.len() < 2))
            .collect();
        // Keep the direction the edge has in its face, so the new faces point outwards.
        for e in &mut set {
            if let Some(f) = ef.get(e).and_then(|f| f.first()) {
                let face = &mesh.faces[*f];
                let i = face.iter().position(|&v| v == e.0).unwrap();
                if face[(i + 1) % face.len()] != e.1 {
                    *e = (e.1, e.0);
                }
            }
        }
        set
    };
    if open.is_empty() {
        // A closed shape has no profile to turn; leave it as it is.
        return mesh.clone();
    }
    let full = (angle.abs() - 360.0).abs() < 1e-3 && height == 0.0;
    let rings = if full { steps } else { steps + 1 };
    let n = mesh.positions.len() as u32;
    let mut out = Mesh::default();
    for r in 0..rings {
        let t = r as f32 / steps as f32;
        let q = Quat::from_rotation_z((angle * t).to_radians());
        let lift = Vec3::Z * height * t;
        out.positions
            .extend(mesh.positions.iter().map(|&p| q * p + lift));
    }
    for r in 0..steps {
        let a = r * n;
        let b = ((r + 1) % rings) * n;
        for &(x, y) in &open {
            out.faces.push(vec![a + y, a + x, b + x, b + y]);
        }
    }
    if !full && !mesh.faces.is_empty() {
        for f in &mesh.faces {
            let mut start = f.clone();
            start.reverse();
            out.faces.push(start);
            out.faces
                .push(f.iter().map(|&i| i + (rings - 1) * n).collect());
        }
    }
    out.remove_unused_vertices();
    if full {
        out.merge_by_distance(1e-5);
    }
    out
}

fn simple_deform(mut m: Mesh, mode: DeformMode, amount: f32, axis: usize) -> Mesh {
    let Some((lo, hi)) = m.bounds() else {
        return m;
    };
    let (a1, a2) = ((axis + 1) % 3, (axis + 2) % 3);
    let len = (hi[axis] - lo[axis]).max(1e-6);
    for p in &mut m.positions {
        let s = p[axis];
        let t = (s - lo[axis]) / len;
        match mode {
            DeformMode::Twist => {
                let ang = amount.to_radians() * (t - 0.5);
                let (sn, cs) = ang.sin_cos();
                let (x, y) = (p[a1], p[a2]);
                p[a1] = x * cs - y * sn;
                p[a2] = x * sn + y * cs;
            }
            DeformMode::Taper => {
                let k = 1.0 + (amount / 100.0) * (t - 0.5) * 2.0;
                p[a1] *= k;
                p[a2] *= k;
            }
            DeformMode::Stretch => {
                let k = 1.0 + amount / 100.0;
                let center = (lo[axis] + hi[axis]) * 0.5;
                p[axis] = center + (s - center) * k;
                let side = 1.0 / k.max(0.05).sqrt();
                p[a1] *= side;
                p[a2] *= side;
            }
            DeformMode::Bend => {
                let total = amount.to_radians();
                if total.abs() < 1e-4 {
                    continue;
                }
                let r = len / total;
                let center = (lo[axis] + hi[axis]) * 0.5;
                let theta = (s - center) / r;
                let d = p[a1];
                p[axis] = center + (r - d) * theta.sin();
                p[a1] = r - (r - d) * theta.cos();
            }
        }
    }
    m
}

fn decimate(mesh: Mesh, ratio: f32) -> Mesh {
    let ratio = ratio.clamp(0.01, 1.0);
    if ratio >= 0.999 || mesh.positions.len() < 8 {
        return mesh;
    }
    let Some((lo, hi)) = mesh.bounds() else {
        return mesh;
    };
    let target = ((mesh.positions.len() as f32) * ratio).max(4.0) as usize;
    let diag = (hi - lo).length().max(1e-6);
    let cluster = |cell: f32| -> Mesh {
        let mut sums: HashMap<(i64, i64, i64), (Vec3, u32, u32)> = HashMap::new();
        let mut map = Vec::with_capacity(mesh.positions.len());
        for &p in &mesh.positions {
            let c = ((p - lo) / cell).floor();
            let k = (c.x as i64, c.y as i64, c.z as i64);
            let next = sums.len() as u32;
            let e = sums.entry(k).or_insert((Vec3::ZERO, 0, next));
            e.0 += p;
            e.1 += 1;
            map.push(e.2);
        }
        let mut positions = vec![Vec3::ZERO; sums.len()];
        for (sum, n, id) in sums.values() {
            positions[*id as usize] = *sum / *n as f32;
        }
        let mut out = Mesh {
            positions,
            faces: mesh
                .faces
                .iter()
                .map(|f| f.iter().map(|&i| map[i as usize]).collect())
                .collect(),
            ..Default::default()
        };
        out.clean_faces();
        let mut seen = HashSet::new();
        out.faces.retain(|f| {
            let mut k = f.clone();
            k.sort_unstable();
            seen.insert(k)
        });
        out.remove_unused_vertices();
        out
    };
    // Find the cell size that leaves about `target` vertices.
    let (mut a, mut b) = (diag * 1e-4, diag);
    let mut best = mesh.clone();
    for _ in 0..14 {
        let mid = (a * b).sqrt();
        let m = cluster(mid);
        if m.positions.len() > target || m.faces.len() < 4 {
            a = mid;
        } else {
            b = mid;
            best = m;
        }
    }
    best
}

fn wireframe(mesh: &Mesh, thickness: f32, max_verts: usize) -> Mesh {
    let mut out = Mesh::default();
    let t = thickness.max(1e-4) * 0.5;
    for (a, b) in mesh.edges() {
        if out.positions.len() + 8 > max_verts {
            break;
        }
        let (pa, pb) = (mesh.positions[a as usize], mesh.positions[b as usize]);
        let dir = (pb - pa).normalize_or_zero();
        if dir == Vec3::ZERO {
            continue;
        }
        let (u, v) = dir.any_orthonormal_pair();
        let (pa, pb) = (pa - dir * t, pb + dir * t);
        let base = out.positions.len() as u32;
        for p in [pa, pb] {
            for (su, sv) in [(1.0, 1.0), (-1.0, 1.0), (-1.0, -1.0), (1.0, -1.0)] {
                out.positions.push(p + u * su * t + v * sv * t);
            }
        }
        for k in 0..4u32 {
            let k1 = (k + 1) % 4;
            out.faces
                .push(vec![base + k, base + k1, base + 4 + k1, base + 4 + k]);
        }
        out.faces.push(vec![base + 3, base + 2, base + 1, base]);
        out.faces.push(vec![base + 4, base + 5, base + 6, base + 7]);
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn every_modifier_runs_on_a_cube() {
        for name in Modifier::MENU {
            let m = Modifier::new(name).unwrap();
            let out = m.apply(Mesh::cube(2.0));
            assert!(!out.faces.is_empty(), "{name} gave an empty mesh");
            assert!(
                out.faces
                    .iter()
                    .all(|f| f.iter().all(|&i| (i as usize) < out.positions.len())),
                "{name} has bad indices"
            );
            assert_eq!(m.name(), name);
        }
    }

    #[test]
    fn array_and_screw_sizes() {
        let a = Modifier::new("Array").unwrap().apply(Mesh::cube(2.0));
        assert_eq!(a.positions.len(), 24);
        let (lo, hi) = a.bounds().unwrap();
        assert!((hi.x - lo.x - 6.0).abs() < 1e-4);
        // A plane turned around Z: a ring made of open edges.
        let mut plane = Mesh::plane(1.0, 1);
        plane.transform(
            glam::Mat4::from_translation(Vec3::X * 2.0) * glam::Mat4::from_rotation_x(1.5708),
        );
        let s = Modifier::new("Screw").unwrap().apply(plane);
        // The four border edges of the square, turned in 16 steps: a closed square ring.
        assert_eq!(s.faces.len(), 4 * 16);
        assert!(s.edge_faces().values().all(|f| f.len() == 2));
    }

    #[test]
    fn mirror_on_y_doubles_a_shifted_cube() {
        let mut c = Mesh::cube(2.0);
        c.transform(glam::Mat4::from_translation(Vec3::Y * 2.0));
        let m = Modifier::Mirror {
            axes: [false, true, false],
            merge: 0.001,
        }
        .apply(c);
        assert_eq!(m.positions.len(), 16);
        let (lo, hi) = m.bounds().unwrap();
        assert!((lo.y + 3.0).abs() < 1e-4 && (hi.y - 3.0).abs() < 1e-4);
        let mut n = m.clone();
        n.recalculate_normals();
        assert_eq!(n.faces, m.faces, "faces keep pointing outwards");
    }

    #[test]
    fn decimate_reduces() {
        let ball = Mesh::uv_sphere(1.0, 32, 16);
        let n = ball.positions.len();
        let d = Modifier::Decimate { ratio: 0.3 }.apply(ball);
        assert!(d.positions.len() < n / 2, "{} of {n}", d.positions.len());
        assert!(d.positions.len() > n / 10);
    }
}

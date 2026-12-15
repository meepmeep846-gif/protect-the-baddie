//! Boolean operations (union, difference, intersection) on closed meshes, using a BSP tree
//! in the style of csg.js. The trees are kept in flat arrays and walked without recursion, so
//! large meshes cannot overflow the stack.

use crate::mesh::Mesh;
use glam::{DVec3, Mat4};
use std::collections::HashMap;

const EPS: f64 = 1e-5;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum BoolOp {
    Union,
    Difference,
    Intersect,
}

impl BoolOp {
    pub fn label(self) -> &'static str {
        match self {
            BoolOp::Union => "Union",
            BoolOp::Difference => "Difference",
            BoolOp::Intersect => "Intersect",
        }
    }
}

#[derive(Clone, Copy, Debug)]
struct Plane {
    n: DVec3,
    w: f64,
}

impl Plane {
    fn from_points(a: DVec3, b: DVec3, c: DVec3) -> Option<Plane> {
        let n = (b - a).cross(c - a);
        let len = n.length();
        if len < 1e-12 {
            return None;
        }
        let n = n / len;
        Some(Plane { n, w: n.dot(a) })
    }

    fn flip(&mut self) {
        self.n = -self.n;
        self.w = -self.w;
    }
}

#[derive(Clone, Debug)]
struct Poly {
    v: Vec<DVec3>,
    plane: Plane,
}

impl Poly {
    fn flip(&mut self) {
        self.v.reverse();
        self.plane.flip();
    }
}

const COPLANAR: u8 = 0;
const FRONT: u8 = 1;
const BACK: u8 = 2;

/// Splits `p` by `plane` into the four lists, like csg.js's `splitPolygon`.
fn split(
    plane: &Plane,
    p: Poly,
    cop_front: &mut Vec<Poly>,
    cop_back: &mut Vec<Poly>,
    front: &mut Vec<Poly>,
    back: &mut Vec<Poly>,
) {
    let mut kind = 0u8;
    let types: Vec<u8> =
        p.v.iter()
            .map(|&v| {
                let t = plane.n.dot(v) - plane.w;
                let ty = if t < -EPS {
                    BACK
                } else if t > EPS {
                    FRONT
                } else {
                    COPLANAR
                };
                kind |= ty;
                ty
            })
            .collect();
    match kind {
        COPLANAR => {
            if plane.n.dot(p.plane.n) > 0.0 {
                cop_front.push(p)
            } else {
                cop_back.push(p)
            }
        }
        FRONT => front.push(p),
        BACK => back.push(p),
        _ => {
            let mut f = Vec::new();
            let mut b = Vec::new();
            let n = p.v.len();
            for i in 0..n {
                let j = (i + 1) % n;
                let (ti, tj) = (types[i], types[j]);
                let (vi, vj) = (p.v[i], p.v[j]);
                if ti != BACK {
                    f.push(vi);
                }
                if ti != FRONT {
                    b.push(vi);
                }
                if (ti | tj) == (FRONT | BACK) {
                    let t = (plane.w - plane.n.dot(vi)) / plane.n.dot(vj - vi);
                    let v = vi.lerp(vj, t);
                    f.push(v);
                    b.push(v);
                }
            }
            if f.len() >= 3 {
                front.push(Poly {
                    v: f,
                    plane: p.plane,
                });
            }
            if b.len() >= 3 {
                back.push(Poly {
                    v: b,
                    plane: p.plane,
                });
            }
        }
    }
}

#[derive(Default, Clone)]
struct Node {
    plane: Option<Plane>,
    front: Option<usize>,
    back: Option<usize>,
    polys: Vec<Poly>,
}

#[derive(Default, Clone)]
struct Bsp {
    nodes: Vec<Node>,
}

impl Bsp {
    fn new(polys: Vec<Poly>) -> Bsp {
        let mut t = Bsp {
            nodes: vec![Node::default()],
        };
        t.build(polys);
        t
    }

    fn build(&mut self, polys: Vec<Poly>) {
        let mut stack = vec![(0usize, polys)];
        while let Some((idx, polys)) = stack.pop() {
            if polys.is_empty() {
                continue;
            }
            let plane = *self.nodes[idx].plane.get_or_insert(polys[0].plane);
            let (mut cf, mut cb, mut f, mut b) = (Vec::new(), Vec::new(), Vec::new(), Vec::new());
            for p in polys {
                split(&plane, p, &mut cf, &mut cb, &mut f, &mut b);
            }
            self.nodes[idx].polys.extend(cf);
            self.nodes[idx].polys.extend(cb);
            if !f.is_empty() {
                let child = match self.nodes[idx].front {
                    Some(c) => c,
                    None => {
                        self.nodes.push(Node::default());
                        let c = self.nodes.len() - 1;
                        self.nodes[idx].front = Some(c);
                        c
                    }
                };
                stack.push((child, f));
            }
            if !b.is_empty() {
                let child = match self.nodes[idx].back {
                    Some(c) => c,
                    None => {
                        self.nodes.push(Node::default());
                        let c = self.nodes.len() - 1;
                        self.nodes[idx].back = Some(c);
                        c
                    }
                };
                stack.push((child, b));
            }
        }
    }

    fn invert(&mut self) {
        for n in &mut self.nodes {
            for p in &mut n.polys {
                p.flip();
            }
            if let Some(pl) = &mut n.plane {
                pl.flip();
            }
            std::mem::swap(&mut n.front, &mut n.back);
        }
    }

    /// Removes the parts of `polys` that are inside this solid.
    fn clip_polys(&self, polys: Vec<Poly>) -> Vec<Poly> {
        let mut out = Vec::new();
        let mut stack = vec![(0usize, polys)];
        while let Some((idx, polys)) = stack.pop() {
            let node = &self.nodes[idx];
            let Some(plane) = node.plane else {
                out.extend(polys);
                continue;
            };
            let (mut cf, mut cb, mut f, mut b) = (Vec::new(), Vec::new(), Vec::new(), Vec::new());
            for p in polys {
                split(&plane, p, &mut cf, &mut cb, &mut f, &mut b);
            }
            f.extend(cf);
            b.extend(cb);
            match node.front {
                Some(c) => stack.push((c, f)),
                None => out.extend(f),
            }
            if let Some(c) = node.back {
                stack.push((c, b));
            }
        }
        out
    }

    fn clip_to(&mut self, other: &Bsp) {
        for i in 0..self.nodes.len() {
            let polys = std::mem::take(&mut self.nodes[i].polys);
            self.nodes[i].polys = other.clip_polys(polys);
        }
    }

    fn all_polys(&self) -> Vec<Poly> {
        self.nodes
            .iter()
            .flat_map(|n| n.polys.iter().cloned())
            .collect()
    }
}

fn to_polys(mesh: &Mesh, m: Mat4) -> Vec<Poly> {
    let pos: Vec<DVec3> = mesh
        .positions
        .iter()
        .map(|&p| m.transform_point3(p).as_dvec3())
        .collect();
    let flip = m.determinant() < 0.0;
    let mut out = Vec::new();
    for t in mesh.triangles() {
        let mut v: Vec<DVec3> = t.v.iter().map(|&i| pos[i as usize]).collect();
        if flip {
            v.reverse();
        }
        if let Some(plane) = Plane::from_points(v[0], v[1], v[2]) {
            out.push(Poly { v, plane });
        }
    }
    out
}

/// Combines meshes `a` and `b`, each with its own object matrix. The result is in the space of
/// `a` (so it can stay on `a`'s object).
pub fn boolean(a: &Mesh, ma: Mat4, b: &Mesh, mb: Mat4, op: BoolOp) -> Mesh {
    let mut ta = Bsp::new(to_polys(a, ma));
    let mut tb = Bsp::new(to_polys(b, mb));
    match op {
        BoolOp::Union => {
            ta.clip_to(&tb);
            tb.clip_to(&ta);
            tb.invert();
            tb.clip_to(&ta);
            tb.invert();
            ta.build(tb.all_polys());
        }
        BoolOp::Difference => {
            ta.invert();
            ta.clip_to(&tb);
            tb.clip_to(&ta);
            tb.invert();
            tb.clip_to(&ta);
            tb.invert();
            ta.build(tb.all_polys());
            ta.invert();
        }
        BoolOp::Intersect => {
            ta.invert();
            tb.clip_to(&ta);
            tb.invert();
            ta.clip_to(&tb);
            tb.clip_to(&ta);
            ta.build(tb.all_polys());
            ta.invert();
        }
    }
    let back = ma.inverse();
    let mut out = Mesh::default();
    let mut index: HashMap<(i64, i64, i64), u32> = HashMap::new();
    let q = |x: f64| (x * 1e5).round() as i64;
    for p in ta.all_polys() {
        let face: Vec<u32> =
            p.v.iter()
                .map(|&v| {
                    *index.entry((q(v.x), q(v.y), q(v.z))).or_insert_with(|| {
                        out.positions.push(back.transform_point3(v.as_vec3()));
                        out.positions.len() as u32 - 1
                    })
                })
                .collect();
        out.faces.push(face);
    }
    if back.determinant() < 0.0 {
        for f in &mut out.faces {
            f.reverse();
        }
    }
    out.clean_faces();
    out.remove_unused_vertices();
    out
}

/// Total volume of a closed mesh (for tests and sanity checks).
#[cfg(test)]
pub fn volume(m: &Mesh) -> f32 {
    m.triangles()
        .iter()
        .map(|t| {
            let [a, b, c] = t.v.map(|i| m.positions[i as usize]);
            a.dot(b.cross(c)) / 6.0
        })
        .sum()
}

#[cfg(test)]
mod tests {
    use super::*;
    use glam::Vec3;

    #[test]
    fn cube_booleans_have_the_right_volume() {
        let a = Mesh::cube(2.0);
        let b = Mesh::cube(2.0);
        let mb = Mat4::from_translation(Vec3::new(1.0, 0.0, 0.0));
        let u = boolean(&a, Mat4::IDENTITY, &b, mb, BoolOp::Union);
        let d = boolean(&a, Mat4::IDENTITY, &b, mb, BoolOp::Difference);
        let i = boolean(&a, Mat4::IDENTITY, &b, mb, BoolOp::Intersect);
        assert!((volume(&u) - 12.0).abs() < 1e-3, "union {}", volume(&u));
        assert!((volume(&d) - 4.0).abs() < 1e-3, "difference {}", volume(&d));
        assert!((volume(&i) - 4.0).abs() < 1e-3, "intersect {}", volume(&i));
    }

    #[test]
    fn sphere_hole_in_cube_keeps_object_space() {
        let a = Mesh::cube(2.0);
        let b = Mesh::uv_sphere(0.8, 16, 8);
        let ma = Mat4::from_translation(Vec3::new(5.0, 0.0, 0.0));
        let mb = Mat4::from_translation(Vec3::new(5.0, 0.0, 1.0));
        let d = boolean(&a, ma, &b, mb, BoolOp::Difference);
        let (lo, hi) = d.bounds().unwrap();
        assert!((lo - Vec3::splat(-1.0)).length() < 1e-4);
        assert!((hi - Vec3::splat(1.0)).length() < 1e-4);
        assert!(volume(&d) < 8.0 && volume(&d) > 6.5);
    }
}

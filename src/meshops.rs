//! More Edit Mode operations: bevel, loop cut, edge loops and rings, bridge and bisect.
//!
//! Like the rest of the mesh code, selections are sets of vertex indices; an edge counts as
//! selected when both of its ends are.

use crate::mesh::Mesh;
use glam::Vec3;
use std::collections::{HashMap, HashSet};

fn key(a: u32, b: u32) -> (u32, u32) {
    if a < b {
        (a, b)
    } else {
        (b, a)
    }
}

/// Removes unused vertices and maps a selection through the index change.
fn compact_with(m: &mut Mesh, sel: HashSet<u32>) -> HashSet<u32> {
    m.clean_faces();
    let remap = m.remove_unused_vertices();
    sel.into_iter()
        .filter_map(|i| remap.get(i as usize).copied().flatten())
        .collect()
}

impl Mesh {
    /// The faces around each undirected edge.
    pub fn edge_faces(&self) -> HashMap<(u32, u32), Vec<usize>> {
        let mut map: HashMap<(u32, u32), Vec<usize>> = HashMap::new();
        for (fi, f) in self.faces.iter().enumerate() {
            for i in 0..f.len() {
                map.entry(key(f[i], f[(i + 1) % f.len()]))
                    .or_default()
                    .push(fi);
            }
        }
        map
    }

    /// Edges whose two ends are both selected.
    pub fn selected_edges(&self, sel: &HashSet<u32>) -> HashSet<(u32, u32)> {
        let mut out = HashSet::new();
        for f in &self.faces {
            for i in 0..f.len() {
                let (a, b) = (f[i], f[(i + 1) % f.len()]);
                if sel.contains(&a) && sel.contains(&b) {
                    out.insert(key(a, b));
                }
            }
        }
        out
    }

    /// Edges where the surface bends by more than `angle_deg` (used by the Bevel modifier).
    pub fn sharp_edges(&self, angle_deg: f32) -> HashSet<(u32, u32)> {
        let limit = angle_deg.to_radians().cos();
        self.edge_faces()
            .into_iter()
            .filter(|(_, fs)| {
                fs.len() == 2 && {
                    let a = self.face_normal(fs[0]).normalize_or_zero();
                    let b = self.face_normal(fs[1]).normalize_or_zero();
                    a.dot(b) < limit
                }
            })
            .map(|(e, _)| e)
            .collect()
    }

    // ------------------------------------------------------------------
    // Bevel

    /// Cuts the given edges off with a flat chamfer of the given width. Vertices where several
    /// beveled edges meet get a corner face. Only edges between exactly two faces are beveled.
    /// Returns the vertices of the new bevel faces.
    pub fn bevel_edges(&mut self, edges: &HashSet<(u32, u32)>, width: f32) -> HashSet<u32> {
        let ef = self.edge_faces();
        let bev: HashSet<(u32, u32)> = edges
            .iter()
            .copied()
            .filter(|e| ef.get(e).is_some_and(|f| f.len() == 2))
            .collect();
        if bev.is_empty() || width <= 0.0 {
            return HashSet::new();
        }
        let touched: HashSet<u32> = bev.iter().flat_map(|&(a, b)| [a, b]).collect();
        let orig = self.positions.clone();
        let mut pos = self.positions.clone();
        let mut slide: HashMap<(u32, u32), u32> = HashMap::new();
        let mut made = HashSet::new();
        let mut slide_point = |v: u32, o: u32, pos: &mut Vec<Vec3>, made: &mut HashSet<u32>| {
            *slide.entry((v, o)).or_insert_with(|| {
                let (pv, po) = (orig[v as usize], orig[o as usize]);
                let len = (po - pv).length();
                let d = width.min(len * 0.45);
                pos.push(pv + (po - pv).normalize_or_zero() * d);
                let id = pos.len() as u32 - 1;
                made.insert(id);
                id
            })
        };
        let mut corner: HashMap<(usize, u32), Vec<u32>> = HashMap::new();
        let mut faces = Vec::with_capacity(self.faces.len() + bev.len() * 2);
        for (fi, f) in self.faces.iter().enumerate() {
            let n = f.len();
            let mut nf = Vec::with_capacity(n + 4);
            for i in 0..n {
                let v = f[i];
                if !touched.contains(&v) {
                    nf.push(v);
                    continue;
                }
                let (p, nx) = (f[(i + n - 1) % n], f[(i + 1) % n]);
                let bp = bev.contains(&key(p, v));
                let bn = bev.contains(&key(v, nx));
                let pts = match (bp, bn) {
                    (false, false) => vec![
                        slide_point(v, p, &mut pos, &mut made),
                        slide_point(v, nx, &mut pos, &mut made),
                    ],
                    (true, false) => vec![slide_point(v, nx, &mut pos, &mut made)],
                    (false, true) => vec![slide_point(v, p, &mut pos, &mut made)],
                    (true, true) => {
                        let pv = orig[v as usize];
                        let (ep, en) = (orig[p as usize] - pv, orig[nx as usize] - pv);
                        let (dp, dn) = (ep.normalize_or_zero(), en.normalize_or_zero());
                        let sin = dp.cross(dn).length().max(0.15);
                        let a = (width / sin).min(ep.length().min(en.length()) * 0.45);
                        pos.push(pv + (dp + dn) * a);
                        let id = pos.len() as u32 - 1;
                        made.insert(id);
                        vec![id]
                    }
                };
                nf.extend_from_slice(&pts);
                corner.insert((fi, v), pts);
            }
            faces.push(nf);
        }
        // A strip of faces along every beveled edge.
        for &(a, b) in &bev {
            let fs = &ef[&(a, b)];
            let (f1, f2) = (fs[0], fs[1]);
            let face = &self.faces[f1];
            let ia = face.iter().position(|&v| v == a).unwrap();
            let (x, y) = if face[(ia + 1) % face.len()] == b {
                (a, b)
            } else {
                (b, a)
            };
            let last = |f: usize, v: u32| *corner[&(f, v)].last().unwrap();
            let first = |f: usize, v: u32| corner[&(f, v)][0];
            let (a1, b1) = (last(f1, x), first(f1, y));
            let (a2, b2) = (last(f2, y), first(f2, x));
            faces.push(vec![b1, a1, b2, a2]);
        }
        // A corner face where three or more bevel sides meet.
        for &v in &touched {
            let around: Vec<usize> = ef
                .iter()
                .filter(|(e, _)| e.0 == v || e.1 == v)
                .flat_map(|(_, fs)| fs.iter().copied())
                .collect::<HashSet<_>>()
                .into_iter()
                .collect();
            let Some(&f0) = around.first() else {
                continue;
            };
            let mut ring = Vec::new();
            let mut f = f0;
            let mut ok = true;
            for _ in 0..=around.len() {
                let face = &self.faces[f];
                let i = face.iter().position(|&u| u == v).unwrap();
                let nx = face[(i + 1) % face.len()];
                ring.extend_from_slice(&corner[&(f, v)]);
                let Some(next) = ef[&key(v, nx)].iter().copied().find(|&g| g != f) else {
                    ok = false;
                    break;
                };
                if ef[&key(v, nx)].len() != 2 {
                    ok = false;
                    break;
                }
                f = next;
                if f == f0 {
                    break;
                }
            }
            if !ok || f != f0 {
                continue;
            }
            ring.dedup();
            while ring.len() > 1 && ring.first() == ring.last() {
                ring.pop();
            }
            if ring.len() < 3 {
                continue;
            }
            let want: Vec3 = around.iter().map(|&g| self.face_normal(g)).sum();
            let got = crate::mesh::newell_normal(ring.iter().map(|&i| pos[i as usize]));
            if got.dot(want) < 0.0 {
                ring.reverse();
            }
            faces.push(ring);
        }
        self.positions = pos;
        self.faces = faces;
        compact_with(self, made)
    }

    // ------------------------------------------------------------------
    // Edge rings and loop cuts

    /// The ring of edges across quads that starts at edge `e`: the edges, all pointing the
    /// same way, the quads between neighbouring edges, and whether the ring closes.
    pub fn edge_ring(&self, e: (u32, u32)) -> (Vec<(u32, u32)>, Vec<usize>, bool) {
        let ef = self.edge_faces();
        let Some(start_faces) = ef.get(&key(e.0, e.1)) else {
            return (Vec::new(), Vec::new(), false);
        };
        let walk = |first: usize, edges: &mut Vec<(u32, u32)>, quads: &mut Vec<usize>| {
            let mut cur = e;
            let mut face = Some(first);
            let mut seen = HashSet::new();
            while let Some(f) = face {
                let q = &self.faces[f];
                if q.len() != 4 || !seen.insert(f) {
                    return false;
                }
                let ix = q.iter().position(|&v| v == cur.0).unwrap();
                let iy = q.iter().position(|&v| v == cur.1).unwrap();
                let (x2, y2) = if (ix + 1) % 4 == iy {
                    (q[(ix + 3) % 4], q[(iy + 1) % 4])
                } else {
                    (q[(ix + 1) % 4], q[(iy + 3) % 4])
                };
                quads.push(f);
                cur = (x2, y2);
                if key(x2, y2) == key(e.0, e.1) {
                    return true;
                }
                edges.push(cur);
                face = ef[&key(x2, y2)].iter().copied().find(|&g| g != f);
                if ef[&key(x2, y2)].len() != 2 {
                    face = None;
                }
            }
            false
        };
        let mut fwd_edges = Vec::new();
        let mut fwd_quads = Vec::new();
        let closed = walk(start_faces[0], &mut fwd_edges, &mut fwd_quads);
        let mut edges = Vec::new();
        let mut quads = Vec::new();
        if !closed && start_faces.len() == 2 {
            let mut back_edges = Vec::new();
            let mut back_quads = Vec::new();
            walk(start_faces[1], &mut back_edges, &mut back_quads);
            back_edges.reverse();
            back_quads.reverse();
            edges = back_edges;
            quads = back_quads;
        }
        edges.push(e);
        edges.extend(fwd_edges);
        quads.extend(fwd_quads);
        if closed {
            edges.push(e);
        }
        // `quads[i]` lies between `edges[i]` and `edges[i + 1]`; drop quads past the ends.
        quads.truncate(edges.len().saturating_sub(1));
        (edges, quads, closed)
    }

    /// Cuts `cuts` new edge loops across the ring of quads through edge `e`. With one cut,
    /// `factor` (0..1) slides it along the edges. Returns the new vertices.
    pub fn loop_cut(&mut self, e: (u32, u32), cuts: u32, factor: f32) -> HashSet<u32> {
        let (edges, quads, closed) = self.edge_ring(e);
        if quads.is_empty() || cuts == 0 {
            return HashSet::new();
        }
        let mut rows: HashMap<(u32, u32), Vec<u32>> = HashMap::new();
        let mut made = HashSet::new();
        let unique = if closed { edges.len() - 1 } else { edges.len() };
        for &(x, y) in &edges[..unique] {
            let (px, py) = (self.positions[x as usize], self.positions[y as usize]);
            let mut row = vec![x];
            for k in 1..=cuts {
                let t = if cuts == 1 {
                    factor.clamp(0.02, 0.98)
                } else {
                    k as f32 / (cuts + 1) as f32
                };
                self.positions.push(px.lerp(py, t));
                let id = self.positions.len() as u32 - 1;
                made.insert(id);
                row.push(id);
            }
            row.push(y);
            rows.insert((x, y), row);
        }
        let row_of = |rows: &HashMap<(u32, u32), Vec<u32>>, (x, y): (u32, u32)| {
            rows.get(&(x, y)).cloned().unwrap_or_else(|| {
                let mut r = rows[&(y, x)].clone();
                r.reverse();
                r
            })
        };
        let quad_set: HashSet<usize> = quads.iter().copied().collect();
        let mut new_faces = Vec::new();
        for (i, &f) in quads.iter().enumerate() {
            let p = row_of(&rows, edges[i]);
            let q = row_of(&rows, edges[i + 1]);
            let face = &self.faces[f];
            let ix = face.iter().position(|&v| v == p[0]).unwrap();
            let forward = face[(ix + 1) % 4] == *p.last().unwrap();
            for k in 0..p.len() - 1 {
                new_faces.push(if forward {
                    vec![p[k], p[k + 1], q[k + 1], q[k]]
                } else {
                    vec![p[k + 1], p[k], q[k], q[k + 1]]
                });
            }
        }
        // Faces at the open ends get the new points on their edges (no T-junctions).
        let split: HashMap<(u32, u32), Vec<u32>> = rows
            .iter()
            .map(|(&(x, y), r)| {
                (
                    key(x, y),
                    if x < y {
                        r.clone()
                    } else {
                        r.iter().rev().copied().collect()
                    },
                )
            })
            .collect();
        for (fi, face) in self.faces.iter_mut().enumerate() {
            if quad_set.contains(&fi) {
                continue;
            }
            let n = face.len();
            let mut out = Vec::with_capacity(n + 2);
            for i in 0..n {
                let (a, b) = (face[i], face[(i + 1) % n]);
                out.push(a);
                if let Some(r) = split.get(&key(a, b)) {
                    let inner = &r[1..r.len() - 1];
                    if a < b {
                        out.extend_from_slice(inner);
                    } else {
                        out.extend(inner.iter().rev());
                    }
                }
            }
            *face = out;
        }
        let mut keep: Vec<Vec<u32>> = std::mem::take(&mut self.faces)
            .into_iter()
            .enumerate()
            .filter(|(fi, _)| !quad_set.contains(fi))
            .map(|(_, f)| f)
            .collect();
        keep.extend(new_faces);
        self.faces = keep;
        made
    }

    /// All vertices of the edge ring through `e`.
    pub fn ring_vertices(&self, e: (u32, u32)) -> HashSet<u32> {
        let (edges, _, _) = self.edge_ring(e);
        edges.iter().flat_map(|&(a, b)| [a, b]).collect()
    }

    /// The edge loop through `e`: it continues straight across vertices where four quads meet.
    pub fn edge_loop(&self, e: (u32, u32)) -> HashSet<u32> {
        let ef = self.edge_faces();
        let mut nbrs: HashMap<u32, HashSet<u32>> = HashMap::new();
        for &(a, b) in ef.keys() {
            nbrs.entry(a).or_default().insert(b);
            nbrs.entry(b).or_default().insert(a);
        }
        let mut out: HashSet<u32> = [e.0, e.1].into_iter().collect();
        for (mut u, mut v) in [(e.0, e.1), (e.1, e.0)] {
            while let Some(ns) = nbrs.get(&v) {
                if ns.len() != 4 {
                    break;
                }
                let side: HashSet<u32> = ef[&key(u, v)]
                    .iter()
                    .flat_map(|&f| self.faces[f].iter().copied())
                    .collect();
                let Some(&w) = ns.iter().find(|&&w| w != u && !side.contains(&w)) else {
                    break;
                };
                if !out.insert(w) {
                    break;
                }
                (u, v) = (v, w);
            }
        }
        out
    }

    // ------------------------------------------------------------------
    // Bridge

    /// Joins two open borders (holes) made of selected vertices with a band of faces.
    pub fn bridge_loops(&mut self, sel: &HashSet<u32>) -> Result<HashSet<u32>, String> {
        let directed: HashSet<(u32, u32)> = self
            .faces
            .iter()
            .flat_map(|f| (0..f.len()).map(move |i| (f[i], f[(i + 1) % f.len()])))
            .collect();
        let mut next: HashMap<u32, u32> = HashMap::new();
        for &(a, b) in &directed {
            if sel.contains(&a) && sel.contains(&b) && !directed.contains(&(b, a)) {
                next.insert(a, b);
            }
        }
        let mut loops: Vec<Vec<u32>> = Vec::new();
        let mut used = HashSet::new();
        let mut starts: Vec<u32> = next.keys().copied().collect();
        starts.sort_unstable();
        for s in starts {
            if used.contains(&s) {
                continue;
            }
            let mut lp = vec![s];
            used.insert(s);
            let mut v = s;
            let mut closed = false;
            while let Some(&w) = next.get(&v) {
                if w == s {
                    closed = true;
                    break;
                }
                if !used.insert(w) {
                    break;
                }
                lp.push(w);
                v = w;
            }
            if closed {
                loops.push(lp);
            }
        }
        if loops.len() != 2 {
            return Err(format!(
                "Select the edges of exactly two open borders (found {}).",
                loops.len()
            ));
        }
        let (a, b) = (&loops[0], &loops[1]);
        if a.len() != b.len() {
            return Err(format!(
                "Both borders need the same number of vertices ({} and {}).",
                a.len(),
                b.len()
            ));
        }
        let n = a.len();
        let m = |k0: usize, i: usize| (k0 + n * 2 - i % n) % n;
        let best = (0..n)
            .min_by(|&x, &y| {
                let cost = |k0: usize| -> f32 {
                    (0..n)
                        .map(|i| {
                            self.positions[a[i] as usize]
                                .distance(self.positions[b[m(k0, i)] as usize])
                        })
                        .sum()
                };
                cost(x).total_cmp(&cost(y))
            })
            .unwrap();
        for i in 0..n {
            let j = (i + 1) % n;
            self.faces
                .push(vec![a[j], a[i], b[m(best, i)], b[m(best, j)]]);
        }
        Ok(a.iter().chain(b.iter()).copied().collect())
    }

    // ------------------------------------------------------------------
    // Bisect / knife

    /// Cuts faces along a plane. Only the selected faces are cut (all faces if nothing is
    /// selected), and only where `keep` accepts the two ends of the cut across a face. With
    /// `clear` = 1 or -1 the cut faces on the front or back side of the plane are removed.
    /// Returns the vertices on the cut.
    pub fn bisect(
        &mut self,
        sel: &HashSet<u32>,
        origin: Vec3,
        normal: Vec3,
        clear: i32,
        keep: impl Fn(Vec3, Vec3) -> bool,
    ) -> HashSet<u32> {
        const EPS: f32 = 1e-5;
        let normal = normal.normalize_or_zero();
        if normal == Vec3::ZERO {
            return HashSet::new();
        }
        let dist: Vec<f32> = self
            .positions
            .iter()
            .map(|&p| (p - origin).dot(normal))
            .collect();
        let crossing = |a: u32, b: u32| {
            let (da, db) = (dist[a as usize], dist[b as usize]);
            (da > EPS && db < -EPS) || (da < -EPS && db > EPS)
        };
        let point = |a: u32, b: u32| {
            let (da, db) = (dist[a as usize], dist[b as usize]);
            let t = da / (da - db);
            self.positions[a as usize].lerp(self.positions[b as usize], t)
        };
        let candidates: Vec<usize> = if sel.is_empty() {
            (0..self.faces.len()).collect()
        } else {
            self.selected_faces(sel)
        };
        let mut cut_faces = HashSet::new();
        let mut cut_edges = HashSet::new();
        for &fi in &candidates {
            let f = &self.faces[fi];
            let n = f.len();
            let mut pts = Vec::new();
            let mut edges = Vec::new();
            for i in 0..n {
                let (a, b) = (f[i], f[(i + 1) % n]);
                if dist[a as usize].abs() <= EPS {
                    pts.push(self.positions[a as usize]);
                }
                if crossing(a, b) {
                    pts.push(point(a, b));
                    edges.push(key(a, b));
                }
            }
            if pts.len() == 2 && keep(pts[0], pts[1]) {
                cut_faces.insert(fi);
                cut_edges.extend(edges);
            }
        }
        let mut on: HashSet<u32> = (0..self.positions.len() as u32)
            .filter(|&i| dist[i as usize].abs() <= EPS)
            .collect();
        let mut new_vert = HashMap::new();
        let mut edges_sorted: Vec<_> = cut_edges.into_iter().collect();
        edges_sorted.sort_unstable();
        let points: Vec<((u32, u32), Vec3)> = edges_sorted
            .into_iter()
            .map(|(a, b)| ((a, b), point(a, b)))
            .collect();
        for ((a, b), p) in points {
            self.positions.push(p);
            let id = self.positions.len() as u32 - 1;
            on.insert(id);
            new_vert.insert((a, b), id);
        }
        let mut result = HashSet::new();
        let mut faces = Vec::with_capacity(self.faces.len() + cut_faces.len());
        let mut sides = Vec::new();
        let candidate: HashSet<usize> = candidates.iter().copied().collect();
        let side_of = |part: &[u32], positions: &[Vec3]| -> i32 {
            let s: f32 = part
                .iter()
                .map(|&v| (positions[v as usize] - origin).dot(normal))
                .sum();
            if s > EPS {
                1
            } else if s < -EPS {
                -1
            } else {
                0
            }
        };
        for (fi, f) in self.faces.iter().enumerate() {
            let n = f.len();
            let mut lp = Vec::with_capacity(n + 2);
            for i in 0..n {
                let (a, b) = (f[i], f[(i + 1) % n]);
                lp.push(a);
                if let Some(&v) = new_vert.get(&key(a, b)) {
                    lp.push(v);
                }
            }
            let idx: Vec<usize> = (0..lp.len()).filter(|&i| on.contains(&lp[i])).collect();
            if !cut_faces.contains(&fi)
                || idx.len() != 2
                || idx[1] - idx[0] == 1
                || (idx[0] == 0 && idx[1] == lp.len() - 1)
            {
                sides.push(if candidate.contains(&fi) {
                    side_of(&lp, &self.positions)
                } else {
                    0
                });
                faces.push(lp);
                continue;
            }
            let (i, j) = (idx[0], idx[1]);
            result.insert(lp[i]);
            result.insert(lp[j]);
            let first: Vec<u32> = lp[i..=j].to_vec();
            let mut second: Vec<u32> = lp[j..].to_vec();
            second.extend_from_slice(&lp[..=i]);
            for part in [first, second] {
                sides.push(side_of(&part, &self.positions));
                faces.push(part);
            }
        }
        if clear != 0 {
            let mut kept = Vec::with_capacity(faces.len());
            for (f, s) in faces.into_iter().zip(sides) {
                if s != clear {
                    kept.push(f);
                }
            }
            faces = kept;
        }
        self.faces = faces;
        if clear != 0 {
            return compact_with(self, result);
        }
        result
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn is_closed(m: &Mesh) -> bool {
        m.edge_faces().values().all(|f| f.len() == 2)
    }

    #[test]
    fn bevel_one_cube_edge() {
        let mut m = Mesh::cube(2.0);
        let e = m.edges()[0];
        let made = m.bevel_edges(&[e].into_iter().collect(), 0.2);
        assert_eq!(m.faces.len(), 7);
        assert_eq!(m.positions.len(), 10);
        assert_eq!(made.len(), 4);
        assert!(is_closed(&m));
    }

    #[test]
    fn bevel_whole_cube() {
        let mut m = Mesh::cube(2.0);
        let all: HashSet<_> = m.edges().into_iter().collect();
        m.bevel_edges(&all, 0.2);
        // 6 faces + 12 edge strips + 8 corner triangles.
        assert_eq!(m.faces.len(), 26);
        assert_eq!(m.positions.len(), 24);
        assert!(is_closed(&m));
        let mut n = m.clone();
        n.recalculate_normals();
        assert_eq!(n.faces, m.faces, "bevel keeps faces pointing outwards");
    }

    #[test]
    fn loop_cut_around_cube() {
        let mut m = Mesh::cube(2.0);
        let e = m.edges()[0];
        let made = m.loop_cut(e, 2, 0.5);
        assert_eq!(made.len(), 8);
        assert_eq!(m.faces.len(), 6 + 4 * 2);
        assert!(is_closed(&m));
    }

    #[test]
    fn loop_cut_on_grid_patches_end_faces() {
        let mut m = Mesh::grid(2.0, 2.0, 4, 4);
        let e = m.edges()[0];
        let before = m.faces.len();
        let made = m.loop_cut(e, 1, 0.5);
        assert_eq!(made.len(), 4);
        assert_eq!(m.faces.len(), before + 3);
    }

    #[test]
    fn edge_loop_on_sphere_is_a_ring() {
        let m = Mesh::uv_sphere(1.0, 16, 8);
        // An edge along the equator between two vertices of the same ring.
        let eq: Vec<u32> = (0..m.positions.len() as u32)
            .filter(|&i| m.positions[i as usize].z.abs() < 1e-4)
            .collect();
        assert_eq!(eq.len(), 16);
        let e = m
            .edges()
            .into_iter()
            .find(|&(a, b)| eq.contains(&a) && eq.contains(&b))
            .unwrap();
        assert_eq!(m.edge_loop(e).len(), 16);
    }

    #[test]
    fn bridge_two_holes() {
        let mut m = Mesh::cylinder(1.0, 1.0, 8);
        let mut other = Mesh::cylinder(1.0, 1.0, 8);
        other.transform(glam::Mat4::from_translation(Vec3::Z * 3.0));
        m.append(&other);
        // Remove the facing caps: top of the first, bottom of the second.
        let top = (0..m.faces.len())
            .filter(|&f| m.faces[f].len() == 8)
            .collect::<Vec<_>>();
        assert_eq!(top.len(), 4);
        let mut caps: Vec<(usize, f32)> = top.iter().map(|&f| (f, m.face_center(f).z)).collect();
        caps.sort_by(|a, b| a.1.total_cmp(&b.1));
        let (c1, c2) = (caps[1].0, caps[2].0);
        let sel: HashSet<u32> = m.faces[c1]
            .iter()
            .chain(m.faces[c2].iter())
            .copied()
            .collect();
        let mut fs: HashSet<usize> = HashSet::new();
        fs.insert(c1);
        fs.insert(c2);
        m.faces = m
            .faces
            .iter()
            .enumerate()
            .filter(|(i, _)| !fs.contains(i))
            .map(|(_, f)| f.clone())
            .collect();
        m.bridge_loops(&sel).unwrap();
        assert!(is_closed(&m));
        let mut n = m.clone();
        n.recalculate_normals();
        assert_eq!(n.faces, m.faces);
    }

    #[test]
    fn bisect_cube_in_half() {
        let mut m = Mesh::cube(2.0);
        let cut = m.bisect(&HashSet::new(), Vec3::ZERO, Vec3::X, 0, |_, _| true);
        assert_eq!(cut.len(), 4);
        assert_eq!(m.faces.len(), 10);
        assert!(is_closed(&m));
        let mut h = Mesh::cube(2.0);
        h.bisect(&HashSet::new(), Vec3::ZERO, Vec3::X, 1, |_, _| true);
        assert!(h.positions.iter().all(|p| p.x <= 1e-4));
        assert_eq!(h.faces.len(), 5);
    }
}

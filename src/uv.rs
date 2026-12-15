//! UV unwrapping: texture coordinates for meshes.
//!
//! - `unwrap`: cuts the surface at seams (and where it would not lie flat) and flattens each
//!   piece with least squares conformal maps (LSCM), like Blender's Unwrap.
//! - `smart_project`: splits by face angle and projects each piece flat.
//! - `cube_project`, `cylinder_project`, `sphere_project`, `view_project`.
//!
//! Each works on a set of faces (the selection, or all) and packs the result into the
//! 0..1 square. Other faces keep their coordinates.

use crate::mesh::Mesh;
use glam::{Mat4, Vec2, Vec3};
use std::collections::{HashMap, HashSet};

fn edge_key(a: u32, b: u32) -> (u32, u32) {
    if a < b {
        (a, b)
    } else {
        (b, a)
    }
}

/// Which faces an operation works on.
pub fn target_faces(mesh: &Mesh, sel: &HashSet<u32>) -> Vec<usize> {
    let picked: Vec<usize> = (0..mesh.faces.len())
        .filter(|&f| mesh.faces[f].iter().all(|i| sel.contains(i)))
        .collect();
    if picked.is_empty() {
        (0..mesh.faces.len()).collect()
    } else {
        picked
    }
}

impl Mesh {
    /// Makes sure every face has texture coordinates (a box projection where missing).
    pub fn ensure_uvs(&mut self) {
        if !self.has_uvs() {
            self.uvs = self.auto_uvs();
        }
    }

    /// A box projection, one meter per texture repeat: what textures use without UVs.
    pub fn auto_uvs(&self) -> Vec<Vec<Vec2>> {
        (0..self.faces.len())
            .map(|f| {
                let n = self.face_normal(f);
                self.faces[f]
                    .iter()
                    .map(|&i| box_uv(self.positions[i as usize], n, 1.0))
                    .collect()
            })
            .collect()
    }

    /// [`Mesh::corner_uv`] for many corners: checks once whether the mesh has UVs, instead of
    /// on every call (which walks all faces).
    pub fn corner_uvs(&self) -> impl Fn(usize, usize) -> Vec2 + '_ {
        let has = self.has_uvs();
        move |face, corner| {
            if has {
                self.uvs[face][corner]
            } else {
                let n = self.face_normal(face);
                box_uv(self.positions[self.faces[face][corner] as usize], n, 1.0)
            }
        }
    }

    /// The texture coordinate of a face corner (generated when the mesh has none).
    pub fn corner_uv(&self, face: usize, corner: usize) -> Vec2 {
        if self.has_uvs() {
            self.uvs[face][corner]
        } else {
            let n = self.face_normal(face);
            box_uv(self.positions[self.faces[face][corner] as usize], n, 1.0)
        }
    }

    /// Surface area of a face (fan of triangles).
    pub fn face_area(&self, f: usize) -> f32 {
        let fv = &self.faces[f];
        let p0 = self.positions[fv[0] as usize];
        (1..fv.len().saturating_sub(1))
            .map(|k| {
                (self.positions[fv[k] as usize] - p0)
                    .cross(self.positions[fv[k + 1] as usize] - p0)
                    .length()
                    * 0.5
            })
            .sum()
    }

    /// Marks (or clears) the selected edges as seams.
    pub fn mark_seams(&mut self, sel: &HashSet<u32>, on: bool) -> usize {
        let mut edges: Vec<(u32, u32)> = Vec::new();
        let mut seen = HashSet::new();
        for f in &self.faces {
            for i in 0..f.len() {
                let (a, b) = (f[i], f[(i + 1) % f.len()]);
                if sel.contains(&a) && sel.contains(&b) && seen.insert(edge_key(a, b)) {
                    edges.push(edge_key(a, b));
                }
            }
        }
        let mut set: HashSet<(u32, u32)> =
            self.seams.iter().map(|e| edge_key(e[0], e[1])).collect();
        for e in &edges {
            if on {
                set.insert(*e);
            } else {
                set.remove(e);
            }
        }
        let mut v: Vec<[u32; 2]> = set.into_iter().map(|(a, b)| [a, b]).collect();
        v.sort();
        self.seams = v;
        edges.len()
    }

    /// Writes new coordinates for some faces, giving the rest a default if needed.
    fn set_face_uvs(&mut self, new: Vec<(usize, Vec<Vec2>)>) {
        self.ensure_uvs();
        for (f, uv) in new {
            self.uvs[f] = uv;
        }
    }

    // ------------------------------------------------------------------
    // Projections

    pub fn cube_project(&mut self, faces: &[usize], size: f32) {
        let new = faces
            .iter()
            .map(|&f| {
                let n = self.face_normal(f);
                let uv = self.faces[f]
                    .iter()
                    .map(|&i| {
                        box_uv(self.positions[i as usize], n, size.max(1e-4)) + Vec2::splat(0.5)
                    })
                    .collect();
                (f, uv)
            })
            .collect();
        self.set_face_uvs(new);
    }

    pub fn cylinder_project(&mut self, faces: &[usize]) {
        let (lo, hi) = self.bounds_of(faces);
        let c = (lo + hi) * 0.5;
        let h = (hi.z - lo.z).max(1e-6);
        let new = faces
            .iter()
            .map(|&f| {
                let mut uv: Vec<Vec2> = self.faces[f]
                    .iter()
                    .map(|&i| {
                        let p = self.positions[i as usize] - c;
                        Vec2::new(
                            p.y.atan2(p.x) / std::f32::consts::TAU + 0.5,
                            (p.z + h * 0.5) / h,
                        )
                    })
                    .collect();
                fix_wrap(&mut uv);
                (f, uv)
            })
            .collect();
        self.set_face_uvs(new);
    }

    pub fn sphere_project(&mut self, faces: &[usize]) {
        let (lo, hi) = self.bounds_of(faces);
        let c = (lo + hi) * 0.5;
        let new = faces
            .iter()
            .map(|&f| {
                let mut uv: Vec<Vec2> = self.faces[f]
                    .iter()
                    .map(|&i| {
                        let p = (self.positions[i as usize] - c).normalize_or(Vec3::Z);
                        Vec2::new(
                            p.y.atan2(p.x) / std::f32::consts::TAU + 0.5,
                            p.z.clamp(-1.0, 1.0).asin() / std::f32::consts::PI + 0.5,
                        )
                    })
                    .collect();
                fix_wrap(&mut uv);
                (f, uv)
            })
            .collect();
        self.set_face_uvs(new);
    }

    /// Projects as seen through `view_proj` (with the object's `model` matrix), fitted to 0..1.
    pub fn view_project(&mut self, faces: &[usize], view_proj: Mat4) {
        let mut new: Vec<(usize, Vec<Vec2>)> = faces
            .iter()
            .map(|&f| {
                let uv = self.faces[f]
                    .iter()
                    .map(|&i| {
                        let p = view_proj.project_point3(self.positions[i as usize]);
                        Vec2::new(p.x, p.y)
                    })
                    .collect();
                (f, uv)
            })
            .collect();
        fit_unit(&mut new, true);
        self.set_face_uvs(new);
    }

    /// Splits the faces where they bend more than `angle_deg` and lays each piece flat.
    pub fn smart_project(&mut self, faces: &[usize], angle_deg: f32) {
        let charts = self.angle_charts(faces, angle_deg, &HashSet::new());
        let mut pieces = Vec::new();
        for chart in charts {
            pieces.push(self.planar_chart(&chart));
        }
        let new = pack(pieces, 0.02);
        self.set_face_uvs(new);
    }

    /// Blender-style Unwrap: cut at seams, flatten each piece with LSCM, pack.
    pub fn unwrap(&mut self, faces: &[usize]) {
        let seams: HashSet<(u32, u32)> = self.seams.iter().map(|e| edge_key(e[0], e[1])).collect();
        let mut pieces = Vec::new();
        for chart in self.seam_charts(faces, &seams) {
            if self.chart_is_disc(&chart, &seams) {
                match self.lscm_chart(&chart, &seams) {
                    Some(p) => pieces.push(p),
                    None => pieces.push(self.planar_chart(&chart)),
                }
            } else {
                // A closed piece (no seams to open it) cannot lie flat in one go: split by angle.
                for sub in self.angle_charts(&chart, 66.0, &seams) {
                    if self.chart_is_disc(&sub, &seams) {
                        match self.lscm_chart(&sub, &seams) {
                            Some(p) => pieces.push(p),
                            None => pieces.push(self.planar_chart(&sub)),
                        }
                    } else {
                        pieces.push(self.planar_chart(&sub));
                    }
                }
            }
        }
        let new = pack(pieces, 0.02);
        self.set_face_uvs(new);
    }

    /// After an edit changed the faces of a mesh that had UVs (`old`): faces that are still
    /// there keep their coordinates (matched by vertices, then by position), corners of new
    /// faces take the coordinate of an old corner at the same place, the rest a box projection.
    /// Returns whether anything was changed.
    pub fn repair_uvs(&mut self, old: &Mesh) -> bool {
        if !old.has_uvs() || self.faces == old.faces {
            return false;
        }
        // An edit that wrote consistent coordinates itself (undo, unwrap, mirror) is trusted.
        if self.has_uvs() && self.uvs != old.uvs {
            return false;
        }
        let q = |p: Vec3| -> [i64; 3] {
            let s = 1e4;
            [
                (p.x * s).round() as i64,
                (p.y * s).round() as i64,
                (p.z * s).round() as i64,
            ]
        };
        let same_vertex = |i: u32, new_p: Vec3| {
            old.positions
                .get(i as usize)
                .is_some_and(|&p| p.distance_squared(new_p) < 1e-10)
        };
        let mut by_set: HashMap<Vec<u32>, usize> = HashMap::new();
        let mut by_pos_set: HashMap<Vec<[i64; 3]>, usize> = HashMap::new();
        let mut by_pos: HashMap<[i64; 3], Vec2> = HashMap::new();
        for (f, face) in old.faces.iter().enumerate() {
            let mut k = face.clone();
            k.sort_unstable();
            by_set.entry(k).or_insert(f);
            let mut kp: Vec<[i64; 3]> =
                face.iter().map(|&i| q(old.positions[i as usize])).collect();
            kp.sort_unstable();
            by_pos_set.entry(kp).or_insert(f);
            for (c, &i) in face.iter().enumerate() {
                by_pos
                    .entry(q(old.positions[i as usize]))
                    .or_insert(old.uvs[f][c]);
            }
        }
        let mut uvs = Vec::with_capacity(self.faces.len());
        for (f, face) in self.faces.iter().enumerate() {
            let pos: Vec<Vec3> = face.iter().map(|&i| self.positions[i as usize]).collect();
            // The same vertices (in any order, e.g. after flipping the face).
            let mut k = face.clone();
            k.sort_unstable();
            if let Some(&of) = by_set.get(&k) {
                if face.iter().zip(&pos).all(|(&i, &p)| same_vertex(i, p)) {
                    let ofc = &old.faces[of];
                    uvs.push(
                        face.iter()
                            .map(|i| old.uvs[of][ofc.iter().position(|x| x == i).unwrap_or(0)])
                            .collect(),
                    );
                    continue;
                }
            }
            // The same corner positions (vertices renumbered, e.g. merged).
            let qs: Vec<[i64; 3]> = pos.iter().map(|&p| q(p)).collect();
            let mut kp = qs.clone();
            kp.sort_unstable();
            if let Some(&of) = by_pos_set.get(&kp) {
                let oq: Vec<[i64; 3]> = old.faces[of]
                    .iter()
                    .map(|&i| q(old.positions[i as usize]))
                    .collect();
                uvs.push(
                    qs.iter()
                        .map(|k| old.uvs[of][oq.iter().position(|x| x == k).unwrap_or(0)])
                        .collect(),
                );
                continue;
            }
            let n = self.face_normal(f);
            uvs.push(
                pos.iter()
                    .zip(&qs)
                    .map(|(&p, k)| by_pos.get(k).copied().unwrap_or_else(|| box_uv(p, n, 1.0)))
                    .collect(),
            );
        }
        self.uvs = uvs;
        true
    }

    /// Resets the chosen faces to fill the whole texture each (handy for tiles).
    pub fn reset_uvs(&mut self, faces: &[usize]) {
        let new = faces
            .iter()
            .map(|&f| {
                let n = self.faces[f].len();
                let uv = (0..n)
                    .map(|i| {
                        if n == 4 {
                            [
                                Vec2::new(0.0, 0.0),
                                Vec2::new(1.0, 0.0),
                                Vec2::new(1.0, 1.0),
                                Vec2::new(0.0, 1.0),
                            ][i]
                        } else {
                            let a = i as f32 / n as f32 * std::f32::consts::TAU;
                            Vec2::new(0.5 + 0.5 * a.cos(), 0.5 + 0.5 * a.sin())
                        }
                    })
                    .collect();
                (f, uv)
            })
            .collect();
        self.set_face_uvs(new);
    }

    // ------------------------------------------------------------------
    // Charts

    fn bounds_of(&self, faces: &[usize]) -> (Vec3, Vec3) {
        let mut lo = Vec3::splat(f32::MAX);
        let mut hi = Vec3::splat(f32::MIN);
        for &f in faces {
            for &i in &self.faces[f] {
                lo = lo.min(self.positions[i as usize]);
                hi = hi.max(self.positions[i as usize]);
            }
        }
        if lo.x > hi.x {
            (Vec3::ZERO, Vec3::ZERO)
        } else {
            (lo, hi)
        }
    }

    /// Faces sharing each edge, among `faces`.
    fn edge_map(&self, faces: &[usize]) -> HashMap<(u32, u32), Vec<usize>> {
        let mut m: HashMap<(u32, u32), Vec<usize>> = HashMap::new();
        for &f in faces {
            let fv = &self.faces[f];
            for i in 0..fv.len() {
                m.entry(edge_key(fv[i], fv[(i + 1) % fv.len()]))
                    .or_default()
                    .push(f);
            }
        }
        m
    }

    /// Connected pieces, not crossing seams.
    fn seam_charts(&self, faces: &[usize], seams: &HashSet<(u32, u32)>) -> Vec<Vec<usize>> {
        let em = self.edge_map(faces);
        let mut seen = HashSet::new();
        let mut charts = Vec::new();
        for &start in faces {
            if !seen.insert(start) {
                continue;
            }
            let mut chart = vec![start];
            let mut stack = vec![start];
            while let Some(f) = stack.pop() {
                let fv = &self.faces[f];
                for i in 0..fv.len() {
                    let k = edge_key(fv[i], fv[(i + 1) % fv.len()]);
                    if seams.contains(&k) {
                        continue;
                    }
                    for &g in &em[&k] {
                        if seen.insert(g) {
                            chart.push(g);
                            stack.push(g);
                        }
                    }
                }
            }
            charts.push(chart);
        }
        charts
    }

    /// Pieces whose faces stay within `angle_deg` of the piece's first face.
    fn angle_charts(
        &self,
        faces: &[usize],
        angle_deg: f32,
        seams: &HashSet<(u32, u32)>,
    ) -> Vec<Vec<usize>> {
        let em = self.edge_map(faces);
        let normals: HashMap<usize, Vec3> = faces
            .iter()
            .map(|&f| (f, self.face_normal(f).normalize_or_zero()))
            .collect();
        let cos = angle_deg.to_radians().cos();
        // Start from big faces so pieces grow around them.
        let mut order: Vec<usize> = faces.to_vec();
        let area = |f: usize| self.face_area(f);
        order.sort_by(|&a, &b| area(b).total_cmp(&area(a)));
        let mut seen = HashSet::new();
        let mut charts = Vec::new();
        for &start in &order {
            if !seen.insert(start) {
                continue;
            }
            let n0 = normals[&start];
            let mut chart = vec![start];
            let mut stack = vec![start];
            while let Some(f) = stack.pop() {
                let fv = &self.faces[f];
                for i in 0..fv.len() {
                    let k = edge_key(fv[i], fv[(i + 1) % fv.len()]);
                    if seams.contains(&k) {
                        continue;
                    }
                    for &g in &em[&k] {
                        if !seen.contains(&g) && normals[&g].dot(n0) >= cos {
                            seen.insert(g);
                            chart.push(g);
                            stack.push(g);
                        }
                    }
                }
            }
            charts.push(chart);
        }
        charts
    }

    /// True if the piece has a border (so it can be flattened without tearing).
    fn chart_is_disc(&self, chart: &[usize], seams: &HashSet<(u32, u32)>) -> bool {
        self.edge_map(chart)
            .iter()
            .any(|(k, fs)| fs.len() == 1 || seams.contains(k))
    }

    /// Numbers the corners of a piece so that corners of one vertex share a number unless a
    /// seam separates them. Returns the number of each (face, corner) and the vertex of each number.
    fn chart_vertices(
        &self,
        chart: &[usize],
        seams: &HashSet<(u32, u32)>,
    ) -> (HashMap<(usize, usize), usize>, Vec<u32>) {
        let mut ids: HashMap<(usize, usize), usize> = HashMap::new();
        let mut corners: Vec<(usize, usize)> = Vec::new();
        for &f in chart {
            for c in 0..self.faces[f].len() {
                ids.insert((f, c), corners.len());
                corners.push((f, c));
            }
        }
        let mut parent: Vec<usize> = (0..corners.len()).collect();
        fn find(p: &mut [usize], mut i: usize) -> usize {
            while p[i] != i {
                p[i] = p[p[i]];
                i = p[i];
            }
            i
        }
        // Corner of vertex v in face f.
        let corner_of = |f: usize, v: u32| self.faces[f].iter().position(|&x| x == v).unwrap();
        for (k, fs) in self.edge_map(chart) {
            if seams.contains(&k) {
                continue;
            }
            for w in fs.windows(2) {
                for v in [k.0, k.1] {
                    let a = ids[&(w[0], corner_of(w[0], v))];
                    let b = ids[&(w[1], corner_of(w[1], v))];
                    let (ra, rb) = (find(&mut parent, a), find(&mut parent, b));
                    parent[ra] = rb;
                }
            }
        }
        let mut number: HashMap<usize, usize> = HashMap::new();
        let mut verts = Vec::new();
        let mut local = HashMap::new();
        for (i, &(f, c)) in corners.iter().enumerate() {
            let r = find(&mut parent, i);
            let n = *number.entry(r).or_insert_with(|| {
                verts.push(self.faces[f][c]);
                verts.len() - 1
            });
            local.insert((f, c), n);
        }
        (local, verts)
    }

    /// Projects a piece onto the plane of its average normal (true scale).
    fn planar_chart(&self, chart: &[usize]) -> Vec<(usize, Vec<Vec2>)> {
        let n = chart
            .iter()
            .map(|&f| self.face_normal(f) * self.face_area(f))
            .sum::<Vec3>()
            .normalize_or(Vec3::Z);
        let (a, b) = n.any_orthonormal_pair();
        chart
            .iter()
            .map(|&f| {
                let uv = self.faces[f]
                    .iter()
                    .map(|&i| {
                        let p = self.positions[i as usize];
                        Vec2::new(p.dot(a), p.dot(b))
                    })
                    .collect();
                (f, uv)
            })
            .collect()
    }

    /// Least squares conformal map of a piece with a border. None if it fails.
    fn lscm_chart(
        &self,
        chart: &[usize],
        seams: &HashSet<(u32, u32)>,
    ) -> Option<Vec<(usize, Vec<Vec2>)>> {
        let (local, verts) = self.chart_vertices(chart, seams);
        let nv = verts.len();
        if nv < 3 {
            return None;
        }
        // Triangles (fans) with their flat local coordinates.
        let mut tris: Vec<([usize; 3], [Vec2; 3], f32)> = Vec::new();
        for &f in chart {
            let fv = &self.faces[f];
            for k in 1..fv.len() - 1 {
                let corners = [0, k, k + 1];
                let ids = corners.map(|c| fv[c]);
                let [p0, p1, p2] = ids.map(|i| self.positions[i as usize]);
                let e1 = p1 - p0;
                let nrm = e1.cross(p2 - p0);
                let area2 = nrm.length();
                if area2 < 1e-12 || e1.length() < 1e-9 {
                    continue;
                }
                let x = e1.normalize();
                let y = nrm.normalize().cross(x);
                let q = [
                    Vec2::ZERO,
                    Vec2::new(e1.length(), 0.0),
                    Vec2::new((p2 - p0).dot(x), (p2 - p0).dot(y)),
                ];
                tris.push((corners.map(|c| local[&(f, c)]), q, area2));
            }
        }
        if tris.is_empty() {
            return None;
        }
        // Start from a flat projection: good first guess and the source of the two pins.
        let planar = self.planar_chart(chart);
        let mut guess = vec![Vec2::ZERO; nv];
        for (f, uv) in &planar {
            for (c, p) in uv.iter().enumerate() {
                guess[local[&(*f, c)]] = *p;
            }
        }
        let far = |from: usize| {
            (0..nv)
                .max_by(|&a, &b| {
                    let da = self.positions[verts[a] as usize]
                        .distance_squared(self.positions[verts[from] as usize]);
                    let db = self.positions[verts[b] as usize]
                        .distance_squared(self.positions[verts[from] as usize]);
                    da.total_cmp(&db)
                })
                .unwrap()
        };
        let pin_a = far(0);
        let pin_b = far(pin_a);
        if pin_a == pin_b {
            return None;
        }
        let pin_pos = [
            (pin_a, guess[pin_a]),
            (
                pin_b,
                guess[pin_a]
                    + Vec2::new(
                        self.positions[verts[pin_a] as usize]
                            .distance(self.positions[verts[pin_b] as usize]),
                        0.0,
                    ),
            ),
        ];
        // Unknowns: (u, v) of every vertex that is not pinned.
        let mut col = vec![usize::MAX; nv];
        let mut n_free = 0;
        for (v, c) in col.iter_mut().enumerate() {
            if v != pin_a && v != pin_b {
                *c = n_free;
                n_free += 1;
            }
        }
        let nx = n_free * 2;
        // Rows: for each triangle, the real and imaginary part of sum W_j (u_j + i v_j) = 0.
        let mut rows: Vec<Vec<(usize, f32)>> = Vec::with_capacity(tris.len() * 2);
        let mut rhs: Vec<f32> = Vec::with_capacity(tris.len() * 2);
        for (ids, q, area2) in &tris {
            let s = 1.0 / area2.sqrt();
            let mut re: Vec<(usize, f32)> = Vec::new();
            let mut im: Vec<(usize, f32)> = Vec::new();
            let (mut bre, mut bim) = (0.0, 0.0);
            for j in 0..3 {
                let (k, l) = ((j + 1) % 3, (j + 2) % 3);
                let wr = (q[k].x - q[l].x) * s;
                let wi = (q[k].y - q[l].y) * s;
                let v = ids[j];
                if col[v] == usize::MAX {
                    let p = pin_pos.iter().find(|p| p.0 == v).unwrap().1;
                    bre -= wr * p.x - wi * p.y;
                    bim -= wi * p.x + wr * p.y;
                } else {
                    let (cu, cv) = (col[v] * 2, col[v] * 2 + 1);
                    re.push((cu, wr));
                    re.push((cv, -wi));
                    im.push((cu, wi));
                    im.push((cv, wr));
                }
            }
            rows.push(re);
            rhs.push(bre);
            rows.push(im);
            rhs.push(bim);
        }
        let mut x = vec![0.0f32; nx];
        for v in 0..nv {
            if col[v] != usize::MAX {
                x[col[v] * 2] = guess[v].x;
                x[col[v] * 2 + 1] = guess[v].y;
            }
        }
        // Conjugate gradient on the normal equations (CGLS), in f64 for stability.
        let mut xd: Vec<f64> = x.iter().map(|&v| v as f64).collect();
        let mul = |x: &[f64], out: &mut Vec<f64>| {
            out.clear();
            out.extend(
                rows.iter()
                    .map(|r| r.iter().map(|&(c, a)| a as f64 * x[c]).sum::<f64>()),
            );
        };
        let mul_t = |y: &[f64], out: &mut Vec<f64>| {
            out.clear();
            out.resize(nx, 0.0);
            for (r, &yv) in rows.iter().zip(y) {
                for &(c, a) in r {
                    out[c] += a as f64 * yv;
                }
            }
        };
        let mut ax = Vec::new();
        mul(&xd, &mut ax);
        let mut r: Vec<f64> = rhs.iter().zip(&ax).map(|(&b, &a)| b as f64 - a).collect();
        let mut s = Vec::new();
        mul_t(&r, &mut s);
        let mut p = s.clone();
        let mut gamma: f64 = s.iter().map(|v| v * v).sum();
        let gamma0 = gamma.max(1e-30);
        let mut q = Vec::new();
        for _ in 0..(nx * 2).clamp(200, 4000) {
            if gamma <= gamma0 * 1e-14 {
                break;
            }
            mul(&p, &mut q);
            let qq: f64 = q.iter().map(|v| v * v).sum();
            if qq <= 0.0 {
                break;
            }
            let alpha = gamma / qq;
            for (xi, pi) in xd.iter_mut().zip(&p) {
                *xi += alpha * pi;
            }
            for (ri, qi) in r.iter_mut().zip(&q) {
                *ri -= alpha * qi;
            }
            mul_t(&r, &mut s);
            let g2: f64 = s.iter().map(|v| v * v).sum();
            let beta = g2 / gamma;
            gamma = g2;
            for (pi, si) in p.iter_mut().zip(&s) {
                *pi = si + beta * *pi;
            }
        }
        let mut uv = vec![Vec2::ZERO; nv];
        for v in 0..nv {
            uv[v] = if col[v] == usize::MAX {
                pin_pos.iter().find(|p| p.0 == v).unwrap().1
            } else {
                Vec2::new(xd[col[v] * 2] as f32, xd[col[v] * 2 + 1] as f32)
            };
            if !uv[v].is_finite() {
                return None;
            }
        }
        // Mirror if the result came out flipped, and keep the real size.
        let mut flat_area = 0.0;
        let mut real_area = 0.0;
        for (ids, _, area2) in &tris {
            let [a, b, c] = ids.map(|i| uv[i]);
            flat_area += (b - a).perp_dot(c - a);
            real_area += area2;
        }
        if flat_area.abs() < 1e-12 {
            return None;
        }
        let flip = flat_area < 0.0;
        let scale = (real_area / flat_area.abs()).sqrt();
        Some(
            chart
                .iter()
                .map(|&f| {
                    let uvs = (0..self.faces[f].len())
                        .map(|c| {
                            let mut p = uv[local[&(f, c)]] * scale;
                            if flip {
                                p.x = -p.x;
                            }
                            p
                        })
                        .collect();
                    (f, uvs)
                })
                .collect(),
        )
    }
}

/// Box projection along the dominant axis of `n`, `size` meters per repeat.
pub(crate) fn box_uv(p: Vec3, n: Vec3, size: f32) -> Vec2 {
    let a = n.abs();
    let uv = if a.z >= a.x && a.z >= a.y {
        Vec2::new(p.x * n.z.signum(), p.y)
    } else if a.x >= a.y {
        Vec2::new(p.y * n.x.signum(), p.z)
    } else {
        Vec2::new(-p.x * n.y.signum(), p.z)
    };
    uv / size
}

/// Keeps a face from spanning the wrap-around of a cylindrical or spherical map.
fn fix_wrap(uv: &mut [Vec2]) {
    let (lo, hi) = uv
        .iter()
        .fold((f32::MAX, f32::MIN), |(l, h), p| (l.min(p.x), h.max(p.x)));
    if hi - lo > 0.5 {
        for p in uv.iter_mut() {
            if p.x < 0.5 {
                p.x += 1.0;
            }
        }
    }
}

/// Scales and moves face coordinates to fill 0..1 (keeping proportions if `keep_aspect`).
fn fit_unit(faces: &mut [(usize, Vec<Vec2>)], keep_aspect: bool) {
    let (mut lo, mut hi) = (Vec2::splat(f32::MAX), Vec2::splat(f32::MIN));
    for (_, uv) in faces.iter() {
        for p in uv {
            lo = lo.min(*p);
            hi = hi.max(*p);
        }
    }
    let mut size = (hi - lo).max(Vec2::splat(1e-6));
    if keep_aspect {
        size = Vec2::splat(size.max_element());
    }
    for (_, uv) in faces.iter_mut() {
        for p in uv.iter_mut() {
            *p = (*p - lo) / size;
        }
    }
}

/// Rotates a piece so its bounding box is as small as possible.
fn tighten(piece: &mut [(usize, Vec<Vec2>)]) {
    let pts: Vec<Vec2> = piece
        .iter()
        .flat_map(|(_, uv)| uv.iter().copied())
        .collect();
    let area_at = |a: f32| {
        let (s, c) = a.sin_cos();
        let (mut lo, mut hi) = (Vec2::splat(f32::MAX), Vec2::splat(f32::MIN));
        for p in &pts {
            let q = Vec2::new(c * p.x - s * p.y, s * p.x + c * p.y);
            lo = lo.min(q);
            hi = hi.max(q);
        }
        let d = hi - lo;
        (d.x * d.y, d)
    };
    let mut best = (f32::MAX, 0.0);
    for k in 0..18 {
        let a = (k as f32 * 5.0).to_radians();
        let (ar, _) = area_at(a);
        if ar < best.0 {
            best = (ar, a);
        }
    }
    let (_, d) = area_at(best.1);
    // Stand pieces upright (taller than wide) so shelves pack well.
    let a = if d.x > d.y {
        best.1 + std::f32::consts::FRAC_PI_2
    } else {
        best.1
    };
    let (s, c) = a.sin_cos();
    for (_, uv) in piece.iter_mut() {
        for p in uv.iter_mut() {
            *p = Vec2::new(c * p.x - s * p.y, s * p.x + c * p.y);
        }
    }
}

/// Packs pieces side by side into the 0..1 square, keeping their relative sizes.
pub fn pack(mut pieces: Vec<Vec<(usize, Vec<Vec2>)>>, margin: f32) -> Vec<(usize, Vec<Vec2>)> {
    pieces.retain(|p| !p.is_empty());
    let mut boxes: Vec<(Vec2, Vec2)> = Vec::new();
    for piece in &mut pieces {
        tighten(piece);
        let (mut lo, mut hi) = (Vec2::splat(f32::MAX), Vec2::splat(f32::MIN));
        for (_, uv) in piece.iter() {
            for p in uv {
                lo = lo.min(*p);
                hi = hi.max(*p);
            }
        }
        boxes.push((lo, (hi - lo).max(Vec2::splat(1e-6))));
    }
    let total: f32 = boxes.iter().map(|b| b.1.x * b.1.y).sum();
    let largest = boxes.iter().map(|b| b.1.x.max(b.1.y)).fold(0.0, f32::max);
    let gap = margin * total.sqrt().max(1e-6);
    // Try a few shelf widths and keep the squarest result.
    let mut order: Vec<usize> = (0..pieces.len()).collect();
    order.sort_by(|&a, &b| boxes[b].1.y.total_cmp(&boxes[a].1.y));
    let mut best: Option<(f32, Vec<Vec2>)> = None;
    for k in 0..8 {
        let width = (total.sqrt() * (1.0 + 0.1 * k as f32)).max(largest) + gap;
        let mut at = vec![Vec2::ZERO; pieces.len()];
        let (mut x, mut y, mut row_h, mut max_w) = (0.0f32, 0.0f32, 0.0f32, 0.0f32);
        for &i in &order {
            let size = boxes[i].1;
            if x > 0.0 && x + size.x > width {
                x = 0.0;
                y += row_h + gap;
                row_h = 0.0;
            }
            at[i] = Vec2::new(x, y);
            x += size.x + gap;
            row_h = row_h.max(size.y);
            max_w = max_w.max(x - gap);
        }
        let side = max_w.max(y + row_h);
        if best.as_ref().is_none_or(|b| side < b.0) {
            best = Some((side, at));
        }
    }
    let (side, at) = best.unwrap_or((1.0, Vec::new()));
    let scale = (1.0 - 2.0 * margin) / side.max(1e-6);
    let mut out = Vec::new();
    for (i, piece) in pieces.into_iter().enumerate() {
        let (lo, _) = boxes[i];
        for (f, uv) in piece {
            out.push((
                f,
                uv.into_iter()
                    .map(|p| (p - lo + at[i]) * scale + Vec2::splat(margin))
                    .collect(),
            ));
        }
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    fn all(m: &Mesh) -> Vec<usize> {
        (0..m.faces.len()).collect()
    }

    fn inside_unit(m: &Mesh) -> bool {
        m.uvs
            .iter()
            .flatten()
            .all(|p| (-1e-4..=1.0 + 1e-4).contains(&p.x) && (-1e-4..=1.0 + 1e-4).contains(&p.y))
    }

    /// Ratio of the largest to smallest (texture area / surface area) over the faces.
    fn stretch(m: &Mesh) -> f32 {
        let ratios: Vec<f32> = (0..m.faces.len())
            .map(|f| {
                let uv = &m.uvs[f];
                let mut a = 0.0;
                for k in 1..uv.len() - 1 {
                    a += (uv[k] - uv[0]).perp_dot(uv[k + 1] - uv[0]).abs() * 0.5;
                }
                a / m.face_area(f).max(1e-9)
            })
            .collect();
        let max = ratios.iter().copied().fold(0.0, f32::max);
        let min = ratios.iter().copied().fold(f32::MAX, f32::min);
        max / min.max(1e-9)
    }

    #[test]
    fn smart_project_a_cube_gives_six_even_pieces() {
        let mut m = Mesh::cube(2.0);
        m.smart_project(&all(&m), 66.0);
        assert!(m.has_uvs());
        assert!(inside_unit(&m));
        assert!(stretch(&m) < 1.05, "{}", stretch(&m));
    }

    #[test]
    fn unwrap_a_grid_is_flat_and_undistorted() {
        let mut m = Mesh::grid(2.0, 2.0, 6, 6);
        m.unwrap(&all(&m));
        assert!(m.has_uvs());
        assert!(inside_unit(&m));
        assert!(stretch(&m) < 1.05, "{}", stretch(&m));
    }

    #[test]
    fn unwrap_a_cylinder_with_a_seam_opens_it_up() {
        let mut m = Mesh::cylinder(1.0, 2.0, 16);
        // Open the side along one vertical edge and cut off the caps.
        let mut sel = HashSet::new();
        let p = m.positions.clone();
        let (a, b) = (0..p.len())
            .filter(|&i| p[i].x > 0.99 && p[i].y.abs() < 1e-3)
            .fold((None, None), |acc, i| {
                if acc.0.is_none() {
                    (Some(i), None)
                } else {
                    (acc.0, Some(i))
                }
            });
        sel.insert(a.unwrap() as u32);
        sel.insert(b.unwrap() as u32);
        m.mark_seams(&sel, true);
        let ring: HashSet<u32> = (0..p.len() as u32)
            .filter(|&i| m.positions[i as usize].z > 0.99)
            .collect();
        m.mark_seams(&ring, true);
        let ring: HashSet<u32> = (0..m.positions.len() as u32)
            .filter(|&i| m.positions[i as usize].z < -0.99)
            .collect();
        m.mark_seams(&ring, true);
        m.unwrap(&all(&m));
        assert!(m.has_uvs());
        assert!(inside_unit(&m));
        assert!(stretch(&m) < 1.3, "{}", stretch(&m));
    }

    #[test]
    fn closed_shapes_and_other_projections_still_work() {
        for mut m in [Mesh::uv_sphere(1.0, 16, 8), Mesh::cube(1.0)] {
            m.unwrap(&all(&m));
            assert!(m.has_uvs() && inside_unit(&m));
            m.cylinder_project(&all(&m));
            m.sphere_project(&all(&m));
            m.cube_project(&all(&m), 1.0);
            m.view_project(&all(&m), Mat4::IDENTITY);
            assert!(m.has_uvs());
        }
    }

    #[test]
    fn uvs_survive_subdivision_mirror_and_cleanup() {
        let mut m = Mesh::cube(2.0);
        m.reset_uvs(&all(&m));
        let s = m.catmull_clark();
        assert!(s.has_uvs());
        assert_eq!(s.uvs.len(), 24);
        let mut half = Mesh::cube(2.0);
        half.positions.iter_mut().for_each(|p| p.x = p.x.max(0.0));
        half.reset_uvs(&all(&half));
        let mut mirrored = half.mirrored_x(1e-3);
        assert!(mirrored.has_uvs());
        mirrored.clean_faces();
        assert!(mirrored.has_uvs());
    }

    #[test]
    fn edits_keep_the_uvs_of_untouched_faces() {
        let mut m = Mesh::cube(2.0);
        let all: Vec<usize> = (0..6).collect();
        m.smart_project(&all, 66.0);
        let old = m.clone();
        // Flip one face: the corners turn around, the coordinates go with them.
        let sel: HashSet<u32> = m.faces[0].iter().copied().collect();
        m.flip_faces(&sel);
        assert!(m.repair_uvs(&old));
        assert!(m.has_uvs());
        for f in 0..6 {
            for (c, &i) in m.faces[f].iter().enumerate() {
                let oc = old.faces[f].iter().position(|&x| x == i).unwrap();
                assert_eq!(m.uvs[f][c], old.uvs[f][oc]);
            }
        }
        // Extrude the top: old faces keep theirs, new ones get coordinates too.
        let old = m.clone();
        let top = (0..6).find(|&f| m.face_normal(f).z > 0.9).unwrap();
        let sel: HashSet<u32> = m.faces[top].iter().copied().collect();
        m.extrude(&sel, 1.0);
        assert!(!m.has_uvs());
        assert!(m.repair_uvs(&old));
        assert!(m.has_uvs());
        for f in 0..6 {
            if f != top {
                assert!(m.faces.contains(&old.faces[f]));
            }
        }
        let kept = (0..m.faces.len())
            .filter(|&f| {
                old.faces
                    .iter()
                    .position(|of| *of == m.faces[f])
                    .is_some_and(|of| old.uvs[of] == m.uvs[f])
            })
            .count();
        assert!(kept >= 5, "{kept}");
        // Undo-like restore of consistent coordinates is left alone.
        let mut back = old.clone();
        assert!(!back.repair_uvs(&m));
    }
}

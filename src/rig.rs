//! Rigging: armatures (bones), vertex groups and skinning, automatic weights, inverse
//! kinematics and shape keys.
//!
//! Bones follow Blender's conventions: a bone points along its local +Y axis from head to tail,
//! `roll` turns it around that axis, and its pose is a transform in the bone's own space (so an
//! empty pose is the rest pose). Vertex groups are matched to bones by name.

use crate::anim::Key;
use crate::mesh::Mesh;
use crate::scene::Transform;
use glam::{Mat4, Quat, Vec3};
use serde::{Deserialize, Serialize};
use std::collections::{HashMap, HashSet};
use std::sync::atomic::{AtomicU64, Ordering};

static REV: AtomicU64 = AtomicU64::new(1);

/// A number never handed out before: marks a new state of weights or shapes for caches.
pub fn next_rev() -> u64 {
    REV.fetch_add(1, Ordering::Relaxed)
}

/// Inverse kinematics on a bone: the chain ending in this bone bends so that its tip reaches
/// the head of the `target` bone.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Ik {
    pub target: usize,
    /// How many bones bend (this one and its parents); 0 = all the way to the root.
    pub chain: u32,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct Bone {
    pub name: String,
    /// Rest position in the armature's space.
    pub head: Vec3,
    pub tail: Vec3,
    /// Turn around the bone's axis, radians.
    pub roll: f32,
    pub parent: Option<usize>,
    /// The head sits on the parent's tail.
    pub connected: bool,
    /// Moves the mesh (control bones such as IK targets don't).
    pub deform: bool,
    /// Pose relative to the rest position, in the bone's space.
    pub pose: Transform,
    pub keys: Vec<Key>,
    pub ik: Option<Ik>,
}

impl Default for Bone {
    fn default() -> Self {
        Self {
            name: "Bone".into(),
            head: Vec3::ZERO,
            tail: Vec3::Z,
            roll: 0.0,
            parent: None,
            connected: false,
            deform: true,
            pose: Transform::default(),
            keys: Vec::new(),
            ik: None,
        }
    }
}

impl Bone {
    pub fn length(&self) -> f32 {
        (self.tail - self.head).length()
    }

    /// Bone space to armature space at rest.
    pub fn rest_matrix(&self) -> Mat4 {
        Mat4::from_rotation_translation(bone_rotation(self.head, self.tail, self.roll), self.head)
    }
}

/// The rotation that turns +Y into the bone's direction, then rolls it.
pub fn bone_rotation(head: Vec3, tail: Vec3, roll: f32) -> Quat {
    let dir = (tail - head).normalize_or(Vec3::Y);
    let q = Quat::from_rotation_arc(Vec3::Y, dir);
    (Quat::from_axis_angle(dir, roll) * q).normalize()
}

/// The roll that makes a bone along `dir` have `x` as its X axis.
pub fn roll_for(dir: Vec3, x: Vec3) -> f32 {
    let dir = dir.normalize_or(Vec3::Y);
    let x0 = Quat::from_rotation_arc(Vec3::Y, dir) * Vec3::X;
    let x = (x - dir * x.dot(dir)).normalize_or(x0);
    dir.dot(x0.cross(x)).atan2(x0.dot(x))
}

/// Swaps left and right in a name: `Arm.L` ↔ `Arm.R`, `hand_l` ↔ `hand_r`, `LeftLeg` ↔ `RightLeg`.
/// Names without a side come back unchanged.
pub fn flip_name(name: &str) -> String {
    for (a, b) in [
        (".L", ".R"),
        ("_L", "_R"),
        ("-L", "-R"),
        (".l", ".r"),
        ("_l", "_r"),
        ("-l", "-r"),
    ] {
        if let Some(base) = name.strip_suffix(a) {
            return format!("{base}{b}");
        }
        if let Some(base) = name.strip_suffix(b) {
            return format!("{base}{a}");
        }
    }
    for (a, b) in [("Left", "Right"), ("left", "right"), ("LEFT", "RIGHT")] {
        if name.contains(a) {
            return name.replacen(a, b, 1);
        }
        if name.contains(b) {
            return name.replacen(b, a, 1);
        }
    }
    name.to_string()
}

/// A pose mirrored across the X axis (for the bone on the other side).
pub fn flip_pose(t: &Transform) -> Transform {
    let q = t.rotation;
    Transform {
        location: Vec3::new(-t.location.x, t.location.y, t.location.z),
        rotation: Quat::from_xyzw(q.x, -q.y, -q.z, q.w).normalize(),
        scale: t.scale,
    }
}

#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct Armature {
    pub bones: Vec<Bone>,
}

/// The eight triangles of a bone's octahedron, by corner (0 head, 1–4 ring, 5 tail).
const OCTA: [[u32; 3]; 8] = [
    [0, 2, 1],
    [0, 3, 2],
    [0, 4, 3],
    [0, 1, 4],
    [5, 1, 2],
    [5, 2, 3],
    [5, 3, 4],
    [5, 4, 1],
];

impl Armature {
    /// One bone standing up from the origin.
    pub fn single() -> Self {
        Self {
            bones: vec![Bone::default()],
        }
    }

    /// A simple human skeleton (1.8 m, facing -Y) with left and right bones named .L/.R.
    pub fn human() -> Self {
        let mut a = Armature::default();
        let v = Vec3::new;
        let hips = a.add("Hips", v(0.0, 0.0, 0.98), v(0.0, 0.0, 1.12), None, false);
        let spine = a.add(
            "Spine",
            v(0.0, 0.0, 1.12),
            v(0.0, 0.0, 1.3),
            Some(hips),
            true,
        );
        let chest = a.add(
            "Chest",
            v(0.0, 0.0, 1.3),
            v(0.0, 0.0, 1.47),
            Some(spine),
            true,
        );
        let neck = a.add(
            "Neck",
            v(0.0, 0.0, 1.47),
            v(0.0, -0.01, 1.58),
            Some(chest),
            true,
        );
        a.add(
            "Head",
            v(0.0, -0.01, 1.58),
            v(0.0, -0.01, 1.8),
            Some(neck),
            true,
        );
        let sh = a.add(
            "Shoulder.L",
            v(0.03, -0.01, 1.43),
            v(0.17, 0.01, 1.45),
            Some(chest),
            false,
        );
        let up = a.add(
            "UpperArm.L",
            v(0.17, 0.01, 1.45),
            v(0.43, 0.03, 1.4),
            Some(sh),
            true,
        );
        let fo = a.add(
            "Forearm.L",
            v(0.43, 0.03, 1.4),
            v(0.68, 0.0, 1.36),
            Some(up),
            true,
        );
        a.add(
            "Hand.L",
            v(0.68, 0.0, 1.36),
            v(0.79, 0.0, 1.35),
            Some(fo),
            true,
        );
        let th = a.add(
            "Thigh.L",
            v(0.1, 0.0, 0.96),
            v(0.11, -0.03, 0.53),
            Some(hips),
            false,
        );
        let sn = a.add(
            "Shin.L",
            v(0.11, -0.03, 0.53),
            v(0.11, 0.03, 0.1),
            Some(th),
            true,
        );
        let ft = a.add(
            "Foot.L",
            v(0.11, 0.03, 0.1),
            v(0.11, -0.1, 0.03),
            Some(sn),
            true,
        );
        a.add(
            "Toe.L",
            v(0.11, -0.1, 0.03),
            v(0.11, -0.17, 0.02),
            Some(ft),
            true,
        );
        a.symmetrize(None);
        a
    }

    pub fn find(&self, name: &str) -> Option<usize> {
        self.bones.iter().position(|b| b.name == name)
    }

    pub fn unique_name(&self, base: &str) -> String {
        let base = base.trim();
        let base = if base.is_empty() { "Bone" } else { base };
        if self.find(base).is_none() {
            return base.to_string();
        }
        // Keep a side suffix at the end: Arm.L -> Arm.001.L
        let (stem, side) = match base.rfind(['.', '_']) {
            Some(i) if matches!(&base[i + 1..], "L" | "R" | "l" | "r") => base.split_at(i),
            _ => (base, ""),
        };
        let stem = stem.trim_end_matches(|c: char| c.is_ascii_digit() || c == '.');
        let stem = if stem.is_empty() { "Bone" } else { stem };
        (1..)
            .map(|i| format!("{stem}.{i:03}{side}"))
            .find(|n| self.find(n).is_none())
            .unwrap()
    }

    pub fn add(
        &mut self,
        name: &str,
        head: Vec3,
        tail: Vec3,
        parent: Option<usize>,
        connected: bool,
    ) -> usize {
        let name = self.unique_name(name);
        self.bones.push(Bone {
            name,
            head,
            tail,
            parent,
            connected: connected && parent.is_some(),
            ..Default::default()
        });
        self.bones.len() - 1
    }

    /// A new bone growing out of the tail of bone `i`, in the same direction.
    pub fn extrude(&mut self, i: usize) -> usize {
        let b = &self.bones[i];
        let dir = (b.tail - b.head).normalize_or(Vec3::Z);
        let len = b.length().max(0.05);
        let (tail, roll, name) = (b.tail, b.roll, b.name.clone());
        let n = self.add(&name, tail, tail + dir * len, Some(i), true);
        self.bones[n].roll = roll;
        n
    }

    /// Splits bone `i` into `cuts + 1` connected pieces.
    pub fn subdivide(&mut self, i: usize, cuts: u32) {
        let cuts = cuts.clamp(1, 16) as usize;
        let (head, tail) = (self.bones[i].head, self.bones[i].tail);
        let children: Vec<usize> = (0..self.bones.len())
            .filter(|&c| self.bones[c].parent == Some(i))
            .collect();
        let point = |k: usize| head.lerp(tail, k as f32 / (cuts + 1) as f32);
        self.bones[i].tail = point(1);
        let mut last = i;
        for k in 1..=cuts {
            let name = self.bones[i].name.clone();
            let n = self.add(&name, point(k), point(k + 1), Some(last), true);
            self.bones[n].roll = self.bones[i].roll;
            self.bones[n].deform = self.bones[i].deform;
            last = n;
        }
        for c in children {
            self.bones[c].parent = Some(last);
        }
    }

    /// Removes bones; their children move up to the next parent that stays.
    pub fn remove(&mut self, del: &HashSet<usize>) {
        if del.is_empty() {
            return;
        }
        let n = self.bones.len();
        let mut new_index = vec![None; n];
        let mut k = 0;
        for (i, slot) in new_index.iter_mut().enumerate() {
            if !del.contains(&i) {
                *slot = Some(k);
                k += 1;
            }
        }
        let mut kept = Vec::with_capacity(k);
        for i in 0..n {
            if del.contains(&i) {
                continue;
            }
            let mut b = self.bones[i].clone();
            // Climb past removed parents.
            let mut p = b.parent;
            let mut steps = 0;
            while let Some(pi) = p.filter(|&pi| pi < n && del.contains(&pi)) {
                p = self.bones[pi].parent;
                b.connected = false;
                steps += 1;
                if steps > n {
                    p = None;
                    break;
                }
            }
            b.parent = p.and_then(|pi| new_index.get(pi).copied().flatten());
            if let Some(ik) = &mut b.ik {
                match new_index.get(ik.target).copied().flatten() {
                    Some(t) => ik.target = t,
                    None => b.ik = None,
                }
            }
            kept.push(b);
        }
        self.bones = kept;
    }

    /// Children's heads follow their parents' tails where they are connected.
    pub fn fix_connected(&mut self) {
        for i in self.order() {
            if let Some(p) = self.bones[i].parent.filter(|&p| p < self.bones.len()) {
                if self.bones[i].connected {
                    self.bones[i].head = self.bones[p].tail;
                }
            }
        }
    }

    /// Makes the bones on the right match the ones on the left (or the other way round when
    /// `from_right`), creating the missing ones. `only` limits it to some source bones.
    /// Returns how many bones were made or changed.
    pub fn symmetrize(&mut self, only: Option<&HashSet<usize>>) -> usize {
        let mut done = 0;
        let sources: Vec<usize> = (0..self.bones.len())
            .filter(|&i| only.is_none_or(|s| s.contains(&i)))
            .filter(|&i| flip_name(&self.bones[i].name) != self.bones[i].name)
            .collect();
        let mut pairs = Vec::new();
        for &i in &sources {
            let name = flip_name(&self.bones[i].name);
            let b = &self.bones[i];
            let mirror = |p: Vec3| Vec3::new(-p.x, p.y, p.z);
            let (head, tail, roll, deform) = (mirror(b.head), mirror(b.tail), -b.roll, b.deform);
            let connected = b.connected;
            let j = match self.find(&name) {
                Some(j) => j,
                None => {
                    self.bones.push(Bone {
                        name,
                        ..Default::default()
                    });
                    self.bones.len() - 1
                }
            };
            let t = &mut self.bones[j];
            t.head = head;
            t.tail = tail;
            t.roll = roll;
            t.deform = deform;
            t.connected = connected;
            pairs.push((i, j));
            done += 1;
        }
        // Parents: the mirrored parent if there is one, else the same parent.
        for (i, j) in pairs {
            let parent = self.bones[i].parent.map(|p| {
                let pn = flip_name(&self.bones[p].name);
                self.find(&pn).unwrap_or(p)
            });
            self.bones[j].parent = parent.filter(|&p| p != j);
            if self.bones[j].parent.is_none() {
                self.bones[j].connected = false;
            }
        }
        done
    }

    /// Bone indices with every parent before its children.
    pub fn order(&self) -> Vec<usize> {
        let n = self.bones.len();
        let depth = |mut i: usize| {
            let mut d = 0;
            while let Some(p) = self.bones[i].parent.filter(|&p| p < n) {
                d += 1;
                i = p;
                if d > n {
                    break;
                }
            }
            d
        };
        let mut o: Vec<(usize, usize)> = (0..n).map(|i| (depth(i), i)).collect();
        o.sort();
        o.into_iter().map(|(_, i)| i).collect()
    }

    /// Is `a` the same as `b` or one of its parents?
    pub fn is_ancestor(&self, a: usize, b: usize) -> bool {
        let mut cur = Some(b);
        let mut steps = 0;
        while let Some(i) = cur.filter(|&i| i < self.bones.len()) {
            if i == a {
                return true;
            }
            cur = self.bones[i].parent;
            steps += 1;
            if steps > self.bones.len() {
                return false;
            }
        }
        false
    }

    /// The bones an IK on `tip` bends: the tip, then its parents.
    pub fn chain(&self, tip: usize, len: u32) -> Vec<usize> {
        let n = self.bones.len();
        let max = if len == 0 { n } else { (len as usize).min(n) };
        let mut out = Vec::new();
        let mut cur = Some(tip);
        while let Some(i) = cur.filter(|&i| i < n) {
            if out.len() >= max || out.contains(&i) {
                break;
            }
            out.push(i);
            cur = self.bones[i].parent;
        }
        out
    }

    pub fn rest(&self) -> Vec<Mat4> {
        self.bones.iter().map(|b| b.rest_matrix()).collect()
    }

    /// Where bone `i` would be with its own pose cleared, given the posed matrices of the rest.
    fn base(&self, i: usize, rest: &[Mat4], m: &[Mat4]) -> Mat4 {
        match self.bones[i].parent.filter(|&p| p < self.bones.len()) {
            Some(p) => m[p] * rest[p].inverse() * rest[i],
            None => rest[i],
        }
    }

    /// Bone space to armature space of bone `i` with its own pose cleared, given posed matrices.
    pub fn base_of(&self, i: usize, posed: &[Mat4]) -> Mat4 {
        self.base(i, &self.rest(), posed)
    }

    /// Bends `chain` (tip first) so the tip of `tip` reaches `target` (armature space), and keeps
    /// the result as the pose.
    pub fn reach(&mut self, tip: usize, chain: &[usize], target: Vec3) {
        let rest = self.rest();
        let order = self.order();
        let mut poses: Vec<Transform> = self.bones.iter().map(|b| b.pose.clone()).collect();
        let mut m = self.fk(&poses, &rest, &order);
        let len = self.bones[tip].length();
        for _ in 0..12 {
            for &j in chain {
                let tip_pt = m[tip].transform_point3(Vec3::Y * len);
                let joint = m[j].w_axis.truncate();
                let (a, b) = (tip_pt - joint, target - joint);
                if a.length_squared() < 1e-12 || b.length_squared() < 1e-12 {
                    continue;
                }
                let r = Quat::from_rotation_arc(a.normalize(), b.normalize());
                let nw = Mat4::from_translation(joint)
                    * Mat4::from_quat(r)
                    * Mat4::from_translation(-joint)
                    * m[j];
                let local = self.base(j, &rest, &m).inverse() * nw;
                let (_, rot, _) = local.to_scale_rotation_translation();
                if rot.is_finite() {
                    poses[j].rotation = rot.normalize();
                }
                m = self.fk(&poses, &rest, &order);
            }
            if m[tip].transform_point3(Vec3::Y * len).distance(target) < 1e-4 {
                break;
            }
        }
        for (b, p) in self.bones.iter_mut().zip(poses) {
            b.pose = p;
        }
    }

    fn fk(&self, poses: &[Transform], rest: &[Mat4], order: &[usize]) -> Vec<Mat4> {
        let mut m = vec![Mat4::IDENTITY; self.bones.len()];
        for &i in order {
            m[i] = self.base(i, rest, &m) * poses[i].matrix();
        }
        m
    }

    /// Bone space to armature space for every bone in its current pose (IK solved).
    pub fn posed(&self) -> Vec<Mat4> {
        let rest = self.rest();
        let order = self.order();
        let mut poses: Vec<Transform> = self.bones.iter().map(|b| b.pose.clone()).collect();
        let mut m = self.fk(&poses, &rest, &order);
        let iks: Vec<(usize, Ik, Vec<usize>)> = self
            .bones
            .iter()
            .enumerate()
            .filter_map(|(i, b)| {
                let ik = b.ik.clone()?;
                if ik.target >= self.bones.len() {
                    return None;
                }
                let chain = self.chain(i, ik.chain);
                // A target that hangs off its own chain would chase itself.
                if chain.iter().any(|&c| self.is_ancestor(c, ik.target)) {
                    return None;
                }
                Some((i, ik, chain))
            })
            .collect();
        if iks.is_empty() {
            return m;
        }
        for _ in 0..16 {
            let mut moved = 0.0f32;
            for (tip, ik, chain) in &iks {
                let len = self.bones[*tip].length();
                for &j in chain {
                    let target = m[ik.target].w_axis.truncate();
                    let tip_pt = m[*tip].transform_point3(Vec3::Y * len);
                    let joint = m[j].w_axis.truncate();
                    let (a, b) = (tip_pt - joint, target - joint);
                    if a.length_squared() < 1e-12 || b.length_squared() < 1e-12 {
                        continue;
                    }
                    let r = Quat::from_rotation_arc(a.normalize(), b.normalize());
                    if r.w.abs() > 0.999_999 {
                        continue;
                    }
                    let nw = Mat4::from_translation(joint)
                        * Mat4::from_quat(r)
                        * Mat4::from_translation(-joint)
                        * m[j];
                    let local = self.base(j, &rest, &m).inverse() * nw;
                    let (_, rot, _) = local.to_scale_rotation_translation();
                    if rot.is_finite() {
                        poses[j].rotation = rot.normalize();
                    }
                    m = self.fk(&poses, &rest, &order);
                }
                let tip_pt = m[*tip].transform_point3(Vec3::Y * len);
                moved = moved.max(tip_pt.distance(m[ik.target].w_axis.truncate()));
            }
            if moved < 1e-4 {
                break;
            }
        }
        m
    }

    /// Rest-to-pose matrices (armature space) that move the mesh.
    pub fn skin_matrices(&self) -> Vec<Mat4> {
        let rest = self.rest();
        self.posed()
            .iter()
            .zip(&rest)
            .map(|(p, r)| *p * r.inverse())
            .collect()
    }

    /// Head and tail of every bone in its pose (armature space).
    pub fn posed_points(&self, posed: &[Mat4]) -> Vec<(Vec3, Vec3)> {
        self.bones
            .iter()
            .zip(posed)
            .map(|(b, m)| {
                (
                    m.transform_point3(Vec3::ZERO),
                    m.transform_point3(Vec3::Y * b.length()),
                )
            })
            .collect()
    }

    /// The six corners of bone `i`'s octahedron: head, the ring, tail.
    pub fn octahedron(&self, i: usize, m: Mat4) -> [Vec3; 6] {
        let len = self.bones[i].length();
        let r = len * 0.1;
        let y = len * 0.1;
        [
            Vec3::ZERO,
            Vec3::new(r, y, 0.0),
            Vec3::new(0.0, y, r),
            Vec3::new(-r, y, 0.0),
            Vec3::new(0.0, y, -r),
            Vec3::new(0.0, len, 0.0),
        ]
        .map(|p| m.transform_point3(p))
    }

    /// Solid octahedra for the bones (what is drawn and tapped in Object Mode).
    pub fn display_mesh(&self, posed: &[Mat4]) -> Mesh {
        let mut mesh = Mesh::default();
        for (i, &m) in posed.iter().enumerate().take(self.bones.len()) {
            let base = mesh.positions.len() as u32;
            mesh.positions.extend(self.octahedron(i, m));
            for t in OCTA {
                mesh.faces.push(t.iter().map(|&k| base + k).collect());
            }
        }
        if mesh.positions.is_empty() {
            // Keep something to tap.
            mesh.positions = vec![Vec3::ZERO, Vec3::X * 0.01, Vec3::Y * 0.01];
            mesh.faces = vec![vec![0, 1, 2]];
        }
        mesh
    }

    /// Edges of the octahedron, for outlines.
    pub fn octa_edges() -> [(usize, usize); 12] {
        [
            (0, 1),
            (0, 2),
            (0, 3),
            (0, 4),
            (5, 1),
            (5, 2),
            (5, 3),
            (5, 4),
            (1, 2),
            (2, 3),
            (3, 4),
            (4, 1),
        ]
    }

    /// Makes the current pose the new rest position and clears the pose.
    pub fn apply_pose_as_rest(&mut self) {
        let posed = self.posed();
        for (i, b) in self.bones.iter_mut().enumerate() {
            let m = posed[i];
            let len = b.length() * m.transform_vector3(Vec3::Y).length();
            let head = m.transform_point3(Vec3::ZERO);
            let dir = m.transform_vector3(Vec3::Y).normalize_or(Vec3::Z);
            b.head = head;
            b.tail = head + dir * len;
            b.roll = roll_for(dir, m.transform_vector3(Vec3::X));
            b.pose = Transform::default();
        }
    }

    /// Poses every keyed bone for `frame`; true if any has keys.
    pub fn apply_animation(&mut self, frame: f32) -> bool {
        let mut any = false;
        for b in &mut self.bones {
            if let Some(t) = crate::anim::sample(&b.keys, frame) {
                b.pose = t;
                any = true;
            }
        }
        any
    }

    /// Copies the pose of each bone to its mirror bone, flipped (for the given bones).
    pub fn mirror_pose(&mut self, from: &HashSet<usize>) -> usize {
        let mut n = 0;
        let poses: Vec<(usize, Transform)> = from
            .iter()
            .filter(|&&i| i < self.bones.len())
            .filter_map(|&i| {
                let j = self.find(&flip_name(&self.bones[i].name))?;
                Some((j, flip_pose(&self.bones[i].pose)))
            })
            .collect();
        for (j, t) in poses {
            self.bones[j].pose = t;
            n += 1;
        }
        n
    }
}

// ----------------------------------------------------------------------
// Vertex groups and shape keys

/// Stores mostly-zero arrays as their non-zero entries.
mod sparse {
    use serde::{Deserialize, Deserializer, Serialize, Serializer};

    #[derive(Serialize, Deserialize)]
    struct Sparse<T> {
        n: usize,
        i: Vec<u32>,
        v: Vec<T>,
    }

    #[allow(clippy::ptr_arg)]
    pub fn serialize<T, S>(w: &Vec<T>, s: S) -> Result<S::Ok, S::Error>
    where
        T: Serialize + Default + PartialEq + Copy,
        S: Serializer,
    {
        let zero = T::default();
        let mut sp = Sparse {
            n: w.len(),
            i: Vec::new(),
            v: Vec::new(),
        };
        for (i, &x) in w.iter().enumerate() {
            if x != zero {
                sp.i.push(i as u32);
                sp.v.push(x);
            }
        }
        sp.serialize(s)
    }

    pub fn deserialize<'de, T, D>(d: D) -> Result<Vec<T>, D::Error>
    where
        T: Deserialize<'de> + Default + Copy,
        D: Deserializer<'de>,
    {
        let sp = Sparse::<T>::deserialize(d)?;
        let mut w = vec![T::default(); sp.n.min(50_000_000)];
        for (i, v) in sp.i.into_iter().zip(sp.v) {
            if let Some(x) = w.get_mut(i as usize) {
                *x = v;
            }
        }
        Ok(w)
    }
}

/// A named weight per vertex (0..1), matched to the bone of the same name.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct Group {
    pub name: String,
    #[serde(with = "sparse")]
    pub w: Vec<f32>,
}

#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize)]
pub struct ValueKey {
    pub frame: i32,
    pub value: f32,
}

/// A stored change of shape, blended in by `value` (0 = basis, 1 = full).
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct ShapeKey {
    pub name: String,
    #[serde(with = "sparse")]
    pub delta: Vec<Vec3>,
    pub value: f32,
    pub mute: bool,
    pub keys: Vec<ValueKey>,
}

impl Default for ShapeKey {
    fn default() -> Self {
        Self {
            name: "Key".into(),
            delta: Vec::new(),
            value: 0.0,
            mute: false,
            keys: Vec::new(),
        }
    }
}

/// Value of a keyed number at `frame` (smooth between keys).
pub fn sample_value(keys: &[ValueKey], frame: f32) -> Option<f32> {
    let first = keys.first()?;
    let last = keys.last()?;
    if frame <= first.frame as f32 {
        return Some(first.value);
    }
    if frame >= last.frame as f32 {
        return Some(last.value);
    }
    let i = keys.partition_point(|k| k.frame as f32 <= frame) - 1;
    let (a, b) = (keys[i], keys[i + 1]);
    let u = (frame - a.frame as f32) / (b.frame - a.frame).max(1) as f32;
    let u = u * u * (3.0 - 2.0 * u);
    Some(a.value + (b.value - a.value) * u)
}

/// Adds or replaces a key; keys stay sorted.
pub fn insert_value(keys: &mut Vec<ValueKey>, frame: i32, value: f32) {
    match keys.binary_search_by_key(&frame, |k| k.frame) {
        Ok(i) => keys[i].value = value,
        Err(i) => keys.insert(i, ValueKey { frame, value }),
    }
}

/// Everything rigging adds to a mesh object.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct Rig {
    /// The armature object that deforms this mesh (Armature modifier).
    pub armature: Option<u64>,
    pub groups: Vec<Group>,
    pub active_group: usize,
    pub shapes: Vec<ShapeKey>,
    /// The selected shape key; None = Basis.
    pub active_shape: Option<usize>,
    /// While a shape key is edited the mesh holds its shape and `stash` the basis.
    pub shape_edit: Option<usize>,
    pub stash: Vec<Vec3>,
    /// Changes whenever weights or shapes do (for caches; not saved).
    #[serde(skip)]
    pub rev: u64,
}

impl Rig {
    pub fn is_empty(&self) -> bool {
        self.armature.is_none() && self.groups.is_empty() && self.shapes.is_empty()
    }

    /// Marks weights or shapes as changed.
    pub fn touch(&mut self) {
        self.rev = next_rev();
    }

    pub fn group(&self, name: &str) -> Option<usize> {
        self.groups.iter().position(|g| g.name == name)
    }

    /// The group with this name, made (empty) if missing.
    pub fn ensure_group(&mut self, name: &str, n: usize) -> usize {
        if let Some(i) = self.group(name) {
            self.groups[i].w.resize(n, 0.0);
            return i;
        }
        self.groups.push(Group {
            name: name.to_string(),
            w: vec![0.0; n],
        });
        self.touch();
        self.groups.len() - 1
    }

    pub fn unique_group_name(&self, base: &str) -> String {
        if self.group(base).is_none() {
            return base.to_string();
        }
        (1..)
            .map(|i| format!("{base}.{i:03}"))
            .find(|n| self.group(n).is_none())
            .unwrap()
    }

    pub fn unique_shape_name(&self, base: &str) -> String {
        let taken = |n: &str| self.shapes.iter().any(|s| s.name == n) || n == "Basis";
        if !taken(base) {
            return base.to_string();
        }
        (1..)
            .map(|i| format!("{base} {i}"))
            .find(|n| !taken(n))
            .unwrap()
    }

    /// Makes every array as long as the vertex count.
    pub fn fit(&mut self, n: usize) {
        for g in &mut self.groups {
            g.w.resize(n, 0.0);
        }
        for s in &mut self.shapes {
            s.delta.resize(n, Vec3::ZERO);
        }
        if self.shape_edit.is_some() && self.stash.len() != n {
            self.stash.resize(n, Vec3::ZERO);
        }
    }

    /// Do the arrays match `n` vertices?
    pub fn fits(&self, n: usize) -> bool {
        self.groups.iter().all(|g| g.w.len() == n)
            && self.shapes.iter().all(|s| s.delta.len() == n)
            && (self.shape_edit.is_none() || self.stash.len() == n)
    }

    /// Adds the shape keys to the basis positions.
    pub fn mix_shapes(&self, positions: &mut [Vec3]) {
        if self.shape_edit.is_some() {
            return;
        }
        for s in &self.shapes {
            if s.mute || s.value == 0.0 {
                continue;
            }
            for (p, d) in positions.iter_mut().zip(&s.delta) {
                *p += *d * s.value;
            }
        }
    }

    /// New shape key; with `from_mix` it starts as the current blend of the others.
    pub fn add_shape(&mut self, name: &str, n: usize, from_mix: bool) -> usize {
        let mut delta = vec![Vec3::ZERO; n];
        if from_mix {
            self.mix_shapes(&mut delta);
        }
        let name = self.unique_shape_name(name);
        self.shapes.push(ShapeKey {
            name,
            delta,
            value: 0.0,
            ..Default::default()
        });
        self.touch();
        self.shapes.len() - 1
    }

    /// Starts editing shape key `k`: the mesh takes its shape, the basis waits in `stash`.
    pub fn begin_shape_edit(&mut self, positions: &mut [Vec3], k: usize) {
        self.end_shape_edit(positions);
        if k >= self.shapes.len() {
            return;
        }
        self.fit(positions.len());
        self.stash = positions.to_vec();
        for (p, d) in positions.iter_mut().zip(&self.shapes[k].delta) {
            *p += *d;
        }
        self.shape_edit = Some(k);
        self.touch();
    }

    /// Stores the edited shape back into its key and puts the basis back into the mesh.
    pub fn end_shape_edit(&mut self, positions: &mut [Vec3]) {
        let Some(k) = self.shape_edit.take() else {
            return;
        };
        let stash = std::mem::take(&mut self.stash);
        if stash.len() == positions.len() {
            if let Some(s) = self.shapes.get_mut(k) {
                s.delta = positions.iter().zip(&stash).map(|(p, b)| *p - *b).collect();
            }
            positions.copy_from_slice(&stash);
        }
        self.touch();
    }

    /// Animates shape values; true if any is keyed.
    pub fn apply_animation(&mut self, frame: f32) -> bool {
        let mut any = false;
        for s in &mut self.shapes {
            if let Some(v) = sample_value(&s.keys, frame) {
                if s.value != v {
                    s.value = v;
                    self.rev = next_rev();
                }
                any = true;
            }
        }
        any
    }

    /// Carries weights and shapes over to a changed mesh. `map[j]` is the old vertex the new
    /// vertex `j` came from.
    pub fn remap(&mut self, map: &[usize], old: &[Vec3], new: &[Vec3]) {
        let get = |v: &[f32], j: usize| v.get(map[j]).copied().unwrap_or(0.0);
        for g in &mut self.groups {
            g.w = (0..map.len()).map(|j| get(&g.w, j)).collect();
        }
        for s in &mut self.shapes {
            s.delta = (0..map.len())
                .map(|j| s.delta.get(map[j]).copied().unwrap_or(Vec3::ZERO))
                .collect();
        }
        if self.shape_edit.is_some() {
            self.stash = (0..map.len())
                .map(|j| {
                    let o = map[j];
                    match (self.stash.get(o), old.get(o)) {
                        (Some(&b), Some(&p)) => b + (new[j] - p),
                        _ => new[j],
                    }
                })
                .collect();
        }
        self.touch();
    }
}

/// For each vertex of `new`, the vertex of `old` it most likely is: the same index if it did not
/// move, else one at exactly the same place, else the nearest one.
pub fn vertex_map(old: &[Vec3], new: &[Vec3]) -> Vec<usize> {
    if old.is_empty() {
        return vec![0; new.len()];
    }
    let key = |p: Vec3| (p.x.to_bits(), p.y.to_bits(), p.z.to_bits());
    let mut exact: HashMap<(u32, u32, u32), usize> = HashMap::new();
    for (i, &p) in old.iter().enumerate() {
        exact.entry(key(p)).or_insert(i);
    }
    // A coarse grid for nearest lookups.
    let (mut lo, mut hi) = (old[0], old[0]);
    for &p in old {
        lo = lo.min(p);
        hi = hi.max(p);
    }
    let cell = ((hi - lo).max_element() / (old.len() as f32).cbrt().max(1.0)).max(1e-6);
    let cell_of = |p: Vec3| {
        let c = ((p - lo) / cell).floor();
        (c.x as i32, c.y as i32, c.z as i32)
    };
    let mut grid: HashMap<(i32, i32, i32), Vec<usize>> = HashMap::new();
    for (i, &p) in old.iter().enumerate() {
        grid.entry(cell_of(p)).or_default().push(i);
    }
    let nearest = |p: Vec3| -> usize {
        let c = cell_of(p);
        let mut best = (f32::MAX, 0usize);
        for r in 0..64i32 {
            for dx in -r..=r {
                for dy in -r..=r {
                    for dz in -r..=r {
                        if dx.abs().max(dy.abs()).max(dz.abs()) != r {
                            continue;
                        }
                        if let Some(list) = grid.get(&(c.0 + dx, c.1 + dy, c.2 + dz)) {
                            for &i in list {
                                let d = old[i].distance_squared(p);
                                if d < best.0 {
                                    best = (d, i);
                                }
                            }
                        }
                    }
                }
            }
            // Anything in a further ring is at least r cells away.
            if best.0 < (r as f32 * cell).powi(2) {
                break;
            }
        }
        if best.0 == f32::MAX {
            old.iter()
                .enumerate()
                .min_by(|a, b| a.1.distance_squared(p).total_cmp(&b.1.distance_squared(p)))
                .map_or(0, |(i, _)| i)
        } else {
            best.1
        }
    };
    new.iter()
        .enumerate()
        .map(|(j, &p)| {
            if old.get(j) == Some(&p) {
                j
            } else if let Some(&i) = exact.get(&key(p)) {
                i
            } else {
                nearest(p)
            }
        })
        .collect()
}

/// Moves vertices with their bones (linear blend skinning). `mats[g]` is the matrix for group
/// `g` (mesh space), or None if no deforming bone has its name.
pub fn deform(positions: &mut [Vec3], groups: &[Group], mats: &[Option<Mat4>]) {
    let n = positions.len();
    let mut acc = vec![Vec3::ZERO; n];
    let mut total = vec![0.0f32; n];
    for (g, m) in groups.iter().zip(mats) {
        let Some(m) = m else { continue };
        for (i, &w) in g.w.iter().enumerate().take(n) {
            if w > 0.0 {
                acc[i] += m.transform_point3(positions[i]) * w;
                total[i] += w;
            }
        }
    }
    for i in 0..n {
        if total[i] > 1e-6 {
            positions[i] = acc[i] / total[i];
        }
    }
}

/// Group weights for a mesh mirrored with `Mesh::mirrored_x`: the new vertices take the weights
/// of their originals in the group of the other side (`Arm.L` → `Arm.R`).
pub fn mirror_groups(groups: &[Group], positions: &[Vec3], merge: f32) -> Vec<Group> {
    let other: Vec<usize> = groups
        .iter()
        .enumerate()
        .map(|(i, g)| {
            let f = flip_name(&g.name);
            groups.iter().position(|h| h.name == f).unwrap_or(i)
        })
        .collect();
    let mut out: Vec<Group> = groups.to_vec();
    for g in &mut out {
        g.w.resize(positions.len(), 0.0);
    }
    for (i, &p) in positions.iter().enumerate() {
        if p.x.abs() <= merge {
            continue;
        }
        for g in &mut out {
            g.w.push(0.0);
        }
        for (gi, g) in groups.iter().enumerate() {
            let w = g.w.get(i).copied().unwrap_or(0.0);
            if w != 0.0 {
                if let Some(x) = out[other[gi]].w.last_mut() {
                    *x += w;
                }
            }
        }
    }
    out
}

// ----------------------------------------------------------------------
// Automatic weights

fn seg_dist(p: Vec3, a: Vec3, b: Vec3) -> f32 {
    let ab = b - a;
    let t = ((p - a).dot(ab) / ab.length_squared().max(1e-12)).clamp(0.0, 1.0);
    p.distance(a + ab * t)
}

/// Weights from distance alone: each bone reaches out about a third of its length.
pub fn envelope_weights(positions: &[Vec3], segs: &[(Vec3, Vec3)]) -> Vec<Vec<f32>> {
    let mut w = vec![vec![0.0f32; positions.len()]; segs.len()];
    for (i, &p) in positions.iter().enumerate() {
        let d: Vec<f32> = segs.iter().map(|&(a, b)| seg_dist(p, a, b)).collect();
        let mut total = 0.0;
        for (k, &(a, b)) in segs.iter().enumerate() {
            let r = (a.distance(b) * 0.35).max(1e-3);
            let x = (1.0 - d[k] / r).max(0.0);
            w[k][i] = x * x;
            total += w[k][i];
        }
        if total <= 1e-6 {
            if let Some(k) = (0..segs.len()).min_by(|&x, &y| d[x].total_cmp(&d[y])) {
                w[k][i] = 1.0;
            }
        } else {
            for wk in w.iter_mut() {
                wk[i] /= total;
            }
        }
    }
    w
}

/// Bone heat weighting (Baran & Popović): heat flows from each bone into the surface, so the
/// weights fall off smoothly along the skin instead of straight through the air.
pub fn heat_weights(mesh: &Mesh, segs: &[(Vec3, Vec3)]) -> Vec<Vec<f32>> {
    let n = mesh.positions.len();
    if segs.is_empty() || n == 0 {
        return vec![vec![0.0; n]; segs.len()];
    }
    let pos = &mesh.positions;
    // Neighbors (uniform stiffness) and the area around each vertex.
    let mut nb: Vec<Vec<u32>> = vec![Vec::new(); n];
    for (a, b) in mesh.edges() {
        if a != b {
            nb[a as usize].push(b);
            nb[b as usize].push(a);
        }
    }
    let mut area = vec![0.0f32; n];
    for t in mesh.triangles() {
        let [a, b, c] = t.v.map(|i| pos[i as usize]);
        let ar = (b - a).cross(c - a).length() * 0.5 / 3.0;
        for i in t.v {
            area[i as usize] += ar;
        }
    }
    let mean_area = (area.iter().sum::<f32>() / n as f32).max(1e-12);
    for a in &mut area {
        if *a <= 1e-12 {
            *a = mean_area;
        }
    }
    // Heat from the nearest bones.
    let mut heat = vec![0.0f32; n];
    let mut near: Vec<Vec<usize>> = vec![Vec::new(); n];
    let scale = mesh
        .bounds()
        .map_or(1.0, |(a, b)| (b - a).length())
        .max(1e-6);
    for i in 0..n {
        let d: Vec<f32> = segs.iter().map(|&(a, b)| seg_dist(pos[i], a, b)).collect();
        let dmin = d.iter().copied().fold(f32::MAX, f32::min);
        for (k, &dk) in d.iter().enumerate() {
            if dk <= dmin * 1.05 + 1e-6 * scale {
                near[i].push(k);
            }
        }
        let dd = dmin.max(scale * 1e-3);
        heat[i] = area[i] / (dd * dd);
    }
    let diag: Vec<f32> = (0..n).map(|i| nb[i].len() as f32 + heat[i]).collect();
    let apply = |x: &[f32], out: &mut [f32]| {
        for i in 0..n {
            let mut s = diag[i] * x[i];
            for &j in &nb[i] {
                s -= x[j as usize];
            }
            out[i] = s;
        }
    };
    let mut result = Vec::with_capacity(segs.len());
    for k in 0..segs.len() {
        let p: Vec<f32> = (0..n)
            .map(|i| {
                if near[i].contains(&k) {
                    1.0 / near[i].len() as f32
                } else {
                    0.0
                }
            })
            .collect();
        let b: Vec<f32> = (0..n).map(|i| heat[i] * p[i]).collect();
        // Conjugate gradients with a Jacobi preconditioner, starting from the nearest-bone guess.
        let mut x = p.clone();
        let mut ax = vec![0.0; n];
        apply(&x, &mut ax);
        let mut r: Vec<f32> = (0..n).map(|i| b[i] - ax[i]).collect();
        let mut z: Vec<f32> = (0..n).map(|i| r[i] / diag[i]).collect();
        let mut d = z.clone();
        let mut rz: f32 = r.iter().zip(&z).map(|(a, b)| a * b).sum();
        let b_norm = b.iter().map(|v| v * v).sum::<f32>().sqrt().max(1e-20);
        let mut ad = vec![0.0; n];
        for _ in 0..400 {
            let r_norm = r.iter().map(|v| v * v).sum::<f32>().sqrt();
            if r_norm <= b_norm * 1e-5 {
                break;
            }
            apply(&d, &mut ad);
            let dad: f32 = d.iter().zip(&ad).map(|(a, b)| a * b).sum();
            if dad.abs() < 1e-30 {
                break;
            }
            let alpha = rz / dad;
            for i in 0..n {
                x[i] += alpha * d[i];
                r[i] -= alpha * ad[i];
                z[i] = r[i] / diag[i];
            }
            let rz2: f32 = r.iter().zip(&z).map(|(a, b)| a * b).sum();
            let beta = rz2 / rz.max(1e-30);
            rz = rz2;
            for i in 0..n {
                d[i] = z[i] + beta * d[i];
            }
        }
        result.push(x);
    }
    normalize_weights(&mut result, 0.01);
    result
}

/// Makes the weights of each vertex add up to 1, dropping tiny ones.
pub fn normalize_weights(w: &mut [Vec<f32>], cutoff: f32) {
    let n = w.first().map_or(0, |g| g.len());
    for i in 0..n {
        let total: f32 = w.iter().map(|g| g[i].max(0.0)).sum();
        if total <= 1e-9 {
            continue;
        }
        let mut kept = 0.0;
        for g in w.iter_mut() {
            let v = g[i].max(0.0) / total;
            g[i] = if v < cutoff { 0.0 } else { v };
            kept += g[i];
        }
        if kept > 0.0 {
            for g in w.iter_mut() {
                g[i] /= kept;
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// A tube along +Z from 0 to `h`, `rings` rings of 8 vertices.
    fn tube(h: f32, rings: usize) -> Mesh {
        let seg = 8;
        let mut m = Mesh::default();
        for r in 0..rings {
            let z = h * r as f32 / (rings - 1) as f32;
            for s in 0..seg {
                let a = s as f32 / seg as f32 * std::f32::consts::TAU;
                m.positions.push(Vec3::new(a.cos() * 0.2, a.sin() * 0.2, z));
            }
        }
        for r in 0..rings - 1 {
            for s in 0..seg {
                let a = (r * seg + s) as u32;
                let b = (r * seg + (s + 1) % seg) as u32;
                m.faces.push(vec![a, b, b + seg as u32, a + seg as u32]);
            }
        }
        m
    }

    fn two_bones() -> Armature {
        let mut a = Armature::default();
        let b0 = a.add("Lower", Vec3::ZERO, Vec3::Z, None, false);
        a.add("Upper", Vec3::Z, Vec3::Z * 2.0, Some(b0), true);
        a
    }

    #[test]
    fn bones_point_along_y_and_roll() {
        let q = bone_rotation(Vec3::ZERO, Vec3::Z, 0.0);
        assert!((q * Vec3::Y - Vec3::Z).length() < 1e-5);
        let r = bone_rotation(Vec3::ZERO, Vec3::Z, std::f32::consts::FRAC_PI_2);
        assert!((r * Vec3::Y - Vec3::Z).length() < 1e-5);
        let x0 = q * Vec3::X;
        let x1 = r * Vec3::X;
        assert!(x0.dot(x1).abs() < 1e-5, "a quarter roll turns X by 90°");
        assert!((roll_for(Vec3::Z, x1) - std::f32::consts::FRAC_PI_2).abs() < 1e-4);
    }

    #[test]
    fn children_follow_the_pose_and_skin_moves_vertices() {
        let mut a = two_bones();
        let rest = a.posed();
        for (m, r) in rest.iter().zip(a.rest()) {
            assert!(m.abs_diff_eq(r, 1e-5));
        }
        // Bend the lower bone 90° around its X axis: the upper bone swings with it.
        a.bones[0].pose.rotation = Quat::from_rotation_x(std::f32::consts::FRAC_PI_2);
        let pts = a.posed_points(&a.posed());
        assert!((pts[1].0 - pts[0].1).length() < 1e-5, "still connected");
        assert!(
            (pts[0].1.z).abs() < 1e-5,
            "the tail swung down to the ground"
        );
        // A vertex fully on the lower bone moves with it.
        let groups = vec![Group {
            name: "Lower".into(),
            w: vec![1.0],
        }];
        let skin = a.skin_matrices();
        let mut p = [Vec3::new(0.0, 0.0, 0.5)];
        deform(&mut p, &groups, &[Some(skin[0])]);
        assert!((p[0].length() - 0.5).abs() < 1e-5);
        assert!(p[0].z.abs() < 1e-5);
    }

    #[test]
    fn ik_reaches_the_target() {
        let mut a = two_bones();
        let t = a.add(
            "Target",
            Vec3::new(0.0, -1.0, 1.0),
            Vec3::new(0.0, -1.0, 1.2),
            None,
            false,
        );
        a.bones[1].ik = Some(Ik {
            target: t,
            chain: 2,
        });
        let m = a.posed();
        let tip = m[1].transform_point3(Vec3::Y * a.bones[1].length());
        assert!(tip.distance(Vec3::new(0.0, -1.0, 1.0)) < 0.01, "{tip:?}");
        // The bones keep their lengths.
        let pts = a.posed_points(&m);
        assert!((pts[0].0.distance(pts[0].1) - 1.0).abs() < 1e-3);
        assert!((pts[1].0 - pts[0].1).length() < 1e-4);
    }

    #[test]
    fn heat_weights_follow_the_bones() {
        let mesh = tube(2.0, 21);
        let segs = [(Vec3::ZERO, Vec3::Z), (Vec3::Z, Vec3::Z * 2.0)];
        let w = heat_weights(&mesh, &segs);
        for (i, p) in mesh.positions.iter().enumerate() {
            let s = w[0][i] + w[1][i];
            assert!((s - 1.0).abs() < 1e-3, "weights add up to 1");
            if p.z < 0.3 {
                assert!(w[0][i] > 0.9, "z {}: {}", p.z, w[0][i]);
            }
            if p.z > 1.7 {
                assert!(w[1][i] > 0.9);
            }
        }
        // A smooth blend around the joint.
        let mid: Vec<f32> = mesh
            .positions
            .iter()
            .enumerate()
            .filter(|(_, p)| (p.z - 1.0).abs() < 1e-3)
            .map(|(i, _)| w[0][i])
            .collect();
        assert!(mid.iter().all(|&x| (0.25..0.75).contains(&x)), "{mid:?}");
        let env = envelope_weights(&mesh.positions, &segs);
        assert!(env[0][0] > 0.9);
    }

    #[test]
    fn shape_keys_mix_and_edit() {
        let mut m = Mesh::cube(2.0);
        let mut rig = Rig::default();
        let k = rig.add_shape("Key", m.positions.len(), false);
        rig.begin_shape_edit(&mut m.positions, k);
        m.positions[0] += Vec3::Z;
        rig.end_shape_edit(&mut m.positions);
        assert_eq!(m.positions, Mesh::cube(2.0).positions, "the basis is back");
        assert_eq!(rig.shapes[k].delta[0], Vec3::Z);
        let mut p = m.positions.clone();
        rig.shapes[k].value = 0.5;
        rig.mix_shapes(&mut p);
        assert!((p[0] - m.positions[0] - Vec3::Z * 0.5).length() < 1e-6);
        let mut keys = Vec::new();
        insert_value(&mut keys, 10, 1.0);
        insert_value(&mut keys, 0, 0.0);
        assert_eq!(sample_value(&keys, 5.0), Some(0.5));
        assert_eq!(sample_value(&keys, 20.0), Some(1.0));
    }

    #[test]
    fn edits_keep_weights_on_their_vertices() {
        let old = vec![Vec3::ZERO, Vec3::X, Vec3::Y];
        // Vertex 0 deleted, a copy of vertex 2 added (extrude), vertex 1 nudged.
        let new = vec![Vec3::X * 1.01, Vec3::Y, Vec3::Y];
        let map = vertex_map(&old, &new);
        assert_eq!(map, vec![1, 2, 2]);
        let mut rig = Rig {
            groups: vec![Group {
                name: "A".into(),
                w: vec![0.1, 0.2, 0.3],
            }],
            ..Default::default()
        };
        rig.remap(&map, &old, &new);
        assert_eq!(rig.groups[0].w, vec![0.2, 0.3, 0.3]);
    }

    #[test]
    fn names_flip_and_sides_mirror() {
        assert_eq!(flip_name("Arm.L"), "Arm.R");
        assert_eq!(flip_name("hand_r"), "hand_l");
        assert_eq!(flip_name("LeftFoot"), "RightFoot");
        assert_eq!(flip_name("Spine"), "Spine");
        let h = Armature::human();
        assert!(h.find("Forearm.R").is_some());
        let r = h.find("UpperArm.R").unwrap();
        assert_eq!(h.bones[h.bones[r].parent.unwrap()].name, "Shoulder.R");
        assert!(h.bones[r].head.x < 0.0);
        let groups = vec![
            Group {
                name: "A.L".into(),
                w: vec![1.0, 0.0],
            },
            Group {
                name: "A.R".into(),
                w: vec![0.0, 1.0],
            },
        ];
        // Vertex 0 lies on the plane (not copied), vertex 1 is copied.
        let out = mirror_groups(&groups, &[Vec3::ZERO, Vec3::X], 0.001);
        assert_eq!(out[0].w, vec![1.0, 0.0, 1.0]);
        assert_eq!(out[1].w, vec![0.0, 1.0, 0.0]);
    }

    #[test]
    fn editing_bones() {
        let mut a = two_bones();
        let n = a.extrude(1);
        assert_eq!(a.bones[n].parent, Some(1));
        assert!((a.bones[n].tail - Vec3::Z * 3.0).length() < 1e-5);
        a.subdivide(0, 1);
        assert_eq!(a.bones.len(), 4);
        assert_eq!(
            a.bones[1].parent,
            Some(3),
            "the old child hangs off the last piece"
        );
        a.remove(&HashSet::from([3]));
        assert_eq!(a.bones.len(), 3);
        assert_eq!(a.bones[1].parent, Some(0));
        let json = serde_json::to_string(&Rig {
            groups: vec![Group {
                name: "G".into(),
                w: vec![0.0, 0.5, 0.0],
            }],
            ..Default::default()
        })
        .unwrap();
        assert!(json.contains("\"i\":[1]"));
        let back: Rig = serde_json::from_str(&json).unwrap();
        assert_eq!(back.groups[0].w, vec![0.0, 0.5, 0.0]);
        let mut p = a.clone();
        p.bones[0].pose.rotation = Quat::from_rotation_x(0.5);
        p.apply_pose_as_rest();
        let before = a.clone();
        assert!(p.bones[0].tail != before.bones[0].tail);
        assert!(p.posed()[0].abs_diff_eq(p.rest()[0], 1e-5));
    }
}

//! Rigging in the app: armatures (bones in Edit Mode), Pose Mode with drag-to-pose and IK,
//! Weight Paint, vertex groups, binding meshes to armatures and shape keys.

use std::collections::{HashMap, HashSet};
use std::sync::Arc;

use egui::Rect;
use glam::{Mat4, Quat, Vec2, Vec3};

use super::{
    dist_to_segment, glass::Icon, to_pos, Drag, Handle, Mode, PolyforgeApp, Targets, Tool,
    TransformDrag,
};
use crate::anim::{self, Interp};
use crate::camera::ViewInfo;
use crate::paint::PaintMesh;
use crate::render::{MeshGpuData, Overlay};
use crate::rig::{self, Armature, Ik};
use crate::scene::{ObjectKind, Transform};

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum WeightTool {
    Draw,
    Blur,
    Sample,
}

impl WeightTool {
    pub const ALL: [WeightTool; 3] = [WeightTool::Draw, WeightTool::Blur, WeightTool::Sample];
    pub fn name(self) -> &'static str {
        match self {
            WeightTool::Draw => "Draw",
            WeightTool::Blur => "Blur",
            WeightTool::Sample => "Sample",
        }
    }
    pub fn tip(self) -> &'static str {
        match self {
            WeightTool::Draw => "Paint the weight value onto the active group (D). Invert erases.",
            WeightTool::Blur => "Smooth the weights out (S).",
            WeightTool::Sample => "Tap to pick up the weight under the pencil (E).",
        }
    }
    pub fn icon(self) -> Icon {
        match self {
            WeightTool::Draw => Icon::Weight,
            WeightTool::Blur => Icon::Smooth,
            WeightTool::Sample => Icon::Select,
        }
    }
}

/// The heat-map color of a weight, as the viewport shows it: blue 0, cyan, green, yellow, red 1.
pub fn heat(w: f32) -> [f32; 3] {
    let w = w.clamp(0.0, 1.0);
    let stops = [
        [0.0, 0.0, 1.0],
        [0.0, 1.0, 1.0],
        [0.0, 1.0, 0.0],
        [1.0, 1.0, 0.0],
        [1.0, 0.0, 0.0],
    ];
    let x = w * 4.0;
    let k = (x as usize).min(3);
    let t = x - k as f32;
    let (a, b) = (stops[k], stops[k + 1]);
    [
        a[0] + (b[0] - a[0]) * t,
        a[1] + (b[1] - a[1]) * t,
        a[2] + (b[2] - a[2]) * t,
    ]
}

/// How the weights are made when a mesh is bound to an armature.
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Bind {
    /// Heat flowing from the bones through the surface (Blender's "With Automatic Weights").
    Automatic,
    /// From the distance to each bone.
    Envelope,
    /// Groups for every bone, all zero, to paint by hand.
    Empty,
}

/// Dragging a bone in Pose Mode: its tip follows the finger, the chain bends after it.
pub struct BoneDrag {
    arm: u64,
    tip: usize,
    chain: Vec<usize>,
    /// The tip's start point (world): the finger moves it in the view plane through here.
    anchor: Vec3,
}

struct WeightMesh {
    id: u64,
    key: u64,
    pick: Arc<PaintMesh>,
    /// Positions as shown (shape keys and bones applied) and their normals.
    pos: Vec<Vec3>,
    normals: Vec<Vec3>,
    neighbors: Vec<Vec<u32>>,
}

pub struct RigState {
    /// Selected bones (Pose Mode and the armature's Edit Mode).
    pub bones: HashSet<usize>,
    pub active_bone: Option<usize>,
    /// Edit Mode: selected ends of bones (bone, tail?).
    pub joints: HashSet<(usize, bool)>,
    /// Dragging a bone bends the whole limb (otherwise only the bone turns).
    pub auto_ik: bool,
    pub weight_tool: WeightTool,
    /// The weight Draw paints.
    pub weight: f32,
    pub weight_strength: f32,
    /// Keep each vertex's weights adding up to 1 while painting.
    pub auto_normalize: bool,
    wmesh: Option<WeightMesh>,
    wgpu: Option<(u64, u64, Arc<MeshGpuData>)>,
    /// Positions of rigged meshes when their weights last matched (to carry them over edits).
    known: HashMap<u64, Vec<Vec3>>,
    /// Copied pose: bone name and pose.
    clipboard: Vec<(String, Transform)>,
}

impl Default for RigState {
    fn default() -> Self {
        Self {
            bones: HashSet::new(),
            active_bone: None,
            joints: HashSet::new(),
            auto_ik: true,
            weight_tool: WeightTool::Draw,
            weight: 1.0,
            weight_strength: 0.6,
            auto_normalize: true,
            wmesh: None,
            wgpu: None,
            known: HashMap::new(),
            clipboard: Vec::new(),
        }
    }
}

/// Rotate / move / scale for bones and joints, from the transform gizmo.
pub enum XOp {
    Translate(Vec3),
    Rotate(Quat),
    Scale(Vec3),
}

fn plane_hit(view: &ViewInfo, screen: Vec2, point: Vec3) -> Option<Vec3> {
    let (o, d) = view.ray(screen);
    let n = view.forward;
    let den = d.dot(n);
    if den.abs() < 1e-6 {
        return None;
    }
    let t = (point - o).dot(n) / den;
    (t > 0.0).then(|| o + d * t)
}

impl PolyforgeApp {
    // ------------------------------------------------------------------
    // Modes

    /// Edit Mode on an armature (editing bones, not a mesh).
    pub(super) fn arm_edit(&self) -> bool {
        self.mode == Mode::Edit
            && self
                .scene
                .active_object()
                .is_some_and(|o| o.armature().is_some())
    }

    /// Pose Mode or the armature's Edit Mode: bones are what is tapped and moved.
    pub(super) fn rig_mode(&self) -> bool {
        self.mode == Mode::Pose || self.arm_edit()
    }

    pub(super) fn enter_pose(&mut self) {
        let Some(o) = self.scene.active_object() else {
            return;
        };
        if o.armature().is_none() {
            self.status = "Pose Mode is for armatures: add one with Add ▸ Armature.".into();
            return;
        }
        let id = o.id;
        self.scene.select_only(id);
        self.mode = Mode::Pose;
        self.status =
            "Pose Mode: tap a bone, drag it to pose (Auto IK bends the limb). Key it with I."
                .into();
    }

    pub(super) fn enter_weight(&mut self) {
        let Some(o) = self.scene.active_object().filter(|o| o.is_mesh()) else {
            self.status = "Select a mesh to paint weights on.".into();
            return;
        };
        let (id, arm, empty, n) = (
            o.id,
            o.rig.armature,
            o.rig.groups.is_empty(),
            o.mesh.positions.len(),
        );
        if empty {
            let bones = self.deform_bone_names(arm);
            self.push_undo();
            if let Some(o) = self.scene.get_mut(id) {
                if bones.is_empty() {
                    o.rig.ensure_group("Group", n);
                } else {
                    for b in bones {
                        o.rig.ensure_group(&b, n);
                    }
                }
                o.rig.active_group = 0;
            }
        }
        self.scene.select_only(id);
        self.mode = Mode::Weight;
        self.rig.wmesh = None;
        self.rig.wgpu = None;
        self.status = "Weight Paint: blue = 0, red = 1. Paint with the pencil.".into();
    }

    fn deform_bone_names(&self, arm: Option<u64>) -> Vec<String> {
        arm.and_then(|a| self.scene.get(a))
            .and_then(|o| o.armature())
            .map(|a| {
                a.bones
                    .iter()
                    .filter(|b| b.deform)
                    .map(|b| b.name.clone())
                    .collect()
            })
            .unwrap_or_default()
    }

    // ------------------------------------------------------------------
    // Every frame

    /// Keeps rig data in step: ends shape edits, carries weights over mesh edits, redraws bones.
    pub(super) fn rig_guard(&mut self) {
        let active = self.scene.active;
        let editing_mesh = matches!(self.mode, Mode::Edit | Mode::Sculpt);
        let mut reload = false;
        for o in &mut self.scene.objects {
            let here = editing_mesh && Some(o.id) == active && o.is_mesh();
            let want = if here { o.rig.active_shape } else { None };
            let want = want.filter(|&k| k < o.rig.shapes.len());
            if o.rig.shape_edit != want {
                o.rig.end_shape_edit(&mut o.mesh.positions);
                if let Some(k) = want {
                    o.rig.begin_shape_edit(&mut o.mesh.positions, k);
                }
                reload |= Some(o.id) == active;
            }
            // Weights and shapes follow the vertices through edits.
            if o.rig.groups.is_empty() && o.rig.shapes.is_empty() {
                self.rig.known.remove(&o.id);
                continue;
            }
            let n = o.mesh.positions.len();
            if !o.rig.fits(n) {
                match self.rig.known.get(&o.id) {
                    Some(old) => {
                        let map = rig::vertex_map(old, &o.mesh.positions);
                        o.rig.remap(&map, old, &o.mesh.positions);
                    }
                    None => o.rig.fit(n),
                }
                o.rig.fit(n);
            }
            if self.rig.known.get(&o.id) != Some(&o.mesh.positions) {
                self.rig.known.insert(o.id, o.mesh.positions.clone());
            }
        }
        if reload && self.mode == Mode::Sculpt {
            self.sculpt_reload = true;
        }
        let live: HashSet<u64> = self.scene.objects.iter().map(|o| o.id).collect();
        self.rig.known.retain(|id, _| live.contains(id));
        // Drawn bones: the rest position while editing them, else the pose.
        let edit_arm = self.arm_edit().then_some(active).flatten();
        for o in &mut self.scene.objects {
            if let ObjectKind::Armature(a) = &o.kind {
                let mats = if Some(o.id) == edit_arm {
                    a.rest()
                } else {
                    a.posed()
                };
                let m = a.display_mesh(&mats);
                if m.positions != o.mesh.positions || m.faces.len() != o.mesh.faces.len() {
                    o.mesh = m;
                }
            }
        }
        // Selections stay within the bones there are.
        let n = self
            .scene
            .active_object()
            .and_then(|o| o.armature())
            .map_or(0, |a| a.bones.len());
        self.rig.bones.retain(|&b| b < n);
        self.rig.joints.retain(|&(b, _)| b < n);
        if self.rig.active_bone.is_some_and(|b| b >= n) {
            self.rig.active_bone = None;
        }
    }

    // ------------------------------------------------------------------
    // Picking and selection

    /// Bone matrices as shown for the active armature: rest in Edit Mode, else posed.
    fn shown_mats(&self, a: &Armature) -> Vec<Mat4> {
        if self.arm_edit() {
            a.rest()
        } else {
            a.posed()
        }
    }

    /// World head and tail of each bone of the active armature, as shown.
    fn bone_points(&self) -> Vec<(Vec3, Vec3)> {
        let Some(o) = self.scene.active_object() else {
            return Vec::new();
        };
        let Some(a) = o.armature() else {
            return Vec::new();
        };
        let m = o.transform.matrix();
        a.posed_points(&self.shown_mats(a))
            .into_iter()
            .map(|(h, t)| (m.transform_point3(h), m.transform_point3(t)))
            .collect()
    }

    /// The bone under a screen point, and in Edit Mode which end (Some(true) = tail).
    fn rig_pick(&self, view: &ViewInfo, screen: Vec2) -> Option<(usize, Option<bool>)> {
        let edit = self.arm_edit();
        let mut best: Option<(f32, usize, Option<bool>)> = None;
        for (i, (h, t)) in self.bone_points().into_iter().enumerate() {
            let (Some(a), Some(b)) = (view.project(h), view.project(t)) else {
                continue;
            };
            if edit {
                for (p, tail) in [(a, false), (b, true)] {
                    let d = p.distance(screen) * 0.6;
                    if d < 14.0 && best.is_none_or(|x| d < x.0) {
                        best = Some((d, i, Some(tail)));
                    }
                }
            }
            let d = dist_to_segment(screen, a, b);
            if d < 20.0 && best.is_none_or(|x| d < x.0) {
                best = Some((d, i, None));
            }
        }
        best.map(|(_, i, j)| (i, j))
    }

    fn bone_name(&self, i: usize) -> String {
        self.scene
            .active_object()
            .and_then(|o| o.armature())
            .and_then(|a| a.bones.get(i))
            .map_or_else(String::new, |b| b.name.clone())
    }

    fn select_bone(&mut self, i: usize, extend: bool) {
        if !extend {
            self.rig.bones.clear();
            self.rig.joints.clear();
        }
        self.rig.bones.insert(i);
        self.rig.joints.insert((i, false));
        self.rig.joints.insert((i, true));
        self.rig.active_bone = Some(i);
    }

    pub(super) fn rig_tap(&mut self, view: &ViewInfo, screen: Vec2, extend: bool) {
        match self.rig_pick(view, screen) {
            Some((i, Some(tail))) => {
                let j = (i, tail);
                if extend && self.rig.joints.contains(&j) {
                    self.rig.joints.remove(&j);
                } else {
                    if !extend {
                        self.rig.joints.clear();
                    }
                    self.rig.joints.insert(j);
                    self.rig.active_bone = Some(i);
                }
                self.rig.bones = self
                    .rig
                    .joints
                    .iter()
                    .filter(|&&(b, t)| !t && self.rig.joints.contains(&(b, true)))
                    .map(|&(b, _)| b)
                    .collect();
                self.status = format!(
                    "{} of {}",
                    if tail { "Tail" } else { "Head" },
                    self.bone_name(i)
                );
            }
            Some((i, None)) => {
                if extend && self.rig.bones.contains(&i) && self.rig.active_bone == Some(i) {
                    self.rig.bones.remove(&i);
                    self.rig.joints.remove(&(i, false));
                    self.rig.joints.remove(&(i, true));
                } else {
                    self.select_bone(i, extend);
                }
                self.status = format!("Bone {}", self.bone_name(i));
            }
            None => {
                if !extend {
                    self.rig.bones.clear();
                    self.rig.joints.clear();
                }
            }
        }
    }

    pub(super) fn rig_box_select(&mut self, view: &ViewInfo, rect: Rect, extend: bool) {
        if !extend {
            self.rig.bones.clear();
            self.rig.joints.clear();
        }
        let inside = |p: Vec3| view.project(p).is_some_and(|s| rect.contains(to_pos(s)));
        for (i, (h, t)) in self.bone_points().into_iter().enumerate() {
            let (ih, it) = (inside(h), inside(t));
            if ih {
                self.rig.joints.insert((i, false));
            }
            if it {
                self.rig.joints.insert((i, true));
            }
            if (ih && it) || (!self.arm_edit() && inside((h + t) * 0.5)) {
                self.rig.bones.insert(i);
                self.rig.active_bone = Some(i);
            }
        }
    }

    pub(super) fn rig_select_all(&mut self, action: i32) {
        let n = self
            .scene
            .active_object()
            .and_then(|o| o.armature())
            .map_or(0, |a| a.bones.len());
        let all: HashSet<usize> = (0..n).collect();
        self.rig.bones = match action {
            0 => HashSet::new(),
            1 => all,
            _ => all.difference(&self.rig.bones).copied().collect(),
        };
        self.rig.joints = self
            .rig
            .bones
            .iter()
            .flat_map(|&b| [(b, false), (b, true)])
            .collect();
    }

    /// Bones with their whole chain of parents: selects up to the root.
    pub(super) fn rig_select_parent(&mut self, children: bool) {
        let Some(a) = self.scene.active_object().and_then(|o| o.armature()) else {
            return;
        };
        let mut add = Vec::new();
        for &b in &self.rig.bones {
            if children {
                add.extend((0..a.bones.len()).filter(|&c| a.bones[c].parent == Some(b)));
            } else if let Some(p) = a.bones[b].parent {
                add.push(p);
            }
        }
        for b in add {
            self.select_bone(b, true);
        }
    }

    pub(super) fn rig_pivot(&self) -> Option<Vec3> {
        let pts = self.bone_points();
        let sel: Vec<Vec3> = if self.arm_edit() {
            self.rig
                .joints
                .iter()
                .filter_map(|&(b, t)| pts.get(b).map(|p| if t { p.1 } else { p.0 }))
                .collect()
        } else {
            self.rig
                .bones
                .iter()
                .filter_map(|&b| pts.get(b).map(|p| p.0))
                .collect()
        };
        (!sel.is_empty()).then(|| sel.iter().sum::<Vec3>() / sel.len() as f32)
    }

    pub(super) fn rig_frame_points(&self) -> Vec<Vec3> {
        let pts = self.bone_points();
        let sel: Vec<Vec3> = self
            .rig
            .bones
            .iter()
            .filter_map(|&b| pts.get(b))
            .flat_map(|&(h, t)| [h, t])
            .collect();
        if sel.is_empty() {
            pts.into_iter().flat_map(|(h, t)| [h, t]).collect()
        } else {
            sel
        }
    }

    // ------------------------------------------------------------------
    // Moving bones

    /// What the gizmo moves in Pose Mode (bones) and the armature's Edit Mode (bone ends).
    pub(super) fn rig_targets(&self) -> Option<Targets> {
        let o = self.scene.active_object()?;
        let a = o.armature()?;
        let wa = o.transform.matrix();
        if self.arm_edit() {
            let mut list: Vec<(usize, bool)> = Vec::new();
            for &(b, tail) in &self.rig.joints {
                let bone = a.bones.get(b)?;
                // A connected head is its parent's tail.
                let j = match (tail, bone.connected, bone.parent) {
                    (false, true, Some(p)) => (p, true),
                    _ => (b, tail),
                };
                if !list.contains(&j) {
                    list.push(j);
                }
            }
            if list.is_empty() {
                return None;
            }
            let start = list
                .into_iter()
                .map(|(b, t)| {
                    let p = if t { a.bones[b].tail } else { a.bones[b].head };
                    (b, t, wa.transform_point3(p))
                })
                .collect();
            Some(Targets::Joints {
                arm: o.id,
                inv: wa.inverse(),
                start,
            })
        } else {
            let posed = a.posed();
            // A bone whose parent also moves comes along with it.
            let start: Vec<(usize, Mat4, Transform)> = self
                .rig
                .bones
                .iter()
                .filter(|&&b| b < a.bones.len())
                .filter(|&&b| {
                    !self
                        .rig
                        .bones
                        .iter()
                        .any(|&p| p != b && a.is_ancestor(p, b))
                })
                .map(|&b| (b, wa * posed[b], a.bones[b].pose.clone()))
                .collect();
            (!start.is_empty()).then_some(Targets::Bones { arm: o.id, start })
        }
    }

    pub(super) fn rig_move_joints(
        &mut self,
        arm: u64,
        inv: Mat4,
        start: &[(usize, bool, Vec3)],
        map: &dyn Fn(Vec3) -> Vec3,
    ) {
        let Some(a) = self.scene.get_mut(arm).and_then(|o| o.armature_mut()) else {
            return;
        };
        for &(b, tail, w) in start {
            let p = inv.transform_point3(map(w));
            if let Some(bone) = a.bones.get_mut(b) {
                if tail {
                    bone.tail = p;
                } else {
                    bone.head = p;
                }
            }
        }
        a.fix_connected();
    }

    pub(super) fn rig_move_bones(
        &mut self,
        arm: u64,
        start: &[(usize, Mat4, Transform)],
        op: &XOp,
        pivot: Vec3,
    ) {
        let Some(o) = self.scene.get_mut(arm) else {
            return;
        };
        let wa = o.transform.matrix();
        let Some(a) = o.armature_mut() else { return };
        let posed = a.posed();
        for (b, w0, p0) in start {
            let b = *b;
            if b >= a.bones.len() {
                continue;
            }
            let base = wa * a.base_of(b, &posed);
            let connected = a.bones[b].connected;
            let mut pose = p0.clone();
            match op {
                XOp::Translate(t) => {
                    if !connected {
                        let l = base.inverse() * Mat4::from_translation(*t) * *w0;
                        pose.location = l.w_axis.truncate();
                    }
                }
                XOp::Rotate(q) => {
                    let w1 = Mat4::from_translation(pivot)
                        * Mat4::from_quat(*q)
                        * Mat4::from_translation(-pivot)
                        * *w0;
                    let (_, r, t) = (base.inverse() * w1).to_scale_rotation_translation();
                    if r.is_finite() {
                        pose.rotation = r.normalize();
                    }
                    if !connected {
                        pose.location = t;
                    }
                }
                XOp::Scale(s) => {
                    let (_, r0, _) = w0.to_scale_rotation_translation();
                    for k in 0..3 {
                        if (s[k] - 1.0).abs() < 1e-6 {
                            continue;
                        }
                        let axis = Vec3::AXES[k];
                        let best = (0..3)
                            .max_by(|&x, &y| {
                                (r0 * Vec3::AXES[x])
                                    .dot(axis)
                                    .abs()
                                    .total_cmp(&(r0 * Vec3::AXES[y]).dot(axis).abs())
                            })
                            .unwrap();
                        pose.scale[best] = p0.scale[best] * s[k];
                    }
                }
            }
            a.bones[b].pose = pose;
        }
    }

    /// Starts dragging a bone (Pose Mode) or a bone end (Edit Mode) under the finger.
    pub(super) fn rig_drag_begin(&mut self, view: &ViewInfo, start: Vec2) -> bool {
        let Some((b, joint)) = self.rig_pick(view, start) else {
            return false;
        };
        if self.arm_edit() {
            let hit_selected = match joint {
                Some(t) => self.rig.joints.contains(&(b, t)),
                None => self.rig.bones.contains(&b),
            };
            if !hit_selected {
                match joint {
                    Some(t) => {
                        self.rig.joints.clear();
                        self.rig.bones.clear();
                        self.rig.joints.insert((b, t));
                        self.rig.active_bone = Some(b);
                    }
                    None => self.select_bone(b, false),
                }
            }
            let Some(pivot) = self.rig_pivot() else {
                return false;
            };
            let Some(targets) = self.rig_targets() else {
                return false;
            };
            self.push_undo();
            self.drag = Some(Drag::Transform(TransformDrag {
                tool: Tool::Move,
                handle: Handle::Center,
                pivot,
                start_pointer: start,
                prev_angle: 0.0,
                total_angle: 0.0,
                targets,
            }));
            return true;
        }
        // Pose Mode: the tip of the bone follows the finger.
        let Some(o) = self.scene.active_object() else {
            return false;
        };
        let Some(a) = o.armature() else { return false };
        let id = o.id;
        let chain = if self.rig.auto_ik {
            // Up the limb to the first bone that is not attached to its parent.
            let mut c = Vec::new();
            let mut cur = Some(b);
            while let Some(i) = cur {
                c.push(i);
                if !a.bones[i].connected || c.len() > 8 {
                    break;
                }
                cur = a.bones[i].parent;
            }
            c
        } else {
            vec![b]
        };
        if !self.rig.bones.contains(&b) {
            self.select_bone(b, false);
        }
        let pts = self.bone_points();
        let Some(&(_, tail)) = pts.get(b) else {
            return false;
        };
        self.push_undo();
        self.drag = Some(Drag::Bone(BoneDrag {
            arm: id,
            tip: b,
            chain,
            anchor: tail,
        }));
        self.status = format!(
            "Posing {}{}",
            self.bone_name(b),
            if self.rig.auto_ik { " (Auto IK)" } else { "" }
        );
        true
    }

    pub(super) fn rig_drag_update(&mut self, view: &ViewInfo, pointer: Vec2) {
        let Some(Drag::Bone(d)) = &self.drag else {
            return;
        };
        let Some(target) = plane_hit(view, pointer, d.anchor) else {
            return;
        };
        let (arm, tip, chain) = (d.arm, d.tip, d.chain.clone());
        let Some(o) = self.scene.get_mut(arm) else {
            return;
        };
        let inv = o.transform.matrix().inverse();
        if let Some(a) = o.armature_mut() {
            a.reach(tip, &chain, inv.transform_point3(target));
        }
    }

    /// After a bone was moved: keys it if Auto Key is on.
    pub(super) fn rig_drag_end(&mut self) {
        if self.settings.auto_key && self.mode == Mode::Pose {
            self.key_bones(false);
        }
    }

    // ------------------------------------------------------------------
    // Bone edits (Edit Mode)

    fn arm_edit_op(&mut self, label: &str, f: impl FnOnce(&mut Armature, &mut RigSel, Mat4)) {
        let Some(o) = self.scene.active_object() else {
            return;
        };
        if o.armature().is_none() {
            return;
        }
        let inv = o.transform.matrix().inverse();
        self.push_undo();
        let mut sel = RigSel {
            bones: std::mem::take(&mut self.rig.bones),
            joints: std::mem::take(&mut self.rig.joints),
            active: self.rig.active_bone,
        };
        if let Some(a) = self
            .scene
            .active_object_mut()
            .and_then(|o| o.armature_mut())
        {
            f(a, &mut sel, inv);
        }
        self.rig.bones = sel.bones;
        self.rig.joints = sel.joints;
        self.rig.active_bone = sel.active;
        self.status = label.to_string();
    }

    pub(super) fn bone_add(&mut self) {
        let at = self.camera.target;
        self.arm_edit_op("Bone added", |a, sel, inv| {
            let head = inv.transform_point3(at);
            let n = a.add("Bone", head, head + Vec3::Z, None, false);
            sel.only(n);
        });
        self.tool = Tool::Move;
    }

    pub(super) fn bone_extrude(&mut self) {
        self.arm_edit_op("Extruded: drag the new tip", |a, sel, _| {
            let mut tails: Vec<usize> = sel.joints.iter().filter(|j| j.1).map(|j| j.0).collect();
            if tails.is_empty() {
                tails.extend(sel.active);
            }
            tails.sort();
            tails.dedup();
            sel.bones.clear();
            sel.joints.clear();
            for b in tails {
                if b < a.bones.len() {
                    let n = a.extrude(b);
                    sel.joints.insert((n, true));
                    sel.active = Some(n);
                }
            }
        });
        self.tool = Tool::Move;
    }

    pub(super) fn bone_subdivide(&mut self) {
        self.arm_edit_op("Subdivided", |a, sel, _| {
            let mut list: Vec<usize> = sel.bones.iter().copied().collect();
            list.sort();
            for b in list {
                a.subdivide(b, 1);
            }
        });
    }

    pub(super) fn bone_delete(&mut self) {
        if self.rig.bones.is_empty() {
            self.status = "Select whole bones to delete (tap the middle of a bone).".into();
            return;
        }
        self.arm_edit_op("Bones deleted", |a, sel, _| {
            a.remove(&sel.bones);
            sel.clear();
        });
    }

    pub(super) fn bone_duplicate(&mut self) {
        self.arm_edit_op("Bones duplicated", |a, sel, _| {
            let mut list: Vec<usize> = sel.bones.iter().copied().collect();
            list.sort();
            let mut map = HashMap::new();
            for &b in &list {
                let mut nb = a.bones[b].clone();
                nb.name = a.unique_name(&nb.name);
                nb.head += Vec3::X * 0.2;
                nb.tail += Vec3::X * 0.2;
                nb.keys.clear();
                nb.ik = None;
                a.bones.push(nb);
                map.insert(b, a.bones.len() - 1);
            }
            for (&old, &new) in &map {
                let p = a.bones[old].parent;
                a.bones[new].parent = p.map(|p| *map.get(&p).unwrap_or(&p));
                a.bones[new].connected &= p.is_some_and(|p| map.contains_key(&p));
            }
            sel.clear();
            for &n in map.values() {
                sel.add(n);
            }
        });
        self.tool = Tool::Move;
    }

    pub(super) fn bone_symmetrize(&mut self) {
        self.arm_edit_op("Symmetrized", |a, sel, _| {
            let only = (!sel.bones.is_empty()).then(|| sel.bones.clone());
            a.symmetrize(only.as_ref());
        });
    }

    /// The active bone becomes the parent of the other selected ones.
    pub(super) fn bone_parent(&mut self, connect: bool) {
        let Some(p) = self.rig.active_bone else {
            self.status = "Select the bones, then the parent last.".into();
            return;
        };
        self.arm_edit_op("Parent set", |a, sel, _| {
            for &b in &sel.bones {
                if b != p && !a.is_ancestor(b, p) {
                    a.bones[b].parent = Some(p);
                    a.bones[b].connected = connect;
                }
            }
            a.fix_connected();
        });
    }

    pub(super) fn bone_unparent(&mut self) {
        self.arm_edit_op("Parent cleared", |a, sel, _| {
            for &b in &sel.bones {
                a.bones[b].parent = None;
                a.bones[b].connected = false;
            }
        });
    }

    // ------------------------------------------------------------------
    // Pose

    fn pose_op(&mut self, label: &str, f: impl FnOnce(&mut Armature, &HashSet<usize>)) {
        let Some(a) = self.scene.active_object().and_then(|o| o.armature()) else {
            return;
        };
        let targets: HashSet<usize> = if self.rig.bones.is_empty() {
            (0..a.bones.len()).collect()
        } else {
            self.rig.bones.clone()
        };
        self.push_undo();
        if let Some(a) = self
            .scene
            .active_object_mut()
            .and_then(|o| o.armature_mut())
        {
            f(a, &targets);
        }
        self.status = label.to_string();
    }

    pub(super) fn pose_clear(&mut self, what: u8) {
        self.pose_op("Pose cleared", |a, t| {
            for &b in t {
                let p = &mut a.bones[b].pose;
                match what {
                    0 => p.location = Vec3::ZERO,
                    1 => p.rotation = Quat::IDENTITY,
                    2 => p.scale = Vec3::ONE,
                    _ => *p = Transform::default(),
                }
            }
        });
    }

    pub(super) fn pose_copy(&mut self) {
        let Some(a) = self.scene.active_object().and_then(|o| o.armature()) else {
            return;
        };
        let list: Vec<usize> = if self.rig.bones.is_empty() {
            (0..a.bones.len()).collect()
        } else {
            self.rig.bones.iter().copied().collect()
        };
        self.rig.clipboard = list
            .into_iter()
            .map(|b| (a.bones[b].name.clone(), a.bones[b].pose.clone()))
            .collect();
        self.status = format!("Copied the pose of {} bones", self.rig.clipboard.len());
    }

    pub(super) fn pose_paste(&mut self, flipped: bool) {
        let clip = self.rig.clipboard.clone();
        if clip.is_empty() {
            self.status = "Copy a pose first.".into();
            return;
        }
        self.pose_op("Pose pasted", |a, _| {
            for (name, t) in clip {
                let (name, t) = if flipped {
                    (rig::flip_name(&name), rig::flip_pose(&t))
                } else {
                    (name, t)
                };
                if let Some(i) = a.find(&name) {
                    a.bones[i].pose = t;
                }
            }
        });
    }

    pub(super) fn pose_mirror(&mut self) {
        self.pose_op("Pose mirrored to the other side", |a, t| {
            a.mirror_pose(t);
        });
    }

    /// Makes the current pose the rest position; bound meshes keep their posed shape.
    pub(super) fn pose_apply_as_rest(&mut self) {
        let Some(arm) = self.scene.active else { return };
        if self.scene.get(arm).and_then(|o| o.armature()).is_none() {
            return;
        }
        self.push_undo();
        let ids: Vec<u64> = self
            .scene
            .objects
            .iter()
            .filter(|o| o.rig.armature == Some(arm))
            .map(|o| o.id)
            .collect();
        for id in ids {
            let skin = self.scene.get(id).and_then(|o| self.scene.skin(o));
            if let (Some(skin), Some(o)) = (skin, self.scene.get_mut(id)) {
                rig::deform(&mut o.mesh.positions, &o.rig.groups, &skin);
                o.rig.touch();
            }
        }
        if let Some(a) = self.scene.get_mut(arm).and_then(|o| o.armature_mut()) {
            a.apply_pose_as_rest();
        }
        self.status = "The pose is now the rest position.".into();
    }

    /// Keys the selected bones (or all) at the current frame.
    pub(super) fn key_bones(&mut self, all: bool) {
        let frame = self.scene.timeline.current();
        let sel = self.rig.bones.clone();
        let Some(a) = self
            .scene
            .active_object_mut()
            .and_then(|o| o.armature_mut())
        else {
            return;
        };
        // Auto IK bends the connected bones above a dragged one: they are keyed with it.
        let mut sel = sel;
        for &i in sel.clone().iter() {
            let mut cur = i;
            while a.bones[cur].connected {
                let Some(p) = a.bones[cur].parent.filter(|&p| p < a.bones.len()) else {
                    break;
                };
                if a.bones[p].pose == Transform::default() || !sel.insert(p) {
                    break;
                }
                cur = p;
            }
        }
        let mut n = 0;
        for (i, b) in a.bones.iter_mut().enumerate() {
            if all || sel.is_empty() || sel.contains(&i) {
                anim::insert(&mut b.keys, frame, b.pose.clone(), Interp::Bezier);
                n += 1;
            }
        }
        self.status = format!("Key added at frame {frame} ({n} bones)");
    }

    pub(super) fn insert_bone_keys(&mut self) {
        self.push_undo();
        self.key_bones(false);
    }

    pub(super) fn delete_bone_keys(&mut self) {
        let frame = self.scene.timeline.current();
        self.pose_op(&format!("Bone keys at frame {frame} deleted"), |a, t| {
            for &b in t {
                anim::delete(&mut a.bones[b].keys, frame);
            }
        });
    }

    pub(super) fn clear_bone_keys(&mut self) {
        self.pose_op("Bone animation cleared", |a, t| {
            for &b in t {
                a.bones[b].keys.clear();
            }
        });
    }

    /// Frames with keys on the active armature's bones or the active mesh's shape keys.
    pub(super) fn rig_key_frames(&self) -> Vec<i32> {
        let mut out = Vec::new();
        for o in &self.scene.objects {
            if !self.scene.selected.contains(&o.id) && self.scene.active != Some(o.id) {
                continue;
            }
            if let Some(a) = o.armature() {
                for b in &a.bones {
                    out.extend(b.keys.iter().map(|k| k.frame));
                }
            }
            for s in &o.rig.shapes {
                out.extend(s.keys.iter().map(|k| k.frame));
            }
        }
        out
    }

    /// Adds an IK to the active bone with a new target bone at its tip.
    pub(super) fn bone_add_ik(&mut self) {
        let Some(b) = self.rig.active_bone else {
            self.status = "Tap a bone first.".into();
            return;
        };
        let Some(a) = self.scene.active_object().and_then(|o| o.armature()) else {
            return;
        };
        if b >= a.bones.len() {
            return;
        }
        let posed = a.posed();
        let (_, tail) = a.posed_points(&posed)[b];
        self.push_undo();
        let mut made = None;
        if let Some(a) = self
            .scene
            .active_object_mut()
            .and_then(|o| o.armature_mut())
        {
            let len = a.bones[b].length() * 0.4;
            let dir = (a.bones[b].tail - a.bones[b].head).normalize_or(Vec3::Z);
            let name = format!("{}.IK", a.bones[b].name);
            // The target sits where the tip is now (rest space = posed point for a root bone).
            let t = a.add(&name, tail, tail + dir * len, None, false);
            a.bones[t].deform = false;
            let chain = if a.bones[b].parent.is_some() { 2 } else { 1 };
            a.bones[b].ik = Some(Ik { target: t, chain });
            made = Some(t);
        }
        if let Some(t) = made {
            self.select_bone(t, false);
        }
        self.status = "IK added: move the new target bone and the limb follows.".into();
    }

    // ------------------------------------------------------------------
    // Binding meshes

    /// Binds meshes to an armature and makes their weights.
    pub(super) fn bind(&mut self, meshes: &[u64], arm: u64, how: Bind) {
        let Some(arm_obj) = self.scene.get(arm) else {
            return;
        };
        let Some(a) = arm_obj.armature() else { return };
        let wa = arm_obj.transform.matrix();
        let deform: Vec<usize> = (0..a.bones.len()).filter(|&i| a.bones[i].deform).collect();
        if deform.is_empty() {
            self.status = "The armature has no deforming bones.".into();
            return;
        }
        let names: Vec<String> = deform.iter().map(|&i| a.bones[i].name.clone()).collect();
        let rest: Vec<(Vec3, Vec3)> = deform
            .iter()
            .map(|&i| {
                (
                    wa.transform_point3(a.bones[i].head),
                    wa.transform_point3(a.bones[i].tail),
                )
            })
            .collect();
        self.scene
            .sync_hierarchy(&mut self.hier_prev, &HashSet::new());
        self.push_undo();
        let mut done = 0;
        for &id in meshes {
            let Some(o) = self.scene.get(id).filter(|o| o.is_mesh()) else {
                continue;
            };
            let inv = o.transform.matrix().inverse();
            let segs: Vec<(Vec3, Vec3)> = rest
                .iter()
                .map(|&(h, t)| (inv.transform_point3(h), inv.transform_point3(t)))
                .collect();
            let w = match how {
                Bind::Automatic => rig::heat_weights(&o.mesh, &segs),
                Bind::Envelope => rig::envelope_weights(&o.mesh.positions, &segs),
                Bind::Empty => vec![vec![0.0; o.mesh.positions.len()]; segs.len()],
            };
            let n = o.mesh.positions.len();
            let o = self.scene.get_mut(id).unwrap();
            o.rig.armature = Some(arm);
            for (k, name) in names.iter().enumerate() {
                let g = o.rig.ensure_group(name, n);
                if how != Bind::Empty {
                    o.rig.groups[g].w = w[k].clone();
                }
            }
            o.rig.touch();
            if o.parent != Some(arm) {
                self.scene.set_parent(arm, &[id]);
            }
            done += 1;
        }
        self.scene
            .sync_hierarchy(&mut self.hier_prev, &HashSet::new());
        let what = match how {
            Bind::Automatic => "automatic weights",
            Bind::Envelope => "envelope weights",
            Bind::Empty => "empty groups",
        };
        self.status = format!("Bound {done} mesh(es) to the armature with {what}.");
    }

    /// Object Mode: binds the selected meshes to the active armature.
    pub(super) fn bind_selected(&mut self, how: Bind) {
        let Some(arm) = self
            .scene
            .active
            .filter(|&a| self.scene.get(a).is_some_and(|o| o.armature().is_some()))
        else {
            self.status = "Select the meshes, then the armature last (active).".into();
            return;
        };
        let meshes: Vec<u64> = self
            .scene
            .objects
            .iter()
            .filter(|o| o.is_mesh() && self.scene.selected.contains(&o.id))
            .map(|o| o.id)
            .collect();
        if meshes.is_empty() {
            self.status = "Select the meshes too (Multi), then the armature last.".into();
            return;
        }
        self.bind(&meshes, arm, how);
    }

    pub(super) fn add_armature(&mut self, human: bool) {
        self.push_undo();
        if self.mode != Mode::Object {
            self.set_mode(Mode::Object);
        }
        let t = self.camera.target;
        let loc = if human { Vec3::new(t.x, t.y, 0.0) } else { t };
        let a = if human {
            Armature::human()
        } else {
            Armature::single()
        };
        let id = self.scene.add_special(
            ObjectKind::Armature(a),
            Transform {
                location: loc,
                ..Default::default()
            },
        );
        if human {
            let name = self.scene.unique_name("Rig");
            if let Some(o) = self.scene.get_mut(id) {
                o.name = name;
            }
        }
        self.scene.select_only(id);
        self.status = if human {
            "Human skeleton added. Bind a body: select it, then the rig, Object ▸ Bind.".into()
        } else {
            "Armature added. Edit Mode: extrude bones (E). Pose Mode: pose them.".into()
        };
    }

    // ------------------------------------------------------------------
    // Weight Paint

    /// Keeps the weight-paint mesh in step. False when there is nothing to paint.
    pub(super) fn sync_weight(&mut self) -> bool {
        let Some(o) = self.scene.active_object().filter(|o| o.is_mesh()) else {
            return false;
        };
        if o.rig.groups.is_empty() {
            return false;
        }
        let id = o.id;
        let key = super::hash_object(o) ^ self.scene.rig_key(o);
        let g = o.rig.active_group.min(o.rig.groups.len() - 1);
        let gkey = key ^ (g as u64).wrapping_mul(0x9e37_79b9);
        let stale = !matches!(&self.rig.wmesh, Some(w) if w.id == id && w.key == key);
        let needs_base =
            stale && self.stroke.is_none() || self.rig.wmesh.as_ref().is_none_or(|w| w.id != id);
        let needs_gpu = !matches!(&self.rig.wgpu, Some((i, k, _)) if *i == id && *k == gkey);
        if needs_base || needs_gpu {
            let skin = self.scene.skin(o);
            let base = o.rig_base(skin.as_deref());
            if needs_base {
                let mut neighbors = vec![Vec::new(); base.positions.len()];
                for (a, b) in base.edges() {
                    neighbors[a as usize].push(b);
                    neighbors[b as usize].push(a);
                }
                self.rig.wmesh = Some(WeightMesh {
                    id,
                    key,
                    pick: Arc::new(PaintMesh::new(&base)),
                    normals: base.vertex_normals(),
                    pos: base.positions.clone(),
                    neighbors,
                });
            }
            if needs_gpu {
                let w = &o.rig.groups[g].w;
                let gpu = MeshGpuData::build_with(&base, o.smooth, Some(w));
                self.rig.wgpu = Some((id, gkey, Arc::new(gpu)));
            }
        }
        true
    }

    /// The heat-map mesh shown for the active object in Weight Paint.
    pub(super) fn weight_gpu(&self, id: u64) -> Option<Arc<MeshGpuData>> {
        match &self.rig.wgpu {
            Some((i, _, g)) if *i == id && self.mode == Mode::Weight => Some(g.clone()),
            _ => None,
        }
    }

    pub(super) fn weight_hit(&self, lo: Vec3, ld: Vec3) -> Option<Vec3> {
        let w = self.rig.wmesh.as_ref()?;
        if Some(w.id) != self.scene.active {
            return None;
        }
        w.pick.raycast(lo, ld).map(|(_, p, _)| p)
    }

    pub(super) fn weight_sample(&mut self, screen: Vec2, view: &ViewInfo) {
        let Some((lo, ld, _)) = self.local_ray(view, screen) else {
            return;
        };
        let Some(hit) = self.weight_hit(lo, ld) else {
            return;
        };
        let Some(wm) = &self.rig.wmesh else { return };
        let Some((i, _)) = wm.pos.iter().enumerate().min_by(|a, b| {
            a.1.distance_squared(hit)
                .total_cmp(&b.1.distance_squared(hit))
        }) else {
            return;
        };
        let Some(o) = self.scene.active_object() else {
            return;
        };
        let g = o.rig.active_group.min(o.rig.groups.len().saturating_sub(1));
        if let Some(w) = o.rig.groups.get(g).and_then(|g| g.w.get(i)) {
            self.rig.weight = *w;
            self.status = format!("Weight {:.2}", w);
        }
    }

    pub(super) fn weight_dab(&mut self, screen: Vec2, pressure: f32, view: &ViewInfo) {
        let Some((lo, ld, m)) = self.local_ray(view, screen) else {
            return;
        };
        let Some(hit) = self.weight_hit(lo, ld) else {
            return;
        };
        let Some(st) = self.stroke.as_ref() else {
            return;
        };
        let blur = st.brush == crate::sculpt::Brush::Smooth;
        let target = if st.invert { 0.0 } else { self.rig.weight };
        let pr = self.brush.shape_pressure(pressure);
        let r_px = if self.brush.pressure_radius {
            self.brush.radius * pr.max(0.1)
        } else {
            self.brush.radius
        };
        let hit_world = m.transform_point3(hit);
        let world_r = view.units_per_point(hit_world) * r_px;
        let r = m.inverse().transform_vector3(view.right).length() * world_r;
        let strength = self.rig.weight_strength
            * if self.brush.pressure_strength {
                pr
            } else {
                1.0
            }
            * 0.5;
        if !self.stroke.as_ref().is_some_and(|s| s.undo_pushed) {
            self.push_undo();
            if let Some(s) = self.stroke.as_mut() {
                s.undo_pushed = true;
            }
        }
        let normalize = self.rig.auto_normalize;
        let Some(wm) = self.rig.wmesh.as_ref() else {
            return;
        };
        let Some(o) = self.scene.active_object_mut() else {
            return;
        };
        if o.rig.groups.is_empty() {
            return;
        }
        let g = o.rig.active_group.min(o.rig.groups.len() - 1);
        let n = wm.pos.len().min(o.rig.groups[g].w.len());
        let mut changed = Vec::new();
        for i in 0..n {
            let d = wm.pos[i].distance(hit);
            if d > r || wm.normals[i].dot(ld) > 0.35 {
                continue;
            }
            let x = 1.0 - (d / r.max(1e-9)).powi(2);
            let f = (x * x * strength).clamp(0.0, 1.0);
            let w = o.rig.groups[g].w[i];
            let goal = if blur {
                let nb = &wm.neighbors[i];
                if nb.is_empty() {
                    continue;
                }
                nb.iter()
                    .map(|&j| o.rig.groups[g].w.get(j as usize).copied().unwrap_or(0.0))
                    .sum::<f32>()
                    / nb.len() as f32
            } else {
                target
            };
            changed.push((i, (w + (goal - w) * f).clamp(0.0, 1.0)));
        }
        for &(i, w) in &changed {
            o.rig.groups[g].w[i] = w;
            if normalize {
                let others: f32 = o
                    .rig
                    .groups
                    .iter()
                    .enumerate()
                    .filter(|(k, _)| *k != g)
                    .map(|(_, h)| h.w.get(i).copied().unwrap_or(0.0))
                    .sum();
                if others > 1e-6 {
                    let s = ((1.0 - w) / others).max(0.0);
                    for (k, h) in o.rig.groups.iter_mut().enumerate() {
                        if k != g {
                            if let Some(x) = h.w.get_mut(i) {
                                *x *= s;
                            }
                        }
                    }
                }
            }
        }
        if !changed.is_empty() {
            o.rig.touch();
        }
    }

    pub(super) fn weight_key(&mut self, key: egui::Key, mods: egui::Modifiers) -> bool {
        use egui::Key;
        if mods.command {
            return false;
        }
        match key {
            Key::D => self.rig.weight_tool = WeightTool::Draw,
            Key::S => self.rig.weight_tool = WeightTool::Blur,
            Key::E => self.rig.weight_tool = WeightTool::Sample,
            Key::OpenBracket => self.brush.radius = (self.brush.radius / 1.15).max(4.0),
            Key::CloseBracket => self.brush.radius = (self.brush.radius * 1.15).min(300.0),
            _ => return false,
        }
        true
    }

    /// Group-wide weight tools for the active group.
    fn group_op(&mut self, id: u64, label: &str, f: impl FnOnce(&mut rig::Rig, usize)) {
        let Some(o) = self.scene.get(id) else { return };
        if o.rig.groups.is_empty() {
            return;
        }
        self.push_undo();
        if let Some(o) = self.scene.get_mut(id) {
            let g = o.rig.active_group.min(o.rig.groups.len() - 1);
            f(&mut o.rig, g);
            o.rig.touch();
        }
        self.status = label.to_string();
    }

    // ------------------------------------------------------------------
    // Keys

    pub(super) fn rig_key(&mut self, key: egui::Key, mods: egui::Modifiers) -> bool {
        use egui::Key;
        if self.mode == Mode::Pose {
            match key {
                Key::I if mods.alt => self.delete_bone_keys(),
                Key::I => self.insert_bone_keys(),
                Key::R if mods.alt => self.pose_clear(1),
                Key::G if mods.alt => self.pose_clear(0),
                Key::S if mods.alt => self.pose_clear(2),
                Key::C if mods.command => self.pose_copy(),
                Key::V if mods.command && mods.shift => self.pose_paste(true),
                Key::V if mods.command => self.pose_paste(false),
                Key::A if mods.alt => self.rig_select_all(0),
                Key::A => self.rig_select_all(1),
                Key::OpenBracket => self.rig_select_parent(false),
                Key::CloseBracket => self.rig_select_parent(true),
                Key::X | Key::Delete | Key::Backspace => {}
                _ => return false,
            }
            return true;
        }
        if self.arm_edit() {
            match key {
                Key::E => self.bone_extrude(),
                Key::A if mods.shift => self.bone_add(),
                Key::A if mods.alt => self.rig_select_all(0),
                Key::A => self.rig_select_all(1),
                Key::D if mods.shift => self.bone_duplicate(),
                Key::X | Key::Delete | Key::Backspace => self.bone_delete(),
                Key::P if mods.alt => self.bone_unparent(),
                Key::P if mods.command => self.bone_parent(mods.shift),
                Key::OpenBracket => self.rig_select_parent(false),
                Key::CloseBracket => self.rig_select_parent(true),
                // Mesh-only tools have no meaning for bones.
                Key::I
                | Key::K
                | Key::O
                | Key::L
                | Key::U
                | Key::M
                | Key::J
                | Key::V
                | Key::Y
                | Key::Num1
                | Key::Num2
                | Key::Num3 => {}
                Key::F if !mods.command => {}
                _ => return false,
            }
            return true;
        }
        false
    }

    // ------------------------------------------------------------------
    // Drawing

    /// Bones of the armature being posed or edited (or bending the mesh in Weight Paint), on
    /// top of everything.
    pub(super) fn rig_overlay(&self, front: &mut Overlay, ppp: f32) {
        if self.mode == Mode::Object {
            // Selected armatures show through the body they move, as outlines.
            for o in &self.scene.objects {
                let Some(a) = o.armature() else { continue };
                if !o.visible || !self.scene.selected.contains(&o.id) {
                    continue;
                }
                let col = if self.scene.active == Some(o.id) {
                    [1.0, 0.75, 0.35, 0.9]
                } else {
                    [0.95, 0.5, 0.1, 0.8]
                };
                let wa = o.transform.matrix();
                for (i, m) in a.posed().into_iter().enumerate() {
                    let c = a.octahedron(i, wa * m);
                    for (x, y) in Armature::octa_edges() {
                        front.line(c[x], c[y], col);
                    }
                }
            }
            return;
        }
        let (arm, edit) = match self.mode {
            Mode::Pose => (self.scene.active, false),
            Mode::Edit if self.arm_edit() => (self.scene.active, true),
            Mode::Weight => (
                self.scene.active_object().and_then(|o| o.rig.armature),
                false,
            ),
            _ => return,
        };
        let Some(o) = arm.and_then(|a| self.scene.get(a)) else {
            return;
        };
        let Some(a) = o.armature() else { return };
        let wa = o.transform.matrix();
        let mats: Vec<Mat4> = if edit { a.rest() } else { a.posed() }
            .into_iter()
            .map(|m| wa * m)
            .collect();
        // In Weight Paint the bone of the active group is lit.
        let lit_group = (self.mode == Mode::Weight)
            .then(|| self.scene.active_object())
            .flatten()
            .and_then(|m| m.rig.groups.get(m.rig.active_group))
            .and_then(|g| a.find(&g.name));
        let pts = a.posed_points(&mats);
        for (i, b) in a.bones.iter().enumerate() {
            let sel = self.rig.bones.contains(&i) || lit_group == Some(i);
            let active = self.rig.active_bone == Some(i) && self.mode != Mode::Weight;
            let (line, fill) = match (edit, sel, active) {
                (true, true, true) => ([1.0, 0.85, 0.4, 1.0], [1.0, 0.7, 0.3, 0.35]),
                (true, true, false) => ([1.0, 0.6, 0.15, 1.0], [1.0, 0.6, 0.15, 0.3]),
                (false, true, true) => ([0.65, 0.95, 1.0, 1.0], [0.35, 0.75, 1.0, 0.4]),
                (false, true, false) => ([0.3, 0.7, 1.0, 1.0], [0.3, 0.6, 1.0, 0.3]),
                _ => ([0.08, 0.08, 0.08, 0.9], [0.55, 0.57, 0.6, 0.22]),
            };
            let (line, fill) = if !b.deform && !sel {
                ([0.25, 0.08, 0.3, 0.9], [0.6, 0.3, 0.65, 0.22])
            } else {
                (line, fill)
            };
            let c = a.octahedron(i, mats[i]);
            for t in [
                [0, 2, 1],
                [0, 3, 2],
                [0, 4, 3],
                [0, 1, 4],
                [5, 1, 2],
                [5, 2, 3],
                [5, 3, 4],
                [5, 4, 1],
            ] {
                front.tri(c[t[0]], c[t[1]], c[t[2]], fill);
            }
            for (x, y) in Armature::octa_edges() {
                front.line(c[x], c[y], line);
            }
            // Dashed line to an unconnected parent.
            if let Some(p) = b.parent.filter(|_| !b.connected) {
                if let Some(&(_, pt)) = pts.get(p) {
                    let h = pts[i].0;
                    for k in 0..8 {
                        let a0 = k as f32 / 8.0;
                        let a1 = a0 + 0.5 / 8.0;
                        front.line(pt.lerp(h, a0), pt.lerp(h, a1), [0.0, 0.0, 0.0, 0.5]);
                    }
                }
            }
            // IK: a yellow line from the tip to the target.
            if let Some(ik) = &b.ik {
                if let Some(&(th, _)) = pts.get(ik.target) {
                    front.line(pts[i].1, th, [1.0, 0.85, 0.2, 0.9]);
                }
            }
            if edit {
                for (tail, p) in [(false, pts[i].0), (true, pts[i].1)] {
                    let s = self.rig.joints.contains(&(i, tail));
                    let col = if s {
                        [1.0, 0.65, 0.2, 1.0]
                    } else {
                        [0.05, 0.05, 0.05, 1.0]
                    };
                    front.point(p, col, (if s { 9.0 } else { 7.0 }) * ppp);
                }
            }
        }
    }

    // ------------------------------------------------------------------
    // Menus and panels

    pub(super) fn armature_menu(&mut self, ui: &mut egui::Ui) {
        let items: [(&str, u8); 11] = [
            ("Add bone (Shift+A)", 0),
            ("Extrude (E)", 1),
            ("Subdivide", 2),
            ("Duplicate (Shift+D)", 3),
            ("Delete (X)", 4),
            ("Symmetrize (.L → .R)", 5),
            ("Make parent (Ctrl+P)", 6),
            ("Make parent, connected", 7),
            ("Clear parent (Alt+P)", 8),
            ("Select parent ([)", 9),
            ("Select children (])", 10),
        ];
        for (name, k) in items {
            if ui.button(name).clicked() {
                match k {
                    0 => self.bone_add(),
                    1 => self.bone_extrude(),
                    2 => self.bone_subdivide(),
                    3 => self.bone_duplicate(),
                    4 => self.bone_delete(),
                    5 => self.bone_symmetrize(),
                    6 => self.bone_parent(false),
                    7 => self.bone_parent(true),
                    8 => self.bone_unparent(),
                    9 => self.rig_select_parent(false),
                    _ => self.rig_select_parent(true),
                }
                ui.close();
            }
        }
    }

    pub(super) fn pose_menu(&mut self, ui: &mut egui::Ui) {
        ui.checkbox(&mut self.rig.auto_ik, "Auto IK (drag bends the limb)");
        ui.separator();
        let items: [(&str, u8); 14] = [
            ("Insert key (I)", 0),
            ("Delete key (Alt+I)", 1),
            ("Key the whole pose", 2),
            ("Clear rotation (Alt+R)", 3),
            ("Clear location (Alt+G)", 4),
            ("Clear scale (Alt+S)", 5),
            ("Clear pose", 6),
            ("Copy pose (Ctrl+C)", 7),
            ("Paste pose (Ctrl+V)", 8),
            ("Paste flipped (Ctrl+Shift+V)", 9),
            ("Mirror to the other side", 10),
            ("Add IK with a new target", 11),
            ("Apply pose as rest pose", 12),
            ("Clear bone animation", 13),
        ];
        for (name, k) in items {
            if ui.button(name).clicked() {
                match k {
                    0 => self.insert_bone_keys(),
                    1 => self.delete_bone_keys(),
                    2 => {
                        self.push_undo();
                        self.key_bones(true);
                    }
                    3 => self.pose_clear(1),
                    4 => self.pose_clear(0),
                    5 => self.pose_clear(2),
                    6 => self.pose_clear(3),
                    7 => self.pose_copy(),
                    8 => self.pose_paste(false),
                    9 => self.pose_paste(true),
                    10 => self.pose_mirror(),
                    11 => self.bone_add_ik(),
                    12 => self.pose_apply_as_rest(),
                    _ => self.clear_bone_keys(),
                }
                ui.close();
            }
        }
    }

    pub(super) fn weight_menu(&mut self, ui: &mut egui::Ui) {
        for t in WeightTool::ALL {
            if ui
                .add(egui::Button::selectable(
                    self.rig.weight_tool == t,
                    t.name(),
                ))
                .clicked()
            {
                self.rig.weight_tool = t;
                ui.close();
            }
        }
        ui.separator();
        ui.checkbox(&mut self.rig.auto_normalize, "Auto normalize");
        let Some(id) = self.scene.active else { return };
        ui.separator();
        self.group_tools(ui, id);
    }

    fn group_tools(&mut self, ui: &mut egui::Ui, id: u64) {
        if ui.button("Normalize all").clicked() {
            self.group_op(id, "Weights normalized", |r, _| {
                let mut w: Vec<Vec<f32>> = r.groups.iter().map(|g| g.w.clone()).collect();
                rig::normalize_weights(&mut w, 0.0);
                for (g, w) in r.groups.iter_mut().zip(w) {
                    g.w = w;
                }
            });
            ui.close();
        }
        if ui.button("Clean (drop weights below 0.05)").clicked() {
            self.group_op(id, "Small weights removed", |r, _| {
                for g in &mut r.groups {
                    for w in &mut g.w {
                        if *w < 0.05 {
                            *w = 0.0;
                        }
                    }
                }
            });
            ui.close();
        }
        if ui.button("Smooth active group").clicked() {
            let nb = self.scene.get(id).map(|o| {
                let mut nb = vec![Vec::new(); o.mesh.positions.len()];
                for (a, b) in o.mesh.edges() {
                    nb[a as usize].push(b as usize);
                    nb[b as usize].push(a as usize);
                }
                nb
            });
            if let Some(nb) = nb {
                self.group_op(id, "Group smoothed", |r, g| {
                    for _ in 0..3 {
                        let old = r.groups[g].w.clone();
                        for (i, n) in nb.iter().enumerate() {
                            if !n.is_empty() && i < old.len() {
                                let avg = n
                                    .iter()
                                    .map(|&j| old.get(j).copied().unwrap_or(0.0))
                                    .sum::<f32>()
                                    / n.len() as f32;
                                r.groups[g].w[i] = old[i] * 0.5 + avg * 0.5;
                            }
                        }
                    }
                });
            }
            ui.close();
        }
        if ui.button("Invert active group").clicked() {
            self.group_op(id, "Group inverted", |r, g| {
                for w in &mut r.groups[g].w {
                    *w = 1.0 - *w;
                }
            });
            ui.close();
        }
        if ui.button("Mirror active group to the other side").clicked() {
            let pos = self.scene.get(id).map(|o| o.mesh.positions.clone());
            if let Some(pos) = pos {
                self.group_op(id, "Weights mirrored", |r, g| {
                    let name = rig::flip_name(&r.groups[g].name);
                    let n = pos.len();
                    let dst = r.ensure_group(&name, n);
                    let src = r.groups[g].w.clone();
                    let map = rig::vertex_map(
                        &pos,
                        &pos.iter()
                            .map(|p| Vec3::new(-p.x, p.y, p.z))
                            .collect::<Vec<_>>(),
                    );
                    // map[j] is the vertex on the far side of j.
                    let out: Vec<f32> = (0..n)
                        .map(|j| src.get(map[j]).copied().unwrap_or(0.0))
                        .collect();
                    if dst == g {
                        // Same name both sides (a center bone): make it symmetric.
                        r.groups[g].w = src.iter().zip(&out).map(|(a, b)| a.max(*b)).collect();
                    } else {
                        r.groups[dst].w = out;
                    }
                });
            }
            ui.close();
        }
    }

    pub(super) fn weight_panel(&mut self, ui: &mut egui::Ui) {
        ui.horizontal_wrapped(|ui| {
            for t in WeightTool::ALL {
                if ui
                    .add(egui::Button::selectable(
                        self.rig.weight_tool == t,
                        t.name(),
                    ))
                    .on_hover_text(t.tip())
                    .clicked()
                {
                    self.rig.weight_tool = t;
                }
            }
        });
        ui.add(egui::Slider::new(&mut self.rig.weight, 0.0..=1.0).text("Weight"));
        ui.add(egui::Slider::new(&mut self.rig.weight_strength, 0.0..=1.0).text("Strength"));
        ui.add(egui::Slider::new(&mut self.brush.radius, 4.0..=300.0).text("Size"));
        ui.checkbox(&mut self.rig.auto_normalize, "Auto normalize")
            .on_hover_text("Keep the weights of each vertex adding up to 1");
        ui.small("Invert (hold the second quick button) paints 0.");
    }

    /// Vertex groups of a mesh: list, add, remove, assign in Edit Mode.
    pub(super) fn groups_panel(&mut self, ui: &mut egui::Ui, id: u64) {
        let Some(o) = self.scene.get(id) else { return };
        let names: Vec<String> = o.rig.groups.iter().map(|g| g.name.clone()).collect();
        let active = o.rig.active_group;
        let n = o.mesh.positions.len();
        let mut pick = None;
        egui::ScrollArea::vertical()
            .max_height(160.0)
            .id_salt(("groups", id))
            .show(ui, |ui| {
                for (k, name) in names.iter().enumerate() {
                    if ui.selectable_label(k == active, name).clicked() {
                        pick = Some(k);
                    }
                }
                if names.is_empty() {
                    ui.weak("No vertex groups.");
                }
            });
        if let Some(k) = pick {
            if let Some(o) = self.scene.get_mut(id) {
                o.rig.active_group = k;
                o.rig.touch();
            }
        }
        ui.horizontal(|ui| {
            if ui.button("＋ Group").clicked() {
                self.push_undo();
                if let Some(o) = self.scene.get_mut(id) {
                    let name = o.rig.unique_group_name("Group");
                    o.rig.active_group = o.rig.ensure_group(&name, n);
                }
            }
            if ui
                .add_enabled(!names.is_empty(), egui::Button::new("－"))
                .on_hover_text("Remove the active group")
                .clicked()
            {
                self.push_undo();
                if let Some(o) = self.scene.get_mut(id) {
                    let g = o.rig.active_group.min(o.rig.groups.len() - 1);
                    o.rig.groups.remove(g);
                    o.rig.active_group = g.saturating_sub(1);
                    o.rig.touch();
                }
            }
        });
        if let Some(name) = names.get(active).cloned() {
            let mut text = name.clone();
            ui.horizontal(|ui| {
                ui.label("Name");
                if ui.text_edit_singleline(&mut text).lost_focus() && text != name {
                    self.push_undo();
                    if let Some(o) = self.scene.get_mut(id) {
                        let t = o.rig.unique_group_name(text.trim());
                        o.rig.groups[active].name = t;
                        o.rig.touch();
                    }
                }
            });
        }
        if self.mode == Mode::Edit && !names.is_empty() {
            ui.horizontal(|ui| {
                ui.add(egui::Slider::new(&mut self.rig.weight, 0.0..=1.0).text("Weight"));
            });
            ui.horizontal(|ui| {
                let sel = self.edit_sel.clone();
                let w = self.rig.weight;
                if ui
                    .button("Assign")
                    .on_hover_text("Give the selected vertices the weight")
                    .clicked()
                {
                    self.group_op(id, "Assigned", |r, g| {
                        for &i in &sel {
                            if let Some(x) = r.groups[g].w.get_mut(i as usize) {
                                *x = w;
                            }
                        }
                    });
                }
                if ui.button("Remove").clicked() {
                    self.group_op(id, "Removed from the group", |r, g| {
                        for &i in &sel {
                            if let Some(x) = r.groups[g].w.get_mut(i as usize) {
                                *x = 0.0;
                            }
                        }
                    });
                }
                if ui
                    .button("Select")
                    .on_hover_text("Select the vertices in the group")
                    .clicked()
                {
                    if let Some(o) = self.scene.get(id) {
                        if let Some(g) = o.rig.groups.get(o.rig.active_group) {
                            self.edit_sel.extend(
                                g.w.iter()
                                    .enumerate()
                                    .filter(|(_, &w)| w > 0.0)
                                    .map(|(i, _)| i as u32),
                            );
                        }
                    }
                }
            });
        }
        if !names.is_empty() && self.mode != Mode::Edit {
            ui.menu_button("Weight tools", |ui| self.group_tools(ui, id));
        }
    }

    /// Armature binding of a mesh.
    pub(super) fn bind_panel(&mut self, ui: &mut egui::Ui, id: u64) {
        let Some(o) = self.scene.get(id) else { return };
        let cur = o.rig.armature;
        let arms: Vec<(u64, String)> = self
            .scene
            .objects
            .iter()
            .filter(|a| a.armature().is_some())
            .map(|a| (a.id, a.name.clone()))
            .collect();
        let cur_name = cur
            .and_then(|c| arms.iter().find(|a| a.0 == c))
            .map_or("None".to_string(), |a| a.1.clone());
        let mut pick: Option<Option<u64>> = None;
        ui.horizontal(|ui| {
            ui.label("Armature");
            egui::ComboBox::from_id_salt(("armature", id))
                .selected_text(cur_name)
                .show_ui(ui, |ui| {
                    if ui.selectable_label(cur.is_none(), "None").clicked() {
                        pick = Some(None);
                    }
                    for (aid, name) in &arms {
                        if ui.selectable_label(cur == Some(*aid), name).clicked() {
                            pick = Some(Some(*aid));
                        }
                    }
                });
        });
        if let Some(p) = pick {
            self.push_undo();
            if let Some(o) = self.scene.get_mut(id) {
                o.rig.armature = p;
                o.rig.touch();
            }
        }
        if arms.is_empty() {
            ui.weak("Add an armature first: Add ▸ Armature.");
            return;
        }
        let target = cur.or(arms.first().map(|a| a.0));
        if let Some(arm) = target {
            ui.horizontal_wrapped(|ui| {
                if ui
                    .button("Automatic weights")
                    .on_hover_text("Bind and work out how strongly each bone pulls each vertex")
                    .clicked()
                {
                    self.bind(&[id], arm, Bind::Automatic);
                }
                if ui.button("Envelope").clicked() {
                    self.bind(&[id], arm, Bind::Envelope);
                }
                if ui
                    .button("Empty groups")
                    .on_hover_text("Bind with a group per bone and paint the weights yourself")
                    .clicked()
                {
                    self.bind(&[id], arm, Bind::Empty);
                }
            });
        }
    }

    /// Shape keys of a mesh: Basis, then the keys with their values.
    pub(super) fn shapes_panel(&mut self, ui: &mut egui::Ui, id: u64) {
        let Some(o) = self.scene.get(id) else { return };
        let n = o.mesh.positions.len();
        let active = o.rig.active_shape;
        let shapes = o.rig.shapes.clone();
        let editing = matches!(self.mode, Mode::Edit | Mode::Sculpt);
        let frame = self.scene.timeline.current();
        let mut set_active: Option<Option<usize>> = None;
        let mut changed: Option<(usize, f32, bool)> = None;
        let mut key_it: Option<usize> = None;
        if ui.selectable_label(active.is_none(), "Basis").clicked() {
            set_active = Some(None);
        }
        for (k, s) in shapes.iter().enumerate() {
            ui.horizontal(|ui| {
                if ui.selectable_label(active == Some(k), &s.name).clicked() {
                    set_active = Some(Some(k));
                }
                let mut v = s.value;
                let mut on = !s.mute;
                // Keep the row inside the properties panel instead of widening it.
                ui.spacing_mut().slider_width = (ui.available_width() - 160.0).clamp(50.0, 140.0);
                let r = ui.add(egui::Slider::new(&mut v, 0.0..=1.0).show_value(true));
                if ui
                    .checkbox(&mut on, "")
                    .on_hover_text("Use this key")
                    .changed()
                {
                    changed = Some((k, v, !on));
                }
                if r.changed() {
                    changed = Some((k, v, s.mute));
                }
                let keyed = s.keys.iter().any(|kk| kk.frame == frame);
                if ui
                    .add(egui::Button::selectable(keyed, "◆"))
                    .on_hover_text("Key the value at this frame")
                    .clicked()
                {
                    key_it = Some(k);
                }
            });
        }
        if let Some(a) = set_active {
            if let Some(o) = self.scene.get_mut(id) {
                o.rig.active_shape = a;
            }
            if editing {
                self.status = match a {
                    Some(k) => format!("Now editing shape key {}", shapes[k].name),
                    None => "Now editing the Basis".into(),
                };
            }
        }
        if let Some((k, v, mute)) = changed {
            if let Some(o) = self.scene.get_mut(id) {
                if let Some(s) = o.rig.shapes.get_mut(k) {
                    s.value = v;
                    s.mute = mute;
                }
                o.rig.touch();
            }
        }
        if let Some(k) = key_it {
            self.push_undo();
            if let Some(o) = self.scene.get_mut(id) {
                if let Some(s) = o.rig.shapes.get_mut(k) {
                    rig::insert_value(&mut s.keys, frame, s.value);
                }
            }
            self.status = format!("Shape value keyed at frame {frame}");
        }
        ui.horizontal_wrapped(|ui| {
            if ui
                .button("＋ Key")
                .on_hover_text("New shape key: change it in Edit or Sculpt Mode")
                .clicked()
            {
                self.push_undo();
                if let Some(o) = self.scene.get_mut(id) {
                    let k = o.rig.add_shape("Key", n, false);
                    o.rig.active_shape = Some(k);
                }
                self.status = "Shape key added: enter Edit or Sculpt Mode to shape it.".into();
            }
            if ui
                .add_enabled(!shapes.is_empty(), egui::Button::new("From mix"))
                .on_hover_text("New key that starts as the current blend")
                .clicked()
            {
                self.push_undo();
                if let Some(o) = self.scene.get_mut(id) {
                    let k = o.rig.add_shape("Mix", n, true);
                    o.rig.active_shape = Some(k);
                }
            }
            if ui
                .add_enabled(active.is_some(), egui::Button::new("－"))
                .on_hover_text("Delete the selected key")
                .clicked()
            {
                self.push_undo();
                if let Some(o) = self.scene.get_mut(id) {
                    if let Some(k) = o.rig.active_shape {
                        o.rig.end_shape_edit(&mut o.mesh.positions);
                        if k < o.rig.shapes.len() {
                            o.rig.shapes.remove(k);
                        }
                        o.rig.active_shape = None;
                        o.rig.touch();
                    }
                }
            }
            if ui
                .add_enabled(!shapes.is_empty(), egui::Button::new("Clear values"))
                .clicked()
            {
                self.push_undo();
                if let Some(o) = self.scene.get_mut(id) {
                    for s in &mut o.rig.shapes {
                        s.value = 0.0;
                    }
                    o.rig.touch();
                }
            }
        });
        if let Some(k) = active {
            if let Some(name) = shapes.get(k).map(|s| s.name.clone()) {
                let mut text = name.clone();
                ui.horizontal(|ui| {
                    ui.label("Name");
                    if ui.text_edit_singleline(&mut text).lost_focus() && text != name {
                        self.push_undo();
                        if let Some(o) = self.scene.get_mut(id) {
                            let t = o.rig.unique_shape_name(text.trim());
                            o.rig.shapes[k].name = t;
                        }
                    }
                });
            }
            if !editing {
                ui.weak("Edit or Sculpt Mode changes the selected key.");
            }
        }
    }

    /// The selected bone: name, pose or rest numbers, parent, IK.
    pub(super) fn bone_panel(&mut self, ui: &mut egui::Ui) {
        let Some(o) = self.scene.active_object() else {
            return;
        };
        let Some(a) = o.armature() else { return };
        let id = o.id;
        let posing = self.mode == Mode::Pose;
        ui.horizontal(|ui| {
            if posing {
                ui.checkbox(&mut self.rig.auto_ik, "Auto IK")
                    .on_hover_text("Dragging a bone bends the whole limb");
            }
            ui.label(format!("{} bones", a.bones.len()));
        });
        let Some(b) = self.rig.active_bone.filter(|&b| b < a.bones.len()) else {
            ui.weak("Tap a bone to see its settings.");
            return;
        };
        let bone = a.bones[b].clone();
        let names: Vec<String> = a.bones.iter().map(|b| b.name.clone()).collect();
        let edit = self.arm_edit();
        let mut new = bone.clone();
        ui.horizontal(|ui| {
            ui.label("Bone");
            ui.text_edit_singleline(&mut new.name);
        });
        if edit {
            let v3 = |ui: &mut egui::Ui, label: &str, v: &mut Vec3| {
                ui.horizontal(|ui| {
                    ui.label(label);
                    for k in 0..3 {
                        ui.add(egui::DragValue::new(&mut v[k]).speed(0.01).max_decimals(3));
                    }
                });
            };
            v3(ui, "Head", &mut new.head);
            v3(ui, "Tail", &mut new.tail);
            let mut roll = new.roll.to_degrees();
            ui.horizontal(|ui| {
                ui.label("Roll");
                ui.add(egui::DragValue::new(&mut roll).speed(1.0).suffix("°"));
            });
            new.roll = roll.to_radians();
            ui.horizontal(|ui| {
                ui.checkbox(&mut new.connected, "Connected");
                ui.checkbox(&mut new.deform, "Deform");
            });
            ui.horizontal(|ui| {
                ui.label("Parent");
                egui::ComboBox::from_id_salt(("bone_parent", id))
                    .selected_text(
                        new.parent
                            .and_then(|p| names.get(p).cloned())
                            .unwrap_or("None".into()),
                    )
                    .show_ui(ui, |ui| {
                        if ui.selectable_label(new.parent.is_none(), "None").clicked() {
                            new.parent = None;
                            new.connected = false;
                        }
                        for (k, n) in names.iter().enumerate() {
                            if k != b
                                && !a.is_ancestor(b, k)
                                && ui.selectable_label(new.parent == Some(k), n).clicked()
                            {
                                new.parent = Some(k);
                            }
                        }
                    });
            });
        } else {
            let p = &mut new.pose;
            ui.horizontal(|ui| {
                ui.label("Location");
                for k in 0..3 {
                    ui.add(
                        egui::DragValue::new(&mut p.location[k])
                            .speed(0.01)
                            .max_decimals(3),
                    );
                }
            });
            let mut e = p.euler_degrees();
            let before = e;
            ui.horizontal(|ui| {
                ui.label("Rotation");
                for k in 0..3 {
                    ui.add(
                        egui::DragValue::new(&mut e[k])
                            .speed(1.0)
                            .suffix("°")
                            .max_decimals(1),
                    );
                }
            });
            if e != before {
                p.set_euler_degrees(e);
            }
            ui.horizontal(|ui| {
                ui.label("Scale");
                for k in 0..3 {
                    ui.add(
                        egui::DragValue::new(&mut p.scale[k])
                            .speed(0.01)
                            .max_decimals(3),
                    );
                }
            });
            ui.horizontal(|ui| {
                if ui
                    .button("Clear")
                    .on_hover_text("Back to the rest position")
                    .clicked()
                {
                    new.pose = Transform::default();
                }
                if ui
                    .button("◆ Key")
                    .on_hover_text("Key the selected bones (I)")
                    .clicked()
                {
                    self.insert_bone_keys();
                }
            });
        }
        // IK (a pose setting, shown in both modes).
        ui.separator();
        let mut ik = new.ik.clone();
        ui.horizontal(|ui| {
            ui.label("IK target");
            egui::ComboBox::from_id_salt(("ik", id))
                .selected_text(
                    ik.as_ref()
                        .and_then(|k| names.get(k.target).cloned())
                        .unwrap_or("None".into()),
                )
                .show_ui(ui, |ui| {
                    if ui.selectable_label(ik.is_none(), "None").clicked() {
                        ik = None;
                    }
                    for (k, n) in names.iter().enumerate() {
                        if k != b
                            && ui
                                .selectable_label(ik.as_ref().is_some_and(|x| x.target == k), n)
                                .clicked()
                        {
                            ik = Some(Ik {
                                target: k,
                                chain: ik.as_ref().map_or(2, |x| x.chain),
                            });
                        }
                    }
                });
        });
        if let Some(k) = &mut ik {
            ui.horizontal(|ui| {
                ui.label("Chain");
                ui.add(egui::DragValue::new(&mut k.chain).range(0..=16))
                    .on_hover_text("How many bones bend (0 = up to the root)");
            });
        }
        new.ik = ik;
        let add_ik = new.ik.is_none()
            && ui
                .button("Add IK with a new target")
                .on_hover_text("Makes a target bone at the tip; move it and the limb follows")
                .clicked();
        if new != bone {
            let only_name = new.name != bone.name;
            let old_name = bone.name.clone();
            // Undo once per edit burst: drags change the value every frame.
            if self.status != "Bone changed" {
                self.push_undo();
            }
            if let Some(a) = self.scene.get_mut(id).and_then(|o| o.armature_mut()) {
                if only_name {
                    let t = new.name.trim().to_string();
                    new.name = if t.is_empty() || a.find(&t).is_some_and(|x| x != b) {
                        old_name.clone()
                    } else {
                        t
                    };
                }
                a.bones[b] = new.clone();
                a.fix_connected();
            }
            // Vertex groups follow the bone's new name.
            if only_name && new.name != old_name {
                for o in &mut self.scene.objects {
                    if o.rig.armature == Some(id) {
                        if let Some(g) = o.rig.group(&old_name) {
                            o.rig.groups[g].name = new.name.clone();
                            o.rig.touch();
                        }
                    }
                }
            }
            self.status = "Bone changed".into();
        }
        if add_ik {
            self.bone_add_ik();
        }
    }

    /// An armature object in Object Mode.
    pub(super) fn armature_panel(&mut self, ui: &mut egui::Ui, id: u64) {
        let Some(o) = self.scene.get(id) else { return };
        let Some(a) = o.armature() else { return };
        let bound = self
            .scene
            .objects
            .iter()
            .filter(|m| m.rig.armature == Some(id))
            .count();
        ui.label(format!("{} bones · bends {bound} mesh(es)", a.bones.len()));
        let keyed = a.bones.iter().filter(|b| !b.keys.is_empty()).count();
        if keyed > 0 {
            ui.label(format!("{keyed} bones animated"));
        }
        ui.horizontal_wrapped(|ui| {
            if ui.button("Edit bones").clicked() {
                self.set_mode(Mode::Edit);
            }
            if ui.button("Pose").clicked() {
                self.set_mode(Mode::Pose);
            }
        });
        ui.label("Bind the selected meshes:");
        ui.horizontal_wrapped(|ui| {
            if ui.button("Automatic weights").clicked() {
                self.bind_selected(Bind::Automatic);
            }
            if ui.button("Envelope").clicked() {
                self.bind_selected(Bind::Envelope);
            }
            if ui.button("Empty groups").clicked() {
                self.bind_selected(Bind::Empty);
            }
        });
        ui.weak("Select the meshes (Multi), then this armature last.");
    }
}

/// Bone selection handed to edit operations.
pub struct RigSel {
    bones: HashSet<usize>,
    joints: HashSet<(usize, bool)>,
    active: Option<usize>,
}

impl RigSel {
    fn clear(&mut self) {
        self.bones.clear();
        self.joints.clear();
        self.active = None;
    }
    fn add(&mut self, b: usize) {
        self.bones.insert(b);
        self.joints.insert((b, false));
        self.joints.insert((b, true));
        self.active = Some(b);
    }
    fn only(&mut self, b: usize) {
        self.clear();
        self.add(b);
    }
}

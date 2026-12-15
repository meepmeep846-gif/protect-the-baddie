//! Scene graph: a flat list of mesh objects with transforms, materials and modifiers.

use crate::anim::{Key, Timeline};
use crate::mesh::Mesh;
use glam::{EulerRot, Mat4, Quat, Vec3};
use serde::{Deserialize, Serialize};
use std::collections::{HashMap, HashSet};

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Transform {
    pub location: Vec3,
    pub rotation: Quat,
    pub scale: Vec3,
}

impl Default for Transform {
    fn default() -> Self {
        Self {
            location: Vec3::ZERO,
            rotation: Quat::IDENTITY,
            scale: Vec3::ONE,
        }
    }
}

impl Transform {
    pub fn matrix(&self) -> Mat4 {
        Mat4::from_scale_rotation_translation(self.scale, self.rotation, self.location)
    }

    pub fn euler_degrees(&self) -> Vec3 {
        let (x, y, z) = self.rotation.to_euler(EulerRot::XYZ);
        Vec3::new(
            x.to_degrees() + 0.0,
            y.to_degrees() + 0.0,
            z.to_degrees() + 0.0,
        )
    }

    pub fn set_euler_degrees(&mut self, e: Vec3) {
        self.rotation = Quat::from_euler(
            EulerRot::XYZ,
            e.x.to_radians(),
            e.y.to_radians(),
            e.z.to_radians(),
        );
    }
}

#[derive(Clone, Debug, Serialize, Deserialize)]
#[serde(default)]
pub struct Material {
    pub color: [f32; 3],
    pub roughness: f32,
    pub metallic: f32,
    /// Image texture for the color (id in `Scene::textures`); replaces `color` when set.
    pub texture: Option<u64>,
}

impl Default for Material {
    fn default() -> Self {
        Self {
            color: [0.8, 0.8, 0.8],
            roughness: 0.5,
            metallic: 0.0,
            texture: None,
        }
    }
}

#[derive(Clone, Debug, Serialize, Deserialize)]
#[serde(default)]
pub struct Modifiers {
    pub mirror_x: bool,
    pub mirror_merge: f32,
    pub subdivision: u32,
    /// Further modifiers, run in order between Mirror and Subdivision.
    pub stack: Vec<crate::modifiers::Slot>,
}

impl Default for Modifiers {
    fn default() -> Self {
        Self {
            mirror_x: false,
            mirror_merge: 0.001,
            subdivision: 0,
            stack: Vec::new(),
        }
    }
}

impl Modifiers {
    pub fn any(&self) -> bool {
        self.mirror_x || self.subdivision > 0 || self.stack.iter().any(|s| s.on)
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub enum LightKind {
    /// Shines in all directions from a point.
    Point,
    /// Parallel light from far away; only its direction counts.
    Sun,
    /// A cone of light.
    Spot,
    /// A glowing square that gives soft shadows.
    Area,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct LightData {
    pub kind: LightKind,
    pub color: [f32; 3],
    /// Watts for point, spot and area lights; W/m² for the sun.
    pub power: f32,
    /// Size of the light: softer shadows when bigger (meters; degrees for the sun).
    pub radius: f32,
    /// Full cone angle of a spot light, degrees.
    pub spot_angle: f32,
    /// Soft edge of the spot cone, 0..1.
    pub spot_blend: f32,
}

impl Default for LightData {
    fn default() -> Self {
        Self {
            kind: LightKind::Point,
            color: [1.0, 1.0, 1.0],
            power: 1000.0,
            radius: 0.1,
            spot_angle: 45.0,
            spot_blend: 0.15,
        }
    }
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct CameraData {
    /// Vertical field of view, degrees.
    pub fov: f32,
}

impl Default for CameraData {
    fn default() -> Self {
        Self { fov: 40.0 }
    }
}

/// What an object is. Lights and cameras keep a small mesh only so they can be seen and tapped;
/// it is not rendered, exported or edited.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub enum ObjectKind {
    #[default]
    Mesh,
    Light(LightData),
    Camera(CameraData),
    /// A skeleton of bones that bends meshes.
    Armature(crate::rig::Armature),
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct Object {
    pub id: u64,
    pub name: String,
    pub mesh: Mesh,
    pub transform: Transform,
    #[serde(default)]
    pub material: Material,
    #[serde(default)]
    pub smooth: bool,
    #[serde(default = "yes")]
    pub visible: bool,
    #[serde(default)]
    pub modifiers: Modifiers,
    #[serde(default)]
    pub kind: ObjectKind,
    /// Animation keys (relative to the parent when there is one).
    #[serde(default)]
    pub keys: Vec<Key>,
    /// The object this one follows.
    #[serde(default)]
    pub parent: Option<u64>,
    /// Transform relative to the parent (kept in step by `Scene::sync_hierarchy`).
    #[serde(default)]
    pub local: Transform,
    /// The collection (folder in the Outliner) it belongs to; empty = the scene itself.
    #[serde(default)]
    pub collection: String,
    /// Vertex groups, shape keys and the armature that bends it.
    #[serde(default)]
    pub rig: crate::rig::Rig,
}

fn yes() -> bool {
    true
}

impl Object {
    pub fn is_mesh(&self) -> bool {
        self.kind == ObjectKind::Mesh
    }

    /// The mesh with modifiers applied, without shape keys or bones.
    pub fn evaluated_mesh(&self) -> Mesh {
        self.evaluate(None, false)
    }

    pub fn armature(&self) -> Option<&crate::rig::Armature> {
        match &self.kind {
            ObjectKind::Armature(a) => Some(a),
            _ => None,
        }
    }

    pub fn armature_mut(&mut self) -> Option<&mut crate::rig::Armature> {
        match &mut self.kind {
            ObjectKind::Armature(a) => Some(a),
            _ => None,
        }
    }

    /// The mesh with shape keys and bones applied, before the other modifiers.
    pub fn rig_base(&self, skin: Option<&[Option<Mat4>]>) -> Mesh {
        let mut m = self.mesh.clone();
        self.rig.mix_shapes(&mut m.positions);
        if let Some(mats) = skin {
            crate::rig::deform(&mut m.positions, &self.rig.groups, mats);
        }
        m
    }

    /// The mesh with modifiers applied; with `rig` also shape keys and the bones (`skin`, one
    /// matrix per vertex group) — what is rendered and exported.
    pub fn evaluate(&self, skin: Option<&[Option<Mat4>]>, rig: bool) -> Mesh {
        let mut m = self.mesh.clone();
        if rig {
            self.rig.mix_shapes(&mut m.positions);
        }
        if self.modifiers.mirror_x {
            let merge = self.modifiers.mirror_merge;
            let before = (rig && skin.is_some()).then(|| m.positions.clone());
            m = m.mirrored_x(merge);
            if let (Some(before), Some(mats)) = (before, skin) {
                let groups = crate::rig::mirror_groups(&self.rig.groups, &before, merge);
                crate::rig::deform(&mut m.positions, &groups, mats);
            }
        } else if let (true, Some(mats)) = (rig, skin) {
            crate::rig::deform(&mut m.positions, &self.rig.groups, mats);
        }
        for slot in self.modifiers.stack.iter().filter(|s| s.on) {
            m = slot.m.apply(m);
        }
        for _ in 0..self.modifiers.subdivision.min(4) {
            m = m.catmull_clark();
        }
        m
    }

    pub fn world_center(&self) -> Vec3 {
        let m = self.transform.matrix();
        match self.mesh.bounds() {
            Some((a, b)) => m.transform_point3((a + b) * 0.5),
            None => self.transform.location,
        }
    }

    pub fn world_radius(&self) -> f32 {
        match self.mesh.bounds() {
            Some((a, b)) => {
                ((b - a).length() * 0.5 * self.transform.scale.abs().max_element()).max(0.01)
            }
            None => 1.0,
        }
    }
}

#[derive(Clone, Debug, Default, Serialize, Deserialize)]
pub struct Scene {
    pub objects: Vec<Object>,
    pub next_id: u64,
    /// Ids of selected objects.
    pub selected: HashSet<u64>,
    /// The active object (last selected; the one edited in Edit Mode).
    pub active: Option<u64>,
    #[serde(default)]
    pub timeline: Timeline,
    /// Collection names in Outliner order (including empty ones).
    #[serde(default)]
    pub collections: Vec<String>,
    /// Images used by materials.
    #[serde(default)]
    pub textures: Vec<crate::texture::Texture>,
}

impl Scene {
    pub fn starter() -> Self {
        let mut s = Self::default();
        let id = s.add(
            "Cube",
            Mesh::cube(2.0),
            Transform {
                location: Vec3::new(0.0, 0.0, 1.0),
                ..Default::default()
            },
        );
        s.select_only(id);
        s
    }

    pub fn add(&mut self, name: &str, mesh: Mesh, transform: Transform) -> u64 {
        self.next_id += 1;
        let id = self.next_id;
        let name = self.unique_name(name);
        self.objects.push(Object {
            id,
            name,
            mesh,
            transform,
            material: Material::default(),
            smooth: false,
            visible: true,
            modifiers: Modifiers::default(),
            kind: ObjectKind::Mesh,
            keys: Vec::new(),
            parent: None,
            local: Transform::default(),
            collection: String::new(),
            rig: Default::default(),
        });
        id
    }

    /// Adds a light or camera with its small stand-in mesh.
    pub fn add_special(&mut self, kind: ObjectKind, transform: Transform) -> u64 {
        let (name, mesh, color) = match &kind {
            ObjectKind::Light(l) => (
                match l.kind {
                    LightKind::Point => "Point light",
                    LightKind::Sun => "Sun",
                    LightKind::Spot => "Spot light",
                    LightKind::Area => "Area light",
                },
                match l.kind {
                    LightKind::Area => Mesh::plane(1.0, 1),
                    _ => Mesh::ico_sphere(0.15, 1),
                },
                [1.0, 0.85, 0.35],
            ),
            ObjectKind::Camera(_) => ("Camera", camera_mesh(), [0.35, 0.35, 0.38]),
            ObjectKind::Armature(a) => ("Armature", a.display_mesh(&a.posed()), [0.55, 0.57, 0.6]),
            ObjectKind::Mesh => ("Object", Mesh::cube(1.0), [0.8, 0.8, 0.8]),
        };
        let id = self.add(name, mesh, transform);
        let o = self.get_mut(id).unwrap();
        o.kind = kind;
        o.material.color = color;
        id
    }

    /// The camera used for rendering: the active object if it is a camera, else the first one.
    pub fn render_camera(&self) -> Option<&Object> {
        self.active_object()
            .filter(|o| matches!(o.kind, ObjectKind::Camera(_)))
            .or_else(|| {
                self.objects
                    .iter()
                    .find(|o| matches!(o.kind, ObjectKind::Camera(_)))
            })
    }

    pub fn unique_name(&self, base: &str) -> String {
        let base = base.trim_end_matches(|c: char| c.is_ascii_digit() || c == '.');
        let base = if base.is_empty() { "Object" } else { base };
        if !self.objects.iter().any(|o| o.name == base) {
            return base.to_string();
        }
        (1..)
            .map(|i| format!("{base}.{i:03}"))
            .find(|n| !self.objects.iter().any(|o| &o.name == n))
            .unwrap()
    }

    pub fn texture(&self, id: Option<u64>) -> Option<&crate::texture::Texture> {
        let id = id?;
        self.textures.iter().find(|t| t.id == id)
    }

    pub fn texture_mut(&mut self, id: u64) -> Option<&mut crate::texture::Texture> {
        self.textures.iter_mut().find(|t| t.id == id)
    }

    /// Adds a texture and returns its id.
    pub fn add_texture(&mut self, name: &str, image: crate::texture::Image) -> u64 {
        self.next_id += 1;
        let id = self.next_id;
        self.textures
            .push(crate::texture::Texture::new(id, name, image));
        id
    }

    /// Removes textures no material uses.
    pub fn prune_textures(&mut self) {
        let used: HashSet<u64> = self
            .objects
            .iter()
            .filter_map(|o| o.material.texture)
            .collect();
        self.textures.retain(|t| used.contains(&t.id));
    }

    pub fn get(&self, id: u64) -> Option<&Object> {
        self.objects.iter().find(|o| o.id == id)
    }

    pub fn get_mut(&mut self, id: u64) -> Option<&mut Object> {
        self.objects.iter_mut().find(|o| o.id == id)
    }

    pub fn active_object(&self) -> Option<&Object> {
        self.active.and_then(|id| self.get(id))
    }

    pub fn active_object_mut(&mut self) -> Option<&mut Object> {
        let id = self.active?;
        self.get_mut(id)
    }

    pub fn select_only(&mut self, id: u64) {
        self.selected.clear();
        self.selected.insert(id);
        self.active = Some(id);
    }

    pub fn deselect_all(&mut self) {
        self.selected.clear();
    }

    pub fn delete_selected(&mut self) {
        let sel = self.selected.clone();
        self.objects.retain(|o| !sel.contains(&o.id));
        for o in &mut self.objects {
            if o.parent.is_some_and(|p| sel.contains(&p)) {
                o.parent = None;
            }
            if o.rig.armature.is_some_and(|a| sel.contains(&a)) {
                o.rig.armature = None;
            }
        }
        self.selected.clear();
        if self.active.is_some_and(|a| sel.contains(&a)) {
            self.active = None;
        }
    }

    /// Objects ordered so that every parent comes before its children.
    pub fn hierarchy_order(&self) -> Vec<usize> {
        let index: HashMap<u64, usize> = self
            .objects
            .iter()
            .enumerate()
            .map(|(i, o)| (o.id, i))
            .collect();
        let depth = |mut i: usize| {
            let mut d = 0;
            while let Some(&p) = self.objects[i].parent.as_ref().and_then(|p| index.get(p)) {
                d += 1;
                i = p;
                if d > self.objects.len() {
                    break;
                }
            }
            d
        };
        let mut order: Vec<(usize, usize)> =
            (0..self.objects.len()).map(|i| (depth(i), i)).collect();
        order.sort();
        order.into_iter().map(|(_, i)| i).collect()
    }

    /// Would making `parent` the parent of `child` create a loop?
    pub fn is_descendant(&self, maybe_child: u64, of: u64) -> bool {
        let mut cur = Some(maybe_child);
        let mut steps = 0;
        while let Some(id) = cur {
            if id == of {
                return true;
            }
            cur = self.get(id).and_then(|o| o.parent);
            steps += 1;
            if steps > self.objects.len() {
                return true;
            }
        }
        false
    }

    /// Children follow their parents. `prev` holds each object's transform at the last
    /// call: an object whose parent moved is carried along; one that was moved itself
    /// gets a new offset from its parent. Objects in `from_local` take their transform
    /// from their (animated) local transform.
    pub fn sync_hierarchy(&mut self, prev: &mut HashMap<u64, Mat4>, from_local: &HashSet<u64>) {
        let ids: HashSet<u64> = self.objects.iter().map(|o| o.id).collect();
        for o in &mut self.objects {
            if o.parent.is_some_and(|p| !ids.contains(&p) || p == o.id) {
                o.parent = None;
            }
        }
        let mut moved: HashSet<u64> = HashSet::new();
        let mut world: HashMap<u64, Mat4> = HashMap::new();
        for i in self.hierarchy_order() {
            let o = &self.objects[i];
            let m = o.transform.matrix();
            let self_moved = prev.get(&o.id).is_none_or(|p| !p.abs_diff_eq(m, 1e-5));
            if let Some(pid) = o.parent {
                let pw = world.get(&pid).copied().unwrap_or(Mat4::IDENTITY);
                if moved.contains(&pid) || from_local.contains(&o.id) {
                    let w = pw * o.local.matrix();
                    let (s, r, t) = w.to_scale_rotation_translation();
                    let o = &mut self.objects[i];
                    o.transform = Transform {
                        location: t,
                        rotation: r.normalize(),
                        scale: s,
                    };
                    moved.insert(o.id);
                } else if self_moved {
                    let (s, r, t) = (pw.inverse() * m).to_scale_rotation_translation();
                    let o = &mut self.objects[i];
                    o.local = Transform {
                        location: t,
                        rotation: r.normalize(),
                        scale: s,
                    };
                    moved.insert(o.id);
                }
            } else if self_moved {
                moved.insert(o.id);
            }
            let o = &self.objects[i];
            world.insert(o.id, o.transform.matrix());
        }
        prev.clear();
        prev.extend(world);
    }

    /// Makes `parent` the parent of the selected objects (keeping where they are).
    pub fn set_parent(&mut self, parent: u64, children: &[u64]) -> usize {
        let pw = self.get(parent).map(|o| o.transform.matrix());
        let Some(pw) = pw else { return 0 };
        let inv = pw.inverse();
        let mut n = 0;
        for &c in children {
            if c == parent || self.is_descendant(parent, c) {
                continue;
            }
            if let Some(o) = self.get_mut(c) {
                let (s, r, t) = (inv * o.transform.matrix()).to_scale_rotation_translation();
                o.parent = Some(parent);
                o.local = Transform {
                    location: t,
                    rotation: r.normalize(),
                    scale: s,
                };
                n += 1;
            }
        }
        n
    }

    /// Sets every keyed object to its pose at the timeline's frame. Returns the ids
    /// whose local (parent-relative) transform changed, for `sync_hierarchy`.
    pub fn apply_animation(&mut self) -> HashSet<u64> {
        let frame = self.timeline.frame;
        let mut from_local = HashSet::new();
        for o in &mut self.objects {
            if let Some(a) = o.armature_mut() {
                a.apply_animation(frame);
            }
            o.rig.apply_animation(frame);
            if let Some(t) = crate::anim::sample(&o.keys, frame) {
                if o.parent.is_some() {
                    o.local = t;
                    from_local.insert(o.id);
                } else {
                    o.transform = t;
                }
            }
        }
        from_local
    }

    /// Per vertex group of `o`, the matrix (in `o`'s space) that moves it with its bone; None
    /// without an armature.
    pub fn skin(&self, o: &Object) -> Option<Vec<Option<Mat4>>> {
        let arm_obj = self.get(o.rig.armature?)?;
        let arm = arm_obj.armature()?;
        if o.rig.groups.is_empty() {
            return None;
        }
        let skin = arm.skin_matrices();
        let to_arm = arm_obj.transform.matrix().inverse() * o.transform.matrix();
        let back = to_arm.inverse();
        Some(
            o.rig
                .groups
                .iter()
                .map(|g| {
                    let i = arm.find(&g.name)?;
                    arm.bones[i].deform.then(|| back * skin[i] * to_arm)
                })
                .collect(),
        )
    }

    /// The finished mesh of an object: shape keys, bones and modifiers.
    pub fn final_mesh(&self, o: &Object) -> Mesh {
        let skin = self.skin(o);
        o.evaluate(skin.as_deref(), true)
    }

    /// A fingerprint of what shapes `o` beyond its own mesh and modifiers (pose, weights,
    /// shape values), for caches.
    pub fn rig_key(&self, o: &Object) -> u64 {
        if o.rig.is_empty() {
            return 0;
        }
        let mut h = o.rig.rev ^ 0x2545_f491_4f6c_dd1d;
        let mut mix = |v: u64| h = (h.rotate_left(5) ^ v).wrapping_mul(0x517c_c1b7_2722_0a95);
        for s in &o.rig.shapes {
            mix(s.value.to_bits() as u64 | (s.mute as u64) << 32);
        }
        mix(o.rig.shape_edit.map_or(u64::MAX, |k| k as u64));
        if let Some(skin) = self.skin(o) {
            for m in skin.iter().flatten() {
                for v in m.to_cols_array() {
                    mix(v.to_bits() as u64);
                }
            }
        }
        h
    }

    /// Collection names: the listed ones, then any others objects use.
    pub fn collection_names(&self) -> Vec<String> {
        let mut names = self.collections.clone();
        for o in &self.objects {
            if !o.collection.is_empty() && !names.contains(&o.collection) {
                names.push(o.collection.clone());
            }
        }
        names
    }

    /// Joins all selected objects into the active one.
    pub fn join_selected(&mut self) -> bool {
        let Some(active) = self.active else {
            return false;
        };
        if !self.selected.contains(&active)
            || self.selected.len() < 2
            || !self.get(active).is_some_and(|o| o.is_mesh())
        {
            return false;
        }
        let inv = self.get(active).unwrap().transform.matrix().inverse();
        let mut merged = Mesh::default();
        for o in &self.objects {
            if self.selected.contains(&o.id) && o.id != active && o.is_mesh() {
                let mut m = o.mesh.clone();
                m.transform(inv * o.transform.matrix());
                merged.append(&m);
            }
        }
        let sel = self.selected.clone();
        self.objects
            .retain(|o| o.id == active || !sel.contains(&o.id) || !o.is_mesh());
        self.get_mut(active).unwrap().mesh.append(&merged);
        self.select_only(active);
        true
    }

    pub fn selection_center(&self) -> Option<Vec3> {
        let pts: Vec<Vec3> = self
            .objects
            .iter()
            .filter(|o| self.selected.contains(&o.id))
            .map(|o| o.transform.location)
            .collect();
        (!pts.is_empty()).then(|| pts.iter().sum::<Vec3>() / pts.len() as f32)
    }

    pub fn to_obj(&self, only_selected: bool) -> String {
        let mut out = String::from("# Exported from Polyforge\n");
        let mut offset = [0, 0];
        for o in &self.objects {
            if !o.visible || !o.is_mesh() || (only_selected && !self.selected.contains(&o.id)) {
                continue;
            }
            self.final_mesh(o)
                .write_obj(&mut out, &o.name, o.transform.matrix(), &mut offset);
        }
        out
    }
}

/// A small pyramid that looks along local -Z (like a camera in Blender), with a nub on top.
fn camera_mesh() -> Mesh {
    let (w, h, d) = (0.4, 0.3, 0.6);
    Mesh {
        positions: vec![
            Vec3::ZERO,
            Vec3::new(-w, -h, -d),
            Vec3::new(w, -h, -d),
            Vec3::new(w, h, -d),
            Vec3::new(-w, h, -d),
            Vec3::new(-0.15, h + 0.05, -d),
            Vec3::new(0.15, h + 0.05, -d),
            Vec3::new(0.0, h + 0.25, -d),
        ],
        faces: vec![
            vec![0, 2, 1],
            vec![0, 3, 2],
            vec![0, 4, 3],
            vec![0, 1, 4],
            vec![1, 2, 3, 4],
            vec![5, 6, 7],
            vec![7, 6, 5],
        ],
        ..Default::default()
    }
}

#[cfg(test)]
mod hierarchy_tests {
    use super::*;

    #[test]
    fn children_follow_and_keep_their_own_moves() {
        let mut s = Scene::default();
        let p = s.add("Parent", Mesh::cube(1.0), Transform::default());
        let c = s.add(
            "Child",
            Mesh::cube(1.0),
            Transform {
                location: Vec3::new(2.0, 0.0, 0.0),
                ..Default::default()
            },
        );
        assert_eq!(s.set_parent(p, &[c]), 1);
        assert_eq!(s.set_parent(c, &[p]), 0, "no loops");
        let mut prev = HashMap::new();
        s.sync_hierarchy(&mut prev, &HashSet::new());
        // Turning the parent carries the child round.
        s.get_mut(p).unwrap().transform.rotation =
            Quat::from_rotation_z(std::f32::consts::FRAC_PI_2);
        s.sync_hierarchy(&mut prev, &HashSet::new());
        let l = s.get(c).unwrap().transform.location;
        assert!((l - Vec3::new(0.0, 2.0, 0.0)).length() < 1e-4, "{l:?}");
        // Moving the child itself changes its offset, not its parent.
        s.get_mut(c).unwrap().transform.location = Vec3::new(0.0, 5.0, 0.0);
        s.sync_hierarchy(&mut prev, &HashSet::new());
        assert!((s.get(c).unwrap().local.location - Vec3::new(5.0, 0.0, 0.0)).length() < 1e-4);
        assert_eq!(s.get(p).unwrap().transform.location, Vec3::ZERO);
        assert_eq!(s.hierarchy_order()[0], 0);
        // Deleting the parent frees the child.
        s.select_only(p);
        s.delete_selected();
        assert_eq!(s.get(c).unwrap().parent, None);
    }
}

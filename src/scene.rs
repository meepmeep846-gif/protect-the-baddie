//! Scene graph: a flat list of mesh objects with transforms, materials and modifiers.

use crate::mesh::Mesh;
use glam::{EulerRot, Mat4, Quat, Vec3};
use serde::{Deserialize, Serialize};
use std::collections::HashSet;

#[derive(Clone, Debug, Serialize, Deserialize)]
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
}

impl Default for Material {
    fn default() -> Self {
        Self {
            color: [0.8, 0.8, 0.8],
            roughness: 0.5,
            metallic: 0.0,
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
}

fn yes() -> bool {
    true
}

impl Object {
    pub fn is_mesh(&self) -> bool {
        self.kind == ObjectKind::Mesh
    }

    /// The mesh with modifiers applied (what is rendered and exported).
    pub fn evaluated_mesh(&self) -> Mesh {
        let mut m = if self.modifiers.mirror_x {
            self.mesh.mirrored_x(self.modifiers.mirror_merge)
        } else {
            self.mesh.clone()
        };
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
        self.selected.clear();
        if self.active.is_some_and(|a| sel.contains(&a)) {
            self.active = None;
        }
    }

    /// Joins all selected objects into the active one.
    pub fn join_selected(&mut self) -> bool {
        let Some(active) = self.active else {
            return false;
        };
        if !self.selected.contains(&active) || self.selected.len() < 2 {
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
            .retain(|o| o.id == active || !sel.contains(&o.id));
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
        let mut offset = 0;
        for o in &self.objects {
            if !o.visible || !o.is_mesh() || (only_selected && !self.selected.contains(&o.id)) {
                continue;
            }
            o.evaluated_mesh()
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
    }
}

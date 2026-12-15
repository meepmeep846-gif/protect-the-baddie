//! The Polyforge application: UI, tools, input handling and scene editing.

use std::collections::{HashMap, HashSet, VecDeque};
use std::sync::{Arc, Mutex};

use egui::{Align2, Color32, FontId, Pos2, Rect, Sense, Stroke, Vec2 as EVec2};
use glam::{Mat4, Quat, Vec2, Vec3};
use serde::{Deserialize, Serialize};

use crate::anim::{self, Interp};
use crate::camera::{Camera, ViewInfo};
use crate::csg::BoolOp;
use crate::io::{self, Inbox};
use crate::mesh::Mesh;
use crate::raytrace::{RenderJob, RenderSettings};
use crate::render::{FrameDesc, MeshGpuData, ObjectDraw, Overlay, Renderer, TexRef};
use crate::scene::{CameraData, LightData, LightKind, Object, ObjectKind, Scene, Transform};
use crate::sculpt::{Brush, BrushSettings, GrabState, SculptSession};

mod draw2d;
mod esp_ui;
mod glass;
mod paint_ui;
mod rig_ui;
mod sculpt_ui;
mod uv_ui;

use glass::Icon;

const APP_KEY: &str = "polyforge-state";
const ESP_KEY: &str = "polyforge-esp32";
const DRAW_KEY: &str = "polyforge-drawing";
const DRAW_SETTINGS_KEY: &str = "polyforge-2d";
const AXIS_COLORS: [Color32; 3] = [
    Color32::from_rgb(232, 64, 80),
    Color32::from_rgb(120, 200, 40),
    Color32::from_rgb(60, 130, 245),
];
const AXIS_NAMES: [&str; 3] = ["X", "Y", "Z"];
const SELECT_ORANGE: [f32; 4] = [1.0, 0.55, 0.12, 1.0];
const ACTIVE_YELLOW: [f32; 4] = [1.0, 0.78, 0.30, 1.0];
const GIZMO_LEN: f32 = 90.0;
const HANDLE_HIT: f32 = 22.0;

#[derive(Clone, Copy, PartialEq, Eq, Debug, Serialize, Deserialize)]
pub enum Mode {
    Object,
    Edit,
    Sculpt,
    /// Texture Paint.
    Paint,
    /// Posing an armature's bones.
    Pose,
    /// Painting vertex-group weights.
    Weight,
}

#[derive(Clone, Copy, PartialEq, Eq, Debug, Serialize, Deserialize)]
pub enum SelectMode {
    Vertex,
    Edge,
    Face,
}

#[derive(Clone, Copy, PartialEq, Eq, Debug, Serialize, Deserialize)]
pub enum Tool {
    Select,
    Box,
    Move,
    Rotate,
    Scale,
    /// Tap two points to see the distance between them.
    Measure,
    /// Draw a line across the model to cut it (Edit Mode).
    Knife,
}

#[derive(Clone, Copy, PartialEq, Eq, Debug, Serialize, Deserialize)]
pub enum Primitive {
    Cube,
    Plane,
    UvSphere,
    IcoSphere,
    Cylinder,
    Cone,
    Torus,
    Capsule,
    SculptBall,
    // Architecture
    Wall,
    WindowWall,
    DoorWall,
    ArchWall,
    Floor,
    Stairs,
    Column,
    Roof,
}

impl Primitive {
    const ALL: [Primitive; 9] = [
        Primitive::Cube,
        Primitive::Plane,
        Primitive::UvSphere,
        Primitive::IcoSphere,
        Primitive::Cylinder,
        Primitive::Cone,
        Primitive::Torus,
        Primitive::Capsule,
        Primitive::SculptBall,
    ];
    const BUILD: [Primitive; 8] = [
        Primitive::Wall,
        Primitive::WindowWall,
        Primitive::DoorWall,
        Primitive::ArchWall,
        Primitive::Floor,
        Primitive::Stairs,
        Primitive::Column,
        Primitive::Roof,
    ];
    fn is_architecture(self) -> bool {
        Self::BUILD.contains(&self)
    }
    fn name(self) -> &'static str {
        match self {
            Primitive::Cube => "Cube",
            Primitive::Plane => "Plane",
            Primitive::UvSphere => "UV Sphere",
            Primitive::IcoSphere => "Ico Sphere",
            Primitive::Cylinder => "Cylinder",
            Primitive::Cone => "Cone",
            Primitive::Torus => "Torus",
            Primitive::Capsule => "Capsule",
            Primitive::SculptBall => "Sculpt Ball",
            Primitive::Wall => "Wall",
            Primitive::WindowWall => "Wall + Window",
            Primitive::DoorWall => "Wall + Door",
            Primitive::ArchWall => "Wall + Arch",
            Primitive::Floor => "Floor",
            Primitive::Stairs => "Stairs",
            Primitive::Column => "Column",
            Primitive::Roof => "Roof",
        }
    }
    fn object_name(self) -> &'static str {
        match self {
            Primitive::UvSphere => "Sphere",
            Primitive::IcoSphere => "Icosphere",
            Primitive::WindowWall | Primitive::DoorWall | Primitive::ArchWall => "Wall",
            other => other.name(),
        }
    }
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct PrimitiveParams {
    pub kind: Primitive,
    pub size: f32,
    pub segments: u32,
    pub rings: u32,
    pub minor: f32,
    pub depth: f32,
    pub location: Vec3,
    /// Openings in walls: width and height.
    #[serde(default)]
    pub open_w: f32,
    #[serde(default)]
    pub open_h: f32,
}

impl PrimitiveParams {
    fn new(kind: Primitive, location: Vec3) -> Self {
        let (segments, rings) = match kind {
            Primitive::Cube => (1, 1),
            Primitive::Plane => (1, 1),
            Primitive::IcoSphere => (2, 0),
            Primitive::Torus => (48, 12),
            Primitive::Capsule => (24, 6),
            Primitive::SculptBall => (6, 0),
            _ => (32, 16),
        };
        let mut p = Self {
            kind,
            size: 2.0,
            segments,
            rings,
            minor: 0.25,
            depth: 2.0,
            location,
            open_w: 1.0,
            open_h: 1.2,
        };
        // Architecture comes in real-world meters: length, height, thickness.
        match kind {
            Primitive::Wall | Primitive::WindowWall | Primitive::DoorWall => {
                (p.size, p.depth, p.minor) = (4.0, 2.5, 0.2);
                (p.open_w, p.open_h) = match kind {
                    Primitive::DoorWall => (1.0, 2.1),
                    _ => (1.2, 1.2),
                };
            }
            Primitive::ArchWall => {
                (p.size, p.depth, p.minor, p.segments) = (4.0, 3.0, 0.3, 16);
                (p.open_w, p.open_h) = (1.6, 1.4);
            }
            Primitive::Floor => (p.size, p.depth, p.minor) = (6.0, 4.0, 0.2),
            Primitive::Stairs => (p.size, p.depth, p.minor, p.segments) = (3.0, 2.5, 1.2, 12),
            Primitive::Column => (p.size, p.depth, p.segments) = (0.5, 3.0, 24),
            Primitive::Roof => (p.size, p.depth, p.minor) = (6.0, 5.0, 1.8),
            _ => {}
        }
        p
    }

    fn build(&self) -> Mesh {
        let r = self.size * 0.5;
        match self.kind {
            Primitive::Cube => Mesh::cube(self.size),
            Primitive::Plane => Mesh::plane(self.size, self.segments),
            Primitive::UvSphere => Mesh::uv_sphere(r, self.segments, self.rings),
            Primitive::IcoSphere => Mesh::ico_sphere(r, self.segments),
            Primitive::Cylinder => Mesh::cylinder(r, self.depth, self.segments),
            Primitive::Cone => Mesh::cone(r, self.depth, self.segments),
            Primitive::Torus => Mesh::torus(r, self.minor, self.segments, self.rings),
            Primitive::Capsule => Mesh::capsule(r, self.depth, self.segments, self.rings),
            Primitive::SculptBall => Mesh::quad_sphere(r, self.segments),
            Primitive::Wall => Mesh::wall(self.size, self.depth, self.minor),
            Primitive::WindowWall => {
                Mesh::wall_window(self.size, self.depth, self.minor, self.open_w, self.open_h)
            }
            Primitive::DoorWall => {
                Mesh::wall_door(self.size, self.depth, self.minor, self.open_w, self.open_h)
            }
            Primitive::ArchWall => Mesh::arch(
                self.size,
                self.depth,
                self.minor,
                self.open_w,
                self.open_h,
                self.segments,
            ),
            Primitive::Floor => Mesh::slab(self.size, self.depth, self.minor),
            Primitive::Stairs => Mesh::stairs(self.segments, self.size, self.depth, self.minor),
            Primitive::Column => Mesh::column(self.size, self.depth, self.segments),
            Primitive::Roof => Mesh::gable_roof(self.size, self.depth, self.minor),
        }
    }
}

/// Operations whose parameters can be tweaked afterwards ("Adjust Last Operation").
#[derive(Clone, Debug)]
enum OpKind {
    Add(PrimitiveParams),
    Extrude {
        distance: f32,
    },
    Inset {
        thickness: f32,
        depth: f32,
    },
    Subdivide {
        cuts: u32,
    },
    Smooth {
        factor: f32,
        iterations: u32,
    },
    MergeByDistance {
        distance: f32,
    },
    Solidify {
        thickness: f32,
    },
    Array {
        count: u32,
        offset: Vec3,
    },
    Spin {
        steps: u32,
        angle: f32,
    },
    Bevel {
        width: f32,
    },
    LoopCut {
        edge: (u32, u32),
        cuts: u32,
        factor: f32,
    },
    Bisect {
        origin: Vec3,
        axis: usize,
        offset: f32,
        clear: i32,
    },
    Boolean {
        op: BoolOp,
    },
}

impl OpKind {
    fn label(&self) -> &'static str {
        match self {
            OpKind::Add(_) => "Add Primitive",
            OpKind::Extrude { .. } => "Extrude",
            OpKind::Inset { .. } => "Inset Faces",
            OpKind::Subdivide { .. } => "Subdivide",
            OpKind::Smooth { .. } => "Smooth Vertices",
            OpKind::MergeByDistance { .. } => "Merge by Distance",
            OpKind::Solidify { .. } => "Solidify",
            OpKind::Array { .. } => "Array Duplicate",
            OpKind::Spin { .. } => "Spin",
            OpKind::Bevel { .. } => "Bevel",
            OpKind::LoopCut { .. } => "Loop Cut",
            OpKind::Bisect { .. } => "Bisect",
            OpKind::Boolean { .. } => "Boolean",
        }
    }
}

#[derive(Clone)]
struct Snapshot {
    scene: Scene,
    mode: Mode,
    edit_sel: HashSet<u32>,
}

struct LastOp {
    before: Snapshot,
    kind: OpKind,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
#[serde(default)]
pub struct ViewSettings {
    pub grid: bool,
    pub xray: bool,
    pub wireframe: bool,
    pub snap: bool,
    pub extend: bool,
    pub show_props: bool,
    pub show_tools: bool,
    pub ui_scale: f32,
    pub move_step: f32,
    pub rotate_step: f32,
    /// Smoothly turn the camera toward an object when it is selected.
    pub focus_selected: bool,
    /// Edit Mode: moving vertices also pulls their neighbours within `prop_radius`.
    pub proportional: bool,
    pub prop_radius: f32,
    /// The animation timeline at the bottom.
    pub show_timeline: bool,
    /// Moving an object adds a key at the current frame.
    pub auto_key: bool,
}

impl Default for ViewSettings {
    fn default() -> Self {
        Self {
            grid: true,
            xray: false,
            wireframe: false,
            snap: false,
            extend: false,
            show_props: true,
            show_tools: true,
            ui_scale: 1.0,
            move_step: 0.25,
            rotate_step: 15.0,
            focus_selected: true,
            proportional: false,
            prop_radius: 1.0,
            show_timeline: true,
            auto_key: false,
        }
    }
}

#[derive(Serialize, Deserialize)]
struct SavedState {
    scene: Scene,
    camera: Camera,
    settings: ViewSettings,
    #[serde(default)]
    brush: BrushSettings,
    /// When this was saved (ms since 1970).
    #[serde(default)]
    saved_at: f64,
    /// The scene was too big for this storage and is kept in `store` instead.
    #[serde(default)]
    scene_elsewhere: bool,
    /// The mode the app was in, so a restart (e.g. after an update) continues where you were.
    #[serde(default)]
    mode: Option<Mode>,
    /// The 2D workspace was open.
    #[serde(default)]
    two_d: bool,
}

/// Scenes with more vertices than this are autosaved only through `store` on the web.
const BIG_SCENE_VERTS: usize = 20_000;

#[derive(Serialize, Deserialize)]
struct ProjectFile {
    format: String,
    version: u32,
    scene: Scene,
    camera: Camera,
    /// The 2D drawing and animation.
    #[serde(default)]
    drawing: Option<crate::draw::Drawing>,
}

#[derive(Clone, Copy, PartialEq, Debug)]
enum Handle {
    Axis(usize),
    Center,
}

#[derive(Clone)]
enum Targets {
    Objects(Vec<(u64, Transform)>),
    /// Vertex, start position (world) and how strongly it follows (proportional editing).
    Verts {
        inv: Mat4,
        start: Vec<(u32, Vec3, f32)>,
    },
    /// Pose Mode: bones with their start (world) matrix and pose.
    Bones {
        arm: u64,
        start: Vec<(usize, Mat4, Transform)>,
    },
    /// The armature's Edit Mode: bone ends (bone, tail?) and their start (world) position.
    Joints {
        arm: u64,
        inv: Mat4,
        start: Vec<(usize, bool, Vec3)>,
    },
}

#[derive(Clone)]
struct TransformDrag {
    tool: Tool,
    handle: Handle,
    pivot: Vec3,
    start_pointer: Vec2,
    prev_angle: f32,
    total_angle: f32,
    targets: Targets,
}

enum Drag {
    Orbit,
    Pan,
    Box(Pos2),
    /// A knife line being drawn from this point.
    Knife(Pos2),
    Transform(TransformDrag),
    /// A bone dragged to pose it (Pose Mode).
    Bone(rig_ui::BoneDrag),
    /// Started inside a multi-touch gesture; ignore until release.
    Gesture,
}

/// A smooth camera move (focus on an object, frame selected).
struct CameraAnim {
    from_target: Vec3,
    to_target: Vec3,
    from_distance: f32,
    to_distance: f32,
    start: f64,
}

const CAMERA_ANIM_SECS: f64 = 0.35;

/// A finger, pencil or mouse press in the viewport, to tell taps from drags ourselves: more
/// forgiving than egui's click (a tap may wobble a bit, or be held a little longer).
struct Press {
    origin: Vec2,
    start: f64,
    moved: f32,
    /// More than one finger was down at some point (a gesture, not a tap).
    multi: bool,
    /// The camera before the press, to undo the tiny orbit a wobbly tap causes.
    camera: Camera,
}

/// How far a tap may wobble (points) and how long it may last (seconds).
const TAP_SLOP: f32 = 16.0;
const TAP_MAX_SECS: f64 = 2.0;

/// What is driving the current sculpt stroke.
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
enum StrokeSource {
    Pen,
    Finger(egui::TouchId),
    Mouse,
}

struct SculptStroke {
    source: StrokeSource,
    brush: Brush,
    invert: bool,
    /// Latest input position (points).
    pos: Vec2,
    /// Stabilized position that trails `pos` (the brush follows this).
    lazy: Vec2,
    last_dab: Option<Vec2>,
    pressure: f32,
    undo_pushed: bool,
    started: f64,
    /// Grab brush: the grabbed region, its world anchor, and the screen start.
    grab: Option<(GrabState, Vec3, Vec2)>,
    /// Snake Hook brush: the tip being pulled (local space), its radius (local), and the
    /// screen position it was last moved to.
    snake: Option<(Vec3, f32, Vec2)>,
}

/// A finger on the screen (stylus touches are handled separately, see `pen`).
#[derive(Clone, Copy, Debug)]
struct Finger {
    pos: Pos2,
    prev: Pos2,
    start: Pos2,
    t0: f64,
    force: f32,
    /// Started on the 3D view (not on a panel or button), so it may navigate or sculpt.
    valid: bool,
}

/// Tracks taps with several fingers (two-finger tap = undo, three = redo).
#[derive(Default)]
struct TapGesture {
    active: bool,
    max_fingers: usize,
    start: f64,
    moved: bool,
}

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
enum QuickButton {
    Smooth,
    Invert,
}

struct CachedMesh {
    key: u64,
    evaluated: Arc<Mesh>,
    gpu: Arc<MeshGpuData>,
}

pub struct PolyforgeApp {
    scene: Scene,
    camera: Camera,
    settings: ViewSettings,
    mode: Mode,
    select_mode: SelectMode,
    tool: Tool,
    edit_sel: HashSet<u32>,
    undo: VecDeque<Snapshot>,
    redo: Vec<Snapshot>,
    last_op: Option<LastOp>,
    drag: Option<Drag>,
    renderer: Arc<Mutex<Option<Renderer>>>,
    cache: HashMap<u64, CachedMesh>,
    inbox: Inbox,
    status: String,
    rename_buffer: Option<(u64, String)>,
    show_help: bool,
    show_about: bool,
    applied_scale: f32,
    // --- Sculpt mode
    sculpt: Option<SculptSession>,
    /// The scene's positions changed outside the session (undo/redo): reload them.
    sculpt_reload: bool,
    brush: BrushSettings,
    stroke: Option<SculptStroke>,
    fingers: HashMap<u64, Finger>,
    tap: TapGesture,
    pen_seen_at: f64,
    touch_seen_at: f64,
    pen_hover: Option<Pos2>,
    mouse_hover: Option<Pos2>,
    quick_rects: Vec<(QuickButton, Rect)>,
    quick_latched: [bool; 2],
    quick_hold_used: [bool; 2],
    /// The view when the first finger of a gesture landed (to undo palm-induced orbits).
    finger_camera: Option<(f64, Camera)>,
    ctx_modifiers: egui::Modifiers,
    /// "Render Image": the window, its settings and the job in progress.
    show_render: bool,
    render_settings: RenderSettings,
    render_job: Option<RenderJob>,
    render_tex: Option<egui::TextureHandle>,
    render_budget: usize,
    render_shown_at: f64,
    /// Rendering every frame of the timeline: (next frame, finished PNGs, frame to go back to).
    anim_render: Option<(i32, Vec<(String, Vec<u8>)>, f32)>,
    /// Object transforms at the last hierarchy sync (to tell who moved).
    hier_prev: HashMap<u64, Mat4>,
    playing: bool,
    /// Collection being renamed: (old name, text).
    coll_rename: Option<(String, String)>,
    /// UV editor and texture UI state.
    uv: uv_ui::UvState,
    paint: paint_ui::PaintState,
    /// Bones, poses, weights and shape keys.
    rig: rig_ui::RigState,
    // --- Autosave bookkeeping
    edit_counter: u64,
    last_saved: Option<(u64, String)>,
    scene_inbox: crate::store::SceneInbox,
    /// Accept a stored scene saved at or after this time (None: don't wait for one).
    accept_stored_after: Option<f64>,
    frame_time: f64,
    /// Autosave waits until this time (just after a stroke) so it never interrupts sculpting.
    busy_until: f64,
    /// The app saved to switch to a new version.
    update_saved: bool,
    /// The mode to return to once the last session is fully restored.
    restore_mode: Option<Mode>,
    camera_anim: Option<CameraAnim>,
    press: Option<Press>,
    /// Screenshot: 1 = requested, 2 = waiting for the image. Overlays are hidden meanwhile.
    shot: u8,
    /// The viewport's last rectangle (points), to crop screenshots.
    viewport_rect: Rect,
    shot_image: Arc<Mutex<Option<Arc<egui::ColorImage>>>>,
    /// Measure tool: the points tapped so far (two make a measurement).
    measure: Vec<Vec3>,
    /// Camera spin left over after a quick orbit swipe (radians per second, yaw and pitch).
    orbit_velocity: Vec2,
    /// When (time, frame number) the view last turned under the finger.
    orbit_moved_at: (f64, u64),
    /// Where the floating toolbar was drawn last frame (to keep other overlays clear of it).
    toolbar_rect: Rect,
    /// Buttons in the toolbar last frame: a change re-runs the layout so the panel fits them.
    toolbar_items: usize,
    /// The ESP32 window: control and program a board over Wi-Fi.
    esp: esp_ui::EspPanel,
    /// The 2D drawing workspace is shown instead of the 3D one.
    two_d: bool,
    studio: draw2d::Studio,
    /// The drawing's edit count when it was last saved.
    drawing_saved: Option<u64>,
}

/// Memory the undo history may use before old steps are dropped.
const UNDO_BUDGET: usize = 192 << 20;

/// Rough memory use of a scene copy.
fn scene_bytes(scene: &Scene) -> usize {
    scene
        .objects
        .iter()
        .map(|o| o.mesh.positions.len() * 12 + o.mesh.faces.len() * 44 + 256)
        .sum()
}

/// A fingerprint of everything that shapes an object's drawn mesh. Runs every frame for every
/// object, so it uses a fast multiply-rotate mix instead of the (much slower) default hasher.
fn hash_object(o: &Object) -> u64 {
    #[inline(always)]
    fn mix(h: u64, v: u64) -> u64 {
        (h.rotate_left(5) ^ v).wrapping_mul(0x517c_c1b7_2722_0a95)
    }
    let mut h = 0x9e37_79b9_7f4a_7c15_u64;
    for p in &o.mesh.positions {
        h = mix(h, p.x.to_bits() as u64 | (p.y.to_bits() as u64) << 32);
        h = mix(h, p.z.to_bits() as u64);
    }
    h = mix(h, o.mesh.positions.len() as u64);
    for f in &o.mesh.faces {
        h = mix(h, f.len() as u64);
        for pair in f.chunks(2) {
            h = mix(
                h,
                pair[0] as u64 | (*pair.get(1).unwrap_or(&u32::MAX) as u64) << 32,
            );
        }
    }
    h = mix(h, o.mesh.faces.len() as u64);
    for f in &o.mesh.uvs {
        for u in f {
            h = mix(h, u.x.to_bits() as u64 | (u.y.to_bits() as u64) << 32);
        }
    }
    h = mix(h, o.mesh.uvs.len() as u64);
    h = mix(h, o.smooth as u64);
    h = mix(h, o.modifiers.mirror_x as u64);
    h = mix(h, o.modifiers.mirror_merge.to_bits() as u64);
    h = mix(h, o.modifiers.subdivision as u64);
    for b in format!("{:?}", o.modifiers.stack).bytes() {
        h = mix(h, b as u64);
    }
    // Final avalanche.
    h ^= h >> 33;
    h = h.wrapping_mul(0xff51_afd7_ed55_8ccd);
    h ^ (h >> 33)
}

fn to_vec2(p: Pos2) -> Vec2 {
    Vec2::new(p.x, p.y)
}

fn to_pos(v: Vec2) -> Pos2 {
    Pos2::new(v.x, v.y)
}

fn srgb_to_linear(c: f32) -> f32 {
    c.max(0.0).powf(2.2)
}

fn dist_to_segment(p: Vec2, a: Vec2, b: Vec2) -> f32 {
    let ab = b - a;
    let t = ((p - a).dot(ab) / ab.length_squared().max(1e-6)).clamp(0.0, 1.0);
    (a + ab * t).distance(p)
}

fn primitive_icon(p: Primitive) -> Icon {
    match p {
        Primitive::Cube => Icon::Cube,
        Primitive::Plane => Icon::Plane,
        Primitive::UvSphere => Icon::Sphere,
        Primitive::IcoSphere => Icon::Ico,
        Primitive::Cylinder => Icon::Cylinder,
        Primitive::Cone => Icon::Cone,
        Primitive::Torus => Icon::Torus,
        Primitive::Capsule => Icon::Capsule,
        Primitive::SculptBall => Icon::Ball,
        Primitive::Wall => Icon::Wall,
        Primitive::WindowWall => Icon::Window,
        Primitive::DoorWall => Icon::Door,
        Primitive::ArchWall => Icon::Arch,
        Primitive::Floor => Icon::Floor,
        Primitive::Stairs => Icon::Stairs,
        Primitive::Column => Icon::Column,
        Primitive::Roof => Icon::Roof,
    }
}

fn primitive_caption(p: Primitive) -> &'static str {
    match p {
        Primitive::UvSphere => "Sphere",
        Primitive::IcoSphere => "Ico",
        Primitive::SculptBall => "Ball",
        Primitive::WindowWall => "Window",
        Primitive::DoorWall => "Door",
        Primitive::ArchWall => "Arch",
        other => other.name(),
    }
}

/// A length in meters, the way an architect reads it.
fn fmt_len(m: f32) -> String {
    if m.abs() < 1.0 {
        format!("{:.1} cm", m * 100.0)
    } else {
        format!("{m:.3} m")
    }
}

fn snap(v: f32, step: f32) -> f32 {
    if step > 0.0 {
        (v / step).round() * step
    } else {
        v
    }
}

impl PolyforgeApp {
    pub fn new(cc: &eframe::CreationContext<'_>) -> Self {
        let mut app = Self {
            scene: Scene::starter(),
            camera: Camera::default(),
            settings: ViewSettings::default(),
            mode: Mode::Object,
            select_mode: SelectMode::Vertex,
            tool: Tool::Select,
            edit_sel: HashSet::new(),
            undo: VecDeque::new(),
            redo: Vec::new(),
            last_op: None,
            drag: None,
            renderer: Arc::new(Mutex::new(None)),
            cache: HashMap::new(),
            inbox: Default::default(),
            status:
                "Welcome! Tap an object to select it, drag empty space to orbit, pinch to zoom."
                    .into(),
            rename_buffer: None,
            show_help: false,
            show_about: false,
            applied_scale: 0.0,
            sculpt: None,
            sculpt_reload: false,
            brush: BrushSettings::default(),
            stroke: None,
            fingers: HashMap::new(),
            tap: TapGesture::default(),
            pen_seen_at: -10.0,
            touch_seen_at: -10.0,
            pen_hover: None,
            mouse_hover: None,
            quick_rects: Vec::new(),
            quick_latched: [false; 2],
            quick_hold_used: [false; 2],
            finger_camera: None,
            ctx_modifiers: egui::Modifiers::NONE,
            show_render: false,
            render_settings: RenderSettings::default(),
            render_job: None,
            render_tex: None,
            render_budget: 1500,
            render_shown_at: 0.0,
            anim_render: None,
            hier_prev: HashMap::new(),
            playing: false,
            coll_rename: None,
            uv: Default::default(),
            paint: Default::default(),
            rig: Default::default(),
            edit_counter: 0,
            last_saved: None,
            scene_inbox: Default::default(),
            accept_stored_after: None,
            frame_time: 0.0,
            busy_until: 0.0,
            update_saved: false,
            restore_mode: None,
            camera_anim: None,
            press: None,
            shot: 0,
            viewport_rect: Rect::NOTHING,
            shot_image: Default::default(),
            measure: Vec::new(),
            orbit_velocity: Vec2::ZERO,
            orbit_moved_at: (0.0, 0),
            toolbar_rect: Rect::NOTHING,
            toolbar_items: 0,
            esp: esp_ui::EspPanel::new(Default::default()),
            two_d: false,
            studio: draw2d::Studio::new(Default::default(), Default::default()),
            drawing_saved: None,
        };
        if let Some(storage) = cc.storage {
            if let Some(esp) = eframe::get_value::<esp_ui::EspSaved>(storage, ESP_KEY) {
                let open = app.esp.open;
                app.esp = esp_ui::EspPanel::new(esp);
                app.esp.open = open;
            }
            let set = eframe::get_value::<draw2d::Settings>(storage, DRAW_SETTINGS_KEY)
                .unwrap_or_default();
            let drawing =
                eframe::get_value::<crate::draw::Drawing>(storage, DRAW_KEY).unwrap_or_default();
            app.studio = draw2d::Studio::new(drawing, set);
            if let Some(saved) = eframe::get_value::<SavedState>(storage, APP_KEY) {
                app.two_d = saved.two_d;
                app.scene = saved.scene;
                app.camera = saved.camera;
                app.settings = saved.settings;
                app.brush = saved.brush;
                app.restore_mode = saved.mode;
                app.status = "Restored your last session.".into();
                if saved.scene_elsewhere {
                    app.scene = Scene::default();
                    app.status = "Loading your last session…".into();
                    app.accept_stored_after = Some(saved.saved_at);
                } else {
                    // A newer copy may be in the scene store.
                    app.accept_stored_after = Some(saved.saved_at + 1.0);
                }
            } else {
                app.accept_stored_after = Some(0.0);
            }
        }
        if crate::store::SEPARATE_SCENE_STORE && app.accept_stored_after.is_some() {
            crate::store::load_scene(app.scene_inbox.clone(), &cc.egui_ctx);
        }
        if crate::store::SEPARATE_SCENE_STORE {
            app.studio.waiting_for_store = true;
            crate::store::load_drawing(app.studio.inbox.clone(), &cc.egui_ctx);
        }
        if let Some(gl) = cc.gl.as_ref() {
            *app.renderer.lock().unwrap() = Some(Renderer::new(gl));
        }
        setup_style(&cc.egui_ctx);
        crate::pen::install(&cc.egui_ctx);
        crate::update::install(&cc.egui_ctx);
        app
    }

    // ------------------------------------------------------------------
    // Undo / redo

    fn snapshot(&self) -> Snapshot {
        Snapshot {
            scene: self.scene.clone(),
            mode: self.mode,
            edit_sel: self.edit_sel.clone(),
        }
    }

    fn push_undo(&mut self) {
        let s = self.snapshot();
        self.undo.push_back(s);
        // Keep at most 64 steps, and less for dense sculpts so memory stays bounded (iPad).
        let mut total: usize = self.undo.iter().map(|s| scene_bytes(&s.scene)).sum();
        while self.undo.len() > 64 || (self.undo.len() > 4 && total > UNDO_BUDGET) {
            if let Some(old) = self.undo.pop_front() {
                total -= scene_bytes(&old.scene);
            }
        }
        self.redo.clear();
        // Any new edit ends the "adjust last operation" window (run_op re-opens it).
        self.last_op = None;
        self.edit_counter += 1;
    }

    fn restore(&mut self, s: Snapshot) {
        self.scene = s.scene;
        self.mode = s.mode;
        self.edit_sel = s.edit_sel;
        if self.mode != Mode::Object && self.scene.active_object().is_none() {
            self.mode = Mode::Object;
        }
        self.stroke = None;
        self.sculpt_reload = true;
        self.edit_counter += 1;
    }

    fn do_undo(&mut self) {
        if let Some(s) = self.undo.pop_back() {
            let cur = self.snapshot();
            self.redo.push(cur);
            self.restore(s);
            self.last_op = None;
            self.drag = None;
            self.status = "Undo".into();
        }
    }

    fn do_redo(&mut self) {
        if let Some(s) = self.redo.pop() {
            let cur = self.snapshot();
            self.undo.push_back(cur);
            self.restore(s);
            self.last_op = None;
            self.drag = None;
            self.status = "Redo".into();
        }
    }

    // ------------------------------------------------------------------
    // Operations

    fn run_op(&mut self, kind: OpKind) {
        self.push_undo();
        let before = self.snapshot();
        self.apply_op(&kind);
        self.status = kind.label().to_string();
        self.last_op = Some(LastOp { before, kind });
    }

    fn rerun_last_op(&mut self) {
        if let Some(last) = self.last_op.take() {
            self.restore(last.before.clone());
            self.apply_op(&last.kind);
            self.last_op = Some(last);
        }
    }

    fn apply_op(&mut self, kind: &OpKind) {
        if self.arm_edit() && !matches!(kind, OpKind::Add(_)) {
            return;
        }
        match kind {
            OpKind::Add(p) => {
                let id = self.scene.add(
                    p.kind.object_name(),
                    p.build(),
                    Transform {
                        location: p.location,
                        ..Default::default()
                    },
                );
                if self.mode == Mode::Edit {
                    self.mode = Mode::Object;
                }
                self.scene.select_only(id);
            }
            OpKind::Extrude { distance } => {
                let sel = self.edit_sel.clone();
                if let Some(o) = self.scene.active_object_mut() {
                    self.edit_sel = o.mesh.extrude(&sel, *distance);
                }
                self.select_mode_fixup_after_extrude();
            }
            OpKind::Inset { thickness, depth } => {
                let sel = self.edit_sel.clone();
                if let Some(o) = self.scene.active_object_mut() {
                    self.edit_sel = o.mesh.inset(&sel, *thickness, *depth);
                }
            }
            OpKind::Subdivide { cuts } => {
                for _ in 0..*cuts {
                    let sel = self.edit_sel.clone();
                    if let Some(o) = self.scene.active_object_mut() {
                        self.edit_sel = o.mesh.subdivide_selected(&sel);
                    }
                }
            }
            OpKind::Smooth { factor, iterations } => {
                let sel = self.edit_sel.clone();
                if let Some(o) = self.scene.active_object_mut() {
                    o.mesh.smooth_vertices(&sel, *factor, *iterations);
                }
            }
            OpKind::MergeByDistance { distance } => {
                if let Some(o) = self.scene.active_object_mut() {
                    let removed = o.mesh.merge_by_distance(*distance);
                    self.status = format!("Removed {removed} vertices");
                }
                self.edit_sel.clear();
            }
            OpKind::Array { count, offset } => {
                if self.mode == Mode::Edit {
                    let sel = self.edit_sel.clone();
                    if let Some(o) = self.scene.active_object_mut() {
                        let faces = o.mesh.selected_faces(&sel);
                        let mut part = Mesh::default();
                        let mut remap = HashMap::new();
                        for &f in &faces {
                            let nf: Vec<u32> = o.mesh.faces[f]
                                .iter()
                                .map(|&i| {
                                    *remap.entry(i).or_insert_with(|| {
                                        part.positions.push(o.mesh.positions[i as usize]);
                                        part.positions.len() as u32 - 1
                                    })
                                })
                                .collect();
                            part.faces.push(nf);
                        }
                        let mut new_sel = HashSet::new();
                        for k in 1..=*count {
                            let base = o.mesh.positions.len() as u32;
                            let mut copy = part.clone();
                            copy.transform(Mat4::from_translation(*offset * k as f32));
                            o.mesh.append(&copy);
                            if k == *count {
                                new_sel.extend(base..base + copy.positions.len() as u32);
                            }
                        }
                        if !new_sel.is_empty() {
                            self.edit_sel = new_sel;
                        }
                    }
                } else {
                    let ids: Vec<u64> = self.scene.selected.iter().copied().collect();
                    let mut new_ids = Vec::new();
                    for id in ids {
                        let Some(src) = self.scene.get(id).cloned() else {
                            continue;
                        };
                        for k in 1..=*count {
                            let mut t = src.transform.clone();
                            t.location += *offset * k as f32;
                            let nid = self.scene.add(&src.name, src.mesh.clone(), t);
                            let o = self.scene.get_mut(nid).unwrap();
                            o.material = src.material.clone();
                            o.smooth = src.smooth;
                            o.modifiers = src.modifiers.clone();
                            new_ids.push(nid);
                        }
                    }
                    if let Some(&last) = new_ids.last() {
                        self.scene.selected = new_ids.iter().copied().collect();
                        self.scene.active = Some(last);
                    }
                }
            }
            OpKind::Solidify { thickness } => {
                let sel = self.scene.selected.clone();
                for o in self
                    .scene
                    .objects
                    .iter_mut()
                    .filter(|o| sel.contains(&o.id))
                {
                    o.mesh = o.mesh.solidify(*thickness);
                }
                self.edit_sel.clear();
            }
            OpKind::Spin { steps, angle } => {
                // Revolve selected edges (or all if none) around the object's local Z axis.
                let sel = self.edit_sel.clone();
                if let Some(o) = self.scene.active_object_mut() {
                    let edges: Vec<(u32, u32)> = o
                        .mesh
                        .edges()
                        .into_iter()
                        .filter(|(a, b)| sel.contains(a) && sel.contains(b))
                        .collect();
                    let steps = (*steps).max(1);
                    let full = (angle.abs() - 360.0).abs() < 1e-3;
                    let rings = if full { steps } else { steps + 1 };
                    let verts: Vec<u32> = {
                        let mut v: Vec<u32> = sel.iter().copied().collect();
                        v.sort();
                        v
                    };
                    let mut ring_index: Vec<HashMap<u32, u32>> = Vec::new();
                    let mut first = HashMap::new();
                    for &v in &verts {
                        first.insert(v, v);
                    }
                    ring_index.push(first);
                    for r in 1..rings {
                        let q =
                            Quat::from_rotation_z((angle * r as f32 / steps as f32).to_radians());
                        let mut map = HashMap::new();
                        for &v in &verts {
                            o.mesh.positions.push(q * o.mesh.positions[v as usize]);
                            map.insert(v, o.mesh.positions.len() as u32 - 1);
                        }
                        ring_index.push(map);
                    }
                    for r in 0..steps as usize {
                        let a_ring = &ring_index[r];
                        let b_ring = &ring_index[(r + 1) % rings as usize];
                        for &(a, b) in &edges {
                            o.mesh
                                .faces
                                .push(vec![a_ring[&a], a_ring[&b], b_ring[&b], b_ring[&a]]);
                        }
                    }
                    if full {
                        o.mesh.merge_by_distance(1e-5);
                    }
                    o.mesh.recalculate_normals();
                    self.edit_sel.clear();
                }
            }
            OpKind::Bevel { width } => {
                let sel = self.edit_sel.clone();
                if let Some(o) = self.scene.active_object_mut() {
                    let edges = o.mesh.selected_edges(&sel);
                    let made = o.mesh.bevel_edges(&edges, *width);
                    if made.is_empty() {
                        self.status = "Select the edges to bevel first.".into();
                    } else {
                        self.edit_sel = made;
                    }
                }
            }
            OpKind::LoopCut { edge, cuts, factor } => {
                if let Some(o) = self.scene.active_object_mut() {
                    let made = o.mesh.loop_cut(*edge, *cuts, *factor);
                    if !made.is_empty() {
                        self.edit_sel = made;
                    }
                }
            }
            OpKind::Bisect {
                origin,
                axis,
                offset,
                clear,
            } => {
                let sel = self.edit_sel.clone();
                if let Some(o) = self.scene.active_object_mut() {
                    let n = Vec3::AXES[(*axis).min(2)];
                    self.edit_sel =
                        o.mesh
                            .bisect(&sel, *origin + n * *offset, n, *clear, |_, _| true);
                }
            }
            OpKind::Boolean { op } => self.boolean(*op),
        }
    }

    /// Combines the active object with the other selected objects; those are hidden after.
    fn boolean(&mut self, op: BoolOp) {
        let Some(active) = self.scene.active else {
            return;
        };
        let others: Vec<u64> = self
            .scene
            .selected
            .iter()
            .copied()
            .filter(|&id| id != active && self.scene.get(id).is_some_and(|o| o.is_mesh()))
            .collect();
        if self.scene.get(active).is_some_and(|o| !o.is_mesh()) {
            self.status = "The active object must be a mesh.".into();
            return;
        }
        if others.is_empty() {
            self.status = "Select two objects: the cutter first, then the main one.".into();
            return;
        }
        let Some(a) = self.scene.get(active) else {
            return;
        };
        let mut mesh = a.evaluated_mesh();
        let ma = a.transform.matrix();
        let mut faces = mesh.faces.len();
        for &id in &others {
            let Some(b) = self.scene.get(id) else {
                continue;
            };
            let mb = b.evaluated_mesh();
            faces += mb.faces.len();
            if faces > 60_000 {
                self.status = "Too many faces for Boolean (max. about 60 000).".into();
                return;
            }
            mesh = crate::csg::boolean(&mesh, ma, &mb, b.transform.matrix(), op);
        }
        if let Some(o) = self.scene.get_mut(active) {
            o.mesh = mesh;
            o.modifiers = Default::default();
        }
        for id in others {
            if let Some(o) = self.scene.get_mut(id) {
                o.visible = false;
            }
        }
        self.scene.selected = [active].into_iter().collect();
        self.status = format!(
            "Boolean {} done – the cutter is hidden (View ▸ Show all)",
            op.label()
        );
    }

    /// The edge to start a loop cut or loop selection from: the first selected edge.
    fn picked_edge(&self) -> Option<(u32, u32)> {
        let o = self.scene.active_object()?;
        let mut edges: Vec<(u32, u32)> =
            o.mesh.selected_edges(&self.edit_sel).into_iter().collect();
        edges.sort_unstable();
        edges.first().copied()
    }

    fn loop_cut(&mut self) {
        match self.picked_edge() {
            Some(edge) => self.run_op(OpKind::LoopCut {
                edge,
                cuts: 1,
                factor: 0.5,
            }),
            None => {
                self.status =
                    "Select an edge (two vertices next to each other) to cut across.".into()
            }
        }
    }

    fn bisect(&mut self) {
        let Some(o) = self.scene.active_object() else {
            return;
        };
        let pts: Vec<Vec3> = if self.edit_sel.is_empty() {
            o.mesh.positions.clone()
        } else {
            self.edit_sel
                .iter()
                .filter_map(|&i| o.mesh.positions.get(i as usize).copied())
                .collect()
        };
        let origin = pts.iter().copied().sum::<Vec3>() / pts.len().max(1) as f32;
        self.run_op(OpKind::Bisect {
            origin,
            axis: 0,
            offset: 0.0,
            clear: 0,
        });
    }

    fn select_loop(&mut self, ring: bool) {
        let Some(edge) = self.picked_edge() else {
            self.status = "Select an edge (two vertices next to each other) first.".into();
            return;
        };
        let Some(o) = self.scene.active_object() else {
            return;
        };
        let verts = if ring {
            o.mesh.ring_vertices(edge)
        } else {
            o.mesh.edge_loop(edge)
        };
        self.status = format!("Selected {} vertices", verts.len());
        self.edit_sel = verts;
    }

    fn bridge(&mut self) {
        let Some(o) = self.scene.active_object() else {
            return;
        };
        if let Err(e) = o.mesh.clone().bridge_loops(&self.edit_sel) {
            self.status = e;
            return;
        }
        self.mesh_edit("Bridged", |m, sel, _| {
            if let Ok(s) = m.bridge_loops(sel) {
                *sel = s;
            }
        });
    }

    /// Cuts the active mesh along the plane through the eye and a line drawn on screen.
    fn knife_cut(&mut self, view: &ViewInfo, a: Vec2, b: Vec2) {
        if a.distance(b) < 6.0 || self.arm_edit() {
            return;
        }
        let Some(o) = self.scene.active_object() else {
            return;
        };
        let model = o.transform.matrix();
        let inv = model.inverse();
        let (o0, d0) = view.ray(a);
        let (o1, d1) = view.ray(b);
        let n_world = (d0).cross(o1 + d1 - o0);
        if n_world.length_squared() < 1e-12 {
            return;
        }
        let origin = inv.transform_point3(o0);
        let normal = (model.transpose() * n_world.extend(0.0)).truncate();
        let seg = b - a;
        let len2 = seg.length_squared();
        let view = *view;
        let keep = move |p: Vec3, q: Vec3| {
            let t = |x: Vec3| {
                view.project(model.transform_point3(x))
                    .map(|s| (s - a).dot(seg) / len2)
            };
            match (t(p), t(q)) {
                (Some(tp), Some(tq)) => tp.max(tq) >= 0.0 && tp.min(tq) <= 1.0,
                _ => false,
            }
        };
        self.push_undo();
        self.last_op = None;
        let sel = self.edit_sel.clone();
        if let Some(o) = self.scene.active_object_mut() {
            let cut = o.mesh.bisect(&sel, origin, normal, 0, keep);
            if cut.is_empty() {
                self.status = "The line did not cross the model.".into();
            } else {
                self.status = format!("Knife: cut through {} points", cut.len());
                self.edit_sel = cut;
            }
        }
    }

    // ------------------------------------------------------------------
    // Animation, parenting and collections

    /// Plays the timeline and keeps children with their parents.
    fn step_animation(&mut self, ctx: &egui::Context) {
        let mut from_local = HashSet::new();
        if self.playing {
            let dt = ctx.input(|i| i.stable_dt).min(0.1);
            let tl = &mut self.scene.timeline;
            tl.frame += dt * tl.fps.max(1.0);
            if tl.frame >= tl.end as f32 + 1.0 {
                tl.frame = tl.start as f32;
            }
            from_local = self.scene.apply_animation();
            ctx.request_repaint();
        }
        self.scene.sync_hierarchy(&mut self.hier_prev, &from_local);
    }

    fn set_frame(&mut self, frame: f32) {
        self.scene.timeline.frame = frame.round();
        let from_local = self.scene.apply_animation();
        self.scene.sync_hierarchy(&mut self.hier_prev, &from_local);
    }

    fn toggle_play(&mut self) {
        self.playing = !self.playing;
        if !self.playing {
            let f = self.scene.timeline.frame;
            self.set_frame(f);
        } else if self.scene.timeline.current() >= self.scene.timeline.end {
            self.scene.timeline.frame = self.scene.timeline.start as f32;
        }
        self.status = if self.playing { "Playing" } else { "Paused" }.into();
    }

    /// Ids the key buttons act on: the selected objects, in Object Mode.
    fn key_targets(&self) -> Vec<u64> {
        self.scene
            .objects
            .iter()
            .filter(|o| self.scene.selected.contains(&o.id))
            .map(|o| o.id)
            .collect()
    }

    /// Adds keys for the selected objects without an undo step (after a move).
    fn key_selected(&mut self) {
        let frame = self.scene.timeline.current();
        for id in self.key_targets() {
            if let Some(o) = self.scene.get_mut(id) {
                let t = if o.parent.is_some() {
                    o.local.clone()
                } else {
                    o.transform.clone()
                };
                anim::insert(&mut o.keys, frame, t, Interp::Bezier);
            }
        }
    }

    fn insert_keys(&mut self) {
        if self.mode == Mode::Pose {
            return self.insert_bone_keys();
        }
        let n = self.key_targets().len();
        if n == 0 {
            self.status = "Select an object to animate first.".into();
            return;
        }
        // The parent offset must be current before keying a child.
        self.scene
            .sync_hierarchy(&mut self.hier_prev, &HashSet::new());
        self.push_undo();
        self.key_selected();
        self.status = format!(
            "Key added at frame {} ({n} object{})",
            self.scene.timeline.current(),
            if n == 1 { "" } else { "s" }
        );
    }

    fn delete_keys(&mut self) {
        if self.mode == Mode::Pose {
            return self.delete_bone_keys();
        }
        let frame = self.scene.timeline.current();
        let ids = self.key_targets();
        let has = ids.iter().any(|&id| {
            self.scene
                .get(id)
                .is_some_and(|o| o.keys.iter().any(|k| k.frame == frame))
        });
        if !has {
            self.status = format!("No key at frame {frame}");
            return;
        }
        self.object_edit(&format!("Key at frame {frame} deleted"), |s| {
            for id in ids {
                if let Some(o) = s.get_mut(id) {
                    anim::delete(&mut o.keys, frame);
                }
            }
        });
    }

    fn clear_keys(&mut self) {
        if self.mode == Mode::Pose {
            return self.clear_bone_keys();
        }
        let ids = self.key_targets();
        self.object_edit("Animation cleared", |s| {
            for id in ids {
                if let Some(o) = s.get_mut(id) {
                    o.keys.clear();
                }
            }
        });
    }

    fn set_key_interp(&mut self, interp: Interp) {
        let ids = self.key_targets();
        self.object_edit(&format!("Keys set to {}", interp.label()), |s| {
            for id in ids {
                if let Some(o) = s.get_mut(id) {
                    for k in &mut o.keys {
                        k.interp = interp;
                    }
                }
            }
        });
    }

    /// Frames that have keys (of the selected objects, or of all if none is keyed).
    fn key_frames(&self) -> Vec<i32> {
        let mut frames: Vec<i32> = self
            .scene
            .objects
            .iter()
            .filter(|o| self.scene.selected.contains(&o.id))
            .flat_map(|o| o.keys.iter().map(|k| k.frame))
            .collect();
        if frames.is_empty() {
            frames = self
                .scene
                .objects
                .iter()
                .flat_map(|o| o.keys.iter().map(|k| k.frame))
                .collect();
        }
        frames.extend(self.rig_key_frames());
        frames.sort_unstable();
        frames.dedup();
        frames
    }

    fn jump_key(&mut self, dir: i32) {
        let cur = self.scene.timeline.current();
        let frames = self.key_frames();
        let next = if dir > 0 {
            frames.into_iter().find(|&f| f > cur)
        } else {
            frames.into_iter().rev().find(|&f| f < cur)
        };
        match next {
            Some(f) => self.set_frame(f as f32),
            None => self.status = "No more keys that way".into(),
        }
    }

    fn timeline_panel(&mut self, ui: &mut egui::Ui) {
        let small = EVec2::new(34.0, 28.0);
        ui.add_space(2.0);
        ui.horizontal(|ui| {
            let tl = self.scene.timeline.clone();
            if ui
                .add(egui::Button::new("⏮").min_size(small))
                .on_hover_text("First frame (Shift+←)")
                .clicked()
            {
                self.set_frame(tl.start as f32);
            }
            if ui
                .add(egui::Button::new("◀◆").min_size(small))
                .on_hover_text("Previous key (↓)")
                .clicked()
            {
                self.jump_key(-1);
            }
            let play = if self.playing { "⏸" } else { "▶" };
            if ui
                .add(egui::Button::selectable(self.playing, play).min_size(EVec2::new(44.0, 28.0)))
                .on_hover_text("Play / pause (Space)")
                .clicked()
            {
                self.toggle_play();
            }
            if ui
                .add(egui::Button::new("◆▶").min_size(small))
                .on_hover_text("Next key (↑)")
                .clicked()
            {
                self.jump_key(1);
            }
            if ui
                .add(egui::Button::new("⏭").min_size(small))
                .on_hover_text("Last frame (Shift+→)")
                .clicked()
            {
                self.set_frame(tl.end as f32);
            }
            let mut f = tl.current();
            if ui
                .add(egui::DragValue::new(&mut f).speed(0.3).prefix("Frame "))
                .changed()
            {
                self.set_frame(f as f32);
            }
            ui.separator();
            if ui
                .add(egui::Button::new("◆ Key").min_size(EVec2::new(0.0, 28.0)))
                .on_hover_text("Remember where the selected objects are at this frame (I)")
                .clicked()
            {
                self.insert_keys();
            }
            if ui
                .add(egui::Button::new("◇ Delete").min_size(EVec2::new(0.0, 28.0)))
                .on_hover_text("Delete the key at this frame (Alt+I)")
                .clicked()
            {
                self.delete_keys();
            }
            ui.toggle_value(&mut self.settings.auto_key, "● Auto")
                .on_hover_text("Moving an object adds a key by itself");
            ui.menu_button("⋯", |ui| {
                ui.label("Motion between keys");
                for i in Interp::ALL {
                    if ui.button(i.label()).clicked() {
                        self.set_key_interp(i);
                        ui.close();
                    }
                }
                ui.separator();
                if ui.button("Clear animation of selected").clicked() {
                    self.clear_keys();
                    ui.close();
                }
            });
            ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                let tl = &mut self.scene.timeline;
                ui.add(
                    egui::DragValue::new(&mut tl.fps)
                        .range(1.0..=120.0)
                        .speed(0.2)
                        .suffix(" fps"),
                );
                ui.add(
                    egui::DragValue::new(&mut tl.end)
                        .range(tl.start + 1..=100_000)
                        .prefix("End "),
                );
                ui.add(
                    egui::DragValue::new(&mut tl.start)
                        .range(-100_000..=tl.end - 1)
                        .prefix("Start "),
                );
            });
        });
        // The track: frame ruler, keys and the play head. Tap or drag to scrub.
        let w = ui.available_width();
        let (rect, resp) = ui.allocate_exact_size(EVec2::new(w, 30.0), Sense::click_and_drag());
        let tl = self.scene.timeline.clone();
        let (a, b) = (tl.start as f32, tl.end.max(tl.start + 1) as f32);
        let pad = 12.0;
        let x_of = |f: f32| rect.left() + pad + (f - a) / (b - a) * (rect.width() - 2.0 * pad);
        if resp.dragged() || resp.clicked() {
            if let Some(p) = resp.interact_pointer_pos() {
                let f = a + (p.x - rect.left() - pad) / (rect.width() - 2.0 * pad) * (b - a);
                self.playing = false;
                self.set_frame(f.clamp(a, b));
            }
        }
        let painter = ui.painter_at(rect);
        let vis = ui.visuals().clone();
        painter.rect_filled(rect, 6.0, vis.extreme_bg_color);
        let span = b - a;
        let step = [1, 2, 5, 10, 20, 50, 100, 200, 500, 1000]
            .into_iter()
            .find(|&s| (s as f32) / span * rect.width() >= 40.0)
            .unwrap_or(1000);
        let mut f = (tl.start as f32 / step as f32).ceil() as i32 * step;
        while f as f32 <= b {
            let x = x_of(f as f32);
            painter.line_segment(
                [Pos2::new(x, rect.top()), Pos2::new(x, rect.top() + 6.0)],
                Stroke::new(1.0, vis.weak_text_color()),
            );
            painter.text(
                Pos2::new(x, rect.top() + 7.0),
                Align2::CENTER_TOP,
                f.to_string(),
                FontId::proportional(10.0),
                vis.weak_text_color(),
            );
            f += step;
        }
        let diamond = |c: Pos2, r: f32, col: Color32| {
            egui::Shape::convex_polygon(
                vec![
                    Pos2::new(c.x, c.y - r),
                    Pos2::new(c.x + r, c.y),
                    Pos2::new(c.x, c.y + r),
                    Pos2::new(c.x - r, c.y),
                ],
                col,
                Stroke::new(1.0, Color32::from_black_alpha(160)),
            )
        };
        let y = rect.bottom() - 8.0;
        for o in &self.scene.objects {
            let sel = self.scene.selected.contains(&o.id);
            for k in &o.keys {
                let col = if sel {
                    Color32::from_rgb(255, 170, 60)
                } else {
                    Color32::from_gray(150)
                };
                painter.add(diamond(
                    Pos2::new(x_of(k.frame as f32), y),
                    if sel { 5.0 } else { 3.5 },
                    col,
                ));
            }
        }
        let x = x_of(tl.frame);
        let accent = Color32::from_rgb(255, 140, 40);
        painter.line_segment(
            [Pos2::new(x, rect.top()), Pos2::new(x, rect.bottom())],
            Stroke::new(2.0, accent),
        );
        let label = tl.current().to_string();
        let r = Rect::from_center_size(
            Pos2::new(x, rect.top() + 8.0),
            EVec2::new(8.0 + 7.0 * label.len() as f32, 15.0),
        );
        painter.rect_filled(r, 4.0, accent);
        painter.text(
            r.center(),
            Align2::CENTER_CENTER,
            label,
            FontId::proportional(11.0),
            Color32::BLACK,
        );
        ui.add_space(2.0);
    }

    /// Ctrl+P: the active object becomes the parent of the other selected ones.
    fn parent_set(&mut self) {
        let Some(parent) = self.scene.active else {
            self.status = "Select the children, then the parent last.".into();
            return;
        };
        let children: Vec<u64> = self
            .scene
            .selected
            .iter()
            .copied()
            .filter(|&id| id != parent)
            .collect();
        if children.is_empty() {
            self.status = "Select the children, then the parent last (Shift-tap).".into();
            return;
        }
        self.scene
            .sync_hierarchy(&mut self.hier_prev, &HashSet::new());
        self.push_undo();
        let n = self.scene.set_parent(parent, &children);
        let name = self
            .scene
            .get(parent)
            .map(|o| o.name.clone())
            .unwrap_or_default();
        self.scene
            .sync_hierarchy(&mut self.hier_prev, &HashSet::new());
        self.status = format!("{n} object(s) now follow {name}");
    }

    /// Alt+P: the selected objects stop following their parent (and stay where they are).
    fn parent_clear(&mut self) {
        let ids = self.key_targets();
        if !ids
            .iter()
            .any(|&id| self.scene.get(id).is_some_and(|o| o.parent.is_some()))
        {
            self.status = "The selected objects have no parent.".into();
            return;
        }
        self.object_edit("Parent cleared", |s| {
            for id in ids {
                if let Some(o) = s.get_mut(id) {
                    o.parent = None;
                }
            }
        });
    }

    fn new_collection_name(&self) -> String {
        let names = self.scene.collection_names();
        (1..)
            .map(|i| format!("Collection {i}"))
            .find(|n| !names.contains(n))
            .unwrap()
    }

    /// Moves the selected objects into `name` (empty = out of any collection).
    fn move_to_collection(&mut self, name: String) {
        let ids = self.key_targets();
        if ids.is_empty() {
            self.status = "Select objects first.".into();
            return;
        }
        let label = if name.is_empty() {
            "Removed from collection".to_string()
        } else {
            format!("Moved to {name}")
        };
        self.object_edit(&label, |s| {
            if !name.is_empty() && !s.collections.contains(&name) {
                s.collections.push(name.clone());
            }
            for id in ids {
                if let Some(o) = s.get_mut(id) {
                    o.collection = name.clone();
                }
            }
        });
    }

    fn collection_menu(&mut self, ui: &mut egui::Ui) {
        if ui.button("New collection").clicked() {
            let n = self.new_collection_name();
            self.move_to_collection(n);
            ui.close();
        }
        for name in self.scene.collection_names() {
            if ui.button(format!("Move to {name}")).clicked() {
                self.move_to_collection(name);
                ui.close();
            }
        }
        if ui.button("Remove from collection").clicked() {
            self.move_to_collection(String::new());
            ui.close();
        }
    }

    fn relations_panel(&mut self, ui: &mut egui::Ui, id: u64) {
        let Some(o) = self.scene.get(id) else { return };
        let parent = o.parent;
        let collection = o.collection.clone();
        let parent_name = |s: &Scene, p: Option<u64>| {
            p.and_then(|p| s.get(p))
                .map_or("None".to_string(), |o| o.name.clone())
        };
        let mut new_parent: Option<Option<u64>> = None;
        ui.horizontal(|ui| {
            ui.label("Parent");
            egui::ComboBox::from_id_salt(("parent", id))
                .selected_text(parent_name(&self.scene, parent))
                .show_ui(ui, |ui| {
                    if ui.selectable_label(parent.is_none(), "None").clicked() {
                        new_parent = Some(None);
                    }
                    for o in &self.scene.objects {
                        if o.id == id || self.scene.is_descendant(o.id, id) {
                            continue;
                        }
                        if ui.selectable_label(parent == Some(o.id), &o.name).clicked() {
                            new_parent = Some(Some(o.id));
                        }
                    }
                });
        });
        let mut new_coll: Option<String> = None;
        ui.horizontal(|ui| {
            ui.label("Collection");
            let shown = if collection.is_empty() {
                "Scene".to_string()
            } else {
                collection.clone()
            };
            egui::ComboBox::from_id_salt(("coll", id))
                .selected_text(shown)
                .show_ui(ui, |ui| {
                    if ui
                        .selectable_label(collection.is_empty(), "Scene")
                        .clicked()
                    {
                        new_coll = Some(String::new());
                    }
                    for n in self.scene.collection_names() {
                        if ui.selectable_label(collection == n, &n).clicked() {
                            new_coll = Some(n);
                        }
                    }
                    if ui.button("＋ New collection").clicked() {
                        new_coll = Some(self.new_collection_name());
                    }
                });
        });
        let nkeys = self.scene.get(id).map_or(0, |o| o.keys.len());
        if nkeys > 0 {
            ui.weak(format!(
                "Animated: {nkeys} key{}",
                if nkeys == 1 { "" } else { "s" }
            ));
        }
        if let Some(p) = new_parent {
            self.scene
                .sync_hierarchy(&mut self.hier_prev, &HashSet::new());
            self.push_undo();
            match p {
                Some(p) => {
                    self.scene.set_parent(p, &[id]);
                }
                None => {
                    if let Some(o) = self.scene.get_mut(id) {
                        o.parent = None;
                    }
                }
            }
            self.scene
                .sync_hierarchy(&mut self.hier_prev, &HashSet::new());
            self.status = "Parent changed".into();
        }
        if let Some(name) = new_coll {
            self.object_edit("Collection changed", |s| {
                if !name.is_empty() && !s.collections.contains(&name) {
                    s.collections.push(name.clone());
                }
                if let Some(o) = s.get_mut(id) {
                    o.collection = name;
                }
            });
        }
    }

    // ------------------------------------------------------------------
    // Lights, cameras and rendering

    /// A rotation that points local -Z from `from` toward `to` (Z stays up where possible).
    fn look_rotation(from: Vec3, to: Vec3) -> Quat {
        let f = (to - from).normalize_or(-Vec3::Z);
        let z = -f;
        let x = Vec3::Z.cross(z).try_normalize().unwrap_or(Vec3::X);
        let y = z.cross(x);
        Quat::from_mat3(&glam::Mat3::from_cols(x, y, z)).normalize()
    }

    fn add_light(&mut self, kind: LightKind) {
        self.push_undo();
        if self.mode != Mode::Object {
            self.set_mode(Mode::Object);
        }
        let target = Vec3::new(self.camera.target.x, self.camera.target.y, 0.0);
        let (loc, power, radius) = match kind {
            LightKind::Point => (target + Vec3::new(2.0, -2.0, 4.0), 1000.0, 0.1),
            LightKind::Sun => (target + Vec3::new(0.0, 0.0, 6.0), 3.0, 2.0),
            LightKind::Spot => (target + Vec3::new(3.0, -3.0, 5.0), 1500.0, 0.1),
            LightKind::Area => (target + Vec3::new(-2.5, -2.5, 4.0), 500.0, 0.0),
        };
        let aim = if kind == LightKind::Sun {
            loc + Vec3::new(0.5, -0.4, -1.0)
        } else {
            target
        };
        let id = self.scene.add_special(
            ObjectKind::Light(LightData {
                kind,
                power,
                radius,
                ..Default::default()
            }),
            Transform {
                location: loc,
                rotation: Self::look_rotation(loc, aim),
                scale: if kind == LightKind::Area {
                    Vec3::splat(2.0)
                } else {
                    Vec3::ONE
                },
            },
        );
        self.scene.select_only(id);
        self.status = "Added a light – Render ▸ Render image (F12) to see it".into();
    }

    fn add_camera(&mut self) {
        self.push_undo();
        if self.mode != Mode::Object {
            self.set_mode(Mode::Object);
        }
        let id = self.scene.add_special(
            ObjectKind::Camera(CameraData {
                fov: self.camera.fov_y.to_degrees(),
            }),
            self.view_transform(),
        );
        self.scene.select_only(id);
        self.status = "Added a camera where you are looking from".into();
    }

    /// Where the viewport camera is, as an object transform looking along -Z.
    fn view_transform(&self) -> Transform {
        let eye = self.camera.eye();
        Transform {
            location: eye,
            rotation: Self::look_rotation(eye, self.camera.target),
            scale: Vec3::ONE,
        }
    }

    fn camera_to_view(&mut self) {
        let Some(id) = self.scene.render_camera().map(|o| o.id) else {
            self.status = "Add a camera first (Add ▸ Camera).".into();
            return;
        };
        let t = self.view_transform();
        let fov = self.camera.fov_y.to_degrees();
        self.object_edit("Camera moved to this view", |s| {
            if let Some(o) = s.get_mut(id) {
                o.transform = t;
                if let ObjectKind::Camera(c) = &mut o.kind {
                    c.fov = fov;
                }
            }
        });
    }

    fn view_through_camera(&mut self) {
        let Some(o) = self.scene.render_camera() else {
            self.status = "There is no camera yet (Add ▸ Camera).".into();
            return;
        };
        let ObjectKind::Camera(c) = &o.kind else {
            return;
        };
        let v = crate::raytrace::camera_view(o.transform.matrix(), c.fov);
        let f = v.forward;
        self.camera.pitch = (-f.z).clamp(-1.0, 1.0).asin().clamp(-1.5607, 1.5607);
        self.camera.yaw = (-f.y).atan2(-f.x);
        self.camera.fov_y = c.fov.to_radians();
        self.camera.ortho = false;
        self.camera.target = v.eye + f * self.camera.distance;
        self.status = "Looking through the camera".into();
    }

    fn start_render(&mut self) {
        let view = match self.scene.render_camera() {
            Some(o) => match &o.kind {
                ObjectKind::Camera(c) => crate::raytrace::camera_view(o.transform.matrix(), c.fov),
                _ => return,
            },
            None => {
                let eye = self.camera.eye();
                let forward = self.camera.forward();
                let up = if self.camera.pitch.abs() > 1.56 {
                    Vec3::new(-self.camera.yaw.cos(), -self.camera.yaw.sin(), 0.0)
                } else {
                    Vec3::Z
                };
                crate::raytrace::View {
                    eye,
                    forward,
                    up,
                    fov_y: self.camera.fov_y,
                    ortho_half: if self.camera.ortho {
                        self.camera.distance * (self.camera.fov_y * 0.5).tan()
                    } else {
                        0.0
                    },
                }
            }
        };
        self.render_job = Some(RenderJob::new(
            &self.scene,
            view,
            self.render_settings.clone(),
        ));
        self.render_tex = None;
        self.show_render = true;
        self.status = "Rendering…".into();
    }

    fn start_anim_render(&mut self) {
        self.playing = false;
        let back = self.scene.timeline.frame;
        let start = self.scene.timeline.start;
        self.anim_render = Some((start, Vec::new(), back));
        self.set_frame(start as f32);
        self.start_render();
        self.status = "Rendering the animation…".into();
    }

    /// When a frame of an animation render is done, keep it and start the next.
    fn step_anim_render(&mut self) {
        let Some(job) = &self.render_job else { return };
        if !job.done() {
            return;
        }
        let Some((frame, files, back)) = &mut self.anim_render else {
            return;
        };
        let png = crate::formats::write_png(job.settings.width, job.settings.height, &job.rgba());
        files.push((format!("frame_{:04}.png", frame), png));
        *frame += 1;
        let (next, back) = (*frame, *back);
        if next > self.scene.timeline.end {
            let (_, files, _) = self.anim_render.take().unwrap();
            let zip = crate::formats::write_zip(&files);
            self.set_frame(back);
            self.status = io::save_file("animation.zip", &zip).unwrap_or_else(|e| e);
        } else {
            self.set_frame(next as f32);
            self.start_render();
        }
    }

    fn render_menu(&mut self, ui: &mut egui::Ui) {
        if ui.button("Render image  (F12)").clicked() {
            self.start_render();
            ui.close();
        }
        if ui
            .button("Render animation (PNG frames in a ZIP)")
            .clicked()
        {
            self.show_render = true;
            self.start_anim_render();
            ui.close();
        }
        if ui.button("Render window").clicked() {
            self.show_render = true;
            ui.close();
        }
        ui.separator();
        if ui.button("Look through camera  (0)").clicked() {
            self.view_through_camera();
            ui.close();
        }
        if ui.button("Move camera to this view").clicked() {
            self.camera_to_view();
            ui.close();
        }
        ui.separator();
        ui.weak("Renders from the camera, or from this view if there is none.");
    }

    fn render_window(&mut self, ctx: &egui::Context) {
        if !self.show_render {
            return;
        }
        // Trace some more samples, keeping the app smooth.
        if let Some(job) = &mut self.render_job {
            if !job.done() {
                // About 30 ms of tracing per frame, in small chunks so the clock is checked often.
                let start = crate::store::now_ms();
                while !job.done() && crate::store::now_ms() - start < 30.0 {
                    job.step(self.render_budget);
                }
                ctx.request_repaint();
                if job.done() {
                    self.status = "Render finished".into();
                }
            }
            let refresh = self.render_tex.is_none()
                || job.done()
                || self.frame_time - self.render_shown_at > 0.4;
            if refresh {
                let (w, h) = (job.settings.width as usize, job.settings.height as usize);
                let img = egui::ColorImage::from_rgba_unmultiplied([w, h], &job.rgba());
                match &mut self.render_tex {
                    Some(t) => t.set(img, egui::TextureOptions::LINEAR),
                    None => {
                        self.render_tex =
                            Some(ctx.load_texture("render", img, egui::TextureOptions::LINEAR))
                    }
                }
                self.render_shown_at = self.frame_time;
            }
        }
        self.step_anim_render();
        let mut open = true;
        let mut start = false;
        let mut save = false;
        let mut stop = false;
        let mut start_anim = false;
        egui::Window::new("Render")
            .open(&mut open)
            .default_width(560.0)
            .resizable(true)
            .show(ctx, |ui| {
                let st = &mut self.render_settings;
                ui.horizontal_wrapped(|ui| {
                    ui.label("Size");
                    for (w, h) in [(640, 360), (960, 540), (1280, 720), (1920, 1080), (1080, 1080)] {
                        if ui
                            .selectable_label(st.width == w && st.height == h, format!("{w}×{h}"))
                            .clicked()
                        {
                            st.width = w;
                            st.height = h;
                        }
                    }
                });
                ui.horizontal_wrapped(|ui| {
                    ui.label("Samples");
                    for n in [8, 32, 128, 512] {
                        ui.selectable_value(&mut st.samples, n, n.to_string());
                    }
                    ui.label("Bounces");
                    ui.add(egui::DragValue::new(&mut st.bounces).range(0..=8));
                });
                ui.horizontal_wrapped(|ui| {
                    ui.label("World");
                    ui.color_edit_button_rgb(&mut st.world);
                    ui.add(
                        egui::DragValue::new(&mut st.world_strength)
                            .range(0.0..=10.0)
                            .speed(0.02)
                            .prefix("strength "),
                    );
                    ui.add(
                        egui::DragValue::new(&mut st.exposure)
                            .range(-6.0..=6.0)
                            .speed(0.05)
                            .prefix("exposure "),
                    );
                    ui.checkbox(&mut st.transparent, "Transparent background");
                });
                ui.horizontal(|ui| {
                    let busy = self.render_job.as_ref().is_some_and(|j| !j.done());
                    if ui.button(if busy { "Restart" } else { "Render" }).clicked() {
                        start = true;
                    }
                    if busy && ui.button("Stop").clicked() {
                        stop = true;
                    }
                    if self.render_job.is_some() && ui.button("Save PNG").clicked() {
                        save = true;
                    }
                    if self.anim_render.is_none()
                        && ui
                            .button("Render animation")
                            .on_hover_text("Every frame from Start to End, saved as PNG images in a ZIP")
                            .clicked()
                    {
                        start_anim = true;
                    }
                    if let Some(job) = &self.render_job {
                        ui.add(
                            egui::ProgressBar::new(job.progress())
                                .text(format!("{} / {} samples", job.pass, job.settings.samples)),
                        );
                    }
                });
                if let Some((f, _, _)) = &self.anim_render {
                    let tl = &self.scene.timeline;
                    ui.label(format!(
                        "Animation: frame {} of {} – keep this window open",
                        f - tl.start + 1,
                        tl.end - tl.start + 1
                    ));
                }
                if let Some(job) = &self.render_job {
                    if !job.had_lights {
                        ui.weak("No lights in the scene: a default sun is used (Add ▸ Light).");
                    }
                }
                if let Some(tex) = &self.render_tex {
                    let size = tex.resolution_vec2();
                    let w = ui.available_width().max(100.0);
                    ui.image((tex.id(), size * (w / size.x).min(1.0)));
                } else {
                    ui.weak("Press Render. It renders from the camera (or from this view if there is no camera), with shadows, reflections and light bouncing between surfaces.");
                }
            });
        if start {
            self.anim_render = None;
            self.start_render();
        }
        if start_anim {
            self.start_anim_render();
        }
        if stop {
            if let Some(job) = &mut self.render_job {
                job.settings.samples = job.pass.max(1);
            }
            if let Some((_, _, back)) = self.anim_render.take() {
                self.set_frame(back);
                self.status = "Animation render stopped".into();
            }
        }
        if save {
            if let Some(job) = &self.render_job {
                let bytes =
                    crate::formats::write_png(job.settings.width, job.settings.height, &job.rgba());
                self.status = io::save_file("render.png", &bytes).unwrap_or_else(|e| e);
            }
        }
        if !open {
            self.show_render = false;
        }
    }

    fn light_panel(&mut self, ui: &mut egui::Ui, id: u64) {
        let Some(ObjectKind::Light(mut l)) = self.scene.get(id).map(|o| o.kind.clone()) else {
            return;
        };
        let before = l.clone();
        let mut begin = false;
        ui.horizontal_wrapped(|ui| {
            for (k, name) in [
                (LightKind::Point, "Point"),
                (LightKind::Sun, "Sun"),
                (LightKind::Spot, "Spot"),
                (LightKind::Area, "Area"),
            ] {
                begin |= ui.selectable_value(&mut l.kind, k, name).changed();
            }
        });
        ui.horizontal(|ui| {
            ui.label("Color");
            begin |= ui.color_edit_button_rgb(&mut l.color).changed();
        });
        let mut track = |r: egui::Response| {
            if r.drag_started() || (r.changed() && !r.dragged()) {
                begin = true;
            }
        };
        let (unit, max) = if l.kind == LightKind::Sun {
            ("Strength (W/m²)", 50.0)
        } else {
            ("Power (W)", 100_000.0)
        };
        track(
            ui.add(
                egui::Slider::new(&mut l.power, 0.0..=max)
                    .logarithmic(true)
                    .text(unit),
            ),
        );
        let (rname, rmax) = if l.kind == LightKind::Sun {
            ("Angle° (softness)", 30.0)
        } else {
            ("Radius (softness)", 2.0)
        };
        if l.kind != LightKind::Area {
            track(ui.add(egui::Slider::new(&mut l.radius, 0.0..=rmax).text(rname)));
        } else {
            ui.weak("Size: scale the light object.");
        }
        if l.kind == LightKind::Spot {
            track(ui.add(egui::Slider::new(&mut l.spot_angle, 1.0..=179.0).text("Cone°")));
            track(ui.add(egui::Slider::new(&mut l.spot_blend, 0.0..=1.0).text("Soft edge")));
        }
        if l != before {
            if begin {
                self.push_undo();
            }
            if let Some(o) = self.scene.get_mut(id) {
                if l.kind != before.kind {
                    o.mesh = if l.kind == LightKind::Area {
                        Mesh::plane(1.0, 1)
                    } else {
                        Mesh::ico_sphere(0.15, 1)
                    };
                }
                o.kind = ObjectKind::Light(l);
            }
        }
        if ui.button("Render image (F12)").clicked() {
            self.start_render();
        }
    }

    fn camera_panel(&mut self, ui: &mut egui::Ui, id: u64) {
        let Some(ObjectKind::Camera(mut c)) = self.scene.get(id).map(|o| o.kind.clone()) else {
            return;
        };
        let r = ui.add(egui::Slider::new(&mut c.fov, 5.0..=120.0).text("Field of view°"));
        if r.changed() {
            if r.drag_started() || !r.dragged() {
                self.push_undo();
            }
            if let Some(o) = self.scene.get_mut(id) {
                o.kind = ObjectKind::Camera(c);
            }
        }
        ui.horizontal_wrapped(|ui| {
            if ui.button("Look through").clicked() {
                self.scene.active = Some(id);
                self.view_through_camera();
            }
            if ui.button("Move to this view").clicked() {
                self.scene.active = Some(id);
                self.camera_to_view();
            }
            if ui.button("Render (F12)").clicked() {
                self.scene.active = Some(id);
                self.start_render();
            }
        });
    }

    fn select_mode_fixup_after_extrude(&mut self) {
        if self.tool == Tool::Select || self.tool == Tool::Box {
            self.tool = Tool::Move;
        }
    }

    /// Runs a simple (non-adjustable) edit on the active mesh with undo.
    fn mesh_edit(&mut self, label: &str, f: impl FnOnce(&mut Mesh, &mut HashSet<u32>, Vec3)) {
        // An armature's mesh only shows its bones: it is rebuilt from them every frame.
        if self
            .scene
            .active_object()
            .is_none_or(|o| o.armature().is_some())
        {
            return;
        }
        self.push_undo();
        let view_dir = self.camera.forward();
        let mut sel = std::mem::take(&mut self.edit_sel);
        if let Some(o) = self.scene.active_object_mut() {
            f(&mut o.mesh, &mut sel, view_dir);
            let n = o.mesh.positions.len() as u32;
            sel.retain(|&i| i < n);
        }
        self.edit_sel = sel;
        self.last_op = None;
        self.status = label.to_string();
    }

    fn object_edit(&mut self, label: &str, f: impl FnOnce(&mut Scene)) {
        self.push_undo();
        f(&mut self.scene);
        self.last_op = None;
        self.status = label.to_string();
    }

    fn add_primitive(&mut self, kind: Primitive) {
        let loc = Vec3::new(self.camera.target.x, self.camera.target.y, 0.0);
        let mut loc = Vec3::new(
            snap(loc.x, 0.5),
            snap(loc.y, 0.5),
            if kind == Primitive::Plane || kind.is_architecture() {
                0.0
            } else {
                1.0
            },
        );
        // Don't drop the new shape inside something already there: move it along X until its
        // footprint is free, and glide the view along.
        let params = PrimitiveParams::new(kind, loc);
        let mut moved = false;
        if let Some((lo, hi)) = params.build().bounds() {
            let ids: Vec<u64> = self
                .scene
                .objects
                .iter()
                .filter(|o| o.visible)
                .map(|o| o.id)
                .collect();
            let boxes: Vec<(Vec3, Vec3)> = ids
                .into_iter()
                .filter_map(|id| self.world_bounds(id))
                .collect();
            for _ in 0..64 {
                let (a, b) = (lo + loc, hi + loc);
                let hit = boxes.iter().find(|(c, d)| {
                    a.x < d.x - 0.01 && b.x > c.x + 0.01 && a.y < d.y - 0.01 && b.y > c.y + 0.01
                });
                match hit {
                    Some((_, d)) => {
                        loc.x = (d.x - lo.x + 0.5).max(loc.x + 0.5);
                        loc.x = (loc.x * 2.0).ceil() * 0.5;
                        moved = true;
                    }
                    None => break,
                }
            }
            if moved {
                let center = loc + (lo + hi) * 0.5;
                let distance = self.camera.distance;
                self.animate_camera(center, distance);
            }
        }
        self.run_op(OpKind::Add(PrimitiveParams {
            location: loc,
            ..params
        }));
    }

    fn toggle_edit_mode(&mut self) {
        if matches!(self.mode, Mode::Object | Mode::Pose) {
            self.set_mode(Mode::Edit);
        } else {
            self.set_mode(Mode::Object);
        }
    }

    /// Ctrl+Tab: Pose Mode for an armature, Weight Paint for a mesh.
    fn toggle_pose_mode(&mut self) {
        let is_arm = self
            .scene
            .active_object()
            .is_some_and(|o| o.armature().is_some());
        let target = if is_arm { Mode::Pose } else { Mode::Weight };
        if self.mode == target {
            self.set_mode(Mode::Object);
        } else {
            self.set_mode(target);
        }
    }

    fn set_mode(&mut self, mode: Mode) {
        if mode == self.mode {
            return;
        }
        if mode != Mode::Object && self.scene.active_object().is_none() {
            self.status = "Select an object first.".into();
            return;
        }
        let is_arm = self
            .scene
            .active_object()
            .is_some_and(|o| o.armature().is_some());
        if is_arm && !matches!(mode, Mode::Object | Mode::Edit | Mode::Pose) {
            self.status = "Armatures have Edit Mode (bones) and Pose Mode.".into();
            return;
        }
        if mode == Mode::Pose && !is_arm {
            self.status = "Pose Mode is for armatures: add one with Add ▸ Armature.".into();
            return;
        }
        if mode != Mode::Object
            && !is_arm
            && self.scene.active_object().is_some_and(|o| !o.is_mesh())
        {
            self.status = "Lights and cameras have no shape to edit or sculpt.".into();
            return;
        }
        if matches!(self.mode, Mode::Sculpt | Mode::Paint | Mode::Weight) {
            self.end_stroke();
            self.sculpt = None;
        }
        self.drag = None;
        self.last_op = None;
        match mode {
            Mode::Object => {
                self.mode = Mode::Object;
                self.status = "Object Mode".into();
            }
            Mode::Edit => {
                if let Some(a) = self.scene.active {
                    self.scene.selected.insert(a);
                }
                self.mode = Mode::Edit;
                self.edit_sel.clear();
                self.status =
                    "Edit Mode: tap vertices, edges or faces. Use the gizmo to move them.".into();
            }
            Mode::Sculpt => self.enter_sculpt(),
            Mode::Paint => self.enter_paint(),
            Mode::Pose => self.enter_pose(),
            Mode::Weight => self.enter_weight(),
        }
        if self.arm_edit() {
            self.status = "Edit bones: tap a bone or its ends, drag to move, E to extrude.".into();
        }
    }

    fn delete(&mut self) {
        if self.arm_edit() {
            self.bone_delete();
            return;
        }
        match self.mode {
            Mode::Sculpt | Mode::Paint | Mode::Pose | Mode::Weight => {}
            Mode::Object => {
                if !self.scene.selected.is_empty() {
                    self.object_edit("Deleted", |s| s.delete_selected());
                }
            }
            Mode::Edit => {
                let faces = self.select_mode == SelectMode::Face;
                self.mesh_edit("Deleted", |m, sel, _| {
                    if faces {
                        m.delete_faces(sel);
                    } else {
                        m.delete_vertices(sel);
                    }
                    sel.clear();
                });
            }
        }
    }

    fn duplicate(&mut self) {
        if self.arm_edit() {
            self.bone_duplicate();
            return;
        }
        match self.mode {
            Mode::Sculpt | Mode::Paint | Mode::Pose | Mode::Weight => {}
            Mode::Object => {
                if !self.scene.selected.is_empty() {
                    self.run_op(OpKind::Array {
                        count: 1,
                        offset: Vec3::new(2.5, 0.0, 0.0),
                    });
                }
            }
            Mode::Edit => self.run_op(OpKind::Array {
                count: 1,
                offset: Vec3::new(0.0, 0.0, 0.5),
            }),
        }
    }

    fn select_all(&mut self, action: i32) {
        if self.rig_mode() {
            self.rig_select_all(action);
            return;
        }
        match self.mode {
            Mode::Sculpt | Mode::Paint | Mode::Pose | Mode::Weight => {}
            Mode::Object => {
                let all: HashSet<u64> = self
                    .scene
                    .objects
                    .iter()
                    .filter(|o| o.visible)
                    .map(|o| o.id)
                    .collect();
                self.scene.selected = match action {
                    0 => HashSet::new(),
                    1 => all,
                    _ => all.difference(&self.scene.selected).copied().collect(),
                };
            }
            Mode::Edit => {
                let n = self
                    .scene
                    .active_object()
                    .map_or(0, |o| o.mesh.positions.len() as u32);
                let all: HashSet<u32> = (0..n).collect();
                self.edit_sel = match action {
                    0 => HashSet::new(),
                    1 => all,
                    _ => all.difference(&self.edit_sel).copied().collect(),
                };
            }
        }
    }

    fn select_linked(&mut self) {
        let Some(o) = self.scene.active_object() else {
            return;
        };
        let mut adj: HashMap<u32, Vec<u32>> = HashMap::new();
        for (a, b) in o.mesh.edges() {
            adj.entry(a).or_default().push(b);
            adj.entry(b).or_default().push(a);
        }
        let mut stack: Vec<u32> = self.edit_sel.iter().copied().collect();
        while let Some(v) = stack.pop() {
            for &n in adj.get(&v).map(|v| v.as_slice()).unwrap_or(&[]) {
                if self.edit_sel.insert(n) {
                    stack.push(n);
                }
            }
        }
    }

    fn frame_selected(&mut self) {
        let mut pts: Vec<Vec3> = Vec::new();
        let mut radius = 1.0f32;
        match self.mode {
            _ if self.rig_mode() => pts = self.rig_frame_points(),
            Mode::Edit => {
                if let Some(o) = self.scene.active_object() {
                    let m = o.transform.matrix();
                    let sel: Vec<Vec3> = if self.edit_sel.is_empty() {
                        o.mesh
                            .positions
                            .iter()
                            .map(|&p| m.transform_point3(p))
                            .collect()
                    } else {
                        self.edit_sel
                            .iter()
                            .map(|&i| m.transform_point3(o.mesh.positions[i as usize]))
                            .collect()
                    };
                    pts = sel;
                }
            }
            Mode::Object | Mode::Sculpt | Mode::Paint | Mode::Pose | Mode::Weight => {
                let objs: Vec<&Object> = if self.scene.selected.is_empty() {
                    self.scene.objects.iter().collect()
                } else {
                    self.scene
                        .objects
                        .iter()
                        .filter(|o| self.scene.selected.contains(&o.id))
                        .collect()
                };
                for o in objs {
                    pts.push(o.world_center());
                    radius = radius.max(o.world_radius());
                }
            }
        }
        if pts.is_empty() {
            self.camera.target = Vec3::ZERO;
            return;
        }
        let c = pts.iter().sum::<Vec3>() / pts.len() as f32;
        for p in &pts {
            radius = radius.max(p.distance(c));
        }
        let distance = (radius * 2.0 / (self.camera.fov_y * 0.5).tan()).max(1.0);
        self.animate_camera(c, distance);
    }

    /// Distance at which a sphere of this radius fills the view comfortably.
    fn fit_distance(&self, radius: f32) -> f32 {
        radius / (self.camera.fov_y * 0.5).sin() * 1.25
    }

    /// Smoothly turns the camera toward an object, zooming only as far as needed to see it well.
    fn focus_on(&mut self, id: u64) {
        let Some(o) = self.scene.get(id) else { return };
        let (center, radius) = (o.world_center(), o.world_radius());
        let fit = self.fit_distance(radius);
        let distance = self.camera.distance.clamp(fit, fit * 3.0);
        self.animate_camera(center, distance);
    }

    fn hide_selected(&mut self) {
        let sel = self.scene.selected.clone();
        if sel.is_empty() {
            return;
        }
        self.object_edit("Hidden", |s| {
            for o in s.objects.iter_mut().filter(|o| sel.contains(&o.id)) {
                o.visible = false;
            }
            s.deselect_all();
        });
    }

    fn isolate_selected(&mut self) {
        let sel = self.scene.selected.clone();
        if sel.is_empty() {
            return;
        }
        self.object_edit("Showing only the selection", |s| {
            for o in &mut s.objects {
                o.visible = sel.contains(&o.id);
            }
        });
    }

    fn show_all(&mut self) {
        if self.scene.objects.iter().all(|o| o.visible) {
            return;
        }
        self.object_edit("Showing everything", |s| {
            for o in &mut s.objects {
                o.visible = true;
            }
        });
    }

    /// Takes a screenshot requested earlier: crops it to the 3D view and saves it as a PNG.
    fn take_screenshot(&mut self, ctx: &egui::Context) {
        if self.shot == 1 {
            let slot = self.shot_image.clone();
            let c = ctx.clone();
            ctx.send_viewport_cmd(egui::ViewportCommand::Screenshot(
                egui::ScreenshotCallback::new(move |image| {
                    if let Ok(mut s) = slot.lock() {
                        *s = Some(image);
                    }
                    c.request_repaint();
                }),
            ));
            self.shot = 2;
            ctx.request_repaint();
            return;
        }
        if self.shot != 2 {
            return;
        }
        let image = self.shot_image.lock().ok().and_then(|mut s| s.take());
        let Some(image) = image else {
            return;
        };
        self.shot = 0;
        let ppp = ctx.pixels_per_point();
        let [w, h] = image.resolution();
        let r = self.viewport_rect;
        let x0 = ((r.min.x * ppp).round().max(0.0) as usize).min(w);
        let y0 = ((r.min.y * ppp).round().max(0.0) as usize).min(h);
        let x1 = ((r.max.x * ppp).round().max(0.0) as usize).clamp(x0, w);
        let y1 = ((r.max.y * ppp).round().max(0.0) as usize).clamp(y0, h);
        let (cw, ch) = (x1 - x0, y1 - y0);
        if cw == 0 || ch == 0 {
            self.status = "Could not take the picture.".into();
            return;
        }
        let mut rgba = Vec::with_capacity(cw * ch * 4);
        for y in y0..y1 {
            for c in &image.pixels()[y * w + x0..y * w + x1] {
                rgba.extend_from_slice(&[c.r(), c.g(), c.b(), 255]);
            }
        }
        match encode_png(cw as u32, ch as u32, &rgba) {
            Ok(bytes) => {
                self.status = io::save_file("polyforge.png", &bytes).unwrap_or_else(|e| e);
            }
            Err(e) => self.status = format!("Could not save the picture: {e}"),
        }
    }

    /// Lets the view glide on after a quick orbit swipe and come gently to rest.
    fn step_orbit_glide(&mut self, ctx: &egui::Context) {
        if self.orbit_velocity == Vec2::ZERO {
            return;
        }
        if self.drag.is_some()
            || matches!(self.mode, Mode::Sculpt | Mode::Paint)
            || self.camera_anim.is_some()
        {
            if self.drag.is_none() {
                self.orbit_velocity = Vec2::ZERO;
            }
            return;
        }
        let dt = ctx.input(|i| i.stable_dt).clamp(1.0 / 240.0, 0.05);
        self.camera.orbit(self.orbit_velocity * dt);
        self.orbit_velocity *= (-dt * 5.5).exp();
        if self.orbit_velocity.length() < 8.0 {
            self.orbit_velocity = Vec2::ZERO;
        } else {
            ctx.request_repaint();
        }
    }

    fn animate_camera(&mut self, target: Vec3, distance: f32) {
        self.camera_anim = Some(CameraAnim {
            from_target: self.camera.target,
            to_target: target,
            from_distance: self.camera.distance,
            to_distance: distance.clamp(0.05, 5000.0),
            start: self.frame_time,
        });
    }

    fn step_camera_anim(&mut self, ctx: &egui::Context) {
        let Some(a) = &self.camera_anim else { return };
        let t = ((self.frame_time - a.start) / CAMERA_ANIM_SECS).clamp(0.0, 1.0) as f32;
        let e = t * t * (3.0 - 2.0 * t);
        self.camera.target = a.from_target.lerp(a.to_target, e);
        // Zoom evenly (in log space), so it feels the same near and far.
        self.camera.distance = a.from_distance * (a.to_distance / a.from_distance).powf(e);
        if t >= 1.0 {
            self.camera_anim = None;
        } else {
            ctx.request_repaint();
        }
    }

    // ------------------------------------------------------------------
    // Files

    fn save_project(&mut self) {
        let file = ProjectFile {
            format: "polyforge".into(),
            version: 1,
            scene: self.scene.clone(),
            camera: self.camera.clone(),
            drawing: Some(self.studio.d.clone()),
        };
        match serde_json::to_vec(&file) {
            Ok(bytes) => {
                self.status = io::save_file("scene.polyforge.json", &bytes).unwrap_or_else(|e| e);
            }
            Err(e) => self.status = format!("Save failed: {e}"),
        }
    }

    fn export_file(&mut self, name: &str, only_selected: bool) {
        let bytes = if name.ends_with(".stl") {
            crate::formats::write_stl(&self.scene, only_selected)
        } else {
            crate::formats::write_glb(&self.scene, only_selected)
        };
        self.status = io::save_file(name, &bytes).unwrap_or_else(|e| e);
    }

    /// Adds imported objects to the scene and selects them.
    fn add_imported(&mut self, name: &str, objs: Vec<crate::formats::Imported>) {
        self.push_undo();
        if self.mode != Mode::Object {
            self.set_mode(Mode::Object);
        }
        self.scene.deselect_all();
        for (oname, mesh, t, mat, img) in objs {
            let id = self.scene.add(&oname, mesh, t);
            let mut mat = mat;
            if let (Some(m), Some(img)) = (mat.as_mut(), img) {
                m.texture = Some(self.scene.add_texture(&format!("{oname} color"), img));
            }
            if let Some(m) = mat {
                if let Some(o) = self.scene.get_mut(id) {
                    o.material = m;
                }
            }
            self.scene.selected.insert(id);
            self.scene.active = Some(id);
        }
        self.status = format!("Imported {name}");
        self.frame_selected();
    }

    fn export_obj(&mut self, only_selected: bool) {
        let text = self.scene.to_obj(only_selected);
        self.status = io::save_file("model.obj", text.as_bytes()).unwrap_or_else(|e| e);
    }

    fn handle_incoming_files(&mut self, ctx: &egui::Context) {
        #[allow(unused_mut)]
        let mut files: Vec<(String, Vec<u8>)> = self.inbox.borrow_mut().drain(..).collect();
        let dropped = ctx.input(|i| i.raw.dropped_files.clone());
        for f in dropped {
            let name = f
                .path()
                .file_name()
                .map(|n| n.to_string_lossy().to_string())
                .unwrap_or_default();
            #[cfg(not(target_arch = "wasm32"))]
            match f.bytes() {
                Ok(bytes) => files.push((name, bytes)),
                Err(e) => self.status = format!("Could not read {name}: {e}"),
            }
            #[cfg(target_arch = "wasm32")]
            {
                let inbox = self.inbox.clone();
                let ctx = ctx.clone();
                wasm_bindgen_futures::spawn_local(async move {
                    if let Ok(bytes) = f.bytes_async().await {
                        inbox.borrow_mut().push((name, bytes));
                        ctx.request_repaint();
                    }
                });
            }
        }
        for (name, bytes) in files {
            let lower = name.to_lowercase();
            if [".png", ".jpg", ".jpeg"].iter().any(|e| lower.ends_with(e)) {
                self.open_image(&name, &bytes);
            } else if lower.ends_with(".stl") {
                match crate::formats::read_stl(&bytes) {
                    Ok(mesh) => {
                        let stem = name
                            .rsplit_once('.')
                            .map_or(name.as_str(), |x| x.0)
                            .to_string();
                        self.add_imported(
                            &name,
                            vec![(stem, mesh, Transform::default(), None, None)],
                        );
                    }
                    Err(e) => self.status = format!("Could not read {name}: {e}"),
                }
            } else if lower.ends_with(".glb") || lower.ends_with(".gltf") {
                match crate::formats::read_gltf(&bytes) {
                    Ok(objs) => self.add_imported(&name, objs),
                    Err(e) => self.status = format!("Could not read {name}: {e}"),
                }
            } else if lower.ends_with(".obj") {
                let text = String::from_utf8_lossy(&bytes);
                let parts = Mesh::parse_obj(&text);
                if parts.is_empty() {
                    self.status = format!("No geometry found in {name}");
                    continue;
                }
                self.push_undo();
                if self.mode == Mode::Edit {
                    self.mode = Mode::Object;
                }
                self.scene.deselect_all();
                for (oname, mesh) in parts {
                    let id = self.scene.add(&oname, mesh, Transform::default());
                    self.scene.selected.insert(id);
                    self.scene.active = Some(id);
                }
                self.status = format!("Imported {name}");
                self.frame_selected();
            } else {
                match serde_json::from_slice::<ProjectFile>(&bytes) {
                    Ok(p) => {
                        self.push_undo();
                        self.scene = p.scene;
                        self.camera = p.camera;
                        if let Some(d) = p.drawing {
                            self.studio.load(d);
                        }
                        self.mode = Mode::Object;
                        self.edit_sel.clear();
                        self.status = format!("Opened {name}");
                    }
                    Err(e) => self.status = format!("Could not open {name}: {e}"),
                }
            }
        }
    }

    // ------------------------------------------------------------------
    // Picking

    /// Takes over the autosaved scene once the scene store has delivered it.
    fn take_stored_scene(&mut self) {
        if !crate::store::SEPARATE_SCENE_STORE {
            self.accept_stored_after = None;
        } else {
            let Some((saved_at, bytes)) = self.scene_inbox.borrow_mut().take() else {
                return;
            };
            let Some(min) = self.accept_stored_after.take() else {
                return;
            };
            // Only if it is newer than what was restored and nothing has been edited since.
            if saved_at >= min && !bytes.is_empty() && self.undo.is_empty() {
                match serde_json::from_slice::<Scene>(&bytes) {
                    Ok(scene) => {
                        self.scene = scene;
                        self.mode = Mode::Object;
                        self.sculpt = None;
                        self.edit_sel.clear();
                        self.status = "Restored your last session.".into();
                    }
                    Err(e) => {
                        self.status = format!("Could not restore the last session: {e}");
                        self.restore_mode = None;
                    }
                }
            }
        }
        // The scene is complete now: go back to the mode you were in.
        if let Some(mode) = self.restore_mode.take() {
            if self.undo.is_empty() && self.mode == Mode::Object {
                let status = std::mem::take(&mut self.status);
                self.set_mode(mode);
                self.status = status;
            }
        }
    }

    fn cached(&mut self, id: u64) -> Option<&CachedMesh> {
        let o = self.scene.get(id)?;
        // Bones and shape keys bend what is shown, except on the mesh being edited, whose
        // vertices must sit where they are drawn and tapped.
        let editing = self.mode == Mode::Edit && self.scene.active == Some(id);
        let rig = if editing { 0 } else { self.scene.rig_key(o) };
        let key = hash_object(o) ^ rig.rotate_left(17);
        let stale = self.cache.get(&id).is_none_or(|c| c.key != key);
        if stale {
            let evaluated = if editing || o.rig.is_empty() {
                o.evaluated_mesh()
            } else {
                self.scene.final_mesh(o)
            };
            let gpu = MeshGpuData::build(&evaluated, o.smooth);
            self.cache.insert(
                id,
                CachedMesh {
                    key,
                    evaluated: Arc::new(evaluated),
                    gpu: Arc::new(gpu),
                },
            );
        }
        self.cache.get(&id)
    }

    fn pick_object(&mut self, view: &ViewInfo, screen: Vec2) -> Option<u64> {
        let (origin, dir) = view.ray(screen);
        let mut best: Option<(f32, u64)> = None;
        let ids: Vec<(u64, Mat4)> = self
            .scene
            .objects
            .iter()
            .filter(|o| o.visible)
            .map(|o| (o.id, o.transform.matrix()))
            .collect();
        for (id, m) in ids {
            let inv = m.inverse();
            let lo = inv.transform_point3(origin);
            let ld = inv.transform_vector3(dir);
            let Some(c) = self.cached(id) else { continue };
            if let Some((t, _)) = c.evaluated.raycast(lo, ld) {
                let world = m.transform_point3(lo + ld * t);
                let d = world.distance(origin);
                if best.is_none_or(|(bd, _)| d < bd) {
                    best = Some((d, id));
                }
            }
        }
        best.map(|(_, id)| id)
    }

    /// The world point under the screen position: the nearest surface, else the ground (z = 0).
    /// With snapping on, a vertex nearby on screen wins.
    fn pick_point(&mut self, view: &ViewInfo, screen: Vec2) -> Option<Vec3> {
        let (origin, dir) = view.ray(screen);
        let mut best: Option<(f32, Vec3, u64)> = None;
        let ids: Vec<(u64, Mat4)> = self
            .scene
            .objects
            .iter()
            .filter(|o| o.visible)
            .map(|o| (o.id, o.transform.matrix()))
            .collect();
        for (id, m) in ids {
            let inv = m.inverse();
            let lo = inv.transform_point3(origin);
            let ld = inv.transform_vector3(dir);
            let Some(c) = self.cached(id) else { continue };
            if let Some((t, _)) = c.evaluated.raycast(lo, ld) {
                let world = m.transform_point3(lo + ld * t);
                let d = world.distance(origin);
                if best.is_none_or(|(bd, _, _)| d < bd) {
                    best = Some((d, world, id));
                }
            }
        }
        // Snap to a corner of the hit object when one is close on screen.
        if let Some((_, hit, id)) = best {
            if let Some(o) = self.scene.get(id) {
                let m = o.transform.matrix();
                let near = o
                    .mesh
                    .positions
                    .iter()
                    .map(|&p| m.transform_point3(p))
                    .filter_map(|w| view.project(w).map(|s| (s.distance(screen), w)))
                    .filter(|(d, _)| *d < 18.0)
                    .min_by(|a, b| a.0.total_cmp(&b.0));
                return Some(near.map_or(hit, |(_, w)| w));
            }
            return Some(hit);
        }
        if dir.z.abs() > 1e-6 {
            let t = -origin.z / dir.z;
            if t > 0.0 {
                let mut p = origin + dir * t;
                if self.settings.snap {
                    p.x = snap(p.x, self.settings.move_step);
                    p.y = snap(p.y, self.settings.move_step);
                }
                return Some(p);
            }
        }
        None
    }

    /// Whether a world point on the edited mesh is visible from the camera (not hidden behind it).
    fn visible_in_edit(&self, view: &ViewInfo, world: Vec3) -> bool {
        if self.settings.xray || self.settings.wireframe {
            return true;
        }
        let Some(o) = self.scene.active_object() else {
            return true;
        };
        let m = o.transform.matrix();
        let inv = m.inverse();
        let screen = match view.project(world) {
            Some(s) => s,
            None => return false,
        };
        let (origin, dir) = view.ray(screen);
        let lo = inv.transform_point3(origin);
        let ld = inv.transform_vector3(dir);
        match o.mesh.raycast(lo, ld) {
            Some((t, _)) => {
                let hit = m.transform_point3(lo + ld * t);
                let d_hit = hit.distance(origin);
                let d_pt = world.distance(origin);
                d_hit >= d_pt - 1e-3 * d_pt.max(1.0)
            }
            None => true,
        }
    }

    fn pick_edit(&mut self, view: &ViewInfo, screen: Vec2) -> Option<Vec<u32>> {
        let o = self.scene.active_object()?;
        let m = o.transform.matrix();
        let world: Vec<Vec3> = o
            .mesh
            .positions
            .iter()
            .map(|&p| m.transform_point3(p))
            .collect();
        match self.select_mode {
            SelectMode::Vertex => {
                let mut cands: Vec<(f32, u32)> = world
                    .iter()
                    .enumerate()
                    .filter_map(|(i, &w)| {
                        let s = view.project(w)?;
                        let d = s.distance(screen);
                        (d < 28.0).then_some((d, i as u32))
                    })
                    .collect();
                cands.sort_by(|a, b| a.0.total_cmp(&b.0));
                cands
                    .into_iter()
                    .find(|&(_, i)| self.visible_in_edit(view, world[i as usize]))
                    .map(|(_, i)| vec![i])
            }
            SelectMode::Edge => {
                let edges = o.mesh.edges();
                let mut cands: Vec<(f32, (u32, u32))> = edges
                    .into_iter()
                    .filter_map(|(a, b)| {
                        let sa = view.project(world[a as usize])?;
                        let sb = view.project(world[b as usize])?;
                        let d = dist_to_segment(screen, sa, sb);
                        (d < 22.0).then_some((d, (a, b)))
                    })
                    .collect();
                cands.sort_by(|a, b| a.0.total_cmp(&b.0));
                cands
                    .into_iter()
                    .find(|&(_, (a, b))| {
                        self.visible_in_edit(view, (world[a as usize] + world[b as usize]) * 0.5)
                    })
                    .map(|(_, (a, b))| vec![a, b])
            }
            SelectMode::Face => {
                let (origin, dir) = view.ray(screen);
                let inv = m.inverse();
                let (_, f) = o
                    .mesh
                    .raycast(inv.transform_point3(origin), inv.transform_vector3(dir))?;
                Some(o.mesh.faces[f].clone())
            }
        }
    }

    fn handle_tap(&mut self, view: &ViewInfo, screen: Vec2, shift: bool) {
        let extend = shift || self.settings.extend;
        if self.tool == Tool::Measure
            && !matches!(self.mode, Mode::Sculpt | Mode::Paint | Mode::Weight)
        {
            if self.measure.len() >= 2 {
                self.measure.clear();
            }
            match self.pick_point(view, screen) {
                Some(p) => {
                    self.measure.push(p);
                    self.status = match self.measure.as_slice() {
                        [a, b] => {
                            let d = *b - *a;
                            format!(
                                "Distance {}  (X {}, Y {}, Z {})",
                                fmt_len(d.length()),
                                fmt_len(d.x.abs()),
                                fmt_len(d.y.abs()),
                                fmt_len(d.z.abs())
                            )
                        }
                        _ => "Measure: tap the second point.".into(),
                    };
                }
                None => self.measure.clear(),
            }
            return;
        }
        if self.rig_mode() {
            self.rig_tap(view, screen, extend);
            return;
        }
        match self.mode {
            Mode::Sculpt | Mode::Paint | Mode::Pose | Mode::Weight => {}
            Mode::Object => {
                let hit = self.pick_object(view, screen);
                match hit {
                    Some(id) => {
                        if extend {
                            if self.scene.selected.contains(&id) && self.scene.active == Some(id) {
                                self.scene.selected.remove(&id);
                            } else {
                                self.scene.selected.insert(id);
                                self.scene.active = Some(id);
                            }
                        } else {
                            self.scene.select_only(id);
                        }
                        if self.settings.focus_selected && self.scene.selected.contains(&id) {
                            self.focus_on(id);
                        }
                        let name = self
                            .scene
                            .get(id)
                            .map(|o| o.name.clone())
                            .unwrap_or_default();
                        self.status = format!("Selected {name}");
                    }
                    None => {
                        if !extend {
                            self.scene.deselect_all();
                        }
                    }
                }
            }
            Mode::Edit => match self.pick_edit(view, screen) {
                Some(verts) => {
                    let all_selected = verts.iter().all(|v| self.edit_sel.contains(v));
                    if extend {
                        if all_selected {
                            for v in &verts {
                                self.edit_sel.remove(v);
                            }
                        } else {
                            self.edit_sel.extend(verts);
                        }
                    } else {
                        self.edit_sel = verts.into_iter().collect();
                    }
                }
                None => {
                    if !extend {
                        self.edit_sel.clear();
                    }
                }
            },
        }
    }

    fn box_select(&mut self, view: &ViewInfo, rect: Rect, shift: bool) {
        let extend = shift || self.settings.extend;
        let inside = |p: Option<Vec2>| p.is_some_and(|p| rect.contains(to_pos(p)));
        if self.rig_mode() {
            self.rig_box_select(view, rect, extend);
            return;
        }
        match self.mode {
            Mode::Sculpt | Mode::Paint | Mode::Pose | Mode::Weight => {}
            Mode::Object => {
                if !extend {
                    self.scene.selected.clear();
                }
                let hits: Vec<u64> = self
                    .scene
                    .objects
                    .iter()
                    .filter(|o| o.visible && inside(view.project(o.world_center())))
                    .map(|o| o.id)
                    .collect();
                if let Some(&last) = hits.last() {
                    self.scene.active = Some(last);
                }
                self.scene.selected.extend(hits);
            }
            Mode::Edit => {
                let Some(o) = self.scene.active_object() else {
                    return;
                };
                let m = o.transform.matrix();
                let world: Vec<Vec3> = o
                    .mesh
                    .positions
                    .iter()
                    .map(|&p| m.transform_point3(p))
                    .collect();
                let mut hits: Vec<u32> = Vec::new();
                match self.select_mode {
                    SelectMode::Face => {
                        for f in 0..o.mesh.faces.len() {
                            let c = m.transform_point3(o.mesh.face_center(f));
                            if inside(view.project(c)) && self.visible_in_edit(view, c) {
                                hits.extend(o.mesh.faces[f].iter().copied());
                            }
                        }
                    }
                    _ => {
                        for (i, &w) in world.iter().enumerate() {
                            if inside(view.project(w)) && self.visible_in_edit(view, w) {
                                hits.push(i as u32);
                            }
                        }
                    }
                }
                if !extend {
                    self.edit_sel.clear();
                }
                self.edit_sel.extend(hits);
            }
        }
    }

    // ------------------------------------------------------------------
    // Transform gizmo

    fn pivot(&self) -> Option<Vec3> {
        if self.rig_mode() {
            return self.rig_pivot();
        }
        match self.mode {
            Mode::Object => self.scene.selection_center(),
            Mode::Sculpt | Mode::Paint | Mode::Pose | Mode::Weight => None,
            Mode::Edit => {
                let o = self.scene.active_object()?;
                if self.edit_sel.is_empty() {
                    return None;
                }
                let m = o.transform.matrix();
                let sum: Vec3 = self
                    .edit_sel
                    .iter()
                    .map(|&i| m.transform_point3(o.mesh.positions[i as usize]))
                    .sum();
                Some(sum / self.edit_sel.len() as f32)
            }
        }
    }

    fn gizmo_handles(&self, view: &ViewInfo) -> Option<(Vec2, [Option<Vec2>; 3])> {
        if !matches!(self.tool, Tool::Move | Tool::Rotate | Tool::Scale) {
            return None;
        }
        let pivot = self.pivot()?;
        let c = view.project(pivot)?;
        let len = GIZMO_LEN * view.units_per_point(pivot);
        let mut ends = [None; 3];
        for (k, end) in ends.iter_mut().enumerate() {
            let axis = Vec3::AXES[k];
            if let Some(e) = view.project(pivot + axis * len) {
                // Hide axes pointing almost straight at the camera (degenerate on screen).
                if e.distance(c) > 12.0 {
                    *end = Some(e);
                }
            }
        }
        Some((c, ends))
    }

    fn hit_gizmo(&self, view: &ViewInfo, p: Vec2) -> Option<Handle> {
        let (c, ends) = self.gizmo_handles(view)?;
        let mut best: Option<(f32, Handle)> = None;
        if p.distance(c) < HANDLE_HIT {
            best = Some((p.distance(c) * 0.8, Handle::Center));
        }
        for (k, e) in ends.iter().enumerate() {
            let Some(e) = *e else { continue };
            // Measure from beyond the center circle to slightly past the tip.
            let dir = (e - c).normalize_or_zero();
            let d = dist_to_segment(p, c + dir * 14.0, e + dir * 14.0);
            if d < HANDLE_HIT && best.is_none_or(|(bd, _)| d < bd) {
                best = Some((d, Handle::Axis(k)));
            }
        }
        best.map(|(_, h)| h)
    }

    fn begin_transform(&mut self, handle: Handle, start: Vec2) -> bool {
        let Some(pivot) = self.pivot() else {
            return false;
        };
        let targets = match self.mode {
            _ if self.rig_mode() => match self.rig_targets() {
                Some(t) => t,
                None => return false,
            },
            Mode::Sculpt | Mode::Paint | Mode::Pose | Mode::Weight => return false,
            Mode::Object => Targets::Objects(
                self.scene
                    .objects
                    .iter()
                    .filter(|o| self.scene.selected.contains(&o.id))
                    .map(|o| (o.id, o.transform.clone()))
                    .collect(),
            ),
            Mode::Edit => {
                let Some(o) = self.scene.active_object() else {
                    return false;
                };
                let model = o.transform.matrix();
                let mut verts: Vec<u32> = self.edit_sel.iter().copied().collect();
                verts.sort();
                let world = |i: u32| model.transform_point3(o.mesh.positions[i as usize]);
                let mut start: Vec<(u32, Vec3, f32)> =
                    verts.iter().map(|&i| (i, world(i), 1.0)).collect();
                if self.settings.proportional && !verts.is_empty() {
                    let r = self.settings.prop_radius.max(1e-3);
                    let picked: Vec<Vec3> = verts.iter().map(|&i| world(i)).collect();
                    start.extend(proportional_weights(
                        &o.mesh,
                        model,
                        &self.edit_sel,
                        &picked,
                        r,
                    ));
                }
                Targets::Verts {
                    inv: model.inverse(),
                    start,
                }
            }
        };
        self.push_undo();
        self.last_op = None;
        self.drag = Some(Drag::Transform(TransformDrag {
            tool: self.tool,
            handle,
            pivot,
            start_pointer: start,
            prev_angle: 0.0,
            total_angle: 0.0,
            targets,
        }));
        true
    }

    fn update_transform(&mut self, view: &ViewInfo, pointer: Vec2, fine: bool, force_snap: bool) {
        let Some(Drag::Transform(td)) = &mut self.drag else {
            return;
        };
        let snap_on = self.settings.snap || force_snap;
        let c = view.project(td.pivot).unwrap_or(td.start_pointer);
        let d = pointer - td.start_pointer;
        let speed = if fine { 0.2 } else { 1.0 };
        let eye_dir = (view.eye - td.pivot).normalize_or_zero();

        // Build a world-space mapping function p -> p'.
        enum Op {
            Translate(Vec3),
            Rotate(Quat),
            Scale(Vec3),
        }
        let op = match td.tool {
            Tool::Move => {
                let delta = match td.handle {
                    Handle::Axis(k) => {
                        let axis = Vec3::AXES[k];
                        let a = view.project(td.pivot).unwrap_or(c);
                        let b = view.project(td.pivot + axis).unwrap_or(c + Vec2::X);
                        let sv = b - a;
                        let mut amount = d.dot(sv) / sv.length_squared().max(1e-6) * speed;
                        if snap_on {
                            amount = snap(amount, self.settings.move_step);
                        }
                        axis * amount
                    }
                    Handle::Center => {
                        let mut w = view.screen_delta_to_world(td.pivot, d * speed);
                        if snap_on {
                            w = Vec3::new(
                                snap(w.x, self.settings.move_step),
                                snap(w.y, self.settings.move_step),
                                snap(w.z, self.settings.move_step),
                            );
                        }
                        w
                    }
                };
                Op::Translate(delta)
            }
            Tool::Rotate => {
                let (axis, sign) = match td.handle {
                    Handle::Axis(k) => {
                        let a = Vec3::AXES[k];
                        (a, if a.dot(eye_dir) >= 0.0 { 1.0 } else { -1.0 })
                    }
                    Handle::Center => (-view.forward, 1.0),
                };
                let v = pointer - c;
                let angle = (-v.y).atan2(v.x);
                if td.prev_angle == 0.0 && td.total_angle == 0.0 {
                    let s = td.start_pointer - c;
                    td.prev_angle = (-s.y).atan2(s.x);
                }
                let mut da = angle - td.prev_angle;
                if da > std::f32::consts::PI {
                    da -= std::f32::consts::TAU;
                } else if da < -std::f32::consts::PI {
                    da += std::f32::consts::TAU;
                }
                td.prev_angle = angle;
                td.total_angle += da * speed;
                let mut total = td.total_angle;
                if snap_on {
                    total = snap(total.to_degrees(), self.settings.rotate_step).to_radians();
                }
                self.status = format!("Rotate {:.1}°", total.to_degrees() * sign);
                Op::Rotate(Quat::from_axis_angle(axis, total * sign))
            }
            Tool::Scale => {
                let r0 = (td.start_pointer - c).length().max(8.0);
                let r1 = (pointer - c).length();
                let mut f = 1.0 + (r1 / r0 - 1.0) * speed;
                if snap_on {
                    f = snap(f, 0.1);
                }
                f = if f.abs() < 1e-3 { 1e-3 } else { f };
                self.status = format!("Scale {f:.3}");
                Op::Scale(match td.handle {
                    Handle::Axis(k) => {
                        let mut s = Vec3::ONE;
                        s[k] = f;
                        s
                    }
                    Handle::Center => Vec3::splat(f),
                })
            }
            _ => return,
        };
        if let Op::Translate(t) = &op {
            self.status = format!("Move  X {:.3}  Y {:.3}  Z {:.3}", t.x, t.y, t.z);
        }
        let pivot = td.pivot;
        let map_point = |p: Vec3| -> Vec3 {
            match &op {
                Op::Translate(t) => p + *t,
                Op::Rotate(q) => pivot + *q * (p - pivot),
                Op::Scale(s) => pivot + (p - pivot) * *s,
            }
        };
        match td.targets.clone() {
            Targets::Objects(list) => {
                for (id, start) in list {
                    let Some(o) = self.scene.get_mut(id) else {
                        continue;
                    };
                    o.transform.location = map_point(start.location);
                    match &op {
                        Op::Rotate(q) => o.transform.rotation = (*q * start.rotation).normalize(),
                        Op::Scale(s) => {
                            // Apply world-axis scale on the object's closest local axes.
                            let mut scale = start.scale;
                            for k in 0..3 {
                                if (s[k] - 1.0).abs() < 1e-6 {
                                    continue;
                                }
                                let world_axis = Vec3::AXES[k];
                                let best = (0..3)
                                    .max_by(|&a, &b| {
                                        (start.rotation * Vec3::AXES[a])
                                            .dot(world_axis)
                                            .abs()
                                            .total_cmp(
                                                &(start.rotation * Vec3::AXES[b])
                                                    .dot(world_axis)
                                                    .abs(),
                                            )
                                    })
                                    .unwrap();
                                scale[best] *= s[k];
                            }
                            o.transform.scale = scale;
                        }
                        Op::Translate(_) => {}
                    }
                }
            }
            Targets::Verts { inv, start, .. } => {
                if let Some(o) = self.scene.active_object_mut() {
                    for (i, w, k) in start {
                        if let Some(p) = o.mesh.positions.get_mut(i as usize) {
                            *p = inv.transform_point3(w.lerp(map_point(w), k));
                        }
                    }
                }
            }
            Targets::Joints { arm, inv, start } => {
                self.rig_move_joints(arm, inv, &start, &map_point);
            }
            Targets::Bones { arm, start } => {
                let xop = match &op {
                    Op::Translate(t) => rig_ui::XOp::Translate(*t),
                    Op::Rotate(q) => rig_ui::XOp::Rotate(*q),
                    Op::Scale(s) => rig_ui::XOp::Scale(*s),
                };
                self.rig_move_bones(arm, &start, &xop, pivot);
            }
        }
    }

    fn cancel_transform(&mut self) {
        if let Some(Drag::Transform(_) | Drag::Bone(_)) = self.drag {
            self.drag = None;
            if let Some(s) = self.undo.pop_back() {
                self.restore(s);
            }
        }
    }

    // ------------------------------------------------------------------
    // Keyboard

    fn handle_keys(&mut self, ctx: &egui::Context) {
        // Only a text field takes the keys; a focused button or slider must not block shortcuts.
        if ctx.text_edit_focused() {
            return;
        }
        use egui::Key;
        let (pressed, mods) = ctx.input(|i| {
            let keys: Vec<Key> = i
                .events
                .iter()
                .filter_map(|e| match e {
                    egui::Event::Key {
                        key,
                        pressed: true,
                        repeat: false,
                        ..
                    } => Some(*key),
                    _ => None,
                })
                .collect();
            (keys, i.modifiers)
        });
        self.ctx_modifiers = mods;
        for key in pressed {
            if self.mode == Mode::Sculpt && self.sculpt_key(key, mods) {
                continue;
            }
            if self.mode == Mode::Paint && self.paint_key(key, mods) {
                continue;
            }
            if self.mode == Mode::Weight && self.weight_key(key, mods) {
                continue;
            }
            if self.rig_mode() && self.rig_key(key, mods) {
                continue;
            }
            match key {
                Key::Tab if mods.command => self.toggle_pose_mode(),
                Key::Z if mods.command && mods.shift => self.do_redo(),
                Key::Z if mods.command => self.do_undo(),
                Key::Y if mods.command => self.do_redo(),
                Key::S if mods.command => self.save_project(),
                Key::Tab => self.toggle_edit_mode(),
                Key::W => self.tool = Tool::Select,
                Key::B if mods.command && self.mode == Mode::Edit => {
                    self.run_op(OpKind::Bevel { width: 0.1 })
                }
                Key::R if mods.command && self.mode == Mode::Edit => self.loop_cut(),
                Key::K if self.mode == Mode::Edit => self.tool = Tool::Knife,
                Key::O if self.mode == Mode::Edit => {
                    self.settings.proportional = !self.settings.proportional
                }
                Key::B => self.tool = Tool::Box,
                Key::G => self.tool = Tool::Move,
                Key::R => self.tool = Tool::Rotate,
                Key::S => self.tool = Tool::Scale,
                Key::M if mods.shift || self.mode == Mode::Object => self.tool = Tool::Measure,
                Key::A if mods.alt => self.select_all(0),
                Key::A => self.select_all(1),
                Key::I if mods.command => self.select_all(2),
                Key::X | Key::Delete | Key::Backspace => self.delete(),
                Key::D if mods.shift => self.duplicate(),
                Key::F | Key::Period => self.frame_selected(),
                Key::Home => {
                    let saved = self.scene.selected.clone();
                    self.scene.selected.clear();
                    let m = self.mode;
                    self.mode = Mode::Object;
                    self.frame_selected();
                    self.mode = m;
                    self.scene.selected = saved;
                }
                Key::Escape => self.cancel_transform(),
                Key::Space => self.toggle_play(),
                Key::ArrowLeft if mods.shift => self.set_frame(self.scene.timeline.start as f32),
                Key::ArrowRight if mods.shift => self.set_frame(self.scene.timeline.end as f32),
                Key::ArrowLeft => self.set_frame((self.scene.timeline.current() - 1) as f32),
                Key::ArrowRight => self.set_frame((self.scene.timeline.current() + 1) as f32),
                Key::ArrowUp => self.jump_key(1),
                Key::ArrowDown => self.jump_key(-1),
                Key::I if mods.alt && self.mode == Mode::Object => self.delete_keys(),
                Key::I if self.mode == Mode::Object => self.insert_keys(),
                Key::P if mods.command && self.mode == Mode::Object => self.parent_set(),
                Key::P if mods.alt && self.mode == Mode::Object => self.parent_clear(),
                Key::F12 => self.start_render(),
                Key::Num0 if self.mode == Mode::Object => self.view_through_camera(),
                Key::Num1 if self.mode == Mode::Edit => self.select_mode = SelectMode::Vertex,
                Key::Num2 if self.mode == Mode::Edit => self.select_mode = SelectMode::Edge,
                Key::Num3 if self.mode == Mode::Edit => self.select_mode = SelectMode::Face,
                Key::E if self.mode == Mode::Edit => self.run_op(OpKind::Extrude { distance: 0.5 }),
                Key::I if self.mode == Mode::Edit => self.run_op(OpKind::Inset {
                    thickness: 0.25,
                    depth: 0.0,
                }),
                Key::L if self.mode == Mode::Edit => self.select_linked(),
                Key::U if self.mode == Mode::Edit => self.uv_unwrap(),
                Key::M if self.mode == Mode::Edit => {
                    self.mesh_edit("Merged at center", |m, sel, _| {
                        if let Some(v) = m.merge_at_center(sel) {
                            *sel = [v].into_iter().collect();
                        }
                    })
                }
                Key::H if mods.alt => self.show_all(),
                Key::H if mods.shift => self.isolate_selected(),
                Key::H => self.settings.xray = !self.settings.xray,
                _ => {}
            }
        }
    }

    // ------------------------------------------------------------------
    // UI

    fn header(&mut self, ui: &mut egui::Ui) {
        egui::MenuBar::new().ui(ui, |ui| {
            ui.label(
                egui::RichText::new("◆ Polyforge")
                    .strong()
                    .color(Color32::from_rgb(255, 160, 60)),
            );
            ui.menu_button("File", |ui| {
                if ui.button("New scene").clicked() {
                    self.push_undo();
                    self.scene = Scene::starter();
                    self.mode = Mode::Object;
                    self.edit_sel.clear();
                    self.last_op = None;
                    ui.close();
                }
                if ui.button("Open project…").clicked() {
                    io::open_file(&self.inbox, &["json"], ui.ctx());
                    ui.close();
                }
                if ui.button("Save project").clicked() {
                    self.save_project();
                    ui.close();
                }
                ui.separator();
                if ui.button("Import (OBJ, STL, glTF)…").clicked() {
                    io::open_file(&self.inbox, &["obj", "stl", "glb", "gltf"], ui.ctx());
                    ui.close();
                }
                if ui.button("Export OBJ (all)").clicked() {
                    self.export_obj(false);
                    ui.close();
                }
                if ui.button("Export OBJ (selected)").clicked() {
                    self.export_obj(true);
                    ui.close();
                }
                if ui.button("Export STL for 3D printing (all)").clicked() {
                    self.export_file("model.stl", false);
                    ui.close();
                }
                if ui.button("Export STL (selected)").clicked() {
                    self.export_file("model.stl", true);
                    ui.close();
                }
                if ui.button("Export glTF .glb (all)").clicked() {
                    self.export_file("model.glb", false);
                    ui.close();
                }
                if ui.button("Export glTF .glb (selected)").clicked() {
                    self.export_file("model.glb", true);
                    ui.close();
                }
                ui.separator();
                if ui.button("Save picture (PNG)").clicked() {
                    self.shot = 1;
                    ui.close();
                }
            });
            ui.menu_button("Edit", |ui| {
                if ui
                    .add_enabled(!self.undo.is_empty(), egui::Button::new("Undo"))
                    .clicked()
                {
                    self.do_undo();
                    ui.close();
                }
                if ui
                    .add_enabled(!self.redo.is_empty(), egui::Button::new("Redo"))
                    .clicked()
                {
                    self.do_redo();
                    ui.close();
                }
                ui.separator();
                if ui.button("Select all").clicked() {
                    self.select_all(1);
                    ui.close();
                }
                if ui.button("Select none").clicked() {
                    self.select_all(0);
                    ui.close();
                }
                if ui.button("Invert selection").clicked() {
                    self.select_all(2);
                    ui.close();
                }
                ui.separator();
                if ui.button("Duplicate").clicked() {
                    self.duplicate();
                    ui.close();
                }
                if ui.button("Delete").clicked() {
                    self.delete();
                    ui.close();
                }
            });
            ui.menu_button("Add", |ui| {
                for p in Primitive::ALL {
                    if ui.button(p.name()).clicked() {
                        self.add_primitive(p);
                        ui.close();
                    }
                }
                ui.separator();
                ui.menu_button("Architecture", |ui| {
                    for p in Primitive::BUILD {
                        if ui.button(p.name()).clicked() {
                            self.add_primitive(p);
                            ui.close();
                        }
                    }
                });
                ui.menu_button("Light", |ui| {
                    for (k, name) in [
                        (LightKind::Point, "Point"),
                        (LightKind::Sun, "Sun"),
                        (LightKind::Spot, "Spot"),
                        (LightKind::Area, "Area (soft)"),
                    ] {
                        if ui.button(name).clicked() {
                            self.add_light(k);
                            ui.close();
                        }
                    }
                });
                if ui.button("Camera (from this view)").clicked() {
                    self.add_camera();
                    ui.close();
                }
                ui.menu_button("Armature", |ui| {
                    if ui.button("Single bone").clicked() {
                        self.add_armature(false);
                        ui.close();
                    }
                    if ui.button("Human skeleton").clicked() {
                        self.add_armature(true);
                        ui.close();
                    }
                });
            });
            if self.mode == Mode::Object {
                ui.menu_button("Object", |ui| self.object_menu(ui));
            } else if self.mode == Mode::Sculpt {
                ui.menu_button("Sculpt", |ui| self.sculpt_menu(ui));
            } else if self.mode == Mode::Paint {
                ui.menu_button("Paint", |ui| self.paint_menu(ui));
            } else if self.mode == Mode::Pose {
                ui.menu_button("Pose", |ui| self.pose_menu(ui));
            } else if self.mode == Mode::Weight {
                ui.menu_button("Weights", |ui| self.weight_menu(ui));
            } else if self.arm_edit() {
                ui.menu_button("Armature", |ui| self.armature_menu(ui));
            } else {
                ui.menu_button("Mesh", |ui| self.mesh_menu(ui));
                ui.menu_button("Select", |ui| {
                    if ui.button("Select linked").clicked() {
                        self.select_linked();
                        ui.close();
                    }
                    if ui.button("Select edge loop").clicked() {
                        self.select_loop(false);
                        ui.close();
                    }
                    if ui.button("Select edge ring").clicked() {
                        self.select_loop(true);
                        ui.close();
                    }
                    if ui.button("Select all").clicked() {
                        self.select_all(1);
                        ui.close();
                    }
                    if ui.button("Invert").clicked() {
                        self.select_all(2);
                        ui.close();
                    }
                });
                ui.menu_button("UV", |ui| self.uv_menu(ui));
            }
            ui.menu_button("View", |ui| {
                ui.checkbox(&mut self.settings.grid, "Floor grid");
                ui.checkbox(&mut self.settings.xray, "X-ray (see through)");
                ui.checkbox(&mut self.settings.wireframe, "Wireframe shading");
                ui.checkbox(
                    &mut self.settings.focus_selected,
                    "Focus camera on selection",
                );
                ui.checkbox(&mut self.camera.ortho, "Orthographic");
                ui.checkbox(&mut self.settings.show_tools, "Toolbar");
                ui.checkbox(&mut self.settings.show_props, "Properties panel");
                ui.checkbox(&mut self.settings.show_timeline, "Timeline (animation)");
                ui.checkbox(&mut self.esp.open, "ESP32 board");
                ui.separator();
                ui.label("Interface size");
                ui.add(egui::Slider::new(&mut self.settings.ui_scale, 0.75..=1.6).step_by(0.05));
                ui.separator();
                if ui.button("Frame selected").clicked() {
                    self.frame_selected();
                    ui.close();
                }
                if ui.button("Reset view").clicked() {
                    self.camera = Camera::default();
                    ui.close();
                }
            });
            ui.menu_button("Render", |ui| self.render_menu(ui));
            ui.menu_button("Help", |ui| {
                if ui.button("Touch & keyboard controls").clicked() {
                    self.show_help = true;
                    ui.close();
                }
                if ui.button("About").clicked() {
                    self.show_about = true;
                    ui.close();
                }
            });
        });
        ui.add_space(2.0);
        ui.horizontal_wrapped(|ui| {
            ui.spacing_mut().item_spacing = EVec2::new(6.0, 6.0);
            self.workspace_switch(ui);
            ui.add_space(4.0);
            let is_arm = self
                .scene
                .active_object()
                .is_some_and(|o| o.armature().is_some());
            let (modes, items): (Vec<Mode>, Vec<(Icon, &str)>) = if is_arm {
                (
                    vec![Mode::Object, Mode::Edit, Mode::Pose],
                    vec![
                        (Icon::ObjectMode, "Object"),
                        (Icon::EditMode, "Edit"),
                        (Icon::Bone, "Pose"),
                    ],
                )
            } else {
                (
                    vec![
                        Mode::Object,
                        Mode::Edit,
                        Mode::Sculpt,
                        Mode::Paint,
                        Mode::Weight,
                    ],
                    vec![
                        (Icon::ObjectMode, "Object"),
                        (Icon::EditMode, "Edit"),
                        (Icon::SculptMode, "Sculpt"),
                        (Icon::Brush, "Paint"),
                        (Icon::Weight, "Weight"),
                    ],
                )
            };
            let current = modes.iter().position(|&m| m == self.mode).unwrap_or(0);
            let switch_id = if is_arm {
                "mode_switch_arm"
            } else {
                "mode_switch"
            };
            if let Some(k) = glass::segmented(ui, egui::Id::unique(switch_id), &items, current) {
                if modes[k] != self.mode {
                    self.set_mode(modes[k]);
                }
            }
            ui.add_space(4.0);
            if glass::chip_enabled(ui, Some(Icon::Undo), "", false, !self.undo.is_empty())
                .on_hover_text("Undo (Ctrl+Z, two-finger tap)")
                .clicked()
            {
                self.do_undo();
            }
            if glass::chip_enabled(ui, Some(Icon::Redo), "", false, !self.redo.is_empty())
                .on_hover_text("Redo (Ctrl+Shift+Z, three-finger tap)")
                .clicked()
            {
                self.do_redo();
            }
            ui.add_space(4.0);
            if self.mode == Mode::Sculpt {
                self.sculpt_header(ui);
                ui.add_space(4.0);
            }
            if self.mode == Mode::Edit && !self.arm_edit() {
                for (m, icon, name) in [
                    (SelectMode::Vertex, Icon::Vertex, "Vertex"),
                    (SelectMode::Edge, Icon::Edge, "Edge"),
                    (SelectMode::Face, Icon::Face, "Face"),
                ] {
                    // Icons only, so the header stays on one line on an iPad.
                    if glass::chip(ui, Some(icon), "", self.select_mode == m)
                        .on_hover_text(format!("{name} select mode"))
                        .clicked()
                    {
                        self.select_mode = m;
                    }
                }
                ui.add_space(4.0);
            }
            if self.mode == Mode::Pose
                && glass::chip(ui, Some(Icon::Bone), "Auto IK", self.rig.auto_ik)
                    .on_hover_text(
                        "Dragging a bone also bends the bones above it, up to the first loose one",
                    )
                    .clicked()
            {
                self.rig.auto_ik = !self.rig.auto_ik;
            }
            if !matches!(self.mode, Mode::Sculpt | Mode::Paint | Mode::Weight) {
                if glass::chip(ui, Some(Icon::Multi), "Multi", self.settings.extend)
                    .on_hover_text("Taps add to / remove from the selection (like holding Shift)")
                    .clicked()
                {
                    self.settings.extend = !self.settings.extend;
                }
                if glass::chip(ui, Some(Icon::Snap), "Snap", self.settings.snap)
                    .on_hover_text("Move, rotate and scale in steps")
                    .clicked()
                {
                    self.settings.snap = !self.settings.snap;
                }
                if self.mode == Mode::Edit && !self.arm_edit() {
                    if glass::chip(
                        ui,
                        Some(Icon::Proportional),
                        "Soft",
                        self.settings.proportional,
                    )
                    .on_hover_text(
                        "Proportional editing: moving vertices also pulls the ones nearby (O)",
                    )
                    .clicked()
                    {
                        self.settings.proportional = !self.settings.proportional;
                    }
                    if self.settings.proportional {
                        ui.add(
                            egui::DragValue::new(&mut self.settings.prop_radius)
                                .range(0.01..=100.0)
                                .speed(0.02)
                                .prefix("r "),
                        )
                        .on_hover_text("Reach of proportional editing");
                    }
                }
            }
            if glass::chip(ui, Some(Icon::XRay), "X-ray", self.settings.xray)
                .on_hover_text("See through objects (H)")
                .clicked()
            {
                self.settings.xray = !self.settings.xray;
            }
            if glass::chip(ui, Some(Icon::Wire), "Wire", self.settings.wireframe)
                .on_hover_text("Wireframe shading")
                .clicked()
            {
                self.settings.wireframe = !self.settings.wireframe;
            }
            if (self.mode == Mode::Object || self.esp.open)
                && glass::chip(ui, Some(Icon::Chip), "ESP32", self.esp.open)
                    .on_hover_text("Control and program an ESP32 board over Wi-Fi")
                    .clicked()
            {
                self.esp.open = !self.esp.open;
            }
        });
        ui.add_space(2.0);
    }

    fn boolean_menu(&mut self, ui: &mut egui::Ui) {
        let two = self.scene.selected.len() >= 2 && self.scene.active.is_some();
        if !two {
            ui.label("Select the cutter, then the main object (it becomes active).");
        }
        for (op, text) in [
            (BoolOp::Difference, "Difference (cut away)"),
            (BoolOp::Union, "Union (join into one)"),
            (BoolOp::Intersect, "Intersect (keep the overlap)"),
        ] {
            if ui.add_enabled(two, egui::Button::new(text)).clicked() {
                self.run_op(OpKind::Boolean { op });
                ui.close();
            }
        }
    }

    fn object_menu(&mut self, ui: &mut egui::Ui) {
        let has_sel = !self.scene.selected.is_empty();
        ui.menu_button("Boolean", |ui| self.boolean_menu(ui));
        ui.menu_button("Parent", |ui| {
            if ui.button("Set parent to active  (Ctrl+P)").clicked() {
                self.parent_set();
                ui.close();
            }
            if ui.button("Clear parent  (Alt+P)").clicked() {
                self.parent_clear();
                ui.close();
            }
            ui.weak("Select the children first and the parent last.");
            ui.separator();
            for (how, name) in [
                (rig_ui::Bind::Automatic, "Armature: automatic weights"),
                (rig_ui::Bind::Envelope, "Armature: envelope weights"),
                (rig_ui::Bind::Empty, "Armature: empty groups"),
            ] {
                if ui.button(name).clicked() {
                    self.bind_selected(how);
                    ui.close();
                }
            }
            ui.weak("Meshes first, the armature last.");
        });
        ui.menu_button("Collection", |ui| self.collection_menu(ui));
        ui.menu_button("Animation", |ui| {
            if ui.button("Insert key  (I)").clicked() {
                self.insert_keys();
                ui.close();
            }
            if ui.button("Delete key  (Alt+I)").clicked() {
                self.delete_keys();
                ui.close();
            }
            if ui.button("Clear animation").clicked() {
                self.clear_keys();
                ui.close();
            }
            ui.separator();
            if ui.button("Play / pause  (Space)").clicked() {
                self.toggle_play();
                ui.close();
            }
        });
        ui.separator();
        if ui
            .add_enabled(has_sel, egui::Button::new("Shade smooth"))
            .clicked()
        {
            let sel = self.scene.selected.clone();
            self.object_edit("Shade smooth", |s| {
                s.objects
                    .iter_mut()
                    .filter(|o| sel.contains(&o.id))
                    .for_each(|o| o.smooth = true)
            });
            ui.close();
        }
        if ui
            .add_enabled(has_sel, egui::Button::new("Shade flat"))
            .clicked()
        {
            let sel = self.scene.selected.clone();
            self.object_edit("Shade flat", |s| {
                s.objects
                    .iter_mut()
                    .filter(|o| sel.contains(&o.id))
                    .for_each(|o| o.smooth = false)
            });
            ui.close();
        }
        ui.separator();
        if ui
            .add_enabled(has_sel, egui::Button::new("Duplicate"))
            .clicked()
        {
            self.duplicate();
            ui.close();
        }
        if ui
            .add_enabled(has_sel, egui::Button::new("Array…"))
            .clicked()
        {
            self.run_op(OpKind::Array {
                count: 3,
                offset: Vec3::new(2.5, 0.0, 0.0),
            });
            ui.close();
        }
        if ui
            .add_enabled(
                self.scene.selected.len() > 1,
                egui::Button::new("Join into active"),
            )
            .clicked()
        {
            self.object_edit("Joined", |s| {
                s.join_selected();
            });
            ui.close();
        }
        ui.separator();
        if ui
            .add_enabled(has_sel, egui::Button::new("Hide selected"))
            .clicked()
        {
            self.hide_selected();
            ui.close();
        }
        if ui
            .add_enabled(has_sel, egui::Button::new("Show only selected  (Shift+H)"))
            .clicked()
        {
            self.isolate_selected();
            ui.close();
        }
        if ui
            .add_enabled(
                self.scene.objects.iter().any(|o| !o.visible),
                egui::Button::new("Show all  (Alt+H)"),
            )
            .clicked()
        {
            self.show_all();
            ui.close();
        }
        ui.separator();
        if ui
            .add_enabled(has_sel, egui::Button::new("Apply transform"))
            .clicked()
        {
            let sel = self.scene.selected.clone();
            self.object_edit("Applied transform", |s| {
                for o in s.objects.iter_mut().filter(|o| sel.contains(&o.id)) {
                    let m = o.transform.matrix();
                    o.mesh.transform(m);
                    // A mirroring scale turns the faces inside out: turn them back.
                    if m.determinant() < 0.0 {
                        for f in &mut o.mesh.faces {
                            f.reverse();
                        }
                    }
                    o.transform = Transform::default();
                }
            });
            ui.close();
        }
        if ui
            .add_enabled(has_sel, egui::Button::new("Apply modifiers"))
            .clicked()
        {
            let sel = self.scene.selected.clone();
            self.object_edit("Applied modifiers", |s| {
                for o in s.objects.iter_mut().filter(|o| sel.contains(&o.id)) {
                    o.mesh = o.evaluated_mesh();
                    o.modifiers = Default::default();
                }
            });
            ui.close();
        }
        if ui
            .add_enabled(has_sel, egui::Button::new("Origin to geometry"))
            .clicked()
        {
            let sel = self.scene.selected.clone();
            self.object_edit("Origin to geometry", |s| {
                for o in s.objects.iter_mut().filter(|o| sel.contains(&o.id)) {
                    if let Some((a, b)) = o.mesh.bounds() {
                        let c = (a + b) * 0.5;
                        for p in &mut o.mesh.positions {
                            *p -= c;
                        }
                        let world_c = o.transform.matrix().transform_vector3(c);
                        o.transform.location += world_c;
                    }
                }
            });
            ui.close();
        }
        if ui
            .add_enabled(has_sel, egui::Button::new("Clear transform"))
            .clicked()
        {
            let sel = self.scene.selected.clone();
            self.object_edit("Cleared transform", |s| {
                for o in s.objects.iter_mut().filter(|o| sel.contains(&o.id)) {
                    o.transform = Transform::default();
                }
            });
            ui.close();
        }
        ui.separator();
        ui.add_enabled_ui(has_sel, |ui| self.arrange_menu(ui));
        ui.separator();
        if ui
            .add_enabled(has_sel, egui::Button::new("Delete"))
            .clicked()
        {
            self.delete();
            ui.close();
        }
    }

    /// Placing tools, handy for building: drop to the floor, snap, align, mirror, solidify.
    fn arrange_menu(&mut self, ui: &mut egui::Ui) {
        if ui
            .button("Drop to floor")
            .on_hover_text("Moves the selection down (or up) so it stands on the ground.")
            .clicked()
        {
            self.drop_to_floor();
            ui.close();
        }
        if ui
            .button("Snap to grid")
            .on_hover_text("Rounds the location to the move snapping step.")
            .clicked()
        {
            let sel = self.scene.selected.clone();
            let step = self.settings.move_step;
            self.object_edit("Snapped to grid", |s| {
                for o in s.objects.iter_mut().filter(|o| sel.contains(&o.id)) {
                    let l = &mut o.transform.location;
                    *l = Vec3::new(snap(l.x, step), snap(l.y, step), snap(l.z, step));
                }
            });
            ui.close();
        }
        ui.menu_button("Align to active", |ui| {
            for (k, axis) in AXIS_NAMES.iter().enumerate() {
                ui.horizontal(|ui| {
                    ui.label(*axis);
                    for (side, name) in [(-1, "Min"), (0, "Center"), (1, "Max")] {
                        if ui.button(name).clicked() {
                            self.align_selected(k, side);
                            ui.close();
                        }
                    }
                });
            }
        });
        ui.menu_button("Distribute", |ui| {
            for (k, axis) in AXIS_NAMES.iter().enumerate() {
                if ui.button(format!("Evenly along {axis}")).clicked() {
                    self.distribute_selected(k);
                    ui.close();
                }
            }
        });
        ui.menu_button("Mirror", |ui| {
            for (k, axis) in AXIS_NAMES.iter().enumerate() {
                if ui.button(format!("Mirror {axis}")).clicked() {
                    let sel = self.scene.selected.clone();
                    self.object_edit("Mirrored", |s| {
                        for o in s.objects.iter_mut().filter(|o| sel.contains(&o.id)) {
                            for p in &mut o.mesh.positions {
                                p[k] = -p[k];
                            }
                            for f in &mut o.mesh.faces {
                                f.reverse();
                            }
                        }
                    });
                    ui.close();
                }
            }
        });
        if ui
            .button("Solidify…")
            .on_hover_text("Gives surfaces (like a plane) real thickness.")
            .clicked()
        {
            self.run_op(OpKind::Solidify { thickness: 0.2 });
            ui.close();
        }
    }

    fn world_bounds(&mut self, id: u64) -> Option<(Vec3, Vec3)> {
        let m = self.scene.get(id)?.transform.matrix();
        let c = self.cached(id)?;
        let mut lo = Vec3::splat(f32::INFINITY);
        let mut hi = Vec3::splat(f32::NEG_INFINITY);
        for &p in &c.evaluated.positions {
            let w = m.transform_point3(p);
            lo = lo.min(w);
            hi = hi.max(w);
        }
        lo.is_finite().then_some((lo, hi))
    }

    fn drop_to_floor(&mut self) {
        let ids: Vec<u64> = self.scene.selected.iter().copied().collect();
        let moves: Vec<(u64, f32)> = ids
            .into_iter()
            .filter_map(|id| self.world_bounds(id).map(|(lo, _)| (id, -lo.z)))
            .collect();
        self.object_edit("Dropped to floor", |s| {
            for (id, dz) in moves {
                if let Some(o) = s.get_mut(id) {
                    o.transform.location.z += dz;
                }
            }
        });
    }

    /// Lines the selection up with the active object along one axis: side -1 = min, 0 = center,
    /// 1 = max.
    fn align_selected(&mut self, axis: usize, side: i32) {
        let Some(active) = self.scene.active else {
            return;
        };
        let pick = |(lo, hi): (Vec3, Vec3)| match side {
            -1 => lo[axis],
            1 => hi[axis],
            _ => (lo[axis] + hi[axis]) * 0.5,
        };
        let Some(target) = self.world_bounds(active).map(pick) else {
            return;
        };
        let ids: Vec<u64> = self.scene.selected.iter().copied().collect();
        let moves: Vec<(u64, f32)> = ids
            .into_iter()
            .filter(|&id| id != active)
            .filter_map(|id| self.world_bounds(id).map(|b| (id, target - pick(b))))
            .collect();
        self.object_edit("Aligned", |s| {
            for (id, d) in moves {
                if let Some(o) = s.get_mut(id) {
                    o.transform.location[axis] += d;
                }
            }
        });
    }

    /// Spaces the selected objects evenly between the two outermost ones.
    fn distribute_selected(&mut self, axis: usize) {
        let mut items: Vec<(u64, f32)> = self
            .scene
            .selected
            .iter()
            .filter_map(|&id| self.scene.get(id).map(|o| (id, o.transform.location[axis])))
            .collect();
        if items.len() < 3 {
            self.status = "Select at least three objects to distribute.".into();
            return;
        }
        items.sort_by(|a, b| a.1.total_cmp(&b.1));
        let (first, last) = (items[0].1, items[items.len() - 1].1);
        let n = (items.len() - 1) as f32;
        self.object_edit("Distributed", |s| {
            for (k, (id, _)) in items.iter().enumerate() {
                if let Some(o) = s.get_mut(*id) {
                    o.transform.location[axis] = first + (last - first) * k as f32 / n;
                }
            }
        });
    }

    fn mesh_menu(&mut self, ui: &mut egui::Ui) {
        let mut close = false;
        if ui.button("Extrude  (E)").clicked() {
            self.run_op(OpKind::Extrude { distance: 0.5 });
            close = true;
        }
        if ui.button("Inset faces  (I)").clicked() {
            self.run_op(OpKind::Inset {
                thickness: 0.25,
                depth: 0.0,
            });
            close = true;
        }
        if ui.button("Bevel edges  (Ctrl+B)").clicked() {
            self.run_op(OpKind::Bevel { width: 0.1 });
            close = true;
        }
        if ui.button("Loop cut  (Ctrl+R)").clicked() {
            self.loop_cut();
            close = true;
        }
        if ui.button("Knife: draw a cut line  (K)").clicked() {
            self.tool = Tool::Knife;
            close = true;
        }
        if ui.button("Bisect (cut with a plane)").clicked() {
            self.bisect();
            close = true;
        }
        if ui.button("Bridge two open borders").clicked() {
            self.bridge();
            close = true;
        }
        if ui.button("Subdivide").clicked() {
            self.run_op(OpKind::Subdivide { cuts: 1 });
            close = true;
        }
        if ui.button("Smooth vertices").clicked() {
            self.run_op(OpKind::Smooth {
                factor: 0.5,
                iterations: 1,
            });
            close = true;
        }
        if ui.button("Spin (around Z)").clicked() {
            self.run_op(OpKind::Spin {
                steps: 12,
                angle: 360.0,
            });
            close = true;
        }
        if ui.button("Duplicate faces").clicked() {
            self.duplicate();
            close = true;
        }
        ui.separator();
        if ui.button("Merge at center  (M)").clicked() {
            self.mesh_edit("Merged at center", |m, sel, _| {
                if let Some(v) = m.merge_at_center(sel) {
                    *sel = [v].into_iter().collect();
                }
            });
            close = true;
        }
        if ui.button("Merge by distance").clicked() {
            self.run_op(OpKind::MergeByDistance { distance: 0.001 });
            close = true;
        }
        if ui.button("Fill (make face)").clicked() {
            self.mesh_edit("Filled", |m, sel, view| {
                m.fill(sel, view);
            });
            close = true;
        }
        if ui.button("Triangulate faces").clicked() {
            self.mesh_edit("Triangulated", |m, sel, _| m.triangulate(sel));
            close = true;
        }
        ui.separator();
        if ui.button("Flip normals").clicked() {
            self.mesh_edit("Flipped normals", |m, sel, _| m.flip_faces(sel));
            close = true;
        }
        if ui.button("Recalculate normals").clicked() {
            self.mesh_edit("Recalculated normals", |m, _, _| m.recalculate_normals());
            close = true;
        }
        ui.separator();
        if ui.button("Delete vertices").clicked() {
            self.mesh_edit("Deleted vertices", |m, sel, _| {
                m.delete_vertices(sel);
                sel.clear();
            });
            close = true;
        }
        if ui.button("Delete faces").clicked() {
            self.mesh_edit("Deleted faces", |m, sel, _| {
                m.delete_faces(sel);
                sel.clear();
            });
            close = true;
        }
        if close {
            ui.close();
        }
    }

    /// The glass toolbar floating over the left side of the viewport.
    fn floating_toolbar(&mut self, ctx: &egui::Context, viewport: Rect) {
        if !self.settings.show_tools || self.shot != 0 || !viewport.is_positive() {
            self.toolbar_rect = Rect::NOTHING;
            return;
        }
        let max_h = (viewport.height() - 20.0).max(100.0);
        let area = egui::Area::new(egui::Id::unique("glass_toolbar"))
            .order(egui::Order::Middle)
            .default_size(EVec2::new(150.0, max_h))
            .fixed_pos(viewport.left_top() + EVec2::new(10.0, 10.0))
            .show(ctx, |ui| {
                let bg = ui.painter().add(egui::Shape::Noop);
                let inner = egui::Frame::NONE
                    .inner_margin(egui::Margin::same(8))
                    .show(ui, |ui| {
                        ui.spacing_mut().item_spacing = EVec2::splat(6.0);
                        egui::ScrollArea::vertical()
                            .max_height(max_h - 16.0)
                            .scroll_bar_visibility(
                                egui::scroll_area::ScrollBarVisibility::AlwaysHidden,
                            )
                            .show(ui, |ui| self.toolbar(ui));
                    });
                ui.painter()
                    .set(bg, glass::panel_shape(inner.response.rect, 22.0));
            });
        self.toolbar_rect = area.response.rect;
    }

    fn toolbar(&mut self, ui: &mut egui::Ui) {
        #[derive(Clone, Copy, PartialEq)]
        enum Act {
            Tool(Tool),
            AddMenu,
            BuildMenu,
            ArrangeMenu,
            BoolMenu,
            Solidify,
            Bevel,
            LoopCut,
            Duplicate,
            Delete,
            Focus,
            DropFloor,
            Mode(Mode),
            PaintTool(crate::paint::PaintTool),
            Extrude,
            Inset,
            Subdivide,
            Merge,
            Fill,
            SelectAll,
            Linked,
            Brush(Brush),
            SculptDivide,
            WeightTool(rig_ui::WeightTool),
            /// Rig actions: 0 key, 1 clear pose, 2 mirror pose, 3 copy pose, 4 paste, 5 paste
            /// flipped, 10 add bone, 11 extrude, 12 subdivide, 13 duplicate, 14 symmetrize,
            /// 15 parent, 16 unparent, 17 add IK.
            Rig(u8),
        }
        struct Item {
            icon: Icon,
            caption: &'static str,
            tip: &'static str,
            selected: bool,
            enabled: bool,
            act: Act,
        }
        let item = |icon, caption, tip, act| Item {
            icon,
            caption,
            tip,
            selected: false,
            enabled: true,
            act,
        };
        let has_sel = !self.scene.selected.is_empty();
        let is_arm = self
            .scene
            .active_object()
            .is_some_and(|o| o.armature().is_some());
        let mut sections: Vec<Vec<Item>> = Vec::new();
        if self.mode == Mode::Weight {
            sections.push(
                rig_ui::WeightTool::ALL
                    .iter()
                    .map(|&t| Item {
                        selected: self.rig.weight_tool == t,
                        ..item(t.icon(), t.name(), t.tip(), Act::WeightTool(t))
                    })
                    .collect(),
            );
            sections.push(vec![item(
                Icon::ObjectMode,
                "Object",
                "Back to Object Mode (Ctrl+Tab)",
                Act::Mode(Mode::Object),
            )]);
        } else if self.mode == Mode::Paint {
            sections.push(
                crate::paint::PaintTool::ALL
                    .iter()
                    .map(|&t| Item {
                        selected: self.paint.tool == t,
                        ..item(
                            match t {
                                crate::paint::PaintTool::Draw => Icon::Brush,
                                crate::paint::PaintTool::Blur => Icon::Smooth,
                                crate::paint::PaintTool::Sample => Icon::Select,
                            },
                            match t {
                                crate::paint::PaintTool::Draw => "Draw",
                                crate::paint::PaintTool::Blur => "Soften",
                                crate::paint::PaintTool::Sample => "Sample",
                            },
                            t.tip(),
                            Act::PaintTool(t),
                        )
                    })
                    .collect(),
            );
            sections.push(vec![item(
                Icon::ObjectMode,
                "Object",
                "Back to Object Mode",
                Act::Mode(Mode::Object),
            )]);
        } else if self.mode == Mode::Sculpt {
            sections.push(
                Brush::ALL
                    .iter()
                    .map(|&b| Item {
                        selected: self.brush.brush == b,
                        ..item(
                            sculpt_ui::brush_icon(b),
                            sculpt_ui::brush_caption(b),
                            b.tip(),
                            Act::Brush(b),
                        )
                    })
                    .collect(),
            );
            sections.push(vec![
                item(
                    Icon::Subdivide,
                    "Divide",
                    "Four times the faces, smoothed, for finer detail.",
                    Act::SculptDivide,
                ),
                item(
                    Icon::ObjectMode,
                    "Object",
                    "Back to Object Mode",
                    Act::Mode(Mode::Object),
                ),
            ]);
        } else {
            let tools = [
                (
                    Tool::Select,
                    Icon::Select,
                    "Select",
                    "Tap to select. Drag empty space to orbit. (W)",
                ),
                (
                    Tool::Box,
                    Icon::BoxSelect,
                    "Box",
                    "Drag a rectangle to select. (B)",
                ),
                (
                    Tool::Move,
                    Icon::Move,
                    "Move",
                    "Drag the arrows to move along an axis, the center to move freely. (G)",
                ),
                (
                    Tool::Rotate,
                    Icon::Rotate,
                    "Rotate",
                    "Drag an axis handle to rotate around it, the center to rotate on screen. (R)",
                ),
                (
                    Tool::Scale,
                    Icon::Scale,
                    "Scale",
                    "Drag a handle to scale along an axis, the center to scale evenly. (S)",
                ),
                (
                    Tool::Measure,
                    Icon::Measure,
                    "Measure",
                    "Tap two points to measure the distance between them. Corners snap. (M)",
                ),
            ];
            let rigging = self.rig_mode();
            let mut tool_items: Vec<Item> = tools
                .into_iter()
                .filter(|t| !(rigging && t.0 == Tool::Measure))
                .map(|(t, icon, caption, tip)| Item {
                    selected: self.tool == t,
                    ..item(icon, caption, tip, Act::Tool(t))
                })
                .collect();
            if self.mode == Mode::Edit && !rigging {
                tool_items.push(Item {
                    selected: self.tool == Tool::Knife,
                    ..item(
                        Icon::Knife,
                        "Knife",
                        "Draw a line across the model to cut it (K). Cuts only the selected faces if some are selected.",
                        Act::Tool(Tool::Knife),
                    )
                });
            }
            sections.push(tool_items);
            if self.mode == Mode::Object {
                sections.push(vec![
                    item(Icon::Add, "Add", "Add a shape", Act::AddMenu),
                    item(
                        Icon::Build,
                        "Build",
                        "Walls, doors, windows, stairs, roofs…",
                        Act::BuildMenu,
                    ),
                    Item {
                        enabled: has_sel,
                        ..item(
                            Icon::Duplicate,
                            "Copy",
                            "Duplicate the selection (Shift+D)",
                            Act::Duplicate,
                        )
                    },
                    Item {
                        enabled: has_sel,
                        ..item(
                            Icon::Delete,
                            "Delete",
                            "Delete the selection (X)",
                            Act::Delete,
                        )
                    },
                    Item {
                        enabled: has_sel,
                        ..item(
                            Icon::DropFloor,
                            "Floor",
                            "Set the selection down on the ground",
                            Act::DropFloor,
                        )
                    },
                    item(Icon::Frame, "Focus", "Frame the selection (F)", Act::Focus),
                    Item {
                        enabled: has_sel,
                        ..item(
                            Icon::Align,
                            "Arrange",
                            "Align, distribute, mirror, snap to grid",
                            Act::ArrangeMenu,
                        )
                    },
                    Item {
                        enabled: has_sel,
                        ..item(
                            Icon::Solidify,
                            "Thicken",
                            "Solidify: give surfaces real thickness",
                            Act::Solidify,
                        )
                    },
                    Item {
                        enabled: self.scene.selected.len() >= 2,
                        ..item(
                            Icon::Boolean,
                            "Boolean",
                            "Cut, join or intersect the active object with the other selected ones",
                            Act::BoolMenu,
                        )
                    },
                ]);
                let on = self.scene.active.is_some();
                if is_arm {
                    sections.push(vec![
                        item(
                            Icon::EditMode,
                            "Edit",
                            "Edit Mode: place and connect the bones (Tab)",
                            Act::Mode(Mode::Edit),
                        ),
                        item(
                            Icon::Bone,
                            "Pose",
                            "Pose Mode: bend the bones to pose the character (Ctrl+Tab)",
                            Act::Mode(Mode::Pose),
                        ),
                    ]);
                } else {
                    sections.push(vec![
                        Item {
                            enabled: on,
                            ..item(
                                Icon::EditMode,
                                "Edit",
                                "Edit Mode: vertices, edges, faces (Tab)",
                                Act::Mode(Mode::Edit),
                            )
                        },
                        Item {
                            enabled: on,
                            ..item(
                                Icon::SculptMode,
                                "Sculpt",
                                "Sculpt Mode",
                                Act::Mode(Mode::Sculpt),
                            )
                        },
                        Item {
                            enabled: on,
                            ..item(
                                Icon::Brush,
                                "Paint",
                                "Texture Paint: paint colors onto the model",
                                Act::Mode(Mode::Paint),
                            )
                        },
                        Item {
                            enabled: on,
                            ..item(
                                Icon::Weight,
                                "Weight",
                                "Weight Paint: paint how strongly each bone moves the mesh (Ctrl+Tab)",
                                Act::Mode(Mode::Weight),
                            )
                        },
                    ]);
                }
            } else if self.mode == Mode::Pose {
                let any = !self.rig.bones.is_empty();
                let en = |i: Item| Item { enabled: any, ..i };
                sections.push(vec![
                    en(item(
                        Icon::Add,
                        "Key",
                        "Insert a keyframe for the selected bones (I)",
                        Act::Rig(0),
                    )),
                    en(item(
                        Icon::Undo,
                        "Reset",
                        "Clear the pose of the selected bones (Alt+G/R/S)",
                        Act::Rig(1),
                    )),
                    en(item(
                        Icon::Mirror,
                        "Mirror",
                        "Copy the pose of the selected bones to the other side",
                        Act::Rig(2),
                    )),
                    en(item(
                        Icon::Duplicate,
                        "Copy",
                        "Copy the pose of the selected bones (Ctrl+C)",
                        Act::Rig(3),
                    )),
                    item(
                        Icon::Fill,
                        "Paste",
                        "Paste the copied pose (Ctrl+V)",
                        Act::Rig(4),
                    ),
                    item(
                        Icon::Invert,
                        "Flipped",
                        "Paste the copied pose mirrored left to right (Ctrl+Shift+V)",
                        Act::Rig(5),
                    ),
                    en(item(
                        Icon::Linked,
                        "IK",
                        "Add an IK target: drag it and the chain follows",
                        Act::Rig(17),
                    )),
                ]);
                sections.push(vec![
                    Item {
                        selected: any,
                        ..item(
                            Icon::SelectAll,
                            "All",
                            "Select all / none (A)",
                            Act::SelectAll,
                        )
                    },
                    item(Icon::Frame, "Focus", "Frame the selection (F)", Act::Focus),
                    item(
                        Icon::EditMode,
                        "Edit",
                        "Edit the bones themselves (Tab)",
                        Act::Mode(Mode::Edit),
                    ),
                    item(
                        Icon::ObjectMode,
                        "Object",
                        "Back to Object Mode (Ctrl+Tab)",
                        Act::Mode(Mode::Object),
                    ),
                ]);
            } else if rigging {
                let any = !self.rig.bones.is_empty() || !self.rig.joints.is_empty();
                let en = |i: Item| Item { enabled: any, ..i };
                sections.push(vec![
                    item(Icon::Add, "Bone", "Add a bone (Shift+A)", Act::Rig(10)),
                    en(item(
                        Icon::Extrude,
                        "Extrude",
                        "Grow a new bone from the selected tips (E)",
                        Act::Rig(11),
                    )),
                    en(item(
                        Icon::Subdivide,
                        "Divide",
                        "Split the selected bones in two",
                        Act::Rig(12),
                    )),
                    en(item(
                        Icon::Duplicate,
                        "Copy",
                        "Duplicate the selected bones (Shift+D)",
                        Act::Rig(13),
                    )),
                    en(item(
                        Icon::Mirror,
                        "Symmetrize",
                        "Make the other side match (.L ↔ .R names)",
                        Act::Rig(14),
                    )),
                    en(item(
                        Icon::Linked,
                        "Parent",
                        "Parent the selected bones to the active one (Ctrl+P)",
                        Act::Rig(15),
                    )),
                    en(item(
                        Icon::Invert,
                        "Unparent",
                        "Free the selected bones from their parents (Alt+P)",
                        Act::Rig(16),
                    )),
                    en(item(
                        Icon::Delete,
                        "Delete",
                        "Delete the selected bones (X)",
                        Act::Delete,
                    )),
                ]);
                sections.push(vec![
                    Item {
                        selected: any,
                        ..item(
                            Icon::SelectAll,
                            "All",
                            "Select all / none (A)",
                            Act::SelectAll,
                        )
                    },
                    item(Icon::Frame, "Focus", "Frame the selection (F)", Act::Focus),
                    item(
                        Icon::Bone,
                        "Pose",
                        "Pose Mode (Ctrl+Tab)",
                        Act::Mode(Mode::Pose),
                    ),
                    item(
                        Icon::ObjectMode,
                        "Object",
                        "Back to Object Mode (Tab)",
                        Act::Mode(Mode::Object),
                    ),
                ]);
            } else {
                let any = !self.edit_sel.is_empty();
                let en = |i: Item| Item { enabled: any, ..i };
                sections.push(vec![
                    en(item(
                        Icon::Extrude,
                        "Extrude",
                        "Pull the selection out (E)",
                        Act::Extrude,
                    )),
                    en(item(
                        Icon::Inset,
                        "Inset",
                        "Inset the selected faces (I)",
                        Act::Inset,
                    )),
                    en(item(
                        Icon::Bevel,
                        "Bevel",
                        "Round off the selected edges (Ctrl+B)",
                        Act::Bevel,
                    )),
                    en(item(
                        Icon::LoopCut,
                        "Loop cut",
                        "Cut a ring of new edges across the selected edge (Ctrl+R)",
                        Act::LoopCut,
                    )),
                    en(item(
                        Icon::Subdivide,
                        "Divide",
                        "Cut the selection into smaller faces",
                        Act::Subdivide,
                    )),
                    en(item(
                        Icon::Merge,
                        "Merge",
                        "Merge the selected vertices at their center",
                        Act::Merge,
                    )),
                    en(item(
                        Icon::Fill,
                        "Fill",
                        "Make a face from the selected vertices (F)",
                        Act::Fill,
                    )),
                    en(item(
                        Icon::Delete,
                        "Delete",
                        "Delete the selection (X)",
                        Act::Delete,
                    )),
                ]);
                sections.push(vec![
                    Item {
                        selected: any,
                        ..item(
                            Icon::SelectAll,
                            "All",
                            "Select all / none (A)",
                            Act::SelectAll,
                        )
                    },
                    item(
                        Icon::Linked,
                        "Linked",
                        "Select connected parts (L)",
                        Act::Linked,
                    ),
                    item(Icon::Frame, "Focus", "Frame the selection (F)", Act::Focus),
                    item(
                        Icon::ObjectMode,
                        "Object",
                        "Back to Object Mode (Tab)",
                        Act::Mode(Mode::Object),
                    ),
                ]);
            }
        }

        let count = sections.iter().map(|s| s.len() + 100).sum::<usize>();
        if count != self.toolbar_items {
            self.toolbar_items = count;
            ui.ctx().request_discard("toolbar changed");
        }
        let size = EVec2::new(54.0, 54.0);
        let mut acts = Vec::new();
        let mut menus = Vec::new();
        for (k, section) in sections.iter().enumerate() {
            if k > 0 {
                glass::divider(ui, size.x * 2.0 + 6.0);
            }
            for row in section.chunks(2) {
                ui.horizontal(|ui| {
                    for it in row {
                        let r = glass::button_enabled(
                            ui,
                            it.icon,
                            it.caption,
                            it.selected,
                            it.enabled,
                            size,
                        )
                        .on_hover_text(it.tip);
                        match it.act {
                            Act::AddMenu | Act::BuildMenu | Act::ArrangeMenu | Act::BoolMenu => {
                                menus.push((it.act, r))
                            }
                            act if r.clicked() => acts.push(act),
                            _ => {}
                        }
                    }
                });
            }
        }

        // Shape pickers that pop out to the right of the Add and Build buttons.
        let mut add = None;
        // Pop out beside the whole toolbar, not over its second column.
        let toolbar_right = if self.toolbar_rect.is_positive() {
            self.toolbar_rect.right()
        } else {
            ui.max_rect().right() + 8.0
        };
        for (act, r) in menus {
            let anchor = Rect::from_min_max(
                Pos2::new(toolbar_right, r.rect.top()),
                Pos2::new(toolbar_right, r.rect.bottom()),
            );
            if act == Act::ArrangeMenu {
                egui::Popup::menu(&r)
                    .anchor(anchor)
                    .align(egui::RectAlign::RIGHT_START)
                    .gap(10.0)
                    .show(|ui| self.arrange_menu(ui));
                continue;
            }
            if act == Act::BoolMenu {
                egui::Popup::menu(&r)
                    .anchor(anchor)
                    .align(egui::RectAlign::RIGHT_START)
                    .gap(10.0)
                    .show(|ui| self.boolean_menu(ui));
                continue;
            }
            let list: &[Primitive] = if act == Act::AddMenu {
                &Primitive::ALL
            } else {
                &Primitive::BUILD
            };
            egui::Popup::menu(&r)
                .anchor(anchor)
                .align(egui::RectAlign::RIGHT_START)
                .gap(10.0)
                .frame(egui::Frame::NONE)
                .show(|ui| {
                    let bg = ui.painter().add(egui::Shape::Noop);
                    let inner =
                        egui::Frame::NONE
                            .inner_margin(egui::Margin::same(8))
                            .show(ui, |ui| {
                                ui.spacing_mut().item_spacing = EVec2::splat(6.0);
                                for row in list.chunks(3) {
                                    ui.horizontal(|ui| {
                                        for &p in row {
                                            let r = glass::button(
                                                ui,
                                                primitive_icon(p),
                                                primitive_caption(p),
                                                false,
                                                EVec2::new(64.0, 60.0),
                                            )
                                            .on_hover_text(p.name());
                                            if r.clicked() {
                                                add = Some(p);
                                            }
                                        }
                                    });
                                }
                            });
                    ui.painter()
                        .set(bg, glass::panel_shape(inner.response.rect, 20.0));
                    if add.is_some() {
                        ui.close();
                    }
                });
        }
        if let Some(p) = add {
            self.add_primitive(p);
        }

        for act in acts {
            match act {
                Act::Tool(t) => {
                    self.tool = t;
                    if t != Tool::Measure {
                        self.measure.clear();
                    }
                }
                Act::AddMenu | Act::BuildMenu | Act::ArrangeMenu | Act::BoolMenu => {}
                Act::Bevel => self.run_op(OpKind::Bevel { width: 0.1 }),
                Act::LoopCut => self.loop_cut(),
                Act::Solidify => self.run_op(OpKind::Solidify { thickness: 0.2 }),
                Act::Duplicate => self.duplicate(),
                Act::Delete => self.delete(),
                Act::Focus => self.frame_selected(),
                Act::DropFloor => self.drop_to_floor(),
                Act::Mode(m) => self.set_mode(m),
                Act::Extrude => self.run_op(OpKind::Extrude { distance: 0.5 }),
                Act::Inset => self.run_op(OpKind::Inset {
                    thickness: 0.25,
                    depth: 0.0,
                }),
                Act::Subdivide => self.run_op(OpKind::Subdivide { cuts: 1 }),
                Act::Merge => self.mesh_edit("Merged at center", |m, sel, _| {
                    if let Some(v) = m.merge_at_center(sel) {
                        *sel = [v].into_iter().collect();
                    }
                }),
                Act::Fill => self.mesh_edit("Filled", |m, sel, view| {
                    m.fill(sel, view);
                }),
                Act::SelectAll if self.rig_mode() => {
                    self.rig_select_all(if self.rig.bones.is_empty() { 1 } else { 0 })
                }
                Act::SelectAll => {
                    if self.edit_sel.is_empty() {
                        self.select_all(1);
                    } else {
                        self.select_all(0);
                    }
                }
                Act::Linked => self.select_linked(),
                Act::Brush(b) => self.brush.brush = b,
                Act::PaintTool(t) => self.paint.tool = t,
                Act::SculptDivide => self.sculpt_subdivide(true),
                Act::WeightTool(t) => self.rig.weight_tool = t,
                Act::Rig(n) => match n {
                    0 => self.insert_bone_keys(),
                    1 => self.pose_clear(3),
                    2 => self.pose_mirror(),
                    3 => self.pose_copy(),
                    4 => self.pose_paste(false),
                    5 => self.pose_paste(true),
                    10 => self.bone_add(),
                    11 => self.bone_extrude(),
                    12 => self.bone_subdivide(),
                    13 => self.bone_duplicate(),
                    14 => self.bone_symmetrize(),
                    15 => self.bone_parent(false),
                    16 => self.bone_unparent(),
                    17 => self.bone_add_ik(),
                    _ => {}
                },
            }
        }
    }

    fn properties(&mut self, ui: &mut egui::Ui) {
        egui::ScrollArea::vertical()
            .auto_shrink([false, false])
            .show(ui, |ui| {
                egui::CollapsingHeader::new("Outliner")
                    .default_open(true)
                    .show(ui, |ui| self.outliner(ui));
                let Some(active) = self.scene.active else {
                    ui.label("No active object.");
                    return;
                };
                if self.scene.get(active).is_none() {
                    return;
                }
                if self.mode == Mode::Sculpt {
                    egui::CollapsingHeader::new("Brush")
                        .default_open(true)
                        .show(ui, |ui| self.sculpt_panel(ui));
                }
                if self.mode == Mode::Paint {
                    egui::CollapsingHeader::new("Paint")
                        .default_open(true)
                        .show(ui, |ui| self.paint_panel(ui));
                }
                if self.mode == Mode::Weight {
                    egui::CollapsingHeader::new("Weight Paint")
                        .default_open(true)
                        .show(ui, |ui| self.weight_panel(ui));
                    egui::CollapsingHeader::new("Vertex groups")
                        .id_salt("vgroups_weight")
                        .default_open(true)
                        .show(ui, |ui| self.groups_panel(ui, active));
                }
                if self.rig_mode() {
                    egui::CollapsingHeader::new("Bone")
                        .default_open(true)
                        .show(ui, |ui| self.bone_panel(ui));
                } else if self.mode == Mode::Edit {
                    egui::CollapsingHeader::new("Selection")
                        .default_open(true)
                        .show(ui, |ui| self.edit_panel(ui));
                }
                let kind = self.scene.get(active).map(|o| o.kind.clone());
                let is_arm = matches!(kind, Some(ObjectKind::Armature(_)));
                if is_arm {
                    egui::CollapsingHeader::new("Armature")
                        .default_open(!self.rig_mode())
                        .show(ui, |ui| self.armature_panel(ui, active));
                }
                if let Some(ObjectKind::Light(_)) = kind {
                    egui::CollapsingHeader::new("Light")
                        .default_open(true)
                        .show(ui, |ui| self.light_panel(ui, active));
                }
                if let Some(ObjectKind::Camera(_)) = kind {
                    egui::CollapsingHeader::new("Camera")
                        .default_open(true)
                        .show(ui, |ui| self.camera_panel(ui, active));
                }
                egui::CollapsingHeader::new("Transform")
                    .default_open(true)
                    .show(ui, |ui| self.transform_panel(ui, active));
                egui::CollapsingHeader::new("Relations")
                    .default_open(false)
                    .show(ui, |ui| self.relations_panel(ui, active));
                if kind == Some(ObjectKind::Mesh) {
                    egui::CollapsingHeader::new("Modifiers")
                        .default_open(true)
                        .show(ui, |ui| self.modifier_panel(ui, active));
                    egui::CollapsingHeader::new("Material")
                        .default_open(true)
                        .show(ui, |ui| self.material_panel(ui, active));
                    if self.mode != Mode::Weight {
                        egui::CollapsingHeader::new("Vertex groups")
                            .default_open(false)
                            .show(ui, |ui| self.groups_panel(ui, active));
                    }
                    egui::CollapsingHeader::new("Armature (skinning)")
                        .default_open(false)
                        .show(ui, |ui| self.bind_panel(ui, active));
                    egui::CollapsingHeader::new("Shape keys")
                        .default_open(false)
                        .show(ui, |ui| self.shapes_panel(ui, active));
                }
            });
    }

    fn outliner(&mut self, ui: &mut egui::Ui) {
        let mut select: Option<(u64, bool)> = None;
        let mut toggle_vis: Option<u64> = None;
        let mut start_rename: Option<u64> = None;
        let mut finish_rename = false;
        // Rows: (id, name, visible, depth). Children are listed under their parent.
        let mut groups: Vec<(String, Vec<(u64, String, bool, usize)>)> = Vec::new();
        let names = self.scene.collection_names();
        for coll in std::iter::once(String::new()).chain(names) {
            let mut rows = Vec::new();
            let in_coll: Vec<&Object> = self
                .scene
                .objects
                .iter()
                .filter(|o| o.collection == coll)
                .collect();
            let present: HashSet<u64> = in_coll.iter().map(|o| o.id).collect();
            fn walk(
                objs: &[&Object],
                present: &HashSet<u64>,
                parent: Option<u64>,
                depth: usize,
                rows: &mut Vec<(u64, String, bool, usize)>,
            ) {
                for o in objs {
                    let p = o.parent.filter(|p| present.contains(p));
                    if p == parent && depth < 16 {
                        rows.push((o.id, o.name.clone(), o.visible, depth));
                        walk(objs, present, Some(o.id), depth + 1, rows);
                    }
                }
            }
            walk(&in_coll, &present, None, 0, &mut rows);
            groups.push((coll, rows));
        }
        let mut coll_action: Option<(String, &'static str)> = None;
        for (coll, rows) in groups {
            if !coll.is_empty() {
                ui.horizontal(|ui| {
                    let all_visible = rows.iter().all(|r| r.2);
                    let eye = if all_visible { "👁" } else { "–" };
                    if ui
                        .add(egui::Button::new(eye).min_size(EVec2::new(30.0, 26.0)))
                        .on_hover_text("Show / hide the whole collection")
                        .clicked()
                    {
                        coll_action = Some((coll.clone(), "toggle"));
                    }
                    if let Some((old, buf)) = &mut self.coll_rename {
                        if *old == coll {
                            let r = ui.text_edit_singleline(buf);
                            if r.lost_focus() {
                                coll_action = Some((coll.clone(), "rename"));
                            }
                            r.request_focus();
                            return;
                        }
                    }
                    ui.label(egui::RichText::new(format!("📁 {coll}")).strong());
                    ui.menu_button("⋯", |ui| {
                        if ui.button("Select objects").clicked() {
                            coll_action = Some((coll.clone(), "select"));
                            ui.close();
                        }
                        if ui.button("Move selected here").clicked() {
                            coll_action = Some((coll.clone(), "move"));
                            ui.close();
                        }
                        if ui.button("Rename").clicked() {
                            self.coll_rename = Some((coll.clone(), coll.clone()));
                            ui.close();
                        }
                        if ui.button("Remove collection (keep objects)").clicked() {
                            coll_action = Some((coll.clone(), "remove"));
                            ui.close();
                        }
                    });
                });
                if rows.is_empty() {
                    ui.weak("    (empty)");
                }
            }
            let indent0 = if coll.is_empty() { 0.0 } else { 14.0 };
            for (id, name, visible, depth) in rows {
                ui.horizontal(|ui| {
                    ui.add_space(indent0 + depth as f32 * 14.0);
                    let eye = if visible { "👁" } else { "–" };
                    if ui
                        .add(egui::Button::new(eye).min_size(EVec2::new(30.0, 28.0)))
                        .on_hover_text("Show / hide")
                        .clicked()
                    {
                        toggle_vis = Some(id);
                    }
                    if let Some((rid, buf)) = &mut self.rename_buffer {
                        if *rid == id {
                            let r = ui.text_edit_singleline(buf);
                            if r.lost_focus() {
                                finish_rename = true;
                            }
                            r.request_focus();
                            return;
                        }
                    }
                    let selected = self.scene.selected.contains(&id);
                    let o = self.scene.get(id);
                    let icon = match o.map(|o| &o.kind) {
                        Some(ObjectKind::Light(_)) => "💡 ",
                        Some(ObjectKind::Camera(_)) => "🎥 ",
                        _ => "",
                    };
                    let keyed = if o.is_some_and(|o| !o.keys.is_empty()) {
                        "  ◆"
                    } else {
                        ""
                    };
                    let child = if depth > 0 { "↳ " } else { "" };
                    let mut text = egui::RichText::new(format!("{child}{icon}{name}{keyed}"));
                    if self.scene.active == Some(id) {
                        text = text.strong();
                    }
                    let r = ui.add(
                        egui::Button::selectable(selected, text)
                            .min_size(EVec2::new(ui.available_width() - 4.0, 28.0)),
                    );
                    if r.clicked() {
                        select =
                            Some((id, ui.input(|i| i.modifiers.shift) || self.settings.extend));
                    }
                    if r.double_clicked() || r.long_touched() {
                        start_rename = Some(id);
                    }
                });
            }
        }
        if let Some((coll, what)) = coll_action {
            match what {
                "toggle" => {
                    let show = !self
                        .scene
                        .objects
                        .iter()
                        .filter(|o| o.collection == coll)
                        .all(|o| o.visible);
                    self.object_edit(
                        if show {
                            "Collection shown"
                        } else {
                            "Collection hidden"
                        },
                        |s| {
                            for o in s.objects.iter_mut().filter(|o| o.collection == coll) {
                                o.visible = show;
                            }
                        },
                    );
                }
                "select" => {
                    self.scene.selected = self
                        .scene
                        .objects
                        .iter()
                        .filter(|o| o.collection == coll)
                        .map(|o| o.id)
                        .collect();
                    self.scene.active = self.scene.selected.iter().copied().next();
                }
                "move" => self.move_to_collection(coll),
                "rename" => {
                    if let Some((old, new)) = self.coll_rename.take() {
                        let new = new.trim().to_string();
                        if !new.is_empty()
                            && new != old
                            && !self.scene.collection_names().contains(&new)
                        {
                            self.object_edit("Collection renamed", |s| {
                                for c in &mut s.collections {
                                    if *c == old {
                                        *c = new.clone();
                                    }
                                }
                                for o in &mut s.objects {
                                    if o.collection == old {
                                        o.collection = new.clone();
                                    }
                                }
                            });
                        }
                    }
                }
                "remove" => self.object_edit("Collection removed", |s| {
                    s.collections.retain(|c| *c != coll);
                    for o in &mut s.objects {
                        if o.collection == coll {
                            o.collection.clear();
                        }
                    }
                }),
                _ => {}
            }
        }
        if ui.button("＋ New collection").clicked() {
            let n = self.new_collection_name();
            if self.scene.selected.is_empty() {
                self.object_edit("New collection", |s| s.collections.push(n));
            } else {
                self.move_to_collection(n);
            }
        }
        if let Some(id) = toggle_vis {
            self.object_edit("Toggled visibility", |s| {
                if let Some(o) = s.get_mut(id) {
                    o.visible = !o.visible;
                }
            });
        }
        if let Some((id, extend)) = select {
            if self.mode == Mode::Edit && Some(id) != self.scene.active {
                self.mode = Mode::Object;
            }
            if extend {
                if !self.scene.selected.insert(id) {
                    self.scene.selected.remove(&id);
                } else {
                    self.scene.active = Some(id);
                }
            } else {
                self.scene.select_only(id);
            }
            if self.settings.focus_selected && self.scene.selected.contains(&id) {
                self.focus_on(id);
            }
        }
        if let Some(id) = start_rename {
            let name = self
                .scene
                .get(id)
                .map(|o| o.name.clone())
                .unwrap_or_default();
            self.rename_buffer = Some((id, name));
        }
        if finish_rename {
            if let Some((id, name)) = self.rename_buffer.take() {
                let name = name.trim().to_string();
                if !name.is_empty() {
                    self.object_edit("Renamed", |s| {
                        if let Some(o) = s.get_mut(id) {
                            o.name = name;
                        }
                    });
                }
            }
        }
        ui.weak("Double-tap / long-press a name to rename.");
    }

    fn edit_panel(&mut self, ui: &mut egui::Ui) {
        let Some(o) = self.scene.active_object() else {
            return;
        };
        let m = o.transform.matrix();
        let nsel = self.edit_sel.len();
        let nfaces = o.mesh.selected_faces(&self.edit_sel).len();
        ui.label(format!("{nsel} vertices, {nfaces} faces selected"));
        if nsel == 0 {
            return;
        }
        let median: Vec3 = self
            .edit_sel
            .iter()
            .map(|&i| m.transform_point3(o.mesh.positions[i as usize]))
            .sum::<Vec3>()
            / nsel as f32;
        let mut edited = median;
        ui.label("Median (global)");
        let mut changed = false;
        let mut done = false;
        for k in 0..3 {
            ui.horizontal(|ui| {
                ui.colored_label(AXIS_COLORS[k], AXIS_NAMES[k]);
                let r = ui.add(
                    egui::DragValue::new(&mut edited[k])
                        .speed(0.01)
                        .max_decimals(4),
                );
                changed |= r.changed();
                done |= r.drag_stopped() || r.lost_focus();
                if r.drag_started() || r.gained_focus() {
                    self.push_undo();
                }
            });
        }
        if changed {
            let delta = edited - median;
            let inv = m.inverse();
            let sel = self.edit_sel.clone();
            if let Some(o) = self.scene.active_object_mut() {
                for i in sel {
                    let w = m.transform_point3(o.mesh.positions[i as usize]) + delta;
                    o.mesh.positions[i as usize] = inv.transform_point3(w);
                }
            }
        }
        let _ = done;
    }

    fn transform_panel(&mut self, ui: &mut egui::Ui, id: u64) {
        let Some(o) = self.scene.get(id) else { return };
        let mut t = o.transform.clone();
        let mut name = o.name.clone();
        let mut euler = t.euler_degrees();
        let mut changed = false;
        let mut started = false;
        ui.horizontal(|ui| {
            ui.label("Name");
            let r = ui.text_edit_singleline(&mut name);
            started |= r.gained_focus();
            changed |= r.changed();
        });
        let rows: [(&str, &mut Vec3, f32); 3] = [
            ("Location", &mut t.location, 0.01),
            ("Rotation°", &mut euler, 0.5),
            ("Scale", &mut t.scale, 0.01),
        ];
        let mut rot_changed = false;
        for (ri, (label, v, speed)) in rows.into_iter().enumerate() {
            ui.label(label);
            ui.horizontal(|ui| {
                for k in 0..3 {
                    let r = ui.add(
                        egui::DragValue::new(&mut v[k])
                            .speed(speed)
                            .max_decimals(3)
                            .prefix(format!("{} ", AXIS_NAMES[k])),
                    );
                    started |= r.drag_started() || r.gained_focus();
                    if r.changed() {
                        changed = true;
                        if ri == 1 {
                            rot_changed = true;
                        }
                    }
                }
            });
        }
        if let Some((a, b)) = o.mesh.bounds() {
            let size = b - a;
            let mut d = size * t.scale.abs();
            ui.label("Dimensions (m)");
            ui.horizontal(|ui| {
                for k in 0..3 {
                    let r = ui.add_enabled(
                        size[k] > 1e-6,
                        egui::DragValue::new(&mut d[k])
                            .speed(0.01)
                            .max_decimals(3)
                            .range(0.001..=f32::MAX)
                            .prefix(format!("{} ", AXIS_NAMES[k])),
                    );
                    started |= r.drag_started() || r.gained_focus();
                    if r.changed() && size[k] > 1e-6 {
                        let sign = if t.scale[k] < 0.0 { -1.0 } else { 1.0 };
                        t.scale[k] = sign * d[k] / size[k];
                        changed = true;
                    }
                }
            });
        }
        if started {
            self.push_undo();
        }
        if changed {
            if rot_changed {
                t.set_euler_degrees(euler);
            }
            if let Some(o) = self.scene.get_mut(id) {
                o.transform = t;
                if !name.is_empty() {
                    o.name = name;
                }
            }
        }
    }

    /// The list of stack modifiers with their settings, order buttons, Apply and Remove.
    fn modifier_stack_ui(&mut self, ui: &mut egui::Ui, id: u64) {
        use crate::modifiers::{DeformMode, Modifier, Slot};
        let Some(o) = self.scene.get(id) else { return };
        let mut stack = o.modifiers.stack.clone();
        let mut begin = false; // a change that should get its own undo step
        let mut changed = false;
        let mut action: Option<(usize, &str)> = None;
        let n = stack.len();
        for (i, slot) in stack.iter_mut().enumerate() {
            ui.push_id(("modifier", i), |ui| {
                egui::Frame::new()
                    .fill(Color32::from_rgb(36, 37, 42))
                    .corner_radius(8)
                    .inner_margin(egui::Margin::same(6))
                    .show(ui, |ui| {
                        ui.horizontal(|ui| {
                            begin |= ui.checkbox(&mut slot.on, "").changed();
                            ui.strong(slot.m.name());
                            ui.with_layout(
                                egui::Layout::right_to_left(egui::Align::Center),
                                |ui| {
                                    if ui.small_button("✕").on_hover_text("Remove").clicked() {
                                        action = Some((i, "remove"));
                                    }
                                    if ui
                                        .add_enabled(i + 1 < n, egui::Button::new("⬇").small())
                                        .clicked()
                                    {
                                        action = Some((i, "down"));
                                    }
                                    if ui
                                        .add_enabled(i > 0, egui::Button::new("⬆").small())
                                        .clicked()
                                    {
                                        action = Some((i, "up"));
                                    }
                                    if ui
                                        .small_button("Apply")
                                        .on_hover_text("Make the result the real mesh")
                                        .clicked()
                                    {
                                        action = Some((i, "apply"));
                                    }
                                },
                            );
                        });
                        let mut track = |r: egui::Response| {
                            if r.drag_started() || (r.changed() && !r.dragged()) {
                                begin = true;
                            }
                            changed |= r.changed();
                        };
                        let num = |ui: &mut egui::Ui,
                                   v: &mut f32,
                                   range: std::ops::RangeInclusive<f32>,
                                   name: &str| {
                            ui.add(egui::Slider::new(v, range).text(name))
                        };
                        match &mut slot.m {
                            Modifier::Mirror { axes, merge } => {
                                ui.horizontal(|ui| {
                                    for (k, name) in AXIS_NAMES.iter().enumerate() {
                                        track(ui.toggle_value(&mut axes[k], *name));
                                    }
                                });
                                track(num(ui, merge, 0.0..=0.1, "Merge"));
                            }
                            Modifier::Array {
                                count,
                                offset,
                                relative,
                                merge,
                            } => {
                                track(ui.add(egui::Slider::new(count, 1..=50).text("Count")));
                                ui.horizontal(|ui| {
                                    for (k, axis) in AXIS_NAMES.iter().enumerate() {
                                        track(
                                            ui.add(
                                                egui::DragValue::new(&mut offset[k])
                                                    .speed(0.02)
                                                    .prefix(format!("{axis} ")),
                                            ),
                                        );
                                    }
                                });
                                ui.horizontal(|ui| {
                                    track(ui.checkbox(relative, "In object sizes"));
                                    track(ui.checkbox(merge, "Merge"));
                                });
                            }
                            Modifier::Bevel { width, angle } => {
                                track(num(ui, width, 0.001..=1.0, "Width"));
                                track(num(ui, angle, 1.0..=180.0, "Angle°"));
                            }
                            Modifier::Solidify { thickness } => {
                                track(num(ui, thickness, -1.0..=1.0, "Thickness"));
                            }
                            Modifier::Smooth { factor, repeat } => {
                                track(num(ui, factor, 0.0..=1.0, "Factor"));
                                track(ui.add(egui::Slider::new(repeat, 1..=30).text("Repeat")));
                            }
                            Modifier::Displace {
                                strength,
                                size,
                                seed,
                            } => {
                                track(num(ui, strength, -2.0..=2.0, "Strength"));
                                track(num(ui, size, 0.02..=5.0, "Size"));
                                track(ui.add(egui::Slider::new(seed, 0..=100).text("Seed")));
                            }
                            Modifier::Screw {
                                angle,
                                steps,
                                height,
                            } => {
                                track(num(ui, angle, -720.0..=720.0, "Angle°"));
                                track(ui.add(egui::Slider::new(steps, 3..=128).text("Steps")));
                                track(num(ui, height, -10.0..=10.0, "Rise"));
                                ui.weak("Turns the open edges around Z.");
                            }
                            Modifier::SimpleDeform { mode, amount, axis } => {
                                ui.horizontal(|ui| {
                                    for (md, name) in [
                                        (DeformMode::Twist, "Twist"),
                                        (DeformMode::Bend, "Bend"),
                                        (DeformMode::Taper, "Taper"),
                                        (DeformMode::Stretch, "Stretch"),
                                    ] {
                                        track(ui.selectable_value(mode, md, name));
                                    }
                                });
                                let range = match mode {
                                    DeformMode::Twist | DeformMode::Bend => -720.0..=720.0,
                                    _ => -100.0..=300.0,
                                };
                                track(num(ui, amount, range, "Amount"));
                                ui.horizontal(|ui| {
                                    ui.label("Axis");
                                    for (k, name) in AXIS_NAMES.iter().enumerate() {
                                        track(ui.selectable_value(axis, k, *name));
                                    }
                                });
                            }
                            Modifier::Cast { factor } => {
                                track(num(ui, factor, -1.0..=1.0, "Factor"));
                            }
                            Modifier::Decimate { ratio } => {
                                track(num(ui, ratio, 0.01..=1.0, "Keep"));
                            }
                            Modifier::Weld { distance } => {
                                track(num(ui, distance, 0.0..=1.0, "Distance"));
                            }
                            Modifier::Triangulate => {}
                            Modifier::Wireframe { thickness } => {
                                track(num(ui, thickness, 0.001..=0.5, "Thickness"));
                            }
                        }
                    });
            });
            ui.add_space(4.0);
        }
        let mut add = None;
        ui.menu_button("＋ Add modifier", |ui| {
            for name in Modifier::MENU {
                if ui.button(name).clicked() {
                    add = Modifier::new(name);
                    ui.close();
                }
            }
        });
        if let Some(m) = add {
            stack.push(Slot { on: true, m });
            begin = true;
            changed = true;
        }
        if let Some((i, what)) = action {
            self.push_undo();
            let Some(o) = self.scene.get_mut(id) else {
                return;
            };
            match what {
                "remove" => {
                    stack.remove(i);
                }
                "up" => stack.swap(i, i - 1),
                "down" => stack.swap(i, i + 1),
                _ => {
                    // Apply: everything before it in the stack (and Mirror) goes into the mesh too,
                    // so the result looks exactly as before.
                    let mut base = o.clone();
                    base.modifiers.subdivision = 0;
                    base.modifiers.stack = stack[..=i].to_vec();
                    o.mesh = base.evaluated_mesh();
                    o.modifiers.mirror_x = false;
                    stack.drain(..=i);
                    self.status = "Applied".into();
                }
            }
            o.modifiers.stack = stack;
            return;
        }
        if changed || begin {
            if begin {
                self.push_undo();
            }
            if let Some(o) = self.scene.get_mut(id) {
                o.modifiers.stack = stack;
            }
        }
    }

    fn modifier_panel(&mut self, ui: &mut egui::Ui, id: u64) {
        let Some(o) = self.scene.get(id) else { return };
        let mut m = o.modifiers.clone();
        let mut smooth = o.smooth;
        let before = (m.mirror_x, m.subdivision, smooth);
        ui.checkbox(&mut m.mirror_x, "Mirror (X axis)");
        ui.horizontal(|ui| {
            ui.label("Subdivision");
            for lvl in 0..=3u32 {
                ui.selectable_value(&mut m.subdivision, lvl, lvl.to_string());
            }
        });
        ui.horizontal(|ui| {
            ui.label("Shading");
            ui.selectable_value(&mut smooth, false, "Flat");
            ui.selectable_value(&mut smooth, true, "Smooth");
        });
        if (m.mirror_x, m.subdivision, smooth) != before {
            self.push_undo();
            if let Some(o) = self.scene.get_mut(id) {
                o.modifiers.mirror_x = m.mirror_x;
                o.modifiers.subdivision = m.subdivision;
                o.smooth = smooth;
            }
        }
        self.modifier_stack_ui(ui, id);
        if let Some(c) = self.cache.get(&id) {
            ui.weak(format!(
                "Result: {} verts, {} faces",
                c.evaluated.positions.len(),
                c.evaluated.faces.len()
            ));
        }
    }

    fn material_panel(&mut self, ui: &mut egui::Ui, id: u64) {
        let Some(o) = self.scene.get(id) else { return };
        let mut mat = o.material.clone();
        let mut started = false;
        let mut changed = false;
        ui.horizontal(|ui| {
            ui.label("Base color");
            let r = ui.color_edit_button_rgb(&mut mat.color);
            started |= r.clicked();
            changed |= r.changed();
        });
        ui.horizontal(|ui| {
            for (name, c) in [
                ("Clay", [0.8, 0.8, 0.8]),
                ("Red", [0.85, 0.2, 0.2]),
                ("Blue", [0.2, 0.45, 0.9]),
                ("Green", [0.3, 0.75, 0.35]),
                ("Gold", [0.95, 0.75, 0.3]),
                ("Black", [0.12, 0.12, 0.12]),
            ] {
                let swatch = Color32::from_rgb(
                    (c[0] * 255.0) as u8,
                    (c[1] * 255.0) as u8,
                    (c[2] * 255.0) as u8,
                );
                let b = egui::Button::new("")
                    .fill(swatch)
                    .min_size(EVec2::new(26.0, 26.0));
                if ui.add(b).on_hover_text(name).clicked() {
                    started = true;
                    changed = true;
                    mat.color = c;
                }
            }
        });
        let r = ui.add(egui::Slider::new(&mut mat.roughness, 0.0..=1.0).text("Roughness"));
        started |= r.drag_started();
        changed |= r.changed();
        let r = ui.add(egui::Slider::new(&mut mat.metallic, 0.0..=1.0).text("Metallic"));
        started |= r.drag_started();
        changed |= r.changed();
        if started {
            self.push_undo();
        }
        if changed {
            if let Some(o) = self.scene.get_mut(id) {
                o.material = mat;
            }
        }
        ui.separator();
        self.texture_section(ui, id);
    }

    fn last_op_panel(&mut self, ctx: &egui::Context, viewport: Rect) {
        let Some(last) = &self.last_op else { return };
        let mut kind = last.kind.clone();
        let mut changed = false;
        let mut close = false;
        let title = match &kind {
            OpKind::Add(p) => format!("Adjust: {}", p.kind.name()),
            other => format!("Adjust: {}", other.label()),
        };
        egui::Window::new(title)
            .anchor(
                Align2::LEFT_BOTTOM,
                EVec2::new(
                    if self.toolbar_rect.is_positive() {
                        self.toolbar_rect.right() + 10.0
                    } else {
                        viewport.left() + 8.0
                    },
                    -40.0,
                ),
            )
            .collapsible(true)
            .resizable(false)
            .default_width(240.0)
            .show(ctx, |ui| {
                let slider = |ui: &mut egui::Ui,
                              v: &mut f32,
                              range: std::ops::RangeInclusive<f32>,
                              label: &str| {
                    ui.add(
                        egui::Slider::new(v, range)
                            .text(label)
                            .clamping(egui::SliderClamping::Never),
                    )
                    .changed()
                };
                match &mut kind {
                    OpKind::Add(p) if p.kind.is_architecture() => {
                        let m = |ui: &mut egui::Ui, v: &mut f32, max: f32, label: &str| {
                            ui.add(
                                egui::Slider::new(v, 0.01..=max)
                                    .text(label)
                                    .suffix(" m")
                                    .clamping(egui::SliderClamping::Never),
                            )
                            .changed()
                        };
                        match p.kind {
                            Primitive::Wall
                            | Primitive::WindowWall
                            | Primitive::DoorWall
                            | Primitive::ArchWall => {
                                changed |= m(ui, &mut p.size, 20.0, "Length");
                                changed |= m(ui, &mut p.depth, 10.0, "Height");
                                changed |= m(ui, &mut p.minor, 1.0, "Thickness");
                                if p.kind != Primitive::Wall {
                                    let (w, h) = if p.kind == Primitive::ArchWall {
                                        ("Arch span", "Arch spring")
                                    } else {
                                        ("Opening width", "Opening height")
                                    };
                                    changed |= m(ui, &mut p.open_w, 10.0, w);
                                    changed |= m(ui, &mut p.open_h, 10.0, h);
                                }
                                if p.kind == Primitive::ArchWall {
                                    changed |= ui
                                        .add(
                                            egui::Slider::new(&mut p.segments, 2..=64)
                                                .text("Curve"),
                                        )
                                        .changed();
                                }
                            }
                            Primitive::Floor => {
                                changed |= m(ui, &mut p.size, 50.0, "Length X");
                                changed |= m(ui, &mut p.depth, 50.0, "Width Y");
                                changed |= m(ui, &mut p.minor, 1.0, "Thickness");
                            }
                            Primitive::Stairs => {
                                changed |= ui
                                    .add(egui::Slider::new(&mut p.segments, 1..=60).text("Steps"))
                                    .changed();
                                changed |= m(ui, &mut p.size, 20.0, "Run");
                                changed |= m(ui, &mut p.depth, 10.0, "Height");
                                changed |= m(ui, &mut p.minor, 5.0, "Width");
                                let n = p.segments.max(1) as f32;
                                ui.small(format!(
                                    "Step: {:.0} cm high, {:.0} cm deep",
                                    p.depth / n * 100.0,
                                    p.size / n * 100.0
                                ));
                            }
                            Primitive::Column => {
                                changed |= m(ui, &mut p.size, 3.0, "Diameter");
                                changed |= m(ui, &mut p.depth, 20.0, "Height");
                                changed |= ui
                                    .add(egui::Slider::new(&mut p.segments, 3..=64).text("Sides"))
                                    .changed();
                            }
                            Primitive::Roof => {
                                changed |= m(ui, &mut p.size, 30.0, "Span");
                                changed |= m(ui, &mut p.depth, 30.0, "Length");
                                changed |= m(ui, &mut p.minor, 10.0, "Rise");
                            }
                            _ => {}
                        }
                        ui.label("Location");
                        ui.horizontal(|ui| {
                            for k in 0..3 {
                                changed |= ui
                                    .add(
                                        egui::DragValue::new(&mut p.location[k])
                                            .speed(0.05)
                                            .prefix(format!("{} ", AXIS_NAMES[k])),
                                    )
                                    .changed();
                            }
                        });
                    }
                    OpKind::Add(p) => {
                        changed |= slider(ui, &mut p.size, 0.01..=10.0, "Size");
                        match p.kind {
                            Primitive::Cube => {}
                            Primitive::Plane => {
                                changed |= ui
                                    .add(
                                        egui::Slider::new(&mut p.segments, 1..=32)
                                            .text("Subdivisions"),
                                    )
                                    .changed();
                            }
                            Primitive::IcoSphere => {
                                changed |= ui
                                    .add(
                                        egui::Slider::new(&mut p.segments, 0..=5)
                                            .text("Subdivisions"),
                                    )
                                    .changed();
                            }
                            Primitive::SculptBall => {
                                changed |= ui
                                    .add(egui::Slider::new(&mut p.segments, 2..=7).text("Detail"))
                                    .changed();
                            }
                            Primitive::UvSphere | Primitive::Torus | Primitive::Capsule => {
                                changed |= ui
                                    .add(
                                        egui::Slider::new(&mut p.segments, 3..=128)
                                            .text("Segments"),
                                    )
                                    .changed();
                                changed |= ui
                                    .add(egui::Slider::new(&mut p.rings, 2..=64).text("Rings"))
                                    .changed();
                            }
                            Primitive::Cylinder | Primitive::Cone => {
                                changed |= ui
                                    .add(
                                        egui::Slider::new(&mut p.segments, 3..=128)
                                            .text("Vertices"),
                                    )
                                    .changed();
                            }
                            _ => {}
                        }
                        if matches!(
                            p.kind,
                            Primitive::Cylinder | Primitive::Cone | Primitive::Capsule
                        ) {
                            changed |= slider(ui, &mut p.depth, 0.0..=10.0, "Depth");
                        }
                        if p.kind == Primitive::Torus {
                            changed |= slider(ui, &mut p.minor, 0.01..=2.0, "Minor radius");
                        }
                        ui.label("Location");
                        ui.horizontal(|ui| {
                            for k in 0..3 {
                                changed |= ui
                                    .add(
                                        egui::DragValue::new(&mut p.location[k])
                                            .speed(0.05)
                                            .prefix(format!("{} ", AXIS_NAMES[k])),
                                    )
                                    .changed();
                            }
                        });
                    }
                    OpKind::Extrude { distance } => {
                        changed |= slider(ui, distance, -5.0..=5.0, "Distance")
                    }
                    OpKind::Inset { thickness, depth } => {
                        changed |= slider(ui, thickness, 0.0..=1.0, "Thickness");
                        changed |= slider(ui, depth, -2.0..=2.0, "Depth");
                    }
                    OpKind::Subdivide { cuts } => {
                        changed |= ui
                            .add(egui::Slider::new(cuts, 1..=4).text("Levels"))
                            .changed();
                    }
                    OpKind::Smooth { factor, iterations } => {
                        changed |= slider(ui, factor, 0.0..=1.0, "Factor");
                        changed |= ui
                            .add(egui::Slider::new(iterations, 1..=20).text("Repeat"))
                            .changed();
                    }
                    OpKind::MergeByDistance { distance } => {
                        changed |= slider(ui, distance, 0.0..=1.0, "Distance")
                    }
                    OpKind::Solidify { thickness } => {
                        changed |= slider(ui, thickness, -1.0..=1.0, "Thickness")
                    }
                    OpKind::Array { count, offset } => {
                        changed |= ui
                            .add(egui::Slider::new(count, 1..=50).text("Count"))
                            .changed();
                        ui.label("Offset");
                        ui.horizontal(|ui| {
                            for k in 0..3 {
                                changed |= ui
                                    .add(
                                        egui::DragValue::new(&mut offset[k])
                                            .speed(0.05)
                                            .prefix(format!("{} ", AXIS_NAMES[k])),
                                    )
                                    .changed();
                            }
                        });
                    }
                    OpKind::Spin { steps, angle } => {
                        changed |= ui
                            .add(egui::Slider::new(steps, 1..=128).text("Steps"))
                            .changed();
                        changed |= slider(ui, angle, -360.0..=360.0, "Angle°");
                    }
                    OpKind::Bevel { width } => changed |= slider(ui, width, 0.001..=2.0, "Width"),
                    OpKind::LoopCut { cuts, factor, .. } => {
                        changed |= ui
                            .add(egui::Slider::new(cuts, 1..=32).text("Cuts"))
                            .changed();
                        if *cuts == 1 {
                            changed |= slider(ui, factor, 0.02..=0.98, "Slide");
                        }
                    }
                    OpKind::Bisect {
                        axis,
                        offset,
                        clear,
                        ..
                    } => {
                        ui.horizontal(|ui| {
                            ui.label("Plane");
                            for (k, name) in ["X", "Y", "Z"].into_iter().enumerate() {
                                changed |= ui.selectable_value(axis, k, name).changed();
                            }
                        });
                        changed |= slider(ui, offset, -5.0..=5.0, "Offset");
                        ui.horizontal(|ui| {
                            ui.label("Remove");
                            changed |= ui.selectable_value(clear, 0, "None").changed();
                            changed |= ui.selectable_value(clear, -1, "Back").changed();
                            changed |= ui.selectable_value(clear, 1, "Front").changed();
                        });
                    }
                    OpKind::Boolean { op } => {
                        ui.horizontal(|ui| {
                            for o in [BoolOp::Union, BoolOp::Difference, BoolOp::Intersect] {
                                changed |= ui.selectable_value(op, o, o.label()).changed();
                            }
                        });
                    }
                }
                if ui.small_button("Done").clicked() {
                    close = true;
                }
            });
        if changed {
            if let Some(last) = &mut self.last_op {
                last.kind = kind;
            }
            self.rerun_last_op();
        }
        if close {
            self.last_op = None;
        }
    }

    fn help_windows(&mut self, ctx: &egui::Context) {
        egui::Window::new("Controls").open(&mut self.show_help).default_width(420.0).show(ctx, |ui| {
            ui.heading("Touch (iPad)");
            ui.label("• One finger on empty space: orbit the view");
            ui.label("• Two fingers: pan; pinch: zoom");
            ui.label("• Tap: select (the camera turns to it; switch off in View). Turn on “＋ Multi-select” to add to the selection");
            ui.label("• Move / Rotate / Scale tools: drag the colored gizmo handles (center = free)");
            ui.label("• Navigation buttons (top-right): drag ✋ to pan, 🔍 to zoom; tap axis balls to look along an axis");
            ui.label("• After Extrude, Inset, Add etc. tweak values in the “Adjust” panel (bottom-left)");
            ui.separator();
            ui.heading("Modeling tools (Edit Mode)");
            ui.label("• Bevel: select edges (or a face) and tap Bevel; set the width in “Adjust”");
            ui.label("• Loop cut: select two neighbouring vertices; the cut runs across that edge all the way round");
            ui.label("• Knife: pick Knife and draw a line over the model; it cuts everything under the line");
            ui.label("• Soft: with “Soft” on, moving vertices also pulls the ones within the radius r");
            ui.label("• Mesh → Bisect cuts with a flat plane (X/Y/Z, can remove one half) · Bridge joins two holes");
            ui.label("• Select → Edge loop / Edge ring selects a whole loop from one selected edge");
            ui.separator();
            ui.heading("Lights, camera, render");
            ui.label("• Add ▸ Light: Point, Sun, Spot or Area (soft). Color and power are in the Properties panel");
            ui.label("• Add ▸ Camera puts a camera where you are looking from; 0 looks through it");
            ui.label("• Render ▸ Render image (F12) traces light with shadows, reflections and bounced light");
            ui.label("• In the Render window: size, samples, world light, exposure, then Save PNG");
            ui.separator();
            ui.heading("Animation");
            ui.label("• Pick a frame in the timeline, place the object, then tap ◆ Key (I). Repeat at another frame");
            ui.label("• ▶ plays (Space). ← → step frames, ↑ ↓ jump between keys. ● Auto keys every move");
            ui.label("• ⋯ in the timeline: Smooth, Linear or Constant motion between keys");
            ui.label("• Render ▸ Render animation saves every frame; File ▸ Export glTF keeps the motion");
            ui.separator();
            ui.heading("Parents and collections");
            ui.label("• Select the children, then the parent last, and press Ctrl+P (Object ▸ Parent)");
            ui.label("• Children move with their parent; Alt+P lets go again");
            ui.label("• Collections are folders in the Outliner: hide, select or rename a whole group with ⋯");
            ui.label("• Object → Boolean: select the cutter, then the main object, and pick Difference, Union or Intersect");
            ui.separator();
            ui.heading("Sculpt Mode (Apple Pencil)");
            ui.label("• Add → Sculpt Ball gives a smooth, even base; or Subdivide any mesh for detail");
            ui.label("• The pencil sculpts, pressure sets the strength. Fingers only navigate, a resting palm is ignored");
            ui.label("• One finger: orbit · two fingers: pan, pinch to zoom, twist to rotate");
            ui.label("• Two-finger tap: undo · three-finger tap: redo");
            ui.label("• Hold “≈ Smooth” or “± Invert” (left) with a finger while sculpting, or tap to latch");
            ui.label("• Size and strength sliders sit on the left edge of the view");
            ui.label("• Mask brush: paint areas dark to protect them from the other brushes (Sculpt → Clear / Invert mask)");
            ui.label("• Snake Hook brush: pull horns, tentacles and spikes out of the surface");
            ui.separator();
            ui.heading("UVs, textures and Texture Paint");
            ui.label("• Material → Texture: make a pattern (UV grid, checker, bricks, wood …) or open a PNG/JPEG");
            ui.label("• Edit Mode → UV: Unwrap (U), Smart UV project, cube/cylinder/sphere or view projection");
            ui.label("• Mark seam on selected edges (red) to choose where Unwrap cuts the surface");
            ui.label("• UV editor: drag moves the UVs of the selected faces; pinch to zoom, two fingers to pan");
            ui.label("• Paint mode: the pencil paints on the model, across seams; fingers navigate");
            ui.label("• Hold “Soften” to blur or “2nd color” for the second color; Sample picks up a color");
            ui.label("• In Paint mode the UV editor paints straight onto the image; Paint → Save texture as PNG");
            ui.separator();
            ui.heading("Rigging, posing and shape keys");
            ui.label("• Add → Armature → Human skeleton (or Single bone); Edit Mode places the bones");
            ui.label("• Bones in Edit Mode: drag a tip or a body · E extrude · Shift+A add · Shift+D copy");
            ui.label("  Ctrl+P parent · Alt+P unparent · Armature → Symmetrize copies .L to .R");
            ui.label("• Bind: select the mesh, then the armature (Multi) → Object → Parent → automatic weights");
            ui.label("• Pose Mode (Ctrl+Tab): drag a bone to bend it; Auto IK also bends the bones above it");
            ui.label("  I key the pose · Alt+G/R/S reset · Ctrl+C / Ctrl+V copy and paste · Ctrl+Shift+V flipped");
            ui.label("• Weight Paint: pick a group (bone), paint red = follows fully, blue = not at all");
            ui.label("  Hold “Blur” to smooth, “Erase” to paint 0; Sample picks a weight up");
            ui.label("• Shape keys (properties of the mesh): add one, enter Edit or Sculpt and shape it, then slide 0–1");
            ui.separator();
            ui.heading("2D drawing and animation (2D at the top left)");
            ui.label("• The Apple Pencil draws with pressure; a finger draws until you have used the pencil");
            ui.label("• Two fingers: move and zoom · two-finger tap: undo · three-finger tap: redo");
            ui.label("• Fill: tap inside closed lines (“Close gaps” bridges small openings); tap a fill to recolor it");
            ui.label("• Timeline: tap a frame, “Key” copies the drawing to a new keyframe, drag ◆ to move keyframes");
            ui.label("• “Inbetween” makes the frames between two keyframes; Onion shows the keyframes around");
            ui.label("• Keys: D draw · E erase · F fill · L line · B select · G move · R rotate · S scale");
            ui.label("  Space play · ←/→ frame · ↑/↓ keyframe · I keyframe · X delete · Ctrl+D duplicate");
            ui.separator();
            ui.heading("Keyboard / mouse");
            ui.label("Left-drag empty space: orbit · Right/middle-drag: pan · Wheel: zoom");
            ui.label("Tab: Object/Edit mode · 1/2/3: vertex/edge/face");
            ui.label("W select · B box · G move · R rotate · S scale (hold Ctrl to snap, Shift for precision)");
            ui.label("A select all · Alt+A none · X/Delete delete · Shift+D duplicate");
            ui.label("E extrude · I inset · M merge · L select linked · F frame selected · H x-ray");
            ui.label("Ctrl+B bevel · Ctrl+R loop cut · K knife · O soft (proportional) editing");
            ui.label("F12 render image · 0 look through the camera");
            ui.label("I key · Alt+I delete key · Space play · ←/→ frame · Ctrl+P parent · Alt+P clear parent");
            ui.label("Shift+H show only selected · Alt+H show all · File → Save picture (PNG)");
            ui.label("Ctrl+Z undo · Ctrl+Shift+Z redo · Ctrl+S save project · Esc cancel drag");
            ui.label("Sculpt: X draw · C clay · Shift+C crease · I inflate · S smooth · T flatten · P pinch · G grab · K snake hook · M mask");
            ui.label("Sculpt: [ / ] brush size · hold Shift to smooth, Ctrl to invert · drag off the model to orbit");
            ui.label("Edit: U unwrap · Paint: D draw · S soften · E sample · X swap colors · [ / ] size");
        });
        egui::Window::new("About Polyforge").open(&mut self.show_about).show(ctx, |ui| {
            ui.label("Polyforge is a free, open-source 3D modeling app written in Rust.");
            ui.label("It runs in Safari on iPad (add it to your Home Screen) and on desktop.");
            ui.label("Your work is autosaved in the browser. Use File → Save project to keep a copy.");
        });
    }

    // ------------------------------------------------------------------
    // Viewport

    fn viewport(&mut self, ui: &mut egui::Ui) {
        let rect = ui.max_rect();
        self.viewport_rect = rect;
        let response = ui.allocate_rect(rect, Sense::click_and_drag());
        let ctx = ui.ctx().clone();
        let view = self
            .camera
            .view_info(to_vec2(rect.min), Vec2::new(rect.width(), rect.height()));

        // Navigation widgets are laid out first so they can claim their input.
        let nav_used = self.nav_widgets(ui, rect, &view);

        if self.mode == Mode::Sculpt && self.sync_sculpt() {
            self.sculpt_viewport(ui, rect, &response, &view, nav_used);
            return;
        }
        if self.mode == Mode::Paint {
            if self.sync_paint() {
                self.sculpt_viewport(ui, rect, &response, &view, nav_used);
                return;
            }
            self.set_mode(Mode::Object);
        }
        if self.mode == Mode::Weight {
            if self.sync_weight() {
                self.sculpt_viewport(ui, rect, &response, &view, nav_used);
                return;
            }
            self.set_mode(Mode::Object);
        }

        let (shift, ctrl, fine) =
            ctx.input(|i| (i.modifiers.shift, i.modifiers.command, i.modifiers.shift));
        let multi = ctx.multi_touch();
        // Moving the camera yourself stops a camera animation.
        if (response.dragged() && !matches!(self.drag, Some(Drag::Transform(_))))
            || multi.is_some()
            || (response.hovered() && ctx.input(|i| i.smooth_scroll_delta.y != 0.0))
        {
            self.camera_anim = None;
        }
        let was_transform = matches!(self.drag, Some(Drag::Transform(_) | Drag::Bone(_)));
        let tap = self.track_press(&ctx, &response, nav_used);

        // --- Multi-touch: pan & pinch-zoom (cancels single-finger actions)
        if let Some(mt) = multi.filter(|m| m.num_touches >= 2) {
            if matches!(self.drag, Some(Drag::Transform(_) | Drag::Bone(_))) {
                self.cancel_transform();
            }
            if matches!(self.drag, Some(Drag::Box(_)))
                || self.drag.is_none()
                || matches!(self.drag, Some(Drag::Orbit))
            {
                self.drag = Some(Drag::Gesture);
            }
            self.camera.pan(
                Vec2::new(mt.translation_delta.x, mt.translation_delta.y),
                rect.height(),
            );
            if (mt.zoom_delta - 1.0).abs() > 1e-4 {
                self.camera.zoom(mt.zoom_delta);
            }
            if mt.rotation_delta.abs() > 1e-4 {
                self.camera.yaw += mt.rotation_delta;
            }
        } else if response.hovered() && !nav_used {
            // Mouse wheel / trackpad.
            let (scroll, zoom) = ctx.input(|i| (i.smooth_scroll_delta, i.zoom_delta()));
            if scroll.y.abs() > 0.0 {
                self.camera.zoom((scroll.y * 0.003).exp());
            }
            if (zoom - 1.0).abs() > 1e-4 {
                self.camera.zoom(zoom);
            }
        }

        let pointer = response
            .interact_pointer_pos()
            .or(response.hover_pos())
            .map(to_vec2);

        if response.drag_started() && !nav_used && self.drag.is_none() {
            let start = ctx
                .input(|i| i.pointer.press_origin())
                .map(to_vec2)
                .or(pointer)
                .unwrap_or_default();
            let secondary = response.dragged_by(egui::PointerButton::Secondary);
            let middle = response.dragged_by(egui::PointerButton::Middle);
            self.drag = Some(if secondary || (middle && shift) {
                Drag::Pan
            } else if middle {
                Drag::Orbit
            } else if let Some(h) = self.hit_gizmo(&view, start) {
                if self.begin_transform(h, start) {
                    self.drag.take().unwrap()
                } else {
                    Drag::Orbit
                }
            } else if self.rig_mode() && self.tool != Tool::Box && self.rig_drag_begin(&view, start)
            {
                self.drag.take().unwrap()
            } else if self.tool == Tool::Knife && self.mode == Mode::Edit {
                Drag::Knife(to_pos(start))
            } else if self.tool == Tool::Box {
                Drag::Box(to_pos(start))
            } else {
                Drag::Orbit
            });
        }

        if response.dragged() && !nav_used {
            let delta = {
                let d = response.drag_delta();
                Vec2::new(d.x, d.y)
            };
            match &self.drag {
                Some(Drag::Orbit) => {
                    self.camera.orbit(delta);
                    // Remember how fast the view turns, for the glide after letting go.
                    let dt = ctx.input(|i| i.stable_dt).clamp(1.0 / 240.0, 0.1);
                    if delta.length_squared() > 0.0 {
                        self.orbit_velocity = self.orbit_velocity.lerp(delta / dt, 0.5);
                        self.orbit_moved_at = (self.frame_time, ctx.cumulative_frame_nr());
                    }
                }
                Some(Drag::Pan) => self.camera.pan(delta, rect.height()),
                Some(Drag::Transform(_)) => {
                    if let Some(p) = pointer {
                        self.update_transform(&view, p, fine, ctrl);
                    }
                }
                Some(Drag::Bone(_)) => {
                    if let Some(p) = pointer {
                        self.rig_drag_update(&view, p);
                    }
                }
                _ => {}
            }
        }

        if response.drag_stopped() {
            let glide = matches!(self.drag, Some(Drag::Orbit))
                && (self.frame_time - self.orbit_moved_at.0 < 0.12
                    || ctx.cumulative_frame_nr() <= self.orbit_moved_at.1 + 3)
                && self.orbit_velocity.length() > 120.0;
            if glide {
                ctx.request_repaint();
            } else {
                self.orbit_velocity = Vec2::ZERO;
            }
            if let Some(Drag::Box(start)) = self.drag {
                if let Some(end) = pointer {
                    self.box_select(&view, Rect::from_two_pos(start, to_pos(end)), shift);
                }
            }
            if let Some(Drag::Knife(start)) = self.drag {
                if let Some(end) = pointer {
                    self.knife_cut(&view, to_vec2(start), end);
                }
            }
            if let Some(Drag::Transform(_)) = self.drag {
                self.status = "Done".into();
                if self.settings.auto_key && self.mode == Mode::Object {
                    self.key_selected();
                }
                self.rig_drag_end();
            }
            if let Some(Drag::Bone(_)) = self.drag {
                self.status = "Posed".into();
                self.rig_drag_end();
            }
            self.drag = None;
        }
        if !ctx.input(|i| i.pointer.any_down())
            && !ctx.input(|i| i.any_touches())
            && !response.dragged()
        {
            if matches!(self.drag, Some(Drag::Gesture)) {
                self.drag = None;
            }
        }

        if tap.is_some() || multi.is_some() || ctx.input(|i| i.pointer.primary_pressed()) {
            self.orbit_velocity = Vec2::ZERO;
        }
        if let Some(press) = tap.filter(|_| !was_transform) {
            if self.hit_gizmo(&view, press.origin).is_none() {
                // Undo the tiny orbit the wobble of a tap may have caused.
                self.camera.yaw = press.camera.yaw;
                self.camera.pitch = press.camera.pitch;
                self.handle_tap(&view, press.origin, shift);
            }
        }
        // Right-click: quick deselect (desktop). Only a real mouse button: on a touch screen a
        // long press also counts as a secondary click, and that used to clear the selection when
        // you held a finger on an object a little too long.
        if response.clicked_by(egui::PointerButton::Secondary) {
            self.select_all(0);
        }

        // Rebuild view after camera changes so drawing matches this frame's input.
        let view = self
            .camera
            .view_info(to_vec2(rect.min), Vec2::new(rect.width(), rect.height()));
        self.paint_3d(ui, rect, &view);
        if self.shot == 0 {
            self.paint_overlays_2d(ui, rect, &view);
            self.nav_widgets_paint(ui, rect, &view);
        }
    }

    /// Follows a press in the viewport and returns it when it ends as a tap.
    fn track_press(
        &mut self,
        ctx: &egui::Context,
        response: &egui::Response,
        nav_used: bool,
    ) -> Option<Press> {
        let (pressed, released, pos, origin, touches) = ctx.input(|i| {
            (
                i.pointer.primary_pressed(),
                i.pointer.primary_released(),
                i.pointer.interact_pos(),
                i.pointer.press_origin(),
                i.multi_touch().map_or(0, |m| m.num_touches),
            )
        });
        if pressed {
            self.press = None;
            let start = origin.or(pos);
            let on_viewport = start.is_some_and(|p| {
                response.rect.contains(p) && ctx.layer_id_at(p) == Some(response.layer_id)
            });
            if on_viewport && !nav_used {
                self.press = Some(Press {
                    origin: start.map(to_vec2).unwrap_or_default(),
                    start: self.frame_time,
                    moved: 0.0,
                    multi: false,
                    camera: self.camera.clone(),
                });
            }
        }
        if let Some(p) = &mut self.press {
            if let Some(pos) = pos {
                p.moved = p.moved.max(to_vec2(pos).distance(p.origin));
            }
            if touches >= 2 || nav_used {
                p.multi = true;
            }
        }
        if released {
            let p = self.press.take()?;
            let quick = self.frame_time - p.start <= TAP_MAX_SECS;
            return (!p.multi && p.moved <= TAP_SLOP && quick).then_some(p);
        }
        None
    }

    fn paint_3d(&mut self, ui: &mut egui::Ui, rect: Rect, view: &ViewInfo) {
        // A camera the view is looking through (or standing in) is not drawn.
        let eye = self.camera.eye();
        let ids: Vec<u64> = self
            .scene
            .objects
            .iter()
            .filter(|o| o.visible)
            .filter(|o| {
                !matches!(o.kind, ObjectKind::Camera(_))
                    || o.transform.location.distance(eye) > 0.6 * o.transform.scale.max_element()
            })
            .map(|o| o.id)
            .collect();
        let mut objects = Vec::with_capacity(ids.len());
        let editing = (self.mode == Mode::Edit && !self.arm_edit())
            .then_some(self.scene.active)
            .flatten();
        let sculpting = self.mode == Mode::Sculpt;
        for id in ids {
            let weight_gpu = self.weight_gpu(id);
            let weights = weight_gpu.is_some();
            let gpu = match (
                weight_gpu,
                self.sculpt.as_mut().filter(|s| sculpting && s.object == id),
            ) {
                (Some(g), _) => g,
                (None, Some(s)) => s.gpu(),
                (None, None) => match self.cached(id) {
                    Some(c) => c.gpu.clone(),
                    None => continue,
                },
            };
            let o = self.scene.get(id).unwrap();
            let selected = self.scene.selected.contains(&id);
            let outline = if self.mode == Mode::Object
                && selected
                && !self.settings.wireframe
                && self.shot == 0
            {
                Some(if self.scene.active == Some(id) {
                    ACTIVE_YELLOW
                } else {
                    SELECT_ORANGE
                })
            } else {
                None
            };
            let wire = if self.settings.wireframe {
                Some(if selected && self.mode == Mode::Object {
                    if self.scene.active == Some(id) {
                        ACTIVE_YELLOW
                    } else {
                        SELECT_ORANGE
                    }
                } else {
                    [0.0, 0.0, 0.0, 0.85]
                })
            } else if editing == Some(id) && o.modifiers.any() {
                Some([0.0, 0.0, 0.0, 0.25])
            } else {
                None
            };
            let c = o.material.color;
            objects.push(ObjectDraw {
                id,
                data: gpu,
                model: o.transform.matrix(),
                color: [
                    srgb_to_linear(c[0]),
                    srgb_to_linear(c[1]),
                    srgb_to_linear(c[2]),
                    1.0,
                ],
                roughness: o.material.roughness,
                metallic: o.material.metallic,
                outline,
                wire,
                texture: self.scene.texture(o.material.texture).map(|t| TexRef {
                    id: t.id,
                    rev: t.rev,
                    image: t.image.clone(),
                    dirty: self.paint.dirty_for(t),
                }),
                weights,
            });
        }
        self.paint.frame_drawn();
        // Drop cache entries for deleted objects.
        let live: HashSet<u64> = self.scene.objects.iter().map(|o| o.id).collect();
        self.cache.retain(|id, _| live.contains(id));

        let mut overlay = Overlay::default();
        let ppp = ui.ctx().pixels_per_point();
        // Light directions, spot cones and camera frames.
        for o in &self.scene.objects {
            if !o.visible {
                continue;
            }
            let m = o.transform.matrix();
            let p = m.transform_point3(Vec3::ZERO);
            let dir = m.transform_vector3(-Vec3::Z).normalize_or(-Vec3::Z);
            let sel = self.scene.selected.contains(&o.id);
            let col = if sel {
                [1.0, 0.6, 0.15, 0.95]
            } else {
                [0.1, 0.1, 0.1, 0.6]
            };
            match &o.kind {
                ObjectKind::Mesh | ObjectKind::Armature(_) => {}
                ObjectKind::Light(l) => match l.kind {
                    LightKind::Point => {}
                    LightKind::Sun | LightKind::Area => overlay.line(p, p + dir * 2.0, col),
                    LightKind::Spot => {
                        let len = 2.5;
                        let r = len * (l.spot_angle.to_radians() * 0.5).tan();
                        let x = m.transform_vector3(Vec3::X).normalize_or(Vec3::X);
                        let y = m.transform_vector3(Vec3::Y).normalize_or(Vec3::Y);
                        let c = p + dir * len;
                        let mut prev = c + x * r;
                        for i in 1..=24 {
                            let t = i as f32 / 24.0 * std::f32::consts::TAU;
                            let q = c + (x * t.cos() + y * t.sin()) * r;
                            overlay.line(prev, q, col);
                            if i % 6 == 0 {
                                overlay.line(p, q, col);
                            }
                            prev = q;
                        }
                    }
                },
                ObjectKind::Camera(c) => {
                    let v = crate::raytrace::camera_view(m, c.fov);
                    let aspect = self.render_settings.width as f32
                        / self.render_settings.height.max(1) as f32;
                    let h = (v.fov_y * 0.5).tan() * 1.2;
                    let w = h * aspect;
                    let right = v.forward.cross(v.up).normalize_or(Vec3::X);
                    let up = right.cross(v.forward);
                    let base = v.eye + v.forward * 1.2;
                    let k = [
                        base + right * w + up * h,
                        base - right * w + up * h,
                        base - right * w - up * h,
                        base + right * w - up * h,
                    ];
                    for i in 0..4 {
                        overlay.line(v.eye, k[i], col);
                        overlay.line(k[i], k[(i + 1) % 4], col);
                    }
                    // A small triangle marks "up".
                    overlay.line(
                        base + up * (h * 1.1) - right * (w * 0.3),
                        base + up * (h * 1.4),
                        col,
                    );
                    overlay.line(
                        base + up * (h * 1.1) + right * (w * 0.3),
                        base + up * (h * 1.4),
                        col,
                    );
                }
            }
        }
        if let Some(id) = editing {
            if let Some(o) = self.scene.get(id) {
                let m = o.transform.matrix();
                let world: Vec<Vec3> = o
                    .mesh
                    .positions
                    .iter()
                    .map(|&p| m.transform_point3(p))
                    .collect();
                let sel = &self.edit_sel;
                // Selected faces.
                for t in o.mesh.triangles() {
                    let f = &o.mesh.faces[t.face as usize];
                    if f.iter().all(|i| sel.contains(i)) {
                        let [a, b, c] = t.v.map(|i| world[i as usize]);
                        overlay.tri(a, b, c, [1.0, 0.55, 0.12, 0.28]);
                    }
                }
                let seams: HashSet<(u32, u32)> = o
                    .mesh
                    .seams
                    .iter()
                    .map(|&[a, b]| (a.min(b), a.max(b)))
                    .collect();
                for (a, b) in o.mesh.edges() {
                    let both = sel.contains(&a) && sel.contains(&b);
                    let seam = seams.contains(&(a.min(b), a.max(b)));
                    let col = match (both, seam) {
                        (true, true) => [1.0, 0.35, 0.2, 1.0],
                        (true, false) => [1.0, 0.6, 0.15, 1.0],
                        (false, true) => [0.92, 0.12, 0.1, 1.0],
                        (false, false) => [0.05, 0.05, 0.05, 0.9],
                    };
                    overlay.line(world[a as usize], world[b as usize], col);
                }
                if self.select_mode != SelectMode::Face {
                    for (i, &w) in world.iter().enumerate() {
                        if sel.contains(&(i as u32)) {
                            overlay.point(w, [1.0, 0.6, 0.15, 1.0], 9.0 * ppp);
                        } else {
                            overlay.point(w, [0.05, 0.05, 0.05, 1.0], 7.0 * ppp);
                        }
                    }
                } else {
                    for f in 0..o.mesh.faces.len() {
                        let c = m.transform_point3(o.mesh.face_center(f));
                        let s = o.mesh.faces[f].iter().all(|i| sel.contains(i));
                        let col = if s {
                            [1.0, 0.6, 0.15, 1.0]
                        } else {
                            [0.1, 0.1, 0.1, 0.8]
                        };
                        overlay.point(c, col, 5.0 * ppp);
                    }
                }
            }
        }
        // Origins of selected objects.
        if self.mode == Mode::Object {
            for o in &self.scene.objects {
                if o.visible && self.scene.selected.contains(&o.id) {
                    overlay.point(o.transform.location, [1.0, 0.65, 0.2, 1.0], 6.0 * ppp);
                }
            }
        }

        let mut front = Overlay::default();
        if self.shot == 0 {
            self.rig_overlay(&mut front, ppp);
        }
        let desc = FrameDesc {
            front,
            view_proj: view.view_proj,
            eye: view.eye,
            forward: view.forward,
            right: view.right,
            up: view.up,
            target: self.camera.target,
            distance: self.camera.distance,
            depth_unit: view.depth_unit,
            objects,
            overlay,
            show_grid: self.settings.grid,
            xray: self.settings.xray,
            wireframe: self.settings.wireframe,
            overlay_xray: self.settings.xray || self.settings.wireframe,
            background: [0.235, 0.235, 0.24],
        };
        let renderer = self.renderer.clone();
        let desc = Arc::new(desc);
        let cb = eframe::egui_glow::CallbackFn::new(move |info, painter| {
            let mut guard = renderer.lock().unwrap();
            if let Some(r) = guard.as_mut() {
                let vp = info.viewport_in_pixels();
                r.paint(
                    painter.gl(),
                    &desc,
                    [vp.width_px as f32, vp.height_px as f32],
                    info.pixels_per_point,
                );
            }
        });
        ui.painter().add(egui::PaintCallback {
            rect,
            callback: Arc::new(cb),
        });
    }

    fn paint_overlays_2d(&mut self, ui: &mut egui::Ui, rect: Rect, view: &ViewInfo) {
        let painter = ui.painter_at(rect);
        if self.tool == Tool::Measure {
            let col = Color32::from_rgb(90, 200, 250);
            let pts: Vec<Option<Pos2>> = self
                .measure
                .iter()
                .map(|&p| view.project(p).map(to_pos))
                .collect();
            if let [Some(a), Some(b)] = pts.as_slice() {
                painter.line_segment([*a, *b], Stroke::new(4.0, Color32::from_black_alpha(120)));
                painter.line_segment([*a, *b], Stroke::new(2.0, col));
                let d = self.measure[1].distance(self.measure[0]);
                let mid = a.lerp(*b, 0.5);
                let galley = painter.layout_no_wrap(
                    fmt_len(d),
                    egui::FontId::proportional(15.0),
                    Color32::WHITE,
                );
                let r = Rect::from_center_size(mid, galley.size() + EVec2::new(16.0, 8.0));
                painter.rect_filled(r, 10.0, Color32::from_rgba_unmultiplied(20, 60, 90, 210));
                painter.rect_stroke(
                    r,
                    10.0,
                    Stroke::new(1.0, Color32::from_white_alpha(90)),
                    egui::StrokeKind::Inside,
                );
                painter.galley(r.center() - galley.size() * 0.5, galley, Color32::WHITE);
            }
            for p in pts.into_iter().flatten() {
                painter.circle(p, 6.0, col, Stroke::new(2.0, Color32::WHITE));
            }
        }
        // Knife line.
        if let (Some(Drag::Knife(start)), Some(p)) = (&self.drag, ui.ctx().pointer_latest_pos()) {
            let col = glass::ACCENT;
            painter.line_segment([*start, p], Stroke::new(2.0, col));
            painter.circle_filled(*start, 4.0, col);
            painter.circle_filled(p, 4.0, col);
        }
        // Box selection rectangle.
        if let (Some(Drag::Box(start)), Some(p)) = (&self.drag, ui.ctx().pointer_latest_pos()) {
            let r = Rect::from_two_pos(*start, p);
            painter.rect_filled(r, 0.0, Color32::from_rgba_unmultiplied(255, 255, 255, 18));
            painter.rect_stroke(
                r,
                0.0,
                Stroke::new(1.5, Color32::WHITE),
                egui::StrokeKind::Middle,
            );
        }
        // Gizmo.
        if let Some((c, ends)) = self.gizmo_handles(view) {
            let active = match &self.drag {
                Some(Drag::Transform(td)) => Some(td.handle),
                _ => None,
            };
            let hover = ui
                .ctx()
                .pointer_hover_pos()
                .and_then(|p| self.hit_gizmo(view, to_vec2(p)));
            let cpos = to_pos(c);
            for (k, e) in ends.iter().enumerate() {
                let Some(e) = *e else { continue };
                let hl = active == Some(Handle::Axis(k)) || hover == Some(Handle::Axis(k));
                let col = if hl { Color32::WHITE } else { AXIS_COLORS[k] };
                if active.is_some() && active != Some(Handle::Axis(k)) {
                    continue;
                }
                let dir = (e - c).normalize_or_zero();
                let start = cpos + EVec2::new(dir.x, dir.y) * 16.0;
                let epos = to_pos(e);
                painter.line_segment([start, epos], Stroke::new(3.0, col));
                match self.tool {
                    Tool::Move => {
                        let n = EVec2::new(-dir.y, dir.x);
                        let tip = epos + EVec2::new(dir.x, dir.y) * 16.0;
                        painter.add(egui::Shape::convex_polygon(
                            vec![tip, epos + n * 7.0, epos - n * 7.0],
                            col,
                            Stroke::NONE,
                        ));
                    }
                    Tool::Rotate => {
                        painter.circle_stroke(epos, 9.0, Stroke::new(3.0, col));
                    }
                    _ => {
                        painter.rect_filled(
                            Rect::from_center_size(epos, EVec2::splat(13.0)),
                            2.0,
                            col,
                        );
                    }
                }
                painter.text(
                    epos + EVec2::new(dir.x, dir.y) * 26.0,
                    Align2::CENTER_CENTER,
                    AXIS_NAMES[k],
                    FontId::proportional(13.0),
                    col,
                );
            }
            if active.is_none() || active == Some(Handle::Center) {
                let hl = active == Some(Handle::Center) || hover == Some(Handle::Center);
                let col = if hl {
                    Color32::WHITE
                } else {
                    Color32::from_gray(220)
                };
                painter.circle_stroke(cpos, 13.0, Stroke::new(2.5, col));
                painter.circle_filled(cpos, 3.0, col);
            }
            if let Some(Drag::Transform(td)) = &self.drag {
                if td.tool == Tool::Rotate || td.tool == Tool::Scale {
                    if let Some(p) = ui.ctx().pointer_latest_pos() {
                        painter.line_segment(
                            [cpos, p],
                            Stroke::new(1.0, Color32::from_white_alpha(120)),
                        );
                    }
                }
            }
        }
        // Mode banner.
        let label = match self.mode {
            Mode::Object => "Object Mode".to_string(),
            Mode::Sculpt => format!("Sculpt Mode · {}", self.brush.brush.name()),
            Mode::Paint => format!("Texture Paint · {}", self.paint.tool.name()),
            Mode::Pose => "Pose Mode".to_string(),
            Mode::Weight => format!("Weight Paint · {}", self.rig.weight_tool.name()),
            Mode::Edit if self.arm_edit() => "Edit Mode · Bones".to_string(),
            Mode::Edit => format!(
                "Edit Mode · {}",
                match self.select_mode {
                    SelectMode::Vertex => "Vertex",
                    SelectMode::Edge => "Edge",
                    SelectMode::Face => "Face",
                }
            ),
        };
        let persp = if self.camera.ortho { "Ortho" } else { "Persp" };
        // Bottom right: the corner the floating toolbar and the navigation leave free.
        painter.text(
            rect.right_bottom() - EVec2::new(14.0, 12.0),
            Align2::RIGHT_BOTTOM,
            format!("{persp} · {label}"),
            FontId::proportional(14.0),
            Color32::from_gray(210),
        );
        if let Some(o) = self.scene.active_object() {
            painter.text(
                rect.right_bottom() - EVec2::new(14.0, 32.0),
                Align2::RIGHT_BOTTOM,
                &o.name,
                FontId::proportional(13.0),
                Color32::from_gray(170),
            );
        }
    }

    fn nav_layout(rect: Rect) -> (Pos2, f32, [Rect; 4]) {
        let radius = 46.0;
        let center = Pos2::new(rect.right() - radius - 16.0, rect.top() + radius + 16.0);
        let bx = center.x - 20.0;
        let mut y = center.y + radius + 14.0;
        let mut btns = [Rect::NOTHING; 4];
        for b in &mut btns {
            *b = Rect::from_min_size(Pos2::new(bx, y), EVec2::splat(40.0));
            y += 46.0;
        }
        (center, radius, btns)
    }

    /// Axis ball, pan / zoom handles, perspective toggle and frame button.
    /// Returns true if any of them is being used this frame.
    fn nav_widgets(&mut self, ui: &mut egui::Ui, rect: Rect, view: &ViewInfo) -> bool {
        let (center, radius, btns) = Self::nav_layout(rect);
        let mut used = false;
        let orbit_rect = Rect::from_center_size(center, EVec2::splat(radius * 2.0));
        let r = ui.interact(
            orbit_rect,
            ui.scope_id().with("nav_orbit"),
            Sense::click_and_drag(),
        );
        if r.dragged() {
            self.camera.orbit({
                let d = r.drag_delta();
                Vec2::new(d.x, d.y)
            });
            used = true;
        }
        if r.clicked() {
            if let Some(p) = r.interact_pointer_pos() {
                // Snap to the axis ball under the finger.
                for (k, (pos, neg)) in self.nav_balls(center, radius, view).into_iter().enumerate()
                {
                    if p.distance(pos) < 14.0 {
                        self.align_view(k, true);
                    } else if p.distance(neg) < 12.0 {
                        self.align_view(k, false);
                    }
                }
            }
            used = true;
        }
        used |= r.is_pointer_button_down_on();
        let pan = ui.interact(btns[0], ui.scope_id().with("nav_pan"), Sense::drag());
        if pan.dragged() {
            self.camera.pan(
                {
                    let d = pan.drag_delta();
                    Vec2::new(d.x, d.y)
                },
                rect.height(),
            );
        }
        let zoom = ui.interact(btns[1], ui.scope_id().with("nav_zoom"), Sense::drag());
        if zoom.dragged() {
            self.camera.zoom((-zoom.drag_delta().y * 0.01).exp());
        }
        let persp = ui.interact(btns[2], ui.scope_id().with("nav_persp"), Sense::click());
        if persp.clicked() {
            self.camera.ortho = !self.camera.ortho;
        }
        let frame = ui.interact(btns[3], ui.scope_id().with("nav_frame"), Sense::click());
        if frame.clicked() {
            self.frame_selected();
        }
        used |= [&pan, &zoom, &persp, &frame]
            .iter()
            .any(|r| r.is_pointer_button_down_on() || r.dragged());
        used
    }

    fn nav_balls(&self, center: Pos2, radius: f32, view: &ViewInfo) -> [(Pos2, Pos2); 3] {
        let r = radius - 12.0;
        let f = |a: Vec3| {
            let x = a.dot(view.right);
            let y = a.dot(view.up);
            center + EVec2::new(x, -y) * r
        };
        [0, 1, 2].map(|k| (f(Vec3::AXES[k]), f(-Vec3::AXES[k])))
    }

    fn align_view(&mut self, axis: usize, positive: bool) {
        // Look from the positive side of the axis toward the origin.
        let (yaw, pitch) = match (axis, positive) {
            (0, true) => (0.0, 0.0),
            (0, false) => (180.0, 0.0),
            (1, true) => (90.0, 0.0),
            (1, false) => (-90.0, 0.0),
            (2, true) => (-90.0, 90.0),
            _ => (-90.0, -90.0),
        };
        self.camera.set_view(yaw, pitch);
    }

    fn nav_widgets_paint(&self, ui: &mut egui::Ui, rect: Rect, view: &ViewInfo) {
        let painter = ui.painter_at(rect);
        let (center, radius, btns) = Self::nav_layout(rect);
        let hovered = ui
            .ctx()
            .pointer_hover_pos()
            .is_some_and(|p| p.distance(center) < radius);
        painter.circle_filled(
            center,
            radius,
            Color32::from_white_alpha(if hovered { 28 } else { 12 }),
        );
        let balls = self.nav_balls(center, radius, view);
        // Draw back-facing balls first.
        let mut order: Vec<(f32, usize, bool)> = Vec::new();
        for k in 0..3 {
            let d = Vec3::AXES[k].dot(view.forward);
            order.push((-d, k, true));
            order.push((d, k, false));
        }
        order.sort_by(|a, b| b.0.total_cmp(&a.0));
        for (_, k, pos) in order {
            let (p, n) = balls[k];
            if pos {
                painter.line_segment([center, p], Stroke::new(2.0, AXIS_COLORS[k]));
                painter.circle_filled(p, 10.0, AXIS_COLORS[k]);
                painter.text(
                    p,
                    Align2::CENTER_CENTER,
                    AXIS_NAMES[k],
                    FontId::proportional(12.0),
                    Color32::BLACK,
                );
            } else {
                painter.circle_filled(n, 8.0, AXIS_COLORS[k].gamma_multiply(0.45));
                painter.circle_stroke(n, 8.0, Stroke::new(1.5, AXIS_COLORS[k]));
            }
        }
        let labels = ["✋", "🔍", if self.camera.ortho { "▣" } else { "◩" }, "⌖"];
        for (b, l) in btns.iter().zip(labels) {
            painter.circle_filled(
                b.center(),
                19.0,
                Color32::from_rgba_unmultiplied(40, 40, 40, 200),
            );
            painter.text(
                b.center(),
                Align2::CENTER_CENTER,
                l,
                FontId::proportional(18.0),
                Color32::from_gray(230),
            );
        }
    }

    fn status_bar(&mut self, ui: &mut egui::Ui) {
        ui.horizontal(|ui| {
            ui.label(&self.status);
            ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                let (mut v, mut f, mut t) = (0, 0, 0);
                let sculpted = self.sculpt.as_ref().filter(|_| self.mode == Mode::Sculpt);
                for (id, c) in &self.cache {
                    if sculpted.is_some_and(|s| s.object == *id) {
                        continue;
                    }
                    v += c.evaluated.positions.len();
                    f += c.evaluated.faces.len();
                    t += c.gpu.triangle_count();
                }
                if let Some(s) = sculpted {
                    v += s.vertex_count();
                    f += s.face_count();
                    t += s.triangle_count();
                }
                ui.weak(format!(
                    "Objects {} · Verts {v} · Faces {f} · Tris {t}",
                    self.scene.objects.len()
                ));
            });
        });
    }
}

fn encode_png(width: u32, height: u32, rgba: &[u8]) -> Result<Vec<u8>, png::EncodingError> {
    let mut out = Vec::new();
    {
        let mut enc = png::Encoder::new(&mut out, width, height);
        enc.set_color(png::ColorType::Rgba);
        enc.set_depth(png::BitDepth::Eight);
        let mut writer = enc.write_header()?;
        writer.write_image_data(rgba)?;
    }
    Ok(out)
}

fn setup_style(ctx: &egui::Context) {
    ctx.set_theme(egui::Theme::Dark);
    // Fingers and the Apple Pencil wobble a little when tapping: be forgiving, so a tap on a
    // button inside a scrolling panel still counts as a tap and not as a tiny scroll.
    ctx.options_mut(|o| {
        o.input_options.max_click_dist = 12.0;
        o.input_options.max_click_duration = 1.2;
    });
    ctx.all_styles_mut(|style| {
        style.spacing.item_spacing = EVec2::new(8.0, 6.0);
        style.spacing.button_padding = EVec2::new(10.0, 6.0);
        style.spacing.interact_size = EVec2::new(44.0, 30.0);
        style.spacing.slider_width = 150.0;
        style.spacing.menu_margin = egui::Margin::same(8);
        style.interaction.tooltip_delay = 0.6;
        for (_, font) in style.text_styles.iter_mut() {
            font.size *= 1.12;
        }
        // A flat, calm dark theme: solid surfaces, hairline borders, no gloss.
        let v = &mut style.visuals;
        let border = Stroke::new(1.0, Color32::from_white_alpha(16));
        v.panel_fill = Color32::from_rgb(30, 31, 35);
        v.window_fill = glass::PANEL;
        v.faint_bg_color = Color32::from_rgb(36, 37, 42);
        v.extreme_bg_color = Color32::from_rgb(22, 23, 26);
        v.selection.bg_fill = glass::ACCENT;
        v.selection.stroke = Stroke::new(1.0, Color32::WHITE);
        v.hyperlink_color = glass::ACCENT;
        v.window_corner_radius = egui::CornerRadius::same(12);
        v.menu_corner_radius = egui::CornerRadius::same(10);
        v.window_stroke = border;
        v.window_shadow = egui::epaint::Shadow {
            offset: [0, 6],
            blur: 20,
            spread: 0,
            color: Color32::from_black_alpha(80),
        };
        v.popup_shadow = egui::epaint::Shadow {
            offset: [0, 4],
            blur: 14,
            spread: 0,
            color: Color32::from_black_alpha(70),
        };
        v.widgets.noninteractive.bg_fill = Color32::from_rgb(30, 31, 35);
        v.widgets.noninteractive.weak_bg_fill = Color32::from_rgb(30, 31, 35);
        v.widgets.noninteractive.bg_stroke = Stroke::new(1.0, Color32::from_white_alpha(14));
        v.widgets.noninteractive.fg_stroke = Stroke::new(1.0, Color32::from_gray(205));
        let surfaces = [
            (&mut v.widgets.inactive, glass::SURFACE, 200),
            (&mut v.widgets.hovered, Color32::from_rgb(62, 64, 71), 235),
            (&mut v.widgets.active, Color32::from_rgb(72, 74, 82), 255),
            (&mut v.widgets.open, Color32::from_rgb(56, 58, 64), 235),
        ];
        for (w, fill, text) in surfaces {
            w.bg_fill = fill;
            w.weak_bg_fill = fill;
            w.bg_stroke = border;
            w.fg_stroke = Stroke::new(1.0, Color32::from_gray(text));
            w.expansion = 0.0;
        }
        for w in [
            &mut v.widgets.noninteractive,
            &mut v.widgets.inactive,
            &mut v.widgets.hovered,
            &mut v.widgets.active,
            &mut v.widgets.open,
        ] {
            w.corner_radius = egui::CornerRadius::same(7);
        }
        style.animation_time = 0.18;
    });
}

impl PolyforgeApp {
    /// When a new version has been downloaded, switch to it the way App Store apps update: never
    /// while you are using the app, only while it is in the background. Save everything, wait
    /// for the save to be written, then reload. When you come back you are where you left off.
    fn auto_update(&mut self, ctx: &egui::Context, frame: &mut eframe::Frame) {
        if !crate::update::available() || !crate::update::page_hidden() {
            self.update_saved = false;
            return;
        }
        if self.stroke.is_some() || self.drag.is_some() || self.studio.busy() {
            return;
        }
        ctx.request_repaint_after(std::time::Duration::from_millis(200));
        if !self.update_saved {
            if let Some(storage) = frame.storage_mut() {
                self.busy_until = 0.0;
                eframe::App::save(self, storage);
            }
            self.update_saved = true;
        } else if crate::store::pending_saves() == 0 {
            crate::update::reload();
        }
    }
}

impl PolyforgeApp {
    /// The 3D / 2D switch at the start of the header.
    fn workspace_switch(&mut self, ui: &mut egui::Ui) {
        if let Some(k) = glass::segmented(
            ui,
            egui::Id::unique("workspace_switch"),
            &[(Icon::Cube, "3D"), (Icon::Pencil, "2D")],
            usize::from(self.two_d),
        ) {
            let two_d = k == 1;
            if two_d != self.two_d {
                self.two_d = two_d;
                if two_d && matches!(self.mode, Mode::Sculpt | Mode::Paint) {
                    self.end_stroke();
                }
                self.edit_counter += 1;
            }
        }
    }

    /// The whole screen while the 2D workspace is open.
    fn ui_2d(&mut self, ui: &mut egui::Ui, ctx: &egui::Context) {
        self.studio.tick(ctx);
        self.studio.keys(ctx);
        egui::Panel::top("header").show(ui, |ui| {
            ui.add_space(2.0);
            egui::MenuBar::new().ui(ui, |ui| {
                ui.label(
                    egui::RichText::new("◆ Polyforge")
                        .strong()
                        .color(Color32::from_rgb(255, 160, 60)),
                );
                ui.menu_button("File", |ui| {
                    if ui.button("New drawing").clicked() {
                        self.studio.new_drawing();
                        ui.close();
                    }
                    if ui.button("Open project…").clicked() {
                        io::open_file(&self.inbox, &["json"], ui.ctx());
                        ui.close();
                    }
                    if ui.button("Save project").clicked() {
                        self.save_project();
                        ui.close();
                    }
                    ui.separator();
                    self.studio.export_menu(ui);
                });
                ui.menu_button("Edit", |ui| self.studio.edit_menu(ui));
                ui.menu_button("View", |ui| {
                    if ui.button("Fit to screen").clicked() {
                        self.studio.fit_view();
                        ui.close();
                    }
                    ui.checkbox(&mut self.studio.d.onion, "Onion skin");
                    ui.checkbox(&mut self.studio.set.show_panel, "Side panel");
                    ui.separator();
                    ui.label("Interface size");
                    ui.add(
                        egui::Slider::new(&mut self.settings.ui_scale, 0.75..=1.6).step_by(0.05),
                    );
                });
                ui.menu_button("Help", |ui| {
                    if ui.button("Touch & keyboard controls").clicked() {
                        self.show_help = true;
                        ui.close();
                    }
                    if ui.button("About").clicked() {
                        self.show_about = true;
                        ui.close();
                    }
                });
            });
            ui.add_space(2.0);
            ui.horizontal_wrapped(|ui| {
                ui.spacing_mut().item_spacing = EVec2::new(6.0, 6.0);
                self.workspace_switch(ui);
                ui.add_space(4.0);
                self.studio.header_row(ui);
                if glass::chip(ui, Some(Icon::Chip), "ESP32", self.esp.open)
                    .on_hover_text("Control and program an ESP32 board over Wi-Fi")
                    .clicked()
                {
                    self.esp.open = !self.esp.open;
                }
            });
            ui.add_space(2.0);
        });
        egui::Panel::bottom("status").show(ui, |ui| {
            ui.horizontal(|ui| {
                ui.label(&self.studio.status);
                ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                    let d = &self.studio.d;
                    ui.weak(format!(
                        "{} × {} · {} layers · frame {} of {}–{}",
                        d.width,
                        d.height,
                        d.layers.len(),
                        d.frame,
                        d.start,
                        d.end
                    ));
                });
            });
        });
        egui::Panel::bottom("timeline")
            .resizable(true)
            .default_size(150.0)
            .size_range(90.0..=420.0)
            .show(ui, |ui| self.studio.timeline(ui));
        if self.studio.set.show_panel {
            egui::Panel::right("props2d")
                .resizable(true)
                .default_size(290.0)
                .show(ui, |ui| self.studio.side_panel(ui));
        }
        let mut canvas = Rect::NOTHING;
        egui::CentralPanel::no_frame().show(ui, |ui| {
            canvas = self.studio.canvas(ui);
        });
        self.studio.toolbar(ctx, canvas);
        self.help_windows(ctx);
        self.esp.tick(ctx);
        self.esp.window(ctx);
    }
}

impl eframe::App for PolyforgeApp {
    fn ui(&mut self, ui: &mut egui::Ui, _frame: &mut eframe::Frame) {
        let ctx = ui.ctx().clone();
        if (self.applied_scale - self.settings.ui_scale).abs() > 1e-3 {
            ctx.set_zoom_factor(self.settings.ui_scale);
            self.applied_scale = self.settings.ui_scale;
        }
        self.frame_time = ctx.input(|i| i.time);
        self.step_camera_anim(&ctx);
        self.step_orbit_glide(&ctx);
        self.handle_incoming_files(&ctx);
        self.take_stored_scene();
        self.studio.take_stored();
        if self.two_d {
            self.ui_2d(ui, &ctx);
            return;
        }
        self.handle_keys(&ctx);
        self.step_animation(&ctx);
        self.uv_guard();
        self.rig_guard();

        egui::Panel::top("header").show(ui, |ui| {
            ui.add_space(2.0);
            self.header(ui);
            ui.add_space(2.0);
        });
        egui::Panel::bottom("status").show(ui, |ui| self.status_bar(ui));
        if self.settings.show_timeline {
            egui::Panel::bottom("timeline").show(ui, |ui| self.timeline_panel(ui));
        }
        if self.settings.show_props {
            egui::Panel::right("props")
                .resizable(true)
                .default_size(290.0)
                .show(ui, |ui| self.properties(ui));
        }
        let mut viewport_rect = Rect::NOTHING;
        egui::CentralPanel::no_frame().show(ui, |ui| {
            viewport_rect = ui.max_rect();
            self.viewport(ui);
        });
        self.floating_toolbar(&ctx, viewport_rect);
        self.last_op_panel(&ctx, viewport_rect);
        self.render_window(&ctx);
        self.uv_editor(&ctx);
        self.help_windows(&ctx);
        self.esp.tick(&ctx);
        self.esp.window(&ctx);

        if self.drag.is_some() || self.stroke.is_some() {
            ctx.request_repaint();
        } else if std::mem::take(&mut self.uv.thumb_stale) {
            ctx.request_repaint();
        }
        // Anything in progress may be changing the scene: let the next autosave run.
        if self.drag.is_some()
            || self.stroke.is_some()
            || ctx.input(|i| i.pointer.any_down() || i.any_touches())
        {
            self.edit_counter += 1;
        }
        self.take_screenshot(&ctx);
    }

    /// Runs every frame, also while the app is in the background (when `ui` does not run).
    fn logic(&mut self, ctx: &egui::Context, frame: &mut eframe::Frame) {
        self.auto_update(ctx, frame);
    }

    fn save(&mut self, storage: &mut dyn eframe::Storage) {
        // Writing a big sculpt takes a moment: never in the middle of sculpting, and only when
        // something changed.
        if self.stroke.is_some() || self.frame_time < self.busy_until || self.studio.busy() {
            return;
        }
        // Never overwrite the stored drawing before it has been read back.
        if self.drawing_saved != Some(self.studio.edits) && !self.studio.waiting_for_store {
            if crate::store::SEPARATE_SCENE_STORE {
                if let Ok(bytes) = serde_json::to_vec(&self.studio.d) {
                    crate::store::save_drawing(crate::store::now_ms(), bytes);
                }
            } else {
                eframe::set_value(storage, DRAW_KEY, &self.studio.d);
            }
            self.drawing_saved = Some(self.studio.edits);
        }
        eframe::set_value(storage, DRAW_SETTINGS_KEY, &self.studio.set);
        let light = serde_json::to_string(&(
            &self.camera,
            &self.settings,
            &self.brush,
            &self.esp.saved,
            self.two_d,
        ))
        .unwrap_or_default();
        let key = (self.edit_counter, light);
        if self.last_saved.as_ref() == Some(&key) {
            return;
        }
        let saved_at = crate::store::now_ms();
        let verts: usize = self
            .scene
            .objects
            .iter()
            .map(|o| o.mesh.positions.len())
            .sum();
        let elsewhere = crate::store::SEPARATE_SCENE_STORE && verts > BIG_SCENE_VERTS;
        if crate::store::SEPARATE_SCENE_STORE {
            if let Ok(bytes) = serde_json::to_vec(&self.scene) {
                crate::store::save_scene(saved_at, bytes);
            }
        }
        let state = SavedState {
            scene: if elsewhere {
                Scene::default()
            } else {
                self.scene.clone()
            },
            camera: self.camera.clone(),
            settings: self.settings.clone(),
            brush: self.brush.clone(),
            saved_at,
            scene_elsewhere: elsewhere,
            mode: Some(self.mode),
            two_d: self.two_d,
        };
        eframe::set_value(storage, APP_KEY, &state);
        eframe::set_value(storage, ESP_KEY, &self.esp.saved);
        self.last_saved = Some(key);
    }

    fn on_exit(&mut self, gl: Option<&eframe::glow::Context>) {
        if let (Some(gl), Some(r)) = (gl, self.renderer.lock().unwrap().as_mut()) {
            r.destroy(gl);
        }
    }

    fn auto_save_interval(&self) -> std::time::Duration {
        std::time::Duration::from_secs(5)
    }
}

/// Vertices near the selection that follow it partly when proportional editing is on: index,
/// world position and a smooth falloff weight from 1 (touching) to 0 (at `radius`).
fn proportional_weights(
    mesh: &Mesh,
    model: Mat4,
    sel: &HashSet<u32>,
    picked: &[Vec3],
    radius: f32,
) -> Vec<(u32, Vec3, f32)> {
    let cell = |p: Vec3| {
        let c = (p / radius).floor();
        (c.x as i64, c.y as i64, c.z as i64)
    };
    let mut grid: HashMap<(i64, i64, i64), Vec<Vec3>> = HashMap::new();
    for &p in picked {
        grid.entry(cell(p)).or_default().push(p);
    }
    let mut out = Vec::new();
    for (i, &lp) in mesh.positions.iter().enumerate() {
        if sel.contains(&(i as u32)) {
            continue;
        }
        let w = model.transform_point3(lp);
        let (cx, cy, cz) = cell(w);
        let mut best = f32::MAX;
        for dx in -1..=1 {
            for dy in -1..=1 {
                for dz in -1..=1 {
                    if let Some(ps) = grid.get(&(cx + dx, cy + dy, cz + dz)) {
                        for p in ps {
                            best = best.min(p.distance_squared(w));
                        }
                    }
                }
            }
        }
        let d = best.sqrt();
        if d < radius {
            let t = 1.0 - d / radius;
            out.push((i as u32, w, t * t * (3.0 - 2.0 * t)));
        }
    }
    out
}

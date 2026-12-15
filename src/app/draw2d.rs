//! The 2D workspace: draw and animate on layers, like Blender's Grease Pencil.
//!
//! Apple Pencil draws (with pressure); fingers draw too until a pencil has been used, then they
//! only move the view. Two fingers pan and zoom, a two-finger tap undoes, three fingers redo.

use std::collections::HashMap;

use egui::{Align2, Color32, FontId, Pos2, Rect, Sense, Stroke as EStroke, Vec2};
use serde::{Deserialize, Serialize};

use super::glass::{self, Icon};
use crate::draw::{self, Drawing, Frame, Layer, Material, Point, Stroke};
use crate::pen::{self, PenPhase};

const ORANGE: Color32 = Color32::from_rgb(255, 150, 50);
const UNDO_STEPS: usize = 80;

#[derive(Clone, Copy, PartialEq, Eq, Debug, Serialize, Deserialize)]
pub enum Tool {
    Draw,
    Erase,
    Fill,
    Eyedropper,
    Line,
    Polyline,
    Arc,
    Box,
    Circle,
    Select,
    Move,
    Rotate,
    Scale,
}

impl Tool {
    const ALL: [(Tool, Icon, &'static str, &'static str); 13] = [
        (
            Tool::Draw,
            Icon::Pencil,
            "Draw",
            "Draw lines (pressure with Apple Pencil)",
        ),
        (
            Tool::Erase,
            Icon::Eraser,
            "Erase",
            "Erase points or whole strokes",
        ),
        (
            Tool::Fill,
            Icon::Bucket,
            "Fill",
            "Fill a closed area with color",
        ),
        (
            Tool::Eyedropper,
            Icon::Eyedropper,
            "Pick",
            "Pick the color of a stroke",
        ),
        (Tool::Line, Icon::LineTool, "Line", "Straight line"),
        (
            Tool::Polyline,
            Icon::Polyline,
            "Poly",
            "Tap points; tap the last again to finish, the first to close",
        ),
        (Tool::Arc, Icon::ArcTool, "Arc", "Curved line"),
        (Tool::Box, Icon::BoxTool, "Box", "Rectangle"),
        (Tool::Circle, Icon::CircleTool, "Circle", "Circle / ellipse"),
        (
            Tool::Select,
            Icon::BoxSelect,
            "Select",
            "Tap or drag a box to select strokes",
        ),
        (Tool::Move, Icon::Move, "Move", "Move the selected strokes"),
        (
            Tool::Rotate,
            Icon::Rotate,
            "Rotate",
            "Rotate the selected strokes",
        ),
        (
            Tool::Scale,
            Icon::Scale,
            "Scale",
            "Scale the selected strokes",
        ),
    ];
    fn name(self) -> &'static str {
        Self::ALL.iter().find(|t| t.0 == self).map_or("", |t| t.2)
    }
    fn is_shape(self) -> bool {
        matches!(self, Tool::Line | Tool::Arc | Tool::Box | Tool::Circle)
    }
}

/// Tool settings, remembered between visits.
#[derive(Clone, Serialize, Deserialize)]
#[serde(default)]
pub struct Settings {
    pub tool: Tool,
    /// Half the line width, in canvas pixels.
    pub radius: f32,
    pub pressure: bool,
    /// 0..1
    pub smoothing: f32,
    /// Shapes get a fill too.
    pub shape_fill: bool,
    /// The fill bucket closes gaps up to this size (canvas pixels).
    pub fill_gap: f32,
    pub erase_radius: f32,
    /// The eraser takes whole strokes instead of points.
    pub erase_strokes: bool,
    /// Drawing on a new frame starts with a copy of the frame before.
    pub additive: bool,
    pub ease: bool,
    pub show_panel: bool,
}

impl Default for Settings {
    fn default() -> Self {
        Self {
            tool: Tool::Draw,
            radius: 4.0,
            pressure: true,
            smoothing: 0.5,
            shape_fill: false,
            fill_gap: 12.0,
            erase_radius: 16.0,
            erase_strokes: false,
            additive: false,
            ease: true,
            show_panel: true,
        }
    }
}

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
enum Source {
    Pen,
    Finger(u64),
    Mouse,
}

enum Gesture {
    Draw {
        pts: Vec<Point>,
        last: Pos2,
    },
    Erase {
        last: Pos2,
        changed: bool,
    },
    Shape {
        a: (f32, f32),
        b: (f32, f32),
    },
    BoxSelect {
        a: Pos2,
        b: Pos2,
    },
    Tap {
        at: Pos2,
        moved: f32,
    },
    Transform {
        start: (f32, f32),
        pivot: (f32, f32),
        base: Box<Drawing>,
        moved: bool,
    },
}

struct Active {
    source: Source,
    gesture: Gesture,
    t0: f64,
}

struct Finger {
    pos: Pos2,
    start: Pos2,
}

struct Tap {
    t0: f64,
    fingers: usize,
    moved: bool,
}

/// Dragging in the timeline.
enum TimelineDrag {
    Scrub,
    Key { layer: usize, from: i32, to: i32 },
}

pub struct Studio {
    pub d: Drawing,
    pub set: Settings,
    pub status: String,
    /// Counts changes, for autosave.
    pub edits: u64,
    undo: Vec<Drawing>,
    redo: Vec<Drawing>,
    zoom: f32,
    pan: Vec2,
    fit: bool,
    active: Option<Active>,
    poly: Vec<Point>,
    fingers: HashMap<u64, Finger>,
    pinch: Option<(Pos2, f32)>,
    tap: Option<Tap>,
    pen_used: bool,
    pen_seen_at: f64,
    touch_seen_at: f64,
    hover: Option<Pos2>,
    shift: bool,
    playing: Option<(f64, i32)>,
    rename: Option<(usize, String)>,
    tl_first: i32,
    tl_row: usize,
    tl_drag: Option<TimelineDrag>,
    canvas_rect: Rect,
    /// A stored drawing arriving from IndexedDB (web).
    pub inbox: crate::store::SceneInbox,
    /// Accept the stored drawing when it arrives.
    pub waiting_for_store: bool,
}

impl Studio {
    pub fn new(d: Drawing, set: Settings) -> Self {
        let mut d = d;
        d.fix();
        Self {
            d,
            set,
            status: "2D: draw with the Apple Pencil or a finger. Two fingers move and zoom.".into(),
            edits: 0,
            undo: Vec::new(),
            redo: Vec::new(),
            zoom: 1.0,
            pan: Vec2::ZERO,
            fit: true,
            active: None,
            poly: Vec::new(),
            fingers: HashMap::new(),
            pinch: None,
            tap: None,
            pen_used: false,
            pen_seen_at: -10.0,
            touch_seen_at: -10.0,
            hover: None,
            shift: false,
            playing: None,
            rename: None,
            tl_first: 1,
            tl_row: 0,
            tl_drag: None,
            canvas_rect: Rect::NOTHING,
            inbox: Default::default(),
            waiting_for_store: false,
        }
    }

    /// Something is being drawn or dragged right now.
    pub fn busy(&self) -> bool {
        self.active.is_some() || !self.poly.is_empty()
    }

    /// Replaces the drawing (opening a project); undoable.
    pub fn load(&mut self, d: Drawing) {
        self.push_undo();
        self.d = d;
        self.d.fix();
        self.fit = true;
        self.changed();
    }

    /// Takes over the autosaved drawing once IndexedDB has delivered it.
    pub fn take_stored(&mut self) {
        if !self.waiting_for_store {
            return;
        }
        let Some((_, bytes)) = self.inbox.borrow_mut().take() else {
            return;
        };
        self.waiting_for_store = false;
        if bytes.is_empty() || !self.undo.is_empty() {
            return;
        }
        if let Ok(mut d) = serde_json::from_slice::<Drawing>(&bytes) {
            d.fix();
            self.d = d;
            self.fit = true;
        }
    }

    // ------------------------------------------------------------------
    // Undo

    fn push_undo(&mut self) {
        self.undo.push(self.d.clone());
        if self.undo.len() > UNDO_STEPS {
            self.undo.remove(0);
        }
        self.redo.clear();
    }

    fn changed(&mut self) {
        self.edits += 1;
    }

    pub fn do_undo(&mut self) {
        self.cancel();
        if let Some(d) = self.undo.pop() {
            self.redo.push(std::mem::replace(&mut self.d, d));
            self.d.fix();
            self.changed();
            self.status = "Undo".into();
        }
    }

    pub fn do_redo(&mut self) {
        self.cancel();
        if let Some(d) = self.redo.pop() {
            self.undo.push(std::mem::replace(&mut self.d, d));
            self.d.fix();
            self.changed();
            self.status = "Redo".into();
        }
    }

    // ------------------------------------------------------------------
    // View

    fn center(&self) -> Pos2 {
        self.canvas_rect.center() + self.pan
    }

    fn to_screen(&self, x: f32, y: f32) -> Pos2 {
        let c = self.center();
        Pos2::new(
            c.x + (x - self.d.width as f32 * 0.5) * self.zoom,
            c.y + (y - self.d.height as f32 * 0.5) * self.zoom,
        )
    }

    fn to_canvas(&self, p: Pos2) -> (f32, f32) {
        let c = self.center();
        (
            (p.x - c.x) / self.zoom + self.d.width as f32 * 0.5,
            (p.y - c.y) / self.zoom + self.d.height as f32 * 0.5,
        )
    }

    fn zoom_at(&mut self, p: Pos2, factor: f32) {
        let new = (self.zoom * factor).clamp(0.02, 64.0);
        let k = new / self.zoom;
        let c = self.canvas_rect.center();
        self.pan = (p - c) - (p - c - self.pan) * k;
        self.zoom = new;
    }

    pub fn fit_view(&mut self) {
        self.fit = true;
    }

    fn apply_fit(&mut self) {
        let r = self.canvas_rect;
        if r.width() < 10.0 {
            return;
        }
        // Leave room on the left for the tool panel.
        let tools = 130.0;
        let z = ((r.width() - tools - 30.0) / self.d.width as f32)
            .min((r.height() - 40.0) / self.d.height as f32);
        self.zoom = z.max(0.02);
        self.pan = Vec2::new(tools * 0.5, 0.0);
        self.fit = false;
    }

    // ------------------------------------------------------------------
    // Playback and keys

    pub fn tick(&mut self, ctx: &egui::Context) {
        if let Some((t0, f0)) = self.playing {
            let now = ctx.input(|i| i.time);
            let total = self.d.frames_total();
            let n = ((now - t0) * self.d.fps as f64).floor() as i32;
            let f = self.d.start + (f0 - self.d.start + n).rem_euclid(total);
            self.d.frame = f;
            ctx.request_repaint();
        }
        if self.active.is_some() {
            ctx.request_repaint();
        }
    }

    pub fn toggle_play(&mut self, now: f64) {
        if self.playing.is_some() {
            self.playing = None;
        } else {
            self.cancel();
            if self.d.frame < self.d.start || self.d.frame > self.d.end {
                self.d.frame = self.d.start;
            }
            self.playing = Some((now, self.d.frame));
        }
    }

    fn set_frame(&mut self, f: i32) {
        self.playing = None;
        self.cancel();
        self.d.frame = f;
    }

    fn jump_key(&mut self, forward: bool) {
        let keys = self.d.all_keys();
        let f = self.d.frame;
        let k = if forward {
            keys.iter().find(|&&k| k > f).copied()
        } else {
            keys.iter().rev().find(|&&k| k < f).copied()
        };
        if let Some(k) = k {
            self.set_frame(k);
        }
    }

    pub fn keys(&mut self, ctx: &egui::Context) {
        if ctx.text_edit_focused() {
            return;
        }
        let now = ctx.input(|i| i.time);
        let (cmd, shift) = ctx.input(|i| (i.modifiers.command, i.modifiers.shift));
        self.shift = shift;
        let pressed = |k: egui::Key| ctx.input_mut(|i| i.consume_key(egui::Modifiers::NONE, k));
        let pressed_m = |m: egui::Modifiers, k: egui::Key| ctx.input_mut(|i| i.consume_key(m, k));
        if pressed_m(
            egui::Modifiers::COMMAND | egui::Modifiers::SHIFT,
            egui::Key::Z,
        ) || pressed_m(egui::Modifiers::COMMAND, egui::Key::Y)
        {
            self.do_redo();
        } else if pressed_m(egui::Modifiers::COMMAND, egui::Key::Z) {
            self.do_undo();
        }
        if pressed_m(egui::Modifiers::COMMAND, egui::Key::A) {
            self.select_all(true);
        }
        if pressed_m(egui::Modifiers::COMMAND, egui::Key::D) {
            self.duplicate_selected();
        }
        if cmd {
            return;
        }
        if pressed(egui::Key::Space) {
            self.toggle_play(now);
        }
        if pressed(egui::Key::ArrowRight) {
            self.set_frame(self.d.frame + 1);
        }
        if pressed(egui::Key::ArrowLeft) {
            self.set_frame(self.d.frame - 1);
        }
        if pressed(egui::Key::ArrowUp) {
            self.jump_key(true);
        }
        if pressed(egui::Key::ArrowDown) {
            self.jump_key(false);
        }
        if pressed(egui::Key::Delete) || pressed(egui::Key::Backspace) || pressed(egui::Key::X) {
            self.delete_selected();
        }
        if pressed(egui::Key::I) {
            self.insert_key(false);
        }
        if pressed(egui::Key::Escape) {
            if !self.poly.is_empty() {
                self.poly.clear();
            } else {
                self.select_all(false);
            }
        }
        if pressed(egui::Key::Enter) {
            self.finish_poly(false);
        }
        for (k, t) in [
            (egui::Key::D, Tool::Draw),
            (egui::Key::E, Tool::Erase),
            (egui::Key::F, Tool::Fill),
            (egui::Key::L, Tool::Line),
            (egui::Key::B, Tool::Select),
            (egui::Key::G, Tool::Move),
            (egui::Key::R, Tool::Rotate),
            (egui::Key::S, Tool::Scale),
        ] {
            if pressed(k) {
                self.set_tool(t);
            }
        }
    }

    fn set_tool(&mut self, t: Tool) {
        self.cancel();
        if t != Tool::Polyline {
            self.finish_poly(false);
        }
        self.set.tool = t;
        self.status = format!("Tool: {}", t.name());
    }

    // ------------------------------------------------------------------
    // Editing helpers

    /// The active layer, if you may draw on it (says why not otherwise).
    fn drawable_layer(&mut self) -> Option<usize> {
        let li = self.d.active_layer;
        let l = self.d.layers.get(li)?;
        if l.locked {
            self.status = format!("The layer \"{}\" is locked.", l.name);
            return None;
        }
        if !l.visible {
            self.status = format!("The layer \"{}\" is hidden.", l.name);
            return None;
        }
        Some(li)
    }

    fn add_stroke(&mut self, s: Stroke, at_back: bool) {
        let Some(li) = self.drawable_layer() else {
            return;
        };
        self.push_undo();
        let additive = self.set.additive;
        let fr = self.d.frame_for_drawing(li, additive);
        if at_back {
            fr.strokes.insert(0, s);
        } else {
            fr.strokes.push(s);
        }
        self.changed();
    }

    /// Calls `f` with the strokes shown now on every visible, unlocked layer.
    fn each_editable(&mut self, mut f: impl FnMut(usize, &mut Vec<Stroke>)) {
        let frame = self.d.frame;
        for (li, l) in self.d.layers.iter_mut().enumerate() {
            if !l.visible || l.locked {
                continue;
            }
            if let Some(k) = l.key_at(frame) {
                if let Some(fr) = l.frames.get_mut(&k) {
                    f(li, &mut fr.strokes);
                }
            }
        }
    }

    fn selection_count(&self) -> usize {
        self.d
            .layers
            .iter()
            .filter(|l| l.visible && !l.locked)
            .filter_map(|l| l.frame_at(self.d.frame))
            .map(|f| f.strokes.iter().filter(|s| s.selected).count())
            .sum()
    }

    fn selection_bounds(&self) -> Option<draw::Rect> {
        let mut r = draw::Rect::empty();
        for l in self.d.layers.iter().filter(|l| l.visible && !l.locked) {
            if let Some(f) = l.frame_at(self.d.frame) {
                for s in f.strokes.iter().filter(|s| s.selected) {
                    if let Some(b) = s.bounds() {
                        r.union(b);
                    }
                }
            }
        }
        (!r.is_empty()).then_some(r)
    }

    /// The topmost stroke under a canvas point: (layer, index).
    fn hit(&self, x: f32, y: f32, editable_only: bool) -> Option<(usize, usize)> {
        let tol = 6.0 / self.zoom;
        for (li, l) in self.d.layers.iter().enumerate().rev() {
            if !l.visible || (editable_only && l.locked) {
                continue;
            }
            let Some(f) = l.frame_at(self.d.frame) else {
                continue;
            };
            for (si, s) in f.strokes.iter().enumerate().rev() {
                let w = if s.is_fill {
                    0.0
                } else {
                    draw::width_at(s.radius, 1.0)
                };
                if s.distance(x, y, true) <= w + tol {
                    return Some((li, si));
                }
            }
        }
        None
    }

    fn select_all(&mut self, on: bool) {
        self.each_editable(|_, v| v.iter_mut().for_each(|s| s.selected = on));
    }

    fn delete_selected(&mut self) {
        if self.selection_count() == 0 {
            return;
        }
        self.push_undo();
        self.each_editable(|_, v| v.retain(|s| !s.selected));
        self.changed();
        self.status = "Deleted".into();
    }

    fn duplicate_selected(&mut self) {
        if self.selection_count() == 0 {
            return;
        }
        self.push_undo();
        let off = 20.0;
        self.each_editable(|_, v| {
            let copies: Vec<Stroke> = v
                .iter_mut()
                .filter(|s| s.selected)
                .map(|s| {
                    s.selected = false;
                    let mut c = s.clone();
                    c.transform(|x, y| (x + off, y + off));
                    c.selected = true;
                    c
                })
                .collect();
            v.extend(copies);
        });
        self.changed();
        self.status = "Duplicated (move it with the Move tool)".into();
    }

    fn edit_selected(&mut self, what: &str, f: impl Fn(&mut Stroke)) {
        if self.selection_count() == 0 {
            self.status = "Select strokes first (Select tool).".into();
            return;
        }
        self.push_undo();
        self.each_editable(|_, v| v.iter_mut().filter(|s| s.selected).for_each(&f));
        self.changed();
        self.status = what.into();
    }

    fn flip_selected(&mut self, horizontal: bool) {
        let Some(b) = self.selection_bounds() else {
            return;
        };
        let (cx, cy) = b.center();
        self.edit_selected("Flipped", move |s| {
            s.transform(|x, y| {
                if horizontal {
                    (2.0 * cx - x, y)
                } else {
                    (x, 2.0 * cy - y)
                }
            })
        });
    }

    fn arrange_selected(&mut self, front: bool) {
        if self.selection_count() == 0 {
            return;
        }
        self.push_undo();
        self.each_editable(|_, v| {
            let (sel, rest): (Vec<Stroke>, Vec<Stroke>) = v.drain(..).partition(|s| s.selected);
            if front {
                v.extend(rest);
                v.extend(sel);
            } else {
                v.extend(sel);
                v.extend(rest);
            }
        });
        self.changed();
    }

    /// Moves the selected strokes to the layer above or below.
    fn move_selected_to_layer(&mut self, up: bool) {
        let target = if up {
            self.d.active_layer + 1
        } else {
            self.d.active_layer.wrapping_sub(1)
        };
        if target >= self.d.layers.len() || self.selection_count() == 0 {
            return;
        }
        self.push_undo();
        let mut moving = Vec::new();
        self.each_editable(|li, v| {
            if li != target {
                moving.extend(v.iter().filter(|s| s.selected).cloned());
                v.retain(|s| !s.selected);
            }
        });
        let additive = self.set.additive;
        self.d.active_layer = target;
        self.d
            .frame_for_drawing(target, additive)
            .strokes
            .extend(moving);
        self.changed();
        self.status = format!("Moved to \"{}\"", self.d.layers[target].name);
    }

    // ------------------------------------------------------------------
    // Keyframes and layers

    pub fn insert_key(&mut self, blank: bool) {
        let li = self.d.active_layer;
        let f = self.d.frame;
        if self.d.layers[li].frames.contains_key(&f) {
            self.status = "There already is a keyframe here.".into();
            return;
        }
        self.push_undo();
        let l = &mut self.d.layers[li];
        let copy = if blank {
            Frame::default()
        } else {
            l.frame_at(f).cloned().unwrap_or_default()
        };
        l.frames.insert(f, copy);
        self.changed();
        self.status = format!("Keyframe on frame {f}");
    }

    fn delete_key(&mut self) {
        let li = self.d.active_layer;
        let Some(k) = self.d.layers[li].key_at(self.d.frame) else {
            return;
        };
        self.push_undo();
        self.d.layers[li].frames.remove(&k);
        self.changed();
        self.status = format!("Deleted the keyframe on frame {k}");
    }

    fn interpolate(&mut self) {
        let li = self.d.active_layer;
        let before = self.d.clone();
        let n = self.d.interpolate(li, self.set.ease);
        if n == 0 {
            self.status = "Go to a keyframe that has another keyframe after it (with a gap) to make inbetweens.".into();
        } else {
            self.undo.push(before);
            self.redo.clear();
            self.changed();
            self.status = format!("Made {n} inbetween frames");
        }
    }

    fn add_layer(&mut self) {
        self.push_undo();
        let mut l = Layer::new(&format!("Layer {}", self.d.layers.len() + 1));
        l.frames
            .insert(self.d.frame.max(self.d.start), Frame::default());
        let at = self.d.active_layer + 1;
        self.d.layers.insert(at.min(self.d.layers.len()), l);
        self.d.active_layer = at.min(self.d.layers.len() - 1);
        self.changed();
    }

    fn delete_layer(&mut self) {
        if self.d.layers.len() <= 1 {
            return;
        }
        self.push_undo();
        self.d.layers.remove(self.d.active_layer);
        self.d.fix();
        self.changed();
    }

    fn duplicate_layer(&mut self) {
        self.push_undo();
        let li = self.d.active_layer;
        let mut l = self.d.layers[li].clone();
        l.name = format!("{} copy", l.name);
        self.d.layers.insert(li + 1, l);
        self.d.active_layer = li + 1;
        self.changed();
    }

    fn move_layer(&mut self, up: bool) {
        let li = self.d.active_layer;
        let to = if up { li + 1 } else { li.wrapping_sub(1) };
        if to >= self.d.layers.len() {
            return;
        }
        self.push_undo();
        self.d.layers.swap(li, to);
        self.d.active_layer = to;
        self.changed();
    }

    fn merge_down(&mut self) {
        let li = self.d.active_layer;
        if li == 0 {
            return;
        }
        self.push_undo();
        let top = self.d.layers.remove(li);
        let below = &mut self.d.layers[li - 1];
        let keys: Vec<i32> = top
            .frames
            .keys()
            .chain(below.frames.keys())
            .copied()
            .collect();
        let mut merged = std::collections::BTreeMap::new();
        for k in keys {
            let mut f = below.frame_at(k).cloned().unwrap_or_default();
            if let Some(t) = top.frame_at(k) {
                f.strokes.extend(t.strokes.iter().cloned());
            }
            merged.insert(k, f);
        }
        below.frames = merged;
        self.d.active_layer = li - 1;
        self.changed();
        self.status = "Merged down".into();
    }

    fn add_material(&mut self) {
        self.push_undo();
        let base = self.d.material(self.d.active_material).clone();
        self.d.materials.push(Material {
            name: format!("Color {}", self.d.materials.len() + 1),
            ..base
        });
        self.d.active_material = self.d.materials.len() - 1;
        self.changed();
    }

    fn delete_material(&mut self) {
        if self.d.materials.len() <= 1 {
            return;
        }
        self.push_undo();
        let m = self.d.active_material;
        self.d.materials.remove(m);
        for l in &mut self.d.layers {
            for f in l.frames.values_mut() {
                for s in &mut f.strokes {
                    if s.material > m {
                        s.material -= 1;
                    } else if s.material == m {
                        s.material = 0;
                    }
                }
            }
        }
        self.d.fix();
        self.changed();
    }

    // ------------------------------------------------------------------
    // Gestures

    fn begin(&mut self, source: Source, pos: Pos2, pressure: f32, now: f64) {
        self.playing = None;
        self.cancel();
        let c = self.to_canvas(pos);
        let pressure = if self.set.pressure && source == Source::Pen {
            pressure
        } else {
            1.0
        };
        let gesture = match self.set.tool {
            Tool::Draw => {
                if self.drawable_layer().is_none() {
                    return;
                }
                Gesture::Draw {
                    pts: vec![Point::new(c.0, c.1, pressure)],
                    last: pos,
                }
            }
            Tool::Erase => {
                self.push_undo();
                let changed = self.erase_at(c);
                Gesture::Erase { last: pos, changed }
            }
            t if t.is_shape() => {
                if self.drawable_layer().is_none() {
                    return;
                }
                Gesture::Shape { a: c, b: c }
            }
            Tool::Move | Tool::Rotate | Tool::Scale => {
                if self.selection_count() == 0 {
                    if let Some((li, si)) = self.hit(c.0, c.1, true) {
                        self.select_one(li, si, false);
                    }
                }
                match self.selection_bounds() {
                    Some(b) => {
                        self.push_undo();
                        Gesture::Transform {
                            start: c,
                            pivot: b.center(),
                            base: Box::new(self.d.clone()),
                            moved: false,
                        }
                    }
                    None => Gesture::BoxSelect { a: pos, b: pos },
                }
            }
            Tool::Select => Gesture::BoxSelect { a: pos, b: pos },
            _ => Gesture::Tap {
                at: pos,
                moved: 0.0,
            },
        };
        self.active = Some(Active {
            source,
            gesture,
            t0: now,
        });
    }

    fn feed(&mut self, pos: Pos2, pressure: f32) {
        let c = self.to_canvas(pos);
        let Some(mut a) = self.active.take() else {
            return;
        };
        let pressure = if self.set.pressure && a.source == Source::Pen {
            pressure
        } else {
            1.0
        };
        match &mut a.gesture {
            Gesture::Draw { pts, last } => {
                if pos.distance(*last) >= 1.5 {
                    pts.push(Point::new(c.0, c.1, pressure));
                    *last = pos;
                } else if let Some(p) = pts.last_mut() {
                    p.pressure = p.pressure.max(pressure);
                }
            }
            Gesture::Erase { last, changed } => {
                let steps = (pos.distance(*last)
                    / (self.set.erase_radius * self.zoom * 0.4).max(2.0))
                .ceil()
                .max(1.0) as usize;
                for k in 1..=steps {
                    let p = last.lerp(pos, k as f32 / steps as f32);
                    let cc = self.to_canvas(p);
                    *changed |= self.erase_at(cc);
                }
                *last = pos;
            }
            Gesture::Shape { a: start, b } => {
                *b = c;
                if self.shift && self.set.tool != Tool::Line {
                    let (dx, dy) = (c.0 - start.0, c.1 - start.1);
                    let m = dx.abs().max(dy.abs());
                    *b = (start.0 + m * dx.signum(), start.1 + m * dy.signum());
                }
            }
            Gesture::BoxSelect { b, .. } => *b = pos,
            Gesture::Tap { at, moved } => *moved = moved.max(at.distance(pos)),
            Gesture::Transform {
                start,
                pivot,
                base,
                moved,
            } => {
                *moved = true;
                let (start, pivot) = (*start, *pivot);
                let mut d = (**base).clone();
                let tool = self.set.tool;
                let f = move |x: f32, y: f32| -> (f32, f32) {
                    match tool {
                        Tool::Rotate => {
                            let a0 = (start.1 - pivot.1).atan2(start.0 - pivot.0);
                            let a1 = (c.1 - pivot.1).atan2(c.0 - pivot.0);
                            let (s, co) = (a1 - a0).sin_cos();
                            let (dx, dy) = (x - pivot.0, y - pivot.1);
                            (pivot.0 + dx * co - dy * s, pivot.1 + dx * s + dy * co)
                        }
                        Tool::Scale => {
                            let d0 = ((start.0 - pivot.0).powi(2) + (start.1 - pivot.1).powi(2))
                                .sqrt()
                                .max(1e-3);
                            let d1 = ((c.0 - pivot.0).powi(2) + (c.1 - pivot.1).powi(2)).sqrt();
                            let k = d1 / d0;
                            (pivot.0 + (x - pivot.0) * k, pivot.1 + (y - pivot.1) * k)
                        }
                        _ => (x + c.0 - start.0, y + c.1 - start.1),
                    }
                };
                let frame = d.frame;
                for l in d.layers.iter_mut().filter(|l| l.visible && !l.locked) {
                    if let Some(k) = l.key_at(frame) {
                        if let Some(fr) = l.frames.get_mut(&k) {
                            for s in fr.strokes.iter_mut().filter(|s| s.selected) {
                                s.transform(f);
                            }
                        }
                    }
                }
                self.d = d;
            }
        }
        self.active = Some(a);
    }

    fn end(&mut self) {
        let Some(a) = self.active.take() else {
            return;
        };
        match a.gesture {
            Gesture::Draw { mut pts, .. } => {
                draw::smooth(&mut pts, self.set.smoothing, 2);
                let tol = (0.35 / self.zoom).min(2.0);
                let pts = draw::simplify(&pts, tol);
                let mut s = Stroke::new(pts, self.set.radius, self.d.active_material, false);
                // A closed loop drawn with a fill color becomes a filled shape.
                let m = self.d.material(self.d.active_material).clone();
                if m.fill.is_some() && s.points.len() > 8 {
                    let (f, l) = (s.points[0], s.points[s.points.len() - 1]);
                    if ((f.x - l.x).powi(2) + (f.y - l.y).powi(2)).sqrt()
                        < (self.set.radius * 3.0).max(12.0 / self.zoom)
                    {
                        s.cyclic = true;
                    }
                }
                self.add_stroke(s, false);
            }
            Gesture::Erase { changed, .. } => {
                if changed {
                    self.changed();
                } else {
                    self.undo.pop();
                }
            }
            Gesture::Shape { a, b } => {
                if ((a.0 - b.0).powi(2) + (a.1 - b.1).powi(2)).sqrt() * self.zoom < 3.0 {
                    return;
                }
                let (pts, cyclic) = shape_points(self.set.tool, a, b);
                let m = self.d.active_material;
                if cyclic && self.set.shape_fill {
                    let outline: Vec<(f32, f32)> = pts.iter().map(|p| (p.x, p.y)).collect();
                    let li = self.d.active_layer;
                    self.add_stroke(Stroke::area(outline, m), false);
                    // Line and fill are one step to undo.
                    if self.drawable_layer().is_some() {
                        let additive = self.set.additive;
                        self.d
                            .frame_for_drawing(li, additive)
                            .strokes
                            .push(Stroke::new(pts, self.set.radius, m, true));
                    }
                } else {
                    self.add_stroke(Stroke::new(pts, self.set.radius, m, cyclic), false);
                }
            }
            Gesture::BoxSelect { a, b } => {
                if a.distance(b) < 8.0 {
                    let c = self.to_canvas(a);
                    match self.hit(c.0, c.1, true) {
                        Some((li, si)) => self.select_one(li, si, self.shift),
                        None if !self.shift => self.select_all(false),
                        None => {}
                    }
                } else {
                    let (p, q) = (self.to_canvas(a), self.to_canvas(b));
                    let r = draw::Rect {
                        x0: p.0.min(q.0),
                        y0: p.1.min(q.1),
                        x1: p.0.max(q.0),
                        y1: p.1.max(q.1),
                    };
                    let extend = self.shift;
                    self.each_editable(|_, v| {
                        for s in v.iter_mut() {
                            let inside = s
                                .points
                                .iter()
                                .any(|p| p.x >= r.x0 && p.x <= r.x1 && p.y >= r.y0 && p.y <= r.y1);
                            if inside {
                                s.selected = true;
                            } else if !extend {
                                s.selected = false;
                            }
                        }
                    });
                }
                let n = self.selection_count();
                self.status = if n == 0 {
                    "Nothing selected".into()
                } else {
                    format!("{n} selected")
                };
            }
            Gesture::Tap { at, moved } => {
                if moved < 14.0 {
                    self.tap_action(at);
                }
            }
            Gesture::Transform { moved, .. } => {
                if moved {
                    self.changed();
                } else {
                    self.undo.pop();
                }
            }
        }
    }

    /// Stops what is in progress without keeping it.
    fn cancel(&mut self) {
        let Some(a) = self.active.take() else {
            return;
        };
        match a.gesture {
            Gesture::Erase { changed, .. } => {
                if let Some(d) = self.undo.pop() {
                    if changed {
                        self.d = d;
                    }
                }
            }
            Gesture::Transform { base, .. } => {
                self.d = *base;
                self.undo.pop();
            }
            _ => {}
        }
    }

    fn select_one(&mut self, li: usize, si: usize, toggle: bool) {
        if !toggle {
            self.select_all(false);
        }
        let f = self.d.frame;
        if let Some(k) = self.d.layers[li].key_at(f) {
            if let Some(s) = self.d.layers[li]
                .frames
                .get_mut(&k)
                .and_then(|fr| fr.strokes.get_mut(si))
            {
                s.selected = !toggle || !s.selected;
            }
        }
        self.d.active_layer = li;
    }

    fn erase_at(&mut self, c: (f32, f32)) -> bool {
        let r = self.set.erase_radius;
        let whole = self.set.erase_strokes;
        let mut changed = false;
        self.each_editable(|_, v| {
            if whole {
                let n = v.len();
                v.retain(|s| s.distance(c.0, c.1, false) > r);
                changed |= v.len() != n;
            } else {
                changed |= draw::erase_points(v, c.0, c.1, r);
            }
        });
        changed
    }

    fn tap_action(&mut self, at: Pos2) {
        let c = self.to_canvas(at);
        match self.set.tool {
            Tool::Fill => self.bucket(c),
            Tool::Eyedropper => match self.hit(c.0, c.1, false) {
                Some((li, si)) => {
                    let s = &self.d.layers[li].frame_at(self.d.frame).unwrap().strokes[si];
                    self.d.active_material = s.material.min(self.d.materials.len() - 1);
                    self.status = format!("Picked \"{}\"", self.d.material(s.material).name);
                }
                None => self.status = "No stroke there.".into(),
            },
            Tool::Polyline => {
                let tol = 16.0;
                if let (Some(first), Some(last)) = (self.poly.first(), self.poly.last()) {
                    let fs = self.to_screen(first.x, first.y);
                    let ls = self.to_screen(last.x, last.y);
                    if self.poly.len() >= 3 && fs.distance(at) < tol {
                        self.finish_poly(true);
                        return;
                    }
                    if ls.distance(at) < tol {
                        self.finish_poly(false);
                        return;
                    }
                } else if self.drawable_layer().is_none() {
                    return;
                }
                self.poly.push(Point::new(c.0, c.1, 1.0));
                self.status =
                    "Tap more points. Tap the last point to finish, the first to close.".into();
            }
            _ => {}
        }
    }

    fn finish_poly(&mut self, closed: bool) {
        let pts = std::mem::take(&mut self.poly);
        if pts.len() < 2 {
            return;
        }
        let m = self.d.active_material;
        if closed && self.set.shape_fill {
            let outline = pts.iter().map(|p| (p.x, p.y)).collect();
            self.add_stroke(Stroke::area(outline, m), false);
            if let Some(li) = self.drawable_layer() {
                let additive = self.set.additive;
                self.d
                    .frame_for_drawing(li, additive)
                    .strokes
                    .push(Stroke::new(pts, self.set.radius, m, true));
            }
        } else {
            self.add_stroke(Stroke::new(pts, self.set.radius, m, closed), false);
        }
    }

    /// The fill bucket at canvas point `c`.
    fn bucket(&mut self, c: (f32, f32)) {
        let Some(li) = self.drawable_layer() else {
            return;
        };
        // Tapping an existing fill on this layer recolors it.
        let frame = self.d.frame;
        if let Some(fr) = self.d.layers[li].frame_at(frame) {
            if let Some(si) = fr
                .strokes
                .iter()
                .rposition(|s| s.is_fill && s.distance(c.0, c.1, true) == 0.0)
            {
                if fr.strokes[si].material != self.d.active_material {
                    self.push_undo();
                    let additive = self.set.additive;
                    let m = self.d.active_material;
                    if let Some(s) = self.d.frame_for_drawing(li, additive).strokes.get_mut(si) {
                        s.material = m;
                    }
                    self.changed();
                    self.status = "Recolored".into();
                }
                return;
            }
        }
        let materials = self.d.materials.clone();
        let lines: Vec<&Stroke> = self
            .d
            .visible_strokes()
            .into_iter()
            .map(|(_, s)| s)
            .filter(|s| {
                materials
                    .get(s.material)
                    .is_some_and(|m| s.paints(m).1.is_some())
            })
            .collect();
        let mut area = draw::Rect {
            x0: 0.0,
            y0: 0.0,
            x1: self.d.width as f32,
            y1: self.d.height as f32,
        };
        for s in &lines {
            if let Some(b) = s.bounds() {
                area.union(b);
            }
        }
        let area = area.grow(8.0);
        if c.0 < area.x0 || c.1 < area.y0 || c.0 > area.x1 || c.1 > area.y1 {
            return;
        }
        match draw::fill_area(&lines, area, c.0, c.1, self.set.fill_gap, 360_000) {
            Some(outline) => {
                let s = Stroke::area(outline, self.d.active_material);
                self.add_stroke(s, true);
                self.status = "Filled".into();
            }
            None => {
                self.status =
                    "That area is not closed. Close the gap or raise \"Close gaps\".".into();
            }
        }
    }

    // ------------------------------------------------------------------
    // Input

    fn input(&mut self, ctx: &egui::Context, response: &egui::Response, layer: egui::LayerId) {
        let rect = self.canvas_rect;
        let now = ctx.input(|i| i.time);
        let valid = |p: Pos2| rect.contains(p) && ctx.layer_id_at(p).is_none_or(|l| l == layer);

        // --- Apple Pencil
        for s in pen::drain(ctx.zoom_factor()) {
            self.pen_seen_at = now;
            let pen_active = self
                .active
                .as_ref()
                .is_some_and(|a| a.source == Source::Pen);
            match s.phase {
                PenPhase::Hover => self.hover = Some(s.pos),
                PenPhase::Down => {
                    self.hover = None;
                    if valid(s.pos) {
                        self.pen_used = true;
                        self.begin(Source::Pen, s.pos, s.pressure, now);
                    }
                }
                PenPhase::Move if pen_active => self.feed(s.pos, s.pressure),
                PenPhase::Up if pen_active => {
                    self.feed(s.pos, s.pressure);
                    self.end();
                    self.hover = Some(s.pos);
                }
                _ => {}
            }
        }
        if now - self.pen_seen_at > 3.0 && self.touch_seen_at > self.pen_seen_at {
            self.hover = None;
        }

        // --- Fingers
        let touches: Vec<(egui::TouchId, egui::TouchPhase, Pos2)> = ctx.input(|i| {
            i.events
                .iter()
                .filter_map(|e| match e {
                    egui::Event::Touch { id, phase, pos, .. } => Some((*id, *phase, *pos)),
                    _ => None,
                })
                .collect()
        });
        if !touches.is_empty() {
            self.touch_seen_at = now;
        }
        for (id, phase, pos) in touches {
            if pen::is_ignored_touch(id) {
                continue;
            }
            let finger_active = self
                .active
                .as_ref()
                .is_some_and(|a| a.source == Source::Finger(id.0));
            match phase {
                egui::TouchPhase::Start => {
                    if !valid(pos) || pen::is_down() {
                        continue;
                    }
                    self.fingers.insert(id.0, Finger { pos, start: pos });
                    let n = self.fingers.len();
                    if n == 1 {
                        self.tap = Some(Tap {
                            t0: now,
                            fingers: 1,
                            moved: false,
                        });
                        if !self.pen_used && self.active.is_none() {
                            self.begin(Source::Finger(id.0), pos, 1.0, now);
                        }
                    } else {
                        // A second finger: this is navigation, not drawing.
                        if let Some(a) = &self.active {
                            if matches!(a.source, Source::Finger(_)) {
                                if now - a.t0 < 0.35 {
                                    self.cancel();
                                } else {
                                    self.end();
                                }
                            }
                        }
                        if let Some(t) = &mut self.tap {
                            t.fingers = t.fingers.max(n);
                        }
                    }
                }
                egui::TouchPhase::Move => {
                    if let Some(f) = self.fingers.get_mut(&id.0) {
                        f.pos = pos;
                        if f.pos.distance(f.start) > 14.0 {
                            if let Some(t) = &mut self.tap {
                                t.moved = true;
                            }
                        }
                    }
                    if finger_active {
                        self.feed(pos, 1.0);
                    }
                }
                egui::TouchPhase::End | egui::TouchPhase::Cancel => {
                    if finger_active {
                        if phase == egui::TouchPhase::End {
                            self.feed(pos, 1.0);
                            self.end();
                        } else {
                            self.cancel();
                        }
                    }
                    self.fingers.remove(&id.0);
                    if self.fingers.is_empty() {
                        if let Some(t) = self.tap.take() {
                            if !t.moved && now - t.t0 < 0.4 {
                                match t.fingers {
                                    2 => self.do_undo(),
                                    3 => self.do_redo(),
                                    _ => {}
                                }
                            }
                        }
                    }
                }
            }
        }
        // Two fingers: pan and zoom.
        if self.fingers.len() >= 2 {
            let mut ids: Vec<&u64> = self.fingers.keys().collect();
            ids.sort();
            let (a, b) = (self.fingers[ids[0]].pos, self.fingers[ids[1]].pos);
            let c = a.lerp(b, 0.5);
            let dist = a.distance(b).max(1.0);
            if let Some((pc, pd)) = self.pinch {
                self.pan += c - pc;
                self.zoom_at(c, dist / pd);
            }
            self.pinch = Some((c, dist));
        } else {
            self.pinch = None;
        }

        // --- Mouse and trackpad
        let touch_recent = !self.fingers.is_empty()
            || ctx.input(|i| i.any_touches())
            || now - self.pen_seen_at < 0.6
            || now - self.touch_seen_at < 0.6;
        if !touch_recent {
            if response.hovered() {
                self.hover = response.hover_pos();
            } else if self.active.is_none() {
                self.hover = None;
            }
            let (pressed, released, pos) = ctx.input(|i| {
                (
                    i.pointer.primary_pressed(),
                    i.pointer.primary_released(),
                    i.pointer.interact_pos(),
                )
            });
            let mouse_active = self
                .active
                .as_ref()
                .is_some_and(|a| a.source == Source::Mouse);
            if let Some(p) = pos {
                if pressed && response.hovered() && valid(p) {
                    self.begin(Source::Mouse, p, 1.0, now);
                } else if mouse_active {
                    self.feed(p, 1.0);
                    if released {
                        self.end();
                    }
                }
            } else if mouse_active && released {
                self.end();
            }
            if response.dragged_by(egui::PointerButton::Middle)
                || response.dragged_by(egui::PointerButton::Secondary)
            {
                self.pan += response.drag_delta();
            }
        }
        if response.hovered() {
            let (scroll, zoom, hover) =
                ctx.input(|i| (i.smooth_scroll_delta, i.zoom_delta(), i.pointer.hover_pos()));
            let at = hover.unwrap_or(rect.center());
            if (zoom - 1.0).abs() > 1e-4 {
                self.zoom_at(at, zoom);
            } else if scroll.y.abs() > 0.0 {
                self.zoom_at(at, (scroll.y * 0.0025).exp());
            }
            if scroll.x.abs() > 0.0 {
                self.pan.x += scroll.x;
            }
        }
    }

    // ------------------------------------------------------------------
    // Canvas

    /// The drawing area (center of the screen). Returns its rectangle.
    pub fn canvas(&mut self, ui: &mut egui::Ui) -> Rect {
        let rect = ui.max_rect();
        self.canvas_rect = rect;
        if self.fit {
            self.apply_fit();
        }
        let response = ui.interact(rect, egui::Id::unique("canvas2d"), Sense::click_and_drag());
        let ctx = ui.ctx().clone();
        self.input(&ctx, &response, ui.layer_id());
        let painter = ui.painter_at(rect);
        self.paint(&painter, rect);
        rect
    }

    fn paint(&mut self, painter: &egui::Painter, rect: Rect) {
        painter.rect_filled(rect, 0.0, Color32::from_gray(34));
        let frame_rect = Rect::from_two_pos(
            self.to_screen(0.0, 0.0),
            self.to_screen(self.d.width as f32, self.d.height as f32),
        );
        painter.rect_filled(
            frame_rect.translate(Vec2::new(0.0, 6.0)).expand(2.0),
            4.0,
            Color32::from_black_alpha(90),
        );
        let bg = self.d.background;
        painter.rect_filled(
            frame_rect,
            0.0,
            Color32::from_rgba_unmultiplied(bg[0], bg[1], bg[2], bg[3]),
        );

        let center = self.center();
        let (w2, h2, zoom) = (
            self.d.width as f32 * 0.5,
            self.d.height as f32 * 0.5,
            self.zoom,
        );
        let map =
            move |x: f32, y: f32| Pos2::new(center.x + (x - w2) * zoom, center.y + (y - h2) * zoom);
        let materials = self.d.materials.clone();
        let frame = self.d.frame;
        let onion = self.d.onion && self.playing.is_none();
        let (before, after) = (self.d.onion_before, self.d.onion_after);
        let mut mesh = egui::Mesh::default();
        let mut outlines: Vec<Vec<Pos2>> = Vec::new();
        for l in &mut self.d.layers {
            if !l.visible {
                continue;
            }
            let opacity = l.opacity;
            if onion && l.onion {
                let shown = l.key_at(frame);
                let prev: Vec<i32> = l
                    .frames
                    .range(..shown.unwrap_or(frame))
                    .rev()
                    .take(before as usize)
                    .map(|(k, _)| *k)
                    .collect();
                let next: Vec<i32> = l
                    .frames
                    .range(frame + 1..)
                    .take(after as usize)
                    .map(|(k, _)| *k)
                    .collect();
                for (keys, tint) in [
                    (prev, Color32::from_rgb(60, 190, 110)),
                    (next, Color32::from_rgb(80, 140, 255)),
                ] {
                    for (n, k) in keys.iter().enumerate() {
                        let fade = 0.35 / (n as f32 + 1.0);
                        if let Some(fr) = l.frames.get_mut(k) {
                            for s in &mut fr.strokes {
                                let m = materials
                                    .get(s.material)
                                    .cloned()
                                    .unwrap_or_else(|| materials[0].clone());
                                add_stroke_mesh(
                                    &mut mesh,
                                    s,
                                    &m,
                                    opacity * fade,
                                    Some(tint),
                                    &map,
                                    zoom,
                                );
                            }
                        }
                    }
                }
            }
            let Some(k) = l.key_at(frame) else { continue };
            let Some(fr) = l.frames.get_mut(&k) else {
                continue;
            };
            for s in &mut fr.strokes {
                let m = materials
                    .get(s.material)
                    .cloned()
                    .unwrap_or_else(|| materials[0].clone());
                add_stroke_mesh(&mut mesh, s, &m, opacity, None, &map, zoom);
                if s.selected && !l.locked {
                    let mut v: Vec<Pos2> = s.points.iter().map(|p| map(p.x, p.y)).collect();
                    if s.cyclic {
                        if let Some(f) = v.first().copied() {
                            v.push(f);
                        }
                    }
                    outlines.push(v);
                }
            }
        }
        // What is being drawn right now.
        let am = self.d.material(self.d.active_material).clone();
        let preview = match self.active.as_ref().map(|a| &a.gesture) {
            Some(Gesture::Draw { pts, .. }) => {
                Some(Stroke::new(pts.clone(), self.set.radius, 0, false))
            }
            Some(Gesture::Shape { a, b }) => {
                let (pts, cyclic) = shape_points(self.set.tool, *a, *b);
                Some(Stroke::new(pts, self.set.radius, 0, cyclic))
            }
            _ => None,
        };
        if let Some(mut s) = preview {
            if s.cyclic && self.set.shape_fill {
                let mut f = Stroke::area(s.points.iter().map(|p| (p.x, p.y)).collect(), 0);
                add_stroke_mesh(&mut mesh, &mut f, &am, 1.0, None, &map, zoom);
            }
            add_stroke_mesh(&mut mesh, &mut s, &am, 1.0, None, &map, zoom);
        }
        if !self.poly.is_empty() {
            let mut pts = self.poly.clone();
            if let Some(h) = self.hover {
                let c = self.to_canvas(h);
                pts.push(Point::new(c.0, c.1, 1.0));
            }
            let mut s = Stroke::new(pts, self.set.radius, 0, false);
            add_stroke_mesh(&mut mesh, &mut s, &am, 0.8, None, &map, zoom);
        }
        painter.add(egui::Shape::mesh(mesh));
        for p in &self.poly {
            painter.circle_stroke(map(p.x, p.y), 5.0, EStroke::new(1.5, ORANGE));
        }

        // Selection.
        for v in outlines {
            painter.add(egui::Shape::line(v, EStroke::new(1.5, ORANGE)));
        }
        if let Some(b) = self.selection_bounds() {
            let r = Rect::from_two_pos(map(b.x0, b.y0), map(b.x1, b.y1)).expand(4.0);
            painter.add(egui::Shape::dashed_line(
                &[
                    r.left_top(),
                    r.right_top(),
                    r.right_bottom(),
                    r.left_bottom(),
                    r.left_top(),
                ],
                EStroke::new(1.0, ORANGE.gamma_multiply(0.8)),
                6.0,
                4.0,
            ));
            if matches!(self.set.tool, Tool::Rotate | Tool::Scale) {
                let (cx, cy) = b.center();
                painter.circle_stroke(map(cx, cy), 5.0, EStroke::new(1.5, ORANGE));
            }
        }
        if let Some(Gesture::BoxSelect { a, b }) = self.active.as_ref().map(|a| &a.gesture) {
            let r = Rect::from_two_pos(*a, *b);
            painter.rect_filled(r, 0.0, ORANGE.gamma_multiply(0.08));
            painter.rect_stroke(r, 0.0, EStroke::new(1.0, ORANGE), egui::StrokeKind::Inside);
        }
        painter.rect_stroke(
            frame_rect,
            0.0,
            EStroke::new(1.0, Color32::from_white_alpha(40)),
            egui::StrokeKind::Outside,
        );

        // Brush outline.
        if let Some(h) = self.hover.filter(|h| rect.contains(*h)) {
            let r = match self.set.tool {
                Tool::Draw => Some(self.set.radius * self.zoom),
                Tool::Erase => Some(self.set.erase_radius * self.zoom),
                _ => None,
            };
            if let Some(r) = r {
                painter.circle_stroke(
                    h,
                    r.max(2.0),
                    EStroke::new(1.0, Color32::from_white_alpha(170)),
                );
                painter.circle_stroke(
                    h,
                    r.max(2.0) + 1.0,
                    EStroke::new(1.0, Color32::from_black_alpha(90)),
                );
            }
        }

        // Frame number while playing / when not on a keyframe.
        let label = format!("Frame {}", self.d.frame);
        painter.text(
            rect.right_bottom() - Vec2::new(12.0, 10.0),
            Align2::RIGHT_BOTTOM,
            label,
            FontId::proportional(13.0),
            Color32::from_white_alpha(140),
        );
    }

    // ------------------------------------------------------------------
    // Panels

    /// Tool buttons, floating on the left of the canvas.
    pub fn toolbar(&mut self, ctx: &egui::Context, canvas: Rect) {
        egui::Area::new(egui::Id::unique("tools2d"))
            .fixed_pos(canvas.left_top() + Vec2::new(10.0, 10.0))
            .order(egui::Order::Foreground)
            .show(ctx, |ui| {
                egui::Frame::new()
                    .fill(glass::PANEL)
                    .stroke(EStroke::new(1.0, Color32::from_white_alpha(16)))
                    .corner_radius(14)
                    .inner_margin(6)
                    .shadow(egui::epaint::Shadow {
                        offset: [0, 4],
                        blur: 16,
                        spread: 0,
                        color: Color32::from_black_alpha(70),
                    })
                    .show(ui, |ui| {
                        let size = if canvas.height() > 700.0 { 52.0 } else { 44.0 };
                        let rows = 7;
                        ui.horizontal(|ui| {
                            ui.spacing_mut().item_spacing = Vec2::splat(4.0);
                            for col in 0..2 {
                                ui.vertical(|ui| {
                                    ui.spacing_mut().item_spacing = Vec2::splat(4.0);
                                    for (tool, icon, name, hint) in
                                        Tool::ALL.iter().skip(col * rows).take(rows)
                                    {
                                        if glass::button(
                                            ui,
                                            *icon,
                                            name,
                                            self.set.tool == *tool,
                                            Vec2::splat(size),
                                        )
                                        .on_hover_text(*hint)
                                        .clicked()
                                        {
                                            self.set_tool(*tool);
                                        }
                                    }
                                });
                            }
                        });
                    });
            });
    }

    /// The row under the menus: undo, current color and the tool's main settings.
    pub fn header_row(&mut self, ui: &mut egui::Ui) {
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
        let m = self.d.material(self.d.active_material).clone();
        swatch(ui, &m, true, 26.0);
        ui.label(egui::RichText::new(&m.name).strong());
        ui.add_space(4.0);
        match self.set.tool {
            Tool::Draw | Tool::Line | Tool::Arc | Tool::Box | Tool::Circle | Tool::Polyline => {
                ui.label("Size");
                ui.add(
                    egui::Slider::new(&mut self.set.radius, 0.5..=120.0)
                        .logarithmic(true)
                        .max_decimals(1),
                );
                if self.set.tool == Tool::Draw {
                    if glass::chip(ui, None, "Pressure", self.set.pressure).clicked() {
                        self.set.pressure = !self.set.pressure;
                    }
                } else if glass::chip(ui, Some(Icon::Bucket), "Filled", self.set.shape_fill)
                    .on_hover_text("Closed shapes get a fill in the color's fill (or line) color")
                    .clicked()
                {
                    self.set.shape_fill = !self.set.shape_fill;
                }
                if self.set.tool == Tool::Polyline && !self.poly.is_empty() {
                    if glass::chip(ui, None, "Done", false).clicked() {
                        self.finish_poly(false);
                    }
                    if self.poly.len() >= 3 && glass::chip(ui, None, "Close", false).clicked() {
                        self.finish_poly(true);
                    }
                }
            }
            Tool::Erase => {
                ui.label("Size");
                ui.add(
                    egui::Slider::new(&mut self.set.erase_radius, 1.0..=200.0)
                        .logarithmic(true)
                        .max_decimals(0),
                );
                if glass::chip(ui, None, "Whole strokes", self.set.erase_strokes).clicked() {
                    self.set.erase_strokes = !self.set.erase_strokes;
                }
            }
            Tool::Fill => {
                ui.label("Close gaps");
                ui.add(egui::Slider::new(&mut self.set.fill_gap, 0.0..=80.0).max_decimals(0));
            }
            Tool::Select | Tool::Move | Tool::Rotate | Tool::Scale => {
                let n = self.selection_count();
                ui.label(format!("{n} selected"));
                if glass::chip_enabled(ui, Some(Icon::Duplicate), "", false, n > 0)
                    .on_hover_text("Duplicate (Ctrl+D)")
                    .clicked()
                {
                    self.duplicate_selected();
                }
                if glass::chip_enabled(ui, Some(Icon::Delete), "", false, n > 0)
                    .on_hover_text("Delete (X)")
                    .clicked()
                {
                    self.delete_selected();
                }
            }
            Tool::Eyedropper => {
                ui.weak("Tap a stroke to use its color.");
            }
        }
        ui.add_space(4.0);
        if glass::chip(ui, Some(Icon::Layers), "Panel", self.set.show_panel).clicked() {
            self.set.show_panel = !self.set.show_panel;
        }
    }

    pub fn edit_menu(&mut self, ui: &mut egui::Ui) {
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
            self.select_all(true);
            ui.close();
        }
        if ui.button("Select none").clicked() {
            self.select_all(false);
            ui.close();
        }
        ui.separator();
        self.selection_actions(ui);
    }

    fn selection_actions(&mut self, ui: &mut egui::Ui) {
        let any = self.selection_count() > 0;
        let item = |ui: &mut egui::Ui, label: &str| {
            let r = ui.add_enabled(any, egui::Button::new(label)).clicked();
            if r {
                ui.close();
            }
            r
        };
        if item(ui, "Duplicate") {
            self.duplicate_selected();
        }
        if item(ui, "Delete") {
            self.delete_selected();
        }
        if item(ui, "Flip horizontally") {
            self.flip_selected(true);
        }
        if item(ui, "Flip vertically") {
            self.flip_selected(false);
        }
        if item(ui, "Use the current color") {
            let m = self.d.active_material;
            self.edit_selected("Color changed", |s| s.material = m);
        }
        if item(ui, "Use the current size") {
            let r = self.set.radius;
            self.edit_selected("Size changed", |s| s.radius = r);
        }
        if item(ui, "Smooth") {
            self.edit_selected("Smoothed", |s| {
                draw::smooth(&mut s.points, 0.5, 3);
                s.changed();
            });
        }
        if item(ui, "Simplify") {
            self.edit_selected("Simplified", |s| {
                s.points = draw::simplify(&s.points, 1.5);
                s.changed();
            });
        }
        if item(ui, "Close / open") {
            self.edit_selected("Closed / opened", |s| {
                s.cyclic = !s.cyclic;
                s.changed();
            });
        }
        if item(ui, "Bring to front") {
            self.arrange_selected(true);
        }
        if item(ui, "Send to back") {
            self.arrange_selected(false);
        }
        if item(ui, "Move to layer above") {
            self.move_selected_to_layer(true);
        }
        if item(ui, "Move to layer below") {
            self.move_selected_to_layer(false);
        }
    }

    /// Export entries for the File menu.
    pub fn export_menu(&mut self, ui: &mut egui::Ui) {
        if ui.button("Export picture (PNG)").clicked() {
            self.export_png(false);
            ui.close();
        }
        if ui.button("Export picture, transparent (PNG)").clicked() {
            self.export_png(true);
            ui.close();
        }
        if ui.button("Export animation (animated PNG)").clicked() {
            self.export_apng();
            ui.close();
        }
        if ui.button("Export vector picture (SVG)").clicked() {
            let svg = draw::to_svg(&mut self.d, false);
            self.status = crate::io::save_file("drawing.svg", svg.as_bytes()).unwrap_or_else(|e| e);
            ui.close();
        }
        if ui.button("Export vector animation (SVG)").clicked() {
            let svg = draw::to_svg(&mut self.d, true);
            self.status =
                crate::io::save_file("animation.svg", svg.as_bytes()).unwrap_or_else(|e| e);
            ui.close();
        }
    }

    pub fn new_drawing(&mut self) {
        self.cancel();
        self.push_undo();
        let keep = (self.d.width, self.d.height, self.d.fps);
        self.d = Drawing {
            width: keep.0,
            height: keep.1,
            fps: keep.2,
            ..Default::default()
        };
        self.fit = true;
        self.changed();
        self.status = "New drawing (undo brings the old one back)".into();
    }

    fn export_png(&mut self, transparent: bool) {
        let frame = self.d.frame;
        let (w, h, px) = draw::render_rgba(&mut self.d, frame, 1.0, transparent);
        self.status = match super::encode_png(w, h, &px) {
            Ok(bytes) => crate::io::save_file("drawing.png", &bytes).unwrap_or_else(|e| e),
            Err(e) => format!("PNG failed: {e}"),
        };
    }

    fn export_apng(&mut self) {
        self.status = match draw::to_apng(&mut self.d, 1280) {
            Ok(bytes) => crate::io::save_file("animation.png", &bytes).unwrap_or_else(|e| e),
            Err(e) => format!("Animation export failed: {e}"),
        };
    }

    /// The panel on the right: colors, layers, selection, canvas.
    pub fn side_panel(&mut self, ui: &mut egui::Ui) {
        egui::ScrollArea::vertical().show(ui, |ui| {
            ui.add_space(6.0);
            egui::CollapsingHeader::new(egui::RichText::new("Colors").strong())
                .default_open(true)
                .show(ui, |ui| self.colors_ui(ui));
            egui::CollapsingHeader::new(egui::RichText::new("Layers").strong())
                .default_open(true)
                .show(ui, |ui| self.layers_ui(ui));
            egui::CollapsingHeader::new(egui::RichText::new("Brush").strong())
                .default_open(false)
                .show(ui, |ui| {
                    ui.horizontal(|ui| {
                        ui.label("Size");
                        ui.add(
                            egui::Slider::new(&mut self.set.radius, 0.5..=120.0).logarithmic(true),
                        );
                    });
                    ui.horizontal(|ui| {
                        ui.label("Smoothing");
                        ui.add(egui::Slider::new(&mut self.set.smoothing, 0.0..=1.0));
                    });
                    ui.checkbox(&mut self.set.pressure, "Pencil pressure changes the width");
                    ui.checkbox(&mut self.set.shape_fill, "Shapes are filled");
                    ui.horizontal(|ui| {
                        ui.label("Fill: close gaps");
                        ui.add(egui::Slider::new(&mut self.set.fill_gap, 0.0..=80.0));
                    });
                    ui.horizontal(|ui| {
                        ui.label("Eraser size");
                        ui.add(egui::Slider::new(&mut self.set.erase_radius, 1.0..=200.0));
                    });
                    ui.checkbox(&mut self.set.erase_strokes, "Eraser takes whole strokes");
                });
            if self.selection_count() > 0 {
                egui::CollapsingHeader::new(egui::RichText::new("Selection").strong())
                    .default_open(true)
                    .show(ui, |ui| self.selection_actions(ui));
            }
            egui::CollapsingHeader::new(egui::RichText::new("Animation").strong())
                .default_open(false)
                .show(ui, |ui| {
                    egui::Grid::new("anim2d").num_columns(2).show(ui, |ui| {
                        ui.label("Frames per second");
                        ui.add(egui::DragValue::new(&mut self.d.fps).range(1..=120));
                        ui.end_row();
                        ui.label("Start");
                        let end = self.d.end;
                        ui.add(egui::DragValue::new(&mut self.d.start).range(-10000..=end));
                        ui.end_row();
                        ui.label("End");
                        let start = self.d.start;
                        ui.add(egui::DragValue::new(&mut self.d.end).range(start..=100000));
                        ui.end_row();
                        ui.label("Onion: frames before");
                        ui.add(egui::DragValue::new(&mut self.d.onion_before).range(0..=10));
                        ui.end_row();
                        ui.label("Onion: frames after");
                        ui.add(egui::DragValue::new(&mut self.d.onion_after).range(0..=10));
                        ui.end_row();
                    });
                    ui.checkbox(&mut self.d.onion, "Onion skin (see the frames around)");
                    ui.checkbox(
                        &mut self.set.additive,
                        "Additive drawing (new keyframes start with the frame before)",
                    );
                    ui.checkbox(&mut self.set.ease, "Inbetweens ease in and out");
                });
            egui::CollapsingHeader::new(egui::RichText::new("Canvas").strong())
                .default_open(false)
                .show(ui, |ui| {
                    ui.horizontal(|ui| {
                        ui.label("Size");
                        ui.add(egui::DragValue::new(&mut self.d.width).range(16..=8192));
                        ui.label("×");
                        ui.add(egui::DragValue::new(&mut self.d.height).range(16..=8192));
                    });
                    ui.horizontal_wrapped(|ui| {
                        for (name, w, h) in [
                            ("HD 16:9", 1920, 1080),
                            ("Square", 1080, 1080),
                            ("Story 9:16", 1080, 1920),
                            ("A4", 2480, 3508),
                            ("4:3", 1600, 1200),
                        ] {
                            if ui.button(name).clicked() {
                                self.d.width = w;
                                self.d.height = h;
                                self.fit = true;
                            }
                        }
                    });
                    ui.horizontal(|ui| {
                        ui.label("Background");
                        color_edit(ui, &mut self.d.background);
                    });
                    if ui.button("Fit to screen").clicked() {
                        self.fit = true;
                    }
                });
            ui.add_space(20.0);
        });
    }

    fn colors_ui(&mut self, ui: &mut egui::Ui) {
        ui.horizontal_wrapped(|ui| {
            ui.spacing_mut().item_spacing = Vec2::splat(6.0);
            for i in 0..self.d.materials.len() {
                let m = self.d.materials[i].clone();
                if swatch(ui, &m, i == self.d.active_material, 30.0)
                    .on_hover_text(&m.name)
                    .clicked()
                {
                    self.d.active_material = i;
                }
            }
            if ui.button("+").on_hover_text("New color").clicked() {
                self.add_material();
            }
        });
        ui.add_space(4.0);
        let i = self.d.active_material;
        let before = self.d.materials[i].clone();
        let m = &mut self.d.materials[i];
        ui.horizontal(|ui| {
            ui.label("Name");
            ui.add(egui::TextEdit::singleline(&mut m.name).desired_width(140.0));
        });
        ui.horizontal(|ui| {
            let mut on = m.stroke.is_some();
            if ui.checkbox(&mut on, "Line").changed() {
                m.stroke = on.then(|| m.fill.unwrap_or([0, 0, 0, 255]));
            }
            if let Some(c) = &mut m.stroke {
                color_edit(ui, c);
            }
        });
        ui.horizontal(|ui| {
            let mut on = m.fill.is_some();
            if ui.checkbox(&mut on, "Fill").changed() {
                m.fill = on.then(|| m.stroke.unwrap_or([200, 200, 200, 255]));
            }
            if let Some(c) = &mut m.fill {
                color_edit(ui, c);
            }
        });
        if *m != before {
            self.changed();
        }
        if self.d.materials.len() > 1
            && ui
                .small_button("Delete this color")
                .on_hover_text("Strokes using it get the first color")
                .clicked()
        {
            self.delete_material();
        }
    }

    fn layers_ui(&mut self, ui: &mut egui::Ui) {
        let n = self.d.layers.len();
        for li in (0..n).rev() {
            let active = li == self.d.active_layer;
            ui.horizontal(|ui| {
                let l = &mut self.d.layers[li];
                if ui
                    .add(icon_toggle("👁", l.visible))
                    .on_hover_text("Show / hide")
                    .clicked()
                {
                    l.visible = !l.visible;
                    self.edits += 1;
                }
                if ui
                    .add(icon_toggle(if l.locked { "🔒" } else { "🔓" }, l.locked))
                    .on_hover_text("Lock / unlock")
                    .clicked()
                {
                    l.locked = !l.locked;
                    self.edits += 1;
                }
                let l = &mut self.d.layers[li];
                if let Some((ri, text)) = &mut self.rename {
                    if *ri == li {
                        let r = ui.add(egui::TextEdit::singleline(text).desired_width(110.0));
                        if r.lost_focus() {
                            if !text.trim().is_empty() {
                                l.name = text.trim().to_string();
                                self.edits += 1;
                            }
                            self.rename = None;
                        } else {
                            r.request_focus();
                        }
                        return;
                    }
                }
                let r = ui.add(
                    egui::Button::new(egui::RichText::new(&l.name).strong())
                        .selected(active)
                        .min_size(Vec2::new(120.0, 28.0)),
                );
                if r.clicked() {
                    self.d.active_layer = li;
                }
                if r.double_clicked() || r.secondary_clicked() || r.long_touched() {
                    self.rename = Some((li, l.name.clone()));
                }
                let l = &mut self.d.layers[li];
                if ui
                    .add(icon_toggle("◎", l.onion))
                    .on_hover_text("Onion skin for this layer")
                    .clicked()
                {
                    l.onion = !l.onion;
                }
            });
        }
        let li = self.d.active_layer;
        ui.horizontal(|ui| {
            ui.label("Opacity");
            if ui
                .add(egui::Slider::new(&mut self.d.layers[li].opacity, 0.0..=1.0))
                .changed()
            {
                self.edits += 1;
            }
        });
        ui.horizontal_wrapped(|ui| {
            if ui.button("Add").clicked() {
                self.add_layer();
            }
            if ui.add_enabled(n > 1, egui::Button::new("Delete")).clicked() {
                self.delete_layer();
            }
            if ui.button("Duplicate").clicked() {
                self.duplicate_layer();
            }
            if ui
                .add_enabled(li + 1 < n, egui::Button::new("Up"))
                .clicked()
            {
                self.move_layer(true);
            }
            if ui.add_enabled(li > 0, egui::Button::new("Down")).clicked() {
                self.move_layer(false);
            }
            if ui
                .add_enabled(li > 0, egui::Button::new("Merge down"))
                .clicked()
            {
                self.merge_down();
            }
        });
        ui.weak("Double-tap a name (or long press) to rename it.");
    }

    /// The timeline at the bottom: playback, keyframes of every layer, onion skin.
    pub fn timeline(&mut self, ui: &mut egui::Ui) {
        let now = ui.ctx().input(|i| i.time);
        ui.add_space(4.0);
        ui.horizontal_wrapped(|ui| {
            ui.spacing_mut().item_spacing = Vec2::new(5.0, 5.0);
            if glass::chip(ui, Some(Icon::PrevKey), "", false)
                .on_hover_text("Previous keyframe (↓)")
                .clicked()
            {
                self.jump_key(false);
            }
            if glass::chip(ui, None, "‹", false).on_hover_text("Previous frame (←)").clicked() {
                self.set_frame(self.d.frame - 1);
            }
            let playing = self.playing.is_some();
            if glass::chip(
                ui,
                Some(if playing { Icon::Stop } else { Icon::Play }),
                if playing { "Stop" } else { "Play" },
                playing,
            )
            .on_hover_text("Play / stop (Space)")
            .clicked()
            {
                self.toggle_play(now);
            }
            if glass::chip(ui, None, "›", false).on_hover_text("Next frame (→)").clicked() {
                self.set_frame(self.d.frame + 1);
            }
            if glass::chip(ui, Some(Icon::NextKey), "", false)
                .on_hover_text("Next keyframe (↑)")
                .clicked()
            {
                self.jump_key(true);
            }
            let mut f = self.d.frame;
            if ui
                .add(egui::DragValue::new(&mut f).prefix("Frame "))
                .changed()
            {
                self.set_frame(f);
            }
            ui.separator();
            if glass::chip(ui, Some(Icon::Keyframe), "Key", false)
                .on_hover_text("New keyframe here with a copy of what you see (I)")
                .clicked()
            {
                self.insert_key(false);
            }
            if glass::chip(ui, Some(Icon::Add), "Blank", false)
                .on_hover_text("New empty keyframe here")
                .clicked()
            {
                self.insert_key(true);
            }
            if glass::chip(ui, Some(Icon::Delete), "", false)
                .on_hover_text("Delete the keyframe shown on the active layer")
                .clicked()
            {
                self.delete_key();
            }
            if glass::chip(ui, Some(Icon::Interpolate), "Inbetween", false)
                .on_hover_text("Make the frames between this keyframe and the next (strokes are matched in drawing order)")
                .clicked()
            {
                self.interpolate();
            }
            if glass::chip(ui, Some(Icon::Onion), "Onion", self.d.onion)
                .on_hover_text("Onion skin: see the keyframes before (green) and after (blue)")
                .clicked()
            {
                self.d.onion = !self.d.onion;
            }
            if glass::chip(ui, None, "Additive", self.set.additive)
                .on_hover_text("Drawing on a new frame starts with a copy of the frame before")
                .clicked()
            {
                self.set.additive = !self.set.additive;
            }
            ui.label("FPS");
            ui.add(egui::DragValue::new(&mut self.d.fps).range(1..=120));
            ui.label("End");
            let start = self.d.start;
            ui.add(egui::DragValue::new(&mut self.d.end).range(start..=100000));
        });
        ui.add_space(2.0);
        self.timeline_grid(ui);
    }

    fn timeline_grid(&mut self, ui: &mut egui::Ui) {
        let rect = ui.available_rect_before_wrap();
        if rect.height() < 30.0 {
            return;
        }
        let response = ui.interact(rect, egui::Id::unique("tl_grid"), Sense::click_and_drag());
        let painter = ui.painter_at(rect);
        let names_w = 130.0;
        let ruler_h = 20.0;
        let row_h = 24.0;
        let cells = Rect::from_min_max(Pos2::new(rect.min.x + names_w, rect.min.y), rect.max);
        let total = self.d.frames_total();
        let cell_w = ((cells.width() - 8.0) / total as f32).clamp(8.0, 36.0);
        let visible = ((cells.width() / cell_w).floor() as i32).max(1);
        // Keep the current frame in view.
        if self.d.frame < self.tl_first {
            self.tl_first = self.d.frame;
        } else if self.d.frame >= self.tl_first + visible {
            self.tl_first = self.d.frame - visible + 1;
        }
        if cell_w * total as f32 <= cells.width() {
            self.tl_first = self.d.start;
        }
        let rows_fit = (((rect.height() - ruler_h) / row_h).floor() as usize).max(1);
        let n = self.d.layers.len();
        self.tl_row = self.tl_row.min(n.saturating_sub(rows_fit));
        if response.hovered() {
            let d = ui.ctx().input(|i| i.smooth_scroll_delta);
            if d.x.abs() > 0.5 {
                self.tl_first -= (d.x / cell_w).round() as i32;
            }
            if d.y.abs() > 0.5 && n > rows_fit {
                let r = self.tl_row as i32 - (d.y / row_h).round() as i32;
                self.tl_row = r.clamp(0, (n - rows_fit) as i32) as usize;
            }
        }
        let (first, top_row) = (self.tl_first, self.tl_row);
        let x_of = |f: i32| cells.min.x + (f - first) as f32 * cell_w;
        let frame_at = |x: f32| first + ((x - cells.min.x) / cell_w).floor() as i32;
        // Row i (0 = top) shows layer n-1-i-tl_row.
        let layer_at = |y: f32| -> Option<usize> {
            if y < rect.min.y + ruler_h {
                return None;
            }
            let i = ((y - rect.min.y - ruler_h) / row_h).floor() as usize + top_row;
            (i < n).then(|| n - 1 - i)
        };
        let row_rect = |li: usize| -> Option<Rect> {
            let i = (n - 1 - li).checked_sub(top_row)?;
            let y = rect.min.y + ruler_h + i as f32 * row_h;
            (y < rect.max.y).then(|| {
                Rect::from_min_max(Pos2::new(rect.min.x, y), Pos2::new(rect.max.x, y + row_h))
            })
        };

        // --- Interaction
        if let Some(p) = response.interact_pointer_pos() {
            if response.drag_started() || (response.clicked() && self.tl_drag.is_none()) {
                self.tl_drag = None;
                if p.x < cells.min.x {
                    if let Some(li) = layer_at(p.y) {
                        let r = row_rect(li).unwrap_or(rect);
                        if p.x < r.min.x + 26.0 {
                            self.d.layers[li].visible = !self.d.layers[li].visible;
                        } else if p.x < r.min.x + 50.0 {
                            self.d.layers[li].locked = !self.d.layers[li].locked;
                        } else {
                            self.d.active_layer = li;
                        }
                        self.edits += 1;
                    }
                } else {
                    let f = frame_at(p.x);
                    match layer_at(p.y) {
                        Some(li) if self.d.layers[li].frames.contains_key(&f) => {
                            self.d.active_layer = li;
                            self.tl_drag = Some(TimelineDrag::Key {
                                layer: li,
                                from: f,
                                to: f,
                            });
                            self.set_frame(f);
                        }
                        Some(li) => {
                            self.d.active_layer = li;
                            self.tl_drag = Some(TimelineDrag::Scrub);
                            self.set_frame(f);
                        }
                        None => {
                            self.tl_drag = Some(TimelineDrag::Scrub);
                            self.set_frame(f);
                        }
                    }
                }
            } else if response.dragged() {
                let f = frame_at(p.x);
                match &mut self.tl_drag {
                    Some(TimelineDrag::Scrub) => {
                        if f != self.d.frame {
                            self.set_frame(f);
                        }
                    }
                    Some(TimelineDrag::Key { to, .. }) => *to = f,
                    None => {}
                }
            }
        }
        if !response.dragged() && !response.drag_started() {
            if let Some(TimelineDrag::Key { layer, from, to }) = self.tl_drag.take() {
                if from != to {
                    if self.d.layers[layer].frames.contains_key(&to) {
                        self.status = format!("Frame {to} already has a keyframe.");
                    } else {
                        self.push_undo();
                        let l = &mut self.d.layers[layer];
                        if let Some(fr) = l.frames.remove(&from) {
                            l.frames.insert(to, fr);
                        }
                        self.d.frame = to;
                        self.changed();
                    }
                }
            } else {
                self.tl_drag = None;
            }
        }

        // --- Painting
        painter.rect_filled(rect, 0.0, Color32::from_gray(28));
        painter.rect_filled(
            Rect::from_min_max(rect.min, Pos2::new(rect.max.x, rect.min.y + ruler_h)),
            0.0,
            Color32::from_gray(40),
        );
        // Outside the frame range.
        let (sx, ex) = (x_of(self.d.start), x_of(self.d.end + 1));
        let shade = Color32::from_black_alpha(80);
        if sx > cells.min.x {
            painter.rect_filled(
                Rect::from_min_max(cells.min, Pos2::new(sx, cells.max.y)),
                0.0,
                shade,
            );
        }
        if ex < cells.max.x {
            painter.rect_filled(
                Rect::from_min_max(Pos2::new(ex, cells.min.y), cells.max),
                0.0,
                shade,
            );
        }
        // Ruler.
        let step = [1, 2, 5, 10, 20, 50, 100, 200, 500]
            .into_iter()
            .find(|s| *s as f32 * cell_w >= 28.0)
            .unwrap_or(1000);
        let last = self.tl_first + visible + 1;
        let first_label = self.tl_first.div_euclid(step) * step;
        let mut f = first_label;
        while f <= last {
            let x = x_of(f);
            if x >= cells.min.x {
                painter.line_segment(
                    [
                        Pos2::new(x, rect.min.y + ruler_h - 5.0),
                        Pos2::new(x, rect.max.y),
                    ],
                    EStroke::new(1.0, Color32::from_white_alpha(14)),
                );
                painter.text(
                    Pos2::new(x + 3.0, rect.min.y + 3.0),
                    Align2::LEFT_TOP,
                    f.to_string(),
                    FontId::proportional(11.0),
                    Color32::from_gray(160),
                );
            }
            f += step;
        }
        // Layer rows.
        let moving = match &self.tl_drag {
            Some(TimelineDrag::Key { layer, from, to }) => Some((*layer, *from, *to)),
            _ => None,
        };
        for li in 0..n {
            let Some(r) = row_rect(li) else { continue };
            if li == self.d.active_layer {
                painter.rect_filled(r, 0.0, Color32::from_rgba_unmultiplied(255, 150, 50, 22));
            }
            painter.line_segment(
                [r.left_bottom(), r.right_bottom()],
                EStroke::new(1.0, Color32::from_white_alpha(10)),
            );
            let l = &self.d.layers[li];
            let text_col = if l.visible {
                Color32::from_gray(220)
            } else {
                Color32::from_gray(110)
            };
            painter.text(
                Pos2::new(r.min.x + 13.0, r.center().y),
                Align2::CENTER_CENTER,
                if l.visible { "●" } else { "○" },
                FontId::proportional(12.0),
                text_col,
            );
            painter.text(
                Pos2::new(r.min.x + 38.0, r.center().y),
                Align2::CENTER_CENTER,
                if l.locked { "🔒" } else { "·" },
                FontId::proportional(12.0),
                text_col,
            );
            painter
                .with_clip_rect(Rect::from_min_max(
                    r.min,
                    Pos2::new(cells.min.x - 4.0, r.max.y),
                ))
                .text(
                    Pos2::new(r.min.x + 54.0, r.center().y),
                    Align2::LEFT_CENTER,
                    &l.name,
                    FontId::proportional(13.0),
                    text_col,
                );
            let keys: Vec<i32> = l.frames.keys().copied().collect();
            let cy = r.center().y;
            let clip = painter.with_clip_rect(Rect::from_min_max(
                Pos2::new(cells.min.x, r.min.y),
                Pos2::new(cells.max.x, r.max.y),
            ));
            for (ki, &k) in keys.iter().enumerate() {
                let next = keys.get(ki + 1).copied().unwrap_or(self.d.end + 1);
                let (x0, x1) = (x_of(k) + cell_w * 0.5, x_of(next.max(k + 1)) - cell_w * 0.5);
                if x1 > x0 {
                    clip.line_segment(
                        [Pos2::new(x0, cy), Pos2::new(x1, cy)],
                        EStroke::new(3.0, Color32::from_white_alpha(28)),
                    );
                }
                let ghost = moving.is_some_and(|(ml, mf, _)| ml == li && mf == k);
                let col = if ghost {
                    Color32::from_white_alpha(60)
                } else if l.frames[&k].strokes.is_empty() {
                    Color32::from_gray(150)
                } else {
                    Color32::from_gray(235)
                };
                diamond(
                    &clip,
                    Pos2::new(x_of(k) + cell_w * 0.5, cy),
                    cell_w.min(row_h) * 0.32,
                    col,
                    l.frames[&k].strokes.is_empty(),
                );
            }
            if let Some((ml, _, to)) = moving {
                if ml == li {
                    diamond(
                        &clip,
                        Pos2::new(x_of(to) + cell_w * 0.5, cy),
                        cell_w.min(row_h) * 0.36,
                        ORANGE,
                        false,
                    );
                }
            }
        }
        // Current frame.
        let x = x_of(self.d.frame) + cell_w * 0.5;
        if x >= cells.min.x && x <= cells.max.x {
            painter.line_segment(
                [Pos2::new(x, rect.min.y), Pos2::new(x, rect.max.y)],
                EStroke::new(1.5, glass::ACCENT),
            );
            let label = self.d.frame.to_string();
            let tag = Rect::from_center_size(
                Pos2::new(x, rect.min.y + ruler_h * 0.5),
                Vec2::new(10.0 + 7.0 * label.len() as f32, ruler_h - 3.0),
            );
            painter.rect_filled(tag, 4.0, glass::ACCENT);
            painter.text(
                tag.center(),
                Align2::CENTER_CENTER,
                label,
                FontId::proportional(11.5),
                Color32::WHITE,
            );
        }
        painter.line_segment(
            [
                Pos2::new(cells.min.x, rect.min.y),
                Pos2::new(cells.min.x, rect.max.y),
            ],
            EStroke::new(1.0, Color32::from_white_alpha(25)),
        );
        ui.allocate_rect(rect, Sense::hover());
    }
}

// ----------------------------------------------------------------------
// Helpers

fn shape_points(tool: Tool, a: (f32, f32), b: (f32, f32)) -> (Vec<Point>, bool) {
    let p = |x: f32, y: f32| Point::new(x, y, 1.0);
    let seg = |from: (f32, f32), to: (f32, f32), out: &mut Vec<Point>| {
        let len = ((to.0 - from.0).powi(2) + (to.1 - from.1).powi(2)).sqrt();
        let n = (len / 12.0).ceil().clamp(1.0, 200.0) as usize;
        for k in 0..n {
            let t = k as f32 / n as f32;
            out.push(p(
                from.0 + (to.0 - from.0) * t,
                from.1 + (to.1 - from.1) * t,
            ));
        }
    };
    match tool {
        Tool::Line => {
            let mut v = Vec::new();
            seg(a, b, &mut v);
            v.push(p(b.0, b.1));
            (v, false)
        }
        Tool::Box => {
            let mut v = Vec::new();
            let c = [(a.0, a.1), (b.0, a.1), (b.0, b.1), (a.0, b.1)];
            for i in 0..4 {
                seg(c[i], c[(i + 1) % 4], &mut v);
            }
            (v, true)
        }
        Tool::Circle => {
            let (cx, cy) = ((a.0 + b.0) * 0.5, (a.1 + b.1) * 0.5);
            let (rx, ry) = ((b.0 - a.0).abs() * 0.5, (b.1 - a.1).abs() * 0.5);
            let n = ((rx + ry) * 0.25).clamp(24.0, 160.0) as usize;
            let v = (0..n)
                .map(|k| {
                    let t = k as f32 / n as f32 * std::f32::consts::TAU;
                    p(cx + rx * t.cos(), cy + ry * t.sin())
                })
                .collect();
            (v, true)
        }
        _ => {
            // Arc: a quarter ellipse bending away from the straight line.
            let ctrl = (b.0, a.1);
            let n = 40;
            let v = (0..=n)
                .map(|k| {
                    let t = k as f32 / n as f32;
                    let u = 1.0 - t;
                    p(
                        u * u * a.0 + 2.0 * u * t * ctrl.0 + t * t * b.0,
                        u * u * a.1 + 2.0 * u * t * ctrl.1 + t * t * b.1,
                    )
                })
                .collect();
            (v, false)
        }
    }
}

fn to_color(c: draw::Color, opacity: f32, tint: Option<Color32>) -> Color32 {
    let a = (c[3] as f32 * opacity).round().clamp(0.0, 255.0) as u8;
    match tint {
        Some(t) => Color32::from_rgba_unmultiplied(t.r(), t.g(), t.b(), a),
        None => Color32::from_rgba_unmultiplied(c[0], c[1], c[2], a),
    }
}

/// Adds a stroke to an egui mesh in screen space, with soft (anti-aliased) line edges.
#[allow(clippy::needless_range_loop)]
fn add_stroke_mesh(
    mesh: &mut egui::Mesh,
    s: &mut Stroke,
    m: &Material,
    opacity: f32,
    tint: Option<Color32>,
    map: &impl Fn(f32, f32) -> Pos2,
    zoom: f32,
) {
    let (fill, line) = s.paints(m);
    if let Some(fc) = fill.filter(|_| s.points.len() >= 3) {
        let color = to_color(fc, opacity, tint);
        let base = mesh.vertices.len() as u32;
        for p in &s.points {
            mesh.colored_vertex(map(p.x, p.y), color);
        }
        for t in s.fill_triangles().iter() {
            mesh.add_triangle(base + t[0], base + t[1], base + t[2]);
        }
    }
    let Some(lc) = line else { return };
    let color = to_color(lc, opacity, tint);
    let clear = Color32::TRANSPARENT;
    let pts: Vec<(Pos2, f32)> = s
        .points
        .iter()
        .map(|p| {
            (
                map(p.x, p.y),
                (draw::width_at(s.radius, p.pressure) * zoom).max(0.4),
            )
        })
        .collect();
    let n = pts.len();
    if n == 0 {
        return;
    }
    let feather = 0.6;
    let disc = |mesh: &mut egui::Mesh, c: Pos2, r: f32| {
        let seg = ((r.sqrt() * 5.0) as u32).clamp(8, 40);
        let base = mesh.vertices.len() as u32;
        mesh.colored_vertex(c, color);
        let ri = (r - feather).max(0.0);
        for k in 0..seg {
            let a = k as f32 / seg as f32 * std::f32::consts::TAU;
            let d = Vec2::new(a.cos(), a.sin());
            mesh.colored_vertex(c + d * ri, color);
            mesh.colored_vertex(c + d * (r + feather), clear);
        }
        for k in 0..seg {
            let (i0, o0) = (base + 1 + k * 2, base + 2 + k * 2);
            let (i1, o1) = (base + 1 + (k + 1) % seg * 2, base + 2 + (k + 1) % seg * 2);
            mesh.add_triangle(base, i0, i1);
            mesh.add_triangle(i0, o0, i1);
            mesh.add_triangle(i1, o0, o1);
        }
    };
    if n == 1 {
        disc(mesh, pts[0].0, pts[0].1);
        return;
    }
    let closed = s.cyclic && n >= 3;
    let get = |i: isize| -> (Pos2, f32) {
        let i = if closed {
            i.rem_euclid(n as isize) as usize
        } else {
            i.clamp(0, n as isize - 1) as usize
        };
        pts[i]
    };
    let count = if closed { n + 1 } else { n };
    let base = mesh.vertices.len() as u32;
    for i in 0..count as isize {
        let (p, r) = get(i);
        let t = get(i + 1).0 - get(i - 1).0;
        let t = if t.length() < 1e-4 {
            Vec2::X
        } else {
            t.normalized()
        };
        let nrm = Vec2::new(-t.y, t.x);
        let ri = (r - feather).max(0.0);
        mesh.colored_vertex(p + nrm * (r + feather), clear);
        mesh.colored_vertex(p + nrm * ri, color);
        mesh.colored_vertex(p - nrm * ri, color);
        mesh.colored_vertex(p - nrm * (r + feather), clear);
    }
    for i in 0..count as u32 - 1 {
        let a = base + i * 4;
        let b = a + 4;
        for k in 0..3 {
            mesh.add_triangle(a + k, a + k + 1, b + k);
            mesh.add_triangle(a + k + 1, b + k + 1, b + k);
        }
    }
    for i in 0..n {
        let corner = if (i == 0 || i == n - 1) && !closed {
            true
        } else {
            let (a, p, b) = (get(i as isize - 1).0, pts[i].0, get(i as isize + 1).0);
            let (u, v) = (p - a, b - p);
            u.length() > 1e-4
                && v.length() > 1e-4
                && u.normalized().dot(v.normalized()) < 0.85
                && pts[i].1 > 1.5
        };
        if corner {
            disc(mesh, pts[i].0, pts[i].1);
        }
    }
}

/// A small frameless toggle: bright when on, dim when off.
fn icon_toggle(text: &str, on: bool) -> egui::Button<'static> {
    let color = if on {
        Color32::from_gray(230)
    } else {
        Color32::from_gray(95)
    };
    egui::Button::new(egui::RichText::new(text.to_owned()).color(color))
        .frame(false)
        .min_size(Vec2::new(28.0, 28.0))
}

fn diamond(painter: &egui::Painter, c: Pos2, r: f32, col: Color32, hollow: bool) {
    let pts = vec![
        c + Vec2::new(0.0, -r),
        c + Vec2::new(r, 0.0),
        c + Vec2::new(0.0, r),
        c + Vec2::new(-r, 0.0),
    ];
    if hollow {
        painter.add(egui::Shape::closed_line(pts, EStroke::new(1.5, col)));
    } else {
        painter.add(egui::Shape::convex_polygon(
            pts,
            col,
            EStroke::new(1.0, Color32::from_black_alpha(120)),
        ));
    }
}

/// A round color swatch: the fill color inside, the line color as a ring.
fn swatch(ui: &mut egui::Ui, m: &Material, selected: bool, size: f32) -> egui::Response {
    let (rect, response) = ui.allocate_exact_size(Vec2::splat(size), Sense::click());
    let p = ui.painter();
    let c = rect.center();
    let r = size * 0.5 - 2.0;
    if selected {
        p.circle_stroke(c, r + 1.5, EStroke::new(2.0, ORANGE));
    }
    let col = |c: draw::Color| Color32::from_rgba_unmultiplied(c[0], c[1], c[2], c[3]);
    match (m.stroke, m.fill) {
        (Some(s), Some(f)) => {
            p.circle_filled(c, r - 1.0, col(f));
            p.circle_stroke(c, r - 3.0, EStroke::new(4.0, col(s)));
        }
        (Some(s), None) => {
            p.circle_filled(c, r - 1.0, col(s));
        }
        (None, Some(f)) => {
            p.circle_filled(c, r - 1.0, col(f));
            p.circle_stroke(c, r - 1.0, EStroke::new(1.0, Color32::from_white_alpha(70)));
        }
        (None, None) => {
            p.circle_stroke(c, r - 1.0, EStroke::new(1.0, Color32::from_gray(120)));
        }
    }
    if m.stroke.is_none() && m.fill.is_some() {
        // Mark fill-only colors with a small bucket dot.
        p.circle_filled(
            c + Vec2::new(r * 0.55, r * 0.55),
            3.0,
            Color32::from_gray(30),
        );
    }
    response
}

fn color_edit(ui: &mut egui::Ui, c: &mut draw::Color) -> bool {
    let mut col = Color32::from_rgba_unmultiplied(c[0], c[1], c[2], c[3]);
    let changed = ui.color_edit_button_srgba(&mut col).changed();
    if changed {
        *c = col.to_srgba_unmultiplied();
    }
    changed
}

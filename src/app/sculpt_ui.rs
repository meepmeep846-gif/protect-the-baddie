//! Sculpt mode: input handling (Apple Pencil, fingers, mouse), strokes and the sculpt UI.
//!
//! On an iPad the pencil sculpts and fingers navigate: one finger orbits, two fingers pan, zoom
//! and twist, a two-finger tap undoes and a three-finger tap redoes. A palm resting on the screen
//! while the pencil is down is ignored. Holding the on-screen Smooth or Invert button with a
//! finger changes what the pencil does while it is held.

use std::f32::consts::PI;

use egui::{Color32, Pos2, Rect, Stroke as EStroke, TouchPhase, Vec2 as EVec2};
use glam::{Vec2, Vec3};

use super::{
    to_pos, to_vec2, Finger, Mode, PolyforgeApp, QuickButton, SculptStroke, StrokeSource,
    TapGesture,
};
use crate::camera::ViewInfo;
use crate::pen::{self, PenPhase};
use crate::scene::Modifiers;
use crate::sculpt::{Brush, Dab, SculptSession};

use super::glass::Icon;

pub(super) fn brush_icon(b: Brush) -> Icon {
    match b {
        Brush::Draw => Icon::Draw,
        Brush::Clay => Icon::Clay,
        Brush::Inflate => Icon::Inflate,
        Brush::Smooth => Icon::Smooth,
        Brush::Flatten => Icon::Flatten,
        Brush::Pinch => Icon::Pinch,
        Brush::Crease => Icon::Crease,
        Brush::Grab => Icon::Grab,
        Brush::SnakeHook => Icon::Snake,
        Brush::Mask => Icon::Mask,
    }
}

pub(super) fn brush_caption(b: Brush) -> &'static str {
    match b {
        Brush::SnakeHook => "Snake",
        other => other.name(),
    }
}

/// Meshes up to this many faces can be subdivided once more.
const MAX_SUBDIVIDE_FACES: usize = 100_000;

impl PolyforgeApp {
    // ------------------------------------------------------------------
    // Entering and keeping the session in step with the scene

    pub(super) fn enter_sculpt(&mut self) {
        let Some(id) = self.scene.active else {
            self.status = "Select an object first.".into();
            return;
        };
        self.scene.selected.insert(id);
        let prep = self
            .scene
            .get(id)
            .is_some_and(|o| o.modifiers.any() || !o.smooth);
        if prep {
            // Sculpting works on the real surface: bake modifiers in and shade smooth.
            self.push_undo();
            if let Some(o) = self.scene.active_object_mut() {
                if o.modifiers.any() {
                    o.mesh = o.evaluated_mesh();
                    o.modifiers = Modifiers::default();
                }
                o.smooth = true;
            }
        }
        self.mode = Mode::Sculpt;
        self.sculpt = None;
        self.stroke = None;
        let faces = self.scene.get(id).map_or(0, |o| o.mesh.faces.len());
        self.status = if faces < 3000 {
            "Sculpt Mode: this mesh has little detail. Tap \"Divide\" (left) a few times, or add a Sculpt Ball.".into()
        } else {
            "Sculpt Mode: sculpt with the Apple Pencil; one finger orbits, two fingers pan and zoom, two-finger tap = undo.".into()
        };
    }

    /// Makes sure the session matches the active object. Returns false when sculpting is not
    /// possible (then the app falls back to Object Mode).
    pub(super) fn sync_sculpt(&mut self) -> bool {
        let Some(o) = self.scene.active_object() else {
            self.mode = Mode::Object;
            self.sculpt = None;
            self.stroke = None;
            return false;
        };
        let rebuild = match &self.sculpt {
            Some(s) => s.object != o.id || !s.matches(&o.mesh),
            None => true,
        };
        if rebuild {
            self.sculpt = Some(SculptSession::new(o.id, &o.mesh));
            self.stroke = None;
        } else if self.sculpt_reload {
            if let Some(s) = self.sculpt.as_mut() {
                s.reload_positions(&o.mesh);
            }
        }
        self.sculpt_reload = false;
        true
    }

    /// Subdivides the sculpted mesh for more detail.
    pub(super) fn sculpt_subdivide(&mut self, smooth: bool) {
        self.end_stroke();
        let Some(o) = self.scene.active_object() else {
            return;
        };
        if o.mesh.faces.len() > MAX_SUBDIVIDE_FACES {
            self.status =
                "The mesh is already very dense: subdividing again would be too slow.".into();
            return;
        }
        self.push_undo();
        if let Some(o) = self.scene.active_object_mut() {
            if smooth {
                o.mesh = o.mesh.catmull_clark();
            } else {
                let all = (0..o.mesh.positions.len() as u32).collect();
                o.mesh.subdivide_selected(&all);
            }
            let n = o.mesh.faces.len();
            self.status = format!("Subdivided: {n} faces");
        }
        self.sculpt = None;
    }

    // ------------------------------------------------------------------
    // Input

    fn quick_index(b: QuickButton) -> usize {
        match b {
            QuickButton::Smooth => 0,
            QuickButton::Invert => 1,
        }
    }

    /// A finger is resting on the quick button.
    fn quick_held(&self, b: QuickButton) -> bool {
        self.quick_rects
            .iter()
            .filter(|(k, _)| *k == b)
            .any(|(_, r)| self.fingers.values().any(|f| r.expand(6.0).contains(f.pos)))
    }

    fn quick_active(&self, b: QuickButton) -> bool {
        self.quick_latched[Self::quick_index(b)] || self.quick_held(b)
    }

    pub(super) fn sculpt_viewport(
        &mut self,
        ui: &mut egui::Ui,
        rect: Rect,
        response: &egui::Response,
        view: &ViewInfo,
        nav_used: bool,
    ) {
        let ctx = ui.ctx().clone();
        let now = ctx.input(|i| i.time);
        let layer = ui.layer_id();
        let (nav_c, nav_r, nav_btns) = Self::nav_layout(rect);
        let valid_start = |p: Pos2| {
            rect.contains(p)
                && p.distance(nav_c) > nav_r + 6.0
                && !nav_btns.iter().any(|r| r.expand(4.0).contains(p))
                && ctx.layer_id_at(p).is_none_or(|l| l == layer)
        };

        // --- Apple Pencil
        let samples = pen::drain(ctx.zoom_factor());
        if !samples.is_empty() {
            self.pen_seen_at = now;
        }
        for s in samples {
            let pen_stroke = matches!(
                self.stroke.as_ref().map(|s| s.source),
                Some(StrokeSource::Pen)
            );
            match s.phase {
                PenPhase::Hover => self.pen_hover = Some(s.pos),
                PenPhase::Down => {
                    self.pen_hover = None;
                    if valid_start(s.pos) {
                        // Palm rejection: fingers on the 3D view stop navigating, and a view
                        // change they made just before the pencil landed is taken back.
                        if let Some((t, cam)) = self.finger_camera.take() {
                            if now - t < 0.6 {
                                self.camera = cam;
                            }
                        }
                        for f in self.fingers.values_mut() {
                            f.valid = false;
                        }
                        self.tap = TapGesture::default();
                        self.end_stroke();
                        self.begin_stroke(StrokeSource::Pen, s.pos, s.pressure, view, now);
                    }
                }
                PenPhase::Move if pen_stroke => self.feed_stroke(s.pos, s.pressure, view),
                PenPhase::Up if pen_stroke => {
                    self.end_stroke();
                    self.pen_hover = Some(s.pos);
                }
                _ => {}
            }
        }
        if now - self.pen_seen_at > 3.0 {
            self.pen_hover = None;
        }

        // --- Fingers
        let touches: Vec<(egui::TouchId, TouchPhase, Pos2, Option<f32>)> = ctx.input(|i| {
            i.events
                .iter()
                .filter_map(|e| match e {
                    egui::Event::Touch {
                        id,
                        phase,
                        pos,
                        force,
                        ..
                    } => Some((*id, *phase, *pos, *force)),
                    _ => None,
                })
                .collect()
        });
        if !touches.is_empty() {
            self.touch_seen_at = now;
        }
        let pen_busy = pen::is_down()
            || matches!(
                self.stroke.as_ref().map(|s| s.source),
                Some(StrokeSource::Pen)
            );
        for (id, phase, pos, force) in touches {
            if pen::is_ignored_touch(id) {
                continue;
            }
            match phase {
                TouchPhase::Start => {
                    let valid = valid_start(pos) && !pen_busy;
                    self.fingers.insert(
                        id.0,
                        Finger {
                            pos,
                            prev: pos,
                            start: pos,
                            t0: now,
                            force: force.unwrap_or(0.0),
                            valid,
                        },
                    );
                    if valid {
                        let n = self.fingers.values().filter(|f| f.valid).count();
                        if n == 1 {
                            self.finger_camera = Some((now, self.camera.clone()));
                        }
                        if !self.tap.active {
                            self.tap = TapGesture {
                                active: true,
                                max_fingers: 0,
                                start: now,
                                moved: false,
                            };
                        }
                        self.tap.max_fingers = self.tap.max_fingers.max(n);
                    }
                }
                TouchPhase::Move => {
                    if let Some(f) = self.fingers.get_mut(&id.0) {
                        f.pos = pos;
                        if let Some(fo) = force {
                            f.force = fo;
                        }
                        if f.valid && f.pos.distance(f.start) > 14.0 {
                            self.tap.moved = true;
                        }
                    }
                }
                TouchPhase::End | TouchPhase::Cancel => {
                    self.fingers.remove(&id.0);
                }
            }
        }
        self.navigate_with_fingers(view, now);

        // --- Mouse / trackpad (desktop)
        let touch_recent = !self.fingers.is_empty()
            || ctx.input(|i| i.any_touches())
            || now - self.pen_seen_at < 0.6
            || now - self.touch_seen_at < 0.6;
        self.mouse_hover = if touch_recent {
            None
        } else {
            response.hover_pos()
        };
        if !touch_recent && !nav_used {
            self.mouse_input(&ctx, response, view, now);
        }
        if response.hovered() && !nav_used {
            let (scroll, zoom) = ctx.input(|i| (i.smooth_scroll_delta, i.zoom_delta()));
            if scroll.y.abs() > 0.0 {
                self.camera.zoom((scroll.y * 0.003).exp());
            }
            if (zoom - 1.0).abs() > 1e-4 && ctx.input(|i| !i.any_touches()) {
                self.camera.zoom(zoom);
            }
        }

        let view = self
            .camera
            .view_info(to_vec2(rect.min), Vec2::new(rect.width(), rect.height()));
        self.paint_3d(ui, rect, &view);
        if self.shot == 0 {
            self.paint_brush_cursor(ui, rect, now);
            self.nav_widgets_paint(ui, rect, &view);
            self.sculpt_quick_bar(&ctx, rect);
        }
    }

    fn navigate_with_fingers(&mut self, view: &ViewInfo, now: f64) {
        let mut valid: Vec<(egui::TouchId, Finger)> = self
            .fingers
            .iter()
            .filter(|(_, f)| f.valid)
            .map(|(id, f)| (egui::TouchId(*id), *f))
            .collect();
        valid.sort_by_key(|(id, _)| id.0);
        let finger_stroke = match self.stroke.as_ref().map(|s| s.source) {
            Some(StrokeSource::Finger(id)) => Some(id),
            _ => None,
        };
        match valid.len() {
            0 => {
                if finger_stroke.is_some() {
                    self.end_stroke();
                }
            }
            1 => {
                let (id, f) = valid[0];
                if finger_stroke == Some(id) {
                    let p = if f.force > 0.0 { f.force } else { 1.0 };
                    self.feed_stroke(f.pos, p, view);
                } else if self.stroke.is_none() && self.brush.finger_sculpt && now - f.t0 > 0.06 {
                    // Wait a moment so a second finger (pan / zoom) is not taken as a stroke;
                    // start on the mesh to sculpt, off it to orbit.
                    if f.prev == f.start && self.hit_under(view, f.start) {
                        self.begin_stroke(StrokeSource::Finger(id), f.start, 1.0, view, now);
                        self.feed_stroke(f.pos, 1.0, view);
                    } else {
                        self.camera
                            .orbit(Vec2::new(f.pos.x - f.prev.x, f.pos.y - f.prev.y));
                    }
                } else if self.stroke.is_none() && !self.brush.finger_sculpt {
                    self.camera
                        .orbit(Vec2::new(f.pos.x - f.prev.x, f.pos.y - f.prev.y));
                }
            }
            _ => {
                if finger_stroke.is_some() {
                    // A second finger arrived: the "stroke" was the start of a gesture.
                    let short = self.stroke.as_ref().is_some_and(|s| now - s.started < 0.35);
                    let pushed = self.stroke.as_ref().is_some_and(|s| s.undo_pushed);
                    self.end_stroke();
                    if short && pushed {
                        self.do_undo();
                        self.redo.clear();
                    }
                }
                let (a, b) = (valid[0].1, valid[1].1);
                let c_prev = (a.prev.to_vec2() + b.prev.to_vec2()) * 0.5;
                let c_now = (a.pos.to_vec2() + b.pos.to_vec2()) * 0.5;
                let d = c_now - c_prev;
                self.camera.pan(Vec2::new(d.x, d.y), view.rect_size.y);
                let (v_prev, v_now) = (b.prev - a.prev, b.pos - a.pos);
                let (l_prev, l_now) = (v_prev.length(), v_now.length());
                if l_prev > 1.0 && l_now > 1.0 {
                    self.camera.zoom(l_now / l_prev);
                    let mut da = v_now.angle() - v_prev.angle();
                    if da > PI {
                        da -= 2.0 * PI;
                    } else if da < -PI {
                        da += 2.0 * PI;
                    }
                    self.camera.yaw += da;
                }
            }
        }
        for f in self.fingers.values_mut() {
            f.prev = f.pos;
        }
        // Multi-finger taps.
        if self.tap.active && !self.fingers.values().any(|f| f.valid) {
            let quick = now - self.tap.start < 0.35 && !self.tap.moved;
            match self.tap.max_fingers {
                2 if quick => self.do_undo(),
                3 if quick => self.do_redo(),
                _ => {}
            }
            self.tap = TapGesture::default();
        }
    }

    fn mouse_input(
        &mut self,
        ctx: &egui::Context,
        response: &egui::Response,
        view: &ViewInfo,
        now: f64,
    ) {
        use super::Drag;
        let pointer = response.interact_pointer_pos().or(response.hover_pos());
        let shift = ctx.input(|i| i.modifiers.shift);
        if response.drag_started() && self.drag.is_none() && self.stroke.is_none() {
            let start = ctx
                .input(|i| i.pointer.press_origin())
                .or(pointer)
                .unwrap_or_default();
            let secondary = response.dragged_by(egui::PointerButton::Secondary);
            let middle = response.dragged_by(egui::PointerButton::Middle);
            if secondary || (middle && shift) {
                self.drag = Some(Drag::Pan);
            } else if middle || !self.hit_under(view, start) {
                self.drag = Some(Drag::Orbit);
            } else {
                self.begin_stroke(StrokeSource::Mouse, start, 1.0, view, now);
            }
        }
        if response.dragged() {
            let d = response.drag_delta();
            match self.drag {
                Some(Drag::Orbit) => self.camera.orbit(Vec2::new(d.x, d.y)),
                Some(Drag::Pan) => self.camera.pan(Vec2::new(d.x, d.y), view.rect_size.y),
                _ => {
                    if let (Some(p), Some(StrokeSource::Mouse)) =
                        (pointer, self.stroke.as_ref().map(|s| s.source))
                    {
                        self.feed_stroke(p, 1.0, view);
                    }
                }
            }
        }
        if response.drag_stopped() {
            self.drag = None;
            if matches!(
                self.stroke.as_ref().map(|s| s.source),
                Some(StrokeSource::Mouse)
            ) {
                self.end_stroke();
            }
        }
        if response.clicked() && self.stroke.is_none() {
            if let Some(p) = pointer {
                if self.hit_under(view, p) {
                    self.begin_stroke(StrokeSource::Mouse, p, 1.0, view, now);
                    self.end_stroke();
                }
            }
        }
    }

    // ------------------------------------------------------------------
    // Strokes

    /// Local ray of the sculpted object for a screen point: (origin, dir, model matrix).
    pub(super) fn local_ray(
        &self,
        view: &ViewInfo,
        screen: Vec2,
    ) -> Option<(Vec3, Vec3, glam::Mat4)> {
        let id = if matches!(self.mode, Mode::Paint | Mode::Weight) {
            self.scene.active?
        } else {
            self.sculpt.as_ref()?.object
        };
        let o = self.scene.get(id)?;
        let m = o.transform.matrix();
        let inv = m.inverse();
        let (ro, rd) = view.ray(screen);
        Some((
            inv.transform_point3(ro),
            inv.transform_vector3(rd).normalize_or_zero(),
            m,
        ))
    }

    fn hit_under(&self, view: &ViewInfo, p: Pos2) -> bool {
        let Some((o, d, _)) = self.local_ray(view, to_vec2(p)) else {
            return false;
        };
        if self.mode == Mode::Paint {
            return self.paint_mesh().is_some_and(|m| m.raycast(o, d).is_some());
        }
        if self.mode == Mode::Weight {
            return self.weight_hit(o, d).is_some();
        }
        self.sculpt
            .as_ref()
            .is_some_and(|s| s.raycast(o, d).is_some())
    }

    fn begin_stroke(
        &mut self,
        source: StrokeSource,
        pos: Pos2,
        pressure: f32,
        view: &ViewInfo,
        now: f64,
    ) {
        let mods = self.ctx_modifiers;
        let mut brush = self.brush.brush;
        let mut invert = self.brush.invert;
        if self.mode == Mode::Paint {
            if self.paint.tool == crate::paint::PaintTool::Sample {
                self.paint_sample(to_vec2(pos), view);
                return;
            }
            // In paint strokes Smooth means soften and Invert the second color.
            brush = if self.paint.tool == crate::paint::PaintTool::Blur {
                Brush::Smooth
            } else {
                Brush::Draw
            };
            invert = false;
        }
        if self.mode == Mode::Weight {
            match self.rig.weight_tool {
                super::rig_ui::WeightTool::Sample => {
                    self.weight_sample(to_vec2(pos), view);
                    return;
                }
                super::rig_ui::WeightTool::Blur => brush = Brush::Smooth,
                super::rig_ui::WeightTool::Draw => brush = Brush::Draw,
            }
            invert = false;
        }
        let smooth_held = self.quick_held(QuickButton::Smooth);
        let invert_held = self.quick_held(QuickButton::Invert);
        if self.quick_active(QuickButton::Smooth) || (source == StrokeSource::Mouse && mods.shift) {
            brush = Brush::Smooth;
        }
        if self.quick_active(QuickButton::Invert) || (source == StrokeSource::Mouse && mods.command)
        {
            invert = !invert;
        }
        // A button held through a stroke is a hold, not a tap: don't toggle it on release.
        if smooth_held {
            self.quick_hold_used[0] = true;
        }
        if invert_held {
            self.quick_hold_used[1] = true;
        }
        let p = to_vec2(pos);
        self.stroke = Some(SculptStroke {
            source,
            brush,
            invert,
            pos: p,
            lazy: p,
            last_dab: Some(p),
            pressure,
            undo_pushed: false,
            started: now,
            grab: None,
            snake: None,
        });
        if brush == Brush::Grab {
            self.grab_begin(p, view);
        } else if brush == Brush::SnakeHook {
            self.snake_begin(p, pressure, view);
        } else {
            self.dab_at(p, pressure, view);
        }
    }

    fn feed_stroke(&mut self, pos: Pos2, pressure: f32, view: &ViewInfo) {
        let radius = self.brush.radius;
        let stabilizer = self.brush.stabilizer.clamp(0.0, 1.0);
        let pr = self.brush.shape_pressure(pressure);
        let Some(st) = self.stroke.as_mut() else {
            return;
        };
        let p = to_vec2(pos);
        st.pos = p;
        st.pressure = pressure;
        // Stabilizer: the brush is pulled along on a string behind the pencil.
        let string = stabilizer * radius * 1.5;
        let d = p - st.lazy;
        if d.length() > string {
            st.lazy = p - d.normalize_or_zero() * string;
        }
        if st.brush == Brush::Grab {
            self.grab_update(view);
            return;
        }
        if st.brush == Brush::SnakeHook {
            self.snake_update(pressure, view);
            return;
        }
        let r_px = if self.brush.pressure_radius {
            radius * pr.max(0.1)
        } else {
            radius
        };
        let spacing = (r_px * 0.12).max(1.5);
        let mut last = st.last_dab.unwrap_or(st.lazy);
        let mut dist = st.lazy.distance(last);
        let mut dabs = Vec::new();
        while dist >= spacing && dabs.len() < 96 {
            let dir = (st.lazy - last) / dist;
            last += dir * spacing;
            dist -= spacing;
            dabs.push(last);
        }
        if !dabs.is_empty() {
            st.last_dab = Some(last);
        }
        for d in dabs {
            self.dab_at(d, pressure, view);
        }
    }

    fn dab_at(&mut self, screen: Vec2, pressure: f32, view: &ViewInfo) {
        if self.mode == Mode::Paint {
            self.paint_dab(screen, pressure, view);
            return;
        }
        if self.mode == Mode::Weight {
            self.weight_dab(screen, pressure, view);
            return;
        }
        let Some((lo, ld, m)) = self.local_ray(view, screen) else {
            return;
        };
        let Some((brush, invert)) = self.stroke.as_ref().map(|s| (s.brush, s.invert)) else {
            return;
        };
        let Some((_, hit, _)) = self.sculpt.as_ref().and_then(|s| s.raycast(lo, ld)) else {
            return;
        };
        let pr = self.brush.shape_pressure(pressure);
        let r_px = if self.brush.pressure_radius {
            self.brush.radius * pr.max(0.1)
        } else {
            self.brush.radius
        };
        let hit_world = m.transform_point3(hit);
        let world_r = view.units_per_point(hit_world) * r_px;
        let local_r = m.inverse().transform_vector3(view.right).length() * world_r;
        let strength = self.brush.strength(brush)
            * if self.brush.pressure_strength {
                pr
            } else {
                1.0
            };
        // Painting a mask does not change the shape, so it needs no undo step.
        if brush != Brush::Mask && !self.stroke.as_ref().is_some_and(|s| s.undo_pushed) {
            self.push_undo();
            if let Some(s) = self.stroke.as_mut() {
                s.undo_pushed = true;
            }
        }
        let dab = Dab {
            center: hit,
            radius: local_r,
            strength,
            view_dir: ld,
            invert,
        };
        let settings = self.brush.clone();
        if let Some(s) = self.sculpt.as_mut() {
            s.apply(brush, dab, &settings);
        }
    }

    fn grab_begin(&mut self, screen: Vec2, view: &ViewInfo) {
        let Some((lo, ld, m)) = self.local_ray(view, screen) else {
            return;
        };
        let Some((_, hit, _)) = self.sculpt.as_ref().and_then(|s| s.raycast(lo, ld)) else {
            return;
        };
        let hit_world = m.transform_point3(hit);
        let world_r = view.units_per_point(hit_world) * self.brush.radius;
        let local_r = m.inverse().transform_vector3(view.right).length() * world_r;
        self.push_undo();
        let settings = self.brush.clone();
        let Some(g) = self
            .sculpt
            .as_mut()
            .map(|s| s.grab_begin(hit, local_r, &settings))
        else {
            return;
        };
        if let Some(st) = self.stroke.as_mut() {
            st.undo_pushed = true;
            st.grab = Some((g, hit_world, screen));
        }
    }

    fn grab_update(&mut self, view: &ViewInfo) {
        let strength = self.brush.strength(Brush::Grab);
        let Some(obj) = self.sculpt.as_ref().map(|s| s.object) else {
            return;
        };
        let Some(m) = self.scene.get(obj).map(|o| o.transform.matrix()) else {
            return;
        };
        let Some(st) = self.stroke.as_ref() else {
            return;
        };
        let Some((g, anchor, start)) = st.grab.as_ref() else {
            return;
        };
        let world = view.screen_delta_to_world(*anchor, st.lazy - *start);
        let local = m.inverse().transform_vector3(world);
        if let Some(s) = self.sculpt.as_mut() {
            s.grab_update(g, local, strength);
        }
    }

    fn snake_begin(&mut self, screen: Vec2, pressure: f32, view: &ViewInfo) {
        let Some((lo, ld, m)) = self.local_ray(view, screen) else {
            return;
        };
        let Some((_, hit, _)) = self.sculpt.as_ref().and_then(|s| s.raycast(lo, ld)) else {
            return;
        };
        let pr = self.brush.shape_pressure(pressure);
        let r_px = if self.brush.pressure_radius {
            self.brush.radius * pr.max(0.1)
        } else {
            self.brush.radius
        };
        let hit_world = m.transform_point3(hit);
        let world_r = view.units_per_point(hit_world) * r_px;
        let local_r = m.inverse().transform_vector3(view.right).length() * world_r;
        self.push_undo();
        if let Some(st) = self.stroke.as_mut() {
            st.undo_pushed = true;
            st.snake = Some((hit, local_r, screen));
        }
    }

    fn snake_update(&mut self, pressure: f32, view: &ViewInfo) {
        let pr = self.brush.shape_pressure(pressure);
        let strength = self.brush.strength(Brush::SnakeHook)
            * if self.brush.pressure_strength {
                pr.max(0.25)
            } else {
                1.0
            };
        let settings = self.brush.clone();
        let Some(obj) = self.sculpt.as_ref().map(|s| s.object) else {
            return;
        };
        let Some(m) = self.scene.get(obj).map(|o| o.transform.matrix()) else {
            return;
        };
        let Some(st) = self.stroke.as_ref() else {
            return;
        };
        let Some((center, radius, last)) = st.snake else {
            return;
        };
        let to = st.lazy;
        if to.distance(last) < 0.5 {
            return;
        }
        let world = view.screen_delta_to_world(m.transform_point3(center), to - last);
        let local = m.inverse().transform_vector3(world);
        let Some(s) = self.sculpt.as_mut() else {
            return;
        };
        s.snake_hook(center, radius, local, strength, &settings);
        if let Some(st) = self.stroke.as_mut() {
            // The tip follows the pencil exactly, even at lower strength.
            st.snake = Some((center + local, radius, to));
        }
    }

    /// Finishes the stroke and stores the sculpted surface in the scene.
    pub(super) fn end_stroke(&mut self) {
        let Some(st) = self.stroke.take() else { return };
        if !st.undo_pushed {
            return;
        }
        if let Some(s) = self.sculpt.as_ref() {
            if let Some(o) = self.scene.objects.iter_mut().find(|o| o.id == s.object) {
                s.write_back(&mut o.mesh);
            }
        }
        self.edit_counter += 1;
        self.busy_until = self.frame_time + 1.5;
    }

    // ------------------------------------------------------------------
    // Drawing

    fn paint_brush_cursor(&self, ui: &egui::Ui, rect: Rect, now: f64) {
        let painter = ui.painter_at(rect);
        let (pos, active) = if let Some(st) = &self.stroke {
            (Some(to_pos(st.lazy)), true)
        } else if self.pen_hover.is_some() && now - self.pen_seen_at < 3.0 {
            (self.pen_hover, false)
        } else {
            (self.mouse_hover, false)
        };
        let Some(pos) = pos else { return };
        let painting = matches!(self.mode, Mode::Paint | Mode::Weight);
        let brush = self.stroke.as_ref().map_or_else(
            || {
                if self.quick_active(QuickButton::Smooth)
                    || (self.mode == Mode::Paint
                        && self.paint.tool == crate::paint::PaintTool::Blur)
                    || (self.mode == Mode::Weight
                        && self.rig.weight_tool == super::rig_ui::WeightTool::Blur)
                {
                    Brush::Smooth
                } else if painting {
                    Brush::Draw
                } else {
                    self.brush.brush
                }
            },
            |s| s.brush,
        );
        let invert = self.stroke.as_ref().map_or_else(
            || (self.brush.invert && !painting) != self.quick_active(QuickButton::Invert),
            |s| s.invert,
        );
        let mut r = self.brush.radius;
        if active && self.brush.pressure_radius {
            if let Some(st) = &self.stroke {
                r *= self.brush.shape_pressure(st.pressure).max(0.1);
            }
        }
        let color = if self.mode == Mode::Weight && brush != Brush::Smooth {
            let [r, g, b] = super::rig_ui::heat(if invert { 0.0 } else { self.rig.weight });
            Color32::from_rgb((r * 255.0) as u8, (g * 255.0) as u8, (b * 255.0) as u8)
        } else if self.mode == Mode::Paint && brush != Brush::Smooth {
            let c = if invert {
                self.paint.color2
            } else {
                self.paint.color
            };
            Color32::from_rgb(
                (c[0].clamp(0.0, 1.0) * 255.0) as u8,
                (c[1].clamp(0.0, 1.0) * 255.0) as u8,
                (c[2].clamp(0.0, 1.0) * 255.0) as u8,
            )
        } else if brush == Brush::Smooth {
            Color32::from_rgb(120, 190, 255)
        } else if invert && brush.can_invert() {
            Color32::from_rgb(255, 110, 110)
        } else {
            Color32::from_rgb(240, 240, 240)
        };
        painter.circle_stroke(pos, r, EStroke::new(2.5, Color32::from_black_alpha(110)));
        painter.circle_stroke(pos, r, EStroke::new(1.3, color));
        painter.circle_filled(pos, 1.8, color);
        if let Some(st) = &self.stroke {
            if st.pos.distance(st.lazy) > 1.0 {
                painter.line_segment(
                    [to_pos(st.lazy), to_pos(st.pos)],
                    EStroke::new(1.0, color.gamma_multiply(0.6)),
                );
            }
        }
    }

    /// Floating controls at the left edge of the 3D view: brush size and strength sliders and the
    /// hold-to-use Smooth / Invert buttons, all within reach of the hand not holding the pencil.
    fn sculpt_quick_bar(&mut self, ctx: &egui::Context, rect: Rect) {
        let mut rects = Vec::new();
        let mut clicked: Vec<QuickButton> = Vec::new();
        egui::Area::new(egui::Id::unique("sculpt_quick_bar"))
            // Below windows such as Render, which can open over it.
            .order(egui::Order::Middle)
            .fixed_pos(Pos2::new(
                if self.toolbar_rect.is_positive() {
                    self.toolbar_rect.right() + 10.0
                } else {
                    rect.left() + 10.0
                },
                rect.top() + 12.0,
            ))
            .show(ctx, |ui| {
                let bg = ui.painter().add(egui::Shape::Noop);
                let inner = egui::Frame::NONE
                    .inner_margin(egui::Margin::same(10))
                    .show(ui, |ui| {
                        ui.spacing_mut().slider_width = (rect.height() * 0.28).clamp(90.0, 220.0);
                        ui.spacing_mut().item_spacing = EVec2::splat(6.0);
                        ui.horizontal(|ui| {
                            ui.vertical(|ui| {
                                ui.small("Size");
                                ui.add(
                                    egui::Slider::new(&mut self.brush.radius, 4.0..=300.0)
                                        .vertical()
                                        .logarithmic(true)
                                        .show_value(false),
                                );
                                ui.small(format!("{:.0}", self.brush.radius));
                            });
                            ui.vertical(|ui| {
                                ui.small("Str.");
                                let painting = self.mode == Mode::Paint;
                                let weighting = self.mode == Mode::Weight;
                                let strength = if weighting {
                                    &mut self.rig.weight_strength
                                } else if painting {
                                    &mut self.paint.strength
                                } else {
                                    self.brush.strength_mut()
                                };
                                ui.add(
                                    egui::Slider::new(strength, 0.0..=1.0)
                                        .vertical()
                                        .show_value(false),
                                );
                                let shown = if weighting {
                                    self.rig.weight_strength
                                } else if painting {
                                    self.paint.strength
                                } else {
                                    self.brush.strength(self.brush.brush)
                                };
                                ui.small(format!("{shown:.2}"));
                            });
                            if self.mode == Mode::Weight {
                                ui.vertical(|ui| {
                                    ui.small("Wt.");
                                    ui.add(
                                        egui::Slider::new(&mut self.rig.weight, 0.0..=1.0)
                                            .vertical()
                                            .show_value(false),
                                    )
                                    .on_hover_text("The weight that Draw paints");
                                    ui.small(format!("{:.2}", self.rig.weight));
                                });
                            }
                        });
                        ui.add_space(4.0);
                        if self.mode == Mode::Paint {
                            // The paint color, within reach.
                            ui.horizontal(|ui| {
                                ui.color_edit_button_rgb(&mut self.paint.color);
                                ui.color_edit_button_rgb(&mut self.paint.color2);
                            });
                        }
                        let painting = self.mode == Mode::Paint;
                        let weighting = self.mode == Mode::Weight;
                        for (b, icon, label, tip) in [
                            (
                                QuickButton::Smooth,
                                Icon::Smooth,
                                if weighting {
                                    "Blur"
                                } else if painting {
                                    "Soften"
                                } else {
                                    "Smooth"
                                },
                                if painting {
                                    "Hold with a finger while painting to soften, or tap to switch on and off. (Shift)"
                                } else {
                                    "Hold with a finger while sculpting to smooth, or tap to switch on and off. (Shift)"
                                },
                            ),
                            (
                                QuickButton::Invert,
                                Icon::Invert,
                                if weighting {
                                    "Erase"
                                } else if painting {
                                    "2nd color"
                                } else {
                                    "Invert"
                                },
                                if painting {
                                    "Hold with a finger to paint with the second color, or tap to switch. (Ctrl)"
                                } else {
                                    "Hold with a finger to sculpt inwards instead of outwards, or tap to switch. (Ctrl)"
                                },
                            ),
                        ] {
                            let on = self.quick_active(b);
                            let r = super::glass::button(ui, icon, label, on, EVec2::new(96.0, 54.0))
                                .on_hover_text(tip);
                            if r.clicked() {
                                clicked.push(b);
                            }
                            rects.push((b, r.rect));
                        }
                    });
                ui.painter()
                    .set(bg, super::glass::panel_shape(inner.response.rect, 20.0));
            });
        self.quick_rects = rects;
        for b in clicked {
            let i = Self::quick_index(b);
            if self.quick_hold_used[i] {
                self.quick_hold_used[i] = false;
            } else {
                self.quick_latched[i] = !self.quick_latched[i];
            }
        }
    }

    // ------------------------------------------------------------------
    // Panels and menus

    pub(super) fn sculpt_menu(&mut self, ui: &mut egui::Ui) {
        for b in Brush::ALL {
            if ui
                .add(egui::Button::selectable(
                    self.brush.brush == b,
                    format!("{} {}", b.icon(), b.name()),
                ))
                .clicked()
            {
                self.brush.brush = b;
                ui.close();
            }
        }
        ui.separator();
        if ui.button("Clear mask").clicked() {
            if let Some(s) = self.sculpt.as_mut() {
                s.clear_mask();
            }
            ui.close();
        }
        if ui.button("Invert mask").clicked() {
            if let Some(s) = self.sculpt.as_mut() {
                s.invert_mask();
            }
            ui.close();
        }
        ui.separator();
        if ui.button("Subdivide (smooth)").clicked() {
            self.sculpt_subdivide(true);
            ui.close();
        }
        if ui.button("Subdivide (keep shape)").clicked() {
            self.sculpt_subdivide(false);
            ui.close();
        }
    }

    /// Mirror toggles and the like for the header row.
    pub(super) fn sculpt_header(&mut self, ui: &mut egui::Ui) {
        for (k, name) in ["Mirror X", "Y", "Z"].iter().enumerate() {
            let icon = (k == 0).then_some(Icon::Mirror);
            if super::glass::chip(ui, icon, name, self.brush.symmetry[k])
                .on_hover_text("Mirror strokes across the object's own axis")
                .clicked()
            {
                self.brush.symmetry[k] = !self.brush.symmetry[k];
            }
        }
        if self.brush.brush.can_invert()
            && super::glass::chip(ui, None, "± Invert", self.brush.invert).clicked()
        {
            self.brush.invert = !self.brush.invert;
        }
    }

    pub(super) fn sculpt_panel(&mut self, ui: &mut egui::Ui) {
        let b = self.brush.brush;
        ui.label(egui::RichText::new(format!("{} {}", b.icon(), b.name())).strong());
        ui.weak(b.tip());
        ui.add(
            egui::Slider::new(&mut self.brush.radius, 4.0..=300.0)
                .logarithmic(true)
                .text("Radius (px)"),
        );
        ui.add(egui::Slider::new(self.brush.strength_mut(), 0.0..=1.0).text("Strength"));
        if b.can_invert() {
            ui.checkbox(
                &mut self.brush.invert,
                "Invert (dig in instead of build up)",
            );
        }
        ui.separator();
        ui.label("Apple Pencil pressure");
        ui.checkbox(
            &mut self.brush.pressure_strength,
            "Pressure controls strength",
        );
        ui.checkbox(&mut self.brush.pressure_radius, "Pressure controls size");
        ui.add(
            egui::Slider::new(&mut self.brush.pressure_curve, 0.3..=3.0)
                .logarithmic(true)
                .text("Firmness"),
        )
        .on_hover_text(
            "Above 1: you need to press harder for full effect. Below 1: a light touch is enough.",
        );
        ui.separator();
        ui.add(egui::Slider::new(&mut self.brush.stabilizer, 0.0..=1.0).text("Stabilizer"))
            .on_hover_text(
                "Smooths out shaky lines: the brush trails behind the pencil on a string.",
            );
        ui.add(egui::Slider::new(&mut self.brush.auto_smooth, 0.0..=1.0).text("Auto smooth"))
            .on_hover_text("Smooths a little with every stroke.");
        ui.horizontal(|ui| {
            ui.label("Mirror");
            for (k, name) in ["X", "Y", "Z"].iter().enumerate() {
                ui.toggle_value(&mut self.brush.symmetry[k], *name);
            }
        });
        ui.checkbox(&mut self.brush.front_only, "Front faces only")
            .on_hover_text("Don't affect the back side of thin parts.");
        ui.checkbox(&mut self.brush.finger_sculpt, "Sculpt with a finger too")
            .on_hover_text(
                "Without an Apple Pencil: one finger sculpts on the model and orbits off it.",
            );
        ui.horizontal(|ui| {
            let has_mask = self.sculpt.as_ref().is_some_and(|s| s.has_mask());
            if ui
                .add_enabled(has_mask, egui::Button::new("Clear mask"))
                .clicked()
            {
                if let Some(s) = self.sculpt.as_mut() {
                    s.clear_mask();
                }
            }
            if ui.button("Invert mask").clicked() {
                if let Some(s) = self.sculpt.as_mut() {
                    s.invert_mask();
                }
            }
        });
        ui.separator();
        if let Some(s) = &self.sculpt {
            ui.weak(format!(
                "Detail: {} vertices, {} faces",
                s.vertex_count(),
                s.face_count()
            ));
        }
        ui.horizontal_wrapped(|ui| {
            if ui
                .button("Subdivide")
                .on_hover_text("Four times the faces, smoothed (Catmull-Clark).")
                .clicked()
            {
                self.sculpt_subdivide(true);
            }
            if ui
                .button("Subdivide (keep shape)")
                .on_hover_text("Four times the faces without smoothing the shape.")
                .clicked()
            {
                self.sculpt_subdivide(false);
            }
        });
    }

    /// Keyboard shortcuts in Sculpt Mode. Returns true if the key was handled (or should be
    /// ignored in this mode).
    pub(super) fn sculpt_key(&mut self, key: egui::Key, mods: egui::Modifiers) -> bool {
        use egui::Key;
        if mods.command {
            return false; // undo, redo, save
        }
        let brush = match key {
            Key::X => Some(Brush::Draw),
            Key::C if mods.shift => Some(Brush::Crease),
            Key::C => Some(Brush::Clay),
            Key::I => Some(Brush::Inflate),
            Key::S => Some(Brush::Smooth),
            Key::T => Some(Brush::Flatten),
            Key::P => Some(Brush::Pinch),
            Key::G => Some(Brush::Grab),
            Key::K => Some(Brush::SnakeHook),
            Key::M => Some(Brush::Mask),
            _ => None,
        };
        if let Some(b) = brush {
            self.brush.brush = b;
            return true;
        }
        match key {
            Key::OpenBracket => {
                self.brush.radius = (self.brush.radius / 1.15).max(4.0);
                true
            }
            Key::CloseBracket => {
                self.brush.radius = (self.brush.radius * 1.15).min(300.0);
                true
            }
            Key::Tab
            | Key::F
            | Key::Period
            | Key::Home
            | Key::H
            | Key::Escape
            | Key::F12
            | Key::Space => false,
            _ => true,
        }
    }
}

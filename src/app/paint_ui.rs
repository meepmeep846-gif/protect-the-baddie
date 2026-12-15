//! Texture Paint mode: painting the active object's texture with the Apple Pencil, a finger or
//! the mouse. Input (pencil, palm rejection, finger navigation, stabilizer, pressure) is shared
//! with Sculpt mode; only what a dab does differs.

use std::sync::Arc;

use glam::Vec2;

use super::{Mode, PolyforgeApp};
use crate::camera::ViewInfo;
use crate::paint::{PaintDab, PaintMesh, PaintTool};
use crate::texture::{self, Pattern};

pub struct PaintState {
    pub tool: PaintTool,
    pub color: [f32; 3],
    pub color2: [f32; 3],
    pub strength: f32,
    pub hardness: f32,
    /// The active object's evaluated mesh prepared for painting: (object, cache key, mesh).
    mesh: Option<(u64, u64, Arc<PaintMesh>)>,
    /// Texels painted since the last frame was drawn: (texture, its revision before the first
    /// of these dabs, its revision after the last, changed rectangle). Lets the GPU copy be
    /// updated in place instead of uploading the whole image every frame.
    dirty: Option<(u64, u64, u64, [u32; 4])>,
}

impl Default for PaintState {
    fn default() -> Self {
        Self {
            tool: PaintTool::Draw,
            color: [0.85, 0.2, 0.15],
            color2: [1.0, 1.0, 1.0],
            strength: 0.8,
            hardness: 0.5,
            mesh: None,
            dirty: None,
        }
    }
}

impl PaintState {
    /// The part of texture `t` painted since the last frame, if that is all that changed.
    pub(super) fn dirty_for(&self, t: &texture::Texture) -> Option<(u64, [u32; 4])> {
        match self.dirty {
            Some((id, since, upto, r)) if id == t.id && upto == t.rev => Some((since, r)),
            _ => None,
        }
    }

    /// Called once the frame has been handed to the renderer.
    pub(super) fn frame_drawn(&mut self) {
        self.dirty = None;
    }
}

impl PolyforgeApp {
    /// Enters Texture Paint: makes sure the model has UVs and a texture to paint on.
    pub(super) fn enter_paint(&mut self) {
        let Some(o) = self.scene.active_object().filter(|o| o.is_mesh()) else {
            self.status = "Select an object to paint.".into();
            return;
        };
        let id = o.id;
        let needs_uvs = !o.mesh.has_uvs();
        let needs_tex = self.scene.texture(o.material.texture).is_none();
        let mut notes = Vec::new();
        if needs_uvs || needs_tex {
            self.push_undo();
        }
        if needs_uvs {
            if let Some(o) = self.scene.get_mut(id) {
                let all: Vec<usize> = (0..o.mesh.faces.len()).collect();
                o.mesh.smart_project(&all, 66.0);
            }
            notes.push("gave it UVs (Smart UV project)");
        }
        if needs_tex {
            let c = self.scene.get(id).map_or([1.0; 3], |o| o.material.color);
            let img = texture::generate(Pattern::Blank, 1024, c, c);
            let tex = self.scene.add_texture("Paint", img);
            if let Some(o) = self.scene.get_mut(id) {
                o.material.texture = Some(tex);
            }
            notes.push("made a blank 1024 px texture in its color");
        }
        self.scene.select_only(id);
        self.mode = Mode::Paint;
        self.paint.mesh = None;
        self.status = if notes.is_empty() {
            "Texture Paint: paint with the pencil, navigate with fingers.".into()
        } else {
            format!("Texture Paint: {}.", notes.join(" and "))
        };
    }

    /// Keeps the paint mesh in step with the object. False when there is nothing to paint.
    pub(super) fn sync_paint(&mut self) -> bool {
        let Some(id) = self.scene.active else {
            return false;
        };
        let ok = self
            .scene
            .get(id)
            .is_some_and(|o| o.is_mesh() && self.scene.texture(o.material.texture).is_some());
        if !ok {
            return false;
        }
        let Some(c) = self.cached(id) else {
            return false;
        };
        let (key, evaluated) = (c.key, c.evaluated.clone());
        if !matches!(&self.paint.mesh, Some((o, k, _)) if *o == id && *k == key) {
            self.paint.mesh = Some((id, key, Arc::new(PaintMesh::new(&evaluated))));
        }
        true
    }

    pub(super) fn paint_mesh(&self) -> Option<Arc<PaintMesh>> {
        let id = self.scene.active?;
        match &self.paint.mesh {
            Some((o, _, m)) if *o == id => Some(m.clone()),
            _ => None,
        }
    }

    /// Picks up the texture's color under a screen point.
    pub(super) fn paint_sample(&mut self, screen: Vec2, view: &ViewInfo) -> bool {
        let Some((lo, ld, _)) = self.local_ray(view, screen) else {
            return false;
        };
        let Some(pm) = self.paint_mesh() else {
            return false;
        };
        let Some((_, _, uv)) = pm.raycast(lo, ld) else {
            return false;
        };
        let Some(t) = self
            .scene
            .active_object()
            .and_then(|o| self.scene.texture(o.material.texture))
        else {
            return false;
        };
        let img = &t.image;
        let x = ((uv.x - uv.x.floor()) * img.w as f32) as usize % img.w as usize;
        let y = (((1.0 - (uv.y - uv.y.floor())) * img.h as f32) as usize).min(img.h as usize - 1);
        let i = (y * img.w as usize + x) * 4;
        self.paint.color = [
            img.rgba[i] as f32 / 255.0,
            img.rgba[i + 1] as f32 / 255.0,
            img.rgba[i + 2] as f32 / 255.0,
        ];
        self.status = "Picked up the color".into();
        true
    }

    /// One dab of paint at a screen point.
    pub(super) fn paint_dab(&mut self, screen: Vec2, pressure: f32, view: &ViewInfo) {
        let Some((lo, ld, m)) = self.local_ray(view, screen) else {
            return;
        };
        let Some(pm) = self.paint_mesh() else { return };
        let Some((_, hit, _)) = pm.raycast(lo, ld) else {
            return;
        };
        let Some(st) = self.stroke.as_ref() else {
            return;
        };
        let blur = st.brush == crate::sculpt::Brush::Smooth;
        let color = if st.invert {
            self.paint.color2
        } else {
            self.paint.color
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
        let strength = self.paint.strength
            * if self.brush.pressure_strength { pr } else { 1.0 }
            // Many dabs overlap along a stroke: each adds a little.
            * 0.35;
        if !self.stroke.as_ref().is_some_and(|s| s.undo_pushed) {
            self.push_undo();
            if let Some(s) = self.stroke.as_mut() {
                s.undo_pushed = true;
            }
        }
        let dab = PaintDab {
            center: hit,
            radius: local_r,
            view_dir: ld,
            color,
            strength,
            hardness: self.paint.hardness,
            blur,
        };
        let Some(tid) = self.scene.active_object().and_then(|o| o.material.texture) else {
            return;
        };
        if let Some(t) = self.scene.texture_mut(tid) {
            let before = t.rev;
            match pm.dab(t.image_mut(), &dab) {
                Some(r) => {
                    self.paint.dirty = Some(match self.paint.dirty {
                        Some((id, since, upto, d)) if id == tid && upto == before => (
                            id,
                            since,
                            t.rev,
                            [
                                d[0].min(r[0]),
                                d[1].min(r[1]),
                                d[2].max(r[2]),
                                d[3].max(r[3]),
                            ],
                        ),
                        _ => (tid, before, t.rev, r),
                    });
                }
                // Nothing was painted: the pixels are as they were.
                None => t.rev = before,
            }
        }
    }

    pub(super) fn paint_menu(&mut self, ui: &mut egui::Ui) {
        for t in PaintTool::ALL {
            if ui
                .add(egui::Button::selectable(self.paint.tool == t, t.name()))
                .clicked()
            {
                self.paint.tool = t;
                ui.close();
            }
        }
        ui.separator();
        if ui.button("Fill the texture with the color").clicked() {
            self.paint_fill();
            ui.close();
        }
        if ui.button("Save texture as PNG").clicked() {
            self.save_texture_png();
            ui.close();
        }
    }

    fn paint_fill(&mut self) {
        let Some(tid) = self.scene.active_object().and_then(|o| o.material.texture) else {
            return;
        };
        self.push_undo();
        let c = self
            .paint
            .color
            .map(|v| (v.clamp(0.0, 1.0) * 255.0).round() as u8);
        if let Some(t) = self.scene.texture_mut(tid) {
            for px in t.image_mut().pixels_mut().chunks_mut(4) {
                px.copy_from_slice(&[c[0], c[1], c[2], 255]);
            }
        }
        self.status = "Filled the texture".into();
    }

    pub(super) fn save_texture_png(&mut self) {
        let Some(t) = self
            .scene
            .active_object()
            .and_then(|o| self.scene.texture(o.material.texture))
        else {
            self.status = "This object has no texture.".into();
            return;
        };
        let name = format!("{}.png", t.name.replace(char::is_whitespace, "_"));
        let bytes = t.image.png();
        self.status = super::io::save_file(&name, &bytes).unwrap_or_else(|e| e);
    }

    pub(super) fn paint_panel(&mut self, ui: &mut egui::Ui) {
        ui.horizontal_wrapped(|ui| {
            for t in PaintTool::ALL {
                if ui
                    .add(egui::Button::selectable(self.paint.tool == t, t.name()))
                    .on_hover_text(t.tip())
                    .clicked()
                {
                    self.paint.tool = t;
                }
            }
        });
        ui.horizontal(|ui| {
            ui.label("Color");
            ui.color_edit_button_rgb(&mut self.paint.color);
            ui.label("2nd");
            ui.color_edit_button_rgb(&mut self.paint.color2);
            if ui
                .button("⇄")
                .on_hover_text("Swap the colors (X)")
                .clicked()
            {
                std::mem::swap(&mut self.paint.color, &mut self.paint.color2);
            }
        });
        ui.horizontal_wrapped(|ui| {
            for c in [
                [0.05, 0.05, 0.05],
                [1.0, 1.0, 1.0],
                [0.85, 0.2, 0.15],
                [0.95, 0.6, 0.15],
                [0.95, 0.85, 0.2],
                [0.3, 0.7, 0.3],
                [0.2, 0.45, 0.9],
                [0.55, 0.3, 0.75],
                [0.55, 0.35, 0.2],
            ] {
                let swatch = egui::Color32::from_rgb(
                    (c[0] * 255.0) as u8,
                    (c[1] * 255.0) as u8,
                    (c[2] * 255.0) as u8,
                );
                let b = egui::Button::new("")
                    .fill(swatch)
                    .min_size(egui::vec2(26.0, 26.0));
                if ui.add(b).clicked() {
                    self.paint.color = c;
                }
            }
        });
        ui.add(
            egui::Slider::new(&mut self.brush.radius, 4.0..=300.0)
                .logarithmic(true)
                .text("Radius (px)"),
        );
        ui.add(egui::Slider::new(&mut self.paint.strength, 0.0..=1.0).text("Strength"));
        ui.add(egui::Slider::new(&mut self.paint.hardness, 0.0..=1.0).text("Hardness"))
            .on_hover_text("0: soft edge, 1: hard edge");
        ui.separator();
        ui.label("Apple Pencil pressure");
        ui.checkbox(
            &mut self.brush.pressure_strength,
            "Pressure controls strength",
        );
        ui.checkbox(&mut self.brush.pressure_radius, "Pressure controls size");
        ui.add(egui::Slider::new(&mut self.brush.stabilizer, 0.0..=1.0).text("Stabilizer"));
        ui.checkbox(&mut self.brush.finger_sculpt, "Paint with a finger too")
            .on_hover_text(
                "Without an Apple Pencil: one finger paints on the model and orbits off it.",
            );
        ui.separator();
        ui.horizontal_wrapped(|ui| {
            if ui
                .button("Fill")
                .on_hover_text("Fill the texture with the color")
                .clicked()
            {
                self.paint_fill();
            }
            if ui.button("Save PNG").clicked() {
                self.save_texture_png();
            }
            if ui.button("UV editor").clicked() {
                self.uv.show_editor = true;
            }
        });
        ui.weak(
            "Hold Soften with a finger to blur, hold 2nd color to paint with the second color.",
        );
    }

    /// Keyboard shortcuts in Texture Paint. Returns true if the key was handled.
    pub(super) fn paint_key(&mut self, key: egui::Key, mods: egui::Modifiers) -> bool {
        use egui::Key;
        if mods.command {
            return false;
        }
        match key {
            Key::D => self.paint.tool = PaintTool::Draw,
            Key::S => self.paint.tool = PaintTool::Blur,
            Key::E => self.paint.tool = PaintTool::Sample,
            Key::X => std::mem::swap(&mut self.paint.color, &mut self.paint.color2),
            Key::OpenBracket => self.brush.radius = (self.brush.radius / 1.15).max(4.0),
            Key::CloseBracket => self.brush.radius = (self.brush.radius * 1.15).min(300.0),
            // Everything else (Tab, F12, frame selected, undo …) works as usual.
            _ => return false,
        }
        true
    }
}

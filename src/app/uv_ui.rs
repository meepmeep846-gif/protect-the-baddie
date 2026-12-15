//! UVs and textures in the app: the UV menu of Edit mode, the texture part of the material
//! panel, opening images, and the UV editor window.
//!
//! On an iPad the UV editor works with the pencil or one finger (drag the selected faces' UVs)
//! and two fingers (pinch to zoom, drag to pan).

use std::collections::{HashMap, HashSet};

use egui::{Color32, Pos2, Rect, Stroke, Vec2 as EVec2};
use glam::Vec2;

use super::{io, Mode, PolyforgeApp};
use crate::mesh::Mesh;
use crate::texture::{self, Image, Pattern};
use crate::uv::target_faces;

pub struct UvState {
    pub show_editor: bool,
    pattern: Pattern,
    colors: ([f32; 3], [f32; 3]),
    size: u32,
    /// The object an image being opened will go on.
    pub image_target: Option<u64>,
    /// The active mesh as it was last frame in Edit mode, to repair UVs after edits.
    guard: Option<(u64, Mesh)>,
    /// egui copies of scene textures: id -> (rev, handle).
    thumbs: HashMap<u64, (u64, egui::TextureHandle)>,
    /// A thumbnail was left as it was during a stroke: draw once more after the stroke.
    pub thumb_stale: bool,
    zoom: f32,
    pan: EVec2,
    /// Moving UVs in the editor: the last pointer position.
    drag_from: Option<Pos2>,
}

impl Default for UvState {
    fn default() -> Self {
        Self {
            show_editor: false,
            pattern: Pattern::UvGrid,
            colors: texture::default_colors(Pattern::UvGrid),
            size: 1024,
            image_target: None,
            guard: None,
            thumbs: HashMap::new(),
            thumb_stale: false,
            zoom: 0.9,
            pan: EVec2::ZERO,
            drag_from: None,
        }
    }
}

impl PolyforgeApp {
    /// Runs a UV operation on the selected faces (all faces when none are selected).
    fn uv_op(&mut self, label: &str, f: impl FnOnce(&mut Mesh, &[usize])) {
        self.mesh_edit(label, |m, sel, _| {
            let faces = target_faces(m, sel);
            f(m, &faces);
        });
    }

    pub(super) fn uv_unwrap(&mut self) {
        self.uv_op("Unwrapped", |m, faces| m.unwrap(faces));
        self.uv.show_editor = true;
    }

    fn view_proj_for_uv(&self) -> glam::Mat4 {
        let r = self.viewport_rect;
        let (min, size) = if r.is_positive() {
            (
                Vec2::new(r.min.x, r.min.y),
                Vec2::new(r.width(), r.height()),
            )
        } else {
            (Vec2::ZERO, Vec2::new(1000.0, 800.0))
        };
        let model = self
            .scene
            .active_object()
            .map_or(glam::Mat4::IDENTITY, |o| o.transform.matrix());
        self.camera.view_info(min, size).view_proj * model
    }

    /// The UV menu of Edit mode.
    pub(super) fn uv_menu(&mut self, ui: &mut egui::Ui) {
        let mut close = false;
        ui.label(
            egui::RichText::new("Works on the selected faces (all when none are)")
                .small()
                .weak(),
        );
        if ui.button("Unwrap  (U)").clicked() {
            self.uv_unwrap();
            close = true;
        }
        if ui.button("Smart UV project").clicked() {
            self.uv_op("Smart UV project", |m, f| m.smart_project(f, 66.0));
            close = true;
        }
        if ui.button("Cube projection").clicked() {
            self.uv_op("Cube projection", |m, f| m.cube_project(f, 2.0));
            close = true;
        }
        if ui.button("Cylinder projection").clicked() {
            self.uv_op("Cylinder projection", |m, f| m.cylinder_project(f));
            close = true;
        }
        if ui.button("Sphere projection").clicked() {
            self.uv_op("Sphere projection", |m, f| m.sphere_project(f));
            close = true;
        }
        if ui.button("Project from view").clicked() {
            let vp = self.view_proj_for_uv();
            self.uv_op("Projected from view", |m, f| m.view_project(f, vp));
            close = true;
        }
        if ui.button("Reset (each face fills the image)").clicked() {
            self.uv_op("Reset UVs", |m, f| m.reset_uvs(f));
            close = true;
        }
        ui.separator();
        if ui.button("Mark seam").clicked() {
            self.mesh_edit("Marked seam", |m, sel, _| {
                m.mark_seams(sel, true);
            });
            close = true;
        }
        if ui.button("Clear seam").clicked() {
            self.mesh_edit("Cleared seam", |m, sel, _| {
                m.mark_seams(sel, false);
            });
            close = true;
        }
        ui.separator();
        if ui.button("UV editor…").clicked() {
            self.uv.show_editor = true;
            close = true;
        }
        if close {
            ui.close();
        }
    }

    /// Keeps UVs in step with edits that change faces (extrude, delete, flip …).
    pub(super) fn uv_guard(&mut self) {
        let id = match (self.mode, self.scene.active) {
            (Mode::Edit, Some(id)) => id,
            _ => {
                self.uv.guard = None;
                return;
            }
        };
        let Some(o) = self.scene.get(id) else { return };
        let m = &o.mesh;
        match &self.uv.guard {
            Some((gid, g)) if *gid == id => {
                if !g.has_uvs() && !m.has_uvs() {
                    return;
                }
                if g.faces == m.faces && g.uvs == m.uvs {
                    return;
                }
                let mut fixed = m.clone();
                let old = g.clone();
                if fixed.repair_uvs(&old) {
                    if let Some(o) = self.scene.get_mut(id) {
                        o.mesh.uvs = std::mem::take(&mut fixed.uvs);
                    }
                }
                let now = self.scene.get(id).map(|o| o.mesh.clone());
                self.uv.guard = now.map(|m| (id, m));
            }
            _ => self.uv.guard = Some((id, m.clone())),
        }
    }

    /// An egui texture for a scene texture (made again when its pixels change). With `live`
    /// false it is not remade in the middle of a paint stroke: converting and uploading the
    /// whole image every frame just for a thumbnail made painting stutter. It catches up as
    /// soon as the stroke ends.
    fn tex_handle(
        &mut self,
        ctx: &egui::Context,
        id: u64,
        live: bool,
    ) -> Option<egui::TextureHandle> {
        let t = self.scene.texture(Some(id))?;
        if let Some((rev, h)) = self.uv.thumbs.get(&id) {
            if *rev == t.rev {
                return Some(h.clone());
            }
            if !live && self.stroke.is_some() {
                self.uv.thumb_stale = true;
                return Some(h.clone());
            }
        }
        let img = egui::ColorImage::from_rgba_unmultiplied(
            [t.image.w as usize, t.image.h as usize],
            &t.image.rgba,
        );
        let opts = egui::TextureOptions {
            magnification: egui::TextureFilter::Linear,
            minification: egui::TextureFilter::Linear,
            wrap_mode: egui::TextureWrapMode::Repeat,
            mipmap_mode: Some(egui::TextureFilter::Linear),
        };
        let rev = t.rev;
        let h = match self.uv.thumbs.get_mut(&id) {
            Some((r, h)) => {
                h.set(img, opts);
                *r = rev;
                h.clone()
            }
            None => {
                let h = ctx.load_texture(format!("tex{id}"), img, opts);
                self.uv.thumbs.insert(id, (rev, h.clone()));
                h
            }
        };
        Some(h)
    }

    fn set_texture(&mut self, obj: u64, tex: Option<u64>) {
        self.push_undo();
        if let Some(o) = self.scene.get_mut(obj) {
            o.material.texture = tex;
        }
        self.scene.prune_textures();
        let live: HashSet<u64> = self.scene.textures.iter().map(|t| t.id).collect();
        self.uv.thumbs.retain(|id, _| live.contains(id));
    }

    /// Gives `obj` a new texture made from `image`.
    fn add_texture_to(&mut self, obj: u64, name: &str, image: Image) {
        self.push_undo();
        let tex = self.scene.add_texture(name, image);
        if let Some(o) = self.scene.get_mut(obj) {
            o.material.texture = Some(tex);
        }
        self.scene.prune_textures();
    }

    /// An image file was opened: it becomes the texture of the object that asked for it (or the
    /// active object).
    pub(super) fn open_image(&mut self, name: &str, bytes: &[u8]) {
        let Some(img) = Image::decode(bytes) else {
            self.status = format!("Could not read the image {name}");
            return;
        };
        let target = self
            .uv
            .image_target
            .take()
            .or(self.scene.active)
            .filter(|&id| self.scene.get(id).is_some_and(|o| o.is_mesh()));
        let Some(obj) = target else {
            self.status = "Select an object first, then open the image.".into();
            return;
        };
        let stem = name.rsplit_once('.').map_or(name, |x| x.0).to_string();
        let (w, h) = (img.w, img.h);
        self.add_texture_to(obj, &stem, img);
        self.status = format!("Texture {stem} ({w}×{h})");
    }

    /// The texture part of the material panel.
    pub(super) fn texture_section(&mut self, ui: &mut egui::Ui, id: u64) {
        let Some(o) = self.scene.get(id) else { return };
        let current = o
            .material
            .texture
            .filter(|t| self.scene.texture(Some(*t)).is_some());
        let has_uvs = o.mesh.has_uvs();
        ui.add_space(4.0);
        ui.label(egui::RichText::new("Texture").strong());
        if let Some(tid) = current {
            let name = self
                .scene
                .texture(Some(tid))
                .map(|t| format!("{} · {}×{}", t.name, t.image.w, t.image.h))
                .unwrap_or_default();
            ui.horizontal(|ui| {
                if let Some(h) = self.tex_handle(ui.ctx(), tid, false) {
                    ui.add(egui::Image::new(&h).fit_to_exact_size(EVec2::splat(56.0)));
                }
                ui.vertical(|ui| {
                    ui.label(name);
                    ui.horizontal(|ui| {
                        if ui.button("UV editor").clicked() {
                            self.uv.show_editor = true;
                        }
                        if ui.button("Remove").clicked() {
                            self.set_texture(id, None);
                        }
                    });
                });
            });
            if !has_uvs {
                ui.label(
                    egui::RichText::new(
                        "No UVs yet: the image is laid on like a box. Unwrap in Edit mode (U).",
                    )
                    .small()
                    .weak(),
                );
            }
        } else {
            ui.label(
                egui::RichText::new("None: the base color is used.")
                    .small()
                    .weak(),
            );
        }
        // Textures already in the scene.
        let others: Vec<(u64, String)> = self
            .scene
            .textures
            .iter()
            .filter(|t| Some(t.id) != current)
            .map(|t| (t.id, t.name.clone()))
            .collect();
        if !others.is_empty() {
            egui::ComboBox::from_id_salt("use_texture")
                .selected_text("Use a scene texture…")
                .show_ui(ui, |ui| {
                    for (tid, name) in others {
                        if ui.selectable_label(false, name).clicked() {
                            self.set_texture(id, Some(tid));
                        }
                    }
                });
        }
        ui.horizontal(|ui| {
            if ui.button("Open image…").clicked() {
                self.uv.image_target = Some(id);
                io::open_file(&self.inbox, &["png", "jpg", "jpeg"], ui.ctx());
            }
        });
        // A generated texture.
        ui.horizontal(|ui| {
            let before = self.uv.pattern;
            egui::ComboBox::from_id_salt("tex_pattern")
                .selected_text(self.uv.pattern.label())
                .show_ui(ui, |ui| {
                    for p in Pattern::ALL {
                        ui.selectable_value(&mut self.uv.pattern, p, p.label());
                    }
                });
            if self.uv.pattern != before {
                self.uv.colors = texture::default_colors(self.uv.pattern);
            }
            egui::ComboBox::from_id_salt("tex_size")
                .selected_text(format!("{} px", self.uv.size))
                .show_ui(ui, |ui| {
                    for s in [256, 512, 1024, 2048] {
                        ui.selectable_value(&mut self.uv.size, s, format!("{s} px"));
                    }
                });
        });
        ui.horizontal(|ui| {
            ui.color_edit_button_rgb(&mut self.uv.colors.0);
            ui.color_edit_button_rgb(&mut self.uv.colors.1);
            let label = if current.is_some() {
                "Replace"
            } else {
                "New texture"
            };
            if ui.button(label).clicked() {
                let (a, b) = self.uv.colors;
                let img = texture::generate(self.uv.pattern, self.uv.size, a, b);
                let name = self.uv.pattern.name().to_string();
                self.add_texture_to(id, &name, img);
                self.status = format!("New texture: {name}");
            }
        });
    }

    /// The UV editor window: the image with the UV layout over it.
    pub(super) fn uv_editor(&mut self, ctx: &egui::Context) {
        if !self.uv.show_editor || self.shot != 0 {
            return;
        }
        let mut open = true;
        let screen = ctx.content_rect();
        let view = if self.viewport_rect.is_positive() {
            self.viewport_rect
        } else {
            screen
        };
        let w = (view.width() * 0.5).clamp(320.0, 620.0);
        let h = (view.height() * 0.75).clamp(360.0, 700.0);
        // Right side of the viewport, clear of the navigation buttons.
        egui::Window::new("UV Editor")
            .open(&mut open)
            .default_size(EVec2::new(w, h))
            .default_pos(Pos2::new(
                (view.right() - w - 90.0).max(view.left()),
                view.top() + 12.0,
            ))
            .resizable(true)
            .show(ctx, |ui| self.uv_editor_ui(ui));
        if !open {
            self.uv.show_editor = false;
            self.uv.drag_from = None;
        }
    }

    fn uv_editor_ui(&mut self, ui: &mut egui::Ui) {
        let Some(o) = self.scene.active_object().filter(|o| o.is_mesh()) else {
            ui.label("Select a mesh object to see its UVs.");
            return;
        };
        let id = o.id;
        let tex = o.material.texture;
        let has_uvs = o.mesh.has_uvs();
        let editing = self.mode == Mode::Edit;
        let active: Vec<usize> = if editing {
            target_faces(&o.mesh, &self.edit_sel)
        } else {
            (0..o.mesh.faces.len()).collect()
        };
        let active_set: HashSet<usize> = active.iter().copied().collect();

        // --- Tools
        let mut action: Option<(&str, UvMap)> = None;
        ui.horizontal_wrapped(|ui| {
            if editing {
                if ui.button("Unwrap").clicked() {
                    self.uv_unwrap();
                }
            } else if ui.button("Unwrap all").clicked() {
                self.push_undo();
                if let Some(o) = self.scene.get_mut(id) {
                    let all: Vec<usize> = (0..o.mesh.faces.len()).collect();
                    o.mesh.unwrap(&all);
                }
                self.status = "Unwrapped".into();
            }
            if ui.button("⟲ 90°").on_hover_text("Rotate").clicked() {
                action = Some((
                    "Rotated UVs",
                    Box::new(|p, c| {
                        let d = p - c;
                        c + Vec2::new(-d.y, d.x)
                    }),
                ));
            }
            if ui.button("⇋").on_hover_text("Flip horizontally").clicked() {
                action = Some((
                    "Flipped UVs",
                    Box::new(|p, c| Vec2::new(2.0 * c.x - p.x, p.y)),
                ));
            }
            if ui.button("−").on_hover_text("Scale down").clicked() {
                action = Some(("Scaled UVs", Box::new(|p, c| c + (p - c) * 0.8)));
            }
            if ui.button("＋").on_hover_text("Scale up").clicked() {
                action = Some(("Scaled UVs", Box::new(|p, c| c + (p - c) * 1.25)));
            }
            if ui.button("Fit view").clicked() {
                self.uv.zoom = 0.9;
                self.uv.pan = EVec2::ZERO;
            }
        });
        if !has_uvs {
            ui.label(
                egui::RichText::new("No UVs yet: shown is the automatic box projection.")
                    .small()
                    .weak(),
            );
        }
        if let Some((label, f)) = action {
            self.push_undo();
            if let Some(o) = self.scene.get_mut(id) {
                o.mesh.ensure_uvs();
                transform_uvs(&mut o.mesh, &active, f);
            }
            self.status = label.to_string();
        }

        // --- Canvas
        let avail = ui.available_size();
        let side = avail.x.min(avail.y).max(120.0);
        let (rect, resp) = ui.allocate_exact_size(
            EVec2::new(avail.x.max(side), avail.y.max(side)),
            egui::Sense::click_and_drag(),
        );
        let painter = ui.painter_at(rect);
        painter.rect_filled(rect, 0.0, Color32::from_gray(38));

        // Two fingers or a trackpad: zoom and pan.
        if resp.hovered() {
            let (zoom, scroll, multi) =
                ui.input(|i| (i.zoom_delta(), i.smooth_scroll_delta, i.multi_touch()));
            if let Some(mt) = multi {
                self.uv.pan += mt.translation_delta;
            } else {
                self.uv.pan += scroll;
            }
            if (zoom - 1.0).abs() > 1e-4 {
                let pivot = resp.hover_pos().unwrap_or(rect.center()) - rect.center() - self.uv.pan;
                let nz = (self.uv.zoom * zoom).clamp(0.1, 20.0);
                self.uv.pan -= pivot * (nz / self.uv.zoom - 1.0);
                self.uv.zoom = nz;
            }
        }
        let size = side * self.uv.zoom;
        let origin = rect.center() + self.uv.pan;
        let to_screen = |uv: Vec2| {
            Pos2::new(
                origin.x + (uv.x - 0.5) * size,
                origin.y - (uv.y - 0.5) * size,
            )
        };
        let square = Rect::from_min_max(
            to_screen(Vec2::new(0.0, 1.0)),
            to_screen(Vec2::new(1.0, 0.0)),
        );

        // The image (or a plain square), repeated faintly around for tiling textures.
        match tex.and_then(|t| self.tex_handle(ui.ctx(), t, true)) {
            Some(h) => {
                let around = square.expand(size);
                painter.image(
                    h.id(),
                    around,
                    Rect::from_min_max(Pos2::new(-1.0, -1.0), Pos2::new(2.0, 2.0)),
                    Color32::from_white_alpha(70),
                );
                painter.image(
                    h.id(),
                    square,
                    Rect::from_min_max(Pos2::ZERO, Pos2::new(1.0, 1.0)),
                    Color32::WHITE,
                );
            }
            None => {
                painter.rect_filled(square, 0.0, Color32::from_gray(58));
            }
        }
        painter.rect_stroke(
            square,
            0.0,
            Stroke::new(1.0, Color32::from_gray(140)),
            egui::StrokeKind::Middle,
        );

        // The UV layout: other faces faint, the ones being worked on bright.
        let Some(o) = self.scene.get(id) else { return };
        let mesh = &o.mesh;
        let dim = Stroke::new(1.0, Color32::from_rgba_unmultiplied(20, 20, 20, 150));
        let bright = Stroke::new(1.4, Color32::from_rgb(255, 160, 60));
        let fill = Color32::from_rgba_unmultiplied(255, 150, 40, 40);
        let many = mesh.faces.len() > 20_000;
        for (f, face) in mesh.faces.iter().enumerate() {
            let on = active_set.contains(&f);
            if many && !on {
                continue;
            }
            let pts: Vec<Pos2> = (0..face.len())
                .map(|c| to_screen(mesh.corner_uv(f, c)))
                .collect();
            if on && editing && pts.len() >= 3 {
                for i in 1..pts.len() - 1 {
                    painter.add(egui::Shape::convex_polygon(
                        vec![pts[0], pts[i], pts[i + 1]],
                        fill,
                        Stroke::NONE,
                    ));
                }
            }
            let stroke = if on { bright } else { dim };
            for i in 0..pts.len() {
                painter.line_segment([pts[i], pts[(i + 1) % pts.len()]], stroke);
            }
        }

        // One finger or the pencil: move the UVs being worked on.
        let touches = ui.input(|i| i.multi_touch().is_some());
        if resp.drag_started() && !touches {
            self.uv.drag_from = resp.interact_pointer_pos();
            self.push_undo();
            if let Some(o) = self.scene.get_mut(id) {
                o.mesh.ensure_uvs();
            }
        }
        if touches {
            self.uv.drag_from = None;
        }
        let painting = self.mode == Mode::Paint && tex.is_some();
        if painting {
            // Texture Paint: the pencil paints straight onto the image.
            if let (Some(from), Some(now), Some(tid)) =
                (self.uv.drag_from, resp.interact_pointer_pos(), tex)
            {
                if resp.dragged() || resp.drag_started() {
                    let to_uv = |p: Pos2| {
                        Vec2::new(
                            (p.x - origin.x) / size + 0.5,
                            -(p.y - origin.y) / size + 0.5,
                        )
                    };
                    let (color, strength, hardness) = (
                        self.paint.color,
                        self.paint.strength * 0.35,
                        self.paint.hardness,
                    );
                    let radius = self.brush.radius;
                    if let Some(t) = self.scene.texture_mut(tid) {
                        let img = t.image_mut();
                        let r_px = radius / size * img.w as f32;
                        let step = (radius * 0.25).max(1.0);
                        let n = ((now - from).length() / step).ceil().max(1.0) as usize;
                        for k in 1..=n {
                            let p = from + (now - from) * (k as f32 / n as f32);
                            img.dab(to_uv(p), r_px, color, strength, hardness);
                        }
                    }
                    self.uv.drag_from = Some(now);
                    self.status = "Painted".into();
                }
            }
            if resp.drag_stopped() {
                self.uv.drag_from = None;
            }
            return;
        }
        if let (Some(from), Some(now)) = (self.uv.drag_from, resp.interact_pointer_pos()) {
            if resp.dragged() {
                let d = now - from;
                let delta = Vec2::new(d.x / size, -d.y / size);
                if delta != Vec2::ZERO {
                    if let Some(o) = self.scene.get_mut(id) {
                        transform_uvs(&mut o.mesh, &active, |p, _| p + delta);
                    }
                    self.uv.drag_from = Some(now);
                    self.status = "Moved UVs".into();
                }
            }
        }
        if resp.drag_stopped() {
            self.uv.drag_from = None;
        }
    }
}

/// A change of UVs: (uv, center of the faces' UVs) -> new uv.
type UvMap = Box<dyn Fn(Vec2, Vec2) -> Vec2>;

/// Applies `f(uv, center)` to the UVs of `faces`, where `center` is the middle of their bounds.
fn transform_uvs(mesh: &mut Mesh, faces: &[usize], f: impl Fn(Vec2, Vec2) -> Vec2) {
    if !mesh.has_uvs() || faces.is_empty() {
        return;
    }
    let (lo, hi) = faces.iter().flat_map(|&fi| mesh.uvs[fi].iter()).fold(
        (Vec2::splat(f32::MAX), Vec2::splat(f32::MIN)),
        |(a, b), &p| (a.min(p), b.max(p)),
    );
    let c = (lo + hi) * 0.5;
    for &fi in faces {
        for p in mesh.uvs[fi].iter_mut() {
            *p = f(*p, c);
        }
    }
}

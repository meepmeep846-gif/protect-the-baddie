//! "Liquid glass" interface pieces: translucent buttons, chips, panels and a segmented control
//! with soft highlights, plus a set of animated vector icons.
//!
//! Everything is drawn with egui shapes (no images, no fonts), so it stays crisp at any size
//! and costs almost nothing. Animations only run while something changes (hover, press,
//! selection, a click), so an idle screen does not redraw.

use std::f32::consts::{PI, TAU};

use egui::epaint::{CornerRadius, Mesh, Shadow};
use egui::{Color32, FontId, Id, Painter, Pos2, Rect, Response, Sense, Shape, Stroke, Ui, Vec2};

/// The accent for active tools: the app's warm orange.
pub const ACCENT: Color32 = Color32::from_rgb(255, 150, 50);

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Icon {
    // Tools
    Select,
    BoxSelect,
    Move,
    Rotate,
    Scale,
    Measure,
    // Actions
    Add,
    Build,
    Duplicate,
    Delete,
    ObjectMode,
    EditMode,
    SculptMode,
    Extrude,
    Inset,
    Subdivide,
    Merge,
    Fill,
    SelectAll,
    Linked,
    Undo,
    Redo,
    Frame,
    Solidify,
    DropFloor,
    Mirror,
    Align,
    Invert,
    // View toggles and selection modes
    XRay,
    Wire,
    Snap,
    Multi,
    Vertex,
    Edge,
    Face,
    // Sculpt brushes
    Draw,
    Clay,
    Inflate,
    Smooth,
    Flatten,
    Pinch,
    Crease,
    Grab,
    Snake,
    Mask,
    // Architecture
    Wall,
    Window,
    Door,
    Arch,
    Floor,
    Stairs,
    Column,
    Roof,
    // Primitives
    Cube,
    Plane,
    Sphere,
    Ico,
    Cylinder,
    Cone,
    Torus,
    Capsule,
    Ball,
    // ESP32
    Chip,
    Play,
    Stop,
    Upload,
    Download,
    Wifi,
    Lamp,
    Dimmer,
    ServoArm,
    Bell,
    PushButton,
    Gauge,
    Steps,
    // 2D drawing
    Pencil,
    Eraser,
    Bucket,
    LineTool,
    ArcTool,
    BoxTool,
    CircleTool,
    Polyline,
    Eyedropper,
    Onion,
    Keyframe,
    Interpolate,
    Layers,
    PrevKey,
    NextKey,
}

/// Animation state handed to an icon: all values run from 0 to 1.
#[derive(Clone, Copy, Default)]
pub struct Anim {
    pub hover: f32,
    pub selected: f32,
    /// Progress of the animation that plays after a tap (1 = finished / none).
    pub click: f32,
}

impl Anim {
    /// A bump that rises and falls once during the click animation.
    fn pulse(&self) -> f32 {
        if self.click >= 1.0 {
            0.0
        } else {
            (self.click * PI).sin() * (1.0 - self.click * 0.5)
        }
    }
    /// The click animation's progress, eased.
    fn turn(&self) -> f32 {
        let t = self.click.clamp(0.0, 1.0);
        if t >= 1.0 {
            0.0
        } else {
            1.0 - (1.0 - t).powi(3)
        }
    }
}

// ----------------------------------------------------------------------
// Drawing helpers

fn lerp_color(a: Color32, b: Color32, t: f32) -> Color32 {
    let t = t.clamp(0.0, 1.0);
    let m = |x: u8, y: u8| (x as f32 + (y as f32 - x as f32) * t).round() as u8;
    Color32::from_rgba_premultiplied(
        m(a.r(), b.r()),
        m(a.g(), b.g()),
        m(a.b(), b.b()),
        m(a.a(), b.a()),
    )
}

fn white(a: u8) -> Color32 {
    Color32::from_white_alpha(a)
}

/// Outline of a rounded rectangle, clockwise on screen.
fn rounded_points(rect: Rect, r: f32) -> Vec<Pos2> {
    let r = r.min(rect.width() * 0.5).min(rect.height() * 0.5).max(0.0);
    let seg = 7;
    let corners = [
        (Pos2::new(rect.min.x + r, rect.min.y + r), PI),
        (Pos2::new(rect.max.x - r, rect.min.y + r), PI * 1.5),
        (Pos2::new(rect.max.x - r, rect.max.y - r), 0.0),
        (Pos2::new(rect.min.x + r, rect.max.y - r), PI * 0.5),
    ];
    let mut pts = Vec::with_capacity(4 * (seg + 1));
    for (c, a0) in corners {
        for i in 0..=seg {
            let a = a0 + PI * 0.5 * i as f32 / seg as f32;
            pts.push(c + Vec2::new(a.cos(), a.sin()) * r);
        }
    }
    pts
}

/// A rounded rectangle filled with a vertical gradient.
fn gradient_shape(rect: Rect, r: f32, top: Color32, bottom: Color32) -> Shape {
    if rect.height() <= 0.0 || (top.a() == 0 && bottom.a() == 0) {
        return Shape::Noop;
    }
    let pts = rounded_points(rect, r);
    let color_at = |p: Pos2| lerp_color(top, bottom, (p.y - rect.min.y) / rect.height());
    let mut mesh = Mesh::default();
    mesh.colored_vertex(rect.center(), color_at(rect.center()));
    for &p in &pts {
        mesh.colored_vertex(p, color_at(p));
    }
    let n = pts.len() as u32;
    for i in 0..n {
        mesh.add_triangle(0, 1 + i, 1 + (i + 1) % n);
    }
    Shape::mesh(mesh)
}

fn gradient_rect(painter: &Painter, rect: Rect, r: f32, top: Color32, bottom: Color32) {
    painter.add(gradient_shape(rect, r, top, bottom));
}

fn shadow_shape(rect: Rect, r: f32, offset_y: i8, blur: u8, color: Color32) -> Shape {
    let shadow = Shadow {
        offset: [0, offset_y],
        blur,
        spread: 0,
        color,
    };
    shadow
        .as_shape(rect, CornerRadius::same(r.round().clamp(0.0, 255.0) as u8))
        .into()
}

fn soft_shadow(painter: &Painter, rect: Rect, r: f32, offset_y: i8, blur: u8, color: Color32) {
    painter.add(shadow_shape(rect, r, offset_y, blur, color));
}

/// The top edge of a rounded rectangle (both top corners), as an open line.
fn top_rim_shape(rect: Rect, r: f32, stroke: Stroke) -> Shape {
    let pts = rounded_points(rect, r);
    let half = pts.len() / 2;
    Shape::line(pts[..half].to_vec(), stroke)
}

/// The bottom edge of a rounded rectangle, as an open line.
fn bottom_rim_shape(rect: Rect, r: f32, stroke: Stroke) -> Shape {
    let pts = rounded_points(rect, r);
    let half = pts.len() / 2;
    Shape::line(pts[half..].to_vec(), stroke)
}

/// The glass body: shadow, tinted translucent fill, sheen and a bright rim.
#[allow(clippy::too_many_arguments)]
fn glass_body(
    painter: &Painter,
    rect: Rect,
    r: f32,
    tint: Color32,
    tint_amount: f32,
    hover: f32,
    pressed: f32,
    shadow: bool,
) {
    if shadow {
        soft_shadow(
            painter,
            rect,
            r,
            (4.0 - 3.0 * pressed) as i8,
            (12.0 - 6.0 * pressed) as u8,
            Color32::from_black_alpha(70),
        );
    }
    if tint_amount > 0.01 {
        soft_shadow(
            painter,
            rect,
            r,
            0,
            18,
            tint.gamma_multiply(0.45 * tint_amount),
        );
    }
    // Smoky glass, a touch lighter at the top.
    let base_top = Color32::from_rgba_unmultiplied(70, 72, 80, (120.0 + 30.0 * hover) as u8);
    let base_bottom = Color32::from_rgba_unmultiplied(28, 29, 34, (140.0 + 20.0 * hover) as u8);
    gradient_rect(painter, rect, r, base_top, base_bottom);
    if tint_amount > 0.01 {
        let t = tint_amount;
        let top = Color32::from_rgba_unmultiplied(
            tint.r().saturating_add(30),
            tint.g().saturating_add(30),
            tint.b().saturating_add(30),
            (150.0 * t) as u8,
        );
        let bottom = Color32::from_rgba_unmultiplied(
            (tint.r() as f32 * 0.75) as u8,
            (tint.g() as f32 * 0.6) as u8,
            (tint.b() as f32 * 0.5) as u8,
            (130.0 * t) as u8,
        );
        gradient_rect(painter, rect, r, top, bottom);
    }
    // Specular sheen over the top half.
    let sheen = Rect::from_min_max(
        rect.min + Vec2::splat(1.0),
        Pos2::new(rect.max.x - 1.0, rect.center().y),
    );
    gradient_rect(
        painter,
        sheen,
        (r - 1.0).max(0.0),
        white((34.0 + 26.0 * hover + 20.0 * tint_amount) as u8),
        white(0),
    );
    // Rim: faint all around, bright along the top edge, a soft glow along the bottom.
    let rim = CornerRadius::same(r.round().clamp(0.0, 255.0) as u8);
    painter.rect_stroke(
        rect,
        rim,
        Stroke::new(1.0, white((46.0 + 30.0 * hover) as u8)),
        egui::StrokeKind::Inside,
    );
    painter.add(top_rim_shape(
        rect.shrink(0.6),
        r,
        Stroke::new(1.2, white((110.0 + 60.0 * hover) as u8)),
    ));
    painter.add(bottom_rim_shape(
        rect.shrink(1.2),
        r,
        Stroke::new(1.0, white(26)),
    ));
}

/// A light band that sweeps across a button once when the pointer arrives.
fn sweep(painter: &Painter, rect: Rect, r: f32, t: f32) {
    if t <= 0.02 || t >= 0.98 {
        return;
    }
    let clip = rect.shrink(r * 0.3);
    let x = egui::lerp(
        rect.min.x - rect.height()..=rect.max.x + rect.height() * 0.3,
        t,
    );
    let w = rect.height() * 0.35;
    let a = (60.0 * (t * PI).sin()) as u8;
    painter.with_clip_rect(clip).add(Shape::convex_polygon(
        vec![
            Pos2::new(x, rect.max.y),
            Pos2::new(x + w, rect.max.y),
            Pos2::new(x + w + rect.height() * 0.6, rect.min.y),
            Pos2::new(x + rect.height() * 0.6, rect.min.y),
        ],
        white(a),
        Stroke::NONE,
    ));
}

/// Hover, press, selection and click animation values for a widget.
fn widget_anim(ui: &Ui, response: &Response, selected: bool) -> (Anim, f32, f32) {
    let ctx = ui.ctx();
    let id = response.id;
    let hovered = response.hovered() && response.enabled();
    let hover = ctx.animate_bool_with_time(id.with("glass_h"), hovered, 0.16);
    let pressed = ctx.animate_bool_with_time(
        id.with("glass_p"),
        response.is_pointer_button_down_on(),
        0.07,
    );
    let sel = ctx.animate_bool_with_time(id.with("glass_s"), selected, 0.22);
    let sweep_t = ctx.animate_value_with_time(
        id.with("glass_sw"),
        if hovered { 1.0 } else { 0.0 },
        if hovered { 0.55 } else { 0.0 },
    );
    let now = ctx.input(|i| i.time);
    let click_key = id.with("glass_click");
    if response.clicked() {
        ctx.data_mut(|d| d.insert_temp(click_key, now));
    }
    let started: Option<f64> = ctx.data(|d| d.get_temp(click_key));
    let click = match started {
        Some(t0) => {
            let t = ((now - t0) / 0.6) as f32;
            if t < 1.0 {
                ctx.request_repaint();
            }
            t.clamp(0.0, 1.0)
        }
        None => 1.0,
    };
    (
        Anim {
            hover,
            selected: sel,
            click,
        },
        pressed,
        sweep_t,
    )
}

/// How much a widget is scaled for hover, press and the little bounce after a tap.
fn bounce_scale(anim: &Anim, pressed: f32) -> f32 {
    let spring = if anim.click < 1.0 {
        let t = anim.click;
        (t * PI * 2.0).sin() * (1.0 - t).powi(2) * 0.07
    } else {
        0.0
    };
    1.0 + 0.035 * anim.hover - 0.08 * pressed + spring
}

// ----------------------------------------------------------------------
// Widgets

/// A square glass button with an icon and an optional caption under it.
pub fn button(ui: &mut Ui, icon: Icon, caption: &str, selected: bool, size: Vec2) -> Response {
    button_enabled(ui, icon, caption, selected, true, size)
}

pub fn button_enabled(
    ui: &mut Ui,
    icon: Icon,
    caption: &str,
    selected: bool,
    enabled: bool,
    size: Vec2,
) -> Response {
    let sense = if enabled {
        Sense::click()
    } else {
        Sense::hover()
    };
    let (rect, response) = ui.allocate_exact_size(size, sense);
    if !ui.is_rect_visible(rect) {
        return response;
    }
    let (anim, pressed, sweep_t) = widget_anim(ui, &response, selected);
    let scale = bounce_scale(&anim, pressed);
    let r_rect = Rect::from_center_size(rect.center(), rect.size() * scale);
    let radius = (r_rect.height().min(r_rect.width()) * 0.3).min(16.0);
    let painter = ui.painter();
    glass_body(
        painter,
        r_rect,
        radius,
        ACCENT,
        anim.selected,
        anim.hover,
        pressed,
        true,
    );
    sweep(painter, r_rect, radius, sweep_t);

    let alpha = if enabled { 1.0 } else { 0.35 };
    let has_caption = !caption.is_empty() && size.y >= 44.0;
    let icon_size = if has_caption {
        (r_rect.height() * 0.48).min(r_rect.width() * 0.6)
    } else {
        r_rect.height().min(r_rect.width()) * 0.62
    };
    let icon_center = if has_caption {
        Pos2::new(r_rect.center().x, r_rect.min.y + r_rect.height() * 0.4)
    } else {
        r_rect.center()
    };
    let icon_rect = Rect::from_center_size(icon_center, Vec2::splat(icon_size));
    paint_icon(painter, icon, icon_rect, white((245.0 * alpha) as u8), anim);
    if has_caption {
        let font = FontId::proportional((r_rect.height() * 0.19).clamp(9.5, 12.0));
        let galley = painter.layout_no_wrap(caption.to_owned(), font, Color32::PLACEHOLDER);
        let mut pos = Pos2::new(
            r_rect.center().x - galley.size().x * 0.5,
            r_rect.max.y - galley.size().y - r_rect.height() * 0.08,
        );
        // Long captions: shrink to fit instead of spilling out.
        if galley.size().x > r_rect.width() - 6.0 {
            let font = FontId::proportional(
                ((r_rect.height() * 0.19) * (r_rect.width() - 6.0) / galley.size().x).max(7.0),
            );
            let galley = painter.layout_no_wrap(caption.to_owned(), font, Color32::PLACEHOLDER);
            pos = Pos2::new(
                r_rect.center().x - galley.size().x * 0.5,
                r_rect.max.y - galley.size().y - r_rect.height() * 0.08,
            );
            painter.galley(pos, galley, white((225.0 * alpha) as u8));
        } else {
            painter.galley(pos, galley, white((225.0 * alpha) as u8));
        }
    }
    response
}

/// A pill-shaped glass toggle with an optional icon and a label.
pub fn chip(ui: &mut Ui, icon: Option<Icon>, label: &str, on: bool) -> Response {
    chip_enabled(ui, icon, label, on, true)
}

pub fn chip_enabled(
    ui: &mut Ui,
    icon: Option<Icon>,
    label: &str,
    on: bool,
    enabled: bool,
) -> Response {
    let h = 32.0;
    let font = FontId::proportional(14.0);
    let galley = ui
        .painter()
        .layout_no_wrap(label.to_owned(), font, Color32::PLACEHOLDER);
    let icon_w = if icon.is_some() { 20.0 } else { 0.0 };
    let gap = if icon.is_some() && !label.is_empty() {
        6.0
    } else {
        0.0
    };
    let w = (galley.size().x + icon_w + gap + 24.0).max(h);
    let sense = if enabled {
        Sense::click()
    } else {
        Sense::hover()
    };
    let (rect, response) = ui.allocate_exact_size(Vec2::new(w, h), sense);
    if !ui.is_rect_visible(rect) {
        return response;
    }
    let (anim, pressed, sweep_t) = widget_anim(ui, &response, on);
    let scale = bounce_scale(&anim, pressed);
    let r_rect = Rect::from_center_size(rect.center(), rect.size() * scale);
    let painter = ui.painter();
    let radius = r_rect.height() * 0.5;
    glass_body(
        painter,
        r_rect,
        radius,
        ACCENT,
        anim.selected,
        anim.hover,
        pressed,
        false,
    );
    sweep(painter, r_rect, radius, sweep_t);
    let alpha = if enabled { 1.0 } else { 0.35 };
    let content_w = icon_w + gap + galley.size().x;
    let mut x = r_rect.center().x - content_w * 0.5;
    if let Some(icon) = icon {
        let ir = Rect::from_center_size(
            Pos2::new(x + icon_w * 0.5, r_rect.center().y),
            Vec2::splat(19.0),
        );
        paint_icon(painter, icon, ir, white((245.0 * alpha) as u8), anim);
        x += icon_w + gap;
    }
    let pos = Pos2::new(x, r_rect.center().y - galley.size().y * 0.5);
    painter.galley(pos, galley, white((235.0 * alpha) as u8));
    response
}

/// A segmented control with a glass pill that slides to the chosen segment.
/// Returns the index tapped this frame, if any.
pub fn segmented(ui: &mut Ui, id: Id, items: &[(Icon, &str)], current: usize) -> Option<usize> {
    let h = 34.0;
    let font = FontId::proportional(14.0);
    let widths: Vec<f32> = items
        .iter()
        .map(|(_, t)| {
            ui.painter()
                .layout_no_wrap((*t).to_owned(), font.clone(), Color32::PLACEHOLDER)
                .size()
                .x
                + 20.0
                + 6.0
                + 26.0
        })
        .collect();
    let total: f32 = widths.iter().sum::<f32>() + 8.0;
    let (rect, _) = ui.allocate_exact_size(Vec2::new(total, h), Sense::hover());
    let painter = ui.painter().clone();
    glass_body(&painter, rect, h * 0.5, ACCENT, 0.0, 0.0, 0.0, false);

    let ctx = ui.ctx().clone();
    let pos = ctx.animate_value_with_time(id.with("seg_pos"), current as f32, 0.28);
    let mut x0 = Vec::with_capacity(items.len());
    let mut x = rect.min.x + 4.0;
    for w in &widths {
        x0.push(x);
        x += w;
    }
    // The sliding pill: interpolate position and width between neighbours.
    let i = (pos.floor() as usize).min(items.len() - 1);
    let j = (i + 1).min(items.len() - 1);
    let f = pos - i as f32;
    let px = egui::lerp(x0[i]..=x0[j], f);
    let pw = egui::lerp(widths[i]..=widths[j], f);
    let pill = Rect::from_min_size(Pos2::new(px, rect.min.y + 3.0), Vec2::new(pw, h - 6.0));
    glass_body(
        &painter,
        pill,
        pill.height() * 0.5,
        ACCENT,
        1.0,
        0.0,
        0.0,
        true,
    );

    let mut clicked = None;
    for (k, ((icon, text), w)) in items.iter().zip(&widths).enumerate() {
        let seg = Rect::from_min_size(Pos2::new(x0[k], rect.min.y), Vec2::new(*w, h));
        let r = ui.interact(seg, id.with(k), Sense::click());
        if r.clicked() {
            clicked = Some(k);
        }
        let (anim, _, _) = widget_anim(ui, &r, k == current);
        let galley = painter.layout_no_wrap((*text).to_owned(), font.clone(), Color32::PLACEHOLDER);
        let cw = 20.0 + 6.0 + galley.size().x;
        let cx = seg.center().x - cw * 0.5;
        let ir = Rect::from_center_size(Pos2::new(cx + 10.0, seg.center().y), Vec2::splat(19.0));
        paint_icon(&painter, *icon, ir, white(245), anim);
        painter.galley(
            Pos2::new(cx + 26.0, seg.center().y - galley.size().y * 0.5),
            galley,
            white(if k == current { 255 } else { 210 }),
        );
    }
    clicked
}

/// Background for a floating glass panel, as one shape (so it can be put under content that is
/// laid out first).
pub fn panel_shape(rect: Rect, radius: f32) -> Shape {
    let rim = CornerRadius::same(radius.round().clamp(0.0, 255.0) as u8);
    let sheen = Rect::from_min_max(
        rect.min + Vec2::splat(1.0),
        Pos2::new(rect.max.x - 1.0, rect.min.y + rect.height().min(120.0)),
    );
    Shape::Vec(vec![
        shadow_shape(rect, radius, 8, 28, Color32::from_black_alpha(90)),
        gradient_shape(
            rect,
            radius,
            Color32::from_rgba_unmultiplied(60, 62, 70, 125),
            Color32::from_rgba_unmultiplied(22, 23, 28, 160),
        ),
        gradient_shape(sheen, radius - 1.0, white(26), white(0)),
        Shape::rect_stroke(
            rect,
            rim,
            Stroke::new(1.0, white(50)),
            egui::StrokeKind::Inside,
        ),
        top_rim_shape(rect.shrink(0.6), radius, Stroke::new(1.2, white(120))),
    ])
}

/// A thin divider line for glass panels.
pub fn divider(ui: &mut Ui, w: f32) {
    let (rect, _) = ui.allocate_exact_size(Vec2::new(w, 9.0), Sense::hover());
    let y = rect.center().y;
    ui.painter().line_segment(
        [
            Pos2::new(rect.min.x + 6.0, y),
            Pos2::new(rect.max.x - 6.0, y),
        ],
        Stroke::new(1.0, white(38)),
    );
}

// ----------------------------------------------------------------------
// Icons, drawn on a 24 × 24 grid

#[derive(Clone, Copy)]
struct Pen<'a> {
    p: &'a Painter,
    c: Pos2,
    s: f32,
    rot: f32,
    pivot: (f32, f32),
    off: (f32, f32),
    col: Color32,
    w: f32,
}

impl<'a> Pen<'a> {
    fn at(&self, x: f32, y: f32) -> Pos2 {
        let (mut x, mut y) = (x - self.pivot.0, y - self.pivot.1);
        if self.rot != 0.0 {
            let (s, c) = self.rot.sin_cos();
            (x, y) = (x * c - y * s, x * s + y * c);
        }
        let x = x + self.pivot.0 - 12.0 + self.off.0;
        let y = y + self.pivot.1 - 12.0 + self.off.1;
        self.c + Vec2::new(x, y) * self.s
    }
    fn rotated(self, angle: f32, px: f32, py: f32) -> Self {
        Self {
            rot: angle,
            pivot: (px, py),
            ..self
        }
    }
    fn moved(self, dx: f32, dy: f32) -> Self {
        Self {
            off: (self.off.0 + dx, self.off.1 + dy),
            ..self
        }
    }
    fn faded(self, f: f32) -> Self {
        Self {
            col: self.col.gamma_multiply(f.clamp(0.0, 1.0)),
            ..self
        }
    }
    fn thick(self, f: f32) -> Self {
        Self {
            w: self.w * f,
            ..self
        }
    }
    fn stroke(&self) -> Stroke {
        Stroke::new(self.w, self.col)
    }
    fn line(&self, pts: &[(f32, f32)]) {
        if pts.len() < 2 {
            return;
        }
        let v: Vec<Pos2> = pts.iter().map(|&(x, y)| self.at(x, y)).collect();
        // Round caps.
        self.p.circle_filled(v[0], self.w * 0.5, self.col);
        self.p.circle_filled(v[v.len() - 1], self.w * 0.5, self.col);
        self.p.add(Shape::line(v, self.stroke()));
    }
    fn closed(&self, pts: &[(f32, f32)]) {
        let v: Vec<Pos2> = pts.iter().map(|&(x, y)| self.at(x, y)).collect();
        self.p.add(Shape::closed_line(v, self.stroke()));
    }
    /// Fills a convex outline with the pen color at `alpha`.
    fn fill(&self, pts: &[(f32, f32)], alpha: f32) {
        if alpha <= 0.01 {
            return;
        }
        let v: Vec<Pos2> = pts.iter().map(|&(x, y)| self.at(x, y)).collect();
        self.p.add(Shape::convex_polygon(
            v,
            self.col.gamma_multiply(alpha),
            Stroke::NONE,
        ));
    }
    fn rect(&self, x0: f32, y0: f32, x1: f32, y1: f32) {
        self.closed(&[(x0, y0), (x1, y0), (x1, y1), (x0, y1)]);
    }
    fn rect_fill(&self, x0: f32, y0: f32, x1: f32, y1: f32, alpha: f32) {
        self.fill(&[(x0, y0), (x1, y0), (x1, y1), (x0, y1)], alpha);
    }
    fn dot(&self, x: f32, y: f32, r: f32) {
        self.p.circle_filled(self.at(x, y), r * self.s, self.col);
    }
    fn ellipse_pts(
        cx: f32,
        cy: f32,
        rx: f32,
        ry: f32,
        a0: f32,
        a1: f32,
        n: usize,
    ) -> Vec<(f32, f32)> {
        (0..=n)
            .map(|i| {
                let a = a0 + (a1 - a0) * i as f32 / n as f32;
                (cx + rx * a.cos(), cy + ry * a.sin())
            })
            .collect()
    }
    fn circle(&self, cx: f32, cy: f32, r: f32) {
        let mut pts = Self::ellipse_pts(cx, cy, r, r, 0.0, TAU, 32);
        pts.pop();
        self.closed(&pts);
    }
    fn ellipse(&self, cx: f32, cy: f32, rx: f32, ry: f32) {
        let mut pts = Self::ellipse_pts(cx, cy, rx, ry, 0.0, TAU, 32);
        pts.pop();
        self.closed(&pts);
    }
    fn arc(&self, cx: f32, cy: f32, r: f32, a0: f32, a1: f32) {
        self.line(&Self::ellipse_pts(cx, cy, r, r, a0, a1, 24));
    }
    /// An arrow head at `tip`, pointing along (dx, dy).
    fn head(&self, tip: (f32, f32), dx: f32, dy: f32, size: f32) {
        let l = (dx * dx + dy * dy).sqrt().max(1e-5);
        let (ux, uy) = (dx / l, dy / l);
        let (nx, ny) = (-uy, ux);
        self.line(&[
            (tip.0 - ux * size + nx * size, tip.1 - uy * size + ny * size),
            tip,
            (tip.0 - ux * size - nx * size, tip.1 - uy * size - ny * size),
        ]);
    }
    fn arrow(&self, from: (f32, f32), to: (f32, f32), size: f32) {
        self.line(&[from, to]);
        self.head(to, to.0 - from.0, to.1 - from.1, size);
    }
    fn arc_arrow(&self, cx: f32, cy: f32, r: f32, a0: f32, a1: f32, size: f32) {
        self.arc(cx, cy, r, a0, a1);
        let tip = (cx + r * a1.cos(), cy + r * a1.sin());
        let dir = if a1 > a0 { 1.0 } else { -1.0 };
        self.head(tip, -a1.sin() * dir, a1.cos() * dir, size);
    }
    fn dashed_rect(&self, x0: f32, y0: f32, x1: f32, y1: f32, phase: f32) {
        let edges = [
            ((x0, y0), (x1, y0)),
            ((x1, y0), (x1, y1)),
            ((x1, y1), (x0, y1)),
            ((x0, y1), (x0, y0)),
        ];
        let (dash, gap) = (2.6, 1.9);
        let period = dash + gap;
        let mut d0 = -(phase.rem_euclid(period));
        for (a, b) in edges {
            let len = ((b.0 - a.0).powi(2) + (b.1 - a.1).powi(2)).sqrt();
            let mut d = d0;
            while d < len {
                let s = d.max(0.0);
                let e = (d + dash).min(len);
                if e > s {
                    let p = |t: f32| (a.0 + (b.0 - a.0) * t / len, a.1 + (b.1 - a.1) * t / len);
                    self.line(&[p(s), p(e)]);
                }
                d += period;
            }
            d0 = d - len - period;
        }
    }
}

/// Paints `icon` into `rect`, with a soft shadow under it for depth.
pub fn paint_icon(painter: &Painter, icon: Icon, rect: Rect, color: Color32, anim: Anim) {
    let s = rect.width().min(rect.height()) / 24.0;
    let pen = Pen {
        p: painter,
        c: rect.center(),
        s,
        rot: 0.0,
        pivot: (12.0, 12.0),
        off: (0.0, 0.0),
        col: Color32::from_black_alpha((color.a() as f32 * 0.32) as u8),
        w: (1.75 * s).max(1.1),
    };
    draw(pen.moved(0.0, 0.9), icon, anim);
    draw(Pen { col: color, ..pen }, icon, anim);
}

fn draw(pen: Pen, icon: Icon, a: Anim) {
    let h = a.hover;
    let pulse = a.pulse();
    let turn = a.turn();
    match icon {
        Icon::Select => {
            let p = pen.rotated(-0.16 * h, 8.0, 4.0).moved(0.0, -2.5 * pulse);
            let pts = [
                (8.0, 4.0),
                (8.0, 19.0),
                (11.5, 15.5),
                (14.0, 21.0),
                (16.5, 20.0),
                (14.0, 14.5),
                (19.0, 14.5),
            ];
            p.fill(
                &[(8.0, 4.0), (8.0, 19.0), (11.5, 15.5), (19.0, 14.5)],
                0.18 + 0.3 * a.selected,
            );
            p.closed(&pts);
        }
        Icon::BoxSelect => {
            pen.dashed_rect(4.0, 5.0, 20.0, 19.0, h * 4.5 + pulse * 6.0);
            pen.dot(20.0, 19.0, 1.8);
        }
        Icon::Move => {
            let l = 7.8 + 1.0 * h + 1.8 * pulse;
            for (dx, dy) in [(1.0, 0.0), (-1.0, 0.0), (0.0, 1.0), (0.0, -1.0)] {
                pen.arrow(
                    (12.0 + dx * 2.5, 12.0 + dy * 2.5),
                    (12.0 + dx * l, 12.0 + dy * l),
                    2.4,
                );
            }
            pen.dot(12.0, 12.0, 1.4);
        }
        Icon::Rotate => {
            let p = pen.rotated(0.45 * h + turn * TAU, 12.0, 12.0);
            p.arc_arrow(12.0, 12.0, 7.2, -0.4, 4.3, 2.6);
            p.dot(12.0, 12.0, 1.3);
        }
        Icon::Scale => {
            let e = 1.4 * h + 1.8 * pulse;
            pen.rect(4.0, 13.0, 11.0, 20.0);
            pen.rect_fill(4.0, 13.0, 11.0, 20.0, 0.2 + 0.25 * a.selected);
            let tip = (19.5 + e * 0.5, 4.5 - e * 0.5);
            pen.line(&[(11.0, 13.0), tip]);
            pen.line(&[(tip.0 - 6.0, tip.1), tip, (tip.0, tip.1 + 6.0)]);
        }
        Icon::Measure => {
            let p = pen.rotated(-0.785 + 0.2 * h, 12.0, 12.0);
            p.rect(2.5, 8.5, 21.5, 15.5);
            p.rect_fill(2.5, 8.5, 21.5, 15.5, 0.15 + 0.2 * a.selected);
            for k in 0..6 {
                let x = 5.5 + k as f32 * 2.8 + pulse * 1.2;
                if x > 20.5 {
                    continue;
                }
                let len = if k % 2 == 0 { 3.2 } else { 1.8 };
                p.line(&[(x, 8.5), (x, 8.5 + len)]);
            }
        }
        Icon::Add => {
            let p = pen.rotated(turn * PI * 0.5 + 0.2 * h, 12.0, 12.0);
            let l = 7.0 + 0.8 * h;
            p.line(&[(12.0, 12.0 - l), (12.0, 12.0 + l)]);
            p.line(&[(12.0 - l, 12.0), (12.0 + l, 12.0)]);
        }
        Icon::Build => {
            let lift = 1.6 * h + 1.5 * pulse;
            pen.line(&[
                (3.5, 11.5 - lift * 0.3),
                (12.0, 4.0 - lift),
                (20.5, 11.5 - lift * 0.3),
            ]);
            pen.closed(&[(6.0, 10.0), (18.0, 10.0), (18.0, 20.5), (6.0, 20.5)]);
            pen.line(&[(10.3, 20.5), (10.3, 15.0), (13.7, 15.0), (13.7, 20.5)]);
            pen.rect_fill(6.0, 10.0, 18.0, 20.5, 0.12 + 0.2 * a.selected);
        }
        Icon::Duplicate => {
            pen.rect(4.0, 4.0, 14.0, 14.0);
            let o = 6.5 + 1.4 * h + 2.0 * pulse;
            pen.rect_fill(o, o, o + 10.0, o + 10.0, 0.3);
            pen.rect(o, o, o + 10.0, o + 10.0);
        }
        Icon::Delete => {
            let lid = pen
                .rotated(-0.38 * h - 0.4 * pulse, 5.0, 7.0)
                .moved(0.0, -0.8 * h);
            lid.line(&[(4.5, 7.0), (19.5, 7.0)]);
            lid.line(&[(9.5, 7.0), (9.5, 4.6), (14.5, 4.6), (14.5, 7.0)]);
            pen.line(&[(6.5, 9.3), (7.6, 20.5), (16.4, 20.5), (17.5, 9.3)]);
            pen.line(&[(10.2, 11.5), (10.4, 18.0)]);
            pen.line(&[(13.8, 11.5), (13.6, 18.0)]);
        }
        Icon::ObjectMode | Icon::Cube => {
            let p = pen.moved(0.0, -0.8 * h - pulse);
            let top = [(12.0, 3.8), (20.0, 7.9), (12.0, 12.0), (4.0, 7.9)];
            let left = [(4.0, 7.9), (12.0, 12.0), (12.0, 20.8), (4.0, 16.7)];
            let right = [(12.0, 12.0), (20.0, 7.9), (20.0, 16.7), (12.0, 20.8)];
            p.fill(&top, 0.5);
            p.fill(&left, 0.22);
            p.fill(&right, 0.1);
            p.closed(&[
                (12.0, 3.8),
                (20.0, 7.9),
                (20.0, 16.7),
                (12.0, 20.8),
                (4.0, 16.7),
                (4.0, 7.9),
            ]);
            p.line(&[(4.0, 7.9), (12.0, 12.0), (20.0, 7.9)]);
            p.line(&[(12.0, 12.0), (12.0, 20.8)]);
        }
        Icon::EditMode | Icon::Wire => {
            let front = [(4.5, 9.0), (15.0, 9.0), (15.0, 19.5), (4.5, 19.5)];
            let back: Vec<(f32, f32)> = front.iter().map(|&(x, y)| (x + 4.5, y - 4.5)).collect();
            pen.closed(&front);
            pen.faded(0.75).closed(&back);
            for k in 0..4 {
                pen.faded(0.75).line(&[front[k], back[k]]);
            }
            if icon == Icon::EditMode {
                let r = 1.5 + 0.7 * h + 0.8 * pulse;
                for &(x, y) in front.iter().chain(back.iter()) {
                    pen.dot(x, y, r);
                }
            }
        }
        Icon::SculptMode => {
            pen.circle(12.0, 13.0, 7.5);
            let amp = 1.6 + 1.2 * h + pulse;
            let pts: Vec<(f32, f32)> = (0..=16)
                .map(|i| {
                    let x = 5.5 + 13.0 * i as f32 / 16.0;
                    (x, 12.5 + amp * ((x - 5.5) * 0.9 + 2.0 * h).sin())
                })
                .collect();
            pen.line(&pts);
            pen.faded(0.6).arc(12.0, 13.0, 4.6, -2.6, -1.4);
        }
        Icon::Extrude => {
            pen.closed(&[(3.5, 17.0), (13.5, 17.0), (20.5, 12.5), (10.5, 12.5)]);
            pen.fill(
                &[(3.5, 17.0), (13.5, 17.0), (20.5, 12.5), (10.5, 12.5)],
                0.25,
            );
            let top = 3.8 - 1.4 * h - 1.6 * pulse;
            pen.arrow((12.0, 14.5), (12.0, top), 2.6);
        }
        Icon::Inset => {
            pen.rect(4.0, 4.0, 20.0, 20.0);
            let k = 4.2 + 1.6 * h + 1.2 * pulse;
            pen.rect(4.0 + k, 4.0 + k, 20.0 - k, 20.0 - k);
            pen.rect_fill(4.0 + k, 4.0 + k, 20.0 - k, 20.0 - k, 0.3);
            for (x, y, dx, dy) in [
                (4.0, 4.0, 1.0, 1.0),
                (20.0, 4.0, -1.0, 1.0),
                (20.0, 20.0, -1.0, -1.0),
                (4.0, 20.0, 1.0, -1.0),
            ] {
                pen.faded(0.6).line(&[(x, y), (x + dx * k, y + dy * k)]);
            }
        }
        Icon::Subdivide => {
            pen.rect(4.0, 4.0, 20.0, 20.0);
            pen.line(&[(12.0, 4.0), (12.0, 20.0)]);
            pen.line(&[(4.0, 12.0), (20.0, 12.0)]);
            let f = (h + pulse).min(1.0);
            for v in [8.0, 16.0] {
                pen.faded(f * 0.7).line(&[(v, 4.0), (v, 20.0)]);
                pen.faded(f * 0.7).line(&[(4.0, v), (20.0, v)]);
            }
        }
        Icon::Merge => {
            let k = 1.5 * h + 1.5 * pulse;
            pen.arrow((4.0 + k, 4.5), (10.0, 12.5), 2.3);
            pen.arrow((20.0 - k, 4.5), (14.0, 12.5), 2.3);
            pen.dot(12.0, 17.0, 2.4 + 0.5 * pulse);
            pen.faded(0.5).line(&[(5.0, 20.5), (19.0, 20.5)]);
        }
        Icon::Fill => {
            let pts = [
                (12.0, 3.8),
                (20.0, 9.6),
                (17.0, 19.6),
                (7.0, 19.6),
                (4.0, 9.6),
            ];
            pen.fill(&pts, 0.18 + 0.4 * h + 0.3 * pulse);
            pen.closed(&pts);
            for p in pts {
                pen.dot(p.0, p.1, 1.4);
            }
        }
        Icon::SelectAll => {
            let k = 3.5 - 1.0 * h;
            let c = 5.0;
            for (x, y, dx, dy) in [
                (k, k, 1.0, 1.0),
                (24.0 - k, k, -1.0, 1.0),
                (24.0 - k, 24.0 - k, -1.0, -1.0),
                (k, 24.0 - k, 1.0, -1.0),
            ] {
                pen.line(&[(x, y + dy * c), (x, y), (x + dx * c, y)]);
            }
            pen.rect_fill(8.0, 8.0, 16.0, 16.0, 0.35 + 0.3 * pulse);
            pen.rect(8.0, 8.0, 16.0, 16.0);
        }
        Icon::Linked => {
            let d = 1.2 * h + 1.2 * pulse;
            let link = |p: Pen, cx: f32, cy: f32| {
                let p = p.rotated(-0.785, cx, cy);
                let mut pts = Pen::ellipse_pts(cx - 3.0, cy, 3.2, 3.2, PI * 0.5, PI * 1.5, 10);
                pts.extend(Pen::ellipse_pts(
                    cx + 3.0,
                    cy,
                    3.2,
                    3.2,
                    -PI * 0.5,
                    PI * 0.5,
                    10,
                ));
                p.closed(&pts);
            };
            link(pen, 8.8 - d, 15.2 + d);
            link(pen, 15.2 + d, 8.8 - d);
        }
        Icon::Undo | Icon::Redo => {
            let sign = if icon == Icon::Undo { 1.0 } else { -1.0 };
            let p = pen.rotated(-0.5 * pulse * sign - 0.12 * h * sign, 12.0, 12.0);
            if icon == Icon::Undo {
                p.arc_arrow(12.5, 13.0, 7.0, 0.5, -3.5, 2.6);
            } else {
                p.arc_arrow(11.5, 13.0, 7.0, PI - 0.5, PI + 3.5, 2.6);
            }
        }
        Icon::Frame => {
            let k = 4.0 - 1.4 * h - pulse;
            let c = 4.5;
            for (x, y, dx, dy) in [
                (k, k, 1.0, 1.0),
                (24.0 - k, k, -1.0, 1.0),
                (24.0 - k, 24.0 - k, -1.0, -1.0),
                (k, 24.0 - k, 1.0, -1.0),
            ] {
                pen.line(&[(x, y + dy * c), (x, y), (x + dx * c, y)]);
            }
            pen.circle(12.0, 12.0, 3.0 + pulse);
        }
        Icon::Solidify => {
            let d = 5.5 + 1.2 * h + pulse;
            let top = [(3.5, 8.0), (13.5, 4.0), (20.5, 7.0), (10.5, 11.0)];
            let bottom: Vec<(f32, f32)> = top.iter().map(|&(x, y)| (x, y + d)).collect();
            pen.fill(&bottom, 0.15);
            pen.closed(&bottom);
            for k in [0, 2, 3] {
                pen.line(&[top[k], bottom[k]]);
            }
            pen.fill(&top, 0.4);
            pen.closed(&top);
        }
        Icon::DropFloor => {
            let y = 12.0 + 1.6 * h + 2.0 * pulse;
            pen.arrow((12.0, 3.0), (12.0, y), 2.8);
            pen.line(&[(3.5, 18.0), (20.5, 18.0)]);
            for k in 0..5 {
                let x = 5.0 + k as f32 * 3.6;
                pen.faded(0.6).line(&[(x, 18.0), (x - 2.0, 21.0)]);
            }
        }
        Icon::Mirror => {
            pen.faded(0.7).dashed_rect(12.0, 3.0, 12.0, 21.0, h * 3.0);
            pen.fill(&[(10.0, 6.0), (10.0, 18.0), (4.0, 18.0)], 0.5);
            pen.closed(&[(10.0, 6.0), (10.0, 18.0), (4.0, 18.0)]);
            let k = 1.0 - (h + pulse).min(1.0) * 2.0;
            let x =
                |v: f32| 12.0 + (v - 12.0) * k.abs().max(0.15) * if k < 0.0 { -1.0 } else { 1.0 };
            pen.closed(&[(x(14.0), 6.0), (x(14.0), 18.0), (x(20.0), 18.0)]);
        }
        Icon::Align => {
            pen.line(&[(4.5, 3.5), (4.5, 20.5)]);
            let s = 2.0 * (1.0 - h) + pulse * 2.0;
            pen.rect(4.5 + s * 0.3, 6.0, 19.0, 10.5);
            pen.rect_fill(4.5 + s * 0.3, 6.0, 19.0, 10.5, 0.3);
            pen.rect(4.5 + s, 13.5, 14.0, 18.0);
            pen.rect_fill(4.5 + s, 13.5, 14.0, 18.0, 0.3);
        }
        Icon::Invert => {
            let p = pen.rotated(turn * PI + 0.35 * h, 12.0, 12.0);
            p.circle(12.0, 12.0, 8.5);
            let mut half = Pen::ellipse_pts(12.0, 12.0, 8.5, 8.5, PI * 0.75, PI * 1.75, 16);
            half.push((12.0, 12.0));
            p.fill(&half, 0.45);
            p.line(&[(6.0, 18.0), (18.0, 6.0)]);
            pen.line(&[(7.0, 9.5), (11.0, 9.5)]);
            pen.line(&[(9.0, 7.5), (9.0, 11.5)]);
            pen.line(&[(13.0, 15.0), (17.0, 15.0)]);
        }
        Icon::XRay => {
            pen.rect_fill(4.0, 4.0, 15.0, 15.0, 0.35);
            pen.rect(4.0, 4.0, 15.0, 15.0);
            let o = 5.0 + 1.0 * h;
            pen.faded(0.8)
                .dashed_rect(4.0 + o, 4.0 + o, 15.0 + o, 15.0 + o, h * 3.0);
        }
        Icon::Snap => {
            let p = pen.rotated(0.25 * h - 0.3 * pulse, 12.0, 12.0);
            let mut pts = vec![(6.0, 4.0), (6.0, 12.0)];
            pts.extend(Pen::ellipse_pts(12.0, 12.0, 6.0, 6.5, PI, 0.0, 14));
            pts.push((18.0, 4.0));
            p.line(&pts);
            p.thick(1.8).line(&[(6.0, 4.0), (6.0, 6.5)]);
            p.thick(1.8).line(&[(18.0, 4.0), (18.0, 6.5)]);
        }
        Icon::Multi => {
            pen.rect(3.5, 7.0, 13.5, 17.0);
            pen.rect_fill(3.5, 7.0, 13.5, 17.0, 0.3);
            let p = pen.rotated(turn * PI * 0.5 + 0.2 * h, 17.0, 12.0);
            p.line(&[(17.0, 8.0), (17.0, 16.0)]);
            p.line(&[(13.0, 12.0), (21.0, 12.0)]);
        }
        Icon::Vertex | Icon::Edge | Icon::Face => {
            let q = [(4.5, 6.0), (19.5, 4.5), (18.0, 19.5), (6.0, 18.0)];
            if icon == Icon::Face {
                pen.fill(&q, 0.35 + 0.3 * h);
            }
            pen.faded(0.75).closed(&q);
            match icon {
                Icon::Vertex => {
                    for p in q {
                        pen.dot(p.0, p.1, 1.8 + 0.6 * h + pulse * 0.6);
                    }
                }
                Icon::Edge => pen.thick(1.6 + 0.4 * h).line(&[q[1], q[2]]),
                _ => {}
            }
        }
        // ---- Sculpt brushes
        Icon::Draw => {
            let ry = 6.5 + 1.8 * h + pulse;
            let mut pts = vec![(3.0, 18.0), (5.5, 18.0)];
            pts.extend(Pen::ellipse_pts(12.0, 18.0, 6.5, ry, PI, TAU, 18));
            pts.extend([(18.5, 18.0), (21.0, 18.0)]);
            pen.line(&pts);
            let mut fill = Pen::ellipse_pts(12.0, 18.0, 6.5, ry, PI, TAU, 18);
            fill.push((12.0, 18.0));
            pen.fill(&fill, 0.25);
        }
        Icon::Clay => {
            let p = pen.thick(1.5);
            let k = 1.5 * h + pulse;
            p.line(&[(4.0, 18.0), (20.0, 18.0)]);
            p.line(&[(6.0 + k * 0.5, 13.5), (18.0 + k * 0.5, 13.5)]);
            p.line(&[(8.0 + k, 9.0), (16.0 + k, 9.0)]);
            pen.faded(0.5)
                .line(&[(10.0 + k * 1.5, 5.0), (14.0 + k * 1.5, 5.0)]);
        }
        Icon::Inflate => {
            let r = 4.3 + 1.5 * h + 1.2 * pulse;
            pen.circle(12.0, 12.0, r);
            pen.faded(0.25)
                .fill(&Pen::ellipse_pts(12.0, 12.0, r, r, 0.0, TAU, 24), 1.0);
            for k in 0..4 {
                let a = PI * 0.25 + k as f32 * PI * 0.5;
                let (c, s) = (a.cos(), a.sin());
                let r0 = r + 2.0;
                let r1 = r + 4.8;
                pen.arrow(
                    (12.0 + c * r0, 12.0 + s * r0),
                    (12.0 + c * r1, 12.0 + s * r1),
                    1.6,
                );
            }
        }
        Icon::Smooth => {
            let amp = 4.0 * (1.0 - 0.75 * h) * (1.0 - 0.5 * pulse);
            let wave = |y0: f32, amp: f32| -> Vec<(f32, f32)> {
                (0..=20)
                    .map(|i| {
                        let x = 3.0 + 18.0 * i as f32 / 20.0;
                        (x, y0 + amp * (x * 0.75).sin())
                    })
                    .collect()
            };
            pen.line(&wave(10.5, amp));
            pen.faded(0.5).line(&wave(16.0, amp * 0.6));
        }
        Icon::Flatten => {
            let y = 6.5 + 3.0 * h + 1.5 * pulse;
            pen.rect_fill(5.0, y, 19.0, y + 3.2, 0.45);
            pen.rect(5.0, y, 19.0, y + 3.2);
            let amp = 1.8 * (1.0 - h);
            let pts: Vec<(f32, f32)> = (0..=18)
                .map(|i| {
                    let x = 3.0 + 18.0 * i as f32 / 18.0;
                    (x, 17.5 - amp * ((x - 3.0) * 0.6).sin().abs())
                })
                .collect();
            pen.line(&pts);
        }
        Icon::Pinch => {
            let k = 1.4 * h + 1.2 * pulse;
            pen.faded(0.7).line(&[(12.0, 4.0), (12.0, 20.0)]);
            pen.arrow((3.5, 12.0), (9.5 + k * 0.5, 12.0), 2.3);
            pen.arrow((20.5, 12.0), (14.5 - k * 0.5, 12.0), 2.3);
        }
        Icon::Crease => {
            let d = 17.0 + 1.6 * h + pulse;
            pen.line(&[(3.5, 7.0), (12.0, d), (20.5, 7.0)]);
            pen.faded(0.45).line(&[(3.5, 11.0), (12.0, d + 3.5)]);
            pen.faded(0.45).line(&[(12.0, d + 3.5), (20.5, 11.0)]);
        }
        Icon::Grab => {
            let p = pen.moved(1.2 * h + pulse, -1.2 * h - pulse);
            p.dot(12.0, 12.0, 2.6);
            for (dx, dy) in [(1.0, 0.0), (-1.0, 0.0), (0.0, 1.0), (0.0, -1.0)] {
                p.arrow(
                    (12.0 + dx * 4.5, 12.0 + dy * 4.5),
                    (12.0 + dx * 8.5, 12.0 + dy * 8.5),
                    1.9,
                );
            }
        }
        Icon::Snake => {
            let phase = 1.3 * h + 3.0 * pulse;
            let pts: Vec<(f32, f32)> = (0..=24)
                .map(|i| {
                    let t = i as f32 / 24.0;
                    let x = 3.5 + 15.0 * t;
                    (x, 14.0 + 4.5 * (t * TAU * 0.9 + phase).sin() - 6.0 * t * t)
                })
                .collect();
            let tip = *pts.last().unwrap();
            pen.line(&pts);
            pen.dot(tip.0, tip.1, 2.2);
        }
        Icon::Mask => {
            let p = pen.rotated(0.6 * h + turn * PI, 12.0, 12.0);
            p.circle(12.0, 12.0, 8.0);
            let mut half = Pen::ellipse_pts(12.0, 12.0, 8.0, 8.0, PI * 0.5, PI * 1.5, 16);
            half.push((12.0, 12.0));
            p.fill(&half, 0.6);
            p.line(&[(12.0, 4.0), (12.0, 20.0)]);
        }
        // ---- Architecture
        Icon::Wall => {
            pen.rect(3.0, 5.5, 21.0, 18.5);
            pen.rect_fill(3.0, 5.5, 21.0, 18.5, 0.15 + 0.15 * a.selected);
            pen.line(&[(3.0, 9.8), (21.0, 9.8)]);
            pen.line(&[(3.0, 14.2), (21.0, 14.2)]);
            let s = 1.6 * h + pulse;
            for x in [9.0, 15.0] {
                pen.line(&[(x, 5.5), (x, 9.8)]);
                pen.line(&[(x, 14.2), (x, 18.5)]);
            }
            for x in [6.0 + s, 12.0 + s, 18.0 + s] {
                if x < 20.5 {
                    pen.line(&[(x, 9.8), (x, 14.2)]);
                }
            }
        }
        Icon::Window => {
            pen.rect_fill(5.0, 4.0, 19.0, 19.0, 0.12 + 0.3 * h + 0.2 * pulse);
            pen.rect(5.0, 4.0, 19.0, 19.0);
            pen.line(&[(12.0, 4.0), (12.0, 19.0)]);
            pen.line(&[(5.0, 11.5), (19.0, 11.5)]);
            pen.thick(1.3).line(&[(3.5, 20.3), (20.5, 20.3)]);
            pen.faded(0.7 * h).line(&[(7.0, 9.5), (9.5, 6.5)]);
        }
        Icon::Door => {
            pen.line(&[(5.5, 21.0), (5.5, 3.0), (18.5, 3.0), (18.5, 21.0)]);
            pen.line(&[(3.0, 21.0), (21.0, 21.0)]);
            let open = (0.75 * h + 0.6 * pulse).min(1.0);
            let x1 = 17.5 - 8.5 * open;
            let leaf = [
                (6.5, 4.0),
                (x1, 4.0 + 2.2 * open),
                (x1, 21.0 - 1.2 * open),
                (6.5, 21.0),
            ];
            pen.fill(&leaf, 0.3);
            pen.closed(&leaf);
            pen.dot(x1 - 2.0, 12.5 + 0.5 * open, 1.3);
        }
        Icon::Arch => {
            let mut outer = vec![(3.5, 21.0), (3.5, 10.0)];
            outer.extend(Pen::ellipse_pts(12.0, 10.0, 8.5, 7.0, PI, TAU, 16));
            outer.push((20.5, 21.0));
            pen.line(&outer);
            let r = 4.0 + 0.8 * h;
            let mut inner = vec![(12.0 - r, 21.0), (12.0 - r, 12.5)];
            inner.extend(Pen::ellipse_pts(12.0, 12.5, r, r, PI, TAU, 14));
            inner.push((12.0 + r, 21.0));
            pen.line(&inner);
            pen.dot(12.0, 3.0 + 1.0 * (1.0 - h) - pulse, 1.4);
        }
        Icon::Floor => {
            let p = pen.moved(0.0, -1.2 * h - pulse);
            let top = [(3.0, 12.0), (13.0, 7.0), (21.0, 11.0), (11.0, 16.0)];
            p.fill(&top, 0.35);
            p.closed(&top);
            p.line(&[
                (3.0, 12.0),
                (3.0, 14.8),
                (11.0, 18.8),
                (21.0, 13.8),
                (21.0, 11.0),
            ]);
            p.line(&[(11.0, 16.0), (11.0, 18.8)]);
            pen.faded(0.4 * h).line(&[(5.0, 20.5), (19.0, 20.5)]);
        }
        Icon::Stairs => {
            let pts = [
                (3.0, 20.0),
                (3.0, 16.0),
                (7.5, 16.0),
                (7.5, 12.0),
                (12.0, 12.0),
                (12.0, 8.0),
                (16.5, 8.0),
                (16.5, 4.0),
                (21.0, 4.0),
                (21.0, 20.0),
            ];
            pen.closed(&pts);
            pen.fill(&[(3.0, 20.0), (21.0, 4.0), (21.0, 20.0)], 0.2);
            let t = (h * 0.85 + pulse * 0.4).min(1.0) * 3.0;
            let k = t.floor().min(3.0);
            let f = t - k;
            let x = 5.25 + 4.5 * (k + f);
            let y = 14.2
                - 4.0 * k
                - 4.0 * (f * PI * 0.5).sin().powi(2) * if k < 3.0 { 1.0 } else { 0.0 };
            pen.faded((h * 1.5).min(1.0)).dot(x, y, 1.5);
        }
        Icon::Column => {
            pen.line(&[(5.5, 4.0), (18.5, 4.0)]);
            pen.line(&[(7.0, 6.5), (17.0, 6.5)]);
            pen.line(&[(5.5, 4.0), (7.0, 6.5)]);
            pen.line(&[(18.5, 4.0), (17.0, 6.5)]);
            pen.line(&[(8.8, 6.5), (9.2, 17.5)]);
            pen.line(&[(15.2, 6.5), (14.8, 17.5)]);
            pen.faded(0.4 + 0.4 * h).line(&[(12.0, 8.0), (12.0, 16.0)]);
            pen.line(&[(7.0, 17.5), (17.0, 17.5)]);
            pen.line(&[(5.5, 20.3), (18.5, 20.3)]);
            pen.line(&[(7.0, 17.5), (5.5, 20.3)]);
            pen.line(&[(17.0, 17.5), (18.5, 20.3)]);
        }
        Icon::Roof => {
            let lift = 1.4 * h + pulse;
            pen.line(&[(2.5, 12.5), (12.0, 3.8 - lift), (21.5, 12.5)]);
            pen.fill(&[(2.5, 12.5), (12.0, 3.8 - lift), (21.5, 12.5)], 0.25);
            pen.line(&[(5.5, 11.0), (5.5, 20.5), (18.5, 20.5), (18.5, 11.0)]);
            pen.line(&[
                (15.5, 7.0 - lift * 0.6),
                (15.5, 4.2),
                (17.7, 4.2),
                (17.7, 9.0 - lift * 0.4),
            ]);
            pen.faded(0.35 * h).line(&[(16.6, 3.0), (17.6, 1.2)]);
        }
        // ---- Primitives
        Icon::Plane => {
            let p = pen.moved(0.0, -h);
            let q = [(3.0, 14.0), (13.0, 8.0), (21.0, 11.0), (11.0, 17.0)];
            p.fill(&q, 0.3);
            p.closed(&q);
        }
        Icon::Sphere => {
            pen.circle(12.0, 12.0, 8.2);
            pen.faded(0.25)
                .fill(&Pen::ellipse_pts(12.0, 12.0, 8.2, 8.2, 0.0, TAU, 28), 1.0);
            pen.faded(0.8).ellipse(12.0, 12.0, 8.2, 2.8);
            let rx = (2.8 + 2.5 * h).min(8.2);
            pen.faded(0.6).ellipse(12.0, 12.0, rx, 8.2);
        }
        Icon::Ico => {
            let p = pen.rotated(0.3 * h + turn * PI / 3.0, 12.0, 12.0);
            let hex: Vec<(f32, f32)> = (0..6)
                .map(|k| {
                    let a = -PI * 0.5 + k as f32 * PI / 3.0;
                    (12.0 + 8.5 * a.cos(), 12.0 + 8.5 * a.sin())
                })
                .collect();
            p.fill(&hex, 0.2);
            p.closed(&hex);
            p.faded(0.75).closed(&[hex[1], hex[3], hex[5]]);
            for k in [1, 3, 5] {
                p.faded(0.5).line(&[hex[k], hex[(k + 1) % 6]]);
            }
        }
        Icon::Cylinder => {
            let p = pen.moved(0.0, -0.8 * h);
            p.ellipse(12.0, 6.0, 7.0, 2.6);
            p.fill(&Pen::ellipse_pts(12.0, 6.0, 7.0, 2.6, 0.0, TAU, 24), 0.35);
            p.line(&[(5.0, 6.0), (5.0, 18.0)]);
            p.line(&[(19.0, 6.0), (19.0, 18.0)]);
            p.line(&Pen::ellipse_pts(12.0, 18.0, 7.0, 2.6, 0.0, PI, 14));
        }
        Icon::Cone => {
            let apex = (12.0, 3.5 - 1.2 * h);
            p_cone(pen, apex);
        }
        Icon::Torus => {
            let p = pen.rotated(0.15 * h, 12.0, 12.0);
            p.ellipse(12.0, 12.0, 9.0, 5.5);
            p.fill(&Pen::ellipse_pts(12.0, 12.0, 9.0, 5.5, 0.0, TAU, 28), 0.2);
            p.line(&Pen::ellipse_pts(12.0, 11.0, 4.2, 1.8, 0.0, PI, 12));
            p.faded(0.7)
                .line(&Pen::ellipse_pts(12.0, 12.6, 3.0, 1.2, PI, TAU, 12));
        }
        Icon::Capsule => {
            let p = pen.rotated(0.3 * h, 12.0, 12.0);
            let mut pts = Pen::ellipse_pts(12.0, 8.0, 4.8, 4.8, PI, TAU, 12);
            pts.extend(Pen::ellipse_pts(12.0, 16.0, 4.8, 4.8, 0.0, PI, 12));
            p.fill(&pts, 0.25);
            p.closed(&pts);
        }
        Icon::Ball => {
            pen.circle(12.0, 12.0, 8.2);
            pen.faded(0.3)
                .fill(&Pen::ellipse_pts(12.0, 12.0, 8.2, 8.2, 0.0, TAU, 28), 1.0);
            let p = pen.rotated(0.4 * h, 12.0, 12.0).faded(0.6);
            p.line(&Pen::ellipse_pts(12.0, 12.0, 8.2, 3.0, 0.0, PI, 12));
            p.line(&Pen::ellipse_pts(
                12.0,
                12.0,
                3.0,
                8.2,
                -PI * 0.5,
                PI * 0.5,
                12,
            ));
            pen.faded(0.8).dot(9.0, 8.5, 1.5);
        }
        Icon::Chip => {
            let p = pen.rotated(0.12 * turn, 12.0, 12.0);
            p.rect_fill(6.5, 6.5, 17.5, 17.5, 0.22 + 0.25 * a.selected);
            p.rect(6.5, 6.5, 17.5, 17.5);
            p.faded(0.75).rect(9.5, 9.5, 14.5, 14.5);
            for k in 0..3 {
                let t = 9.0 + 3.0 * k as f32;
                let out = 3.2 + 0.8 * h;
                p.line(&[(t, 6.5), (t, 6.5 - out)]);
                p.line(&[(t, 17.5), (t, 17.5 + out)]);
                p.line(&[(6.5, t), (6.5 - out, t)]);
                p.line(&[(17.5, t), (17.5 + out, t)]);
            }
            p.faded(0.5 + 0.5 * pulse)
                .dot(12.0, 12.0, 1.2 + 0.6 * pulse);
        }
        Icon::Play => {
            let p = pen.moved(0.8 * h, 0.0);
            let s = 1.0 + 0.12 * pulse;
            let pts = [
                (8.0 - 0.5 * s, 12.0 - 7.0 * s),
                (8.0 - 0.5 * s, 12.0 + 7.0 * s),
                (8.0 + 11.0 * s, 12.0),
            ];
            p.fill(&pts, 0.35 + 0.4 * a.selected);
            p.closed(&pts);
        }
        Icon::Stop => {
            let d = 6.5 - 0.6 * pulse;
            let pts = [
                (12.0 - d, 12.0 - d),
                (12.0 + d, 12.0 - d),
                (12.0 + d, 12.0 + d),
                (12.0 - d, 12.0 + d),
            ];
            pen.fill(&pts, 0.3 + 0.2 * h);
            pen.closed(&pts);
        }
        Icon::Upload => {
            let lift = -2.0 * h - 3.0 * pulse;
            pen.line(&[(5.0, 15.0), (5.0, 19.5), (19.0, 19.5), (19.0, 15.0)]);
            pen.moved(0.0, lift).arrow((12.0, 15.5), (12.0, 4.5), 3.6);
        }
        Icon::Download => {
            let drop = 1.5 * h + 3.0 * pulse;
            pen.line(&[(5.0, 15.0), (5.0, 19.5), (19.0, 19.5), (19.0, 15.0)]);
            pen.moved(0.0, drop - 1.5)
                .arrow((12.0, 4.0), (12.0, 15.0), 3.6);
        }
        Icon::Wifi => {
            let wave = (a.click.min(1.0) * 3.0).floor() as i32;
            for k in 0..3 {
                let r = 4.5 + 4.2 * k as f32;
                let lit = h > 0.5 || a.click >= 1.0 || wave >= k;
                pen.faded(if lit { 1.0 } else { 0.35 })
                    .arc(12.0, 19.0, r, -PI * 0.78, -PI * 0.22);
            }
            pen.dot(12.0, 18.6, 1.8);
        }
        Icon::Lamp => {
            let glow = (0.25 + 0.5 * a.selected + 0.3 * h + 0.5 * pulse).min(1.0);
            let bulb = Pen::ellipse_pts(12.0, 10.0, 6.2, 6.2, PI * 0.78, PI * 2.22, 26);
            let mut shape = bulb.clone();
            shape.extend([(14.2, 17.0), (9.8, 17.0)]);
            pen.fill(&shape, glow * 0.5);
            pen.line(&bulb);
            pen.line(&[(bulb[0].0, bulb[0].1), (9.8, 17.0)]);
            pen.line(&[
                (bulb[bulb.len() - 1].0, bulb[bulb.len() - 1].1),
                (14.2, 17.0),
            ]);
            pen.line(&[(9.6, 17.2), (14.4, 17.2)]);
            pen.line(&[(10.2, 20.0), (13.8, 20.0)]);
            if a.selected > 0.3 || pulse > 0.1 {
                let f = pen.faded((a.selected + pulse).min(1.0) * 0.8);
                f.line(&[(3.0, 10.0), (1.6, 10.0)]);
                f.line(&[(21.0, 10.0), (22.4, 10.0)]);
                f.line(&[(5.6, 3.6), (4.6, 2.6)]);
                f.line(&[(18.4, 3.6), (19.4, 2.6)]);
            }
        }
        Icon::Dimmer => {
            let k = 0.5 + 0.35 * (h + pulse).min(1.0);
            pen.circle(12.0, 12.0, 8.0);
            let half = Pen::ellipse_pts(12.0, 12.0, 8.0, 8.0, -PI * 0.5, PI * 0.5, 16);
            pen.fill(&half, 0.45);
            let a1 = -PI * 0.5 + PI * 2.0 * k;
            pen.faded(0.9)
                .line(&[(12.0, 12.0), (12.0 + 5.5 * a1.cos(), 12.0 + 5.5 * a1.sin())]);
            pen.dot(12.0, 12.0, 1.4);
        }
        Icon::ServoArm => {
            pen.rect_fill(4.0, 11.0, 20.0, 20.0, 0.2);
            pen.rect(4.0, 11.0, 20.0, 20.0);
            pen.circle(9.0, 11.0, 2.4);
            let ang = -0.9 + 0.7 * h + 1.2 * pulse;
            let p = pen.rotated(ang, 9.0, 11.0);
            p.line(&[(9.0, 11.0), (19.5, 11.0)]);
            p.dot(19.5, 11.0, 1.3);
        }
        Icon::Bell => {
            let p = pen.rotated(0.35 * (pulse * 9.0).sin() * pulse + 0.12 * h, 12.0, 3.5);
            let mut body = vec![(5.0, 17.0)];
            body.extend(Pen::ellipse_pts(12.0, 10.0, 6.0, 6.0, PI, TAU, 16));
            body.push((19.0, 17.0));
            p.fill(&body, 0.25);
            p.line(&body);
            p.line(&[(4.0, 17.0), (20.0, 17.0)]);
            p.line(&[(12.0, 2.6), (12.0, 4.0)]);
            p.arc(12.0, 18.6, 2.0, 0.0, PI);
        }
        Icon::PushButton => {
            let press = 1.6 * (h * 0.5 + pulse).min(1.0);
            pen.rect_fill(4.0, 14.0, 20.0, 19.5, 0.2);
            pen.rect(4.0, 14.0, 20.0, 19.5);
            let p = pen.moved(0.0, press);
            p.fill(
                &[(8.0, 8.0), (16.0, 8.0), (16.0, 14.0), (8.0, 14.0)],
                0.35 + 0.3 * a.selected,
            );
            p.line(&[(8.0, 14.0), (8.0, 8.0), (16.0, 8.0), (16.0, 14.0)]);
            pen.line(&[(7.0, 19.5), (7.0, 22.0)]);
            pen.line(&[(17.0, 19.5), (17.0, 22.0)]);
        }
        Icon::Gauge => {
            pen.arc(12.0, 15.0, 9.0, PI, TAU);
            pen.line(&[(3.0, 15.0), (21.0, 15.0)]);
            for k in 1..4 {
                let t = PI + PI * k as f32 / 4.0;
                pen.faded(0.6).line(&[
                    (12.0 + 6.8 * t.cos(), 15.0 + 6.8 * t.sin()),
                    (12.0 + 8.2 * t.cos(), 15.0 + 8.2 * t.sin()),
                ]);
            }
            let t = PI * (1.3 + 0.35 * h + 0.3 * pulse);
            pen.line(&[(12.0, 15.0), (12.0 + 6.5 * t.cos(), 15.0 + 6.5 * t.sin())]);
            pen.dot(12.0, 15.0, 1.6);
        }
        Icon::Steps => {
            for k in 0..3 {
                let y = 5.5 + 6.5 * k as f32;
                let x = 4.0 + if k == 1 { 3.0 } else { 0.0 };
                let shift = if (k as f32) < (a.click * 3.0) && a.click < 1.0 {
                    1.5
                } else {
                    0.0
                };
                let p = pen.moved(shift + 0.6 * h * k as f32, 0.0);
                p.rect_fill(x, y - 2.2, 20.0, y + 2.2, 0.2 + 0.25 * a.selected);
                p.rect(x, y - 2.2, 20.0, y + 2.2);
            }
        }
        Icon::Pencil => {
            let p = pen
                .rotated(0.78 - 0.12 * h, 12.0, 12.0)
                .moved(0.0, -1.5 * pulse);
            let body = [(9.6, 3.0), (14.4, 3.0), (14.4, 16.0), (9.6, 16.0)];
            p.fill(&body, 0.22 + 0.3 * a.selected);
            p.closed(&body);
            p.line(&[(9.6, 6.0), (14.4, 6.0)]);
            p.fill(&[(9.6, 16.0), (14.4, 16.0), (12.0, 21.0)], 0.15);
            p.line(&[(9.6, 16.0), (12.0, 21.0), (14.4, 16.0)]);
            p.dot(12.0, 20.0, 0.9);
        }
        Icon::Eraser => {
            let p = pen
                .rotated(-0.6 + 0.1 * h, 12.0, 12.0)
                .moved(1.5 * pulse, 0.0);
            let body = [(5.0, 8.5), (19.0, 8.5), (19.0, 15.5), (5.0, 15.5)];
            p.fill(&body, 0.2);
            p.closed(&body);
            p.rect_fill(5.0, 8.5, 10.5, 15.5, 0.35 + 0.3 * a.selected);
            p.line(&[(10.5, 8.5), (10.5, 15.5)]);
            pen.faded(0.5).line(&[(4.0, 20.5), (20.0, 20.5)]);
        }
        Icon::Bucket => {
            let p = pen.rotated(-0.35 - 0.2 * pulse - 0.1 * h, 11.0, 12.0);
            let body = [(5.0, 8.0), (16.0, 8.0), (15.0, 19.0), (6.0, 19.0)];
            p.fill(&body, 0.2);
            p.closed(&body);
            p.arc(10.5, 8.0, 5.5, PI, TAU);
            let fill = 0.35 + 0.4 * a.selected;
            p.fill(&[(5.0, 8.0), (16.0, 8.0), (15.7, 11.0), (5.3, 11.0)], fill);
            let drop = 1.0 + 3.0 * pulse;
            pen.dot(19.0, 14.0 + drop, 1.8);
        }
        Icon::LineTool => {
            pen.line(&[(5.0, 19.0), (19.0, 5.0)]);
            let r = 1.8 + 0.5 * h;
            pen.dot(5.0, 19.0, r);
            pen.dot(19.0, 5.0, r);
        }
        Icon::ArcTool => {
            let lift = 2.0 * h + 2.0 * pulse;
            pen.line(&[
                (4.0, 18.0),
                (8.0, 8.0 - lift),
                (16.0, 8.0 - lift),
                (20.0, 18.0),
            ]);
            pen.faded(0.3).line(&[(4.0, 18.0), (20.0, 18.0)]);
            pen.dot(4.0, 18.0, 1.6);
            pen.dot(20.0, 18.0, 1.6);
        }
        Icon::BoxTool => {
            let g = 0.8 * h + pulse;
            pen.rect_fill(
                5.0 - g,
                6.0 - g,
                19.0 + g,
                18.0 + g,
                0.15 + 0.25 * a.selected,
            );
            pen.rect(5.0 - g, 6.0 - g, 19.0 + g, 18.0 + g);
        }
        Icon::CircleTool => {
            let r = 7.5 + 0.8 * h + pulse;
            pen.faded(0.2 + 0.25 * a.selected)
                .fill(&Pen::ellipse_pts(12.0, 12.0, r, r, 0.0, TAU, 28), 1.0);
            pen.circle(12.0, 12.0, r);
        }
        Icon::Polyline => {
            let pts = [(4.0, 18.0), (9.0, 7.0 - h), (14.0, 15.0), (20.0, 5.0 + h)];
            pen.line(&pts);
            for (x, y) in pts {
                pen.dot(x, y, 1.5 + 0.6 * pulse);
            }
        }
        Icon::Eyedropper => {
            let p = pen.rotated(0.78, 12.0, 12.0).moved(0.0, -h);
            p.rect_fill(10.0, 2.5, 14.0, 7.0, 0.5);
            p.rect(10.0, 2.5, 14.0, 7.0);
            p.line(&[(8.5, 7.0), (15.5, 7.0)]);
            p.line(&[
                (10.5, 7.0),
                (10.5, 17.0),
                (12.0, 21.0),
                (13.5, 17.0),
                (13.5, 7.0),
            ]);
            p.fill(
                &[
                    (10.5, 13.0),
                    (13.5, 13.0),
                    (13.5, 17.0),
                    (12.0, 21.0),
                    (10.5, 17.0),
                ],
                0.4 + 0.4 * pulse,
            );
        }
        Icon::Onion => {
            let spread = 3.6 + 1.2 * h + 1.5 * pulse;
            pen.faded(0.35).circle(12.0 - spread, 12.0, 5.5);
            pen.faded(0.35).circle(12.0 + spread, 12.0, 5.5);
            pen.faded(0.25 + 0.3 * a.selected)
                .fill(&Pen::ellipse_pts(12.0, 12.0, 5.5, 5.5, 0.0, TAU, 24), 1.0);
            pen.circle(12.0, 12.0, 5.5);
        }
        Icon::Keyframe => {
            let p = pen.rotated(PI * 0.25 + turn * PI * 0.5, 12.0, 12.0);
            let d = 6.0 + 0.6 * h;
            p.rect_fill(
                12.0 - d,
                12.0 - d,
                12.0 + d,
                12.0 + d,
                0.3 + 0.4 * a.selected,
            );
            p.rect(12.0 - d, 12.0 - d, 12.0 + d, 12.0 + d);
        }
        Icon::Interpolate => {
            let p = pen.rotated(PI * 0.25, 5.0, 12.0);
            p.rect_fill(2.5, 9.5, 7.5, 14.5, 0.5);
            p.rect(2.5, 9.5, 7.5, 14.5);
            let q = pen.rotated(PI * 0.25, 19.0, 12.0);
            q.rect_fill(16.5, 9.5, 21.5, 14.5, 0.5);
            q.rect(16.5, 9.5, 21.5, 14.5);
            for k in 0..3 {
                let x = 9.5 + 2.5 * k as f32;
                let lit = h > 0.3 || (a.click < 1.0 && (k as f32) < a.click * 3.0);
                pen.faded(if lit { 0.95 } else { 0.45 }).dot(x, 12.0, 1.1);
            }
        }
        Icon::Layers => {
            let gap = 3.6 + 1.2 * h + pulse;
            for k in 0..3 {
                let y = 12.0 + (k as f32 - 1.0) * gap;
                let pts = [(12.0, y - 4.0), (20.0, y), (12.0, y + 4.0), (4.0, y)];
                let p = pen.faded(if k == 0 { 1.0 } else { 0.55 + 0.2 * k as f32 });
                p.fill(&pts, if k == 0 { 0.3 + 0.3 * a.selected } else { 0.12 });
                p.closed(&pts);
            }
        }
        Icon::PrevKey | Icon::NextKey => {
            let flip = matches!(icon, Icon::PrevKey);
            let m = |x: f32| if flip { 24.0 - x } else { x };
            let push = (0.8 * h + 1.5 * pulse) * if flip { -1.0 } else { 1.0 };
            let p = pen.moved(push, 0.0);
            let tri = [(m(5.0), 6.0), (m(5.0), 18.0), (m(13.0), 12.0)];
            p.fill(&tri, 0.35);
            p.closed(&tri);
            let k = pen.rotated(PI * 0.25, m(17.0), 12.0).moved(push, 0.0);
            k.rect_fill(m(17.0) - 3.0, 9.0, m(17.0) + 3.0, 15.0, 0.5);
            k.rect(m(17.0) - 3.0, 9.0, m(17.0) + 3.0, 15.0);
        }
    }
}

fn p_cone(pen: Pen, apex: (f32, f32)) {
    let base = Pen::ellipse_pts(12.0, 18.0, 7.0, 2.6, 0.0, PI, 14);
    pen.fill(&[apex, (5.0, 18.0), (19.0, 18.0)], 0.25);
    pen.line(&[(5.0, 18.0), apex, (19.0, 18.0)]);
    pen.line(&base);
    pen.faded(0.4)
        .line(&Pen::ellipse_pts(12.0, 18.0, 7.0, 2.6, PI, TAU, 14));
}

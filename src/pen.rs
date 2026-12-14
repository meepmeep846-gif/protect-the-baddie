//! Stylus (Apple Pencil) input.
//!
//! egui only sees a pencil as one more touch, without telling it apart from a finger and with
//! one sample per frame. In the browser, pointer events do better: they mark the pencil with
//! `pointerType == "pen"`, carry its pressure and deliver every sample the pencil makes (up to
//! 240 a second on an iPad) through `getCoalescedEvents()`. This module listens to them directly
//! and queues the samples for the sculpt tools, so strokes follow the pencil exactly and fingers
//! can stay free for navigation (palm rejection).
//!
//! On native builds there is no stylus support yet: [`drain`] always returns nothing and a mouse
//! or tablet works through egui's ordinary pointer input.

use egui::Pos2;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
#[cfg_attr(not(target_arch = "wasm32"), allow(dead_code))]
pub enum PenPhase {
    /// The tip touched the screen.
    Down,
    /// The tip moved while touching.
    Move,
    /// The tip left the screen (or the stroke was cancelled).
    Up,
    /// The pencil hovers above the screen without touching (iPad Pro hover).
    Hover,
}

#[derive(Clone, Copy, Debug)]
pub struct PenSample {
    pub phase: PenPhase,
    /// Position in egui points.
    pub pos: Pos2,
    /// 0..1; 1 when the device reports no pressure.
    pub pressure: f32,
}

#[cfg(target_arch = "wasm32")]
mod imp {
    use super::{PenPhase, PenSample};
    use std::cell::RefCell;
    use std::collections::HashSet;
    use wasm_bindgen::prelude::*;
    use wasm_bindgen::JsCast;

    #[derive(Default)]
    struct State {
        queue: Vec<PenSample>,
        /// `Touch.identifier`s of touches made by a stylus or a resting palm.
        ignored_touches: HashSet<i32>,
        down: bool,
        zoom: f32,
        ctx: Option<egui::Context>,
    }

    thread_local! {
        static STATE: RefCell<State> = RefCell::new(State { zoom: 1.0, ..Default::default() });
    }

    fn canvas_origin() -> (f32, f32) {
        web_sys::window()
            .and_then(|w| w.document())
            .and_then(|d| d.get_element_by_id("polyforge_canvas"))
            .map(|c| {
                let r = c.get_bounding_client_rect();
                (r.left() as f32, r.top() as f32)
            })
            .unwrap_or((0.0, 0.0))
    }

    fn sample(
        e: &web_sys::PointerEvent,
        phase: PenPhase,
        origin: (f32, f32),
        zoom: f32,
    ) -> PenSample {
        let pressure = e.pressure();
        PenSample {
            phase,
            pos: egui::pos2(
                (e.client_x() as f32 - origin.0) / zoom,
                (e.client_y() as f32 - origin.1) / zoom,
            ),
            // A pen that is down but reports 0 has no pressure sensor.
            pressure: if phase == PenPhase::Hover || pressure > 0.0 {
                pressure
            } else {
                1.0
            },
        }
    }

    /// The samples merged into a `pointermove`, or the event itself.
    fn coalesced(e: &web_sys::PointerEvent) -> Vec<web_sys::PointerEvent> {
        let f = js_sys::Reflect::get(e, &JsValue::from_str("getCoalescedEvents")).ok();
        if let Some(f) = f.and_then(|f| f.dyn_into::<js_sys::Function>().ok()) {
            if let Ok(list) = f.call0(e) {
                let arr = js_sys::Array::from(&list);
                let v: Vec<web_sys::PointerEvent> = arr
                    .iter()
                    .filter_map(|x| x.dyn_into::<web_sys::PointerEvent>().ok())
                    .collect();
                if !v.is_empty() {
                    return v;
                }
            }
        }
        vec![e.clone()]
    }

    fn on_pointer(e: web_sys::PointerEvent) {
        if e.pointer_type() != "pen" {
            return;
        }
        let origin = canvas_origin();
        STATE.with(|s| {
            let mut s = s.borrow_mut();
            let zoom = s.zoom.max(0.1);
            match e.type_().as_str() {
                "pointerdown" => {
                    s.down = true;
                    let x = sample(&e, PenPhase::Down, origin, zoom);
                    s.queue.push(x);
                }
                "pointermove" => {
                    let phase = if s.down {
                        PenPhase::Move
                    } else {
                        PenPhase::Hover
                    };
                    for c in coalesced(&e) {
                        let x = sample(&c, phase, origin, zoom);
                        s.queue.push(x);
                    }
                }
                _ => {
                    // pointerup / pointercancel
                    if s.down {
                        s.down = false;
                        let x = sample(&e, PenPhase::Up, origin, zoom);
                        s.queue.push(x);
                    }
                }
            }
            // Don't let the queue grow without bound while the app is not reading it.
            if s.queue.len() > 4096 {
                let n = s.queue.len() - 4096;
                s.queue.drain(..n);
            }
            if let Some(ctx) = &s.ctx {
                ctx.request_repaint();
            }
        });
    }

    /// Contact radius (CSS px) above which a touch is taken for a palm.
    const PALM_RADIUS: i32 = 28;

    /// Remembers which touches a stylus or a palm makes (only `touchstart` is listened to).
    fn on_touch(e: web_sys::TouchEvent) {
        let list = e.changed_touches();
        STATE.with(|s| {
            let mut s = s.borrow_mut();
            for i in 0..list.length() {
                let Some(t) = list.get(i) else { continue };
                let kind = js_sys::Reflect::get(&t, &JsValue::from_str("touchType"))
                    .ok()
                    .and_then(|v| v.as_string());
                // A palm has a much larger contact area than a fingertip.
                let palm = t.radius_x().max(t.radius_y()) > PALM_RADIUS;
                if kind.as_deref() == Some("stylus") || palm {
                    s.ignored_touches.insert(t.identifier());
                } else {
                    s.ignored_touches.remove(&t.identifier());
                }
            }
        });
    }

    pub fn install(ctx: &egui::Context) {
        STATE.with(|s| s.borrow_mut().ctx = Some(ctx.clone()));
        let Some(window) = web_sys::window() else {
            return;
        };
        let opts = web_sys::AddEventListenerOptions::new();
        opts.set_capture(true);
        opts.set_passive(true);
        let pointer = Closure::<dyn FnMut(web_sys::PointerEvent)>::new(on_pointer);
        for name in ["pointerdown", "pointermove", "pointerup", "pointercancel"] {
            let _ = window.add_event_listener_with_callback_and_add_event_listener_options(
                name,
                pointer.as_ref().unchecked_ref(),
                &opts,
            );
        }
        pointer.forget();
        let touch = Closure::<dyn FnMut(web_sys::TouchEvent)>::new(on_touch);
        let _ = window.add_event_listener_with_callback_and_add_event_listener_options(
            "touchstart",
            touch.as_ref().unchecked_ref(),
            &opts,
        );
        touch.forget();
    }

    pub fn drain(zoom: f32) -> Vec<PenSample> {
        STATE.with(|s| {
            let mut s = s.borrow_mut();
            s.zoom = zoom;
            std::mem::take(&mut s.queue)
        })
    }

    pub fn is_ignored_touch(id: egui::TouchId) -> bool {
        STATE.with(|s| s.borrow().ignored_touches.contains(&(id.0 as i32)))
    }

    pub fn is_down() -> bool {
        STATE.with(|s| s.borrow().down)
    }
}

#[cfg(not(target_arch = "wasm32"))]
mod imp {
    use super::PenSample;

    pub fn install(_ctx: &egui::Context) {}
    pub fn drain(_zoom: f32) -> Vec<PenSample> {
        Vec::new()
    }
    pub fn is_ignored_touch(_id: egui::TouchId) -> bool {
        false
    }
    pub fn is_down() -> bool {
        false
    }
}

/// Starts listening for stylus events (web only).
pub fn install(ctx: &egui::Context) {
    imp::install(ctx)
}

/// Takes the stylus samples received since the last call. `zoom` is egui's zoom factor, used to
/// convert browser pixels to egui points.
pub fn drain(zoom: f32) -> Vec<PenSample> {
    imp::drain(zoom)
}

/// Whether an egui touch should be left alone: it comes from the stylus (handled through
/// [`drain`] instead) or from a palm resting on the screen.
pub fn is_ignored_touch(id: egui::TouchId) -> bool {
    imp::is_ignored_touch(id)
}

/// Whether the stylus tip is on the screen right now.
pub fn is_down() -> bool {
    imp::is_down()
}

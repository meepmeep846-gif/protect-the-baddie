//! Keyframe animation of object transforms, and the scene's timeline.
//!
//! A key stores a whole transform (location, rotation, scale) at a frame,
//! like Blender's "LocRotScale" key. For an object with a parent the key is
//! relative to the parent.

use crate::scene::Transform;
use glam::{Quat, Vec3};
use serde::{Deserialize, Serialize};

/// How the motion runs from one key to the next.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
pub enum Interp {
    /// Holds the value, then jumps.
    Constant,
    /// Straight, even speed.
    Linear,
    /// Smooth curve through the keys (eases in and out at the ends).
    #[default]
    Bezier,
}

impl Interp {
    pub const ALL: [Interp; 3] = [Interp::Bezier, Interp::Linear, Interp::Constant];
    pub fn label(self) -> &'static str {
        match self {
            Interp::Constant => "Constant",
            Interp::Linear => "Linear",
            Interp::Bezier => "Smooth",
        }
    }
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Key {
    pub frame: i32,
    pub t: Transform,
    #[serde(default)]
    pub interp: Interp,
}

/// Frame range, speed and the current frame.
#[derive(Clone, Debug, Serialize, Deserialize)]
#[serde(default)]
pub struct Timeline {
    pub start: i32,
    pub end: i32,
    pub fps: f32,
    /// The current frame (fractional while playing).
    pub frame: f32,
}

impl Default for Timeline {
    fn default() -> Self {
        Self {
            start: 1,
            end: 120,
            fps: 24.0,
            frame: 1.0,
        }
    }
}

impl Timeline {
    pub fn current(&self) -> i32 {
        self.frame.round() as i32
    }
}

/// Adds a key at `frame`, replacing one already there. Keys stay sorted.
pub fn insert(keys: &mut Vec<Key>, frame: i32, t: Transform, interp: Interp) {
    match keys.binary_search_by_key(&frame, |k| k.frame) {
        Ok(i) => {
            keys[i].t = t;
        }
        Err(i) => keys.insert(i, Key { frame, t, interp }),
    }
}

/// Removes the key at `frame`; true if there was one.
pub fn delete(keys: &mut Vec<Key>, frame: i32) -> bool {
    match keys.binary_search_by_key(&frame, |k| k.frame) {
        Ok(i) => {
            keys.remove(i);
            true
        }
        Err(_) => false,
    }
}

/// Cubic Hermite between p0 and p1 with slopes m0, m1 (per unit of u).
fn hermite(p0: f32, p1: f32, m0: f32, m1: f32, u: f32) -> f32 {
    let u2 = u * u;
    let u3 = u2 * u;
    (2.0 * u3 - 3.0 * u2 + 1.0) * p0
        + (u3 - 2.0 * u2 + u) * m0
        + (-2.0 * u3 + 3.0 * u2) * p1
        + (u3 - u2) * m1
}

/// The slope at key `i` (per frame) of one channel, flattened at peaks and at the ends
/// so the curve never overshoots (like Blender's "auto clamped" handles).
fn slope(f: &[f32], p: &[f32], i: usize) -> f32 {
    if i == 0 || i + 1 >= p.len() {
        return 0.0;
    }
    let (a, b) = (p[i] - p[i - 1], p[i + 1] - p[i]);
    if a * b <= 0.0 {
        return 0.0;
    }
    (p[i + 1] - p[i - 1]) / (f[i + 1] - f[i - 1]).max(1e-6)
}

/// The transform at `frame`, or None without keys.
pub fn sample(keys: &[Key], frame: f32) -> Option<Transform> {
    let first = keys.first()?;
    let last = keys.last()?;
    if keys.len() == 1 || frame <= first.frame as f32 {
        return Some(first.t.clone());
    }
    if frame >= last.frame as f32 {
        return Some(last.t.clone());
    }
    let i = keys.partition_point(|k| k.frame as f32 <= frame) - 1;
    let (a, b) = (&keys[i], &keys[i + 1]);
    let span = (b.frame - a.frame).max(1) as f32;
    let u = ((frame - a.frame as f32) / span).clamp(0.0, 1.0);
    match a.interp {
        Interp::Constant => Some(a.t.clone()),
        Interp::Linear => Some(Transform {
            location: a.t.location.lerp(b.t.location, u),
            rotation: a.t.rotation.slerp(b.t.rotation, u),
            scale: a.t.scale.lerp(b.t.scale, u),
        }),
        Interp::Bezier => {
            let frames: Vec<f32> = keys.iter().map(|k| k.frame as f32).collect();
            let channel = |get: &dyn Fn(&Transform) -> f32| -> f32 {
                let p: Vec<f32> = keys.iter().map(|k| get(&k.t)).collect();
                let m0 = slope(&frames, &p, i) * span;
                let m1 = slope(&frames, &p, i + 1) * span;
                hermite(p[i], p[i + 1], m0, m1, u)
            };
            let v = |sel: fn(&Transform) -> Vec3| {
                Vec3::new(
                    channel(&|t| sel(t).x),
                    channel(&|t| sel(t).y),
                    channel(&|t| sel(t).z),
                )
            };
            // Rotation: ease only where the motion starts or stops.
            let ease_in = if i == 0 { 0.0 } else { 1.0 };
            let ease_out = if i + 2 >= keys.len() { 0.0 } else { 1.0 };
            let ru = hermite(0.0, 1.0, ease_in, ease_out, u).clamp(0.0, 1.0);
            let mut rot: Quat = a.t.rotation.slerp(b.t.rotation, ru);
            if !rot.is_finite() {
                rot = a.t.rotation;
            }
            Some(Transform {
                location: v(|t| t.location),
                rotation: rot.normalize(),
                scale: v(|t| t.scale),
            })
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn at(x: f32) -> Transform {
        Transform {
            location: Vec3::new(x, 0.0, 0.0),
            ..Default::default()
        }
    }

    #[test]
    fn insert_keeps_keys_sorted_and_replaces() {
        let mut k = Vec::new();
        insert(&mut k, 10, at(1.0), Interp::Linear);
        insert(&mut k, 1, at(0.0), Interp::Linear);
        insert(&mut k, 10, at(2.0), Interp::Linear);
        assert_eq!(k.iter().map(|k| k.frame).collect::<Vec<_>>(), vec![1, 10]);
        assert_eq!(k[1].t.location.x, 2.0);
        assert!(delete(&mut k, 1));
        assert!(!delete(&mut k, 1));
    }

    #[test]
    fn interpolation_modes() {
        let mut k = Vec::new();
        insert(&mut k, 0, at(0.0), Interp::Linear);
        insert(&mut k, 10, at(10.0), Interp::Linear);
        assert!((sample(&k, 5.0).unwrap().location.x - 5.0).abs() < 1e-5);
        assert_eq!(sample(&k, -3.0).unwrap().location.x, 0.0);
        assert_eq!(sample(&k, 30.0).unwrap().location.x, 10.0);
        k[0].interp = Interp::Constant;
        assert_eq!(sample(&k, 9.0).unwrap().location.x, 0.0);
        k[0].interp = Interp::Bezier;
        let s = |f| sample(&k, f).unwrap().location.x;
        // Eases in and out, symmetric, and stays within the keys.
        assert!(s(1.0) < 1.0);
        assert!((s(5.0) - 5.0).abs() < 1e-4);
        for f in 0..=10 {
            assert!((0.0..=10.0).contains(&s(f as f32)));
        }
    }

    #[test]
    fn smooth_keys_do_not_overshoot_a_peak() {
        let mut k = Vec::new();
        insert(&mut k, 0, at(0.0), Interp::Bezier);
        insert(&mut k, 10, at(5.0), Interp::Bezier);
        insert(&mut k, 20, at(0.0), Interp::Bezier);
        for f in 0..=20 {
            let x = sample(&k, f as f32).unwrap().location.x;
            assert!(x <= 5.0 + 1e-4, "frame {f}: {x}");
        }
    }
}

//! Orbit camera (Z-up), with perspective/orthographic projection and screen-space helpers.

use glam::{Mat4, Vec2, Vec3, Vec4};
use serde::{Deserialize, Serialize};

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct Camera {
    pub target: Vec3,
    /// Rotation around Z, radians.
    pub yaw: f32,
    /// Elevation above the XY plane, radians.
    pub pitch: f32,
    pub distance: f32,
    pub fov_y: f32,
    pub ortho: bool,
}

impl Default for Camera {
    fn default() -> Self {
        Self {
            target: Vec3::new(0.0, 0.0, 0.5),
            yaw: (-60f32).to_radians(),
            pitch: 25f32.to_radians(),
            distance: 9.0,
            fov_y: 45f32.to_radians(),
            ortho: false,
        }
    }
}

/// Everything needed to map between world space and a viewport rectangle (in egui points).
#[derive(Clone, Copy, Debug)]
pub struct ViewInfo {
    pub view_proj: Mat4,
    pub inv_view_proj: Mat4,
    pub eye: Vec3,
    pub forward: Vec3,
    pub right: Vec3,
    pub up: Vec3,
    pub rect_min: Vec2,
    pub rect_size: Vec2,
    pub ortho: bool,
    /// Clip-space z offset that moves a point toward the camera by 100% of the view distance.
    pub depth_unit: f32,
}

impl Camera {
    pub fn forward(&self) -> Vec3 {
        -Vec3::new(
            self.pitch.cos() * self.yaw.cos(),
            self.pitch.cos() * self.yaw.sin(),
            self.pitch.sin(),
        )
    }

    pub fn eye(&self) -> Vec3 {
        self.target - self.forward() * self.distance
    }

    pub fn orbit(&mut self, delta: Vec2) {
        self.yaw -= delta.x * 0.006;
        self.pitch = (self.pitch + delta.y * 0.006).clamp(-1.5607, 1.5607);
    }

    pub fn zoom(&mut self, factor: f32) {
        self.distance = (self.distance / factor).clamp(0.05, 5000.0);
    }

    pub fn set_view(&mut self, yaw_deg: f32, pitch_deg: f32) {
        self.yaw = yaw_deg.to_radians();
        self.pitch = pitch_deg.to_radians().clamp(-1.5607, 1.5607);
    }

    pub fn view_info(&self, rect_min: Vec2, rect_size: Vec2) -> ViewInfo {
        let eye = self.eye();
        let forward = self.forward();
        let world_up = if self.pitch.abs() > 1.56 {
            Vec3::new(-self.yaw.cos(), -self.yaw.sin(), 0.0)
        } else {
            Vec3::Z
        };
        let view = glam::camera::rh::view::look_at_mat4(eye, self.target, world_up);
        let aspect = (rect_size.x / rect_size.y.max(1.0)).max(0.01);
        let near = (self.distance * 0.002).max(0.001);
        let far = self.distance * 100.0 + 100.0;
        let proj = if self.ortho {
            let h = self.distance * (self.fov_y * 0.5).tan();
            glam::camera::rh::proj::opengl::orthographic(-h * aspect, h * aspect, -h, h, -far, far)
        } else {
            glam::camera::rh::proj::opengl::perspective(self.fov_y, aspect, near, far)
        };
        let view_proj = proj * view;
        let right = forward.cross(world_up).normalize();
        let up = right.cross(forward);
        ViewInfo {
            view_proj,
            inv_view_proj: view_proj.inverse(),
            eye,
            forward,
            right,
            up,
            rect_min,
            rect_size,
            ortho: self.ortho,
            depth_unit: if self.ortho {
                self.distance / far
            } else {
                2.0 * near
            },
        }
    }

    /// Pan so that the point under the cursor follows it.
    pub fn pan(&mut self, delta_points: Vec2, viewport_height: f32) {
        let units_per_point =
            2.0 * self.distance * (self.fov_y * 0.5).tan() / viewport_height.max(1.0);
        let v = self.view_info(Vec2::ZERO, Vec2::new(1.0, 1.0));
        self.target += (-v.right * delta_points.x + v.up * delta_points.y) * units_per_point;
    }
}

impl ViewInfo {
    /// World → screen (egui points). Returns None when behind the camera.
    pub fn project(&self, p: Vec3) -> Option<Vec2> {
        let c = self.view_proj * Vec4::new(p.x, p.y, p.z, 1.0);
        if c.w <= 1e-6 {
            return None;
        }
        let ndc = c.truncate() / c.w;
        Some(Vec2::new(
            self.rect_min.x + (ndc.x * 0.5 + 0.5) * self.rect_size.x,
            self.rect_min.y + (0.5 - ndc.y * 0.5) * self.rect_size.y,
        ))
    }

    /// Screen (egui points) → world ray (origin, direction).
    pub fn ray(&self, screen: Vec2) -> (Vec3, Vec3) {
        let nx = (screen.x - self.rect_min.x) / self.rect_size.x * 2.0 - 1.0;
        let ny = 1.0 - (screen.y - self.rect_min.y) / self.rect_size.y * 2.0;
        let near = self.inv_view_proj.project_point3(Vec3::new(nx, ny, -1.0));
        let far = self.inv_view_proj.project_point3(Vec3::new(nx, ny, 1.0));
        let dir = (far - near).normalize();
        if self.ortho {
            // Start well behind the eye plane so objects behind the target are hittable.
            (near, dir)
        } else {
            (self.eye, dir)
        }
    }

    /// World units per screen point at a given world position.
    pub fn units_per_point(&self, at: Vec3) -> f32 {
        let a = self.project(at);
        let b = self.project(at + self.right);
        match (a, b) {
            (Some(a), Some(b)) => 1.0 / (b - a).length().max(1e-6),
            _ => 0.01,
        }
    }

    /// Converts a screen delta (points) at a depth into a world-space offset on the view plane.
    pub fn screen_delta_to_world(&self, at: Vec3, delta: Vec2) -> Vec3 {
        let u = self.units_per_point(at);
        (self.right * delta.x - self.up * delta.y) * u
    }
}

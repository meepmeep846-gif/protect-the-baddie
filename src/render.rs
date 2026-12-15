//! OpenGL / WebGL2 viewport renderer, driven from an egui paint callback.

use eframe::glow::{self, HasContext};
use glam::{Mat3, Mat4, Vec3};
use std::cell::RefCell;
use std::collections::HashMap;
use std::sync::Arc;

use crate::mesh::Mesh;

/// Floats per triangle vertex: position, shading normal, smooth normal (for outlines),
/// texture coordinate.
const TRI_STRIDE: usize = 11;
/// Floats per line instance: p0, p1, rgba.
pub const LINE_STRIDE: usize = 10;
/// Floats per point instance: position, rgba, size (px).
pub const POINT_STRIDE: usize = 8;
/// Floats per overlay triangle vertex: position, rgba.
pub const OVERLAY_TRI_STRIDE: usize = 7;

/// CPU-side geometry for one evaluated mesh, shared with the GPU cache by pointer identity.
pub struct MeshGpuData {
    /// Vertex data, TRI_STRIDE floats per vertex. Without `indices`, every three vertices form a
    /// triangle; with `indices`, the vertices are shared and the indices list the triangles.
    pub tris: Vec<f32>,
    pub edges: Vec<f32>,
    /// Triangle indices into `tris` (used by sculpt meshes, which change every frame).
    pub indices: Option<Arc<Vec<u32>>>,
}

impl MeshGpuData {
    pub fn build(mesh: &Mesh, smooth: bool) -> Self {
        Self::build_with(mesh, smooth, None)
    }

    /// Like `build`, with a weight per vertex (0..1) shown as a heat map instead of the UVs.
    pub fn build_with(mesh: &Mesh, smooth: bool, weights: Option<&[f32]>) -> Self {
        let smooth_normals = mesh.vertex_normals();
        let tris = mesh.triangles();
        let mut data = Vec::with_capacity(tris.len() * 3 * TRI_STRIDE);
        let face_normals: Vec<Vec3> = (0..mesh.faces.len()).map(|f| mesh.face_normal(f)).collect();
        let has_uvs = mesh.has_uvs();
        for t in &tris {
            let f = t.face as usize;
            for &i in &t.v {
                let p = mesh.positions[i as usize];
                let sn = smooth_normals[i as usize];
                let n = if smooth { sn } else { face_normals[f] };
                let uv = match weights {
                    Some(w) => glam::Vec2::new(w.get(i as usize).copied().unwrap_or(0.0), 0.0),
                    None if has_uvs => {
                        let c = mesh.faces[f].iter().position(|&x| x == i).unwrap_or(0);
                        mesh.uvs[f][c]
                    }
                    // What corner_uv gives without UVs, with the face normal worked out once.
                    None => crate::uv::box_uv(p, face_normals[f], 1.0),
                };
                data.extend_from_slice(&[
                    p.x, p.y, p.z, n.x, n.y, n.z, sn.x, sn.y, sn.z, uv.x, uv.y,
                ]);
            }
        }
        let mut edges = Vec::new();
        for (a, b) in mesh.edges() {
            let pa = mesh.positions[a as usize];
            let pb = mesh.positions[b as usize];
            edges.extend_from_slice(&[pa.x, pa.y, pa.z, pb.x, pb.y, pb.z, 1.0, 1.0, 1.0, 1.0]);
        }
        Self {
            tris: data,
            edges,
            indices: None,
        }
    }

    /// Indexed geometry with shared smooth vertices: positions and normals per vertex.
    ///
    /// A sculpt mask (0..1 per vertex) is drawn darker. It travels in the length of the third
    /// vector (normally the unit smooth normal): length 1 + mask.
    pub fn indexed(
        positions: &[Vec3],
        normals: &[Vec3],
        mask: Option<&[f32]>,
        indices: Arc<Vec<u32>>,
    ) -> Self {
        let mut data = Vec::with_capacity(positions.len() * TRI_STRIDE);
        for (i, (p, n)) in positions.iter().zip(normals).enumerate() {
            let m = n * (1.0 + mask.map_or(0.0, |m| m[i]));
            data.extend_from_slice(&[p.x, p.y, p.z, n.x, n.y, n.z, m.x, m.y, m.z, 0.0, 0.0]);
        }
        Self {
            tris: data,
            edges: Vec::new(),
            indices: Some(indices),
        }
    }

    pub fn triangle_count(&self) -> usize {
        match &self.indices {
            Some(i) => i.len() / 3,
            None => self.tris.len() / (3 * TRI_STRIDE),
        }
    }
}

pub struct ObjectDraw {
    pub id: u64,
    pub data: Arc<MeshGpuData>,
    pub model: Mat4,
    /// Linear RGB + alpha.
    pub color: [f32; 4],
    pub roughness: f32,
    pub metallic: f32,
    pub outline: Option<[f32; 4]>,
    pub wire: Option<[f32; 4]>,
    /// The color image, which replaces `color`.
    pub texture: Option<TexRef>,
    /// Weight Paint: the first texture coordinate holds a weight, drawn as a heat map.
    pub weights: bool,
}

/// An image to draw with, cached on the GPU by `id` and re-uploaded when `rev` changes.
#[derive(Clone)]
pub struct TexRef {
    pub id: u64,
    pub rev: u64,
    pub image: Arc<crate::texture::Image>,
    /// When only part of the image changed since revision `since`: that revision and the
    /// changed texels `[x0, y0, x1, y1]` (ends exclusive). Lets painting upload just that part.
    pub dirty: Option<(u64, [u32; 4])>,
}

struct GpuTexture {
    tex: glow::Texture,
    rev: u64,
    size: (u32, u32),
    used: bool,
}

#[derive(Default)]
pub struct Overlay {
    pub lines: Vec<f32>,
    pub points: Vec<f32>,
    pub tris: Vec<f32>,
}

impl Overlay {
    pub fn line(&mut self, a: Vec3, b: Vec3, c: [f32; 4]) {
        self.lines
            .extend_from_slice(&[a.x, a.y, a.z, b.x, b.y, b.z, c[0], c[1], c[2], c[3]]);
    }
    pub fn point(&mut self, p: Vec3, c: [f32; 4], size: f32) {
        self.points
            .extend_from_slice(&[p.x, p.y, p.z, c[0], c[1], c[2], c[3], size]);
    }
    pub fn tri(&mut self, a: Vec3, b: Vec3, c: Vec3, col: [f32; 4]) {
        for p in [a, b, c] {
            self.tris
                .extend_from_slice(&[p.x, p.y, p.z, col[0], col[1], col[2], col[3]]);
        }
    }
}

pub struct FrameDesc {
    pub view_proj: Mat4,
    pub eye: Vec3,
    pub forward: Vec3,
    pub right: Vec3,
    pub up: Vec3,
    pub target: Vec3,
    pub distance: f32,
    pub depth_unit: f32,
    pub objects: Vec<ObjectDraw>,
    pub overlay: Overlay,
    /// Drawn on top of everything (bones).
    pub front: Overlay,
    pub show_grid: bool,
    pub xray: bool,
    pub wireframe: bool,
    pub overlay_xray: bool,
    pub background: [f32; 3],
}

struct GpuMesh {
    ptr: usize,
    tri_vao: glow::VertexArray,
    tri_vbo: glow::Buffer,
    tri_count: i32,
    ibo: glow::Buffer,
    idx_ptr: usize,
    index_count: i32,
    edge_vao: glow::VertexArray,
    edge_vbo: glow::Buffer,
    edge_count: i32,
    used: bool,
}

struct Dynamic {
    vao: glow::VertexArray,
    vbo: glow::Buffer,
}

pub struct Renderer {
    mesh_prog: glow::Program,
    outline_prog: glow::Program,
    line_prog: glow::Program,
    point_prog: glow::Program,
    flat_prog: glow::Program,
    grid_prog: glow::Program,
    quad_vbo: glow::Buffer,
    grid_vao: glow::VertexArray,
    lines: Dynamic,
    points: Dynamic,
    tris: Dynamic,
    cache: HashMap<u64, GpuMesh>,
    textures: HashMap<u64, GpuTexture>,
    /// Uniform locations, looked up once: asking WebGL for them every draw is slow.
    ulocs: RefCell<HashMap<(glow::Program, &'static str), Option<glow::UniformLocation>>>,
}

const MESH_VS: &str = r#"
in vec3 a_pos;
in vec3 a_normal;
in vec3 a_smooth;
in vec2 a_uv;
uniform mat4 u_mvp;
uniform mat4 u_model;
uniform mat3 u_normal_mat;
out vec3 v_normal;
out vec3 v_world;
out float v_mask;
out vec2 v_uv;
void main() {
    v_uv = a_uv;
    v_mask = clamp(length(a_smooth) - 1.0, 0.0, 1.0);
    v_normal = u_normal_mat * a_normal;
    v_world = (u_model * vec4(a_pos, 1.0)).xyz;
    gl_Position = u_mvp * vec4(a_pos, 1.0);
}
"#;

const MESH_FS: &str = r#"
precision highp float;
in vec3 v_normal;
in vec3 v_world;
in float v_mask;
in vec2 v_uv;
uniform vec4 u_color;
uniform sampler2D u_tex;
uniform float u_use_tex;
uniform vec3 u_eye;
uniform vec3 u_key;
uniform vec3 u_fill;
uniform float u_rough;
uniform float u_metal;
out vec4 out_color;
void main() {
    vec3 n = normalize(v_normal);
    vec3 v = normalize(u_eye - v_world);
    float facing = dot(n, v);
    if (facing < 0.0) { n = -n; }
    // Image rows start at the top; v = 0 is the bottom of the image.
    vec3 base = u_use_tex > 0.5 ? texture(u_tex, vec2(v_uv.x, 1.0 - v_uv.y)).rgb : u_color.rgb;
    if (u_use_tex > 1.5) {
        // Weight heat map: blue 0, cyan, green, yellow, red 1.
        float w = clamp(v_uv.x, 0.0, 1.0);
        vec3 h = w < 0.25 ? mix(vec3(0.0, 0.0, 1.0), vec3(0.0, 1.0, 1.0), w * 4.0)
               : w < 0.5 ? mix(vec3(0.0, 1.0, 1.0), vec3(0.0, 1.0, 0.0), (w - 0.25) * 4.0)
               : w < 0.75 ? mix(vec3(0.0, 1.0, 0.0), vec3(1.0, 1.0, 0.0), (w - 0.5) * 4.0)
               : mix(vec3(1.0, 1.0, 0.0), vec3(1.0, 0.0, 0.0), (w - 0.75) * 4.0);
        base = pow(h, vec3(2.2)) * 0.9;
    }
    float key = max(dot(n, u_key), 0.0);
    float fill = max(dot(n, u_fill), 0.0);
    vec3 hemi = mix(vec3(0.20, 0.19, 0.18), vec3(0.42, 0.45, 0.50), n.z * 0.5 + 0.5);
    vec3 h = normalize(u_key + v);
    float shininess = mix(200.0, 6.0, u_rough);
    float spec = pow(max(dot(n, h), 0.0), shininess) * (1.0 - u_rough) * 0.9;
    float rim = pow(1.0 - max(dot(n, v), 0.0), 3.0) * 0.12;
    vec3 diffuse = base * (1.0 - u_metal * 0.85);
    vec3 spec_col = mix(vec3(0.6), base * 1.4, u_metal);
    vec3 r = reflect(-v, n);
    vec3 env = mix(vec3(0.16, 0.15, 0.14), vec3(0.75, 0.80, 0.88), smoothstep(-0.3, 0.4, r.z));
    vec3 f0 = mix(vec3(0.04), base, u_metal);
    float fres = pow(1.0 - max(dot(n, v), 0.0), 5.0);
    vec3 refl = env * (f0 + (1.0 - f0) * fres) * (1.0 - u_rough * 0.75);
    vec3 c = diffuse * (hemi + key * vec3(0.85, 0.83, 0.80) + fill * vec3(0.18, 0.2, 0.24))
           + spec * spec_col + refl + rim;
    if (facing < 0.0) { c *= 0.75; }
    c = mix(c, c * 0.28, smoothstep(0.02, 1.0, v_mask));
    out_color = vec4(pow(max(c, vec3(0.0)), vec3(1.0 / 2.2)), u_color.a);
}
"#;

const OUTLINE_VS: &str = r#"
in vec3 a_pos;
in vec3 a_normal;
in vec3 a_smooth;
uniform mat4 u_mvp;
uniform vec2 u_viewport;
uniform float u_px;
uniform vec2 u_center_ndc;
uniform float u_push;
void main() {
    vec4 c = u_mvp * vec4(a_pos, 1.0);
    vec4 cn = u_mvp * vec4(a_pos + a_smooth * 0.01, 1.0);
    vec2 p = c.xy / c.w;
    vec2 d = (cn.xy / cn.w - p) * u_viewport;
    if (length(d) < 1e-4) { d = (p - u_center_ndc) * u_viewport; }
    if (length(d) < 1e-6) { d = vec2(1.0, 0.0); }
    d = normalize(d);
    c.xy += d * u_px * 2.0 / u_viewport * c.w;
    c.z += u_push;
    gl_Position = c;
}
"#;

const FLAT_FS: &str = r#"
precision highp float;
uniform vec4 u_color;
out vec4 out_color;
void main() { out_color = u_color; }
"#;

const LINE_VS: &str = r#"
in vec2 a_param;
in vec3 a_p0;
in vec3 a_p1;
in vec4 a_color;
uniform mat4 u_mvp;
uniform vec2 u_viewport;
uniform float u_width;
uniform float u_bias;
uniform vec4 u_tint;
out vec4 v_color;
void main() {
    vec4 a = u_mvp * vec4(a_p0, 1.0);
    vec4 b = u_mvp * vec4(a_p1, 1.0);
    const float eps = 1e-4;
    if (a.w < eps && b.w < eps) { gl_Position = vec4(2.0, 2.0, 2.0, 1.0); v_color = vec4(0.0); return; }
    if (a.w < eps) { a = mix(a, b, (eps - a.w) / (b.w - a.w)); }
    if (b.w < eps) { b = mix(b, a, (eps - b.w) / (a.w - b.w)); }
    vec2 sa = a.xy / a.w * u_viewport * 0.5;
    vec2 sb = b.xy / b.w * u_viewport * 0.5;
    vec2 dir = sb - sa;
    dir = length(dir) < 1e-6 ? vec2(1.0, 0.0) : normalize(dir);
    vec2 nrm = vec2(-dir.y, dir.x);
    vec4 c = a_param.x < 0.5 ? a : b;
    c.xy += nrm * a_param.y * u_width / u_viewport * c.w;
    c.z -= u_bias;
    gl_Position = c;
    v_color = a_color * u_tint;
}
"#;

const COLOR_FS: &str = r#"
precision highp float;
in vec4 v_color;
out vec4 out_color;
void main() { out_color = v_color; }
"#;

const POINT_VS: &str = r#"
in vec2 a_corner;
in vec3 a_pos;
in vec4 a_color;
in float a_size;
uniform mat4 u_mvp;
uniform vec2 u_viewport;
uniform float u_bias;
out vec4 v_color;
out vec2 v_uv;
void main() {
    vec4 c = u_mvp * vec4(a_pos, 1.0);
    if (c.w < 1e-4) { gl_Position = vec4(2.0, 2.0, 2.0, 1.0); return; }
    c.xy += a_corner * a_size / u_viewport * c.w;
    c.z -= u_bias;
    gl_Position = c;
    v_color = a_color;
    v_uv = a_corner;
}
"#;

const POINT_FS: &str = r#"
precision highp float;
in vec4 v_color;
in vec2 v_uv;
out vec4 out_color;
void main() {
    float r = length(v_uv);
    if (r > 1.0) discard;
    float edge = smoothstep(0.65, 0.8, r);
    out_color = vec4(mix(v_color.rgb, vec3(0.0), edge * 0.6), v_color.a);
}
"#;

const TRI_VS: &str = r#"
in vec3 a_pos;
in vec4 a_color;
uniform mat4 u_mvp;
uniform float u_bias;
out vec4 v_color;
void main() {
    vec4 c = u_mvp * vec4(a_pos, 1.0);
    c.z -= u_bias;
    gl_Position = c;
    v_color = a_color;
}
"#;

const GRID_VS: &str = r#"
uniform mat4 u_mvp;
uniform vec2 u_center;
uniform float u_extent;
out vec2 v_xy;
void main() {
    vec2 corners[6] = vec2[6](vec2(-1.0, -1.0), vec2(1.0, -1.0), vec2(1.0, 1.0),
                              vec2(-1.0, -1.0), vec2(1.0, 1.0), vec2(-1.0, 1.0));
    vec2 xy = u_center + corners[gl_VertexID] * u_extent;
    v_xy = xy;
    gl_Position = u_mvp * vec4(xy, 0.0, 1.0);
}
"#;

const GRID_FS: &str = r#"
precision highp float;
in vec2 v_xy;
uniform vec2 u_center;
uniform float u_extent;
uniform float u_step;
out vec4 out_color;
float grid_line(vec2 p, float step, float width) {
    vec2 g = p / step;
    vec2 w = fwidth(g);
    vec2 l = abs(fract(g - 0.5) - 0.5) / max(w, vec2(1e-6));
    return 1.0 - min(min(l.x, l.y) / width, 1.0);
}
void main() {
    float fade = 1.0 - smoothstep(0.35, 1.0, length(v_xy - u_center) / u_extent);
    float minor = grid_line(v_xy, u_step, 1.0);
    float major = grid_line(v_xy, u_step * 10.0, 1.2);
    vec4 c = vec4(0.55, 0.55, 0.55, max(minor * 0.22, major * 0.45));
    vec2 w = fwidth(v_xy);
    float ax = 1.0 - min(abs(v_xy.y) / max(w.y, 1e-6) / 1.6, 1.0);
    float ay = 1.0 - min(abs(v_xy.x) / max(w.x, 1e-6) / 1.6, 1.0);
    if (ax > 0.01) { c = mix(c, vec4(0.90, 0.25, 0.30, 0.9), ax); }
    if (ay > 0.01) { c = mix(c, vec4(0.45, 0.78, 0.18, 0.9), ay); }
    c.a *= fade;
    if (c.a < 0.004) discard;
    out_color = c;
}
"#;

unsafe fn compile(
    gl: &glow::Context,
    header: &str,
    vs: &str,
    fs: &str,
    attribs: &[&str],
) -> glow::Program {
    unsafe {
        let program = gl.create_program().expect("create program");
        let mut shaders = Vec::new();
        for (kind, src) in [(glow::VERTEX_SHADER, vs), (glow::FRAGMENT_SHADER, fs)] {
            let shader = gl.create_shader(kind).expect("create shader");
            gl.shader_source(shader, &format!("{header}\n{src}"));
            gl.compile_shader(shader);
            if !gl.get_shader_compile_status(shader) {
                panic!("shader compile error: {}", gl.get_shader_info_log(shader));
            }
            gl.attach_shader(program, shader);
            shaders.push(shader);
        }
        for (i, name) in attribs.iter().enumerate() {
            gl.bind_attrib_location(program, i as u32, name);
        }
        gl.link_program(program);
        if !gl.get_program_link_status(program) {
            panic!("shader link error: {}", gl.get_program_info_log(program));
        }
        for s in shaders {
            gl.detach_shader(program, s);
            gl.delete_shader(s);
        }
        program
    }
}

fn as_bytes(data: &[f32]) -> &[u8] {
    bytemuck::cast_slice(data)
}

const QUAD: [f32; 12] = [
    -1.0, -1.0, 1.0, -1.0, 1.0, 1.0, -1.0, -1.0, 1.0, 1.0, -1.0, 1.0,
];
/// (t, side) for the 6 vertices of a line quad.
const LINE_QUAD: [f32; 12] = [
    0.0, -1.0, 1.0, -1.0, 1.0, 1.0, 0.0, -1.0, 1.0, 1.0, 0.0, 1.0,
];

impl Renderer {
    pub fn new(gl: &glow::Context) -> Self {
        let header = eframe::egui_glow::ShaderVersion::get(gl).version_declaration();
        // Version declarations from egui are for GLSL ES 1.0 on WebGL1; we require GL3-class shaders.
        let header = if header.contains("100") {
            "#version 300 es"
        } else if header.contains("es") {
            "#version 300 es"
        } else {
            "#version 330 core"
        };
        unsafe {
            let mesh_prog = compile(
                gl,
                header,
                MESH_VS,
                MESH_FS,
                &["a_pos", "a_normal", "a_smooth", "a_uv"],
            );
            let outline_prog = compile(
                gl,
                header,
                OUTLINE_VS,
                FLAT_FS,
                &["a_pos", "a_normal", "a_smooth"],
            );
            let line_prog = compile(
                gl,
                header,
                LINE_VS,
                COLOR_FS,
                &["a_param", "a_p0", "a_p1", "a_color"],
            );
            let point_prog = compile(
                gl,
                header,
                POINT_VS,
                POINT_FS,
                &["a_corner", "a_pos", "a_color", "a_size"],
            );
            let flat_prog = compile(gl, header, TRI_VS, COLOR_FS, &["a_pos", "a_color"]);
            let grid_prog = compile(gl, header, GRID_VS, GRID_FS, &[]);

            let quad_vbo = gl.create_buffer().unwrap();
            gl.bind_buffer(glow::ARRAY_BUFFER, Some(quad_vbo));
            let mut both = QUAD.to_vec();
            both.extend_from_slice(&LINE_QUAD);
            gl.buffer_data_u8_slice(glow::ARRAY_BUFFER, as_bytes(&both), glow::STATIC_DRAW);

            let grid_vao = gl.create_vertex_array().unwrap();

            let r = Self {
                mesh_prog,
                outline_prog,
                line_prog,
                point_prog,
                flat_prog,
                grid_prog,
                quad_vbo,
                grid_vao,
                ulocs: RefCell::new(HashMap::new()),
                lines: Dynamic {
                    vao: gl.create_vertex_array().unwrap(),
                    vbo: gl.create_buffer().unwrap(),
                },
                points: Dynamic {
                    vao: gl.create_vertex_array().unwrap(),
                    vbo: gl.create_buffer().unwrap(),
                },
                tris: Dynamic {
                    vao: gl.create_vertex_array().unwrap(),
                    vbo: gl.create_buffer().unwrap(),
                },
                cache: HashMap::new(),
                textures: HashMap::new(),
            };
            r.setup_line_vao(gl, r.lines.vao, r.lines.vbo);
            r.setup_point_vao(gl);
            r.setup_tri_vao(gl);
            gl.bind_vertex_array(None);
            r
        }
    }

    unsafe fn setup_line_vao(
        &self,
        gl: &glow::Context,
        vao: glow::VertexArray,
        instances: glow::Buffer,
    ) {
        unsafe {
            gl.bind_vertex_array(Some(vao));
            gl.bind_buffer(glow::ARRAY_BUFFER, Some(self.quad_vbo));
            gl.enable_vertex_attrib_array(0);
            gl.vertex_attrib_pointer_f32(0, 2, glow::FLOAT, false, 8, 12 * 4);
            gl.bind_buffer(glow::ARRAY_BUFFER, Some(instances));
            let s = (LINE_STRIDE * 4) as i32;
            for (i, (size, off)) in [(3, 0), (3, 3), (4, 6)].into_iter().enumerate() {
                let loc = i as u32 + 1;
                gl.enable_vertex_attrib_array(loc);
                gl.vertex_attrib_pointer_f32(loc, size, glow::FLOAT, false, s, off * 4);
                gl.vertex_attrib_divisor(loc, 1);
            }
        }
    }

    unsafe fn setup_point_vao(&self, gl: &glow::Context) {
        unsafe {
            gl.bind_vertex_array(Some(self.points.vao));
            gl.bind_buffer(glow::ARRAY_BUFFER, Some(self.quad_vbo));
            gl.enable_vertex_attrib_array(0);
            gl.vertex_attrib_pointer_f32(0, 2, glow::FLOAT, false, 8, 0);
            gl.bind_buffer(glow::ARRAY_BUFFER, Some(self.points.vbo));
            let s = (POINT_STRIDE * 4) as i32;
            for (i, (size, off)) in [(3, 0), (4, 3), (1, 7)].into_iter().enumerate() {
                let loc = i as u32 + 1;
                gl.enable_vertex_attrib_array(loc);
                gl.vertex_attrib_pointer_f32(loc, size, glow::FLOAT, false, s, off * 4);
                gl.vertex_attrib_divisor(loc, 1);
            }
        }
    }

    unsafe fn setup_tri_vao(&self, gl: &glow::Context) {
        unsafe {
            gl.bind_vertex_array(Some(self.tris.vao));
            gl.bind_buffer(glow::ARRAY_BUFFER, Some(self.tris.vbo));
            let s = (OVERLAY_TRI_STRIDE * 4) as i32;
            gl.enable_vertex_attrib_array(0);
            gl.vertex_attrib_pointer_f32(0, 3, glow::FLOAT, false, s, 0);
            gl.enable_vertex_attrib_array(1);
            gl.vertex_attrib_pointer_f32(1, 4, glow::FLOAT, false, s, 12);
        }
    }

    unsafe fn upload_mesh(&mut self, gl: &glow::Context, id: u64, data: &Arc<MeshGpuData>) {
        let ptr = Arc::as_ptr(data) as usize;
        if let Some(m) = self.cache.get_mut(&id) {
            m.used = true;
            if m.ptr == ptr {
                return;
            }
        }
        unsafe {
            if !self.cache.contains_key(&id) {
                let tri_vao = gl.create_vertex_array().unwrap();
                let tri_vbo = gl.create_buffer().unwrap();
                gl.bind_vertex_array(Some(tri_vao));
                gl.bind_buffer(glow::ARRAY_BUFFER, Some(tri_vbo));
                let s = (TRI_STRIDE * 4) as i32;
                for (loc, size, off) in [(0u32, 3, 0), (1, 3, 3), (2, 3, 6), (3, 2, 9)] {
                    gl.enable_vertex_attrib_array(loc);
                    gl.vertex_attrib_pointer_f32(loc, size, glow::FLOAT, false, s, off * 4);
                }
                let ibo = gl.create_buffer().unwrap();
                gl.bind_buffer(glow::ELEMENT_ARRAY_BUFFER, Some(ibo));
                let edge_vao = gl.create_vertex_array().unwrap();
                let edge_vbo = gl.create_buffer().unwrap();
                self.setup_line_vao(gl, edge_vao, edge_vbo);
                self.cache.insert(
                    id,
                    GpuMesh {
                        ptr: 0,
                        tri_vao,
                        tri_vbo,
                        tri_count: 0,
                        ibo,
                        idx_ptr: 0,
                        index_count: 0,
                        edge_vao,
                        edge_vbo,
                        edge_count: 0,
                        used: true,
                    },
                );
            }
            let m = self.cache.get_mut(&id).unwrap();
            gl.bind_vertex_array(None);
            gl.bind_buffer(glow::ARRAY_BUFFER, Some(m.tri_vbo));
            let usage = if data.indices.is_some() {
                glow::DYNAMIC_DRAW
            } else {
                glow::STATIC_DRAW
            };
            gl.buffer_data_u8_slice(glow::ARRAY_BUFFER, as_bytes(&data.tris), usage);
            match &data.indices {
                Some(idx) => {
                    let iptr = Arc::as_ptr(idx) as usize;
                    if m.idx_ptr != iptr {
                        gl.bind_vertex_array(Some(m.tri_vao));
                        gl.bind_buffer(glow::ELEMENT_ARRAY_BUFFER, Some(m.ibo));
                        gl.buffer_data_u8_slice(
                            glow::ELEMENT_ARRAY_BUFFER,
                            bytemuck::cast_slice(idx.as_slice()),
                            glow::STATIC_DRAW,
                        );
                        gl.bind_vertex_array(None);
                        m.idx_ptr = iptr;
                    }
                    m.index_count = idx.len() as i32;
                }
                None => m.index_count = 0,
            }
            gl.bind_buffer(glow::ARRAY_BUFFER, Some(m.edge_vbo));
            gl.buffer_data_u8_slice(glow::ARRAY_BUFFER, as_bytes(&data.edges), glow::STATIC_DRAW);
            m.tri_count = (data.tris.len() / TRI_STRIDE) as i32;
            m.edge_count = (data.edges.len() / LINE_STRIDE) as i32;
            m.ptr = ptr;
            m.used = true;
        }
    }

    unsafe fn upload_texture(&mut self, gl: &glow::Context, t: &TexRef) {
        if let Some(g) = self.textures.get_mut(&t.id) {
            g.used = true;
            if g.rev == t.rev {
                return;
            }
        }
        let img = &t.image;
        // Only a part changed since what the GPU holds: send just those rows and columns.
        let partial = match (self.textures.get(&t.id), t.dirty) {
            (Some(g), Some((since, r))) if g.rev == since && g.size == (img.w, img.h) => {
                let ok = r[0] < r[2] && r[1] < r[3] && r[2] <= img.w && r[3] <= img.h;
                ok.then_some((g.tex, r))
            }
            _ => None,
        };
        unsafe {
            if let Some((tex, r)) = partial {
                gl.active_texture(glow::TEXTURE0);
                gl.bind_texture(glow::TEXTURE_2D, Some(tex));
                gl.pixel_store_i32(glow::UNPACK_ALIGNMENT, 4);
                gl.pixel_store_i32(glow::UNPACK_ROW_LENGTH, img.w as i32);
                let start = ((r[1] * img.w + r[0]) * 4) as usize;
                gl.tex_sub_image_2d(
                    glow::TEXTURE_2D,
                    0,
                    r[0] as i32,
                    r[1] as i32,
                    (r[2] - r[0]) as i32,
                    (r[3] - r[1]) as i32,
                    glow::RGBA,
                    glow::UNSIGNED_BYTE,
                    glow::PixelUnpackData::Slice(Some(&img.rgba[start..])),
                );
                gl.pixel_store_i32(glow::UNPACK_ROW_LENGTH, 0);
                gl.generate_mipmap(glow::TEXTURE_2D);
                gl.bind_texture(glow::TEXTURE_2D, None);
                if let Some(g) = self.textures.get_mut(&t.id) {
                    g.rev = t.rev;
                    g.used = true;
                }
                return;
            }
            let tex = match self.textures.get(&t.id) {
                Some(g) => g.tex,
                None => gl.create_texture().unwrap(),
            };
            gl.active_texture(glow::TEXTURE0);
            gl.bind_texture(glow::TEXTURE_2D, Some(tex));
            gl.pixel_store_i32(glow::UNPACK_ALIGNMENT, 4);
            gl.tex_image_2d(
                glow::TEXTURE_2D,
                0,
                glow::SRGB8_ALPHA8 as i32,
                img.w as i32,
                img.h as i32,
                0,
                glow::RGBA,
                glow::UNSIGNED_BYTE,
                glow::PixelUnpackData::Slice(Some(&img.rgba)),
            );
            gl.generate_mipmap(glow::TEXTURE_2D);
            let param = |k: u32, v: u32| gl.tex_parameter_i32(glow::TEXTURE_2D, k, v as i32);
            param(glow::TEXTURE_MIN_FILTER, glow::LINEAR_MIPMAP_LINEAR);
            param(glow::TEXTURE_MAG_FILTER, glow::LINEAR);
            param(glow::TEXTURE_WRAP_S, glow::REPEAT);
            param(glow::TEXTURE_WRAP_T, glow::REPEAT);
            gl.bind_texture(glow::TEXTURE_2D, None);
            self.textures.insert(
                t.id,
                GpuTexture {
                    tex,
                    rev: t.rev,
                    size: (img.w, img.h),
                    used: true,
                },
            );
        }
    }

    unsafe fn upload_dynamic(gl: &glow::Context, d: &Dynamic, data: &[f32]) {
        unsafe {
            gl.bind_vertex_array(None);
            gl.bind_buffer(glow::ARRAY_BUFFER, Some(d.vbo));
            gl.buffer_data_u8_slice(glow::ARRAY_BUFFER, as_bytes(data), glow::STREAM_DRAW);
        }
    }

    // On the web a location is a JS object (Clone); natively it is Copy.
    #[allow(clippy::clone_on_copy)]
    fn uloc(
        &self,
        gl: &glow::Context,
        p: glow::Program,
        name: &'static str,
    ) -> Option<glow::UniformLocation> {
        self.ulocs
            .borrow_mut()
            .entry((p, name))
            .or_insert_with(|| unsafe { gl.get_uniform_location(p, name) })
            .clone()
    }

    pub fn paint(
        &mut self,
        gl: &glow::Context,
        frame: &FrameDesc,
        viewport_px: [f32; 2],
        ppp: f32,
    ) {
        for m in self.cache.values_mut() {
            m.used = false;
        }
        for t in self.textures.values_mut() {
            t.used = false;
        }
        for o in &frame.objects {
            unsafe { self.upload_mesh(gl, o.id, &o.data) };
            if let Some(t) = &o.texture {
                unsafe { self.upload_texture(gl, t) };
            }
        }
        let stale: Vec<u64> = self
            .textures
            .iter()
            .filter(|(_, t)| !t.used)
            .map(|(&k, _)| k)
            .collect();
        for k in stale {
            let t = self.textures.remove(&k).unwrap();
            unsafe { gl.delete_texture(t.tex) };
        }
        // Free buffers of objects that are gone.
        let stale: Vec<u64> = self
            .cache
            .iter()
            .filter(|(_, m)| !m.used)
            .map(|(&k, _)| k)
            .collect();
        for k in stale {
            let m = self.cache.remove(&k).unwrap();
            unsafe {
                gl.delete_vertex_array(m.tri_vao);
                gl.delete_buffer(m.tri_vbo);
                gl.delete_buffer(m.ibo);
                gl.delete_vertex_array(m.edge_vao);
                gl.delete_buffer(m.edge_vbo);
            }
        }

        let vp = frame.view_proj;
        let vpa = vp.to_cols_array();
        let viewport = viewport_px;
        let key = (-frame.forward * 0.6 + frame.right * -0.45 + frame.up * 0.75).normalize();
        let fill = (-frame.forward * 0.3 + frame.right * 0.8 - frame.up * 0.2).normalize();

        unsafe {
            let bg = frame.background;
            gl.clear_color(bg[0], bg[1], bg[2], 1.0);
            gl.depth_mask(true);
            gl.clear_depth_f32(1.0);
            gl.clear(glow::COLOR_BUFFER_BIT | glow::DEPTH_BUFFER_BIT);
            gl.enable(glow::DEPTH_TEST);
            gl.depth_func(glow::LEQUAL);
            gl.disable(glow::CULL_FACE);
            gl.enable(glow::BLEND);
            gl.blend_func_separate(
                glow::SRC_ALPHA,
                glow::ONE_MINUS_SRC_ALPHA,
                glow::ONE,
                glow::ONE_MINUS_SRC_ALPHA,
            );

            // --- Shaded meshes
            if !frame.wireframe {
                if frame.xray {
                    gl.depth_mask(false);
                }
                self.draw_meshes(gl, frame, key, fill, |_| true);
                gl.depth_mask(true);

                // --- Selection outlines: an inflated shell drawn without depth writes, then the
                // selected objects are drawn again on top so only the rim outside the silhouette stays.
                if !frame.xray && frame.objects.iter().any(|o| o.outline.is_some()) {
                    let p = self.outline_prog;
                    gl.use_program(Some(p));
                    gl.depth_mask(false);
                    gl.uniform_2_f32(
                        self.uloc(gl, p, "u_viewport").as_ref(),
                        viewport[0],
                        viewport[1],
                    );
                    gl.uniform_1_f32(self.uloc(gl, p, "u_px").as_ref(), 1.6 * ppp);
                    gl.uniform_1_f32(
                        self.uloc(gl, p, "u_push").as_ref(),
                        0.004 * frame.depth_unit,
                    );
                    for o in &frame.objects {
                        let Some(col) = o.outline else { continue };
                        let m = &self.cache[&o.id];
                        let mvp = vp * o.model;
                        let center = mvp.project_point3(Vec3::ZERO);
                        gl.uniform_matrix_4_f32_slice(
                            self.uloc(gl, p, "u_mvp").as_ref(),
                            false,
                            &mvp.to_cols_array(),
                        );
                        gl.uniform_2_f32(
                            self.uloc(gl, p, "u_center_ndc").as_ref(),
                            center.x,
                            center.y,
                        );
                        gl.uniform_4_f32_slice(self.uloc(gl, p, "u_color").as_ref(), &col);
                        Self::draw_tris(gl, m);
                    }
                    gl.depth_mask(true);
                    self.draw_meshes(gl, frame, key, fill, |o| o.outline.is_some());
                }
            }

            // --- Grid
            if frame.show_grid {
                let p = self.grid_prog;
                gl.use_program(Some(p));
                gl.depth_mask(false);
                let step = 10f32.powf((frame.distance * 0.15).max(1e-3).log10().floor());
                let extent = (frame.distance * 12.0).max(step * 40.0);
                let center = (frame.target.truncate() / (step * 10.0)).round() * (step * 10.0);
                gl.uniform_matrix_4_f32_slice(self.uloc(gl, p, "u_mvp").as_ref(), false, &vpa);
                gl.uniform_2_f32(self.uloc(gl, p, "u_center").as_ref(), center.x, center.y);
                gl.uniform_1_f32(self.uloc(gl, p, "u_extent").as_ref(), extent);
                gl.uniform_1_f32(self.uloc(gl, p, "u_step").as_ref(), step.max(1e-3));
                gl.bind_vertex_array(Some(self.grid_vao));
                gl.draw_arrays(glow::TRIANGLES, 0, 6);
                gl.depth_mask(true);
            }

            // --- Object wireframes
            let lp = self.line_prog;
            gl.use_program(Some(lp));
            gl.uniform_2_f32(
                self.uloc(gl, lp, "u_viewport").as_ref(),
                viewport[0],
                viewport[1],
            );
            for o in &frame.objects {
                let Some(col) = o.wire else { continue };
                let m = &self.cache[&o.id];
                if m.edge_count == 0 {
                    continue;
                }
                let mvp = vp * o.model;
                gl.uniform_matrix_4_f32_slice(
                    self.uloc(gl, lp, "u_mvp").as_ref(),
                    false,
                    &mvp.to_cols_array(),
                );
                gl.uniform_1_f32(self.uloc(gl, lp, "u_width").as_ref(), 1.0 * ppp);
                gl.uniform_1_f32(
                    self.uloc(gl, lp, "u_bias").as_ref(),
                    0.001 * frame.depth_unit,
                );
                gl.uniform_4_f32_slice(self.uloc(gl, lp, "u_tint").as_ref(), &col);
                gl.bind_vertex_array(Some(m.edge_vao));
                gl.draw_arrays_instanced(glow::TRIANGLES, 0, 6, m.edge_count);
            }

            // --- Overlays (edit-mode cage, etc.), in world space
            if frame.overlay_xray {
                gl.disable(glow::DEPTH_TEST);
            }
            gl.depth_mask(false);
            self.draw_overlay(gl, &frame.overlay, &vpa, viewport, ppp, frame.depth_unit);
            if !frame.front.lines.is_empty()
                || !frame.front.tris.is_empty()
                || !frame.front.points.is_empty()
            {
                gl.disable(glow::DEPTH_TEST);
                self.draw_overlay(gl, &frame.front, &vpa, viewport, ppp, frame.depth_unit);
            }
            gl.depth_mask(true);
            gl.disable(glow::DEPTH_TEST);
            gl.bind_vertex_array(None);
            gl.use_program(None);
        }
    }

    unsafe fn draw_overlay(
        &self,
        gl: &glow::Context,
        overlay: &Overlay,
        vpa: &[f32; 16],
        viewport: [f32; 2],
        ppp: f32,
        depth_unit: f32,
    ) {
        unsafe {
            let lp = self.line_prog;
            if !overlay.tris.is_empty() {
                let p = self.flat_prog;
                gl.use_program(Some(p));
                Self::upload_dynamic(gl, &self.tris, &overlay.tris);
                gl.uniform_matrix_4_f32_slice(self.uloc(gl, p, "u_mvp").as_ref(), false, vpa);
                gl.uniform_1_f32(self.uloc(gl, p, "u_bias").as_ref(), 0.001 * depth_unit);
                gl.bind_vertex_array(Some(self.tris.vao));
                gl.draw_arrays(
                    glow::TRIANGLES,
                    0,
                    (overlay.tris.len() / OVERLAY_TRI_STRIDE) as i32,
                );
            }
            if !overlay.lines.is_empty() {
                gl.use_program(Some(lp));
                Self::upload_dynamic(gl, &self.lines, &overlay.lines);
                gl.uniform_matrix_4_f32_slice(self.uloc(gl, lp, "u_mvp").as_ref(), false, vpa);
                gl.uniform_1_f32(self.uloc(gl, lp, "u_width").as_ref(), 1.6 * ppp);
                gl.uniform_1_f32(self.uloc(gl, lp, "u_bias").as_ref(), 0.002 * depth_unit);
                gl.uniform_4_f32_slice(self.uloc(gl, lp, "u_tint").as_ref(), &[1.0; 4]);
                gl.bind_vertex_array(Some(self.lines.vao));
                gl.draw_arrays_instanced(
                    glow::TRIANGLES,
                    0,
                    6,
                    (overlay.lines.len() / LINE_STRIDE) as i32,
                );
            }
            if !overlay.points.is_empty() {
                let p = self.point_prog;
                gl.use_program(Some(p));
                Self::upload_dynamic(gl, &self.points, &overlay.points);
                gl.uniform_matrix_4_f32_slice(self.uloc(gl, p, "u_mvp").as_ref(), false, vpa);
                gl.uniform_2_f32(
                    self.uloc(gl, p, "u_viewport").as_ref(),
                    viewport[0],
                    viewport[1],
                );
                gl.uniform_1_f32(self.uloc(gl, p, "u_bias").as_ref(), 0.004 * depth_unit);
                gl.bind_vertex_array(Some(self.points.vao));
                gl.draw_arrays_instanced(
                    glow::TRIANGLES,
                    0,
                    6,
                    (overlay.points.len() / POINT_STRIDE) as i32,
                );
            }
        }
    }

    unsafe fn draw_tris(gl: &glow::Context, m: &GpuMesh) {
        unsafe {
            gl.bind_vertex_array(Some(m.tri_vao));
            if m.index_count > 0 {
                gl.draw_elements(glow::TRIANGLES, m.index_count, glow::UNSIGNED_INT, 0);
            } else {
                gl.draw_arrays(glow::TRIANGLES, 0, m.tri_count);
            }
        }
    }

    unsafe fn draw_meshes(
        &self,
        gl: &glow::Context,
        frame: &FrameDesc,
        key: Vec3,
        fill: Vec3,
        filter: impl Fn(&ObjectDraw) -> bool,
    ) {
        unsafe {
            let p = self.mesh_prog;
            let vp = frame.view_proj;
            gl.use_program(Some(p));
            gl.uniform_3_f32_slice(self.uloc(gl, p, "u_eye").as_ref(), &frame.eye.to_array());
            gl.uniform_3_f32_slice(self.uloc(gl, p, "u_key").as_ref(), &key.to_array());
            gl.uniform_3_f32_slice(self.uloc(gl, p, "u_fill").as_ref(), &fill.to_array());
            for o in frame.objects.iter().filter(|o| filter(o)) {
                let m = &self.cache[&o.id];
                let mvp = vp * o.model;
                let nm = Mat3::from_mat4(o.model).inverse().transpose();
                gl.uniform_matrix_4_f32_slice(
                    self.uloc(gl, p, "u_mvp").as_ref(),
                    false,
                    &mvp.to_cols_array(),
                );
                gl.uniform_matrix_4_f32_slice(
                    self.uloc(gl, p, "u_model").as_ref(),
                    false,
                    &o.model.to_cols_array(),
                );
                gl.uniform_matrix_3_f32_slice(
                    self.uloc(gl, p, "u_normal_mat").as_ref(),
                    false,
                    &nm.to_cols_array(),
                );
                let mut c = o.color;
                if frame.xray {
                    c[3] *= 0.35;
                }
                gl.uniform_4_f32_slice(self.uloc(gl, p, "u_color").as_ref(), &c);
                gl.uniform_1_f32(self.uloc(gl, p, "u_rough").as_ref(), o.roughness);
                gl.uniform_1_f32(self.uloc(gl, p, "u_metal").as_ref(), o.metallic);
                let tex = o
                    .texture
                    .as_ref()
                    .filter(|_| !o.weights)
                    .and_then(|t| self.textures.get(&t.id));
                gl.uniform_1_f32(
                    self.uloc(gl, p, "u_use_tex").as_ref(),
                    if o.weights {
                        2.0
                    } else if tex.is_some() {
                        1.0
                    } else {
                        0.0
                    },
                );
                if let Some(t) = tex {
                    gl.active_texture(glow::TEXTURE0);
                    gl.bind_texture(glow::TEXTURE_2D, Some(t.tex));
                    gl.uniform_1_i32(self.uloc(gl, p, "u_tex").as_ref(), 0);
                }
                Self::draw_tris(gl, m);
                if tex.is_some() {
                    gl.bind_texture(glow::TEXTURE_2D, None);
                }
            }
        }
    }

    pub fn destroy(&mut self, gl: &glow::Context) {
        unsafe {
            for p in [
                self.mesh_prog,
                self.outline_prog,
                self.line_prog,
                self.point_prog,
                self.flat_prog,
                self.grid_prog,
            ] {
                gl.delete_program(p);
            }
            for (_, t) in self.textures.drain() {
                gl.delete_texture(t.tex);
            }
            for (_, m) in self.cache.drain() {
                gl.delete_vertex_array(m.tri_vao);
                gl.delete_buffer(m.tri_vbo);
                gl.delete_buffer(m.ibo);
                gl.delete_vertex_array(m.edge_vao);
                gl.delete_buffer(m.edge_vbo);
            }
        }
    }
}

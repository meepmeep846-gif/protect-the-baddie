//! STL and glTF 2.0 (GLB) import and export.
//!
//! STL keeps the app's Z-up axes, which is what 3D-printing slicers expect. glTF is Y-up: the
//! exporter puts every object under a root node turned -90° around X, and the importer turns
//! the scene back.

use crate::mesh::Mesh;
use crate::scene::{Material, Scene, Transform};
use crate::texture::Image;
use glam::{Mat4, Quat, Vec2, Vec3};
use serde_json::{json, Value};

/// An object read from a file: name, mesh (in object space), transform, material, and the
/// material's color image if the file has one.
pub type Imported = (String, Mesh, Transform, Option<Material>, Option<Image>);

// ----------------------------------------------------------------------
// STL

/// Binary STL of the visible objects (or only the selected ones), in world space.
pub fn write_stl(scene: &Scene, only_selected: bool) -> Vec<u8> {
    let mut tris: Vec<[Vec3; 3]> = Vec::new();
    for o in &scene.objects {
        if !o.visible || !o.is_mesh() || (only_selected && !scene.selected.contains(&o.id)) {
            continue;
        }
        let m = o.transform.matrix();
        let flip = m.determinant() < 0.0;
        let mesh = scene.final_mesh(o);
        for t in mesh.triangles() {
            let mut v = t.v.map(|i| m.transform_point3(mesh.positions[i as usize]));
            if flip {
                v.swap(1, 2);
            }
            tris.push(v);
        }
    }
    let mut out = Vec::with_capacity(84 + tris.len() * 50);
    let mut header = [0u8; 80];
    let title = b"Polyforge STL (millimeters = meters x 1000 if your slicer asks)";
    header[..title.len()].copy_from_slice(title);
    out.extend_from_slice(&header);
    out.extend_from_slice(&(tris.len() as u32).to_le_bytes());
    for [a, b, c] in tris {
        let n = (b - a).cross(c - a).normalize_or_zero();
        for v in [n, a, b, c] {
            for k in 0..3 {
                out.extend_from_slice(&v[k].to_le_bytes());
            }
        }
        out.extend_from_slice(&[0, 0]);
    }
    out
}

/// Reads ASCII or binary STL; equal corners are joined into shared vertices.
pub fn read_stl(bytes: &[u8]) -> Result<Mesh, String> {
    let mut tris: Vec<[Vec3; 3]> = Vec::new();
    let binary_len = if bytes.len() >= 84 {
        let n = u32::from_le_bytes([bytes[80], bytes[81], bytes[82], bytes[83]]) as usize;
        Some(84 + n * 50)
    } else {
        None
    };
    if binary_len == Some(bytes.len()) {
        let n = (bytes.len() - 84) / 50;
        let f = |o: usize| f32::from_le_bytes([bytes[o], bytes[o + 1], bytes[o + 2], bytes[o + 3]]);
        for t in 0..n {
            let base = 84 + t * 50 + 12;
            let v = |k: usize| {
                let o = base + k * 12;
                Vec3::new(f(o), f(o + 4), f(o + 8))
            };
            tris.push([v(0), v(1), v(2)]);
        }
    } else {
        let text = String::from_utf8_lossy(bytes);
        let mut cur = Vec::new();
        for line in text.lines() {
            let mut it = line.split_whitespace();
            if it.next() == Some("vertex") {
                let nums: Vec<f32> = it.filter_map(|s| s.parse().ok()).collect();
                if nums.len() == 3 {
                    cur.push(Vec3::new(nums[0], nums[1], nums[2]));
                }
                if cur.len() == 3 {
                    tris.push([cur[0], cur[1], cur[2]]);
                    cur.clear();
                }
            }
        }
    }
    if tris.is_empty() {
        return Err("No triangles found".into());
    }
    let mut mesh = Mesh::default();
    let mut index = std::collections::HashMap::new();
    let q = |x: f32| (x as f64 * 1e5).round() as i64;
    for t in tris {
        let face: Vec<u32> = t
            .iter()
            .map(|&p| {
                *index.entry((q(p.x), q(p.y), q(p.z))).or_insert_with(|| {
                    mesh.positions.push(p);
                    mesh.positions.len() as u32 - 1
                })
            })
            .collect();
        mesh.faces.push(face);
    }
    mesh.clean_faces();
    Ok(mesh)
}

// ----------------------------------------------------------------------
// glTF export

fn pad4(v: &mut Vec<u8>, byte: u8) {
    while !v.len().is_multiple_of(4) {
        v.push(byte);
    }
}

/// A binary glTF (.glb) of the visible objects (or only the selected ones), with materials.
pub fn write_glb(scene: &Scene, only_selected: bool) -> Vec<u8> {
    let mut bin: Vec<u8> = Vec::new();
    let mut views = Vec::new();
    let mut accessors = Vec::new();
    let mut meshes = Vec::new();
    let mut materials = Vec::new();
    let mut nodes = vec![json!({
        "name": "Polyforge (Z up)",
        "rotation": [-std::f32::consts::FRAC_1_SQRT_2, 0.0, 0.0, std::f32::consts::FRAC_1_SQRT_2],
        "children": [],
    })];
    let mut children = Vec::new();
    let mut node_of: std::collections::HashMap<u64, usize> = Default::default();
    let mut images = Vec::new();
    let mut textures = Vec::new();
    let mut texture_of: std::collections::HashMap<u64, usize> = Default::default();
    let mut add_view = |bin: &mut Vec<u8>, data: &[u8], target: u32| {
        pad4(bin, 0);
        let offset = bin.len();
        bin.extend_from_slice(data);
        views.push(json!({
            "buffer": 0, "byteOffset": offset, "byteLength": data.len(), "target": target,
        }));
        views.len() - 1
    };
    for o in &scene.objects {
        if !o.visible || !o.is_mesh() || (only_selected && !scene.selected.contains(&o.id)) {
            continue;
        }
        let mesh = scene.final_mesh(o);
        let tris = mesh.triangles();
        if tris.is_empty() {
            continue;
        }
        let mut pos: Vec<Vec3> = Vec::new();
        let mut nor: Vec<Vec3> = Vec::new();
        let mut uv: Vec<[f32; 2]> = Vec::new();
        let mut idx: Vec<u32> = Vec::new();
        let has_uv = mesh.has_uvs();
        if o.smooth && !has_uv {
            pos = mesh.positions.clone();
            nor = mesh.vertex_normals();
            for t in &tris {
                idx.extend_from_slice(&t.v);
            }
        } else {
            // One vertex per triangle corner: flat normals and UVs live per corner.
            let vn = o.smooth.then(|| mesh.vertex_normals());
            for t in &tris {
                let f = t.face as usize;
                let n = mesh.face_normal(f).normalize_or_zero();
                for &i in &t.v {
                    idx.push(pos.len() as u32);
                    pos.push(mesh.positions[i as usize]);
                    nor.push(vn.as_ref().map_or(n, |v| v[i as usize]));
                    if has_uv {
                        let c = mesh.faces[f].iter().position(|&x| x == i).unwrap_or(0);
                        let u = mesh.corner_uv(f, c);
                        uv.push([u.x, 1.0 - u.y]);
                    }
                }
            }
        }
        let (lo, hi) = pos.iter().fold(
            (Vec3::splat(f32::MAX), Vec3::splat(f32::MIN)),
            |(a, b), &p| (a.min(p), b.max(p)),
        );
        let flat = |v: &[Vec3]| -> Vec<f32> { v.iter().flat_map(|p| p.to_array()).collect() };
        let pv = add_view(&mut bin, bytemuck::cast_slice(&flat(&pos)), 34962);
        let nv = add_view(&mut bin, bytemuck::cast_slice(&flat(&nor)), 34962);
        let iv = add_view(&mut bin, bytemuck::cast_slice(&idx), 34963);
        let a0 = accessors.len();
        accessors.push(json!({
            "bufferView": pv, "componentType": 5126, "count": pos.len(), "type": "VEC3",
            "min": [lo.x, lo.y, lo.z], "max": [hi.x, hi.y, hi.z],
        }));
        accessors.push(json!({
            "bufferView": nv, "componentType": 5126, "count": nor.len(), "type": "VEC3",
        }));
        accessors.push(json!({
            "bufferView": iv, "componentType": 5125, "count": idx.len(), "type": "SCALAR",
        }));
        let mut attributes = json!({"POSITION": a0, "NORMAL": a0 + 1});
        if has_uv {
            let flat_uv: Vec<f32> = uv.iter().flatten().copied().collect();
            let tv = add_view(&mut bin, bytemuck::cast_slice(&flat_uv), 34962);
            accessors.push(json!({
                "bufferView": tv, "componentType": 5126, "count": uv.len(), "type": "VEC2",
            }));
            attributes["TEXCOORD_0"] = json!(accessors.len() - 1);
        }
        let c = o.material.color;
        let mut pbr = json!({
            "baseColorFactor": [c[0], c[1], c[2], 1.0],
            "metallicFactor": o.material.metallic,
            "roughnessFactor": o.material.roughness,
        });
        if let Some(tex) = scene.texture(o.material.texture) {
            let ti = match texture_of.get(&tex.id) {
                Some(&ti) => ti,
                None => {
                    let png = tex.image.png();
                    let v = add_view(&mut bin, &png, 0);
                    images
                        .push(json!({"name": tex.name, "bufferView": v, "mimeType": "image/png"}));
                    textures.push(json!({"sampler": 0, "source": images.len() - 1}));
                    texture_of.insert(tex.id, textures.len() - 1);
                    textures.len() - 1
                }
            };
            // The texture replaces the color in the app, so the factor must not tint it.
            pbr["baseColorFactor"] = json!([1.0, 1.0, 1.0, 1.0]);
            pbr["baseColorTexture"] = json!({"index": ti});
        }
        materials.push(json!({
            "name": format!("{} material", o.name),
            "pbrMetallicRoughness": pbr,
            "doubleSided": false,
        }));
        meshes.push(json!({
            "name": o.name,
            "primitives": [{
                "attributes": attributes,
                "indices": a0 + 2,
                "material": materials.len() - 1,
            }],
        }));
        let t = &o.transform;
        nodes.push(json!({
            "name": o.name,
            "mesh": meshes.len() - 1,
            "translation": t.location.to_array(),
            "rotation": t.rotation.to_array(),
            "scale": t.scale.to_array(),
        }));
        children.push(nodes.len() - 1);
        node_of.insert(o.id, nodes.len() - 1);
    }
    nodes[0]["children"] = json!(children);
    // Animation: every frame of the timeline, baked to world transforms.
    let mut channels = Vec::new();
    let mut samplers = Vec::new();
    let baked = bake_animation(scene, &node_of.keys().copied().collect::<Vec<_>>());
    if !baked.is_empty() {
        let tl = &scene.timeline;
        let times: Vec<f32> = (tl.start..=tl.end)
            .map(|f| (f - tl.start) as f32 / tl.fps.max(1.0))
            .collect();
        let tv = add_view(&mut bin, bytemuck::cast_slice(&times), 0);
        let time_acc = accessors.len();
        accessors.push(json!({
            "bufferView": tv, "componentType": 5126, "count": times.len(), "type": "SCALAR",
            "min": [times[0]], "max": [*times.last().unwrap()],
        }));
        for (id, poses) in baked {
            let Some(&node) = node_of.get(&id) else {
                continue;
            };
            let tracks: [(&str, &str, Vec<f32>); 3] = [
                (
                    "translation",
                    "VEC3",
                    poses.iter().flat_map(|t| t.location.to_array()).collect(),
                ),
                (
                    "rotation",
                    "VEC4",
                    poses.iter().flat_map(|t| t.rotation.to_array()).collect(),
                ),
                (
                    "scale",
                    "VEC3",
                    poses.iter().flat_map(|t| t.scale.to_array()).collect(),
                ),
            ];
            for (path, ty, data) in tracks {
                let v = add_view(&mut bin, bytemuck::cast_slice(&data), 0);
                accessors.push(json!({
                    "bufferView": v, "componentType": 5126, "count": poses.len(), "type": ty,
                }));
                samplers.push(json!({
                    "input": time_acc, "output": accessors.len() - 1, "interpolation": "LINEAR",
                }));
                channels.push(json!({
                    "sampler": samplers.len() - 1, "target": {"node": node, "path": path},
                }));
            }
        }
    }
    // Animation and image buffer views carry no target.
    for v in views.iter_mut() {
        if v["target"] == json!(0) {
            v.as_object_mut().unwrap().remove("target");
        }
    }
    pad4(&mut bin, 0);
    let doc = json!({
        "asset": {"version": "2.0", "generator": "Polyforge"},
        "scene": 0,
        "scenes": [{"nodes": [0]}],
        "nodes": nodes,
        "meshes": meshes,
        "materials": materials,
        "accessors": accessors,
        "bufferViews": views,
        "buffers": [{"byteLength": bin.len()}],
    });
    let mut doc = doc;
    if !images.is_empty() {
        doc["images"] = json!(images);
        doc["textures"] = json!(textures);
        doc["samplers"] = json!([{
            "magFilter": 9729, "minFilter": 9987, "wrapS": 10497, "wrapT": 10497,
        }]);
    }
    if !channels.is_empty() {
        doc["animations"] =
            json!([{"name": "Animation", "channels": channels, "samplers": samplers}]);
    }
    let mut js = serde_json::to_vec(&doc).unwrap_or_default();
    pad4(&mut js, b' ');
    let total = 12 + 8 + js.len() + 8 + bin.len();
    let mut out = Vec::with_capacity(total);
    out.extend_from_slice(b"glTF");
    out.extend_from_slice(&2u32.to_le_bytes());
    out.extend_from_slice(&(total as u32).to_le_bytes());
    out.extend_from_slice(&(js.len() as u32).to_le_bytes());
    out.extend_from_slice(b"JSON");
    out.extend_from_slice(&js);
    out.extend_from_slice(&(bin.len() as u32).to_le_bytes());
    out.extend_from_slice(b"BIN\0");
    out.extend_from_slice(&bin);
    out
}

/// World transforms of `ids` at every timeline frame, for the objects that move.
pub fn bake_animation(scene: &Scene, ids: &[u64]) -> Vec<(u64, Vec<Transform>)> {
    if !scene.objects.iter().any(|o| !o.keys.is_empty()) {
        return Vec::new();
    }
    let mut s = scene.clone();
    let mut prev = std::collections::HashMap::new();
    let mut tracks: Vec<(u64, Vec<Transform>)> = ids.iter().map(|&id| (id, Vec::new())).collect();
    let (start, end) = (s.timeline.start, s.timeline.end.max(s.timeline.start));
    for f in start..=end {
        s.timeline.frame = f as f32;
        let from_local = s.apply_animation();
        prev.clear();
        s.sync_hierarchy(&mut prev, &from_local);
        for (id, poses) in &mut tracks {
            if let Some(o) = s.get(*id) {
                poses.push(o.transform.clone());
            }
        }
    }
    tracks.retain(|(_, poses)| {
        poses
            .windows(2)
            .any(|w| !w[0].matrix().abs_diff_eq(w[1].matrix(), 1e-6))
    });
    tracks
}

// ----------------------------------------------------------------------
// ZIP (stored, no compression) for image sequences

fn crc32(data: &[u8]) -> u32 {
    let mut table = [0u32; 256];
    for (i, t) in table.iter_mut().enumerate() {
        let mut c = i as u32;
        for _ in 0..8 {
            c = if c & 1 != 0 {
                0xEDB8_8320 ^ (c >> 1)
            } else {
                c >> 1
            };
        }
        *t = c;
    }
    let mut crc = !0u32;
    for &b in data {
        crc = table[((crc ^ b as u32) & 0xFF) as usize] ^ (crc >> 8);
    }
    !crc
}

/// A ZIP archive holding `files` (name, bytes) uncompressed.
pub fn write_zip(files: &[(String, Vec<u8>)]) -> Vec<u8> {
    let mut out = Vec::new();
    let mut central = Vec::new();
    for (name, data) in files {
        let crc = crc32(data);
        let offset = out.len() as u32;
        let header = |sig: u32, central: bool| {
            let mut h = Vec::new();
            h.extend_from_slice(&sig.to_le_bytes());
            if central {
                h.extend_from_slice(&20u16.to_le_bytes()); // made by
            }
            h.extend_from_slice(&20u16.to_le_bytes()); // needed
            h.extend_from_slice(&0u16.to_le_bytes()); // flags
            h.extend_from_slice(&0u16.to_le_bytes()); // stored
            h.extend_from_slice(&0u16.to_le_bytes()); // time
            h.extend_from_slice(&0x21u16.to_le_bytes()); // date 1980-01-01
            h.extend_from_slice(&crc.to_le_bytes());
            h.extend_from_slice(&(data.len() as u32).to_le_bytes());
            h.extend_from_slice(&(data.len() as u32).to_le_bytes());
            h.extend_from_slice(&(name.len() as u16).to_le_bytes());
            h.extend_from_slice(&0u16.to_le_bytes()); // extra
            if central {
                h.extend_from_slice(&[0; 8]); // comment, disk, attributes
                h.extend_from_slice(&0u32.to_le_bytes()); // external attributes
                h.extend_from_slice(&offset.to_le_bytes());
            }
            h.extend_from_slice(name.as_bytes());
            h
        };
        out.extend(header(0x0403_4b50, false));
        out.extend_from_slice(data);
        central.extend(header(0x0201_4b50, true));
    }
    let cd_offset = out.len() as u32;
    out.extend_from_slice(&central);
    out.extend_from_slice(&0x0605_4b50u32.to_le_bytes());
    out.extend_from_slice(&[0; 4]);
    out.extend_from_slice(&(files.len() as u16).to_le_bytes());
    out.extend_from_slice(&(files.len() as u16).to_le_bytes());
    out.extend_from_slice(&(central.len() as u32).to_le_bytes());
    out.extend_from_slice(&cd_offset.to_le_bytes());
    out.extend_from_slice(&0u16.to_le_bytes());
    out
}

/// An 8-bit RGBA PNG.
pub fn write_png(width: u32, height: u32, rgba: &[u8]) -> Vec<u8> {
    let mut bytes = Vec::new();
    {
        let mut enc = png::Encoder::new(&mut bytes, width, height);
        enc.set_color(png::ColorType::Rgba);
        enc.set_depth(png::BitDepth::Eight);
        if let Ok(mut w) = enc.write_header() {
            let _ = w.write_image_data(rgba);
        }
    }
    bytes
}

// ----------------------------------------------------------------------
// glTF import

pub(crate) fn base64_decode(s: &str) -> Option<Vec<u8>> {
    let mut out = Vec::with_capacity(s.len() * 3 / 4);
    let mut acc = 0u32;
    let mut bits = 0;
    for c in s.bytes() {
        let v = match c {
            b'A'..=b'Z' => c - b'A',
            b'a'..=b'z' => c - b'a' + 26,
            b'0'..=b'9' => c - b'0' + 52,
            b'+' | b'-' => 62,
            b'/' | b'_' => 63,
            b'=' | b'\n' | b'\r' | b' ' => continue,
            _ => return None,
        } as u32;
        acc = (acc << 6) | v;
        bits += 6;
        if bits >= 8 {
            bits -= 8;
            out.push((acc >> bits) as u8);
            acc &= (1 << bits) - 1;
        }
    }
    Some(out)
}

struct Doc {
    json: Value,
    buffers: Vec<Vec<u8>>,
}

impl Doc {
    fn parse(bytes: &[u8]) -> Result<Doc, String> {
        let (json, glb_bin) = if bytes.starts_with(b"glTF") {
            let rd = |o: usize| -> Result<u32, String> {
                bytes
                    .get(o..o + 4)
                    .map(|b| u32::from_le_bytes([b[0], b[1], b[2], b[3]]))
                    .ok_or_else(|| "Truncated GLB".to_string())
            };
            let mut off = 12;
            let mut json = None;
            let mut bin = None;
            while off + 8 <= bytes.len() {
                let len = rd(off)? as usize;
                let kind = rd(off + 4)?;
                let data = bytes
                    .get(off + 8..off + 8 + len)
                    .ok_or("Truncated GLB chunk")?;
                match kind {
                    0x4E4F_534A => json = Some(data.to_vec()),
                    0x004E_4942 => bin = Some(data.to_vec()),
                    _ => {}
                }
                off += 8 + len;
            }
            (json.ok_or("GLB without JSON")?, bin)
        } else {
            (bytes.to_vec(), None)
        };
        let json: Value = serde_json::from_slice(&json).map_err(|e| e.to_string())?;
        let mut buffers = Vec::new();
        for (i, b) in json["buffers"]
            .as_array()
            .cloned()
            .unwrap_or_default()
            .iter()
            .enumerate()
        {
            match b["uri"].as_str() {
                Some(uri) if uri.starts_with("data:") => {
                    let data = uri.split_once(',').map(|x| x.1).unwrap_or("");
                    buffers.push(base64_decode(data).ok_or("Bad embedded buffer")?);
                }
                Some(uri) => {
                    return Err(format!(
                    "This .gltf needs the separate file “{uri}”. Export as .glb (binary) instead."
                ))
                }
                None if i == 0 => buffers.push(glb_bin.clone().unwrap_or_default()),
                None => buffers.push(Vec::new()),
            }
        }
        Ok(Doc { json, buffers })
    }

    /// Reads an accessor as rows of floats (or integers converted to floats).
    fn accessor(&self, idx: usize) -> Result<Vec<Vec<f64>>, String> {
        let a = &self.json["accessors"][idx];
        let count = a["count"].as_u64().ok_or("accessor without count")? as usize;
        let comps = match a["type"].as_str().unwrap_or("") {
            "SCALAR" => 1,
            "VEC2" => 2,
            "VEC3" => 3,
            "VEC4" => 4,
            t => return Err(format!("unsupported accessor type {t}")),
        };
        let ct = a["componentType"].as_u64().unwrap_or(0);
        let size = match ct {
            5120 | 5121 => 1,
            5122 | 5123 => 2,
            5125 | 5126 => 4,
            _ => return Err(format!("unsupported component type {ct}")),
        };
        let Some(view_idx) = a["bufferView"].as_u64() else {
            return Ok(vec![vec![0.0; comps]; count]);
        };
        let view = &self.json["bufferViews"][view_idx as usize];
        let buf = self
            .buffers
            .get(view["buffer"].as_u64().unwrap_or(0) as usize)
            .ok_or("missing buffer")?;
        let base = view["byteOffset"].as_u64().unwrap_or(0) as usize
            + a["byteOffset"].as_u64().unwrap_or(0) as usize;
        let stride = view["byteStride"]
            .as_u64()
            .map(|s| s as usize)
            .unwrap_or(size * comps);
        let mut out = Vec::with_capacity(count);
        for i in 0..count {
            let mut row = Vec::with_capacity(comps);
            for c in 0..comps {
                let o = base + i * stride + c * size;
                let b = buf.get(o..o + size).ok_or("accessor outside its buffer")?;
                row.push(match ct {
                    5120 => b[0] as i8 as f64,
                    5121 => b[0] as f64,
                    5122 => i16::from_le_bytes([b[0], b[1]]) as f64,
                    5123 => u16::from_le_bytes([b[0], b[1]]) as f64,
                    5125 => u32::from_le_bytes([b[0], b[1], b[2], b[3]]) as f64,
                    _ => f32::from_le_bytes([b[0], b[1], b[2], b[3]]) as f64,
                });
            }
            out.push(row);
        }
        Ok(out)
    }

    /// The bytes of a buffer view.
    fn view_bytes(&self, idx: usize) -> Option<&[u8]> {
        let view = &self.json["bufferViews"][idx];
        let buf = self
            .buffers
            .get(view["buffer"].as_u64().unwrap_or(0) as usize)?;
        let off = view["byteOffset"].as_u64().unwrap_or(0) as usize;
        let len = view["byteLength"].as_u64()? as usize;
        buf.get(off..off.checked_add(len)?)
    }

    /// Decodes the image a texture index points at (embedded in the GLB or as a data: URI).
    fn texture_image(&self, tex: usize) -> Option<Image> {
        let src = self.json["textures"][tex]["source"].as_u64()? as usize;
        let img = &self.json["images"][src];
        if let Some(v) = img["bufferView"].as_u64() {
            return Image::decode(self.view_bytes(v as usize)?);
        }
        let uri = img["uri"].as_str()?;
        let data = uri.strip_prefix("data:")?.split_once(',')?.1;
        Image::decode(&base64_decode(data)?)
    }

    fn mesh(&self, idx: usize) -> Result<(Mesh, Option<Material>, Option<Image>), String> {
        let m = &self.json["meshes"][idx];
        let mut mesh = Mesh::default();
        let mut uvs: Vec<Vec<Vec2>> = Vec::new();
        let mut any_uv = false;
        let mut material = None;
        let mut image = None;
        for p in m["primitives"].as_array().cloned().unwrap_or_default() {
            if p["mode"].as_u64().unwrap_or(4) != 4 {
                continue;
            }
            let Some(pa) = p["attributes"]["POSITION"].as_u64() else {
                continue;
            };
            let pos = self.accessor(pa as usize)?;
            // glTF puts v = 0 at the top of the image; the app (like Blender) at the bottom.
            let tc: Option<Vec<Vec2>> = match p["attributes"]["TEXCOORD_0"].as_u64() {
                Some(t) => {
                    let rows = self.accessor(t as usize)?;
                    let norm = match self.json["accessors"][t as usize]["componentType"].as_u64() {
                        Some(5121) => 255.0,
                        Some(5123) => 65535.0,
                        _ => 1.0,
                    };
                    Some(
                        rows.iter()
                            .map(|r| Vec2::new((r[0] / norm) as f32, 1.0 - (r[1] / norm) as f32))
                            .collect(),
                    )
                }
                None => None,
            };
            any_uv |= tc.is_some();
            let base = mesh.positions.len() as u32;
            mesh.positions.extend(
                pos.iter()
                    .map(|r| Vec3::new(r[0] as f32, r[1] as f32, r[2] as f32)),
            );
            let idx: Vec<u32> = match p["indices"].as_u64() {
                Some(i) => self
                    .accessor(i as usize)?
                    .iter()
                    .map(|r| r[0] as u32)
                    .collect(),
                None => (0..pos.len() as u32).collect(),
            };
            for t in idx.chunks_exact(3) {
                if t.iter().all(|&i| (i as usize) < pos.len()) {
                    mesh.faces.push(vec![base + t[0], base + t[1], base + t[2]]);
                    uvs.push(
                        t.iter()
                            .map(|&i| {
                                tc.as_ref()
                                    .and_then(|c| c.get(i as usize).copied())
                                    .unwrap_or(Vec2::ZERO)
                            })
                            .collect(),
                    );
                }
            }
            if material.is_none() {
                if let Some(mi) = p["material"].as_u64() {
                    let pbr = &self.json["materials"][mi as usize]["pbrMetallicRoughness"];
                    let c = &pbr["baseColorFactor"];
                    let f = |v: &Value, d: f64| v.as_f64().unwrap_or(d) as f32;
                    material = Some(Material {
                        color: [f(&c[0], 1.0), f(&c[1], 1.0), f(&c[2], 1.0)],
                        metallic: f(&pbr["metallicFactor"], 1.0),
                        roughness: f(&pbr["roughnessFactor"], 1.0),
                        texture: None,
                    });
                    if let Some(t) = pbr["baseColorTexture"]["index"].as_u64() {
                        image = self.texture_image(t as usize);
                    }
                }
            }
        }
        if any_uv {
            mesh.uvs = uvs;
        }
        // Join corners that glTF splits for normals, so the mesh can be edited.
        mesh.merge_by_distance(1e-6);
        Ok((mesh, material, image))
    }
}

fn node_matrix(n: &Value) -> Mat4 {
    if let Some(m) = n["matrix"].as_array() {
        if m.len() == 16 {
            let a: Vec<f32> = m.iter().map(|v| v.as_f64().unwrap_or(0.0) as f32).collect();
            return Mat4::from_cols_slice(&a);
        }
    }
    let v3 = |v: &Value, d: f32| {
        Vec3::new(
            v[0].as_f64().map(|x| x as f32).unwrap_or(d),
            v[1].as_f64().map(|x| x as f32).unwrap_or(d),
            v[2].as_f64().map(|x| x as f32).unwrap_or(d),
        )
    };
    let r = &n["rotation"];
    let rot = if r.is_array() {
        Quat::from_xyzw(
            r[0].as_f64().unwrap_or(0.0) as f32,
            r[1].as_f64().unwrap_or(0.0) as f32,
            r[2].as_f64().unwrap_or(0.0) as f32,
            r[3].as_f64().unwrap_or(1.0) as f32,
        )
        .normalize()
    } else {
        Quat::IDENTITY
    };
    let s = if n["scale"].is_array() {
        v3(&n["scale"], 1.0)
    } else {
        Vec3::ONE
    };
    let t = if n["translation"].is_array() {
        v3(&n["translation"], 0.0)
    } else {
        Vec3::ZERO
    };
    Mat4::from_scale_rotation_translation(s, rot, t)
}

/// Reads a .glb or a .gltf with embedded data into objects (Z-up, like the rest of the app).
pub fn read_gltf(bytes: &[u8]) -> Result<Vec<Imported>, String> {
    let doc = Doc::parse(bytes)?;
    let nodes = doc.json["nodes"].as_array().cloned().unwrap_or_default();
    let mut roots: Vec<usize> = doc.json["scenes"]
        [doc.json["scene"].as_u64().unwrap_or(0) as usize]["nodes"]
        .as_array()
        .map(|a| {
            a.iter()
                .filter_map(|v| v.as_u64().map(|x| x as usize))
                .collect()
        })
        .unwrap_or_default();
    if roots.is_empty() {
        let mut is_child = vec![false; nodes.len()];
        for n in &nodes {
            for c in n["children"].as_array().cloned().unwrap_or_default() {
                if let Some(c) = c.as_u64() {
                    if let Some(x) = is_child.get_mut(c as usize) {
                        *x = true;
                    }
                }
            }
        }
        roots = (0..nodes.len()).filter(|&i| !is_child[i]).collect();
    }
    // glTF Y-up -> Z-up.
    let to_z_up = Mat4::from_rotation_x(std::f32::consts::FRAC_PI_2);
    let mut out = Vec::new();
    let mut stack: Vec<(usize, Mat4, u32)> = roots.into_iter().map(|r| (r, to_z_up, 0)).collect();
    while let Some((i, parent, depth)) = stack.pop() {
        let Some(n) = nodes.get(i) else { continue };
        if depth > 64 {
            continue;
        }
        let world = parent * node_matrix(n);
        if let Some(mi) = n["mesh"].as_u64() {
            let (mesh, mat, img) = doc.mesh(mi as usize)?;
            if !mesh.faces.is_empty() {
                let name = n["name"]
                    .as_str()
                    .or(doc.json["meshes"][mi as usize]["name"].as_str())
                    .unwrap_or("Imported")
                    .to_string();
                let (s, r, t) = world.to_scale_rotation_translation();
                out.push((
                    name,
                    mesh,
                    Transform {
                        location: t,
                        rotation: r,
                        scale: s,
                    },
                    mat,
                    img,
                ));
            }
        }
        for c in n["children"].as_array().cloned().unwrap_or_default() {
            if let Some(c) = c.as_u64() {
                stack.push((c as usize, world, depth + 1));
            }
        }
    }
    if out.is_empty() {
        return Err("No meshes found".into());
    }
    Ok(out)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn scene() -> Scene {
        let mut s = Scene::default();
        let id = s.add(
            "Box",
            Mesh::cube(2.0),
            Transform {
                location: Vec3::new(1.0, 2.0, 3.0),
                rotation: Quat::from_rotation_z(0.5),
                scale: Vec3::new(1.0, 2.0, 1.0),
            },
        );
        s.get_mut(id).unwrap().material.color = [0.9, 0.2, 0.1];
        s
    }

    #[test]
    fn stl_round_trip() {
        let s = scene();
        let bytes = write_stl(&s, false);
        assert_eq!(bytes.len(), 84 + 12 * 50);
        let m = read_stl(&bytes).unwrap();
        assert_eq!(m.positions.len(), 8);
        assert_eq!(m.faces.len(), 12);
        let ascii = "solid t\nfacet normal 0 0 1\nouter loop\nvertex 0 0 0\nvertex 1 0 0\nvertex 0 1 0\nendloop\nendfacet\nendsolid t\n";
        assert_eq!(read_stl(ascii.as_bytes()).unwrap().faces.len(), 1);
    }

    #[test]
    fn glb_round_trip_keeps_placement_and_color() {
        let s = scene();
        let bytes = write_glb(&s, false);
        assert_eq!(&bytes[..4], b"glTF");
        let objs = read_gltf(&bytes).unwrap();
        assert_eq!(objs.len(), 1);
        let (name, mesh, t, mat, img) = &objs[0];
        assert!(img.is_none() && !mesh.has_uvs());
        assert_eq!(name, "Box");
        assert_eq!(mesh.positions.len(), 8);
        let o = &s.objects[0];
        let want = o.transform.matrix();
        let got = t.matrix();
        for p in &o.mesh.positions {
            let d = want.transform_point3(*p) - got.transform_point3(*p);
            assert!(d.length() < 1e-4, "{d:?}");
        }
        assert!((mat.as_ref().unwrap().color[0] - 0.9).abs() < 1e-6);
    }

    #[test]
    fn glb_round_trip_keeps_uvs_and_texture() {
        let mut s = scene();
        let img =
            crate::texture::generate(crate::texture::Pattern::Checker, 16, [1.0; 3], [0.0; 3]);
        let tex = s.add_texture("Checker", img.clone());
        let o = &mut s.objects[0];
        o.mesh.uvs = o.mesh.auto_uvs();
        o.material.texture = Some(tex);
        let want = o.mesh.uvs.clone();
        let objs = read_gltf(&write_glb(&s, false)).unwrap();
        let (_, mesh, _, mat, got_img) = &objs[0];
        assert_eq!(mesh.positions.len(), 8, "corners merge back to 8 vertices");
        assert!(mesh.has_uvs());
        // Faces come back as triangles: every triangle corner must keep its UV.
        let src = &s.objects[0].mesh;
        for (f, face) in mesh.faces.iter().enumerate() {
            for (c, &v) in face.iter().enumerate() {
                let p = mesh.positions[v as usize];
                let found = src.faces.iter().enumerate().any(|(sf, sface)| {
                    sface.iter().enumerate().any(|(sc, &sv)| {
                        (src.positions[sv as usize] - p).length() < 1e-5
                            && (want[sf][sc] - mesh.uvs[f][c]).length() < 1e-5
                    })
                });
                assert!(found, "uv {:?} at {p:?}", mesh.uvs[f][c]);
            }
        }
        let got_img = got_img.as_ref().expect("texture image");
        assert_eq!((got_img.w, got_img.h), (img.w, img.h));
        assert_eq!(got_img.rgba, img.rgba);
        assert!(mat.is_some());
    }

    #[test]
    fn glb_carries_animation_of_parent_and_child() {
        let mut s = scene();
        let parent = s.objects[0].id;
        let child = s.add("Child", Mesh::cube(0.5), Transform::default());
        s.set_parent(parent, &[child]);
        s.timeline.start = 1;
        s.timeline.end = 11;
        let keys = &mut s.get_mut(parent).unwrap().keys;
        crate::anim::insert(keys, 1, Transform::default(), crate::anim::Interp::Linear);
        let moved = Transform {
            location: Vec3::new(10.0, 0.0, 0.0),
            ..Default::default()
        };
        crate::anim::insert(keys, 11, moved, crate::anim::Interp::Linear);
        let baked = bake_animation(&s, &[parent, child]);
        assert_eq!(baked.len(), 2, "the child follows its parent");
        let child_track = &baked.iter().find(|(id, _)| *id == child).unwrap().1;
        assert_eq!(child_track.len(), 11);
        assert!((child_track[10].location.x - child_track[0].location.x - 10.0).abs() < 1e-3);
        let bytes = write_glb(&s, false);
        let len = u32::from_le_bytes(bytes[12..16].try_into().unwrap()) as usize;
        let doc: Value = serde_json::from_slice(&bytes[20..20 + len]).unwrap();
        assert_eq!(
            doc["animations"][0]["channels"].as_array().unwrap().len(),
            6
        );
        assert!(read_gltf(&bytes).is_ok());
    }

    #[test]
    fn zip_has_the_standard_layout() {
        assert_eq!(crc32(b"123456789"), 0xCBF4_3926);
        let z = write_zip(&[
            ("a.txt".into(), b"hi".to_vec()),
            ("b.txt".into(), vec![1, 2, 3]),
        ]);
        assert_eq!(&z[..4], b"PK\x03\x04");
        let end = &z[z.len() - 22..];
        assert_eq!(&end[..4], b"PK\x05\x06");
        assert_eq!(u16::from_le_bytes([end[10], end[11]]), 2);
        let cd = u32::from_le_bytes(end[16..20].try_into().unwrap()) as usize;
        assert_eq!(&z[cd..cd + 4], b"PK\x01\x02");
    }

    #[test]
    fn base64() {
        assert_eq!(base64_decode("aGVsbG8=").unwrap(), b"hello");
    }
}

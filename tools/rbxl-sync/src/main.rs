//! rbxl-sync: round-trip Luau sources between a binary Roblox place file and a
//! plain directory tree so scripts can be edited, diffed and reviewed in git.
//!
//!   rbxl-sync extract <place.rbxl> <src-dir> [tree.txt]
//!       Writes every script's Source to <src-dir>, mirroring the DataModel
//!       hierarchy. Optionally writes a full instance/property listing.
//!
//!   rbxl-sync apply <place.rbxl> <src-dir> <out.rbxl> [ops.txt]
//!       Copies sources from <src-dir> back into the place. Scripts present in
//!       the place but absent from <src-dir> are destroyed, new files create new
//!       scripts. ops.txt may list extra `delete <path>` operations.
//!
//! File naming: `Name.server.luau` = Script, `Name.client.luau` = LocalScript,
//! `Name.luau` = ModuleScript. Children of an instance live in a directory
//! named after it. Duplicate sibling names get a `~N` suffix.

use rbx_dom_weak::types::{Ref, Variant};
use rbx_dom_weak::{InstanceBuilder, WeakDom};
use std::collections::{BTreeMap, HashMap};
use std::fmt::Write as _;
use std::fs;
use std::path::{Path, PathBuf};

fn read_place(path: &str) -> WeakDom {
    let file = std::io::BufReader::new(fs::File::open(path).expect("open place"));
    rbx_binary::from_reader(file).expect("decode place")
}

fn is_script(class: &str) -> bool {
    matches!(class, "Script" | "LocalScript" | "ModuleScript")
}

fn suffix_for(class: &str) -> &'static str {
    match class {
        "Script" => ".server.luau",
        "LocalScript" => ".client.luau",
        _ => ".luau",
    }
}

fn sanitize(name: &str) -> String {
    name.chars()
        .map(|c| match c {
            '/' | '\\' | ':' | '*' | '?' | '"' | '<' | '>' | '|' | '\0' => '_',
            c => c,
        })
        .collect()
}

/// Unique on-disk segment names for each child of `parent`.
fn child_segments(dom: &WeakDom, parent: Ref) -> Vec<(Ref, String)> {
    let mut seen: HashMap<String, usize> = HashMap::new();
    let mut out = Vec::new();
    for &child in dom.get_by_ref(parent).unwrap().children() {
        let inst = dom.get_by_ref(child).unwrap();
        let base = sanitize(&inst.name);
        let n = seen.entry(base.clone()).or_insert(0);
        *n += 1;
        let seg = if *n == 1 { base } else { format!("{}~{}", base, n) };
        out.push((child, seg));
    }
    out
}

fn subtree_has_script(dom: &WeakDom, r: Ref) -> bool {
    let inst = dom.get_by_ref(r).unwrap();
    if is_script(&inst.class) {
        return true;
    }
    inst.children().iter().any(|&c| subtree_has_script(dom, c))
}

/// Map every script in the DOM to its relative file path.
fn script_paths(dom: &WeakDom) -> BTreeMap<PathBuf, Ref> {
    let mut out = BTreeMap::new();
    fn walk(dom: &WeakDom, r: Ref, dir: PathBuf, out: &mut BTreeMap<PathBuf, Ref>) {
        for (child, seg) in child_segments(dom, r) {
            let inst = dom.get_by_ref(child).unwrap();
            if is_script(&inst.class) {
                out.insert(dir.join(format!("{}{}", seg, suffix_for(&inst.class))), child);
            }
            if subtree_has_script(dom, child) {
                walk(dom, child, dir.join(&seg), out);
            }
        }
    }
    walk(dom, dom.root_ref(), PathBuf::new(), &mut out);
    out
}

fn source_of(dom: &WeakDom, r: Ref) -> String {
    match dom.get_by_ref(r).unwrap().properties.get(&"Source".into()) {
        Some(Variant::String(s)) => s.clone(),
        Some(Variant::BinaryString(b)) => String::from_utf8_lossy(b.as_ref()).into_owned(),
        _ => String::new(),
    }
}

fn fmt_variant(v: &Variant) -> String {
    match v {
        Variant::String(s) => format!("{:?}", s),
        Variant::Bool(b) => b.to_string(),
        Variant::Float32(f) => format!("{}", f),
        Variant::Float64(f) => format!("{}", f),
        Variant::Int32(i) => i.to_string(),
        Variant::Int64(i) => i.to_string(),
        Variant::UDim2(u) => format!(
            "UDim2({}, {}, {}, {})",
            u.x.scale, u.x.offset, u.y.scale, u.y.offset
        ),
        Variant::UDim(u) => format!("UDim({}, {})", u.scale, u.offset),
        Variant::Vector2(v) => format!("V2({}, {})", v.x, v.y),
        Variant::Vector3(v) => format!("V3({:.2}, {:.2}, {:.2})", v.x, v.y, v.z),
        Variant::Color3(c) => format!(
            "rgb({}, {}, {})",
            (c.r * 255.0).round(),
            (c.g * 255.0).round(),
            (c.b * 255.0).round()
        ),
        Variant::Color3uint8(c) => format!("rgb({}, {}, {})", c.r, c.g, c.b),
        Variant::Enum(e) => format!("Enum({})", e.to_u32()),
        Variant::Ref(r) => {
            if r.is_none() {
                "nil".into()
            } else {
                "<ref>".into()
            }
        }
        Variant::Font(f) => format!("Font({}, {:?}, {:?})", f.family, f.weight, f.style),
        Variant::ContentId(c) => format!("{:?}", c.as_str()),
        Variant::Content(c) => format!("{:?}", c),
        Variant::Tags(t) => format!("Tags({:?})", t.iter().collect::<Vec<_>>()),
        Variant::Attributes(a) => {
            let mut s = String::from("Attrs{");
            for (k, v) in a.iter() {
                let _ = write!(s, "{}={}, ", k, fmt_variant(v));
            }
            s.push('}');
            s
        }
        Variant::ColorSequence(cs) => format!(
            "ColorSeq[{}]",
            cs.keypoints
                .iter()
                .map(|k| format!(
                    "{}:rgb({},{},{})",
                    k.time,
                    (k.color.r * 255.0).round(),
                    (k.color.g * 255.0).round(),
                    (k.color.b * 255.0).round()
                ))
                .collect::<Vec<_>>()
                .join(" ")
        ),
        Variant::NumberSequence(ns) => format!(
            "NumSeq[{}]",
            ns.keypoints
                .iter()
                .map(|k| format!("{}:{}", k.time, k.value))
                .collect::<Vec<_>>()
                .join(" ")
        ),
        Variant::CFrame(c) => format!(
            "CF({:.2}, {:.2}, {:.2})",
            c.position.x, c.position.y, c.position.z
        ),
        Variant::BinaryString(b) => format!("<{} bytes>", AsRef::<[u8]>::as_ref(b).len()),
        Variant::SharedString(s) => format!("<shared {} bytes>", s.data().len()),
        other => format!("{:?}", other).chars().take(80).collect(),
    }
}

/// Properties too noisy to list in the tree dump.
const SKIP_PROPS: &[&str] = &[
    "Source",
    "SourceAssetId",
    "UniqueId",
    "HistoryId",
    "Capabilities",
    "DefinesCapabilities",
    "ScriptGuid",
    "LinkedSource",
];

fn write_tree(dom: &WeakDom, out: &mut String, full_props_filter: &dyn Fn(&str, &str) -> bool) {
    fn walk(
        dom: &WeakDom,
        r: Ref,
        depth: usize,
        path: &str,
        out: &mut String,
        f: &dyn Fn(&str, &str) -> bool,
    ) {
        let inst = dom.get_by_ref(r).unwrap();
        let indent = "  ".repeat(depth);
        let _ = write!(out, "{}{} \"{}\"", indent, inst.class, inst.name);
        if is_script(&inst.class) {
            let _ = write!(out, " [{} lines]", source_of(dom, r).lines().count());
        }
        out.push('\n');
        if f(&inst.class, path) {
            let mut props: Vec<_> = inst
                .properties
                .iter()
                .filter(|(k, _)| !SKIP_PROPS.contains(&k.as_str()))
                .collect();
            props.sort_by(|a, b| a.0.as_str().cmp(b.0.as_str()));
            for (k, v) in props {
                let _ = writeln!(out, "{}    .{} = {}", indent, k, fmt_variant(v));
            }
        }
        for &c in inst.children() {
            let name = &dom.get_by_ref(c).unwrap().name;
            walk(dom, c, depth + 1, &format!("{}/{}", path, name), out, f);
        }
    }
    let root = dom.root_ref();
    for &c in dom.get_by_ref(root).unwrap().children() {
        let name = dom.get_by_ref(c).unwrap().name.clone();
        walk(dom, c, 0, &name, out, full_props_filter);
    }
}

fn extract(place: &str, src: &str, tree: Option<&str>) {
    let dom = read_place(place);
    let src = Path::new(src);
    let mut count = 0;
    for (rel, r) in script_paths(&dom) {
        let path = src.join(&rel);
        fs::create_dir_all(path.parent().unwrap()).unwrap();
        fs::write(&path, source_of(&dom, r)).unwrap();
        count += 1;
    }
    eprintln!("extracted {} scripts", count);
    if let Some(tree) = tree {
        let mut out = String::new();
        // Full property listing for anything that is (or lives under) UI.
        let all = std::env::var("RBXL_SYNC_ALL_PROPS").is_ok();
        let gui_like = |class: &str, path: &str| {
            all || path.starts_with("StarterGui")
                || class.contains("Gui")
                || class.starts_with("UI")
                || class.starts_with("Text")
                || class.starts_with("Image")
                || class.contains("Frame")
                || class == "Lighting"
                || class == "Players"
                || class == "StarterPlayer"
                || class.ends_with("Value")
        };
        write_tree(&dom, &mut out, &gui_like);
        fs::write(tree, out).unwrap();
    }
}

fn find_by_segments(dom: &WeakDom, segments: &[String]) -> Option<Ref> {
    let mut cur = dom.root_ref();
    for seg in segments {
        let next = child_segments(dom, cur)
            .into_iter()
            .find(|(_, s)| s == seg)
            .map(|(r, _)| r)?;
        cur = next;
    }
    Some(cur)
}

fn parse_file_name(name: &str) -> Option<(&str, &'static str)> {
    if let Some(n) = name.strip_suffix(".server.luau") {
        Some((n, "Script"))
    } else if let Some(n) = name.strip_suffix(".client.luau") {
        Some((n, "LocalScript"))
    } else if let Some(n) = name.strip_suffix(".luau") {
        Some((n, "ModuleScript"))
    } else {
        None
    }
}

fn collect_files(dir: &Path, base: &Path, out: &mut Vec<PathBuf>) {
    let mut entries: Vec<_> = fs::read_dir(dir).unwrap().map(|e| e.unwrap().path()).collect();
    entries.sort();
    for p in entries {
        if p.is_dir() {
            collect_files(&p, base, out);
        } else if p.extension().map(|e| e == "luau").unwrap_or(false) {
            out.push(p.strip_prefix(base).unwrap().to_path_buf());
        }
    }
}

fn ensure_path(dom: &mut WeakDom, segments: &[String]) -> Ref {
    let mut cur = dom.root_ref();
    for seg in segments {
        let found = child_segments(dom, cur)
            .into_iter()
            .find(|(_, s)| s == seg)
            .map(|(r, _)| r);
        cur = match found {
            Some(r) => r,
            None => {
                eprintln!("  + Folder {}", seg);
                dom.insert(cur, InstanceBuilder::new("Folder").with_name(seg.clone()))
            }
        };
    }
    cur
}

fn apply(place: &str, src: &str, out_path: &str, ops: Option<&str>) {
    let mut dom = read_place(place);
    let src_path = Path::new(src);

    // Explicit deletions first, so replaced UI can be removed by path.
    if let Some(ops) = ops {
        for line in fs::read_to_string(ops).unwrap().lines() {
            let line = line.trim();
            if line.is_empty() || line.starts_with('#') {
                continue;
            }
            if let Some(p) = line.strip_prefix("delete ") {
                let segs: Vec<String> = p.split('/').map(|s| s.to_string()).collect();
                match find_by_segments(&dom, &segs) {
                    Some(r) => {
                        eprintln!("  - delete {}", p);
                        dom.destroy(r);
                    }
                    None => eprintln!("  ! delete target missing: {}", p),
                }
            } else {
                panic!("unknown op: {}", line);
            }
        }
    }

    let mut files = Vec::new();
    collect_files(src_path, src_path, &mut files);
    let wanted: std::collections::BTreeSet<PathBuf> = files.iter().cloned().collect();

    // Remove scripts that no longer exist on disk.
    let existing = script_paths(&dom);
    let mut removed = 0;
    for (rel, r) in existing.iter().rev() {
        if !wanted.contains(rel) && dom.get_by_ref(*r).is_some() {
            eprintln!("  - script {}", rel.display());
            dom.destroy(*r);
            removed += 1;
        }
    }

    let mut updated = 0;
    let mut created = 0;
    for rel in &files {
        let text = fs::read_to_string(src_path.join(rel)).unwrap();
        let mut segs: Vec<String> = rel
            .parent()
            .map(|p| p.iter().map(|s| s.to_string_lossy().into_owned()).collect())
            .unwrap_or_default();
        let fname = rel.file_name().unwrap().to_string_lossy().into_owned();
        let (name, class) = parse_file_name(&fname).expect("bad file name");
        segs.push(name.to_string());
        if let Some(r) = find_by_segments(&dom, &segs) {
            let inst = dom.get_by_ref_mut(r).unwrap();
            if inst.class.as_str() != class {
                panic!("class mismatch for {}: {} vs {}", rel.display(), inst.class, class);
            }
            let prev = match inst.properties.get(&"Source".into()) {
                Some(Variant::String(s)) => s.clone(),
                _ => String::new(),
            };
            if prev != text {
                inst.properties.insert("Source".into(), Variant::String(text));
                updated += 1;
            }
        } else {
            let parent = ensure_path(&mut dom, &segs[..segs.len() - 1]);
            let display_name = name.split('~').next().unwrap().to_string();
            eprintln!("  + {} {}", class, rel.display());
            dom.insert(
                parent,
                InstanceBuilder::new(class)
                    .with_name(display_name)
                    .with_property("Source", Variant::String(text)),
            );
            created += 1;
        }
    }

    let top: Vec<Ref> = dom.root().children().to_vec();
    let file = std::io::BufWriter::new(fs::File::create(out_path).unwrap());
    rbx_binary::to_writer(file, &dom, &top).expect("encode place");
    eprintln!(
        "applied: {} updated, {} created, {} removed -> {}",
        updated, created, removed, out_path
    );
}

fn main() {
    let args: Vec<String> = std::env::args().collect();
    match args.get(1).map(|s| s.as_str()) {
        Some("extract") => extract(&args[2], &args[3], args.get(4).map(|s| s.as_str())),
        Some("apply") => apply(&args[2], &args[3], &args[4], args.get(5).map(|s| s.as_str())),
        _ => {
            eprintln!("usage: rbxl-sync extract <place> <src> [tree.txt] | apply <place> <src> <out> [ops]");
            std::process::exit(2);
        }
    }
}

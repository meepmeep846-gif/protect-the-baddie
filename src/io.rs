//! Platform file access: browser downloads / file pickers on the web, native dialogs on desktop.

use std::cell::RefCell;
use std::rc::Rc;

/// A file picked by the user, delivered asynchronously on the web.
pub type Inbox = Rc<RefCell<Vec<(String, Vec<u8>)>>>;

#[cfg(not(target_arch = "wasm32"))]
pub fn save_file(name: &str, bytes: &[u8]) -> Result<String, String> {
    let ext = name.rsplit('.').next().unwrap_or("");
    let path = rfd::FileDialog::new()
        .set_file_name(name)
        .add_filter(ext, &[ext])
        .save_file();
    match path {
        Some(p) => std::fs::write(&p, bytes)
            .map(|_| format!("Saved {}", p.display()))
            .map_err(|e| e.to_string()),
        None => Err("Save cancelled".into()),
    }
}

#[cfg(not(target_arch = "wasm32"))]
pub fn open_file(inbox: &Inbox, extensions: &[&str], _ctx: &egui::Context) {
    if let Some(p) = rfd::FileDialog::new()
        .add_filter("Supported", extensions)
        .pick_file()
    {
        match std::fs::read(&p) {
            Ok(bytes) => {
                let name = p
                    .file_name()
                    .map(|n| n.to_string_lossy().to_string())
                    .unwrap_or_default();
                inbox.borrow_mut().push((name, bytes));
            }
            Err(e) => log::error!("Failed to read {}: {e}", p.display()),
        }
    }
}

#[cfg(target_arch = "wasm32")]
pub fn save_file(name: &str, bytes: &[u8]) -> Result<String, String> {
    use wasm_bindgen::JsCast;
    let err = |e: wasm_bindgen::JsValue| format!("{e:?}");
    let window = web_sys::window().ok_or("no window")?;
    let document = window.document().ok_or("no document")?;
    let array = js_sys::Uint8Array::from(bytes);
    let parts = js_sys::Array::new();
    parts.push(&array.buffer());
    let opts = web_sys::BlobPropertyBag::new();
    opts.set_type("application/octet-stream");
    let blob =
        web_sys::Blob::new_with_buffer_source_sequence_and_options(&parts, &opts).map_err(err)?;
    let url = web_sys::Url::create_object_url_with_blob(&blob).map_err(err)?;
    let a: web_sys::HtmlAnchorElement = document
        .create_element("a")
        .map_err(err)?
        .dyn_into()
        .map_err(|_| "anchor")?;
    a.set_href(&url);
    a.set_download(name);
    a.style().set_property("display", "none").ok();
    document
        .body()
        .ok_or("no body")?
        .append_child(&a)
        .map_err(err)?;
    a.click();
    a.remove();
    // Revoke later so Safari has time to start the download.
    let cb = wasm_bindgen::closure::Closure::once_into_js(move || {
        let _ = web_sys::Url::revoke_object_url(&url);
    });
    let _ =
        window.set_timeout_with_callback_and_timeout_and_arguments_0(cb.unchecked_ref(), 30_000);
    Ok(format!("Downloaded {name}"))
}

#[cfg(target_arch = "wasm32")]
pub fn open_file(inbox: &Inbox, extensions: &[&str], ctx: &egui::Context) {
    use wasm_bindgen::JsCast;
    let Some(document) = web_sys::window().and_then(|w| w.document()) else {
        return;
    };
    let Ok(input) = document.create_element("input") else {
        return;
    };
    let input: web_sys::HtmlInputElement = input.dyn_into().unwrap();
    input.set_type("file");
    let accept: Vec<String> = extensions.iter().map(|e| format!(".{e}")).collect();
    input.set_accept(&accept.join(","));
    input.style().set_property("display", "none").ok();
    if let Some(body) = document.body() {
        let _ = body.append_child(&input);
    }
    let inbox = inbox.clone();
    let ctx = ctx.clone();
    let input2 = input.clone();
    let on_change = wasm_bindgen::closure::Closure::once_into_js(move || {
        let Some(file) = input2.files().and_then(|f| f.get(0)) else {
            input2.remove();
            return;
        };
        let name = file.name();
        let promise = file.array_buffer();
        let input3 = input2.clone();
        wasm_bindgen_futures::spawn_local(async move {
            if let Ok(buf) = wasm_bindgen_futures::JsFuture::from(promise).await {
                let bytes = js_sys::Uint8Array::new(&buf).to_vec();
                inbox.borrow_mut().push((name, bytes));
                ctx.request_repaint();
            }
            input3.remove();
        });
    });
    input.set_onchange(Some(on_change.unchecked_ref()));
    input.click();
}

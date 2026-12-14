//! Automatic updates for the web app, the way apps from the App Store update: quietly.
//!
//! Every few minutes, and whenever the app comes to the foreground or goes to the background,
//! it fetches `index.html` again and compares the name of the WebAssembly file in it with the one
//! that is running. The names contain a hash of the build, so a different name means a new
//! version has been published. The new files are then downloaded in the background, and the
//! switch happens only while the app is not on screen: it saves and reloads while hidden (see
//! `PolyforgeApp::auto_update`), so it never interrupts your work. A fresh start of the app
//! always loads the newest version anyway.

/// Finds the build's WebAssembly file name (`polyforge-<hash>_bg.wasm`) in a page.
#[cfg_attr(not(target_arch = "wasm32"), allow(dead_code))]
fn wasm_name(html: &str) -> Option<&str> {
    let end = html.find("_bg.wasm")? + "_bg.wasm".len();
    let start = html[..end].rfind("polyforge-")?;
    Some(&html[start..end])
}

/// Finds the build's JavaScript file name (`polyforge-<hash>.js`) in a page.
#[cfg_attr(not(target_arch = "wasm32"), allow(dead_code))]
fn js_name(html: &str) -> Option<&str> {
    let mut rest = html;
    while let Some(i) = rest.find("polyforge-") {
        let tail = &rest[i + "polyforge-".len()..];
        let hex = tail.bytes().take_while(u8::is_ascii_hexdigit).count();
        let after = tail[hex..].strip_prefix(".js");
        let ends = after.is_some_and(|a| !a.starts_with(|c: char| c.is_ascii_alphanumeric()));
        if hex > 0 && ends {
            return Some(&rest[i..i + "polyforge-".len() + hex + ".js".len()]);
        }
        rest = &rest[i + 1..];
    }
    None
}

#[cfg(target_arch = "wasm32")]
mod imp {
    use std::cell::{Cell, RefCell};
    use wasm_bindgen::prelude::*;
    use wasm_bindgen::JsCast;
    use wasm_bindgen_futures::JsFuture;

    /// First check this long after start, then this often.
    const FIRST_CHECK_MS: i32 = 60_000;
    const CHECK_EVERY_MS: i32 = 5 * 60_000;
    /// Checks on switching to or away from the app are at most this often.
    const MIN_GAP_MS: f64 = 30_000.0;

    thread_local! {
        static AVAILABLE: Cell<bool> = const { Cell::new(false) };
        static CHECKING: Cell<bool> = const { Cell::new(false) };
        static LAST_CHECK: Cell<f64> = const { Cell::new(0.0) };
        static RUNNING: RefCell<Option<String>> = const { RefCell::new(None) };
    }

    fn running_name() -> Option<String> {
        let doc = web_sys::window()?.document()?;
        let html = doc.document_element()?.outer_html();
        super::wasm_name(&html).map(str::to_owned)
    }

    async fn fetch(url: &str) -> Result<web_sys::Response, JsValue> {
        let window = web_sys::window().ok_or("no window")?;
        let resp: web_sys::Response = JsFuture::from(window.fetch_with_str(url))
            .await?
            .dyn_into()?;
        if !resp.ok() {
            return Err("not ok".into());
        }
        Ok(resp)
    }

    async fn fetch_page() -> Result<String, JsValue> {
        // A unique address skips the browser cache, so we see what the server has now.
        let url = format!("index.html?update-check={}", js_sys::Date::now() as u64);
        let resp = fetch(&url).await?;
        Ok(JsFuture::from(resp.text()?)
            .await?
            .as_string()
            .unwrap_or_default())
    }

    /// Downloads the new version's files, so switching to it is instant and works offline.
    async fn download(page: &str) -> Result<(), JsValue> {
        for name in [super::wasm_name(page), super::js_name(page)]
            .into_iter()
            .flatten()
        {
            let resp = fetch(name).await?;
            JsFuture::from(resp.array_buffer()?).await?;
        }
        Ok(())
    }

    fn check(ctx: egui::Context) {
        if AVAILABLE.with(Cell::get) || CHECKING.with(Cell::get) {
            return;
        }
        let now = js_sys::Date::now();
        CHECKING.with(|c| c.set(true));
        LAST_CHECK.with(|c| c.set(now));
        wasm_bindgen_futures::spawn_local(async move {
            if let Ok(page) = fetch_page().await {
                let running = RUNNING.with(|r| r.borrow().clone());
                if let (Some(new), Some(old)) = (super::wasm_name(&page), running) {
                    if new != old && download(&page).await.is_ok() {
                        log::info!("A new version is ready: {new}");
                        AVAILABLE.with(|a| a.set(true));
                        ctx.request_repaint();
                    }
                }
            }
            CHECKING.with(|c| c.set(false));
        });
    }

    pub fn install(ctx: &egui::Context) {
        let Some(window) = web_sys::window() else {
            return;
        };
        if window.location().protocol().ok().as_deref() == Some("file:") {
            return;
        }
        let Some(name) = running_name() else { return };
        RUNNING.with(|r| *r.borrow_mut() = Some(name));

        let c = ctx.clone();
        let first = Closure::<dyn FnMut()>::new(move || {
            check(c.clone());
            let c2 = c.clone();
            let every = Closure::<dyn FnMut()>::new(move || check(c2.clone()));
            if let Some(w) = web_sys::window() {
                let _ = w.set_interval_with_callback_and_timeout_and_arguments_0(
                    every.as_ref().unchecked_ref(),
                    CHECK_EVERY_MS,
                );
            }
            every.forget();
        });
        let _ = window.set_timeout_with_callback_and_timeout_and_arguments_0(
            first.as_ref().unchecked_ref(),
            FIRST_CHECK_MS,
        );
        first.forget();

        if let Some(doc) = window.document() {
            let c = ctx.clone();
            let on_visible = Closure::<dyn FnMut()>::new(move || {
                let since = js_sys::Date::now() - LAST_CHECK.with(Cell::get);
                if since > MIN_GAP_MS {
                    check(c.clone());
                }
                c.request_repaint();
            });
            let _ = doc.add_event_listener_with_callback(
                "visibilitychange",
                on_visible.as_ref().unchecked_ref(),
            );
            on_visible.forget();
        }
    }

    pub fn available() -> bool {
        AVAILABLE.with(Cell::get)
    }

    pub fn page_hidden() -> bool {
        web_sys::window()
            .and_then(|w| w.document())
            .is_some_and(|d| d.hidden())
    }

    pub fn reload() {
        if let Some(w) = web_sys::window() {
            let _ = w.location().reload();
        }
    }
}

#[cfg(not(target_arch = "wasm32"))]
mod imp {
    pub fn install(_ctx: &egui::Context) {}
    pub fn available() -> bool {
        false
    }
    pub fn page_hidden() -> bool {
        false
    }
    pub fn reload() {}
}

/// Starts watching for new versions (web only).
pub fn install(ctx: &egui::Context) {
    imp::install(ctx)
}

/// True once a newer version has been published and downloaded.
pub fn available() -> bool {
    imp::available()
}

/// True while the app is not on screen (another app or the Home Screen is in front).
pub fn page_hidden() -> bool {
    imp::page_hidden()
}

/// Reloads the page, which starts the new version.
pub fn reload() {
    imp::reload()
}

#[cfg(test)]
mod tests {
    use super::{js_name, wasm_name};

    #[test]
    fn finds_wasm_name() {
        let html = r#"<link rel="preload" href="./polyforge-8944555895a631f5_bg.wasm" as="fetch">
            init({ module_or_path: '/protect-the-baddie/polyforge-8944555895a631f5_bg.wasm' })"#;
        assert_eq!(wasm_name(html), Some("polyforge-8944555895a631f5_bg.wasm"));
        assert_eq!(wasm_name("<html></html>"), None);
        let js = r#"<link rel="modulepreload" href="/protect-the-baddie/polyforge-c331c08743b2af57.js">"#;
        assert_eq!(js_name(js), Some("polyforge-c331c08743b2af57.js"));
        assert_eq!(js_name("polyforge-x.js polyforge-ab.json"), None);
    }
}

//! Automatic updates for the web app.
//!
//! Every few minutes, and whenever the app comes back to the foreground (e.g. reopening it from
//! the iPad Home Screen), it fetches `index.html` again and compares the name of the WebAssembly
//! file in it with the one that is running. The names contain a hash of the build, so a different
//! name means a new version has been published. The app then saves and reloads once nobody is
//! touching it (see `PolyforgeApp::auto_update`).

/// Finds the build's WebAssembly file name (`polyforge-<hash>_bg.wasm`) in a page.
#[cfg_attr(not(target_arch = "wasm32"), allow(dead_code))]
fn wasm_name(html: &str) -> Option<&str> {
    let end = html.find("_bg.wasm")? + "_bg.wasm".len();
    let start = html[..end].rfind("polyforge-")?;
    Some(&html[start..end])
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
    /// Checks on returning to the app are at most this often.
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

    async fn fetch_page() -> Result<String, JsValue> {
        let window = web_sys::window().ok_or("no window")?;
        // A unique address skips the browser cache, so we see what the server has now.
        let url = format!("index.html?update-check={}", js_sys::Date::now() as u64);
        let resp: web_sys::Response = JsFuture::from(window.fetch_with_str(&url)).await?.dyn_into()?;
        if !resp.ok() {
            return Err("not ok".into());
        }
        Ok(JsFuture::from(resp.text()?).await?.as_string().unwrap_or_default())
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
                    if new != old {
                        log::info!("A new version is available: {new}");
                        AVAILABLE.with(|a| a.set(true));
                        ctx.request_repaint();
                    }
                }
            }
            CHECKING.with(|c| c.set(false));
        });
    }

    pub fn install(ctx: &egui::Context) {
        let Some(window) = web_sys::window() else { return };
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
                let visible = web_sys::window()
                    .and_then(|w| w.document())
                    .is_some_and(|d| !d.hidden());
                let since = js_sys::Date::now() - LAST_CHECK.with(Cell::get);
                if visible && since > MIN_GAP_MS {
                    check(c.clone());
                }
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
    pub fn reload() {}
}

/// Starts watching for new versions (web only).
pub fn install(ctx: &egui::Context) {
    imp::install(ctx)
}

/// True once a newer version has been published than the one running.
pub fn available() -> bool {
    imp::available()
}

/// Reloads the page, which starts the new version.
pub fn reload() {
    imp::reload()
}

#[cfg(test)]
mod tests {
    use super::wasm_name;

    #[test]
    fn finds_wasm_name() {
        let html = r#"<link rel="preload" href="./polyforge-8944555895a631f5_bg.wasm" as="fetch">
            init({ module_or_path: '/protect-the-baddie/polyforge-8944555895a631f5_bg.wasm' })"#;
        assert_eq!(wasm_name(html), Some("polyforge-8944555895a631f5_bg.wasm"));
        assert_eq!(wasm_name("<html></html>"), None);
    }
}

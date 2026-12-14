//! Autosave storage for scenes that are too big for the browser's `localStorage` (about 5 MB in
//! Safari): on the web the scene goes to IndexedDB, which can hold far more. Settings, camera and
//! small scenes still go through eframe's normal storage.
//!
//! On native builds eframe stores everything in a file, so this module does nothing there.

use std::cell::RefCell;
use std::rc::Rc;

/// A scene loaded from IndexedDB: (time it was saved, JSON bytes). Filled asynchronously.
pub type SceneInbox = Rc<RefCell<Option<(f64, Vec<u8>)>>>;

/// Milliseconds since 1970 (0 where there is no clock).
pub fn now_ms() -> f64 {
    #[cfg(target_arch = "wasm32")]
    {
        js_sys::Date::now()
    }
    #[cfg(not(target_arch = "wasm32"))]
    {
        std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .map_or(0.0, |d| d.as_secs_f64() * 1000.0)
    }
}

/// Whether big scenes are kept outside eframe's storage on this platform.
pub const SEPARATE_SCENE_STORE: bool = cfg!(target_arch = "wasm32");

#[cfg(target_arch = "wasm32")]
mod imp {
    use super::SceneInbox;
    use std::cell::RefCell;
    use wasm_bindgen::prelude::*;
    use wasm_bindgen::JsCast;
    use wasm_bindgen_futures::JsFuture;

    const DB: &str = "polyforge";
    const STORE: &str = "autosave";

    thread_local! {
        static DB_CONN: RefCell<Option<web_sys::IdbDatabase>> = const { RefCell::new(None) };
    }

    /// Resolves when the request succeeds, with its result.
    fn wait(req: &web_sys::IdbRequest) -> JsFuture {
        let req = req.clone();
        let promise = js_sys::Promise::new(&mut |resolve, reject| {
            let r = req.clone();
            let ok = Closure::once_into_js(move || {
                let _ = resolve.call1(&JsValue::NULL, &r.result().unwrap_or(JsValue::UNDEFINED));
            });
            let err = Closure::once_into_js(move || {
                let _ = reject.call0(&JsValue::NULL);
            });
            req.set_onsuccess(Some(ok.unchecked_ref()));
            req.set_onerror(Some(err.unchecked_ref()));
        });
        JsFuture::from(promise)
    }

    async fn db() -> Result<web_sys::IdbDatabase, JsValue> {
        if let Some(db) = DB_CONN.with(|c| c.borrow().clone()) {
            return Ok(db);
        }
        let factory = web_sys::window()
            .ok_or("no window")?
            .indexed_db()?
            .ok_or("no IndexedDB")?;
        let open = factory.open_with_u32(DB, 1)?;
        let upgrade = Closure::<dyn FnMut(web_sys::Event)>::new(move |e: web_sys::Event| {
            let Some(req) = e
                .target()
                .and_then(|t| t.dyn_into::<web_sys::IdbOpenDbRequest>().ok())
            else {
                return;
            };
            if let Ok(db) = req
                .result()
                .and_then(|r| r.dyn_into::<web_sys::IdbDatabase>())
            {
                if !db.object_store_names().contains(STORE) {
                    let _ = db.create_object_store(STORE);
                }
            }
        });
        open.set_onupgradeneeded(Some(upgrade.as_ref().unchecked_ref()));
        let result = wait(&open).await;
        drop(upgrade);
        let db: web_sys::IdbDatabase = result?.dyn_into()?;
        DB_CONN.with(|c| *c.borrow_mut() = Some(db.clone()));
        Ok(db)
    }

    async fn put(key: &str, saved_at: f64, bytes: Vec<u8>) -> Result<(), JsValue> {
        let db = db().await?;
        let tx = db.transaction_with_str_and_mode(STORE, web_sys::IdbTransactionMode::Readwrite)?;
        let store = tx.object_store(STORE)?;
        let record = js_sys::Array::new();
        record.push(&JsValue::from_f64(saved_at));
        record.push(&js_sys::Uint8Array::from(bytes.as_slice()));
        wait(&store.put_with_key(&record, &JsValue::from_str(key))?).await?;
        // Wait until the data is really on disk, so a reload right after this cannot lose it.
        let done = js_sys::Promise::new(&mut |resolve, reject| {
            tx.set_oncomplete(Some(&resolve));
            tx.set_onerror(Some(&reject));
            tx.set_onabort(Some(&reject));
        });
        JsFuture::from(done).await?;
        Ok(())
    }

    async fn get(key: &str) -> Result<Option<(f64, Vec<u8>)>, JsValue> {
        let db = db().await?;
        let tx = db.transaction_with_str(STORE)?;
        let store = tx.object_store(STORE)?;
        let v = wait(&store.get(&JsValue::from_str(key))?).await?;
        if v.is_undefined() || v.is_null() {
            return Ok(None);
        }
        let arr: js_sys::Array = v.dyn_into()?;
        let t = arr.get(0).as_f64().unwrap_or(0.0);
        let bytes = js_sys::Uint8Array::new(&arr.get(1)).to_vec();
        Ok(Some((t, bytes)))
    }

    thread_local! {
        static PENDING: std::cell::Cell<usize> = const { std::cell::Cell::new(0) };
    }

    pub fn pending_saves() -> usize {
        PENDING.with(|p| p.get())
    }

    pub fn save(key: &'static str, saved_at: f64, bytes: Vec<u8>) {
        PENDING.with(|p| p.set(p.get() + 1));
        wasm_bindgen_futures::spawn_local(async move {
            if let Err(e) = put(key, saved_at, bytes).await {
                log::warn!("Autosave to IndexedDB failed: {e:?}");
            }
            PENDING.with(|p| p.set(p.get().saturating_sub(1)));
        });
    }

    pub fn load(key: &'static str, inbox: SceneInbox, ctx: egui::Context) {
        wasm_bindgen_futures::spawn_local(async move {
            match get(key).await {
                Ok(Some(v)) => {
                    *inbox.borrow_mut() = Some(v);
                    ctx.request_repaint();
                }
                Ok(None) => {
                    // Nothing stored: say so, so the app stops waiting for it.
                    *inbox.borrow_mut() = Some((f64::NEG_INFINITY, Vec::new()));
                    ctx.request_repaint();
                }
                Err(e) => {
                    log::warn!("Reading the autosave from IndexedDB failed: {e:?}");
                    *inbox.borrow_mut() = Some((f64::NEG_INFINITY, Vec::new()));
                    ctx.request_repaint();
                }
            }
        });
    }
}

#[cfg(not(target_arch = "wasm32"))]
mod imp {
    use super::SceneInbox;
    pub fn save(_key: &'static str, _saved_at: f64, _bytes: Vec<u8>) {}
    pub fn pending_saves() -> usize {
        0
    }
    pub fn load(_key: &'static str, _inbox: SceneInbox, _ctx: egui::Context) {}
}

/// Stores the scene (JSON bytes) in the background (web only).
pub fn save_scene(saved_at: f64, bytes: Vec<u8>) {
    imp::save("scene", saved_at, bytes)
}

/// Stores the 2D drawing (JSON bytes) in the background (web only).
pub fn save_drawing(saved_at: f64, bytes: Vec<u8>) {
    imp::save("drawing", saved_at, bytes)
}

/// How many background saves have not finished writing yet (web only).
pub fn pending_saves() -> usize {
    imp::pending_saves()
}

/// Starts reading the stored scene; it arrives in `inbox` (web only).
pub fn load_scene(inbox: SceneInbox, ctx: &egui::Context) {
    imp::load("scene", inbox, ctx.clone())
}

/// Starts reading the stored 2D drawing; it arrives in `inbox` (web only).
pub fn load_drawing(inbox: SceneInbox, ctx: &egui::Context) {
    imp::load("drawing", inbox, ctx.clone())
}

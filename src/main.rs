//! Polyforge — a free, touch-friendly 3D modeling app.

mod anim;
mod app;
mod camera;
mod csg;
mod draw;
mod esp;
mod formats;
mod io;
mod mesh;
mod meshops;
mod modifiers;
mod net;
mod paint;
mod pen;
mod raytrace;
mod render;
mod rig;
mod scene;
mod sculpt;
mod store;
mod texture;
mod update;
mod uv;

#[cfg(not(target_arch = "wasm32"))]
fn main() -> eframe::Result {
    env_logger::init();
    let options = eframe::NativeOptions {
        viewport: egui::ViewportBuilder::default()
            .with_inner_size([1280.0, 800.0])
            .with_title("Polyforge"),
        depth_buffer: 24,
        multisampling: 4,
        renderer: eframe::Renderer::Glow,
        ..Default::default()
    };
    eframe::run_native(
        "Polyforge",
        options,
        Box::new(|cc| Ok(Box::new(app::PolyforgeApp::new(cc)))),
    )
}

#[cfg(target_arch = "wasm32")]
fn main() {
    use eframe::wasm_bindgen::JsCast as _;
    eframe::WebLogger::init(log::LevelFilter::Info).ok();
    let web_options = eframe::WebOptions {
        depth_buffer: 24,
        ..Default::default()
    };
    wasm_bindgen_futures::spawn_local(async {
        let document = web_sys::window()
            .expect("no window")
            .document()
            .expect("no document");
        let canvas = document
            .get_element_by_id("polyforge_canvas")
            .expect("missing canvas")
            .dyn_into::<web_sys::HtmlCanvasElement>()
            .expect("not a canvas");
        let result = eframe::WebRunner::new()
            .start(
                canvas,
                web_options,
                Box::new(|cc| Ok(Box::new(app::PolyforgeApp::new(cc)))),
            )
            .await;
        if let Some(loading) = document.get_element_by_id("loading") {
            match result {
                Ok(()) => loading.remove(),
                Err(e) => {
                    loading.set_inner_html(
                        "<p>Polyforge failed to start. Your browser needs WebGL2.</p>",
                    );
                    log::error!("Failed to start: {e:?}");
                }
            }
        }
    });
}

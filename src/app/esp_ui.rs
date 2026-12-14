//! The ESP32 window: connect to a board, switch its parts live, and program it with steps.
//!
//! The ESP32 runs the Polyforge firmware (`esp32/PolyforgeESP32`), which answers small web
//! requests. A browser may only send those from the ESP32's own address, so on the web the app is
//! opened from there (the ESP32 loads the app from the internet into its address; see
//! `pages.h`). The native app talks to any address directly.

use super::glass::{self, Icon, ACCENT};
use crate::esp::{self, Cond, MapTo, Step};
use crate::net::{self, Request};
use egui::{Color32, CornerRadius, RichText, Stroke, Ui, Vec2};
use serde::{Deserialize, Serialize};
use std::collections::VecDeque;

/// Where the app is published; the ESP32 installer page is next to it.
pub const APP_URL: &str = "https://meepmeep846-gif.github.io/protect-the-baddie/";
const POLL_SECONDS: f64 = 0.3;

const OUTPUT_COLOR: Color32 = Color32::from_rgb(255, 150, 50);
const TIME_COLOR: Color32 = Color32::from_rgb(90, 165, 255);
const BLOCK_COLOR: Color32 = Color32::from_rgb(175, 125, 255);
const SENSOR_COLOR: Color32 = Color32::from_rgb(95, 205, 135);
const OTHER_COLOR: Color32 = Color32::from_rgb(160, 160, 172);
const GOOD: Color32 = Color32::from_rgb(90, 210, 120);
const WARN: Color32 = Color32::from_rgb(255, 196, 80);
const BAD: Color32 = Color32::from_rgb(255, 112, 96);

#[derive(Clone, Copy, PartialEq, Eq, Debug, Default, Serialize, Deserialize)]
pub enum Tab {
    #[default]
    Control,
    Program,
    Firmware,
}

#[derive(Clone, Copy, PartialEq, Eq, Debug, Serialize, Deserialize)]
pub enum GadgetKind {
    Switch,
    Dimmer,
    Servo,
    Buzzer,
    Button,
    Sensor,
}

impl GadgetKind {
    const ALL: [GadgetKind; 6] = [
        GadgetKind::Switch,
        GadgetKind::Dimmer,
        GadgetKind::Servo,
        GadgetKind::Buzzer,
        GadgetKind::Button,
        GadgetKind::Sensor,
    ];
    fn name(self) -> &'static str {
        match self {
            GadgetKind::Switch => "Light / switch",
            GadgetKind::Dimmer => "Dimmer",
            GadgetKind::Servo => "Servo",
            GadgetKind::Buzzer => "Buzzer",
            GadgetKind::Button => "Button",
            GadgetKind::Sensor => "Sensor",
        }
    }
    fn hint(self) -> &'static str {
        match self {
            GadgetKind::Switch => "An LED, a relay or a motor driver: on and off",
            GadgetKind::Dimmer => "An LED you can dim",
            GadgetKind::Servo => "A hobby servo (signal wire)",
            GadgetKind::Buzzer => "A passive buzzer or a small speaker",
            GadgetKind::Button => "A button between the pin and GND",
            GadgetKind::Sensor => "A knob, a light sensor or another analog sensor",
        }
    }
    fn icon(self) -> Icon {
        match self {
            GadgetKind::Switch => Icon::Lamp,
            GadgetKind::Dimmer => Icon::Dimmer,
            GadgetKind::Servo => Icon::ServoArm,
            GadgetKind::Buzzer => Icon::Bell,
            GadgetKind::Button => Icon::PushButton,
            GadgetKind::Sensor => Icon::Gauge,
        }
    }
    fn pin_use(self) -> PinUse {
        match self {
            GadgetKind::Button => PinUse::In,
            GadgetKind::Sensor => PinUse::Analog,
            _ => PinUse::Out,
        }
    }
    fn usual_pin(self) -> u8 {
        match self {
            GadgetKind::Switch | GadgetKind::Dimmer => 2,
            GadgetKind::Servo => 13,
            GadgetKind::Buzzer => 23,
            GadgetKind::Button => 4,
            GadgetKind::Sensor => 34,
        }
    }
}

/// A part wired to the ESP32, shown with a control on the Control tab.
#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct Gadget {
    pub kind: GadgetKind,
    pub pin: u8,
    pub name: String,
    pub value: i32,
    pub hz: u16,
}

/// What the ESP32 window keeps between visits.
#[derive(Clone, Debug, Default, Serialize, Deserialize)]
#[serde(default)]
pub struct EspSaved {
    pub address: String,
    pub gadgets: Vec<Gadget>,
    pub program: Vec<Step>,
    pub tab: Tab,
}

/// `GET /api/info`
#[derive(Clone, Debug, Default, Deserialize)]
#[serde(default)]
struct Info {
    fw: String,
    chip: String,
    name: String,
    ip: String,
    ssid: String,
    rssi: i32,
    heap: u64,
    #[serde(rename = "maxProgram")]
    max_program: usize,
    out: Vec<u8>,
    #[serde(rename = "in")]
    inputs: Vec<u8>,
    analog: Vec<u8>,
}

/// `GET /api/state`
#[derive(Clone, Debug, Default, Deserialize)]
#[serde(default)]
struct State {
    run: bool,
    line: usize,
    steps: usize,
    up: u64,
    logs: Vec<(u64, String)>,
    pins: Vec<(u8, String, i32)>,
}

#[derive(Deserialize)]
struct ErrorReply {
    err: String,
    #[serde(default)]
    line: usize,
}

#[derive(Deserialize)]
struct Manifest {
    version: String,
}

/// What an answer in the inbox was for.
enum Call {
    Info,
    State,
    Command,
    Upload { run: bool },
    Download,
    Run,
    Reset,
    Restart,
    Manifest,
    FirmwareDownload,
    Flash,
}

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
enum Link {
    Searching,
    Online,
    Lost,
}

#[derive(Clone, Copy, PartialEq, Eq)]
enum PinUse {
    Out,
    In,
    Analog,
}

#[derive(Clone)]
struct Pins {
    out: Vec<u8>,
    input: Vec<u8>,
    analog: Vec<u8>,
}

impl Pins {
    /// The usual ESP32 board, until the board itself says.
    fn esp32() -> Self {
        let out = vec![
            2, 4, 5, 12, 13, 14, 15, 16, 17, 18, 19, 21, 22, 23, 25, 26, 27, 32, 33,
        ];
        let mut input = out.clone();
        input.extend([34, 35, 36, 39]);
        Self {
            out,
            input,
            analog: vec![32, 33, 34, 35, 36, 39],
        }
    }
    fn list(&self, u: PinUse) -> &[u8] {
        match u {
            PinUse::Out => &self.out,
            PinUse::In => &self.input,
            PinUse::Analog => &self.analog,
        }
    }
    /// `preferred` if no other part uses it, else the first free pin of the list.
    fn free(&self, u: PinUse, preferred: u8, used: &[u8]) -> u8 {
        let l = self.list(u);
        if (l.contains(&preferred) || l.is_empty()) && !used.contains(&preferred) {
            return preferred;
        }
        // Inputs: prefer pins that can only be inputs, so outputs stay free.
        l.iter()
            .rev()
            .filter(|_| u != PinUse::Out)
            .chain(l.iter().filter(|_| u == PinUse::Out))
            .copied()
            .find(|p| !used.contains(p))
            .unwrap_or_else(|| self.pick(u, preferred))
    }
    fn pick(&self, u: PinUse, preferred: u8) -> u8 {
        let l = self.list(u);
        if l.contains(&preferred) || l.is_empty() {
            preferred
        } else {
            l[0]
        }
    }
}

enum StepAction {
    Up,
    Down,
    Duplicate,
    Delete,
}

/// Turns what was typed into an address the app can reach ("polyforge" → "http://polyforge.local").
fn normalize_address(a: &str) -> String {
    let a = a.trim().trim_end_matches('/');
    let a = a
        .strip_prefix("http://")
        .or_else(|| a.strip_prefix("https://"))
        .unwrap_or(a);
    let host_end = a.find(['/', ':']).unwrap_or(a.len());
    let (host, rest) = a.split_at(host_end);
    let host = if !host.is_empty() && !host.contains('.') && host != "localhost" {
        format!("{host}.local")
    } else {
        host.to_owned()
    };
    format!("http://{host}{rest}")
}

/// The update image for a board, next to the app (see `esp32/ci`).
fn firmware_file(chip: &str) -> &'static str {
    let chip = chip.to_ascii_uppercase();
    if chip.starts_with("ESP32-S3") {
        "esp32/firmware-esp32s3.bin"
    } else if chip.starts_with("ESP32-C3") {
        "esp32/firmware-esp32c3.bin"
    } else {
        "esp32/firmware-esp32.bin"
    }
}

fn version_parts(v: &str) -> Vec<u32> {
    v.split('.')
        .map(|p| p.trim().parse().unwrap_or(0))
        .collect()
}

#[cfg(target_arch = "wasm32")]
fn device_origin() -> Option<String> {
    let w = web_sys::window()?;
    js_sys::Reflect::get(&w, &"POLYFORGE_DEVICE".into())
        .ok()?
        .as_string()
        .filter(|s| s.starts_with("http"))
}

#[cfg(not(target_arch = "wasm32"))]
fn device_origin() -> Option<String> {
    None
}

pub struct EspPanel {
    pub open: bool,
    pub saved: EspSaved,
    /// The app was opened from the ESP32's own address.
    device: Option<String>,
    /// The address talked to now.
    target: Option<String>,
    link: Link,
    info: Option<Info>,
    state: Option<State>,
    inbox: net::Inbox<Call>,
    busy_info: bool,
    busy_state: bool,
    busy_command: bool,
    busy_job: Option<&'static str>,
    fails: u32,
    next_info_at: f64,
    last_state_at: f64,
    /// Live commands waiting to be sent, one per pin (newer ones replace older ones).
    pending: Vec<(u8, String)>,
    message: Option<(String, Color32)>,
    error_line: Option<usize>,
    text_mode: bool,
    text: String,
    logs: VecDeque<(u64, String)>,
    last_log: u64,
    last_up: u64,
    latest_fw: Option<String>,
    asked_manifest: bool,
    /// A firmware file picked to install, waiting for a yes.
    confirm_flash: Option<(String, Vec<u8>)>,
    confirm_latest: bool,
    files: crate::io::Inbox,
    asked_program: bool,
    now: f64,
    /// Until then, readings from the ESP32 don't move the controls (a command is on its way).
    quiet_until: f64,
}

impl EspPanel {
    pub fn new(saved: EspSaved) -> Self {
        let device = device_origin();
        Self {
            open: device.is_some(),
            saved,
            target: device.clone(),
            device,
            link: Link::Searching,
            info: None,
            state: None,
            inbox: Default::default(),
            busy_info: false,
            busy_state: false,
            busy_command: false,
            busy_job: None,
            fails: 0,
            next_info_at: 0.0,
            last_state_at: 0.0,
            pending: Vec::new(),
            message: None,
            error_line: None,
            text_mode: false,
            text: String::new(),
            logs: VecDeque::new(),
            last_log: 0,
            last_up: 0,
            latest_fw: None,
            asked_manifest: false,
            confirm_flash: None,
            confirm_latest: false,
            files: Default::default(),
            asked_program: false,
            now: 0.0,
            quiet_until: 0.0,
        }
    }

    fn online(&self) -> bool {
        self.link == Link::Online && self.info.is_some()
    }

    fn pins(&self) -> Pins {
        match &self.info {
            Some(i) if !i.out.is_empty() => Pins {
                out: i.out.clone(),
                input: i.inputs.clone(),
                analog: i.analog.clone(),
            },
            _ => Pins::esp32(),
        }
    }

    fn url(&self, path: &str) -> Option<String> {
        self.target
            .as_ref()
            .map(|b| format!("{}{}", b.trim_end_matches('/'), path))
    }

    fn say(&mut self, text: impl Into<String>, color: Color32) {
        self.message = Some((text.into(), color));
    }

    fn connect(&mut self, address: String) {
        self.target = Some(address);
        self.link = Link::Searching;
        self.info = None;
        self.state = None;
        self.fails = 0;
        self.next_info_at = 0.0;
        self.message = None;
    }

    fn lost(&mut self) {
        self.fails += 1;
        if self.fails >= 3 && self.link != Link::Lost {
            self.link = Link::Lost;
            self.info = None;
        }
        self.next_info_at = self.now + 2.0;
    }

    // ------------------------------------------------------------------
    // Talking to the ESP32

    fn send(&mut self, ctx: &egui::Context, req: Request, call: Call) {
        net::send(req, call, &self.inbox, ctx);
    }

    fn job(&mut self, ctx: &egui::Context, what: &'static str, req: Request, call: Call) {
        self.busy_job = Some(what);
        self.send(ctx, req, call);
    }

    /// Queues a live command for a pin (sent as soon as the one before is answered).
    fn command(&mut self, pin: u8, cmd: String) {
        self.quiet_until = self.now + 0.8;
        self.pending.retain(|(p, _)| *p != pin);
        self.pending.push((pin, cmd));
    }

    /// Runs every frame: reads answers, asks for news.
    pub fn tick(&mut self, ctx: &egui::Context) {
        self.now = ctx.input(|i| i.time);
        self.receive(ctx);
        self.take_files();
        if self.target.is_none() || !self.open {
            return;
        }
        if self.info.is_none() {
            if !self.busy_info && self.now >= self.next_info_at {
                if let Some(url) = self.url("/api/info") {
                    self.busy_info = true;
                    self.send(ctx, Request::get(url), Call::Info);
                }
            }
        } else if !self.busy_state && self.now - self.last_state_at >= POLL_SECONDS {
            let mut q = Vec::new();
            let ins: Vec<String> = self
                .saved
                .gadgets
                .iter()
                .filter(|g| g.kind == GadgetKind::Button)
                .map(|g| g.pin.to_string())
                .collect();
            let ans: Vec<String> = self
                .saved
                .gadgets
                .iter()
                .filter(|g| g.kind == GadgetKind::Sensor)
                .map(|g| g.pin.to_string())
                .collect();
            if !ins.is_empty() {
                q.push(format!("in={}", ins.join(",")));
            }
            if !ans.is_empty() {
                q.push(format!("analog={}", ans.join(",")));
            }
            let path = if q.is_empty() {
                "/api/state".to_owned()
            } else {
                format!("/api/state?{}", q.join("&"))
            };
            if let Some(url) = self.url(&path) {
                self.busy_state = true;
                self.last_state_at = self.now;
                self.send(ctx, Request::get(url), Call::State);
            }
        }
        if self.online() && !self.busy_command && !self.pending.is_empty() {
            let body: Vec<String> = self.pending.drain(..).map(|(_, c)| c).collect();
            if let Some(url) = self.url("/api/cmd") {
                self.busy_command = true;
                self.send(ctx, Request::post(url, body.join("\n")), Call::Command);
            }
        }
        // The web build checks for newer firmware next to the app.
        if cfg!(target_arch = "wasm32") && self.online() && !self.asked_manifest {
            self.asked_manifest = true;
            let mut req = Request::get("esp32/manifest.json");
            req.device = false;
            self.send(ctx, req, Call::Manifest);
        }
        // Opened from the ESP32 with no steps here yet: show the program it has.
        if self.device.is_some() && self.online() && !self.asked_program {
            self.asked_program = true;
            if self.saved.program.is_empty() && self.busy_job.is_none() {
                if let Some(url) = self.url("/api/program") {
                    self.job(
                        ctx,
                        "Loading the program…",
                        Request::get(url),
                        Call::Download,
                    );
                }
            }
        }
        ctx.request_repaint_after(std::time::Duration::from_millis(
            (POLL_SECONDS * 1000.0) as u64,
        ));
    }

    fn take_state(&mut self, s: State) {
        if s.up < self.last_up {
            self.last_log = 0; // the ESP32 restarted
        }
        self.last_up = s.up;
        for (seq, text) in &s.logs {
            if *seq > self.last_log {
                self.logs.push_back((*seq, text.clone()));
                self.last_log = *seq;
            }
        }
        while self.logs.len() > 40 {
            self.logs.pop_front();
        }
        self.state = Some(s);
    }

    fn receive(&mut self, ctx: &egui::Context) {
        let replies: Vec<(Call, Result<net::Response, String>)> =
            std::mem::take(&mut *self.inbox.lock().unwrap());
        for (call, result) in replies {
            let reply = result.as_ref().ok();
            let ok = reply.is_some_and(|r| r.ok());
            let error_text = |r: &Result<net::Response, String>| match r {
                Ok(r) => serde_json::from_slice::<ErrorReply>(&r.body)
                    .map(|e| e.err)
                    .unwrap_or_else(|_| format!("The ESP32 answered with error {}", r.status)),
                Err(e) => format!("The ESP32 did not answer ({e})"),
            };
            match call {
                Call::Info => {
                    self.busy_info = false;
                    match reply
                        .filter(|r| r.ok())
                        .and_then(|r| serde_json::from_slice::<Info>(&r.body).ok())
                    {
                        Some(info) => {
                            self.info = Some(info);
                            self.link = Link::Online;
                            self.fails = 0;
                        }
                        None => self.lost(),
                    }
                }
                Call::State => {
                    self.busy_state = false;
                    match reply
                        .filter(|r| r.ok())
                        .and_then(|r| serde_json::from_slice::<State>(&r.body).ok())
                    {
                        Some(s) => {
                            self.fails = 0;
                            self.take_state(s);
                        }
                        None => self.lost(),
                    }
                }
                Call::Command => {
                    self.busy_command = false;
                    if ok {
                        if let Some(s) =
                            reply.and_then(|r| serde_json::from_slice::<State>(&r.body).ok())
                        {
                            self.take_state(s);
                        }
                    } else {
                        let e = error_text(&result);
                        self.say(e, BAD);
                    }
                }
                Call::Upload { run } => {
                    self.busy_job = None;
                    if ok {
                        self.error_line = None;
                        self.say(
                            if run {
                                "The program runs on the ESP32. It also runs after a restart, without the app."
                            } else {
                                "The program is saved on the ESP32."
                            },
                            GOOD,
                        );
                        self.last_state_at = 0.0;
                    } else {
                        if let Some(Ok(r)) = Some(&result) {
                            if let Ok(e) = serde_json::from_slice::<ErrorReply>(&r.body) {
                                self.error_line = (e.line > 0).then_some(e.line);
                            }
                        }
                        let e = error_text(&result);
                        self.say(e, BAD);
                    }
                }
                Call::Download => {
                    self.busy_job = None;
                    match reply.filter(|r| r.ok()).map(|r| r.text()) {
                        Some(text) if text.trim().is_empty() => {
                            self.say("There is no program on the ESP32 yet.", OTHER_COLOR);
                        }
                        Some(text) => match esp::parse(&text) {
                            Ok(steps) => {
                                self.saved.program = steps;
                                self.text_mode = false;
                                self.error_line = None;
                                self.say("Loaded the program from the ESP32.", GOOD);
                            }
                            Err(e) => {
                                self.text = text;
                                self.text_mode = true;
                                self.say(format!("Loaded as text: {e}"), WARN);
                            }
                        },
                        None => {
                            let e = error_text(&result);
                            self.say(e, BAD);
                        }
                    }
                }
                Call::Run | Call::Reset => {
                    self.busy_job = None;
                    if ok {
                        if let Some(s) =
                            reply.and_then(|r| serde_json::from_slice::<State>(&r.body).ok())
                        {
                            self.take_state(s);
                        }
                        self.message = None;
                    } else {
                        let e = error_text(&result);
                        self.say(e, BAD);
                    }
                }
                Call::Restart => {
                    self.busy_job = None;
                    self.say("The ESP32 restarts…", OTHER_COLOR);
                    self.info = None;
                    self.link = Link::Searching;
                    self.next_info_at = self.now + 3.0;
                }
                Call::Manifest => {
                    if let Some(m) = reply
                        .filter(|r| r.ok())
                        .and_then(|r| serde_json::from_slice::<Manifest>(&r.body).ok())
                    {
                        self.latest_fw = Some(m.version);
                    }
                }
                Call::FirmwareDownload => match reply.filter(|r| r.ok() && r.body.len() > 4096) {
                    Some(r) => {
                        let bin = r.body.clone();
                        self.flash(ctx, bin);
                    }
                    None => {
                        self.busy_job = None;
                        self.say("Could not download the firmware. Is the iPad online?", BAD);
                    }
                },
                Call::Flash => {
                    self.busy_job = None;
                    if ok {
                        self.say(
                            "Firmware installed. The ESP32 restarts and comes back in a few seconds.",
                            GOOD,
                        );
                        self.info = None;
                        self.link = Link::Searching;
                        self.next_info_at = self.now + 5.0;
                        self.asked_manifest = false;
                    } else {
                        let e = error_text(&result);
                        self.say(e, BAD);
                    }
                }
            }
        }
    }

    fn take_files(&mut self) {
        let files: Vec<(String, Vec<u8>)> = std::mem::take(&mut *self.files.borrow_mut());
        for (name, bytes) in files {
            if bytes.first() == Some(&0xE9) {
                self.confirm_flash = Some((name, bytes));
            } else {
                self.say(
                    format!("{name} is not ESP32 firmware (a .bin file from the Arduino IDE's \"Export compiled binary\")."),
                    BAD,
                );
            }
        }
    }

    fn flash(&mut self, ctx: &egui::Context, bin: Vec<u8>) {
        let Some(url) = self.url("/api/update") else {
            return;
        };
        let mut req = Request::post(url, bin);
        req.content_type = Some("application/octet-stream");
        req.timeout_ms = 180_000;
        self.job(
            ctx,
            "Installing the firmware… don't unplug the ESP32",
            req,
            Call::Flash,
        );
    }

    fn upload(&mut self, ctx: &egui::Context, run: bool) {
        let text = if self.text_mode {
            match esp::parse(&self.text) {
                Ok(_) => self.text.clone(),
                Err(e) => {
                    self.error_line = Some(e.line);
                    self.say(e.to_string(), BAD);
                    return;
                }
            }
        } else {
            esp::to_text(&self.saved.program)
        };
        if let Some(max) = self.info.as_ref().map(|i| i.max_program).filter(|m| *m > 0) {
            if text.len() > max {
                self.say("The program is too long for the ESP32.", BAD);
                return;
            }
        }
        let Some(url) = self.url(&format!("/api/program?run={}", run as u8)) else {
            return;
        };
        self.error_line = None;
        self.job(
            ctx,
            "Sending the program…",
            Request::post(url, text),
            Call::Upload { run },
        );
    }

    fn post_simple(
        &mut self,
        ctx: &egui::Context,
        path: &str,
        body: &str,
        what: &'static str,
        call: Call,
    ) {
        if let Some(url) = self.url(path) {
            self.job(ctx, what, Request::post(url, body.to_owned()), call);
        }
    }

    // ------------------------------------------------------------------
    // The window

    pub fn window(&mut self, ctx: &egui::Context) {
        if !self.open {
            return;
        }
        let mut open = self.open;
        let max_h = (ctx.content_rect().height() - 120.0).max(300.0);
        egui::Window::new("ESP32")
            .id(egui::Id::unique("esp32_window"))
            .open(&mut open)
            .default_pos(egui::pos2(160.0, 100.0))
            .default_width(560.0)
            .default_height(max_h.min(640.0))
            .max_height(max_h)
            .min_width(360.0)
            .resizable(true)
            .show(ctx, |ui| self.contents(ui));
        self.open = open;
    }

    fn contents(&mut self, ui: &mut Ui) {
        let ctx = ui.ctx().clone();
        self.status_row(ui);
        if self.target.is_none() || (self.device.is_none() && self.link == Link::Lost) {
            ui.add_space(4.0);
            self.connect_card(ui);
        }
        ui.add_space(6.0);
        let tabs = [Tab::Control, Tab::Program, Tab::Firmware];
        let current = tabs.iter().position(|t| *t == self.saved.tab).unwrap_or(0);
        if let Some(k) = glass::segmented(
            ui,
            egui::Id::unique("esp32_tabs"),
            &[
                (Icon::Lamp, "Control"),
                (Icon::Steps, "Program"),
                (Icon::Chip, "Firmware"),
            ],
            current,
        ) {
            self.saved.tab = tabs[k];
        }
        ui.add_space(6.0);
        if let Some((text, color)) = self.message.clone() {
            ui.horizontal_wrapped(|ui| {
                ui.label(RichText::new(text).color(color));
                if ui.small_button("✕").clicked() {
                    self.message = None;
                }
            });
            ui.add_space(4.0);
        }
        if let Some(job) = self.busy_job {
            ui.horizontal(|ui| {
                ui.spinner();
                ui.label(job);
            });
            ui.add_space(4.0);
        }
        egui::ScrollArea::vertical()
            .auto_shrink([false, false])
            .show(ui, |ui| match self.saved.tab {
                Tab::Control => self.control_tab(ui, &ctx),
                Tab::Program => self.program_tab(ui, &ctx),
                Tab::Firmware => self.firmware_tab(ui, &ctx),
            });
    }

    fn status_row(&mut self, ui: &mut Ui) {
        let (color, text) = match (&self.target, self.link, &self.info) {
            (None, ..) => (OTHER_COLOR, "Not connected".to_owned()),
            (Some(_), Link::Online, Some(i)) => {
                let at = if i.ip.is_empty() {
                    String::new()
                } else {
                    format!(" ({})", i.ip)
                };
                (GOOD, format!("Connected to {}{at}", i.name))
            }
            (Some(t), Link::Lost, _) => (BAD, format!("{t} does not answer")),
            (Some(t), ..) => (WARN, format!("Looking for {t}…")),
        };
        ui.horizontal(|ui| {
            let (r, _) = ui.allocate_exact_size(Vec2::splat(14.0), egui::Sense::hover());
            let pulse = if self.link == Link::Searching && self.target.is_some() {
                0.6 + 0.4 * (self.now * 4.0).sin() as f32
            } else {
                1.0
            };
            ui.painter()
                .circle_filled(r.center(), 5.5, color.gamma_multiply(pulse));
            ui.painter().circle_stroke(
                r.center(),
                7.0,
                Stroke::new(1.0, color.gamma_multiply(0.35)),
            );
            ui.label(RichText::new(text).strong());
            if let Some(s) = &self.state {
                if s.run {
                    ui.label(RichText::new("▶ program running").color(ACCENT));
                }
            }
            if self.device.is_none()
                && self.target.is_some()
                && !cfg!(target_arch = "wasm32")
                && ui.small_button("Disconnect").clicked()
            {
                self.target = None;
                self.info = None;
                self.state = None;
            }
        });
    }

    fn connect_card(&mut self, ui: &mut Ui) {
        card(ui, OTHER_COLOR, false, |ui| {
            ui.label(RichText::new("Connect an ESP32").strong().size(17.0));
            ui.add_space(2.0);
            let steps = [
                "Put the Polyforge firmware on the ESP32 once, from a computer with Chrome or Edge and a USB cable:",
                "On this device, join the Wi-Fi \"Polyforge-…\" that the ESP32 opens. A page appears: choose your own Wi-Fi there.",
                if cfg!(target_arch = "wasm32") {
                    "Back on your Wi-Fi, open the ESP32's address below. Polyforge opens again from there, connected (Safari lets only the ESP32's own page talk to it)."
                } else {
                    "Back on your Wi-Fi, type the ESP32's address below and connect."
                },
            ];
            for (i, s) in steps.iter().enumerate() {
                ui.horizontal_wrapped(|ui| {
                    ui.label(RichText::new(format!("{}.", i + 1)).color(ACCENT).strong());
                    ui.label(*s);
                    if i == 0 {
                        ui.add(
                            egui::Hyperlink::from_label_and_url(
                                "Open the installer",
                                format!("{APP_URL}esp32/"),
                            )
                            .open_in_new_tab(true),
                        );
                    }
                });
            }
            ui.add_space(4.0);
            ui.horizontal(|ui| {
                ui.label("Address");
                if self.saved.address.is_empty() {
                    self.saved.address = "polyforge.local".into();
                }
                let edit = ui.add(
                    egui::TextEdit::singleline(&mut self.saved.address)
                        .desired_width(200.0)
                        .hint_text("polyforge.local"),
                );
                let enter = edit.lost_focus() && ui.input(|i| i.key_pressed(egui::Key::Enter));
                let label = if cfg!(target_arch = "wasm32") {
                    "Open"
                } else {
                    "Connect"
                };
                if glass::chip(ui, Some(Icon::Wifi), label, false).clicked() || enter {
                    let address = normalize_address(&self.saved.address);
                    if cfg!(target_arch = "wasm32") {
                        ui.ctx()
                            .open_url(egui::OpenUrl::new_tab(format!("{address}/")));
                    } else {
                        self.connect(address);
                    }
                }
            });
            ui.label(
                RichText::new(
                    "Tip: hold the ESP32's BOOT button for 3 seconds to set up its Wi-Fi again.",
                )
                .small()
                .weak(),
            );
        });
    }

    // ------------------------------------------------------------------
    // Control

    fn device_pin(&self, pin: u8) -> Option<(&str, i32)> {
        self.state
            .as_ref()?
            .pins
            .iter()
            .find(|(p, _, _)| *p == pin)
            .map(|(_, m, v)| (m.as_str(), *v))
    }

    fn control_tab(&mut self, ui: &mut Ui, ctx: &egui::Context) {
        let pins = self.pins();
        if self.saved.gadgets.is_empty() {
            ui.label(
                RichText::new(
                    "Add the parts wired to your ESP32. Then switch, dim and move them from here.",
                )
                .weak(),
            );
            ui.add_space(4.0);
        }
        let online = self.online();
        let follow = self.now > self.quiet_until
            && !self.busy_command
            && self.pending.is_empty()
            && !ui.ctx().egui_is_using_pointer();
        let mut remove = None;
        let mut commands: Vec<(u8, String)> = Vec::new();
        for i in 0..self.saved.gadgets.len() {
            let device = {
                let g = &self.saved.gadgets[i];
                self.device_pin(g.pin).map(|(m, v)| (m.to_owned(), v))
            };
            // A pin the ESP32 does not list is unused, so off.
            let sync = if follow && self.state.is_some() {
                Some(device.clone().unwrap_or(("none".to_owned(), 0)))
            } else {
                None
            };
            let g = &mut self.saved.gadgets[i];
            ui.push_id(("gadget", i), |ui| {
                card(ui, gadget_color(g.kind), false, |ui| {
                    ui.horizontal_wrapped(|ui| {
                        let (r, _) =
                            ui.allocate_exact_size(Vec2::splat(26.0), egui::Sense::hover());
                        glass::paint_icon(
                            ui.painter(),
                            g.kind.icon(),
                            r,
                            Color32::from_gray(235),
                            glass::Anim::default(),
                        );
                        ui.add(
                            egui::TextEdit::singleline(&mut g.name)
                                .desired_width(96.0)
                                .char_limit(24),
                        );
                        let old_pin = g.pin;
                        pin_combo(ui, "pin", &mut g.pin, pins.list(g.kind.pin_use()));
                        if g.pin != old_pin && g.kind.pin_use() == PinUse::Out {
                            // Leave the old pin off.
                            commands.push((old_pin, format!("off {old_pin}")));
                        }
                        gadget_control(
                            ui,
                            g,
                            device.as_ref(),
                            sync.as_ref(),
                            online,
                            &mut commands,
                        );
                        if ui
                            .small_button("✕")
                            .on_hover_text("Remove this part")
                            .clicked()
                        {
                            remove = Some(i);
                        }
                    });
                });
            });
        }
        if let Some(i) = remove {
            self.saved.gadgets.remove(i);
        }
        for (pin, c) in commands {
            self.command(pin, c);
        }
        ui.add_space(4.0);
        ui.horizontal_wrapped(|ui| {
            ui.menu_button(RichText::new("＋ Add a part").strong(), |ui| {
                for kind in GadgetKind::ALL {
                    let r = ui.add(egui::Button::new(kind.name()).min_size(Vec2::new(220.0, 30.0)));
                    if r.on_hover_text(kind.hint()).clicked() {
                        let used: Vec<u8> = self.saved.gadgets.iter().map(|g| g.pin).collect();
                        let pin = pins.free(kind.pin_use(), kind.usual_pin(), &used);
                        let n = self.saved.gadgets.iter().filter(|g| g.kind == kind).count();
                        let base = match kind {
                            GadgetKind::Switch => "Light",
                            GadgetKind::Dimmer => "Dimmer",
                            GadgetKind::Servo => "Servo",
                            GadgetKind::Buzzer => "Buzzer",
                            GadgetKind::Button => "Button",
                            GadgetKind::Sensor => "Sensor",
                        };
                        self.saved.gadgets.push(Gadget {
                            kind,
                            pin,
                            name: if n == 0 {
                                base.to_owned()
                            } else {
                                format!("{base} {}", n + 1)
                            },
                            value: if kind == GadgetKind::Servo { 90 } else { 0 },
                            hz: 880,
                        });
                        ui.close();
                    }
                }
            });
            if online
                && ui
                    .button("Everything off")
                    .on_hover_text("Stops the program and turns every pin off")
                    .clicked()
            {
                self.pending.clear();
                self.post_simple(
                    ctx,
                    "/api/reset",
                    "",
                    "Turning everything off…",
                    Call::Reset,
                );
            }
        });
        if self.state.as_ref().is_some_and(|s| s.run) {
            ui.add_space(6.0);
            ui.horizontal_wrapped(|ui| {
                ui.label(
                    RichText::new("A program is running and may change these pins too.").weak(),
                );
                if ui.small_button("Stop it").clicked() {
                    self.post_simple(ctx, "/api/run", "0", "Stopping…", Call::Run);
                }
            });
        }
    }

    // ------------------------------------------------------------------
    // Program

    fn program_tab(&mut self, ui: &mut Ui, ctx: &egui::Context) {
        let online = self.online();
        let running = self.state.as_ref().is_some_and(|s| s.run);
        ui.horizontal_wrapped(|ui| {
            ui.spacing_mut().item_spacing = Vec2::new(6.0, 6.0);
            if glass::chip_enabled(
                ui,
                Some(Icon::Play),
                "Run",
                running,
                online && self.busy_job.is_none(),
            )
            .on_hover_text("Send the program to the ESP32 and start it")
            .clicked()
            {
                self.upload(ctx, true);
            }
            if glass::chip_enabled(ui, Some(Icon::Stop), "Stop", false, online && running).clicked()
            {
                self.post_simple(ctx, "/api/run", "0", "Stopping…", Call::Run);
            }
            if glass::chip_enabled(
                ui,
                Some(Icon::Download),
                "Load",
                false,
                online && self.busy_job.is_none(),
            )
            .on_hover_text("Show the program that is on the ESP32")
            .clicked()
            {
                if let Some(url) = self.url("/api/program") {
                    self.job(
                        ctx,
                        "Loading the program…",
                        Request::get(url),
                        Call::Download,
                    );
                }
            }
            ui.menu_button("Examples", |ui| {
                for (name, text) in esp::EXAMPLES {
                    let r = ui.add(egui::Button::new(*name).min_size(Vec2::new(200.0, 28.0)));
                    if r.on_hover_text(esp::example_note(text)).clicked() {
                        if let Ok(steps) = esp::parse(text) {
                            self.saved.program = steps;
                            self.text_mode = false;
                            self.error_line = None;
                            self.say(esp::example_note(text), OTHER_COLOR);
                        }
                        ui.close();
                    }
                }
            });
            let label = if self.text_mode { "Steps" } else { "Text" };
            if ui
                .button(label)
                .on_hover_text("Switch between steps and the program as text")
                .clicked()
            {
                if self.text_mode {
                    match esp::parse(&self.text) {
                        Ok(steps) => {
                            self.saved.program = steps;
                            self.text_mode = false;
                            self.error_line = None;
                        }
                        Err(e) => {
                            self.error_line = Some(e.line);
                            self.say(e.to_string(), BAD);
                        }
                    }
                } else {
                    self.text = esp::to_text(&self.saved.program);
                    self.text_mode = true;
                }
            }
            if !self.saved.program.is_empty() && !self.text_mode && ui.button("Clear").clicked() {
                self.saved.program.clear();
                self.error_line = None;
            }
        });
        ui.add_space(6.0);
        if self.text_mode {
            ui.label(
                RichText::new("One step per line. Blocks (repeat, forever, if) end with \"end\".")
                    .small()
                    .weak(),
            );
            let mut layouter = |ui: &Ui, text: &dyn egui::TextBuffer, wrap: f32| {
                let mut job = egui::text::LayoutJob::simple(
                    text.as_str().to_owned(),
                    egui::FontId::monospace(14.0),
                    Color32::from_gray(225),
                    wrap,
                );
                job.wrap.max_width = wrap;
                ui.fonts_mut(|f| f.layout_job(job))
            };
            ui.add(
                egui::TextEdit::multiline(&mut self.text)
                    .code_editor()
                    .desired_rows(14)
                    .desired_width(f32::INFINITY)
                    .layouter(&mut layouter),
            );
        } else {
            let run_line = self
                .state
                .as_ref()
                .filter(|s| s.run && s.line > 0)
                .map(|s| s.line);
            let pins = self.pins();
            let mut ed = Editor {
                pins: &pins,
                run_line,
                error_line: self.error_line,
                line: 1,
            };
            if self.saved.program.is_empty() {
                ui.label(
                    RichText::new(
                        "Build a program from steps, or start from an example. It runs on the ESP32 on its own: from the top, again and again.",
                    )
                    .weak(),
                );
                ui.add_space(4.0);
            }
            steps_ui(ui, &mut self.saved.program, &mut ed, 0);
        }
        if !self.logs.is_empty() {
            ui.add_space(10.0);
            ui.horizontal(|ui| {
                ui.label(RichText::new("Messages").strong());
                if ui.small_button("Clear").clicked() {
                    self.logs.clear();
                }
            });
            for (_, text) in self.logs.iter().rev().take(8) {
                ui.label(
                    RichText::new(text)
                        .monospace()
                        .color(Color32::from_gray(215)),
                );
            }
        }
    }

    // ------------------------------------------------------------------
    // Firmware

    fn firmware_tab(&mut self, ui: &mut Ui, ctx: &egui::Context) {
        let Some(info) = self.info.clone() else {
            ui.label(
                RichText::new("Connect an ESP32 to see its details and update its firmware.")
                    .weak(),
            );
            ui.add_space(6.0);
            ui.add(
                egui::Hyperlink::from_label_and_url(
                    "Install the firmware from a computer",
                    format!("{APP_URL}esp32/"),
                )
                .open_in_new_tab(true),
            );
            return;
        };
        egui::Grid::new("esp32_info")
            .num_columns(2)
            .spacing([18.0, 6.0])
            .show(ui, |ui| {
                let mut row = |k: &str, v: String| {
                    ui.label(RichText::new(k).weak());
                    ui.label(v);
                    ui.end_row();
                };
                row("Board", info.chip.clone());
                row("Firmware", info.fw.clone());
                row("Name", format!("{}.local", info.name));
                if !info.ip.is_empty() {
                    row("Address", info.ip.clone());
                }
                if !info.ssid.is_empty() {
                    let bars = match info.rssi {
                        r if r >= -55 => "strong",
                        r if r >= -70 => "good",
                        r if r >= -80 => "weak",
                        _ => "very weak",
                    };
                    row("Wi-Fi", format!("{} ({bars})", info.ssid));
                }
                row("Free memory", format!("{} KB", info.heap / 1024));
                if let Some(s) = &self.state {
                    let mins = s.up / 60_000;
                    row(
                        "Running for",
                        if mins < 60 {
                            format!("{mins} min")
                        } else {
                            format!("{} h {} min", mins / 60, mins % 60)
                        },
                    );
                }
            });
        ui.add_space(10.0);
        let busy = self.busy_job.is_some();
        if let Some(latest) = self.latest_fw.clone() {
            let newer = version_parts(&latest) > version_parts(&info.fw);
            if self.confirm_latest {
                card(ui, OUTPUT_COLOR, false, |ui| {
                    ui.label(format!(
                        "Install firmware {latest}? It takes about half a minute. Keep the ESP32 plugged in."
                    ));
                    ui.horizontal(|ui| {
                        if ui.button("Install").clicked() {
                            self.confirm_latest = false;
                            let mut req = Request::get(firmware_file(&info.chip));
                            req.device = false;
                            req.timeout_ms = 120_000;
                            self.job(
                                ctx,
                                "Downloading the firmware…",
                                req,
                                Call::FirmwareDownload,
                            );
                        }
                        if ui.button("Cancel").clicked() {
                            self.confirm_latest = false;
                        }
                    });
                });
            } else if newer {
                ui.label(RichText::new(format!("Firmware {latest} is available.")).color(ACCENT));
                if glass::chip_enabled(
                    ui,
                    Some(Icon::Upload),
                    &format!("Install {latest}"),
                    false,
                    !busy,
                )
                .clicked()
                {
                    self.confirm_latest = true;
                }
            } else {
                ui.horizontal_wrapped(|ui| {
                    ui.label(RichText::new("The firmware is up to date.").color(GOOD));
                    if ui
                        .add_enabled(!busy, egui::Button::new("Install again"))
                        .clicked()
                    {
                        self.confirm_latest = true;
                    }
                });
            }
            ui.add_space(6.0);
        }
        if let Some((name, bytes)) = self.confirm_flash.clone() {
            card(ui, OUTPUT_COLOR, false, |ui| {
                ui.label(format!(
                    "Install {name} ({} KB)? It replaces the Polyforge firmware, so the app can only reach the ESP32 again if your firmware includes Polyforge.",
                    bytes.len() / 1024
                ));
                ui.horizontal(|ui| {
                    if ui.button("Install").clicked() {
                        self.confirm_flash = None;
                        self.flash(ctx, bytes);
                    }
                    if ui.button("Cancel").clicked() {
                        self.confirm_flash = None;
                    }
                });
            });
            ui.add_space(6.0);
        }
        ui.horizontal_wrapped(|ui| {
            ui.spacing_mut().item_spacing = Vec2::new(6.0, 6.0);
            if glass::chip_enabled(ui, Some(Icon::Upload), "Install a .bin file…", false, !busy)
                .on_hover_text("Your own firmware, built with the Arduino IDE (Sketch > Export compiled binary)")
                .clicked()
            {
                crate::io::open_file(&self.files, &["bin"], ctx);
            }
            if glass::chip(ui, Some(Icon::Wifi), "Wi-Fi settings", false).clicked() {
                if let Some(url) = self.url("/setup") {
                    ctx.open_url(egui::OpenUrl::new_tab(url));
                }
            }
            if glass::chip_enabled(ui, None, "Restart", false, !busy).clicked() {
                self.post_simple(ctx, "/api/restart", "", "Restarting…", Call::Restart);
            }
        });
        ui.add_space(8.0);
        ui.label(
            RichText::new(
                "Pins you can use: outputs ".to_owned()
                    + &pin_text(&info.out)
                    + "; sensors "
                    + &pin_text(&info.analog)
                    + ".",
            )
            .weak(),
        );
    }
}

fn pin_text(pins: &[u8]) -> String {
    pins.iter()
        .map(|p| p.to_string())
        .collect::<Vec<_>>()
        .join(", ")
}

fn gadget_color(kind: GadgetKind) -> Color32 {
    match kind {
        GadgetKind::Button | GadgetKind::Sensor => SENSOR_COLOR,
        _ => OUTPUT_COLOR,
    }
}

/// A rounded card with a colored edge on the left.
fn card<R>(ui: &mut Ui, color: Color32, highlight: bool, add: impl FnOnce(&mut Ui) -> R) -> R {
    let stroke = if highlight {
        Stroke::new(2.0, color)
    } else {
        Stroke::new(1.0, Color32::from_white_alpha(24))
    };
    let fill = if highlight {
        color.gamma_multiply(0.16)
    } else {
        Color32::from_white_alpha(7)
    };
    let inner = egui::Frame::new()
        .fill(fill)
        .stroke(stroke)
        .corner_radius(10)
        .inner_margin(egui::Margin {
            left: 14,
            right: 8,
            top: 6,
            bottom: 6,
        })
        .show(ui, |ui| {
            ui.set_width(ui.available_width());
            add(ui)
        });
    let r = inner.response.rect;
    ui.painter().rect_filled(
        egui::Rect::from_min_max(r.min, egui::pos2(r.min.x + 4.0, r.max.y)),
        CornerRadius {
            nw: 10,
            sw: 10,
            ne: 0,
            se: 0,
        },
        color,
    );
    inner.inner
}

fn pin_combo(ui: &mut Ui, salt: &str, pin: &mut u8, choices: &[u8]) -> bool {
    let known = choices.is_empty() || choices.contains(pin);
    let text = RichText::new(format!("GPIO {pin}")).color(if known {
        Color32::from_gray(235)
    } else {
        BAD
    });
    let before = *pin;
    let r = egui::ComboBox::from_id_salt(salt)
        .selected_text(text)
        .width(82.0)
        .height(320.0)
        .show_ui(ui, |ui| {
            for &p in choices {
                ui.selectable_value(pin, p, format!("GPIO {p}"));
            }
        });
    if !known {
        r.response
            .on_hover_text("This board can't use this pin for this. Choose another.");
    }
    *pin != before
}

fn seconds(ui: &mut Ui, ms: &mut u32) {
    let mut s = *ms as f64 / 1000.0;
    if ui
        .add(
            egui::DragValue::new(&mut s)
                .range(0.0..=(esp::MAX_WAIT_MS as f64 / 1000.0))
                .speed(0.02)
                .max_decimals(2)
                .suffix(" s"),
        )
        .changed()
    {
        *ms = (s * 1000.0).round() as u32;
    }
}

/// `device` is what the ESP32 reports for the pin; `sync` is the same when the control may
/// follow it (not right after a change made here).
fn gadget_control(
    ui: &mut Ui,
    g: &mut Gadget,
    device: Option<&(String, i32)>,
    sync: Option<&(String, i32)>,
    online: bool,
    commands: &mut Vec<(u8, String)>,
) {
    let pin = g.pin;
    match g.kind {
        GadgetKind::Switch => {
            // Show what the pin really is, also when a program switches it.
            if let Some((m, v)) = sync {
                if m == "out" || m == "pwm" {
                    g.value = (*v != 0) as i32;
                } else if m == "none" {
                    g.value = 0;
                }
            }
            let on = g.value != 0;
            if glass::chip_enabled(
                ui,
                Some(Icon::Lamp),
                if on { "On" } else { "Off" },
                on,
                online,
            )
            .clicked()
            {
                g.value = !on as i32;
                commands.push((pin, format!("{} {pin}", if on { "off" } else { "on" })));
            }
        }
        GadgetKind::Dimmer => {
            if let Some((m, v)) = sync {
                if m == "pwm" {
                    g.value = *v;
                } else if m == "none" || m == "out" {
                    g.value = if *v != 0 { 100 } else { 0 };
                }
            }
            let r = ui.add_enabled(
                online,
                egui::Slider::new(&mut g.value, 0..=100).suffix(" %"),
            );
            if r.changed() {
                commands.push((pin, format!("pwm {pin} {}", g.value)));
            }
        }
        GadgetKind::Servo => {
            if let Some((m, v)) = sync {
                if m == "servo" {
                    g.value = *v;
                }
            }
            let r = ui.add_enabled(online, egui::Slider::new(&mut g.value, 0..=180).suffix("°"));
            if r.changed() {
                commands.push((pin, format!("servo {pin} {}", g.value)));
            }
        }
        GadgetKind::Buzzer => {
            let mut hz = g.hz as u32;
            ui.add(
                egui::DragValue::new(&mut hz)
                    .range(50..=8000)
                    .speed(5)
                    .suffix(" Hz"),
            );
            g.hz = hz as u16;
            if glass::chip_enabled(ui, Some(Icon::Bell), "Beep", false, online).clicked() {
                commands.push((pin, format!("tone {pin} {} 250", g.hz)));
            }
            let playing = device.is_some_and(|(m, v)| m == "tone" && *v > 0);
            if glass::chip_enabled(
                ui,
                None,
                if playing { "Stop" } else { "Hold" },
                playing,
                online,
            )
            .on_hover_text("Play until stopped")
            .clicked()
            {
                let hz = if playing { 0 } else { g.hz };
                commands.push((pin, format!("tone {pin} {hz}")));
            }
        }
        GadgetKind::Button => {
            let state = device.filter(|(m, _)| m == "in").map(|(_, v)| *v);
            let pressed = state == Some(0);
            let (r, _) = ui.allocate_exact_size(Vec2::splat(22.0), egui::Sense::hover());
            let color = match state {
                None => Color32::from_gray(90),
                Some(_) if pressed => GOOD,
                Some(_) => Color32::from_gray(150),
            };
            if pressed {
                ui.painter()
                    .circle_filled(r.center(), 10.0, GOOD.gamma_multiply(0.25));
            }
            ui.painter().circle_filled(r.center(), 6.5, color);
            ui.label(match state {
                None => "–",
                Some(_) if pressed => "pressed",
                Some(_) => "not pressed",
            });
        }
        GadgetKind::Sensor => {
            let value = device.filter(|(m, _)| m == "analog").map(|(_, v)| *v);
            let f = value.unwrap_or(0) as f32 / 4095.0;
            ui.add(
                egui::ProgressBar::new(f)
                    .desired_width(150.0)
                    .fill(SENSOR_COLOR.gamma_multiply(0.8))
                    .text(match value {
                        Some(v) => format!("{v}  ({:.0} %)", f * 100.0),
                        None => "–".to_owned(),
                    }),
            );
        }
    }
}

// ----------------------------------------------------------------------
// The step editor

struct Editor<'a> {
    pins: &'a Pins,
    run_line: Option<usize>,
    error_line: Option<usize>,
    /// The program line of the step drawn next (as the ESP32 counts them).
    line: usize,
}

fn step_color(s: &Step) -> Color32 {
    match s {
        Step::On(_)
        | Step::Off(_)
        | Step::Toggle(_)
        | Step::Pwm { .. }
        | Step::Servo { .. }
        | Step::Tone { .. } => OUTPUT_COLOR,
        Step::Wait(_) | Step::WaitUntil(_) => TIME_COLOR,
        Step::Repeat(..) | Step::Forever(_) | Step::If { .. } => BLOCK_COLOR,
        Step::Map { .. } => SENSOR_COLOR,
        Step::Log(_) | Step::Stop => OTHER_COLOR,
    }
}

fn steps_ui(ui: &mut Ui, steps: &mut Vec<Step>, ed: &mut Editor, depth: usize) {
    let mut action = None;
    let len = steps.len();
    for (i, step) in steps.iter_mut().enumerate() {
        ui.push_id(i, |ui| {
            if let Some(a) = step_card(ui, step, ed, depth, i, len) {
                action = Some((i, a));
            }
        });
    }
    if let Some((i, a)) = action {
        match a {
            StepAction::Up if i > 0 => steps.swap(i, i - 1),
            StepAction::Down if i + 1 < steps.len() => steps.swap(i, i + 1),
            StepAction::Duplicate => {
                let s = steps[i].clone();
                steps.insert(i + 1, s);
            }
            StepAction::Delete => {
                steps.remove(i);
            }
            _ => {}
        }
    }
    add_step_menu(ui, steps, ed.pins, depth);
}

fn step_card(
    ui: &mut Ui,
    step: &mut Step,
    ed: &mut Editor,
    depth: usize,
    index: usize,
    len: usize,
) -> Option<StepAction> {
    let line = ed.line;
    let end_line = line + step.lines() - 1;
    ed.line += 1;
    let running = ed.run_line == Some(line);
    let wrong = ed
        .error_line
        .is_some_and(|l| l == line || (step.lines() > 1 && l == end_line));
    let color = step_color(step);
    let highlight_color = if wrong { BAD } else { ACCENT };
    let mut action = None;
    let pins = ed.pins;
    card(
        ui,
        if wrong || running {
            highlight_color
        } else {
            color
        },
        running || wrong,
        |ui| {
            ui.horizontal_wrapped(|ui| {
                ui.spacing_mut().item_spacing = Vec2::new(6.0, 6.0);
                ui.menu_button(
                    RichText::new("•••").color(Color32::from_gray(170)),
                    |ui| {
                        if ui
                            .add_enabled(index > 0, egui::Button::new("Move up"))
                            .clicked()
                        {
                            action = Some(StepAction::Up);
                            ui.close();
                        }
                        if ui
                            .add_enabled(index + 1 < len, egui::Button::new("Move down"))
                            .clicked()
                        {
                            action = Some(StepAction::Down);
                            ui.close();
                        }
                        if ui.button("Duplicate").clicked() {
                            action = Some(StepAction::Duplicate);
                            ui.close();
                        }
                        if let Step::If { otherwise, .. } = step {
                            let label = if otherwise.is_some() {
                                "Remove \"otherwise\""
                            } else {
                                "Add \"otherwise\""
                            };
                            if ui.button(label).clicked() {
                                *otherwise = match otherwise {
                                    Some(_) => None,
                                    None => Some(Vec::new()),
                                };
                                ui.close();
                            }
                        }
                        if ui.button(RichText::new("Delete").color(BAD)).clicked() {
                            action = Some(StepAction::Delete);
                            ui.close();
                        }
                    },
                );
                if running {
                    ui.label(RichText::new("▶").color(ACCENT));
                }
                step_header(ui, step, pins);
            });
            match step {
                Step::Repeat(_, body) | Step::Forever(body) => {
                    block_body(ui, body, ed, depth);
                }
                Step::If {
                    then, otherwise, ..
                } => {
                    block_body(ui, then, ed, depth);
                    if let Some(o) = otherwise {
                        ed.line += 1;
                        ui.label(RichText::new("otherwise").color(BLOCK_COLOR).strong());
                        block_body(ui, o, ed, depth);
                    }
                }
                _ => {}
            }
        },
    );
    if step.lines() > 1 {
        ed.line += 1; // the block's "end"
    }
    action
}

fn block_body(ui: &mut Ui, body: &mut Vec<Step>, ed: &mut Editor, depth: usize) {
    ui.horizontal(|ui| {
        ui.add_space(10.0);
        ui.vertical(|ui| {
            if depth >= 7 {
                ui.label(RichText::new("No more blocks fit inside here.").weak());
                return;
            }
            steps_ui(ui, body, ed, depth + 1);
        });
    });
}

fn label(ui: &mut Ui, text: &str) {
    ui.label(RichText::new(text).color(Color32::from_gray(230)));
}

fn step_header(ui: &mut Ui, step: &mut Step, pins: &Pins) {
    match step {
        Step::On(_) | Step::Off(_) | Step::Toggle(_) => {
            let (mut kind, mut pin) = match *step {
                Step::On(p) => (0, p),
                Step::Off(p) => (1, p),
                Step::Toggle(p) => (2, p),
                _ => (0, 2),
            };
            let names = ["Switch on", "Switch off", "Toggle"];
            egui::ComboBox::from_id_salt("kind")
                .selected_text(names[kind])
                .width(104.0)
                .show_ui(ui, |ui| {
                    for (k, n) in names.iter().enumerate() {
                        ui.selectable_value(&mut kind, k, *n);
                    }
                });
            pin_combo(ui, "pin", &mut pin, &pins.out);
            *step = match kind {
                0 => Step::On(pin),
                1 => Step::Off(pin),
                _ => Step::Toggle(pin),
            };
        }
        Step::Pwm { pin, percent, ms } => {
            label(ui, "Brightness");
            pin_combo(ui, "pin", pin, &pins.out);
            let mut v = *percent as u32;
            ui.add(egui::Slider::new(&mut v, 0..=100).suffix(" %"));
            *percent = v as u8;
            label(ui, "over");
            seconds(ui, ms);
        }
        Step::Servo { pin, degrees, ms } => {
            label(ui, "Servo");
            pin_combo(ui, "pin", pin, &pins.out);
            let mut v = *degrees as u32;
            ui.add(egui::Slider::new(&mut v, 0..=180).suffix("°"));
            *degrees = v as u8;
            label(ui, "over");
            seconds(ui, ms);
        }
        Step::Tone { pin, hz, ms } => {
            label(ui, "Tone");
            pin_combo(ui, "pin", pin, &pins.out);
            let mut v = *hz as u32;
            ui.add(
                egui::DragValue::new(&mut v)
                    .range(0..=20000)
                    .speed(5)
                    .suffix(" Hz"),
            );
            *hz = v as u16;
            label(ui, "for");
            seconds(ui, ms);
            if *ms == 0 {
                ui.label(RichText::new("(keeps playing)").small().weak());
            }
        }
        Step::Wait(ms) => {
            label(ui, "Wait");
            seconds(ui, ms);
        }
        Step::WaitUntil(c) => {
            label(ui, "Wait until");
            cond_ui(ui, c, pins, false);
        }
        Step::Repeat(n, _) => {
            label(ui, "Repeat");
            ui.add(egui::DragValue::new(n).range(1..=1_000_000).speed(0.2));
            label(ui, "times");
        }
        Step::Forever(_) => label(ui, "Forever"),
        Step::If { cond, .. } => {
            label(ui, "If");
            cond_ui(ui, cond, pins, true);
        }
        Step::Map { sensor, to, pin } => {
            label(ui, "Sensor");
            pin_combo(ui, "sensor", sensor, &pins.analog);
            label(ui, "sets");
            egui::ComboBox::from_id_salt("to")
                .selected_text(match to {
                    MapTo::Servo => "servo",
                    MapTo::Pwm => "brightness",
                })
                .width(96.0)
                .show_ui(ui, |ui| {
                    ui.selectable_value(to, MapTo::Servo, "servo");
                    ui.selectable_value(to, MapTo::Pwm, "brightness");
                });
            pin_combo(ui, "pin", pin, &pins.out);
        }
        Step::Log(text) => {
            label(ui, "Message");
            ui.add(
                egui::TextEdit::singleline(text)
                    .char_limit(esp::MAX_LOG)
                    .desired_width(200.0),
            );
        }
        Step::Stop => label(ui, "Stop the program"),
    }
}

fn cond_ui(ui: &mut Ui, c: &mut Cond, pins: &Pins, allow_chance: bool) {
    let names = [
        "pin is high",
        "pin is low / pressed",
        "sensor is above",
        "sensor is below",
        "chance",
    ];
    let mut kind = match c {
        Cond::High(_) => 0,
        Cond::Low(_) => 1,
        Cond::Above(..) => 2,
        Cond::Below(..) => 3,
        Cond::Chance(_) => 4,
    };
    let before = kind;
    egui::ComboBox::from_id_salt("cond")
        .selected_text(names[kind])
        .width(150.0)
        .show_ui(ui, |ui| {
            for (k, n) in names.iter().enumerate() {
                if k == 4 && !allow_chance {
                    continue;
                }
                ui.selectable_value(&mut kind, k, *n);
            }
        });
    if kind != before {
        let (pin, value) = match *c {
            Cond::High(p) | Cond::Low(p) => (p, 2000),
            Cond::Above(p, v) | Cond::Below(p, v) => (p, v),
            Cond::Chance(_) => (4, 2000),
        };
        *c = match kind {
            0 => Cond::High(pins.pick(PinUse::In, pin)),
            1 => Cond::Low(pins.pick(PinUse::In, pin)),
            2 => Cond::Above(pins.pick(PinUse::Analog, 34), value),
            3 => Cond::Below(pins.pick(PinUse::Analog, 34), value),
            _ => Cond::Chance(50),
        };
    }
    match c {
        Cond::High(p) | Cond::Low(p) => {
            pin_combo(ui, "cpin", p, &pins.input);
        }
        Cond::Above(p, v) | Cond::Below(p, v) => {
            pin_combo(ui, "cpin", p, &pins.analog);
            ui.add(egui::DragValue::new(v).range(0..=4095).speed(10));
        }
        Cond::Chance(v) => {
            ui.add(egui::DragValue::new(v).range(0..=100).suffix(" %"));
        }
    }
}

fn add_step_menu(ui: &mut Ui, steps: &mut Vec<Step>, pins: &Pins, depth: usize) {
    let out = |p| pins.pick(PinUse::Out, p);
    let input = pins.pick(PinUse::In, 4);
    let analog = pins.pick(PinUse::Analog, 34);
    let label = if depth == 0 {
        "＋ Add step"
    } else {
        "＋ step"
    };
    ui.menu_button(RichText::new(label).color(Color32::from_gray(200)), |ui| {
        let mut add = |ui: &mut Ui, name: &str, color: Color32, step: Step| {
            let r = ui.add(
                egui::Button::new(RichText::new(name).color(Color32::from_gray(235)))
                    .min_size(Vec2::new(210.0, 28.0))
                    .fill(color.gamma_multiply(0.22)),
            );
            if r.clicked() {
                steps.push(step);
                ui.close();
            }
        };
        ui.label(RichText::new("Outputs").small().weak());
        add(ui, "Switch on", OUTPUT_COLOR, Step::On(out(2)));
        add(ui, "Switch off", OUTPUT_COLOR, Step::Off(out(2)));
        add(ui, "Toggle", OUTPUT_COLOR, Step::Toggle(out(2)));
        add(
            ui,
            "Brightness",
            OUTPUT_COLOR,
            Step::Pwm {
                pin: out(2),
                percent: 50,
                ms: 0,
            },
        );
        add(
            ui,
            "Servo",
            OUTPUT_COLOR,
            Step::Servo {
                pin: out(13),
                degrees: 90,
                ms: 0,
            },
        );
        add(
            ui,
            "Tone",
            OUTPUT_COLOR,
            Step::Tone {
                pin: out(23),
                hz: 440,
                ms: 200,
            },
        );
        ui.label(RichText::new("Time").small().weak());
        add(ui, "Wait", TIME_COLOR, Step::Wait(500));
        add(
            ui,
            "Wait until…",
            TIME_COLOR,
            Step::WaitUntil(Cond::Low(input)),
        );
        ui.label(RichText::new("Blocks").small().weak());
        if depth < 7 {
            add(ui, "Repeat", BLOCK_COLOR, Step::Repeat(3, Vec::new()));
            add(ui, "Forever", BLOCK_COLOR, Step::Forever(Vec::new()));
            add(
                ui,
                "If",
                BLOCK_COLOR,
                Step::If {
                    cond: Cond::Low(input),
                    then: Vec::new(),
                    otherwise: None,
                },
            );
            add(
                ui,
                "If / otherwise",
                BLOCK_COLOR,
                Step::If {
                    cond: Cond::Low(input),
                    then: Vec::new(),
                    otherwise: Some(Vec::new()),
                },
            );
        }
        ui.label(RichText::new("Sensors and more").small().weak());
        add(
            ui,
            "Sensor sets output",
            SENSOR_COLOR,
            Step::Map {
                sensor: analog,
                to: MapTo::Servo,
                pin: out(13),
            },
        );
        add(ui, "Message", OTHER_COLOR, Step::Log("Hello!".into()));
        add(ui, "Stop the program", OTHER_COLOR, Step::Stop);
    });
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn addresses() {
        assert_eq!(normalize_address("polyforge"), "http://polyforge.local");
        assert_eq!(
            normalize_address(" polyforge.local/ "),
            "http://polyforge.local"
        );
        assert_eq!(normalize_address("192.168.1.5"), "http://192.168.1.5");
        assert_eq!(
            normalize_address("http://10.0.0.2:8080/"),
            "http://10.0.0.2:8080"
        );
        assert_eq!(normalize_address("robot:81"), "http://robot.local:81");
    }

    #[test]
    fn new_parts_get_free_pins() {
        let pins = Pins::esp32();
        assert_eq!(pins.free(PinUse::Out, 2, &[]), 2);
        assert_eq!(pins.free(PinUse::Out, 2, &[2]), 4);
        assert_eq!(pins.free(PinUse::Out, 2, &[2, 4]), 5);
        assert_eq!(pins.free(PinUse::Analog, 34, &[34]), 39);
        assert_eq!(pins.free(PinUse::In, 4, &[4]), 39);
    }

    #[test]
    fn firmware_per_chip() {
        assert_eq!(firmware_file("ESP32-D0WD-V3"), "esp32/firmware-esp32.bin");
        assert_eq!(firmware_file("ESP32-S3"), "esp32/firmware-esp32s3.bin");
        assert_eq!(firmware_file("ESP32-C3"), "esp32/firmware-esp32c3.bin");
    }

    #[test]
    fn versions() {
        assert!(version_parts("1.0.10") > version_parts("1.0.9"));
        assert!(version_parts("2.0") > version_parts("1.9.9"));
        assert!(version_parts("1.0.0") == version_parts("1.0.0"));
    }
}

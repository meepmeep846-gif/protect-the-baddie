//! Small HTTP requests, for talking to an ESP32: `fetch` in the browser, a plain socket natively.
//!
//! Answers arrive later in an inbox, which the app empties each frame.

use std::sync::{Arc, Mutex};

pub struct Request {
    pub method: &'static str,
    pub url: String,
    pub body: Vec<u8>,
    pub content_type: Option<&'static str>,
    /// Sent with requests to the ESP32 (it only accepts changes that carry this header).
    pub device: bool,
    pub timeout_ms: u32,
}

impl Request {
    pub fn get(url: impl Into<String>) -> Self {
        Self {
            method: "GET",
            url: url.into(),
            body: Vec::new(),
            content_type: None,
            device: true,
            timeout_ms: 4000,
        }
    }

    pub fn post(url: impl Into<String>, body: impl Into<Vec<u8>>) -> Self {
        Self {
            method: "POST",
            body: body.into(),
            content_type: Some("text/plain"),
            ..Self::get(url)
        }
    }
}

#[derive(Debug, Clone)]
pub struct Response {
    pub status: u16,
    pub body: Vec<u8>,
}

impl Response {
    pub fn ok(&self) -> bool {
        (200..300).contains(&self.status)
    }
    pub fn text(&self) -> String {
        String::from_utf8_lossy(&self.body).into_owned()
    }
}

pub type Inbox<T> = Arc<Mutex<Vec<(T, Result<Response, String>)>>>;

/// Sends a request; its answer (or what went wrong) lands in `inbox` with `tag`.
pub fn send<T: Send + 'static>(req: Request, tag: T, inbox: &Inbox<T>, ctx: &egui::Context) {
    imp::send(req, tag, inbox.clone(), ctx.clone());
}

#[cfg(target_arch = "wasm32")]
mod imp {
    use super::*;
    use wasm_bindgen::JsCast;
    use wasm_bindgen_futures::JsFuture;

    async fn fetch(req: Request) -> Result<Response, String> {
        let err = |e: wasm_bindgen::JsValue| {
            e.as_string()
                .unwrap_or_else(|| "The device did not answer".to_owned())
        };
        let window = web_sys::window().ok_or("no window")?;
        let opts = web_sys::RequestInit::new();
        opts.set_method(req.method);
        let headers = web_sys::Headers::new().map_err(err)?;
        if req.device {
            headers.set("X-Polyforge", "1").map_err(err)?;
        }
        if let Some(ct) = req.content_type {
            headers.set("Content-Type", ct).map_err(err)?;
        }
        opts.set_headers(&headers);
        if !req.body.is_empty() {
            let body = js_sys::Uint8Array::from(&req.body[..]);
            opts.set_body(&body.into());
        }
        if req.device {
            opts.set_cache(web_sys::RequestCache::NoStore);
        }
        let controller = web_sys::AbortController::new().map_err(err)?;
        opts.set_signal(Some(&controller.signal()));
        let abort = wasm_bindgen::closure::Closure::once_into_js(move || controller.abort());
        let timer = window
            .set_timeout_with_callback_and_timeout_and_arguments_0(
                abort.unchecked_ref(),
                req.timeout_ms as i32,
            )
            .unwrap_or(0);
        let request = web_sys::Request::new_with_str_and_init(&req.url, &opts).map_err(err)?;
        let result = async {
            let resp: web_sys::Response = JsFuture::from(window.fetch_with_request(&request))
                .await
                .map_err(err)?
                .dyn_into()
                .map_err(err)?;
            let buf = JsFuture::from(resp.array_buffer().map_err(err)?)
                .await
                .map_err(err)?;
            Ok(Response {
                status: resp.status(),
                body: js_sys::Uint8Array::new(&buf).to_vec(),
            })
        }
        .await;
        window.clear_timeout_with_handle(timer);
        result
    }

    pub fn send<T: 'static>(req: Request, tag: T, inbox: Inbox<T>, ctx: egui::Context) {
        wasm_bindgen_futures::spawn_local(async move {
            let result = fetch(req).await;
            inbox.lock().unwrap().push((tag, result));
            ctx.request_repaint();
        });
    }
}

#[cfg(not(target_arch = "wasm32"))]
mod imp {
    use super::*;
    use std::io::{Read, Write};
    use std::net::{TcpStream, ToSocketAddrs};
    use std::time::Duration;

    /// Splits `http://host[:port]/path` (the ESP32 speaks plain http).
    pub(super) fn split_url(url: &str) -> Result<(String, u16, String), String> {
        let rest = url
            .strip_prefix("http://")
            .ok_or("Only http:// addresses can be reached from here")?;
        let (hostport, path) = match rest.find('/') {
            Some(i) => (&rest[..i], &rest[i..]),
            None => (rest, "/"),
        };
        let (host, port) = match hostport.rsplit_once(':') {
            Some((h, p)) => (h, p.parse().map_err(|_| "Bad port")?),
            None => (hostport, 80),
        };
        if host.is_empty() {
            return Err("No address".into());
        }
        Ok((host.to_owned(), port, path.to_owned()))
    }

    pub(super) fn parse_response(raw: &[u8]) -> Result<Response, String> {
        let end = raw
            .windows(4)
            .position(|w| w == b"\r\n\r\n")
            .ok_or("The device sent an incomplete answer")?;
        let head = String::from_utf8_lossy(&raw[..end]);
        let mut lines = head.lines();
        let status = lines
            .next()
            .and_then(|l| l.split_whitespace().nth(1))
            .and_then(|s| s.parse().ok())
            .ok_or("The device sent a strange answer")?;
        let mut body = raw[end + 4..].to_vec();
        let mut chunked = false;
        let mut length = None;
        for l in lines {
            if let Some((k, v)) = l.split_once(':') {
                let (k, v) = (k.trim().to_ascii_lowercase(), v.trim());
                if k == "transfer-encoding" && v.eq_ignore_ascii_case("chunked") {
                    chunked = true;
                } else if k == "content-length" {
                    length = v.parse::<usize>().ok();
                }
            }
        }
        if chunked {
            let mut out = Vec::new();
            let mut rest = &body[..];
            while let Some(nl) = rest.windows(2).position(|w| w == b"\r\n") {
                let size_text = String::from_utf8_lossy(&rest[..nl]);
                let size =
                    usize::from_str_radix(size_text.split(';').next().unwrap_or("").trim(), 16)
                        .map_err(|_| "Bad chunk")?;
                rest = &rest[nl + 2..];
                if size == 0 || rest.len() < size {
                    break;
                }
                out.extend_from_slice(&rest[..size]);
                rest = &rest[(size + 2).min(rest.len())..];
            }
            body = out;
        } else if let Some(n) = length {
            body.truncate(n);
        }
        Ok(Response { status, body })
    }

    fn fetch(req: &Request) -> Result<Response, String> {
        let (host, port, path) = split_url(&req.url)?;
        let timeout = Duration::from_millis(req.timeout_ms as u64);
        let addr = (host.as_str(), port)
            .to_socket_addrs()
            .map_err(|e| format!("Can't find {host}: {e}"))?
            .next()
            .ok_or_else(|| format!("Can't find {host}"))?;
        let mut stream =
            TcpStream::connect_timeout(&addr, timeout).map_err(|e| format!("{host}: {e}"))?;
        stream.set_read_timeout(Some(timeout)).ok();
        stream.set_write_timeout(Some(timeout)).ok();
        let mut head = format!(
            "{} {} HTTP/1.1\r\nHost: {}\r\nConnection: close\r\nContent-Length: {}\r\n",
            req.method,
            path,
            host,
            req.body.len()
        );
        if let Some(ct) = req.content_type {
            head.push_str(&format!("Content-Type: {ct}\r\n"));
        }
        if req.device {
            head.push_str("X-Polyforge: 1\r\n");
        }
        head.push_str("\r\n");
        stream
            .write_all(head.as_bytes())
            .and_then(|_| stream.write_all(&req.body))
            .map_err(|e| e.to_string())?;
        let mut raw = Vec::new();
        stream.read_to_end(&mut raw).map_err(|e| e.to_string())?;
        parse_response(&raw)
    }

    pub fn send<T: Send + 'static>(req: Request, tag: T, inbox: Inbox<T>, ctx: egui::Context) {
        std::thread::spawn(move || {
            let result = fetch(&req);
            inbox.lock().unwrap().push((tag, result));
            ctx.request_repaint();
        });
    }
}

#[cfg(all(test, not(target_arch = "wasm32")))]
mod tests {
    use super::imp::{parse_response, split_url};

    #[test]
    fn urls() {
        assert_eq!(
            split_url("http://polyforge.local/api/state?in=4").unwrap(),
            ("polyforge.local".into(), 80, "/api/state?in=4".into())
        );
        assert_eq!(
            split_url("http://192.168.1.5:8080").unwrap(),
            ("192.168.1.5".into(), 8080, "/".into())
        );
        assert!(split_url("https://example.com").is_err());
    }

    #[test]
    fn responses() {
        let r = parse_response(b"HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\nhi").unwrap();
        assert_eq!((r.status, r.text().as_str()), (200, "hi"));
        let r = parse_response(
            b"HTTP/1.1 400 Bad\r\nTransfer-Encoding: chunked\r\n\r\n3\r\nabc\r\n2\r\nde\r\n0\r\n\r\n",
        )
        .unwrap();
        assert_eq!((r.status, r.text().as_str()), (400, "abcde"));
    }
}

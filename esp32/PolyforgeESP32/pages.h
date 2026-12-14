// The web pages the ESP32 serves itself.
#pragma once

// Opened at http://polyforge.local: loads the Polyforge app from the internet into this address,
// so the app can talk to the ESP32 directly (a page from https:// may not talk to http://).
static const char BOOT_PAGE[] = R"HTML(<!DOCTYPE html>
<html><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
<title>Polyforge</title>
<style>html,body{margin:0;height:100%;background:#2b2b2e;color:#ddd;font:17px -apple-system,system-ui,sans-serif}
body{display:flex;flex-direction:column;align-items:center;justify-content:center;text-align:center}
.s{width:40px;height:40px;border:4px solid #555;border-top-color:#ff9f3c;border-radius:50%;animation:r .9s linear infinite;margin-bottom:16px}
@keyframes r{to{transform:rotate(360deg)}}a{color:#ffb060}</style></head>
<body><div class="s" id="s"></div><p id="m">Loading Polyforge…</p>
<script>
const APP = "%APP%";
fetch(APP + "index.html", {cache: "no-store"})
  .then(r => { if (!r.ok) throw new Error(r.status); return r.text(); })
  .then(h => {
    const head = '<base href="' + APP + '"><script>window.POLYFORGE_DEVICE = location.origin;<\/script>';
    h = h.replace(/<head>/i, "<head>" + head);
    document.open(); document.write(h); document.close();
  })
  .catch(() => {
    document.getElementById("s").remove();
    document.getElementById("m").innerHTML =
      "Polyforge needs the internet to load.<br><br><a href='/setup'>Open the ESP32 page</a>";
  });
</script></body></html>
)HTML";

// Wi-Fi setup, and a few buttons that work without the internet.
static const char SETUP_PAGE[] = R"HTML(<!DOCTYPE html>
<html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>Polyforge ESP32</title>
<style>
body{margin:0;background:#232326;color:#ececee;font:16px -apple-system,system-ui,sans-serif}
main{max-width:440px;margin:0 auto;padding:22px 16px 40px}
h1{font-size:23px;margin:4px 0}h1 b{color:#ff9632}
.i{color:#a8a8ad;font-size:14px;min-height:20px}
.c{background:#2e2e33;border:1px solid #45454c;border-radius:16px;padding:16px;margin:16px 0}
label{display:block;font-size:13px;color:#a8a8ad;margin:12px 0 5px}
input,select,button{width:100%;box-sizing:border-box;font:inherit;padding:12px;border-radius:11px;border:1px solid #55555c;background:#1d1d20;color:#eee}
button{background:#ff9632;color:#1b1b1b;border:0;font-weight:600;margin-top:14px}
button.g{background:#3b3b41;color:#eee;margin-top:8px}
.r{display:flex;gap:8px}.r button{flex:1}
#msg{margin-top:12px;line-height:1.45}a{color:#ffb060}
</style></head><body><main>
<h1>&#9670; <b>Polyforge</b> ESP32</h1><div class="i" id="info"></div>
<div class="c"><b>Wi-Fi</b>
<label for="nets">Network</label><select id="nets"><option value="">Searching…</option></select>
<input id="ssid" placeholder="Network name" style="margin-top:8px;display:none" autocapitalize="off">
<label for="pass">Password</label><input id="pass" type="password" autocomplete="off">
<label for="name">Device name</label><input id="name" maxlength="24" autocapitalize="off">
<button onclick="save()">Connect</button><div id="msg"></div></div>
<div class="c"><b>Program</b><div class="r"><button class="g" onclick="run(1)">&#9654; Run</button><button class="g" onclick="run(0)">&#9632; Stop</button></div>
<p class="i">Make programs in the Polyforge app: <a href="/">open it</a> (needs the internet).</p></div>
</main><script>
const H = {"X-Polyforge": "1"};
const $ = (id) => document.getElementById(id);
const esc = (s) => String(s).replace(/[&<>"]/g, (c) => "&#" + c.charCodeAt(0) + ";");
function msg(h) { $("msg").innerHTML = h; }
function info() {
  fetch("/api/info").then((r) => r.json()).then((i) => {
    $("info").textContent = i.chip + " · firmware " + i.fw + (i.ip ? " · " + i.ip : "");
    if (!$("name").value) $("name").value = i.name;
  }).catch(() => {});
}
function scan() {
  fetch("/api/scan").then((r) => r.json()).then((s) => {
    if (s.busy) { setTimeout(scan, 1200); return; }
    const sel = $("nets");
    sel.innerHTML = "";
    for (const n of s.nets) {
      const o = document.createElement("option");
      o.value = n; o.textContent = n; sel.appendChild(o);
    }
    const o = document.createElement("option");
    o.value = ""; o.textContent = "Other…"; sel.appendChild(o);
    sel.onchange();
  }).catch(() => setTimeout(scan, 3000));
}
$("nets").onchange = () => { $("ssid").style.display = $("nets").value ? "none" : "block"; };
function save() {
  const ssid = $("nets").value || $("ssid").value.trim();
  if (!ssid) { msg("Choose a network."); return; }
  const body = new URLSearchParams({ssid, pass: $("pass").value, name: $("name").value.trim()});
  msg("Connecting to <b>" + esc(ssid) + "</b>…");
  fetch("/api/wifi", {method: "POST", headers: H, body}).then(() => poll(0)).catch(() => poll(0));
}
function poll(n) {
  fetch("/api/wifi").then((r) => r.json()).then((w) => {
    const home = "http://" + w.name + ".local/";
    if (w.connected) {
      msg("Connected! Now switch your iPad back to <b>" + esc(w.ssid) + "</b> and open<br>" +
          "<a href='" + home + "'>" + home + "</a><br>or <a href='http://" + w.ip + "/'>http://" + w.ip + "/</a>");
    } else if (w.failed || n > 25) {
      msg("Could not connect to <b>" + esc(w.ssid) + "</b>. Check the name and the password.");
    } else {
      setTimeout(() => poll(n + 1), 1000);
    }
  }).catch(() => {
    if (n > 25) msg("Switch your iPad back to your Wi-Fi and open <b>http://" + esc($("name").value || "polyforge") + ".local</b>");
    else setTimeout(() => poll(n + 1), 1000);
  });
}
function run(on) { fetch("/api/run", {method: "POST", headers: H, body: on ? "1" : "0"}); }
info();
scan();
</script></body></html>
)HTML";

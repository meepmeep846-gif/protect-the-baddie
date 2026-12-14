// Polyforge ESP32: lets the Polyforge app control and program this board over Wi-Fi.
//
// Put it on the board once (from a computer: the install page, or the Arduino IDE). Then:
//  1. Join the Wi-Fi "Polyforge-XXXX" with your iPad. A page opens: choose your own Wi-Fi.
//  2. Back on your Wi-Fi, open http://polyforge.local in Safari. The app opens, connected.
// Hold the BOOT button for 3 seconds to forget the Wi-Fi and set it up again.
//
// Needs the "esp32" board package 3.0 or newer (made and tested with 4.0). No extra libraries.

#include <Arduino.h>
#include <DNSServer.h>
#include <ESPmDNS.h>
#include <Preferences.h>
#include <Update.h>
#include <WebServer.h>
#include <WiFi.h>

#if ESP_ARDUINO_VERSION_MAJOR < 3
#error "Polyforge needs the ESP32 board package 3.0 or newer (Tools > Board > Boards Manager > esp32)."
#endif

#include "pages.h"
#include "pf_lang.h"

#define PF_VERSION "1.0.0"
// Where the Polyforge app is published. Change it if you publish your own copy.
#define APP_URL "https://meepmeep846-gif.github.io/protect-the-baddie/"

const size_t MAX_PROGRAM_TEXT = 8000;

static WebServer server(80);
static DNSServer dns;
static Preferences prefs;

static String devName = "polyforge";
static String wifiSsid, wifiPass;

// ----------------------------------------------------------------------------------------------
// Pins: which ones may be used, and how each is used now

const uint8_t END = 255;  // ends each list

#if CONFIG_IDF_TARGET_ESP32
// Left out: 0 (BOOT button), 1 and 3 (USB serial), 6-11 (flash memory). 34-39 are inputs only.
static const uint8_t OUT_PINS[] = {2, 4, 5, 12, 13, 14, 15, 16, 17, 18, 19, 21, 22, 23, 25, 26, 27, 32, 33, END};
static const uint8_t IN_ONLY_PINS[] = {34, 35, 36, 39, END};
static const uint8_t ANALOG_PINS[] = {32, 33, 34, 35, 36, 39, END};  // ADC1 (ADC2 can't be read with Wi-Fi on)
#define PF_BOOT_PIN 0
#elif CONFIG_IDF_TARGET_ESP32S3
// Left out: 0 (BOOT), 3, 45, 46 (start-up pins), 19-20 (USB), 26-37 (flash and PSRAM), 43-44 (serial).
static const uint8_t OUT_PINS[] = {1, 2, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 21, 38, 39, 40, 41, 42, 47, 48, END};
static const uint8_t IN_ONLY_PINS[] = {END};
static const uint8_t ANALOG_PINS[] = {1, 2, 4, 5, 6, 7, 8, 9, 10, END};
#define PF_BOOT_PIN 0
#elif CONFIG_IDF_TARGET_ESP32C3
// Left out: 9 (BOOT), 11-17 (flash), 18-19 (USB), 20-21 (serial).
static const uint8_t OUT_PINS[] = {0, 1, 2, 3, 4, 5, 6, 7, 8, 10, END};
static const uint8_t IN_ONLY_PINS[] = {END};
static const uint8_t ANALOG_PINS[] = {0, 1, 2, 3, 4, END};
#define PF_BOOT_PIN 9
#else
#error "Add the pins of this chip to the lists above."
#endif

enum : uint8_t { PM_NONE, PM_OUT, PM_IN, PM_PWM, PM_SERVO, PM_TONE, PM_ANALOG };
static const char *const MODE_NAMES[] = {"none", "out", "in", "pwm", "servo", "tone", "analog"};

static uint8_t modeOf[64];
static int16_t valueOf[64];
static uint32_t toneStopAt[64];

static bool listed(const uint8_t *list, int pin) {
  for (; *list != END; list++)
    if (*list == pin) return true;
  return false;
}

static bool isLedc(uint8_t m) {
  return m == PM_PWM || m == PM_SERVO || m == PM_TONE;
}

// Sets a pin up for a use (once; again only when the use changes).
static void usePin(int pin, uint8_t mode) {
  if (modeOf[pin] == mode) return;
  if (isLedc(modeOf[pin])) ledcDetach(pin);
  switch (mode) {
    case PM_OUT:
      pinMode(pin, OUTPUT);
      digitalWrite(pin, LOW);
      break;
    case PM_IN: pinMode(pin, INPUT_PULLUP); break;
    case PM_PWM: ledcAttach(pin, 5000, 10); break;
    case PM_SERVO: ledcAttach(pin, 50, 14); break;
    case PM_TONE: ledcAttach(pin, 1000, 10); break;
    default: pinMode(pin, INPUT); break;
  }
  modeOf[pin] = mode;
  valueOf[pin] = 0;
  toneStopAt[pin] = 0;
}

static void releaseAllPins() {
  for (int pin = 0; pin < 64; pin++) {
    if (modeOf[pin] == PM_NONE) continue;
    if (modeOf[pin] == PM_OUT) digitalWrite(pin, LOW);
    if (modeOf[pin] == PM_TONE) ledcWriteTone(pin, 0);
    usePin(pin, PM_NONE);
    modeOf[pin] = PM_NONE;
  }
}

static int readPin(int pin) {
  switch (modeOf[pin]) {
    case PM_IN: return digitalRead(pin);
    case PM_ANALOG: return analogRead(pin);
    default: return valueOf[pin];
  }
}

// ----------------------------------------------------------------------------------------------
// The program, and the hardware functions it uses

static pf::Program program;
static pf::Program scratch;  // a new program is checked here before it replaces the running one
static pf::Runner runner(program);
static String programText;
static char parseError[96];

struct LogLine {
  uint32_t seq;
  char text[pf::MAX_LOG + 1];
};
static LogLine logLines[8];
static uint32_t logCount = 0;

namespace pf {
bool pinOk(int pin, uint8_t use) {
  if (pin < 0 || pin > 63) return false;
  if (use == USE_ANALOG) return listed(ANALOG_PINS, pin);
  if (listed(OUT_PINS, pin)) return true;
  return use == USE_IN && listed(IN_ONLY_PINS, pin);
}
void hwOutput(int pin, int how) {
  usePin(pin, PM_OUT);
  int v = how == 2 ? !valueOf[pin] : how;
  digitalWrite(pin, v ? HIGH : LOW);
  valueOf[pin] = v;
}
void hwPwm(int pin, int percent) {
  percent = constrain(percent, 0, 100);
  usePin(pin, PM_PWM);
  ledcWrite(pin, (uint32_t)percent * 1023 / 100);
  valueOf[pin] = percent;
}
void hwServo(int pin, int degrees) {
  degrees = constrain(degrees, 0, 180);
  usePin(pin, PM_SERVO);
  uint32_t us = 500 + (uint32_t)degrees * 1900 / 180;  // 0.5-2.4 ms pulses, 50 per second
  ledcWrite(pin, us * 16384 / 20000);
  valueOf[pin] = degrees;
}
int hwLevel(int pin, bool servo) {
  return modeOf[pin] == (servo ? PM_SERVO : PM_PWM) ? valueOf[pin] : -1;
}
void hwTone(int pin, int hz, uint32_t ms) {
  usePin(pin, PM_TONE);
  ledcWriteTone(pin, hz);
  valueOf[pin] = hz;
  toneStopAt[pin] = (hz && ms) ? ((millis() + ms) | 1) : 0;
}
int hwDigital(int pin) {
  if (modeOf[pin] == PM_NONE) usePin(pin, PM_IN);
  if (modeOf[pin] == PM_IN) return digitalRead(pin);
  return valueOf[pin] > 0;  // an output: what it was set to
}
int hwAnalog(int pin) {
  if (modeOf[pin] != PM_ANALOG) usePin(pin, PM_ANALOG);
  return analogRead(pin);
}
uint32_t hwMillis() {
  return millis();
}
uint32_t hwRandom(uint32_t below) {
  return below ? esp_random() % below : 0;
}
void hwLog(const char *text) {
  LogLine &l = logLines[logCount % 8];
  l.seq = ++logCount;
  strncpy(l.text, text, sizeof(l.text) - 1);
  l.text[sizeof(l.text) - 1] = 0;
  Serial.printf("[log] %s\n", text);
}
void hwStopped() {
  for (int pin = 0; pin < 64; pin++) {
    if (modeOf[pin] == PM_TONE && valueOf[pin]) {
      ledcWriteTone(pin, 0);
      valueOf[pin] = 0;
      toneStopAt[pin] = 0;
    }
  }
}
}  // namespace pf

static void stopFinishedTones() {
  uint32_t now = millis();
  for (int pin = 0; pin < 64; pin++) {
    if (toneStopAt[pin] && (int32_t)(now - toneStopAt[pin]) >= 0) {
      ledcWriteTone(pin, 0);
      valueOf[pin] = 0;
      toneStopAt[pin] = 0;
    }
  }
}

static void loadProgram() {
  size_t len = prefs.getBytesLength("prog");
  if (!len || len > MAX_PROGRAM_TEXT) return;
  char *buf = (char *)malloc(len + 1);
  if (!buf) return;
  prefs.getBytes("prog", buf, len);
  buf[len] = 0;
  programText = buf;
  free(buf);
  if (pf::parse(programText.c_str(), program, parseError, sizeof(parseError))) {
    if (prefs.getBool("auto", false)) runner.start();
  } else {
    program.clear();
  }
}

// ----------------------------------------------------------------------------------------------
// Wi-Fi

static bool setupNetworkOn = false;
static uint32_t connectedSince = 0;
static uint32_t disconnectedSince = 0;
static uint32_t nextTry = 0;
static uint32_t tryingSince = 0;  // a network was just chosen on the setup page
static bool mdnsOn = false;
static uint32_t restartAt = 0;

static String cleanName(String s) {
  s.toLowerCase();
  String out;
  for (char c : s) {
    if ((c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c == '-') out += c;
    else if (c == ' ' || c == '_') out += '-';
    if (out.length() >= 24) break;
  }
  return out.length() ? out : String("polyforge");
}

static String setupNetworkName() {
  uint8_t mac[6];
  WiFi.macAddress(mac);
  char name[24];
  snprintf(name, sizeof(name), "Polyforge-%02X%02X", mac[4], mac[5]);
  return name;
}

static void startSetupNetwork() {
  WiFi.setAutoReconnect(false);  // retrying hops channels, which upsets the setup network
  WiFi.disconnect();
  WiFi.mode(WIFI_AP_STA);
  String ap = setupNetworkName();
  WiFi.softAP(ap.c_str());
  dns.start(53, "*", WiFi.softAPIP());
  setupNetworkOn = true;
  nextTry = millis() + 60000;
  Serial.printf("Setup Wi-Fi \"%s\" is on: join it and open http://%s\n", ap.c_str(),
                WiFi.softAPIP().toString().c_str());
}

static void stopSetupNetwork() {
  dns.stop();
  WiFi.softAPdisconnect(true);
  WiFi.mode(WIFI_STA);
  WiFi.setAutoReconnect(true);
  setupNetworkOn = false;
  Serial.println("Setup Wi-Fi is off");
}

static void startMdns() {
  if (mdnsOn) MDNS.end();
  mdnsOn = MDNS.begin(devName.c_str());
  if (mdnsOn) MDNS.addService("http", "tcp", 80);
}

static void manageWifi() {
  uint32_t now = millis();
  if (WiFi.status() == WL_CONNECTED) {
    if (!connectedSince) {
      connectedSince = now;
      tryingSince = 0;
      WiFi.setAutoReconnect(true);
      startMdns();
      Serial.printf("Connected to \"%s\": open http://%s.local or http://%s\n", wifiSsid.c_str(), devName.c_str(),
                    WiFi.localIP().toString().c_str());
    }
    disconnectedSince = 0;
    // Keep the setup network a while, so its page can show where to go next.
    if (setupNetworkOn && now - connectedSince > 120000 && WiFi.softAPgetStationNum() == 0) stopSetupNetwork();
    return;
  }
  connectedSince = 0;
  if (!disconnectedSince) disconnectedSince = now | 1;
  if (tryingSince && now - tryingSince > 60000) {
    tryingSince = 0;  // the chosen network did not work: try now and then, like a saved one
    nextTry = now + 60000;
  }
  if (!setupNetworkOn && now - disconnectedSince > 20000) startSetupNetwork();
  // Try the saved network again now and then, while nobody uses the setup network.
  if (setupNetworkOn && wifiSsid.length() && !tryingSince && WiFi.softAPgetStationNum() == 0 &&
      (int32_t)(now - nextTry) >= 0) {
    WiFi.begin(wifiSsid.c_str(), wifiPass.c_str());
    nextTry = now + 60000;
  }
}

#ifdef PF_BOOT_PIN
static uint32_t bootDownSince = 0;
static void checkBootButton() {
  if (digitalRead(PF_BOOT_PIN) != LOW) {
    bootDownSince = 0;
    return;
  }
  if (!bootDownSince) bootDownSince = millis() | 1;
  if (millis() - bootDownSince > 3000) {
    prefs.remove("ssid");
    prefs.remove("pass");
    Serial.println("Wi-Fi forgotten: starting the setup network");
    delay(100);
    ESP.restart();
  }
}
#endif

// ----------------------------------------------------------------------------------------------
// Web server

static void addJsonString(String &o, const char *s) {
  o += '"';
  for (; *s; s++) {
    char c = *s;
    if (c == '"' || c == '\\') {
      o += '\\';
      o += c;
    } else if ((uint8_t)c < 0x20) {
      char b[8];
      snprintf(b, sizeof(b), "\\u%04x", c);
      o += b;
    } else {
      o += c;
    }
  }
  o += '"';
}

static void sendJson(int code, const String &body) {
  server.sendHeader("Cache-Control", "no-store");
  server.send(code, "application/json", body);
}

static void sendError(int code, const char *message) {
  String o = "{\"err\":";
  addJsonString(o, message);
  o += '}';
  sendJson(code, o);
}

// Changes come only from the app and the setup page, which send this header. Other web pages
// can't send it to this address without asking first, which the ESP32 never allows.
static bool fromApp() {
  if (server.hasHeader("X-Polyforge")) return true;
  sendError(403, "Missing X-Polyforge header");
  return false;
}

static bool viaSetupNetwork() {
  return setupNetworkOn && server.client().localIP() == WiFi.softAPIP();
}

static void sendPage(const char *page) {
  server.sendHeader("Cache-Control", "no-store");
  server.send(200, "text/html; charset=utf-8", page);
}

static void addPinList(String &o, const char *key, uint8_t use) {
  o += '"';
  o += key;
  o += "\":[";
  bool first = true;
  for (int pin = 0; pin < 64; pin++) {
    if (!pf::pinOk(pin, use)) continue;
    if (!first) o += ',';
    o += pin;
    first = false;
  }
  o += ']';
}

static void handleInfo() {
  String o = "{\"fw\":\"" PF_VERSION "\",\"chip\":";
  addJsonString(o, ESP.getChipModel());
  o += ",\"name\":";
  addJsonString(o, devName.c_str());
  o += ",\"ip\":\"";
  o += WiFi.status() == WL_CONNECTED ? WiFi.localIP().toString() : String("");
  o += "\",\"ssid\":";
  addJsonString(o, wifiSsid.c_str());
  o += ",\"rssi\":";
  o += WiFi.status() == WL_CONNECTED ? WiFi.RSSI() : 0;
  o += ",\"heap\":";
  o += ESP.getFreeHeap();
  o += ",\"maxProgram\":";
  o += MAX_PROGRAM_TEXT;
  o += ',';
  addPinList(o, "out", pf::USE_OUT);
  o += ',';
  addPinList(o, "in", pf::USE_IN);
  o += ',';
  addPinList(o, "analog", pf::USE_ANALOG);
  o += '}';
  sendJson(200, o);
}

// Calls `fn` for each number in a list like "4,5,34".
static void eachNumber(const String &list, void (*fn)(int)) {
  int i = 0;
  while (i < (int)list.length()) {
    int j = list.indexOf(',', i);
    if (j < 0) j = list.length();
    String part = list.substring(i, j);
    part.trim();
    if (part.length()) fn(part.toInt());
    i = j + 1;
  }
}

static void sendState() {
  String o;
  o.reserve(400);
  o = "{\"run\":";
  o += runner.running ? "true" : "false";
  o += ",\"line\":";
  o += runner.running ? runner.line : 0;
  o += ",\"steps\":";
  o += program.count;
  o += ",\"up\":";
  o += millis();
  o += ",\"logs\":[";
  uint32_t first = logCount > 8 ? logCount - 7 : 1;
  for (uint32_t s = first; s <= logCount; s++) {
    const LogLine &l = logLines[(s - 1) % 8];
    if (s != first) o += ',';
    o += '[';
    o += l.seq;
    o += ',';
    addJsonString(o, l.text);
    o += ']';
  }
  o += "],\"pins\":[";
  bool firstPin = true;
  for (int pin = 0; pin < 64; pin++) {
    if (modeOf[pin] == PM_NONE) continue;
    if (!firstPin) o += ',';
    firstPin = false;
    o += '[';
    o += pin;
    o += ",\"";
    o += MODE_NAMES[modeOf[pin]];
    o += "\",";
    o += readPin(pin);
    o += ']';
  }
  o += "]}";
  sendJson(200, o);
}

static void handleState() {
  // The app asks for the inputs it shows: set them up if nothing uses them yet.
  eachNumber(server.arg("in"), [](int pin) {
    if (pf::pinOk(pin, pf::USE_IN) && modeOf[pin] == PM_NONE) usePin(pin, PM_IN);
  });
  eachNumber(server.arg("analog"), [](int pin) {
    if (pf::pinOk(pin, pf::USE_ANALOG) && (modeOf[pin] == PM_NONE || modeOf[pin] == PM_IN)) usePin(pin, PM_ANALOG);
  });
  sendState();
}

static void sendParseError() {
  int line = 0;
  sscanf(parseError, "Line %d", &line);
  String o = "{\"err\":";
  addJsonString(o, parseError);
  o += ",\"line\":";
  o += line;
  o += '}';
  sendJson(400, o);
}

static void handleCommand() {
  if (!fromApp()) return;
  String body = server.arg("plain");
  if (!pf::parse(body.c_str(), scratch, parseError, sizeof(parseError), true)) {
    sendParseError();
    return;
  }
  pf::runNow(scratch);
  sendState();
}

static void handleProgramUpload() {
  if (!fromApp()) return;
  String body = server.arg("plain");
  if (body.length() > MAX_PROGRAM_TEXT) {
    sendError(413, "The program is too long");
    return;
  }
  if (!pf::parse(body.c_str(), scratch, parseError, sizeof(parseError))) {
    sendParseError();
    return;
  }
  runner.stop();
  program = scratch;
  programText = body;
  bool run = server.arg("run") != "0";
  if (programText.length()) prefs.putBytes("prog", programText.c_str(), programText.length());
  else prefs.remove("prog");
  prefs.putBool("auto", run);
  if (run) runner.start();
  String o = "{\"ok\":true,\"steps\":";
  o += program.count;
  o += '}';
  sendJson(200, o);
}

static void handleRun() {
  if (!fromApp()) return;
  bool on = server.arg("plain").startsWith("1");
  if (on && !program.count) {
    sendError(409, "There is no program on the ESP32 yet");
    return;
  }
  if (on) runner.start();
  else runner.stop();
  prefs.putBool("auto", on);
  sendState();
}

static void handleReset() {
  if (!fromApp()) return;
  runner.stop();
  prefs.putBool("auto", false);
  releaseAllPins();
  sendState();
}

// Firmware update: the app sends the new firmware as the request body.
static bool updateRejected = false;
static void handleUpdateData() {
  HTTPRaw &raw = server.raw();
  if (raw.status == RAW_START) {
    updateRejected = !server.hasHeader("X-Polyforge");
    if (updateRejected) return;
    runner.stop();
    releaseAllPins();
    Serial.println("Firmware update started");
    Update.begin(UPDATE_SIZE_UNKNOWN);
  } else if (updateRejected) {
    return;
  } else if (raw.status == RAW_WRITE) {
    if (Update.write(raw.buf, raw.currentSize) != raw.currentSize) Serial.println(Update.errorString());
  } else if (raw.status == RAW_END) {
    Update.end(true);
  } else if (raw.status == RAW_ABORTED) {
    Update.abort();
  }
}
static void handleUpdateDone() {
  if (updateRejected || !server.hasHeader("X-Polyforge")) {
    sendError(403, "Missing X-Polyforge header");
    return;
  }
  if (Update.hasError() || !Update.isFinished()) {
    String e = "The update failed: ";
    e += Update.errorString();
    sendError(500, e.c_str());
    return;
  }
  sendJson(200, "{\"ok\":true}");
  Serial.println("Firmware updated: restarting");
  restartAt = millis() + 500;
}

static void handleWifiStatus() {
  bool up = WiFi.status() == WL_CONNECTED;
  wl_status_t st = WiFi.status();
  bool failed = tryingSince && !up &&
                (st == WL_CONNECT_FAILED || st == WL_NO_SSID_AVAIL || millis() - tryingSince > 20000);
  String o = "{\"connected\":";
  o += up ? "true" : "false";
  o += ",\"failed\":";
  o += failed ? "true" : "false";
  o += ",\"ssid\":";
  addJsonString(o, wifiSsid.c_str());
  o += ",\"name\":";
  addJsonString(o, devName.c_str());
  o += ",\"ip\":\"";
  o += up ? WiFi.localIP().toString() : String("");
  o += "\"}";
  sendJson(200, o);
}

static void handleWifiSave() {
  if (!fromApp()) return;
  String ssid = server.arg("ssid");
  if (!ssid.length() || ssid.length() > 32) {
    sendError(400, "Choose a network");
    return;
  }
  wifiSsid = ssid;
  wifiPass = server.arg("pass");
  prefs.putString("ssid", wifiSsid);
  prefs.putString("pass", wifiPass);
  if (server.arg("name").length()) {
    String n = cleanName(server.arg("name"));
    if (n != devName) {
      devName = n;
      prefs.putString("name", devName);
      if (WiFi.status() == WL_CONNECTED) startMdns();
    }
  }
  sendJson(200, "{\"ok\":true}");
  WiFi.disconnect();
  WiFi.begin(wifiSsid.c_str(), wifiPass.c_str());
  tryingSince = millis() | 1;
  connectedSince = 0;
}

static void handleScan() {
  int n = WiFi.scanComplete();
  if (n == WIFI_SCAN_RUNNING) {
    sendJson(200, "{\"busy\":true}");
    return;
  }
  if (n < 0) {
    WiFi.scanNetworks(true);
    sendJson(200, "{\"busy\":true}");
    return;
  }
  // Strongest first, each name once.
  String o = "{\"nets\":[";
  String seen = "\n";
  bool first = true;
  for (int k = 0; k < n; k++) {
    int best = -1;
    for (int i = 0; i < n; i++) {
      String s = WiFi.SSID(i);
      if (!s.length() || seen.indexOf("\n" + s + "\n") >= 0) continue;
      if (best < 0 || WiFi.RSSI(i) > WiFi.RSSI(best)) best = i;
    }
    if (best < 0) break;
    String s = WiFi.SSID(best);
    seen += s + "\n";
    if (!first) o += ',';
    first = false;
    addJsonString(o, s.c_str());
  }
  o += "]}";
  WiFi.scanDelete();
  sendJson(200, o);
}

static void handleNotFound() {
  // While the setup network is on, every address leads to the setup page (so iPads show it).
  if (setupNetworkOn && server.client().localIP() == WiFi.softAPIP()) {
    server.sendHeader("Location", "http://" + WiFi.softAPIP().toString() + "/", true);
    server.send(302, "text/plain", "");
    return;
  }
  sendError(404, "Not found");
}

static void setupRoutes() {
  const char *headers[] = {"X-Polyforge"};
  server.collectHeaders(headers, 1);
  server.on("/", HTTP_GET, []() {
    if (viaSetupNetwork() || WiFi.status() != WL_CONNECTED) {
      sendPage(SETUP_PAGE);
      return;
    }
    String page = BOOT_PAGE;
    page.replace("%APP%", APP_URL);
    server.sendHeader("Cache-Control", "no-store");
    server.send(200, "text/html; charset=utf-8", page);
  });
  server.on("/setup", HTTP_GET, []() { sendPage(SETUP_PAGE); });
  server.on("/api/info", HTTP_GET, handleInfo);
  server.on("/api/state", HTTP_GET, handleState);
  server.on("/api/cmd", HTTP_POST, handleCommand);
  server.on("/api/program", HTTP_GET, []() {
    server.sendHeader("Cache-Control", "no-store");
    server.send(200, "text/plain; charset=utf-8", programText);
  });
  server.on("/api/program", HTTP_POST, handleProgramUpload);
  server.on("/api/run", HTTP_POST, handleRun);
  server.on("/api/reset", HTTP_POST, handleReset);
  server.on("/api/update", HTTP_POST, handleUpdateDone, handleUpdateData);
  server.on("/api/wifi", HTTP_GET, handleWifiStatus);
  server.on("/api/wifi", HTTP_POST, handleWifiSave);
  server.on("/api/scan", HTTP_GET, handleScan);
  server.on("/api/restart", HTTP_POST, []() {
    if (!fromApp()) return;
    sendJson(200, "{\"ok\":true}");
    restartAt = millis() + 300;
  });
  server.onNotFound(handleNotFound);
}

// ----------------------------------------------------------------------------------------------

void setup() {
  Serial.begin(115200);
  delay(50);
  Serial.println("\nPolyforge ESP32 " PF_VERSION);
#ifdef PF_BOOT_PIN
  pinMode(PF_BOOT_PIN, INPUT_PULLUP);
#endif
  prefs.begin("polyforge", false);
  devName = cleanName(prefs.getString("name", "polyforge"));
  wifiSsid = prefs.getString("ssid", "");
  wifiPass = prefs.getString("pass", "");

  loadProgram();  // a saved program starts right away, with or without Wi-Fi

  WiFi.setHostname(devName.c_str());
  WiFi.mode(WIFI_STA);
  if (wifiSsid.length()) {
    WiFi.setAutoReconnect(true);
    WiFi.begin(wifiSsid.c_str(), wifiPass.c_str());
    disconnectedSince = millis() | 1;
  } else {
    startSetupNetwork();
  }
  setupRoutes();
  server.begin();
}

void loop() {
  server.handleClient();
  if (setupNetworkOn) dns.processNextRequest();
  runner.step(64);
  stopFinishedTones();
  manageWifi();
#ifdef PF_BOOT_PIN
  checkBootButton();
#endif
  if (restartAt && (int32_t)(millis() - restartAt) >= 0) ESP.restart();
  delay(1);
}

// Tests the step language (parser and runner) on a computer, with pretend hardware.
//   g++ -std=c++17 -Wall -Wextra -o lang_test esp32/test/lang_test.cpp && ./lang_test esp32/examples

#include "../PolyforgeESP32/pf_lang.h"

#include <dirent.h>

#include <fstream>
#include <iostream>
#include <sstream>
#include <string>
#include <vector>

// --- Pretend hardware --------------------------------------------------------------------------

static uint32_t clockMs = 0;
static int outputs[64];
static int levels[64];
static bool levelSet[64];
static int digitalIn[64];
static int analogIn[64];
static std::vector<std::string> logs;
static std::vector<std::string> tones;
static int stoppedCount = 0;
static uint32_t rnd = 1;

namespace pf {
bool pinOk(int pin, uint8_t use) {
  static const int outs[] = {2, 4, 5, 12, 13, 14, 15, 16, 17, 18, 19, 21, 22, 23, 25, 26, 27, 32, 33};
  static const int ins[] = {34, 35, 36, 39};
  static const int ans[] = {32, 33, 34, 35, 36, 39};
  if (use == USE_ANALOG) {
    for (int p : ans)
      if (p == pin) return true;
    return false;
  }
  for (int p : outs)
    if (p == pin) return true;
  if (use == USE_IN)
    for (int p : ins)
      if (p == pin) return true;
  return false;
}
void hwOutput(int pin, int how) {
  outputs[pin] = how == 2 ? !outputs[pin] : how;
}
void hwPwm(int pin, int percent) {
  levels[pin] = percent;
  levelSet[pin] = true;
}
void hwServo(int pin, int degrees) {
  levels[pin] = degrees;
  levelSet[pin] = true;
}
int hwLevel(int pin, bool) {
  return levelSet[pin] ? levels[pin] : -1;
}
void hwTone(int pin, int hz, uint32_t ms) {
  tones.push_back(std::to_string(pin) + ":" + std::to_string(hz) + ":" + std::to_string(ms));
}
int hwDigital(int pin) {
  return digitalIn[pin];
}
int hwAnalog(int pin) {
  return analogIn[pin];
}
uint32_t hwMillis() {
  return clockMs;
}
uint32_t hwRandom(uint32_t below) {
  rnd = rnd * 1103515245u + 12345u;
  return (rnd >> 16) % below;
}
void hwLog(const char *text) {
  logs.push_back(text);
}
void hwStopped() {
  stoppedCount++;
}
}  // namespace pf

static void reset() {
  clockMs = 0;
  for (int i = 0; i < 64; i++) {
    outputs[i] = 0;
    levels[i] = 0;
    levelSet[i] = false;
    digitalIn[i] = 1;
    analogIn[i] = 0;
  }
  logs.clear();
  tones.clear();
  stoppedCount = 0;
}

// --- Test helpers ------------------------------------------------------------------------------

static int failures = 0;
static int checks = 0;

#define CHECK(cond)                                                              \
  do {                                                                           \
    checks++;                                                                    \
    if (!(cond)) {                                                               \
      failures++;                                                                \
      std::cerr << __FILE__ << ":" << __LINE__ << ": failed: " #cond << "\n"; \
    }                                                                            \
  } while (0)

static pf::Program prog;
static pf::Runner runner(prog);

static bool load(const char *src, std::string *error = nullptr, bool live = false) {
  char err[96];
  bool ok = pf::parse(src, prog, err, sizeof(err), live);
  if (error) *error = err;
  if (ok) runner.start();
  return ok;
}

// Advances the pretend clock in 1 ms steps, running the program like the firmware's loop().
static void runFor(uint32_t ms) {
  for (uint32_t i = 0; i < ms; i++) {
    runner.step(64);
    clockMs++;
  }
  runner.step(64);
}

static std::string errorOf(const char *src, bool live = false) {
  std::string e;
  CHECK(!load(src, &e, live));
  return e;
}

// --- Tests -------------------------------------------------------------------------------------

static void blink() {
  reset();
  CHECK(load("# Blink\non 2\nwait 500\noff 2\nwait 500\n"));
  runFor(0);
  CHECK(outputs[2] == 1);
  CHECK(runner.line == 3);
  runFor(499);
  CHECK(outputs[2] == 1);
  runFor(1);
  CHECK(outputs[2] == 0);
  CHECK(runner.line == 5);
  runFor(500);
  CHECK(outputs[2] == 1);  // started again from the top
  CHECK(runner.running);
}

static void repeats() {
  reset();
  CHECK(load("repeat 3\n  toggle 2\n  log x\nend\nstop\n"));
  runFor(5);
  CHECK(logs.size() == 3);
  CHECK(outputs[2] == 1);
  CHECK(!runner.running);
  CHECK(stoppedCount == 1);

  reset();
  CHECK(load("repeat 2\n  repeat 3\n    log in\n  end\n  log out\nend\nstop"));
  runFor(5);
  CHECK(logs.size() == 8);
  CHECK(logs[3] == "out");

  reset();
  CHECK(load("forever\nend"));  // spins without waiting: must not hang
  runFor(3);
  CHECK(runner.running);
}

static void conditions() {
  reset();
  CHECK(load("if 4 low\n  on 2\nelse\n  off 2\nend\nwait 10"));
  digitalIn[4] = 0;
  runFor(0);
  CHECK(outputs[2] == 1);
  CHECK(runner.line == 6);
  digitalIn[4] = 1;
  runFor(10);
  CHECK(outputs[2] == 0);

  reset();
  CHECK(load("if 4 high\n  log yes\nend\nlog after\nstop"));
  digitalIn[4] = 0;
  runFor(1);
  CHECK(logs.size() == 1 && logs[0] == "after");

  reset();
  CHECK(load("wait 4 low\nlog pressed\nstop"));
  runFor(50);
  CHECK(logs.empty());
  CHECK(runner.line == 1);
  digitalIn[4] = 0;
  runFor(1);
  CHECK(logs.size() == 1 && logs[0] == "pressed");

  reset();
  CHECK(load("if analog 34 > 2000\n  on 2\nend\nif analog 34 < 100\n  on 4\nend\nstop"));
  analogIn[34] = 3000;
  runFor(1);
  CHECK(outputs[2] == 1 && outputs[4] == 0);

  reset();
  CHECK(load("repeat 1000\n  if chance 30\n    log hit\n  end\nend\nstop"));
  runFor(100);
  CHECK(logs.size() > 200 && logs.size() < 400);
}

static void outputsAndTime() {
  reset();
  CHECK(load("map 34 servo 13\nmap 35 pwm 5\nstop"));
  analogIn[34] = 4095;
  analogIn[35] = 2048;
  runFor(1);
  CHECK(levels[13] == 180);
  CHECK(levels[5] == 50);

  reset();
  CHECK(load("servo 13 0\nservo 13 180 1000\nlog done\nstop"));
  runFor(500);
  CHECK(levels[13] == 90);
  CHECK(logs.empty());
  runFor(500);
  CHECK(levels[13] == 180);
  CHECK(logs.size() == 1);

  reset();
  CHECK(load("pwm 5 100 300\nlog done\nstop"));  // no known start: jumps there, still waits
  runFor(1);
  CHECK(levels[5] == 100);
  CHECK(logs.empty());
  runFor(300);
  CHECK(logs.size() == 1);

  reset();
  CHECK(load("tone 25 440 200\ntone 25 0 100\nlog done\nstop"));
  runFor(199);
  CHECK(tones.size() == 1 && tones[0] == "25:440:200");
  CHECK(logs.empty());
  runFor(101);
  CHECK(logs.size() == 1);

  reset();
  CHECK(load("log Hello   world  \nstop"));
  runFor(1);
  CHECK(logs.size() == 1 && logs[0] == "Hello   world");
}

static void mistakes() {
  CHECK(errorOf("on 34") == "Line 1: pin 34 can't be an output");
  CHECK(errorOf("on 2\nrepeat 2\non 2") == "Line 2: repeat needs an end");
  CHECK(errorOf("else") == "Line 1: else without if");
  CHECK(errorOf("end") == "Line 1: end without repeat, forever or if");
  CHECK(errorOf("on 2\n\nblink 2") == "Line 3: unknown step \"blink\"");
  CHECK(errorOf("wait 4 maybe").find("Line 1: expected a condition") == 0);
  CHECK(errorOf("servo 13 200") == "Line 1: servo angles go from 0 to 180");
  CHECK(errorOf("if analog 4 > 10\nend") == "Line 1: pin 4 can't be a sensor input");
  CHECK(errorOf("wait chance 5") == "Line 1: wait can't use chance");
  CHECK(errorOf("if 2 low\nelse\nelse\nend") == "Line 3: else without if");
  CHECK(errorOf("repeat 0\nend") == "Line 1: expected: repeat <times>");
  std::string deep;
  for (int i = 0; i < 9; i++) deep += "forever\n";
  CHECK(errorOf(deep.c_str()) == "Line 9: too many blocks inside each other");
  std::string longProgram;
  for (int i = 0; i < pf::MAX_OPS + 1; i++) longProgram += "on 2\n";
  CHECK(errorOf(longProgram.c_str()) == "Line 513: the program is too long");
}

static void live() {
  reset();
  std::string e;
  CHECK(load("on 2\npwm 5 30\nservo 13 45\ntone 25 880 100", &e, true));
  pf::runNow(prog);
  CHECK(outputs[2] == 1 && levels[5] == 30 && levels[13] == 45);
  CHECK(tones.size() == 1 && tones[0] == "25:880:100");
  CHECK(errorOf("wait 100", true) == "Line 1: only on, off, toggle, pwm, servo and tone work here");
  CHECK(errorOf("servo 13 90 500", true) == "Line 1: a time is not possible here");
}

static void examples(const char *dir) {
  DIR *d = opendir(dir);
  if (!d) {
    std::cerr << "no examples folder: " << dir << "\n";
    failures++;
    return;
  }
  int count = 0;
  while (dirent *f = readdir(d)) {
    std::string name = f->d_name;
    if (name.size() < 4 || name.substr(name.size() - 3) != ".pf") continue;
    std::ifstream in(std::string(dir) + "/" + name);
    std::stringstream ss;
    ss << in.rdbuf();
    std::string e;
    bool ok = load(ss.str().c_str(), &e);
    if (!ok) std::cerr << name << ": " << e << "\n";
    CHECK(ok);
    reset();
    runFor(2000);  // runs without trouble
    count++;
  }
  closedir(d);
  CHECK(count >= 5);
}

int main(int argc, char **argv) {
  blink();
  repeats();
  conditions();
  outputsAndTime();
  mistakes();
  live();
  if (argc > 1) examples(argv[1]);
  std::cout << checks - failures << "/" << checks << " checks passed\n";
  return failures ? 1 : 0;
}

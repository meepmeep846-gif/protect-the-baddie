// The Polyforge step language: what the app's program editor sends to the ESP32.
//
// A program is plain text, one step per line. The app writes it from its step blocks, and you
// can also type it. Indentation does not matter; '#' starts a comment line.
//
//   on 2                      output pin 2 on (3.3 V)
//   off 2 / toggle 2          output off / switch over
//   pwm 5 40 [ms]             brightness 0-100 %, optionally fading there over ms
//   servo 13 90 [ms]          servo angle 0-180 degrees, optionally moving there over ms
//   tone 25 440 [ms]          buzzer frequency in Hz (0: silent), for ms (waits), or until changed
//   wait 500                  wait 500 milliseconds
//   wait <condition>          wait until the condition is true
//   repeat 3 ... end          the steps in between, 3 times
//   forever ... end           the steps in between, forever
//   if <condition> ... [else ...] end
//   map 34 servo 13           sensor (analog pin 34) sets servo 13; or: map 34 pwm 5
//   log Hello                 show a message in the app
//   stop                      end the program
//
//   conditions: "4 high", "4 low" (a button between pin 4 and GND reads low when pressed),
//               "analog 34 > 2000", "analog 34 < 2000" (0-4095), "chance 30" (percent)
//
// When the last step is done, the program starts again from the top, like Arduino's loop().
//
// This file has no Arduino code in it: the firmware supplies the hardware functions below, and a
// test on a computer supplies pretend ones (see esp32/test).

#pragma once

#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

namespace pf {

enum Use : uint8_t { USE_OUT = 1, USE_IN = 2, USE_ANALOG = 4 };

// --- Hardware, supplied by the firmware -----------------------------------------------------
bool pinOk(int pin, uint8_t use);
void hwOutput(int pin, int how);  // 0 off, 1 on, 2 toggle
void hwPwm(int pin, int percent);
void hwServo(int pin, int degrees);
int hwLevel(int pin, bool servo);  // the last percent / angle set on the pin, -1 if none
void hwTone(int pin, int hz, uint32_t ms);  // ms 0: keep playing
int hwDigital(int pin);
int hwAnalog(int pin);  // 0-4095
uint32_t hwMillis();
uint32_t hwRandom(uint32_t below);
void hwLog(const char *text);
void hwStopped();  // the program ended or was stopped

const int MAX_OPS = 512;
const int MAX_TEXT = 2048;
const int MAX_DEPTH = 8;
const int MAX_LOG = 63;

enum Code : uint8_t {
  OP_OUT,         // pin, a: 0 off / 1 on / 2 toggle
  OP_PWM,         // pin, a: percent, b: fade ms
  OP_SERVO,       // pin, a: degrees, b: move ms
  OP_TONE,        // pin, a: Hz, b: ms
  OP_WAIT,        // a: ms
  OP_WAIT_UNTIL,  // condition
  OP_JUMP,        // target
  OP_UNLESS,      // condition, target: jump when it is false
  OP_COUNT,       // slot, a: count
  OP_LOOP,        // slot, target: count down; jump back while above zero
  OP_MAP,         // pin: analog input, kind: 0 pwm / 1 servo, a: output pin
  OP_LOG,         // a: offset in the text
  OP_STOP,
};

enum Cond : uint8_t { C_HIGH, C_LOW, C_ABOVE, C_BELOW, C_CHANCE };

struct Op {
  uint8_t code;
  uint8_t pin;
  uint8_t kind;  // condition, or map kind
  uint8_t slot;
  int32_t a;
  int32_t b;
  int16_t target;
  uint16_t line;  // the program line it came from (for the app's highlight)
};

struct Program {
  Op ops[MAX_OPS];
  int count = 0;
  char text[MAX_TEXT];
  int textLen = 0;
  void clear() {
    count = 0;
    textLen = 0;
  }
};

// ----------------------------------------------------------------------------------------------
// Parsing

namespace detail {

const int MAX_TOKENS = 8;

struct Line {
  char buf[160];
  char rest[MAX_LOG + 1];  // the text after the first word (for "log")
  const char *tok[MAX_TOKENS];
  int n = 0;
};

inline bool isSpace(char c) {
  return c == ' ' || c == '\t' || c == '\r';
}

inline void split(const char *src, int len, Line &l) {
  if (len > (int)sizeof(l.buf) - 1) len = sizeof(l.buf) - 1;
  memcpy(l.buf, src, len);
  l.buf[len] = 0;
  l.n = 0;

  const char *r = l.buf;
  while (isSpace(*r)) r++;
  while (*r && !isSpace(*r)) r++;
  while (isSpace(*r)) r++;
  int rl = strlen(r);
  while (rl > 0 && isSpace(r[rl - 1])) rl--;
  if (rl > MAX_LOG) {
    rl = MAX_LOG;
    while (rl > 0 && ((unsigned char)r[rl] & 0xC0) == 0x80) rl--;  // don't cut a letter in two
  }
  memcpy(l.rest, r, rl);
  l.rest[rl] = 0;

  char *p = l.buf;
  while (*p) {
    while (isSpace(*p)) p++;
    if (!*p) break;
    if (l.n < MAX_TOKENS) l.tok[l.n++] = p;
    while (*p && !isSpace(*p)) p++;
    if (*p) *p++ = 0;
  }
}

inline bool eq(const char *a, const char *b) {
  return strcmp(a, b) == 0;
}

inline bool number(const char *s, long lo, long hi, long &out) {
  if (!s || !*s) return false;
  char *end = nullptr;
  long v = strtol(s, &end, 10);
  if (*end || v < lo || v > hi) return false;
  out = v;
  return true;
}

struct Open {
  uint8_t type;  // 0 repeat, 1 forever, 2 if
  uint16_t line;
  int16_t start;
  int16_t unless;
  int16_t elseJump;
  uint8_t slot;
};

struct Parser {
  Program &p;
  char *err;
  size_t errLen;
  bool live;
  Open stack[MAX_DEPTH];
  int depth = 0;
  int repeats = 0;
  int lineNo = 0;

  Parser(Program &prog, char *e, size_t el, bool lv) : p(prog), err(e), errLen(el), live(lv) {}

  bool fail(const char *msg) {
    if (err && errLen) snprintf(err, errLen, "Line %d: %s", lineNo, msg);
    return false;
  }
  bool failPin(long pin, const char *what) {
    char m[64];
    snprintf(m, sizeof(m), "pin %ld can't be %s", pin, what);
    return fail(m);
  }

  Op *emit(uint8_t code) {
    if (p.count >= MAX_OPS) return nullptr;
    Op &o = p.ops[p.count++];
    memset(&o, 0, sizeof(o));
    o.code = code;
    o.line = lineNo;
    return &o;
  }

  bool pin(const char *s, uint8_t use, uint8_t &out) {
    long v;
    if (!number(s, 0, 63, v)) return fail("expected a pin number");
    if (!pinOk(v, use)) {
      return failPin(v, use == USE_OUT ? "an output" : use == USE_ANALOG ? "a sensor input" : "an input");
    }
    out = (uint8_t)v;
    return true;
  }

  // "4 high", "4 low", "analog 34 > 2000", "analog 34 < 2000", "chance 30".
  bool cond(const Line &l, int i, Op &o) {
    int n = l.n - i;
    if (n == 2 && eq(l.tok[i], "chance")) {
      long v;
      if (!number(l.tok[i + 1], 0, 100, v)) return fail("chance needs a percent (0-100)");
      o.kind = C_CHANCE;
      o.a = v;
      return true;
    }
    if (n == 4 && eq(l.tok[i], "analog")) {
      if (!pin(l.tok[i + 1], USE_ANALOG, o.pin)) return false;
      if (eq(l.tok[i + 2], ">")) o.kind = C_ABOVE;
      else if (eq(l.tok[i + 2], "<")) o.kind = C_BELOW;
      else return fail("expected > or <");
      long v;
      if (!number(l.tok[i + 3], 0, 4095, v)) return fail("sensor values go from 0 to 4095");
      o.a = v;
      return true;
    }
    if (n == 2 && (eq(l.tok[i + 1], "high") || eq(l.tok[i + 1], "low"))) {
      if (!pin(l.tok[i], USE_IN, o.pin)) return false;
      o.kind = eq(l.tok[i + 1], "high") ? C_HIGH : C_LOW;
      return true;
    }
    return fail("expected a condition, like \"4 low\" or \"analog 34 > 2000\"");
  }

  bool optionalMs(const Line &l, int i, int32_t &out) {
    out = 0;
    if (l.n <= i) return true;
    long v;
    if (!number(l.tok[i], 0, 86400000L, v)) return fail("expected a time in milliseconds");
    if (v && live) return fail("a time is not possible here");
    out = v;
    return true;
  }

  bool line(const Line &l) {
    if (l.n == 0 || l.tok[0][0] == '#' || (l.tok[0][0] == '/' && l.tok[0][1] == '/')) return true;
    const char *w = l.tok[0];
    bool control = eq(w, "wait") || eq(w, "repeat") || eq(w, "forever") || eq(w, "if") || eq(w, "else") ||
                   eq(w, "end") || eq(w, "map") || eq(w, "log") || eq(w, "stop");
    if (live && control) return fail("only on, off, toggle, pwm, servo and tone work here");
    Op *o = nullptr;
    long v;

    if (eq(w, "on") || eq(w, "off") || eq(w, "toggle")) {
      if (l.n != 2) return fail("expected: on <pin>");
      if (!(o = emit(OP_OUT))) return fail("the program is too long");
      o->a = eq(w, "off") ? 0 : eq(w, "on") ? 1 : 2;
      return pin(l.tok[1], USE_OUT, o->pin);
    }
    if (eq(w, "pwm") || eq(w, "servo")) {
      bool servo = eq(w, "servo");
      if (l.n < 3 || l.n > 4) return fail(servo ? "expected: servo <pin> <degrees> [ms]" : "expected: pwm <pin> <percent> [ms]");
      if (!(o = emit(servo ? OP_SERVO : OP_PWM))) return fail("the program is too long");
      if (!pin(l.tok[1], USE_OUT, o->pin)) return false;
      if (!number(l.tok[2], 0, servo ? 180 : 100, v)) return fail(servo ? "servo angles go from 0 to 180" : "brightness goes from 0 to 100");
      o->a = v;
      return optionalMs(l, 3, o->b);
    }
    if (eq(w, "tone")) {
      if (l.n < 3 || l.n > 4) return fail("expected: tone <pin> <Hz> [ms]");
      if (!(o = emit(OP_TONE))) return fail("the program is too long");
      if (!pin(l.tok[1], USE_OUT, o->pin)) return false;
      if (!number(l.tok[2], 0, 20000, v)) return fail("tones go from 0 to 20000 Hz");
      o->a = v;
      if (l.n == 4) {
        if (!number(l.tok[3], 0, 86400000L, v)) return fail("expected a time in milliseconds");
        o->b = v;
      }
      return true;
    }
    if (eq(w, "wait")) {
      if (l.n == 2) {
        if (!number(l.tok[1], 0, 86400000L, v)) return fail("expected a time in milliseconds");
        if (!(o = emit(OP_WAIT))) return fail("the program is too long");
        o->a = v;
        return true;
      }
      if (!(o = emit(OP_WAIT_UNTIL))) return fail("the program is too long");
      if (!cond(l, 1, *o)) return false;
      if (o->kind == C_CHANCE) return fail("wait can't use chance");
      return true;
    }
    if (eq(w, "repeat") || eq(w, "forever") || eq(w, "if")) {
      if (depth >= MAX_DEPTH) return fail("too many blocks inside each other");
      Open &b = stack[depth];
      b.line = lineNo;
      b.elseJump = -1;
      b.unless = -1;
      if (eq(w, "repeat")) {
        if (l.n != 2 || !number(l.tok[1], 1, 1000000L, v)) return fail("expected: repeat <times>");
        if (!(o = emit(OP_COUNT))) return fail("the program is too long");
        o->a = v;
        o->slot = repeats;
        b.type = 0;
        b.slot = repeats++;
      } else if (eq(w, "forever")) {
        if (l.n != 1) return fail("expected: forever");
        b.type = 1;
      } else {
        if (!(o = emit(OP_UNLESS))) return fail("the program is too long");
        if (!cond(l, 1, *o)) return false;
        b.type = 2;
        b.unless = p.count - 1;
      }
      b.start = p.count;
      depth++;
      return true;
    }
    if (eq(w, "else")) {
      if (l.n != 1) return fail("expected: else");
      if (!depth || stack[depth - 1].type != 2 || stack[depth - 1].elseJump >= 0) return fail("else without if");
      Open &b = stack[depth - 1];
      if (!(o = emit(OP_JUMP))) return fail("the program is too long");
      o->line = b.line;
      b.elseJump = p.count - 1;
      p.ops[b.unless].target = p.count;
      return true;
    }
    if (eq(w, "end")) {
      if (l.n != 1) return fail("expected: end");
      if (!depth) return fail("end without repeat, forever or if");
      Open &b = stack[--depth];
      if (b.type == 0) {
        if (!(o = emit(OP_LOOP))) return fail("the program is too long");
        o->slot = b.slot;
        o->target = b.start;
        o->line = b.line;
        repeats--;
      } else if (b.type == 1) {
        if (!(o = emit(OP_JUMP))) return fail("the program is too long");
        o->target = b.start;
        o->line = b.line;
      } else if (b.elseJump >= 0) {
        p.ops[b.elseJump].target = p.count;
      } else {
        p.ops[b.unless].target = p.count;
      }
      return true;
    }
    if (eq(w, "map")) {
      if (l.n != 4) return fail("expected: map <sensor pin> pwm|servo <pin>");
      if (!(o = emit(OP_MAP))) return fail("the program is too long");
      if (!pin(l.tok[1], USE_ANALOG, o->pin)) return false;
      if (eq(l.tok[2], "pwm")) o->kind = 0;
      else if (eq(l.tok[2], "servo")) o->kind = 1;
      else return fail("expected pwm or servo");
      uint8_t out;
      if (!pin(l.tok[3], USE_OUT, out)) return false;
      o->a = out;
      return true;
    }
    if (eq(w, "log")) {
      if (!(o = emit(OP_LOG))) return fail("the program is too long");
      const char *t = l.rest;
      int len = strlen(t);
      if (p.textLen + len + 1 > MAX_TEXT) return fail("too many messages");
      o->a = p.textLen;
      memcpy(p.text + p.textLen, t, len);
      p.text[p.textLen + len] = 0;
      p.textLen += len + 1;
      return true;
    }
    if (eq(w, "stop")) {
      if (l.n != 1) return fail("expected: stop");
      if (!emit(OP_STOP)) return fail("the program is too long");
      return true;
    }
    char m[48];
    snprintf(m, sizeof(m), "unknown step \"%.20s\"", w);
    return fail(m);
  }
};

}  // namespace detail

// Turns program text into steps. On a mistake it returns false and says why (and on which line)
// in `err`. `live` allows only steps that act at once (on, off, toggle, pwm, servo, tone).
inline bool parse(const char *src, Program &out, char *err, size_t errLen, bool live = false) {
  out.clear();
  if (err && errLen) err[0] = 0;
  detail::Parser ps(out, err, errLen, live);
  detail::Line l;
  const char *s = src;
  while (*s) {
    const char *e = s;
    while (*e && *e != '\n') e++;
    ps.lineNo++;
    detail::split(s, e - s, l);
    if (!ps.line(l)) return false;
    s = *e ? e + 1 : e;
  }
  if (ps.depth) {
    ps.lineNo = ps.stack[ps.depth - 1].line;
    const char *what[] = {"repeat", "forever", "if"};
    char m[48];
    snprintf(m, sizeof(m), "%s needs an end", what[ps.stack[ps.depth - 1].type]);
    return ps.fail(m);
  }
  return true;
}

// ----------------------------------------------------------------------------------------------
// Running

struct Runner {
  Program *p;
  bool running = false;
  int pc = 0;
  int line = 0;  // the line of the step running (or waiting) now
  uint8_t state = 0;  // 0 ready, 1 waiting for time, 2 moving a servo / fading
  uint32_t t0 = 0;
  uint32_t dur = 0;
  int rampPin = 0, rampFrom = 0, rampTo = 0;
  bool rampServo = false;
  int32_t counters[MAX_DEPTH];

  explicit Runner(Program &prog) : p(&prog) {}

  void start() {
    pc = 0;
    state = 0;
    line = 0;
    running = p->count > 0;
  }

  void stop() {
    bool was = running;
    running = false;
    state = 0;
    if (was) hwStopped();
  }

  bool test(const Op &o) {
    switch (o.kind) {
      case C_HIGH: return hwDigital(o.pin) != 0;
      case C_LOW: return hwDigital(o.pin) == 0;
      case C_ABOVE: return hwAnalog(o.pin) > o.a;
      case C_BELOW: return hwAnalog(o.pin) < o.a;
      default: return (int32_t)hwRandom(100) < o.a;
    }
  }

  // Runs steps until one has to wait, or `budget` steps ran (so the web server keeps working).
  void step(int budget) {
    while (running && budget-- > 0) {
      if (state == 1) {
        if (hwMillis() - t0 < dur) return;
        state = 0;
      } else if (state == 2) {
        uint32_t e = hwMillis() - t0;
        int v = e >= dur ? rampTo : rampFrom + (int)((int64_t)(rampTo - rampFrom) * (int64_t)e / (int64_t)dur);
        if (rampServo) hwServo(rampPin, v);
        else hwPwm(rampPin, v);
        if (e < dur) return;
        state = 0;
      }
      if (pc >= p->count) pc = 0;  // the end: start again from the top
      const Op &o = p->ops[pc++];
      line = o.line;
      switch (o.code) {
        case OP_OUT: hwOutput(o.pin, o.a); break;
        case OP_PWM:
        case OP_SERVO: {
          bool servo = o.code == OP_SERVO;
          int from = hwLevel(o.pin, servo);
          if (o.b > 0 && from >= 0 && from != o.a) {
            rampPin = o.pin;
            rampFrom = from;
            rampTo = o.a;
            rampServo = servo;
            t0 = hwMillis();
            dur = o.b;
            state = 2;
          } else {
            if (servo) hwServo(o.pin, o.a);
            else hwPwm(o.pin, o.a);
            if (o.b > 0) {  // nothing to move: still take the time
              t0 = hwMillis();
              dur = o.b;
              state = 1;
            }
          }
          break;
        }
        case OP_TONE:
          hwTone(o.pin, o.a, o.b);
          if (o.b > 0) {
            t0 = hwMillis();
            dur = o.b;
            state = 1;
          }
          break;
        case OP_WAIT:
          t0 = hwMillis();
          dur = o.a;
          state = 1;
          break;
        case OP_WAIT_UNTIL:
          if (!test(o)) {
            pc--;  // try again next time
            return;
          }
          break;
        case OP_JUMP: pc = o.target; break;
        case OP_UNLESS:
          if (!test(o)) pc = o.target;
          break;
        case OP_COUNT: counters[o.slot] = o.a; break;
        case OP_LOOP:
          if (--counters[o.slot] > 0) pc = o.target;
          break;
        case OP_MAP: {
          int v = hwAnalog(o.pin);
          if (o.kind) hwServo(o.a, v * 180 / 4095);
          else hwPwm(o.a, v * 100 / 4095);
          break;
        }
        case OP_LOG: hwLog(p->text + o.a); break;
        case OP_STOP: stop(); return;
      }
    }
  }
};

// Does a live program (see `parse`) at once. Tones with a time stop by themselves.
inline void runNow(const Program &live) {
  for (int i = 0; i < live.count; i++) {
    const Op &o = live.ops[i];
    switch (o.code) {
      case OP_OUT: hwOutput(o.pin, o.a); break;
      case OP_PWM: hwPwm(o.pin, o.a); break;
      case OP_SERVO: hwServo(o.pin, o.a); break;
      case OP_TONE: hwTone(o.pin, o.a, o.b); break;
      default: break;
    }
  }
}

}  // namespace pf

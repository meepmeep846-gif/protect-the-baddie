//! ESP32 programs: the steps the app's program editor shows, and the text the ESP32 runs.
//!
//! The text format is the same as the one the firmware reads (see
//! `esp32/PolyforgeESP32/pf_lang.h`): one step per line, blocks end with `end`.

use serde::{Deserialize, Serialize};

/// What an `if` or a `wait until` checks.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub enum Cond {
    /// A digital input reads high (3.3 V).
    High(u8),
    /// A digital input reads low (0 V): a button to GND is pressed.
    Low(u8),
    /// A sensor (analog input, 0-4095) reads more than the value.
    Above(u8, u16),
    /// A sensor reads less than the value.
    Below(u8, u16),
    /// True this percent of the time.
    Chance(u8),
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub enum MapTo {
    Pwm,
    Servo,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub enum Step {
    On(u8),
    Off(u8),
    Toggle(u8),
    /// Brightness in percent, reached over `ms` (0: at once).
    Pwm {
        pin: u8,
        percent: u8,
        ms: u32,
    },
    /// Servo angle in degrees, reached over `ms` (0: at once).
    Servo {
        pin: u8,
        degrees: u8,
        ms: u32,
    },
    /// A tone (0 Hz: silence) for `ms`, then silence; `ms` 0 keeps it playing.
    Tone {
        pin: u8,
        hz: u16,
        ms: u32,
    },
    Wait(u32),
    WaitUntil(Cond),
    Repeat(u32, Vec<Step>),
    Forever(Vec<Step>),
    If {
        cond: Cond,
        then: Vec<Step>,
        otherwise: Option<Vec<Step>>,
    },
    /// A sensor's value sets a servo angle or a brightness.
    Map {
        sensor: u8,
        to: MapTo,
        pin: u8,
    },
    Log(String),
    Stop,
}

pub const MAX_LOG: usize = 60;
pub const MAX_WAIT_MS: u32 = 86_400_000;

impl Step {
    /// Program lines this step takes (blocks include their `else` and `end` lines).
    pub fn lines(&self) -> usize {
        match self {
            Step::Repeat(_, body) | Step::Forever(body) => 2 + count_lines(body),
            Step::If {
                then, otherwise, ..
            } => 2 + count_lines(then) + otherwise.as_ref().map_or(0, |o| 1 + count_lines(o)),
            _ => 1,
        }
    }
}

pub fn count_lines(steps: &[Step]) -> usize {
    steps.iter().map(Step::lines).sum()
}

fn cond_text(c: &Cond) -> String {
    match *c {
        Cond::High(p) => format!("{p} high"),
        Cond::Low(p) => format!("{p} low"),
        Cond::Above(p, v) => format!("analog {p} > {v}"),
        Cond::Below(p, v) => format!("analog {p} < {v}"),
        Cond::Chance(v) => format!("chance {v}"),
    }
}

fn with_ms(s: String, ms: u32) -> String {
    if ms > 0 {
        format!("{s} {ms}")
    } else {
        s
    }
}

/// Keeps a message on one line and within the length the ESP32 stores.
pub fn clean_log(text: &str) -> String {
    let one_line: String = text
        .chars()
        .map(|c| if c.is_control() { ' ' } else { c })
        .collect();
    let mut out = one_line.trim().to_owned();
    while out.len() > MAX_LOG {
        out.pop();
    }
    out
}

fn write_steps(steps: &[Step], depth: usize, out: &mut String) {
    let pad = "  ".repeat(depth);
    for s in steps {
        let line = match s {
            Step::On(p) => format!("on {p}"),
            Step::Off(p) => format!("off {p}"),
            Step::Toggle(p) => format!("toggle {p}"),
            Step::Pwm { pin, percent, ms } => with_ms(format!("pwm {pin} {percent}"), *ms),
            Step::Servo { pin, degrees, ms } => with_ms(format!("servo {pin} {degrees}"), *ms),
            Step::Tone { pin, hz, ms } => with_ms(format!("tone {pin} {hz}"), *ms),
            Step::Wait(ms) => format!("wait {ms}"),
            Step::WaitUntil(c) => format!("wait {}", cond_text(c)),
            Step::Repeat(n, body) => {
                out.push_str(&format!("{pad}repeat {n}\n"));
                write_steps(body, depth + 1, out);
                "end".to_owned()
            }
            Step::Forever(body) => {
                out.push_str(&format!("{pad}forever\n"));
                write_steps(body, depth + 1, out);
                "end".to_owned()
            }
            Step::If {
                cond,
                then,
                otherwise,
            } => {
                out.push_str(&format!("{pad}if {}\n", cond_text(cond)));
                write_steps(then, depth + 1, out);
                if let Some(o) = otherwise {
                    out.push_str(&format!("{pad}else\n"));
                    write_steps(o, depth + 1, out);
                }
                "end".to_owned()
            }
            Step::Map { sensor, to, pin } => {
                let kind = match to {
                    MapTo::Pwm => "pwm",
                    MapTo::Servo => "servo",
                };
                format!("map {sensor} {kind} {pin}")
            }
            Step::Log(t) => {
                let t = clean_log(t);
                if t.is_empty() {
                    "log".to_owned()
                } else {
                    format!("log {t}")
                }
            }
            Step::Stop => "stop".to_owned(),
        };
        out.push_str(&pad);
        out.push_str(&line);
        out.push('\n');
    }
}

/// The program as text for the ESP32. Step N of the program is on line N (counting from 1,
/// blocks' `else` and `end` lines included), which is how the ESP32 reports where it is.
pub fn to_text(steps: &[Step]) -> String {
    let mut out = String::new();
    write_steps(steps, 0, &mut out);
    out
}

#[derive(Debug, Clone, PartialEq)]
pub struct ParseError {
    pub line: usize,
    pub message: String,
}

impl std::fmt::Display for ParseError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(f, "Line {}: {}", self.line, self.message)
    }
}

enum Open {
    Repeat(u32),
    Forever,
    If(Cond, Option<Vec<Step>>),
}

/// Reads program text (as written by `to_text`, or typed) back into steps.
pub fn parse(text: &str) -> Result<Vec<Step>, ParseError> {
    // Each open block keeps the steps collected so far and how it began.
    let mut stack: Vec<(Open, Vec<Step>, usize)> = Vec::new();
    let mut top: Vec<Step> = Vec::new();

    let err = |line: usize, m: &str| ParseError {
        line,
        message: m.to_owned(),
    };
    fn num<T: std::str::FromStr + PartialOrd>(s: Option<&&str>, lo: T, hi: T) -> Option<T> {
        let v: T = s?.parse().ok()?;
        (v >= lo && v <= hi).then_some(v)
    }
    fn pin(s: Option<&&str>) -> Option<u8> {
        num(s, 0u8, 63u8)
    }
    let cond = |t: &[&str], line: usize| -> Result<Cond, ParseError> {
        match t {
            ["chance", v] => num(Some(v), 0u8, 100u8)
                .map(Cond::Chance)
                .ok_or_else(|| err(line, "chance needs a percent (0-100)")),
            ["analog", p, op, v] => {
                let p = pin(Some(p)).ok_or_else(|| err(line, "expected a pin number"))?;
                let v = num(Some(v), 0u16, 4095u16)
                    .ok_or_else(|| err(line, "sensor values go from 0 to 4095"))?;
                match *op {
                    ">" => Ok(Cond::Above(p, v)),
                    "<" => Ok(Cond::Below(p, v)),
                    _ => Err(err(line, "expected > or <")),
                }
            }
            [p, level @ ("high" | "low")] => {
                let p = pin(Some(p)).ok_or_else(|| err(line, "expected a pin number"))?;
                Ok(if *level == "high" {
                    Cond::High(p)
                } else {
                    Cond::Low(p)
                })
            }
            _ => Err(err(
                line,
                "expected a condition, like \"4 low\" or \"analog 34 > 2000\"",
            )),
        }
    };

    for (index, raw) in text.lines().enumerate() {
        let line_no = index + 1;
        let tokens: Vec<&str> = raw.split_whitespace().collect();
        let Some(&word) = tokens.first() else {
            continue;
        };
        if word.starts_with('#') || word.starts_with("//") {
            continue;
        }
        let l = line_no;
        let current = match stack.last_mut() {
            Some((_, steps, _)) => steps,
            None => &mut top,
        };
        let ms_at = |i: usize| -> Result<u32, ParseError> {
            match tokens.get(i) {
                None => Ok(0),
                Some(t) => num(Some(t), 0u32, MAX_WAIT_MS)
                    .ok_or_else(|| err(l, "expected a time in milliseconds")),
            }
        };
        let out_pin = || pin(tokens.get(1)).ok_or_else(|| err(l, "expected a pin number"));
        match word {
            "on" | "off" | "toggle" => {
                if tokens.len() != 2 {
                    return Err(err(l, "expected: on <pin>"));
                }
                let p = out_pin()?;
                current.push(match word {
                    "on" => Step::On(p),
                    "off" => Step::Off(p),
                    _ => Step::Toggle(p),
                });
            }
            "pwm" | "servo" => {
                let servo = word == "servo";
                if !(3..=4).contains(&tokens.len()) {
                    return Err(err(
                        l,
                        if servo {
                            "expected: servo <pin> <degrees> [ms]"
                        } else {
                            "expected: pwm <pin> <percent> [ms]"
                        },
                    ));
                }
                let p = out_pin()?;
                let v =
                    num(tokens.get(2), 0u8, if servo { 180 } else { 100 }).ok_or_else(|| {
                        err(
                            l,
                            if servo {
                                "servo angles go from 0 to 180"
                            } else {
                                "brightness goes from 0 to 100"
                            },
                        )
                    })?;
                let ms = ms_at(3)?;
                current.push(if servo {
                    Step::Servo {
                        pin: p,
                        degrees: v,
                        ms,
                    }
                } else {
                    Step::Pwm {
                        pin: p,
                        percent: v,
                        ms,
                    }
                });
            }
            "tone" => {
                if !(3..=4).contains(&tokens.len()) {
                    return Err(err(l, "expected: tone <pin> <Hz> [ms]"));
                }
                let p = out_pin()?;
                let hz = num(tokens.get(2), 0u16, 20000u16)
                    .ok_or_else(|| err(l, "tones go from 0 to 20000 Hz"))?;
                current.push(Step::Tone {
                    pin: p,
                    hz,
                    ms: ms_at(3)?,
                });
            }
            "wait" => {
                if tokens.len() == 2 {
                    let ms = num(tokens.get(1), 0u32, MAX_WAIT_MS)
                        .ok_or_else(|| err(l, "expected a time in milliseconds"))?;
                    current.push(Step::Wait(ms));
                } else {
                    let c = cond(&tokens[1..], l)?;
                    if matches!(c, Cond::Chance(_)) {
                        return Err(err(l, "wait can't use chance"));
                    }
                    current.push(Step::WaitUntil(c));
                }
            }
            "repeat" | "forever" | "if" => {
                if stack.len() >= 8 {
                    return Err(err(l, "too many blocks inside each other"));
                }
                let open = match word {
                    "repeat" => {
                        if tokens.len() != 2 {
                            return Err(err(l, "expected: repeat <times>"));
                        }
                        Open::Repeat(
                            num(tokens.get(1), 1u32, 1_000_000u32)
                                .ok_or_else(|| err(l, "expected: repeat <times>"))?,
                        )
                    }
                    "forever" => {
                        if tokens.len() != 1 {
                            return Err(err(l, "expected: forever"));
                        }
                        Open::Forever
                    }
                    _ => Open::If(cond(&tokens[1..], l)?, None),
                };
                stack.push((open, Vec::new(), l));
            }
            "else" => {
                if tokens.len() != 1 {
                    return Err(err(l, "expected: else"));
                }
                match stack.last_mut() {
                    Some((Open::If(_, then @ None), steps, _)) => {
                        *then = Some(std::mem::take(steps));
                    }
                    _ => return Err(err(l, "else without if")),
                }
            }
            "end" => {
                if tokens.len() != 1 {
                    return Err(err(l, "expected: end"));
                }
                let Some((open, steps, _)) = stack.pop() else {
                    return Err(err(l, "end without repeat, forever or if"));
                };
                let step = match open {
                    Open::Repeat(n) => Step::Repeat(n, steps),
                    Open::Forever => Step::Forever(steps),
                    // Before `else`, the collected steps are the "then" part; after it, the
                    // "else" part (the "then" part was moved aside when `else` came).
                    Open::If(c, None) => Step::If {
                        cond: c,
                        then: steps,
                        otherwise: None,
                    },
                    Open::If(c, Some(then)) => Step::If {
                        cond: c,
                        then,
                        otherwise: Some(steps),
                    },
                };
                match stack.last_mut() {
                    Some((_, s, _)) => s.push(step),
                    None => top.push(step),
                }
            }
            "map" => {
                if tokens.len() != 4 {
                    return Err(err(l, "expected: map <sensor pin> pwm|servo <pin>"));
                }
                let sensor = out_pin()?;
                let to = match tokens[2] {
                    "pwm" => MapTo::Pwm,
                    "servo" => MapTo::Servo,
                    _ => return Err(err(l, "expected pwm or servo")),
                };
                let p = pin(tokens.get(3)).ok_or_else(|| err(l, "expected a pin number"))?;
                current.push(Step::Map { sensor, to, pin: p });
            }
            "log" => {
                let rest = raw.trim_start();
                let rest = rest[word.len()..].trim();
                current.push(Step::Log(clean_log(rest)));
            }
            "stop" => {
                if tokens.len() != 1 {
                    return Err(err(l, "expected: stop"));
                }
                current.push(Step::Stop);
            }
            _ => return Err(err(l, &format!("unknown step \"{word}\""))),
        }
    }
    if let Some((open, _, l)) = stack.last() {
        let what = match open {
            Open::Repeat(_) => "repeat",
            Open::Forever => "forever",
            Open::If(..) => "if",
        };
        return Err(err(*l, &format!("{what} needs an end")));
    }
    Ok(top)
}

/// Ready-made programs (the same files the firmware's tests check).
pub const EXAMPLES: &[(&str, &str)] = &[
    ("Blink", include_str!("../esp32/examples/blink.pf")),
    (
        "Button light",
        include_str!("../esp32/examples/button-light.pf"),
    ),
    ("Breathing light", include_str!("../esp32/examples/fade.pf")),
    (
        "Traffic light",
        include_str!("../esp32/examples/traffic-light.pf"),
    ),
    (
        "Servo sweep",
        include_str!("../esp32/examples/servo-sweep.pf"),
    ),
    (
        "Knob turns servo",
        include_str!("../esp32/examples/knob-servo.pf"),
    ),
    (
        "Night light",
        include_str!("../esp32/examples/night-light.pf"),
    ),
    ("Melody", include_str!("../esp32/examples/melody.pf")),
    ("Fireflies", include_str!("../esp32/examples/fireflies.pf")),
];

/// The first comment of an example, which says what it does and how to wire it.
pub fn example_note(text: &str) -> String {
    text.lines()
        .take_while(|l| l.trim_start().starts_with('#'))
        .map(|l| l.trim_start().trim_start_matches('#').trim())
        .collect::<Vec<_>>()
        .join(" ")
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn examples_read_and_write_back_the_same() {
        for (name, text) in EXAMPLES {
            let steps = parse(text).unwrap_or_else(|e| panic!("{name}: {e}"));
            assert!(!steps.is_empty(), "{name}");
            let again = parse(&to_text(&steps)).unwrap();
            assert_eq!(steps, again, "{name}");
            assert!(!example_note(text).is_empty(), "{name}");
        }
    }

    #[test]
    fn every_step_round_trips_and_lines_match() {
        let steps = vec![
            Step::On(2),
            Step::Off(2),
            Step::Toggle(4),
            Step::Pwm {
                pin: 5,
                percent: 40,
                ms: 0,
            },
            Step::Pwm {
                pin: 5,
                percent: 100,
                ms: 1200,
            },
            Step::Servo {
                pin: 13,
                degrees: 90,
                ms: 500,
            },
            Step::Tone {
                pin: 23,
                hz: 440,
                ms: 200,
            },
            Step::Tone {
                pin: 23,
                hz: 0,
                ms: 0,
            },
            Step::Wait(250),
            Step::WaitUntil(Cond::Low(4)),
            Step::Repeat(
                3,
                vec![
                    Step::If {
                        cond: Cond::Above(34, 2000),
                        then: vec![Step::On(2)],
                        otherwise: Some(vec![Step::Off(2), Step::Log("dark".into())]),
                    },
                    Step::If {
                        cond: Cond::Chance(30),
                        then: vec![],
                        otherwise: None,
                    },
                ],
            ),
            Step::Forever(vec![Step::Map {
                sensor: 34,
                to: MapTo::Servo,
                pin: 13,
            }]),
            Step::If {
                cond: Cond::High(4),
                then: vec![],
                otherwise: Some(vec![]),
            },
            Step::WaitUntil(Cond::Below(35, 100)),
            Step::Log("Hello   world".into()),
            Step::Stop,
        ];
        let text = to_text(&steps);
        assert_eq!(parse(&text).unwrap(), steps);
        assert_eq!(text.lines().count(), count_lines(&steps));
        // Lines the ESP32 reports point at the right steps.
        let lines: Vec<&str> = text.lines().collect();
        assert_eq!(lines[10].trim(), "repeat 3");
        assert_eq!(lines[11].trim(), "if analog 34 > 2000");
        assert_eq!(lines[13].trim(), "else");
        assert!(text.contains("\n    off 2\n"));
    }

    #[test]
    fn mistakes_name_the_line() {
        let e = |t: &str| parse(t).unwrap_err().to_string();
        assert_eq!(e("on 2\nrepeat 2\non 2"), "Line 2: repeat needs an end");
        assert_eq!(e("else"), "Line 1: else without if");
        assert_eq!(e("end"), "Line 1: end without repeat, forever or if");
        assert_eq!(e("on 2\n\nblink 2"), "Line 3: unknown step \"blink\"");
        assert_eq!(e("servo 13 200"), "Line 1: servo angles go from 0 to 180");
        assert_eq!(e("wait chance 5"), "Line 1: wait can't use chance");
        assert_eq!(e("if 2 low\nelse\nelse\nend"), "Line 3: else without if");
        assert_eq!(e("repeat 0\nend"), "Line 1: expected: repeat <times>");
    }

    #[test]
    fn logs_stay_on_one_short_line() {
        let long = "x".repeat(100);
        let t = to_text(&[Step::Log(format!("a\nb {long}"))]);
        assert_eq!(t.lines().count(), 1);
        assert!(t.trim_end().len() <= 4 + MAX_LOG);
        assert_eq!(clean_log("  héllo  "), "héllo");
        // Never cut inside a letter.
        let s = clean_log(&"é".repeat(40));
        assert!(s.len() <= MAX_LOG && s.chars().all(|c| c == 'é'));
    }
}

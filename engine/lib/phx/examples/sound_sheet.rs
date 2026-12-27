//! Writes the game's computed sounds as WAV files, with what can be measured about them, so that they can be
//! listened to and checked without the game.
//!
//! ```text
//! cargo run --release -p phx --example sound_sheet -- <folder> [--score <file.lua>] [--game <file.lua>]
//!     [--only <text>]
//! ```
//!
//! Run it in the repository's folder. Every take of every recipe in `Config.Gen.Rulesets.Sound.StandardSounds`
//! becomes `<Name>-<character>[-<take>].wav`; `measurements.json` holds a line for each, and the faults found
//! are printed. `--only` leaves out the sounds whose file name doesn't contain the text.
//!
//! A score puts sounds one after another and over each other, as the game would. It is a Lua file that returns
//! a list of pieces, each a file of its own:
//!
//! ```lua
//! return { { name = "launch", seconds = 9, events = {
//!     { sound = "TravelCharge", character = "mass", at = 0 },
//!     { sound = "TravelRun", character = "mass", at = 5, till = 8, rise = 0.5, fade = 0.4,
//!         gain = -3, pitch = { { 0, 0.8 }, { 2, 1 } }, muffle = 900, pan = 0.4 },
//! } } }
//! ```
//!
//! `--game <file.lua>` plays a piece of the game instead: the file runs the game's own sound code, and what
//! that asks of the game's mixer is written as `<name>.wav`. The file returns a list of
//! `{ name, seconds, frame = function(dt) end }`, with the mixer in the global `Rehearsal`. A place is a list of
//! three numbers there, a group its name, and the methods those of `Audio`.

use std::collections::HashMap;
use std::error::Error;
use std::fmt::Write as _;
use std::path::{Path, PathBuf};
use std::sync::Mutex;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::time::Instant;

use mlua::{Lua, Table, UserData, UserDataMethods, Value};
use phx::audio::synth::measure::{BANDS, Report, difference, print};
use phx::audio::synth::{Cooked, Recipe, SAMPLE_RATE, cook, master};
use phx::audio::{MixGroup, Rehearsal, recipe_from_lua, register_lua};
use phx::math::Position;

const RATE: f32 = SAMPLE_RATE as f32;

type Fallible<T> = Result<T, Box<dyn Error>>;

struct Sound {
    name: String,
    character: String,
    recipe: Recipe,
}

/// Every recipe there is, in order of name.
fn sounds(lua: &Lua) -> Fallible<Vec<Sound>> {
    let all: Table = lua
        .load("return require('Config.Gen.Rulesets.Sound.StandardSounds')")
        .eval()?;
    let mut sounds = Vec::new();
    for entry in all.pairs::<String, Table>() {
        let (name, characters) = entry?;
        for entry in characters.pairs::<String, Value>() {
            let (character, value) = entry?;
            let recipe = recipe_from_lua(&format!("{name}.{character}"), value)?;
            sounds.push(Sound {
                name: name.clone(),
                character,
                recipe,
            });
        }
    }
    sounds.sort_by(|a, b| (&a.name, &a.character).cmp(&(&b.name, &b.character)));
    Ok(sounds)
}

fn write_wav(path: &Path, frames: &[[f32; 2]]) -> std::io::Result<()> {
    let bytes = frames.len() as u32 * 4;
    let mut file = Vec::with_capacity(bytes as usize + 44);
    file.extend(b"RIFF");
    file.extend((bytes + 36).to_le_bytes());
    file.extend(b"WAVEfmt ");
    file.extend(16u32.to_le_bytes());
    for value in [1u16, 2] {
        file.extend(value.to_le_bytes());
    }
    file.extend(SAMPLE_RATE.to_le_bytes());
    file.extend((SAMPLE_RATE * 4).to_le_bytes());
    for value in [4u16, 16] {
        file.extend(value.to_le_bytes());
    }
    file.extend(b"data");
    file.extend(bytes.to_le_bytes());
    // Noise of one step before rounding, so that quiet tails end in hiss instead of grit.
    let mut dice = 0x2545_f491u32;
    let mut noise = || {
        dice ^= dice << 13;
        dice ^= dice >> 17;
        dice ^= dice << 5;
        dice as f32 / u32::MAX as f32
    };
    for sample in frames.iter().flatten() {
        let value = (sample * 32_767.0 + noise() - noise()).round();
        file.extend((value.clamp(-32_768.0, 32_767.0) as i16).to_le_bytes());
    }
    std::fs::write(path, file)
}

/// A number or points `{ seconds, value }`, as in a recipe.
fn curve(event: &Table, key: &str, otherwise: f32) -> Fallible<Vec<[f32; 2]>> {
    Ok(match event.get::<Value>(key)? {
        Value::Nil => vec![[0.0, otherwise]],
        Value::Table(points) => points
            .sequence_values::<[f32; 2]>()
            .collect::<mlua::Result<_>>()?,
        _ => vec![[0.0, event.get(key)?]],
    })
}

fn at(points: &[[f32; 2]], t: f32) -> f32 {
    match points.iter().position(|p| p[0] > t) {
        None => points[points.len() - 1][1],
        Some(0) => points[0][1],
        Some(next) => {
            let (a, b) = (points[next - 1], points[next]);
            a[1] + (b[1] - a[1]) * (t - a[0]) / (b[0] - a[0])
        }
    }
}

/// Adds one event of a score to `out`.
fn play(
    event: &Table,
    sounds: &HashMap<String, (f32, Cooked)>,
    out: &mut [[f32; 2]],
) -> Fallible<()> {
    let (name, character): (String, String) = (event.get("sound")?, event.get("character")?);
    let take = match event.get::<Option<u32>>("take")? {
        Some(take) if take > 0 => format!("-{}", take + 1),
        _ => String::new(),
    };
    let key = format!("{name}-{character}{take}");
    let (level, sound) = sounds.get(&key).ok_or(format!("no sound {key}"))?;
    let start = event.get::<f32>("at")?;
    let end = match event.get::<Option<f32>>("till")? {
        Some(till) => till,
        None if sound.looped => out.len() as f32 / RATE,
        None => f32::MAX,
    };
    let (rise, fade) = (
        event.get::<Option<f32>>("rise")?.unwrap_or(0.0),
        event.get::<Option<f32>>("fade")?.unwrap_or(0.05),
    );
    let (gain, pitch) = (curve(event, "gain", 0.0)?, curve(event, "pitch", 1.0)?);
    let muffle = curve(event, "muffle", 20_000.0)?;
    let pan = curve(event, "pan", 0.0)?;

    let len = sound.frames.len();
    let mut from = event.get::<Option<f32>>("from")?.unwrap_or(0.0) * RATE;
    let mut held = [[0.0f32; 2]; 2];
    for (i, out) in out.iter_mut().enumerate().skip((start * RATE) as usize) {
        let t = i as f32 / RATE - start;
        if t + start >= end || (!sound.looped && from as usize + 1 >= len) {
            break;
        }
        let (n, part) = (from as usize, from.fract());
        let (a, b) = (sound.frames[n % len], sound.frames[(n + 1) % len]);
        let edge = (t / rise.max(1e-4))
            .min((end - start - t) / fade.max(1e-4))
            .clamp(0.0, 1.0);
        let gain = 10f32.powf((level + at(&gain, t)) / 20.0) * edge;
        let keep = 1.0 - (-std::f32::consts::TAU * at(&muffle, t) / RATE).exp();
        let pan = at(&pan, t);
        for side in 0..2 {
            let mut x = a[side] + (b[side] - a[side]) * part;
            for held in &mut held {
                held[side] += (x - held[side]) * keep;
                x = held[side];
            }
            let turn = if side == 0 {
                1.0 - pan.max(0.0)
            } else {
                1.0 + pan.min(0.0)
            };
            out[side] += x * gain * turn;
        }
        from += at(&pitch, t);
        if sound.looped && from >= len as f32 {
            from -= len as f32;
        }
    }
    Ok(())
}

fn row(file: &str, report: &Report, faults: &[String], kilobytes: usize) -> String {
    let mut row = format!("  {{\"file\": \"{file}\", \"kilobytes\": {kilobytes}");
    for (name, value) in [
        ("seconds", report.seconds),
        ("loudness", report.loudness),
        ("peak", report.peak),
        ("crest", report.crest),
        ("offset", report.offset),
        ("end", report.end),
        ("attack_ms", report.attack),
        ("fall20", report.fall20),
        ("fall40", report.fall40),
        ("middle_hz", report.middle),
        ("strongest_hz", report.strongest),
        ("small_speaker", report.small_speaker),
        ("mono", report.mono),
        ("seam", report.seam),
        ("seam_level", report.seam_level),
    ] {
        let _ = write!(row, ", \"{name}\": {value:.2}");
    }
    for ((name, ..), share) in BANDS.iter().zip(report.bands) {
        let _ = write!(row, ", \"{name}\": {share:.1}");
    }
    let faults: Vec<String> = faults.iter().map(|fault| format!("\"{fault}\"")).collect();
    let _ = write!(row, ", \"faults\": [{}]}}", faults.join(", "));
    row
}

/// The mixer as Lua sees it.
struct Stage(Rehearsal);

fn group(name: &str) -> mlua::Result<MixGroup> {
    Ok(match name {
        "Music" => MixGroup::Music,
        "Interface" => MixGroup::Interface,
        "Effects" => MixGroup::Effects,
        "Engine" => MixGroup::Engine,
        "Own" => MixGroup::Own,
        "World" => MixGroup::World,
        "Distant" => MixGroup::Distant,
        "Around" => MixGroup::Around,
        _ => return Err(mlua::Error::runtime(format!("no group {name}"))),
    })
}

fn place([x, y, z]: [f64; 3]) -> Position {
    Position::new(x, y, z)
}

type At = [f64; 3];

impl UserData for Stage {
    fn add_methods<M: UserDataMethods<Self>>(methods: &mut M) {
        methods.add_method_mut(
            "emit",
            |_, this, (sound, to, source, at, gain, pitch, reach): (u32, String, u32, At, f32, f32, f32)| {
                this.0
                    .emit(sound, group(&to)?, source, place(at), gain, pitch, reach);
                Ok(())
            },
        );
        methods.add_method_mut(
            "startVoice",
            |_, this, (sound, to, at, gain, pitch, reach): (u32, String, At, f32, f32, f32)| {
                Ok(this
                    .0
                    .start_voice(sound, group(&to)?, place(at), gain, pitch, reach))
            },
        );
        methods.add_method_mut(
            "setVoice",
            |_, this, (voice, at, gain, pitch, muffle): (u32, At, f32, f32, f32)| {
                this.0.set_voice(voice, place(at), gain, pitch, muffle);
                Ok(())
            },
        );
        methods.add_method_mut("stopVoice", |_, this, (voice, fade): (u32, u64)| {
            this.0.stop_voice(voice, fade);
            Ok(())
        });
        methods.add_method_mut(
            "setGroupVolume",
            |_, this, (to, volume, fade): (String, f64, u64)| {
                this.0.set_group_volume(group(&to)?, volume, fade);
                Ok(())
            },
        );
        methods.add_method_mut(
            "setGroupMuffle",
            |_, this, (to, hz, fade): (String, f32, u64)| {
                this.0.set_group_muffle(group(&to)?, hz, fade);
                Ok(())
            },
        );
        methods.add_method_mut(
            "dipMusic",
            |_, this, (db, down, hold, back): (f32, u64, u64, u64)| {
                this.0.dip_music(db, down, hold, back);
                Ok(())
            },
        );
        methods.add_method_mut("setRoom", |_, this, (gain, size, fade): (f32, f32, u64)| {
            this.0.set_room(gain, size, fade);
            Ok(())
        });
        methods.add_method_mut("setDistantSound", |_, this, sound: u32| {
            this.0.set_distant_sound(sound);
            Ok(())
        });
        methods.add_method("getVoiceCount", |_, this, ()| Ok(this.0.voice_count()));
        methods.add_method("hasDevice", |_, _, ()| Ok(true));
        for name in ["setListenerPos", "setListenerRot", "update"] {
            methods.add_method(name, |_, _, _: Value| Ok(()));
        }
    }
}

/// Plays the pieces of a file that runs the game's sound code.
fn rehearse(lua: &Lua, file: &str, folder: &Path) -> Fallible<()> {
    const STEP: f64 = 1.0 / 60.0;
    register_lua(lua)?;
    lua.globals().set("Rehearsal", Stage(Rehearsal::new()?))?;
    let pieces = lua
        .load(std::fs::read_to_string(file)?)
        .set_name(file)
        .eval::<Vec<Table>>()?;
    let progress: mlua::Function = lua.load("return require('SoundBank').progress").eval()?;
    loop {
        let (done, all): (usize, usize) = progress.call(())?;
        if done == all {
            break;
        }
        std::thread::sleep(std::time::Duration::from_millis(50));
    }
    for piece in pieces {
        let (name, seconds): (String, f64) = (piece.get("name")?, piece.get("seconds")?);
        let frame: mlua::Function = piece.get("frame")?;
        let mut out = Vec::new();
        let (mut most, mut spent) = (0, 0.0);
        for _ in 0..(seconds / STEP) as usize {
            frame.call::<()>(STEP)?;
            let stage = lua.globals().get::<mlua::AnyUserData>("Rehearsal")?;
            let mut stage = stage.borrow_mut::<Stage>()?;
            let started = Instant::now();
            stage.0.frame(STEP, &mut out);
            spent += started.elapsed().as_secs_f64();
            most = most.max(stage.0.voice_count());
        }
        let report = Report::new(&Cooked {
            frames: out.clone(),
            looped: false,
        });
        println!(
            "{name}: {seconds} s, {:.1} LUFS, peak {:.1} dB, up to {most} voices, {:.1} % of one core",
            report.loudness,
            report.peak,
            spent / seconds * 100.0
        );
        write_wav(&folder.join(format!("{name}.wav")), &out)?;
    }
    Ok(())
}

fn main() -> Fallible<()> {
    let mut args = std::env::args().skip(1);
    let (mut folder, mut score, mut game, mut only) = (None, None, None, String::new());
    while let Some(arg) = args.next() {
        match arg.as_str() {
            "--score" => score = args.next(),
            "--game" => game = args.next(),
            "--only" => only = args.next().unwrap_or_default(),
            _ => folder = Some(PathBuf::from(arg)),
        }
    }
    let folder = folder.ok_or(
        "usage: sound_sheet <folder> [--score <file.lua>] [--game <file.lua>] [--only <text>]",
    )?;
    std::fs::create_dir_all(&folder)?;

    let lua = Lua::new();
    lua.load("package.path = 'script/?.lua;' .. package.path")
        .exec()?;
    if let Some(game) = game {
        return rehearse(&lua, &game, &folder);
    }
    let sounds = sounds(&lua)?;
    let jobs: Vec<(String, &Sound, u32)> = sounds
        .iter()
        .flat_map(|sound| {
            (0..sound.recipe.takes.max(1)).map(move |take| {
                let number = if take > 0 {
                    format!("-{}", take + 1)
                } else {
                    String::new()
                };
                (
                    format!("{}-{}{number}", sound.name, sound.character),
                    sound,
                    take,
                )
            })
        })
        .filter(|(file, ..)| file.contains(&only))
        .collect();

    let started = Instant::now();
    let next = AtomicUsize::new(0);
    let work = Mutex::new(0.0f32);
    let cooked = Mutex::new(HashMap::new());
    let cores = std::thread::available_parallelism().map_or(2, |n| n.get());
    std::thread::scope(|scope| {
        for _ in 0..(cores / 2).max(1) {
            scope.spawn(|| {
                while let Some((file, sound, take)) = jobs.get(next.fetch_add(1, Ordering::Relaxed))
                {
                    let started = Instant::now();
                    let result = cook(&sound.recipe, *take);
                    *work.lock().unwrap() += started.elapsed().as_secs_f32();
                    match result {
                        Ok(result) => {
                            cooked
                                .lock()
                                .unwrap()
                                .insert(file.clone(), (sound.recipe.level, result));
                        }
                        Err(err) => eprintln!("{file}: {err}"),
                    }
                }
            });
        }
    });
    let cooked = cooked.into_inner()?;
    let bytes: usize = cooked
        .values()
        .map(|(_, sound)| sound.frames.len() * 8)
        .sum();
    println!(
        "{} files, {:.0} s of sound, {:.1} MB in memory, made in {:.2} s ({:.2} s of work)",
        cooked.len(),
        bytes as f32 / 8.0 / RATE,
        bytes as f32 / 1e6,
        started.elapsed().as_secs_f32(),
        work.into_inner()?,
    );

    let mut rows = Vec::new();
    let mut prints = Vec::new();
    for (file, sound, take) in &jobs {
        let Some((_, result)) = cooked.get(file) else {
            continue;
        };
        write_wav(&folder.join(format!("{file}.wav")), &result.frames)?;
        let report = Report::new(result);
        let faults = report.faults(result.looped);
        for fault in &faults {
            println!("{file}: {fault}");
        }
        rows.push(row(file, &report, &faults, result.frames.len() * 8 / 1000));
        prints.push((file, *sound, *take, print(&result.frames)));
    }
    std::fs::write(
        folder.join("measurements.json"),
        format!("[\n{}\n]\n", rows.join(",\n")),
    )?;

    // The nearest other gun of every gun, and how much two takes of one sound differ.
    for (file, sound, take, own) in &prints {
        let others = prints
            .iter()
            .filter(|(_, other, ..)| !std::ptr::eq(*other, *sound));
        let nearest = others
            .filter(|(_, other, take, _)| other.name.starts_with("Gun") && *take == 0)
            .map(|(file, .., print)| (difference(own, print), file))
            .min_by(|a, b| a.0.total_cmp(&b.0));
        if let (true, 0, Some((apart, other))) = (sound.name.starts_with("Gun"), take, nearest) {
            println!("{file}: nearest gun {other}, {apart:.1} dB apart");
        }
        let twin = prints
            .iter()
            .find(|(_, other, n, _)| std::ptr::eq(*other, *sound) && *n == take + 1);
        if let Some((twin, .., print)) = twin {
            println!("{file}: {:.1} dB from {twin}", difference(own, print));
        }
    }

    if let Some(score) = score {
        for piece in lua
            .load(std::fs::read_to_string(score)?)
            .eval::<Vec<Table>>()?
        {
            let (name, seconds): (String, f32) = (piece.get("name")?, piece.get("seconds")?);
            let mut out = vec![[0.0f32; 2]; (seconds * RATE) as usize];
            for event in piece.get::<Vec<Table>>("events")? {
                play(&event, &cooked, &mut out).map_err(|err| format!("{name}: {err}"))?;
            }
            let fade = (0.3 * RATE) as usize;
            let len = out.len();
            for (i, frame) in out[len.saturating_sub(fade)..].iter_mut().enumerate() {
                *frame = frame.map(|s| s * (1.0 - i as f32 / fade as f32));
            }
            let loudness = piece.get::<Option<f32>>("loudness")?.unwrap_or(-16.0);
            master(&mut out, false, loudness, 6.0);
            let report = Report::new(&Cooked {
                frames: out.clone(),
                looped: false,
            });
            println!(
                "{name}: {seconds} s, {:.1} LUFS, peak {:.1} dB",
                report.loudness, report.peak
            );
            write_wav(&folder.join(format!("{name}.wav")), &out)?;
        }
    }
    Ok(())
}

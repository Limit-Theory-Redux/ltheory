//! One sound put together from several recipes: over each other, or one after another.

use std::collections::HashMap;
use std::collections::hash_map::Entry;

use serde::Deserialize;

use super::cook::{Cooked, cook, master};
use super::dsp::{RATE, db_to_gain};
use super::recipe::{MAX_SECONDS, Recipe};

/// A recipe's place in a [`Blend`].
#[derive(Debug, Clone, PartialEq, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Part {
    pub recipe: Recipe,
    /// Seconds from the blend's start.
    #[serde(default)]
    pub at: f32,
    /// In dB.
    #[serde(default)]
    pub gain: f32,
    #[serde(default = "one")]
    pub pitch: f32,
    /// Which take of the recipe; without it the blend's own take.
    pub take: Option<u32>,
    /// The only take of the blend it is in; without it, it is in all of them.
    pub only: Option<u32>,
}

fn one() -> f32 {
    1.0
}

/// Recipes that sound as one, brought to one loudness together.
#[derive(Debug, Clone, PartialEq, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Blend {
    pub parts: Vec<Part>,
    /// How long it is. A blend that isn't looped is as long as its parts without it.
    pub seconds: Option<f32>,
    /// Whether it goes round: what lasts beyond its end goes on at its start, and a looped part fills it.
    #[serde(default)]
    pub looped: bool,
    /// As in a [`Recipe`]; without them those of the first part.
    pub loudness: Option<f32>,
    pub crush: Option<f32>,
    pub level: Option<f32>,
    pub takes: Option<u32>,
}

impl From<Recipe> for Blend {
    fn from(recipe: Recipe) -> Self {
        Self {
            seconds: Some(recipe.seconds),
            looped: recipe.looped,
            loudness: None,
            crush: None,
            level: None,
            takes: None,
            parts: vec![Part {
                recipe,
                at: 0.0,
                gain: 0.0,
                pitch: 1.0,
                take: None,
                only: None,
            }],
        }
    }
}

impl Blend {
    pub fn check(&self) -> Result<(), String> {
        if self.parts.is_empty() {
            return Err("no parts".into());
        }
        for (i, part) in self.parts.iter().enumerate() {
            let named = |err: String| format!("parts[{}]: {err}", i + 1);
            part.recipe.check().map_err(named)?;
            if !(part.at >= 0.0 && part.at.is_finite() && part.gain.is_finite()) {
                return Err(named("at or gain is wrong".into()));
            }
            if !(0.25..=4.0).contains(&part.pitch) {
                return Err(named("pitch must be from 0.25 to 4".into()));
            }
            if part.recipe.looped && !self.looped {
                return Err(named(
                    "a looped recipe never ends, but the blend does".into(),
                ));
            }
        }
        match self.seconds {
            Some(seconds) if !(seconds > 0.0 && seconds <= MAX_SECONDS) => {
                Err(format!("seconds must be above 0 and at most {MAX_SECONDS}"))
            }
            None if self.looped => Err("a looped blend needs seconds".into()),
            _ => match (0..self.takes()).find(|&take| self.parts_of(take).next().is_none()) {
                Some(take) => Err(format!("take {take} has no parts")),
                None => Ok(()),
            },
        }
    }

    fn parts_of(&self, take: u32) -> impl Iterator<Item = &Part> {
        self.parts
            .iter()
            .filter(move |part| part.only.is_none_or(|only| only == take))
    }

    fn first(&self) -> &Recipe {
        &self.parts[0].recipe
    }

    pub fn loudness(&self) -> f32 {
        self.loudness.unwrap_or(self.first().loudness)
    }

    pub fn level(&self) -> f32 {
        self.level.unwrap_or(self.first().level)
    }

    pub fn takes(&self) -> u32 {
        self.takes.unwrap_or(self.first().takes).max(1)
    }

    /// Whether it is no more than one recipe as it is.
    fn plain(&self) -> bool {
        let part = &self.parts[0];
        self.parts.len() == 1
            && self.seconds.is_none_or(|s| s == part.recipe.seconds)
            && (part.at, part.gain, part.pitch) == (0.0, 0.0, 1.0)
            && (part.take, part.only) == (None, None)
            && self.looped == part.recipe.looped
            && self.loudness.is_none()
            && self.crush.is_none()
    }

    /// Makes one take of it. Fails if [`Blend::check`] does.
    pub fn cook(&self, take: u32) -> Result<Cooked, String> {
        self.check()?;
        if self.plain() {
            return cook(self.first(), take);
        }
        let take = take % self.takes();
        let parts: Vec<&Part> = self.parts_of(take).collect();
        // Equal recipes in a row are made once.
        let mut made: HashMap<(usize, u32), Cooked> = HashMap::new();
        let mut sources = Vec::with_capacity(parts.len());
        for part in &parts {
            let same = parts
                .iter()
                .position(|other| other.recipe == part.recipe)
                .unwrap_or(0);
            let key = (same, part.take.unwrap_or(take) % part.recipe.takes.max(1));
            if let Entry::Vacant(place) = made.entry(key) {
                place.insert(cook(&part.recipe, key.1)?);
            }
            sources.push(key);
        }

        let ends = parts.iter().zip(&sources).map(|(part, source)| {
            part.at as f64 * RATE + made[source].frames.len() as f64 / part.pitch as f64
        });
        let len = match self.seconds {
            Some(seconds) => (seconds as f64 * RATE).round(),
            None => ends.fold(0.0, f64::max).min(MAX_SECONDS as f64 * RATE),
        } as usize;
        let mut out = vec![[0.0f32; 2]; len.max(1)];
        for (part, source) in parts.iter().zip(&sources) {
            self.add(part, &made[source], &mut out);
        }
        if !self.looped {
            // What the length cuts off fades instead of ending in a click.
            let fade = (0.05 * RATE) as usize;
            for (i, frame) in out.iter_mut().rev().take(fade).enumerate() {
                *frame = frame.map(|s| s * i as f32 / fade as f32);
            }
        }
        let crush = self.crush.unwrap_or(self.first().crush);
        master(&mut out, self.looped, self.loudness(), crush);
        Ok(Cooked {
            frames: out,
            looped: self.looped,
        })
    }

    fn add(&self, part: &Part, sound: &Cooked, out: &mut [[f32; 2]]) {
        let (len, all) = (out.len(), sound.frames.len());
        let gain = db_to_gain(part.gain);
        let from = (part.at as f64 * RATE) as usize;
        // A lasting part turns whole times in the blend, or its end would not meet its start.
        let (count, step) = if sound.looped {
            let turns = (len as f64 * part.pitch as f64 / all as f64).round();
            (len, all as f64 * turns.max(1.0) / len as f64)
        } else {
            let count = ((all - 1) as f64 / part.pitch as f64) as usize;
            (count, part.pitch as f64)
        };
        for i in 0..count {
            let to = from + i;
            if to >= len && !self.looped {
                break;
            }
            let at = i as f64 * step;
            let (n, share) = (at as usize, at.fract() as f32);
            let (a, b) = (sound.frames[n % all], sound.frames[(n + 1) % all]);
            for side in 0..2 {
                out[to % len][side] += (a[side] + (b[side] - a[side]) * share) * gain;
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::super::measure;
    use super::*;

    fn recipe(code: &str) -> Recipe {
        let lua = mlua::Lua::new();
        let table = lua.load(code).eval().expect("valid Lua");
        crate::audio::recipe_from_lua("test", table).expect("a valid recipe")
    }

    fn shot() -> Recipe {
        recipe(
            "{ seconds = 0.3, takes = 3, loudness = -16, layers = {
                { source = 'noise', envelope = { decay = 0.1 } } } }",
        )
    }

    fn part(recipe: Recipe, at: f32) -> Part {
        Part {
            recipe,
            at,
            gain: 0.0,
            pitch: 1.0,
            take: None,
            only: None,
        }
    }

    fn blend(parts: Vec<Part>, seconds: Option<f32>, looped: bool) -> Blend {
        Blend {
            parts,
            seconds,
            looped,
            loudness: None,
            crush: None,
            level: None,
            takes: None,
        }
    }

    #[test]
    fn one_recipe_stays_as_it_is() {
        let blend = Blend::from(shot());
        assert_eq!(blend.cook(1), cook(&shot(), 1));
        assert_eq!((blend.takes(), blend.loudness()), (3, -16.0));
    }

    #[test]
    fn parts_follow_each_other_and_are_brought_to_one_loudness() {
        let mut blend = blend(vec![part(shot(), 0.0), part(shot(), 0.5)], None, false);
        blend.loudness = Some(-26.0);
        let cooked = blend.cook(0).expect("a blend");
        assert!((cooked.seconds() - 0.8).abs() < 0.01);
        let loudest = |from: f32, to: f32| {
            let at = |s: f32| (s as f64 * RATE) as usize;
            cooked.frames[at(from)..at(to)]
                .iter()
                .fold(0.0f32, |max, f| max.max(f[0].abs()))
        };
        assert!(loudest(0.35, 0.45) == 0.0 && loudest(0.5, 0.6) > 0.01);
        let loudness = measure::loudness(&cooked.frames, false);
        assert!((loudness + 26.0).abs() < 0.5, "{loudness}");
    }

    #[test]
    fn a_part_can_be_in_one_take_only() {
        let versions = [0.1, 0.4].map(|at| Part {
            only: Some((at > 0.2) as u32),
            ..part(shot(), at)
        });
        let mut blend = blend(versions.into(), None, false);
        blend.takes = Some(2);
        let seconds = [0, 1].map(|take| blend.cook(take).expect("a take").seconds());
        assert!((seconds[0] - 0.4).abs() < 0.01 && (seconds[1] - 0.7).abs() < 0.01);
        blend.takes = Some(3);
        assert!(blend.check().unwrap_err().contains("take 2"));
    }

    #[test]
    fn a_burst_goes_round_without_a_seam() {
        let shots = (0..4)
            .map(|i| Part {
                take: Some(i % 3),
                ..part(shot(), i as f32 * 0.1)
            })
            .collect();
        let cooked = blend(shots, Some(0.4), true).cook(0).expect("a burst");
        assert_eq!(cooked.frames.len(), 19_200);
        // The last shot's end is heard over the first: the start is louder than silence at once.
        let power = |frames: &[[f32; 2]]| frames.iter().map(|f| f[0] * f[0]).sum::<f32>();
        let (first, third) = (&cooked.frames[..4800], &cooked.frames[9600..14_400]);
        assert!((0.5..2.0).contains(&(power(first) / power(third))));
    }

    #[test]
    fn a_lasting_part_meets_its_start_again() {
        let hum = recipe(
            "{ seconds = 1, looped = true, layers = { { source = 'tone', hz = 100, wave = 'sine' } } }",
        );
        let mut slower = part(hum.clone(), 0.0);
        slower.pitch = 0.8;
        let cooked = blend(vec![part(hum, 0.0), slower], Some(1.5), true)
            .cook(0)
            .expect("a blend");
        let step = |a: [f32; 2], b: [f32; 2]| (a[0] - b[0]).abs();
        let steps = cooked.frames.windows(2).map(|two| step(two[0], two[1]));
        let most = steps.fold(0.0, f32::max);
        let last = cooked.frames[cooked.frames.len() - 1];
        assert!(step(last, cooked.frames[0]) <= most * 1.05);
    }

    #[test]
    fn mistakes_are_named() {
        assert!(blend(vec![], None, false).check().is_err());
        assert!(blend(vec![part(shot(), 0.0)], None, true).check().is_err());
        let mut wrong = part(shot(), 0.0);
        wrong.pitch = 9.0;
        let err = blend(vec![part(shot(), 0.0), wrong], None, false).check();
        assert!(err.unwrap_err().contains("parts[2]"));
    }
}

//! What a sound is made of, as data.

use serde::Deserialize;

/// A value over a sound's time: a number, or points `{ seconds, value }` in order of time. Before the first
/// point the first value holds, after the last the last.
#[derive(Debug, Clone, PartialEq, Deserialize)]
#[serde(untagged)]
pub enum Curve {
    Fixed(f32),
    Points(Vec<[f32; 2]>),
}

impl Curve {
    /// The value at `t` seconds, on a straight line between two points.
    pub fn at(&self, t: f32) -> f32 {
        self.mix(t, |a, b, x| a + (b - a) * x)
    }

    /// The value at `t` seconds, by equal ratios between two points: for frequencies and rates.
    pub fn ratio_at(&self, t: f32) -> f32 {
        self.mix(t, |a, b, x| {
            if a > 0.0 && b > 0.0 {
                a * (b / a).powf(x)
            } else {
                a + (b - a) * x
            }
        })
    }

    fn mix(&self, t: f32, between: impl Fn(f32, f32, f32) -> f32) -> f32 {
        let points = match self {
            Self::Fixed(value) => return *value,
            Self::Points(points) => points,
        };
        let Some(next) = points.iter().position(|p| p[0] > t) else {
            return points.last().map_or(0.0, |p| p[1]);
        };
        if next == 0 {
            return points[0][1];
        }
        let (a, b) = (points[next - 1], points[next]);
        between(a[1], b[1], (t - a[0]) / (b[0] - a[0]))
    }

    fn check(&self, what: &str) -> Result<(), String> {
        let ok = match self {
            Self::Fixed(value) => value.is_finite(),
            Self::Points(points) => {
                !points.is_empty()
                    && points.iter().all(|p| p[0].is_finite() && p[1].is_finite())
                    && points.windows(2).all(|p| p[0][0] < p[1][0])
            }
        };
        ok.then_some(())
            .ok_or_else(|| format!("{what}: not finite, or its points aren't in order of time"))
    }
}

impl From<f32> for Curve {
    fn from(value: f32) -> Self {
        Self::Fixed(value)
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum SourceKind {
    /// Steady noise of a `colour`.
    Noise,
    /// An oscillator at `hz`, with `wave`, `voices`, `detune` and `fm`.
    Tone,
    /// A pressure wave with a positive phase of `ms`, then a weaker negative one (Friedlander).
    Blast,
    /// Something hits: a push of `ms` contact, with `rough` noise in it. Meant for a `body`.
    Strike,
    /// Regular pushes of `ms` at `rate` a second, each as strong as `pattern` says in turn: a motor.
    Pulses,
    /// Many short grains at random times, `rate` a second on average: sparks, splitting rock, debris. Each is a
    /// knock of a few waves and grit of up to 1.5 `ms`, both around a pitch out of `range`.
    Crackle,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Default, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum Colour {
    White,
    /// 3 dB less for each octave up.
    #[default]
    Pink,
    /// 6 dB less for each octave up.
    Brown,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Default, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum Wave {
    #[default]
    Sine,
    Triangle,
    Saw,
    Square,
    /// A smooth random walk through one value a cycle. For motions; an oscillator plays it as a sine.
    Random,
    /// Short swells with rests between them. For motions; an oscillator plays it as a sine.
    Throb,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum FilterKind {
    Low,
    High,
    Band,
    Notch,
    /// Raises or lowers a band by `db`.
    Bell,
    /// Raises or lowers all below by `db`.
    LowShelf,
    /// Raises or lowers all above by `db`.
    HighShelf,
}

fn default_q() -> f32 {
    0.707
}

#[derive(Debug, Clone, PartialEq, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Filter {
    pub kind: FilterKind,
    pub hz: Curve,
    #[serde(default = "default_q")]
    pub q: f32,
    #[serde(default)]
    pub db: f32,
    /// Runs the filter twice: 24 dB an octave where one run gives 12.
    #[serde(default)]
    pub steep: bool,
    /// Moves `hz`, `depth` in octaves.
    #[serde(default)]
    pub motion: Option<Motion>,
}

/// A repeating movement.
#[derive(Debug, Clone, PartialEq, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Motion {
    /// Turns a second.
    pub rate: Curve,
    pub depth: Curve,
    #[serde(default)]
    pub wave: Wave,
    /// Where in its turn it starts, 0 to 1.
    #[serde(default)]
    pub phase: f32,
}

#[derive(Debug, Clone, PartialEq, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Fm {
    /// The modulator's frequency, in the tone's.
    pub ratio: f32,
    /// How far it bends the tone's phase, in radians.
    pub index: Curve,
}

#[derive(Debug, Clone, PartialEq, Deserialize)]
#[serde(default, deny_unknown_fields)]
pub struct Envelope {
    /// Seconds to full strength.
    pub attack: f32,
    /// Seconds at full strength.
    pub hold: f32,
    /// Seconds from there until it is 60 dB down; none stays at full strength.
    pub decay: Option<f32>,
    /// Seconds of fading out at the layer's end.
    pub release: f32,
}

impl Default for Envelope {
    fn default() -> Self {
        Self {
            attack: 0.0,
            hold: 0.0,
            decay: None,
            release: 0.0,
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Default, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum Shape {
    /// Rounds the peaks: warm weight.
    #[default]
    Tube,
    /// Cuts the peaks off: a hard edge.
    Hard,
    /// Folds the peaks back: metallic growl.
    Fold,
}

#[derive(Debug, Clone, PartialEq, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Drive {
    /// How far the layer's peak goes over the shape's limit.
    pub db: f32,
    #[serde(default)]
    pub shape: Shape,
    /// Pushes the signal off centre, which adds even harmonics (0 to 1).
    #[serde(default)]
    pub bias: f32,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Default, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum BodyKind {
    /// A thick metal plate: many modes, dense towards the top.
    #[default]
    Plate,
    /// A girder or bar: few modes, far apart.
    Beam,
    /// A hull section with ribs: uneven modes from the bottom up.
    Hull,
    /// A hollow vessel: nearly even modes, booming.
    Tank,
}

fn default_modes() -> u32 {
    24
}

fn default_mix() -> f32 {
    1.0
}

/// Something that rings when the layer reaches it: a bank of resonances.
#[derive(Debug, Clone, PartialEq, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Body {
    #[serde(default)]
    pub kind: BodyKind,
    /// Its lowest resonance.
    pub hz: f32,
    #[serde(default = "default_modes")]
    pub modes: u32,
    /// Seconds until the lowest resonance is 60 dB down.
    pub ring: f32,
    /// How much sooner higher resonances die: 0 all alike, 1 in proportion to their frequency.
    #[serde(default)]
    pub damp: f32,
    /// How much weaker each octave up is struck, in dB.
    #[serde(default)]
    pub tilt: f32,
    /// How far each resonance is split into a beating pair, in cents.
    #[serde(default)]
    pub split: f32,
    /// How much of the output is the body, 0 to 1; the rest is the layer as it came.
    #[serde(default = "default_mix")]
    pub mix: f32,
}

#[derive(Debug, Clone, PartialEq, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Layer {
    pub source: SourceKind,
    /// The layer's peak, in dB of the others'.
    #[serde(default)]
    pub gain: Option<Curve>,
    /// Seconds into the sound at which it starts.
    #[serde(default)]
    pub at: f32,
    /// Its length; none lasts until the sound's end, or until it has died away.
    #[serde(default)]
    pub seconds: Option<f32>,

    #[serde(default)]
    pub colour: Colour,
    #[serde(default)]
    pub hz: Option<Curve>,
    #[serde(default)]
    pub wave: Wave,
    /// Oscillators beside each other, spread over `detune` cents.
    #[serde(default)]
    pub voices: Option<u32>,
    #[serde(default)]
    pub detune: f32,
    #[serde(default)]
    pub fm: Option<Fm>,
    /// Moves a tone's pitch, `depth` in semitones.
    #[serde(default)]
    pub vibrato: Option<Motion>,

    /// A blast's positive phase, a strike's or pulse's contact, a grain's length to 60 dB down.
    #[serde(default)]
    pub ms: Option<f32>,
    /// Share of noise in a strike, or of grit in a grain, 0 to 1.
    #[serde(default)]
    pub rough: f32,
    /// A blast or strike comes again: `{ seconds, dB }` each.
    #[serde(default)]
    pub hits: Vec<[f32; 2]>,

    #[serde(default)]
    pub rate: Option<Curve>,
    /// How unevenly pulses come, in shares of the time between two.
    #[serde(default)]
    pub jitter: f32,
    #[serde(default)]
    pub pattern: Vec<f32>,
    /// The lowest and highest pitch of a grain.
    #[serde(default)]
    pub range: Option<[f32; 2]>,
    /// How much weaker the weakest grain is than the strongest, in dB.
    #[serde(default)]
    pub spread: f32,

    #[serde(default)]
    pub filters: Vec<Filter>,
    #[serde(default)]
    pub envelope: Envelope,
    /// Moves the strength, `depth` 0 to 1 (1 down to silence).
    #[serde(default)]
    pub motions: Vec<Motion>,
    #[serde(default)]
    pub drive: Option<Drive>,
    #[serde(default)]
    pub body: Option<Body>,
    /// Filters after saturation and body.
    #[serde(default)]
    pub after: Vec<Filter>,

    /// How different left and right are, 0 to 1.
    #[serde(default)]
    pub width: f32,
    /// -1 left, 1 right.
    #[serde(default)]
    pub pan: f32,
    /// How much of the layer goes into the space, in dB.
    #[serde(default)]
    pub send: f32,
}

/// Where the sound happens.
#[derive(Debug, Clone, PartialEq, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Space {
    /// How far its walls are, in metres: sets when reflections come.
    pub size: f32,
    /// Seconds until the tail is 60 dB down.
    pub seconds: f32,
    /// The tail's treble above this dies three times as fast.
    pub dark: f32,
    /// First reflections and tail, in dB of the dry sound.
    pub early: f32,
    pub late: f32,
}

fn default_loudness() -> f32 {
    -18.0
}

fn default_crush() -> f32 {
    4.0
}

fn default_top() -> f32 {
    9000.0
}

fn default_takes() -> u32 {
    1
}

#[derive(Debug, Clone, PartialEq, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct Recipe {
    pub seconds: f32,
    /// Whether it repeats without a seam.
    #[serde(default)]
    pub looped: bool,
    pub layers: Vec<Layer>,
    #[serde(default)]
    pub space: Option<Space>,
    /// Filters over the whole.
    #[serde(default)]
    pub filters: Vec<Filter>,
    /// Moves the strength of the whole before its saturation, as a machine under changing load does: all its
    /// parts swell together, and grow brighter with it.
    #[serde(default)]
    pub motions: Vec<Motion>,
    /// Saturation over the whole, which binds the layers together.
    #[serde(default)]
    pub drive: Option<Drive>,
    /// Whether left and right may differ in the bass too, as for a place that is all around.
    #[serde(default)]
    pub wide: bool,
    /// Nothing sounds above this.
    #[serde(default = "default_top")]
    pub top: f32,
    /// The loudest 0.4 s, in LUFS.
    #[serde(default = "default_loudness")]
    pub loudness: f32,
    /// The most the limiter takes off the peaks to reach `loudness`, in dB.
    #[serde(default = "default_crush")]
    pub crush: f32,
    #[serde(default)]
    pub seed: u32,
    /// How many different ones are made, for a sound that comes again and again.
    #[serde(default = "default_takes")]
    pub takes: u32,
    /// How loud it plays among the others, in dB.
    #[serde(default)]
    pub level: f32,
}

/// The longest sound a recipe may ask for, in seconds.
pub const MAX_SECONDS: f32 = 30.0;

fn check_filters(filters: &[Filter], what: &str) -> Result<(), String> {
    for (i, filter) in filters.iter().enumerate() {
        let what = format!("{what}[{}]", i + 1);
        filter.hz.check(&format!("{what}.hz"))?;
        if filter.q <= 0.0 {
            return Err(format!("{what}.q must be above 0"));
        }
        if let Some(motion) = &filter.motion {
            check_motion(motion, &format!("{what}.motion"))?;
        }
    }
    Ok(())
}

fn check_motion(motion: &Motion, what: &str) -> Result<(), String> {
    motion.rate.check(&format!("{what}.rate"))?;
    motion.depth.check(&format!("{what}.depth"))
}

impl Layer {
    fn check(&self, what: &str) -> Result<(), String> {
        let needs = |missing: bool, field: &str| {
            if missing {
                Err(format!("{what}.{field} is missing"))
            } else {
                Ok(())
            }
        };
        match self.source {
            SourceKind::Noise => {}
            SourceKind::Tone => needs(self.hz.is_none(), "hz")?,
            SourceKind::Blast | SourceKind::Strike => needs(self.ms.is_none(), "ms")?,
            SourceKind::Pulses => {
                needs(self.ms.is_none(), "ms")?;
                needs(self.rate.is_none(), "rate")?;
            }
            SourceKind::Crackle => {
                needs(self.ms.is_none(), "ms")?;
                needs(self.rate.is_none(), "rate")?;
                needs(self.range.is_none(), "range")?;
            }
        }
        for (curve, name) in [(&self.gain, "gain"), (&self.hz, "hz"), (&self.rate, "rate")] {
            if let Some(curve) = curve {
                curve.check(&format!("{what}.{name}"))?;
            }
        }
        if self.ms.is_some_and(|ms| ms <= 0.0) {
            return Err(format!("{what}.ms must be above 0"));
        }
        if self.at < 0.0 || self.hits.iter().any(|hit| hit[0] < 0.0) {
            return Err(format!("{what} starts before the sound"));
        }
        if let Some(body) = &self.body {
            if body.hz <= 0.0 || body.ring <= 0.0 || body.modes == 0 {
                return Err(format!("{what}.body needs hz, ring and modes above 0"));
            }
        }
        for motion in self.motions.iter().chain(&self.vibrato) {
            check_motion(motion, &format!("{what}.motions"))?;
        }
        check_filters(&self.filters, &format!("{what}.filters"))?;
        check_filters(&self.after, &format!("{what}.after"))
    }
}

impl Recipe {
    /// Says what is wrong with a recipe that can't be cooked.
    pub fn check(&self) -> Result<(), String> {
        if !(self.seconds > 0.0 && self.seconds <= MAX_SECONDS) {
            return Err(format!("seconds must be above 0 and at most {MAX_SECONDS}"));
        }
        if self.layers.is_empty() {
            return Err("no layers".into());
        }
        for (i, layer) in self.layers.iter().enumerate() {
            layer.check(&format!("layers[{}]", i + 1))?;
        }
        if let Some(space) = &self.space {
            if space.size <= 0.0 || space.seconds <= 0.0 || space.dark <= 0.0 {
                return Err("space needs size, seconds and dark above 0".into());
            }
        }
        for motion in &self.motions {
            check_motion(motion, "motions")?;
        }
        check_filters(&self.filters, "filters")
    }
}

use std::borrow::Borrow;
use std::collections::HashMap;
use std::hash::{Hash, Hasher};
use std::rc::Rc;

use glam::Vec2;

use super::{Alignment, font_generation};
use crate::render::{Color, Font, Renderer, TextOutline, UIRenderer};

/// What a text widget that is narrower than its text ends with.
pub const ELLIPSIS: &str = "…";

/// Maximum entries retained in [`FitTextCache`] so transient dynamic strings
/// cannot grow memory without bound.
const MAX_FIT_TEXT_CACHE_ENTRIES: usize = 2048;

trait FitTextKeyLike {
    fn as_tuple(&self) -> (&str, u32, u32, &str);
}

impl PartialEq for dyn FitTextKeyLike + '_ {
    fn eq(&self, other: &Self) -> bool {
        self.as_tuple() == other.as_tuple()
    }
}

impl Eq for dyn FitTextKeyLike + '_ {}

impl Hash for dyn FitTextKeyLike + '_ {
    fn hash<H: Hasher>(&self, state: &mut H) {
        self.as_tuple().hash(state);
    }
}

#[derive(Clone, Debug)]
struct FitTextKey {
    font_name: String,
    font_size_bits: u32,
    width_bits: u32,
    text: String,
}

impl FitTextKeyLike for FitTextKey {
    fn as_tuple(&self) -> (&str, u32, u32, &str) {
        (
            self.font_name.as_str(),
            self.font_size_bits,
            self.width_bits,
            self.text.as_str(),
        )
    }
}

impl PartialEq for FitTextKey {
    fn eq(&self, other: &Self) -> bool {
        self.as_tuple() == other.as_tuple()
    }
}

impl Eq for FitTextKey {}

impl Hash for FitTextKey {
    fn hash<H: Hasher>(&self, state: &mut H) {
        self.as_tuple().hash(state);
    }
}

impl<'a> Borrow<dyn FitTextKeyLike + 'a> for FitTextKey {
    fn borrow(&self) -> &(dyn FitTextKeyLike + 'a) {
        self
    }
}

struct FitTextKeyRef<'a> {
    font_name: &'a str,
    font_size_bits: u32,
    width_bits: u32,
    text: &'a str,
}

impl FitTextKeyLike for FitTextKeyRef<'_> {
    fn as_tuple(&self) -> (&str, u32, u32, &str) {
        (
            self.font_name,
            self.font_size_bits,
            self.width_bits,
            self.text,
        )
    }
}

struct FitTextEntry {
    fitted: Rc<str>,
    last_used_frame: u64,
}

/// Bounded, frame-pruned cache and reusable scratch buffers for [`HmGuiText::fit`].
pub(super) struct FitTextCache {
    entries: HashMap<FitTextKey, FitTextEntry>,
    font_gen: u64,
    scratch_ends: Vec<usize>,
    scratch_buf: String,
    #[cfg(test)]
    hits: usize,
    #[cfg(test)]
    misses: usize,
}

impl Default for FitTextCache {
    fn default() -> Self {
        Self::new()
    }
}

impl FitTextCache {
    pub(super) fn new() -> Self {
        Self {
            entries: HashMap::new(),
            font_gen: font_generation(),
            scratch_ends: Vec::new(),
            scratch_buf: String::new(),
            #[cfg(test)]
            hits: 0,
            #[cfg(test)]
            misses: 0,
        }
    }

    pub(super) fn get_or_fit(
        &mut self,
        font: &Font,
        r: &mut Renderer,
        text: &str,
        width: f32,
        frame_index: u64,
    ) -> Rc<str> {
        self.get_or_fit_at(font_generation(), font, r, text, width, frame_index)
    }

    /// [`Self::get_or_fit`] with the fonts as of generation `gen_now`. The
    /// counter is the whole process's, so tests that count entries pass their
    /// own: another test loading a font would empty the cache under them.
    fn get_or_fit_at(
        &mut self,
        gen_now: u64,
        font: &Font,
        r: &mut Renderer,
        text: &str,
        width: f32,
        frame_index: u64,
    ) -> Rc<str> {
        if self.font_gen != gen_now {
            self.entries.clear();
            self.font_gen = gen_now;
        }

        let font_size_bits = normalize_f32_bits(font.size());
        let width_bits = normalize_f32_bits(width);

        {
            let font_name = font.name_ref();
            let key_ref = FitTextKeyRef {
                font_name: &font_name,
                font_size_bits,
                width_bits,
                text,
            };
            if let Some(entry) = self.entries.get_mut(&key_ref as &dyn FitTextKeyLike) {
                entry.last_used_frame = frame_index;
                #[cfg(test)]
                {
                    self.hits += 1;
                }
                return Rc::clone(&entry.fitted);
            }
        }

        #[cfg(test)]
        {
            self.misses += 1;
        }

        fit_text_into_scratch(
            text,
            width,
            |s| font.get_size2(r, s).x as f32,
            &mut self.scratch_ends,
            &mut self.scratch_buf,
        );
        let fitted: Rc<str> = Rc::from(self.scratch_buf.as_str());

        if self.entries.len() >= MAX_FIT_TEXT_CACHE_ENTRIES {
            // Evict entries not used in the current frame first; if still full,
            // drop the cache rather than exceeding the bound.
            self.entries
                .retain(|_, entry| entry.last_used_frame == frame_index);
            if self.entries.len() >= MAX_FIT_TEXT_CACHE_ENTRIES {
                self.entries.clear();
            }
        }

        let key = FitTextKey {
            font_name: font.name_ref().to_owned(),
            font_size_bits,
            width_bits,
            text: text.to_owned(),
        };
        self.entries.insert(
            key,
            FitTextEntry {
                fitted: Rc::clone(&fitted),
                last_used_frame: frame_index,
            },
        );
        fitted
    }

    pub(super) fn prune(&mut self, frame_index: u64, grace_frames: u64) {
        self.entries
            .retain(|_, entry| frame_index.saturating_sub(entry.last_used_frame) <= grace_frames);
    }

    #[cfg(test)]
    pub(super) fn len(&self) -> usize {
        self.entries.len()
    }

    #[cfg(test)]
    pub(super) fn stats(&self) -> (usize, usize) {
        (self.hits, self.misses)
    }
}

#[inline]
fn normalize_f32_bits(v: f32) -> u32 {
    if v == 0.0 {
        0.0f32.to_bits()
    } else {
        v.to_bits()
    }
}

#[derive(Clone)]
pub struct HmGuiText {
    pub font: Font,
    pub text: String,
    pub color: Color,
    /// Drawn with an outline and halo (`Gui:textOutlined`).
    pub outline: Option<TextOutline>,
    /// The text's own size (without the widget's min/fixed size), from compute_size().
    pub size: Vec2,
    /// The text cut to the widget's width and ended with [`ELLIPSIS`], when the
    /// widget is narrower than its text (from layout()).
    pub shown: Option<Rc<str>>,
    /// Break the text into lines where it is wider than the widget's max or
    /// fixed width (`Gui:setTextWrap`).
    pub wrap: bool,
    /// Where each line sits in the widget (`Gui:setTextAlign`): begin = left,
    /// end = right, anything else centred.
    pub align: Alignment,
    /// The text's wrapped lines (shared from [`Font::wrap`]) and their measured widths,
    /// when it has more than one line (line breaks, or `wrap`), from `measure()`.
    /// `None` for a single line.
    pub wrapped_lines: Option<Rc<Vec<String>>>,
    pub line_widths: Vec<f32>,
}

impl PartialEq for HmGuiText {
    fn eq(&self, other: &Self) -> bool {
        self.font.name() == other.font.name()
            && self.text == other.text
            && self.color == other.color
            && self.outline == other.outline
            && self.wrap == other.wrap
            && self.align == other.align
    }
}

impl HmGuiText {
    pub fn new(text: &str, font: &Font, color: &Color) -> Self {
        Self {
            font: font.clone(),
            text: text.into(),
            color: *color,
            outline: None,
            size: Vec2::ZERO,
            shown: None,
            wrap: false,
            align: Alignment::Default,
            wrapped_lines: None,
            line_widths: Vec::new(),
        }
    }

    /// Measure the text (its own size, for the widget's min size). It breaks
    /// into lines at its line breaks, and with `wrap` where it is wider than
    /// `wrap_width` (the widget's max or fixed width): then it is as wide as
    /// its widest line and as high as its lines, a line height apart.
    pub fn measure(&mut self, r: &mut Renderer, wrap_width: Option<f32>) -> Vec2 {
        let wrap_width = if self.wrap { wrap_width } else { None };
        self.wrapped_lines = None;
        self.line_widths.clear();

        if wrap_width.is_some() || self.text.contains('\n') {
            let lines = self.font.wrap(&self.text, wrap_width);
            if lines.len() > 1 {
                let mut width: f32 = 0.0;
                self.line_widths.reserve(lines.len());
                for line in lines.iter() {
                    let line_width = self.font.get_size2(r, line).x as f32;
                    width = width.max(line_width);
                    self.line_widths.push(line_width);
                }
                let line_count = lines.len();
                self.wrapped_lines = Some(lines);
                let line_box = (self.font.ascent() + self.font.descent()) as f32;
                let between = self.font.get_line_height() as f32;
                self.size = Vec2::new(width, line_box + (line_count - 1) as f32 * between);
                return self.size;
            }
        }

        self.size = self.font.get_size2(r, &self.text).as_vec2();
        self.size
    }

    /// Fit the text to a width: when it is wider (by more than half a pixel, so
    /// rounding in the layout doesn't cut a text that fits), keep as much of its
    /// start as fits together with [`ELLIPSIS`].
    pub(super) fn fit(
        &mut self,
        r: &mut Renderer,
        width: f32,
        cache: &mut FitTextCache,
        frame_index: u64,
    ) {
        self.shown = if self.wrapped_lines.is_none() && self.size.x - width > 0.5 {
            Some(cache.get_or_fit(&self.font, r, &self.text, width, frame_index))
        } else {
            None
        };
    }

    /// The text as drawn: cut with [`ELLIPSIS`] if it doesn't fit.
    pub fn shown_text(&self) -> &str {
        self.shown.as_deref().unwrap_or(&self.text)
    }

    /// Draw the text in a widget box starting at `x`, `width` wide, whose
    /// bottom is at `bottom`. The box is the font's line box (ascent +
    /// descent) per line, so the last line's baseline sits `descent` above the
    /// bottom and every line above it a line height higher. Each line is
    /// placed by `align` (centred by default); a cut text fills the box from
    /// the left.
    pub fn draw(&self, renderer: &mut UIRenderer, x: f32, width: f32, bottom: f32) {
        let baseline = bottom - self.font.descent() as f32;

        let Some(lines) = &self.wrapped_lines else {
            let x = if self.shown.is_some() {
                x
            } else {
                self.line_x(x, width, self.size.x)
            };
            let pos = Vec2::new(x, baseline);
            renderer.text(&self.font, self.shown_text(), pos, self.color, self.outline);
            return;
        };

        let between = self.font.get_line_height() as f32;
        let last = lines.len() - 1;
        for (i, (line, line_width)) in lines.iter().zip(self.line_widths.iter()).enumerate() {
            let pos = Vec2::new(
                self.line_x(x, width, *line_width),
                baseline - (last - i) as f32 * between,
            );
            renderer.text(&self.font, line, pos, self.color, self.outline);
        }
    }

    /// Where a line `line_width` wide starts in a box at `x`, `width` wide.
    fn line_x(&self, x: f32, width: f32, line_width: f32) -> f32 {
        if self.align.is_begin() && !self.align.is_default() {
            x
        } else if self.align.is_end() {
            x + width - line_width
        } else {
            x + (width - line_width) / 2.0
        }
    }
}

/// Write the longest start of `text` that fits `width` with [`ELLIPSIS`] after it
/// (trailing spaces dropped) into `scratch_buf`, reusing `scratch_ends` and
/// `scratch_buf` across calls.
fn fit_text_into_scratch(
    text: &str,
    width: f32,
    mut width_of: impl FnMut(&str) -> f32,
    scratch_ends: &mut Vec<usize>,
    scratch_buf: &mut String,
) {
    // character boundaries after the first character, up to the last one
    scratch_ends.clear();
    scratch_ends.extend(text.char_indices().map(|(i, _)| i).skip(1));

    // binary search for the most characters that fit
    let (mut lo, mut hi) = (0, scratch_ends.len());
    while lo < hi {
        let mid = (lo + hi).div_ceil(2);
        let end = scratch_ends[mid - 1];
        scratch_buf.clear();
        scratch_buf.push_str(text[..end].trim_end());
        scratch_buf.push_str(ELLIPSIS);
        if width_of(scratch_buf.as_str()) <= width {
            lo = mid;
        } else {
            hi = mid - 1;
        }
    }

    scratch_buf.clear();
    if lo > 0 {
        let end = scratch_ends[lo - 1];
        scratch_buf.push_str(text[..end].trim_end());
        scratch_buf.push_str(ELLIPSIS);
    } else if width_of(ELLIPSIS) <= width {
        scratch_buf.push_str(ELLIPSIS);
    }
}

/// The longest start of `text` that fits `width` with [`ELLIPSIS`] after it
/// (trailing spaces dropped), by the `width_of` measure. Just the ellipsis if
/// no character fits, and nothing if not even the ellipsis does.
#[cfg(test)]
fn fit_text(text: &str, width: f32, width_of: impl FnMut(&str) -> f32) -> String {
    let mut ends = Vec::new();
    let mut buf = String::new();
    fit_text_into_scratch(text, width, width_of, &mut ends, &mut buf);
    buf
}

#[cfg(test)]
mod tests {
    use std::path::PathBuf;

    use super::*;

    // every character (and the ellipsis) 10 wide
    fn chars(s: &str) -> f32 {
        s.chars().count() as f32 * 10.0
    }

    #[test]
    fn fit_text_keeps_the_longest_start_that_fits() {
        assert_eq!(fit_text("Fullscreen Windowed", 75.0, chars), "Fullsc…");
        assert_eq!(fit_text("Fullscreen Windowed", 120.0, chars), "Fullscreen…");
        // the space before the cut goes
        assert_eq!(fit_text("Fullscreen Windowed", 115.0, chars), "Fullscreen…");
        assert_eq!(fit_text("abc", 25.0, chars), "a…");
    }

    #[test]
    fn fit_text_at_the_extremes() {
        assert_eq!(fit_text("abc", 10.0, chars), ELLIPSIS);
        assert_eq!(fit_text("abc", 5.0, chars), "");
        assert_eq!(fit_text("", 5.0, chars), "");
    }

    #[test]
    fn fit_text_cuts_between_characters() {
        // multi-byte characters are never split
        assert_eq!(fit_text("éèêë", 30.0, chars), "éè…");
        assert_eq!(fit_text("70°", 20.0, chars), "7…");
    }

    #[test]
    fn fit_text_cache_hits_parity_and_pruning() {
        let path = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../../");
        let _ = std::env::set_current_dir(&path);

        let mut r = Renderer::without_gpu();
        let font = Font::load(&mut r, "Unageo-Medium", 14);
        let mut cache = FitTextCache::new();
        let fonts = cache.font_gen;

        let cases = [
            ("Fullscreen Windowed", 60.0_f32),
            ("Fullscreen   Windowed", 72.0_f32),
            ("éèêë café résumé", 50.0_f32),
            ("70°C — Orbit", 40.0_f32),
            ("abc", 2.0_f32),
            ("abc", 10.0_f32),
            ("", 5.0_f32),
        ];

        for &(text, width) in &cases {
            let expected = fit_text(text, width, |s| font.get_size2(&mut r, s).x as f32);
            let first = cache.get_or_fit_at(fonts, &font, &mut r, text, width, 1);
            assert_eq!(&*first, expected, "parity mismatch for {text:?} @ {width}");
        }
        assert_eq!(cache.stats(), (0, cases.len()));
        assert_eq!(cache.len(), cases.len());

        // Second frame: every case hits the cache with zero allocations and identical output.
        for &(text, width) in &cases {
            let expected = fit_text(text, width, |s| font.get_size2(&mut r, s).x as f32);
            let cached = cache.get_or_fit_at(fonts, &font, &mut r, text, width, 2);
            assert_eq!(&*cached, expected);
        }
        assert_eq!(cache.stats(), (cases.len(), cases.len()));

        // Keep only the first entry alive on frame 5, then prune with grace=2.
        let _ = cache.get_or_fit_at(fonts, &font, &mut r, cases[0].0, cases[0].1, 5);
        cache.prune(5, 2);
        assert_eq!(cache.len(), 1);

        // Fonts that changed since empty it.
        let _ = cache.get_or_fit_at(fonts + 1, &font, &mut r, cases[1].0, cases[1].1, 6);
        assert_eq!(cache.len(), 1);
        assert_eq!(cache.stats(), (cases.len() + 1, cases.len() + 1));
    }
}

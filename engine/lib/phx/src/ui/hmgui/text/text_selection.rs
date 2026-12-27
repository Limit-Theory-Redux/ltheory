use std::ops::Range;

use glam::Vec2;
use parley::Cursor;

use super::TextLayout;
use crate::input::{Button, Input};

const NEWLINE_SEPARATORS: &[char] = &['\n', '\r'];

/// Text selection range or simple cursor position in a text.
#[derive(Clone, Debug, PartialEq)]
pub enum TextSelection {
    /// No real selection, only cursor position.
    Cursor(usize),
    /// Start and end position of the selection.
    /// Start can be bigger than end if selection was done from right to left.
    Selection(Range<usize>),
}

impl Default for TextSelection {
    fn default() -> Self {
        Self::Cursor(0)
    }
}

impl TextSelection {
    /// Create text selection variant based on start and end positions.
    pub fn selection(start: usize, end: usize) -> Self {
        Self::Selection(Range { start, end })
    }

    pub fn start(&self) -> usize {
        match self {
            Self::Cursor(pos) => *pos,
            Self::Selection(range) => range.start,
        }
    }

    pub fn end(&self) -> usize {
        match self {
            Self::Cursor(pos) => *pos,
            Self::Selection(range) => range.end,
        }
    }

    pub fn is_cursor(&self) -> bool {
        matches!(self, Self::Cursor(_))
    }

    pub fn is_selection(&self) -> bool {
        matches!(self, Self::Selection(_))
    }

    /// Returns cursor position or end position of the selection.
    pub fn cursor_position(&self) -> usize {
        self.end()
    }

    /// Returns selection range in correct order (start < end) or None if it is cursor.
    pub fn get_forward_range(&self) -> Option<Range<usize>> {
        if let Self::Selection(range) = self {
            if range.start <= range.end {
                Some(range.clone())
            } else {
                Some(Range {
                    start: range.end,
                    end: range.start,
                })
            }
        } else {
            None
        }
    }

    /// Returns if selection start < end or true for the cursor.
    pub fn is_forward(&self) -> bool {
        match self {
            Self::Cursor(_) => true,
            Self::Selection(range) => range.start <= range.end,
        }
    }

    /// Returns if selection start > end or true for the cursor.
    pub fn is_backward(&self) -> bool {
        match self {
            Self::Cursor(_) => true,
            Self::Selection(range) => range.start > range.end,
        }
    }

    /// Creates a new text selection where start is always >= end.
    pub fn normalized(&self) -> Self {
        match self {
            Self::Cursor(pos) => Self::Cursor(*pos),
            Self::Selection(range) => {
                if range.start <= range.end {
                    Self::Selection(range.clone())
                } else {
                    Self::selection(range.end, range.start)
                }
            }
        }
    }

    /// Make self a cursor.
    pub fn set_cursor(&mut self, pos: usize) {
        *self = Self::Cursor(pos);
    }

    /// Sets either cursor position or end position of the selection.
    /// Converts selection into cursor position if start == end.
    pub fn set_position(&mut self, end_pos: usize) {
        *self = match self {
            Self::Cursor(start_pos) => Self::Cursor(*start_pos),
            Self::Selection(range) => {
                if range.start == end_pos {
                    Self::Cursor(range.start)
                } else {
                    Self::selection(range.start, end_pos)
                }
            }
        };
    }

    /// Keeps cursor position or sets start position of the selection.
    /// Converts selection into cursor position if start == end.
    pub fn set_start(&mut self, start_pos: usize) {
        *self = match self {
            Self::Cursor(_) => Self::Cursor(start_pos),
            Self::Selection(range) => {
                if start_pos == range.end {
                    Self::Cursor(start_pos)
                } else {
                    Self::selection(start_pos, range.end)
                }
            }
        };
    }

    /// Converts cursor into selection by adding end position or
    /// update end position of the selection.
    /// Converts selection into cursor position if start == end.
    pub fn set_end(&mut self, end_pos: usize) {
        *self = match self {
            Self::Cursor(pos) => {
                if *pos == end_pos {
                    Self::Cursor(*pos)
                } else {
                    Self::selection(*pos, end_pos)
                }
            }
            Self::Selection(range) => {
                if range.start == end_pos {
                    Self::Cursor(end_pos)
                } else {
                    Self::selection(range.start, end_pos)
                }
            }
        };
    }

    /// Use user input (keyboard and mouse) to update cursor position.
    pub fn update(
        &mut self,
        layout: &TextLayout,
        widget_pos: Vec2,
        density: f32,
        input: &Input,
        text: &str,
        mouse_pos: &mut Vec2,
    ) -> bool {
        let cur_mouse_pos = input.mouse().position();

        if (input.is_pressed(Button::MouseLeft) || input.is_down(Button::MouseLeft))
            && *mouse_pos != cur_mouse_pos
        {
            // (the layout is in the screen's pixels, the mouse in the GUI's units)
            let widget_mouse_pos = (cur_mouse_pos - widget_pos) * density;

            self.on_mouse(layout, widget_mouse_pos, input);

            *mouse_pos = cur_mouse_pos;

            return true;
        }

        // Ctrl+A - select all text
        if input.is_keyboard_ctrl_down() && input.is_pressed(Button::KeyboardA) {
            self.set_start(0);
            self.set_end(text.len());
            return true;
        }

        if input.is_pressed(Button::KeyboardLeft) {
            return self.on_kb_left(input, text);
        }

        if input.is_pressed(Button::KeyboardRight) {
            return self.on_kb_right(input, text);
        }

        if input.is_pressed(Button::KeyboardUp) {
            self.on_kb_up(input, text);
            return true;
        }

        if input.is_pressed(Button::KeyboardDown) {
            self.on_kb_down(input, text);
            return true;
        }

        if input.is_pressed(Button::KeyboardHome) {
            self.on_kb_home(input, text);
            return true;
        }

        if input.is_pressed(Button::KeyboardEnd) {
            self.on_kb_end(input, text);
            return true;
        }

        false
    }

    fn on_mouse(&mut self, layout: &TextLayout, widget_mouse_pos: Vec2, input: &Input) {
        // The text position nearest to the mouse: the side of the character it
        // is on, never after a line's explicit line break (parley handles both).
        let pos = Cursor::from_point(layout, widget_mouse_pos.x, widget_mouse_pos.y).index();

        if input.is_pressed(Button::MouseLeft) && !input.is_keyboard_shift_down() {
            self.set_cursor(pos);
        } else {
            // Shift+click or dragging extends the selection.
            self.set_end(pos);
        }
    }

    fn on_kb_left(&mut self, input: &Input, text: &str) -> bool {
        let cursor_position = self.cursor_position();
        if cursor_position > 0 {
            if input.is_keyboard_shift_down() {
                self.set_end(prev_char_pos(text, cursor_position));
            } else {
                let pos = match &self {
                    TextSelection::Cursor(pos) => prev_char_pos(text, *pos),
                    TextSelection::Selection(range) => {
                        if range.start < range.end {
                            range.start
                        } else {
                            range.end
                        }
                    }
                };
                self.set_cursor(pos);
            }
            true
        } else {
            false
        }
    }

    fn on_kb_right(&mut self, input: &Input, text: &str) -> bool {
        let cursor_position = self.cursor_position();
        if cursor_position < text.len() {
            if input.is_keyboard_shift_down() {
                self.set_end(next_char_pos(text, cursor_position));
            } else {
                let pos = match &self {
                    TextSelection::Cursor(pos) => next_char_pos(text, *pos),
                    TextSelection::Selection(range) => {
                        if range.start < range.end {
                            range.end
                        } else {
                            range.start
                        }
                    }
                };
                self.set_cursor(pos);
            }
            true
        } else {
            false
        }
    }

    fn on_kb_up(&mut self, input: &Input, text: &str) {
        let line_end = find_prev_char_pos(text, self.end(), NEWLINE_SEPARATORS);
        let line_start = find_prev_char_pos(text, line_end.saturating_sub(1), NEWLINE_SEPARATORS);

        let pos = if line_start < line_end {
            let offset = self.end() - line_end;
            let pos = line_start + offset.min(line_end - line_start);

            char_pos(text, if pos == line_end { pos - 1 } else { pos })
        } else {
            0
        };

        if input.is_keyboard_shift_down() {
            self.set_end(pos);
        } else {
            self.set_cursor(pos);
        }
    }

    fn on_kb_down(&mut self, input: &Input, text: &str) {
        let line_start = find_next_char_pos(text, self.end(), NEWLINE_SEPARATORS) + 1;
        let line_end = find_next_char_pos(text, line_start + 1, NEWLINE_SEPARATORS);

        let pos = if line_start < line_end {
            let cur_line_start = find_prev_char_pos(text, self.end(), NEWLINE_SEPARATORS);
            let offset = self.end() - cur_line_start;
            let pos = line_start + offset.min(line_end - line_start);

            char_pos(text, if pos == line_end { pos - 1 } else { pos })
        } else {
            text.len()
        };

        if input.is_keyboard_shift_down() {
            self.set_end(pos);
        } else {
            self.set_cursor(pos);
        }
    }

    fn on_kb_home(&mut self, input: &Input, text: &str) {
        if input.is_keyboard_ctrl_down() {
            // till the beginning of the text
            if input.is_keyboard_shift_down() {
                self.set_end(0);
            } else {
                self.set_cursor(0);
            }
        } else {
            let cursor_position = find_prev_char_pos(text, self.end(), NEWLINE_SEPARATORS);

            if input.is_keyboard_shift_down() {
                self.set_end(cursor_position);
            } else {
                self.set_cursor(cursor_position);
            }
        }
    }

    fn on_kb_end(&mut self, input: &Input, text: &str) {
        if input.is_keyboard_ctrl_down() {
            // till the end of the text
            if input.is_keyboard_shift_down() {
                self.set_end(text.len());
            } else {
                self.set_cursor(text.len());
            }
        } else {
            let cursor_position = find_next_char_pos(text, self.end(), NEWLINE_SEPARATORS);

            if input.is_keyboard_shift_down() {
                self.set_end(cursor_position);
            } else {
                self.set_cursor(cursor_position);
            }
        }
    }
}

/// The position between two characters at `pos`, or the nearest one before it: a character can be
/// several bytes long, and the text can't be cut inside one.
pub(super) fn char_pos(text: &str, pos: usize) -> usize {
    (0..=pos.min(text.len()))
        .rev()
        .find(|&i| text.is_char_boundary(i))
        .unwrap_or(0)
}

/// The position of the character before `pos`.
pub(super) fn prev_char_pos(text: &str, pos: usize) -> usize {
    char_pos(text, pos.saturating_sub(1))
}

/// The position after the character at `pos`.
pub(super) fn next_char_pos(text: &str, pos: usize) -> usize {
    let next = text.get(pos..).and_then(|rest| rest.chars().next());
    next.map_or(text.len(), |c| pos + c.len_utf8())
}

/// Search for the index of the previous character in the text
/// that is in the `chars` list, starting at the position `pos`.
/// Can be used for example for searching the end of the previous line or start of the word.
fn find_prev_char_pos(text: &str, pos: usize, chars: &[char]) -> usize {
    text[..pos]
        .char_indices()
        .rev()
        .find(|(_, c)| chars.contains(c))
        .map_or(0, |(i, c)| i + c.len_utf8())
}

/// Search for the index of the next character in the text
/// that is in the `chars` list, starting at the position `pos`.
/// Can be used for example for searching the end of the current line or end of the word.
fn find_next_char_pos(text: &str, pos: usize, chars: &[char]) -> usize {
    text.char_indices()
        .find(|(i, c)| *i >= pos && chars.contains(c))
        .map_or(text.len(), |(i, _)| i)
}

#[cfg(test)]
mod tests {
    use winit::event::DeviceId;

    use super::*;
    use crate::input::KeyboardButton;

    // é is two bytes long, 船 three
    const LINES: &str = "aé\n船b\né";

    fn input(keys: &[KeyboardButton]) -> Input {
        let mut input = Input::default();
        for &key in keys {
            input.update_keyboard(DeviceId::dummy(), |state| state.update(key, true));
        }
        input
    }

    /// Presses a key until the cursor stops, and returns every position it was at.
    fn walk(start: usize, press: impl Fn(&mut TextSelection)) -> Vec<usize> {
        let mut selection = TextSelection::Cursor(start);
        let mut positions = vec![start];
        loop {
            press(&mut selection);
            let pos = selection.cursor_position();
            if positions.last() == Some(&pos) {
                return positions;
            }
            positions.push(pos);
        }
    }

    #[test]
    fn left_and_right_step_by_whole_characters() {
        let plain = input(&[]);
        let boundaries = [0, 1, 3, 4, 7, 8, 9, 11];

        let right = walk(0, |selection| {
            selection.on_kb_right(&plain, LINES);
        });
        assert_eq!(right, boundaries);

        let mut left = walk(LINES.len(), |selection| {
            selection.on_kb_left(&plain, LINES);
        });
        left.reverse();
        assert_eq!(left, boundaries);
    }

    #[test]
    fn shift_selects_whole_characters() {
        let shift = input(&[KeyboardButton::ShiftLeft]);

        let mut selection = TextSelection::Cursor(1);
        selection.on_kb_right(&shift, LINES);
        assert_eq!(selection, TextSelection::selection(1, 3));

        let mut selection = TextSelection::Cursor(7);
        selection.on_kb_left(&shift, LINES);
        assert_eq!(selection, TextSelection::selection(7, 4));
    }

    #[test]
    fn up_down_home_and_end_stay_between_characters() {
        let plain = input(&[]);

        for start in [0, 1, 3, 4, 7, 8, 9, 11] {
            let presses: [fn(&mut TextSelection, &Input, &str); 4] = [
                TextSelection::on_kb_up,
                TextSelection::on_kb_down,
                TextSelection::on_kb_home,
                TextSelection::on_kb_end,
            ];
            for press in presses {
                let mut selection = TextSelection::Cursor(start);
                press(&mut selection, &plain, LINES);
                assert!(LINES.is_char_boundary(selection.cursor_position()));
            }
        }

        // the ends of the second line, from inside it
        let mut selection = TextSelection::Cursor(7);
        selection.on_kb_home(&plain, LINES);
        assert_eq!(selection, TextSelection::Cursor(4));
        selection.on_kb_end(&plain, LINES);
        assert_eq!(selection, TextSelection::Cursor(8));
    }
}

use std::io::{IsTerminal, Write};

use internal::EngineSettings;
use regex::Regex;
pub use tracing::{error, info, warn};
use tracing_appender::non_blocking::WorkerGuard;
use tracing_appender::rolling::{RollingFileAppender, Rotation};
use tracing_subscriber::EnvFilter;
use tracing_subscriber::prelude::*;

/// Clean messages from coloring ASCII instructions before writing to the file.
struct MessageCleaner {
    appender: RollingFileAppender,
    re: Regex,
}

impl MessageCleaner {
    fn new(appender: RollingFileAppender) -> Self {
        Self {
            appender,
            re: Regex::new(r"\u{1b}\[[0-9;]*m").expect("Cannot compile regex"),
        }
    }
}

impl Write for MessageCleaner {
    fn write(&mut self, buf: &[u8]) -> std::io::Result<usize> {
        let msg = String::from_utf8_lossy(buf);
        let clean_msg = self.re.replace_all(&msg, "").to_string();
        let bytes = clean_msg.as_bytes();
        let bytes_written = self.appender.write(bytes)?;
        let remaining_bytes = bytes.len() - bytes_written;

        Ok(buf.len() - remaining_bytes)
    }

    fn flush(&mut self) -> std::io::Result<()> {
        self.appender.flush()
    }
}

/// A message logged again and again (every frame, say) is shown `BURST`
/// times in `WINDOW`, then held back and summed up when the next window
/// opens: "(the message above came N more times)". Numbers in a message
/// don't make it a different one ("slot 2 ... index 5875719").
mod repeats {
    use std::cell::Cell;
    use std::collections::HashMap;
    use std::fmt::Write as _;
    use std::sync::Mutex;
    use std::time::{Duration, Instant};

    use tracing::field::{Field, Visit};
    use tracing::{Event, Subscriber};
    use tracing_subscriber::layer::{Context, Layer};

    const BURST: u32 = 5;
    const WINDOW: Duration = Duration::from_secs(10);

    struct Seen {
        start: Instant,
        shown: u32,
        held: u64,
    }

    #[derive(Default)]
    pub struct RepeatLayer {
        seen: Mutex<HashMap<String, Seen>>,
    }

    thread_local! {
        /// Set while a summary is being logged: it always gets through.
        static SUMMING_UP: Cell<bool> = const { Cell::new(false) };
    }

    struct Message(String);

    impl Visit for Message {
        fn record_debug(&mut self, field: &Field, value: &dyn std::fmt::Debug) {
            if field.name() == "message" {
                let _ = write!(self.0, "{value:?}");
            }
        }
    }

    /// The message with every run of digits as one '#'.
    fn shape(text: &str) -> String {
        let mut out = String::with_capacity(text.len());
        let mut in_digits = false;
        for c in text.chars() {
            if c.is_ascii_digit() {
                if !in_digits {
                    out.push('#');
                }
                in_digits = true;
            } else {
                out.push(c);
                in_digits = false;
            }
        }
        out
    }

    impl<S: Subscriber> Layer<S> for RepeatLayer {
        fn event_enabled(&self, event: &Event<'_>, _ctx: Context<'_, S>) -> bool {
            if SUMMING_UP.with(|s| s.get()) {
                return true;
            }
            let mut message = Message(String::new());
            event.record(&mut message);
            let key = format!("{}|{}", event.metadata().name(), shape(&message.0));
            let now = Instant::now();
            let summary = {
                let Ok(mut seen) = self.seen.lock() else {
                    return true;
                };
                let entry = seen.entry(key).or_insert(Seen {
                    start: now,
                    shown: 0,
                    held: 0,
                });
                let mut summary = None;
                if now - entry.start >= WINDOW {
                    if entry.held > 0 {
                        summary = Some(entry.held);
                    }
                    *entry = Seen {
                        start: now,
                        shown: 0,
                        held: 0,
                    };
                }
                if entry.shown >= BURST {
                    entry.held += 1;
                    return false;
                }
                entry.shown += 1;
                summary
            };
            if let Some(held) = summary {
                SUMMING_UP.with(|s| s.set(true));
                tracing::warn!("(the next message came {held} more times, held back)");
                SUMMING_UP.with(|s| s.set(false));
            }
            true
        }
    }

    #[cfg(test)]
    mod tests {
        #[test]
        fn numbers_do_not_make_a_new_message() {
            assert_eq!(
                super::shape("slot 2 was not finished: index (5875719)"),
                super::shape("slot 0 was not finished: index (5875722)")
            );
        }
    }
}

/// Whether the console log is in colour (the game's own error print asks).
static CONSOLE_COLOR: std::sync::atomic::AtomicBool = std::sync::atomic::AtomicBool::new(false);

/// Whether the console log is in colour: ANSI codes in a message would show.
pub fn console_color() -> bool {
    CONSOLE_COLOR.load(std::sync::atomic::Ordering::Relaxed)
}

pub fn init_log(settings: &EngineSettings) -> Option<WorkerGuard> {
    // Use either RUST_LOG environment variable or 'info' log level directives
    let filter_layer = EnvFilter::try_from_default_env()
        .or_else(|_| EnvFilter::try_new("info,symphonia=error,naga=warn"))
        .expect("Cannot create log env filter layer");
    let registry = tracing_subscriber::registry()
        .with(filter_layer)
        .with(repeats::RepeatLayer::default());

    // The last lines, for a crash report
    let tail_layer = tracing_subscriber::fmt::layer()
        .with_ansi(false)
        .with_target(false)
        .with_writer(crate::crash::TailWriter);

    // Log files in the specified directory with the 'ltr' prefix. A game that
    // cannot write its log (a read-only folder) still runs, without one.
    let file_appender = if settings.log_dir.is_empty() {
        None
    } else {
        let dir = crate::crash::output_dir().join(&settings.log_dir);
        RollingFileAppender::builder()
            .rotation(Rotation::DAILY)
            .filename_prefix("ltr")
            .build(&dir)
            .inspect_err(|e| eprintln!("No log file: cannot write to {}: {e}", dir.display()))
            .ok()
    };
    let (file_layer, guard) = if let Some(file_appender) = file_appender {
        // Remove ASCII coloring commands from the message (used to color text in the console) before writing it to the file
        let message_cleaner = MessageCleaner::new(file_appender);
        // Do not block main thread while generating and writing log messages
        let (non_blocking, guard) = tracing_appender::non_blocking(message_cleaner);

        let file_output_layer = tracing_subscriber::fmt::layer()
            .with_ansi(false)
            .with_target(false)
            .with_writer(non_blocking);

        (Some(file_output_layer), Some(guard))
    } else {
        (None, None)
    };

    let console_layer = if settings.console_log {
        let layer = tracing_subscriber::fmt::layer()
            .without_time()
            .with_target(false);
        // Colour only on a terminal (and not with NO_COLOR): redirected to a
        // file or a pipe it would be escape codes in the text
        let color = !settings.no_color
            && std::env::var_os("NO_COLOR").is_none()
            && std::io::stdout().is_terminal();
        CONSOLE_COLOR.store(color, std::sync::atomic::Ordering::Relaxed);
        let layer = layer.with_ansi(color);

        Some(layer)
    } else {
        None
    };

    registry
        .with(file_layer)
        .with(console_layer)
        .with(tail_layer)
        .try_init()
        .expect("Cannot init log registry");

    guard
}

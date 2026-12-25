use std::io::Write;

use internal::EngineSettings;
use regex::Regex;
pub use tracing::{error, info, warn};
use tracing_appender::non_blocking::WorkerGuard;
use tracing_appender::rolling::RollingFileAppender;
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

pub fn init_log(settings: &EngineSettings) -> Option<WorkerGuard> {
    // Use either the RUST_LOG environment variable or the default directives. (At debug, wgpu_hal logs the whole
    // text of every shader it compiles: hundreds of thousands of lines a run.)
    let filter_layer = EnvFilter::try_from_default_env()
        .or_else(|_| EnvFilter::try_new("debug,symphonia=error,naga=warn,wgpu_hal=info"))
        .expect("Cannot create log env filter layer");
    let registry = tracing_subscriber::registry().with(filter_layer);

    let (file_layer, guard) = if !settings.log_dir.is_empty() {
        // Create a log files in the specified directory with the 'ltr' prefix
        let file_appender = tracing_appender::rolling::daily(&settings.log_dir, "ltr");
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
        // Honor the explicit `--no-color` flag; otherwise leave ANSI
        // detection to tracing-subscriber's default, which already respects
        // an ambient `NO_COLOR` in the environment.
        let layer = if settings.no_color {
            layer.with_ansi(false)
        } else {
            layer
        };

        Some(layer)
    } else {
        None
    };

    registry
        .with(file_layer)
        .with(console_layer)
        .try_init()
        .expect("Cannot init log registry");

    guard
}

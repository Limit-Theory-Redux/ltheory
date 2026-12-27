//! Writes generated files so that overlapping compilations never leave a partial one.

use std::path::Path;
use std::sync::atomic::{AtomicU64, Ordering};
use std::{fs, io};

/// Distinguishes temporary files of writers in one process; the process id separates processes.
static TEMP_COUNTER: AtomicU64 = AtomicU64::new(0);

/// Replaces `path` with `content`, or leaves it untouched when it already holds exactly that.
///
/// The content goes to a uniquely named file in `staging_dir` (created if missing) and is renamed
/// over `path`, so a reader or a concurrent writer sees either the old file or a whole new one,
/// never a mix. When `staging_dir` is on another filesystem than `path`, which a rename can't cross,
/// `path` is written directly, without that guarantee.
/// Skipping an unchanged write keeps the file's modification time, so a build that changes
/// nothing doesn't invalidate what depends on it.
pub fn write_if_changed(path: &Path, content: &str, staging_dir: &Path) -> io::Result<()> {
    if fs::read(path).is_ok_and(|existing| existing == content.as_bytes()) {
        return Ok(());
    }

    let file_name = path
        .file_name()
        .ok_or_else(|| io::Error::new(io::ErrorKind::InvalidInput, "path has no file name"))?
        .to_string_lossy();
    let temp_name = format!(
        "{file_name}.{}.{}.tmp",
        std::process::id(),
        TEMP_COUNTER.fetch_add(1, Ordering::Relaxed)
    );
    fs::create_dir_all(staging_dir)?;
    let temp_path = staging_dir.join(temp_name);

    fs::write(&temp_path, content)?;
    publish(&temp_path, path, content, |from, to| fs::rename(from, to))
}

/// Moves the staged file over `path` with `rename`, or writes `content` there when the two are on
/// different filesystems.
fn publish(
    temp_path: &Path,
    path: &Path,
    content: &str,
    rename: impl FnOnce(&Path, &Path) -> io::Result<()>,
) -> io::Result<()> {
    let Err(error) = rename(temp_path, path) else {
        return Ok(());
    };
    // Don't leave the staged file behind when the rename fails.
    let removed = fs::remove_file(temp_path);
    if error.kind() != io::ErrorKind::CrossesDevices {
        return Err(error);
    }
    removed?;
    fs::write(path, content)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn temp_dir(name: &str) -> std::path::PathBuf {
        let dir = std::env::temp_dir().join(format!("ffi_gen_{name}_{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        dir
    }

    /// A sibling of `dir`: same filesystem, outside the output folder.
    fn staging_dir(dir: &Path) -> std::path::PathBuf {
        let mut name = dir.file_name().unwrap().to_os_string();
        name.push("_staging");
        dir.with_file_name(name)
    }

    #[test]
    fn a_rename_across_filesystems_writes_directly_and_other_failures_are_returned() {
        let dir = temp_dir("publish");
        let path = dir.join("Type.lua");
        let temp_path = dir.join("Type.lua.tmp");
        let fail = |kind| move |_: &Path, _: &Path| Err(io::Error::from(kind));

        fs::write(&temp_path, "new\n").unwrap();
        publish(
            &temp_path,
            &path,
            "new\n",
            fail(io::ErrorKind::CrossesDevices),
        )
        .unwrap();
        assert_eq!(fs::read_to_string(&path).unwrap(), "new\n");
        assert!(!temp_path.exists());

        fs::write(&temp_path, "newer\n").unwrap();
        let denied = fail(io::ErrorKind::PermissionDenied);
        let error = publish(&temp_path, &path, "newer\n", denied).unwrap_err();
        assert_eq!(error.kind(), io::ErrorKind::PermissionDenied);
        assert_eq!(fs::read_to_string(&path).unwrap(), "new\n");
        assert!(!temp_path.exists());
        fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn writes_new_and_replaces_changed_content() {
        let dir = temp_dir("replace");
        let path = dir.join("Type.lua");

        let staging = staging_dir(&dir);

        write_if_changed(&path, "first\n", &staging).unwrap();
        assert_eq!(fs::read_to_string(&path).unwrap(), "first\n");

        write_if_changed(&path, "second, shorter\n", &staging).unwrap();
        assert_eq!(fs::read_to_string(&path).unwrap(), "second, shorter\n");

        // The output folder holds only the output, and nothing stays staged.
        assert_eq!(fs::read_dir(&dir).unwrap().count(), 1);
        assert_eq!(fs::read_dir(&staging).unwrap().count(), 0);
        fs::remove_dir_all(&dir).unwrap();
        fs::remove_dir_all(&staging).unwrap();
    }

    #[test]
    fn unchanged_content_is_not_rewritten() {
        let dir = temp_dir("unchanged");
        let path = dir.join("Type.lua");

        let staging = staging_dir(&dir);
        write_if_changed(&path, "same\n", &staging).unwrap();
        // A rewrite would set the modification time back to now.
        let before = std::time::SystemTime::UNIX_EPOCH + std::time::Duration::from_secs(1_000_000);
        fs::File::options()
            .write(true)
            .open(&path)
            .unwrap()
            .set_modified(before)
            .unwrap();
        write_if_changed(&path, "same\n", &staging).unwrap();

        assert_eq!(fs::metadata(&path).unwrap().modified().unwrap(), before);
        fs::remove_dir_all(&dir).unwrap();
        fs::remove_dir_all(&staging).unwrap();
    }

    #[test]
    fn concurrent_writers_leave_one_whole_version() {
        let dir = temp_dir("concurrent");
        let path = dir.join("Type.lua");
        let versions: Vec<String> = (0..8)
            .map(|i| format!("version {i}\n").repeat(1 + i * 500))
            .collect();

        let staging = staging_dir(&dir);
        let (versions_ref, path_ref, staging_ref) = (&versions, &path, &staging);
        std::thread::scope(|scope| {
            for version in versions_ref {
                scope.spawn(move || {
                    for _ in 0..50 {
                        write_if_changed(path_ref, version, staging_ref).unwrap();
                        let seen = fs::read_to_string(path_ref).unwrap();
                        assert!(versions_ref.contains(&seen), "a partial file was visible");
                    }
                });
            }
        });

        assert!(versions.contains(&fs::read_to_string(&path).unwrap()));
        assert_eq!(fs::read_dir(&dir).unwrap().count(), 1);
        assert_eq!(fs::read_dir(&staging).unwrap().count(), 0);
        fs::remove_dir_all(&dir).unwrap();
        fs::remove_dir_all(&staging).unwrap();
    }
}

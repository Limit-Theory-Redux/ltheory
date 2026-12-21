//! What the relay remembers between restarts: which issue each crash
//! signature went to and how often it has been seen. A JSON file on the
//! data volume, written whole and swapped in.

use std::collections::BTreeMap;
use std::path::{Path, PathBuf};

use serde::{Deserialize, Serialize};

#[derive(Default, Serialize, Deserialize)]
pub struct Crash {
    pub issue: u64,
    pub count: u64,
    pub last_build: String,
}

#[derive(Default, Serialize, Deserialize)]
pub struct State {
    pub crashes: BTreeMap<String, Crash>,
}

pub struct Store {
    path: PathBuf,
    pub state: State,
}

impl Store {
    pub fn open(dir: &Path) -> Self {
        let path = dir.join("state.json");
        let state = std::fs::read_to_string(&path)
            .ok()
            .and_then(|t| serde_json::from_str(&t).ok())
            .unwrap_or_default();
        Self { path, state }
    }

    pub fn save(&self) -> std::io::Result<()> {
        let tmp = self.path.with_extension("json.tmp");
        std::fs::write(&tmp, serde_json::to_vec_pretty(&self.state)?)?;
        std::fs::rename(&tmp, &self.path)
    }
}

//! Save files: the container format (`container`), the value codec inside its sections
//! (`codec`) and the `SaveFile` Lua module (`lua`). What a save holds, and how the
//! game's data is versioned and migrated, is the game layer's (`script/Core/Save`);
//! the format is specified in `doc/script/savegame.md`.

pub mod codec;
pub mod container;
mod lua;
mod raw;

pub use lua::register as register_lua;

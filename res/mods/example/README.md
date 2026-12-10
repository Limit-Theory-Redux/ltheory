# Example HUD mod

This folder is a complete mod with two HUD elements: a bar speedometer and a
shield ring. The game copied it here once. Like every mod, it starts off.

## Try it

1. In Settings > HUD > Elements, switch on Bar speedometer or Shield ring. A
   disclaimer comes first: a mod runs its own code and can break the game.
2. In Edit HUD, press + Add element, pick it and add it to the mode. Place it,
   then set its options in the inspector.

## Make your own

1. Copy this folder next to it and rename the copy. Folder names are lowercase
   letters, digits and dashes (`my-hud`). Change the copy's `mod.toml`.
2. Each folder in `hud/elements/` is one element:
   - `element.toml` declares it: its name, kind, where it sits, the feeds it
     reads and its options;
   - `element.lua` draws it.
   Copy or rename one, then change both files.
3. In Settings > HUD > Elements, press Reload to read the mods folder again.
   If an element can't load, its row says why, with the file and line.

The full guide is `doc/script/hud-mods.md` in the game's repository:
https://github.com/Limit-Theory-Redux/ltheory/blob/main/doc/script/hud-mods.md

You can delete this folder if you don't need it. The game copies it only once,
so it won't come back.

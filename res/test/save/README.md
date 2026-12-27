# Save fixtures

Saves kept to check that every later game still reads and loads them (doc/script/savegame.md,
"Fixtures"). Never rewrite or delete one; add new ones when a release changes what saves hold.

| File | Made by | Holds |
|---|---|---|
| `migration-v1.ltrsave` | `Save/SaveMigrationTest` with `LTHEORY_SAVE_WRITE_FIXTURE=1`, container format 1 before the header named its oldest reader | Test kinds under their old schemas: a component two versions behind, a renamed kind, a section one version behind, a removed kind and section, a kind from a newer schema, a migration gap |
| `game-format1-galaxy.ltrsave` | `Save/GameSaveTest` with `LTHEORY_SAVE_FIXTURE=game-format1-galaxy`, container format 1, the first schemas of every module | The Galaxy scenario, seed 7, 300 years of history, the economy at the Normal density, after 600 frames |
| `game-production2-fabricator.ltrsave` | `Save/GameSaveTest` with `LTHEORY_SAVE_SEED=1 LTHEORY_SAVE_FIXTURE=game-production2-fabricator`, production schema v2 (stations by module), before circuitry and structural alloy | The Galaxy scenario, seed 1, 300 years of history: a start system of 13 stations with a fabricator, parts factory and shipyard, after 600 frames |
| `game-module-fits.ltrsave` | `Save/GameSaveTest` with `LTHEORY_SAVE_FIXTURE=game-module-fits`, the first save with the module designs a game added (`fitting.designs`) and each ship's fitted modules (`SlotsComponent`) | The Galaxy scenario, seed 7, 300 years of history: 20 ships, their engines damaged, some without the sensor they were built with, and each with one of a design the game added, after 600 frames |

Checked by `cargo test` (`every_fixture_save_still_reads`: the container, checksums and every
section's value), `Save/SaveMigrationTest` (`migration-v1`) and `Save/SaveFixturesTest` (every
`game-*`, through the game's own load path).

# Save fixtures

Saves kept to check that every later game still reads and loads them (doc/script/savegame.md,
"Fixtures"). Never rewrite or delete one; add new ones when a release changes what saves hold.

| File | Made by | Holds |
|---|---|---|
| `migration-v1.ltrsave` | `Save/SaveMigrationTest` with `LTHEORY_SAVE_WRITE_FIXTURE=1`, container format 1 before the header named its oldest reader | Test kinds under their old schemas: a component two versions behind, a renamed kind, a section one version behind, a removed kind and section, a kind from a newer schema, a migration gap |
| `game-format1-galaxy.ltrsave` | `Save/GameSaveTest` with `LTHEORY_SAVE_FIXTURE=game-format1-galaxy`, container format 1, the first schemas of every module | The Galaxy scenario, seed 7, 300 years of history, the economy at the Normal density, after 600 frames |

Checked by `cargo test` (`every_fixture_save_still_reads`: the container, checksums and every
section's value), `Save/SaveMigrationTest` (`migration-v1`) and `Save/SaveFixturesTest` (every
`game-*`, through the game's own load path).

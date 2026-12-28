# battle-music

Music for battles, computed from a seed: no recordings, no files. The crate depends on small external crates only, so its tests need neither the engine nor an output device. The engine (`phx`) wraps it for Lua as `BattlePiece`, which computes a piece on threads of its own; what is heard of it and when is decided in `script/Modules/Audio/Managers/BattleMusic.lua`.

## From a seed to a piece

`Piece::compose(seed)` writes notes (`src/compose/`):
- The seed picks a family (`Siege`, `Hunt`, `Machine`, `March`, `Seven`): the metre, the range of tempos, and which grooves and colours it can have.
- Chords follow each other by function in a minor mode, and four voices move between them by the smallest steps.
- The tune grows from one motif, which is answered, turned over and raised in sections of eight bars. A second voice moves against it.
- `judge.rs` reads the finished notes and names every rule they break: leaps nobody sings, parallel fifths and octaves, foreign tones on strong beats, a tune that peaks too early. Of many drafts the first without a fault is kept.

## From notes to sound

`Piece::play(part, drums)` turns one `Part` into 16-bit stereo (`src/sound/`). All parts but `Strike` are equally long, whatever their sample rate, and loop without a seam: what rings past the end is folded back to the start.
- `drums.rs`: struck skins, each a set of modes that ring, and bend with the force of the stroke. The strokes of a drum are made once in a few strengths and takes, and shared by all parts (`Drums`).
- `synth.rs` and `players.rs`: detuned saws through a filter, and groups of players, each a little apart in time, pitch and place.
- `space.rs`: the stone hall all of them stand in, and the bodies of instruments, by fast convolution (`fft.rs`).
- `master.rs`: each part's tone, its compressor, and its loudness as measured by EBU R 128.

## Speed

A piece is computed while a star system loads, so the inner loops matter. They work on eight numbers at a time (`lanes.rs`), what steers a sound (its filter, its loudness) changes every few samples only, and parts without high frequencies are computed at half the sample rate. The workspace builds this crate with optimizations in development builds too.

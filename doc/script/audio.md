# Sound

Every sound of the game but the soundtrack is computed: a recipe says how it is built up, the engine
cooks it on worker threads while the game loads, and the mixer plays it.

- `Config/Gen/Rulesets/Sound/StandardSounds.lua`: the recipes, each sound in several characters.
- `Config/Gen/Rulesets/Sound/GameSounds.lua`: the set the game plays, by name; some are blends of several recipes,
  mastered as one.
- `Config/Gen/Rulesets/Sound/GunShots.lua`: guns as a row of small events, each in versions that differ like the
  shots of a real mechanism.
- `Config/Gen/Rulesets/Sound/ScreenSounds.lua`: the screens, as data that streams: a word of bits, heard as dry
  ticks and a low voice over warm tones.
- `Config/Audio/MixConfig.lua` (`Config.audio.mix`): how loud, how far, how muffled, and which weapon sounds like
  what.
- `Modules/Audio`: `SoundSystem` reads the game once a frame and hands plain values on; `ShipSound`, `FightSound`
  and `WorkSound` make the sounds of them, `ScreenSound` those of the screens; `SoundBoard` plays by name;
  `PowerLoop` is a sound that follows a power.
- `Shared/Helpers/CombatEvents.lua`: shots, hits, broken shields and blasts, reported where they happen.
- `Shared/Helpers/ScreenEvents.lua`: what the player does on the screens, and what these show.
- `engine/lib/phx/src/audio`: the mixer (`mixer.rs`), the effects on its groups (`bus.rs`), the choice of voices
  (`voices.rs`), the synthesizer (`synth/`), and the sounds as they are kept, 16 bits a sample, with their player
  (`clip.rs`).

## The mix

```
Music ───────────── steps back in a fight ─────────────┐
Interface  clicks, radio, warnings ────────────────────┤
Effects ┬ Engine   the player's engine and cabin ┐     ├─ limiter ─ output
        ├ Own      their guns, hits, tools       ├ glue┘
        ├ World    all others', from a place     │
        ├ Distant  the rumble of a far battle    │
        ├ Around                                 │
        └ room     the echo all of them share ───┘
```

- **Making room**: own guns and hits push the engine, the world, the far rumble and the music down for a moment, and
  a signal does the same to all effects, so a shot is
  heard in full without being louder than everything else.
- **Glue**: the effects are pressed together a little as one, lows and highs apart, so that a deep blast doesn't
  pull the rest down with it. The lows are the same on both sides.
- **Room**: one echo for everything, small in the cockpit and wide outside (`cockpit.room`, `outside.room`).
- **Distance**: full strength up to a sound's reach, 6 dB less with each doubling beyond, and duller with it.
- **Cockpit**: in first person the world outside is muffled and the cabin hums; outside it is open.
- **Dulled ears**: a heavy hit on the hull, a shield that breaks or a blast close by closes everything for a moment.
- **Limiter**: nothing leaves above -1 dB.

A limited number of voices is heard at once. In each group the loudest at the ear win; what of a battle finds no
voice adds to the far rumble instead.

## What is heard

| Sound | Follows |
|---|---|
| engine | thrust, the boost the ship gets, speed and turning: power opens the sound's highs, its pitch hardly moves |
| hull groaning | a full load that comes suddenly |
| travel drive | `JumpEvents`: the charge, the launch, the run, the arrival; also in a gate's lane |
| others' engines and jumps | the few ships nearest to the ear, counted in their own size |
| guns | `CombatEvents:shot`; one that fires faster than `guns.fast` is a lasting sound with a shot at its end |
| hits, shields | `CombatEvents:impact` and `shieldBroken`; hits on one target that follow closely are one |
| explosions | `CombatEvents:blast`, by the size of the fireball |
| mining | the laser's state; a splinter for ore taken, a crack when a rock is emptied, a hiss when the laser is spent |
| pulse and system scan | the pulse, and the nearest finds that answer one after another |
| docking | `WorldEvents`: `Docked`, `Undocked` |
| signals | a radio call, a missile on its way (sooner the nearer it is), a job done, money that comes in |
| screens | `ScreenEvents`: clicks, tabs, menus and the map, ships picked, orders by their kind, cards that come up |
| a stream | an open screen, quietly behind it |

Of what happens on the screens within one frame, only the moment of the highest rank is heard (`screens.moments`): a
click that opens the map is the map that opens. The screens are heard in the main menu too: the sounds are made from
the start of the program on. Until all are ready, or where none are computed, a menu's click is `click.wav`.

Ships outside the scene make no sound. While the game is paused the world is silent, the interface isn't.

## Battle music

Every battle has a piece of its own, composed and computed from a random seed by the crate
[`battle-music`](../../engine/lib/battle-music/README.md) on threads in the background (`BattlePiece`). It consists of
parts that fit each other whoever plays; `BattleMusic` lets them in and out by the heat of the fight and by how badly
it goes for the player (`Config.audio.mix.battle`), and the soundtrack steps back meanwhile.

- While a star system is built (a new game, a load, a jump), `SoundSystem:expectSystem` has the first battle's piece
  made on several threads.
- Once a battle is over for good, one thread makes the next piece beside the game.
- A piece takes some eighty megabytes, and only one is kept: the last is freed before the next is made.
- A battle that comes before its piece is ready begins with the soundtrack, and nothing is made while the music is off.

## Settings

*Master*, *Music*, *Effects* and *Interface* volume reach what already plays at once (`SoundVolumes`,
`MusicPlayer`). Each music track is brought to one loudness first (`music.tracks`); a new track needs its measured
loudness there, or it plays as it is.

## Adding a sound

1. Write its recipe, or blend existing ones, in `GameSounds.lua`.
2. Give it a place in `MixConfig.lua`.
3. Play it with `SoundBoard:play(name, group, source, pos, gain, pitch, reach)`, or `start`, `change` and `stop` for
   one that lasts. A new kind of moment comes from the hub that reports it, not from a call into the audio code.

To hear and measure sounds without the game, run the example `sound_sheet` from the repository's root: with a
folder alone it writes every recipe as a WAV file, and with `--game <file.lua>` it plays the game's sound code through
the real mixer and prints loudness, peak and voices.

## Runs nobody hears

With `LTHEORY_MUTE` or `LTHEORY_BACKGROUND` set, or without an output device, the system stays off and no sound is
cooked. `States/App/Tests/Audio/SoundTest.lua` checks what the game asks for with a recorder in the engine's place.

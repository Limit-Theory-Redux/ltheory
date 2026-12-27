# Sound

Every sound of the game but the music and the click is computed: a recipe says how it is built up, the engine
cooks it on worker threads while the game loads, and the mixer plays it.

- `Config/Gen/Rulesets/Sound/StandardSounds.lua`: the recipes, each sound in several characters.
- `Config/Gen/Rulesets/Sound/GameSounds.lua`: the set the game plays, by name; some are blends of several recipes,
  mastered as one.
- `Config/Gen/Rulesets/Sound/GunShots.lua`: guns as a row of small events, each in versions that differ like the
  shots of a real mechanism.
- `Config/Audio/MixConfig.lua` (`Config.audio.mix`): how loud, how far, how muffled, and which weapon sounds like
  what.
- `Modules/Audio`: `SoundSystem` reads the game once a frame and hands plain values on; `ShipSound`, `FightSound`
  and `WorkSound` make the sounds of them; `SoundBoard` plays by name; `PowerLoop` is a sound that follows a power.
- `Shared/Helpers/CombatEvents.lua`: shots, hits, broken shields and blasts, reported where they happen.
- `engine/lib/phx/src/audio`: the mixer (`mixer.rs`), the effects on its groups (`bus.rs`), the choice of voices
  (`voices.rs`) and the synthesizer (`synth/`).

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
| engine | thrust, boost, speed and turning: power opens the sound's highs, its pitch hardly moves |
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

Ships outside the scene make no sound. While the game is paused the world is silent, the interface isn't.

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

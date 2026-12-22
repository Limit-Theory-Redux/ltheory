-- AUTO GENERATED. DO NOT MODIFY!
---@meta

---@class (exact) Audio
---@field Create fun(): Audio
Audio = {}

-- Opens the default output device and creates the listener for 3D sounds.
--
-- Falls back to a silent no-op backend if no audio output device is available.
---@return Audio
function Audio.Create() end

---@param sound Sound
---@param initVolume number
---@param fadeMillis integer|uint64
---@return SoundInstance
function Audio:play(sound, initVolume, fadeMillis) end

-- Plays the sound at a position on a spatial track of its own, panned and
-- attenuated for the listener.
--
-- The volume falls off linearly in decibels, from full volume at the
-- minimum distance to silence at the maximum distance.
---@param sound Sound
---@param initVolume number
---@param fadeMillis integer|uint64
---@param initPos Position
---@param minDistance number
---@param maxDistance number
---@return SoundInstance
function Audio:play3D(sound, initVolume, fadeMillis, initPos, minDistance, maxDistance) end

---@param pos Position
function Audio:setListenerPos(pos) end

---@return Position
function Audio:listenerPos() end

---@param rot Quat
function Audio:setListenerRot(rot) end

---@return Quat
function Audio:listenerRot() end

-- Updates the origin in Kira's coordinate system.
--
-- As Kira maintains a 32-bit coordinate system, if the listener strays too far away from the origin, we will start to have difficulty with 32-bit precision.
-- If this function is called, the listener and all new sounds will have their position calculated from the new origin in Kira's coordinate system.
---@param origin Position
function Audio:setOriginPos(origin) end

---@return Position
function Audio:originPos() end

-- Number of sounds alive: sounds on the main track plus one per spatial
-- track of a 3D sound.
---@return uint64
function Audio:getLoadedCount() end

-- Maximum number of sounds: the main track's sound capacity plus the
-- maximum number of spatial tracks for 3D sounds.
---@return uint64
function Audio:getTotalCount() end

-- Start the real-time procedural space soundtrack (idempotent).
---@param volume number
---@return boolean
function Audio:startProceduralMusic(volume) end

-- Fade out and stop the procedural soundtrack.
function Audio:stopProceduralMusic() end

-- Set the procedural soundtrack volume (0..1).
---@param volume number
function Audio:setProceduralMusicVolume(volume) end

-- Update the procedural soundtrack's live game-state parameters.
---@param intensity number
---@param warp number
---@param docked number
---@param hostility number
---@param seed integer
function Audio:setProceduralMusicState(intensity, warp, docked, hostility, seed) end

-- Start the continuous procedural flight and docked hangar soundscape (idempotent).
---@param volume number
---@return boolean
function Audio:startFlightAudio(volume) end

-- Fade out and stop the continuous procedural flight soundscape.
function Audio:stopFlightAudio() end

-- Set the continuous flight soundscape volume (0..1.5).
---@param volume number
function Audio:setFlightAudioVolume(volume) end

-- Update the continuous flight soundscape's live ship-state parameters.
---@param flight number
---@param boost number
---@param charge number
---@param travel number
---@param well number
---@param docked number
function Audio:setFlightAudioState(flight, boost, charge, travel, well, docked) end

-- Set the continuous flight soundscape's hull-class timbre (`0.0` = light S-class,
-- `1.0` = heavy C-class capital).
---@param timbre number
function Audio:setFlightAudioTimbre(timbre) end

-- Play a procedural one-shot UI, exploration, harvesting, travel, or combat
-- SFX (`ui_click`, `ui_confirm`, `ui_error`, `ui_hover`, `ui_credits`,
-- `shield_hit`, `hull_hit`, `player_hit`, `warp_charge`, `warp_engage`,
-- `dock_engage`, `jump_spool`, `jump_transit`, `harvest_engage`,
-- `harvest_cycle`, `discovery_chime`, `rank_fanfare`, `market_alert`,
-- `sonar_ping`, ...).
---@param kind string
---@param volume number
function Audio:playSfx(kind, volume) end

-- Play a procedural one-shot SFX with pitch multiplier (`0.5..=2.0`),
-- normalized distance (`0.0` close .. `1.0` far), and stereo pan (`-1.0`
-- left .. `1.0` right).
---@param kind string
---@param volume number
---@param pitch number
---@param distance number
---@param pan number
function Audio:playSfxSpatial(kind, volume, pitch, distance, pan) end

-- A weapon firing, made fresh for this shot: `family` (`cannon`,
-- `flak`, `rail`, `laser`, `beam`, `plasma`, `missile`), `calibre` 0
-- (small) to 1 (the biggest), `pitch` (1 as made; each weapon type its
-- own), `seed` (a different one each shot), `distance` 0 (here) to 1
-- (as far as it carries) and `pan` -1 (left) to 1 (right).
---@param family string
---@param calibre number
---@param pitch number
---@param seed integer
---@param volume number
---@param distance number
---@param pan number
function Audio:playWeapon(family, calibre, pitch, seed, volume, distance, pan) end

-- An explosion: `size` 0 (a fighter) to 1 (a capital ship), `seed` (a
-- different one each time), `distance` and `pan` as for `play_weapon`.
---@param size number
---@param seed integer
---@param volume number
---@param distance number
---@param pan number
function Audio:playExplosion(size, seed, volume, distance, pan) end

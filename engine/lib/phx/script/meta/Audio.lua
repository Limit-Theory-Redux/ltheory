-- AUTO GENERATED. DO NOT MODIFY!
---@meta

---@class Audio
Audio = {}

-- Opens the default output device and creates the listener for 3D sounds.
--
-- Without a device that opens, logs a warning and gives an `Audio` on which every sound is silent.
---@return Audio
function Audio.Create() end

-- Whether there is an output device, so that anything can be heard.
---@return boolean
function Audio:hasDevice() end

-- Plays the sound. A sound that cannot be played, as when the sound limit is
-- reached, logs a warning and returns an instance that is already stopped.
---@param sound Sound
---@param initVolume number
---@param fadeMillis integer
---@return SoundInstance
function Audio:play(sound, initVolume, fadeMillis) end

-- Plays the sound as a part of a group, whose volume and muffling it follows from then on.
---@param group MixGroup
---@param sound Sound
---@param initVolume number
---@param fadeMillis integer
---@return SoundInstance
function Audio:playIn(group, sound, initVolume, fadeMillis) end

-- Plays the sound at a position on a spatial track of its own, panned and
-- attenuated for the listener.
--
-- The volume falls off linearly in decibels, from full volume at the
-- minimum distance to silence at the maximum distance.
---@param sound Sound
---@param initVolume number
---@param fadeMillis integer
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
---@return integer
function Audio:getLoadedCount() end

-- Maximum number of sounds: the main track's sound capacity plus the
-- maximum number of spatial tracks for 3D sounds.
---@return integer
function Audio:getTotalCount() end

-- Plays a computed sound once: `sound` is its number from `SoundBank.cook`, `group` whose voices it
-- takes, `source` who makes it (0 for nobody). Equal sounds one source makes within 0.05 s are heard as
-- one, a little louder. `gain` is in dB, a `pitch` of 1 leaves it as it was made. A looped sound would never
-- end, so it is refused with a warning.
--
-- In the groups World and Distant it comes from `pos`, at full strength up to `reach` away and 6 dB less
-- for each doubling beyond. Whether it is heard among all others is decided in `update`.
---@param sound integer
---@param group MixGroup
---@param source integer
---@param pos Position
---@param gain number
---@param pitch number
---@param reach number
function Audio:emit(sound, group, source, pos, gain, pitch, reach) end

-- Starts a computed sound that `setVoice` can change and `stopVoice` end, as `emit` does otherwise. Gives its
-- number, or 0 if there is no such sound. A looped one lasts until it is stopped: out of reach it is silent,
-- and it comes back when the listener does. One that ends by itself is over once it has ended or others were
-- louder; its number does nothing from then on.
---@param sound integer
---@param group MixGroup
---@param pos Position
---@param gain number
---@param pitch number
---@param reach number
---@return integer
function Audio:startVoice(sound, group, pos, gain, pitch, reach) end

-- Moves and changes a sound from `startVoice`; nothing above `muffle` Hz is heard of it.
---@param voice integer
---@param pos Position
---@param gain number
---@param pitch number
---@param muffle number
function Audio:setVoice(voice, pos, gain, pitch, muffle) end

---@param voice integer
---@param fadeMillis integer
function Audio:stopVoice(voice, fadeMillis) end

-- Chooses which of the computed sounds are heard, and places them around the listener. Once a frame.
---@param seconds number
function Audio:update(seconds) end

-- Number of computed sounds heard at the moment.
---@return integer
function Audio:getVoiceCount() end

-- Sets a group's volume as a linear amplitude, for what plays in it already too.
---@param group MixGroup
---@param volume number
---@param fadeMillis integer
function Audio:setGroupVolume(group, volume, fadeMillis) end

-- Muffles a group: nothing above `hz` is heard of it. 20000 opens it again.
---@param group MixGroup
---@param hz number
---@param fadeMillis integer
function Audio:setGroupMuffle(group, hz, fadeMillis) end

-- Lets the Music group step back by `db` within `down_millis`. It comes back within `back_millis`, once
-- `hold_millis` have passed since the last call.
---@param db number
---@param downMillis integer
---@param holdMillis integer
---@param backMillis integer
function Audio:dipMusic(db, downMillis, holdMillis, backMillis) end

-- Sets the room that shots, hits and blasts are heard in: how loud it answers, in dB, and how large it is,
-- from 0, a cabin, to 1, a hall without end.
---@param gain number
---@param size number
---@param fadeMillis integer
function Audio:setRoom(gain, size, fadeMillis) end

-- Sets the looped sound in which the World sounds that get no voice are heard: up to three beds, where
-- most of them are, as loud as they would be together.
---@param sound integer
function Audio:setDistantSound(sound) end

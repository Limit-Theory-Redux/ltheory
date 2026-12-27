-- Turns the sound settings into the volumes of the engine's groups: *Effects* for what happens in the world,
-- *Interface* for clicks, radio and signals. What plays already follows at once. The music has its volume from
-- `MusicPlayer`, track by track.

local SoundVolumes = {}

---@param db number
---@return number
local function amplitude(db) return 10 ^ (db / 20) end

---Applies the sound switch and the volume settings: after any of them changes.
---@param fadeMs integer|nil
function SoundVolumes.apply(fadeMs)
    local audio, trims = GameState.audio, Config.audio.mix.trims
    if not audio.manager then return end
    local master = audio.soundEnabled and (audio.masterVolume or 1) or 0
    local effects = SoundVolumes.held and 0 or master * (audio.effectsVolume or 1)
    audio.manager:setGroupVolume(MixGroup.Effects, effects * amplitude(trims.effects), fadeMs or 50)
    audio.manager:setGroupVolume(MixGroup.Interface, master * (audio.interfaceVolume or 1) * amplitude(trims.interface),
        fadeMs or 50)
end

---Holds the world still, as while the game is paused, and lets it be heard again.
---@param held boolean
function SoundVolumes.hold(held)
    if SoundVolumes.held == held then return end
    SoundVolumes.held = held
    SoundVolumes.apply(200)
end

return SoundVolumes

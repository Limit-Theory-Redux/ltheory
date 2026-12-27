local SoundBank = require("SoundBank")

---The computed sounds by name, and the way to play them: once (`play`), or lasting (`start`, `change`, `stop`).
---`load` has them made in the background; one that isn't ready yet is silent. Playing hands numbers to the engine
---and leaves nothing behind.
---@class SoundBoard
---@overload fun(self: SoundBoard): SoundBoard class internal
---@overload fun(): SoundBoard class external
local SoundBoard = Class("SoundBoard", function(self)
    ---@type table<string, integer> The engine's number of each sound
    self.ids = {}
    self.loaded = false
    self.made = false
end)

---Starts to make the sounds. Does nothing once it has been called, nor without an output device.
function SoundBoard:load()
    if self.loaded or not GameState.audio.manager:hasDevice() then return end
    self.loaded = true
    self.ids = SoundBank.cook(require("Config.Gen.Rulesets.Sound.GameSounds"))
    GameState.audio.manager:setDistantSound(self.ids.Battle)
end

---Whether every sound is made.
---@return boolean
function SoundBoard:ready()
    if not self.made and self.loaded then
        local made, total = SoundBank.progress()
        self.made = total > 0 and made >= total
    end
    return self.made
end

---@param name string
---@return integer|nil
function SoundBoard:idOf(name)
    return self.ids[name]
end

---Plays a sound once.
---@param name string
---@param group MixGroup
---@param source integer Who makes it: one source's equal sounds within a moment are one; 0 for nobody
---@param pos Position Where it is, in the groups that are heard from a place
---@param gain number|nil In dB
---@param pitch number|nil
---@param reach number|nil Game units up to which it is at full strength
function SoundBoard:play(name, group, source, pos, gain, pitch, reach)
    local id = self.ids[name]
    if id then GameState.audio.manager:emit(id, group, source, pos, gain or 0, pitch or 1, reach or 1) end
end

---Starts a sound that lasts until `stop`: gives its number, 0 when there is none.
---@param name string
---@param group MixGroup
---@param pos Position
---@param gain number|nil
---@param pitch number|nil
---@param reach number|nil
---@return integer voice
function SoundBoard:start(name, group, pos, gain, pitch, reach)
    local id = self.ids[name]
    if not id then return 0 end
    return GameState.audio.manager:startVoice(id, group, pos, gain or 0, pitch or 1, reach or 1)
end

---@param voice integer
---@param pos Position
---@param gain number
---@param pitch number
---@param muffle number|nil Nothing above this frequency (Hz) is heard of it
function SoundBoard:change(voice, pos, gain, pitch, muffle)
    if voice ~= 0 then GameState.audio.manager:setVoice(voice, pos, gain, pitch, muffle or 20000) end
end

---@param voice integer
---@param fadeS number|nil
function SoundBoard:stop(voice, fadeS)
    if voice ~= 0 then GameState.audio.manager:stopVoice(voice, (fadeS or 0.06) * 1000) end
end

return SoundBoard()

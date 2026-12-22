local libphx = require('libphx').lib

---@param _t SoundInstance
---@param mt FfiMetatable<SoundInstance>
function onDef_SoundInstance_t(_t, mt)
    ---@param self SoundInstance
    ---@param volume number
    ---@param fadeMS? integer
    mt.__index.setVolume = function(self, volume, fadeMS)
        local fadeTime = fadeMS or 0 -- set fade time or default to instant
        libphx.SoundInstance_SetVolume(self, volume, fadeTime)
    end

    ---@param self SoundInstance
    ---@param fadeMS? integer
    mt.__index.stop = function(self, fadeMS)
        local fadeTime = fadeMS or 0 -- set fade time or default to instant
        libphx.SoundInstance_Stop(self, fadeTime)
    end
end

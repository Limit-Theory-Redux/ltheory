local SoundManager = require('Shared.Audio.SoundManager')

---@class (exact) SFXObject
---@field __index? SFXObject
---@field name string
---@field path string
---@field sound Sound|nil decoded on first play (`load`)
---@field loadFailed boolean
---@field isLooping boolean
---@field volume number
---@field last_created TimeStamp
local SFXObject = {}
SFXObject.__index = SFXObject

---@class (exact) SFXObjectArgs
---@field name string
---@field path string under Config.paths.soundEffects
---@field volume number
---@field isLooping? boolean

---@param arg SFXObjectArgs
---@return SFXObject
function SFXObject:create(arg)
    if not arg.name or not arg.path or not arg.volume then
        error("SFXObject:create needs a name, a path and a volume: " .. tostring(arg.name or arg.path))
    end

    -- Decoded when first played, not at start-up
    ---@type SFXObject
    local object = {
        name = arg.name,
        path = Config.paths.soundEffects .. arg.path,
        sound = nil,
        loadFailed = false,
        isLooping = arg.isLooping == true,
        volume = arg.volume,
        last_created = TimeStamp.Now(),
    }
    setmetatable(object, SFXObject)
    return object
end

--- The decoded sound, decoding it the first time.
---@return Sound|nil
function SFXObject:load()
    if self.sound or self.loadFailed then
        return self.sound
    end
    self.sound = Sound.Load(self.path, self.isLooping)
    if not self.sound then
        self.loadFailed = true
    end
    return self.sound
end

---Play the sound, scaled by the Effects Volume and Master Volume settings.
---@param volume number|nil default: the volume it was created with
---@param pos Position|nil plays in 3D at this position
---@return SoundInstance|nil
function SFXObject:play(volume, pos)
    if self.last_created:getElapsed() > 0.05 then
        local vol = (volume or self.volume)
            * (GameState.audio.effectsVolume or 1) * (GameState.audio.masterVolume or 1)

        local soundGroup = Enums.SoundGroups.Effects

        if SoundManager:canSoundPlay(soundGroup) then
            local sound = self:load()
            if not sound then
                return nil
            end
            ---@type SoundInstance
            local instance
            if pos then
                instance = GameState.audio.manager:play3d(sound, vol, 0, pos)
            else
                instance = GameState.audio.manager:play(sound, vol, 0)
            end
            SoundManager:addInstance(instance, soundGroup)
            self.last_created = TimeStamp.Now()
            return instance
        end
    end
end

return SFXObject

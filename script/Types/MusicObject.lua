local SoundManager = require('Shared.Audio.SoundManager')

---@class (exact) MusicObject
---@field __index MusicObject
---@field name string
---@field path string
---@field sound Sound|nil decoded on first play (`load`)
---@field loadFailed boolean
---@field isLooping boolean
---@field volume number
---@field instance SoundInstance|nil
local MusicObject = {}
MusicObject.__index = MusicObject

---@param arg { name?: string, path?: string, volume?: number, isAmbient?: boolean, isLooping?: boolean }
---@return MusicObject|nil
function MusicObject:create(arg)
    if not arg.name or not arg.path or not arg.volume then
        Log.Warn("Cannot create MusicObject")
        return
    end
    -- Log.Debug("MusicObject: create new sound: " .. arg.name)

    ---@class (exact) MusicObject
    local object = {}
    object.name = arg.name
    object.path = arg.path
    -- Decoded when first played, not here: every track decoded at start-up
    -- held the first frame back by seconds
    ---@type Sound|nil
    object.sound = nil
    object.loadFailed = false
    object.isLooping = arg.isLooping == true
    object.volume = arg.volume
    ---@type SoundInstance|nil
    object.instance = nil
    setmetatable(object, MusicObject)
    return object
end

--- The decoded track, decoding it the first time.
---@return Sound|nil
function MusicObject:load()
    if self.sound or self.loadFailed then
        return self.sound
    end
    self.sound = Sound.Load(self.path, self.isLooping)
    if not self.sound then
        self.loadFailed = true
    end
    return self.sound
end

---@param volume number|nil
---@param fadeInMS integer|nil
function MusicObject:play(volume, fadeInMS)
    local vol = volume or self.volume

    local soundGroup = Enums.SoundGroups.Music

    -- clear existing instance
    if self.instance then
        self.instance:stop()
        self.instance = nil
    end

    if SoundManager:canSoundPlay(soundGroup) then
        local sound = self:load()
        if not sound then
            return
        end
        -- Log.Debug("[MusicObject:Play] " .. self.name)
        self.instance = GameState.audio.manager:play(sound, vol, fadeInMS)
        SoundManager:addInstance(self.instance, soundGroup)
    end
end

function MusicObject:stop()
    if self.instance then
        self.instance:stop()
        self.instance = nil
    end
end

function MusicObject:Pause()
    if self.instance then
        self.instance:pause(0)
    end
end

function MusicObject:Rewind()
    if self.instance then
        self.instance:setPlayPos(0)
    end
end

---@param volume number
---@param fadeMS integer|nil
function MusicObject:setVolume(volume, fadeMS)
    self.volume = volume
    if self.instance then
        self.instance:setVolume(volume, fadeMS)
    end
end

function MusicObject:IsPlaying()
    if self.instance then
        return self.instance:isPlaying()
    end
end

return MusicObject

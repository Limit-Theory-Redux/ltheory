local SoundManager = require('Legacy.Systems.SFX.SoundManager')

---@class MusicObject
local MusicObject = {}
MusicObject.__index = MusicObject

---What brings a track to the loudness all have (`Config.audio.mix.music`); 1 for one that isn't measured.
---@param path string
---@return number
local function trimOf(path)
    local music = Config.audio.mix.music
    local loudness = music.tracks[path:match("[^/\\]+$")]
    return loudness and 10 ^ (math.min(music.most, music.loudness - loudness) / 20) or 1
end

function MusicObject:create(arg)
    if not arg.name or not arg.path or not arg.volume then
        Log.Warn("Cannot create MusicObject")
        return
    end
    -- Log.Debug("MusicObject: create new sound: " .. arg.name)

    -- The engine logs why a file cannot be loaded.
    local sound = Sound.Load(arg.path, arg.isLooping)
    if not sound then
        return
    end

    local object = {}
    object.name = arg.name
    object.path = arg.path
    object.sound = sound
    object.volume = arg.volume
    object.trim = trimOf(arg.path)
    object.instance = nil
    setmetatable(object, MusicObject)
    return object
end

function MusicObject:play(volume, fadeInMS)
    local vol = volume or self.volume

    local soundGroup = Enums.SoundGroups.Music

    -- clear existing instance
    if self.instance then
        self.instance:stop()
        self.instance = nil
    end

    if SoundManager:canSoundPlay(soundGroup) then
        -- Log.Debug("[MusicObject:Play] " .. self.name)
        local instance = GameState.audio.manager:playIn(MixGroup.Music, self.sound, vol * self.trim, fadeInMS)
        -- One the engine can't play (its sound limit) is stopped from the start: the track counts as not
        -- started, to be tried again, and not as ended.
        if instance:isStopped() then return end
        self.instance = instance
        SoundManager:addInstance(instance, soundGroup)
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

---Goes on from a point in the track.
---@param seconds number
function MusicObject:seek(seconds)
    if self.instance then self.instance:setPlayPos(seconds) end
end

---How far into the track it is; nil while it doesn't play.
---@return number|nil seconds
function MusicObject:getPlayPos()
    if self.instance and self.instance:isPlaying() then return self.instance:getPlayPos() end
    return nil
end

function MusicObject:setVolume(volume, fadeMS)
    self.volume = volume
    if self.instance then
        self.instance:setVolume(volume * self.trim, fadeMS)
    end
end

---Whether it has a sound: one started with the sound off, or that could not be played, has none.
---@return boolean
function MusicObject:isStarted()
    return self.instance ~= nil
end

---Whether its sound has come to its end or been stopped.
---@return boolean
function MusicObject:hasEnded()
    return self.instance ~= nil and self.instance:isStopped()
end

function MusicObject:IsPlaying()
    if self.instance then
        return self.instance:isPlaying()
    end
end

return MusicObject

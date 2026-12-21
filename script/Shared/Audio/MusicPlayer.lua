---@class MusicPlayer
---@field volume number
---@field lastVolume number
---@field _initialized boolean|nil
---@field _eventsRegistered boolean|nil
---@field trackList MusicObject[]
---@field queue MusicObject[]
---@field currentlyPlaying MusicObject|nil
---@field currentTrackNum integer
---@field loadList table<string, string>
---@overload fun(): MusicPlayer
local MusicPlayer = Class("MusicPlayer")

local MusicObject = require("Types.MusicObject")
local rng = RNG.FromTime()

---Initialize the player: read the current audio state and enumerate the
---track directory. Idempotent (state init + view open may both call it).
function MusicPlayer:init()
    self.volume = self:getEffectiveVolume()
    self.lastVolume = self.volume
    if self._initialized then
        return
    end
    self._initialized = true

    self.trackList = {}
    self.queue = {}
    self.currentlyPlaying = nil
    self.currentTrackNum = 0
    self.loadList = {}

    self:findMusic()
    self:registerEvents()
end

function MusicPlayer:registerEvents()
    if self._eventsRegistered then return end
    self._eventsRegistered = true
    EventBus:subscribe(Event.PreRender, self, self.onPreRender)
end

---The volume music plays at: the music volume scaled by the master volume, or
---0 with the sound off.
---@return number
function MusicPlayer:getEffectiveVolume()
    if not GameState.audio.soundEnabled then
        return 0
    end
    return GameState.audio.musicVolume * (GameState.audio.masterVolume or 1)
end

---Set the music volume (the Music Volume setting, 0-1).
---@param volume number
---@param fadeMS integer|nil
function MusicPlayer:setVolume(volume, fadeMS)
    if volume == GameState.audio.musicVolume then
        return
    end

    self.lastVolume = GameState.audio.musicVolume
    GameState.audio.musicVolume = volume

    local actualVolume = self:getEffectiveVolume()
    for _, soundObject in ipairs(self.trackList) do
        soundObject:setVolume(actualVolume, fadeMS)
    end
end

---Apply the sound switch and the music and master volumes to every track: after
---any of them changes.
function MusicPlayer:setGlobalVolume()
    local actualVolume = self:getEffectiveVolume()
    for _, soundObject in ipairs(self.trackList) do
        soundObject:setVolume(actualVolume, 0)
    end
end

function MusicPlayer:onPreRender(_dt)
    local effectiveVolume = self:getEffectiveVolume()
    if effectiveVolume ~= self.volume then
        self.volume = effectiveVolume
    end

    if self.currentlyPlaying and not self.currentlyPlaying:IsPlaying() then
        self.currentlyPlaying = nil
        self.currentTrackNum = 0
    elseif not self.currentlyPlaying and #self.queue > 0 then
        local trackNum = rng:getInt(1, #self.queue)

        if #self.queue > 1 then
            while trackNum == self.currentTrackNum do
                trackNum = rng:getInt(1, #self.queue)
            end
        end

        local track = self.queue[trackNum]
        self.currentlyPlaying = track
        self.currentTrackNum = trackNum
        self.currentlyPlaying:play(self.volume, 2000)
    end
end

---Queue every track except the main-menu theme and start playing one
---randomly (the in-game soundtrack).
function MusicPlayer:playAmbient()
    self:clearQueue()

    for _, soundObject in ipairs(self.trackList) do
        if not string.match(soundObject.name, Config.audio.general.mainMenu) then
            self:queueTrack(soundObject, false)
        end
    end

    if #self.queue > 0 then
        local trackNum = RNG.FromTime():getInt(1, #self.queue)
        self:startTrack(self.queue[trackNum])
    else
        Log.Warn("MusicPlayer:playAmbient: no tracks queued")
    end
end

---@param query string|integer|MusicObject
---@param clearQueue boolean|nil
---@return MusicObject|nil
function MusicPlayer:queueTrack(query, clearQueue)
    local track = self:findTrack(query)

    if not track then
        return nil
    end

    if clearQueue then
        self:clearQueue()
    end

    table.insert(self.queue, track)
    return track
end

function MusicPlayer:clearQueue()
    if #self.queue > 0 then
        self.queue = {}
        if self.currentlyPlaying then
            self.currentlyPlaying:stop()
            self.currentlyPlaying = nil
        end
    end
end

---@param query string|integer|MusicObject
function MusicPlayer:clearQueueTrack(query)
    if #self.queue > 0 then
        if self.currentlyPlaying and self.currentlyPlaying == query then
            self.currentlyPlaying:stop()
            self.currentlyPlaying = nil
        end
        for i, track in ipairs(self.queue) do
            if track == query then
                table.remove(self.queue, i)
                break
            end
        end
    end
end

---@param query string|integer|MusicObject
---@param fadeInMS integer|nil
function MusicPlayer:startTrack(query, fadeInMS)
    local track = self:findTrack(query)
    if track and self.currentlyPlaying ~= track then
        track:Rewind()
        track:play(self.volume, fadeInMS)
        self.currentlyPlaying = track
    end
end

---@param query string|integer|MusicObject
function MusicPlayer:stopTrack(query)
    local track = self:findTrack(query)
    if track and self.currentlyPlaying == track then
        track:stop()
        self.currentlyPlaying = nil
    end
end

---@param query string|integer|MusicObject
---@return MusicObject|nil
function MusicPlayer:findTrack(query)
    for _, soundObject in pairs(self.trackList) do
        if type(query) == "string" then
            if string.find(soundObject.name, query) then
                return soundObject
            end
        elseif query == soundObject then
            return soundObject
        end
    end
    return nil
end

---@private
---Scan the music directory for supported formats (fills loadList).
function MusicPlayer:findMusic()
    for _, fname in ipairs(io.listdirex(Config.paths.soundAmbiance)) do
        local path = Config.paths.soundAmbiance .. fname
        local lowerName = string.lower(fname)
        local isSupported = false

        for _, supportedFormat in ipairs(Config.audio.general.supportedFormats) do
            local suffix = string.lower(supportedFormat)
            if #suffix > 0 and #lowerName >= #suffix and string.sub(lowerName, -#suffix) == suffix then
                isSupported = true
                break
            end
        end

        if isSupported then
            self.loadList[fname] = path

            -- Track registry for the settings menu (song list).
            if not Enums.SoundtrackNames then Enums.SoundtrackNames = {} end
            table.insert(Enums.SoundtrackNames, fname)
            if not Enums.SoundtrackCount then Enums.SoundtrackCount = 0 end
            Enums.SoundtrackCount = Enums.SoundtrackCount + 1
        end
    end
end

---Load the discovered tracks as MusicObjects (streamed by the audio
---manager). The main-menu track is loopable, the rest play once.
function MusicPlayer:loadMusic()
    -- The volume as it is now: user.ini is read after init.
    self.volume = self:getEffectiveVolume()
    for fname, path in pairs(self.loadList) do
        local newMusicObject = MusicObject:create {
            name = fname,
            path = path,
            volume = self.volume,
            isLooping = string.find(path, Config.audio.general.mainMenu) ~= nil,
        }
        table.insert(self.trackList, newMusicObject)
    end

    self.loadList = {}
end

return MusicPlayer

---@class MusicPlayer
---@overload fun(): MusicPlayer
local MusicPlayer = Class("MusicPlayer", function(self) end)

local MusicObject = require("Types.MusicObject")
local rng = RNG.FromTime()

-- Seconds between two tries to start a track, and how many before another takes its turn.
local RETRY_S, TRIES = 1, 3

---Initialize the player: read the current audio state and enumerate the
---track directory. Idempotent (state init + view open may both call it).
function MusicPlayer:init()
    self.trackList = {}
    self.queue = {}
    self.currentlyPlaying = nil
    self.currentTrackNum = 0
    self.ambient = false
    -- How much of the soundtrack is heard, from 0 to 1 (`stepBack`).
    self.share = 1
    self.loadList = {}
    self.volume = self:getEffectiveVolume()
    self.lastVolume = self.volume

    self:findMusic()
    self:registerEvents()
end

function MusicPlayer:registerEvents()
    -- The music plays on while a scene is built (`GameState:HoldScene`).
    self.runsWithoutScene = true
    EventBus:subscribe(Event.PreRender, self, self.onPreRender)
end

---The volume of music as it is set: the music volume scaled by the master volume, or
---0 with the sound off.
---@return number
function MusicPlayer:fullVolume()
    if not GameState.audio.soundEnabled then
        return 0
    end
    return GameState.audio.musicVolume * (GameState.audio.masterVolume or 1)
end

---The volume the soundtrack plays at: less than the full one while it steps back.
---@return number
function MusicPlayer:getEffectiveVolume()
    return self:fullVolume() * (self.share or 1)
end

---Lets the soundtrack step back behind other music. It plays on, unheard at 0, and stays there until it is given
---its full share again.
---@param share number How much of it is heard, from 0 to 1
---@param fadeMS integer
function MusicPlayer:stepBack(share, fadeMS)
    if share == self.share then return end
    self.share = share
    self.volume = self:getEffectiveVolume()
    for _, soundObject in ipairs(self.trackList) do
        soundObject:setVolume(self.volume, fadeMS)
    end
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

---Starts the current track; one that won't start is tried again a second later, and dropped after `TRIES`.
function MusicPlayer:tryPlay()
    local track = self.currentlyPlaying
    if self.trying ~= track then self.trying, self.tries, self.triedAt = track, 0, nil end
    if self.triedAt and self.triedAt:getElapsed() < RETRY_S then return end
    if self.tries >= TRIES then
        -- `currentTrackNum` stays, so another one is picked.
        self.currentlyPlaying, self.trying = nil, nil
        return
    end
    self.tries, self.triedAt = self.tries + 1, TimeStamp.Now()
    track:play(self.volume, 2000)
    if track:isStarted() then self.trying = nil end
end

function MusicPlayer:onPreRender(dt)
    local effectiveVolume = self:getEffectiveVolume()
    if effectiveVolume ~= self.volume then
        self.volume = effectiveVolume
    end

    -- A track that ended makes way for the next in the same frame, so its name never blinks out. One
    -- picked with the sound off has no sound to end: it stays, and starts once the sound is on.
    if self.currentlyPlaying and self.currentlyPlaying:hasEnded() then
        self.currentlyPlaying = nil
        self.currentTrackNum = 0
    -- Without an output device no track ever starts, and it would be tried again every frame.
    elseif self.currentlyPlaying and not self.currentlyPlaying:isStarted() and GameState.audio.soundEnabled
        and GameState.audio.manager:hasDevice() then
        self:tryPlay()
    end

    if not self.currentlyPlaying and #self.queue > 0 then
        local trackNum = rng:getInt(1, #self.queue)

        if #self.queue > 1 then
            while trackNum == self.currentTrackNum do
                trackNum = rng:getInt(1, #self.queue)
            end
        end

        local track = self.queue[trackNum]
        self.currentlyPlaying = track
        self.currentTrackNum = trackNum
        self:tryPlay()
    end
end

---Queue every track except the main-menu theme and start playing one
---randomly (the in-game soundtrack). Asked for while it plays already, the track that plays goes on.
function MusicPlayer:playAmbient()
    if self.ambient and self.currentlyPlaying then return end
    self:clearQueue()

    for _, soundObject in ipairs(self.trackList) do
        if not string.match(soundObject.name, Config.audio.general.mainMenu) then
            self:queueTrack(soundObject, false)
        end
    end

    if #self.queue > 0 then
        local trackNum = RNG.FromTime():getInt(1, #self.queue)
        self:startTrack(self.queue[trackNum])
        self.ambient = true
    else
        Log.Warn("MusicPlayer:playAmbient: no tracks queued")
    end
end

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
    self.ambient = false
    if #self.queue > 0 then
        self.queue = {}
        if self.currentlyPlaying then
            self.currentlyPlaying:stop()
            self.currentlyPlaying = nil
        end
    end
end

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

function MusicPlayer:startTrack(query, fadeInMS)
    local track = self:findTrack(query)
    if track and self.currentlyPlaying ~= track then
        track:Rewind()
        track:play(self.volume, fadeInMS)
        self.currentlyPlaying = track
    end
end

---Plays a track from a point in it, in place of what plays and is queued.
---@param query string|MusicObject
---@param seconds number where in the track it starts
---@param fadeInMS integer|nil
---@return MusicObject|nil track
function MusicPlayer:playFrom(query, seconds, fadeInMS)
    local track = self:queueTrack(query, true)
    if not track then return nil end
    track:play(self:getEffectiveVolume(), fadeInMS)
    track:seek(seconds)
    self.currentlyPlaying, self.currentTrackNum = track, 1
    return track
end

---A track's name as the player reads it: its file's name without its ending and the soundtrack's prefix.
---@param track MusicObject
---@return string
local function titleOf(track)
    if not track.title then
        track.title = track.name:gsub("%.%w+$", ""):gsub("^LTR_", ""):gsub("_", " ")
    end
    return track.title
end

---The name of the track that plays.
---@return string|nil
function MusicPlayer:currentTitle()
    return self.currentlyPlaying and titleOf(self.currentlyPlaying)
end

---Plays the track before or after the one that plays, by name, round the whole soundtrack. What is queued
---stays, and goes on after it.
---@param by integer 1: the next, -1: the one before
function MusicPlayer:step(by)
    local tracks = self.byTitle
    if not tracks or #tracks ~= #self.trackList then
        tracks = {}
        for i, track in ipairs(self.trackList) do tracks[i] = track end
        table.sort(tracks, function(a, b) return titleOf(a) < titleOf(b) end)
        self.byTitle = tracks
    end
    if #tracks == 0 then return end
    local at = 0
    for i, track in ipairs(tracks) do
        if track == self.currentlyPlaying then at = i end
    end
    if self.currentlyPlaying then self.currentlyPlaying:stop() end
    self.currentlyPlaying = nil
    self:startTrack(tracks[(at + by - 1) % #tracks + 1], 500)
end

function MusicPlayer:stopTrack(query)
    local track = self:findTrack(query)
    if track and self.currentlyPlaying == track then
        track:stop()
        self.currentlyPlaying = nil
    end
end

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

---Whether the name ends in a supported audio extension. Anything else in the
---directory must not reach `Sound.Load`, which fails on it.
---@param fname string
---@return boolean
local function isSupportedFile(fname)
    local name = fname:lower()
    for _, extension in ipairs(Config.audio.general.supportedFormats) do
        if name:sub(-#extension) == extension then
            return true
        end
    end
    return false
end

---@private
---Scan the music directory for supported formats (fills loadList).
function MusicPlayer:findMusic()
    for _, fname in ipairs(io.listdirex(Config.paths.soundAmbiance)) do
        if isSupportedFile(fname) then
            self.loadList[fname] = Config.paths.soundAmbiance .. fname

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

--[[
SoundTest: checks what the game asks the audio engine for, with a recorder in its place: no output device, no scene.

- Every sound the mix names is one of the game's sounds.
- The ship: the engine opens with power, rests in travel mode and closes when it stops; the drive's run lasts from
  the departure to the arrival; a drive that ended without telling falls silent.
- The fight: a fast gun is one lasting sound and rings out with a shot; of many ships only some have their own; a
  heavy hit on the player's ship dulls the ears, one on another ship doesn't; a beam's contact lasts while it burns.
- Work: the laser sounds while it cuts, a rock that is emptied splits once, a pulse's finds answer in turn, a
  missile's warnings come sooner the nearer it is.
- The volumes: the sound switch, a slider and the pause reach the groups at once.
- `CombatEvents` tells its listeners, until they unsubscribe.
- The music: a track starts with and without a fade, through the engine itself.
- The screens: every moment has a sound of its own, what happens within one frame makes one sound, the mouse makes a
  sound only over something new, a stream goes on while a screen is open, and without computed sounds a click is
  left to whoever reports it.

Logs "SoundTest: N checks passed, M failed"; a failure ends with an error (exit code 1, `Core.Call`).
]]

local Application  = require('States.Application')
local SoundBoard   = require('Modules.Audio.Managers.SoundBoard')
local ShipSound    = require('Modules.Audio.Managers.ShipSound')
local FightSound   = require('Modules.Audio.Managers.FightSound')
local WorkSound    = require('Modules.Audio.Managers.WorkSound')
local BattleMusic  = require('Modules.Audio.Managers.BattleMusic')
local ScreenSound  = require('Modules.Audio.Managers.ScreenSound')
local SoundVolumes = require('Shared.Audio.SoundVolumes')
local MusicPlayer  = require('Shared.Audio.MusicPlayer')
local SoundManager = require('Legacy.Systems.SFX.SoundManager')
local MusicObject  = require('Types.MusicObject')
local CombatEvents = require('Shared.Helpers.CombatEvents')
local ScreenEvents = require('Shared.Helpers.ScreenEvents')
local WeaponRegistry = require('Shared.Registries.WeaponRegistry')
local ScaleConfig  = require('Config.Gen.UniverseScaleConfig')

---@class SoundTest: Application
local SoundTest = Subclass("SoundTest", Application)

local STEP = 1 / 60
local OWN = 1

function SoundTest:check(ok, what)
    if ok then
        self.passed = self.passed + 1
    else
        self.failed = self.failed + 1
        Log.Warn("SoundTest: FAILED: %s", what)
    end
end

---Notes what is asked of it, by the sounds' names, and asks the engine the same: that stops at a number that is missing
---or no number. No sounds are cooked here, so it plays none of them.
local Recorder = Class("SoundTestRecorder", function(self, engine)
    self.engine = engine
    self.played, self.voices, self.volumes, self.gains, self.last = {}, {}, {}, {}, 0
end)

---The engine reads a place without asking whether there is one.
local function placed(pos) return pos or error("a sound without a place") end

function Recorder:hasDevice() return true end
function Recorder:emit(id, group, source, pos, ...)
    self.engine:emit(id, group, source, placed(pos), ...)
    self.played[id] = (self.played[id] or 0) + 1
    self.gains[id] = (...)
end
function Recorder:startVoice(id, group, pos, gain, ...)
    self.engine:startVoice(id, group, placed(pos), gain, ...)
    self.last = self.last + 1
    self.voices[self.last] = { id = id, gain = gain }
    return self.last
end
function Recorder:setVoice(voice, pos, gain, pitch, muffle)
    self.engine:setVoice(voice, placed(pos), gain, pitch, muffle)
    local v = self.voices[voice]
    if v then v.gain, v.pitch, v.muffle = gain, pitch, muffle end
end
function Recorder:stopVoice(voice, fadeMs)
    self.engine:stopVoice(voice, fadeMs)
    self.voices[voice] = nil
end
function Recorder:setGroupVolume(group, volume, fadeMs)
    self.engine:setGroupVolume(group, volume, fadeMs)
    self.volumes[tonumber(group)] = volume
end

---How often a sound was played.
function Recorder:count(name) return self.played[SoundBoard:idOf(name)] or 0 end

---The sounds of a name that can still be stopped.
function Recorder:lasting(name)
    local found = {}
    for _, voice in pairs(self.voices) do
        if voice.id == SoundBoard:idOf(name) then found[#found + 1] = voice end
    end
    return found
end

---@return Recorder
function SoundTest:listen()
    local recorder = Recorder(self.engineAudio)
    GameState.audio.manager = recorder
    return recorder
end

function SoundTest:checkNames()
    local function look(value)
        if type(value) ~= "table" then return end
        for key, inner in pairs(value) do
            if key == "sound" or key == "loop" then
                self:check(SoundBoard:idOf(inner), "the mix names an unknown sound " .. tostring(inner))
            end
            look(inner)
        end
    end
    look(Config.audio.mix)
end

function SoundTest:checkShip()
    local heard, ship, place = self:listen(), ShipSound(), Config.audio.mix.cockpit
    local state = { pos = Position(), radius = 15, thrust = 0, boost = 0, speed = 0, turn = 0, travelling = false }
    local function fly(seconds)
        for _ = 1, seconds / STEP do ship:update(state, place, STEP) end
    end
    fly(0.5)
    self:check(#heard:lasting("EngineIdle") == 1 and #heard:lasting("CabinHum") == 1, "a resting ship hums")
    self:check(#heard:lasting("EngineThrust") == 0, "an engine without power takes no voice")
    state.thrust = 1
    fly(0.2)
    local thrust = heard:lasting("EngineThrust")[1]
    local early = thrust and thrust.muffle or 0
    fly(3)
    self:check(thrust and thrust.muffle > early * 2, "power opens the engine's sound")
    self:check(thrust and thrust.pitch > 0.99 and early > 0, "at full power it has its own pitch")
    ship:jump("spool", state.pos, 5)
    self:check(#heard:lasting("TravelCharge") == 1, "the drive charges")
    state.travelling = true
    ship:jump("depart", state.pos)
    fly(6)
    self:check(#heard:lasting("TravelCharge") == 0 and heard:count("TravelLaunch") == 1,
        "the charge ends in the launch")
    self:check(#heard:lasting("TravelRun") == 1 and #heard:lasting("EngineThrust") == 0,
        "the engine rests in travel mode")
    state.travelling = false
    ship:jump("arrive", state.pos)
    self:check(#heard:lasting("TravelRun") == 0 and heard:count("TravelDrop") == 1, "the run ends with the arrival")
    ship:jump("depart", state.pos)
    fly(1)
    self:check(#heard:lasting("TravelRun") == 0, "a drive that isn't running falls silent")
    ship:stop()
    self:check(next(heard.voices) == nil, "a ship that is gone leaves no sound")
end

function SoundTest:checkFight()
    local heard, fight, here = self:listen(), FightSound(), Position()
    fight.locate = function() return here end
    local gun = WeaponRegistry:get(Enums.Weapon.Type.Autocannon)
    local fast = setmetatable({ cooldown = 0.08 }, { __index = gun })
    local function wait(seconds, act)
        for _ = 1, seconds / STEP do
            if act then act() end
            fight:update(STEP, OWN, 100, here)
        end
    end
    wait(0.1)
    wait(1, function() fight:onShot({ id = OWN }, fast, here) end)
    self:check(#heard:lasting("AutocannonBurst") == 1, "a fast gun is one lasting sound")
    local before = heard:count("Autocannon")
    wait(1)
    self:check(#heard:lasting("AutocannonBurst") == 0 and heard:count("Autocannon") == before + 1,
        "it rings out with one shot when it stops")
    wait(0.5, function() for id = 2, 60 do fight:onShot({ id = id }, fast, here) end end)
    self:check(#heard:lasting("AutocannonBurst") <= 10, "of many ships only some have a lasting sound")
    wait(1)

    fight:onImpact(5, here, false, 90, false)
    self:check(fight.now - fight.stunnedAt > 1, "another ship's blow doesn't dull the ears")
    fight:onImpact(OWN, here, true, 90, false)
    self:check(fight.now - fight.stunnedAt > 1, "a blow the shield takes doesn't either")
    fight:onImpact(OWN, here, false, 90, false)
    self:check(fight.now == fight.stunnedAt and fight.now == fight.foughtAt, "a heavy one on the hull does")
    wait(1, function() fight:onImpact(7, here, true, 2, true) end)
    self:check(#heard:lasting("BeamContact") == 1, "a beam's contact lasts while it burns")
    wait(1)
    self:check(#heard:lasting("BeamContact") == 0, "and ends after it")
    fight:onBlast(here, 1e9)
    self:check(#heard:lasting("BlastHuge") == 1, "the largest blast has a sound")
    self:check(fight.hush > 5, "and others' guns step back for it")
    wait(4)
    self:check(fight.hush < 0.1, "until it is over")
    self:checkShares(fight, wait, here)
end

---Who is heard when everybody shoots: the player first, and every kind of gun.
---@param fight FightSound
---@param wait fun(seconds: number, act: fun()|nil)
---@param here Position
function SoundTest:checkShares(fight, wait, here)
    local heard, mix = self:listen(), Config.audio.mix
    local rail = WeaponRegistry:get(Enums.Weapon.Type.Railgun)
    local slow = setmetatable({ id = Enums.Weapon.Type.Railgun, cooldown = 1.6 }, { __index = rail })
    local pulse = { cooldown = 0.35, damage = 0, mountSizeClass = "m",
        effect = { kind = Enums.Weapon.Effect.Beam, duration = 0.3 } }
    wait(0.5, function()
        for id = 2, 60 do fight:onShot({ id = id }, id % 2 == 0 and slow or pulse, here) end
    end)
    self:check(#heard:lasting("Railgun") <= mix.guns.most.Railgun, "a kind with a long echo keeps to its places")
    local lasers = #heard:lasting("Laser")
    self:check(lasers > 0 and lasers <= mix.guns.most.Laser, "and a short beam is heard as a shot beside it")
    local before = heard:count("Laser")
    wait(0.1, function() fight:onShot({ id = OWN }, pulse, here) end)
    self:check(heard:count("Laser") == before + 1, "the player's is always heard, what it fires in one go as one shot")
    fight:onImpact(OWN, here, true, 15, false)
    fight:onImpact(9, here, true, 15, false)
    local id = SoundBoard:idOf("ShieldHit")
    self:check(heard.gains[id] - heard:lasting("ShieldHit")[1].gain >= 10, "a hit on the player is far louder")
end

---The music of a battle: who fights where, and who plays for it.
function SoundTest:checkBattleMusic()
    local config = Config.audio.mix.battle
    local audio = GameState.audio
    self:listen()
    -- The engine plays it, too quiet to hear, and the time is the test's.
    local engine, musicVolume = self.engineAudio, audio.musicVolume
    local fight, music = FightSound(), BattleMusic()
    audio.manager.playIn = function(_, ...) return engine:playIn(...) end
    -- Nothing is composed here: every piece is another one of the same sound, and there when the test says so.
    local realPiece, sound = BattlePiece, Sound.Load(Config.paths.soundAmbiance .. self:musicFile(), true)
    local composed, freed, strikes, slow, hurry, left = 0, 0, 0, false, nil, nil
    BattlePiece = { Compose = function(_, last, without, isHurried)
        composed, hurry, left = composed + 1, isHurried, without
        local name = "Piece" .. composed
        self:check(last ~= name, "it is told what was played before")
        return { getFamily = function() return name end, getBar = function() return 3 end,
            isReady = function() return not slow end, free = function() freed = freed + 1 end,
            getSound = function(_, part)
                strikes = strikes + (part == "Strike" and 1 or 0)
                self:check(part ~= without, "nobody plays who was left out")
                return sound
            end }
    end }
    audio.musicVolume, MusicPlayer.share = 1e-4, 1
    local time = 0
    music.position = function() time = time + STEP return time end
    ---The piece and its band, as one word.
    local function band() return music.family .. " " .. table.concat(music.fighters.names, " ") end
    local gun = WeaponRegistry:get(Enums.Weapon.Type.Railgun)
    local here, metre = Position(), ScaleConfig:toGameUnits(1, "starSystem")
    fight.locate = function() return here end
    fight.isFoe = function(id) return id % 2 == 0 end
    ---How much louder the band is than the soundtrack, in dB.
    local function above()
        local power = 0
        for name, given in pairs(music.given) do
            power = power + (given / audio.musicVolume) ^ 2 * 10 ^ (config.parts[name].loudness / 10)
        end
        return 10 * math.log(power) / math.log(10) - Config.audio.mix.music.loudness
    end
    local changes, before = 0, 0
    local function wait(seconds, ships, away, hull)
        for step = 1, seconds / STEP do
            local flying = type(ships) == "function" and ships(step * STEP) or ships
            fight:update(STEP, OWN, 100, here)
            for id = 2, 1 + flying do fight:onShot({ id = id }, gun, Position(away * metre, 0, 0)) end
            local fierce, foes = fight:fierceness()
            music:update(STEP, fierce, foes, hull, here)
            local count = music.fighters and music.fighters.count or 0
            if count ~= before then changes, before = changes + 1, count end
        end
    end
    music:prepare(true)
    music:prepare(false)
    self:check(composed == 1 and hurry, "one piece is made ahead, and fast behind a loading screen")
    self:check(left == "" or left == "Motion" or left == "Chords", "what nobody plays isn't made")
    wait(5, 20, config.near[2] + 1000, 1)
    self:check(music.playing == nil, "a battle far off has no music")
    wait(10, 4, config.near[1], 1)
    self:check(music:leads() and music.fighters.count == 3, "near a small one three parts play")
    self:check(MusicPlayer.share < 0.5, "and the soundtrack steps back")
    self:check(above() > -0.5 and above() < config.swell, "for a band that is no quieter: " .. above())
    wait(25, 24, 0, 1)
    self:check(music.fighters.count == #music.fighters.names and music.warners.count == 0,
        "in a large one all of the band does")
    self:check(math.abs(above() - config.swell) < 0.5, "and is louder than the soundtrack: " .. above())
    local first = band()
    wait(15, 24, 0, 0.2)
    self:check(strikes == 1, "one strike opens the piece")
    self:check(music.warners.count == 1, "with a hull that gives way one joins who warns")
    changes = 0
    wait(60, function(t) return t % 8 < 4 and 16 or 7 end, 0, 1)
    self:check(changes <= 4, "a fight that comes in waves doesn't make them come and go: " .. changes)
    wait(40, 0, 0, 1)
    self:check(music.playing == nil and MusicPlayer.share == 1, "after the fight the soundtrack is back")
    self:check(strikes == 2, "and one closed the piece")
    wait(8, 12, 0, 1)
    self:check(music.playing ~= nil and band() == first, "it flares up again: the same battle, the same band")
    self:check(composed == 1 and freed == 0, "with one piece in memory")
    wait(40 + config.lull, 0, 0, 1)
    self:check(composed == 2 and not hurry and freed == 1, "after the battle the next is made, beside the game")
    slow = true
    wait(8, 12, 0, 1)
    self:check(music.playing == nil and MusicPlayer.share == 1, "until it is there, the soundtrack goes on")
    slow = false
    wait(2, 12, 0, 1)
    self:check(music.playing ~= nil and band() ~= first, "the next battle has another piece")
    first = band()
    wait(40, 0, 0, 1)
    here = Position((config.away + 1000) * metre, 0, 0)
    fight.locate = function() return here end
    fight:update(STEP, OWN, 100, here)
    for id = 2, 13 do fight:onShot({ id = id }, gun, here) end
    for _ = 1, 3 / STEP do music:update(STEP, 12, 0, 1, here) end
    self:check(music.playing ~= nil and band() ~= first and hurry, "and so has a battle somewhere else, at once")
    music:stop(0)
    self:check(music.piece == nil and freed == composed, "when the system goes, its music does")
    audio.musicVolume = 0
    music:prepare(true)
    self:check(music.piece == nil, "for who has the music off none is made")
    BattlePiece = realPiece
    self:check(BattleMusic.dangerOf(12, 10, 1) == 1 and BattleMusic.dangerOf(12, 6, 1) == 0,
        "many more foes are a danger, as many as friends are not")
    audio.musicVolume = musicVolume
end

function SoundTest:checkWork()
    local heard, work = self:listen(), WorkSound()
    local state = { pos = Position(), lasing = true, recharging = false, taken = 0, rockEmpty = false }
    local function wait(seconds) for _ = 1, seconds / STEP do work:update(state, STEP) end end
    wait(0.5)
    self:check(#heard:lasting("MiningBeam") == 1, "the laser sounds while it cuts")
    state.taken, state.rockEmpty = 4, true
    wait(1)
    self:check(heard:count("RockSplit") == 1, "an emptied rock splits once")
    state.lasing = false
    wait(0.1)
    self:check(next(heard.voices) == nil, "the laser falls silent with its beam")
    for i = 1, 9 do work:echo(state.pos, i) end
    wait(0.3)
    self:check(heard:count("ScanEcho") == 1, "the finds answer in turn")
    wait(4)
    self:check(heard:count("ScanEcho") == Config.audio.mix.work.echo.most, "and only the nearest")
    state.missile = 30
    wait(6)
    local far = heard:count("MissileWarning")
    state.missile = 1
    wait(6)
    self:check(far > 0 and heard:count("MissileWarning") > far * 2, "a near missile warns more often")
end

function SoundTest:checkVolumes()
    local heard, audio = self:listen(), GameState.audio
    local enabled, effects = audio.soundEnabled, audio.effectsVolume
    local group, interface = tonumber(MixGroup.Effects), tonumber(MixGroup.Interface)
    audio.soundEnabled = true
    SoundVolumes.apply()
    local full = heard.volumes[group]
    audio.effectsVolume = effects * 0.5
    SoundVolumes.apply()
    self:check(math.abs(heard.volumes[group] - full * 0.5) < 1e-6, "the effects slider reaches its group")
    SoundVolumes.hold(true)
    self:check(heard.volumes[group] == 0 and heard.volumes[interface] > 0, "a pause holds the world, not the interface")
    SoundVolumes.hold(false)
    audio.soundEnabled = false
    SoundVolumes.apply()
    self:check(heard.volumes[group] == 0 and heard.volumes[interface] == 0, "the sound switch reaches both")
    audio.soundEnabled, audio.effectsVolume = enabled, effects
end

function SoundTest:checkEvents()
    local blasts = 0
    local listener = { onBlast = function() blasts = blasts + 1 end }
    local unsubscribe = CombatEvents:subscribe(listener)
    CombatEvents:blast(Position(), 1)
    CombatEvents:shot(nil, {}, nil)
    unsubscribe()
    CombatEvents:blast(Position(), 1)
    self:check(blasts == 1, "a listener hears what it listens for, until it unsubscribes")
end

function SoundTest:checkScreens()
    local heard, screen, now = self:listen(), ScreenSound(), 0
    local moments = Config.audio.mix.screens.moments
    local function wait(seconds, open, act)
        for _ = 1, math.max(1, math.floor(seconds / STEP + 0.5)) do
            if act then act() end
            now = now + STEP
            screen:update(open == true, now)
        end
    end
    local unsubscribe = ScreenEvents:subscribe(screen)
    SoundBoard.made = false
    self:check(not ScreenEvents:report("click"), "without the computed sounds nobody answers a click")
    SoundBoard.made = true
    for moment, config in pairs(moments) do
        if moment ~= "hover" then
            self:check(ScreenEvents:report(moment), "a moment is answered: " .. moment)
            wait(STEP)
            self:check(heard:count(config.sound) == 1, "and has its sound: " .. moment)
        end
    end
    ScreenEvents:report("click")
    ScreenEvents:report("mapOpen")
    ScreenEvents:report("tab")
    wait(STEP)
    self:check(heard:count("ScreenMapOpen") == 2 and heard:count("ScreenClick") == 1 and heard:count("ScreenTab") == 1,
        "a click that opens the map is only the map that opens")
    wait(0.5, false, function() ScreenEvents:hover("a") end)
    self:check(heard:count("ScreenHover") == 1, "resting on one thing the mouse makes one sound")
    wait(0.5, false, function() ScreenEvents:hover("b") end)
    wait(0.1)
    wait(0.5, false, function() ScreenEvents:hover("b") end)
    self:check(heard:count("ScreenHover") == 3, "the next one, or coming back, makes another")
    wait(0.5, false, function() ScreenEvents:report("step") end)
    local steps = heard:count("ScreenStep")
    self:check(steps > 5 and steps < 15, "a slider that is drawn ticks, but not every frame")
    self:check(#heard:lasting("ScreenStream") == 0, "without an open screen there is no stream")
    wait(2, true)
    self:check(#heard:lasting("ScreenStream") == 1, "it goes on behind an open screen")
    wait(3)
    self:check(next(heard.voices) == nil, "and ends when that closes")
    unsubscribe()
    self:check(not ScreenEvents:report("click"), "who unsubscribed is not asked any more")
end

---@return string|nil # One of the soundtrack's files
function SoundTest:musicFile()
    for _, name in ipairs((io.listdirex(Config.paths.soundAmbiance))) do
        if name:lower():find("%.ogg$") then return name end
    end
end

---The music, through the engine itself, silently.
function SoundTest:checkMusic()
    local audio = GameState.audio
    audio.manager = self.engineAudio
    -- A track that starts is entered in its sound group.
    SoundManager:init()
    local file = self:musicFile()
    local musicVolume = audio.musicVolume
    audio.musicVolume = 0
    local track = MusicObject:create {
        name = file, path = Config.paths.soundAmbiance .. file, volume = 0, isLooping = false }
    MusicPlayer.trackList, MusicPlayer.queue, MusicPlayer.volume = { track }, {}, 0
    for what, start in pairs {
        ["without a fade"] = function() MusicPlayer:startTrack(track) end,
        ["with a fade"] = function() MusicPlayer:startTrack(track, 500) end,
        ["from a point in it"] = function() MusicPlayer:playFrom(track, 2) end,
    } do
        local ok, err = pcall(start)
        self:check(ok, "a track starts " .. what .. ": " .. tostring(err))
        self:check(ok and (track:isStarted() or not audio.manager:hasDevice()), "and plays: " .. what)
        MusicPlayer:clearQueue()
        MusicPlayer:stopTrack(track)
    end
    self:check(pcall(function() audio.manager:playIn(MixGroup.Interface, track.sound):stop() end),
        "a sound plays in a group without a volume and a fade")
    audio.musicVolume = musicVolume
end

function SoundTest:onInit()
    self.passed, self.failed = 0, 0
    local engine, ids, made = GameState.audio.manager, SoundBoard.ids, SoundBoard.made
    self.engineAudio = engine
    SoundBoard.ids = {}
    for i, entry in ipairs(require("Config.Gen.Rulesets.Sound.GameSounds")) do SoundBoard.ids[entry.name] = i end
    self:checkNames()
    self:checkShip()
    self:checkFight()
    self:checkWork()
    self:checkVolumes()
    self:checkEvents()
    self:checkScreens()
    self:checkMusic()
    self:checkBattleMusic()
    GameState.audio.manager, SoundBoard.ids, SoundBoard.made = engine, ids, made
    Log.Info("SoundTest: %d checks passed, %d failed", self.passed, self.failed)
    if self.failed > 0 then error("SoundTest failed") end
    self:quit()
end

return SoundTest

local MusicPlayer = require("Shared.Audio.MusicPlayer")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")

---The music of a battle. Each battle has a piece of its own, composed for it and never heard before, played by a band
---drawn from the piece's parts. Both stay the same until the battle is over, also through a lull.
---
---Who of the band plays is decided by the heat of the fighting around the ear, and by how badly it goes for the
---player: the hotter, the more join, always in the band's own order, and the last to join is the first to leave.
---Nobody comes and goes all the time: they change at the start of a bar and one by one, an instrument stays for some
---bars, and leaves only once it has cooled down well below where it joined. In between only the loudness of all
---follows the fight: from as loud as the soundtrack upwards, no matter how many play. A strike opens the piece and
---another closes it. The soundtrack steps back for the band, and goes on where it was once the band is silent.
---
---The parts of a piece are equally long, and written to fit each other whoever plays. They are started together and go
---round and round, so who joins is in time. Which there are and when they join: `Config.audio.mix.battle`.
---
---A piece takes some seconds to compute (`BattlePiece`), so one is always made ahead: `prepare` has it made while a
---star system loads, and once a battle is over the next one is made in the background. A battle that comes earlier has
---no music until it is there.
---@class BattleMusic
---@overload fun(self: BattleMusic): BattleMusic class internal
---@overload fun(): BattleMusic class external
local BattleMusic = Class("BattleMusic", function(self)
    self.heat, self.danger = 0, 0
    -- The band: who plays for the heat and who for the danger, in the order they join; `bars` says when each did.
    ---@type { names: string[], count: integer, bars: integer[] }|nil
    self.fighters, self.warners = nil, nil
    ---@type BattlePiece|nil What is played, or will be in the next battle
    self.piece = nil
    -- What the piece feels like and how long its bars are, once it is played; and whether a battle has had it.
    self.family, self.barLength, self.isUsed = "", 0, false
    ---@type table<string, SoundInstance>|nil By the instrument, while they are started
    self.playing = nil
    ---@type table<string, number> How far each instrument is in, from 0 to 1, and the volume it was given last
    self.levels, self.given = {}, {}
    ---@type number|nil How loud those who play are together, in LUFS
    self.loudness = nil
    self.bar, self.count = -1, 0
    -- How long nobody has played.
    self.silentFor = 0
    -- Where the ear was when somebody last played.
    self.x, self.y, self.z = 0, 0, 0
    self.rng = RNG.FromTime()
end)

-- An instrument is let in this much before the bar, so that its first beat is whole.
local EARLY = 0.08

---@private
---A whole number from `low` to `high`, all as likely (`RNG:getInt` favours those in between).
---@return integer
function BattleMusic:roll(low, high)
    return math.min(high, low + math.floor(self.rng:getUniform() * (high - low + 1)))
end

---@private
---Draws who of the piece plays for the heat or the danger, in the order they stand in: all, or all but one.
---@param who { names: string[], spare: string[] } The parts, and those a battle may be without
---@return { names: string[], count: integer, bars: integer[] }
---@return string without Who is left out; empty if nobody is
function BattleMusic:draw(who)
    local without, names = who.spare[self:roll(0, #who.spare)], {}
    for _, name in ipairs(who.names) do
        if name ~= without then names[#names + 1] = name end
    end
    return { names = names, count = 0, bars = {} }, without or ""
end

---Whether music is heard at all.
---@return boolean
local function isWanted() return MusicPlayer:fullVolume() > 0 end

---@private
---Lets go of the piece, which is large: now, not when a collection finds it.
function BattleMusic:forget()
    if self.piece then self.piece:free() end
    self.piece, self.isUsed = nil, false
end

---Sees to it that there is a piece for the next battle.
---@param isHurried boolean Whether it is made as fast as possible: behind a loading screen, or for a battle that waits
function BattleMusic:prepare(isHurried)
    if self.piece and not self.isUsed or not isWanted() then return end
    local config, without = Config.audio.mix.battle, nil
    self.fighters, without = self:draw(config.heat.who)
    self.warners = self:draw(config.danger.who)
    self:forget()
    self.piece = BattlePiece.Compose(self.rng:get32(), self.family, without, isHurried)
end

---Where the band is in its music.
---@return number seconds
function BattleMusic:position()
    return self.playing[self.fighters.names[1]]:getPlayPos()
end

---How far the band is there, from 0 to 1: its first player opens and closes the piece.
---@return number
function BattleMusic:presence()
    return self.playing and self.levels[self.fighters.names[1]] or 0
end

---Whether it is what is heard as music.
---@return boolean
function BattleMusic:leads() return self:presence() > 0.5 end

---How badly a fight goes for the player.
---@param fierce number
---@param foes number
---@param hull number
---@return number danger From 0 to 1
function BattleMusic.dangerOf(fierce, foes, hull)
    local config = Config.audio.mix.battle.danger
    local broken = (config.hull[1] - hull) / (config.hull[1] - config.hull[2])
    local odds = foes < config.foes and 0 or foes / math.max(1, fierce - foes)
    local outnumbered = (odds - config.odds[1]) / (config.odds[2] - config.odds[1])
    return Math.Clamp01(math.max(broken, outnumbered))
end

---@private
---@return number
local function follow(value, target, dt)
    local config = Config.audio.mix.battle
    return value + (target - value) * (1 - math.exp(-dt / (target > value and config.rise or config.fall)))
end

---@param dt number
---@param fierce number How many ships fight around the ear (`FightSound:fierceness`)
---@param foes number How many of them are against the player
---@param hull number What is left of the player's hull, from 0 to 1
---@param ear Position
function BattleMusic:update(dt, fierce, foes, hull, ear)
    local config = Config.audio.mix.battle
    self.heat = follow(self.heat, fierce, dt)
    self.danger = follow(self.danger, BattleMusic.dangerOf(fierce, foes, hull), dt)
    if not self.playing then
        self.silentFor = self.silentFor + dt
        -- The last battle is over for good.
        if self.isUsed and self.silentFor > config.lull then self:prepare(false) end
        if self.heat < config.heat.joins[1] or not isWanted() or not self:gather(ear) then return end
    end

    local bar = math.floor((self:position() + EARLY) / self.barLength)
    if bar ~= self.bar then
        self.bar, self.count = bar, self.count + 1
        local before = self.fighters.count
        self:change(self.fighters, config.heat.joins, self.heat)
        if self.fighters.count == 1 and before ~= 1 then self:strike(before == 0 and "opens" or "closes") end
        -- Without a fight there is nothing to warn of.
        self:change(self.warners, config.danger.joins, self.fighters.count > 0 and self.danger or 0)
    end
    self:setVolumes(dt)

    self.silentFor = self.fighters.count == 0 and self.silentFor + dt or 0
    if self.silentFor == 0 then self.x, self.y, self.z = ear.x, ear.y, ear.z end
    if self.silentFor > config.calm or not isWanted() then self:rest(0.5) end
end

---@private
---Starts the band, all together and unheard: the last one after a lull in the same place, else a new one, as soon as
---its piece is there.
---@param ear Position
---@return boolean there
function BattleMusic:gather(ear)
    local config = Config.audio.mix.battle
    local dx, dy, dz = ear.x - self.x, ear.y - self.y, ear.z - self.z
    local away = math.sqrt(dx * dx + dy * dy + dz * dz) / ScaleConfig:toGameUnits(1, "starSystem")
    if not self.piece or away > config.away then self:prepare(true) end
    if not self.piece:isReady() then return false end
    self.family, self.barLength, self.isUsed = self.piece:getFamily(), self.piece:getBar(), true
    self.playing, self.levels, self.given, self.loudness = {}, {}, {}, nil
    for _, part in ipairs { self.fighters, self.warners } do
        for _, name in ipairs(part.names) do
            self.playing[name] = GameState.audio.manager:playIn(MixGroup.Music, self.piece:getSound(name), 0, 0)
            self.levels[name], self.given[name] = 0, 0
        end
    end
    self.bar, self.count, self.silentFor = -1, 0, 0
    return true
end

---@private
---At the start of a bar: one joins, one leaves, or all go on; after the fight the piece comes to its end.
---@param part { names: string[], count: integer, bars: integer[] }
---@param joins number[] The value at which each joins
---@param value number
function BattleMusic:change(part, joins, value)
    local config, count, bars = Config.audio.mix.battle, part.count, part.bars
    if count < #part.names and value >= joins[count + 1] then
        -- With more waiting behind it, it joins at once.
        local more = count + 2 <= #part.names and value >= joins[count + 2]
        if count > 0 and self.count - bars[count] < (more and 1 or config.apart) then return end
        part.count = count + 1
        bars[count + 1] = self.count
    elseif count > 0 and value < joins[count] * config.leaves then
        if value < joins[1] * config.leaves then
            -- It is all over: the first closes the piece.
            part.count = count > 1 and 1 or 0
        elseif self.count - bars[count] >= config.stay then
            part.count = count - 1
            -- The one before it stays on for a while too.
            if count > 1 then bars[count - 1] = math.max(bars[count - 1], self.count - config.stay + config.apart) end
        end
    end
end

---@private
---@param why "opens"|"closes"
function BattleMusic:strike(why)
    local config = Config.audio.mix.battle
    local volume = MusicPlayer:fullVolume() * 10 ^ (config.strike[why] / 20)
    GameState.audio.manager:playIn(MixGroup.Music, self.piece:getSound("Strike"), volume, 0)
end

---@private
---@param dt number
function BattleMusic:setVolumes(dt)
    local config, plays, power = Config.audio.mix.battle, {}, 0
    for _, part in ipairs { self.fighters, self.warners } do
        for i = 1, part.count do
            local name = part.names[i]
            plays[name], power = true, power + 10 ^ (config.parts[name].loudness / 10)
        end
    end
    -- The last to go keep their loudness while they fade.
    if power > 0 then
        local together = 10 * math.log(power) / math.log(10)
        self.loudness = self.loudness or together
        self.loudness = self.loudness + (together - self.loudness) * (1 - math.exp(-dt / config.levels))
    end
    local hot = Math.Clamp01(self.heat / config.heat.joins[#config.heat.joins])
    local loudness = Config.audio.mix.music.loudness + config.swell * hot
    local full = MusicPlayer:fullVolume()
    local volume = full * 10 ^ ((loudness - (self.loudness or loudness)) / 20)
    for name, level in pairs(self.levels) do
        local instrument = config.parts[name]
        level = plays[name] and math.min(1, level + dt / instrument.comes) or math.max(0, level - dt / instrument.goes)
        self.levels[name] = level
        local given = volume * level * level
        if math.abs(given - self.given[name]) > 0.002 * full or (given == 0) ~= (self.given[name] == 0) then
            self.given[name] = given
            self.playing[name]:setVolume(given, 40)
        end
    end
    MusicPlayer:stepBack(1 - self:presence(), 40)
end

---@private
---Nobody plays, and the soundtrack is back. The band is remembered for a while.
---@param seconds number How long it takes
function BattleMusic:rest(seconds)
    if not self.playing then return end
    for _, instance in pairs(self.playing) do instance:stop(seconds * 1000) end
    self.playing, self.levels = nil, {}
    self.fighters.count, self.warners.count = 0, 0
    MusicPlayer:stepBack(1, seconds * 1000)
end

---The place of the battle is gone: the next one has a piece and a band of its own.
---@param seconds number How long it takes to fall silent
function BattleMusic:stop(seconds)
    self.heat, self.danger = 0, 0
    self:rest(seconds)
    if self.isUsed then self:forget() end
end

return BattleMusic

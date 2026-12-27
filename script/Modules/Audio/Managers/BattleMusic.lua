local MusicPlayer = require("Shared.Audio.MusicPlayer")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")

---The music of a battle, played by a band that is drawn anew for each: a few of all instruments there are, others than
---the last time where there is a choice. The band stays the same until the battle is over, also through a lull.
---
---Who of the band plays is decided by the heat of the fighting around the ear, and by how badly it goes for the
---player: the hotter, the more join, always in the band's own order, and the last to join is the first to leave.
---Nobody comes and goes all the time: they change at the start of a bar and one by one, an instrument stays for some
---bars, and leaves only once it has cooled down well below where it joined. In between only the loudness of all
---follows the fight. The soundtrack steps back for the band, and goes on where it was once the band is silent.
---
---Every instrument is a file of the same length. They are started together and go round and round, so who joins is in
---time. Which there are and when they join: `Config.audio.mix.battle`.
---@class BattleMusic
---@overload fun(self: BattleMusic): BattleMusic class internal
---@overload fun(): BattleMusic class external
local BattleMusic = Class("BattleMusic", function(self)
    self.heat, self.danger = 0, 0
    -- The band: who plays for the heat and who for the danger, in the order they join; `bars` says when each did.
    ---@type { names: string[], count: integer, bars: integer[] }|nil
    self.fighters, self.warners = nil, nil
    ---@type table<string, boolean> Who was in the band before
    self.before = {}
    ---@type table<string, SoundInstance>|nil By the instrument, while they are started
    self.playing = nil
    ---@type table<string, number> How far each instrument is in, from 0 to 1, and the volume it was given last
    self.levels, self.given = {}, {}
    self.bar, self.count = -1, 0
    -- How long nobody has played.
    self.silentFor = 0
    -- Where the ear was when somebody last played.
    self.x, self.y, self.z = 0, 0, 0
    ---@type table<string, Sound|false> Each instrument that was asked for; false where there is no file
    self.sounds = {}
    self.rng = RNG.FromTime()
end)

-- An instrument is let in this much before the bar, so that its first beat is whole.
local EARLY = 0.08

---@private
---@param name string
---@return Sound|false
function BattleMusic:soundOf(name)
    if self.sounds[name] == nil then
        local path = Config.audio.mix.battle.path:format(name)
        self.sounds[name] = io.exists(path) and Sound.Load(path, true) or false
        if not self.sounds[name] then Log.Warn("BattleMusic: no instrument at %s", path) end
    end
    return self.sounds[name]
end

---@private
---A whole number from `low` to `high`, all as likely (`RNG:getInt` favours those in between).
---@return integer
function BattleMusic:roll(low, high)
    return math.min(high, low + math.floor(self.rng:getUniform() * (high - low + 1)))
end

---@private
---Draws the band's players for the heat or the danger.
---@param rows { from: string[], least: integer, most: integer }[]
---@return { names: string[], count: integer, bars: integer[] }
function BattleMusic:draw(rows)
    local names = {}
    for _, row in ipairs(rows) do
        local fresh, known = {}, {}
        for _, name in ipairs(row.from) do
            if self:soundOf(name) then
                local pile = self.before[name] and known or fresh
                pile[#pile + 1] = name
            end
        end
        for _ = 1, self:roll(row.least, row.most) do
            local pile = #fresh > 0 and fresh or known
            if #pile > 0 then names[#names + 1] = table.remove(pile, self:roll(1, #pile)) end
        end
    end
    return { names = names, count = 0, bars = {} }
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
        if self.heat < config.heat.joins[1] or not GameState.audio.soundEnabled or not self:gather(ear) then return end
    end

    local bar = math.floor((self:position() + EARLY) / config.bar)
    if bar ~= self.bar then
        self.bar, self.count = bar, self.count + 1
        self:change(self.fighters, config.heat.joins, self.heat)
        -- Without a fight there is nothing to warn of.
        self:change(self.warners, config.danger.joins, self.fighters.count > 0 and self.danger or 0)
    end
    self:setVolumes(dt)

    self.silentFor = self.fighters.count == 0 and self.silentFor + dt or 0
    if self.silentFor == 0 then self.x, self.y, self.z = ear.x, ear.y, ear.z end
    if self.silentFor > config.calm or not GameState.audio.soundEnabled then self:rest(0.5) end
end

---@private
---Starts the band, all together and unheard: the last one after a lull in the same place, else a new one.
---@param ear Position
---@return boolean there
function BattleMusic:gather(ear)
    local config = Config.audio.mix.battle
    local dx, dy, dz = ear.x - self.x, ear.y - self.y, ear.z - self.z
    local away = math.sqrt(dx * dx + dy * dy + dz * dz) / ScaleConfig:toGameUnits(1, "starSystem")
    if not self.fighters or self.silentFor > config.lull or away > config.away then
        local fighters, warners = self:draw(config.heat.who), self:draw(config.danger.who)
        self.fighters, self.warners, self.before = fighters, warners, {}
        for _, part in ipairs { fighters, warners } do
            for _, name in ipairs(part.names) do self.before[name] = true end
        end
    end
    if #self.fighters.names == 0 then return false end
    self.playing, self.levels, self.given = {}, {}, {}
    for name in pairs(self.before) do
        self.playing[name] = GameState.audio.manager:playIn(MixGroup.Music, self:soundOf(name), 0, 0)
        self.levels[name], self.given[name] = 0, 0
    end
    self.bar, self.count, self.silentFor = -1, 0, 0
    return true
end

---@private
---At the start of a bar: one joins, one leaves, or all go on.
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
        -- Once it is all over they needn't stay.
        local over = value < joins[1] * config.leaves
        if not over and self.count - bars[count] < config.stay then return end
        part.count = count - 1
        -- The one before it stays on for a while too.
        if count > 1 then bars[count - 1] = math.max(bars[count - 1], self.count - config.stay + config.apart) end
    end
end

---@private
---@param dt number
function BattleMusic:setVolumes(dt)
    local config, plays = Config.audio.mix.battle, {}
    for _, part in ipairs { self.fighters, self.warners } do
        for i = 1, part.count do plays[part.names[i]] = true end
    end
    local hot = Math.Clamp01(self.heat / config.heat.joins[#config.heat.joins])
    local volume = MusicPlayer:fullVolume() * 10 ^ ((config.gain - config.swell * (1 - hot)) / 20)
    for name, level in pairs(self.levels) do
        local instrument = config.instruments[name]
        level = plays[name] and math.min(1, level + dt / instrument.comes) or math.max(0, level - dt / instrument.goes)
        self.levels[name] = level
        local given = volume * level * level
        if math.abs(given - self.given[name]) > 0.002 or (given == 0) ~= (self.given[name] == 0) then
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

---The place of the battle is gone: the next one has a band of its own.
---@param seconds number How long it takes to fall silent
function BattleMusic:stop(seconds)
    self.heat, self.danger = 0, 0
    self:rest(seconds)
    self.fighters, self.warners = nil, nil
end

return BattleMusic

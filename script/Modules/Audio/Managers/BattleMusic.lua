local MusicPlayer = require("Shared.Audio.MusicPlayer")

---The music of a battle. It follows how fierce the fighting around the ear is, and how it goes: from far off its
---first layer comes up, more join as more ships fire or the player is hit, and a dark one as the player's hull gives
---way or the foes are many more. The soundtrack steps back for it and goes on where it
---was once the fighting is over. How many ships it takes and how fast it comes and goes: `Config.audio.mix.battle`.
---
---The layers are files of one length, played together and round and round, so only their volumes change.
---@class BattleMusic
---@overload fun(self: BattleMusic): BattleMusic class internal
---@overload fun(): BattleMusic class external
local BattleMusic = Class("BattleMusic", function(self)
    self.strength, self.danger = 0, 0
    ---@type SoundInstance[]|nil While it plays
    self.playing = nil
    ---@type number[] How loud each layer is set to, from 0 to 1
    self.shares = {}
    self.calmFor, self.setIn = 0, 0
    ---@type Sound[]|nil Each layer, once it has been asked for; empty where one is missing
    self.sounds = nil
end)

-- Volumes are set anew this often, each time as a slide to the next.
local EVERY = 0.2

---@private
---@return Sound[]
function BattleMusic:load()
    if self.sounds then return self.sounds end
    self.sounds = {}
    local config = Config.audio.mix.battle
    for i, layer in ipairs(config.layers) do
        local path = config.path .. layer.file
        local sound = io.exists(path) and Sound.Load(path, true) or nil
        if not sound then
            Log.Warn("BattleMusic: no layer at %s", path)
            self.sounds = {}
            break
        end
        self.sounds[i] = sound
    end
    return self.sounds
end

---How much of a layer is heard at a strength.
---@param layer { from: number, full: number }
---@param strength number
---@return number share From 0 to 1
function BattleMusic.shareOf(layer, strength)
    local x = Math.Clamp01((strength - layer.from) / (layer.full - layer.from))
    return x * x * (3 - 2 * x)
end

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
function BattleMusic:follow(value, target, dt)
    local config = Config.audio.mix.battle
    return value + (target - value) * (1 - math.exp(-dt / (target > value and config.rise or config.fall)))
end

---Whether it is what is heard as music.
---@return boolean
function BattleMusic:leads() return self.playing ~= nil and (self.shares[1] or 0) > 0.5 end

---@param dt number
---@param fierce number How many ships fight around the ear (`FightSound:fierceness`)
---@param foes number How many of them are against the player
---@param hull number What is left of the player's hull, from 0 to 1
function BattleMusic:update(dt, fierce, foes, hull)
    local config = Config.audio.mix.battle
    self.strength = self:follow(self.strength, fierce, dt)
    self.danger = self:follow(self.danger, BattleMusic.dangerOf(fierce, foes, hull), dt)
    if not self.playing then
        if self.strength <= config.layers[1].from or not GameState.audio.soundEnabled then return end
        if #self:load() == 0 then return end
        self.playing = {}
        for i, sound in ipairs(self.sounds) do
            self.playing[i] = GameState.audio.manager:playIn(MixGroup.Music, sound, 0, 0)
            self.shares[i] = 0
        end
        self.calmFor, self.setIn = 0, 0
    end
    self.setIn = self.setIn - dt
    if self.setIn > 0 then return end
    self.setIn = EVERY
    self:setVolumes(EVERY)

    self.calmFor = self.shares[1] < 0.01 and self.calmFor + EVERY or 0
    if self.calmFor > config.calm or not GameState.audio.soundEnabled then self:stop(0.5) end
end

---@private
---@param seconds number How long the change takes
function BattleMusic:setVolumes(seconds)
    local config = Config.audio.mix.battle
    local volume = MusicPlayer:fullVolume() * 10 ^ (config.gain / 20)
    for i, layer in ipairs(config.layers) do
        self.shares[i] = layer.danger and self.shares[1] * BattleMusic.shareOf(layer, self.danger)
            or BattleMusic.shareOf(layer, self.strength)
        self.playing[i]:setVolume(volume * self.shares[i], seconds * 1000)
    end
    MusicPlayer:stepBack(1 - self.shares[1], seconds * 1000)
end

---It falls silent, and the soundtrack is back.
---@param seconds number
function BattleMusic:stop(seconds)
    self.strength, self.danger = 0, 0
    if not self.playing then return end
    for _, instance in ipairs(self.playing) do instance:stop(seconds * 1000) end
    self.playing = nil
    MusicPlayer:stepBack(1, seconds * 1000)
end

return BattleMusic

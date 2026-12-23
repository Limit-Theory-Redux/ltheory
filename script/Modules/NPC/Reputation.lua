local Factions = require("Modules.NPC.Factions")

--- The player's standing with each faction (the port of Legacy's
--- Dispositions, Elements/NPC/Dispositions.lua): -1 is maximal hostility, 0
--- neutral, +1 maximal friendliness, on the same scale and thresholds as
--- Legacy (Config.game.dispoHostileThreshold / dispoFriendlyThreshold).
---
--- It decides who fights the player: a faction whose standing is below the
--- hostile threshold attacks the player's ship, and the player's turrets
--- engage it (Factions.isHostile asks here for anything involving the
--- player). Standing moves with what the player does: destroying a ship of
--- a faction lowers the standing with that faction and raises it with the
--- factions that are its enemies. Docking needs a standing that isn't
--- hostile.
---
--- Standings are kept per faction: each realm and clan has its own. One
--- with no standing yet starts at its kind's (Config.game.reputation.initial).
---
--- One standing table per game: `reset` on a new game.
---@class (exact) Reputation
---@field standing table<string, number>
---@field listeners (fun(faction: string, old: number, new: number))[]
---@field calm table<string, number>
---@field cause string|nil
---@field factions fun(): string[]
---
--- Grudges cool: a standing below its kind's starting one drifts back
--- toward it (Config.game.reputation.drift), once the player has left that
--- faction alone for a while. Paying reparations lifts a hostile standing
--- just clear of the line at once.
local Reputation = {
    ---@type table<string, number>
    standing = {},
    ---@type (fun(faction: string, old: number, new: number))[]
    listeners = {},
    ---@type table<string, number> faction -> seconds before its standing drifts again
    calm = {},
    --- Why the standing changing now changes ("drift", "reparations"), for listeners
    ---@type string|nil
    cause = nil,
}

--- The player's faction's research (an Envoy Corps eases grudges),
--- required late.
---@return SovereignResearch
local function research() return require("Modules.NPC.SovereignResearch") end

--- Standings back to Config.game.reputation.initial.
function Reputation:reset()
    self.standing = {}
    self.calm = {}
    for faction, value in pairs(Config.game.reputation.initial) do
        self.standing[faction] = value
    end
end

---@param faction string
---@return number standing -1..1
function Reputation:get(faction)
    -- The player's own faction's ships are theirs
    if faction == "player_polity" then return Config.game.dispoMax end
    return self.standing[faction] or self.standing[Factions.kind(faction)] or Config.game.dispoNeutral
end

---@param faction string
---@return boolean
function Reputation:isHostile(faction)
    return self:get(faction) < Config.game.dispoHostileThreshold
end

---@param faction string
---@return boolean
function Reputation:isFriendly(faction)
    return self:get(faction) >= Config.game.dispoFriendlyThreshold
end

--- "hostile", "neutral" or "friendly" (Config.game.dispoName).
---@param faction string
---@return string
function Reputation:describe(faction)
    local names = Config.game.dispoName
    if self:isHostile(faction) then return names[1] end
    if self:isFriendly(faction) then return names[3] end
    return names[2]
end

--- Called with (faction, old, new) whenever a standing changes.
---@param fn fun(faction: string, old: number, new: number)
function Reputation:onChange(fn)
    table.insert(self.listeners, fn)
end

--- Change a standing by `amount`, clamped to Config.game.dispoMin..dispoMax.
---@param faction string
---@param amount number
function Reputation:modify(faction, amount)
    if faction == Factions.Player then return end
    local old = self:get(faction)
    local new = math.min(math.max(old + amount, Config.game.dispoMin), Config.game.dispoMax)
    if new == old then return end
    self:set(faction, new)
end

--- Set a standing outright, telling the listeners. Lowering it holds off
--- its drift back (Config.game.reputation.drift.calm).
---@param faction string
---@param value number
function Reputation:set(faction, value)
    if faction == Factions.Player then return end
    local old = self:get(faction)
    local new = math.min(math.max(value, Config.game.dispoMin), Config.game.dispoMax)
    if new == old then return end
    if new < old then
        -- (sooner with an Envoy Corps)
        self.calm[faction] = Config.game.reputation.drift.calm * research():scale("calm")
    end
    self.standing[faction] = new
    for _, fn in ipairs(self.listeners) do fn(faction, old, new) end
end

--- Where a faction's standing drifts back to: its kind's starting one, or
--- neutral.
---@param faction string
---@return number
function Reputation:baseline(faction)
    local initial = Config.game.reputation.initial
    return initial[faction] or initial[Factions.kind(faction)] or Config.game.dispoNeutral
end

--- Every faction the player has a standing with: the realms and clans,
--- the guild and the Vesperate.
---@return string[]
function Reputation.factions()
    ---@type string[]
    local out = {}
    for _, polity in ipairs(Factions.polities().list) do
        if not polity.isPlayer then out[#out + 1] = polity.id end
    end
    out[#out + 1] = Factions.Trader
    out[#out + 1] = Factions.Vesperate
    return out
end

--- Whether a faction's grudge is cooling now (below its baseline, left
--- alone long enough, and not held by `held`).
---@param faction string
---@param held (fun(faction: string): boolean)|nil
---@return boolean
function Reputation:cooling(faction, held)
    if self:get(faction) >= self:baseline(faction) then return false end
    if (self.calm[faction] or 0) > 0 then return false end
    return not (held and held(faction))
end

--- Grudges cool. `held(faction)` is true for a faction whose standing must
--- not drift (one the player is at war with).
---@param dt number
---@param held (fun(faction: string): boolean)|nil
function Reputation:update(dt, held)
    local cfg = Config.game.reputation.drift
    for faction, left in pairs(self.calm) do
        left = left - dt
        self.calm[faction] = left > 0 and left or nil
    end
    for _, faction in ipairs(Reputation.factions()) do
        if self:cooling(faction, held) then
            local old = self:get(faction)
            local new = math.min(old + cfg.perMinute * research():scale("drift") * dt / 60, self:baseline(faction))
            local line = Config.game.dispoHostileThreshold
            if old < line and new >= line then
                -- Only the crossing is news: it changes who shoots
                self.cause = "drift"
                self:set(faction, new)
                self.cause = nil
            else
                self.standing[faction] = new
            end
        end
    end
end

--- What reparations to a hostile faction cost: enough to lift it just
--- clear of the hostile line. nil if it isn't hostile.
---@param faction string
---@return number|nil credits, number|nil target standing
function Reputation:reparations(faction)
    if not self:isHostile(faction) then return nil, nil end
    local cfg = Config.game.reputation.reparations
    local target = Config.game.dispoHostileThreshold + cfg.margin
    local perPoint = cfg.perPoint * research():scale("reparations")
    return math.ceil((target - self:get(faction)) * perPoint / 100) * 100, target
end

--- Pay reparations (the credits are the caller's to take).
---@param faction string
function Reputation:payReparations(faction)
    local _, target = self:reparations(faction)
    if not target then return end
    self.cause = "reparations"
    self:set(faction, target)
    self.cause = nil
end

--- Apply a timed truce standing adjustment: lifts hostile standing just clear
--- of the hostile line so live space combat pauses during the ceasefire.
---@param faction string
function Reputation:applyTruce(faction)
    if not self:isHostile(faction) then return end
    local cfg = Config.game.reputation.reparations
    local target = Config.game.dispoHostileThreshold + cfg.margin
    self.cause = "truce"
    self:set(faction, target)
    self.cause = nil
end

--- Apply a non-aggression / trade pact standing adjustment.
---@param faction string
function Reputation:applyPact(faction)
    local target = math.max(self:get(faction), Config.game.dispoNeutral + 0.15)
    self.cause = "pact"
    self:set(faction, target)
    self.cause = nil
end

--- Apply a war declaration standing adjustment: drops standing below the hostile line.
---@param faction string
function Reputation:applyWar(faction)
    local target = math.min(self:get(faction), Config.game.dispoHostileThreshold - 0.10)
    self.cause = "war"
    self:set(faction, target)
    self.cause = nil
end

--- The player destroyed a ship of `faction`: that faction likes the player
--- less; its enemies in this system (the realm and the clan here, the
--- guild) like the player more.
---@param faction string
function Reputation:playerDestroyed(faction)
    local cfg = Config.game.reputation
    self:modify(faction, -cfg.killPenalty)
    local seen = { [faction] = true, [Factions.Player] = true }
    for _, kind in ipairs({ Factions.Security, Factions.Pirate, Factions.Trader }) do
        local other = Factions.here(kind)
        if not seen[other] and Factions.isHostile(other, faction) then
            seen[other] = true
            self:modify(other, cfg.enemyKillBonus)
        end
    end
end

--- The player damaged a ship of `faction` (per hit).
---@param faction string
function Reputation:playerDamaged(faction)
    self:modify(faction, -Config.game.reputation.damagePenalty)
end

Reputation:reset()
return Reputation

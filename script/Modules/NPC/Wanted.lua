local Factions = require("Modules.NPC.Factions")
--- The law (Config.game.wanted): how wanted the player is in each system.
---
--- A crime against a lawful ship (security, traders) heats up the system it
--- happened in. Heat makes stars (0..5) and cools by itself, faster when the
--- player is elsewhere, so a player who lies low or leaves is forgiven in
--- time; a fine clears it at once. With a star in the system being played,
--- security is hostile to the player whatever the standing (Factions asks
--- `hostileToPlayer`); more stars close the lawful stations and bring
--- hunters (Meridian:updateWanted).
---
--- Each crime also earns a little standing with the pirates: the way into
--- the hideouts.
---@class (exact) Wanted
---@field quiet? boolean
---@field heat table<integer, number>
---@field systemId integer|nil
---@field listeners (fun(systemId: integer, oldStars: integer, newStars: integer))[]
---@field starsFor fun(heat: number): integer
---@field isLawful fun(faction: string): boolean
local Wanted = {
    ---@type table<integer, number>
    heat = {},         -- system id -> heat
    ---@type integer|nil
    systemId = nil,    -- the system being played (set by the game)
    ---@type (fun(systemId: integer, oldStars: integer, newStars: integer))[]
    listeners = {},
}

local function cfg() return Config.game.wanted end

function Wanted:reset()
    self.heat = {}
end

--- Called with (systemId, oldStars, newStars) when a system's stars change.
---@param fn fun(systemId: integer, oldStars: integer, newStars: integer)
function Wanted:onChange(fn)
    table.insert(self.listeners, fn)
end

---@param systemId integer|nil default: the system being played
---@return number
function Wanted:heatIn(systemId)
    return self.heat[systemId or self.systemId or -1] or 0
end

--- Stars for an amount of heat.
---@param heat number
---@return integer 0..5
function Wanted.starsFor(heat)
    local n = 0
    for i, at in ipairs(cfg().stars) do
        if heat >= at then n = i end
    end
    return n
end

---@param systemId integer|nil default: the system being played
---@return integer
function Wanted:stars(systemId)
    return Wanted.starsFor(self:heatIn(systemId))
end

--- What clears the heat in a system now (0 when there is none).
---@param systemId integer|nil
---@return integer credits
function Wanted:fine(systemId)
    local heat = self:heatIn(systemId)
    if heat <= 0 then return 0 end
    return math.floor(heat * cfg().finePerHeat / 50 + 0.5) * 50
end

---@param self Wanted
---@param systemId integer
---@param before integer
local function changed(self, systemId, before)
    local after = self:stars(systemId)
    if after ~= before then
        for _, fn in ipairs(self.listeners) do fn(systemId, before, after) end
    end
end

--- Set a system's heat (clamped), telling the listeners if the stars moved.
---@param systemId integer|nil
---@param heat number
function Wanted:setHeat(systemId, heat)
    if not systemId then return end
    local before = self:stars(systemId)
    heat = math.max(0, math.min(cfg().maxHeat, heat))
    self.heat[systemId] = heat > 0 and heat or nil
    changed(self, systemId, before)
end

--- A crime in the system being played (or `systemId`).
---@param kind string a key of Config.game.wanted.crimes
---@param scale number|nil times the crime's heat
---@param systemId integer|nil
---@return number heat added
function Wanted:crime(kind, scale, systemId)
    systemId = systemId or self.systemId
    local amount = (cfg().crimes[kind] or 0) * (scale or 1)
    if amount <= 0 or not systemId then return 0 end
    self:setHeat(systemId, self:heatIn(systemId) + amount)
    require("Modules.NPC.Infamy"):crime(amount)
    local Reputation = require("Modules.NPC.Reputation")
    -- Quietly: a line a hit would drown the HUD
    self.quiet = true
    Reputation:modify(Factions.here(Factions.Pirate), amount * cfg().pirateStanding)
    self.quiet = false
    return amount
end

--- Whether a faction counts as lawful (crimes against it heat things up).
---@param faction string
---@return boolean
function Wanted.isLawful(faction)
    return cfg().lawful[Factions.kind(faction)] == true
end

--- Whether `faction` attacks the player for being wanted here: security,
--- with a star in the system being played.
---@param faction string
---@return boolean
function Wanted:hostileToPlayer(faction)
    return Factions.isLawful(faction) and self:stars() >= 1
end

--- Pay the fine in a system: the heat is gone.
---@param systemId? integer
function Wanted:clear(systemId)
    self:setHeat(systemId or self.systemId, 0)
end

--- Each step: heat cools everywhere.
---@param dt number
function Wanted:update(dt)
    local c = cfg()
    for systemId, heat in pairs(self.heat) do
        local rate = systemId == self.systemId and c.decay or c.awayDecay
        self:setHeat(systemId, heat - rate * dt)
    end
end

------------------------------------------------------------------------------
-- Saving

---@return { heat: { system: integer, heat: number }[] }
function Wanted:snapshot()
    ---@type { system: integer, heat: number }[]
    local out = {}
    for systemId, heat in pairs(self.heat) do out[#out + 1] = { system = systemId, heat = heat } end
    return { heat = out }
end

---@param state { heat: { system: integer, heat: number }[] }
function Wanted:restore(state)
    self:reset()
    for _, h in ipairs(state.heat) do self.heat[h.system] = h.heat end
end

return Wanted

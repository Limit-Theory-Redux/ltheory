local Ladder = require("Modules.NPC.Ladder")

--- The player's name among the realms as a bounty hunter
--- (Config.game.renown, a Ladder, the mirror of Infamy): earned by bounty
--- vouchers cashed (`perTier` a target's tier), by the bounties on hostile
--- pirates shot down (`perKill`) and by the realms' contracts (`job`).
--- Each rank pays `payoutPerRank` more on bounties. From `revengeFrom`
--- the clans hunt the player (Meridian:updateRevenge), with a price on
--- their head; from `deputyFrom` a realm vouches for them (the lawful
--- charter costs `deputyDiscount` less). Under the Black Flag it stands
--- still: no realm pays a pirate's vouchers.
---@class (exact) CombatStreakConfig
---@field step number
---@field maxBonus number
---@field timeout number
---@field hostilityStep number
---@field maxHostilityBonus number
---@field maxTotalMult number

---@type CombatStreakConfig
local DEFAULT_STREAK_CFG = {
    step              = 0.08,
    maxBonus          = 0.72,
    timeout           = 360,
    hostilityStep     = 0.08,
    maxHostilityBonus = 0.32,
    maxTotalMult      = 2.85,
}

---@class (exact) Renown: Ladder
---@field streakCount integer transient consecutive hostile kills (not saved)
---@field streakLastKill number|nil transient simTime of last hostile kill (not saved)
local Renown = setmetatable({
    points = 0,
    key = "renown",
    streakCount = 0,
    streakLastKill = nil,
    config = function() return Config.game.renown end,
}, Ladder)

function Renown:reset()
    Ladder.reset(self)
    self:resetStreak()
end

---@return CombatStreakConfig
function Renown:streakCfg()
    local cfg = Config and Config.game and Config.game.economy and Config.game.economy.combatStreak
    return cfg or DEFAULT_STREAK_CFG
end

--- Clear transient combat kill-streak state (dock, ship loss, or timeout).
function Renown:resetStreak()
    self.streakCount = 0
    self.streakLastKill = nil
end

--- Current active consecutive kill count at `now`, resetting if timed out.
---@param now number|nil
---@return integer
function Renown:activeStreak(now)
    local count = self.streakCount or 0
    if count <= 0 then return 0 end
    local last = self.streakLastKill
    local timeout = self:streakCfg().timeout or DEFAULT_STREAK_CFG.timeout
    if now ~= nil and last ~= nil and (now - last) > timeout then
        self:resetStreak()
        return 0
    end
    return count
end

--- Bounded kill-streak multiplier (1.0 on first kill, +step per subsequent kill up to 1 + maxBonus).
---@param now number|nil
---@return number
function Renown:streakMult(now)
    local count = self:activeStreak(now)
    if count <= 1 then return 1.0 end
    local cfg = self:streakCfg()
    local step = cfg.step or DEFAULT_STREAK_CFG.step
    local maxBonus = cfg.maxBonus or DEFAULT_STREAK_CFG.maxBonus
    return 1.0 + math.min(maxBonus, (count - 1) * step)
end

--- Bounded system hostility multiplier for hostile combat bounties.
---@param hostility integer|nil
---@return number
function Renown:hostilityMult(hostility)
    local h = math.max(1, math.floor(tonumber(hostility) or 1))
    local cfg = self:streakCfg()
    local step = cfg.hostilityStep or DEFAULT_STREAK_CFG.hostilityStep
    local maxBonus = cfg.maxHostilityBonus or DEFAULT_STREAK_CFG.maxHostilityBonus
    return 1.0 + math.min(maxBonus, math.max(0, h - 1) * step)
end

--- Record a consecutive hostile kill at `now` and return updated streak count and multiplier.
---@param now number|nil
---@return integer count, number mult
function Renown:recordStreakKill(now)
    local current = self:activeStreak(now)
    self.streakCount = current + 1
    if now ~= nil then self.streakLastKill = now end
    return self.streakCount, self:streakMult(now)
end

--- Combined bounded bounty multiplier stacking Renown (when not Black Flag),
--- kill streak, and system hostility, strictly capped at `maxTotalMult`.
---@param hostility integer|nil
---@param now number|nil
---@return number totalMult, number streakMult, number hostilityMult, number renownMult
function Renown:bountyMultiplier(hostility, now)
    local renownMult = self:open() and self:payout() or 1.0
    local sMult = self:streakMult(now)
    local hMult = self:hostilityMult(hostility)
    local maxTotal = self:streakCfg().maxTotalMult or DEFAULT_STREAK_CFG.maxTotalMult
    local total = math.min(maxTotal, renownMult * sMult * hMult)
    return total, sMult, hMult, renownMult
end

--- Whether the player can earn it now (not while flying the Black Flag).
---@return boolean
function Renown:open()
    return not require("Modules.NPC.PlayerFaction"):isPirate()
end

--- Earn renown, unless flying the Black Flag.
---@param amount number
function Renown:earn(amount)
    if self:open() then self:add(amount) end
end

--- Vouchers cashed, for targets of `tiers` tiers added up.
---@param tiers number
function Renown:vouchers(tiers)
    self:earn(tiers * self:cfg().perTier)
end

--- A hostile pirate's bounty earned.
function Renown:kill()
    self:earn(self:cfg().perKill)
end

--- A realm's contract done.
function Renown:job()
    self:earn(self:cfg().job)
end

--- What bounties pay, times.
---@return number
function Renown:payout()
    return 1 + (self:level() - 1) * self:cfg().payoutPerRank
end

---@param level integer
---@return string
function Renown:perkTextAt(level)
    local pct = math.floor((level - 1) * self:cfg().payoutPerRank * 100 + 0.5)
    local text = string.format("+%d%% bounty payouts", pct)
    if level >= Config.game.fame.huntedFrom then text = text .. " · clans hunt you" end
    if level >= self:cfg().deputyFrom then text = text .. " · cheaper realm charter" end
    return text
end

---@return string
function Renown:perkText()
    local text = self:perkTextAt(self:level())
    if not self:open() then text = text .. " · frozen under the Black Flag" end
    return text
end

--- Whether a realm vouches for the player (the charter discount).
---@return boolean
function Renown:deputised()
    return self:level() >= self:cfg().deputyFrom
end

return Renown

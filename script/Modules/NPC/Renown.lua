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
---@class Renown: Ladder
local Renown = setmetatable({ points = 0, key = "renown", config = function() return Config.game.renown end }, Ladder)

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

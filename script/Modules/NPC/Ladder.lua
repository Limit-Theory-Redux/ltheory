--- A name the player makes for themselves: points that never fade, climbing
--- six ranks at the same marks on every ladder (Config.game.fame.at), each
--- ladder with names of its own (`Config.game[key].names`) and a price the
--- other side puts on the player's head (`perPoint` credits a point). The
--- pirates' Infamy and the hunters' Renown are both one; their ranks do
--- alike at alike rungs (the other side hunts you from the third), what
--- else each rung gives is their own.
---@class (exact) LadderRank
---@field at number points it takes
---@field name string

---@alias LadderSave { points: number }

---@class (exact) LadderConfig
---@field names string[]
---@field perPoint? number
---@field bountyPerPoint? number
---@field maxBounty? number
---@field huntLevel? integer
---@field discount? number[]
---@field bonus? number[]
---@field perHeat? number
---@field per1kFenced? number
---@field perTier? number
---@field perKill? number
---@field job? number
---@field blackFlag? integer
---@field terrorFrom? integer
---@field payoutPerRank? number
---@field deputyFrom? integer
---@field deputyDiscount? number

---@class (exact) Ladder
---@field __index Ladder
---@field points number
---@field key string its name (its block of Config.game)
---@field config fun(): LadderConfig its block of Config.game
---@field onRank fun(rank: LadderRank)|nil told when a rank is reached
---@field careerRows fun(): ProfessionStatus[]
local Ladder = {}
Ladder.__index = Ladder

---@return LadderConfig
function Ladder:cfg()
    return self.config()
end

function Ladder:reset()
    self.points = 0
end

--- Rank `i` (1 = the lowest).
---@param i integer
---@return LadderRank
function Ladder:rankAt(i)
    local at = Config.game.fame.at
    i = math.max(1, math.min(#at, i))
    return { at = at[i], name = self:cfg().names[i] }
end

--- How many ranks there are.
---@return integer
function Ladder:rankCount()
    return #Config.game.fame.at
end

--- The index of the rank for an amount of points (1 = the lowest).
---@param points number|nil default: the player's
---@return integer
function Ladder:level(points)
    points = points or self.points
    local n = 1
    for i, at in ipairs(Config.game.fame.at) do
        if points >= at then n = i end
    end
    return n
end

--- The rank for an amount of points, and the next one (nil at the top).
---@param points number|nil default: the player's
---@return LadderRank, LadderRank|nil
function Ladder:rank(points)
    local n = self:level(points)
    return self:rankAt(n), n < self:rankCount() and self:rankAt(n + 1) or nil
end

--- Earn points.
---@param amount number
function Ladder:add(amount)
    if amount <= 0 then return end
    local before = self:level()
    self.points = self.points + amount
    if self:level() > before and self.onRank then self.onRank((self:rank())) end
end

--- The price the other side puts on the player's head, to the hundred.
---@return integer
function Ladder:price()
    return math.floor(self.points * self:cfg().perPoint / 100 + 0.5) * 100
end

--- What rank `level` gives (each ladder its own).
---@param _level integer
---@return string
function Ladder:perkTextAt(_level)
    return ""
end

--- What the ladder's current rank gives (each ladder its own).
---@return string
function Ladder:perkText()
    return self:perkTextAt(self:level())
end

--- The ladder as a Career row (the shape of ProfessionTracks:all's).
---@param name string
---@param color number[]
---@param description string
---@return ProfessionStatus
function Ladder:entry(name, color, description)
    local rank, nextRank = self:rank()
    local level = self:level()
    local rankDetails = {} ---@type ProfessionRankDetail[]
    for i = 1, self:rankCount() do
        local r = self:rankAt(i)
        rankDetails[#rankDetails + 1] = {
            rank = i,
            title = r.name,
            xp = math.floor(r.at or 0),
            perk = self:perkTextAt(i),
        }
    end
    local hunted = level >= Config.game.fame.huntedFrom
    return {
        id = self.key,
        name = name,
        color = color,
        description = description,
        rank = level,
        maxRank = self:rankCount(),
        title = rank.name,
        xp = math.floor(self.points),
        nextXp = nextRank and nextRank.at or nil,
        unit = "pts",
        perk = self:perkText(),
        ranks = rankDetails,
        bountyPrice = hunted and self:price() or nil,
    }
end

--- The player's two names, as Career rows: renown, then infamy.
---@return ProfessionStatus[]
function Ladder.careerRows()
    return {
        require("Modules.NPC.Renown"):entry("Renown", { 1.0, 0.82, 0.4 },
            "Earned by cashing bounty vouchers, shooting down hostile pirates and doing the realms' contracts."),
        require("Modules.NPC.Infamy"):entry("Infamy", { 1.0, 0.4, 0.33 },
            "Earned by crimes, fencing stolen goods, smuggling and the hideouts' jobs."),
    }
end

---@return LadderSave
function Ladder:snapshot()
    return { points = self.points }
end

---@param state LadderSave|nil
function Ladder:restore(state)
    self:reset()
    if state then self.points = tonumber(state.points) or 0 end
end

return Ladder

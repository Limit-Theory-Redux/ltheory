--- The player's name among the pirates (Config.game.infamy): earned by
--- crimes (every heat a crime raises, Wanted:crime), by fencing stolen
--- goods, by smuggling and by jobs done for the hideouts. It never fades:
--- it is a career. Its ranks open the Black Flag (PlayerFaction:found with
--- the pirate path) and, once flown, the pirate ways of taking a system
--- (Influence.terror, Influence.plunder).
---@class Infamy
local Infamy = {
    points = 0,
    ---@type fun(rank: {at: number, name: string})|nil told when a rank is reached
    onRank = nil,
}

---@return table
local function cfg()
    return Config.game.infamy
end

function Infamy:reset()
    self.points = 0
end

--- The rank for an amount of infamy, and the next one (nil at the top).
---@param points number|nil default: the player's
---@return {at: number, name: string}, {at: number, name: string}|nil
function Infamy:rank(points)
    points = points or self.points
    local ranks = cfg().ranks
    local current, nextRank = ranks[1], nil
    for i, r in ipairs(ranks) do
        if points >= r.at then
            current, nextRank = r, ranks[i + 1]
        end
    end
    return current, nextRank
end

--- The index of the player's rank (1 = the lowest).
---@return integer
function Infamy:level()
    local n = 1
    for i, r in ipairs(cfg().ranks) do
        if self.points >= r.at then n = i end
    end
    return n
end

--- Earn infamy.
---@param amount number
function Infamy:add(amount)
    if amount <= 0 then return end
    local before = self:level()
    self.points = self.points + amount
    if self:level() > before and self.onRank then self.onRank((self:rank())) end
end

--- A crime of `heat` heat (Wanted:crime).
---@param heat number
function Infamy:crime(heat)
    self:add(heat * cfg().perHeat)
end

--- Goods sold to a fence for `credits`.
---@param credits number
function Infamy:fenced(credits)
    self:add(credits / 1000 * cfg().per1kFenced)
end

--- A job done for the pirates (a smuggling run, a hideout's contract).
function Infamy:job()
    self:add(cfg().job)
end

---@return table
function Infamy:snapshot()
    return { points = self.points }
end

---@param state table|nil
function Infamy:restore(state)
    self:reset()
    if type(state) == "table" then self.points = tonumber(state.points) or 0 end
end

return Infamy

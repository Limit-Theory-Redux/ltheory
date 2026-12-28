-- Design: doc/script/history.md ("What a faction needs")

---What the galaxy's economy means to its factions, read off the market (`CivMarketProcess`): what each runs short
---of, which systems have it to spare, and how much two of them live off each other's trade. Leaders go by it when
---they weigh a war, a target, a peace or a place to settle.
---@class CivNeeds
local Needs = {}

-- A good at this many times its base price is as short as can be.
local DEAREST = 5
local LOG_DEAREST = math.log(DEAREST)

---How short a good at a price is, 0 (at its base price or cheaper) to 1.
---@param price number
---@param base number
---@return number
function Needs.lack(price, base)
    if price <= base then return 0 end
    return math.min(1, math.log(price / base) / LOG_DEAREST)
end

---Each faction's needs, by good (`faction.needs`): how much shorter its stations are of it than the galaxy's are,
---0..1, over the systems it has them in. What everyone lacks alike is nothing to take from another.
---@param model CivModel
---@param goods table[] `CivMarketProcess.Goods`
function Needs.survey(model, goods)
    local market, n = model.market, #goods
    local price, used = market.price, market.used
    local stations = {}
    for _, f in ipairs(model.factions) do
        if f.alive then
            local needs = f.needs or {}
            for g = 1, n do needs[g] = 0 end
            f.needs = needs
        else
            f.needs = nil
        end
    end
    for id, s in ipairs(model.systems) do
        local base = (id - 1) * n
        for _, h in ipairs(s.holdings) do
            local needs = h.stations > 0 and model.factions[h.faction].needs
            if needs then
                stations[h.faction] = (stations[h.faction] or 0) + h.stations
                for g = 1, n do
                    if used[base + g] > 0 and price[base + g] > goods[g].base then
                        needs[g] = needs[g] + h.stations * Needs.lack(price[base + g], goods[g].base)
                    end
                end
            end
        end
    end
    -- In faction order: sums in `pairs` order would round differently from run to run.
    local all, common = 0, {}
    for g = 1, n do common[g] = 0 end
    for id, f in ipairs(model.factions) do
        if stations[id] then
            all = all + stations[id]
            for g = 1, n do common[g] = common[g] + f.needs[g] end
        end
    end
    for g = 1, n do common[g] = all > 0 and common[g] / all or 0 end
    for id, count in pairs(stations) do
        local needs = model.factions[id].needs
        for g = 1, n do
            needs[g] = common[g] < 1 and math.max(0, needs[g] / count - common[g]) / (1 - common[g]) or 0
        end
    end
end

---What a system would do for a faction's needs, 0..1, and the good it would do it by: what the faction is short of
---and the system makes more of than it uses.
---@param model CivModel
---@param faction CivFaction
---@param systemId integer
---@return number worth, integer|nil good
function Needs.worth(model, faction, systemId)
    local needs, market = faction.needs, model.market
    if not needs or not market then return 0, nil end
    local n = #needs
    local base = (systemId - 1) * n
    local best, good = 0, nil
    for g = 1, n do
        if needs[g] > 0 then
            local made, used = market.made[base + g] or 0, market.used[base + g] or 0
            if made > used then
                local worth = needs[g] * (made - used) / made
                if worth > best then best, good = worth, g end
            end
        end
    end
    return best, good
end

---What an unsettled system promises a faction, 0..1: how rich it is in what the faction is short of.
---@param faction CivFaction
---@param system CivSystem
---@return number
function Needs.promise(faction, system)
    local needs, rich = faction.needs, system.resources
    if not needs or not rich then return 0 end
    local metals, volatiles = rich.Metals or 0, rich.Volatiles or 0
    -- Ore, metals, fuel and food, in the order of `CivMarketProcess.Goods`; goods and arms are made anywhere.
    return math.max(needs[1] * metals, needs[2] * metals, needs[3] * volatiles, needs[4] * (system.habitability or 0))
end

---What a faction covets of another's: the most any system of theirs next to its own would do for its needs.
---@param model CivModel
---@param faction CivFaction
---@param other CivFaction
---@param held { [1]: CivSystem, [2]: CivHolding }[]|nil The faction's holdings (`CivModel:holdingsByFaction`)
---@return number worth, integer|nil good
function Needs.covets(model, faction, other, held)
    held = held or model:holdingsByFaction()[faction.id] or {}
    local best, good = 0, nil
    local function look(s)
        if s.owner ~= other.id then return end
        local worth, g = Needs.worth(model, faction, s.id)
        if worth > best then best, good = worth, g end
    end
    for _, entry in ipairs(held) do
        if entry[2].stations > 0 then
            look(entry[1])
            for _, id in ipairs(entry[1].open or entry[1].links) do look(model.systems[id]) end
        end
    end
    return best, good
end

---How much two factions live off each other's trade, 0..1: what passes between their systems, over all that passes
---through the systems of the one that trades less.
---@param model CivModel
---@param a integer
---@param b integer
---@return number
function Needs.tie(model, a, b)
    local market = model:process("market")
    local between, through = market and market.between, market and market.through
    if not between then return 0 end
    local value = between[model.pairKey(a, b)]
    if not value then return 0 end
    local least = math.min(through[a] or 0, through[b] or 0)
    return least > 0 and math.min(1, value / least) or 0
end

---How hard its shortages press a faction, 0..1: the worst of them.
---@param faction CivFaction
---@return number
function Needs.hunger(faction)
    local worst = 0
    for _, lack in ipairs(faction.needs or {}) do worst = math.max(worst, lack) end
    return worst
end

return Needs

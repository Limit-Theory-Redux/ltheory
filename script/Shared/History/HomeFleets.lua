local CivRates = require("Shared.History.CivRates")
local BattleGroups = require("Shared.Definitions.BattleGroupDefs")
local ShipKinds = require("Shared.Definitions.ShipKindDefs")

-- Design: doc/script/history.md ("Home fleets")

---What a realm of the history can keep of battle groups (`BattleGroupDefs`) at home, and what they are worth and
---cost: the arithmetic of `CivHomeFleetProcess`, plain data in and out.
---
---A home fleet's ships are counted by kind (`{ Battleship = 1, Frigate = 2 }`), its worth in solo hulls
---(`HullClasses`), its upkeep in credits a year.
---@class HomeFleets
local HomeFleets = {
    -- The share of a realm's income its groups may cost; it keeps those it has until they cost this much more.
    incomeShare = 0.25,
    keepFactor = 1.33,
    -- The share of its fleet a realm sets aside for new groups at most.
    fleetShare = 0.3,
    -- The years of upkeep its treasury holds, or it keeps fewer.
    fundYears = 0.25,
    -- What a fighter's worth of upkeep costs an hour, as in the live game (`SpawnerSystem.fighterUpkeepPerHour`).
    upkeepPerHour = 1500,
    -- Solo hulls an hour a system builds of a group's missing ships while the player is elsewhere.
    hullsPerHour = 6,
    -- The groups a large realm keeps; the one a middling realm keeps that can't pay for a large one, once its budget
    -- is `middleFrom` times what that costs; and the one it keeps with what is left, or with less.
    large = "Line",
    middle = "Cruiser",
    small = "Squadron",
    middleFrom = 1.3,
}

HomeFleets.hoursPerYear = 365.25 * 24

---@param kind string
---@return integer
local function weightOf(kind)
    return require("Shared.Economy.HullClasses"):weightOf(kind)
end

---The kinds of ship in battle groups, the largest first (a list, for a fixed order).
---@return string[]
function HomeFleets.kinds()
    if not HomeFleets.kindList then
        local seen, list = {}, {}
        for _, id in ipairs({ HomeFleets.large, HomeFleets.middle, HomeFleets.small }) do
            for _, ships in ipairs(BattleGroups[id].ships) do
                if not seen[ships.kind] then
                    seen[ships.kind] = true
                    list[#list + 1] = ships.kind
                end
            end
        end
        table.sort(list, function(a, b)
            local wa, wb = weightOf(a), weightOf(b)
            if wa ~= wb then return wa > wb end
            return a < b
        end)
        HomeFleets.kindList = list
    end
    return HomeFleets.kindList
end

---The ships of some groups together.
---@param groups string[] `BattleGroupDefs` keys
---@return table<string, integer> ships By kind
function HomeFleets.shipsOf(groups)
    local ships = {}
    for _, id in ipairs(groups) do
        for _, s in ipairs(BattleGroups[id].ships) do ships[s.kind] = (ships[s.kind] or 0) + s.count end
    end
    return ships
end

---What ships are worth together, in solo hulls.
---@param ships table<string, integer> By kind
---@return integer
function HomeFleets.worth(ships)
    local worth = 0
    for _, kind in ipairs(HomeFleets.kinds()) do worth = worth + (ships[kind] or 0) * weightOf(kind) end
    return worth
end

---What the home fleet of a holding is worth, 0 without one.
---@param holding CivHolding|nil
---@return integer
function HomeFleets.worthAt(holding)
    return holding and holding.home and HomeFleets.worth(holding.home.ships) or 0
end

---What ships cost a year.
---@param ships table<string, integer> By kind
---@return number credits
function HomeFleets.upkeep(ships)
    local fighters = 0
    for _, kind in ipairs(HomeFleets.kinds()) do
        fighters = fighters + (ships[kind] or 0) * (ShipKinds[kind].upkeep or 1)
    end
    return fighters * HomeFleets.upkeepPerHour * HomeFleets.hoursPerYear
end

local groupCache = {}

---The worth and upkeep of a whole group.
---@param id string
---@return integer worth, number upkeep
function HomeFleets.groupOf(id)
    local group = groupCache[id]
    if not group then
        local ships = HomeFleets.shipsOf({ id })
        group = { worth = HomeFleets.worth(ships), upkeep = HomeFleets.upkeep(ships) }
        groupCache[id] = group
    end
    return group.worth, group.upkeep
end

---What a realm takes in a year of peace: its stations' tax by its era and how well they are manned, less the
---levies it pays, and the levies it takes.
---@param model CivModel
---@param faction CivFaction
---@param held { [1]: CivSystem, [2]: CivHolding }[] Its holdings
---@return number credits
function HomeFleets.income(model, faction, held)
    local rates, tax = model.rates or CivRates, 0
    for _, entry in ipairs(held) do
        local system, holding = entry[1], entry[2]
        local crews = holding.stations * rates.popPerStation * system.habitability
        tax = tax + holding.stations * rates.stationTax * math.min(1, holding.pop / math.max(crews * 0.5, 1e-6))
    end
    return tax * rates.eraOutput ^ (faction.era - 1) * (1 - (faction.levyShare or 0)) + (faction.levyIn or 0)
end

---How many groups a realm keeps, large ones first, by its income, its treasury and its fleet, and the lesser one it
---keeps beside them or alone. One it has it keeps through a somewhat leaner time (`keepFactor`), and a lesser one it
---has stays the kind it is.
---@param income number Credits a year
---@param treasury number
---@param fleet number The realm's ships, in solo hulls
---@param has { large: integer, middle: integer, small: integer } The groups it keeps now
---@return integer large, string|nil lesser A `BattleGroupDefs` key
function HomeFleets.afford(income, treasury, fleet, has)
    local largeWorth, largeCost = HomeFleets.groupOf(HomeFleets.large)
    local fund = treasury / HomeFleets.fundYears
    local budget = math.min(fund, income * HomeFleets.incomeShare)
    local most = math.min(fund, income * HomeFleets.incomeShare * HomeFleets.keepFactor)
    local room = fleet * HomeFleets.fleetShare
    local large = math.min(math.floor(budget / largeCost), math.floor(room / largeWorth))
    -- (What it has may be twice that share of a fleet that shrank.)
    large = math.max(0, large, math.min(has.large, math.floor(most / largeCost), math.floor(2 * room / largeWorth)))
    ---Whether what the large ones leave of the budget and of the fleet is enough for a lesser group.
    local function fits(id, credits, ships, factor)
        local worth, cost = HomeFleets.groupOf(id)
        return credits - large * largeCost >= cost * (factor or 1) and ships - large * largeWorth >= worth
    end
    local middle, small = HomeFleets.middle, HomeFleets.small
    if has.middle > 0 and fits(middle, most, 2 * room) then return large, middle end
    if has.small > 0 and fits(small, most, 2 * room) then return large, small end
    if large == 0 and fits(middle, budget, room, HomeFleets.middleFrom) then return large, middle end
    return large, fits(small, budget, room) and small or nil
end

---A holding lost ships in battle: its home fleet its share of them (`CivHomeFleetProcess` takes them off it).
---@param holding CivHolding
---@param lost number Solo hulls
---@param fleet number The holding's ships before
function HomeFleets.suffer(holding, lost, fleet)
    local home = holding.home
    if home and fleet > 0 then home.work = home.work - lost * math.min(1, HomeFleets.worth(home.ships) / fleet) end
end

---The ships of a home fleet as its groups, each filled in turn, the largest kinds first. A group without a ship is
---left out.
---@param home CivHomeFleet
---@return { id: string, slot: integer, ships: { kind: string, count: integer }[] }[] `slot`: its place in `home.groups`
function HomeFleets.split(home)
    local left, groups = {}, {}
    for kind, count in pairs(home.ships) do left[kind] = count end
    for slot, id in ipairs(home.groups) do
        local ships = {}
        for _, s in ipairs(BattleGroups[id].ships) do
            local count = math.min(s.count, left[s.kind] or 0)
            if count > 0 then
                ships[#ships + 1] = { kind = s.kind, count = count }
                left[s.kind] = left[s.kind] - count
            end
        end
        if #ships > 0 then groups[#groups + 1] = { id = id, slot = slot, ships = ships } end
    end
    return groups
end

return HomeFleets

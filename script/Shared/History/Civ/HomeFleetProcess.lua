local HomeFleets = require("Shared.History.HomeFleets")
local Order = require("Shared.History.Civ.OrderProcess")

-- Design: doc/script/history.md ("Home fleets")

---The battle groups a realm keeps at one of its systems (`CivHolding.home`), part of its fleet.
---@class CivHomeFleet
---@field groups string[] The groups it is to be, `BattleGroupDefs` keys
---@field ships table<string, integer> The ships there are of them, by kind
---@field work number Solo hulls built toward the next missing ship; below 0, lost in battle and not yet taken off
---@field chest number|nil Credits its live faction holds for the next ship (`HomeFleetSystem`)
---@field awaited boolean|nil It was set up in the system the player is in: its ships are there once they have left

---The home fleets of the civilization model (`CivModel`): a realm that can pay for battle groups out of
---`HomeFleets.incomeShare` of its income keeps them at home, the first where its leader lives, the next where it has
---the most stations, one a system. They are part of its fleet: the deployment process leaves them where they are and
---spreads the rest. Their upkeep comes out of its treasury at every step, wherever the player is. A ship they
---have lost is built again out of the rest of the fleet, `HomeFleets.hullsPerHour`; in the system the player is in
---the live game says which there are, and builds them. In a battle of the model it loses its share of the ships lost
---(`CivConflictProcess`).
---
---It begins with the game (`begin`), on the history's present: the history before it knows no home fleets.
---
---Cost: a pass over the factions and their holdings a step.
---@class CivHomeFleetProcess
local CivHomeFleetProcess = Class("CivHomeFleetProcess", function(self)
    self.name = "homefleet"
end)

---@param model CivModel
---@return integer|nil The system the live game runs
local function liveSystem(model)
    local strategy = model:process("strategy")
    return strategy and strategy.live
end

---Sets up the home fleets of a model whose history has run, whole at once, and the fleets of the realms round
---them. No more than once a game.
---@param model CivModel
---@param live integer|nil A system the player is in already: its home fleets come once they have left
---@return boolean begun
function CivHomeFleetProcess:begin(model, live)
    if model.homeFleets then return false end
    model.homeFleets = true
    local byFaction = model:holdingsByFaction()
    for _, faction in ipairs(model:territory()) do
        self:assign(model, faction, byFaction[faction.id] or {}, live, true)
    end
    local deployment = model:process("deployment")
    if deployment then deployment:step(model, 0) end
    return true
end

---@param model CivModel
---@param years number
function CivHomeFleetProcess:step(model, years)
    if not model.homeFleets then return end
    local live, byFaction = liveSystem(model), model:holdingsByFaction()
    for _, faction in ipairs(model:territory()) do
        local held = byFaction[faction.id] or {}
        self:assign(model, faction, held, live, false)
        self:keep(faction, held, live, years)
    end
end

---Where a realm's groups lie: where they are now, those with the most first, then its leader's seat, then where it
---has the most stations.
---@param faction CivFaction
---@param held { [1]: CivSystem, [2]: CivHolding }[]
---@return { system: CivSystem, holding: CivHolding, worth: integer }[]
local function basesOf(faction, held)
    local bases = {}
    for _, entry in ipairs(held) do
        local system, holding = entry[1], entry[2]
        if system.owner == faction.id and holding.stations >= 1 then
            local groups = holding.home and holding.home.groups or {}
            bases[#bases + 1] = { system = system, holding = holding,
                worth = HomeFleets.worth(HomeFleets.shipsOf(groups)) }
        else
            -- A base lost: what is left of its ships is of the rest of the fleet.
            holding.home = nil
        end
    end
    table.sort(bases, function(a, b)
        if a.worth ~= b.worth then return a.worth > b.worth end
        local seatA, seatB = a.system.id == faction.seat, b.system.id == faction.seat
        if seatA ~= seatB then return seatA end
        if a.holding.stations ~= b.holding.stations then return a.holding.stations > b.holding.stations end
        return a.system.id < b.system.id
    end)
    return bases
end

---Decides which groups the realm keeps, and where.
---@param model CivModel
---@param faction CivFaction
---@param held { [1]: CivSystem, [2]: CivHolding }[]
---@param live integer|nil
---@param whole boolean Whether new groups are there at once
function CivHomeFleetProcess:assign(model, faction, held, live, whole)
    local bases, has = basesOf(faction, held), { large = 0, middle = 0, small = 0 }
    for _, base in ipairs(bases) do
        for _, id in ipairs(base.holding.home and base.holding.home.groups or {}) do
            local size = id == HomeFleets.large and "large" or id == HomeFleets.middle and "middle" or "small"
            has[size] = has[size] + 1
        end
    end
    local large, lesser = 0, nil
    if #bases > 0 and not Order.isFreehold(faction) then
        large, lesser = HomeFleets.afford(HomeFleets.income(model, faction, held), faction.treasury, faction.fleet, has)
    end
    -- One a system, and one more at the first.
    large = math.min(large, #bases + 1)
    local small = lesser and math.min(1, #bases + 1 - large) or 0
    local groups = {}
    for i = 1, large + small do
        local at = (i - 1) % math.max(#bases, 1) + 1
        groups[at] = groups[at] or {}
        table.insert(groups[at], i <= large and HomeFleets.large or lesser)
    end
    for i, base in ipairs(bases) do self:station(base.holding, groups[i], base.system.id == live, whole) end
end

---Has a holding keep these groups, with the ships it has of them.
---@param holding CivHolding
---@param groups string[]|nil nil for none
---@param live boolean Whether the player is there
---@param whole boolean
function CivHomeFleetProcess:station(holding, groups, live, whole)
    if not groups then
        holding.home = nil
        return
    end
    local home, wanted = holding.home, HomeFleets.shipsOf(groups)
    if not home then
        home = { groups = groups, ships = {}, work = 0, awaited = whole and live or nil }
        holding.home = home
        if whole and not live then home.ships = wanted end
    end
    home.groups = groups
    for kind, count in pairs(home.ships) do
        if count > (wanted[kind] or 0) then home.ships[kind] = wanted[kind] end
    end
end

---Pays the realm's groups for the step and builds what they are short of.
---@param faction CivFaction
---@param held { [1]: CivSystem, [2]: CivHolding }[]
---@param live integer|nil
---@param years number
function CivHomeFleetProcess:keep(faction, held, live, years)
    local cost = 0
    for _, entry in ipairs(held) do
        local home = entry[2].home
        if home then
            cost = cost + HomeFleets.upkeep(home.ships)
            if entry[1].id == live then home.work = 0 else self:build(home, years) end
        end
    end
    faction.treasury = faction.treasury - math.min(math.max(0, faction.treasury), cost * years)
end

---Takes what a home fleet lost in battle off it, the lightest ships first, and builds what it is short of, the
---largest first.
---@param home CivHomeFleet
---@param years number
function CivHomeFleetProcess:build(home, years)
    local wanted, kinds = HomeFleets.shipsOf(home.groups), HomeFleets.kinds()
    for i = #kinds, 1, -1 do
        local worth = HomeFleets.worth({ [kinds[i]] = 1 })
        while home.work <= -worth and (home.ships[kinds[i]] or 0) > 0 do
            home.work = home.work + worth
            home.ships[kinds[i]] = home.ships[kinds[i]] - 1
        end
    end
    home.work = home.work + years * HomeFleets.hoursPerYear * HomeFleets.hullsPerHour
    for _, kind in ipairs(kinds) do
        local worth = HomeFleets.worth({ [kind] = 1 })
        while (home.ships[kind] or 0) < (wanted[kind] or 0) do
            if home.work < worth then return end
            home.work = home.work - worth
            home.ships[kind] = (home.ships[kind] or 0) + 1
        end
    end
    home.work = 0
end

---The player left a system: the groups set up there meanwhile are there when they come again, and what its live
---factions held for a ship on order is gone with them.
---@param model CivModel
---@param systemId integer
function CivHomeFleetProcess:left(model, systemId)
    local system = model.systems[systemId]
    for _, holding in ipairs(system and system.holdings or {}) do
        local home = holding.home
        if home and home.awaited then home.ships, home.awaited = HomeFleets.shipsOf(home.groups), nil end
        if home then home.chest = nil end
    end
end

return CivHomeFleetProcess

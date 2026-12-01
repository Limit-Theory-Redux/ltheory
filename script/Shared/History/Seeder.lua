local CivRates = require("Shared.History.CivRates")

-- Design: doc/script/history.md

---Turns a history's present (`CivModel`) into a star system's planned economy (`EconomyLayout`): the
---generated system takes the galaxy's start system when the history ran on the real galaxy (or, on a
---stand-in galaxy, its most developed system), and the layout's faction plans follow it. Each plan keeps its station kinds and places:
--- - its stations are scaled by the system's stations against the measured system's nine (a young
---   system has fewer, a developed one more, added round the same planets at further angles);
--- - its ships are scaled by its faction's fleet a station, half again in fighters while it is at war;
--- - its faction starts with days of the system's tax, by how full the history left its treasury (a
---   history's treasury holds years; a live one spends as it earns).
---Plain data, like the model.
---@class HistorySeeder
local Seeder = {}

-- The stations of the measured system (`CivRates`), which the layouts are planned for.
local PLANNED_STATIONS = 9

---A deep copy of a plain table.
local function copy(value)
    if type(value) ~= "table" then return value end
    local out = {}
    for k, v in pairs(value) do out[k] = copy(v) end
    return out
end

---The history's systems by how developed they are, most first (owned ones only).
---@param model CivModel
---@return CivSystem[]
function Seeder.developed(model)
    local list = {}
    for _, s in ipairs(model.systems) do
        if s.owner and s.stations > 0 then list[#list + 1] = s end
    end
    table.sort(list, function(a, b)
        if a.stations ~= b.stations then return a.stations > b.stations end
        return a.id < b.id
    end)
    return list
end

---@param model CivModel
---@param factionId integer
---@return number stations, integer systems
local function holdings(model, factionId)
    local stations, systems = 0, 0
    for _, s in ipairs(model.systems) do
        if s.owner == factionId then stations, systems = stations + s.stations, systems + 1 end
    end
    return stations, systems
end

---The plan's stations scaled to `count`: the first `count` of its own, or all of them and then its kinds
---again in turn, each further one placed by the same planet at an angle further round.
---@param stations LayoutStation[]
---@param count integer
---@return LayoutStation[]
local function scaledStations(stations, count)
    local out = {}
    for i = 1, count do
        local base = stations[(i - 1) % #stations + 1]
        local place = copy(base)
        local round = math.floor((i - 1) / #stations)
        if round > 0 then place.angleDeg = (place.angleDeg or 0) + 37 * round end
        out[i] = place
    end
    return out
end

---A layout for the system that takes the history's present.
---@param model CivModel A history that has run
---@param layout EconomyLayout The system's planned economy (not changed)
---@param index integer|nil Which developed system the generated one takes (1, the most developed)
---@param systemId integer|nil The system the generated one is (a galaxy's start, `GalaxyGraph.start`, whose
---ids the model shares): taken when its history left it owned, else the developed one `index` names
---@return EconomyLayout seeded, { system: CivSystem, faction: CivFaction, scale: number, fleetScale: number }|nil taken
function Seeder.seed(model, layout, index, systemId)
    local start = systemId and model.systems[systemId]
    local system = (start and start.owner and start.stations > 0) and start or Seeder.developed(model)[index or 1]
    if not system then return copy(layout), nil end
    local faction = model.factions[system.owner]
    local seeded = copy(layout)
    local scale = system.stations / PLANNED_STATIONS
    local factionStations, factionSystems = holdings(model, faction.id)
    -- The faction's ships a station, against the measured fleet a station.
    local perStation = faction.fleet / math.max(factionStations, 1)
    local fleetScale = perStation / CivRates.fleetPerStation
    for _, plan in ipairs(seeded.factions) do
        local count = math.max(3, math.floor(#plan.stations * scale + 0.5))
        plan.stations = scaledStations(plan.stations, count)
        local ships = scale * fleetScale
        plan.haulers = math.max(1, math.floor((plan.haulers or 0) * ships + 0.5))
        plan.miners = math.max(1, math.floor((plan.miners or 0) * ships + 0.5))
        plan.fighters = math.max(1, math.floor((plan.fighters or 0) * ships * (faction.wars > 0 and 1.5 or 1) + 0.5))
        -- Credits in the live economy's terms: days of the system's tax, by how full its coffers are.
        local full = faction.treasury / math.max(factionStations * CivRates.stationTax * CivRates.treasuryYears, 1)
        plan.credits = math.floor(math.max(20000,
            math.min(1, full) * system.stations * CivRates.stationTax / 365 * CivRates.seedTreasuryDays))
    end
    return seeded, { system = system, faction = faction, scale = scale, fleetScale = fleetScale,
        factionSystems = factionSystems }
end

return Seeder

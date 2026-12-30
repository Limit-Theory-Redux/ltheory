local CivRates = require("Shared.History.CivRates")
local NameCulture = require("Shared.History.NameCulture")
local Legends = require("Shared.History.Legends")
local Order = require("Shared.History.Civ.OrderProcess")
local Lawlessness = require("Shared.Law.Lawlessness")
local HomeFleets = require("Shared.History.HomeFleets")
local Ways = require("Shared.History.Ways")
local WarFleetDefs = require("Shared.Definitions.WarFleetDefs")

-- Design: doc/script/history.md

---Lifts a history's present (`CivModel`) into a star system's planned economy (`EconomyLayout`). The
---system is the galaxy's start system when the history ran on the game's galaxy (the history shares its
---ids); without a galaxy, the history's most developed system stands in for it. The factions present
---there become the system's factions:
--- - **Factions:** each one present (its holding) becomes a faction of the layout with the history's name,
---   of the live kind its polity reads as, the largest first. A system no faction holds is settled by
---   the factions of the nearest held systems, each with a foothold.
--- - **Stations:** the layout's station kinds (its chain, in the order the planner dealt them) are scaled
---   by the system's held stations against the measured system's nine (at most `MAX_SCALE`), and dealt
---   to the factions by their holdings: each station to the faction furthest below its share, so the
---   largest holds the chain's core.
--- - **Home fleet:** the battle groups a faction keeps there (`CivHomeFleetProcess`), ship for ship.
--- - **Ships:** of the rest of its fleet, haulers, miners and big haulers by its live stations at the layout's rate a
---   station, as far as that fills its stations' needs; fighters likewise, and its ships past those needs as
---   more fighters, or at war as a war fleet (`WarFleetDefs`), all of them. A faction present with ships only
---   gathers them at a place of its own.
--- - **Relations:** between each two of them, from the history's: at war (hostile), or at peace from
---   friendly to cool by their tension, never better than wary within a treaty's years. A pirate realm
---   is everyone's enemy.
--- - **Raiders:** as many as the system's piracy calls for (`Lawlessness.pirates`), none in a quiet one;
---   in a pirate realm's own system they are the realm's. A pirate realm has a den, to sell its loot at.
--- - **Defense:** each faction's budget starts at the share of its tax here that it spends on the system's
---   security (`defenseShare`).
--- - **Credits:** days of its tax here, by how full the history left its treasury (a history's treasury
---   holds years; a live one spends as it earns).
--- - **Colonies:** each colony the history has here, of a faction present, is a port of that faction's
---   (`colony` on its station: the world, its people, size and founding year): a colony station of its
---   own without a colony yet, else one more colony station. A system its neighbours settle has none.
---Plain data, like the model.
---@class HistorySeeder
local Seeder = {}

-- The stations of the measured system (`CivRates`), which the layouts are planned for.
local PLANNED_STATIONS = 9
-- The most the history scales the planned economy by. The live economy is measured at the planned
-- size; a long history's most developed system would triple it, at a size nothing has measured.
local MAX_SCALE = 1.5
-- The fewest live stations a seeded system has.
local MIN_STATIONS = 3
-- The most fighters a faction starts with: this many a ship of its others, and at least this many.
local FIGHTERS_PER_SHIP, MIN_FIGHTER_CAP = 2, 6
-- The live faction kind (`Enums.FactionType`) a polity reads as.
local KIND_OF_POLITY = NameCulture.KindOfPolity
-- Dispositions (-1..1, `FactionManager`): at war, the relation and the baseline it holds to; at peace,
-- from friendly with no tension to cool at the tension of a war (never hostile), and at most wary
-- within a treaty's years.
local WAR_DISPOSITION, WAR_BASELINE = -0.8, -0.6
local PEACE_BEST, PEACE_WORST, TREATY_BEST, TREATY_YEARS = 0.4, -0.3, 0.1, 30
-- A colony station the seeder adds for a colony: at this many planet radii, at this height (the port
-- system ties it to its planet), each at an angle further round.
local COLONY_RADII, COLONY_HEIGHT_RADII, COLONY_ANGLE = 3.0, 1.2, 61
-- A sub-faction and its liege at peace: from wary (`SWORN_WORST`) at no loyalty to close (`SWORN_BEST`)
-- at full loyalty.
local SWORN_WORST, SWORN_BEST = 0, 0.8
-- A pirate realm's disposition with everyone.
local PIRATE_DISPOSITION = -1
-- Where the seeder puts a den and raiders the plan has no place for: this far out, in planet radii, at
-- this height, at an angle of the system's own (a golden angle a system id).
local DEN_RADII, DEN_HEIGHT_RADII, DEN_ANGLE = 6, 2, 137.5

---The history's systems by how developed they are, most stations held first (controlled ones only;
---stations no one holds don't count).
---@param model CivModel
---@return CivSystem[]
function Seeder.developed(model)
    local list, held = {}, {}
    for _, s in ipairs(model.systems) do
        if s.owner then
            local n = 0
            for _, h in ipairs(s.holdings) do n = n + h.stations end
            if n > 0 then list[#list + 1], held[s] = s, n end
        end
    end
    table.sort(list, function(a, b)
        if held[a] ~= held[b] then return held[a] > held[b] end
        return a.id < b.id
    end)
    return list
end

---The faction's stations across the history, and the systems it controls.
---@param model CivModel
---@param factionId integer
---@return number stations, integer systems
local function holdingsOf(model, factionId)
    local stations, systems = 0, 0
    for _, entry in ipairs(model:holdingsByFaction()[factionId] or {}) do stations = stations + entry[2].stations end
    for _, s in ipairs(model.systems) do
        if s.owner == factionId then systems = systems + 1 end
    end
    return stations, systems
end

---The factions present in the system, largest first, as { faction, stations, fleet, groups }: its fleet there without
---the home fleet, and that one's groups (`HomeFleets.split`). A system no living
---faction holds stations in takes the factions of the nearest systems that are held (by links), up to
---`model.maxHolders` of them, each with a station's foothold; where the history builds its ways one by one
---(`Ways.isOpen`) it stays empty instead.
---@param model CivModel
---@param system CivSystem
---@return { faction: CivFaction, stations: number, fleet: number, groups: table[]|nil }[] present, boolean settled
local function presentIn(model, system)
    local present = {}
    local held = false
    for _, h in ipairs(system.holdings) do
        local f = model.factions[h.faction]
        -- (What the player has here is brought back as it was, `FarAssets`.)
        if f.alive and not f.player and (h.stations > 0 or h.fleet >= 1) then
            local groups = h.home and HomeFleets.split(h.home) or {}
            present[#present + 1] = { faction = f, stations = h.stations,
                fleet = math.max(0, h.fleet - HomeFleets.worthAt(h)), groups = #groups > 0 and groups or nil }
            if h.stations > 0 then held = true end
        end
    end
    if held or not Ways.isOpen(model) then return present, false end
    -- No one holds it: the neighbours come, nearest first, in link order.
    present = {}
    local seen, frontier, taken = { [system.id] = true }, { system.id }, {}
    while #frontier > 0 and #present < model.maxHolders do
        local further = {}
        for _, id in ipairs(frontier) do
            for _, n in ipairs(model.systems[id].links) do
                if not seen[n] then
                    seen[n] = true
                    further[#further + 1] = n
                    local owner = model.systems[n].owner
                    local theirs = owner and model.factions[owner].player
                    if owner and not taken[owner] and not theirs and #present < model.maxHolders then
                        taken[owner] = true
                        present[#present + 1] = { faction = model.factions[owner], stations = 1, fleet = CivRates.fleetPerStation }
                    end
                end
            end
        end
        frontier = further
    end
    return present, true
end

---The plans' stations, all factions', in the order the planner dealt them: round the factions in turn.
---@param plans LayoutFaction[]
---@return LayoutStation[]
local function chainOf(plans)
    local out, round = {}, 1
    while true do
        local any = false
        for _, plan in ipairs(plans) do
            local station = plan.stations[round]
            if station then out[#out + 1], any = station, true end
        end
        if not any then return out end
        round = round + 1
    end
end

---The stations scaled to `count`: the first `count`, or all of them and then their kinds again in turn,
---each further one placed by the same planet at an angle further round.
---@param stations LayoutStation[]
---@param count integer
---@return LayoutStation[]
local function scaledStations(stations, count)
    local out = {}
    for i = 1, count do
        local base = stations[(i - 1) % #stations + 1]
        local place = DeepClone(base)
        local round = math.floor((i - 1) / #stations)
        if round > 0 then place.angleDeg = (place.angleDeg or 0) + 37 * round end
        out[i] = place
    end
    return out
end

---The live kind of a history faction, from its polity's word.
---@param faction CivFaction
---@return integer kind An `Enums.FactionType`
function Seeder.kindOf(faction)
    local polity = faction.culture and faction.culture.polity
    return Enums.FactionType[KIND_OF_POLITY[polity] or "DemocraticUnion"]
end

---The live disposition between two history factions, and the baseline it drifts back to.
---@param model CivModel
---@param a integer
---@param b integer
---@return number disposition, number baseline, boolean war
function Seeder.disposition(model, a, b)
    local r = model.relations[model.pairKey(a, b)]
    if r and r.war then return WAR_DISPOSITION, WAR_BASELINE, true end
    local fa, fb = model.factions[a], model.factions[b]
    if Order.isFreehold(fa) or Order.isFreehold(fb) then return PIRATE_DISPOSITION, PIRATE_DISPOSITION, false end
    -- Sworn, the disposition starts from the sub-faction's loyalty.
    local subject = (fa and fa.liege == b and fa) or (fb and fb.liege == a and fb) or nil
    if subject then
        local d = SWORN_WORST + (SWORN_BEST - SWORN_WORST) * (subject.loyalty or 0.5)
        return d, d, false
    end
    if not r then return PEACE_BEST, PEACE_BEST, false end
    local tension = math.min(1, math.max(0, r.tension / model.rates.warAt))
    local d = PEACE_BEST + (PEACE_WORST - PEACE_BEST) * tension
    if model.year - r.treaty < TREATY_YEARS then d = math.min(d, TREATY_BEST) end
    return d, d, false
end

---Gives the history's colonies in the system to the plans of the factions that hold them
---(`indexOf`: history faction id to plan index), best world first: each on a colony station of its
---faction's without one, else on a colony station added for it.
---@param model CivModel
---@param system CivSystem
---@param plans LayoutFaction[]
---@param indexOf table<integer, integer>
function Seeder.colonies(model, system, plans, indexOf)
    local list = {}
    for _, c in ipairs(system.colonies or {}) do
        if c.faction and indexOf[c.faction] then list[#list + 1] = c end
    end
    table.sort(list, function(a, b) return a.world < b.world end)
    for _, c in ipairs(list) do
        local plan = plans[indexOf[c.faction]]
        local colony = { world = c.world, people = model:colonyPop(system, c), size = model:colonySize(system, c),
            founded = c.founded }
        local station
        for _, place in ipairs(plan.stations) do
            if place.kind == "Colony" and not place.colony then station = place break end
        end
        if not station then
            station = { kind = "Colony", planet = 1, angleDeg = c.world * COLONY_ANGLE, radii = COLONY_RADII,
                heightRadii = COLONY_HEIGHT_RADII }
            plan.stations[#plan.stations + 1] = station
        end
        station.colony = colony
    end
end

---Names the first station of each faction that rose in the system, and is still here, as its founder did
---(`Legends`). A colony's port keeps its planet's name.
---@param model CivModel
---@param system CivSystem
---@param plans LayoutFaction[]
---@param indexOf table<integer, integer>
function Seeder.nameStations(model, system, plans, indexOf)
    for _, legend in ipairs(Legends.at(model, system.id)) do
        local index = legend.kind == Legends.Kind.Cradle and indexOf[legend.sides[1]]
        for _, place in ipairs(index and plans[index].stations or {}) do
            if place.kind ~= "Colony" then
                place.name, place.legend = legend.name, legend.id
                break
            end
        end
    end
end

---The share of its tax in the system that a faction spends on the system's security: only its holder
---does; another keeps the least.
---@param model CivModel
---@param system CivSystem
---@param faction CivFaction
---@param stations number Its stations there
---@return number
function Seeder.defenseShare(model, system, faction, stations)
    local tax = stations * model.rates.stationTax
    if system.owner ~= faction.id or tax <= 0 then return Lawlessness.defenseShare(0) end
    return Lawlessness.defenseShare((system.security or 0) / tax)
end

---Gives the system the raiders its piracy calls for: in a pirate realm's own system they join the
---realm's fighters (at war its war fleet is all it has), elsewhere they are the marauders by the plan's
---place or one of the system's own. Each pirate realm here gets a den.
---@param model CivModel
---@param system CivSystem
---@param seeded EconomyLayout
---@param planet integer A planet stations are by
function Seeder.raiders(model, system, seeded, planet)
    local planned = seeded.marauders
    local place = planned and planned.place
        or { planet = planet, angleDeg = system.id * DEN_ANGLE % 360, radii = DEN_RADII,
            heightRadii = DEN_HEIGHT_RADII }
    local pirates = Lawlessness.pirates(system.piracy or 0)
    seeded.marauders = pirates > 0 and { pirates = pirates, place = place } or nil
    for _, plan in ipairs(seeded.factions) do
        local faction = model.factions[plan.history]
        if Order.isFreehold(faction) and #plan.stations > 0 then
            plan.stations[#plan.stations + 1] = { kind = "Den", planet = place.planet, angleDeg = place.angleDeg,
                radii = place.radii, heightRadii = place.heightRadii }
            if system.owner == faction.id then
                -- At war its fleet here is its war fleet, all of it.
                if not plan.warships then plan.fighters = math.max(plan.fighters or 0, pirates, 1) end
                seeded.marauders = nil
            end
        end
    end
end

---Takes one ship of a kind that is away with a convoy off a faction's planned ships here: it comes back with the
---convoy (`ConvoySystem:appear`), so the system must not be filled with it as well.
---@param plan table The faction's plan here (haulers, fighters, bigShips, warships)
---@param kind string
---@return boolean taken False when the plan has no ship of that kind to take
local function takeAway(plan, kind)
    if kind == "Hauler" and (plan.haulers or 0) > 0 then plan.haulers = plan.haulers - 1 return true end
    if kind == "Fighter" and (plan.fighters or 0) > 0 then plan.fighters = plan.fighters - 1 return true end
    local big = plan.bigShips and plan.bigShips[kind] or 0
    if big > 0 then plan.bigShips[kind] = big > 1 and big - 1 or nil return true end
    for _, w in ipairs(plan.warships or {}) do
        if w.kind == kind and w.count > 0 then w.count = w.count - 1 return true end
    end
    return false
end

---The system a game's star system takes: the galaxy's start, `systemId`, when there is one; else the
---history's most developed system.
---@param model CivModel
---@param systemId integer|nil
---@return CivSystem|nil
function Seeder.systemFor(model, systemId)
    if systemId and model.systems[systemId] then return model.systems[systemId] end
    return Seeder.developed(model)[1]
end

---@class HistorySeeded
---@field system CivSystem The history's system the star system is
---@field factions { faction: CivFaction, stations: integer, haulers: integer, miners: integer, fighters: integer, away: { faction: integer, kind: string }[] }[] The history's factions in it, in the layout's order; `away` is the kinds of its ships away with a convoy from here
---@field governor integer|nil The index in `factions` of the system's governor, when it is here
---@field relations { a: integer, b: integer, disposition: number, baseline: number, war: boolean }[] Between them, by index
---@field settled boolean Whether no one held it, and the neighbours' factions came
---@field scale number Its held stations against the measured nine
---@field faction CivFaction The largest of them
---@field factionSystems integer The systems the largest controls in the history

---The layout of a system nobody lives in: its ore, its gas and its raiders, no factions and no stations.
---@param model CivModel
---@param system CivSystem
---@param layout EconomyLayout
---@return EconomyLayout seeded, HistorySeeded taken
local function wild(model, system, layout)
    local seeded = DeepClone(layout)
    seeded.factions, seeded.relations = {}, {}
    seeded.history = { system = system.id, name = system.name, year = model.year }
    Seeder.raiders(model, system, seeded, 1)
    return seeded, { system = system, factions = {}, relations = {}, settled = false, scale = 0, factionSystems = 0,
        shipsPerShip = 1 }
end

---A layout for the star system that takes the history's present.
---@param model CivModel A history that has run
---@param layout EconomyLayout The system's planned economy (not changed)
---@param systemId integer|nil The star system's id in the galaxy the history ran on (`GalaxyGraph.start`);
---nil without a galaxy
---@param away { faction: integer, kind: string }[]|nil The system's ships away with its convoys (`ConvoySystem:shipsAway`),
---which the history still counts here: they are taken off the planned ships of their factions
---@return EconomyLayout seeded, HistorySeeded|nil taken Nil when the history has nothing to give it
function Seeder.seed(model, layout, systemId, away)
    local system = Seeder.systemFor(model, systemId)
    if not system or #layout.factions == 0 then return DeepClone(layout), nil end
    local present, settled = presentIn(model, system)
    if not Ways.isOpen(model) then
        local lived = false
        for _, p in ipairs(present) do lived = lived or p.stations > 0 end
        if not lived then return wild(model, system, layout) end
    end
    if #present == 0 then return DeepClone(layout), nil end
    local seeded = DeepClone(layout)
    local plans = layout.factions

    -- The layout's rates a station, and its chain.
    local planned, haulers, miners, fighters = 0, 0, 0, 0
    local big = {}
    for _, plan in ipairs(plans) do
        planned = planned + #plan.stations
        haulers, miners, fighters = haulers + (plan.haulers or 0), miners + (plan.miners or 0), fighters + (plan.fighters or 0)
        for kind, count in pairs(plan.bigShips or {}) do big[kind] = (big[kind] or 0) + count end
    end
    planned = math.max(planned, 1)
    local perStation = { haulers / planned, miners / planned, fighters / planned }
    local bigKinds = {}
    for kind in pairs(big) do bigKinds[#bigKinds + 1] = kind end
    table.sort(bigKinds)
    local held = 0
    for _, p in ipairs(present) do held = held + p.stations end
    held = math.max(held, 1e-6)
    local scale = math.min(held / PLANNED_STATIONS, MAX_SCALE)
    local total = math.max(MIN_STATIONS, math.floor(planned * scale + 0.5))
    local stations = scaledStations(chainOf(plans), total)
    -- Live ships a history ship: live stations a history station, at the layout's ships a station,
    -- over the history's ships a station.
    local shipsPerShip = total / held * (perStation[1] + perStation[2] + perStation[3]) / CivRates.fleetPerStation

    -- Each station to the faction furthest below its share (ties to the larger); a faction that holds a
    -- station's worth or more gets one first.
    local counts, quotas = {}, {}
    for i, p in ipairs(present) do counts[i], quotas[i] = 0, total * p.stations / held end
    local owners = {}
    for j = 1, total do
        local best, bestGap = 1, -math.huge
        for i, p in ipairs(present) do
            local gap = quotas[i] - counts[i]
            if counts[i] == 0 and p.stations >= 0.5 then gap = gap + total end
            if gap > bestGap then best, bestGap = i, gap end
        end
        counts[best] = counts[best] + 1
        owners[j] = best
    end

    local awayOf = {}
    for _, a in ipairs(away or {}) do
        awayOf[a.faction] = awayOf[a.faction] or {}
        table.insert(awayOf[a.faction], a.kind)
    end

    seeded.factions = {}
    local taken = { system = system, factions = {}, settled = settled, scale = scale, faction = present[1].faction,
        shipsPerShip = shipsPerShip }
    local baseSeed = plans[1].seed
    for i, p in ipairs(present) do
        local f = p.faction
        local plan = { type = Seeder.kindOf(f), name = NameCulture.shortName(f.name), history = f.id,
            seed = (baseSeed + f.id * 7919) % 2147483647, stations = {} }
        -- Its allegiance: its liege's index here (`liege`, filled below), else only its name.
        local liege = f.liege and model.factions[f.liege]
        if liege and liege.alive then
            plan.liegeHistory, plan.liegeName, plan.loyalty = liege.id, NameCulture.shortName(liege.name), f.loyalty
        end
        for j = 1, total do
            if owners[j] == i then plan.stations[#plan.stations + 1] = stations[j] end
        end
        local n = #plan.stations
        plan.groups = p.groups
        -- The rest of its fleet here against what its stations here call for (`fleetPerStation`); ships past
        -- that are a war fleet at war, else fighters.
        local needed = p.stations * CivRates.fleetPerStation
        local filled = needed > 0 and math.min(1, p.fleet / needed) or 0
        plan.haulers = n > 0 and math.max(1, math.floor(n * perStation[1] * filled + 0.5)) or 0
        plan.miners = n > 0 and math.max(1, math.floor(n * perStation[2] * filled + 0.5)) or 0
        local extra = math.max(0, p.fleet - needed) * shipsPerShip
        if f.wars > 0 and extra >= 1 then
            -- At war they are its war fleet here: all of it, whatever its size.
            plan.warships = WarFleetDefs.compose(extra)
            extra = 0
        end
        local cap = math.max(MIN_FIGHTER_CAP, FIGHTERS_PER_SHIP * (plan.haulers + plan.miners))
        plan.fighters = math.min(cap, math.floor(n * perStation[3] * filled + extra + 0.5))
        for _, kind in ipairs(bigKinds) do
            local count = math.floor(n * big[kind] / planned * filled + 0.5)
            if count > 0 then
                plan.bigShips = plan.bigShips or {}
                plan.bigShips[kind] = count
            end
        end
        if f.wars > 0 and not plan.warships then plan.fighters = math.max(plan.fighters, 1) end
        if n == 0 then
            -- Ships alone: they gather by the first station's planet, at an angle of their own.
            if not plan.warships then plan.fighters = math.max(1, plan.fighters) end
            plan.place = { planet = stations[1] and stations[1].planet or 1, angleDeg = 90 + 53 * i, radii = 5, heightRadii = 1.5 }
        end
        -- Away ships come off the planned count after the floors above, so the floors do not put them back.
        for _, kind in ipairs(awayOf[f.id] or {}) do
            if not takeAway(plan, kind) then
                Log.Warn(string.format("Seeder: a %s of %s away with a convoy has no planned ship here", kind, f.name))
            end
        end
        -- Credits in the live economy's terms: days of its tax here, by how full its coffers are.
        local factionStations = holdingsOf(model, f.id)
        local full = f.treasury / math.max(factionStations * CivRates.stationTax * CivRates.treasuryYears, 1)
        plan.credits = math.floor(math.max(20000,
            math.min(1, full) * math.max(p.stations, 1) * CivRates.stationTax / 365 * CivRates.seedTreasuryDays))
        plan.defenseShare = Seeder.defenseShare(model, system, f, p.stations)
        seeded.factions[i] = plan
        -- What it held in the history, for the live game to write its own counts back in the history's
        -- terms (`Modules/Strategy`).
        -- Its ships away are still in its history fleet, so they stay in the seeded count (`Genesis`, `LiveHistorySystem`).
        taken.factions[i] = { faction = f, stations = n, haulers = plan.haulers, miners = plan.miners, fighters = plan.fighters,
            bigShips = plan.bigShips, warships = plan.warships, heldStations = p.stations, heldFleet = p.fleet,
            away = awayOf[f.id] or {} }
    end
    local indexOf = {}
    for i, p in ipairs(present) do indexOf[p.faction.id] = i end
    if not settled then Seeder.colonies(model, system, seeded.factions, indexOf) end
    Seeder.nameStations(model, system, seeded.factions, indexOf)
    Seeder.raiders(model, system, seeded, stations[#stations].planet)
    -- With the ports, dens and raiders added.
    for i, plan in ipairs(seeded.factions) do
        taken.factions[i].stations, taken.factions[i].fighters = #plan.stations, plan.fighters
    end
    -- Lieges here by plan index; the system's governor.
    for _, plan in ipairs(seeded.factions) do
        if plan.liegeHistory then plan.liege = indexOf[plan.liegeHistory] end
    end
    seeded.governor = system.owner and indexOf[system.owner] or nil
    taken.governor = seeded.governor
    -- Their relations, by plan index.
    seeded.relations = {}
    for i = 1, #present - 1 do
        for j = i + 1, #present do
            local d, baseline, war = Seeder.disposition(model, present[i].faction.id, present[j].faction.id)
            seeded.relations[#seeded.relations + 1] = { a = i, b = j, disposition = d, baseline = baseline, war = war }
        end
    end
    taken.relations = seeded.relations
    seeded.history = { system = system.id, name = system.name, year = model.year }
    local _, systems = holdingsOf(model, taken.faction.id)
    taken.factionSystems = systems
    return seeded, taken
end

return Seeder

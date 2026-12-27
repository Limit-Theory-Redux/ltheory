--- The economic thinking of NPC captains: for each captain that needs work, the best job its ship can
--- do from a snapshot of the job board, by profit per second. Pure numbers in and out (no entities,
--- no globals), so it runs on a worker (`JobPlannerWorker.lua`) and inline alike. The main thread
--- builds the snapshot (`Modules/Economy/Managers/JobSnapshot.lua`) and applies the answers.
---
--- The snapshot is flat arrays of numbers, `Layout` giving each record's fields (a payload carries
--- no arrays of tables), plus `claims` (what the other agents hold, by claim key) and `params`.
--- Flight times are navigation estimates of the scene (`NavEstimate`), as `Nav.estimate` gives them.
--- Design: doc/script/economy.md
local NavEstimate = require("Shared.Helpers.NavEstimate")

local floor, ceil, min, max, sqrt = math.floor, math.ceil, math.min, math.max, math.sqrt

local JobPlanner = {}

-- The fields of each record, 0-based, and its stride.
JobPlanner.Layout = {
    -- A captain's ship: id, position, top speed, the drive's drag, open cap (0: no drive), fall rate and
    -- shortest leg, its hold's free mass (-1: no limit), its owner's balance, its faction (0: none), `Flag`s and
    -- its captain's caution trait (0..1), its owner, its owner's standing orders (`Orders`) and the
    -- project its owner assigned it to (`Project`, 0: none): an assigned ship takes that project's
    -- contracts only (and sells what it carries, or parks), whatever its orders. `Size` is the ship's
    -- radius in metres (0: unknown, a small ship) and `Hold` its hold's whole mass (-1: no limit).
    -- `MineRate` is the units of ore a second its mining lasers take on a run (0: none) and `Lines` its
    -- on-board refinery's lines (0: none). `Knower` is whose finds of ore it goes by (`Known`), `DriveClimb`
    -- how fast its drive builds up speed (`TravelDriveMath.climbRate`) and `StationGap` how far from a
    -- station's hull it stops (`FlightProfileHelper.stationGap`).
    Agent = { Id = 0, X = 1, Y = 2, Z = 3, MaxSpeed = 4, Drag = 5, OpenCap = 6, RampDown = 7, DriveMin = 8,
        FreeMass = 9, Balance = 10, Faction = 11, Flags = 12, Caution = 13, Owner = 14, Orders = 15, Project = 16,
        Size = 17, Hold = 18, MineRate = 19, Lines = 20, Knower = 21, DriveClimb = 22,
        StationGap = 23, Stride = 24 },
    -- A station: where a ship stops near it (stand-off and arrival), its radius, faction, free ports
    -- for small ships, `Open` 1 for a black market (a fence), where captains of any faction trade, its
    -- large berths (`DockingSystem`): the largest ship radius (metres) one takes (`Berths`) and a free
    -- one takes (`FreeBerth`), 0 for none, and `Refuses` 1 when it turns the player's ships away
    -- (`Reputation:refusal`: their standing, or a bounty there).
    Station = { Id = 0, X = 1, Y = 2, Z = 3, Safe = 4, Arrival = 5, Radius = 6, Faction = 7, Ports = 8, Open = 9,
        Berths = 10, FreeBerth = 11, Refuses = 12, Stride = 13 },
    Rock = { Id = 0, X = 1, Y = 2, Z = 3, Safe = 4, Arrival = 5, Radius = 6, Stride = 7 },
    Bid = { Station = 0, Item = 1, Price = 2, Demand = 3, Stride = 4 },
    -- A Supply project's haul contract on a route adds its fee a unit for the captains it lets take it
    -- (`Takers`: 0 anyone not hostile to its owner's faction, 1 the owner's faction, 2 the owner's own
    -- ships); `Project` is the contract's project (0: none). `Barred` 1: the player's ships may not take
    -- it, short of the standing it calls for (`Reputation:mayServe`).
    Trade = { Source = 0, Destination = 1, Item = 2, Buy = 3, Sell = 4, Supply = 5, Demand = 6, ContractFee = 7,
        Takers = 8, ContractOwner = 9, ContractFaction = 10, Project = 11, Barred = 12, Stride = 13 },
    -- A Mine method's contract on a mining run pays its fee a unit, as a Trade's does.
    Mining = { Rock = 0, Station = 1, Item = 2, Sell = 3, Left = 4, Demand = 5, UseRate = 6, ContractFee = 7, Takers = 8,
        ContractOwner = 9, ContractFaction = 10, Project = 11, Stride = 12 },
    -- What a knower knows of a rock: its ore, the units it reckons with there, and `Scanned` 0 for a rock
    -- it has only heard a signal of, which may hold another ore. A captain mines the rocks its knower knows;
    -- without these records, every rock offered.
    Known = { Knower = 0, Rock = 1, Item = 2, Left = 3, Scanned = 4, Stride = 5 },
    -- A place among the rocks a knower's captains could look for a field's ore from. `Project` is a project
    -- whose contract wants that ore, for the ships assigned to it (0: for any other).
    Search = { Knower = 0, Place = 1, Item = 2, Project = 3, Stride = 4 },
    -- A security contract's `Takers` (as a Trade's), its project's owner and the owner's faction, its
    -- project, and `Barred` (as a Trade's).
    Patrol = { Station = 0, Payout = 1, Duration = 2, Slots = 3, Takers = 4, Owner = 5, Faction = 6, Project = 7,
        Barred = 8, Stride = 9 },
    -- Security at a danger hotspot (a place among the rocks), for the ships of the faction that pays.
    Sweep = { Spot = 0, Faction = 1, Payout = 2, Duration = 3, Slots = 4, Defense = 5, Takers = 6, Owner = 7,
        Project = 8, Barred = 9, Stride = 10 },
    -- Scrap in a wreck (a place among the rocks) and a station that bids for it.
    Salvage = { Wreck = 0, Station = 1, Item = 2, Sell = 3, Left = 4, Demand = 5, Stride = 6 },
    -- What an agent carries, and the rocks it has given up on until a time: by the agent's index (1-based).
    Cargo = { Agent = 0, Item = 1, Count = 2, Stride = 3 },
    BadRock = { Agent = 0, Rock = 1, Until = 2, Stride = 3 },
    ItemMass = { Item = 0, Mass = 1, Stride = 2 },
    -- What an industry ship refines on board: an ore into a material, `Ratio` units of it a unit of
    -- ore, a unit of ore taking `Seconds` on one line.
    Refine = { Ore = 0, Output = 1, Ratio = 2, Seconds = 3, Stride = 4 },
    -- A danger hotspot (`ThreatSystem`): where, and how dangerous.
    Danger = { X = 0, Y = 1, Z = 2, Danger = 3, Stride = 4 },
    -- An ion storm (`WeatherSystem`): where, how large, and how bad now (0..1).
    Storm = { X = 0, Y = 1, Z = 2, Radius = 3, Severity = 4, Stride = 5 },
    -- Pairs of hostile factions; marauder factions; raid prey of each marauder faction.
    Hostile = { A = 0, B = 1, Stride = 2 },
    Victims = { Faction = 0, Count = 1, Stride = 2 },
    -- A place raiders lie in wait at (`RaiderSystem`), and what goes on there.
    RaidPlace = { Id = 0, X = 1, Y = 2, Z = 3, Safe = 4, Arrival = 5, Radius = 6, Worth = 7, Stride = 8 },
    -- An answer: the agent's id, the job's kind and what it needs.
    Result = { Agent = 0, Kind = 1, Item = 2, Quantity = 3, Source = 4, Destination = 5, Buy = 6, Sell = 7,
        Payout = 8, Duration = 9, Score = 10, Fee = 11, Stride = 12 },
}

JobPlanner.Kind = { None = 0, Sale = 1, Trade = 2, Mining = 3, Patrol = 4, Raid = 5, Park = 6, Salvage = 7, Sweep = 8,
    Search = 9 }
-- `Player`: a ship of the player's fleet. `Homeward`: a raider back from a raid, which goes home before the next.
JobPlanner.Flag = { Laser = 1, Armed = 2, Marauder = 4, Hold = 8, InSpace = 16, Refines = 32, Player = 64,
    Homeward = 128 }
-- The job kinds each standing order lets a captain take (`EconomyAgentComponent.Orders`; 0: any).
JobPlanner.OrderKinds = {
    [1] = { [1] = true, [2] = true, [6] = true },                  -- trade: sales, trade routes, parking
    [2] = { [1] = true, [3] = true, [6] = true, [7] = true, [9] = true }, -- mine: sales, mining, salvage, search, parking
    [3] = { [4] = true, [6] = true, [8] = true },                  -- security: patrols, sweeps, parking
    [4] = { [6] = true },                                          -- escort: given its escort, else parks
}

local L, Kind, Flag = JobPlanner.Layout, JobPlanner.Kind, JobPlanner.Flag

---@param kind string "ask", "bid", "rock" or "wreck"
---@param entityId integer
---@param itemId integer
---@return string
function JobPlanner.claimKey(kind, entityId, itemId)
    return kind .. ":" .. entityId .. ":" .. itemId
end
local claimKey = JobPlanner.claimKey

---@param flags integer
---@param flag integer
---@return boolean
local function has(flags, flag)
    return floor(flags / flag) % 2 == 1
end

---Records of a flat array, as tables of their fields.
---@param flat number[]|nil
---@param layout table
---@return table[]
local function records(flat, layout)
    local list, stride = {}, layout.Stride
    flat = flat or {}
    for base = 1, #flat, stride do
        local record = {}
        for name, offset in pairs(layout) do
            if name ~= "Stride" then record[name] = flat[base + offset] end
        end
        list[#list + 1] = record
    end
    return list
end

---Where a ship from `start` stops at a target: its stand-off point on the line to it.
---@return number, number, number
local function standOff(sx, sy, sz, target)
    local dx, dy, dz = sx - target.X, sy - target.Y, sz - target.Z
    local dist = sqrt(dx * dx + dy * dy + dz * dz)
    if dist <= target.Safe then return sx, sy, sz end
    local back = target.Safe / dist
    return target.X + dx * back, target.Y + dy * back, target.Z + dz * back
end

---Flight times from a point to each target, in the targets' order: the scene's estimates, or the
---straight line at top speed for a target the estimate can't reach.
---@param scene table
---@param ship table A `NavEstimateShip`
---@param driveMin number
---@param sx number
---@param targets table[]
---@return number[]
local function timesTo(scene, ship, driveMin, sx, sy, sz, targets)
    local goals, Goal = {}, NavEstimate.Goal
    for i, target in ipairs(targets) do
        local base = (i - 1) * NavEstimate.GOAL_STRIDE
        local gx, gy, gz = standOff(sx, sy, sz, target)
        goals[base + Goal.X + 1], goals[base + Goal.Y + 1], goals[base + Goal.Z + 1] = gx, gy, gz
        goals[base + Goal.ArrivalRadius + 1] = target.Arrival
        goals[base + Goal.DriveMinLength + 1] = driveMin
    end
    local results = NavEstimate.many(scene, ship, { sx, sy, sz }, goals, #targets)
    local times = {}
    for i, target in ipairs(targets) do
        local result = results[i]
        if result.reachable and result.time then
            times[i] = result.time
        else
            local dx, dy, dz = target.X - sx, target.Y - sy, target.Z - sz
            times[i] = sqrt(dx * dx + dy * dy + dz * dz) / max(ship.maxSpeed, 1e-6)
        end
    end
    return times
end

---Plans a job for every agent of the snapshot, in order: each agent's job counts against what the
---next ones may take (it adds to the claims).
---@param s table The snapshot
---@param checkpoint fun()|nil Called after each agent (inline, `FrameScheduler.checkpoint`, so the
---thinking spreads over frames); none on a worker
---@return number[] results `Layout.Result.Stride` numbers per agent
function JobPlanner.planAll(s, checkpoint)
    local p = s.params or {}
    local scene = {
        bodies = s.bodies or {}, bodyCount = s.bodyCount or 0, zones = s.zones or {}, zoneCount = s.zoneCount or 0,
    }
    local claims = {}
    for key, value in pairs(s.claims or {}) do claims[key] = value end
    local function claimed(key) return claims[key] or 0 end
    local function addClaim(key, quantity) claims[key] = (claims[key] or 0) + quantity end

    -- Factions: hostile pairs; an agent or a station of no faction (0) is hostile to marauders only.
    local hostile, marauders = {}, {}
    for _, pair in ipairs(records(s.hostile, L.Hostile)) do
        hostile[pair.A] = hostile[pair.A] or {}
        hostile[pair.B] = hostile[pair.B] or {}
        hostile[pair.A][pair.B], hostile[pair.B][pair.A] = true, true
    end
    for _, id in ipairs(s.marauders or {}) do marauders[id] = true end
    local function isHostile(a, b)
        if a == b then return false end
        if a == 0 or b == 0 then return marauders[a == 0 and b or a] == true end
        return hostile[a] ~= nil and hostile[a][b] == true
    end
    ---Whether an agent may take a route's haul contract (`Trade.Takers`).
    local function mayTake(a, offer)
        if (offer.ContractFee or 0) <= 0 then return false end
        if offer.Barred == 1 and has(a.Flags, Flag.Player) then return false end
        if offer.Takers == 2 then return a.Owner == offer.ContractOwner end
        if offer.Takers == 1 then return a.Faction ~= 0 and a.Faction == offer.ContractFaction end
        return not isHostile(a.Faction, offer.ContractFaction)
    end
    ---Whether an agent may take a security contract (`Patrol`/`Sweep` `Takers`, `Owner`, `Faction`).
    local function mayTakeSecurity(a, offer)
        if offer.Barred == 1 and has(a.Flags, Flag.Player) then return false end
        if offer.Takers == 2 then return a.Owner == offer.Owner end
        if offer.Takers == 1 then return a.Faction ~= 0 and a.Faction == offer.Faction end
        return not isHostile(a.Faction, offer.Faction)
    end
    ---Whether an agent may not trade at a station: its faction is hostile to the station's, or it is
    ---the player's and the station turns the player away (`Refuses`), unless the station is a black
    ---market (`Open`), where anyone trades.
    local function closedTo(a, station)
        if station.Open == 1 then return false end
        return isHostile(a.Faction, station.Faction) or (station.Refuses == 1 and has(a.Flags, Flag.Player))
    end
    local victims = {}
    for _, row in ipairs(records(s.victims, L.Victims)) do victims[row.Faction] = row.Count end
    local raidPlaces = records(s.raidPlaces or {}, L.RaidPlace)

    local stations, rocks = records(s.stations, L.Station), records(s.rocks, L.Rock)
    local stationIndex, rockIndex = {}, {}
    for i, station in ipairs(stations) do stationIndex[station.Id] = i end
    for i, rock in ipairs(rocks) do rockIndex[rock.Id] = i end
    -- Every place an agent flies to: the stations, then the rocks.
    local places = {}
    for _, station in ipairs(stations) do places[#places + 1] = station end
    for _, rock in ipairs(rocks) do places[#places + 1] = rock end
    local function placeOfStation(id) return stationIndex[id] end
    local function placeOfRock(id) return rockIndex[id] and #stations + rockIndex[id] end

    local masses = {}
    for _, row in ipairs(records(s.itemMasses, L.ItemMass)) do masses[row.Item] = row.Mass end
    local refines = {}
    for _, row in ipairs(records(s.refines or {}, L.Refine)) do refines[row.Ore] = row end
    local bids = {}
    for _, bid in ipairs(records(s.bids, L.Bid)) do
        bids[bid.Item] = bids[bid.Item] or {}
        table.insert(bids[bid.Item], bid)
    end
    local trades, mining, patrols = records(s.trades, L.Trade), records(s.mining, L.Mining), records(s.patrols, L.Patrol)
    local salvage = records(s.salvage or {}, L.Salvage)
    -- What each knower knows of the rocks, and where its captains could look for more.
    local knownOf, searches = {}, {}
    for _, row in ipairs(records(s.known or {}, L.Known)) do
        knownOf[row.Knower] = knownOf[row.Knower] or {}
        knownOf[row.Knower][row.Rock] = row
    end
    for _, row in ipairs(records(s.search or {}, L.Search)) do
        searches[row.Knower] = searches[row.Knower] or {}
        table.insert(searches[row.Knower], row)
    end
    -- A captain sure of its find counts on all of it; on a signal's ore, or a search, on a share.
    local sureOre, searchShare, scanS = p.sureOre or 1, p.searchShare or 0, p.scanS or 0
    ---The units an agent reckons with in a mining offer's rock, and how sure it is of its ore; nil when it
    ---knows of none there.
    local function knownIn(a, offer)
        if not s.known then return offer.Left, 1, 0 end
        local row = knownOf[a.Knower] and knownOf[a.Knower][offer.Rock]
        if not row or row.Item ~= offer.Item then return nil, 0, 0 end
        if row.Scanned == 1 then return row.Left, 1, 0 end
        return row.Left, sureOre, scanS
    end
    local sweeps = records(s.sweeps or {}, L.Sweep)
    local hotspots = records(s.danger or {}, L.Danger)
    local dangerR2 = (p.dangerRadius or 0) ^ 2
    -- A captain weighs a job's danger: its score over 1 plus the danger along its legs times its
    -- caution, less for an armed ship.
    local caution, armedCaution = p.dangerCaution or 0.15, p.armedDangerCaution or 0.03
    ---The danger of the hotspots within reach of the legs from place to place (a point, a place index...).
    local function dangerAlong(ax, ay, az, ...)
        if #hotspots == 0 then return 0 end
        local total, legs = 0, { ... }
        for _, spot in ipairs(hotspots) do
            local px, py, pz = ax, ay, az
            for _, place in ipairs(legs) do
                local qx, qy, qz = place.X, place.Y, place.Z
                local dx, dy, dz = qx - px, qy - py, qz - pz
                local len2 = dx * dx + dy * dy + dz * dz
                local t = len2 > 0 and max(0, min(1, ((spot.X - px) * dx + (spot.Y - py) * dy + (spot.Z - pz) * dz) / len2)) or 0
                local cx, cy, cz = px + dx * t - spot.X, py + dy * t - spot.Y, pz + dz * t - spot.Z
                if cx * cx + cy * cy + cz * cz <= dangerR2 then
                    total = total + spot.Danger
                    break
                end
                px, py, pz = qx, qy, qz
            end
        end
        return total
    end
    -- The storms a route runs through: each one the legs cross counts once, by its severity and by
    -- how deep the deepest leg cuts into it (a graze is little, through the middle all of it).
    local storms = records(s.storms or {}, L.Storm)
    local stormRisk = p.stormRisk or 0
    local function stormAlong(ax, ay, az, ...)
        if #storms == 0 or stormRisk <= 0 then return 0 end
        local total, legs = 0, { ... }
        for _, storm in ipairs(storms) do
            local px, py, pz = ax, ay, az
            local deepest = 0
            for _, place in ipairs(legs) do
                local qx, qy, qz = place.X, place.Y, place.Z
                local dx, dy, dz = qx - px, qy - py, qz - pz
                local len2 = dx * dx + dy * dy + dz * dz
                local t = len2 > 0 and max(0, min(1, ((storm.X - px) * dx + (storm.Y - py) * dy + (storm.Z - pz) * dz) / len2)) or 0
                local cx, cy, cz = px + dx * t - storm.X, py + dy * t - storm.Y, pz + dz * t - storm.Z
                local miss = math.sqrt(cx * cx + cy * cy + cz * cz)
                if miss < storm.Radius then deepest = max(deepest, 1 - miss / storm.Radius) end
                px, py, pz = qx, qy, qz
            end
            total = total + storm.Severity * deepest
        end
        return total
    end
    local cargoOf, badRocksOf = {}, {}
    for _, row in ipairs(records(s.cargo, L.Cargo)) do
        cargoOf[row.Agent] = cargoOf[row.Agent] or {}
        cargoOf[row.Agent][row.Item] = (cargoOf[row.Agent][row.Item] or 0) + row.Count
    end
    for _, row in ipairs(records(s.badRocks, L.BadRock)) do
        badRocksOf[row.Agent] = badRocksOf[row.Agent] or {}
        badRocksOf[row.Agent][row.Rock] = row.Until
    end

    local now, dock, minProfit = p.now or 0, p.dockOverheadS or 0, p.minProfit or 0
    local miningRunS = p.miningRunS or 180
    local refineRunS = p.refineRunS or miningRunS
    local maxMiners, raidS, raidValue = p.maxMinersPerAsteroid or 1, p.raidS or 60, p.raidValue or 0
    local salvageRate = max(p.salvageRate or 0.5, 1e-6)
    -- A big ship (`bigShipM` in radius or more) docks only at a station's large berths, where drones
    -- move its cargo at `berthRate` mass a second.
    local bigShipM, berthRate = p.bigShipM or math.huge, max(p.berthRate or 1, 1e-6)
    -- A big ship trades in bulk only: a load of more than `bulkMinMass` (a light hold's worth), or of
    -- `bulkFill` of its hold if that is less, or one that fills what room it has left. What it carries it
    -- sells anywhere a berth takes it.
    local bulkMinMass, bulkFill = p.bulkMinMass or 0, p.bulkFill or 1

    -- Legs from a place (its departure point, above it) to each station, by flight numbers: shared by
    -- the agents of one profile.
    local legCache = {}
    local function legs(ship, driveMin, key, fromPlace)
        local byProfile = legCache[key]
        if not byProfile then byProfile = {} legCache[key] = byProfile end
        local times = byProfile[fromPlace]
        if not times then
            local from = places[fromPlace]
            times = timesTo(scene, ship, driveMin, from.X, from.Y + from.Radius * 2, from.Z, stations)
            byProfile[fromPlace] = times
        end
        return times
    end

    ---The place a raider goes to lie in wait: the one with the most going on for the time the trip takes, more
    ---for each raider there already, as they can only hold a ship up together; nil when each has as many as it takes.
    local function raidPlaceFor(ship, a)
        if #raidPlaces == 0 then return nil end
        local times = timesTo(scene, ship, a.DriveMin, a.X, a.Y, a.Z, raidPlaces)
        local best, most = nil, 0
        for i, place in ipairs(raidPlaces) do
            local there = claimed("raid:" .. place.Id)
            local pull = place.Worth * (1 + there) / (times[i] + raidS)
            if there < (p.raidersPerPlace or 1) and pull > most then best, most = place, pull end
        end
        return best
    end

    local results, R = {}, L.Result
    local agents = records(s.agents, L.Agent)
    for index, a in ipairs(agents) do
        local ship = { maxSpeed = a.MaxSpeed, detourFactor = p.detourFactor or 1 }
        if a.OpenCap > 0 then
            ship.openCap, ship.rampDownSpeed, ship.driveDrag = a.OpenCap, a.RampDown, a.Drag
            ship.charge, ship.climbRate, ship.stationGap = p.driveCharge, a.DriveClimb, a.StationGap
        end
        local profileKey = table.concat({ a.MaxSpeed, a.Drag, a.OpenCap, a.RampDown, a.DriveClimb, a.DriveMin,
            a.StationGap }, ":")
        local fromHere = timesTo(scene, ship, a.DriveMin, a.X, a.Y, a.Z, places)
        local cargo, bad = cargoOf[index] or {}, badRocksOf[index] or {}
        local function room(item)
            local mass = masses[item] or 1
            if a.FreeMass < 0 or mass <= 0 then return math.huge end
            return floor(a.FreeMass / mass)
        end
        local big = (a.Size or 0) >= bigShipM
        local bulkFloor = big and min(bulkMinMass, bulkFill * max(a.Hold or 0, 0)) or 0
        ---Whether a load is one the ship takes: any for a small ship, bulk for a big one.
        local function bulk(item, quantity)
            return not big or quantity * (masses[item] or 1) > bulkFloor or quantity >= room(item)
        end
        ---Whether the ship can dock at a station at all: a big one needs a berth that takes it.
        local function docksAt(station)
            return not big or (station.Berths or 0) >= a.Size
        end
        ---Seconds the station's drones take to move a load to or from the ship (a big one, at a berth;
        ---a small one's port takes it at once).
        local function handling(item, quantity)
            return big and quantity * (masses[item] or 1) / berthRate or 0
        end
        local best = nil
        -- The captain's caution trait scales it: from a quarter (0) to one and three quarters (1).
        local wary = (has(a.Flags, Flag.Armed) and armedCaution or caution) * (0.25 + 1.5 * a.Caution)
        -- Weather is a risk to every hull, armed or not; the cautious weigh it more.
        local stormWary = stormRisk * (0.5 + a.Caution)
        local function risked(score, ...)
            return score / (1 + wary * dangerAlong(a.X, a.Y, a.Z, ...) + stormWary * stormAlong(a.X, a.Y, a.Z, ...))
        end
        -- An assigned ship works its project only: sales of what it carries and parking aside, a job
        -- counts when it is that project's contract, or a search for the ore it wants; its standing orders don't apply meanwhile.
        local project = a.Project or 0
        local allowed = project == 0 and JobPlanner.OrderKinds[a.Orders or 0] or nil
        local function consider(job)
            if job and allowed and not allowed[job.kind] then return end
            if job and project ~= 0 and job.kind ~= Kind.Sale and job.kind ~= Kind.Park and job.project ~= project then return end
            if job and (not best or job.score > best.score) then best = job end
        end

        -- A sale of what it carries, where it is bid for best; `aboard` adds up what the cargo would
        -- fetch, each item where it sells best.
        local aboard = 0
        for item, held in pairs(cargo) do
            local bestValue = 0
            if held > 0 then
                for _, bid in ipairs(bids[item] or {}) do
                    local place = placeOfStation(bid.Station)
                    local open = bid.Demand - claimed(claimKey("bid", bid.Station, item))
                    if place and open > 0 and not closedTo(a, stations[place]) and docksAt(stations[place]) then
                        local quantity = min(held, open)
                        bestValue = max(bestValue, bid.Price * quantity)
                        consider({ kind = Kind.Sale, item = item, quantity = quantity, destination = bid.Station,
                            sell = bid.Price,
                            score = bid.Price * quantity / (fromHere[place] + dock + handling(item, quantity)) })
                    end
                end
            end
            aboard = aboard + bestValue
        end

        -- A trade route, within its hold and credits.
        if has(a.Flags, Flag.Hold) then
            for _, offer in ipairs(trades) do
                local from, to = placeOfStation(offer.Source), placeOfStation(offer.Destination)
                if from and to and not closedTo(a, stations[from]) and not closedTo(a, stations[to])
                    and docksAt(stations[from]) and docksAt(stations[to]) then
                    local supply = offer.Supply - claimed(claimKey("ask", offer.Source, offer.Item))
                    local demand = offer.Demand - claimed(claimKey("bid", offer.Destination, offer.Item))
                    local quantity = min(supply, demand, room(offer.Item), floor(a.Balance / max(offer.Buy, 1e-6)))
                    local fee = mayTake(a, offer) and offer.ContractFee or 0
                    local profit = (offer.Sell + fee - offer.Buy) * quantity
                    if quantity > 0 and profit >= minProfit and bulk(offer.Item, quantity) then
                        local time = fromHere[from] + legs(ship, a.DriveMin, profileKey, from)[to] + 2 * dock
                            + 2 * handling(offer.Item, quantity)
                        consider({ kind = Kind.Trade, item = offer.Item, quantity = quantity, source = offer.Source,
                            destination = offer.Destination, buy = offer.Buy, sell = offer.Sell, fee = fee, project = offer.Project,
                            score = risked(profit / max(1, time), stations[from], stations[to]) })
                    end
                end
            end
        end

        local rate = max(a.MineRate or 0, 1e-6)

        -- A mining run, of the length miners make, counting what the station uses meanwhile as demand.
        -- An industry ship refines what it mines instead (below).
        if has(a.Flags, Flag.Laser) and not has(a.Flags, Flag.Refines) then
            for _, offer in ipairs(mining) do
                local rockPlace, station = placeOfRock(offer.Rock), placeOfStation(offer.Station)
                local avoidUntil = bad[offer.Rock]
                local known, sure, lookS = knownIn(a, offer)
                if known and rockPlace and station and claimed("miners:" .. offer.Rock) < maxMiners
                    and not (avoidUntil and now < avoidUntil) and not closedTo(a, stations[station])
                    and docksAt(stations[station]) then
                    local left = known - claimed(claimKey("rock", offer.Rock, offer.Item))
                    local load = min(room(offer.Item), max(1, floor(rate * miningRunS)))
                    local flightS = fromHere[rockPlace] + legs(ship, a.DriveMin, profileKey, rockPlace)[station] + lookS
                    local runS = flightS + load / rate
                    local demand = offer.Demand + floor(offer.UseRate * runS) - claimed(claimKey("bid", offer.Station, offer.Item))
                    local amount = min(left, demand, load)
                    local value = (offer.Sell + (mayTake(a, offer) and offer.ContractFee or 0)) * amount
                    if amount > 0 and value >= minProfit then
                        consider({ kind = Kind.Mining, item = offer.Item, quantity = amount, source = offer.Rock,
                            destination = offer.Station, sell = offer.Sell, project = offer.Project,
                            score = risked(sure * value / max(1, flightS + amount / rate + dock + handling(offer.Item, amount)),
                                places[rockPlace], stations[station]) })
                    end
                end
            end
        end

        -- A search: to a place over an ore field, to listen for rocks there. It counts on a run from
        -- there with the field's ore, in a share of the searches; so a captain goes looking when the rocks it
        -- knows are poor, far or taken. An industry ship leaves that to small ships.
        if has(a.Flags, Flag.Laser) and not has(a.Flags, Flag.Refines) then
            for _, search in ipairs(searches[a.Knower] or {}) do
                local place = placeOfRock(search.Place)
                if place and search.Project == project and claimed("search:" .. search.Place) < 1 then
                    for _, bid in ipairs(bids[search.Item] or {}) do
                        local station = placeOfStation(bid.Station)
                        if station and not closedTo(a, stations[station]) and docksAt(stations[station]) then
                            local amount = min(bid.Demand - claimed(claimKey("bid", bid.Station, search.Item)),
                                room(search.Item), max(1, floor(rate * miningRunS)))
                            local value = bid.Price * amount
                            if amount > 0 and value >= minProfit then
                                local time = fromHere[place] + legs(ship, a.DriveMin, profileKey, place)[station]
                                    + 2 * scanS + amount / rate + dock + handling(search.Item, amount)
                                consider({ kind = Kind.Search, item = search.Item, source = search.Place, project = search.Project,
                                    score = risked(searchShare * value / max(1, time), places[place], stations[station]) })
                            end
                        end
                    end
                end
            end
        end

        -- An industry ship's run: a rock's ore mined and refined on board as it flies, the material sold
        -- where it is bid for. The flight to the buyer and the refining overlap; the longer counts.
        -- It sets out with an empty hold: what it holds (a batch's material) it sells first.
        if has(a.Flags, Flag.Laser) and has(a.Flags, Flag.Refines) and next(cargo) == nil then
            local seen = {}
            for _, offer in ipairs(mining) do
                local recipe, rockPlace = refines[offer.Item], placeOfRock(offer.Rock)
                local key = offer.Rock .. ":" .. offer.Item
                local avoidUntil = bad[offer.Rock]
                local known, sure, lookS = knownIn(a, offer)
                if known and recipe and rockPlace and not seen[key] and claimed("miners:" .. offer.Rock) < maxMiners
                    and not (avoidUntil and now < avoidUntil) then
                    seen[key] = true
                    local left = known - claimed(claimKey("rock", offer.Rock, offer.Item))
                    local load = min(left, room(offer.Item), max(1, floor(rate * refineRunS)))
                    local toBuyer = legs(ship, a.DriveMin, profileKey, rockPlace)
                    for _, bid in ipairs(bids[recipe.Output] or {}) do
                        local station = placeOfStation(bid.Station)
                        if station and not closedTo(a, stations[station]) and docksAt(stations[station]) then
                            local open = bid.Demand - claimed(claimKey("bid", bid.Station, recipe.Output))
                            local ore = min(load, ceil(open / max(recipe.Ratio, 1e-6)))
                            local made = floor(ore * recipe.Ratio)
                            local refineS = ore * recipe.Seconds / max(1, a.Lines or 1)
                            local time = fromHere[rockPlace] + lookS + ore / rate + max(toBuyer[station], refineS) + dock
                                + handling(recipe.Output, made)
                            local value = bid.Price * made
                            if made > 0 and value >= minProfit then
                                consider({ kind = Kind.Mining, item = offer.Item, quantity = ore, source = offer.Rock,
                                    destination = bid.Station, sell = bid.Price,
                                    score = risked(sure * value / max(1, time), places[rockPlace], stations[station]) })
                            end
                        end
                    end
                end
            end
        end

        -- Salvage: a hold of scrap cut from a wreck (with the mining laser), sold where it is bid for.
        if has(a.Flags, Flag.Laser) then
            for _, offer in ipairs(salvage) do
                local wreckPlace, station = placeOfRock(offer.Wreck), placeOfStation(offer.Station)
                if wreckPlace and station and not closedTo(a, stations[station]) and docksAt(stations[station]) then
                    local left = offer.Left - claimed(claimKey("wreck", offer.Wreck, offer.Item))
                    local demand = offer.Demand - claimed(claimKey("bid", offer.Station, offer.Item))
                    local amount = min(left, demand, room(offer.Item), max(1, floor(salvageRate * miningRunS)))
                    local flightS = fromHere[wreckPlace] + legs(ship, a.DriveMin, profileKey, wreckPlace)[station]
                    local value = offer.Sell * amount
                    if amount > 0 and value >= minProfit then
                        consider({ kind = Kind.Salvage, item = offer.Item, quantity = amount, source = offer.Wreck,
                            destination = offer.Station, sell = offer.Sell,
                            score = risked(value / max(1, flightS + amount / salvageRate + dock + handling(offer.Item, amount)),
                                places[wreckPlace], stations[station]) })
                    end
                end
            end
        end

        -- Fighting: a raid for a marauder, while there is prey; else the security contracts it may take
        -- (an independent's ship too: a contract open to anyone not hostile).
        if has(a.Flags, Flag.Armed) then
            if has(a.Flags, Flag.Marauder) then
                local prey = victims[a.Faction] or 0
                -- A raider with a raid's worth of loot aboard sells it first (at its den, `Open`).
                if prey > 0 and aboard < raidValue and not has(a.Flags, Flag.Homeward) then
                    local place = raidPlaceFor(ship, a)
                    if place or #raidPlaces == 0 then
                        consider({ kind = Kind.Raid, source = place and place.Id, duration = raidS,
                            score = raidValue * min(1, prey / 3) / raidS })
                    end
                end
            else
                for _, offer in ipairs(patrols) do
                    local place = placeOfStation(offer.Station)
                    if place and mayTakeSecurity(a, offer) and claimed("patrol:" .. offer.Station) < offer.Slots then
                        consider({ kind = Kind.Patrol, destination = offer.Station, payout = offer.Payout,
                            project = offer.Project, duration = offer.Duration, score = offer.Payout / (fromHere[place] + offer.Duration) })
                    end
                end
                -- A defense or a sweep at a hotspot (Item 1: defense), or an escort of a ship (Item 2),
                -- whose contract it may take.
                for _, offer in ipairs(sweeps) do
                    local place = placeOfRock(offer.Spot)
                    if place and mayTakeSecurity(a, offer) and claimed("sweep:" .. offer.Spot) < offer.Slots then
                        consider({ kind = Kind.Sweep, source = offer.Spot, item = offer.Defense, payout = offer.Payout,
                            project = offer.Project, duration = offer.Duration, score = offer.Payout / (fromHere[place] + offer.Duration) })
                    end
                end
            end
        end

        -- Nothing pays: a ship out in space docks at the nearest station with a free port to wait (a big
        -- one, a free berth that takes it). A raider waits at home, its faction's nearest station: in a port,
        -- or beside it.
        if not best and has(a.Flags, Flag.InSpace) then
            local nearest, nearestTime = nil, math.huge
            if has(a.Flags, Flag.Marauder) and has(a.Flags, Flag.Armed) then
                for place, station in ipairs(stations) do
                    if a.Faction ~= 0 and station.Faction == a.Faction and fromHere[place] < nearestTime then
                        nearest, nearestTime = station, fromHere[place]
                    end
                end
                if nearest then best = { kind = Kind.Park, destination = nearest.Id, score = 0 } end
            end
        end
        if not best and has(a.Flags, Flag.InSpace) then
            local nearest, nearestTime = nil, math.huge
            for place, station in ipairs(stations) do
                local free = big and (station.FreeBerth or 0) >= a.Size or not big and station.Ports > 0
                if free and fromHere[place] < nearestTime then nearest, nearestTime = station, fromHere[place] end
            end
            if nearest then best = { kind = Kind.Park, destination = nearest.Id, score = 0 } end
        end

        -- What it takes counts against the next agents.
        if best then
            if best.kind == Kind.Sale then
                addClaim(claimKey("bid", best.destination, best.item), best.quantity)
            elseif best.kind == Kind.Trade then
                addClaim(claimKey("ask", best.source, best.item), best.quantity)
                addClaim(claimKey("bid", best.destination, best.item), best.quantity)
            elseif best.kind == Kind.Mining then
                addClaim(claimKey("rock", best.source, best.item), best.quantity)
                addClaim("miners:" .. best.source, 1)
                addClaim(claimKey("bid", best.destination, best.item), best.quantity)
            elseif best.kind == Kind.Search then
                addClaim("search:" .. best.source, 1)
            elseif best.kind == Kind.Salvage then
                addClaim(claimKey("wreck", best.source, best.item), best.quantity)
                addClaim(claimKey("bid", best.destination, best.item), best.quantity)
            elseif best.kind == Kind.Patrol then
                addClaim("patrol:" .. best.destination, 1)
            elseif best.kind == Kind.Sweep then
                addClaim("sweep:" .. best.source, 1)
            elseif best.kind == Kind.Raid and best.source then
                addClaim("raid:" .. best.source, 1)
            end
        end
        local base = (index - 1) * R.Stride
        local job = best or { kind = Kind.None, score = 0 }
        results[base + R.Agent + 1] = a.Id
        results[base + R.Kind + 1] = job.kind
        results[base + R.Item + 1] = job.item or 0
        results[base + R.Quantity + 1] = job.quantity or 0
        results[base + R.Source + 1] = job.source or 0
        results[base + R.Destination + 1] = job.destination or 0
        results[base + R.Buy + 1] = job.buy or 0
        results[base + R.Sell + 1] = job.sell or 0
        results[base + R.Payout + 1] = job.payout or 0
        results[base + R.Duration + 1] = job.duration or 0
        results[base + R.Score + 1] = job.score or 0
        results[base + R.Fee + 1] = job.fee or 0
        if checkpoint then checkpoint() end
    end
    return results
end

return JobPlanner

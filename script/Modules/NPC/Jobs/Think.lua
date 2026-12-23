local Factions = require("Modules.NPC.Factions")
local StarHazard = require("Modules.Exploration.Managers.StarHazard")
local Patrolling = require("Modules.NPC.Jobs.Patrolling")
local Marauding = require("Modules.NPC.Jobs.Marauding")
local Transport = require("Modules.NPC.Jobs.Transport")
local Escort = require("Modules.NPC.Jobs.Escort")
local Mining = require("Modules.NPC.Jobs.Mining")
local Work = require("Modules.NPC.Jobs.Work")
local Pillage = require("Modules.NPC.Jobs.Pillage")
local PlayerWorker = require("Modules.NPC.Jobs.PlayerWorker")
local PlayerForces = require("Modules.Economy.Managers.PlayerForces")
local Actions = require("Modules.NPC.Actions")
local Loaded = require("Shared.Helpers.Loaded")

--- Give an idle pilot its next job (Legacy Actions/Think and CriminalThink,
--- without the economy: they weighed job payouts; here each role has its
--- trade). Security patrols the stations and gates; pirates maraud near the
--- gates and belts; traders haul between stations, pirate merchants between
--- hideouts; workers fly in to a station and work a shift, which is what
--- keeps its factory floor running; a guard escorts its charge, and one whose
--- charge is gone takes on an unguarded hauler of its faction, or patrols.
local Think = {}

--- A random reordering of a list (in place on a fresh list).
---@generic T: NpcPoint|TransportStop
---@param rng RNG
---@param list T[]
---@return T[]
local function shuffled(rng, list)
    for i = #list, 2, -1 do
        local j = rng:getInt(1, i)
        local tmp = list[i]
        list[i] = list[j]
        list[j] = tmp
    end
    return list
end

--- A patrol's round: a point off each station (outside it: its centre can't
--- be reached, and a ship sent there circles it at full speed) and each gate.
---@param places SystemPlaces
---@return NpcPoint[]
local function patrolNodes(places)
    ---@type NpcPoint[]
    local nodes = {}
    local docks = places.docks or {}
    for index, dock in ipairs(docks) do
        local p = dock.position
        if p and not dock.hideout then
            local a = index * 2.39996
            local r = math.max((dock.radius or 0.5) * 6.0 + 3.0, 6.0)
            nodes[#nodes + 1] = { x = p.x + math.cos(a) * r, y = p.y, z = p.z + math.sin(a) * r }
        end
    end
    if #docks == 0 then
        for _, p in ipairs(places.stations) do nodes[#nodes + 1] = { x = p.x + 6.0, y = p.y, z = p.z } end
    end
    for index, gate in ipairs(places.gates) do
        local p = gate.position
        local a = index * 1.7
        nodes[#nodes + 1] = { x = p.x + math.cos(a) * 4.0, y = p.y, z = p.z + math.sin(a) * 4.0 }
    end
    if #nodes == 0 then
        for _, p in ipairs(places.pointsOfInterest) do nodes[#nodes + 1] = p end
    end
    return nodes
end

---@class (exact) TradeRouteCandidate
---@field srcDock StationDock
---@field dstDock StationDock
---@field id integer
---@field name string
---@field srcPrice number
---@field srcUnits integer
---@field maxUnits integer|nil
---@field fromOrderBook boolean
---@field score number

--- One of the system's gates that is lit, at random; nil when there is none.
---@param ctx NpcSystem
---@return JumpGatePlacement|nil
local function pickGate(ctx)
    local gates = ctx.openGates and ctx:openGates() or ctx.places.gates
    return #gates > 0 and gates[ctx.rng:getInt(1, #gates)] or nil
end

--- Pick a real profitable (or Attrition-urgent) cargo run between two stations
--- in the current system. Returns `{ srcStop, dstStop, label }` or nil.
---@param _npc NpcRecord
---@param ctx NpcSystem
---@param docks StationDock[]
---@return TransportStop[]|nil stops, string|nil label
local function pickTradeRoute(_npc, ctx, docks)
    if #docks < 2 then return nil end
    local StationTradeSystem = require("Modules.Economy.Systems.StationTradeSystem")
    local MarketSystem = require("Modules.Economy.Systems.MarketSystem")
    local Attrition = Loaded.get("Modules.Economy.Managers.Attrition")
    local Economy = require("Modules.Economy.Components")

    ---@type TradeRouteCandidate[]
    local candidates = {}

    ---@param srcDock StationDock
    ---@param id integer
    ---@param itemName string|nil
    ---@param srcPrice number
    ---@param srcUnits integer
    ---@param fromOrderBook boolean
    local function considerDestinations(srcDock, id, itemName, srcPrice, srcUnits, fromOrderBook)
        for _, dstDock in ipairs(docks) do
            local dst = dstDock.entity
            if dstDock ~= srcDock and dst and dst:isValid() and not dstDock.hideout then
                ---@type number|nil, number, integer|nil
                local dstPrice, urgent, maxUnits = nil, 0, nil

                -- Check player buy orders on ANY station or outpost first
                local demand, bestBid = MarketSystem:playerBestBid(dst, id, srcPrice * 1.05)
                if demand >= 1 and bestBid then
                    dstPrice = bestBid
                    maxUnits = demand
                    urgent = 0.25
                end

                -- Otherwise (or if station pays even more / has urgent shortage), check NPC station trade
                if not dstDock.outpost and StationTradeSystem:trades(dst, id) then
                    local stPrice = StationTradeSystem:basePrice(dst, id)
                    local stUrgent, stMax = 0, nil
                    local wanted = Attrition and Attrition:wanted(dst, id) or 0
                    if wanted > 0 then
                        stUrgent = 0.65
                        stMax = wanted
                    else
                        local dstTarget = StationTradeSystem:targetStock(dst, id)
                        local dstStock = dst:get(Economy.Stock)
                        local dstHeld = dstStock and dstStock:count(id) or 0
                        if dstHeld < dstTarget * 0.65 then
                            stUrgent = 0.20
                            stMax = math.max(1, math.floor(dstTarget - dstHeld))
                        end
                    end
                    if not dstPrice or (stPrice + stUrgent * srcPrice) > (dstPrice + urgent * srcPrice) then
                        dstPrice, urgent, maxUnits = stPrice, stUrgent, stMax
                    end
                end

                if dstPrice then
                    local margin = (dstPrice - srcPrice) / math.max(1, srcPrice)
                    local score = margin + urgent + (fromOrderBook and 0.15 or 0)
                    if score >= 0.10 then
                        candidates[#candidates + 1] = {
                            srcDock = srcDock,
                            dstDock = dstDock,
                            id = id,
                            name = itemName or "cargo",
                            srcPrice = srcPrice,
                            srcUnits = srcUnits,
                            maxUnits = maxUnits,
                            fromOrderBook = fromOrderBook,
                            score = score,
                        }
                    end
                end
            end
        end
    end

    for _, srcDock in ipairs(docks) do
        local src = srcDock.entity
        if src and src:isValid() and not srcDock.hideout then
            -- 1. NPC station surplus stock
            if not srcDock.outpost then
                for _, row in ipairs(StationTradeSystem:listing(src)) do
                    local id = row.item.id
                    local target = StationTradeSystem:targetStock(src, id)
                    if row.units >= 2 and target > 0 and row.units >= target * 0.30 and row.value > 0 then
                        considerDestinations(srcDock, id, row.item.displayName, row.value, row.units, false)
                    end
                end
            end
            -- 2. Player sell listings on any station or outpost order book
            if srcDock.key then
                for _, listing in ipairs(MarketSystem:playerListings(src)) do
                    considerDestinations(srcDock, listing.itemId, listing.name, listing.price, listing.units, true)
                end
            end
        end
    end

    if #candidates == 0 then return nil end
    table.sort(candidates, function(a, b) return a.score > b.score end)
    -- Pick among the top 3 routes so traders spread across distinct shortages
    local topN = math.min(3, #candidates)
    local pick = candidates[ctx.rng:getInt(1, topN)]
    local budget = ctx.rng:getUniformRange(2500, 6500)
    local affordable = math.max(1, math.floor(budget / math.max(1, pick.srcPrice)))
    local spare = pick.fromOrderBook and pick.srcUnits or math.max(1, math.floor(pick.srcUnits * 0.35))
    local qty = math.min(affordable, spare)
    if pick.maxUnits then qty = math.min(qty, math.max(1, pick.maxUnits)) end
    qty = math.max(1, qty)
    return {
        {
            dock = pick.srcDock,
            load = { {
                id = pick.id,
                units = qty,
                fromOrderBook = pick.fromOrderBook,
                maxPrice = pick.fromOrderBook and math.ceil(pick.srcPrice * 1.05) or nil,
            } },
        },
        { dock = pick.dstDock, deliver = { { id = pick.id, units = qty } } },
    }, "Hauling " .. pick.name
end

--- Build a high-stakes cross-gate blockade run for a `blockadeRunner`:
--- arrives from a Jump Gate with real scarce/Attrition-wanted goods in its
--- manifest, dashes to the most starved lawful station to deliver them,
--- loads discounted frontier raw materials (or surplus) for the return leg,
--- and streaks back out through a Jump Gate.
---@param npc NpcRecord
---@param ctx NpcSystem
---@param docks StationDock[]
---@return NpcAction|nil
local function blockadeRunJob(npc, ctx, docks)
    local rng = ctx.rng
    local StationTradeSystem = require("Modules.Economy.Systems.StationTradeSystem")
    local Attrition = Loaded.get("Modules.Economy.Managers.Attrition")
    local Economy = require("Modules.Economy.Components")
    local Items = require("Shared.Registries.Items")

    ---@type StationDock[]
    local lawful = {}
    for _, dock in ipairs(docks) do
        if dock.entity and dock.entity:isValid() and not dock.hideout and not dock.outpost then
            lawful[#lawful + 1] = dock
        end
    end
    if #lawful == 0 then return nil end

    -- Find the highest-need inbound delivery target across lawful stations
    local bestDst, bestInId, bestInName, bestInQty, bestInScore = nil, nil, nil, 0, -math.huge
    for _, dock in ipairs(lawful) do
        local st = dock.entity
        local stock = st:get(Economy.Stock)
        for _, row in ipairs(StationTradeSystem:listing(st)) do
            local def = row.item
            local g = def.group
            if g == "Module" or g == "Weapon" or g == "Refined Materials" or g == "Consumable" then
                local id = def.id
                local eq = def.startEquilibriumPrice or Config.game.trade.defaultPrice
                ---@type integer
                local wanted = Attrition and Attrition:wanted(st, id) or 0
                local target = StationTradeSystem:targetStock(st, id)
                local held = stock and stock:count(id) or 0
                local deficit = math.max(0, math.floor(target - held))
                if wanted > 0 or deficit >= 2 then
                    local priceRatio = row.value / math.max(1, eq)
                    local score = priceRatio + (wanted > 0 and 2.5 or 0) + (deficit / math.max(1, target))
                    if score > bestInScore then
                        local budget = rng:getUniformRange(8000, 16000)
                        local baseQty = math.max(1, math.floor(budget / math.max(1, eq)))
                        local capQty = wanted > 0 and math.max(wanted, 4) or math.max(2, deficit)
                        local qty = math.min(baseQty, capQty)
                        bestDst, bestInId, bestInName, bestInQty, bestInScore = dock, id, def.displayName or "supplies", qty, score
                    end
                end
            end
        end
    end

    if not bestDst then
        bestDst = lawful[rng:getInt(1, #lawful)]
        local fallback = Items:getByName("Steel") or Items:getByName("Energy Cell")
        if fallback then
            bestInId, bestInName, bestInQty = fallback.id, fallback.displayName, 25
        end
    end

    -- Put the inbound delivery goods into npc.manifest so intercepting pirates
    -- (or an outlaw player) actually loot the runner's real shipment!
    local stop = { dock = bestDst }
    if bestInId and bestInQty > 0 then
        npc.manifest = { { id = bestInId, units = bestInQty } }
        stop.deliver = { { id = bestInId, units = bestInQty } }
    end

    -- Return leg: load cheap frontier raw materials or surplus goods to carry back through the gate
    local st = bestDst.entity
    local bestOutId, bestOutQty, bestOutScore = nil, 0, -math.huge
    for _, row in ipairs(StationTradeSystem:listing(st)) do
        local def = row.item
        local target = StationTradeSystem:targetStock(st, def.id)
        if def.id ~= bestInId and row.units >= 4 and target > 0 and row.units >= target * 0.45 then
            local eq = def.startEquilibriumPrice or Config.game.trade.defaultPrice
            local cheapness = eq / math.max(1, row.value)
            local isFrontierRaw = (def.group == "Ore" or def.group == "Raw Materials" or def.group == "Gases")
            local score = cheapness + (isFrontierRaw and 0.6 or 0)
            if score > bestOutScore then
                local budget = rng:getUniformRange(5000, 11000)
                local qty = math.min(math.floor(row.units * 0.35), math.max(1, math.floor(budget / math.max(1, row.value))))
                if qty >= 1 then
                    bestOutId, bestOutQty, bestOutScore = def.id, qty, score
                end
            end
        end
    end
    if bestOutId and bestOutQty > 0 then
        stop.load = { { id = bestOutId, units = bestOutQty } }
    end

    local exitGate = pickGate(ctx)
    local label = bestInName and ("Blockade run: " .. bestInName) or "Blockade running"
    return Transport({ stop }, exitGate, label)
end

--- An export run (Freight): load a station's surplus, out through a gate
--- with it. Nil when no station has one, or the system has no gate.
---@param ctx NpcSystem
---@param docks StationDock[] the stations it may dock at
---@return NpcAction|nil
local function exportJob(ctx, docks)
    local places, rng = ctx.places, ctx.rng
    if #places.gates == 0 then return nil end
    local Freight = require("Modules.Economy.Managers.Freight")
    ---@type Entity[]
    local stations = {}
    ---@type table<Entity, StationDock>
    local dockOf = {}
    for _, dock in ipairs(docks) do
        if not dock.outpost and not dock.hideout and dock.entity:isValid() then
            stations[#stations + 1] = dock.entity
            dockOf[dock.entity] = dock
        end
    end
    local station, orders = Freight.exportRun(stations, rng)
    if not station or not orders then return nil end
    local dock = dockOf[station --[[@as Entity]]]
    if not dock then return nil end
    local gate = pickGate(ctx)
    if not gate then return nil end
    return Transport({ { dock = dock, load = orders } }, gate, "Exporting goods")
end

--- A run with real goods: a station's surplus out through a gate
--- (Freight), or a profitable run between the system's stations
--- (`pickTradeRoute`, now and then on out through a gate) -- the export
--- first when `exportFirst`, else when there is no run inside. Nil when
--- there is neither.
---@param npc NpcRecord
---@param ctx NpcSystem
---@param docks StationDock[] the stations it may dock at
---@param exportFirst boolean
---@return NpcAction|nil
local function freightJob(npc, ctx, docks, exportFirst)
    local rng = ctx.rng
    local exportRun = exportJob(ctx, docks)
    if exportRun and exportFirst then return exportRun end
    local route, label = pickTradeRoute(npc, ctx, docks)
    if route then
        local exitGate = rng:getUniform() < 0.35 and pickGate(ctx) or nil
        return Transport(route, exitGate, label)
    end
    return exportRun
end

--- A miner whose stations want no more ore hauls (an export out through a
--- gate first: it may well go on to mine elsewhere), or leaves for a system
--- that wants its ore (its place is filled by whoever the system needs,
--- NpcSystem:replenishOne). Pirate miners wait: the hideout is their market.
---@param npc NpcRecord
---@param ctx NpcSystem
---@return NpcAction
local function minerHaulJob(npc, ctx)
    if not Factions.isPirate(npc.faction) then
        ---@type StationDock[]
        local dockable = {}
        for _, dock in ipairs(ctx.places.docks or {}) do
            if ctx:canDock(npc, dock) and not dock.outpost then dockable[#dockable + 1] = dock end
        end
        local run = freightJob(npc, ctx, dockable, true)
        if run then return run end
        local gate = pickGate(ctx)
        if gate then return Actions.LeaveSystem(gate) end
    end
    return Actions.Wait(ctx.rng:getUniformRange(20, 40), "Standing by")
end

--- A hauler's run: two stops of its kind, and maybe out through a gate.
---@param npc NpcRecord
---@param ctx NpcSystem
---@return NpcAction|nil
local function transportJob(npc, ctx)
    local places, rng, stats = ctx.places, ctx.rng, npc.pilot.stats
    ---@type (NpcPoint|TransportStop)[]
    local pool = {}
    ---@type TransportStop|nil
    local hideout
    if stats.stops == "blockade" then
        ---@type StationDock[]
        local dockable = {}
        for _, dock in ipairs(places.docks or {}) do
            if ctx:canDock(npc, dock) then dockable[#dockable + 1] = dock end
        end
        local run = blockadeRunJob(npc, ctx, dockable)
        if run then return run end
    elseif stats.stops == "hideouts" then
        local Attrition = require("Modules.Economy.Managers.Attrition")
        local Manifests = require("Modules.Economy.Managers.Manifests")
        local now = (ctx.game and ctx.game.simTime) or 0
        ---@type StationDock|nil
        local hideoutDock
        for _, dock in ipairs(places.docks or {}) do
            if dock.hideout and ctx:canDock(npc, dock) then hideoutDock = dock break end
        end
        local ready = hideoutDock ~= nil and Attrition:canResupply(hideoutDock.entity, now)
        -- A new load of parts for each run (it came in from outside); when the
        -- hideout is ready for resupply, fenced plunder scales up the load.
        if not npc.manifest or #npc.manifest == 0 then
            local bonus, subsidy = 0, 0
            if ready and hideoutDock then
                bonus, subsidy = Manifests.plunderBonus(hideoutDock.entity)
            end
            npc.manifest = Manifests.roll(npc.role, rng, bonus)
            npc.plunderSubsidy = subsidy > 0 and subsidy or nil
        end
        for _, gate in ipairs(places.gates) do pool[#pool + 1] = gate.position end
        for _, p in ipairs(places.pointsOfInterest) do pool[#pool + 1] = p end
        -- Only call at the hideout when its per-hideout resupply cooldown is ready
        if ready and hideoutDock then hideout = { dock = hideoutDock } end
    else
        -- Stations it may dock at; try a real profit/shortage trade route first
        ---@type StationDock[]
        local dockable = {}
        for _, dock in ipairs(places.docks or {}) do
            if ctx:canDock(npc, dock) then
                dockable[#dockable + 1] = dock
                pool[#pool + 1] = { dock = dock }
            end
        end
        -- Just in through a gate with an import run: deliver it first
        local import = npc.importRun
        npc.importRun = nil
        if import and ctx:canDock(npc, import.dock) then
            return Transport({ { dock = import.dock, deliver = import.orders } }, nil, "Importing goods")
        end
        local run = freightJob(npc, ctx, dockable, rng:getUniform() < Config.game.freight.exportChance)
        if run then return run end
        if #pool == 0 then
            for _, p in ipairs(places.stations) do pool[#pool + 1] = p end
        end
        if #pool == 0 then
            for _, p in ipairs(places.pointsOfInterest) do pool[#pool + 1] = p end
        end
    end
    local stops = shuffled(rng, pool)
    while #stops > (hideout and 1 or 2) do table.remove(stops) end
    if hideout then table.insert(stops, rng:getInt(1, #stops + 1), hideout) end
    local exitGate = rng:getUniform() < 0.5 and pickGate(ctx) or nil
    if #stops == 0 and not exitGate then return nil end
    return Transport(stops, exitGate, stats.stops == "hideouts" and "Smuggling" or "Hauling cargo")
end

--- A place among the rocks of one of the system's belts or rings (a real
--- rock's position), or nil.
---@param places SystemPlaces
---@param rng RNG
---@return { x: number, y: number, z: number }|nil
function Think.lurkSpot(places, rng)
    local CelestialComponents = require("Modules.CelestialObjects.Components")
    local CoreComponents = require("Modules.Core.Components")
    local PhysicsComponents = require("Modules.Physics.Components")
    local belts = places.belts or {}
    if #belts == 0 then return nil end
    for _ = 1, 3 do
        local belt = belts[rng:getInt(1, #belts)]
        local cmp = belt and belt:isValid() and belt:get(CelestialComponents.AsteroidBelt)
        local rocks = cmp and cmp:getAsteroidData()
        if rocks and #rocks > 0 then
            local a = rocks[rng:getInt(1, #rocks)]
            if a and a.px then
                -- Ring asteroid positions are relative to the parent planet's origin
                local origin = belt
                local parentCmp = belt:get(CoreComponents.Parent)
                if parentCmp then
                    local p = parentCmp:getParent()
                    if p and p:get(PhysicsComponents.Transform) then origin = p end
                end
                local t = origin:get(PhysicsComponents.Transform)
                local pos = t and t:getPos()
                if pos then
                    return { x = pos.x + a.px, y = pos.y + a.py, z = pos.z + a.pz }
                end
                return { x = a.px, y = a.py, z = a.pz }
            end
        end
    end
    return nil
end

---@param npc NpcRecord NpcSystem's record
---@param ctx NpcSystem
---@return NpcAction|nil job an NPC action, nil to stay idle
function Think.chooseJob(npc, ctx)
    local places, rng = ctx.places, ctx.rng

    -- Player-hired industrial & economic crew (miners, traders, station crew, harvesters)
    if npc.unit and not PlayerForces.isCombat(npc.unit.kind) then
        return PlayerWorker(npc, ctx)
    end

    -- Direct tactical orders from the Fleet Order Wheel (hold / focus attack)
    if npc.holdPosition then
        return Actions.Wait(2.0)
    end
    if npc.combatTarget then
        if npc.combatTarget:isValid() then
            return Actions.Attack(npc.combatTarget)
        end
        npc.combatTarget = nil
    end

    -- The player's combat ships & live PlayerArmy warships: dynamic escort
    -- (player or ward crew) or patrol/guard round around bases and system points
    if npc.assignment then
        if npc.assignment.escort then
            local charge = npc.assignment.escort()
            if charge and ctx:isGuarding(charge) then
                return Escort(charge, npc.assignment.slot or npc.slot or { x = 0.45, y = 0.08, z = 0.35 })
            end
        end
        local nodes = npc.assignment.nodes and npc.assignment.nodes() or {}
        return #nodes > 0 and Patrolling(nodes) or nil
    end

    -- Plunder aboard: home to the hideout with it first
    if npc.plunder and #npc.plunder > 0 then
        for _, dock in ipairs(places.docks or {}) do
            if dock.hideout and ctx:canDock(npc, dock) then return Pillage(dock) end
        end
    end

    -- A guard: its charge, or a new one
    if npc.isGuard then
        if not ctx:isGuarding(npc.charge) then
            npc.charge = ctx:findUnguarded(npc)
            if npc.charge then ctx:assignGuard(npc, npc.charge) end
        end
        if npc.charge then
            return Escort(npc.charge, npc.slot)
        end
        if npc.role == "mercenary" then
            local nodes = patrolNodes(places)
            return #nodes > 0 and Patrolling(shuffled(rng, nodes)) or nil
        end
        npc.isGuard = false -- a pirate with nothing to guard goes marauding
    end

    local stats = npc.pilot.stats
    if stats.job == "lunar" then
        -- A Bakunawa anchored off its moon holds its post
        return Actions.Wait(60, "Lance on the surface")
    elseif stats.job == "mine" then
        -- Mining while a station wants the ore, or there is a rift to rake
        -- for one; hauling when neither
        if next(ctx:oreWanted(npc)) == nil and not ctx:riftWork(npc) then return minerHaulJob(npc, ctx) end
        return Mining(npc, ctx)
    elseif stats.job == "work" then
        return Work(npc, ctx)
    elseif npc.faction == Factions.Vesperate then
        return require("Modules.NPC.Proctors").job()
    elseif npc.role == "security" then
        local nodes = patrolNodes(places)
        return #nodes > 0 and Patrolling(shuffled(rng, nodes)) or nil
    elseif not stats.gunship then
        return transportJob(npc, ctx)
    else
        -- Pirates often lie in wait inside an asteroid field, among the
        -- rocks, where their signature is lost in the clutter (NpcSystem:
        -- loudness); the rest of the time at the gates and the planets
        npc.lurkSpot = nil
        if Factions.isPirate(npc.faction) and rng:getUniform() < 0.6 then
            local spot = Think.lurkSpot(places, rng)
            if spot then
                spot = StarHazard.keepOut(ctx.game, spot)
                npc.lurkSpot = spot
                return Marauding(spot, 1.2)
            end
        end
        ---@type NpcPoint[]
        local grounds = {}
        for _, gate in ipairs(places.gates) do grounds[#grounds + 1] = gate.position end
        for _, p in ipairs(places.pointsOfInterest) do grounds[#grounds + 1] = p end
        if #grounds == 0 then return nil end
        return Marauding(StarHazard.keepOut(ctx.game, grounds[rng:getInt(1, #grounds)]), 2.5)
    end
end

return Think

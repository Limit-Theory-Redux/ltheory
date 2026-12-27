-- Economy simulation testbed: the game's star system and its planned economy (as Testbeds/EconomyGame),
-- run as fast as the machine allows for simulated hours, with no 3D rendering: a top-down map of the
-- system (planets, stations by faction, ships by what they do) and charts of the economy over time
-- (average prices, stock, agents by state, credits), from an `EconomySampler`. The simulation steps at
-- a fixed 0.05 s (`Application.fixedSimStepS`) as many times a frame as keep a frame near
-- `FRAME_TARGET_S`.
--
--   LTHEORY_BACKGROUND=1 LTHEORY_ECONOMY_HOURS=4 LTHEORY_ECONOMY_LOG=economy.csv \
--       ./bin/ltr.exe Testbeds/EconomySim
--
-- Environment (all optional; and those of Testbeds/EconomyGame: SEED, SHIPS):
--   LTHEORY_ECONOMY_HOURS  simulated hours to run, then quit with a summary (default: until closed)
--   LTHEORY_ECONOMY_LOG    a CSV file for every sample (`time,kind,name,key,value`) and the summary
--   LTHEORY_ECONOMY_SAMPLE simulated seconds between samples (default 60)
--   LTHEORY_ECONOMY_DESTROY a station's hull destroyed at a simulated time, as "<name>@<seconds>"
--                          (e.g. "Foundry 1@3600"), to see the economy go on without it
--   LTHEORY_ECONOMY_FAST   1: at the end, runs the same plan in the fast simulation (`Shared/Sim/SystemSim`)
--                          and logs both side by side
-- Design: doc/script/economy-sim.md

local Registry          = require('Core.ECS.Registry')
local Entity            = require('Core.ECS.Entity')
local DrawEx            = require('UI.DrawEx')
local PhysicsComponents = require('Modules.Physics.Components')
local CelestialComponents = require('Modules.CelestialObjects.Components')
local Economy           = require('Modules.Economy.Components')
local Factions          = require('Modules.Factions.Components')
local FactionManager    = require('Modules.Factions.Managers.FactionManager')
local PeopleManager     = require('Modules.People.Managers.PeopleManager')
local DockingSystem     = require('Modules.Docking.Systems.DockingSystem')
local MarketplaceSystem = require('Modules.Economy.Systems.MarketplaceSystem')
local SpawnerSystem     = require('Modules.Spawning.Systems.SpawnerSystem')
local EconomySampler    = require('Modules.Economy.Managers.EconomySampler')
local EconomyGame       = require('States.App.Tests.Testbeds.EconomyGame')
local MiningEffectsSystem = require('Modules.Economy.Systems.MiningEffectsSystem')

---@class EconomySimTestbed: EconomyGameTestbed
local EconomySim = Subclass("EconomySimTestbed", EconomyGame)

local SIM_STEP_S = tonumber(os.getenv('LTHEORY_ECONOMY_STEP')) or 0.05
-- Every ship as data (`DormantShipSystem`): no ship is flown in the physics scene.
local ALL_VIRTUAL = os.getenv('LTHEORY_ECONOMY_VIRTUAL') == "1"
-- Real seconds a frame aims at: the steps a frame adapt to it.
local FRAME_TARGET_S = 0.15
local MAX_STEPS = 2000
local HOURS = tonumber(os.getenv('LTHEORY_ECONOMY_HOURS'))
local FONT = 'Unageo-Medium'
-- The map's ship trails: a point every this many simulated seconds, and this many points.
local TRAIL_EVERY_S = 60
local TRAIL_POINTS = 20

-- Ship colours by what the agent does.
local STATE_COLORS = {
    Idle = Color(0.5, 0.5, 0.5, 1), Waiting = Color(0.5, 0.5, 0.5, 1), Undocking = Color(0.4, 0.6, 1, 1),
    DockingToBuy = Color(0.3, 0.9, 0.4, 1), Buying = Color(0.3, 0.9, 0.4, 1),
    DockingToSell = Color(0.6, 1, 0.5, 1), Selling = Color(0.6, 1, 0.5, 1),
    FlyingToMine = Color(1, 0.65, 0.2, 1), Mining = Color(1, 0.55, 0.1, 1), Fighting = Color(1, 0.25, 0.2, 1),
    FlyingToHandOver = Color(1, 0.65, 0.2, 1), FlyingHome = Color(0.5, 0.5, 0.5, 1),
}
-- Line colours for chart series, in turn.
local SERIES_COLORS = {
    Color(0.35, 0.7, 1, 1), Color(1, 0.7, 0.25, 1), Color(0.45, 0.95, 0.5, 1), Color(0.9, 0.45, 1, 1),
    Color(1, 0.4, 0.4, 1), Color(0.4, 1, 0.95, 1), Color(1, 1, 0.5, 1), Color(0.7, 0.7, 0.7, 1),
}

local stateNames = nil
---@param state integer
---@return string
local function stateName(state)
    if not stateNames then
        stateNames = {}
        for name, value in pairs(Enums.EconomyAgentState) do stateNames[value] = name end
    end
    return stateNames[state] or "Idle"
end

function EconomySim:onInit()
    EconomyGame.onInit(self)
    -- Nothing is drawn in 3D: effects nobody sees aren't made.
    MiningEffectsSystem.enabled = false
    if ALL_VIRTUAL then
        local Dormant = require('Modules.Presence').DormantShips
        Dormant.sleepRange, Dormant.wakeRange = 0, -1
    end
    self.fixedSimStepS = SIM_STEP_S
    self.simStepsPerFrame = 20
    self.sampler = EconomySampler({
        intervalS = tonumber(os.getenv('LTHEORY_ECONOMY_SAMPLE')) or 60,
        csvPath = os.getenv('LTHEORY_ECONOMY_LOG'),
    })
    self.realClock = TimeStamp.Now()
    self.lastFrameAt = nil
    self.simAtLastFrame = 0
    self.speed = 0
end

---@param data EventData
function EconomySim:onPreSim(data)
    EconomyGame.onPreSim(self, data)
    if not self.playerShip then return end
    local now = MarketplaceSystem:now()
    local samples = self.sampler.samples
    self.sampler:update(now)
    if self.sampler.samples ~= samples then
        Log.Info("EconomySim: %.0f s simulated, x%.1f real time, %d steps a frame", now, self.speed, self.simStepsPerFrame)
        self:reportStuck(now)
        self:countBulk()
    end
    self:destroyDue(now)
    if HOURS and now >= HOURS * 3600 and not self.finished then
        self.finished = true
        local b = self.bulk
        if b then
            Log.Info("EconomySim: bulk trades (over a light hold, %.0f mass) on the board in %d of %d samples, "
                .. "%d offers of %d in all, the largest %.0f mass", b.floor, b.samplesWith, b.samples, b.offers,
                b.trades, b.largest)
        end
        local r = require('Modules.Economy.Managers.OnboardRefining').totals
        local industry = 0
        for _, agent in ipairs(SpawnerSystem:getAgents()) do
            if agent.kind == "IndustryShip" and Registry:hasEntity(agent.entity) then industry = industry + 1 end
        end
        Log.Info("EconomySim: %d industry ships, %d batches refined into %d units, %d hand-overs of %d ore for %d",
            industry, r.batches, r.made, r.handOvers, r.fedOre, r.fedPaid)
        self.sampler:finish()
        if os.getenv('LTHEORY_ECONOMY_FAST') == "1" then self:compareFast(HOURS) end
        self:quit()
    end
end

---Runs the system's plan for as many hours in the fast simulation, from a few seeds, and logs what came of it next
---to what the game came to.
---@param hours number
function EconomySim:compareFast(hours)
    local SystemSim = require('Shared.Sim.SystemSim')
    local layout = nil
    for _, cmp in Registry:view(require('Modules.Spawning.Components').EconomyLayout) do layout = cmp:getLayout() end
    if not layout then return end
    local fast = { trips = 0, running = 0, haulers = 0, miners = 0, stations = 0, treasury = 0 }
    local clock, seeds = os.clock(), 8
    for seed = 1, seeds do
        local s = SystemSim(SystemSim.specOf(layout, seed)):run(hours * 3600):summary()
        fast.trips, fast.running = fast.trips + s.trips / seeds, fast.running + s.running / seeds
        fast.haulers = fast.haulers + (s.ships.Hauler or 0) / seeds
        fast.miners = fast.miners + (s.ships.Miner or 0) / seeds
        fast.stations, fast.treasury = fast.stations + s.stationCredits / seeds, fast.treasury + s.treasury / seeds
    end
    local ms = (os.clock() - clock) * 1000 / seeds
    local live = self.sampler.last
    local time = live.productionTime
    local all = time.running + time.stocked + time.starved + time.blocked
    Log.Info("EconomySim: game | trips %d, running %.1f%%, haulers %d, miners %d, stations %.0f, treasury %.0f",
        live.trips, all > 0 and 100 * time.running / all or 0, live.kinds.Hauler or 0, live.kinds.Miner or 0,
        live.stationCredits, live.treasuries)
    Log.Info("EconomySim: fast | trips %.0f, running %.1f%%, haulers %.1f, miners %.1f, stations %.0f, treasury %.0f "
        .. "(%d seeds, %.0f ms each)", fast.trips, 100 * fast.running, fast.haulers, fast.miners, fast.stations,
        fast.treasury, seeds, ms)
end

local DESTROY_NAME, DESTROY_AT = (os.getenv('LTHEORY_ECONOMY_DESTROY') or ""):match("^(.-)@(%d+)$")

---Counts the job board's trade offers of bulk: a load (the lesser of supply and demand) of more mass than
---a light hold carries, the hauler's (`ShipKindDefs`), which only big ships take. Logged at the end.
function EconomySim:countBulk()
    local Items = require('Shared.Registries.Items')
    local floor = require('Shared.Definitions.ShipKindDefs').Hauler.capacity
    local b = self.bulk or { floor = floor, samples = 0, samplesWith = 0, offers = 0, trades = 0, largest = 0 }
    self.bulk = b
    local found = 0
    for _, offer in ipairs(require('Modules.Economy.Systems.JobBoardSystem'):getTrades()) do
        local definition = Items:getDefinition(offer.itemId)
        local load = math.min(offer.supply, offer.demand) * (definition and definition.mass or 1)
        b.trades = b.trades + 1
        b.largest = math.max(b.largest, load)
        if load > floor then found = found + 1 end
    end
    b.samples = b.samples + 1
    b.offers = b.offers + found
    if found > 0 then b.samplesWith = b.samplesWith + 1 end
end

---Destroys the station `LTHEORY_ECONOMY_DESTROY` names, once, at its time: its hull's health to none.
---@param now number
function EconomySim:destroyDue(now)
    if not DESTROY_NAME or self.destroyed or now < tonumber(DESTROY_AT) then return end
    self.destroyed = true
    for _, station in ipairs(SpawnerSystem:getStations()) do
        if station.name == DESTROY_NAME then
            local health = station.entity:get(require('Modules.Core.Components').Health)
            if health then health:setCurrentHealth(0) end
            Log.Info("EconomySim: destroyed %s at %.0f s", station.name, now)
            return
        end
    end
    Log.Warn("EconomySim: no station %s to destroy", DESTROY_NAME)
end

-- An agent that keeps one state this long is reported as stuck (no state of a working ship lasts it).
local STUCK_S = 1800

---Logs every agent that has kept its state for `STUCK_S`, with what holds it: its job and the ports of
---the station it goes to (who holds them), its docking (phase, glide progress and duration, its
---approach order's status) and whether its ship is in the scene.
---@param now number
function EconomySim:reportStuck(now)
    local DockingComponents = require('Modules.Docking.Components')
    local Nav = require('Modules.Navigation')
    for commander, agent in Registry:view(Economy.EconomyAgent) do
        local ship = PeopleManager:postOf(commander)
        local since = agent.stateSince or 0
        if ship and now - since >= STUCK_S and agent.state ~= Enums.EconomyAgentState.Fighting then
            local docking = ship:get(DockingComponents.Docking)
            local rb = ship:get(PhysicsComponents.RigidBody)
            local order = docking and docking.order
            local job = agent.job
            local target = job and ((job.stage == "sell" or job.stage == "park" or job.stage == "fight")
                and job.destination or job.source)
            local station = target and Registry:hasEntity(Entity(target)) and Entity(target)
            local ports = "-"
            if station and station:get(DockingComponents.DockingPorts) then
                local free, total = DockingSystem:countPorts(station)
                local holders = {}
                for _, port in ipairs(station:get(DockingComponents.DockingPorts):getPorts()) do
                    local holder = port.occupant and Entity(port.occupant)
                    local holderAgent = holder and Registry:hasEntity(holder) and PeopleManager:commandOf(holder, Economy.EconomyAgent)
                    holders[#holders + 1] = string.format("%s:%s", tostring(port.occupant),
                        holderAgent and (stateName(holderAgent.state) .. "/" .. tostring(holderAgent.job and holderAgent.job.kind)) or "-")
                end
                ports = string.format("%d/%d free [%s]", free, total, table.concat(holders, " "))
            end
            Log.Warn("EconomySim: stuck %.0f s: %s in %s (%s) | job %s/%s at %s ports %s | waitUntil %.0f resume %s | docking %s progress %s duration %s order %s | body %s dormant %s",
                now - since, tostring(ship), stateName(agent.state), tostring(agent.activity),
                tostring(job and job.kind), tostring(job and job.stage), tostring(station), ports,
                agent.waitUntil or -1, tostring(agent.resume),
                docking and tostring(docking:getPhase()) or "-", docking and tostring(docking.progress) or "-",
                docking and tostring(docking.duration) or "-",
                order and tostring(Nav.status(order)) or "-",
                tostring(rb and rb:getRigidBody() ~= nil),
                tostring(require('Modules.Presence').DormantShips:isDormant(ship)))
        end
    end
end

---The steps a frame follow the frame's real time: more while frames are quick, fewer when slow.
function EconomySim:adaptSteps()
    local now = self.realClock:getElapsed()
    if self.lastFrameAt then
        local frame = now - self.lastFrameAt
        if frame < FRAME_TARGET_S * 0.8 then
            self.simStepsPerFrame = math.min(MAX_STEPS, math.ceil(self.simStepsPerFrame * 1.2) + 1)
        elseif frame > FRAME_TARGET_S * 1.25 then
            self.simStepsPerFrame = math.max(1, math.floor(self.simStepsPerFrame * 0.8))
        end
        local sim = MarketplaceSystem:now()
        if frame > 0 then self.speed = (sim - self.simAtLastFrame) / frame end
        self.simAtLastFrame = sim
    end
    self.lastFrameAt = now
end

---@param data EventData
function EconomySim:onRender(data)
    -- Starting up (the menu, the universe being made): the game draws as usual.
    if not self.playerShip then return EconomyGame.onRender(self, data) end
    self:adaptSteps()
    local w, h = Window:width(), Window:height()
    self:immediateUI(function()
        DrawEx.SimpleRect(0, 0, w, h, Color(0.03, 0.035, 0.05, 1))
        local mapW = math.floor(w * 0.58)
        self:drawMap(10, 40, mapW - 20, h - 50)
        self:drawCharts(mapW, 40, w - mapW - 10, h - 50)
        local now = MarketplaceSystem:now()
        DrawEx.TextAdditive(FONT, string.format(
            "Economy simulation  |  %02d:%02d:%02d simulated  |  x%.0f real time  |  %d steps a frame  |  %d agents",
            math.floor(now / 3600), math.floor(now / 60) % 60, math.floor(now) % 60, self.speed, self.simStepsPerFrame,
            #SpawnerSystem:getAgents()), 14, 14, 12, w - 28, 20, 0.9, 0.9, 0.9, 1, 0.0, 0.5)
    end)
end

---The top-down map: x and z of the system, fitted to the box.
function EconomySim:drawMap(x, y, sx, sy)
    DrawEx.RectOutline(x, y, sx, sy, Color(0.3, 0.35, 0.45, 1))
    local points = {}
    local function add(entity)
        local rbCmp = entity:get(PhysicsComponents.RigidBody)
        local body = rbCmp and rbCmp:getRigidBody()
        if body then
            local p = body:getPos()
            points[#points + 1] = p
            return p
        end
    end
    local stations, ships, planets = {}, {}, {}
    for _, station in ipairs(SpawnerSystem:getStations()) do
        if Registry:hasEntity(station.entity) then
            local p = add(station.entity)
            if p then stations[#stations + 1] = { p = p, station = station } end
        end
    end
    for _, ship in ipairs(SpawnerSystem:getAgents()) do
        if Registry:hasEntity(ship.entity) then
            local p = add(ship.entity)
            if p then ships[#ships + 1] = { p = p, ship = ship } end
        end
    end
    for entity in Registry:view(CelestialComponents.Planet) do
        local p = add(entity)
        if p then planets[#planets + 1] = p end
    end
    if #points == 0 then return end
    local minX, maxX, minZ, maxZ = math.huge, -math.huge, math.huge, -math.huge
    for _, p in ipairs(points) do
        minX, maxX, minZ, maxZ = math.min(minX, p.x), math.max(maxX, p.x), math.min(minZ, p.z), math.max(maxZ, p.z)
    end
    local spanX, spanZ = math.max(maxX - minX, 1e-6), math.max(maxZ - minZ, 1e-6)
    local scale = math.min((sx - 40) / spanX, (sy - 40) / spanZ)
    local cx, cz = (minX + maxX) / 2, (minZ + maxZ) / 2
    local function screen(p)
        return x + sx / 2 + (p.x - cx) * scale, y + sy / 2 + (p.z - cz) * scale
    end

    for _, p in ipairs(planets) do
        local px, py = screen(p)
        DrawEx.Ring(px, py, 10, Color(0.3, 0.5, 0.8, 1), false)
    end
    -- The ships docked at each station, counted by its name: a docked ship sits under its station.
    local docked = {}
    local DockingComponents = require('Modules.Docking.Components')
    for _, entry in ipairs(ships) do
        local docking = entry.ship.entity:get(DockingComponents.Docking)
        if docking and docking:getPhase() == Enums.DockingPhase.Docked then
            docked[docking:getStation()] = (docked[docking:getStation()] or 0) + 1
        end
    end
    for _, entry in ipairs(stations) do
        local px, py = screen(entry.p)
        local faction = FactionManager:factionOf(entry.station.entity)
        local color = faction and faction:get(Factions.Faction):getColor() or Color(0.8, 0.8, 0.8, 1)
        DrawEx.SimpleRect(px - 5, py - 5, 10, 10, color)
        local count = docked[entry.station.entity.id]
        local label = count and string.format("%s  (%d docked)", entry.station.name, count) or entry.station.name
        DrawEx.TextAdditive(FONT, label, 11, px + 8, py - 7, 220, 14, 0.85, 0.85, 0.85, 1, 0.0, 0.5)
    end
    -- Ships over the stations, each with a short trail of where it was (a point every
    -- `TRAIL_EVERY_S` simulated seconds, `TRAIL_POINTS` of them), so that movement shows.
    local now = MarketplaceSystem:now()
    self.trails = self.trails or {}
    local record = now >= (self.nextTrailAt or 0)
    if record then self.nextTrailAt = now + TRAIL_EVERY_S end
    for _, entry in ipairs(ships) do
        local agent = PeopleManager:commandOf(entry.ship.entity, Economy.EconomyAgent)
        local color = agent and STATE_COLORS[stateName(agent:getState())] or STATE_COLORS.Idle
        local trail = self.trails[entry.ship.entity.id] or {}
        self.trails[entry.ship.entity.id] = trail
        if record then
            trail[#trail + 1] = entry.p
            if #trail > TRAIL_POINTS then table.remove(trail, 1) end
        end
        local faded = Color(color.r, color.g, color.b, 0.35)
        for i = 2, #trail do
            local ax, ay = screen(trail[i - 1])
            local bx, by = screen(trail[i])
            DrawEx.SimpleLine(ax, ay, bx, by, faded, 1)
        end
        local px, py = screen(entry.p)
        DrawEx.SimpleRect(px - 3, py - 3, 6, 6, color)
    end
end

---A chart of the series named with `prefix`, over the sampler's kept samples.
function EconomySim:drawChart(title, prefix, x, y, sx, sy)
    DrawEx.RectOutline(x, y, sx, sy, Color(0.3, 0.35, 0.45, 1))
    DrawEx.TextAdditive(FONT, title, 12, x + 6, y + 2, sx, 16, 0.85, 0.85, 0.85, 1, 0.0, 0.5)
    local names = {}
    for name in pairs(self.sampler.series) do
        if name:sub(1, #prefix) == prefix then names[#names + 1] = name end
    end
    table.sort(names)
    local top = 0
    for _, name in ipairs(names) do
        for _, value in ipairs(self.sampler.series[name]) do top = math.max(top, value) end
    end
    if top <= 0 then return end
    local plotX, plotY, plotW, plotH = x + 6, y + 20, sx - 12, sy - 26
    for index, name in ipairs(names) do
        local list = self.sampler.series[name]
        local color = SERIES_COLORS[(index - 1) % #SERIES_COLORS + 1]
        local count = #list
        for i = 2, count do
            local x1 = plotX + (i - 2) / math.max(1, count - 1) * plotW
            local x2 = plotX + (i - 1) / math.max(1, count - 1) * plotW
            DrawEx.SimpleLine(x1, plotY + plotH * (1 - list[i - 1] / top), x2, plotY + plotH * (1 - list[i] / top), color, 1)
        end
        DrawEx.TextAdditive(FONT, string.format("%s %.0f", name:sub(#prefix + 1), list[count] or 0), 10,
            plotX + plotW - 140, plotY + (index - 1) * 12, 140, 12, color.r, color.g, color.b, 1, 0.0, 0.5)
    end
    DrawEx.TextAdditive(FONT, string.format("%.0f", top), 10, plotX, plotY, 80, 12, 0.6, 0.6, 0.6, 1, 0.0, 0.5)
end

function EconomySim:drawCharts(x, y, sx, sy)
    local h = math.floor((sy - 30) / 4)
    self:drawChart("Average price", "price:", x, y, sx, h)
    self:drawChart("Stock at stations", "stock:", x, y + (h + 10), sx, h)
    self:drawChart("Agents by state", "state:", x, y + 2 * (h + 10), sx, h)
    self:drawChart("Credits", "credits:", x, y + 3 * (h + 10), sx, h)
end

return EconomySim

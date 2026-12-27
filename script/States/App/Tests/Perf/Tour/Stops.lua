-- The benchmark tour's other legs (the same shape as `Perf/Tour/Flights`' legs): starting the game,
-- jumping through a gate, saving and loading, the galaxy map and docking at a shipyard. These run
-- the game's own paths (New Game's loading, the autopilot, the jump, the save and load), so how
-- long they take depends on the machine.
local Registry            = require("Core.ECS.Registry")
local CoreComponents      = require("Modules.Core.Components")
local SpawnerSystem       = require("Modules.Spawning.Systems.SpawnerSystem")
local AutoPilotSystem     = require("Modules.Constructs.Systems.AutoPilotSystem")
local PlayerDockingSystem = require("Modules.Player.Systems.PlayerDockingSystem")
local Factions            = require("Modules.Factions.Components")
local Travel              = require("Modules.Travel")
local GameSave            = require("States.GameSave")
local DockedScreen        = require("UI.HmGui.Views.Gameplay.Docked.DockedScreen")
local Fly                 = require("States.App.Tests.Perf.Tour.Fly")

local Stops = {}

-- The save slot the tour saves to and loads from; the file is removed after the load.
local SLOT = "benchmark-tour"
-- The docked screens shown in turn at the shipyard, and the simulated seconds each is shown.
local SCREENS = { "Commodities", "Cargo hold", "Fleets", "Projects", "Contracts", "Shipyard", "Factions", "Finances",
    "Ship overview", "Loadout", "Global market", "Data & intel", "Cartographic Agency" }
local SCREEN_S = 1.5

---How a job the game runs over frames (`loadJob`, `saveJob`) ended: "done", or "failed" and why.
---@param job table
---@return string|nil, string|nil
local function ended(job)
    if not job or not job.done then return nil end
    if job.ok then return "done" end
    return "failed", tostring(job.error)
end

-- New game --------------------------------------------------------------------------------------

---New Game's settings as the game ships them, not as the player last chose them, so every run
---builds the same galaxy; with New Game's Busy economy, a short history and no timelapse to sit
---through. A save keeps them, so the game the tour loads again is built the same.
local function tourNewGameSettings()
    for key in pairs(GameState.gen) do
        local value = Config.gen[key]
        if value ~= nil then GameState.gen[key] = rawtype(value) == "table" and DeepClone(value) or value end
    end
    GameState.gen.economyDensity = 2
    GameState.gen.historyYears = 100
    GameState.gen.historyTimelapse = false
end

Stops.start = {
    name = "start", title = "New game", limitS = 900,
    start = function(game, s)
        tourNewGameSettings()
        if not game:newGame(game.tourSeed, game.tourScenario) then return "a save or a load is under way" end
        s.job = game.loadJob
    end,
    frame = function(game, s)
        local result, why = ended(s.job)
        if result == "done" then
            -- Where the game started (`tourHome`): a place in open space to come back to.
            local at = Fly.body(game.playerShip):getPos()
            game.tourHome = { x = at.x, y = at.y, z = at.z }
            -- Nothing the tour flies through may end it: the ship can't be destroyed.
            local health = game.playerShip and game.playerShip:get(CoreComponents.Health)
            if health then
                health:setMaxHealth(1e9)
                health:setCurrentHealth(1e9)
            end
            local system = game.galaxy and game.galaxy.systems[game.galaxySystem]
            s.report:note("seed %s: %d systems; starting in %s (%d stations, %d ships)", tostring(game.tourSeed),
                game.galaxy and #game.galaxy.systems or 0, system and system.name or "?", #SpawnerSystem:getStations(),
                #SpawnerSystem:getAgents())
        end
        return result, why
    end,
}

-- Jump ------------------------------------------------------------------------------------------

-- How far before the gate the leg starts: the autopilot takes the travel drive to it.
local GATE_START_M = 100e3
-- Simulated seconds after which a ship that hasn't reached its gate jumps from where it is.
local GATE_GIVE_UP_S = 150

---The working gate nearest the ship (the lower system id of two as near); nil when none works.
local function nearestGate(game)
    local p = Fly.body(game.playerShip):getPos()
    local best, bestD
    for toward, gate in pairs(game.gates or {}) do
        if not Travel.EntrySystem:closedWhy(toward) then
            local d = Fly.distance(p, (Travel.GateManager:frameOf(gate)))
            if not best or d < bestD or (d == bestD and toward < best) then best, bestD = toward, d end
        end
    end
    return best
end

Stops.jump = {
    name = "jump", title = "Gate and jump", place = "gate", limitS = 420,
    -- Its costs are ordinary flight's, on the way to the gate.
    costsAt = 15,
    -- On the nearest working gate's axis, before it, heading in; where the ship is when no gate works
    -- (the drive jumps from there).
    entry = function(game)
        local here = game.galaxy and game.galaxy.systems[game.galaxySystem]
        if not here or #here.links == 0 then return "no system to jump to" end
        local toward, body = nearestGate(game), Fly.body(game.playerShip)
        if not toward then
            local f = body:getRot():getForward()
            return { at = body:getPos(), dir = Fly.unit(f.x, f.y, f.z), toward = here.links[1], noGate = true }
        end
        local gate = game.gates[toward]
        local _, radius, f = Travel.GateManager:frameOf(gate)
        return { at = Travel.GateManager:pointOnAxis(gate, Fly.units(GATE_START_M) / radius),
            dir = { x = -f.x, y = -f.y, z = -f.z }, toward = toward }
    end,
    start = function(game, s)
        s.toward = s.entry.toward
        if s.entry.noGate then
            local ok, why = game:switchSystem(s.toward)
            if not ok then return why end
            s.report:note("no working gate: the drive jumps from where the ship is")
            return
        end
        local ok, why = Travel.EntrySystem:flyThrough(game.gates[s.toward])
        if not ok then return why end
        s.report:note("the autopilot flies %.0f km to the gate to system %d", GATE_START_M / 1000, s.toward)
    end,
    frame = function(game, s)
        local job = game.loadJob
        -- The game forgets the job once it is done (`updateSaveJobs`): the leg keeps it.
        if job and job.kind == "jump" and not s.job then s.job = job end
        if not s.job and (s.simS or 0) > GATE_GIVE_UP_S and not s.gaveUp then
            s.gaveUp = true
            s.report:note("the ship didn't reach the gate in %d s: the drive jumps from where it is", GATE_GIVE_UP_S)
            local ok, why = game:switchSystem(s.toward)
            if not ok then return "failed", why end
        end
        local result, why = ended(s.job)
        if result == "done" then
            local system = game.galaxy.systems[game.galaxySystem]
            s.report:note("in %s (%d stations, %d ships)", system and system.name or "?", #SpawnerSystem:getStations(),
                #SpawnerSystem:getAgents())
        end
        return result, why
    end,
}

-- Save and load ---------------------------------------------------------------------------------

Stops.saveload = {
    -- The load brings back the world the save took: what it leaves beyond that, the old world left.
    name = "saveload", title = "Save and load", limitS = 600, neutral = true,
    start = function(game, s)
        local ok, why = game:saveGame(SLOT, { name = "Benchmark tour", quiet = true })
        if not ok then return why end
        s.saveJob = game.saveJob
    end,
    frame = function(game, s)
        if not s.job then
            local result, why = ended(s.saveJob)
            if result == "failed" then return result, "the save: " .. why end
            if result ~= "done" then return nil end
            local r = s.saveJob.result
            s.report:note("saved %.1f MB (captured over %.0f ms of frames)", r.fileBytes / 1e6, r.captureMs)
            local loading, loadWhy = game:loadGame(GameSave.path(SLOT))
            if not loading then return "failed", "the load: " .. tostring(loadWhy) end
            s.job = game.loadJob
            return nil
        end
        return ended(s.job)
    end,
    finish = function()
        os.remove(GameSave.path(SLOT))
    end,
}

-- Galaxy map ------------------------------------------------------------------------------------

Stops.map = {
    name = "map", title = "Galaxy map", simS = 12, limitS = 120, neutral = true,
    start = function(game, s)
        game:setMapMode(2)
        s.map = game:map()
        s.map:overview()
    end,
    sim = function(_, s)
        if not s.focused and s.simS >= 6 then
            s.focused = true
            s.map:flyTo({ system = s.map.here })
        end
    end,
    finish = function(game)
        game:setMapMode(0)
    end,
}

-- Shipyard --------------------------------------------------------------------------------------

---The shipyard nearest the ship; one is built beside a faction's station when the system has none.
---@return Entity|nil yard, boolean built
local function findYard(game)
    local p = Fly.body(game.playerShip):getPos()
    local best, bestD = nil, math.huge
    for _, entry in ipairs(SpawnerSystem:getStations()) do
        if entry.kind == "Shipyard" and Registry:hasEntity(entry.entity) then
            local d = Fly.distance(p, Fly.body(entry.entity):getPos())
            if d < bestD then best, bestD = entry.entity, d end
        end
    end
    if best then return best, false end
    for _, faction in ipairs(SpawnerSystem:getFactions()) do
        local station = faction.stations[1]
        if faction.entity:get(Factions.Faction):getType() ~= Enums.FactionType.Marauders and station
            and Registry:hasEntity(station) then
            return SpawnerSystem:spawnStation({ kind = "Shipyard", owner = faction.leader,
                position = SpawnerSystem:besideStation(station, 90), seed = 4242 }), true
        end
    end
    return nil, false
end

Stops.shipyard = {
    name = "shipyard", title = "Shipyard", place = "shipyard", limitS = 400,
    costsAt = 30,
    -- 5 km outside the docking reach (`PlayerDockingSystem:findInReach`), at least 8 km, heading in:
    -- the autopilot flies the ship into reach, and the docking flies it in to its port.
    entry = function(game)
        local yard, built = findYard(game)
        if not yard then return "no shipyard here, and no faction station to build one beside" end
        local c, radius = Fly.body(yard):getPos(), Fly.body(yard):getBoundingRadius()
        local p = Fly.body(game.playerShip):getPos()
        local out = Fly.unit(p.x - c.x, p.y - c.y, p.z - c.z)
        local gap = math.max(Fly.units(8000), radius * Config.game.player.dockRangeRadii + Fly.units(5000))
        return { at = Fly.along(c, out, radius + gap), dir = { x = -out.x, y = -out.y, z = -out.z }, yard = yard,
            note = string.format("%s%.0f km out, the autopilot flies in",
                built and "the system has no shipyard: one was built for the leg; " or "", Fly.km(gap)) }
    end,
    start = function(game, s)
        if not Registry:hasEntity(s.entry.yard) then return "the shipyard is gone" end
        AutoPilotSystem:engage(game.playerShip, s.entry.yard)
        s.yard, s.phase = s.entry.yard, "approach"
    end,
    sim = function(_, s)
        if s.phase == "approach" then
            local reach = PlayerDockingSystem.inReach
            if reach and reach.id == s.yard.id and PlayerDockingSystem:dock() then
                s.phase = "docking"
                s.report:note("asked to dock after %.0f s", s.simS)
            end
        elseif s.phase == "docking" then
            if PlayerDockingSystem:isDocked() then
                s.phase, s.screen, s.screenAt = "docked", 0, s.simS
                s.report:note("docked after %.0f s", s.simS)
            end
        elseif s.simS >= s.screenAt then
            s.screen, s.screenAt = s.screen + 1, s.simS + SCREEN_S
            local name = SCREENS[s.screen]
            if not name then return "done" end
            if not DockedScreen.show(name) then s.report:note("the %s screen didn't open", name) end
        end
    end,
}

return Stops

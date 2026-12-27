-- Saves a running game and loads it back through the game's own path, then checks the loaded world
-- is the saved one: saving it again right after the load gives the same data in every section
-- (entities, components, economy, history, spawner, generators). The same bytes, but for the rigid
-- bodies' state: a rotation goes into the physics engine as floats and is normalized there, so it
-- may come back a float's last digit off, which the comparison allows (`TOLERANCE`). Then the
-- loaded game runs on for a while, and the test quits with the result. Logs the save's and the
-- load's timings and sizes.
--
-- It starts the Galaxy scenario with its history and the economy at the Normal density, with a big
-- freighter and a tanker added (a hull sized by its seed, a hold that takes only some goods), and a
-- station being built and one being extended, a wreck near the player, a module design of its own, and
-- ships whose modules were changed, damaged and taken out, runs it a few hundred frames (the economy
-- trades, ships fly, some go virtual), then saves and loads. What is being built then goes on.
--
-- Environment (all optional):
--   LTHEORY_SAVE_SEED     the universe seed (default 7)
--   LTHEORY_SAVE_YEARS    years of history (default 300)
--   LTHEORY_SAVE_SHIPS    more ships to spawn at the start, round the factions' stations (default 0;
--                         1500 for a big game)
--   LTHEORY_SAVE_FRAMES   frames to run before saving (default 600) and after loading (the same)
--   LTHEORY_SAVE_FIXTURE  a name: also keep the save as res/test/save/<name>.ltrsave, a fixture every
--                         later game must still load (`Save/SaveFixturesTest`)
--   LTHEORY_SAVE_JUMP     1: half way to the save the player jumps to a linked system, and the game
--                         is saved there: the load builds that system, from the save alone
local Registry       = require('Core.ECS.Registry')
local SaveFile       = require('SaveFile')
local SaveGame       = require('Core.Save.SaveGame')
local Scenarios      = require('Config.Scenarios')
local SpawnerSystem  = require('Modules.Spawning.Systems.SpawnerSystem')
local Constructs     = require('Modules.Constructs.Components')
local Drones         = require('Modules.Drones.Components')
local Factions       = require('Modules.Factions.Components')
local Economy        = require('Modules.Economy.Components')
local PhysicsComponents = require('Modules.Physics.Components')
local SavedBody      = require('Shared.Helpers.SavedBody')
local AccountManager = require('Modules.Economy.Managers.AccountManager')
local Fitting        = require('Modules.Fitting')
local Construction   = require('Modules.Construction.Components')
local ConstructionSites = require('Modules.Construction.Managers.ConstructionSites')
local NameComponent  = require('Modules.Core.Components.NameComponent')
local WreckSystem    = require('Modules.Salvage.Systems.WreckSystem')
local GameSave       = require('States.GameSave')
local Game           = require('States.App.LTheoryRedux')

---@class GameSaveTest: LimitTheoryRedux
local GameSaveTest = Subclass("GameSaveTest", Game)

local FRAMES = tonumber(os.getenv('LTHEORY_SAVE_FRAMES')) or 600
local EXTRA_SHIPS = tonumber(os.getenv('LTHEORY_SAVE_SHIPS')) or 0
local JUMP = os.getenv('LTHEORY_SAVE_JUMP') == '1'
local SLOT = "test-game-roundtrip"

local scenario = {}
for key, value in pairs(Scenarios.find("Galaxy")) do scenario[key] = value end
scenario.economyDensity = 1
scenario.historyYears = tonumber(os.getenv('LTHEORY_SAVE_YEARS')) or 300
GameSaveTest.autostartScenario = scenario
GameSaveTest.autostartSeed = tonumber(os.getenv('LTHEORY_SAVE_SEED')) or 7

---What each station and ship defends itself with, by its name: its turrets, whether they fire for its own
---team, and its drones.
---@return table<string, string> defences
---@return integer turrets Of all stations
local function defences()
    local out, turrets = {}, 0
    for _, list in ipairs({ SpawnerSystem:getStations(), SpawnerSystem:getAgents() }) do
        for _, entry in ipairs(list) do
            local entity, battery = entry.entity, entry.battery
            local bay = Registry:hasEntity(entity) and entity:get(Drones.DroneBay)
            local targetable = bay ~= false and entity:get(Constructs.Targetable)
            out[entry.name] = string.format("%d turrets, its team's: %s, %d drones", battery and battery.mountCount or 0,
                tostring(battery and targetable and battery.team == targetable:getTeam()), bay and bay.capacity or 0)
            if list == SpawnerSystem:getStations() then turrets = turrets + (battery and battery.mountCount or 0) end
        end
    end
    return out, turrets
end

local function encodeAll()
    local out = {}
    for _, s in ipairs((SaveGame.collect())) do out[s.id] = { bytes = SaveFile.encode(s.data), data = s.data } end
    return out
end

-- How far apart two saved numbers may be, relative to their size, and still count as the same.
local TOLERANCE = 1e-6

---The first place two decoded values differ, as a path; nil when they are equal. With `tolerance`,
---numbers that far apart (relative) count as equal.
local function firstDifference(a, b, path, tolerance)
    if rawtype(a) ~= rawtype(b) then return path .. " (" .. rawtype(a) .. " vs " .. rawtype(b) .. ")" end
    if rawtype(a) ~= "table" then
        -- -0 and 0 are equal, but saved apart.
        if a == b and not (a == 0 and 1 / a ~= 1 / b) then return nil end
        if tolerance and rawtype(a) == "number"
            and math.abs(a - b) <= tolerance * math.max(1, math.abs(a), math.abs(b)) then
            return nil
        end
        return string.format("%s (%s vs %s)", path, tostring(a), tostring(b))
    end
    local keys = {}
    for k in pairs(a) do keys[#keys + 1] = k end
    for k in pairs(b) do if a[k] == nil then keys[#keys + 1] = k end end
    table.sort(keys, function(x, y) return tostring(x) < tostring(y) end)
    for _, k in ipairs(keys) do
        local d = firstDifference(a[k], b[k], path .. "." .. tostring(k), tolerance)
        if d then return d end
    end
    return nil
end

function GameSaveTest:check(ok, what, ...)
    self.passed, self.failed = self.passed or 0, self.failed or 0
    if ok then
        self.passed = self.passed + 1
    else
        self.failed = self.failed + 1
        Log.Warn("GameSaveTest: FAILED: " .. what, ...)
    end
end

function GameSaveTest:spawnExtraShips()
    local owners = {}
    for _, faction in ipairs(SpawnerSystem:getFactions()) do
        if faction.entity:get(Factions.Faction):getType() ~= Enums.FactionType.Marauders and #faction.stations > 0 then
            owners[#owners + 1] = faction
        end
    end
    if #owners == 0 then return end
    local kinds = { "Hauler", "Miner", "Hauler", "Fighter" }
    for i = 1, EXTRA_SHIPS do
        local faction = owners[(i - 1) % #owners + 1]
        local station = faction.stations[(math.floor((i - 1) / #owners)) % #faction.stations + 1]
        if Registry:hasEntity(station) then
            local at = SpawnerSystem:besideStation(station, 40 + i)
            at = Position(at.x, at.y + ((i % 30) - 15) * 0.04, at.z)
            SpawnerSystem:spawnAgent({ kind = kinds[(i - 1) % #kinds + 1], owner = faction.leader, position = at })
        end
    end
    Log.Info("GameSaveTest: %d more ships, %d agents in all", EXTRA_SHIPS, #SpawnerSystem:getAgents())
end

---A big freighter and a tanker beside the first faction station there is.
function GameSaveTest:spawnBigShips()
    for _, faction in ipairs(SpawnerSystem:getFactions()) do
        local station = faction.stations[1]
        if faction.entity:get(Factions.Faction):getType() ~= Enums.FactionType.Marauders and station
            and Registry:hasEntity(station) then
            SpawnerSystem:spawnAgent({ kind = "Freighter", owner = faction.leader,
                position = SpawnerSystem:besideStation(station, 70) })
            SpawnerSystem:spawnAgent({ kind = "Tanker", owner = faction.leader,
                position = SpawnerSystem:besideStation(station, 71) })
            return
        end
    end
end

---The ships with a loadout: the player's, then the spawner's.
---@param playerShip Entity
---@return { name: string, ship: Entity }[]
local function fittedShips(playerShip)
    local ships = { { name = "the player's", ship = playerShip } }
    for _, entry in ipairs(SpawnerSystem:getAgents()) do
        local slots = Registry:hasEntity(entry.entity) and entry.entity:get(Fitting.Components.Slots)
        if slots and slots:getBuilt() then ships[#ships + 1] = { name = entry.name, ship = entry.entity } end
    end
    return ships
end

---Changes the ships' modules: every ship has a damaged engine, every other one an empty slot, and each free
---slot that takes it a sensor of a design the game added.
function GameSaveTest:changeFits()
    local design = DeepClone(Fitting.FittingData.get().designs["sensor-sm"])
    design.id = "test-sensor"
    design.stats.sensitivity = design.stats.sensitivity * 2
    self:check(Fitting.ModuleDesigns.put(design) == nil, "the game adds a module design")
    local ships, fitted, emptied = fittedShips(self.playerShip), 0, 0
    for i, entry in ipairs(ships) do
        local ship = entry.ship
        for _, slot in ipairs(ship:get(Fitting.Components.Slots):getSlots()) do
            if slot.id == "engine.1" then
                Fitting.ShipFit.setHealth(ship, slot.id, 20 + i)
            elseif slot.type == "free" then
                if Fitting.ShipFit.fit(ship, slot.id, Fitting.ShipModule.create(design)) then fitted = fitted + 1 end
            elseif slot.type == "sensor" and i % 2 == 0 then
                if Fitting.ShipFit.unfit(ship, slot.id) then emptied = emptied + 1 end
            end
        end
    end
    self:check(fitted == #ships and emptied > 0, "%d ships with a new sensor (%d), %d without their own", #ships,
        fitted, emptied)
end

---What each ship's modules come to, by its name.
---@param playerShip Entity
---@return table<string, string> fits
---@return integer count
local function fits(playerShip)
    local out, ships = {}, fittedShips(playerShip)
    for _, entry in ipairs(ships) do
        local ship = entry.ship
        local stats = ship:get(Fitting.Components.Slots):getStats()
        local bay = ship:get(Drones.DroneBay)
        out[entry.name] = string.format("shield %g of %g, thrust %g, sensor %g, %g kg of modules, %s drones",
            ship:get(Constructs.Defense):getMaxShield(), stats.maxShield, stats.thrust, stats.sensor.sensitivity,
            stats.mass, bay and bay.capacity or "no")
    end
    return out, #ships
end

---A new station founded by the first faction that is no marauder, and an extension of the next one's.
function GameSaveTest:foundBuildings()
    local what = 0
    for _, faction in ipairs(SpawnerSystem:getFactions()) do
        local station = faction.stations[1]
        if what < 2 and faction.entity:get(Factions.Faction):getType() ~= Enums.FactionType.Marauders and station
            and Registry:hasEntity(station) and #ConstructionSites.openOf(faction.leader) == 0 then
            AccountManager:deposit(AccountManager:accountOf(faction.leader), 1e6, "test")
            local position = ConstructionSites.placeBeside(station, "Refinery")
            local site, why
            if what == 0 and position then
                site, why = ConstructionSites.found({ kind = "Refinery", position = position, owner = faction.leader })
            else
                for _, line in ipairs(station:get(Economy.Production):getLines()) do
                    site, why = ConstructionSites.expand({ station = station, recipe = line.recipe,
                        owner = faction.leader })
                    if site then break end
                end
            end
            self:check(site ~= nil, "a building is founded (%s)", tostring(why))
            if site then what = what + 1 end
        end
    end
end

---What is being built: how many buildings, and the mass of goods built into them all.
---@return integer count, number built
local function buildings()
    local count, built = 0, 0
    for site in Registry:view(Construction.ConstructionSite) do
        count, built = count + 1, built + ConstructionSites.stateOf(site).built
    end
    return count, built
end

---A wreck in sight of the ship: its hull is in the scene when the game is saved, and once after the load.
function GameSaveTest:leaveWreck()
    local p = self.playerShip:get(PhysicsComponents.RigidBody):getRigidBody():getPos()
    WreckSystem:wreck({ kind = "Fighter", seed = 60493, generation = SpawnerSystem:getAgents()[1].generation,
        name = "Save Test", position = Position(p.x, p.y + 1.5, p.z) })
end

---The test's wreck, with its hull while that is in the scene.
---@return integer entities
local function wreckEntities()
    local count = 0
    for _, name in Registry:iterEntities(NameComponent) do
        if name:getName() == "Wreck of Save Test" then count = count + 1 end
    end
    return count
end

---Right after the save's world is restored, before anything runs: what it saves now must be what
---was saved.
function GameSaveTest:restoreSave(save)
    Game.restoreSave(self, save)
    if not self.saved then return end
    local after = encodeAll()
    local same, count = true, 0
    for id, before in pairs(self.saved) do
        count = count + 1
        local now = after[id]
        if not now then
            same = false
            Log.Warn("GameSaveTest: section %s is missing after the load", id)
        elseif now.bytes ~= before.bytes then
            local a, b = SaveFile.decode(before.bytes), SaveFile.decode(now.bytes)
            local beyond = firstDifference(a, b, id, TOLERANCE)
            if beyond then
                same = false
                Log.Warn("GameSaveTest: section %s differs after the load (%d vs %d bytes): first at %s", id,
                    #before.bytes, #now.bytes, beyond)
            else
                Log.Info("GameSaveTest: section %s is the same within %g (first at %s)", id, TOLERANCE,
                    tostring(firstDifference(a, b, id)))
            end
        end
    end
    for id in pairs(after) do
        if not self.saved[id] then same = false Log.Warn("GameSaveTest: section %s is new after the load", id) end
    end
    self:check(same, "every one of the %d sections saves the same data after the load", count)
    self:check(#self.lastLoad:reportLines() == 0, "the load has nothing to report: %s", table.concat(self.lastLoad:reportLines(), "; "))
    self.loadedFits = fits(self.playerShip)
    self.loaded = true
    self.framesAfter = 0
end

---With `JUMP`: half way to the save, the jump to the start system's first link; true while it runs.
---@return boolean
function GameSaveTest:jumpStep()
    if self.jumpedTo then
        if self.loadJob and not self.loadJob.done then return true end
        if not self.arrived then
            self.arrived = true
            self:check(self.galaxySystem == self.jumpedTo, "the player jumped to system %d (%s)", self.jumpedTo,
                tostring(self.galaxySystem))
        end
        return false
    end
    if (self.frames or 0) < math.floor(FRAMES / 2) then return false end
    local system = self.galaxy and self.galaxySystem and self.galaxy.systems[self.galaxySystem]
    local to = system and system.links[1]
    self:check(to ~= nil, "the start system has a link to jump on")
    local ok, why = false, "no link"
    if to then ok, why = self:switchSystem(to) end
    self:check(ok, "the jump to system %s starts (%s)", tostring(to), tostring(why))
    self.jumpedTo = ok and to or self.galaxySystem
    return ok
end

function GameSaveTest:onPostSim(data)
    Game.onPostSim(self, data)
    if not self.playerShip or self.historyTimelapse then return end
    if JUMP and not self.loaded and self:jumpStep() then return end
    self.frames = (self.frames or 0) + 1
    if self.frames == 2 and EXTRA_SHIPS > 0 and not self.loaded then self:spawnExtraShips() end
    if self.frames == 2 and not self.loaded then
        self:spawnBigShips()
        self:foundBuildings()
        self:changeFits()
        self:checkLostShip()
    end
    -- (After a jump half way, so that the wreck is where the game is saved.)
    if self.frames == math.floor(FRAMES / 2) + 60 and not self.loaded then self:leaveWreck() end
    if not self.saveAsked and self.frames >= FRAMES then self.saveAsked = true end
    if self.loaded then
        self.framesAfter = self.framesAfter + 1
        if self.framesAfter == 1 and self.savedCounts then
            -- The started game is the save's: no stations or ships made again on top of it.
            local c = self.savedCounts
            self:check(#SpawnerSystem:getStations() == c.stations, "the loaded game has the saved %d stations (%d)",
                c.stations, #SpawnerSystem:getStations())
            self:check(#SpawnerSystem:getAgents() == c.ships, "and the saved %d ships (%d)", c.ships, #SpawnerSystem:getAgents())
            self:check(#SpawnerSystem:getFactions() == c.factions, "and the saved %d factions (%d)", c.factions, #SpawnerSystem:getFactions())
            local count, built = buildings()
            self:check(count == c.buildings and built >= c.built and #SpawnerSystem.sites == c.sites,
                "and the saved %d buildings, as far as they were (%d; %.1f, %.1f)", c.buildings, count, c.built, built)
            local same = true
            for i, f in ipairs(SpawnerSystem:getFactions()) do same = same and (f.history or false) == self.savedHistoryIds[i] end
            self:check(same, "each faction keeps its history's faction")
            local now, turrets = defences()
            local differs = firstDifference(self.savedDefences, now, "defences")
            self:check(not differs, "each station and ship keeps its turrets, their team and its drones: %s", tostring(differs))
            self:check(turrets > 0, "the loaded stations have turrets (%d)", turrets)
            differs = firstDifference(self.savedFits, self.loadedFits, "fits")
            self:check(self.fittedCount > 1 and not differs, "each of %d ships keeps its modules: %s",
                self.fittedCount, tostring(differs))
            if JUMP then
                self:check(self.galaxySystem == self.jumpedTo, "the loaded game is in system %d, where it was saved (%s)",
                    self.jumpedTo, tostring(self.galaxySystem))
            end
        end
        if self.framesAfter >= FRAMES then
            self:check(wreckEntities() == 2, "the loaded wreck has one hull, as saved (%d entities)", wreckEntities())
            Log.Info("GameSaveTest: the loaded game ran %d frames, %d ships, %d stations", self.framesAfter,
                #SpawnerSystem:getAgents(), #SpawnerSystem:getStations())
            Log.Info("GameSaveTest: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
            self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
        end
    end
end

-- The longest frame a save and a load cost while they run, in milliseconds: what the player sees
-- of them. A save must never stop the game for long, nor a load its loading screen: each body's
-- surface is generated a slice of a frame at a time (a load's frames take 150 to 250 ms at most on
-- an M1 Air shared with other runs; a body's whole surface in one frame would take 600 ms).
local LONGEST_SAVE_FRAME_MS = 250
local LONGEST_LOAD_FRAME_MS = 400
-- A frame this long is logged, with what the save or load was doing.
local LONG_FRAME_MS = 250

---With the player's ship destroyed nothing is saved: no quicksave, and no autosave when one falls due.
function GameSaveTest:checkLostShip()
    local health = self.playerShip:get(require("Modules.Core.Components").Health)
    local was = health:getCurrentHealth()
    health:setCurrentHealth(0)
    local ok, why = self:canSave()
    self:check(not ok and why == "your ship is lost", "a destroyed ship can't be saved (%s)", tostring(why))
    local due = self.autosaveAt
    self.autosaveAt = 0
    self:updateSaves(0)
    self:quickSave()
    self:check(not self.saveJob, "neither an autosave nor a quicksave starts for a destroyed ship")
    self.autosaveAt = due
    health:setCurrentHealth(was)
    self:check(self:canSave(), "and can again while the ship lives")
end

---A body all but stopped is saved as at rest, one that moves as it moves (the ship's own motion is put
---back after).
function GameSaveTest:checkRestingBody()
    local body = self.playerShip:get(PhysicsComponents.RigidBody):getRigidBody()
    local v, w = Vec3f(), Vec3f()
    body:getVelocity(v)
    body:getVelocityA(w)
    body:setVelocity(Vec3f(1e-6, 0, 0), Vec3f(0, 1e-6, 0))
    local still = SavedBody.capture(self.playerShip)
    self:check(still.vel[1] == 0 and still.spin[2] == 0, "a body all but stopped is saved at rest (%g, %g)",
        still.vel[1], still.spin[2])
    body:setVelocity(Vec3f(0.5, 0, 0), Vec3f(0, 0, 0))
    local moving = SavedBody.capture(self.playerShip)
    self:check(moving.vel[1] == 0.5, "a moving one as it moves (%g)", moving.vel[1])
    body:setVelocity(v, w)
end

---Saves and loads the way the menus do, through the frame loop (the input stage runs while the
---simulation is held): the save is asked for here, so it holds the world from this frame on and
---what is compared is what it captures.
function GameSaveTest:onInput(data)
    local now = Engine:getTime()
    local frameMs = self.lastFrame and (now - self.lastFrame) * 1000 or 0
    self.lastFrame = now
    if self.phase == "saving" or self.phase == "loading" then
        self.longest[self.phase] = math.max(self.longest[self.phase] or 0, frameMs)
        if frameMs >= LONG_FRAME_MS then
            local job = SaveGame.loading or SaveGame.saving
            Log.Info("GameSaveTest: a frame of %.0f ms while %s (after '%s')", frameMs, self.phase,
                tostring(job and job.label))
        end
    end
    Game.onInput(self, data)
    if self.saveAsked and not self.phase then
        local agents, dormant = #SpawnerSystem:getAgents(), require("Modules.Presence").DormantShips:count()
        local entities = 0
        for _ in pairs(Registry.entities) do entities = entities + 1 end
        Log.Info("GameSaveTest: saving at frame %d: %d entities, %d ships (%d virtual), %d stations", self.frames, entities,
            agents, dormant, #SpawnerSystem:getStations())
        self.savedCounts = { stations = #SpawnerSystem:getStations(), ships = agents,
            factions = #SpawnerSystem:getFactions(), sites = #SpawnerSystem.sites }
        self.savedCounts.buildings, self.savedCounts.built = buildings()
        self.savedHistoryIds = {}
        for i, f in ipairs(SpawnerSystem:getFactions()) do self.savedHistoryIds[i] = f.history or false end
        self.savedDefences = defences()
        self.savedFits, self.fittedCount = fits(self.playerShip)
        self.savedWreck = wreckEntities()
        self:check(self.savedWreck == 2, "a wreck and its hull are in the scene as the game is saved (%d)",
            self.savedWreck)
        self:checkRestingBody()
        self.saved = encodeAll()
        self.longest = {}
        self.phase = "saving"
        self.saveClock = TimeStamp.Now()
        self:check(self:saveGame(SLOT, { name = "GameSaveTest" }), "the game starts saving")
    elseif self.phase == "saving" and not self.saveJob then
        Log.Info("GameSaveTest: saved in %.0f ms of frames; the longest frame took %.0f ms", self.saveClock:getElapsed() * 1000,
            self.longest.saving or 0)
        self:check((self.longest.saving or 0) < LONGEST_SAVE_FRAME_MS, "no frame of the save took %d ms or more (%.0f)",
            LONGEST_SAVE_FRAME_MS, self.longest.saving or 0)
        local fixture = os.getenv("LTHEORY_SAVE_FIXTURE")
        if fixture then
            local from = io.open(GameSave.path(SLOT), "rb")
            local bytes = from:read("*a")
            from:close()
            local to = io.open("./res/test/save/" .. fixture .. SaveGame.EXTENSION, "wb")
            to:write(bytes)
            to:close()
            Log.Info("GameSaveTest: kept the save as the fixture %s (%d bytes)", fixture, #bytes)
        end
        self.phase = "loading"
        self.loadClock = TimeStamp.Now()
        self:check(self:requestLoad(GameSave.path(SLOT)), "the save starts loading")
    elseif self.phase == "loading" and not self.loadJob then
        Log.Info("GameSaveTest: loaded in %.0f ms of frames; the longest frame took %.0f ms", self.loadClock:getElapsed() * 1000,
            self.longest.loading or 0)
        self:check(self.loaded == true, "the save loaded: %s", tostring(self.loadError))
        self:check((self.longest.loading or 0) < LONGEST_LOAD_FRAME_MS, "no frame of the load took %d ms or more (%.0f)",
            LONGEST_LOAD_FRAME_MS, self.longest.loading or 0)
        self.phase = "done"
        if not self.loaded then
            Log.Info("GameSaveTest: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
            self:quit(Core.ExitCode.Failure)
        end
    end
end

return GameSaveTest

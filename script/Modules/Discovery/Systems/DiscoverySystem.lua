local QuickProfiler = require("Shared.Tools.QuickProfiler")
local QueryKinds = require("Shared.Query.QueryKinds")
local WorldEvents = require("Shared.Helpers.WorldEvents")
local DiscoveryDefs = require("Shared.Definitions.DiscoveryDefs")
local PlayerManager = require("Modules.Player.Managers.PlayerManager")
local Knowledge = require("Modules.Discovery.Managers.Knowledge")
local Atlas = require("Modules.Discovery.Managers.Atlas")
local DiscoveryThings = require("Modules.Discovery.Managers.DiscoveryThings")

local Level = DiscoveryDefs.Level
local Things, Scan, Resolve = DiscoveryDefs.Things, DiscoveryDefs.Scan, DiscoveryDefs.Resolve

-- Design: doc/script/discovery.md

---How the player finds things, on a slow clock (`DiscoveryDefs.TickS`), never per frame and never over
---ships:
--- - passively, a thing near the player's ship is detected, and nearer still located, by ranges for
---   its kind and size;
--- - the system scan (`startScan`) charges, then detects everything within its radius and counts the
---   system's things;
--- - a detected thing the ship's nose points at, held there, is resolved (located);
--- - a located thing the ship stays close to is surveyed, then mapped; docking surveys a station.
---Runs at PreSim while discovery is on and the player has a ship. What it learns goes to `Knowledge`.
---@class DiscoverySystem
local DiscoverySystem = Class("DiscoverySystem", function(self)
    self:registerVars()
    self:registerEvents()
end)

function DiscoverySystem:registerVars()
    self.profiler = QuickProfiler("DiscoverySystem", false, false)
    self.untilTick = 0
    ---@type DiscoveryThing[]
    self.things = {}
    self.untilRefresh = 0
    self.reach = 1
    -- Whether the live system was held by anyone in its history: data of an unheld one is a first.
    self.unheld = false
    ---@type { left: number }|nil The system scan charging
    self.charging = nil
    self.cooldown = 0
    ---@type { thing: DiscoveryThing, held: number }|nil The detected thing being resolved
    self.resolving = nil
    ---@type { thing: DiscoveryThing, held: number, need: number, level: integer }|nil The thing being surveyed
    self.surveying = nil
    self.rng = RNG.Create(1)
end

function DiscoverySystem:registerEvents()
    EventBus:subscribe(Event.PreSim, self, self.onPreSim)
end

---Begins discovery for a game that started (`LimitTheoryRedux:finishStartGame`): a loaded game keeps
---the knowledge its save gave; a new one begins in the scenario's mode, or New Game's setting.
---@param game { playerShip: Entity|nil, galaxySystem: integer|nil, seed: integer|nil, newGame: boolean|nil, scenario: table|nil }
function DiscoverySystem:start(game)
    local model = require("Modules.History").Genesis.last
    model = model and model.model
    self.rng = RNG.Create(game.seed or 1)
    ---@type GalaxyGraph|nil The game's galaxy: what charts of the systems round the player's outline
    self.galaxy = game.galaxy
    local loaded = Knowledge.loaded
    if not loaded then
        local mode = game.scenario and game.scenario.knowledge
            or (game.newGame and GameState.gen.startKnowledge) or "everything"
        Knowledge:begin(mode, DiscoveryThings.home(game.playerShip, game.galaxySystem, model))
        require("Modules.Discovery.Systems.SignalSystem"):chooseFirstFind(game)
    end
    self:takeUpSystem(game, model, not loaded)
end

---Takes up the live system (`game.galaxySystem`): whether anyone held it, its signals (placed once per
---visit, from the seed and the history), its things, and what the atlas knows of them (`Atlas:enter`;
---a visit when the player arrived, not when a save brought them back).
---@param game { galaxySystem: integer|nil, seed: integer|nil, scenario: table|nil }
---@param model CivModel|nil
---@param visit boolean
function DiscoverySystem:takeUpSystem(game, model, visit)
    local civ = model and game.galaxySystem and model.systems[game.galaxySystem]
    -- A system with stations in it is held, whatever its history says.
    local stations = #require("Modules.Spawning.Systems.SpawnerSystem"):getStations()
    self.unheld = stations == 0 and (civ == nil or (civ.owner == nil and (civ.stations or 0) == 0))
    require("Modules.Discovery.Systems.SignalSystem"):start(game, model)
    self:refresh()
    Atlas:enter(game.galaxySystem, self.things, visit)
end

---Leaves the live system (a jump to another): its signals go, with its last scan and the scan,
---resolve and survey under way in it; what was known of it stays in the atlas.
function DiscoverySystem:leaveSystem()
    require("Modules.Discovery.Systems.SignalSystem"):clear()
    Knowledge:leaveSystem()
    self.things, self.reach = {}, 1
    self.charging, self.resolving, self.surveying = nil, nil, nil
end

---Enters the system a jump came to (`game.galaxySystem`, built): it is known from then on, at least
---where it lies, and is taken up as the live system.
---@param game { galaxySystem: integer|nil, seed: integer|nil, scenario: table|nil }
function DiscoverySystem:enterSystem(game)
    local model = require("Modules.History").Genesis.last
    model = model and model.model
    Knowledge:learn("system", game.galaxySystem, Level.Located, "passive", "system")
    self:takeUpSystem(game, model, true)
end

---Forgets the game's discovery (it ended).
function DiscoverySystem:clear()
    Knowledge:clear()
    self:registerVars()
end

---Lists the live system's things again (made, ended or moved).
function DiscoverySystem:refresh()
    self.things = DiscoveryThings.list()
    self.reach = DiscoveryThings.reach()
    self.untilRefresh = 10
end

---@param e EventData
function DiscoverySystem:onPreSim(e)
    if not Knowledge:enabled() then return end
    local ship = PlayerManager:getShip()
    if not ship then return end
    local dt = e:deltaTime()
    self.cooldown = math.max(0, self.cooldown - dt)
    if self.charging then
        self.charging.left = self.charging.left - dt
        if self.charging.left <= 0 then
            self.charging = nil
            self:scan(ship)
        end
    end
    self.untilTick = self.untilTick - dt
    if self.untilTick > 0 then return end
    local elapsed = DiscoveryDefs.TickS - self.untilTick
    self.untilTick = DiscoveryDefs.TickS
    self.profiler:start()
    self.untilRefresh = self.untilRefresh - elapsed
    if self.untilRefresh <= 0 then self:refresh() end
    self:tick(ship, elapsed)
    self.profiler:stop()
end

---Whether a data of `what` at `level`, found by the player, is a first discovery: a signal always (no
---one else knows of it), anything else surveyed in a system no one ever held.
local function isFirst(self, what, level)
    if what == "signal" then return true end
    return self.unheld and level >= Level.Surveyed
end

---A detection's place: an offset from where the thing is, within an uncertainty that grows with
---its distance.
function DiscoverySystem:fuzzAt(distance)
    return self:fuzzWithin(math.max(Scan.minUncertainty * self.reach, distance * Scan.uncertainty))
end

---An offset within an uncertainty of radius `r` (the thing lies somewhere in the ring, not at its
---centre).
function DiscoverySystem:fuzzWithin(r)
    local a, b = self.rng:getUniformRange(0, 2 * math.pi), self.rng:getUniformRange(-0.3, 0.3)
    local d = self.rng:getUniformRange(0.2, 0.8) * r
    return { x = math.cos(a) * d, y = b * d, z = math.sin(a) * d, r = r }
end

---Learns `level` of a thing the player found by `how`.
---@param thing DiscoveryThing
---@param level integer
---@param how string
---@param distance number|nil For a detection's uncertainty
---@return boolean
function DiscoverySystem:learn(thing, level, how, distance)
    return Knowledge:learn(thing.space, thing.key, level, how, thing.what, {
        fuzz = level == Level.Detected and self:fuzzAt(distance or 0) or nil,
        first = isFirst(self, thing.what, level) and how ~= "bought" and how ~= "told",
        entity = thing.entity,
    })
end

---The ranges of a thing (game units): detected within, located within.
---@param thing DiscoveryThing
---@return number detect, number locate
function DiscoverySystem:rangesOf(thing)
    local def = Things[thing.what]
    local scale = self.reach * (thing.size or 1)
    return def.passive * scale, def.locate * scale
end

---One tick of the slow clock: passive detection, docking, resolving and surveying.
---@param ship Entity
---@param dt number
function DiscoverySystem:tick(ship, dt)
    local here = QueryKinds.positionOf(ship)
    local docked = self:dockedStationId(ship)
    local nearest, nearestD
    for _, thing in ipairs(self.things) do
        local pos = DiscoveryThings.positionOf(thing)
        if pos then
            local d = pos:distance(here)
            local level = Knowledge:levelOf(thing.space, thing.key)
            if level < Level.Located then
                local detect, locate = self:rangesOf(thing)
                if d <= locate then
                    self:learn(thing, Level.Located, "passive")
                elseif d <= detect and level < Level.Detected then
                    self:learn(thing, Level.Detected, "passive", d)
                end
            elseif docked and thing.entity and thing.entity.id == docked then
                self:learn(thing, Level.Surveyed, "docked")
            else
                -- The nearest located thing still to survey or map that the ship is close enough to.
                local def = Things[thing.what]
                local goal = level < Level.Surveyed and def.surveyS or (level < Level.Mapped and def.mapS) or nil
                local close = math.max(def.survey * thing.radius, thing.nearOnly and 0 or 0.002 * self.reach)
                if goal and d - thing.radius <= close and (not nearestD or d < nearestD) then nearest, nearestD = thing, d end
            end
        end
    end
    require("Modules.Salvage.Systems.WreckSystem"):noteSeen(here, DiscoveryDefs.ContactRange * self.reach)
    self:advanceSurvey(nearest, dt)
    self:advanceResolve(ship, here, dt)
end

---The entity id of the station the player's ship is docked at, or nil.
---@return EntityId|nil
function DiscoverySystem:dockedStationId(ship)
    local Docking = require("Modules.Docking.Components")
    local docking = ship:get(Docking.Docking)
    if not docking or docking:getPhase() ~= Enums.DockingPhase.Docked then return nil end
    return docking:getStation()
end

---Surveys `thing` while the ship stays close: surveyed after its kind's seconds, then mapped.
---@param thing DiscoveryThing|nil
---@param dt number
function DiscoverySystem:advanceSurvey(thing, dt)
    if not thing then
        self.surveying = nil
        return
    end
    local s = self.surveying
    local level = Knowledge:levelOf(thing.space, thing.key)
    local def = Things[thing.what]
    local target = level < Level.Surveyed and Level.Surveyed or Level.Mapped
    if not s or s.thing.key ~= thing.key or s.thing.space ~= thing.space or s.level ~= target then
        s = { thing = thing, held = 0, level = target, need = target == Level.Surveyed and def.surveyS or def.mapS }
        self.surveying = s
    end
    s.held = s.held + dt
    if s.held >= s.need then
        self:learn(thing, target, "survey")
        self.surveying = nil
    end
end

---Resolves the detected thing the ship's nose points at (within the cone and the range), over the
---seconds the aim holds; its uncertainty shrinks meanwhile.
---@param ship Entity
---@param here Position
---@param dt number
function DiscoverySystem:advanceResolve(ship, here, dt)
    local body = ship:get(require("Modules.Physics.Components").RigidBody)
    local forward = body and body:getForward()
    if not forward then
        self.resolving = nil
        return
    end
    local cosCone = math.cos(math.rad(Resolve.coneDeg))
    local best, bestCos
    for _, thing in ipairs(self.things) do
        local record = Knowledge:recordOf(thing.space, thing.key)
        if record and record.level == Level.Detected then
            local pos = DiscoveryThings.positionOf(thing)
            local fuzz = record.fuzz
            if pos and fuzz then
                local dx, dy, dz = pos.x + fuzz.x - here.x, pos.y + fuzz.y - here.y, pos.z + fuzz.z - here.z
                local d = math.sqrt(dx * dx + dy * dy + dz * dz)
                if d > 0 and d <= Resolve.range * self.reach then
                    local c = (dx * forward.x + dy * forward.y + dz * forward.z) / d
                    -- The uncertainty widens the cone: aiming anywhere into its ring holds.
                    local widened = math.cos(math.min(math.pi * 0.5, math.acos(cosCone) + math.atan2(fuzz.r, d)))
                    if c >= widened and (not bestCos or c > bestCos) then best, bestCos = thing, c end
                end
            end
        end
    end
    if not best then
        self.resolving = nil
        return
    end
    local r = self.resolving
    if not r or r.thing.key ~= best.key or r.thing.space ~= best.space then
        r = { thing = best, held = 0 }
        self.resolving = r
    end
    r.held = r.held + dt
    if r.held >= Resolve.holdS then
        self:learn(best, Level.Located, "resolve")
        self.resolving = nil
    end
end

-- The system scan -------------------------------------------------------------------------------------

---Starts charging the system scan; false while it charges or cools down (or discovery is off).
---@return boolean
function DiscoverySystem:startScan()
    if not Knowledge:enabled() or self.charging or self.cooldown > 0 or not PlayerManager:getShip() then return false end
    self.charging = { left = Scan.chargeS }
    require("Shared.Helpers.WorldEvents"):report("PlayerUsed", { action = "scan" })
    return true
end

---How far the scan has charged (0..1), or nil while it does not charge; and the cooldown left.
---@return number|nil charge, number cooldown
function DiscoverySystem:scanState()
    local charge = self.charging and (1 - self.charging.left / Scan.chargeS) or nil
    return charge, self.cooldown
end

---The scan's pulse: every thing within its radius is detected (located when very near), and the
---system's things are counted by kind.
---@param ship Entity
function DiscoverySystem:scan(ship)
    self:refresh()
    self.cooldown = Scan.cooldownS
    local here = QueryKinds.positionOf(ship)
    local radius, locate = Scan.radius * self.reach, Scan.locate * self.reach
    local counts, found = {}, 0
    for _, thing in ipairs(self.things) do
        counts[thing.what] = (counts[thing.what] or 0) + 1
        local pos = DiscoveryThings.positionOf(thing)
        local d = pos and pos:distance(here)
        -- A star is located from anywhere; a strong signal is heard from farther.
        local reachOf = radius * (thing.what == "signal" and thing.size or 1)
        if thing.what == "star" or (d and d <= locate) then
            if self:learn(thing, Level.Located, "scan") then found = found + 1 end
        elseif d and d <= reachOf then
            if self:learn(thing, Level.Detected, "scan", d) then found = found + 1 end
        end
    end
    Knowledge:noteScan(counts)
    Atlas:noteScanned()
    Log.Info("[Discovery] system scan: %d things in the system, %d newly found", #self.things, found)
    WorldEvents:report("SystemScanned", { found = found })
end

---Whether a detected thing of a kind (`what`) is near enough to the player's ship to be resolved.
---@param what string
---@return boolean
function DiscoverySystem:canResolve(what)
    local ship = PlayerManager:getShip()
    local here = ship and QueryKinds.positionOf(ship)
    if not here then return false end
    for _, thing in ipairs(self.things) do
        if thing.what == what and Knowledge:levelOf(thing.space, thing.key) == Level.Detected then
            local pos = DiscoveryThings.positionOf(thing)
            if pos and pos:distance(here) <= Resolve.range * self.reach then return true end
        end
    end
    return false
end

---The survey under way, for the HUD: the thing, how far (0..1) and the level it will reach.
---@return DiscoveryThing|nil, number, integer|nil
function DiscoverySystem:surveyState()
    local s = self.surveying
    if not s then return nil, 0, nil end
    return s.thing, math.min(1, s.held / s.need), s.level
end

---The resolve under way, for the HUD: the thing and how far (0..1).
---@return DiscoveryThing|nil, number
function DiscoverySystem:resolveState()
    local r = self.resolving
    if not r then return nil, 0 end
    return r.thing, math.min(1, r.held / Resolve.holdS)
end

return DiscoverySystem()

-- Checks wild space as the running game keeps it, on a generated galaxy with a stand-in for the game, without a scene:
-- - a wormhole that opens by itself leads to another cluster, can be crossed while it lasts, is no link, and is gone
--   after its time; a realm learns from one only once; New Game can leave them out;
-- - a realm that has saved enough sets out, its gates stand half built, and once done the system is settled and the
--   way open; one whose system somebody else took leaves the way as it was;
-- - a new pair of gates opens once its goods are there and its time is over, and doesn't fall into ruin;
-- - a system without a way out has a beacon to go home to, and one with a way none;
-- - an unsettled system is seeded without a single faction;
-- - an expedition's guards fly in the wing of its ship, whose order to jump came first;
-- - a loaded game finds an expedition's ship again with its guards.
-- Logs each failed check and ends with a failure exit code. Design: doc/script/travel-and-weather.md
--
-- Run: LTHEORY_MUTE=1 LTHEORY_BACKGROUND=1 ./bin/ltr Travel/WildSpaceTest
local Application = require("States.Application")
local History = require("Shared.History")
local Galaxy = require("Shared.Galaxy")
local GalaxySettings = require("Config.Gen.Rulesets.Galaxy.GalaxySettings")
local Rulesets = require("Config.Gen.Rulesets")

local Ways = History.Ways

---@class WildSpaceTest: Application
local WildSpaceTest = Subclass("WildSpaceTest", Application)

function WildSpaceTest:check(ok, what, ...)
    if ok then
        self.passed = self.passed + 1
    else
        self.failed = self.failed + 1
        Log.Warn("WildSpaceTest: FAILED: " .. what, ...)
    end
    return ok
end

---A galaxy with its history, and a stand-in for the game in a system of its start region.
function WildSpaceTest:world()
    local graph = Galaxy.Generator.generate(GalaxySettings.apply(Rulesets.Galaxies.StandardGalaxy,
        { count = 100, connection = "Normal", clustering = "Normal", stableWormholes = "Normal", dimensions = 2 }), 5)
    self.graph = graph
    self.model = History.runOnGalaxy(graph, 5, 1000, { legends = false, model = { spread = "StandardSpread" } })
    self.game = { galaxy = graph, galaxySystem = graph.start, gates = {}, scenario = { galaxySettings = {} } }
    self.gates = require("Modules.Travel.Managers.GateManager"):gatesOf(graph, self.model)
    require("Modules.History").Genesis.last = { model = self.model }
end

function WildSpaceTest:passing()
    local Passing = require("Modules.Travel.Systems.PassingWormholeSystem")
    local graph, from = self.graph, self.graph.start
    Passing:clear()
    Passing:setGame(self.game)
    Passing.tell = function() end
    Passing:tick(0)
    local at = Passing.nextAt
    self:check(at and at >= Config.game.passingWormholes.leastS, "none opens in the first minutes")
    Passing:tick(at)
    local passing = Passing.list[1]
    if not self:check(passing, "one opens when its time has come") then return end
    self:check(graph.systems[passing.b].cluster ~= graph.systems[from].cluster, "it leads to another cluster")
    self:check(self.gates:crossable(from, passing.b) and self.gates:crossable(passing.b, from), "it is open both ways")
    local linked = false
    for _, id in ipairs(graph.systems[from].links) do linked = linked or id == passing.b end
    self:check(not linked, "it is no link")
    local owner = self.model.systems[from].owner
    if owner then
        local before = self.model.factions[owner].research
        passing.found = {}
        self:check(Passing:teach(passing, owner) and not Passing:teach(passing, owner), "a realm learns from it once")
        self:check(self.model.factions[owner].research > before, "which brings its research on")
    end
    Passing:tick(passing.closesAt - 100)
    self:check(#Passing.list == 1 and passing.warned == 180, "it warns before it closes")
    Passing:tick(passing.closesAt + 1)
    self:check(#Passing.list == 0 and not self.gates:between(from, passing.b), "it closes")
    self.game.scenario.galaxySettings.unstableWormholes = false
    self:check(not Passing:isOn(), "New Game leaves them out")
    self.game.scenario.galaxySettings = {}
    Passing:clear()
end

function WildSpaceTest:expeditions()
    local Expeditions = require("Modules.Travel.Systems.ExpeditionSystem")
    local model = self.model
    Expeditions:clear()
    Expeditions:setGame(self.game)
    Expeditions.appear = function() end
    Expeditions:look(model, 0)
    local atIt = #Expeditions.list
    local realms = #model:territory()
    self:check(atIt <= 0.3 * realms, "few are at it as the game begins (%d of %d realms)", atIt, realms)
    for _, expedition in ipairs(Expeditions.list) do
        local way = model.ways[expedition.work.way]
        self:check(expedition.stage == "build" and way.state ~= "none", "a realm that had the money is at it already")
    end
    -- The rest have plenty from now on.
    for id in pairs(Expeditions.funds) do Expeditions.funds[id], Expeditions.nextAt[id] = 1e7, 0 end
    Expeditions.game.galaxySystem = -1
    Expeditions:look(model, 600)
    if not self:check(#Expeditions.list > atIt, "a realm with the money sets out") then return end
    local expedition
    for i = atIt + 1, #Expeditions.list do
        local e = Expeditions.list[i]
        if e.work.settles and e.was == "none" then expedition = expedition or e end
    end
    if not self:check(expedition, "one of them settles a wild system") then return end
    local work = expedition.work
    self:check(expedition.at - 600 >= 300 and expedition.at - 600 <= 1800, "its drive charges for 5 to 30 minutes")
    self:check(not Expeditions:step(model, expedition, expedition.at), "it is not done with the jump")
    self:check(model.ways[work.way].state == "building" and not self.gates:crossable(expedition.from, work.system),
        "its gates stand half built")
    self:check(Expeditions:step(model, expedition, expedition.at), "it is done in the end")
    self:check(model.systems[work.system].owner ~= nil and Ways.works(model.ways[work.way].state),
        "the system is settled and the way open")
    for _, other in ipairs(Expeditions.list) do
        if other ~= expedition and other.stage == "charge" and other.was == "none" and other.work.settles
            and not model.systems[other.work.system].owner then
            Expeditions:cross(model, other, 0)
            model.systems[other.work.system].owner = expedition.faction
            self:check(Expeditions:step(model, other, 1) and model.ways[other.work.way].state == "none",
                "one that comes too late leaves the way as it was")
            model.systems[other.work.system].owner = nil
            break
        end
    end
    Expeditions:clear()
    self.game.galaxySystem = self.graph.start
end

function WildSpaceTest:building()
    local Mend = require("Modules.Travel.Systems.GateMendSystem")
    local model = self.model
    local index, way
    for i, w in ipairs(model.ways) do
        if w.state == "none" and not model.systems[w.a].owner and not model.systems[w.b].owner then
            index, way = i, w
            break
        end
    end
    if not self:check(way, "the galaxy has a way without gates between wild systems") then return end
    local missing, share = Mend.missing(way)
    self:check(#missing == #Config.game.mendGate.goods and share == 0, "a new pair takes all its goods")
    local new = missing[1].count
    way.state = "derelict"
    self:check(Mend.missing(way)[1].count < new, "a derelict one takes less")
    way.brought = {}
    for _, g in ipairs(Mend.bill(way)) do way.brought[g.item.name] = g.count end
    missing, share = Mend.missing(way)
    self:check(#missing == 0 and share == 1, "it has all it needs")
    way.readyAt = 100
    Mend:tick(model, 50)
    self:check(way.state == "derelict", "it takes its time")
    Mend:tick(model, 100)
    self:check(Ways.works(way.state) and not way.brought and not way.readyAt, "it opens")
    model:process("spread"):abandon(model)
    self:check(Ways.works(model.ways[index].state), "it doesn't fall into ruin for want of a holder")
end

function WildSpaceTest:beacons()
    local Expeditions = require("Modules.Travel.Systems.ExpeditionSystem")
    local gates, dark = self.gates, nil
    gates:refresh()
    for id, list in ipairs(gates.bySystem) do
        local works = false
        for _, gate in ipairs(list) do works = works or gates.works(gate) end
        if not works then dark = dark or id end
    end
    if self:check(dark, "a system has no way out") then
        self.game.galaxySystem = dark
        local to = Expeditions:beacon()
        self:check(to and to ~= dark, "it has a beacon to go home to")
        local kept = Expeditions.wayHome
        self:check(Expeditions:beacon() == to and Expeditions.wayHome == kept, "which is not looked for again")
        gates.changes = gates.changes + 1
        self:check(Expeditions:beacon() == to and Expeditions.wayHome ~= kept, "until the gates change")
        local seeded = History.Seeder.seed(self.model, { factions = { {} }, relations = {} }, dark)
        self:check(#seeded.factions == 0, "nobody lives there")
    end
    self.game.galaxySystem = self.graph.start
    self:check(Expeditions:beacon() == nil, "where there is a way, none is needed")
end

---Calls `run` with some functions of some objects replaced.
---@param stands table[] { object, { name = function } } each
---@param run fun()
local function with(stands, run)
    local kept = {}
    for i, stand in ipairs(stands) do
        kept[i] = {}
        for name, fn in pairs(stand[2]) do kept[i][name], stand[1][name] = rawget(stand[1], name), fn end
    end
    run()
    for i, stand in ipairs(stands) do
        for name in pairs(stand[2]) do stand[1][name] = kept[i][name] end
    end
end

---An expedition's ships as they come up at the system's edge: the guards are in the wing of the ship that jumps.
function WildSpaceTest:setsOut()
    local Registry = require("Core.ECS.Registry")
    local Entity = require("Core.ECS.Entity")
    local Economy = require("Modules.Economy.Components")
    local Formations = require("Modules.Formations.Components")
    local FormationSystem = require("Modules.Formations.Systems.FormationSystem")
    local Expeditions = require("Modules.Travel.Systems.ExpeditionSystem")
    local leader, made, ordered = Entity.Create("Leader"), {}, false
    -- `expeditions` had none of them come up.
    Expeditions.appear = nil
    Expeditions:clear()
    local function edge() return Position(0, 0, 0), Vec3d(1, 0, 0) end
    Expeditions:setGame({ galaxySystem = 1, systemEdgeToward = edge })
    local spawner = { startPending = function() end, spawnAgent = function()
        made[#made + 1] = Entity.Create("Ship " .. #made + 1, Economy.Ownership(leader.id), Economy.EconomyAgent())
        return made[#made]
    end }
    local drives = { isNextDoor = function() return true end, begin = function() return false end }
    local function entryOf() return { leader = leader } end
    local function canTake() return nil end
    -- What an order does to a wing the ship is in (`AgentCommands:stopWork`).
    local function issue(_, ship)
        ordered = true
        FormationSystem:leave(ship)
    end
    with({
        { require("Modules.Spawning.Systems.SpawnerSystem"), spawner },
        { require("Modules.People.Managers.PeopleManager"), { commandOf = function() return {} end } },
        { require("Modules.Economy.Managers.AgentCommands"), { canTake = canTake, issue = issue } },
        { require("Modules.Convoys.Systems.ConvoySystem"), { entryOf = entryOf } },
        { require("Modules.Travel.Systems.WormholeDriveSystem"), drives },
    }, function() Expeditions:appear({ id = 1, began = 0, work = { system = 7 } }, 0) end)
    local wing = made[1] and FormationSystem:formationOf(made[1])
    local members = wing and wing:get(Formations.Formation):getMembers() or {}
    self:check(ordered and #made == 1 + Config.game.expeditions.guards, "the ship is ordered to jump")
    self:check(#made > 0 and #members == #made and members[1] == made[1].id, "and leads its guards in its wing (%d)",
        #members)
    if wing then FormationSystem:disband(wing) end
    for _, ship in ipairs(made) do Registry:destroyEntity(ship) end
    Registry:destroyEntity(leader)
    Expeditions:clear()
end

---The ships of an expedition that a loaded game brings back: the one that charges, and its guards.
function WildSpaceTest:guards()
    local Registry = require("Core.ECS.Registry")
    local Entity = require("Core.ECS.Entity")
    local Economy = require("Modules.Economy.Components")
    local Travel = require("Modules.Travel.Components")
    local FormationSystem = require("Modules.Formations.Systems.FormationSystem")
    local Convoys = require("Modules.Convoys.Systems.ConvoySystem")
    local Expeditions = require("Modules.Travel.Systems.ExpeditionSystem")
    local leader, made = Entity.Create("Leader"), {}
    for i = 1, 4 do made[i] = Entity.Create("Ship " .. i, Economy.Ownership(leader.id)) end
    local drive = Travel.WormholeDrive(true)
    drive.to = 7
    made[1]:add(drive)
    local wing = FormationSystem:create("Vanguard", { made[1], made[2], made[3] }, { paceShare = 0 })
    local entryOf = Convoys.entryOf
    Convoys.entryOf = function() return { leader = leader } end
    local ids = Expeditions:findShips({ work = { system = 7 } })
    self:check(ids and #ids == 3 and ids[1] == made[1].id and ids[2] == made[2].id and ids[3] == made[3].id,
        "a load finds the expedition's ship and its guards, and no other ship of the realm")
    self:check(Expeditions:findShips({ work = { system = 8 } }) == nil, "and none that charges for another system")
    Convoys.entryOf = entryOf
    FormationSystem:disband(wing)
    for _, ship in ipairs(made) do Registry:destroyEntity(ship) end
    Registry:destroyEntity(leader)
end

function WildSpaceTest:onInit()
    self.passed, self.failed = 0, 0
    self:world()
    self:passing()
    self:expeditions()
    self:building()
    self:beacons()
    self:setsOut()
    self:guards()
    Log.Info("WildSpaceTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return WildSpaceTest

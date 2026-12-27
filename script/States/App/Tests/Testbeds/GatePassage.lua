-- Gate passage testbed: starts a Galaxy game and has ships go through the home system's gate while a camera
-- of its own looks on (`GatePassageSystem`), one case after the other (`CASES`): a destroyer is held half through,
-- seen from in front, from the side and from behind, and breaks off there; a corvette is destroyed in the mouth; a
-- freighter of the player's, its hold full, gets the order to jump, is a record in transit once it is through and
-- comes back out of the same gate; so does a frigate, a drone out beside it, and the wormhole closes behind it; a wing
-- comes out one after the other; and a frigate goes and comes back while nobody is near. A case that fails, or
-- takes too long, is logged and left for the next. Checks each one, and that no ship touches another or the ring,
-- and ends with a failure exit code when a check failed.
--
--   LTHEORY_PASSAGE_SHOTS   a folder: screenshots of every phase
--   LTHEORY_PASSAGE_KIND    the ship that gets the order (default Frigate)
--   LTHEORY_PASSAGE_CASES   the cases to play, by number with commas between (default all)
local Scenarios = require('Config.Scenarios')
local Registry = require('Core.ECS.Registry')
local Economy = require('Modules.Economy.Components')
local Physics = require('Modules.Physics.Components')
local Rendering = require('Modules.Rendering.Components')
local Travel = require('Modules.Travel')
local AgentCommands = require('Modules.Economy.Managers.AgentCommands')
local FarAssets = require('Modules.Player.Managers.FarAssets')
local MarketplaceSystem = require('Modules.Economy.Systems.MarketplaceSystem')
local PeopleManager = require('Modules.People.Managers.PeopleManager')
local PlayerManager = require('Modules.Player.Managers.PlayerManager')
local SpawnerSystem = require('Modules.Spawning.Systems.SpawnerSystem')
local CameraEntity = require('Modules.Cameras.Entities').Camera
local CameraManager = require('Modules.Cameras.Managers.CameraManager')
local HullCut = require('Shared.Rendering.HullCut')
local UserSettings = require('Shared.UserSettings')
local CoreComponents = require('Modules.Core.Components')
local DestructionSystem = require('Modules.Salvage.Systems.DestructionSystem')
local Drones = require('Modules.Drones')
local InventoryManager = require('Modules.Economy.Managers.InventoryManager')
local Items = require('Shared.Registries.Items')
local Game = require('States.App.LTheoryRedux')

---@class GatePassageTestbed: LimitTheoryRedux
local GatePassage = Subclass("GatePassageTestbed", Game)

local SHOTS = os.getenv('LTHEORY_PASSAGE_SHOTS')
local KIND = os.getenv('LTHEORY_PASSAGE_KIND') or "Frigate"
-- Frames the system settles before anything flies, and a view does before its picture.
local SETTLE_FRAMES, VIEW_FRAMES = 150, 24
-- The most seconds each step may take.
local STEP_S = 100
-- What happens, in this order: a step to start with, and what it is about.
local CASES = {
    { step = "through", name = "a destroyer breaks off half through", kind = "Destroyer", breaksOff = true },
    { step = "lost", name = "a corvette is destroyed in the mouth" },
    { step = "order", name = "a loaded freighter jumps on an order, and comes back", kind = "Freighter",
        isLoaded = true },
    { step = "order", name = "a ship jumps on an order, and comes back" },
    { step = "close", name = "the wormhole closes" },
    { step = "wing", name = "a wing comes out" },
    { step = "unseen", name = "a ship goes and comes with nobody near" },
}
local PLAYED = os.getenv('LTHEORY_PASSAGE_CASES')
if PLAYED then
    for i = #CASES, 1, -1 do
        if not ("," .. PLAYED .. ","):find("," .. i .. ",", 1, true) then table.remove(CASES, i) end
    end
end
-- The wing that comes out together.
local WING = { "Fighter", "Fighter", "Corvette", "Fighter", "Frigate", "Fighter" }
-- Places the camera looks from, and at, in the gate's frame (mouth radii: along its right, up and forward axes).
local VIEWS = {
    front = { { 0.9, 0.45, 2.3 }, { 0, 0, 0 } },
    side = { { 0.8, 0.22, 0.3 }, { 0, 0, 0.05 } },
    behind = { { 0.7, 0.35, -2.2 }, { 0, 0, 0 } },
    wide = { { 2.6, 1.2, 5.0 }, { 0, 0, 0.8 } },
    nearFront = { of = "ship", { 0.6, 0.4, 2.0 }, { 0, 0, 0.35 } },
    nearSide = { of = "ship", { 1.6, 0.25, 0.5 }, { 0, 0, 0.4 } },
    nowhere = { { 60, 30, 240 }, { 60, 30, 400 } },
}

local scenario = {}
for key, value in pairs(Scenarios.find("Galaxy")) do scenario[key] = value end
scenario.historyYears = 100
GatePassage.autostartScenario = scenario
GatePassage.autostartSeed = 7

function GatePassage:onInit()
    Game.onInit(self)
    self.captureMode = SHOTS ~= nil
end

function GatePassage:captureTick()
    if not self.shot then return end
    local path = self.shot
    self.shot = nil
    self:captureSave(path)
    Log.Info("GatePassage: saved %s", path)
end

function GatePassage:check(ok, what, ...)
    if ok then
        self.passed = (self.passed or 0) + 1
        Log.Info("GatePassage: ok - " .. what, ...)
    else
        self.failed = (self.failed or 0) + 1
        Log.Warn("GatePassage: FAILED: " .. (select('#', ...) > 0 and what or what:gsub('%%', '%%%%')), ...)
    end
    return ok
end

function GatePassage:finish()
    Log.Info("GatePassage: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

---A place in the gate's frame, in mouth radii.
---@param p number[] Along its right, up and forward axes
---@return Position
function GatePassage:at(p)
    local m, radius, f, r = Travel.GateManager:frameOf(self.gate)
    local u = Vec3f(f.y * r.z - f.z * r.y, f.z * r.x - f.x * r.z, f.x * r.y - f.y * r.x)
    local a, b, c = p[1] * radius, p[2] * radius, p[3] * radius
    return Position(m.x + r.x * a + u.x * b + f.x * c, m.y + r.y * a + u.y * b + f.y * c,
        m.z + r.z * a + u.z * b + f.z * c)
end

---How far in front of the mouth a place is (game units; below 0: behind it).
---@param p Position
---@return number
function GatePassage:front(p)
    local m, _, f = Travel.GateManager:frameOf(self.gate)
    return (p.x - m.x) * f.x + (p.y - m.y) * f.y + (p.z - m.z) * f.z
end

---A place beside the lane of a ship in the mouth, in half lengths of the ship.
---@param p number[] Toward the middle of the mouth, up and out of it
---@param passage GatePassage
---@return Position
function GatePassage:beside(p, passage)
    local frame, half = passage.frame, passage.half
    local m, r, u, f = frame.mouth, frame.r, frame.u, frame.f
    local a, b, c = passage.x + (passage.x > 0 and -1 or 1) * p[1] * half, passage.y + p[2] * half, p[3] * half
    return Position(m.x + r.x * a + u.x * b + f.x * c, m.y + r.y * a + u.y * b + f.y * c,
        m.z + r.z * a + u.z * b + f.z * c)
end

---Looks from one of `VIEWS`.
---@param name string
---@param passage GatePassage|nil The ship a view of a ship is of
function GatePassage:look(name, passage)
    if not self.camera then
        self.camera = CameraEntity()
        CameraManager:registerCamera("GatePassage", self.camera)
    end
    local view = VIEWS[name]
    local from = passage and view.of and self:beside(view[1], passage) or self:at(view[1])
    local to = passage and view.of and self:beside(view[2], passage) or self:at(view[2])
    local transform = self.camera:get(Physics.Transform)
    transform:setPos(from)
    transform:setRot(Quat.FromLookUp(Vec3f(to.x - from.x, to.y - from.y, to.z - from.z):normalize(), Vec3f(0, 1, 0)))
    self:holdCamera()
    self.view, self.viewed = name, 0
end

---@param name string
function GatePassage:take(name)
    if SHOTS then self.shot = string.format("%s/%s.png", SHOTS, name) end
end

---Starts a step.
---@param step string
function GatePassage:go(step)
    self.step, self.stepAt, self.frames = step, Engine:getTime(), 0
end

---@param ship Entity
function GatePassage:passageOf(ship)
    return Travel.PassageSystem.passages[ship.id]
end

---Holds a ship half through and sees it from every side.
---@param ship Entity
---@param name string Its pictures'
---@return boolean done
function GatePassage:lookRound(ship, name)
    local passage = self:passageOf(ship)
    if not passage then
        self:check(false, "it is held half through")
        return true
    end
    -- As far as the plane through its middle.
    passage.at = passage.glide + 1.1 * passage.half / passage.speed
    self.viewed = self.viewed + 1
    if self.viewed < VIEW_FRAMES then return false end
    if self.viewed == VIEW_FRAMES then
        self:take(name .. "-" .. self.view)
        return false
    end
    -- (The picture is saved after the step that asked for it: the camera moves on in the next one.)
    local next = ({ nearFront = "nearSide", nearSide = "front", front = "behind" })[self.view]
    if not next then return true end
    self:look(next, passage)
    return false
end

---Spawns a ship of the player's before the mouth, under its captain's order to stay.
---@param kind string
---@param p number[] In mouth radii
---@return Entity
function GatePassage:spawn(kind, p)
    local ship = SpawnerSystem:spawnAgent({ kind = kind, position = self:at(p), owner = PlayerManager:getPlayer(),
        awaitsOrders = true })
    self.ships[#self.ships + 1] = ship
    return ship
end

---Goes on to the next case, or ends after the last one. What the case before left behind goes.
---@param why string|nil Why the one before could not go on
function GatePassage:nextCase(why)
    if why then self:check(false, "%s: %s", self.case and self.case.name or "the start", why) end
    for _, ship in ipairs(self.ships or {}) do
        if Registry:hasEntity(ship) then
            local passage = self:passageOf(ship)
            if passage then Travel.PassageSystem:finish(passage) end
            Registry:destroyEntity(ship, Enums.Registry.EntityDestroyMode.DestroyChildren)
        end
    end
    -- What the running case keeps for itself.
    self.ships, self.c = {}, {}
    self.caseAt = (self.caseAt or 0) + 1
    self.case = CASES[self.caseAt]
    if not self.case then
        self:check((self.leastRing or 0) > 0, "no ship touched the ring (%.2f radii to it at least)",
            self.leastRing or 0)
        -- (The cases played may never have two in the mouth at once.)
        if self.leastShip then
            self:check(self.leastShip > 0, "nor another in the mouth (%.2f radii between them at least)",
                self.leastShip)
        end
        return self:finish()
    end
    Log.Info("GatePassage: case %d, %s", self.caseAt, self.case.name)
    self:look("wide")
    self:go(self.case.step)
end

GatePassage.steps = {}

function GatePassage.steps:settle()
    if self.frames < SETTLE_FRAMES then return end
    local best
    for toward in pairs(self.gates or {}) do
        if not Travel.EntrySystem:closedWhy(toward) and (not best or toward < best) then best = toward end
    end
    if not self:check(best ~= nil, "the home system has a working gate") then return self:finish() end
    self.home, self.toward, self.gate = self.galaxySystem, best, self.gates[best]
    self.hudHidden = true
    for i, quality in ipairs(UserSettings.volumeQualities) do
        if quality.quality == "high" then GameState.render.volumeQuality = i end
    end
    -- The player's ship out of the way, where it opens no gate.
    self:placeShip(self.playerShip, self:at({ 9, 3, 9 }), Vec3f(1, 0, 0), 0)
    self:nextCase()
end

-- A ship goes through and is gone; or it breaks off as it has begun to sink in.
function GatePassage.steps:through()
    local case, c = self.case, self.c
    if not c.ship then
        c.ship = self:spawn(case.kind, { 0.3, 0.1, 4 })
        return
    end
    local ship = c.ship
    if not Registry:hasEntity(ship) then
        -- (Its passage ends with the next step of the simulation.)
        if self:passageOf(ship) then return end
        self:check(HullCut.of(ship.id) == nil and not case.breaksOff, "the %s is through", case.kind)
        return self:nextCase()
    end
    if self.frames < 40 then return end
    if not c.asked then
        local flies, waits = Travel.PassageSystem:leave(ship, self.gate, function() return not c.isOff end,
            function() Registry:destroyEntity(ship, Enums.Registry.EntityDestroyMode.DestroyChildren) end)
        c.asked = flies
        if not flies and not waits then return self:nextCase("it does not fit through the mouth") end
        return
    end
    local passage = self:passageOf(ship)
    if not c.isSeen then
        if not passage then return self:nextCase("it does not fly") end
        if not c.isHeld then
            if passage.at < passage.glide + 1.1 * passage.half / passage.speed then return end
            c.isHeld = true
            self:check(HullCut.of(ship.id) ~= nil, "the %s is cut at the mouth", case.kind)
            self:look("nearFront", passage)
        end
        if not self:lookRound(ship, "half-in-" .. case.kind) then return end
        c.isSeen, c.isOff = true, case.breaksOff
        self:look("wide")
        return
    end
    if passage and passage.way == "come" and not c.isBack
        and passage.at > 1.1 * passage.half / passage.speed then
        c.isBack = true
        self:take("breaks-off-and-comes-back")
    end
    if passage or not case.breaksOff then return end
    self:check(HullCut.of(ship.id) == nil and self:front(ship:get(Physics.RigidBody):getRigidBody():getPos()) > 0,
        "the %s broke off and is out again, whole", case.kind)
    self:nextCase()
end

-- A corvette is destroyed as it is half through: it goes nowhere.
function GatePassage.steps:lost()
    local c = self.c
    if not c.ship then
        c.ship = self:spawn("Corvette", { 0.2, 0.1, 2.5 })
        return
    end
    local ship = c.ship
    if self.frames < 40 then return end
    local there = Registry:hasEntity(ship)
    if not c.lostAt then
        if not there then return self:nextCase("it is gone before it was destroyed") end
        if not Travel.PassageSystem:leave(ship, self.gate, function() return true end,
            function() c.wentOn = true end) then return end
        local passage = self:passageOf(ship)
        if passage.at < passage.glide then self:look("front") end
        if passage.at < passage.glide + 1.1 * passage.half / passage.speed then return end
        c.lostAt, c.z = self.frames, self:front(ship:get(Physics.RigidBody):getRigidBody():getPos())
        ship:get(CoreComponents.Health):setCurrentHealth(0)
        DestructionSystem:begin(ship, "small")
        return
    end
    local since = self.frames - c.lostAt
    for i, frames in ipairs({ 4, 14 }) do
        if since >= frames and (c.shots or 0) < i then
            c.shots = i
            return self:take("destroyed-in-the-mouth-" .. i)
        end
    end
    if there and since >= 10 and not c.drifts then
        c.drifts = true
        self:check(self:front(ship:get(Physics.RigidBody):getRigidBody():getPos()) > c.z, "its wreck drifts back out")
    end
    if c.shots ~= 2 or self:passageOf(ship) then return end
    self:check(c.wentOn == nil, "the destroyed corvette did not go on")
    self:check(HullCut.of(ship.id) == nil, "and nothing is left of its passage")
    self:nextCase()
end

-- The wormhole closes as no ship uses it any more.
function GatePassage.steps:close()
    local c, mouth = self.c, Travel.EntrySystem.mouth
    if self.view ~= "behind" and not c.isShut then self:look("behind") end
    if mouth then
        local width = mouth.lane.width
        for i, least in ipairs({ 0.97, 0.6, 0.25 }) do
            if width < least and (c.shots or 0) < i then
                c.shots = i
                return self:take(string.format("closing-from-behind-%d", i))
            end
        end
        return
    end
    if not c.isShut then
        c.isShut, c.shutAt = true, Engine:getTime()
        self:check((c.shots or 0) >= 2, "it was seen closing (%d pictures)", c.shots or 0)
        return self:look("wide")
    end
    -- The calm surface is back.
    if Engine:getTime() - c.shutAt < 4 then return end
    self:check(Travel.GuideSystem:horizonShown(self.gate.id) == 1,
        "the wormhole closed, and the gate's surface is whole")
    self:take("closed")
    self:nextCase()
end

---Fills a ship's hold with steel.
---@param ship Entity
---@param kind string
function GatePassage:load(ship, kind)
    local hold, steel = ship:get(Economy.Inventory), Items.RefinedMaterials.Steel
    local units = hold and math.floor(0.8 * hold:getCapacity() / math.max(steel.mass or 1, 1e-6)) or 0
    self:check(units > 0 and InventoryManager:add(hold, steel.id, units), "the %s has %d of steel aboard", kind, units)
end

function GatePassage.steps:order()
    local c = self.c
    c.kind = self.case.kind or KIND
    if not c.ship then
        c.ship = self:spawn(c.kind, { 0.6, 0.3, 5.5 })
        return
    end
    if self.case.isLoaded then
        if self.frames < 40 then return end
        if not c.isLoaded then
            c.isLoaded = true
            self:load(c.ship, c.kind)
        end
        -- (Its cargo is drawn a moment after it is loaded.)
        if self.frames < 100 then return end
    end
    -- Its captain is at work after the next step of the simulation.
    local agent = PeopleManager:commandOf(c.ship, Economy.EconomyAgent)
    if not agent or not agent.command then return end
    -- One of its drones flies beside it.
    local bay = c.ship:get(Drones.Components.DroneBay)
    if bay and not c.launched then
        local DroneSystem = Drones.DroneSystem
        if not DroneSystem.constructs or not DroneSystem:hullReady(c.ship, bay) then return end
        c.launched = true
        if self:check(DroneSystem:launch(c.ship, bay), "it has a drone out") then
            bay.aboard, c.drone = bay.aboard - 1, bay.out[1]
        end
        return
    end
    local why = AgentCommands:canTake(c.ship, "jump", self.toward)
    if why then return self:nextCase("it can't take the order: " .. tostring(why)) end
    AgentCommands:issue(c.ship, agent, "jump", self.toward)
    c.orderedAt = Engine:getTime()
    self:go("leave")
end

function GatePassage.steps:leave()
    local c = self.c
    local passage = self:passageOf(c.ship)
    if not passage then return end
    if not c.lengthM then
        -- Its own way to the mouth, and what the way through takes by the clock.
        c.lengthM = 2e4 * passage.half
        Log.Info("GatePassage: the %s, %.0f m long, was at the gate after %.1f s; its glide takes %.1f s and the way "
            .. "through the plane %.2f s, at %.0f m/s", c.kind, c.lengthM, Engine:getTime() - c.orderedAt,
            passage.glide, 2.2 * passage.half / passage.speed, 1e4 * passage.speed)
    end
    if not c.glided and passage.at > passage.glide * 0.6 then
        c.glided = true
        return self:take("glides-in-" .. c.kind)
    end
    if passage.at < passage.glide + 1.1 * passage.half / passage.speed then return end
    self:check(HullCut.of(c.ship.id) ~= nil, "its hull is cut at the mouth")
    local bay = c.ship:get(Drones.Components.DroneBay)
    if bay and c.drone then
        self:check(Registry:alive(c.drone) == nil and #bay.out == 0, "its drone is aboard (%d of %d)", bay.aboard,
            bay.capacity)
    end
    local mouth = Travel.EntrySystem.mouth
    self:check(mouth ~= nil and mouth.gate == self.gate and mouth.lane.width == 1,
        "the wormhole stands open for it (%.2f)", mouth and mouth.lane.width or 0)
    self:look("nearFront", passage)
    self:go("half")
end

function GatePassage.steps:half()
    if not self:lookRound(self.c.ship, "half-in-" .. self.c.kind) then return end
    self:look("wide")
    self.c.heldTill = Engine:getTime()
    self:go("gone")
end

function GatePassage.steps:gone()
    local id = self.c.ship.id
    if Registry:hasEntity(self.c.ship) then return end
    -- (Its passage ends with the next step of the simulation.)
    if Travel.PassageSystem.passages[id] then return end
    self:check(HullCut.of(id) == nil, "the %s is through, %.2f s after it was half through", self.c.kind,
        Engine:getTime() - self.c.heldTill)
    if not self:returns() then return end
    self:look("front")
    self:go("back")
end

---Has the ship that jumped last come back at once, from where it went.
---@return boolean
function GatePassage:returns()
    local journey = FarAssets.travelling[#FarAssets.travelling]
    if not journey or journey.to ~= self.toward then
        self:nextCase("it is not on its way")
        return false
    end
    self:check(true, "it is on its way to system %d", self.toward)
    journey.from, journey.to, journey.path = self.toward, self.home, { self.toward, self.home }
    journey.arriveAt = MarketplaceSystem:now()
    local before = {}
    for _, ship in ipairs(SpawnerSystem:getAgents()) do before[ship.entity.id] = true end
    FarAssets:advance(MarketplaceSystem:now())
    local player = PlayerManager:getPlayer()
    for _, ship in ipairs(SpawnerSystem:getAgents()) do
        local ownership = not before[ship.entity.id] and ship.entity:get(Economy.Ownership)
        if ownership and ownership:getOwner() == player.id then self.c.came = ship.entity end
    end
    if not self.c.came then
        self:nextCase("it does not come back")
        return false
    end
    self.ships[#self.ships + 1] = self.c.came
    return true
end

---The ship that came back is before the gate, whole.
function GatePassage:checkBack()
    local came = self.c.came
    local p, _, radius = came:get(Physics.RigidBody):getRigidBody():getPos(), Travel.GateManager:mouthOf(self.gate)
    local off = p:distance(self:at({ 0, 0, 2 })) / radius
    self:check(off < 0.5 and HullCut.of(came.id) == nil, "it is back before the gate, whole (%.2f radii off its place)",
        off)
end

function GatePassage.steps:back()
    local c = self.c
    local passage = self:passageOf(c.came)
    if not c.isOut then
        if not passage or passage.way ~= "come" then return self:nextCase("it does not come out of the gate") end
        c.isOut = true
    end
    if passage then
        if not c.halfOut and passage.at > 1.1 * passage.half / passage.speed then
            c.halfOut = true
            self:take("comes-out-" .. c.kind)
        end
        return
    end
    self:checkBack()
    self:nextCase()
end

function GatePassage.steps:wing()
    local c = self.c
    c.wing = c.wing or {}
    local n = #c.wing
    if n < #WING then
        c.wing[n + 1] = self:spawn(WING[n + 1], { (n % 3 - 1) * 0.9, 0, 3 + math.floor(n / 3) * 0.8 })
        self:check(Travel.PassageSystem:come(c.wing[n + 1], self.gate), "the %s comes through", WING[n + 1])
        return
    end
    local out, cut = 0, 0
    for _, ship in ipairs(c.wing) do
        if not self:passageOf(ship) then out = out + 1 end
        local plane = HullCut.of(ship.id)
        if plane and plane.gone < 0.8 and plane.gone > 0.05 then cut = cut + 1 end
    end
    if cut > 0 and out > 1 and not c.isSeen then
        c.isSeen = true
        return self:take("wing-comes-out")
    end
    if out < #WING then return end
    local held = 0
    local _, radius = Travel.GateManager:mouthOf(self.gate)
    for _, ship in ipairs(c.wing) do
        local agent = PeopleManager:commandOf(ship, Economy.EconomyAgent)
        local at = agent and agent.commandAt
        local d = at and Position(at.x, at.y, at.z):distance(ship:get(Physics.RigidBody):getRigidBody():getPos())
        if d and d < 1.5 * radius and self:front(Position(at.x, at.y, at.z)) > 0 then held = held + 1 end
    end
    self:check(held == #WING, "all are out, and hold before the gate, not behind it (%d of %d)", held, #WING)
    self:nextCase()
end

-- With the camera far off a frigate goes, and comes back: it is simply gone, and there.
function GatePassage.steps:unseen()
    local c = self.c
    if not c.ship then
        self:look("nowhere")
        c.ship = self:spawn("Frigate", { 0.6, 0.3, 5.5 })
        return
    end
    if Registry:hasEntity(c.ship) then
        local agent = PeopleManager:commandOf(c.ship, Economy.EconomyAgent)
        if not agent or not agent.command then return end
        if agent.command ~= "jump" then AgentCommands:issue(c.ship, agent, "jump", self.toward) end
        c.flew = c.flew or self:passageOf(c.ship) ~= nil
        return
    end
    self:check(not c.flew, "nobody near: a frigate goes on without its flight through the mouth")
    if not self:returns() then return end
    self:check(not self:passageOf(c.came), "and comes back without one")
    self:checkBack()
    self:nextCase()
end

---Keeps looking through the scene's own camera: the player's own keys and ship may take it away.
function GatePassage:holdCamera()
    if self.camera and CameraManager:getActiveCameraEntity() ~= self.camera then
        CameraManager:setActiveCamera("GatePassage")
    end
end

---Watches the ships in the mouth: none touches another, or the ring.
function GatePassage:watch()
    local inIt = {}
    local _, radius = Travel.GateManager:mouthOf(self.gate)
    for _, passage in pairs(Travel.PassageSystem.passages) do
        local ship = passage.ship
        local body = passage.isCut and not passage.isHidden and Registry:hasEntity(ship)
            and ship:get(Physics.RigidBody):getRigidBody()
        if body then
            local box, scale = ship:get(Rendering.Render):getMeshes()[1].mesh:getBound(), body:getScale()
            local wide = math.max(-box.lowerx, box.upperx, -box.lowery, box.uppery) * scale
            local x, y, z = passage.x, passage.y, self:front(body:getPos())
            local room = radius - math.sqrt(x * x + y * y) - wide
            self.leastRing = math.min(self.leastRing or math.huge, room / radius)
            for _, o in ipairs(inIt) do
                local along = math.abs(z - o.z) - passage.half - o.half
                local aside = math.sqrt((x - o.x) ^ 2 + (y - o.y) ^ 2) - wide - o.wide
                self.leastShip = math.min(self.leastShip or math.huge, math.max(along, aside) / radius)
            end
            inIt[#inIt + 1] = { x = x, y = y, z = z, wide = wide, half = passage.half }
        end
    end
end

function GatePassage:onInput(data)
    Game.onInput(self, data)
    if not self.playerShip or self.historyTimelapse or self.loadJob then return end
    if not self.step then self:go("settle") end
    self.frames = self.frames + 1
    if self.gate then pcall(self.watch, self) end
    self:holdCamera()
    if self.shot then return end
    local why = Engine:getTime() - self.stepAt > STEP_S and string.format("%s takes over %d s", self.step, STEP_S)
    if not why then
        -- One case that breaks must not take the others with it.
        local ok, err = pcall(GatePassage.steps[self.step], self)
        if ok then return end
        why = tostring(err)
    end
    if self.step == "settle" then
        self:check(false, why)
        return self:finish()
    end
    self:nextCase(why)
end

return GatePassage

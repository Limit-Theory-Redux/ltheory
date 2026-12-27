-- Gate passage testbed: starts a Galaxy game and has ships go through the home system's gate while a camera
-- of its own looks on (`GatePassageSystem`). A frigate of the player's gets the order to jump: it flies to the
-- gate, sinks into the open wormhole and is a record in transit once it is through; as it is half through it is
-- held there and seen from in front, from the side and from behind. Then its journey is over at once and it
-- comes out of the same gate. A loaded freighter and a destroyer follow, the destroyer breaking off half
-- through; a corvette is destroyed in the mouth; a wing comes out one after the other; and a frigate comes back
-- while nobody is near. Checks each step, and that no ship touches another or the ring, and ends with a failure exit
-- code when one failed.
--
--   LTHEORY_PASSAGE_SHOTS   a folder: screenshots of every phase
--   LTHEORY_PASSAGE_KIND    the ship (default Frigate)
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
local STEP_S = 90
-- What is seen half through besides the first ship: a kind, and whether it breaks off there.
local OTHERS = { { kind = "Freighter" }, { kind = "Destroyer", breaksOff = true } }
-- The wing that comes out together.
local WING = { "Fighter", "Fighter", "Corvette", "Fighter", "Frigate", "Fighter" }
-- Places the camera looks from, and at, in the gate's frame (mouth radii: along its right, up and forward axes).
local VIEWS = {
    front = { { 0.9, 0.45, 2.3 }, { 0, 0, 0 } },
    side = { { 0.8, 0.22, 0.3 }, { 0, 0, 0.05 } },
    behind = { { 0.7, 0.35, -2.2 }, { 0, 0, 0 } },
    wide = { { 2.6, 1.2, 5.0 }, { 0, 0, 0.8 } },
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
        Log.Warn("GatePassage: FAILED: " .. what, ...)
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

---Looks from one of `VIEWS`.
---@param name string
function GatePassage:look(name)
    if not self.camera then
        self.camera = CameraEntity()
        CameraManager:registerCamera("GatePassage", self.camera)
    end
    local view = VIEWS[name]
    local from, to = self:at(view[1]), self:at(view[2])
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
    if not self:check(passage ~= nil, "it is held half through") then return true end
    -- As far as the plane through its middle.
    passage.at = passage.glide + 1.1 * passage.half / passage.speed
    self.viewed = self.viewed + 1
    if self.viewed < VIEW_FRAMES then return false end
    self:take(name .. "-" .. self.view)
    local next = ({ front = "side", side = "behind" })[self.view]
    if not next then return true end
    self:look(next)
    return false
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
    -- The player's ship out of the way, where it opens no gate.
    self:placeShip(self.playerShip, self:at({ 9, 3, 9 }), Vec3f(1, 0, 0), 0)
    self:look("wide")
    self.ship = SpawnerSystem:spawnAgent({ kind = KIND, position = self:at({ 0.6, 0.3, 5.5 }),
        owner = PlayerManager:getPlayer(), awaitsOrders = true })
    self:go("order")
end

function GatePassage.steps:order()
    -- Its captain is at work after the next step of the simulation.
    local agent = PeopleManager:commandOf(self.ship, Economy.EconomyAgent)
    if not agent or not agent.command then return end
    -- One of its drones flies beside it.
    local bay = self.ship:get(Drones.Components.DroneBay)
    if bay and #bay.out == 0 then
        local DroneSystem = Drones.DroneSystem
        if not DroneSystem.constructs or not DroneSystem:hullReady(self.ship, bay) then return end
        self:check(DroneSystem:launch(self.ship, bay), "it has a drone out")
        bay.aboard = bay.aboard - 1
        self.drone = bay.out[1]
        return
    end
    local why = AgentCommands:canTake(self.ship, "jump", self.toward)
    if not self:check(not why, "a %s takes the order to jump (%s)", KIND, tostring(why)) then return self:finish() end
    AgentCommands:issue(self.ship, agent, "jump", self.toward)
    self:go("leave")
end

function GatePassage.steps:leave()
    local passage = self:passageOf(self.ship)
    if not passage then return end
    if not self.glided and passage.at > passage.glide * 0.6 then
        self.glided = true
        self:take("1-glides-in")
    end
    if passage.at < passage.glide + 1.1 * passage.half / passage.speed then return end
    self:check(HullCut.of(self.ship.id) ~= nil, "its hull is cut at the mouth")
    local bay = self.ship:get(Drones.Components.DroneBay)
    if bay then
        self:check(self.drone ~= nil and Registry:alive(self.drone) == nil and bay.aboard == bay.capacity,
            "its drone is aboard (%d of %d)", bay.aboard, bay.capacity)
    end
    local mouth = Travel.EntrySystem.mouth
    self:check(mouth ~= nil and mouth.gate == self.gate and mouth.lane.width == 1,
        "the wormhole stands open for it (%.2f)", mouth and mouth.lane.width or 0)
    self:look("front")
    self:go("half")
end

function GatePassage.steps:half()
    if not self:lookRound(self.ship, "2-half") then return end
    self:look("wide")
    self:go("gone")
end

function GatePassage.steps:gone()
    if Registry:hasEntity(self.ship) then return end
    self:check(HullCut.of(self.ship.id) == nil and not self:passageOf(self.ship), "nothing is left of its passage")
    local journey = FarAssets.travelling[#FarAssets.travelling]
    if not self:check(journey ~= nil and journey.to == self.toward, "it is on its way to system %d", self.toward) then
        return self:finish()
    end
    -- Back at once, from where it went.
    journey.from, journey.to, journey.path = self.toward, self.home, { self.toward, self.home }
    journey.arriveAt = MarketplaceSystem:now()
    self:look("front")
    FarAssets:advance(MarketplaceSystem:now())
    self:go("back")
end

function GatePassage.steps:back()
    local _, passage = next(Travel.PassageSystem.passages)
    if not self.came then
        self.came = passage and passage.ship
        if not self:check(passage ~= nil and passage.way == "come", "it comes out of the gate") then
            return self:finish()
        end
    end
    if passage then
        if not self.halfOut and passage.at > 1.1 * passage.half / passage.speed then
            self.halfOut = true
            self:take("3-comes-out")
        end
        return
    end
    local p, at = self.came:get(Physics.RigidBody):getRigidBody():getPos(), self:at({ 0, 0, 2 })
    local _, radius = Travel.GateManager:mouthOf(self.gate)
    local off = p:distance(at) / radius
    self:check(off < 0.2, "and is let go of before it (%.2f radii off its place)", off)
    self:check(HullCut.of(self.came.id) == nil, "whole")
    self:check(FarAssets.game ~= nil and Registry:hasEntity(self.came), "it is a ship of this system again")
    self:placeShip(self.came, self:at({ 12, 0, 12 }), Vec3f(1, 0, 0), 0)
    self:look("wide")
    self.other = 1
    self:go("other")
end

---Spawns a ship of the player's before the mouth, under its captain's order to stay.
---@param kind string
---@param p number[] In mouth radii
---@return Entity
function GatePassage:spawn(kind, p)
    return SpawnerSystem:spawnAgent({ kind = kind, position = self:at(p), owner = PlayerManager:getPlayer(),
        awaitsOrders = true })
end

-- A loaded freighter goes through; a destroyer sinks in and breaks off.
function GatePassage.steps:other()
    local other = OTHERS[self.other]
    if not other then
        self.lost = self:spawn("Corvette", { 0.2, 0.1, 2.5 })
        return self:go("lost")
    end
    if not other.ship then
        other.ship = self:spawn(other.kind, { 0.3, 0.1, 4 })
        return
    end
    local ship = other.ship
    if not Registry:hasEntity(ship) then
        self:check(HullCut.of(ship.id) == nil and not other.breaksOff, "the %s is through", other.kind)
        self.other = self.other + 1
        return self:go("other")
    end
    if self.frames < 40 then return end
    if self.frames == 40 then
        local hold = ship:get(Economy.Inventory)
        local steel = Items.RefinedMaterials.Steel
        local loaded = hold and InventoryManager:add(hold, steel.id,
            math.floor(0.8 * hold:getCapacity() / math.max(steel.mass or 1, 1e-6)))
        self:check(loaded or other.breaksOff, "the %s has a full hold", other.kind)
    end
    -- (Its cargo is drawn a moment after it is loaded.)
    if self.frames < 100 then return end
    if not other.asked then
        local flies, waits = Travel.PassageSystem:leave(ship, self.gate, function() return not other.isOff end,
            function() Registry:destroyEntity(ship, Enums.Registry.EntityDestroyMode.DestroyChildren) end)
        other.asked = flies
        if not flies and not waits then
            self:check(false, "the %s fits through the mouth", other.kind)
            self.other = self.other + 1
            self:go("other")
        end
        return
    end
    local passage = self:passageOf(ship)
    if not other.isSeen then
        if not self:check(passage ~= nil, "the %s flies", other.kind) then return self:finish() end
        if passage.at < passage.glide + 1.1 * passage.half / passage.speed and not other.isHeld then return end
        if not other.isHeld then
            other.isHeld = true
            self:look("front")
        end
        if not self:lookRound(ship, "3-half-" .. other.kind) then return end
        other.isSeen = true
        self:look("wide")
        other.isOff = other.breaksOff
        return
    end
    if passage or not other.breaksOff then return end
    self:check(HullCut.of(ship.id) == nil and self:front(ship:get(Physics.RigidBody):getRigidBody():getPos()) > 0,
        "the %s broke off and is out again, whole", other.kind)
    self:placeShip(ship, self:at({ -12, 0, 12 }), Vec3f(1, 0, 0), 0)
    self.other = self.other + 1
    self:go("other")
end

-- A corvette is destroyed as it is half through: it goes nowhere.
function GatePassage.steps:lost()
    local ship = self.lost
    if self.frames < 40 then return end
    if not Registry:hasEntity(ship) then
        self:check(self.wentOn == nil, "the destroyed corvette did not go on")
        self:check(HullCut.of(ship.id) == nil and not self:passageOf(ship), "and nothing is left of its passage")
        self:look("wide")
        self.wing = {}
        return self:go("wing")
    end
    if not self.isLost then
        if not Travel.PassageSystem:leave(ship, self.gate, function() return true end,
            function() self.wentOn = true end) then return end
        local passage = self:passageOf(ship)
        if passage.at < passage.glide + passage.half / passage.speed then return end
        self.isLost = self.frames
        ship:get(CoreComponents.Health):setCurrentHealth(0)
        DestructionSystem:begin(ship, "small")
        self:look("front")
        return
    end
    if self.frames == self.isLost + 45 then self:take("4-destroyed-in-the-mouth") end
    local out = self:front(ship:get(Physics.RigidBody):getRigidBody():getPos())
    if self.frames == self.isLost + 60 then self:check(out > 0, "its wreck drifts back out") end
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

-- With the camera far off, a frigate's journey ends: it is simply there.
function GatePassage.steps:unseen()
    if self.frames == 1 then
        self:look("nowhere")
        self.late = self:spawn("Frigate", { 0.6, 0.3, 5.5 })
        return
    end
    if self.late and Registry:hasEntity(self.late) then
        local agent = PeopleManager:commandOf(self.late, Economy.EconomyAgent)
        if not agent or not agent.command then return end
        if agent.command ~= "jump" then AgentCommands:issue(self.late, agent, "jump", self.toward) end
        self.flewLate = self.flewLate or self:passageOf(self.late) ~= nil
        return
    end
    if not self.landed then
        local journey = FarAssets.travelling[#FarAssets.travelling]
        if not self:check(journey ~= nil, "nobody near: a frigate goes on all the same") then return self:finish() end
        self:check(not self.flewLate, "and is not flown through the mouth")
        journey.from, journey.to, journey.path = self.toward, self.home, { self.toward, self.home }
        journey.arriveAt = MarketplaceSystem:now()
        self.before = {}
        for _, ship in ipairs(SpawnerSystem:getAgents()) do self.before[ship.entity.id] = true end
        FarAssets:advance(MarketplaceSystem:now())
        self.landed = self.frames
        return
    end
    if self.frames < self.landed + 5 then return end
    local came
    for _, ship in ipairs(SpawnerSystem:getAgents()) do
        if not self.before[ship.entity.id] then came = ship.entity end
    end
    local p = came and came:get(Physics.RigidBody):getRigidBody():getPos()
    local _, radius = Travel.GateManager:mouthOf(self.gate)
    self:check(came ~= nil and not self:passageOf(came) and HullCut.of(came.id) == nil
        and p:distance(self:at({ 0, 0, 2 })) < 0.5 * radius, "and comes back before the gate, whole, with nobody near")
    self:check((self.leastRing or 0) > 0, "no ship touched the ring (%.2f radii to it at least)", self.leastRing or 0)
    self:check((self.leastShip or 0) > 0, "nor another in the mouth (%.2f radii between them at least)",
        self.leastShip or 0)
    self:finish()
end

function GatePassage.steps:wing()
    if #self.wing < #WING then
        local n = #self.wing
        local ship = SpawnerSystem:spawnAgent({ kind = WING[n + 1], owner = PlayerManager:getPlayer(),
            awaitsOrders = true, position = self:at({ (n % 3 - 1) * 0.9, 0, 3 + math.floor(n / 3) * 0.8 }) })
        self.wing[n + 1] = ship
        self:check(Travel.PassageSystem:come(ship, self.gate), "the %s comes through", WING[n + 1])
        return
    end
    local out, cut = 0, 0
    for _, ship in ipairs(self.wing) do
        if not self:passageOf(ship) then out = out + 1 end
        local plane = HullCut.of(ship.id)
        if plane and plane.gone < 0.7 and plane.gone > 0.05 then cut = cut + 1 end
    end
    if cut > 0 and out > 0 and not self.wingShot then
        self.wingShot = true
        self:take("5-wing")
    end
    if out < #WING then return end
    self:check(true, "all %d are out", out)
    local held = 0
    for _, ship in ipairs(self.wing) do
        local agent = PeopleManager:commandOf(ship, Economy.EconomyAgent)
        local at = agent and agent.commandAt
        local d = at and Position(at.x, at.y, at.z):distance(ship:get(Physics.RigidBody):getRigidBody():getPos())
        local _, radius = Travel.GateManager:mouthOf(self.gate)
        if d and d < 1.5 * radius and self:front(Position(at.x, at.y, at.z)) > 0 then held = held + 1 end
    end
    self:check(held == #WING, "and hold before the gate, not behind it (%d of %d)", held, #WING)
    self:look("behind")
    self:go("close")
end

function GatePassage.steps:close()
    if self.frames == 2 then self:take("6-behind-open") end
    if Travel.EntrySystem.mouth then return end
    self:look("wide")
    self:go("closed")
end

function GatePassage.steps:closed()
    -- The calm surface is back.
    if Engine:getTime() - self.stepAt < 4 then return end
    self:check(Travel.GuideSystem:horizonShown(self.gate.id) == 1,
        "the wormhole closed, and the gate's surface is whole")
    if not self.closing then
        self.closing = true
        return self:take("7-closed")
    end
    self:go("unseen")
end

function GatePassage:onInput(data)
    Game.onInput(self, data)
    if not self.playerShip or self.historyTimelapse or self.loadJob then return end
    if not self.step then self:go("settle") end
    self.frames = self.frames + 1
    if self.gate then self:watch() end
    self:holdCamera()
    if self.shot then return end
    if Engine:getTime() - self.stepAt > STEP_S then
        self:check(false, "step %s is over in %d s", self.step, STEP_S)
        return self:finish()
    end
    GatePassage.steps[self.step](self)
end

return GatePassage

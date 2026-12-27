-- Gate passage testbed: starts a Galaxy game and has ships go through the home system's gate while a camera
-- of its own looks on (`GatePassageSystem`). A frigate of the player's gets the order to jump: it flies to the
-- gate, sinks into the open wormhole and is a record in transit once it is through; as it is half through it is
-- held there and seen from in front, from the side and from behind. Then its journey is over at once and it
-- comes out of the same gate. Last, a wing comes out one after the other. Checks each step and ends with a
-- failure exit code when one failed.
--
--   LTHEORY_PASSAGE_SHOTS   a folder: screenshots of every phase
--   LTHEORY_PASSAGE_KIND    the ship (default Frigate)
local Scenarios = require('Config.Scenarios')
local Registry = require('Core.ECS.Registry')
local Economy = require('Modules.Economy.Components')
local Physics = require('Modules.Physics.Components')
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
local Game = require('States.App.LTheoryRedux')

---@class GatePassageTestbed: LimitTheoryRedux
local GatePassage = Subclass("GatePassageTestbed", Game)

local SHOTS = os.getenv('LTHEORY_PASSAGE_SHOTS')
local KIND = os.getenv('LTHEORY_PASSAGE_KIND') or "Frigate"
-- Frames the system settles before anything flies, and a view does before its picture.
local SETTLE_FRAMES, VIEW_FRAMES = 150, 24
-- The most seconds each step may take.
local STEP_S = 90
-- The wing that comes out last.
local WING = { "Fighter", "Fighter", "Corvette", "Fighter", "Frigate", "Fighter" }
-- Places the camera looks from, and at, in the gate's frame (mouth radii: along its right, up and forward axes).
local VIEWS = {
    front = { { 0.9, 0.45, 2.3 }, { 0, 0, 0 } },
    side = { { 0.8, 0.22, 0.3 }, { 0, 0, 0.05 } },
    behind = { { 0.7, 0.35, -2.2 }, { 0, 0, 0 } },
    wide = { { 2.6, 1.2, 5.0 }, { 0, 0, 0.8 } },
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
    CameraManager:setActiveCamera("GatePassage")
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

---Holds the ship half through and sees it from every side.
---@return boolean done
function GatePassage:lookRound()
    local passage = self:passageOf(self.ship)
    if not self:check(passage ~= nil, "it is held half through") then return true end
    -- As far as the plane through its middle.
    passage.at = passage.glide + 1.1 * passage.half / passage.speed
    self.viewed = self.viewed + 1
    if self.viewed < VIEW_FRAMES then return false end
    self:take("2-half-" .. self.view)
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
    local mouth = Travel.EntrySystem.mouth
    self:check(mouth ~= nil and mouth.gate == self.gate and mouth.lane.width == 1,
        "the wormhole stands open for it (%.2f)", mouth and mouth.lane.width or 0)
    self:look("front")
    self:go("half")
end

function GatePassage.steps:half()
    if not self:lookRound() then return end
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
    self:placeShip(self.came, self:at({ 12, 0, 12 }), Vec3f(1, 0, 0), 0)
    self:look("wide")
    self.wing = {}
    self:go("wing")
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
        self:take("4-wing")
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
    if self.frames == 2 then self:take("5-behind-open") end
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
        return self:take("6-closed")
    end
    self:finish()
end

function GatePassage:onInput(data)
    Game.onInput(self, data)
    if not self.playerShip or self.historyTimelapse or self.loadJob then return end
    if not self.step then self:go("settle") end
    self.frames = self.frames + 1
    if self.shot then return end
    if Engine:getTime() - self.stepAt > STEP_S then
        self:check(false, "step %s is over in %d s", self.step, STEP_S)
        return self:finish()
    end
    GatePassage.steps[self.step](self)
end

return GatePassage

--[[
SensorTargetTest: checks what the player's ship's sensor targets, and that the
target panel shows only while it targets something. A bare world of a ship and
a few things to target, without a game: the sensor system runs one step at a
time (SensorSystem:onPostSim).

- The sensor follows the target the player picked (PlayerAim): its target is
  the sensor's own object of it, and none for a thing it has no signature of,
  which stays its target all the same and is one of its objects once it has.
- Letting go of the pick lets go of the sensor's target, and so does a target
  that is destroyed or no longer one (a ship gone to sleep).
- A scenario that picks the sensor's target itself (picksSensorTarget) keeps
  it, whatever the player picks, until it is gone.
- The target panel draws for a target, heard or not, and not without one.

Logs "SensorTargetTest: N checks passed, M failed"; a failure ends with an
error (exit code 1, `Core.Call`).
]]

local Application = require('States.Application')
local Registry = require('Core.ECS.Registry')
local Entity = require('Core.ECS.Entity')
local UniverseScaleConfig = require('Config.Gen.UniverseScaleConfig')
local CoreComponents = require('Modules.Core.Components')
local ConstructComponents = require('Modules.Constructs.Components')
local PhysicsComponents = require('Modules.Physics.Components')
local SensorComponents = require('Modules.Sensors.Components')
local SensorPicture = require('Modules.Sensors.SensorPicture')
local SensorSystem = require('Modules.Sensors.Systems.SensorSystem')
local PlayerAim = require('Modules.Player.Managers.PlayerAim')
local HudElement = require('UI.HmGui.Components.Hud.HudElement')
local SensorTargetPanel = require('UI.HmGui.Components.Hud.Sensor.SensorTargetPanel')
require('UI.HmGui.Components.Hud.HudProfile') -- defines the HUD's elements

---@class SensorTargetTest: Application
local SensorTargetTest = Subclass("SensorTargetTest", Application)

-- Seconds a step takes: longer than a sensor's interval, so every step works its model out.
local STEP = { deltaTime = function() return 1.5 end }

function SensorTargetTest:check(ok, what)
    if ok then
        self.passed = self.passed + 1
    else
        self.failed = self.failed + 1
        Log.Warn("SensorTargetTest: FAILED: %s", what)
    end
end

---What a sensor picks up of a ship.
local function signature(label)
    return SensorComponents.SensorSignature({ kind = "ship", label = label, radius = 20, mw = 50 })
end

---Something the player can target, `metres` ahead of the ship.
local function target(name, metres)
    local transform = PhysicsComponents.Transform()
    transform:setPos(Position(0, 0, metres * UniverseScaleConfig.globalScale))
    return Entity.Create(name, transform, CoreComponents.Health(100), ConstructComponents.Targetable())
end

local function step() SensorSystem:onPostSim(STEP) end

function SensorTargetTest:checkFollowsThePick()
    local raider, silent = target("Raider", 1000), target("Silent", 2000)
    raider:add(signature("Raider"))
    step()
    local sensor = self.ship:get(SensorComponents.Sensor)
    self.sensor = sensor
    self:check(sensor ~= nil and not sensor:hasTarget(), "the ship gets a sensor, with no target before one is picked")
    PlayerAim:pick(raider)
    step()
    local object = sensor:getTarget()
    self:check(sensor:getTargetEntity() == raider and object ~= nil and object.entity == raider,
        "the sensor targets what the player picks: its own object of it")
    PlayerAim:pick(silent)
    step()
    self:check(sensor:getTargetEntity() == silent and sensor:getTarget() == nil and sensor:hasTarget(),
        "a target it has no signature of is its target, but none of its objects")
    silent:add(signature("Silent"))
    step()
    object = sensor:getTarget()
    self:check(object ~= nil and object.entity == silent, "once it has one, it is")
    PlayerAim:clearTarget()
    step()
    self:check(not sensor:hasTarget() and sensor:getTarget() == nil, "the player lets go: no target")
end

function SensorTargetTest:checkLosesTheTarget()
    local sensor = self.sensor
    local doomed, sleeper = target("Doomed", 1000), target("Sleeper", 1500)
    doomed:add(signature("Doomed"))
    sleeper:add(signature("Sleeper"))
    PlayerAim:pick(doomed)
    step()
    self:check(sensor:getTargetEntity() == doomed, "a target to destroy")
    Registry:destroyEntity(doomed)
    step()
    self:check(not sensor:hasTarget() and sensor:getTarget() == nil, "destroyed, it is let go")
    PlayerAim:pick(sleeper)
    step()
    self:check(sensor:getTargetEntity() == sleeper, "a target to put to sleep")
    sleeper:get(ConstructComponents.Targetable):setEnabled(false)
    step()
    self:check(not sensor:hasTarget(), "no longer a target, it is let go")
end

function SensorTargetTest:checkScenarioPicks()
    local sensor = self.sensor
    local own, other = target("Own", 1000), target("Other", 1500)
    own:add(signature("Own"))
    other:add(signature("Other"))
    self.game.scenario.picksSensorTarget = true
    sensor:setTargetEntity(own)
    PlayerAim:pick(other)
    step()
    self:check(sensor:getTargetEntity() == own and sensor:getTarget() ~= nil and sensor:getTarget().entity == own,
        "a scenario's own target stays, whatever the player picks")
    Registry:destroyEntity(own)
    step()
    self:check(not sensor:hasTarget(), "until it is gone")
    self.game.scenario.picksSensorTarget = nil
    PlayerAim:clearTarget()
end

---Whether the target panel draws the sensor's picture now.
---@return boolean
function SensorTargetTest:panelDraws()
    local picture = SensorPicture.build(self.sensor, Vec3f(0, 0, 1), Vec3f(1, 0, 0), Vec3f(0, 1, 0))
    local panel = HudElement.declaration("target-panel").new({})
    panel:update({ sensor = picture }, 0)
    -- Nothing is drawn here: the panel's part is only counted, and the GUI takes any call.
    local gui, render, drawn = Gui, SensorTargetPanel.render, false
    Gui = setmetatable({}, { __index = function() return function() end end })
    SensorTargetPanel.render = function() drawn = true end
    local ok, err = pcall(panel.draw, panel, { s = 1, size = 1, alpha = 1, W = 1920, H = 1080 })
    Gui, SensorTargetPanel.render = gui, render
    if not ok then error(err, 0) end
    return drawn
end

function SensorTargetTest:checkPanel()
    local near, silent = target("Near", 1000), target("Unheard", 2000)
    near:add(signature("Near"))
    step()
    self:check(not self:panelDraws(), "no target: no target panel")
    PlayerAim:pick(near)
    step()
    self:check(self:panelDraws(), "a target: the panel shows it")
    PlayerAim:pick(silent)
    step()
    self:check(self:panelDraws(), "a target it hasn't heard: the panel shows no contact")
    PlayerAim:clearTarget()
    step()
    self:check(not self:panelDraws(), "let go again: no panel")
end

function SensorTargetTest:onInit()
    self.passed, self.failed = 0, 0
    Registry:clear()
    PlayerAim:clear()
    self.ship = Entity.Create("Ship", PhysicsComponents.Transform())
    self.game = { playerShip = self.ship, scenario = { signatures = {} } }
    SensorSystem:enable(self.game)
    self:checkFollowsThePick()
    self:checkLosesTheTarget()
    self:checkScenarioPicks()
    self:checkPanel()
    SensorSystem:disable()
    PlayerAim:clear()
    Log.Info("SensorTargetTest: %d checks passed, %d failed", self.passed, self.failed)
    if self.failed > 0 then error("SensorTargetTest failed") end
    self:quit()
end

return SensorTargetTest

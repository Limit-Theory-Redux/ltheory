-- The chips of ore a mining laser breaks off (`MiningEffectsSystem`), without a scene: one flies to its miner,
-- one whose miner is gone goes too, and one destroyed with its system is forgotten.
-- Logs each check and ends with a failure exit code.
--
--   LTHEORY_MUTE=1 LTHEORY_BACKGROUND=1 ./target/release/ltr Economy/OreChipTest
-- Design: doc/script/economy.md
local Application = require("States.Application")
local Registry = require("Core.ECS.Registry")
local Entity = require("Core.ECS.Entity")
local PhysicsComponents = require("Modules.Physics.Components")
local MiningEffectsSystem = require("Modules.Economy.Systems.MiningEffectsSystem")

---@class OreChipTest: Application
local OreChipTest = Subclass("OreChipTest", Application)

local STEP_S = 0.05
-- How far off its miner a chip starts, in the miner's radii.
local OFF = 50

function OreChipTest:check(ok, what)
    if ok then
        self.passed = self.passed + 1
        Log.Info("OreChipTest: ok - %s", what)
    else
        self.failed = self.failed + 1
        Log.Error("OreChipTest: FAILED: %s", what)
    end
end

---An entity with a body of its own.
---@param name string
---@param x number
---@return Entity entity, RigidBody body
local function bodied(name, x)
    local body = RigidBody.CreateSphere()
    body:setKinematic(true)
    body:setPos(Position(x, 0, 0))
    local entity = Entity.Create(name)
    entity:add(PhysicsComponents.RigidBody()):setRigidBody(body)
    return entity, body
end

---A miner and a chip on its way to it.
---@return Entity ship, Entity chip
local function flying()
    local ship, hull = bodied("Miner", 0)
    local chip, body = bodied("OreChip", OFF * hull:getBoundingRadius())
    MiningEffectsSystem.chips = { { entity = chip, rb = body, velocity = Vec3f(0, 0, 0), life = 0, ship = ship,
        radius = 1 } }
    return ship, chip
end

function OreChipTest:onInit()
    self.passed, self.failed = 0, 0

    local ship, chip = flying()
    MiningEffectsSystem:updateChips(STEP_S)
    self:check(#MiningEffectsSystem.chips == 1 and Registry:hasEntity(chip), "a chip flies to its miner")

    Registry:destroyEntity(ship)
    MiningEffectsSystem:updateChips(STEP_S)
    self:check(#MiningEffectsSystem.chips == 0 and not Registry:hasEntity(chip), "a chip goes with its miner")

    local _, swept = flying()
    Registry:destroyEntity(swept)
    MiningEffectsSystem:updateChips(STEP_S)
    self:check(#MiningEffectsSystem.chips == 0, "a chip destroyed with its system is forgotten")

    local _, left = flying()
    MiningEffectsSystem:clear()
    self:check(#MiningEffectsSystem.chips == 0 and not Registry:hasEntity(left), "a chip goes with its scene")

    Log.Info("OreChipTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return OreChipTest

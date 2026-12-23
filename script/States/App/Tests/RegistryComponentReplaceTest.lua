local Application = require('States.Application')
local Registry    = require("Core.ECS.Registry")
local Component   = require("Core.ECS.Component")

---@class (exact) ReplaceProbeComponent: Component
local ReplaceProbeComponent = Subclass("ReplaceProbeComponent", Component, function(self, tag)
    self:setComponentName("ReplaceProbe")
    self.tag = tag or "?"
end)

---@class (exact) RegistryComponentReplaceTest: Application
---@field done boolean
---@field elapsed number
local RegistryComponentReplaceTest = Subclass("RegistryComponentReplaceTest", Application)

local baselineEntities   = 0
local baselineComponents = 0

function RegistryComponentReplaceTest:onInit()
    self.elapsed       = 0.0
    self.done          = false
    baselineEntities   = Registry:getEntityCount()
    ---@type integer
    local initComponents = Registry:getComponentCount()
    baselineComponents = initComponents
end

---@param data EventData
function RegistryComponentReplaceTest:onSim(data)
    if self.done then return end
    self.done = true
    self.elapsed = self.elapsed + data:deltaTime()

    local NameComponent = require("Modules.Core.Components.NameComponent")

    local entityA = Registry:createEntity()
    Registry:add(entityA, NameComponent("replaceA"))
    local oldComp = Registry:add(entityA, ReplaceProbeComponent("old"))

    local entityB = Registry:createEntity()
    Registry:add(entityB, NameComponent("replaceB"))
    local siblingComp = Registry:add(entityB, ReplaceProbeComponent("sibling"))

    assert(oldComp and siblingComp, "FAIL: initial component insertion returned nil")

    ---@type integer
    local countAfterInsert = Registry:getComponentCount()
    assert(countAfterInsert == baselineComponents + 4,
        "FAIL: unexpected component count after initial add: " .. tostring(countAfterInsert))

    -- Act: replace ReplaceProbeComponent on entityA via Registry:add.
    local newComp = Registry:add(entityA, ReplaceProbeComponent("new"))
    assert(newComp and newComp ~= oldComp, "FAIL: replacement did not return new instance")

    -- Contract 1: component count does not increase on replacement.
    assert(Registry:getComponentCount() == countAfterInsert,
        "FAIL: component count changed on replacement")

    -- Contract 2: Registry:get and Entity:get return the new component.
    assert(Registry:get(entityA, ReplaceProbeComponent) == newComp,
        "FAIL: Registry:get returned stale component")
    assert(entityA:get(ReplaceProbeComponent) == newComp,
        "FAIL: Entity:get returned stale component")
    assert(Registry:get(entityB, ReplaceProbeComponent) == siblingComp,
        "FAIL: sibling component affected by replacement")

    -- Contract 3: Registry:view yields the new component for entityA (not oldComp).
    ---@type table<integer|uint64, ReplaceProbeComponent>
    local viewSeen = {}
    local viewCount = 0
    for entity, comp in Registry:view(ReplaceProbeComponent) do
        viewCount = viewCount + 1
        viewSeen[entity.id] = comp --[[@as ReplaceProbeComponent]]
    end
    assert(viewCount == 2, "FAIL: Registry:view yielded " .. tostring(viewCount) .. " entries, expected 2")
    assert(viewSeen[entityA.id] == newComp,
        "FAIL: Registry:view returned stale component for replaced entity")
    assert(viewSeen[entityB.id] == siblingComp,
        "FAIL: Registry:view returned wrong component for sibling entity")

    -- Contract 4: Registry:each yields the new component for entityA.
    ---@type table<integer|uint64, ReplaceProbeComponent>
    local eachSeen = {}
    local eachCount = 0
    Registry:each(ReplaceProbeComponent, function(entity, comp)
        eachCount = eachCount + 1
        eachSeen[entity.id] = comp --[[@as ReplaceProbeComponent]]
    end)
    assert(eachCount == 2, "FAIL: Registry:each yielded " .. tostring(eachCount) .. " entries, expected 2")
    assert(eachSeen[entityA.id] == newComp,
        "FAIL: Registry:each returned stale component for replaced entity")
    assert(eachSeen[entityB.id] == siblingComp,
        "FAIL: Registry:each returned wrong component for sibling entity")

    -- Contract 5: multi-component Registry:iterEntities also yields the new component.
    ---@type table<integer|uint64, ReplaceProbeComponent>
    local iterSeen = {}
    local iterCount = 0
    for entity, probe in Registry:iterEntities(ReplaceProbeComponent, NameComponent) do
        iterCount = iterCount + 1
        iterSeen[entity.id] = probe --[[@as ReplaceProbeComponent]]
    end
    assert(iterCount == 2, "FAIL: iterEntities yielded " .. tostring(iterCount) .. " entries, expected 2")
    assert(iterSeen[entityA.id] == newComp,
        "FAIL: iterEntities returned stale component for replaced entity")

    -- Contract 6: replacing again via Entity:add keeps count and updates all lookups.
    local thirdComp = entityA:add(ReplaceProbeComponent("third"))
    assert(thirdComp and thirdComp ~= newComp, "FAIL: Entity:add replacement failed")
    assert(Registry:getComponentCount() == countAfterInsert,
        "FAIL: component count changed on Entity:add replacement")
    assert(Registry:get(entityA, ReplaceProbeComponent) == thirdComp,
        "FAIL: Registry:get stale after Entity:add replacement")
    for entity, comp in Registry:view(ReplaceProbeComponent) do
        if entity.id == entityA.id then
            assert(comp == thirdComp, "FAIL: Registry:view stale after Entity:add replacement")
        end
    end

    -- Contract 7: swap-remove after replacement preserves dense/entityMap integrity.
    assert(Registry:remove(entityA, ReplaceProbeComponent) == true,
        "FAIL: Registry:remove failed after replacement")
    assert(Registry:get(entityA, ReplaceProbeComponent) == nil,
        "FAIL: removed component still returned by Registry:get")
    assert(Registry:getComponentCount() == countAfterInsert - 1,
        "FAIL: component count not decremented after remove")

    local remainingCount = 0
    for entity, comp in Registry:view(ReplaceProbeComponent) do
        remainingCount = remainingCount + 1
        assert(entity.id == entityB.id and comp == siblingComp,
            "FAIL: sibling corrupted after swap-remove of replaced component")
    end
    assert(remainingCount == 1, "FAIL: expected 1 remaining component after remove")

    -- Cleanup: restore baseline counts.
    Registry:destroyEntity(entityA)
    Registry:destroyEntity(entityB)
    assert(Registry:getEntityCount() == baselineEntities,
        "FAIL: entity count not restored after cleanup")
    assert(Registry:getComponentCount() == baselineComponents,
        "FAIL: component count not restored after cleanup")

    Log.Info("[RegistryComponentReplaceTest] replace+view+each+remove contracts PASS")
    Log.Info("[RegistryComponentReplaceTest] ALL PASS")
    self:quit()
end

return RegistryComponentReplaceTest

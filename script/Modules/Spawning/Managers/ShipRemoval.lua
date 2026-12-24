local PeopleManager = require("Modules.People.Managers.PeopleManager")
local Economy = require("Modules.Economy.Components")

-- Design: doc/script/spawning.md

---Takes one of the spawner's ships out of the scene, whatever the reason (destroyed, sold): what it
---was doing ends first, so nothing is left flying, docking or shooting for a ship that is gone.
---@class ShipRemoval
local ShipRemoval = {}

---Ends a ship's fight, job and docking (its port is free again), then destroys its weapons and its
---construct. Its crew is not touched: whoever takes the ship out decides what becomes of them.
---@param spawner SpawnerSystem
---@param ship SpawnedShip
function ShipRemoval.takeOut(spawner, ship)
    local DockingSystem = require("Modules.Docking.Systems.DockingSystem")
    local entity = ship.entity
    require("Modules.Factions.Systems.CombatAgentSystem"):release(entity)
    local agent = PeopleManager:commandOf(entity, Economy.EconomyAgent)
    if agent then require("Modules.Economy.Systems.EconomyAgentSystem"):endJob(agent) end
    if DockingSystem:phaseOf(entity) then DockingSystem:release(entity) end
    if ship.battery and spawner.hooks.weaponCombat then spawner.hooks.weaponCombat:removeBattery(ship.battery) end
    spawner.constructs:destroy(ship.handle)
end

return ShipRemoval

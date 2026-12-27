-- Who hit whom: the damage code reports each hit with the entity hit and the entity whose weapon
-- dealt it (a turret is resolved to the ship that carries it), and listeners are told at once.
-- Factions turn their relations on it; anything that reacts to being attacked can listen.

local Registry          = require("Core.ECS.Registry")
local Entity            = require("Core.ECS.Entity")
local ParentComponent   = require("Modules.Core.Components.ParentComponent")

---@class DamageEvents
local DamageEvents = Class("DamageEvents", function(self)
    ---@type table<fun(victim: Entity, attacker: Entity|nil, amount: number, absorbed: number, heat: boolean), boolean>
    self.listeners = {}
end)

---The entity at the top of `entity`'s parent chain (a turret's ship).
---@param entity Entity|nil
---@return Entity|nil
function DamageEvents:rootOf(entity)
    local seen = 0
    while entity and Registry:hasEntity(entity) and seen < 16 do
        local parent = entity:get(ParentComponent)
        local up = parent and parent:getParent()
        if not up or not Registry:hasEntity(up) then return entity end
        entity, seen = up, seen + 1
    end
    return entity
end

---@param listener fun(victim: Entity, attacker: Entity|nil, amount: number, absorbed: number, heat: boolean) `amount`,
---`absorbed` and `heat` as in `report`
---@return fun() unsubscribe
function DamageEvents:subscribe(listener)
    self.listeners[listener] = true
    return function() self.listeners[listener] = nil end
end

---Tells the listeners of a hit.
---@param victimId integer The entity id of what was hit (its health's entity)
---@param source Entity|nil What dealt it (a turret or a ship)
---@param amount number
---@param absorbed number|nil How much of `amount` its shield took (none when nil)
---@param heat boolean|nil Whether it is a star's heat, which strikes nothing
function DamageEvents:report(victimId, source, amount, absorbed, heat)
    if not next(self.listeners) or amount <= 0 then return end
    local victim = Entity(victimId)
    if not Registry:hasEntity(victim) then return end
    local attacker = self:rootOf(source)
    for listener in pairs(self.listeners) do listener(victim, attacker, amount, absorbed or 0, heat == true) end
end

return DamageEvents()

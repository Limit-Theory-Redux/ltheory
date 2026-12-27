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

---The entity `entity` is a part of, while there is one.
local function above(entity)
    local parent = entity:get(ParentComponent)
    local up = parent and parent:getParent()
    return up and Registry:hasEntity(up) and up or nil
end

---The entity at the top of `entity`'s parent chain (a turret's ship).
---@param entity Entity|nil
---@return Entity|nil
function DamageEvents:rootOf(entity)
    if not entity or not Registry:hasEntity(entity) then return entity end
    -- JIT note: the usual one step (a turret's ship) apart from the loop, which never compiles for so few.
    local up = above(entity)
    if not up then return entity end
    local seen, higher = 1, above(up)
    if not higher then return up end
    while higher and seen < 16 do
        up, seen = higher, seen + 1
        higher = above(up)
    end
    return up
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

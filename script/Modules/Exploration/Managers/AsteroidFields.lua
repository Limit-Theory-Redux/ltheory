local Registry = require("Core.ECS.Registry")
local PhysicalEntity = require("Modules.PhysicalEntity")
local PhysicsComponents = require("Modules.Physics.Components")
local CoreComponents = require("Modules.Core.Components")
local CelestialComponents = require("Modules.CelestialObjects.Components")

--- The dense asteroid fields of the current system's belts, as places: one
--- invisible anchor per field (the way resource zones have theirs), so the
--- overview can list a field and the autopilot can fly to it. The rocks
--- themselves are the belt's (AsteroidBeltRenderer.generateBeltAsteroids);
--- AsteroidFieldSystem makes the near ones real as the ship arrives.
---@class (exact) AsteroidFields
---@field places { anchor: Entity, field: AsteroidField, belt: Entity, name: string, position: Position }[]
local AsteroidFields = {
    places = {},
}

-- Roman numerals for field names: a belt has a handful of fields
local NUMERALS = { "I", "II", "III", "IV", "V", "VI", "VII", "VIII", "IX", "X", "XI", "XII" }

--- Where a belt's baked offsets are measured from: its parent body when it
--- has one (a planet's ring), else its own transform (AsteroidFieldSystem
--- resolves its rocks the same way).
---@param belt Entity
---@return number, number, number
local function originOf(belt)
    local source = belt
    local parentCmp = belt:get(CoreComponents.Parent)
    local parent = parentCmp and parentCmp:getParent()
    if parent and parent:get(PhysicsComponents.Transform) then source = parent end
    local t = source:get(PhysicsComponents.Transform)
    if not t then return 0, 0, 0 end
    local p = t:getPos()
    return p.x, p.y, p.z
end

--- Remove this system's anchors.
function AsteroidFields:clear()
    for _, place in ipairs(self.places) do
        if place.anchor and place.anchor:isValid() then
            Registry:destroyEntity(place.anchor, Enums.Registry.EntityDestroyMode.DestroyChildren)
        end
    end
    self.places = {}
end

--- Anchor the fields of the system's belts (game.beltEntities).
---@param game Meridian
function AsteroidFields:enterSystem(game)
    self:clear()
    local n = 0
    for _, belt in ipairs(game and game.beltEntities or {}) do
        local beltCmp = belt:isValid() and belt:get(CelestialComponents.AsteroidBelt)
        local fields = beltCmp and beltCmp:getFields() or {}
        if #fields > 0 then
            local ox, oy, oz = originOf(belt)
            for _, field in ipairs(fields) do
                n = n + 1
                local pos = Position(ox + field.px, oy + field.py, oz + field.pz)
                local anchor = PhysicalEntity("AsteroidFieldAnchor", 0x4F1E1D00 + n,
                    PhysicsComponents.RigidBody())
                -- A point to steer for, not something to hit
                local rb = RigidBody.CreateSphere()
                rb:setKinematic(true)
                rb:setCollidable(false)
                rb:setPos(pos)
                rb:setScale(1)
                local rbCmp = assert(anchor:get(PhysicsComponents.RigidBody))
                rbCmp:setRigidBody(rb)
                local tr = anchor:get(PhysicsComponents.Transform)
                if tr then tr:setPos(pos) end
                self.places[#self.places + 1] = {
                    anchor = anchor,
                    field = field,
                    belt = belt,
                    name = "Asteroid Field " .. (NUMERALS[n] or tostring(n)),
                    position = pos,
                }
            end
        end
    end
    if n > 0 then Log.Info("AsteroidFields: %d fields anchored", n) end
end

--- The fields as overview entries (SystemOverview:refresh), under Asteroids.
---@param shipPos Position
---@return OverviewEntry[]
function AsteroidFields:overviewEntries(shipPos)
    ---@type OverviewEntry[]
    local out = {}
    if not shipPos then return out end
    for _, place in ipairs(self.places) do
        if place.anchor:isValid() then
            local p = place.position
            local dx, dy, dz = shipPos.x - p.x, shipPos.y - p.y, shipPos.z - p.z
            local radius = place.field.radius
            out[#out + 1] = {
                entity = place.anchor,
                name = place.name,
                kind = "Field",
                category = "asteroid",
                distance = math.max(0, math.sqrt(dx * dx + dy * dy + dz * dz) - radius),
                radius = radius,
                color = { 0.90, 0.55, 0.40 }, -- EdgeStyle rock
                asteroidField = place.field,
                -- Stop out past its edge (Config.game.travelDrive.fieldStandoff),
                -- looking in on the rocks, and fly the last stretch in
                arrivalRange = radius + Config.game.travelDrive.fieldStandoff,
            }
        end
    end
    return out
end

return AsteroidFields

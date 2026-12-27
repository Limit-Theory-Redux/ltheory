local Registry = require("Core.ECS.Registry")
local PhysicsComponents = require("Modules.Physics.Components")

-- What the scene is looked at from, for what is built or flown only where it is seen (doc/script/presence.md): the
-- active camera, and while a camera looks from elsewhere (the map's) also the ship it left: what goes on round
-- that ship goes on in full. Such a camera may leave out things it must not show; they are no nearer for it.

local Sight = {}

---The ship that is looked from besides the camera.
---@type Entity|nil
local home = nil
---Whether the camera shows an entity (nil: all of them).
---@type (fun(entity: Entity): boolean)|nil
local shows = nil
---The entity the camera goes along with, by id, and how far it keeps from it. On its drive a ship covers more between
---two frames than what is near: its place measured against the eye of a moment ago would call it far.
---@type integer|nil, number
local along, alongAt = nil, 0

---A camera looks from elsewhere than `ship`, and shows what `showsEntity` accepts (nil: everything).
---@param ship Entity|nil
---@param showsEntity (fun(entity: Entity): boolean)|nil
function Sight.lookFrom(ship, showsEntity)
    home, shows = ship, showsEntity
end

---The camera goes along with `entity`, `distance` from it (nil: with none).
---@param entity Entity|nil
---@param distance number|nil
function Sight.goAlong(entity, distance)
    along, alongAt = entity and entity.id, distance or 0
end

---The camera is the ship's own again.
function Sight.reset()
    home, shows, along = nil, nil, nil
end

---@param a Position
---@param b Position
---@return number
local function apart(a, b)
    local dx, dy, dz = a.x - b.x, a.y - b.y, a.z - b.z
    return (math.sqrt(dx * dx + dy * dy + dz * dz))
end

---How far an entity at `at` is from the nearest of what looks at the scene: `eye` (the active camera's), when it
---shows the entity, and the ship it left. `math.huge` when nothing looks (no eye).
---@param entity Entity
---@param at Position
---@param eye Position|nil
---@return number
function Sight.distance(entity, at, eye)
    if not eye then return math.huge end
    local d = math.huge
    if not shows or shows(entity) then d = entity.id == along and alongAt or apart(at, eye) end
    if home then
        local rb = Registry:hasEntity(home) and home:get(PhysicsComponents.RigidBody)
        local body = rb and rb:getRigidBody()
        if body then d = math.min(d, apart(at, body:getPos())) end
    end
    return d
end

return Sight

-- How the benchmark tour's legs move the player's ship: they hold its velocity, each simulation
-- step, instead of flying it with the controls or the autopilot. A held velocity flies the same path
-- in every run and on every machine (the autopilot's plans come from a worker thread, at a frame
-- that depends on the machine). Between legs the autopilot flies it (`Perf/Tour/Trip`).
local PhysicsComponents = require("Modules.Physics.Components")
local AutoPilotSystem   = require("Modules.Constructs.Systems.AutoPilotSystem")
local ScaleConfig       = require("Config.Gen.UniverseScaleConfig")

local Fly = {}

---@param entity Entity|nil
---@return RigidBody|nil
function Fly.body(entity)
    local rbc = entity and entity:get(PhysicsComponents.RigidBody)
    return rbc and rbc:getRigidBody() or nil
end

---Game units from metres.
---@param meters number
---@return number
function Fly.units(meters)
    return ScaleConfig:toGameUnits(meters, "starSystem")
end

---Kilometres from game units.
---@param units number
---@return number
function Fly.km(units)
    return ScaleConfig:toRealMeters(units, "starSystem") / 1000
end

---The unit vector of (x, y, z) as a table, and its length.
---@return table, number
function Fly.unit(x, y, z)
    local l = math.sqrt(x * x + y * y + z * z)
    if l < 1e-9 then return { x = 0, y = 0, z = 1 }, 0 end
    return { x = x / l, y = y / l, z = z / l }, l
end

---The distance between two positions (tables or `Position`s).
---@return number
function Fly.distance(a, b)
    local dx, dy, dz = a.x - b.x, a.y - b.y, a.z - b.z
    return math.sqrt(dx * dx + dy * dy + dz * dz)
end

---The point `k` along `dir` from `from`, as a `Position`.
---@return Position
function Fly.along(from, dir, k)
    return Position(from.x + dir.x * k, from.y + dir.y * k, from.z + dir.z * k)
end

---The rotation that points a nose along `dir` (a unit vector), its top toward `up` (any direction not
---along it), or, without one, with any up that isn't along it.
---@param dir table
---@param up table|nil
---@return Quat
local function look(dir, up)
    up = up or (math.abs(dir.y) < 0.9 and { x = 0, y = 1, z = 0 } or { x = 1, y = 0, z = 0 })
    return Quat.FromLook(Vec3f(dir.x, dir.y, dir.z), Vec3f(up.x, up.y, up.z))
end

---Turns the player's ship to point its nose along `dir` (a unit vector), where it is.
---@param game table
---@param dir table
function Fly.face(game, dir)
    local body = Fly.body(game.playerShip)
    if body then body:setRot(look(dir)) end
end

---Puts the player's ship at `pos` straight away, at rest, its nose along `dir` (a unit vector) and its
---top toward `up` (optional, as `look` takes it), the autopilot off.
---@param game table
---@param pos Position
---@param dir table
---@param up table|nil
function Fly.place(game, pos, dir, up)
    local body = Fly.body(game.playerShip)
    if not body then return end
    if AutoPilotSystem:isActive(game.playerShip) then AutoPilotSystem:disengage(game.playerShip) end
    body:setPos(pos)
    body:setRot(look(dir, up))
    body:setVelocity(Vec3f(0, 0, 0), Vec3f(0, 0, 0))
end

---Holds the player's ship moving along `dir` (a unit vector) at `speed` game units a second; with
---`spin`, it turns round its up axis at that many radians a second (the view sweeps round).
---@param game table
---@param dir table
---@param speed number
---@param spin number|nil
function Fly.glide(game, dir, speed, spin)
    local body = Fly.body(game.playerShip)
    if not body then return end
    local w = Vec3f(0, 0, 0)
    if spin then
        local up = body:getRot():getUp()
        w = Vec3f(up.x * spin, up.y * spin, up.z * spin)
    end
    body:setVelocity(Vec3f(dir.x * speed, dir.y * speed, dir.z * speed), w)
end

---The entity's place (from its transform: bodies, clouds, zones alike).
---@param entity Entity
---@return Position
function Fly.posOf(entity)
    return entity:get(PhysicsComponents.Transform):getPos()
end

return Fly

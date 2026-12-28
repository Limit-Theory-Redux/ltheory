local ffi = require('ffi')
local libphx = require('libphx').lib

-- What `readMotions` tells of a body (physics/body_reads.rs declares the same struct).
ffi.cdef [[
    typedef struct BodyMotion {
        double x, y, z;
        float  vx, vy, vz;
        float  radius;
    } BodyMotion;

    void Bodies_ReadPositions(RigidBody const* const*, uint32_t, double*);
    void Bodies_ReadMotions(RigidBody const* const*, uint32_t, BodyMotion*);
]]

local newBodies, newNumbers = ffi.typeof('RigidBody const*[?]'), ffi.typeof('double[?]')
local newMotions = ffi.typeof('BodyMotion[?]')

---A list of bodies to read in one call. Its arrays are kept and grow with it; both start at 0.
---Fill `bodies` before every read, and read before anything can take a body away: a list doesn't keep its bodies.
---@class BodyList
---@field bodies ffi.cdata* The bodies to read; nil for none, whose entry is left as it was
---@field at ffi.cdata* `readPositions`: x, y and z of each
---@field motions ffi.cdata* `readMotions`: `x`, `y`, `z`, `vx`, `vy`, `vz` and `radius` of each
---@field room integer
local BodyList = {}
BodyList.__index = BodyList

---Makes room for `count` bodies. What the list held is gone when it has to grow.
---@param count integer
function BodyList:reserve(count)
    if count <= self.room then return end
    self.room = math.max(count, 2 * self.room, 16)
    self.bodies, self.at, self.motions = newBodies(self.room), nil, nil
end

---Reads where the first `count` bodies are, into `at`.
---@param count integer
---@return ffi.cdata* at
function BodyList:readPositions(count)
    local at = self.at
    if not at then
        at = newNumbers(3 * self.room)
        self.at = at
    end
    libphx.Bodies_ReadPositions(self.bodies, count, at)
    return at
end

---Reads where the first `count` bodies are, how fast they move and their bounding radius, into `motions`.
---@param count integer
---@return ffi.cdata* motions
function BodyList:readMotions(count)
    local motions = self.motions
    if not motions then
        motions = newMotions(self.room)
        self.motions = motions
    end
    libphx.Bodies_ReadMotions(self.bodies, count, motions)
    return motions
end

function onDef_RigidBody(t, mt)
    ---@return BodyList
    t.List = function()
        local list = setmetatable({ room = 0 }, BodyList)
        list:reserve(16)
        return list
    end
end

function onDef_RigidBody_t(t, mt)
    ---@class RigidBody
    ---@field getPos fun(self: RigidBody, out: Position|nil): Position
    ---@field getPosLocal fun(self: RigidBody, out: Position|nil): Position
    ---@field getRot fun(self: RigidBody, out: Quat|nil): Quat
    ---@field getRotLocal fun(self: RigidBody, out: Quat|nil): Quat
    ---@field getVelocity fun(self: RigidBody, out: Vec3f|nil): Vec3f
    ---@field getVelocityA fun(self: RigidBody, out: Vec3f|nil): Vec3f
    ---@field getInertiaLocal fun(self: RigidBody, out: Vec3f|nil): Vec3f

    function mt.__index.getPos(self, out)
        local out = out or Position()
        libphx.RigidBody_GetPos(self, out)
        return out
    end

    function mt.__index.getPosLocal(self, out)
        local out = out or Position()
        libphx.RigidBody_GetPosLocal(self, out)
        return out
    end

    --function mt.__index.setPos(q)
    --    local out = out or Position()
    --    libphx.Quat_GetAxisZ(q, out)
    --    return out
    --end
    --
    --function mt.__index.setPosLocal(q)
    --    local out = out or Position()
    --    libphx.Quat_GetRight(q, out)
    --    return out
    --end

    function mt.__index.getRot(self, out)
        local out = out or Quat()
        libphx.RigidBody_GetRot(self, out)
        return out
    end

    function mt.__index.getRotLocal(self, out)
        local out = out or Quat()
        libphx.RigidBody_GetRotLocal(self, out)
        return out
    end

    function mt.__index.getVelocity(self, out)
        local out = out or Vec3f()
        libphx.RigidBody_GetVelocity(self, out)
        return out
    end

    function mt.__index.getVelocityA(self, out)
        local out = out or Vec3f()
        libphx.RigidBody_GetVelocityA(self, out)
        return out
    end

    function mt.__index.getInertiaLocal(self, out)
        local out = out or Vec3f()
        libphx.RigidBody_GetInertiaLocal(self, out)
        return out
    end

    --function mt.__index.setRot(q, v)
    --    local out = Vec3f()
    --    libphx.Quat_MulV(q, v, out)
    --    return out
    --end
    --
    --function mt.__index.setRotLocal(q, v)
    --    local out = Vec3f()
    --    libphx.Quat_MulV(q, v, out)
    --    return out
    --end
end

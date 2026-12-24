local libphx = require('libphx').lib

---@param _t RigidBody
---@param mt FfiMetatable<RigidBody>
function onDef_RigidBody_t(_t, mt)
    ---@class (exact) RigidBody
    ---@field getPos fun(self: RigidBody, out: Position|nil): Position
    ---@field getPosLocal fun(self: RigidBody, out: Position|nil): Position
    ---@field getRot fun(self: RigidBody, out: Quat|nil): Quat
    ---@field getRotLocal fun(self: RigidBody, out: Quat|nil): Quat
    ---@field getVelocity fun(self: RigidBody, out: Vec3f|nil): Vec3f
    ---@field getVelocityA fun(self: RigidBody, out: Vec3f|nil): Vec3f

    -- Not a number (or an infinity) is never let into the physics: one bad
    -- force or velocity spreads to the body's position and rotation the next
    -- step, and from there to everything that follows or draws it. Each
    -- refusal is logged once from where it was asked, the lead to the bug.
    ---@type table<string, boolean>
    local reported = {}
    ---@param x number
    ---@return boolean
    local function num(x) return x == x and math.abs(x) < math.huge end
    ---@param v Vec3Base|Quat|nil
    ---@param quat boolean
    ---@return boolean
    local function finite(v, quat)
        return v ~= nil and num(v.x) and num(v.y) and num(v.z) and (not quat or num(v.w))
    end
    ---@generic V: Vec3Base|Quat
    ---@param name string
    ---@param raw fun(self: RigidBody, v: V)
    ---@return fun(self: RigidBody, v: V)
    local function guarded(name, raw)
        local quat = name == "setRot" or name == "setRotLocal"
        return function(self, v)
            if finite(v, quat) then return raw(self, v) end
            local where = debug.traceback("", 2)
            if not reported[where] then
                reported[where] = true
                Log.Warn("RigidBody:%s refused a value that is not finite (%s)%s", name, tostring(v), where)
            end
        end
    end
    local idx = mt.__index
    if idx.applyForce then idx.applyForce = guarded("applyForce", idx.applyForce) end
    if idx.applyTorque then idx.applyTorque = guarded("applyTorque", idx.applyTorque) end
    if idx.setVelocity then idx.setVelocity = guarded("setVelocity", idx.setVelocity) end
    if idx.setVelocityA then idx.setVelocityA = guarded("setVelocityA", idx.setVelocityA) end
    if idx.setPos then idx.setPos = guarded("setPos", idx.setPos) end
    if idx.setPosLocal then idx.setPosLocal = guarded("setPosLocal", idx.setPosLocal) end
    if idx.setRot then idx.setRot = guarded("setRot", idx.setRot) end
    if idx.setRotLocal then idx.setRotLocal = guarded("setRotLocal", idx.setRotLocal) end

    ---@param self RigidBody
    ---@param out? Position
    ---@return Position
    function mt.__index.getPos(self, out)
        out = out or Position()
        libphx.RigidBody_GetPos(self, out)
        return out
    end

    ---@param self RigidBody
    ---@param out? Position
    ---@return Position
    function mt.__index.getPosLocal(self, out)
        out = out or Position()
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

    ---@param self RigidBody
    ---@param out? Quat
    ---@return Quat
    function mt.__index.getRot(self, out)
        out = out or Quat()
        libphx.RigidBody_GetRot(self, out)
        return out
    end

    ---@param self RigidBody
    ---@param out? Quat
    ---@return Quat
    function mt.__index.getRotLocal(self, out)
        out = out or Quat()
        libphx.RigidBody_GetRotLocal(self, out)
        return out
    end

    ---@param self RigidBody
    ---@param out? Vec3f
    ---@return Vec3f
    function mt.__index.getVelocity(self, out)
        out = out or Vec3f()
        libphx.RigidBody_GetVelocity(self, out)
        return out
    end

    ---@param self RigidBody
    ---@param out? Vec3f
    ---@return Vec3f
    function mt.__index.getVelocityA(self, out)
        out = out or Vec3f()
        libphx.RigidBody_GetVelocityA(self, out)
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

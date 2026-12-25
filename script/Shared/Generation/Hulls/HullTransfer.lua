-- What a hull generator hands back (`HullGenerators:generate`), as plain values that cross between a worker thread and
-- the main one (`HullJobs`): each mesh goes as a file of its bytes, once however often it is named, each vector as its
-- numbers, everything else as it is. `pack` on the thread that made it, `unpack` on the one that wanted it.

local FrameScheduler = require("Shared.Tools.FrameScheduler")

---@class HullTransfer
local HullTransfer = {}

-- The keys a packed value that is no plain one is told by: a mesh's file, a vector's numbers by its type, a table's
-- keys and values apart (one with keys that are not strings, and no sequence: a payload's fields have names).
local MESH, KEYS, VALUES = "__mesh", "__keys", "__values"
local VECTORS = { Vec3f = "__vec3f", Vec3d = "__vec3d", Position = "__position" }

---The type of vector `value` is, by `VECTORS`' names; nil for another.
local function vectorOf(value)
    if ffi.istype("Vec3f", value) then return "Vec3f" end
    -- (`Position` and `Vec3d` may be one type: either name makes it again.)
    if ffi.istype("Position", value) then return "Position" end
    if ffi.istype("Vec3d", value) then return "Vec3d" end
    return nil
end

---Whether every key of `t` is a string, or `t` is a sequence.
local function named(t)
    if #t > 0 then
        local n = 0
        for _ in pairs(t) do n = n + 1 end
        return n == #t
    end
    for key in pairs(t) do if type(key) ~= "string" then return false end end
    return true
end

---@param value any
---@param path string What its meshes' files are named after
---@return any packed Plain values only
---@return string[] files The meshes' files written
function HullTransfer.pack(value, path)
    local files, fileOf = {}, {}
    local function pack(v)
        local kind = type(v)
        if kind == "cdata" then
            if ffi.istype("Mesh", v) then
                local key = tostring(ffi.cast("void*", v))
                if not fileOf[key] then
                    files[#files + 1] = string.format("%s.%d", path, #files + 1)
                    v:save(files[#files])
                    fileOf[key] = files[#files]
                end
                return { [MESH] = fileOf[key] }
            end
            local vector = vectorOf(v)
            if not vector then error("a hull hands back a " .. tostring(ffi.typeof(v)) .. ", which cannot cross") end
            return { [VECTORS[vector]] = { v.x, v.y, v.z } }
        elseif kind ~= "table" then
            if kind == "function" or kind == "userdata" or kind == "thread" then
                error("a hull hands back a " .. kind .. ", which cannot cross")
            end
            return v
        end
        local out = {}
        if named(v) then
            for key, item in pairs(v) do out[key] = pack(item) end
            return out
        end
        local keys, values = {}, {}
        for key, item in pairs(v) do
            keys[#keys + 1], values[#values + 1] = pack(key), pack(item)
        end
        return { [KEYS] = keys, [VALUES] = values }
    end
    return pack(value), files
end

local function numbers(t) return t[1], t[2], t[3] end

---What was packed: its meshes read back, their files removed. In a task the frames go on between them.
---@param packed any
---@return any
function HullTransfer.unpack(packed)
    local meshes = {}
    local function unpack(v)
        if type(v) ~= "table" then return v end
        local file = v[MESH]
        if file then
            if not meshes[file] then
                meshes[file] = Mesh.FromBytes(Bytes.Load(file))
                os.remove(file)
                FrameScheduler:checkpoint()
            end
            return meshes[file]
        end
        if v[VECTORS.Vec3f] then return Vec3f(numbers(v[VECTORS.Vec3f])) end
        if v[VECTORS.Position] then return Position(numbers(v[VECTORS.Position])) end
        if v[VECTORS.Vec3d] then return Vec3d(numbers(v[VECTORS.Vec3d])) end
        local out = {}
        if v[KEYS] then
            for i, key in ipairs(v[KEYS]) do out[unpack(key)] = unpack(v[VALUES][i]) end
            return out
        end
        for key, item in pairs(v) do out[key] = unpack(item) end
        return out
    end
    return unpack(packed)
end

return HullTransfer

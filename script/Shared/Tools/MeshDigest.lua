-- A digest of a generated hull, to hold a generator's output to what it was (`Gen/StationKitTest`,
-- `Gen/CargoKitTest`): the mesh's vertex positions, normals and indices, the moving parts' meshes, and
-- the sockets, ports, exhausts, parts' and generator's records, written as lines of text and hashed to
-- 64 bits.
local bit = require('bit')

---@class MeshDigest
local MeshDigest = {}

---A running 32-bit FNV-1a hash of strings, two of them from different bases (a 64-bit digest).
local function newHash()
    return { a = 0x811c9dc5, b = 0x9747b28c }
end

local function feed(h, text)
    local a, b = h.a, h.b
    for i = 1, #text do
        local c = text:byte(i)
        -- The prime 0x01000193 is 2^24 + 403: multiplied in parts, below a double's exact integers.
        a = bit.bxor(a, c)
        a = bit.tobit(bit.lshift(a, 24) + a * 403)
        b = bit.bxor(b, c)
        b = bit.tobit(bit.lshift(b, 24) + b * 403)
    end
    h.a, h.b = a, b
end

local function digestOf(h)
    return bit.tohex(h.a) .. bit.tohex(h.b)
end

-- How a number is written: the precision of the digest (the mesh's are 32-bit floats), or in full for the
-- `.full` file.
local PRECISE, FULL = "%.9g", "%.17g"
MeshDigest.PRECISE, MeshDigest.FULL = PRECISE, FULL

---Writes a value to a list of strings: tables by sorted keys, numbers at `fmt`, other values by type.
local function write(out, value, fmt)
    local t = type(value)
    if t == "number" then
        out[#out + 1] = string.format(fmt, value)
    elseif t == "table" then
        local keys = {}
        for k in pairs(value) do keys[#keys + 1] = k end
        table.sort(keys, function(x, y)
            if type(x) == type(y) and (type(x) == "number" or type(x) == "string") then return x < y end
            return tostring(x) < tostring(y)
        end)
        out[#out + 1] = "{"
        for _, k in ipairs(keys) do
            local v = value[k]
            -- A part's mesh is written as a mesh, apart from its record.
            if k ~= "mesh" then
                write(out, k, fmt)
                out[#out + 1] = "="
                write(out, v, fmt)
                out[#out + 1] = ","
            end
        end
        out[#out + 1] = "}"
    elseif t == "boolean" or t == "string" then
        out[#out + 1] = tostring(value)
    elseif t == "cdata" then
        -- A vector (Vec3, Quat ...): its components.
        local parts = {}
        for _, field in ipairs({ "x", "y", "z", "w" }) do
            local ok, v = pcall(function() return value[field] end)
            if ok and type(v) == "number" then parts[#parts + 1] = string.format(fmt, v) end
        end
        out[#out + 1] = "<" .. table.concat(parts, ",") .. ">"
    else
        out[#out + 1] = "<" .. t .. ">"
    end
end

---A mesh's vertex positions and normals, then its indices, as lines of text.
local function meshLines(mesh, fmt)
    local lines = {}
    for i = 0, mesh:getVertexCount() - 1 do
        local v = mesh:getVertex(i)
        lines[#lines + 1] = string.format("v %s %s %s %s %s %s", fmt:format(v.px), fmt:format(v.py),
            fmt:format(v.pz), fmt:format(v.nx), fmt:format(v.ny), fmt:format(v.nz))
    end
    local tri = {}
    for i = 0, mesh:getIndexCount() - 1 do
        tri[#tri + 1] = mesh:getIndex(i)
        if #tri == 3 then
            lines[#lines + 1] = "i " .. table.concat(tri, " ")
            tri = {}
        end
    end
    if #tri > 0 then lines[#lines + 1] = "i " .. table.concat(tri, " ") end
    return lines
end

---Every line of a built hull: its mesh, its parts' meshes, then its other records.
---@param result table A hull generator's result {mesh, parts, sockets, ports, exhausts, generator}
---@param fmt string How numbers are written (`PRECISE` or `FULL`)
---@return string[]
function MeshDigest.lines(result, fmt)
    local lines = { "mesh" }
    for _, l in ipairs(meshLines(result.mesh, fmt)) do lines[#lines + 1] = l end
    for k, part in ipairs(result.parts or {}) do
        lines[#lines + 1] = "part " .. k
        for _, l in ipairs(meshLines(part.mesh, fmt)) do lines[#lines + 1] = l end
    end
    for _, name in ipairs({ "sockets", "ports", "exhausts", "parts", "generator" }) do
        local out = {}
        write(out, result[name], fmt)
        lines[#lines + 1] = name .. " " .. table.concat(out)
    end
    return lines
end

---The digest of a built hull: its lines (`lines`) at `PRECISE`, hashed.
---@param result table
---@return string 16 hex digits
function MeshDigest.digest(result)
    local h = newHash()
    for _, line in ipairs(MeshDigest.lines(result, PRECISE)) do
        feed(h, line)
        feed(h, "\n")
    end
    return digestOf(h)
end

return MeshDigest

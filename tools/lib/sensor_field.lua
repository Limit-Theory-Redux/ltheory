--[[----------------------------------------------------------------------------
  sensor_field: a plain Lua `SensorField` for headless LuaJIT runs, with the
  rules of the engine's (engine/lib/phx/src/physics/sensor_field.rs) and none
  of its speed. SensorModelTest checks the same numbers against either: this
  one in CI (tools/tests/test-sensor-model.lua), the engine's in the game.
----------------------------------------------------------------------------]]

local PLANET, ASTEROID, STAR = 1, 2, 3
local BY_NONE, BY_ASTEROID, BY_GLARE = 0, 1, 2

---@class (exact) HeadlessSensorVec
---@field x number
---@field y number
---@field z number

---@class (exact) HeadlessSensorBody
---@field p HeadlessSensorVec
---@field d number distance from the sensor
---@field r number radius
---@field kind integer

---@class (exact) HeadlessSensorOut
---@field blocked boolean
---@field em number
---@field heat number
---@field light number
---@field by integer
---@field rocks integer
---@field planetsBehind integer

---@param a HeadlessSensorVec
---@param b HeadlessSensorVec
---@return number
local function dot(a, b) return a.x * b.x + a.y * b.y + a.z * b.z end

--- How far `b`'s centre is off the sight line to `o`, squared, times `o.d`
--- squared; and what that is at `b`'s edge. Nil if `b` is not on that side.
---@param o HeadlessSensorBody
---@param b HeadlessSensorBody
---@return number|nil, number
local function offLine(o, b)
    local along = dot(o.p, b.p)
    if along <= 0 then return nil, 0 end
    return b.d * b.d * o.d * o.d - along * along, b.r * b.r * o.d * o.d
end

--- What the object `o` has in front of, around and behind it.
---@param o HeadlessSensorBody
---@param bodies HeadlessSensorBody[]
---@param rock number
---@param glareCos number
---@param glareMin number
---@return HeadlessSensorOut
local function surroundings(o, bodies, rock, glareCos, glareMin)
    ---@type HeadlessSensorOut
    local e = { blocked = false, em = 1, heat = 1, light = 1, by = BY_NONE, rocks = 0, planetsBehind = 0 }
    ---@type HeadlessSensorBody|nil
    local star
    for _, b in ipairs(bodies) do
        if b.kind == STAR and not star then star = b end
        if b ~= o then
            local off, edge = offLine(o, b)
            if b.kind == PLANET and off then
                if b.d < o.d and off <= edge then
                    return { blocked = true, em = 0, heat = 0, light = 0, by = BY_NONE, rocks = 0, planetsBehind = 0 }
                elseif b.d > o.d and off < edge then
                    e.planetsBehind = e.planetsBehind + 1
                end
            elseif b.kind == ASTEROID then
                if off and b.d < o.d and off <= edge then
                    e.em, e.heat, e.by = 0, 0, BY_ASTEROID
                end
                local dx, dy, dz = o.p.x - b.p.x, o.p.y - b.p.y, o.p.z - b.p.z
                if o.kind ~= ASTEROID and dx * dx + dy * dy + dz * dz < rock * rock then
                    e.rocks = e.rocks + 1
                end
            end
        end
    end
    if star and star ~= o and o.d > glareMin and star.d > 0 and dot(o.p, star.p) > glareCos * o.d * star.d then
        e.heat, e.light = 0, 0
        if e.by == BY_NONE then e.by = BY_GLARE end
    end
    return e
end

--- The angle between two directions, radians.
---@param a HeadlessSensorVec
---@param b HeadlessSensorVec
---@return number
local function angle(a, b)
    local x, y, z = a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x
    return math.atan2(math.sqrt(x * x + y * y + z * z), dot(a, b))
end

local HeadlessSensorField = {}

---@return SensorField
function HeadlessSensorField.Create()
    ---@type HeadlessSensorBody[]
    local bodies = {}
    ---@type HeadlessSensorOut[]
    local out = {}
    ---@type HeadlessSensorVec[]
    local candidates = {}
    ---@type integer[]
    local groupOf = {}
    local rock, glareCos, glareMin = 0, 1, math.huge

    ---@type SensorField
    local field = {
        Create = HeadlessSensorField.Create,
        ---@param rockDistance number
        ---@param cosine number
        ---@param minDistance number
        clear = function(_, rockDistance, cosine, minDistance)
            bodies, out = {}, {}
            rock, glareCos, glareMin = rockDistance, cosine, minDistance
        end,
        ---@param x number
        ---@param y number
        ---@param z number
        ---@param radius number
        ---@param kind integer
        add = function(_, x, y, z, radius, kind)
            bodies[#bodies + 1] = { p = { x = x, y = y, z = z }, d = math.sqrt(x * x + y * y + z * z), r = radius, kind = kind }
            return #bodies - 1
        end,
        evaluate = function()
            for i, o in ipairs(bodies) do out[i] = surroundings(o, bodies, rock, glareCos, glareMin) end
        end,
        getCount = function() return #bodies end,
        ---@param i integer
        isBlocked = function(_, i) return out[i + 1].blocked end,
        ---@param i integer
        getEm = function(_, i) return out[i + 1].em end,
        ---@param i integer
        getHeat = function(_, i) return out[i + 1].heat end,
        ---@param i integer
        getLight = function(_, i) return out[i + 1].light end,
        ---@param i integer
        getBy = function(_, i) return out[i + 1].by end,
        ---@param i integer
        getRocks = function(_, i) return out[i + 1].rocks end,
        ---@param i integer
        getPlanetsBehind = function(_, i) return out[i + 1].planetsBehind end,
        clearCandidates = function() candidates, groupOf = {}, {} end,
        ---@param x number
        ---@param y number
        ---@param z number
        addCandidate = function(_, x, y, z) candidates[#candidates + 1] = { x = x, y = y, z = z } end,
        -- Each joins the first group with a member within the resolution of it
        ---@param resolutionDegrees number
        groupCandidates = function(_, resolutionDegrees)
            local limit, groups = math.rad(resolutionDegrees), 0
            for i, candidate in ipairs(candidates) do
                local home = groups
                for j = 1, i - 1 do
                    if groupOf[j] < home and angle(candidates[j], candidate) <= limit then home = groupOf[j] end
                end
                if home == groups then groups = groups + 1 end
                groupOf[i] = home
            end
            return groups
        end,
        ---@param i integer
        getGroup = function(_, i) return groupOf[i + 1] end,
    }
    return field
end

return HeadlessSensorField

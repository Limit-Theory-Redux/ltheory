-- What is between a sensor and an object, and what shares its resolution cell:
-- the bodies among the sensor's objects, and the space the sensor is in.

local SensorGeometry = require("Modules.Sensors.SensorGeometry")

local length, angleBetween, separation = SensorGeometry.length, SensorGeometry.angleBetween, SensorGeometry.separation

local SensorSurroundings = {}

local DEG = math.pi / 180
local GLARE = 8                 -- degrees around a star where its glare hides heat and light
local GLARE_MIN_DISTANCE = 2000 -- metres: nothing nearer is in it
local ROCK_DISTANCE = 1000      -- metres: closer than this to an asteroid, a target shares its background
-- Background per resolution cell, per 20 m of cell (the suggested resolution rule)
local BACKGROUND = { nebula = 3, debris = 3, radiation = 10, rock = 3, planet = 5 }

--- What surrounds the sensor: open space, or something that smears signals.
SensorSurroundings.order = { "open", "nebula", "debris", "radiation" }
SensorSurroundings.names = {
    open = "Open space", nebula = "Nebula", debris = "Debris field", radiation = "Radiation belt",
}

---@class SensorSurroundings
---@field em number what reaches the sensor of each channel, 0 or 1
---@field heat number
---@field light number
---@field by string what blocks a channel, "" for nothing
---@field blocked boolean a planet is in the way: nothing gets through
---@field background number background in the target's cell, per 20 m of cell
---@field backgroundWhy string[]
---@field cap integer the highest tier anything here can reach

--- Nothing in the way.
---@type SensorSurroundings
SensorSurroundings.open = { em = 1, heat = 1, light = 1, by = "", blocked = false, background = 0, backgroundWhy = {}, cap = 4 }

--- Whether the line of sight towards a place crosses a body ahead: it passes
--- the body's centre within its radius. Asked of every body for every object,
--- so without an angle or a root.
---@param pos SensorVec the place
---@param d number its distance
---@param b SensorObject
---@return boolean
local function lineCrosses(pos, d, b)
    local q = b.pos
    if pos.x * q.x + pos.y * q.y + pos.z * q.z <= 0 then return false end
    local cx = pos.y * q.z - pos.z * q.y
    local cy = pos.z * q.x - pos.x * q.z
    local cz = pos.x * q.y - pos.y * q.x
    local reach = b.radius * d
    return cx * cx + cy * cy + cz * cz <= reach * reach
end

--- What is in the way of an object: planets block everything behind them,
--- asteroids block EM and heat, a star's glare hides heat and light, nebulae
--- block light. Nebulae, debris fields, radiation belts, a rock next to the
--- target and a planet behind it add background to its cell. Radiation belts
--- cap everything at T1.
---@param state SensorState
---@param o SensorObject
---@return SensorSurroundings
function SensorSurroundings.of(state, o)
    local e = { em = 1, heat = 1, light = 1, by = "", blocked = false, background = 0, backgroundWhy = {}, cap = 4 }
    local d = length(o.pos)
    local star
    for _, b in ipairs(state.objects) do
        if b ~= o and (b.kind == "planet" or b.kind == "asteroid") then
            local bd = length(b.pos)
            if bd < d and lineCrosses(o.pos, d, b) then
                if b.kind == "planet" then
                    return { em = 0, heat = 0, light = 0, by = "behind the planet", blocked = true,
                        background = 0, backgroundWhy = {}, cap = 0 }
                end
                e.em, e.heat = 0, 0
                e.by = "an asteroid blocks EM and heat"
            end
        end
        if not star and b.kind == "star" then star = b end
    end
    if star and o ~= star and d > GLARE_MIN_DISTANCE and angleBetween(o.pos, star.pos) < GLARE * DEG then
        e.heat, e.light = 0, 0
        if e.by == "" then e.by = "the star's glare hides heat and light" end
    end

    local bg = BACKGROUND
    if state.surroundings == "nebula" then
        e.light = 0
        e.background = e.background + bg.nebula
        e.backgroundWhy[#e.backgroundWhy + 1] = "nebula " .. bg.nebula
    elseif state.surroundings == "debris" then
        e.background = e.background + bg.debris
        e.backgroundWhy[#e.backgroundWhy + 1] = "debris " .. bg.debris
    elseif state.surroundings == "radiation" then
        e.background = e.background + bg.radiation
        e.backgroundWhy[#e.backgroundWhy + 1] = "radiation " .. bg.radiation
        e.cap = 1
    end
    for _, b in ipairs(state.objects) do
        if b ~= o then
            if b.kind == "asteroid" and o.kind ~= "asteroid" and separation(o.pos, b.pos) < ROCK_DISTANCE then
                e.background = e.background + bg.rock
                e.backgroundWhy[#e.backgroundWhy + 1] = "next to a rock " .. bg.rock
            end
            if b.kind == "planet" then
                local bd = length(b.pos)
                if bd > d and angleBetween(o.pos, b.pos) < math.asin(math.min(1, b.radius / bd)) then
                    e.background = e.background + bg.planet
                    e.backgroundWhy[#e.backgroundWhy + 1] = "planet behind " .. bg.planet
                end
            end
        end
    end
    return e
end

return SensorSurroundings

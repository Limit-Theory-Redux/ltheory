-- What is between a sensor and an object, and what shares its resolution cell:
-- the bodies among the sensor's objects, and the space the sensor is in.

local SensorGeometry = require("Modules.Sensors.SensorGeometry")
local Spectrum = require("Modules.Sensors.Spectrum")

local length, angleBetween, separation = SensorGeometry.length, SensorGeometry.angleBetween, SensorGeometry.separation

local SensorSurroundings = {}

local DEG = math.pi / 180
local GLARE = math.cos(8 * DEG)  -- within 8 degrees of a star its glare hides what is there
local GLARE_MIN_DISTANCE = 2000  -- metres: nothing nearer is in it
local ROCK_DISTANCE = 1000       -- metres: closer than this to an asteroid, a target shares its background
-- Background per resolution cell, per 20 m of cell (the suggested resolution rule)
local BACKGROUND = { nebula = 3, debris = 3, radiation = 10, rock = 3, planet = 5 }

--- What surrounds the sensor: open space, or something that smears signals.
SensorSurroundings.order = { "open", "nebula", "debris", "radiation" }
SensorSurroundings.names = {
    open = "Open space", nebula = "Nebula", debris = "Debris field", radiation = "Radiation belt",
}

--- Where sight begins on the axis, a power of ten: what is from here up is
--- light, which passes a rock's rim and not a nebula.
SensorSurroundings.sight = 14
--- Where on the axis a scan and a pulse are, a power of ten.
SensorSurroundings.ping = 9
local GLARE_FROM = 12 -- and where a star's glare begins, a power of ten

local WHOLE = Spectrum.band(0, Spectrum.DECADES, 1, 0)
local NOTHING = Spectrum.new()
local PAST_ROCK = Spectrum.band(SensorSurroundings.sight, Spectrum.DECADES, 1, 0)
local PAST_GLARE = Spectrum.band(GLARE_FROM, Spectrum.DECADES, 0, 1)
local PAST_NEBULA = Spectrum.band(SensorSurroundings.sight, Spectrum.DECADES, 0, 1)

-- What gets through along the axis, for each mix of a rock, a glare and a nebula in the way.
local mixes = {}
local function throughOf(rock, glare, nebula)
    local key = (rock and 1 or 0) + (glare and 2 or 0) + (nebula and 4 or 0)
    local curve = mixes[key]
    if not curve then
        curve = rock and PAST_ROCK or WHOLE
        if glare then curve = Spectrum.times(curve, PAST_GLARE) end
        if nebula then curve = Spectrum.times(curve, PAST_NEBULA) end
        mixes[key] = curve
    end
    return curve
end

---@class SensorSurroundings
---@field through number[] what reaches the sensor along the axis, 0 to 1 per bin
---@field pings number the share of a scan and a pulse that gets there, 0 or 1
---@field by string what blocks some of the axis, "" for nothing
---@field blocked boolean a planet is in the way: nothing gets through
---@field background number background in the target's cell, per 20 m of cell
---@field backgroundWhy string[]
---@field cap integer the highest tier anything here can reach

--- Nothing in the way.
---@type SensorSurroundings
SensorSurroundings.open = {
    through = WHOLE, pings = 1, by = "", blocked = false, background = 0, backgroundWhy = {}, cap = 4,
}

local ROCK_BLOCKS = "an asteroid blocks all below " .. Spectrum.label(SensorSurroundings.sight)
local GLARE_HIDES = "the star's glare hides all above " .. Spectrum.label(GLARE_FROM)

--- A star, a planet or a rock among a sensor's objects, as `SensorSurroundings.of` reads it.
---@class SensorBody
---@field object SensorObject
---@field x number its place, metres from the sensor
---@field y number
---@field z number
---@field distance number metres
---@field radius number metres

---@class SensorBodies
---@field stars SensorBody[]
---@field planets SensorBody[]
---@field rocks SensorBody[]

--- The bodies among a sensor's objects that can be in the way of one.
---@param objects SensorObject[]
---@return SensorBodies
function SensorSurroundings.bodiesOf(objects)
    local bodies = { stars = {}, planets = {}, rocks = {} }
    for _, o in ipairs(objects) do
        local kind = o.kind
        local list = kind == "asteroid" and bodies.rocks or kind == "planet" and bodies.planets
            or kind == "star" and bodies.stars
        if list then
            local pos = o.pos
            list[#list + 1] = { object = o, x = pos.x, y = pos.y, z = pos.z, distance = length(pos), radius = o.radius }
        end
    end
    return bodies
end

--- Whether the line of sight towards a place crosses a body ahead: it passes
--- the body's centre within its radius. Asked of every body for every object,
--- so without an angle or a root.
---@param pos SensorVec the place
---@param d number its distance
---@param b SensorBody
---@return boolean
local function lineCrosses(pos, d, b)
    local x, y, z = pos.x, pos.y, pos.z
    if x * b.x + y * b.y + z * b.z <= 0 then return false end
    local cx, cy, cz = y * b.z - z * b.y, z * b.x - x * b.z, x * b.y - y * b.x
    local reach = b.radius * d
    return cx * cx + cy * cy + cz * cz <= reach * reach
end

-- Whether a thing at `pos`, `d` metres away, is in a star's glare: near one in the sensor's sky.
local function inGlare(pos, d, stars)
    if d <= GLARE_MIN_DISTANCE then return false end
    for _, b in ipairs(stars) do
        if pos.x * b.x + pos.y * b.y + pos.z * b.z > GLARE * d * b.distance then return true end
    end
    return false
end

-- Adds one background to what shares an object's cell.
local function addBackground(e, amount, what)
    e.background = e.background + amount
    e.backgroundWhy[#e.backgroundWhy + 1] = what .. " " .. amount
end

-- The planets round an object: whether one is in the way, and the background
-- of one behind it.
local function lookAtPlanets(e, pos, d, planets)
    for _, b in ipairs(planets) do
        if b.distance < d and lineCrosses(pos, d, b) then return true end
        if b.distance > d and angleBetween(pos, b) < math.asin(math.min(1, b.radius / b.distance)) then
            addBackground(e, BACKGROUND.planet, "planet behind")
        end
    end
    return false
end

--- The rocks round an object: whether one is in the way, and the background
--- of those next to it (a rock isn't lost among rocks).
local function lookAtRocks(e, o, d, rocks)
    local blocked, lost = false, o.kind ~= "asteroid"
    local pos = o.pos
    for _, b in ipairs(rocks) do
        if b.object ~= o then
            blocked = blocked or (b.distance < d and lineCrosses(pos, d, b))
            if lost and separation(pos, b) < ROCK_DISTANCE then addBackground(e, BACKGROUND.rock, "next to a rock") end
        end
    end
    return blocked
end

--- What is in the way of an object: planets block everything behind them,
--- asteroids the axis below sight, a star's glare hides heat and light, nebulae
--- block light. Nebulae, debris fields, radiation belts, a rock next to the
--- target and a planet behind it add background to its cell. Radiation belts
--- cap everything at T1.
---@param state SensorState
---@param o SensorObject
---@param bodies SensorBodies|nil the state's objects' (`bodiesOf`), for a caller that asks of many objects
---@return SensorSurroundings
function SensorSurroundings.of(state, o, bodies)
    bodies = bodies or SensorSurroundings.bodiesOf(state.objects)
    local e = { through = WHOLE, pings = 1, by = "", blocked = false, background = 0, backgroundWhy = {}, cap = 4 }
    local pos, d = o.pos, length(o.pos)
    local around = state.surroundings
    if around ~= "open" then addBackground(e, BACKGROUND[around], around) end
    if around == "radiation" then e.cap = 1 end
    if lookAtPlanets(e, pos, d, bodies.planets) then
        return { through = NOTHING, pings = 0, by = "behind the planet", blocked = true,
            background = 0, backgroundWhy = {}, cap = 0 }
    end
    local rock = lookAtRocks(e, o, d, bodies.rocks)
    -- One star outshines another's glare
    local glare = o.kind ~= "star" and inGlare(pos, d, bodies.stars)
    e.by = rock and ROCK_BLOCKS or glare and GLARE_HIDES or ""
    e.pings = rock and 0 or 1
    e.through = throughOf(rock, glare, around == "nebula")
    return e
end

return SensorSurroundings

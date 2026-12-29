-- What a sensor shows, ready to draw: every object with its bearing, height
-- and distance in the ship's frame, its reading and what the sensor remembers
-- of it, the target with its scan, and the sensor's own state. A contact the
-- sensor has lost but had classed shows as a ghost where it was last seen. Built from a
-- `SensorComponent` once per frame; plain tables only. What the player's other ships hear
-- joins it (`addShared`), marked as theirs: the sensor's own reading of it stays as it is, and
-- so do its target and scan.

local SensorModel = require("Modules.Sensors.SensorModel")

local SensorPicture = {}

local DEG = math.pi / 180
local PULSE_HEARD_TIME = 4 -- seconds the HUD shows who heard a pulse

---@class SensorContact
---@field object SensorObject
---@field reading SensorResult
---@field bearing number degrees clockwise from the ship's nose, in its plane
---@field elevation number degrees above the ship's plane (negative: below)
---@field distance number metres
---@field world table|nil where it is in the world (game units); for a ghost, where it was last seen
---@field known integer the best tier the sensor has had of it (0 = none)
---@field age number seconds since it last had that tier
---@field stale boolean a contact now, but it senses less of it than it has seen: the details are as last seen
---@field ghost boolean out of contact, shown where it was last seen
---@field lost number seconds since it was last a contact
---@field index integer its place in the sensor's object list (stable per object)
---@field echo number seconds of pulse echo left (0 = none)
---@field heardPulse boolean a ship or station within earshot of the last pulse, while it's recent
---@field shared integer|nil the tier a ship of the player's makes it out at, where the sensor doesn't hear it, or
---       knows less of it; nil for a contact of the sensor's own (`SensorPicture.addShared`)

---@class SensorTargetScan
---@field contact SensorContact
---@field echo SensorScanEcho
---@field read integer the best tier a scan has read (0 = none)
---@field progress number the running scan's progress, 0 to 1
---@field reading boolean a scan is reading a tier now
---@field inView boolean the target is where the scan can reach it
---@field ranges SensorRanges where it would reach each tier, in open space
---@field brief ShipBriefWords|nil who flies it and what it does, as last identified (`HudFeeds`)
---@field contents string[]|nil its cargo and log, once a full scan has read them (`HudFeeds`)

---@class SensorPictureData
---@field dials SensorDials
---@field scanning boolean
---@field heat number how hot the ship runs, 0 to 1
---@field bloom boolean own heat shows as a thermal bloom
---@field heardWithin number how far others hear the ship's own power draw, metres
---@field foundWithin number|nil from how close other ships find it while its cloak runs, metres (`HudFeeds`)
---@field pulseAge number seconds since the last pulse
---@field pulseHeardWithin number how far the pulse is heard, metres
---@field objects SensorContact[] every object, contact or not
---@field targeted boolean the sensor has a target, heard or not
---@field targetId any the id of the entity it targets (nil: none, or a target without one)
---@field target SensorTargetScan|nil the target, once it is one of the sensor's objects
---@field frame { forward: SensorVec, right: SensorVec, up: SensorVec } the ship's axes the picture is in (unit length)

local function dot(a, b)
    return a.x * b.x + a.y * b.y + a.z * b.z
end

--- Bearing and elevation (degrees) and distance (m) of a sensor-relative
--- position, in the ship's frame.
local function place(pos, forward, right, up)
    local f, r, u = dot(pos, forward), dot(pos, right), dot(pos, up)
    local flat = math.sqrt(f * f + r * r)
    return math.atan2(r, f) / DEG, math.atan2(u, flat) / DEG, math.sqrt(f * f + r * r + u * u)
end

--- The target's scan, from its contact `c`.
---@param state SensorState
---@param c SensorContact
---@return SensorTargetScan
local function scanOf(state, c)
    local o = c.object
    local echo = SensorModel.scanEcho(state, c.reading.passive)
    local read = state.reads[o] or 0
    return {
        contact = c,
        echo = echo,
        read = read,
        progress = state.progress[o] or 0,
        reading = state.scanning and c.reading.tier >= 1 and state.inView and echo.level > read,
        inView = state.inView,
        ranges = SensorModel.ranges(state, o),
    }
end

--- The picture of a sensor now.
---@param sensor SensorComponent
---@param forward Vec3f|SensorVec the ship's nose (unit length)
---@param right Vec3f|SensorVec the ship's right (unit length)
---@param up Vec3f|SensorVec the ship's up (unit length)
---@param kept SensorContact[]|nil contacts of an earlier picture nobody reads any more, to write into (a list
---       only for this); nil makes new ones
---@return SensorPictureData
function SensorPicture.build(sensor, forward, right, up, kept)
    local state = sensor:getState()
    local readings = sensor:getReadings()
    local dials = state.dials

    local objects, targetContact = {}, nil
    local pulseHeardWithin = SensorModel.heardWithin(dials.power)
    local pulseRecent = state.pulseAge < PULSE_HEARD_TIME
    for i, o in ipairs(state.objects) do
        local r = readings[o]
        if r then
            local m = state.memory[o]
            local ghost = r.tier == 0 and m ~= nil and m.tier >= 2 and o.lastPos ~= nil
            local bearing, elevation, distance = place(ghost and o.lastPos or o.pos, forward, right, up)
            local at = #objects + 1
            local c = kept and kept[at]
            if not c then
                c = {}
                if kept then kept[at] = c end
            end
            c.object = o
            c.reading = r
            c.bearing = bearing
            c.elevation = elevation
            c.distance = distance
            c.world = ghost and o.seenAt or o.world
            c.index = i
            c.echo = state.echoes[o] or 0
            c.known = m and m.tier or 0
            c.age = m and m.age or 0
            c.stale = r.tier >= 1 and m ~= nil and SensorModel.seenTier(m) > r.sensed and m.age > 0
            c.ghost = ghost
            c.lost = m and m.lost or 0
            c.heardPulse = not ghost and pulseRecent and (o.kind == "ship" or o.kind == "station")
                and c.distance <= pulseHeardWithin
            c.shared = nil
            objects[at] = c
            if o == state.target then targetContact = c end
        end
    end
    local targetEntity = sensor:getTargetEntity()

    return {
        dials = dials,
        scanning = state.scanning,
        heat = state.heat,
        bloom = state.heat >= SensorModel.constants.bloom,
        heardWithin = SensorModel.hullHeardWithin(state.ownMw),
        pulseAge = state.pulseAge,
        pulseHeardWithin = SensorModel.heardWithin(dials.power),
        objects = objects,
        targeted = sensor:hasTarget(),
        targetId = targetEntity and targetEntity.id,
        target = targetContact and scanOf(state, targetContact),
        frame = {
            forward = { x = forward.x, y = forward.y, z = forward.z },
            right = { x = right.x, y = right.y, z = right.z },
            up = { x = up.x, y = up.y, z = up.z },
        },
    }
end

-- The reading of a thing that isn't among the sensor's objects: it hears nothing of it.
local UNHEARD = {
    tier = 0, sensed = 0, why = "out of its reach", count = 1,
    passive = { snr = 0, lightSnr = 0, cells = 0, backgroundFactor = 1, surroundings = { blocked = true } },
}

--- The contact of a thing only the player's other ships have among theirs.
---@param c SensorContact|table one to write into
---@param o SensorObject
---@return SensorContact
local function unheard(c, o)
    c.object, c.reading, c.index = o, UNHEARD, o.entity.id
    c.echo, c.known, c.age, c.lost, c.heardPulse = 0, 0, 0, 0, false
    return c
end

--- Adds what the player's other ships hear to a picture, where it says more than the ship's own sensor
--- does: a contact the sensor doesn't have, or one it knows less of. Such a contact is `shared`.
---@param picture SensorPictureData
---@param heard FleetContact[]
---@param kept SensorContact[]|nil as for `build`, the same list
function SensorPicture.addShared(picture, heard, kept)
    if #heard == 0 then return end
    local objects, frame, own = picture.objects, picture.frame, {}
    for _, c in ipairs(objects) do
        if c.object.entity then own[c.object.entity.id] = c end
    end
    for _, h in ipairs(heard) do
        local c = own[h.object.entity.id]
        if not c then
            local at = #objects + 1
            c = unheard(kept and kept[at] or {}, h.object)
            if kept then kept[at] = c end
            objects[at] = c
        end
        if c.reading.tier == 0 or h.tier > math.max(c.reading.tier, c.known) then
            local o = c.object
            c.shared, c.ghost, c.stale, c.world = h.tier, false, c.known > h.tier, o.world
            c.bearing, c.elevation, c.distance = place(o.pos, frame.forward, frame.right, frame.up)
        end
    end
end

--- The tier a contact is made out at now, by the ship's sensor or another ship of the player's.
---@param c SensorContact
---@return integer
function SensorPicture.tierNow(c)
    return (math.max(c.reading.tier, c.shared or 0))
end

--- The most that is known of a contact: what is made out of it now, or was before.
---@param c SensorContact
---@return integer
function SensorPicture.tierKnown(c)
    return (math.max(c.reading.tier, c.shared or 0, c.known))
end

return SensorPicture

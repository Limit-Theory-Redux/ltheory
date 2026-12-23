-- What a sensor shows, ready to draw: every object with its bearing, height
-- and distance in the ship's frame, its reading and what the sensor remembers
-- of it, the target with its scan, and the sensor's own state. A contact the
-- sensor has lost but had classed shows as a ghost where it was last seen. Built from a
-- `SensorComponent` once per frame; plain tables only.

local SensorModel = require("Modules.Sensors.SensorModel")

local SensorPicture = {}

local DEG = math.pi / 180
local PULSE_HEARD_TIME = 4 -- seconds the HUD shows who heard a pulse

---@class (exact) SensorContact
---@field object SensorObject
---@field reading SensorResult
---@field bearing number degrees clockwise from the ship's nose, in its plane
---@field elevation number degrees above the ship's plane (negative: below)
---@field distance number metres
---@field world Position|{ x: number, y: number, z: number }|nil where it is in the world (game units); for a ghost, where it was last seen
---@field known integer the best tier the sensor has had of it (0 = none)
---@field age number seconds since it last had that tier
---@field stale boolean a contact now, but it senses less of it than it knows: the details are as last seen
---@field ghost boolean out of contact, shown where it was last seen
---@field lost number seconds since it was last a contact
---@field index integer its place in the sensor's object list (stable per object)
---@field echo number seconds of pulse echo left (0 = none)
---@field heardPulse boolean a ship or station within earshot of the last pulse, while it's recent

---@class (exact) SensorTargetScan
---@field contact SensorContact
---@field echo SensorScanEcho
---@field read integer the best tier a scan has read (0 = none)
---@field progress number the running scan's progress, 0 to 1
---@field reading boolean a scan is reading a tier now
---@field ranges SensorRanges where it would reach each tier, in open space

---@class (exact) SensorPictureData
---@field dials SensorDials
---@field scanning boolean
---@field heat number own heat, 0 to 1
---@field bloom boolean own heat shows as a thermal bloom
---@field heardWithin number how far others hear the ship's own power draw, metres
---@field pulseAge number seconds since the last pulse
---@field pulseHeardWithin number how far the pulse is heard, metres
---@field objects SensorContact[] every object, contact or not
---@field target SensorTargetScan|nil
---@field frame { forward: SensorVec, right: SensorVec, up: SensorVec } the ship's axes the picture is in (unit length)
---@field _contactPool? SensorContact[] pooled contact entries when reusing an `out` picture table
---@field _targetScratch? SensorTargetScan reused target scan table when reusing an `out` picture table

---@param a Vec3f|SensorVec
---@param b Vec3f|SensorVec
---@return number
local function dot(a, b)
    return a.x * b.x + a.y * b.y + a.z * b.z
end

--- Bearing and elevation (degrees) and distance (m) of a sensor-relative
--- position, in the ship's frame.
---@param pos Vec3f|SensorVec
---@param forward Vec3f|SensorVec
---@param right Vec3f|SensorVec
---@param up Vec3f|SensorVec
---@return number bearing, number elevation, number distance
local function place(pos, forward, right, up)
    local f, r, u = dot(pos, forward), dot(pos, right), dot(pos, up)
    local flat = math.sqrt(f * f + r * r)
    return math.atan2(r, f) / DEG, math.atan2(u, flat) / DEG, math.sqrt(f * f + r * r + u * u)
end

--- The picture of a sensor now. When `out` is provided, its table (along with
--- `out.objects`, pooled contact entries, `out.target`, and `out.frame`) is
--- populated and reused in place; omitting `out` allocates a fresh snapshot.
---@param sensor SensorComponent
---@param forward Vec3f|SensorVec the ship's nose (unit length)
---@param right Vec3f|SensorVec the ship's right (unit length)
---@param up Vec3f|SensorVec the ship's up (unit length)
---@param out? SensorPictureData optional table to reuse in place
---@return SensorPictureData
function SensorPicture.build(sensor, forward, right, up, out)
    local state = sensor:getState()
    local readings = sensor:getReadings()
    local dials = state.dials

    ---@type SensorContact[]
    local objects = out and out.objects or {}
    if out and not out.objects then
        out.objects = objects
    end
    ---@type SensorContact[]|nil
    local contactPool = out and out._contactPool or nil
    if out and not contactPool then
        contactPool = {}
        out._contactPool = contactPool
    end

    local count = 0
    ---@type SensorContact|nil
    local targetContact = nil
    local pulseHeardWithin = SensorModel.heardWithin(dials.power)
    local pulseRecent = state.pulseAge < PULSE_HEARD_TIME
    for i, o in ipairs(state.objects) do
        local r = readings[o]
        if r then
            local m = state.memory[o]
            local ghost = r.tier == 0 and m ~= nil and m.tier >= 2 and o.lastPos ~= nil
            local bearing, elevation, distance = place(ghost and o.lastPos or o.pos, forward, right, up)
            count = count + 1
            local world = ghost and o.seenAt or o.world
            local echo = state.echoes[o] or 0
            local known = m and m.tier or 0
            local age = m and m.age or 0
            local stale = r.tier >= 1 and m ~= nil and m.tier > r.sensed and m.age > 0
            local lost = m and m.lost or 0
            local heardPulse = not ghost and pulseRecent and (o.kind == "ship" or o.kind == "station")
                and distance <= pulseHeardWithin
            local pooled = contactPool and (contactPool[count] or objects[count]) or nil
            ---@type SensorContact
            local c
            if pooled then
                pooled.object = o
                pooled.reading = r
                pooled.bearing = bearing
                pooled.elevation = elevation
                pooled.distance = distance
                pooled.world = world
                pooled.index = i
                pooled.echo = echo
                pooled.known = known
                pooled.age = age
                pooled.stale = stale
                pooled.ghost = ghost
                pooled.lost = lost
                pooled.heardPulse = heardPulse
                c = pooled
            else
                c = {
                    object = o,
                    reading = r,
                    bearing = bearing,
                    elevation = elevation,
                    distance = distance,
                    world = world,
                    index = i,
                    echo = echo,
                    known = known,
                    age = age,
                    stale = stale,
                    ghost = ghost,
                    lost = lost,
                    heardPulse = heardPulse,
                }
            end
            if contactPool then
                contactPool[count] = c
            end
            objects[count] = c
            if o == state.target then targetContact = c end
        end
    end
    for i = #objects, count + 1, -1 do
        local stale = objects[i]
        if stale then
            rawset(stale, "object", nil)
            rawset(stale, "reading", nil)
            rawset(stale, "world", nil)
        end
        objects[i] = nil
    end

    ---@type SensorTargetScan|nil
    local target = nil
    if targetContact then
        local o = targetContact.object
        -- Its ranges (a search over distance per tier: some 200 runs of the
        -- model) only change when the model runs again
        local cache = state._rangesCache
        if not (cache and cache.object == o and cache.evaluation == state.evaluations) then
            cache = { object = o, evaluation = state.evaluations, ranges = SensorModel.ranges(state, o) }
            state._rangesCache = cache
        end
        local echo = SensorModel.scanEcho(state, targetContact.reading.passive)
        ---@type integer
        local read = state.reads[o] or 0
        local progress = state.progress[o] or 0
        local reading = state.scanning and targetContact.reading.tier >= 1 and echo.level > read
        local pooledTarget = out and (out._targetScratch or out.target) or nil
        if pooledTarget then
            pooledTarget.contact = targetContact
            pooledTarget.echo = echo
            pooledTarget.read = read
            pooledTarget.progress = progress
            pooledTarget.reading = reading
            pooledTarget.ranges = cache.ranges
            target = pooledTarget
        else
            target = {
                contact = targetContact,
                echo = echo,
                read = read,
                progress = progress,
                reading = reading,
                ranges = cache.ranges,
            }
        end
        if out then
            out._targetScratch = target
        end
    elseif out then
        local t = out._targetScratch
        if t then
            rawset(t, "contact", nil)
            rawset(t, "echo", nil)
            rawset(t, "ranges", nil)
        end
    end

    local frame = out and out.frame or nil
    if not frame then
        frame = {
            forward = { x = forward.x, y = forward.y, z = forward.z },
            right = { x = right.x, y = right.y, z = right.z },
            up = { x = up.x, y = up.y, z = up.z },
        }
    else
        local fwd, rgt, upv = frame.forward, frame.right, frame.up
        if not fwd then
            fwd = { x = forward.x, y = forward.y, z = forward.z }
            frame.forward = fwd
        else
            fwd.x, fwd.y, fwd.z = forward.x, forward.y, forward.z
        end
        if not rgt then
            rgt = { x = right.x, y = right.y, z = right.z }
            frame.right = rgt
        else
            rgt.x, rgt.y, rgt.z = right.x, right.y, right.z
        end
        if not upv then
            upv = { x = up.x, y = up.y, z = up.z }
            frame.up = upv
        else
            upv.x, upv.y, upv.z = up.x, up.y, up.z
        end
    end

    local bloom = state.heat >= SensorModel.constants.bloom
    local heardWithin = SensorModel.heardWithin(dials.ownMw)
    if out then
        out.dials = dials
        out.scanning = state.scanning
        out.heat = state.heat
        out.bloom = bloom
        out.heardWithin = heardWithin
        out.pulseAge = state.pulseAge
        out.pulseHeardWithin = pulseHeardWithin
        out.objects = objects
        out.target = target
        out.frame = frame
        return out
    end
    return {
        dials = dials,
        scanning = state.scanning,
        heat = state.heat,
        bloom = bloom,
        heardWithin = heardWithin,
        pulseAge = state.pulseAge,
        pulseHeardWithin = pulseHeardWithin,
        objects = objects,
        target = target,
        frame = frame,
    }
end

return SensorPicture

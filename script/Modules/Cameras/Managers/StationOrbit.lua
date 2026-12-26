local CinematicShot = require("Modules.Cameras.Managers.CinematicShot")

local V = CinematicShot.vec
local UP = { x = 0, y = 1, z = 0 }
local DEG = math.pi / 180

-- The directions round the station looked at for the opening shot, and how far round (degrees) the drift
-- is judged each way.
local AZIMUTHS = 36
local DRIFT_LOOKS = { 15, 30, 45, 60 }
-- The light falls on the station from this far off the camera (degrees): it shows its shape.
local LIGHT_ANGLE = 55
-- How fast the shown angles and distance follow the asked ones, a second (the distance slower when it
-- opens up again than when something is in the way).
local TURN_RATE, NEAR_RATE, FAR_RATE = 9, 4, 1.6
-- The drift takes this long to reach its speed or stop, about.
local DRIFT_RATE = 1.1

--- What the camera keeps clear of or shows behind the station: a sphere about `at`, from the station's
--- middle (game units). A `world` (a planet or moon) makes a backdrop.
---@class StationOrbitBody
---@field at table { x, y, z }
---@field radius number
---@field world boolean|nil

--- A slow orbit round a station, composed like a film shot. It opens on the side the station looks best
--- from: the light from the side, a planet behind when there is one near, the docked ship's side rather
--- than the far one, and clear of everything round it. From there it drifts round by itself with a slight
--- rise and fall; the player's turns and zooms (`input`) move it, and it drifts on once they stop. What
--- stands between the station and the camera brings the camera in, before it gets there.
---
--- Its points are plain doubles from the station's middle ({ x, y, z }), so it holds wherever the station
--- is; `Config.render.stationView` has its numbers.
---@class StationOrbit
---@overload fun(place: { radius: number, bodies: StationOrbitBody[], light: table|nil, side: table|nil }): StationOrbit
local StationOrbit = Class("StationOrbit", function(self, place)
    self.cfg = Config.render.stationView
    self.radius = place.radius
    self.bodies = place.bodies or {}
    self.light = place.light
    self.side = place.side
    self.azimuth, self.pitch = 0, 0.1
    self.wanted = self.cfg.distance * self.radius
    self.turning = 1
    -- How far the drift has got going (0 at rest, 1 at its speed) and how long the player has let go.
    self.drift, self.idle = 0, math.huge
    self.age = 0
    self:frame()
end)

---@param azimuth number radians round the world's up
---@param pitch number radians above the level
---@return table direction
local function direction(azimuth, pitch)
    local c = math.cos(pitch)
    return { x = c * math.sin(azimuth), y = math.sin(pitch), z = c * math.cos(azimuth) }
end
StationOrbit.direction = direction

--- How far from the station's middle the camera may stand along `dir`, up to `wanted`: short of the
--- first body in the way.
---@param dir table
---@param wanted number
---@return number
function StationOrbit:clear(dir, wanted)
    local reach = wanted
    for _, body in ipairs(self.bodies) do
        local along = V.dot(body.at, dir)
        local gap = V.dot(body.at, body.at) - body.radius * body.radius
        -- (A body round the station's middle, its own rock say, is no obstacle.)
        if along > 0 and gap > 0 then
            local cut = along * along - gap
            if cut > 0 then reach = math.min(reach, along - math.sqrt(cut)) end
        end
    end
    return reach
end

--- How good a shot from `azimuth` and `pitch` is; -math.huge for one with no room.
---@param azimuth number
---@param pitch number
---@return number
function StationOrbit:score(azimuth, pitch)
    local dir = direction(azimuth, pitch)
    local wanted = self.cfg.distance * self.radius
    local reach = self:clear(dir, wanted)
    if reach < self.cfg.minDistance * self.radius then return -math.huge end
    local score = -0.8 * (1 - reach / wanted)
    if self.light then
        local off = math.deg(math.acos(math.max(-1, math.min(1, V.dot(dir, self.light)))))
        score = score + math.max(-0.8, 1 - math.abs(off - LIGHT_ANGLE) / LIGHT_ANGLE)
    end
    if self.side then score = score + 0.35 * V.dot(dir, self.side) end
    -- A world behind the station: best with its limb across the frame, less when it fills the frame.
    local backdrop = 0
    for _, body in ipairs(self.bodies) do
        if body.world then
            local to = V.sub(body.at, V.scale(dir, reach))
            local size = math.deg(math.asin(math.min(1, body.radius / math.max(V.len(to), 1e-9))))
            local off = math.deg(math.acos(math.max(-1, math.min(1, -V.dot(V.norm(to), dir)))))
            local limb = math.max(0, math.abs(off - size) - 6)
            backdrop = math.max(backdrop, math.min(1, size / 5) * math.max(0, 1 - limb / 26))
        end
    end
    return score + 0.7 * backdrop - math.abs(math.deg(pitch) - 7) / 90
end

--- Takes the best shot: its side, its height, and which way it drifts from there.
function StationOrbit:frame()
    local best = -math.huge
    for _, height in ipairs(self.cfg.pitches) do
        for i = 0, AZIMUTHS - 1 do
            local azimuth = i / AZIMUTHS * 2 * math.pi
            local score = self:score(azimuth, height * DEG)
            if score > best then best, self.azimuth, self.pitch = score, azimuth, height * DEG end
        end
    end
    local function ahead(sign)
        local sum = 0
        for _, step in ipairs(DRIFT_LOOKS) do
            sum = sum + math.max(-3, self:score(self.azimuth + sign * step * DEG, self.pitch))
        end
        return sum
    end
    self.turning = ahead(1) >= ahead(-1) and 1 or -1
    self.shownAzimuth, self.shownPitch = self.azimuth, self.pitch
    self.shown = self:clear(direction(self.azimuth, self.pitch), self.wanted)
end

--- Turns and zooms the camera: the player's hand on it.
---@param yaw number radians
---@param pitch number radians
---@param zoom number wheel notches, + nearer
---@param held boolean the player still holds it (it doesn't drift)
function StationOrbit:input(yaw, pitch, zoom, held)
    local limit = self.cfg.pitchLimit * DEG
    self.azimuth = self.azimuth + yaw
    self.pitch = math.max(-limit, math.min(limit, self.pitch + pitch))
    if zoom ~= 0 then
        self.wanted = math.max(self.cfg.minDistance * self.radius, math.min(self.cfg.maxDistance * self.radius,
            self.wanted * math.exp(-zoom * self.cfg.zoomStep)))
    end
    if held then self.idle = 0 end
end

--- Turns the drift toward a direction from the station's middle, the shorter way round (the way a ship
--- comes out, say).
---@param dir table
function StationOrbit:turnToward(dir)
    local off = math.atan2(dir.x, dir.z) - self.shownAzimuth
    off = (off + math.pi) % (2 * math.pi) - math.pi
    if math.abs(off) > 0.1 then self.turning = off > 0 and 1 or -1 end
end

--- Moves the camera on by `dt` seconds.
---@param dt number
---@param loose number 0..1: how much of the drift it has (none while it is still on its way in)
function StationOrbit:update(dt, loose)
    local cfg = self.cfg
    self.idle = self.idle + dt
    local going = self.idle >= cfg.resumeAfter and self.turning * loose or 0
    self.drift = self.drift + (going - self.drift) * (1 - math.exp(-DRIFT_RATE * dt))
    self.azimuth = self.azimuth + self.drift * cfg.driftSpeed * DEG * dt
    self.age = self.age + dt * loose

    local k = 1 - math.exp(-TURN_RATE * dt)
    self.shownAzimuth = self.shownAzimuth + (self.azimuth - self.shownAzimuth) * k
    self.shownPitch = self.shownPitch + (self.pitch - self.shownPitch) * k

    -- Room where it is and where it is going; with none ahead it turns back.
    local least = cfg.minDistance * self.radius
    local ahead = self:clear(direction(self.shownAzimuth + self.turning * 0.35, self.shownPitch), self.wanted)
    if ahead < least then self.turning = -self.turning end
    local room = math.min(self:clear(direction(self.shownAzimuth, self.shownPitch), self.wanted),
        self:clear(direction(self.shownAzimuth + self.turning * 0.12, self.shownPitch), self.wanted))
    room = math.max(room, 1.05 * self.radius)
    self.shown = self.shown + (room - self.shown) * (1 - math.exp(-(room < self.shown and NEAR_RATE or FAR_RATE) * dt))
end

--- Where the camera is, from the station's middle: its angles and its distance, the sway added.
---@return number azimuth, number pitch, number distance
function StationOrbit:place()
    local sway = self.cfg.sway
    -- It starts at rest: the sway grows over its first seconds.
    local w = CinematicShot.ease(self.age / 12)
    local pitch = self.shownPitch + w * sway.pitch * DEG * math.sin(2 * math.pi * self.age / sway.pitchPeriod)
    -- (Only ever nearer than the room there is.)
    local near = 1 - w * sway.distance * 0.5 * (1 - math.cos(2 * math.pi * self.age / sway.distancePeriod))
    return self.shownAzimuth, pitch, math.max(self.shown * near, 1.05 * self.radius)
end

--- The way the camera at `eye` (from the station's middle) looks for the station to sit at `frameOffset`.
---@param eye table
---@param fov number vertical, degrees
---@param aspect number the screen's width over its height
---@return table forward
function StationOrbit:lookFrom(eye, fov, aspect)
    local offset = self.cfg.frameOffset
    local forward = V.norm(V.scale(eye, -1))
    local right = V.norm(V.cross(forward, UP), { x = 1, y = 0, z = 0 })
    local up = V.cross(right, forward)
    local halfH = V.len(eye) * math.tan(math.rad(fov) * 0.5)
    local halfW = halfH * aspect
    local to = V.add(V.scale(right, -offset[1] * halfW), V.scale(up, -offset[2] * halfH))
    return V.norm(V.sub(to, eye))
end

return StationOrbit

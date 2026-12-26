-- The map's camera (doc/script/map.md): it orbits a focus, at a distance that spans the galaxy down to
-- a ship's hull, turned by a yaw and tilted by a pitch. Positions are in the map's frame (light
-- years, y up; see `MapData`), kept in Lua's doubles; the matrices it makes are relative to its eye,
-- so what is drawn near the eye keeps its precision.
--
-- Zoom, turns and pans ease towards their targets. A flight (`flyTo`) moves the focus and the distance
-- together along a path through log-distance space that rises over long hops, so going from one
-- system to another or from the galaxy into a system reads as one move. A zoom can hold a point: it
-- keeps its place on the screen while the distance eases, or comes to the middle (`hold`).

local FOV_DEG = 50
local MIN_PITCH, MAX_PITCH = -1.45, 1.45
-- How far from the focus, in the view's distances, a held point is about to leave the screen.
local OFF_SCREEN = 0.4

-- What a zoom closes on (`MapCamera:hold`).
---@class MapCameraAnchor
---@field x number Its place in the map's frame, kept up to date by whoever holds something that moves
---@field y number
---@field z number
---@field u number How far it is from the focus, right, up and back in the view, over the distance
---@field v number
---@field w number
---@field pull boolean Zooming in also draws it to the middle
---@field entry table|nil The map entry it is the place of

---@class MapCamera
local MapCamera = Class("MapCamera", function(self)
    self.focus = { 0, 0, 0 }
    self.dist, self.distTarget = 100, 100
    self.minDist, self.maxDist = 1e-9, 1e5
    self.yaw, self.yawTarget = 0.6, 0.6
    self.pitch, self.pitchTarget = 0.75, 0.75
    self.flight = nil
    -- What the zoom closes on (`hold`), until it has settled.
    ---@type MapCameraAnchor|nil
    self.anchor = nil
    self.fovY = math.rad(FOV_DEG)
    self.eye = { 0, 0, 0 }
    -- The view's basis (right, up, back), refreshed by `update`.
    self.rx, self.ry, self.rz = 1, 0, 0
    self.ux, self.uy, self.uz = 0, 1, 0
    self.bx, self.by, self.bz = 0, 0, 1
    self.w, self.h = 1, 1
    self.view = Matrix.Identity()
    self.proj = Matrix.Identity()
end)

---Sets the limits of the zoom.
function MapCamera:setRange(minDist, maxDist)
    self.minDist, self.maxDist = minDist, maxDist
    self.distTarget = Math.Clamp(self.distTarget, minDist, maxDist)
end

---Jumps to a view at once.
function MapCamera:set(x, y, z, dist)
    self.focus[1], self.focus[2], self.focus[3] = x, y, z
    self.dist, self.distTarget = dist, dist
    self.flight, self.anchor = nil, nil
end

---Flies to a focus and distance over `seconds`, through a wider view when the hop is long against
---the distances at its ends.
function MapCamera:flyTo(x, y, z, dist, seconds)
    local f = self.focus
    local hop = math.sqrt((x - f[1]) ^ 2 + (y - f[2]) ^ 2 + (z - f[3]) ^ 2)
    local la, lb = math.log(self.dist), math.log(dist)
    -- Rise to see both ends at once, if they are far apart.
    local top = math.max(la, lb, math.log(math.max(hop * 1.1, 1e-12)))
    self.flight = {
        from = { f[1], f[2], f[3] }, to = { x, y, z }, la = la, lb = lb, top = top,
        t = 0, seconds = seconds or 1.2,
    }
    self.anchor = nil
    self.distTarget = dist
end

---Moves the focus to a point over `seconds`, straight (no rise), keeping the distance but ending no
---nearer than `closest`.
function MapCamera:moveTo(x, y, z, closest, seconds)
    local f = self.focus
    self.distTarget = math.max(self.distTarget, closest)
    local l = math.log(self.distTarget)
    self.flight = {
        from = { f[1], f[2], f[3] }, to = { x, y, z }, la = math.log(self.dist), lb = l, top = l,
        t = 0, seconds = seconds or 0.6,
    }
    -- A point the wheel holds would override the flight's focus.
    self.anchor = nil
end

---Whether a flight is under way.
function MapCamera:flying()
    return self.flight ~= nil
end

---Zooms by `steps` (positive in), towards the target distance; a flight goes on, to end there.
function MapCamera:zoom(steps, rate)
    self.distTarget = Math.Clamp(self.distTarget * math.exp(-(rate or 0.22) * steps), self.minDist, self.maxDist)
end

---Holds a point while the zoom eases: it keeps its place on the screen, or with `pull` comes to the
---middle as the view closes in.
---@param x number
---@param y number
---@param z number
---@param pull boolean
---@param entry table|nil The map entry it is the place of
function MapCamera:hold(x, y, z, pull, entry)
    local f, d = self.focus, self.dist
    local dx, dy, dz = (x - f[1]) / d, (y - f[2]) / d, (z - f[3]) / d
    self.anchor = {
        x = x, y = y, z = z, pull = pull, entry = entry,
        u = dx * self.rx + dy * self.ry + dz * self.rz,
        v = dx * self.ux + dy * self.uy + dz * self.uz,
        w = dx * self.bx + dy * self.by + dz * self.bz,
    }
end

---Turns and tilts the target view.
function MapCamera:turn(dyaw, dpitch)
    self.yawTarget = self.yawTarget + dyaw
    self.pitchTarget = Math.Clamp(self.pitchTarget + dpitch, MIN_PITCH, MAX_PITCH)
end

---Moves the focus in the plane by screen-relative amounts (fractions of the distance).
function MapCamera:pan(right, forward)
    self.flight, self.anchor = nil, nil
    local d = self.dist
    local cy, sy = math.cos(self.yaw), math.sin(self.yaw)
    local f = self.focus
    -- Right and forward along the plane, from the yaw.
    f[1] = f[1] + (cy * right - sy * forward) * d
    f[3] = f[3] + (-sy * right - cy * forward) * d
end

local function smoothstep(t)
    return t * t * (3 - 2 * t)
end

---Eases the view towards its targets and refreshes the eye, the basis and the matrices.
---@param dt number Real seconds
---@param w number Viewport width, pixels
---@param h number Viewport height, pixels
function MapCamera:update(dt, w, h)
    local fl = self.flight
    if fl then
        fl.t = math.min(1, fl.t + dt / fl.seconds)
        -- A zoom on the way (`zoom`) moves the flight's end.
        fl.lb = fl.lb + (math.log(self.distTarget) - fl.lb) * math.min(1, 10 * dt)
        local t = smoothstep(fl.t)
        for i = 1, 3 do self.focus[i] = fl.from[i] + (fl.to[i] - fl.from[i]) * t end
        -- Log distance: from the start, over the top (a parabola through it), to the end.
        local straight = fl.la + (fl.lb - fl.la) * t
        local rise = math.max(0, fl.top - math.max(fl.la, fl.lb))
        self.dist = math.exp(straight + rise * 4 * t * (1 - t))
        if fl.t >= 1 then
            self.flight = nil
            self.dist = math.exp(fl.lb)
        end
    else
        local before = self.dist
        local la, lb = math.log(before), math.log(self.distTarget)
        self.dist = math.exp(la + (lb - la) * math.min(1, 10 * dt))
        local a = self.anchor
        if a and a.pull and self.dist < before then
            -- Drawn to the middle as the view closes in; from off the screen, soon.
            local s = self.dist / before
            if a.u * a.u + a.v * a.v + a.w * a.w > OFF_SCREEN * OFF_SCREEN then s = s * math.exp(-6 * dt) end
            a.u, a.v, a.w = a.u * s, a.v * s, a.w * s
        end
    end
    local k = math.min(1, 12 * dt)
    self.yaw = self.yaw + (self.yawTarget - self.yaw) * k
    self.pitch = self.pitch + (self.pitchTarget - self.pitch) * k

    -- The eye on its sphere round the focus; the view looks at the focus, y up.
    local cp, sp = math.cos(self.pitch), math.sin(self.pitch)
    local cy, sy = math.cos(self.yaw), math.sin(self.yaw)
    local ox, oy, oz = cp * sy, sp, cp * cy
    -- Back (towards the eye), right = up x back, up = back x right.
    self.bx, self.by, self.bz = ox, oy, oz
    local rx, rz = oz, -ox
    local rl = math.sqrt(rx * rx + rz * rz)
    rx, rz = rx / rl, rz / rl
    self.rx, self.ry, self.rz = rx, 0, rz
    self.ux, self.uy, self.uz = oy * rz, oz * rx - ox * rz, -oy * rx
    -- A held point keeps its place in the view, as the distance and the turn are now.
    local f, a, d = self.focus, self.anchor, self.dist
    if a then
        f[1] = a.x - d * (a.u * self.rx + a.v * self.ux + a.w * self.bx)
        f[2] = a.y - d * (a.u * self.ry + a.v * self.uy + a.w * self.by)
        f[3] = a.z - d * (a.u * self.rz + a.v * self.uz + a.w * self.bz)
        if math.abs(math.log(self.distTarget / d)) < 1e-4 and math.abs(self.pitchTarget - self.pitch) < 1e-4 then
            self.anchor = nil
        end
    end
    self.eye[1], self.eye[2], self.eye[3] = f[1] + ox * d, f[2] + oy * d, f[3] + oz * d

    self.w, self.h = w, h
    self.view = Matrix.LookAt(Vec3f(0, 0, 0), Vec3f(-ox, -oy, -oz), Vec3f(0, 1, 0))
    self.proj = Matrix.Perspective(math.deg(self.fovY), w / h, self.dist * 1e-4, self.dist * 1e6)
    self.focal = 1 / math.tan(self.fovY * 0.5)
end

---Where a point of the map's frame is on the screen (pixels, y down) and how far it is in front of the
---eye; nil behind the eye.
---@return number|nil x
---@return number|nil y
---@return number|nil depth
function MapCamera:project(x, y, z)
    local e = self.eye
    local dx, dy, dz = x - e[1], y - e[2], z - e[3]
    local depth = -(dx * self.bx + dy * self.by + dz * self.bz)
    if depth <= self.dist * 1e-4 then return nil end
    local vx = dx * self.rx + dy * self.ry + dz * self.rz
    local vy = dx * self.ux + dy * self.uy + dz * self.uz
    local f = self.focal / depth
    local sx = self.w * 0.5 + vx * f * self.h * 0.5
    local sy = self.h * 0.5 - vy * f * self.h * 0.5
    return sx, sy, depth
end

---The eye's ray through a pixel: the way it goes for each unit of depth in front of the eye.
---@param px number
---@param py number
---@return number dx, number dy, number dz
function MapCamera:ray(px, py)
    local w, h = math.max(self.w, 1), math.max(self.h, 1)
    local f = self.focal or 1
    local nx, ny = (px / w * 2 - 1) * w / h / f, (1 - py / h * 2) / f
    return -self.bx + self.rx * nx + self.ux * ny, -self.by + self.ry * nx + self.uy * ny,
        -self.bz + self.rz * nx + self.uz * ny
end

---How many pixels a length of the map's frame takes at `depth`.
function MapCamera:pixels(length, depth)
    return length * self.focal * self.h * 0.5 / depth
end

return MapCamera

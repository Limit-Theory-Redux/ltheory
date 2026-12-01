--- One shot of the cinematic camera: how the camera moves about its subject
--- for the shot's length. The kinds:
---   orbit     circles the subject (or the middle of a fight), rising or sinking a little
---   flyby     waits ahead of the subject, off its path, and turns to watch it pass
---   chase     rides behind and above the subject, lagging its turns
---   tracking  holds still far off on a long lens and follows the subject
--- Points are plain doubles ({ x, y, z } of numbers), not Vec3f: the world is
--- large and a ship small, and the camera must not jitter about it.
---
--- `pose(t)` gives the camera's eye, the point it looks at and its field of
--- view `t` seconds into the shot; `CinematicDirector` eases between shots.
---@class CinematicShot
---@field kind string orbit|flyby|chase|tracking
---@field subject table the director's subject (see CinematicDirector:subjectState)
---@field duration number seconds
---@overload fun(kind: string, subject: table, duration: number, rng: RNG): CinematicShot
local CinematicShot = Class("CinematicShot", function(self, kind, subject, duration, rng)
    self.kind = kind
    self.subject = subject
    self.duration = duration
    self.rng = rng
    self.fov = 50
    self:setup()
end)

-- Field of view of each kind, degrees
local FOV = { orbit = 50, flyby = 58, chase = 66, tracking = 24 }

local function add(a, b) return { x = a.x + b.x, y = a.y + b.y, z = a.z + b.z } end
local function sub(a, b) return { x = a.x - b.x, y = a.y - b.y, z = a.z - b.z } end
local function scale(a, s) return { x = a.x * s, y = a.y * s, z = a.z * s } end
local function dot(a, b) return a.x * b.x + a.y * b.y + a.z * b.z end
local function len(a) return math.sqrt(dot(a, a)) end
local function cross(a, b)
    return { x = a.y * b.z - a.z * b.y, y = a.z * b.x - a.x * b.z, z = a.x * b.y - a.y * b.x }
end
local function norm(a, fallback)
    local l = len(a)
    if l < 1e-12 then return fallback or { x = 0, y = 0, z = 1 } end
    return scale(a, 1 / l)
end
CinematicShot.vec = { add = add, sub = sub, scale = scale, dot = dot, len = len, cross = cross, norm = norm }

local UP = { x = 0, y = 1, z = 0 }

--- Smooth start and end: 0 at 0, 1 at 1, flat at both.
---@param t number
---@return number
function CinematicShot.ease(t)
    t = math.max(0, math.min(1, t))
    return t * t * t * (t * (t * 6 - 15) + 10)
end

---@private
function CinematicShot:range(pair)
    return pair[1] + (pair[2] - pair[1]) * self.rng:getUniform()
end

--- The shot's own choices, made once: angles, sides, distances.
---@private
function CinematicShot:setup()
    local cfg = Config.render.cinematic
    local s = self.subject
    local r = s.radius
    self.fov = FOV[self.kind] or 50
    local side = self.rng:getUniform() < 0.5 and -1 or 1
    self.side = side

    if self.kind == "orbit" then
        local d = s.scenery and cfg.sceneryDistance or cfg.orbit.distance
        self.distance = r * self:range(d)
        self.angle0 = self.rng:getUniform() * math.pi * 2
        -- About a quarter turn over the shot at most, slower when far
        self.sweep = side * math.min(cfg.orbit.speed * self.duration, math.pi * 0.5)
        self.height0 = self:range(cfg.orbit.height)
        self.height1 = self:range(cfg.orbit.height)
        if s.scenery then self.fov = 42 end
    elseif self.kind == "flyby" then
        -- Where the subject will be a little into the shot, then off its path
        local f = cfg.flyby
        local v = s.velocity
        local speed = len(v)
        local dir = norm(v, s.forward)
        local lateral = norm(cross(dir, UP), { x = 1, y = 0, z = 0 })
        -- Where it will be about halfway through the shot, so it passes the
        -- camera mid-shot; within reach of the lens however fast it flies
        local ahead = math.min(math.max(f.lead * r, speed * self.duration * f.pass), f.maxLead * r)
        local point = add(s.center, scale(dir, ahead))
        point = add(point, scale(lateral, side * f.offset * r))
        point = add(point, scale(UP, (self.rng:getUniform() - 0.3) * f.offset * r))
        self.eye = point
    elseif self.kind == "chase" then
        self.lagForward = s.forward
        self.lagUp = s.up
    elseif self.kind == "tracking" then
        local d = r * self:range(cfg.tracking.distance)
        if s.scenery then d = r * 6 end
        local a = self.rng:getUniform() * math.pi * 2
        local h = (self.rng:getUniform() - 0.3) * 0.6
        local offset = norm({ x = math.cos(a), y = h, z = math.sin(a) })
        self.eye = add(s.center, scale(offset, d))
    end
end

--- The field of view in which `radius` at `distance` spans 1 / `share` of the frame's half-height, within `lo`..`hi` degrees.
---@private
function CinematicShot:lensFor(distance, radius, share, lo, hi)
    local fov = math.deg(2 * math.atan(share * radius / math.max(distance, 1e-9)))
    return math.max(lo, math.min(hi, fov))
end

--- The camera `t` seconds into the shot.
---@param t number
---@param dt number seconds since the last pose (for the chase's lag)
---@return table eye
---@return table look the point the camera looks at
---@return number fov degrees
---@return table up the camera's up
function CinematicShot:pose(t, dt)
    local s = self.subject
    local r = s.radius
    local u = t / math.max(self.duration, 1e-3)
    local look = s.focus or s.center

    if self.kind == "orbit" then
        local e = CinematicShot.ease(u)
        local a = self.angle0 + self.sweep * e
        local h = self.height0 + (self.height1 - self.height0) * e
        local dir = norm({ x = math.cos(a), y = h, z = math.sin(a) })
        return add(look, scale(dir, self.distance)), look, self.fov, UP
    elseif self.kind == "flyby" then
        -- The lens zooms with the distance, so the subject keeps a size in the
        -- frame from far off until it sweeps past
        return self.eye, look, self:lensFor(len(sub(s.center, self.eye)), r, 2.4, 18, 62), UP
    elseif self.kind == "chase" then
        -- The camera's frame follows the subject's with a lag, so turns swing it out
        local cfg = Config.render.cinematic.chase
        local k = 1 - math.exp(-dt / math.max(cfg.lag, 1e-3))
        self.lagForward = norm(add(self.lagForward, scale(sub(s.forward, self.lagForward), k)), s.forward)
        self.lagUp = norm(add(self.lagUp, scale(sub(s.up, self.lagUp), k)), UP)
        local eye = add(s.center, scale(self.lagForward, -cfg.distance * r))
        eye = add(eye, scale(self.lagUp, cfg.height * r))
        local target = add(s.center, scale(self.lagForward, 2 * r))
        -- Toward the fight's other ship when there is one, so both are in frame
        if s.focus then target = add(scale(target, 0.5), scale(s.focus, 0.5)) end
        return eye, target, self.fov, self.lagUp
    else -- tracking: a long lens that keeps the subject's size as it moves
        return self.eye, look, self:lensFor(len(sub(s.center, self.eye)), r, 1.6, 5, 40), UP
    end
end

return CinematicShot

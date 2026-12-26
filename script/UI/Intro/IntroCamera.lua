local Registry = require("Core.ECS.Registry")
local PhysicsComponents = require("Modules.Physics.Components")
local CelestialComponents = require("Modules.CelestialObjects.Components")
local PaniniProjection = require("Shared.Helpers.PaniniProjection")
local SmoothTrack = require("Shared.Helpers.SmoothTrack")

local sqrt, sin, cos, tan, atan, atan2, asin, exp, log = math.sqrt, math.sin, math.cos, math.tan, math.atan,
    math.atan2, math.asin, math.exp, math.log

-- The star's angular size (the tangent of its radius) that still leaves the mark round it clear, and
-- below which it is a mere point.
local STAR_LARGE, STAR_SMALL = 0.045, 0.004
-- The planet's size against the mark's large body: a little less, for the body to cover it.
local BEHIND = 0.94
-- The steps in which the view is laid out while the mark moves up.
local MOVE_STEPS = 6
-- When the camera's way is looked over for bodies in it, seconds.
local LOOKS = { 0, 2, 4, 6, 7, 8, 9, 11 }

---The unit vector along (x, y, z).
local function unit(x, y, z)
    local l = 1 / sqrt(x * x + y * y + z * z)
    return x * l, y * l, z * l
end

---@class IntroBody
---@field entity Entity
---@field x number
---@field y number
---@field z number
---@field radius number
---@field outer number the radius of its rings, or its own

---The intro's camera: it rises over the night side of a planet until its star clears the edge, then draws
---back while the planet swings round the star on the screen, and rests where the two stand as the logo's
---mark needs them: the star in its middle, the planet behind the large body on its orbit. From then on
---it keeps its place, and turns and opens its view with the mark (`IntroLogo:markAt`).
---
---The pose at a moment comes from the time alone: how far the planet is, and at which angle and how far
---from the star it stands on the screen.
---@class IntroCamera
---@field eye { x: number, y: number, z: number }
---@field forward { x: number, y: number, z: number }
---@field right { x: number, y: number, z: number }
---@field up { x: number, y: number, z: number }
---@field toPlanet { x: number, y: number, z: number } the way to the planet's middle, unit length
---@field distance number to the planet's middle
---@field fov number vertical, degrees
---@overload fun(self: IntroCamera, planet: IntroBody, star: IntroBody, logo: IntroLogo): IntroCamera class internal
---@overload fun(planet: IntroBody, star: IntroBody, logo: IntroLogo): IntroCamera class external
local IntroCamera = Class("IntroCamera", function(self, planet, star, logo)
    self.planet, self.star, self.logo = planet, star, logo
    self.eye, self.forward, self.right, self.up = {}, {}, {}, {}
    self.toPlanet = {}
end)

---@param entity Entity
---@return IntroBody|nil
local function bodyOf(entity)
    local transform = entity:get(PhysicsComponents.Transform)
    if not transform then return nil end
    local p, r = transform:getPos(), transform:getScale()
    return { entity = entity, x = p.x, y = p.y, z = p.z, radius = r, outer = r }
end

---The planets, moons and stars of the scene.
---@return IntroBody[] planets, IntroBody[] others
local function bodies()
    local planets, others, byId = {}, {}, {}
    for entity in Registry:view(CelestialComponents.Planet) do
        local b = bodyOf(entity)
        if b then planets[#planets + 1], byId[entity.id] = b, b end
    end
    for entity in Registry:view(CelestialComponents.Moon) do others[#others + 1] = bodyOf(entity) end
    local CoreComponents = require("Modules.Core.Components")
    for ring in Registry:view(CelestialComponents.AsteroidRing) do
        local parent = ring:get(CoreComponents.Parent)
        local planet = parent and parent:getParent()
        local b, transform = planet and byId[planet.id], ring:get(PhysicsComponents.Transform)
        if b and transform then b.outer = math.max(b.outer, transform:getScale()) end
    end
    return planets, others
end

---Whether a body is in the camera's way, or before the star, at one of the moments of `LOOKS`.
---@private
---@param list IntroBody[]
---@return boolean
function IntroCamera:blockedBy(list)
    local star = self.star
    for i = 1, #LOOKS do
        self:pose(LOOKS[i])
        local e = self.eye
        local sx, sy, sz = star.x - e.x, star.y - e.y, star.z - e.z
        local starAway = sqrt(sx * sx + sy * sy + sz * sz)
        for _, b in ipairs(list) do
            if b ~= self.planet then
                local x, y, z = b.x - e.x, b.y - e.y, b.z - e.z
                local d = sqrt(x * x + y * y + z * z)
                if d < 1.5 * b.outer then return true end
                local along = (x * sx + y * sy + z * sz) / (d * starAway)
                if d < starAway and along > cos(math.min(1.5, asin(b.outer / d) + 0.03)) then return true end
            end
        end
    end
    return false
end

---The camera for the scene's best planet: one with air (its edge glows before the sunrise), whose star is
---neither tiny nor too large for the mark, and with nothing in the way; nil for a scene with no planet
---and star.
---@param starEntity Entity|nil
---@param logo IntroLogo its window set
---@param rng RNG
---@return IntroCamera|nil
function IntroCamera.choose(starEntity, logo, rng)
    local star = starEntity and bodyOf(starEntity)
    if not star then return nil end
    local planets, others = bodies()
    for _, p in ipairs(planets) do others[#others + 1] = p end
    local best, bestScore = nil, -math.huge
    for _, planet in ipairs(planets) do
        local camera = IntroCamera(planet, star, logo)
        camera:pose(Config.render.intro.at.rest)
        local e = camera.eye
        local size = star.radius / sqrt((star.x - e.x) ^ 2 + (star.y - e.y) ^ 2 + (star.z - e.z) ^ 2)
        local gen = planet.entity:get(CelestialComponents.Gen.Planet)
        local look = gen and gen:getLook()
        local score = rng:getUniform()
        if look and (look.air or 0) > 0 then score = score + 1.5 end
        if planet.outer > planet.radius then score = score + 0.5 end
        if size > STAR_LARGE then score = score - 4 * (size / STAR_LARGE - 1) end
        if size < STAR_SMALL then score = score - 1.5 * (1 - size / STAR_SMALL) end
        if camera:blockedBy(others) then score = score - 5 end
        if score > bestScore then best, bestScore = camera, score end
    end
    return best
end

---The place of a point of the screen (normalized device coordinates) in the camera's view: across and up,
---a unit ahead.
---@private
---@param th number the tangent of half the vertical field of view
---@return number x, number y
function IntroCamera:onView(ndcX, ndcY, th)
    local aspect = self.w / self.h
    local panini = PaniniProjection.params(Config.render.camera.panini, 2 * math.deg(atan(th)), aspect)
    if panini then ndcX, ndcY = PaniniProjection.toFrame(ndcX, ndcY, panini) end
    return ndcX * th * aspect, ndcY * th
end

---How the planet has to stand for the mark as it is `t` seconds into the intro: hidden by the mark's large
---body, and as far from the star as that is from the mark's middle.
---@private
---@param t number
---@param th number the tangent of half the vertical field of view
---@return number rho its radius as seen from the camera, radians
---@return number theta the angle between it and the star
---@return number phi which way from the star, from the right and up
function IntroCamera:behindMark(t, th)
    local logo, w, h = self.logo, self.w, self.h
    local mark = logo.logo.mark
    local mx, my, scale = logo:markAt(t)
    local px, py = mx + (mark.large[1] - mark.x) * scale, my + (mark.large[2] - mark.y) * scale
    local bx, by = self:onView(2 * px / w - 1, 1 - 2 * py / h, th)
    local _, sy = self:onView(0, 1 - 2 * my / h, th)
    local off = sqrt(bx * bx + by * by + 1)
    local rho = atan(2 * BEHIND * mark.large[3] * scale / h * th / off)
    local sl = sqrt(1 + sy * sy)
    local c = (by * sy + 1) / (off * sl)
    local theta = math.acos(math.min(1, c))
    local ex, ey, ez = bx / off, by / off - c * sy / sl, 1 / off - c / sl
    local phi = atan2(ey / sl - ez * sy / sl, ex)
    if phi > -math.pi / 2 then phi = phi - 2 * math.pi end -- round by the left
    return rho, theta, phi
end

---How far the view is open for the mark as it is `t` seconds into the intro: as the mark shrinks, what is
---in the view shrinks with it, and the planet, `theta` from the star, stays behind the large body.
---@private
---@param t number
---@param theta number
---@return number the tangent of half the vertical field of view
function IntroCamera:openFor(t, theta)
    local _, _, scale = self.logo:markAt(t)
    local th = tan(math.rad(Config.render.intro.fov) / 2) * self.logo.markScale / scale
    -- (a wide view draws what is off its middle further out than in proportion: `onView`)
    local low, high = 0.5 * th, 2 * th
    for _ = 1, 30 do
        th = (low + high) / 2
        local _, off = self:behindMark(t, th)
        if off < theta then low = th else high = th end
    end
    return th
end

---Lays out the camera's way for the logo's window.
---@private
function IntroCamera:plan()
    local logo, cfg = self.logo, Config.render.intro
    if self.w == logo.w and self.h == logo.h then return end
    self.w, self.h = logo.w, logo.h
    local at = cfg.at
    local planet, from = self.planet, cfg.distance
    local ringed = planet.outer > planet.radius
    local least = ringed and from.ring * planet.outer / planet.radius or 0
    local d0 = math.max(from.start, least)
    local d1 = d0 * from.sunrise / from.start
    local rho, theta, phi = self:behindMark(at.rest, tan(math.rad(cfg.fov) / 2))
    self.away = SmoothTrack { 0, log(d0), at.sunrise, log(d1), at.rest, log(math.max(1 / sin(rho), d1 * 1.5)) }
    self.clear = SmoothTrack { 0, log(cfg.clear.start), at.sunrise, log(cfg.clear.sunrise),
        at.rest, log(tan(theta) / tan(rho)) }
    self.angle = SmoothTrack { 0, -math.pi / 2, at.sunrise - 0.4, -math.pi / 2, at.rest, phi }
    local open = {}
    for i = 0, MOVE_STEPS do
        local t = at.name + at.moveUp * i / MOVE_STEPS
        open[2 * i + 1], open[2 * i + 2] = t, log(self:openFor(t, theta))
    end
    self.open = SmoothTrack(open)
    self.starUp = SmoothTrack { 0, cfg.starLow, at.rest, 0 }
end

---Puts the camera where it is `t` seconds into the intro.
---@param t number
function IntroCamera:pose(t)
    self:plan()
    local planet, star = self.planet, self.star
    local _, my = self.logo:markAt(t)
    local th = exp(self.open:at(t))
    self.fov = 2 * math.deg(atan(th))
    local _, sy = self:onView(0, 1 - 2 * my / self.h + self.starUp:at(t), th)

    local d = planet.radius * exp(self.away:at(t))
    local theta = atan(exp(self.clear:at(t)) * tan(asin(planet.radius / d)))
    local phi = self.angle:at(t)
    local across, along = sin(theta), cos(theta)
    -- The way to the star (f) depends a little on where the camera is, and that on f.
    local fx, fy, fz = unit(star.x - planet.x, star.y - planet.y, star.z - planet.z)
    local rx, rz, ux, uy, uz, gx, gy, gz, ex, ey, ez
    for _ = 1, 4 do
        rx, _, rz = unit(-fz, 0, fx)
        ux, uy, uz = -rz * fy, rz * fx - rx * fz, rx * fy
        local a, b = cos(phi) * across, sin(phi) * across
        gx, gy, gz = fx * along + rx * a + ux * b, fy * along + uy * b, fz * along + rz * a + uz * b
        ex, ey, ez = planet.x - d * gx, planet.y - d * gy, planet.z - d * gz
        fx, fy, fz = unit(star.x - ex, star.y - ey, star.z - ez)
    end
    -- The view points under the star by as much as the star shows over the middle.
    local tilt = atan(sy)
    local ct, st = cos(tilt), sin(tilt)
    local eye, forward, right, up, to = self.eye, self.forward, self.right, self.up, self.toPlanet
    eye.x, eye.y, eye.z = ex, ey, ez
    forward.x, forward.y, forward.z = ct * fx - st * ux, ct * fy - st * uy, ct * fz - st * uz
    right.x, right.y, right.z = rx, 0, rz
    up.x, up.y, up.z = ct * ux + st * fx, ct * uy + st * fy, ct * uz + st * fz
    to.x, to.y, to.z = gx, gy, gz
    self.distance = d
end

return IntroCamera

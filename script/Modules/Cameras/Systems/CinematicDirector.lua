local Registry            = require("Core.ECS.Registry")
local CameraManager       = require("Modules.Cameras.Managers.CameraManager")
local FilmCamera          = require("Modules.Cameras.Managers.FilmCamera")
local CinematicShot       = require("Modules.Cameras.Managers.CinematicShot")
local PlanetEdgeShot      = require("Modules.Cameras.Managers.PlanetEdgeShot")
local RenderCoreSystem    = require("Modules.Rendering.Systems.RenderCoreSystem")
local ExposureManager     = require("Modules.Rendering.Managers.ExposureManager")
local PhysicsComponents   = require("Modules.Physics.Components")
local CelestialComponents = require("Modules.CelestialObjects.Components")
local CoreComponents      = require("Modules.Core.Components")
local ConstructComponents = require("Modules.Constructs.Components")
local FactionComponents   = require("Modules.Factions.Components")
local DockingComponents   = require("Modules.Docking.Components")
local PresenceComponents  = require("Modules.Presence.Components")
local ExplosionEffect     = require("Modules.Constructs.Components.ExplosionEffectComponent")
local ScaleConfig         = require("Config.Gen.UniverseScaleConfig")

local V = CinematicShot.vec
-- Seconds of film one frame moves at most
local MAX_DT = 0.1
-- Subjects remembered as filmed, for the repeat penalty
local MEMORY = 4

-- The shots each kind of subject is filmed with, picked at random
local SHOTS = {
    battle    = { "orbit", "chase", "tracking", "chase" },
    explosion = { "orbit", "tracking" },
    dock      = { "tracking", "orbit", "flyby" },
    jump      = { "chase", "flyby" },
    flight    = { "flyby", "chase", "orbit", "tracking" },
    station   = { "orbit", "tracking" },
    planet    = { "orbit", "tracking" },
}

--- The cinematic camera's director: it looks over the world every few seconds
--- for something worth filming (a fight, an explosion, a ship docking or
--- leaving on its travel drive, a ship in flight, stations and ringed planets
--- when nothing happens) and frames the best with a shot (CinematicShot), cut
--- or eased in from the last one. While it films, the scene gets the look of
--- `Config.render.cinematic.look` (letterbox, grain, depth of field on the
--- subject) through RenderCoreSystem's `photoFx`.
---
--- The game state calls `start` and `stop`, and `update` once a frame before
--- the scene renders; it also runs behind the main menu as an attract mode. There
--- it stays with one shot, a planet's lit edge (`PlanetEdgeShot`), and films all of
--- the scene once `setRoaming` lets it.
---@class CinematicDirector
---@overload fun(self: CinematicDirector): CinematicDirector class internal
---@overload fun(): CinematicDirector class external
local CinematicDirector = Class("CinematicDirector", function(self)
    ---@diagnostic disable-next-line: invisible
    self:registerVars()
end)

---@private
function CinematicDirector:registerVars()
    self.active = false
    self.film = FilmCamera("CinematicCamera")
    ---@type CinematicShot|nil
    self.shot = nil
    self.shotTime = 0
    self.scanTimer = 0
    ---@type table[] subjects found at the last scan
    self.candidates = {}
    ---@type table<integer, integer> entity id -> how many shots ago it was filmed (1 = the current one)
    self.recent = {}
    self.rng = require("Shared.Helpers.SimRandom").get("CinematicDirector")
    -- The pose at the last cut, eased away from over `blendTime`
    self.blendFrom = nil
    self.blendTime = 0
    -- The camera as last placed
    self.eye, self.look, self.up, self.fov = nil, nil, nil, 50
    self.attract = false
    -- What its first shot takes over from (`start`), while that lasts
    ---@type CinematicOpening|nil
    self.opening = nil
    -- The menu's own shot, and whether the menu's film goes round the scene instead
    ---@type PlanetEdgeShot|nil
    self.edge = nil
    self.roaming = false
end

---@return boolean
function CinematicDirector:isActive()
    return self.active
end

---@class CinematicOpening A camera the first shot goes on from
---@field eye { x: number, y: number, z: number }
---@field look { x: number, y: number, z: number } what it looks at
---@field fov number vertical, degrees
---@field entity Entity the planet it films, and the menu's shot with it
---@field blend number seconds the first shot takes to ease in

--- Starts filming, from where the active camera is.
---@param attract boolean|nil behind the main menu: the menu's lighter look, without letterbox bars
---@param opening CinematicOpening|nil a camera to go on from without a cut, however far off
function CinematicDirector:start(attract, opening)
    if self.active then return end
    self.attract = attract == true
    self.opening = opening
    local eye = CameraManager:getEye()
    local fwd = CameraManager:getForward()
    self.eye = { x = eye.x, y = eye.y, z = eye.z }
    self.look = V.add(self.eye, { x = fwd.x, y = fwd.y, z = fwd.z })
    self.up = { x = 0, y = 1, z = 0 }
    self.fov = CameraManager:getFov()
    if opening then self.eye, self.look, self.fov = opening.eye, opening.look, opening.fov end

    self.film:take()
    self.active = true
    if self.attract then RenderCoreSystem.spaceHazeShare = Config.render.cinematic.attractLook.haze end
    self.startedAt = Engine:getTime()
    self.shot, self.edge, self.roaming = nil, nil, false
    self.scanTimer = 0
    self:applyLook()
    Log.Info("CinematicDirector: on%s", self.attract and " (attract)" or "")
end

-- Seconds the keys' hint shows in full after filming starts, then fades over `HINT_FADE`.
local HINT_SECONDS, HINT_FADE = 4, 1.5

--- The keys that leave it and cut, in the lower letterbox bar for a few seconds after filming starts:
--- the camera takes over the screen, and nothing else says how to get back. Not behind the menu.
---@param w number
---@param h number
function CinematicDirector:drawHint(w, h)
    if not self.active or self.attract or not self.startedAt then return end
    local age = Engine:getTime() - self.startedAt
    local alpha = 1 - math.max(0, math.min(1, (age - HINT_SECONDS) / HINT_FADE))
    if alpha <= 0 then return end
    local MapStyle = require("Modules.Map.MapStyle")
    local ControlsHelp = require("Input.ControlsHelp")
    local PhotoActions = require("Input.ActionBindings.PhotoActions")
    local ratio = Config.render.cinematic.look.letterbox or 0
    local bar = ratio > 0 and math.max(0, (h - w / ratio) * 0.5) or 0
    local lineH = 22 * MapStyle.scale
    local y = bar >= lineH and h - bar * 0.5 - lineH * 0.5 or h - lineH * 2
    local text = string.format("CINEMATIC CAMERA     %s / Esc  back to flight     %s  next shot",
        ControlsHelp.keysOf(PhotoActions.Cinematic), ControlsHelp.keysOf(PhotoActions.NextShot))
    MapStyle.text(text, 13, 0, y, w, lineH, MapStyle.Color.Ink2, alpha, MapStyle.Font.Medium, 0.5)
end

--- Stops filming: back to the camera that was active.
function CinematicDirector:stop()
    if not self.active then return end
    self.active = false
    if self.attract then RenderCoreSystem.spaceHazeShare = nil end
    self.shot, self.opening, self.edge = nil, nil, nil
    self.film:release()
    Log.Info("CinematicDirector: off")
end

--- Forgets the camera (its entity goes with the scene).
function CinematicDirector:reset()
    if self.active then self:stop() end
    self.film:reset()
    self.recent = {}
end

---@private
function CinematicDirector:applyLook()
    local cfg = Config.render.cinematic
    local look = self.attract and cfg.attractLook or cfg.look
    local fx = RenderCoreSystem:getPhotoFx()
    fx.active = true
    fx.exposure = 1.0
    fx.grade = look.grade
    fx.vignette = look.vignette
    fx.grain = look.grain
    fx.letterbox = look.letterbox
    fx.dof = look.dof
    fx.aperture = look.aperture
    fx.maxBlur = look.maxBlur
end

--- Cuts to the next shot now.
function CinematicDirector:nextShot()
    if not self.active then return end
    self:scan()
    self:pickShot()
end

-------------------------------------------------------------------------------
-- What there is to film

--- An entity's place, motion, size and axes now, or nil when it is gone or virtual.
---@private
---@param entity Entity
---@return table|nil
function CinematicDirector:bodyState(entity)
    if not entity or not Registry:hasEntity(entity) then return nil end
    if entity:get(PresenceComponents.Dormant) then return nil end
    local rb = entity:get(PhysicsComponents.RigidBody)
    local body = rb and rb:getRigidBody()
    if body then
        local p, v, rot = body:getPos(), body:getVelocity(), body:getRot()
        local f, u = rot:getForward(), rot:getUp()
        return {
            center = { x = p.x, y = p.y, z = p.z },
            velocity = { x = v.x, y = v.y, z = v.z },
            radius = body:getBoundingRadius(),
            forward = { x = f.x, y = f.y, z = f.z },
            up = { x = u.x, y = u.y, z = u.z },
        }
    end
    local t = entity:get(PhysicsComponents.Transform)
    if not t then return nil end
    local p = t:getPos()
    return {
        center = { x = p.x, y = p.y, z = p.z },
        velocity = { x = 0, y = 0, z = 0 },
        radius = t:getScale(),
        forward = { x = 0, y = 0, z = 1 },
        up = { x = 0, y = 1, z = 0 },
    }
end

--- The subject's state for this frame: its body's, framed by a radius no
--- smaller than `minRadius`, with `focus` between it and the other party.
---@param subject table
---@return table|nil
function CinematicDirector:subjectState(subject)
    local s
    if subject.kind == "explosion" then
        local comp = Registry:hasEntity(subject.entity) and subject.entity:get(ExplosionEffect)
        if not comp or comp.age >= comp.duration then return nil end
        s = self:bodyState(subject.entity)
        if not s then return nil end
        s.radius = comp.size * 2
    elseif subject.kind == "planet" then
        s = self:bodyState(subject.entity)
        if not s then return nil end
        s.radius = subject.frameRadius or s.radius
    else
        s = self:bodyState(subject.entity)
    end
    if not s then return nil end
    local minR = Config.render.cinematic.minRadius * self:unitScale()
    s.radius = math.max(s.radius, minR)
    s.scenery = subject.kind == "planet" or subject.kind == "station"
    if subject.other then
        local o = self:bodyState(subject.other)
        if o then
            -- The subject fills the frame; the other party (the ship it fights, the
            -- station it docks at) only draws the look a little toward it, so it shows
            -- in the frame's depth behind the subject. A close one is framed with it.
            local toOther = V.sub(o.center, s.center)
            local gap = V.len(toOther)
            local close = gap < (s.radius + o.radius) * 3
            -- Never further off the subject than half its radius: the lens frames it tightly
            local pull = close and 0.5 or math.min(0.2, 0.5 * s.radius / math.max(gap, 1e-9))
            s.focus = V.add(s.center, V.scale(toOther, pull))
            if close then s.radius = math.max(s.radius, gap * 0.5 + o.radius) end
        end
    end
    return s
end

--- World units per metre (the config's distances are in metres).
---@private
---@return number
function CinematicDirector:unitScale()
    return ScaleConfig:toGameUnits(1, "starSystem")
end

---@private
---@param list table[]
---@param kind string
---@param entity Entity
---@param other Entity|nil
---@param extra number|nil interest added to the kind's
function CinematicDirector:addCandidate(list, kind, entity, other, extra)
    local interest = Config.render.cinematic.interest[kind] + (extra or 0)
    list[#list + 1] = { kind = kind, entity = entity, other = other, interest = interest }
end

--- Looks over the world for things to film. Cheap enough to run every few
--- seconds: it walks a handful of component views, most of them small.
function CinematicDirector:scan()
    local list = {}

    -- Fights: ships flying combat manoeuvres, with whom they fight
    for ship in Registry:view(FactionComponents.CombatTactics) do
        local agent = ship:get(FactionComponents.CombatAgent)
        local targetId = agent and agent:getTarget()
        local target = targetId and Registry:getEntityById(targetId) or nil
        local firing = 0
        local control = ship:get(ConstructComponents.WeaponControl)
        if control and control:isTriggerHeld() then firing = 2 end
        self:addCandidate(list, "battle", ship, target, firing)
    end

    -- Explosions, while young
    for entity, comp in Registry:view(ExplosionEffect) do
        if comp.age < comp.duration * 0.4 then self:addCandidate(list, "explosion", entity) end
    end

    -- Docking and undocking, on the glide in or out
    for ship, docking in Registry:view(DockingComponents.Docking) do
        local phase = docking:getPhase()
        if phase == Enums.DockingPhase.Entering or phase == Enums.DockingPhase.Leaving
            or phase == Enums.DockingPhase.Approaching then
            local station = Registry:getEntityById(docking:getStation())
            local extra = phase == Enums.DockingPhase.Approaching and -2 or 0
            self:addCandidate(list, "dock", ship, station, extra)
        end
    end

    -- Ships about to leave on their travel drive, or just gone to it
    for ship, drive in Registry:view(ConstructComponents.TravelDrive) do
        local state = drive:getState()
        if (state == "charging" or state == "active") and ship:get(ConstructComponents.ControlInput) then
            self:addCandidate(list, "jump", ship, nil, state == "charging" and 1 or 0)
        end
    end

    -- Ships in flight (a few, at random)
    local flying = {}
    for ship in Registry:view(ConstructComponents.ShipData) do
        if ship:get(ConstructComponents.ControlInput) and not ship:get(PresenceComponents.Dormant) then
            flying[#flying + 1] = ship
        end
    end
    for _ = 1, math.min(4, #flying) do
        self:addCandidate(list, "flight", flying[self.rng:getInt(1, #flying)])
    end

    -- Scenery: stations, and planets (ringed ones framed with their rings)
    for station in Registry:view(ConstructComponents.SpaceStation) do
        self:addCandidate(list, "station", station)
    end
    local ringed = {}
    for ring in Registry:view(CelestialComponents.AsteroidRing) do
        local parent = ring:get(CoreComponents.Parent)
        local planet = parent and parent:getParent()
        local t = ring:get(PhysicsComponents.Transform)
        if planet then ringed[planet.id] = t and t:getScale() or true end
    end
    for planet in Registry:view(CelestialComponents.Planet) do
        local ring = ringed[planet.id]
        self:addCandidate(list, "planet", planet, nil, ring and 1.5 or 0)
        local c = list[#list]
        local t = planet:get(PhysicsComponents.Transform)
        local r = t and t:getScale() or 1
        c.frameRadius = type(ring) == "number" and math.max(ring, r * 2) or r * (ring and 2.6 or 1.2)
    end

    self.candidates = list
end

--- The best subject to film next: the most interesting, lowered when it was
--- filmed lately, with some chance so the film varies.
---@private
---@return table|nil subject
---@return table|nil state
function CinematicDirector:bestSubject()
    local best, bestScore, bestState = nil, -math.huge, nil
    local penalty = Config.render.cinematic.repeatPenalty
    for _, c in ipairs(self.candidates) do
        local state = self:subjectState(c)
        if state then
            local score = c.interest * (0.7 + 0.6 * self.rng:getUniform())
            local seen = self.recent[c.entity.id]
            if seen then score = score * penalty ^ (MEMORY + 1 - seen) end
            if score > bestScore then best, bestScore, bestState = c, score, state end
        end
    end
    return best, bestState
end

-------------------------------------------------------------------------------
-- Shots

--- Frames the best subject with a new shot, cut or eased in from the camera as it is.
---@private
function CinematicDirector:pickShot()
    local subject, state = self:bestSubject()
    if not subject then
        self.shot = nil
        return
    end
    local cfg = Config.render.cinematic
    local kinds = SHOTS[subject.kind]
    local kind = kinds[self.rng:getInt(1, #kinds)]
    -- A still subject gives a flyby nothing to pass: circle it instead
    if kind == "flyby" and V.len(state.velocity) * cfg.shotMin < state.radius * 4 then kind = "orbit" end
    local duration = self.rng:getUniformRange(cfg.shotMin, cfg.shotMax)

    local shot = CinematicShot(kind, state, duration, self.rng)
    -- Ease from the current camera when the new shot films the same subject
    -- from near the same place; a new subject is a cut (a pan between two
    -- would cross empty space)
    local eye = shot:pose(0, 0)
    local same = self.shotSubject and self.shotSubject.entity == subject.entity
    if same and self.eye and V.len(V.sub(eye, self.eye)) < cfg.cutDistance * self:unitScale() then
        self.blendFrom = { eye = self.eye, look = self.look, up = self.up, fov = self.fov }
        self.blendTime = cfg.blendTime
    else
        self.blendFrom = nil
    end

    self.shot = shot
    self.shotSubject = subject
    self.shotTime = 0
    self:remember(subject.entity)
end

---@private
---@param entity Entity
function CinematicDirector:remember(entity)
    for id, ago in pairs(self.recent) do
        self.recent[id] = ago < MEMORY and ago + 1 or nil
    end
    self.recent[entity.id] = 1
end

--- Advances the film: scans, changes shots, and places the camera. Call once a
--- frame before the scene renders.
---@param realDt number wall-clock seconds since the last frame (it films a paused sim too)
function CinematicDirector:update(realDt)
    if not self.active then return end
    -- A long frame (a hitch) moves the shot no further than this
    local dt = math.min(realDt, MAX_DT)
    if self.attract and not self.roaming and self:filmEdge(dt) then return end
    local cfg = Config.render.cinematic

    self.scanTimer = self.scanTimer - dt
    if self.scanTimer <= 0 or #self.candidates == 0 then
        self.scanTimer = cfg.scanInterval
        self:scan()
        -- Something better than the current shot cuts it short (past its least length)
        if self.shot and self.shotTime >= cfg.shotMin then
            local best = self:bestSubject()
            if best and best.interest > self.shotSubject.interest * 1.5 then self.shot = nil end
        end
    end

    local state = self.shot and self:subjectState(self.shotSubject)
    if not state or self.shotTime >= self.shot.duration then
        self:pickShot()
        if not self.shot then return end
        state = self.shot.subject
    else
        -- The shot follows the subject as it moves this frame
        self.shot.subject = state
    end
    self.shotTime = self.shotTime + dt

    local eye, look, fov, up = self.shot:pose(self.shotTime, dt)
    if self.blendFrom and self.shotTime < self.blendTime then
        local k = CinematicShot.ease(self.shotTime / self.blendTime)
        local from = self.blendFrom
        local function mix(a, b) return V.add(a, V.scale(V.sub(b, a), k)) end
        eye, look, up = mix(from.eye, eye), mix(from.look, look), V.norm(mix(from.up, up))
        fov = from.fov + (fov - from.fov) * k
    end
    self.eye, self.look, self.up, self.fov = eye, look, up, fov
    self:place(eye, look, up, fov, state, true)
end

--- The menu's own shot, for as long as the menu is there.
---@private
---@param dt number
---@return boolean filmed false for a scene without a planet and a star
function CinematicDirector:filmEdge(dt)
    if self.edge and not self.edge:isValid() then self.edge = nil end
    if not self.edge then
        local star = PlanetEdgeShot.findStar()
        local planet = self.opening and self.opening.entity or PlanetEdgeShot.choose()
        if not (star and planet) then return false end
        self.edge, self.shotTime = PlanetEdgeShot(planet, star, self.opening), 0
        self.opening = nil
    end
    self.shotTime = self.shotTime + dt
    local eye, look, fov, up, state = self.edge:pose(self.shotTime)
    self.eye, self.look, self.up, self.fov = eye, look, up, fov
    self:place(eye, look, up, fov, state, false)
    -- Half of the picture is sky, the other half a planet's night side that should stay dark
    ExposureManager:exposeAsSpace()
    return true
end

--- Behind the main menu: whether the film goes round the scene, shot after shot, or stays with the
--- planet's edge.
---@param roaming boolean
function CinematicDirector:setRoaming(roaming)
    if self.roaming == roaming then return end
    self.roaming, self.shot, self.edge, self.scanTimer = roaming, nil, nil, 0
end

--- The camera at `eye` looking at `look`, and the focus on the subject. The
--- look's `frameOffset` ({ x, y }, shares of the half-frame, + right and up)
--- puts the subject off the centre when `framed`: the camera turns the other way.
---@private
function CinematicDirector:place(eye, look, up, fov, state, framed)
    local transform = self.film.entity:get(PhysicsComponents.Transform)
    transform:setPos(Position(eye.x, eye.y, eye.z))
    local cfg = Config.render.cinematic
    local offset = (self.attract and cfg.attractLook or cfg.look).frameOffset
    if offset and framed then
        local toLook = V.sub(look, eye)
        local d = V.len(toLook)
        local fwd = V.norm(toLook)
        local right = V.norm(V.cross(fwd, up), { x = 1, y = 0, z = 0 })
        local camUp = V.cross(right, fwd)
        local halfH = d * math.tan(math.rad(fov) * 0.5)
        local halfW = halfH * Window:width() / math.max(Window:height(), 1)
        look = V.add(look, V.add(V.scale(right, -offset[1] * halfW),
            V.scale(camUp, -offset[2] * halfH)))
    end
    local dir = V.norm(V.sub(look, eye))
    transform:setRot(Quat.FromLook(Vec3f(dir.x, dir.y, dir.z), Vec3f(up.x, up.y, up.z)))
    CameraManager:setFovOverride(fov)
    local fx = RenderCoreSystem:getPhotoFx()
    fx.focus = math.max(V.len(V.sub(state.center, eye)) - state.radius * 0.3, 1e-6)
end

return CinematicDirector()

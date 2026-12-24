-- Effect gallery: every weapon, engine and death effect held still against the game's sky, each at near,
-- medium and far range, without a game or a fight round it: for judging a look, and for pictures of the
-- same thing before and after a change.
--
--   LTHEORY_GALLERY_SHOTS  a folder: a picture of each view (<name>.png), then it quits
--   LTHEORY_GALLERY_ONLY   the views shown, a list of name beginnings (default all): shots,impacts
--   LTHEORY_GALLERY_FRAMES frames each view is held before its picture (default 14)
--   LTHEORY_GALLERY_SEED   the sky's seed (default 5)
-- Without a folder the views follow each other every three seconds.
--
-- Views (`near`, `mid`, `far` after each name):
--   shots     every projectile style (`Enums.Weapon.ProjectileStyle`, top to bottom), crossing the view
--   chase     the same, flying away from the eye, as a pilot sees their own shots
--   muzzle    a muzzle flash of each kind at its start and half burnt
--   beams     the lasers, the particle beam and the arc
--   impacts   each kind of hit (rows) at five moments of its life (columns)
--   plumes    every drive's plume (rows) idling, at half and at full thrust; `plumes-behind` looks into them
--   blast     a death fireball at five ages
--   shells    a death blast's gas shell at five ages
--   fires     fires and vents out of a hull
--   shields   a bubble at five moments of a hit
local Application           = require('States.Application')
local Registry              = require('Core.ECS.Registry')
local Entity                = require('Core.ECS.Entity')
local Physics               = require('Modules.Physics.Components')
local Rendering             = require('Modules.Rendering.Components')
local Constructs            = require('Modules.Constructs.Components')
local RenderCoreSystem      = require('Modules.Rendering.Systems.RenderCoreSystem')
local CameraManager         = require('Modules.Cameras.Managers.CameraManager')
local CameraEntity          = require('Modules.Cameras.Entities').Camera
local CameraDataComponent   = require('Modules.Cameras.Components.CameraDataComponent')
local OrbitCameraController = require('Modules.Cameras.Managers.CameraControllers.OrbitCameraController')
local Skybox                = require('Shared.Generation.Skybox')
local SimClock              = require('Shared.Helpers.SimClock')
local ScaleConfig           = require('Config.Gen.UniverseScaleConfig')

require('Shared.Definitions.MaterialDefs')
require('Shared.Definitions.WeaponDefs')

---@class EffectGalleryTestbed: Application
local EffectGallery = Subclass("EffectGalleryTestbed", Application)

local SHOTS = os.getenv('LTHEORY_GALLERY_SHOTS')
local FRAMES = tonumber(os.getenv('LTHEORY_GALLERY_FRAMES')) or 14
local SEED = tonumber(os.getenv('LTHEORY_GALLERY_SEED')) or 5
local HOLD_S = 3
local ONLY = {}
for name in (os.getenv('LTHEORY_GALLERY_ONLY') or ""):gmatch("[^,]+") do ONLY[#ONLY + 1] = name end

local function metres(m) return ScaleConfig:toGameUnits(m, "starSystem") end

local function sorted(ids)
    local list = {}
    for _, id in pairs(ids) do list[#list + 1] = id end
    table.sort(list)
    return list
end

---Shots in flight, given to the projectiles' renderer in place of the shot field's.
local shotsInFlight = {}

---A row of shots, one of each projectile kind, `step` apart, flying along `dir`.
local function shots(step, dir)
    local ProjectileRegistry = require('Shared.Registries.ProjectileRegistry')
    local ids = sorted(Enums.Weapon.Projectile)
    for i, id in ipairs(ids) do
        local def = ProjectileRegistry:get(id)
        if def and def.visual then
            local v = def.speed
            local at = (#ids + 1) / 2 - i
            shotsInFlight[#shotsInFlight + 1] = {
                pos = dir.x > 0.5 and Position(0, at * step, 0) or Position(at * step, 0, 0),
                light = {},
                component = { visual = def.visual, velocity = Vec3f(dir.x * v, dir.y * v, dir.z * v), seed = i * 3.7, fade = 1 },
            }
        end
    end
end

local views = {}
---@param name string
---@param ranges table<string, number> name -> metres from the eye
---@param build fun(distance: number): Entity[]|nil
---@param camera { yaw: number, pitch: number }|nil
local function view(name, ranges, build, camera)
    for _, range in ipairs({ "near", "mid", "far" }) do
        if ranges[range] then
            views[#views + 1] = { name = name .. "-" .. range, distance = metres(ranges[range]), build = build, camera = camera }
        end
    end
end

view("shots", { near = 700, mid = 2500, far = 9000 }, function(d) shots(d * 0.11, Vec3f(1, 0, 0)) end)
view("chase", { near = 400, mid = 2500 }, function(d) shots(d * 0.16, Vec3f(0.08, 0.05, -0.99)) end)

view("muzzle", { near = 300, mid = 2500 }, function(d)
    local ProjectileRenderSystem = require('Modules.Constructs.Systems.ProjectileRenderSystem')
    local ProjectileRegistry = require('Shared.Registries.ProjectileRegistry')
    local ids = sorted(Enums.Weapon.Projectile)
    for i, id in ipairs(ids) do
        local def = ProjectileRegistry:get(id)
        if def and def.visual then
            for k = 0, 1 do
                local count = #ProjectileRenderSystem.flashes
                ProjectileRenderSystem:addMuzzleFlash(nil, Position((k - 0.8) * d * 0.6, ((#ids + 1) / 2 - i) * d * 0.11, 0),
                    Vec3f(1, 0, 0), def.visual)
                local flash = ProjectileRenderSystem.flashes[count + 1]
                if flash then flash.heldAge = k * 0.5 * flash.duration + 0.001 end
            end
        end
    end
end)

view("beams", { near = 500, mid = 3000, far = 12000 }, function(d)
    local BeamEntity = require('Modules.Constructs.Entities.BeamEntity')
    local BeamRegistry = require('Shared.Registries.BeamRegistry')
    local LaserProfileRegistry = require('Shared.Registries.LaserProfileRegistry')
    local list, made = {}, {}
    local laser = BeamRegistry:get(Enums.Weapon.Beam.Laser)
    for _, id in ipairs(sorted(Enums.Weapon.LaserProfile)) do
        local profile = LaserProfileRegistry:get(id)
        list[#list + 1] = { effect = laser, visual = profile and (profile.presentation or profile.visual) }
    end
    for _, id in ipairs(sorted(Enums.Weapon.Beam)) do
        local effect = BeamRegistry:get(id)
        if effect and id ~= Enums.Weapon.Beam.Laser then list[#list + 1] = { effect = effect } end
    end
    for i, entry in ipairs(list) do
        local y = ((#list + 1) / 2 - i) * d * 0.13
        local source = Entity.Create("GalleryMuzzle", Physics.Transform())
        source:get(Physics.Transform):setPos(Position(-d * 0.8, y, 0))
        made[#made + 1] = source
        made[#made + 1] = BeamEntity(i, nil, { source = source, effect = entry.effect, visual = entry.visual, duration = 1e9,
            targetPoint = Position(d * 0.8, y * 0.8, -d * 0.3) })
    end
    return made
end)

view("impacts", { near = 260, mid = 1500, far = 8000 }, function(d)
    local ImpactEffectEntity = require('Modules.Constructs.Entities.ImpactEffectEntity')
    local made = {}
    local kinds = {
        { "energy", Color(2.2, 0.5, 0.12, 1.0), 55 }, { "kinetic", Color(2.4, 1.6, 0.5, 1.0), 40 },
        { "shield", Color(0.55, 1.4, 2.2, 1.0), 90 }, { "ion", Color(1.2, 1.0, 3.0, 1.0), 60 },
        { "blast", Color(2.6, 1.4, 0.5, 1.0), 120 },
    }
    for row, kind in ipairs(kinds) do
        for column = 1, 5 do
            local entity = ImpactEffectEntity(row * 10 + column, { position = Position((column - 3) * d * 0.27, (3 - row) * d * 0.2, 0),
                kind = kind[1], color = kind[2], radius = metres(kind[3]), intensity = 6, duration = 1000 })
            -- Its life is so long that it stands still at its moment.
            entity:get(Rendering.LightEffect).remaining = 1000 * (1 - ({ 0.02, 0.12, 0.3, 0.55, 0.8 })[column])
            made[#made + 1] = entity
        end
    end
    return made
end)

---A ball of a body with no mesh, `radius` across.
local function ball(x, y, z, radius)
    local body = RigidBody.CreateSphere()
    body:setScale(radius)
    body:setPos(Position(x, y, z))
    return Entity.Create("GalleryHull", Physics.Transform(), Physics.RigidBody(body)), body
end

local function plumes(d, tilt)
    local made = {}
    local types = sorted(Enums.PlumeType)
    local colors = {
        [Enums.PlumeType.Chemical] = { 0.45, 0.7, 1.0 }, [Enums.PlumeType.Ion] = { 0.3, 0.6, 1.4 },
        [Enums.PlumeType.Fusion] = { 1.3, 0.9, 0.4 }, [Enums.PlumeType.Bio] = { 0.4, 1.2, 0.7 },
        [Enums.PlumeType.Afterburner] = { 0.6, 0.7, 1.1 }, [Enums.PlumeType.Pulse] = { 0.9, 0.4, 1.4 },
    }
    for row, type in ipairs(types) do
        for column, thrust in ipairs({ 0, 0.5, 1 }) do
            local entity, body = ball((column - 2.45) * d * 0.5, ((#types + 1) / 2 - row) * d * 0.17, 0, 1)
            -- The tail along +x, turned a little toward the eye by `tilt`.
            body:setRot(Quat.FromLook(Vec3f(-math.cos(tilt), 0, -math.sin(tilt)):normalize(), Vec3f(0, 1, 0)))
            local ship = Constructs.ShipData()
            ship:setGenerationMetadata({ exhausts = { { x = 0, y = 0, z = 0, radius = metres(5) } },
                plume = { type = type, color = colors[type] } })
            local input = Constructs.ControlInput()
            input._thrustForward = thrust
            entity:add(ship)
            entity:add(input)
            made[#made + 1] = entity
        end
    end
    return made
end
view("plumes", { near = 380, mid = 1500, far = 5000 }, function(d) return plumes(d, 0) end)
view("plumes-behind", { near = 380, mid = 1500 }, function(d) return plumes(d, 1.45) end)

view("blast", { near = 5500, mid = 16000, far = 60000 }, function(d)
    local ExplosionEffectEntity = require('Modules.Constructs.Entities.ExplosionEffectEntity')
    local ExplosionEffectComponent = require('Modules.Constructs.Components.ExplosionEffectComponent')
    local preset = Config.weapons.deathExplosion.medium
    local made = {}
    for column, share in ipairs({ 0.04, 0.12, 0.3, 0.55, 0.8 }) do
        local entity = ExplosionEffectEntity(column * 7919, { position = Position((column - 3) * metres(2200) * d / metres(5500), 0, 0),
            size = preset.size, duration = preset.duration, lightIntensity = preset.lightIntensity, lightRadius = preset.lightRadius })
        local effect = entity:get(ExplosionEffectComponent)
        effect.frozen, effect.age = true, preset.duration * share
        made[#made + 1] = entity
    end
    return made
end)

---The function that draws a gas shell, out of `DestructionSystem`'s `blast`.
view("shells", { near = 2600, mid = 9000 }, function(d)
    local Salvage = require('Modules.Salvage.Components')
    local draw = require('Modules.Salvage.Systems.DestructionSystem').renderShell
    local made = {}
    for column, share in ipairs({ 0.05, 0.15, 0.35, 0.55, 0.75 }) do
        local shell = Entity.Create("GalleryShell", Physics.Transform(),
            Salvage.GasShell({ radius = metres(220), life = 1, brightness = 0.8, seed = column * 3.3 }), Rendering.Render(draw))
        shell:get(Salvage.GasShell).age = share
        shell:get(Physics.Transform):setPos(Position((column - 3) * d * 0.28, 0, 0))
        made[#made + 1] = shell
    end
    return made
end)

view("fires", { near = 420, mid = 2000 }, function(d)
    local FireSystem = require('Modules.Salvage.Systems.FireSystem')
    local made = {}
    for column = 1, 6 do
        local hull = ball((column - 3.5) * d * 0.25, 0, 0, metres(40))
        made[#made + 1] = hull
        local up = { offset = Vec3f(0, 0, 0), normal = Vec3f(0, 1, 0) }
        for _, fire in ipairs(FireSystem:ignite(hull, SimClock:now() + 1000, { sites = { up }, length = metres(90),
            style = column > 4 and FireSystem.Style.Vent or FireSystem.Style.Fire })) do
            made[#made + 1] = fire
        end
    end
    return made
end)

view("shields", { near = 700, mid = 2500, far = 9000 }, function(d)
    local ShieldSystem = require('Modules.Constructs.Systems.ShieldSystem')
    local made, held = {}, {}
    -- A hit's moments, and below them the moments of the hit that breaks the shield.
    for row = 1, 2 do
        for column, age in ipairs({ 0.03, 0.12, 0.3, 0.55, 0.8 }) do
            local hull = ball((column - 3) * d * 0.33, (1.5 - row) * d * 0.36, 0, metres(60))
            made[#made + 1] = hull
            held[#held + 1] = { id = hull.id, age = age, broken = row == 2 }
        end
    end
    made.each = function()
        for _, h in ipairs(held) do
            local n = 1 / math.sqrt(0.3 * 0.3 + 0.2 * 0.2 + 1)
            local hit = { dir = Vec3f(0.3 * n, 0.2 * n, n), at = Engine:getTime() - h.age * 1.2 }
            ShieldSystem.hits[h.id] = { hit, broken = h.broken and hit or nil }
        end
    end
    made.done = function() ShieldSystem.hits = {} end
    return made
end)

function EffectGallery:onInit()
    self.captureMode = SHOTS ~= nil
    self.skybox = Skybox.Create(SEED)
    require('Modules.Constructs.Systems.ProjectileRenderSystem')
    require('Modules.Constructs.Systems.EngineExhaustSystem')
    require('Modules.Constructs.Systems.ProjectileSystem').allShots = function() return shotsInFlight end

    local cam = CameraEntity()
    CameraManager:registerCamera("GalleryCam", cam)
    self.anchor = Entity.Create("GalleryAnchor", Physics.Transform())
    self.orbit = OrbitCameraController(cam, { distance = 0.05, minDistance = 1e-4, maxDistance = 100, initialPitch = 0 })
    self.orbit:setTarget(self.anchor)
    cam:get(CameraDataComponent):setController(self.orbit)
    CameraManager:setActiveCamera("GalleryCam")

    self.views = {}
    for _, v in ipairs(views) do
        local wanted = #ONLY == 0
        for _, name in ipairs(ONLY) do wanted = wanted or v.name:sub(1, #name) == name end
        if wanted then self.views[#self.views + 1] = v end
    end
    assert(#self.views > 0, "EffectGallery: no view of LTHEORY_GALLERY_ONLY")
    self:show(1)
end

---Takes the last view down and sets view `index` up.
function EffectGallery:show(index)
    local ProjectileRenderSystem = require('Modules.Constructs.Systems.ProjectileRenderSystem')
    if self.made and self.made.done then self.made.done() end
    for _, entity in ipairs(self.made or {}) do
        if entity:isValid() then Registry:destroyEntity(entity, Registry.DESTROY_MODE.DESTROY_CHILDREN) end
    end
    shotsInFlight = {}
    ProjectileRenderSystem.flashes = {}
    self.index = index
    local v = self.views[index]
    if not v then
        Log.Info("EffectGallery: %d views shown", #self.views)
        self:quit(Core.ExitCode.Success)
        self.finished = true
        return
    end
    self.made = v.build(v.distance) or {}
    self.orbit:setAngles(v.camera and v.camera.yaw or 0, v.camera and v.camera.pitch or 0)
    self.orbit:setDistances({ distance = v.distance, minDistance = 1e-4, maxDistance = 100 })
    self.orbit:updateCameraPosition(0)
    self.shownFrames, self.shownAt = 0, Engine:getTime()
end

function EffectGallery:onPreRender(data)
    Application.onPreRender(self, data)
    if self.finished then return end
    if self.made.each then self.made.each() end
    -- A held flash stays at its age.
    local now = Engine:getTime()
    for _, flash in ipairs(require('Modules.Constructs.Systems.ProjectileRenderSystem').flashes) do
        if flash.heldAge then flash.born = now - flash.heldAge end
    end
end

function EffectGallery:onRender(data)
    RenderCoreSystem:render(data)
end

function EffectGallery:captureTick() end

function EffectGallery:onPostRender(data)
    Application.onPostRender(self, data)
    if self.finished then return end
    -- The effects shaped by the noise volume show once it is baked.
    if not RenderCoreSystem:fogNoise() then return end
    self.shownFrames = self.shownFrames + 1
    if SHOTS then
        if self.shownFrames == FRAMES then
            self:captureSave(format("%s/%s.png", SHOTS, self.views[self.index].name))
            self:show(self.index + 1)
        end
    elseif Engine:getTime() - self.shownAt > HOLD_S then
        self:show(self.index % #self.views + 1)
    end
end

return EffectGallery

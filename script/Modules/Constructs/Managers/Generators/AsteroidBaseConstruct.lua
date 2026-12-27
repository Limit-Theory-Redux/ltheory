-- An asteroid base (`AsteroidBaseGenerator`'s result) as a station in the world (doc/script/asteroid-bases.md):
-- its rock and kit drawn on one body, its moving parts (radars, berth clamps) as parts of it, a body that
-- collides as the triangles of its rock's 64^3 level and its kit (a decomposition would close its cave),
-- and its berths as docking ports with traffic control (doc/script/docking.md): each port's path in
-- through its gate, the size of ship it takes, its exit; holding slots on a ring outside the base, past
-- the planner's safe sphere round it, and the cave's guide lights. Its kit is its first mesh, the one a
-- hull is read from; the rock follows, its level of detail swapped by `AsteroidBaseSystem` (its
-- `AsteroidBase` component).

local Registry = require("Core.ECS.Registry")
local Entity = require("Core.ECS.Entity")
local SpaceStationEntity = require("Modules.Constructs.Entities.SpaceStationEntity")
local StationPartEntity = require("Modules.Constructs.Entities.StationPartEntity")
local Physics = require("Modules.Physics.Components")
local Rendering = require("Modules.Rendering.Components")
local Constructs = require("Modules.Constructs.Components")
local Docking = require("Modules.Docking.Components")
local AsteroidBaseGenerator = require("Modules.Constructs.Managers.Generators.AsteroidBaseGenerator")
local StationFit = require("Modules.Fitting.StationFit")
local HullMaterials = require("Shared.Helpers.HullMaterials")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local FrameScheduler = require("Shared.Tools.FrameScheduler")
-- Required for its event subscription: it swaps the rocks' levels of detail.
local _ = require("Modules.Constructs.Systems.AsteroidBaseSystem")

---@class AsteroidBaseConstruct
local AsteroidBaseConstruct = {}

-- How far out the holding level stands: past the planner's safe sphere round a station (its share of
-- the station's radius), by this share more.
local HOLD_MARGIN = 1.15
-- How far apart holding slots are, and the lines in from a slot ring's middle: the largest ship the base
-- takes this many times over (its diameter and a margin).
local SLOT_SPACING = 2.5
-- The chamber's light: its colour, its reach (in the chamber's largest radius) and strength (a share of
-- its reach: a point light's falls off with distance in game units).
local CHAMBER_LIGHT = { color = { 1.0, 0.86, 0.68 }, reach = 2.2, strength = 0.12 }
-- The radius on screen, in pixels, its kit is drawn as its shape alone below (`RenderComponent:setLods`).
local KIT_LOD_PX = { 200 }
-- How far round a base no field rock stands: past its holding slots and its ports' exits, by this share.
local CLEARANCE_MARGIN = 1.15
-- The holding rings counted in a base's clearance past the first (`DockingSystem.slotRadii` adds rings
-- outward as more ships wait).
local CLEARANCE_RINGS = 2

local function sub(a, b) return { a[1] - b[1], a[2] - b[2], a[3] - b[3] } end
local function dot(a, b) return a[1] * b[1] + a[2] * b[2] + a[3] * b[3] end
local function madd(a, b, k) return { a[1] + b[1] * k, a[2] + b[2] * k, a[3] + b[3] * k } end
local function len(a) return math.sqrt(dot(a, a)) end
local function norm(a)
    local l = len(a)
    return l > 1e-12 and { a[1] / l, a[2] / l, a[3] / l } or { 0, 0, 1 }
end
local function cross(a, b)
    return { a[2] * b[3] - a[3] * b[2], a[3] * b[1] - a[1] * b[3], a[1] * b[2] - a[2] * b[1] }
end

-- A body of the mesh's triangles: one engine call (the mesh copied, its tree of triangles built), as
-- long as the mesh asks. In a task, the frame may end after it.
local function trimeshOf(mesh)
    local rb = RigidBody.CreateTrimeshFromMesh(mesh)
    FrameScheduler:checkpoint()
    return rb
end

---Builds the base `base` (`AsteroidBaseGenerator:generate`) as a station entity at `config.position`
---turned by `config.rotation`, its body in `config.world` when given; its rock collides at level
---`config.collisionLod` (`AsteroidBaseGenerator.RAY_LOD`, the one its kit was placed on, by default). The
---entity, and what it was built at: { scale (game units per rock unit), radius (its body's bounding
---radius), radii (station radii per rock unit), mesh (its rock's collision level and its kit as one mesh,
---in rock units) }. In a task (`FrameScheduler`), the frames are drawn between the meshes and the body.
---@param base AsteroidBase
---@param config { position: Position, rotation: Quat|nil, world: Physics|nil, collisionLod: integer|nil }
---@return Entity station, table info
function AsteroidBaseConstruct.create(base, config)
    AsteroidBaseGenerator.beginScope()
    local meshes = AsteroidBaseGenerator:meshes(base, 1)
    FrameScheduler:checkpoint()
    -- Its triangles collide (copies: `addMesh` copies vertices). Made before the entity, so no frame
    -- drawn between them sees a station without its body.
    local lods = AsteroidBaseGenerator:hostLods(base)
    local whole = Mesh.Create()
    whole:addMesh(lods[config.collisionLod or AsteroidBaseGenerator.RAY_LOD] or base.host.rayMesh)
    local kit = base.kit and (base.kit.shape or base.kit.mesh)
    if kit then whole:addMesh(kit) end
    FrameScheduler:checkpoint()
    local rb = trimeshOf(whole)

    local list = {}
    if meshes.kit then list[1] = meshes.kit end
    list[#list + 1] = meshes.host
    local station = SpaceStationEntity(base.seed, list, nil)
    local scale = ScaleConfig:toGameUnits(base.hostRadiusM, "starSystem") / Config.gen.asteroids.radius
    local rotation = config.rotation or Quat.Identity()
    if meshes.shape then station:get(Rendering.Render):setLods({ meshes.shape }, KIT_LOD_PX) end
    -- Its kit as worn as its look has it, and its moving parts with it.
    if meshes.wear then HullMaterials.setWear(station, meshes.wear[1], meshes.wear[2]) end
    rb:setKinematic(true)
    rb:setPos(config.position)
    rb:setRot(rotation)
    rb:setScale(scale)
    station:get(Physics.RigidBody):setRigidBody(rb)
    if config.world then config.world:addRigidBody(rb) end

    -- Its moving parts; a clamp stands open while no ship is held.
    local clamps = {}
    for i, p in ipairs(meshes.parts) do
        local info = p.part.info or {}
        local open = info.kind == "clamp" and info.open or nil
        local child = StationPartEntity(station, { { mesh = p.mesh, material = p.material } }, {
            pivot = Vec3f(p.part.pivot.x, p.part.pivot.y, p.part.pivot.z),
            axis = Vec3f(p.part.axis.x, p.part.axis.y, p.part.axis.z),
            radius = p.mesh:getRadius(), gravity = info.gravity or 0.5, sign = info.sign or 1,
            phase = open or (base.seed * 0.618034 + i * 2.399963) % (2 * math.pi), rate = info.rate,
            swing = info.swing, slide = info.slide,
        })
        Registry:attachEntity(station, child)
        if meshes.wear then HullMaterials.setWear(child, meshes.wear[1], meshes.wear[2]) end
        if open then clamps[i] = { part = child:get(Constructs.StationPart), open = open } end
    end

    local info = { scale = scale, radius = rb:getBoundingRadius(), mesh = whole }
    info.radii = scale / info.radius
    AsteroidBaseConstruct.applyPorts(station, base, info, clamps)
    local light = AsteroidBaseConstruct.addChamberLight(station, base, config.position, rotation, scale)

    -- The star's shadow: the rock and its kit while the base is large in the shadow map, the rock alone
    -- (its levels) where its kit would be a few texels.
    local shadows = {}
    for i, mesh in ipairs(lods) do shadows[i] = i <= AsteroidBaseGenerator.RAY_LOD and whole or mesh end
    station:get(Rendering.Render):setShadowLods(shadows)
    station:add(Constructs.AsteroidBase({
        type = base.type, hostSeed = base.host and base.host.seed, archetype = base.host and base.host.spec.archetype,
        fingerprint = base.host and base.host.fingerprint, stealth = base.stealth,
        clearanceRadius = AsteroidBaseConstruct.clearanceOf(station, info), scale = scale,
        hostEntry = meshes.host, lods = lods, lod = 1, lights = { light }, base = base,
    }))
    station:add(StationFit.slotsOf(whole, nil, scale, base.seed))
    AsteroidBaseGenerator.endScope()
    return station, info
end

---How far round a base's middle (game units) its traffic flies: its body, its ports' gates and exits
---and its holding rings, with a margin. No field rock stands within it.
---@param station Entity
---@param info table { radius }
---@return number
function AsteroidBaseConstruct.clearanceOf(station, info)
    local function far(r) return r and math.sqrt(r.right * r.right + r.up * r.up + r.forward * r.forward) or 0 end
    local ports = station:get(Docking.DockingPorts)
    local most = 1
    for _, port in ipairs(ports and ports.ports or {}) do
        most = math.max(most, far(port.approachRadii), far(port.exitRadii))
    end
    local traffic = ports and ports.traffic
    if traffic then
        most = math.max(most, far(traffic.holdRadii) + traffic.ringRadii + CLEARANCE_RINGS * traffic.spacingRadii)
    end
    return most * info.radius * CLEARANCE_MARGIN
end

---The base's berths as docking ports with traffic control (`DockingTraffic`). Each port's line in from
---open space runs out from its gate along its way out to the holding level (`approachRadii`), on past
---it to its exit; the holding slots stand on a ring round the mouth's axis at that level, wide enough
---that the lines in stand well inside it.
---@param station Entity
---@param base AsteroidBase
---@param info table { scale, radius, radii }
---@param clamps table<integer, table> Moving part index -> { part, open }
function AsteroidBaseConstruct.applyPorts(station, base, info, clamps)
    local component = station:get(Docking.DockingPorts)
    local k = info.radii
    local function radii(p) return { right = p[1] * k, up = p[2] * k, forward = -p[3] * k } end
    local function direction(d) return { right = d[1], up = d[2], forward = -d[3] } end
    local axis = norm(base.traffic and base.traffic.axis or (base.front and base.front.axis) or { 0, 0, 1 })
    local mouth = base.front and base.front.mouth or axis
    -- Rock units from here on: the holding level along the axis, past the safe sphere.
    local largest = 0
    for _, p in ipairs(base.ports) do largest = math.max(largest, p.maxShipRadiusM or 0) end
    local mPerUnit = base.hostRadiusM / Config.gen.asteroids.radius
    local spacing = SLOT_SPACING * largest / mPerUnit
    local safe = Config.game.autoPilot.safeRadiusFactor.station * HOLD_MARGIN * info.radius / info.scale
    local level = safe + spacing
    -- The lines in: from each gate along its way out to the holding level.
    local centre = madd(mouth, axis, level - dot(mouth, axis))
    local lateral = 0
    local tops = {}
    for i, p in ipairs(base.ports) do
        local gate = p.via and p.via[1] or { p.x, p.y, p.z }
        local out = norm({ p.dx, p.dy, p.dz })
        if p.via then out = norm(sub(p.via[1], p.via[2] or { p.x, p.y, p.z })) end
        local along = dot(out, axis)
        local t = along > 0.3 and (level - dot(gate, axis)) / along or safe
        tops[i] = { at = madd(gate, out, math.max(t, 0)), out = out }
        local off = sub(tops[i].at, centre)
        off = madd(off, axis, -dot(off, axis))
        lateral = math.max(lateral, len(off))
    end
    component.ports = {}
    for i, p in ipairs(base.ports) do
        local path = {}
        for j, q in ipairs(p.via or {}) do path[j] = radii(q) end
        if #path == 0 then path[1] = radii(madd({ p.x, p.y, p.z }, tops[i].out, 0.35)) end
        local clamp = p.clamp and clamps[p.clamp]
        component.ports[i] = {
            offsetRadii = radii({ p.x, p.y, p.z }),
            approachRadii = radii(tops[i].at),
            exitRadii = radii(madd(tops[i].at, tops[i].out, spacing)),
            pathRadii = path,
            maxShipRadiusM = p.maxShipRadiusM,
            outer = p.outer or nil,
            clamp = clamp,
            guided = not p.outer and base.cave and base.cave.mode == "tunnel" or nil,
            occupant = nil,
        }
    end
    local e1 = norm(cross(math.abs(axis[3]) < 0.9 and { 0, 0, 1 } or { 1, 0, 0 }, axis))
    local e2 = cross(axis, e1)
    local guides = {}
    for i, g in ipairs(base.traffic and base.traffic.guides or {}) do
        guides[i] = { at = radii(g.at), along = g.along * k }
    end
    component.traffic = {
        lane = nil, slots = {},
        holdRadii = radii(centre), acrossA = direction(e1), acrossB = direction(e2),
        ringRadii = (lateral + spacing * 2) * k, spacingRadii = spacing * k,
        guides = guides,
    }
end

---A warm light in a tunnel's chamber, over its berths (a child of the station).
---@param station Entity
---@param base AsteroidBase
---@param position Position
---@param rotation Quat
---@param scale number
---@return Entity|nil light
function AsteroidBaseConstruct.addChamberLight(station, base, position, rotation, scale)
    local cave = base.cave
    if not (cave and cave.mode == "tunnel" and cave.chamber) then return nil end
    local ch = cave.chamber
    local c = rotation:mulV(Vec3f(ch.centre[1] * scale, ch.centre[2] * scale, ch.centre[3] * scale))
    local reach = math.max(ch.radii[1], ch.radii[2], ch.radii[3]) * CHAMBER_LIGHT.reach * scale
    local light = Entity.CreateKind("AsteroidBaseLight", Physics.Transform(),
        Rendering.PointLight(Color(CHAMBER_LIGHT.color[1], CHAMBER_LIGHT.color[2], CHAMBER_LIGHT.color[3], 1),
            reach, CHAMBER_LIGHT.strength * reach))
    light:get(Physics.Transform):setPos(Position(position.x + c.x, position.y + c.y, position.z + c.z))
    Registry:attachEntity(station, light)
    return light
end

return AsteroidBaseConstruct

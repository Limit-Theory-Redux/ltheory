local Registry = require("Core.ECS.Registry")
local PhysicsComponents = require("Modules.Physics.Components")
local SpatialComponents = require("Modules.Spatial.Components")
local NavigationComponents = require("Modules.Navigation.Components")
local NavigationEntities = require("Modules.Navigation.Entities")
local GalaxyGenerator = require("Modules.Navigation.Managers.GalaxyGenerator")

local PropModels = require("Shared.Gen.Models.PropModels")

--- Builds the jump gates of the played star system: one per link of its
--- galaxy node, gathered at one or two of the system's points of interest.
---
--- The model is built at unit ring radius (1.0 in the XY plane, so ships fly
--- through it along Z) with faceted structural rings, 8 radial pylons, 4 outer
--- projector arms, dual inner field rings, and approach chevron beacons. The
--- ring is turned to face the direction of the system it leads to.
---@class (exact) JumpGateGenerator
local JumpGateGenerator = {}

--- The gate model, at unit size, with optional seeded silhouette variation.
---@param seed GameSeed|nil
---@return MeshWithMaterial[] meshes
---@return Mesh frame the metal frame (for the physics shape)
function JumpGateGenerator:createModel(seed)
    return PropModels.buildJumpGateModel(seed)
end

---@class (exact) JumpGateGenConfig
---@field planetDistance number
---@field beltDistance number
---@field starDistance number
---@field pointsOfInterest { min: integer, max: integer }
---@field heightJitter number
---@field radius number
---@field gateRadius number|nil
---@field ringRadius number|nil

---@class (exact) JumpGatePoi
---@field entity Entity
---@field label string
---@field position Position
---@field distance number

--- What a point of interest is and how big, for placing gates around it.
---@param entity Entity
---@param cfg JumpGateGenConfig Config.game.jumpGates
---@return JumpGatePoi|nil
local function pointOfInterest(entity, cfg)
    local transform = entity:get(PhysicsComponents.Transform)
    if not transform then return nil end
    local name = tostring(entity)

    -- Bodies with a rigid body may have moved off their generated position
    local position = transform:getPos()
    local rbCmp = entity:get(PhysicsComponents.RigidBody)
    if rbCmp and rbCmp:getRigidBody() then
        position = rbCmp:getRigidBody():getPos()
    end

    if name:find("PlanetEntity") then
        return { entity = entity, label = name, position = position,
            distance = transform:getScale() * cfg.planetDistance }
    elseif name:find("AsteroidBeltEntity") then
        local widthCmp = entity:get(SpatialComponents.Width)
        local width = widthCmp and widthCmp:getWidth() or transform:getScale()
        return { entity = entity, label = name, position = position,
            distance = width * cfg.beltDistance }
    elseif name:find("StarEntity") then
        return { entity = entity, label = name, position = position,
            distance = transform:getScale() * cfg.starDistance }
    end
    return nil
end

--- The system's planets and asteroid belts as points of interest; the star
--- only when there are none.
---@param planets Entity[]
---@param belts Entity[]
---@param star Entity|nil
---@param cfg JumpGateGenConfig
---@return JumpGatePoi[]
local function collectPointsOfInterest(planets, belts, star, cfg)
    ---@type JumpGatePoi[]
    local pois = {}
    for _, list in ipairs({ planets, belts }) do
        for _, entity in ipairs(list) do
            local poi = pointOfInterest(entity, cfg)
            if poi then table.insert(pois, poi) end
        end
    end
    if #pois == 0 and star then
        table.insert(pois, pointOfInterest(star, cfg))
    end
    return pois
end

--- Pick `count` distinct entries of `list` at random (partial Fisher-Yates).
---@param rng RNG
---@param list JumpGatePoi[]
---@param count integer
---@return JumpGatePoi[]
local function pickDistinct(rng, list, count)
    ---@type JumpGatePoi[]
    local pool = {}
    for i, item in ipairs(list) do pool[i] = item end
    ---@type JumpGatePoi[]
    local picked = {}
    for i = 1, math.min(count, #pool) do
        local j = rng:getInt(i, #pool)
        pool[i], pool[j] = pool[j], pool[i]
        picked[i] = pool[i]
    end
    return picked
end

---@param from Position
---@param to Position
---@return Vec3f|nil unit direction, nil if the points coincide
local function direction(from, to)
    local dx, dy, dz = to.x - from.x, to.y - from.y, to.z - from.z
    local len = math.sqrt(dx * dx + dy * dy + dz * dz)
    if len <= 0 then return nil end
    return Vec3f(dx / len, dy / len, dz / len)
end

--- One gate: a kinematic body (a triangle mesh, so ships can fly through
--- the ring) at `position`, with its axis along `facing`. The caller adds the
--- body to the physics world.
---@param seed GameSeed
---@param gateCmp JumpGateComponent where it leads
---@param position Position
---@param facing Vec3f|nil unit direction of the ring's axis (nil: +Z)
---@param radius number ring radius in game units
---@param model { meshes: MeshWithMaterial[], frame: Mesh }|nil a shared model (nil: a new one)
---@return Entity
function JumpGateGenerator:createGate(seed, gateCmp, position, facing, radius, model)
    if not model then
        local meshes, frame = self:createModel(seed)
        model = { meshes = meshes, frame = frame }
    end
    local gate = NavigationEntities.JumpGate(seed, model.meshes, gateCmp)

    local rb = RigidBody.CreateTrimeshFromMesh(model.frame)
    rb:setKinematic(true)
    rb:setPos(position)
    rb:setScale(radius)
    if facing then
        rb:setRot(Quat.FromRotateTo(Vec3f(0, 0, 1), facing))
    end
    gate:get(PhysicsComponents.RigidBody):setRigidBody(rb)
    gate:get(PhysicsComponents.Transform):setPos(position)
    gate:get(PhysicsComponents.Transform):setScale(radius)
    return gate
end

---@class (exact) JumpGatePlacement
---@field entity Entity the gate
---@field poi string the point of interest it stands at
---@field destination GalaxySystem
---@field position Position its centre
---@field axis Vec3f unit axis of the ring: points toward the destination
---@field radius number ring radius

--- Create the played system's gates and add them to the physics world. They
--- are attached to the star system entity, so they go with it (and the maps
--- find them); remove their rigid bodies from the world before destroying it.
---@param args { seed: GameSeed, galaxy: Galaxy, systemId: integer, starSystem: Entity, planets: Entity[], belts: Entity[], star: Entity|nil, world: Physics, cfg: JumpGateGenConfig }
---@return JumpGatePlacement[]
function JumpGateGenerator:createGates(args)
    local galaxy, cfg = args.galaxy, args.cfg
    local system = galaxy.systems[args.systemId]
    local gates = {}
    if #system.links == 0 then
        Log.Info("JumpGates: %s has no links; no gates", system.name)
        return gates
    end

    local rng = RNG.Create(args.seed)
    assert(rng, "JumpGateGenerator: could not create an RNG")

    local pois = collectPointsOfInterest(args.planets, args.belts, args.star, cfg)
    if #pois == 0 then
        Log.Warn("JumpGates: %s has nothing to place gates at", system.name)
        return gates
    end
    local poiCount = rng:getInt(cfg.pointsOfInterest.min, cfg.pointsOfInterest.max)
    local chosen = pickDistinct(rng, pois, poiCount)

    -- Share the gates out between the chosen points, round robin, and spread
    -- each point's gates evenly around it from a random starting angle.
    ---@type integer[][]
    local perPoi = {}
    for i, linkId in ipairs(system.links) do
        local slot = ((i - 1) % #chosen) + 1
        perPoi[slot] = perPoi[slot] or {}
        table.insert(perPoi[slot], linkId)
    end

    -- Build up to 3 seeded gate model variants per system so gates show clear
    -- architectural diversity while still sharing meshes/physics shapes cleanly.
    ---@type { meshes: MeshWithMaterial[], frame: Mesh }[]
    local variantModels = {}
    local variantCount = math.min(#system.links, 3)
    for v = 1, variantCount do
        local meshes, frame = self:createModel(rng:get64())
        variantModels[v] = { meshes = meshes, frame = frame }
    end
    local gateIdx = 0
    for slot, links in ipairs(perPoi) do
        local poi = chosen[slot]
        local startAngle = rng:getUniformRange(0, 2 * math.pi)
        for k, linkId in ipairs(links) do
            gateIdx = gateIdx + 1
            local model = variantModels[((gateIdx - 1) % #variantModels) + 1]
            local link = galaxy.links[linkId]
            local destination = GalaxyGenerator:otherEnd(galaxy, link, system.id)

            local angle = startAngle + (k - 1) * (2 * math.pi / #links)
            local height = poi.distance * rng:getUniformRange(-cfg.heightJitter, cfg.heightJitter)
            local position = Position(
                poi.position.x + math.cos(angle) * poi.distance,
                poi.position.y + height,
                poi.position.z + math.sin(angle) * poi.distance)

            -- Facing the destination: the ring's axis points along the
            -- direction to the other system in the galaxy.
            local gateCmp = NavigationComponents.JumpGate(linkId, system.id, destination.id, destination.name)
            local axis = direction(system.position, destination.position) or Vec3f(0, 0, 1)
            local gate = self:createGate(rng:get64(), gateCmp, position, axis, cfg.radius, model)
            args.world:addRigidBody(gate:get(PhysicsComponents.RigidBody):getRigidBody())

            Registry:attachEntity(args.starSystem, gate)
            table.insert(gates, {
                entity = gate,
                poi = poi.label,
                destination = destination,
                position = position,
                axis = axis,
                radius = cfg.radius,
            })
            Log.Info("JumpGate to %s at %s (%.0f, %.0f, %.0f)",
                destination.name, poi.label, position.x, position.y, position.z)
        end
    end
    return gates
end

return JumpGateGenerator

---Factory and lifetime manager for constructs (ships, stations and targets).
---Each create runs inside a ConstructionScope: on success it commits a
---handle (root entity, rigid body, generated mesh, structural sockets, plus
---health/size data for targets) that ShipArmamentManager and the weapon
---systems consume; on failure the scope rolls back. destroy()/destroyAll()
---tear handles down through their scope.
local Registry = require("Core.ECS.Registry")
local CoreComponents = require("Modules.Core.Components")
local PhysicsComponents = require("Modules.Physics.Components")
local ConstructComponents = require("Modules.Constructs.Components")
local ConstructionScope = require("Modules.Constructs.Managers.ConstructionScope")
local ShipGenerator = require("Modules.Constructs.Managers.Generators.ShipGenerator")
local TargetGenerator = require("Modules.Constructs.Managers.Generators.TargetGenerator")
local StationGenerator = require("Modules.Constructs.Managers.Generators.StationGenerator")

---@class ConstructManager
---@overload fun(registry?: Registry, physicsWorld?: table): ConstructManager
local ConstructManager = Class("ConstructManager", function(self, registry, physicsWorld)
    self.registry = registry or Registry
    self.physicsWorld = physicsWorld
    self.handles = {}
end)

---A construct's moving parts (`StationPartEntity`, its root's children) go with it.
---@param scope ConstructionScope
---@param root Entity
local function trackParts(scope, root)
    local children = root:get(CoreComponents.Children)
    if not children then return end
    for child in children:iterChildren() do scope:trackEntity(child) end
end

local function isKnownShipType(shipType)
    return shipType == Enums.ShipType.Fighter
        or shipType == Enums.ShipType.Capital
        or shipType == Enums.ShipType.Basic
end

---@param args table {seed, shipType, config, stats}
---@return table ConstructHandle
function ConstructManager:createShip(args)
    assert(type(args) == "table", "ship construction requires an argument table")
    assert(args.seed ~= nil, "ship construction requires a seed")
    assert(isKnownShipType(args.shipType),
        "ship construction requires a known Enums.ShipType value")
    local scope = ConstructionScope(self.registry, self.physicsWorld)
    local ok, result = xpcall(function()
        local root = ShipGenerator:create(args.seed, args.shipType, args.config, args.stats)
        local bodyComponent = root:get(PhysicsComponents.RigidBody)
        assert(bodyComponent and bodyComponent:getRigidBody(),
            "ship generator produced no rigid body")
        local shipData = root:get(ConstructComponents.ShipData)
        assert(shipData and shipData:getGeneratedMesh(),
            "ship generator produced no generated mesh")
        scope:trackEntity(root, true)
        scope:addRigidBody(bodyComponent:getRigidBody())
        trackParts(scope, root)
        return scope:commit({
            root = root,
            bodyComponent = bodyComponent,
            rigidBody = bodyComponent:getRigidBody(),
            shipData = shipData,
            generatedMesh = shipData:getGeneratedMesh(),
            structuralSockets = shipData:getGeneratedMountSockets(),
            shipType = args.shipType,
            seed = args.seed,
        })
    end, debug.traceback)
    if not ok then
        scope:rollback()
        error(result, 0)
    end
    table.insert(self.handles, result)
    return result
end

---A station, its body in the physics world. `config` is `StationGenerator:createStation`'s
---(position, scale, isKinematic...); a station is kinematic unless it says otherwise.
---@param args { seed: integer, config: table|nil, stats: table|nil }
---@return table ConstructHandle
function ConstructManager:createStation(args)
    assert(type(args) == "table", "station construction requires an argument table")
    assert(args.seed ~= nil, "station construction requires a seed")
    local config = args.config or {}
    if config.isKinematic == nil then config.isKinematic = true end
    local scope = ConstructionScope(self.registry, self.physicsWorld)
    local ok, result = xpcall(function()
        local root = StationGenerator:createStation(args.seed, config, args.stats)
        local mesh, hull = StationGenerator:hull(args.seed, config.generation)
        local bodyComponent = root:get(PhysicsComponents.RigidBody)
        assert(bodyComponent and bodyComponent:getRigidBody(), "station generator produced no rigid body")
        scope:trackEntity(root, true)
        scope:addRigidBody(bodyComponent:getRigidBody())
        trackParts(scope, root)
        -- Its hull and hardpoints, as a ship's handle carries them: its turrets go on them
        -- (`ArmamentRecipes.Station`).
        return scope:commit({
            root = root,
            bodyComponent = bodyComponent,
            rigidBody = bodyComponent:getRigidBody(),
            generatedMesh = mesh,
            structuralSockets = hull and hull.sockets,
            seed = args.seed,
        })
    end, debug.traceback)
    if not ok then
        scope:rollback()
        error(result, 0)
    end
    table.insert(self.handles, result)
    return result
end

---An asteroid base (`AsteroidBaseGenerator:generate`'s result) as a station, its body in the physics
---world (`AsteroidBaseConstruct.create`): its handle as a station's, its hardpoints the base's sockets
---and its hull the rock's collision level with its kit (`generatedMesh`, in the rock's units), and the
---base and what it was built at (`base`, `info`).
---@param args { base: AsteroidBase, position: Position, rotation: Quat|nil, collisionLod: integer|nil }
---@return table ConstructHandle
function ConstructManager:createAsteroidBase(args)
    assert(type(args) == "table" and args.base, "asteroid base construction requires a base")
    local AsteroidBaseConstruct = require("Modules.Constructs.Managers.Generators.AsteroidBaseConstruct")
    local scope = ConstructionScope(self.registry, self.physicsWorld)
    local ok, result = xpcall(function()
        local root, info = AsteroidBaseConstruct.create(args.base,
            { position = args.position, rotation = args.rotation, collisionLod = args.collisionLod })
        local bodyComponent = root:get(PhysicsComponents.RigidBody)
        scope:trackEntity(root, true)
        scope:addRigidBody(bodyComponent:getRigidBody())
        local children = root:get(CoreComponents.Children)
        if children then
            for child in children:iterChildren() do scope:trackEntity(child) end
        end
        return scope:commit({
            root = root,
            bodyComponent = bodyComponent,
            rigidBody = bodyComponent:getRigidBody(),
            generatedMesh = info.mesh,
            structuralSockets = args.base.sockets,
            seed = args.base.seed,
            base = args.base,
            info = info,
        })
    end, debug.traceback)
    if not ok then
        scope:rollback()
        error(result, 0)
    end
    table.insert(self.handles, result)
    return result
end

---@param args table {seed, shipType, position, scale, ...}
---@return table ConstructHandle
function ConstructManager:createTarget(args)
    assert(type(args) == "table", "target construction requires an argument table")
    assert(args.seed ~= nil, "target construction requires a seed")
    assert(isKnownShipType(args.shipType),
        "target construction requires a known Enums.ShipType value")
    local scope = ConstructionScope(self.registry, self.physicsWorld)
    local ok, result = xpcall(function()
        local target = TargetGenerator:create(args.seed, args)
        scope:trackEntity(target.entity, true)
        scope:addRigidBody(target.body)
        return scope:commit({
            root = target.entity,
            bodyComponent = target.entity:get(PhysicsComponents.RigidBody),
            rigidBody = target.body,
            shipData = target.shipData,
            generatedMesh = target.shipData:getGeneratedMesh(),
            structuralSockets = target.shipData:getGeneratedMountSockets(),
            health = target.health,
            radius = target.radius,
            targetPointSeed = target.targetPointSeed,
            targetable = target.entity:get(ConstructComponents.Targetable),
            shipType = args.shipType,
            seed = args.seed,
        })
    end, debug.traceback)
    if not ok then
        scope:rollback()
        error(result, 0)
    end
    table.insert(self.handles, result)
    return result
end

function ConstructManager:destroy(handle)
    if not handle then
        return
    end
    if handle.scope then
        handle.scope:destroy()
    end
    for index = #self.handles, 1, -1 do
        if self.handles[index] == handle then
            table.remove(self.handles, index)
            break
        end
    end
end

function ConstructManager:destroyAll()
    for index = #self.handles, 1, -1 do
        local handle = self.handles[index]
        if handle.scope then
            handle.scope:destroy()
        end
        self.handles[index] = nil
    end
end

return ConstructManager

local Registry          = require("Core.ECS.Registry")
local PhysicsComponents = require("Modules.Physics.Components")
local ShipKinds         = require("Shared.Definitions.ShipKindDefs")
local EntityPosition    = require("Shared.Helpers.EntityPosition")
local FrameScheduler    = require("Shared.Tools.FrameScheduler")

---Makes ships for testing, the way the game makes its own (`SpawnerSystem:spawnAgent`), without a price:
---the player's own ones hold where they appear, ready for orders, and neutral ones trade and mine.
---They are placed by their own size, clear of every body.
---@class DevSpawner
---@field report string|nil What was made last, or why it wasn't
---@field job FrameTask|nil The ships being made
local DevSpawner = { report = nil, job = nil }

-- The free space round a ship, as a share of its radius.
local GAP = 0.5
-- Places tried for each ship.
local TRIES = 200
local GOLDEN_ANGLE = math.pi * (3 - math.sqrt(5))

---@class DevObstacle
---@field x number
---@field y number
---@field z number
---@field r number

---Whether a ball at a place keeps `gap` from every obstacle.
---@param obstacles DevObstacle[]
---@param x number
---@param y number
---@param z number
---@param radius number
---@param gap number
---@return boolean
local function isClear(obstacles, x, y, z, radius, gap)
    for _, o in ipairs(obstacles) do
        local dx, dy, dz = x - o.x, y - o.y, z - o.z
        local apart = o.r + radius + gap
        if dx * dx + dy * dy + dz * dz < apart * apart then return false end
    end
    return true
end

---Places for balls of the given radii on a flat disc round a centre, the innermost clear ones first. Fewer
---than asked for when the space is full.
---@param centre { x: number, y: number, z: number }
---@param radii number[]
---@param obstacles DevObstacle[]
---@return { x: number, y: number, z: number }[]
function DevSpawner.placesFor(centre, radii, obstacles)
    local taken, places, largest = {}, {}, 0
    for i, o in ipairs(obstacles) do taken[i] = o end
    for _, r in ipairs(radii) do largest = math.max(largest, r) end
    local step = largest * (2 + GAP)
    for _, r in ipairs(radii) do
        for i = 0, TRIES - 1 do
            local out, turn = step * math.sqrt(i), i * GOLDEN_ANGLE
            local x, z = centre.x + math.cos(turn) * out, centre.z + math.sin(turn) * out
            if isClear(taken, x, centre.y, z, r, r * GAP) then
                places[#places + 1] = { x = x, y = centre.y, z = z }
                taken[#taken + 1] = { x = x, y = centre.y, z = z, r = r }
                break
            end
        end
    end
    return places
end

---Every body in the system, as large as it is.
---@return DevObstacle[]
local function bodies()
    local list = {}
    for entity in Registry:view(PhysicsComponents.RigidBody) do
        local body = entity:get(PhysicsComponents.RigidBody):getRigidBody()
        if body then
            local at = EntityPosition.Get(entity)
            list[#list + 1] = { x = at.x, y = at.y, z = at.z, r = body:getBoundingRadiusCompound() }
        end
    end
    return list
end

---The ship kinds, the smallest first.
---@return string[]
function DevSpawner.kinds()
    local HullClasses = require("Shared.Economy.HullClasses")
    local kinds = {}
    for kind in pairs(ShipKinds) do kinds[#kinds + 1] = kind end
    table.sort(kinds, function(a, b)
        local ta, tb = HullClasses:tierOf(a), HullClasses:tierOf(b)
        if ta ~= tb then return ta < tb end
        return a < b
    end)
    return kinds
end

---@class DevShipOrder
---@field kind string One of `kinds`
---@field side string "mine" or "neutral"
---@field count integer
---@field distance number Game units ahead of the player's ship, between the two hulls

---Makes ships over the coming frames, as their hulls are ready; `report` says how it went.
---@param order DevShipOrder
---@return boolean started
function DevSpawner:spawn(order)
    local PlayerManager = require("Modules.Player.Managers.PlayerManager")
    local ship, player = PlayerManager:getShip(), PlayerManager:getPlayer()
    if self.job and not self.job.done then
        self.report = "The last ships are still being made"
        return false
    end
    if not ship or not player then
        self.report = "You have no ship to place them by"
        return false
    end
    local body = ship:get(PhysicsComponents.RigidBody):getRigidBody()
    local at, ahead, own = body:getPos(), body:getRot():getForward(), body:getBoundingRadiusCompound()
    local from = { x = at.x, y = at.y, z = at.z }
    self.report = string.format("Making %d %s ...", order.count, order.kind)
    self.job = FrameScheduler:spawn("DevSpawner", function()
        local spawner = require("Modules.Spawning.Systems.SpawnerSystem")
        local mine = order.side == "mine"
        local owner = mine and player or nil
        local seeds, radii = {}, {}
        local config = spawner.hullConfigOf(ShipKinds[order.kind], { owner = owner })
        for i = 1, order.count do
            local seed = mine and require("Modules.Player.Managers.PlayerShipyard").designOf(order.kind).seed
                or spawner:hireDesign(order.kind)
            while not seed do
                FrameScheduler:nextFrame()
                seed = spawner:hireDesign(order.kind)
            end
            while not spawner:designsReady(owner, order.kind, seed) do FrameScheduler:nextFrame() end
            seeds[i], radii[i] = seed, spawner.scaleOf(config, seed)
        end
        if not Registry:hasEntity(ship) then
            self.report = "Nothing made: you left before the ships were ready"
            return
        end
        local out = own + math.max(unpack(radii)) + order.distance
        local centre = { x = from.x + ahead.x * out, y = from.y + ahead.y * out, z = from.z + ahead.z * out }
        local places = DevSpawner.placesFor(centre, radii, bodies())
        for i, place in ipairs(places) do
            spawner:spawnAgent({
                kind = order.kind, position = Position(place.x, place.y, place.z), owner = owner, seed = seeds[i],
                awaitsOrders = mine or nil,
            })
            FrameScheduler:checkpoint()
        end
        self.report = #places == order.count and string.format("Made %d %s", #places, order.kind)
            or string.format("Made %d of %d %s: no more free space there", #places, order.count, order.kind)
    end)
    return true
end

return DevSpawner

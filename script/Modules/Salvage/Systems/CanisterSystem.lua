local Registry = require("Core.ECS.Registry")
local Entity = require("Core.ECS.Entity")
local Physics = require("Modules.Physics.Components")
local Rendering = require("Modules.Rendering.Components")
local Economy = require("Modules.Economy.Components")
local Salvage = require("Modules.Salvage.Components")
local InventoryManager = require("Modules.Economy.Managers.InventoryManager")
local FactionManager = require("Modules.Factions.Managers.FactionManager")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local SimClock = require("Shared.Helpers.SimClock")
local NameComponent = require("Modules.Core.Components.NameComponent")
local Materials = require("Shared.Registries.Materials")

---Cargo canisters (doc/script/player.md): goods the player drops from the hold leave it in a canister,
---thrown clear of the ship, drifting on as the ship moved and tumbling slowly. The player's ship
---takes a canister's goods when it flies within reach of it and has room in its hold (what does
---not fit stays in the canister); one it let go itself only once it has been out of reach, and not
---while it is under the truce of having given up. A canister is gone after a while, and with its system.
---@class CanisterSystem
---@overload fun(self: CanisterSystem): CanisterSystem class internal
---@overload fun(): CanisterSystem class external
local CanisterSystem = Class("CanisterSystem", function(self)
    ---@type Entity[]
    self.canisters = {}
    EventBus:subscribe(Event.PreSim, self, self.onPreSim)
end)

-- A canister's size, how fast it is thrown clear and how near the ship takes it back (metres), and
-- how long it lasts (seconds).
local SIZE_M, THROW_MS, REACH_M, LIFE_S = 2.5, 6, 60, 30 * 60

local mesh
-- Scratch values the canisters' moves fill in.
local scratchPos, scratchRot = Position(0, 0, 0), Quat.Identity()

---Drops `cargo` from `ship` in a canister, thrown clear to the side. Returns the canister.
---@param ship Entity
---@param cargo table<integer, integer> Item id -> units
---@return Entity|nil
function CanisterSystem:drop(ship, cargo)
    local rbc = ship:get(Physics.RigidBody)
    local body = rbc and rbc:getRigidBody()
    if not body then return nil end
    mesh = mesh or Mesh.Box(1)
    local metre = ScaleConfig:toGameUnits(1, "starSystem")
    -- In the ship's own hull material.
    local render = ship:get(Rendering.Render)
    local meshes = render and render:getMeshes()
    local material = meshes and meshes[1] and meshes[1].material
    local pos, rot, v = body:getPos(), body:getRot(), body:getVelocity()
    local right, up = rot:getRight(), rot:getUp()
    local side = (#self.canisters % 2 == 0) and 1 or -1
    local radius = body:getBoundingRadius()
    local out = radius + SIZE_M * 2 * metre
    local rb = RigidBody.CreateBoxFromMesh(mesh)
    rb:setPos(Position(pos.x + right.x * out * side, pos.y + right.y * out * side, pos.z + right.z * out * side))
    rb:setRot(Quat.FromAxisAngle(Vec3f(0.3, 1, 0.2):normalize(), #self.canisters * 0.7))
    rb:setScale(SIZE_M * metre)
    local throw = THROW_MS * metre
    local canister = Entity.Create("Canister",
        NameComponent("Jettisoned cargo"),
        Physics.RigidBody(rb),
        Rendering.Render({ { mesh = mesh, material = material } }),
        Salvage.Canister({
            cargo = cargo,
            velocity = { x = v.x + (right.x * side + up.x * 0.3) * throw, y = v.y + (right.y * side + up.y * 0.3) * throw,
                z = v.z + (right.z * side + up.z * 0.3) * throw },
            spinAxis = Vec3f(0.5, 0.8, 0.3):normalize(), spinRate = 0.4,
            expiresAt = SimClock:now() + LIFE_S, droppedBy = ship.id,
        }))
    self.canisters[#self.canisters + 1] = canister
    return canister
end

---A canister left at `spec.position` (a signal's cache, `SiteSystem`), still, slowly turning and
---lasting until taken: what it holds is `spec.cargo`, item id to units.
---@param spec { position: Position, rotation: Quat|nil, cargo: table<integer, integer>, name: string|nil, material: Material|nil }
---@return Entity|nil
function CanisterSystem:place(spec)
    if next(spec.cargo) == nil then return nil end
    mesh = mesh or Mesh.Box(1)
    local rb = RigidBody.CreateBoxFromMesh(mesh)
    rb:setPos(spec.position)
    if spec.rotation then rb:setRot(spec.rotation) end
    rb:setScale(SIZE_M * ScaleConfig:toGameUnits(1, "starSystem"))
    local canister = Entity.Create("Canister",
        NameComponent(spec.name or "Sealed cargo"),
        Physics.RigidBody(rb),
        Rendering.Render({ { mesh = mesh, material = spec.material or (Materials.Metal and Materials.Metal:instance()) } }),
        Salvage.Canister({
            cargo = spec.cargo, velocity = { x = 0, y = 0, z = 0 },
            spinAxis = Vec3f(0.3, 0.9, 0.2):normalize(), spinRate = 0.1, expiresAt = math.huge,
        }))
    self.canisters[#self.canisters + 1] = canister
    return canister
end

---What a canister still holds.
---@param canister Entity
---@return table<integer, integer>
function CanisterSystem:cargoOf(canister)
    local data = canister:get(Salvage.Canister)
    return data and data.cargo or {}
end

---Moves a canister's goods into `ship`'s hold, as much as fits. Returns the units taken.
---@param canister Entity
---@param ship Entity
---@return integer
function CanisterSystem:collect(canister, ship)
    local data = canister:get(Salvage.Canister)
    local inventory = ship:get(Economy.Inventory)
    if not (data and inventory) then return 0 end
    local taken = 0
    for itemId, units in pairs(data.cargo) do
        local fits = math.min(units, math.floor(InventoryManager:getRoomFor(inventory, itemId)))
        if fits > 0 and InventoryManager:add(inventory, itemId, fits) then
            taken = taken + fits
            data.cargo[itemId] = units - fits > 0 and units - fits or nil
        end
    end
    return taken
end

---@param data EventData
function CanisterSystem:onPreSim(data)
    local dt = data:deltaTime()
    if dt <= 0 or #self.canisters == 0 then return end
    local ship = require("Modules.Player.Managers.PlayerManager"):getShip()
    local shipBody = ship and Registry:hasEntity(ship) and ship:get(Physics.RigidBody)
    shipBody = shipBody and shipBody:getRigidBody()
    local shipPos = shipBody and shipBody:getPos()
    local reach = REACH_M * ScaleConfig:toGameUnits(1, "starSystem") + (shipBody and shipBody:getBoundingRadius() or 0)
    local now = SimClock:now()
    local kept = {}
    for _, canister in ipairs(self.canisters) do
        local c = Registry:hasEntity(canister) and canister:get(Salvage.Canister)
        local rbc = c and canister:get(Physics.RigidBody)
        local rb = rbc and rbc:getRigidBody()
        local gone = not rb or now >= c.expiresAt
        if not gone then
            local p, v = rb:getPos(), c.velocity
            scratchPos.x, scratchPos.y, scratchPos.z = p.x + v.x * dt, p.y + v.y * dt, p.z + v.z * dt
            rb:setPos(scratchPos)
            local half = c.spinRate * dt * 0.5
            local sh, axis = math.sin(half), c.spinAxis
            scratchRot.x, scratchRot.y, scratchRot.z, scratchRot.w = axis.x * sh, axis.y * sh, axis.z * sh, math.cos(half)
            scratchRot:iMul(rb:getRot())
            rb:setRot(scratchRot)
            -- The player's ship within reach takes what fits.
            if shipPos then
                local dx, dy, dz = scratchPos.x - shipPos.x, scratchPos.y - shipPos.y, scratchPos.z - shipPos.z
                local within = dx * dx + dy * dy + dz * dz <= reach * reach
                -- What it gave up stays the taker's while the truce lasts.
                local own = c.droppedBy == ship.id
                if own and not within and not FactionManager:inTruce(ship.id) then c.droppedBy, own = nil, false end
                if within and not own then
                    local taken = self:collect(canister, ship)
                    if taken > 0 then
                        require("UI.HmGui.Views.Gameplay.InGame"):noticef("Took %d units back from the canister", taken)
                    end
                    gone = next(c.cargo) == nil
                end
            end
        end
        if gone then
            if Registry:hasEntity(canister) then Registry:destroyEntity(canister) end
        else
            kept[#kept + 1] = canister
        end
    end
    self.canisters = kept
end

---Removes every canister (a new scene).
function CanisterSystem:clear()
    for _, canister in ipairs(self.canisters) do
        if Registry:hasEntity(canister) then Registry:destroyEntity(canister) end
    end
    self.canisters = {}
end

return CanisterSystem()

local Registry = require("Core.ECS.Registry")
local Entity = require("Core.ECS.Entity")
local QuickProfiler = require("Shared.Tools.QuickProfiler")
local NameComponent = require("Modules.Core.Components.NameComponent")
local Physics = require("Modules.Physics.Components")
local CoreComponents = require("Modules.Core.Components")
local ConstructComponents = require("Modules.Constructs.Components")
local Presence = require("Modules.Presence")
local RenderComp = require("Modules.Rendering.Components").Render
local Salvage = require("Modules.Salvage.Components")
local ShipKinds = require("Shared.Definitions.ShipKindDefs")
local DebrisFieldSystem = require("Modules.Salvage.Systems.DebrisFieldSystem")
local Items = require("Shared.Registries.Items")
local WreckLogs = require("Modules.Salvage.Managers.WreckLogs")
local WorldEvents = require("Shared.Helpers.WorldEvents")
local SimClock = require("Shared.Helpers.SimClock")
local FrameScheduler = require("Shared.Tools.FrameScheduler")

-- A lost ship's parts that may come through its loss, salvaged from its wreck with its cargo (the
-- shipyards build hulls from them): the chance each one does, for a hull left whole and one that
-- broke up.
local PARTS = {
    { item = "ShipComputer", whole = 0.5, broken = 0.15 },
    { item = "ShipSensor", whole = 0.5, broken = 0.15 },
    { item = "ShipEngine,Thruster", whole = 0.3, broken = 0.05 },
}

-- How long ago a field made again broke up at least (seconds): its pieces are cold and apart.
local BROKEN_S = 120

-- Design: doc/script/presence.md

---Keeps the wrecks of lost ships. A wreck is data (`WreckComponent`, a `VirtualBodyComponent` that
---drifts on from the ship's last motion, slowed by `drag`) until it is seen: then `PresenceSystem`
---has it materialized as a hulk, the ship's hull without weapons or crew, out of the weapons'
---targeting, placed on the wreck's virtual body; or, for a ship that broke up, as its debris field
---(`DebrisFieldSystem`) round the virtual body, which loses pieces as it is salvaged. Damage to a
---hulk wears the wreck's integrity; a wreck that breaks up (no integrity left) or is salvaged empty is
---gone, and past `maxWrecks` the oldest go. Runs at PostSim, every `checkS`.
---@class WreckSystem
local WreckSystem = Class("WreckSystem", function(self)
    self:registerVars()
    self:registerEvents()
end)

function WreckSystem:registerVars()
    self.profiler = QuickProfiler("WreckSystem", false, false)
    self.checkS = 0.5
    self.untilCheck = 0
    -- The share of a wreck's drift it loses a second.
    self.drag = 0.05
    -- The most wrecks a system keeps (the oldest go first): bounded for a crowded system.
    self.maxWrecks = 300
    ---@type ConstructManager|nil The scene's, which builds and takes down the hulks
    self.constructs = nil
    ---@type table<integer, table> Wreck entity id -> its hulk's ConstructManager handle
    self.hulks = {}
    ---@type table<integer, boolean> Wreck entity id -> its field is being made again
    self.breaking = {}
    ---@type Entity[]
    self.wrecks = {}
    Presence.System:register("wreck", {
        materialize = function(wreck) return self:buildHulk(wreck) end,
        dematerialize = function(wreck) self:takeDownHulk(wreck) end,
    })
end

function WreckSystem:registerEvents()
    EventBus:subscribe(Event.PostSim, self, self.onPostSim)
end

---@param constructs ConstructManager The scene's
function WreckSystem:attach(constructs)
    self.constructs = constructs
end

---Destroys every wreck (and its hulk) and forgets the scene.
function WreckSystem:clear()
    for _, wreck in ipairs(self.wrecks) do self:remove(wreck, "cleared") end
    self.wrecks, self.hulks, self.breaking, self.constructs = {}, {}, {}, nil
    -- The deaths under way and all they left round the scene go with it.
    require("Modules.Salvage.Systems.DestructionSystem"):clear()
end

---@return Entity[]
function WreckSystem:getWrecks()
    return self.wrecks
end

---Notes the wrecks within `range` of a place as seen by the player.
---@param place Position
---@param range number Game units
function WreckSystem:noteSeen(place, range)
    local px, py, pz, range2 = place.x, place.y, place.z, range * range
    for _, wreck in ipairs(self.wrecks) do
        local data = wreck:get(Salvage.Wreck)
        if data and not data:isSeen() then
            local p = wreck:get(Presence.Components.VirtualBody):getPosition()
            if (p.x - px) ^ 2 + (p.y - py) ^ 2 + (p.z - pz) ^ 2 <= range2 then data:setSeen() end
        end
    end
end

---@class WreckSpec
---@field kind string A key of `ShipKindDefs`
---@field seed integer
---@field generation table|nil
---@field hull integer|nil
---@field burnUntil number|nil
---@field name string The ship's
---@field position Position
---@field velocity Vec3d|nil
---@field rotation Quat|nil
---@field cargo table<integer, integer>|nil
---@field field Entity|nil
---@field found boolean|nil
---@field scrap integer|nil
---@field maxScrap integer|nil
---@field lostAt number|nil
---@field record LossRecord|nil What the ship was (`LossRecords.of`)

---What a wreck's hold has: the ship's cargo, and the parts that came through.
---@param spec WreckSpec
---@return table<integer, integer>
local function cargoLeft(spec)
    local cargo = {}
    for itemId, quantity in pairs(spec.cargo or {}) do cargo[itemId] = quantity end
    -- Which parts come through is the loss's to say, not the design's alone.
    local loss = spec.record and WreckLogs.keyOf(spec.record)
        or string.format("%s:%.0f", spec.name, spec.lostAt or SimClock:now())
    local rng = RNG.Create(WreckLogs.lossSeed(spec.seed or 0, loss))
    for _, part in ipairs(spec.found and {} or PARTS) do
        local item = Items.Equipment[part.item]
        if item and rng:getUniform() < (spec.field and part.broken or part.whole) then
            cargo[item.id] = (cargo[item.id] or 0) + 1
        end
    end
    return cargo
end

---Leaves the wreck of a ship of `kind` where it was lost, drifting on as it moved.
---With `field`, the ship broke up: the wreck is its debris field. One `found` was left long ago (a
---signal's site's): it holds `cargo` alone (no parts come through), `scrap` units of scrap of its kind's
---`maxScrap` when they are given, and it was lost at `lostAt` (`SimClock`), its fires long cold.
---@param spec WreckSpec
---@return Entity wreck
function WreckSystem:wreck(spec)
    local kind = ShipKinds[spec.kind] or {}
    local name = "Wreck of " .. spec.name
    local broke = spec.field and not spec.found and spec.field:get(Salvage.DebrisField)
    local wreck = Entity.Create("Wreck",
        NameComponent(name),
        Salvage.Wreck({ kind = spec.kind, seed = spec.seed, generation = spec.generation, hull = spec.hull,
            burnUntil = spec.burnUntil, field = spec.field,
            brokeSeed = broke and broke.seed or nil,
            name = name, scrap = spec.maxScrap or kind.scrap, lostAt = spec.lostAt,
            cargo = cargoLeft(spec), integrity = kind.wreckIntegrity, modules = spec.record and spec.record.modules }),
        Presence.Components.VirtualBody(spec.position, spec.velocity, spec.rotation, self.drag),
        Presence.Components.Presence("wreck", "virtual"))
    if spec.record then
        wreck:add(Salvage.WreckLog(spec.record))
        WreckLogs.seal(wreck)
    end
    if spec.scrap then wreck:get(Salvage.Wreck):setScrap(spec.scrap) end
    if spec.field then DebrisFieldSystem:adopt(spec.field, wreck) end
    self.wrecks[#self.wrecks + 1] = wreck
    while #self.wrecks > self.maxWrecks do self:remove(table.remove(self.wrecks, 1), "aged") end
    -- Left in view: its hulk (or field) is there at once, where the ship was (no fade in).
    Presence.System:materializeIfSeen(wreck)
    local hulk = self.hulks[wreck.id]
    local render = hulk and hulk.root and not hulk.field and hulk.root:get(RenderComp)
    if render then render:appearAtOnce() end
    -- Not in view: a field built when its hull broke up is taken down again (presence only takes
    -- down what it built), and built anew when its wreck is seen.
    if spec.field and not Presence.System:bodyOf(wreck) then DebrisFieldSystem:takeDown(spec.field) end
    Log.Debug("[Wreck] %s left at (%.2f, %.2f, %.2f)", name, spec.position.x, spec.position.y, spec.position.z)
    if spec.record then WorldEvents:report("WreckMade", { wreck = wreck, record = spec.record }) end
    return wreck
end

---Builds a wreck's hulk: its ship's hull where the wreck is, moved by it (kinematic), and not a
---target.
---@param wreck Entity
---@return RigidBody|nil
function WreckSystem:buildHulk(wreck)
    local data = wreck:get(Salvage.Wreck)
    local field = data:getField()
    if field then
        local keel = DebrisFieldSystem:build(field)
        if not keel then return nil end
        self.hulks[wreck.id] = { root = DebrisFieldSystem:keelOf(field), rigidBody = keel, field = field }
        return keel
    end
    if data:getBrokeSeed() then
        self:breakAgain(wreck)
        return nil
    end
    if not self.constructs then return nil end
    local virtual = wreck:get(Presence.Components.VirtualBody)
    local ok, handle = pcall(function()
        -- Its ship's own hull: the same design (the generator's cache has the mesh) at its size.
        local hull = data:getHull() or Enums.ShipHulls.Solo
        return self.constructs:createShip({ seed = data:getSeed(), shipType = Enums.ShipType.Fighter, config = {
            hull = hull,
            generation = data:getGeneration(),
            position = virtual:getPosition(),
            scale = data:getScale(),
            isKinematic = true,
            flightProfile = Enums.FlightProfile.Solo,
        } })
    end)
    if not ok or not handle then
        Log.Warn("[Wreck] %s: no hulk: %s", data:getName(), tostring(handle))
        return nil
    end
    local hulk = handle.root
    hulk:get(NameComponent):setName(data:getName())
    hulk:add(Salvage.Hulk())
    -- Burnt: the hull material chars it, embers cooling from when it was lost.
    hulk:add(Salvage.Burnt(data:getLostAt()))
    -- Still burning: its fires burn on (built again later, the time left).
    local burnUntil = data:getBurnUntil()
    if burnUntil then require("Modules.Salvage.Systems.FireSystem"):ignite(hulk, burnUntil) end
    local targetable = hulk:get(ConstructComponents.Targetable)
    if targetable then targetable:setEnabled(false) end
    local health = hulk:get(CoreComponents.Health)
    if health then
        health:setMaxHealth(data:getMaxIntegrity())
        health:setCurrentHealth(data:getIntegrity())
    end
    handle.rigidBody:setRot(virtual:getRotation())
    self.hulks[wreck.id] = handle
    return handle.rigidBody
end

---Makes the debris field of a wreck that broke up in an earlier visit or session, over frames: a save
---keeps only what it broke up by. Presence asks for the wreck's body again until the field is there.
---@param wreck Entity
function WreckSystem:breakAgain(wreck)
    if self.breaking[wreck.id] then return end
    self.breaking[wreck.id] = true
    FrameScheduler:spawn("wreck pieces", function()
        local data, virtual = wreck:get(Salvage.Wreck), wreck:get(Presence.Components.VirtualBody)
        if not data then return end
        local hull = data:getHull() or Enums.ShipHulls.Solo
        local scale = data:getScale()
        local ok, field = pcall(function()
            local mesh, material = require("Modules.Constructs.Managers.Generators.ShipGenerator"):hull(data:getSeed(),
                Enums.ShipType.Fighter, { hull = hull, generation = data:getGeneration() })
            local pose = DebrisFieldSystem.pose(virtual:getPosition(), virtual:getRotation(), scale,
                mesh:getRadius() * scale)
            return DebrisFieldSystem:breakUp(pose, mesh, material, data:getBrokeSeed(),
                math.min(data:getLostAt(), SimClock:now() - BROKEN_S))
        end)
        self.breaking[wreck.id] = nil
        if not ok then
            -- As a whole hulk then.
            Log.Warn("[Wreck] %s: no field: %s", data:getName(), tostring(field))
            data.brokeSeed = nil
        elseif not Registry:hasEntity(wreck) then
            DebrisFieldSystem:remove(field)
        else
            data:setField(field)
            DebrisFieldSystem:adopt(field, wreck)
            DebrisFieldSystem:setShown(field, data:getShareLeft())
            -- Built when presence next asks.
            DebrisFieldSystem:takeDown(field)
        end
    end)
end

---Takes a wreck's hulk down; the damage it took stays with the wreck.
---@param wreck Entity
function WreckSystem:takeDownHulk(wreck)
    local handle = self.hulks[wreck.id]
    if not handle then return end
    self.hulks[wreck.id] = nil
    if handle.field then
        DebrisFieldSystem:takeDown(handle.field)
        return
    end
    local data = Registry:hasEntity(wreck) and wreck:get(Salvage.Wreck)
    local health = handle.root and Registry:hasEntity(handle.root) and handle.root:get(CoreComponents.Health)
    if data and health then data:setIntegrity(health:getCurrentHealth()) end
    if self.constructs then self.constructs:destroy(handle) end
end

---Destroys a wreck and its hulk.
---@param wreck Entity
function WreckSystem:remove(wreck, why)
    if not Registry:hasEntity(wreck) then return end
    WorldEvents:report("WreckGone", { wreck = wreck, why = why or "cleared" })
    Presence.System:forget(wreck)
    self:takeDownHulk(wreck)
    local field = wreck:get(Salvage.Wreck):getField()
    if field then DebrisFieldSystem:remove(field) end
    Registry:destroyEntity(wreck)
end

---@param e EventData
function WreckSystem:onPostSim(e)
    self.untilCheck = self.untilCheck - e:deltaTime()
    if self.untilCheck > 0 then return end
    self.untilCheck = self.checkS
    self:update()
end

---A hulk's damage wears its wreck; a wreck broken up or salvaged empty is gone.
function WreckSystem:update()
    self.profiler:start()
    local kept = {}
    for _, wreck in ipairs(self.wrecks) do
        local data = Registry:hasEntity(wreck) and wreck:get(Salvage.Wreck)
        if data then
            local handle = self.hulks[wreck.id]
            local health = handle and not handle.field and Registry:hasEntity(handle.root)
                and handle.root:get(CoreComponents.Health)
            if health then data:setIntegrity(health:getCurrentHealth()) end
            -- A field loses its pieces as its salvage goes (the smallest first).
            if data:getField() then
                DebrisFieldSystem:setShown(data:getField(), data:getShareLeft())
                if handle then handle.root = DebrisFieldSystem:keelOf(data:getField()) end
            end
            if data:getIntegrity() <= 0 or data:isEmpty() then
                Log.Debug("[Wreck] %s is gone (%s)", data:getName(),
                    data:getIntegrity() <= 0 and "broken up" or "salvaged")
                self:remove(wreck, data:getIntegrity() <= 0 and "broken" or "emptied")
            else
                kept[#kept + 1] = wreck
            end
        end
    end
    self.wrecks = kept
    self.profiler:stop()
end

---The salvage laser, while the salvager and the wreck's hulk (or its field's largest piece) are both
---seen: from the ship's nose onto the side that faces it (the mining laser's look; it does no damage).
---`job` keeps the laser's entities between calls (an NPC's salvage job, the player's salvage); `on`
---false takes it down.
---@param ship Entity
---@param job table
---@param wreck Entity|nil
---@param on boolean
function WreckSystem:salvageLaser(ship, job, wreck, on)
    local hulk = on and wreck and self.hulks[wreck.id]
    local hulkEntity = hulk and hulk.root
    local hulkBody = hulkEntity and Registry:hasEntity(hulkEntity) and hulkEntity:get(Physics.RigidBody)
    local shipBody = ship:get(Physics.RigidBody)
    hulkBody, shipBody = hulkBody and hulkBody:getRigidBody(), shipBody and shipBody:getRigidBody()
    if not (hulkBody and shipBody) then
        if job.beam and Registry:hasEntity(job.beam) then Registry:destroyEntity(job.beam) end
        if job.emitter and Registry:hasEntity(job.emitter) then Registry:destroyEntity(job.emitter) end
        job.beam, job.emitter = nil, nil
        return
    end
    local p, c = shipBody:getPos(), hulkBody:getPos()
    local forward = shipBody:getRot():getForward()
    local r = shipBody:getBoundingRadius()
    local nose = Position(p.x + forward.x * r, p.y + forward.y * r, p.z + forward.z * r)
    local dx, dy, dz = p.x - c.x, p.y - c.y, p.z - c.z
    local d = math.max(math.sqrt(dx * dx + dy * dy + dz * dz), 1e-9)
    local hr = hulkBody:getBoundingRadius() * 0.6
    local hit = Position(c.x + dx / d * hr, c.y + dy / d * hr, c.z + dz / d * hr)
    if not job.emitter or not Registry:hasEntity(job.emitter) then
        job.emitter = Entity.Create("SalvageLaserEmitter", Physics.Transform())
    end
    job.emitter:get(Physics.Transform):setPos(nose)
    if not job.beam or not Registry:hasEntity(job.beam) then
        local MiningLaser = require("Shared.Definitions.MiningLaserDefs")
        job.beam = require("Modules.Constructs.Entities").Beam(hulkEntity, {}, {
            source = job.emitter, target = hulkEntity, effect = MiningLaser.effect,
            visual = MiningLaser.effect.visual, targetPoint = hit,
            gunScale = require("Shared.Helpers.GunSize").emitterOf(r),
        })
    end
    local beam = job.beam:get(require("Modules.Constructs.Components").Beam)
    beam.targetPoint, beam.baseTargetPoint = hit, hit
    job.beam:get(Physics.Transform):setPos(hit)
end

return WreckSystem()

local Registry = require("Core.ECS.Registry")
local Entity = require("Core.ECS.Entity")
local QuickProfiler = require("Shared.Tools.QuickProfiler")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local Materials = require("Shared.Registries.Materials")
local MiningLaser = require("Shared.Definitions.MiningLaserDefs")
local AsteroidMeshPool = require("Modules.CelestialObjects.Systems.AsteroidMeshPool")
local PhysicsComponents = require("Modules.Physics.Components")
local ConstructComponents = require("Modules.Constructs.Components")
local Rendering = require("Modules.Rendering.Components")
local RockSpray = require("Shared.Helpers.RockSpray")
local Economy = require("Modules.Economy.Components")

-- Design: doc/script/economy.md

-- A chip grows out of the spot in this long (seconds), from this share of its size: no whole rock
-- appears at once in front of the laser.
local CHIP_GROWS_S, CHIP_FIRST = 0.8, 0.05
-- A laser stronger than the first one has a wider beam, up to this many times: about the Mk III's. A larger
-- ship's beam is wider as it is (`GunSize`).
local WIDEST = 1.65

---What mining looks like, apart from what it does (`MiningSystem`): the laser flickers; where it
---hits, melt and stone spray out of the rock; chips of ore break off the spot and drift into the miner's
---hold; and a deposit's rock shrinks as it is mined out and grows back as it regrows, tumbling
---slowly all the while. Runs at PreSim, after the runs it shows have moved.
---@class MiningEffectsSystem
local MiningEffectsSystem = Class("MiningEffectsSystem", function(self)
    self:registerVars()
    self:registerEvents()
end)

function MiningEffectsSystem:registerVars()
    self.profiler = QuickProfiler("MiningEffectsSystem", false, false)
    self.rng = require("Shared.Helpers.SimRandom").get("MiningEffectsSystem")
    -- Off where nobody sees them (a simulation without rendering): the effects cost the frame only.
    self.enabled = true
    self.time = 0
    -- A spot that moves further than this between two steps is another: its spray starts afresh.
    self.sprayJump = ScaleConfig:toGameUnits(20, "starSystem")
    -- Chips: one every `chipEveryS`, thrown off the spot and drawn into the miner.
    self.chipEveryS = 0.35
    self.chipLifeS = 8
    self.chipMinRadius = ScaleConfig:toGameUnits(3, "starSystem")
    self.chipMaxRadius = ScaleConfig:toGameUnits(9, "starSystem")
    self.chipEjectSpeed = ScaleConfig:toGameUnits(25, "starSystem")
    self.chipSeekSpeed = ScaleConfig:toGameUnits(60, "starSystem")
    self.maxChips = 60
    -- A mined-out rock keeps this share of its size.
    self.minRockScale = 0.8
    -- Rocks tumble at up to this many radians a second.
    self.maxSpin = 0.02
    ---@type { entity: Entity, rb: RigidBody, velocity: Vec3f, life: number, ship: Entity }[]
    self.chips = {}
    -- What the lasers drive out of the rocks (`RockSpray`): one for each spot, until its last piece is gone.
    ---@type { entity: Entity, ship: integer, spec: RockSpraySpec, seen: boolean }[]
    self.sprays = {}
    ---@type table<integer, { baseScale: number, scale: number, axis: Vec3f, spin: number }>
    self.rocks = {}
end

function MiningEffectsSystem:registerEvents()
    EventBus:subscribe(Event.PreSim, self, self.onPreSim)
end

---@param e EventData
function MiningEffectsSystem:onPreSim(e)
    self:update(e:deltaTime())
end

---@param dt number
function MiningEffectsSystem:update(dt)
    if dt <= 0 or not self.enabled then return end
    self.time = self.time + dt
    self.profiler:start()
    for ship, mining in Registry:view(Economy.Mining) do
        if mining.lasing and mining.beam and Registry:hasEntity(mining.beam) then
            self:updateLaser(ship, mining, dt)
        else
            mining.chipTimer = 0
        end
    end
    self:updateSprays(dt)
    self:updateChips(dt)
    self:updateRocks(dt)
    self.profiler:stop()
end

---@param ship Entity
---@param mining MiningComponent
---@param dt number
function MiningEffectsSystem:updateLaser(ship, mining, dt)
    local beam = mining.beam:get(ConstructComponents.Beam)
    local spot = beam:getTargetPoint()
    if not spot then return end

    -- A laser of its own, whose width flickers: the stronger its model, the wider, within `WIDEST`.
    local base = MiningLaser.effect.visual
    mining.visual = mining.visual or {
        bodyColor = base.bodyColor, lightColor = base.lightColor, beamWidth = base.beamWidth,
        lightRadius = base.lightRadius, lightIntensity = base.lightIntensity,
    }
    local flicker = 0.9 + 0.1 * math.sin(self.time * 41 + mining.rock % 7) + 0.05 * self.rng:getUniformRange(-1, 1)
    local laser = ship:get(Economy.MiningLaser)
    local strength = laser and math.sqrt(laser:getRate() / Config.game.mining.lasers[1].rate) or 1
    mining.visual.beamWidth = base.beamWidth * math.min(WIDEST, strength) * flicker
    beam.visual = mining.visual

    self:spray(ship, mining, beam:getBaseTargetPoint() or spot, dt)
    mining.chipTimer = (mining.chipTimer or 0) + dt
    while mining.chipTimer >= self.chipEveryS do
        mining.chipTimer = mining.chipTimer - self.chipEveryS
        self:spawnChip(ship, mining, spot)
    end
end

---Ends what the lasers threw up, and forgets the rocks (the scene goes).
function MiningEffectsSystem:clear()
    for _, list in ipairs({ self.chips, self.sprays }) do
        for _, piece in ipairs(list) do
            if Registry:hasEntity(piece.entity) then Registry:destroyEntity(piece.entity) end
        end
    end
    self.chips, self.sprays, self.rocks = {}, {}, {}
end

---Keeps the spray of `ship`'s laser on its spot, one of its own for each spot it comes to.
---@param ship Entity
---@param mining MiningComponent
---@param spot Position where the laser meets the rock
---@param dt number
function MiningEffectsSystem:spray(ship, mining, spot, dt)
    local rock = Entity(mining.rock)
    local rockBody = Registry:hasEntity(rock) and rock:get(PhysicsComponents.RigidBody):getRigidBody()
    if not rockBody then return end
    local centre = rockBody:getPos()
    local way = Vec3f(spot.x - centre.x, spot.y - centre.y, spot.z - centre.z):normalize()
    for _, spray in ipairs(self.sprays) do
        local spec = spray.spec
        if spray.ship == ship.id and not spec.offFor then
            local dx, dy, dz = spot.x - spec.pos.x, spot.y - spec.pos.y, spot.z - spec.pos.z
            if dx * dx + dy * dy + dz * dz <= self.sprayJump * self.sprayJump then
                -- The speed evened out over a few steps: what already flies leans on it.
                local k, v = math.min(1, dt * 4), spec.moves
                spec.moves = Vec3f(v.x + (dx / dt - v.x) * k, v.y + (dy / dt - v.y) * k, v.z + (dz / dt - v.z) * k)
                spec.pos, spec.way, spray.seen = spot, way, true
                spray.entity:get(PhysicsComponents.Transform):setPos(spot)
                return
            end
        end
    end
    local spec = { pos = spot, way = way, moves = Vec3f(0, 0, 0), onFor = 0, seed = self.rng:getUniformRange(0, 100) }
    local entity = Entity.Create("RockSpray", PhysicsComponents.Transform(),
        Rendering.Render(function(_, blendMode) RockSpray.draw(blendMode, spec) end, { BlendMode.Additive }))
    entity:get(PhysicsComponents.Transform):setPos(spot)
    self.sprays[#self.sprays + 1] = { entity = entity, ship = ship.id, spec = spec, seen = true }
end

---@param ship Entity
---@param mining MiningComponent
---@param spot Position
function MiningEffectsSystem:spawnChip(ship, mining, spot)
    if #self.chips >= self.maxChips then return end
    local rock = Entity(mining.rock)
    local rockBody = Registry:hasEntity(rock) and rock:get(PhysicsComponents.RigidBody):getRigidBody()
    if not rockBody then return end
    local centre = rockBody:getPos()
    -- Off the surface, outward, with a spread.
    local out = Vec3f(spot.x - centre.x, spot.y - centre.y, spot.z - centre.z):normalize()
    local spread = 0.6
    local dir = Vec3f(out.x + self.rng:getUniformRange(-spread, spread), out.y + self.rng:getUniformRange(-spread, spread),
        out.z + self.rng:getUniformRange(-spread, spread)):normalize()
    local speed = self.chipEjectSpeed * self.rng:getUniformRange(0.5, 1.2)

    local seed = self.rng:get31()
    local rb = RigidBody.CreateSphere()
    rb:setKinematic(true)
    local radius = self.rng:getUniformRange(self.chipMinRadius, self.chipMaxRadius)
    rb:setScale(radius * CHIP_FIRST)
    rb:setPos(spot)
    local entity = Entity.Create("OreChip")
    entity:add(PhysicsComponents.Transform())
    entity:add(PhysicsComponents.RigidBody()):setRigidBody(rb)
    local mesh = AsteroidMeshPool:getFromSeed(seed):get(1e16)
    local render = Rendering.Render({ { mesh = mesh, material = Materials.Asteroid:instance() } })
    -- It grows out of the spot: a fade on top would show it as loose dots.
    render:appearAtOnce()
    entity:add(render)
    self.chips[#self.chips + 1] = {
        entity = entity, rb = rb, velocity = Vec3f(dir.x * speed, dir.y * speed, dir.z * speed), life = 0, ship = ship,
        radius = radius,
    }
end

---Ages the sprays: one whose laser left its spot flies on until its last piece is gone.
---@param dt number
function MiningEffectsSystem:updateSprays(dt)
    local kept = {}
    for _, spray in ipairs(self.sprays) do
        local spec = spray.spec
        spec.onFor = spec.onFor + dt
        if spec.offFor or not spray.seen then spec.offFor = (spec.offFor or 0) + dt end
        spray.seen = false
        local there = Registry:hasEntity(spray.entity)
        if there and (spec.offFor or 0) < RockSpray.FOLLOWED_S then
            kept[#kept + 1] = spray
        elseif there then
            Registry:destroyEntity(spray.entity)
        end
    end
    self.sprays = kept
end

---A chip is thrown off, then drawn ever harder into its miner, and is gone when it reaches it.
---@param dt number
function MiningEffectsSystem:updateChips(dt)
    local kept = {}
    for _, chip in ipairs(self.chips) do
        chip.life = chip.life + dt
        if chip.life < CHIP_GROWS_S + dt then
            chip.rb:setScale(chip.radius * math.max(CHIP_FIRST, math.min(1, chip.life / CHIP_GROWS_S)))
        end
        local shipCmp = Registry:hasEntity(chip.ship) and chip.ship:get(PhysicsComponents.RigidBody)
        local shipBody = shipCmp and shipCmp:getRigidBody()
        -- Its miner may be lost, and a jump destroys the chips of the system left behind.
        local alive = shipBody and chip.life < self.chipLifeS and Registry:hasEntity(chip.entity)
        if alive then
            local pos, target = chip.rb:getPos(), shipBody:getPos()
            local to = Vec3f(target.x - pos.x, target.y - pos.y, target.z - pos.z)
            local distance = to:length()
            if distance < shipBody:getBoundingRadius() * 1.5 then
                alive = false
            else
                local pull = math.min(1, chip.life / 1.5)
                local seek = to:normalize()
                local blend = math.min(1, dt * 1.5 * pull)
                local v = chip.velocity
                chip.velocity = Vec3f(v.x + (seek.x * self.chipSeekSpeed - v.x) * blend,
                    v.y + (seek.y * self.chipSeekSpeed - v.y) * blend, v.z + (seek.z * self.chipSeekSpeed - v.z) * blend)
                v = chip.velocity
                chip.rb:setPos(Position(pos.x + v.x * dt, pos.y + v.y * dt, pos.z + v.z * dt))
            end
        end
        if alive then
            kept[#kept + 1] = chip
        elseif Registry:hasEntity(chip.entity) then
            Registry:destroyEntity(chip.entity)
        end
    end
    self.chips = kept
end

---Each deposit's rock: its size follows what is left of it, and it tumbles about an axis of its own.
---@param dt number
function MiningEffectsSystem:updateRocks(dt)
    for rock, yield, quantity in Registry:iterEntities(Economy.Yield, Economy.Quantity) do
        local rbCmp = rock:get(PhysicsComponents.RigidBody)
        local body = rbCmp and rbCmp:getRigidBody()
        if body then
            local look = self.rocks[rock.id]
            if not look then
                local rng = RNG.Create(rock.id)
                local axis = Vec3f(rng:getUniformRange(-1, 1), rng:getUniformRange(-1, 1), rng:getUniformRange(-1, 1)):normalize()
                look = { baseScale = body:getScale(), scale = body:getScale(), axis = axis, spin = rng:getUniformRange(0.3, 1) * self.maxSpin }
                self.rocks[rock.id] = look
            end
            local share = yield:getMaxQuantity() > 0 and quantity:getQuantity() / yield:getMaxQuantity() or 1
            local scale = look.baseScale * (self.minRockScale + (1 - self.minRockScale) * share)
            if math.abs(scale - look.scale) > look.baseScale * 0.005 then
                look.scale = scale
                body:setScale(scale)
                local transform = rock:get(PhysicsComponents.Transform)
                if transform then transform:setScale(scale) end
            end
            local rot = body:getRot():mul(Quat.FromAxisAngle(look.axis, look.spin * dt))
            body:setKinematicTarget(body:getPos(), rot)
        end
    end
end

return MiningEffectsSystem()

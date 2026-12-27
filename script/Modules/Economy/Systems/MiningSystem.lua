local Registry = require("Core.ECS.Registry")
local Entity = require("Core.ECS.Entity")
local QuickProfiler = require("Shared.Tools.QuickProfiler")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local RaycastHelper = require("Shared.Helpers.RaycastHelper")
local MiningLaser = require("Shared.Definitions.MiningLaserDefs")
local GunSize = require("Shared.Helpers.GunSize")
local Nav = require("Modules.Navigation")
local PhysicsComponents = require("Modules.Physics.Components")
local ConstructEntities = require("Modules.Constructs.Entities")
local ConstructComponents = require("Modules.Constructs.Components")
local Economy = require("Modules.Economy.Components")
local Prospecting = require("Modules.Economy.Managers.Prospecting")
local RockKnowledge = require("Modules.Economy.Managers.RockKnowledge")
local InventoryManager = require("Modules.Economy.Managers.InventoryManager")
local ShipPower = require("Modules.Fitting.ShipPower")

-- Design: doc/script/economy.md

---Mines asteroids. A ship that begins a run (`begin`) has its controls claimed and its body taken
---out of physics (kinematic, not collidable). It is given an ore spot of the rock's deposit
---(`YieldComponent:getSpots`) that no other miner of the rock works if there is one, and a circle
---of its own round the rock: in a plane through that spot, at a radius that clears the rock and the
---ship, flown one way or the other at a speed of its own. It glides onto the circle and flies it,
---nose to where its laser hits. The laser leaves the ship's nose and stops where a ray toward the
---spot meets the rock's surface (cast once a point, then kept on the rock); its trigger is held while
---the spot faces the ship. The run ends when the hold is full, the run's quantity is
---taken, the rock is empty or gone, or time is up; the body and controls go back to the ship's
---orders then and the run is marked done (`isDone`, `finish`). A laser fired by hand
---(`beginManual`, the player's) flies nothing: it fires along the ship's nose while it has charge and
---takes ore from whatever mineable rock it meets within its reach (`updateManualRun`). Both work the
---laser by the same rule and the stats of the ship's `MiningLaserComponent` (`power`, `cut`). Runs at
---PreSim.
---@class MiningSystem
local MiningSystem = Class("MiningSystem", function(self)
    self:registerVars()
    self:registerEvents()
end)

function MiningSystem:registerVars()
    self.profiler = QuickProfiler("MiningSystem", false, false)
    self.rng = require("Shared.Helpers.SimRandom").get("MiningSystem")
    -- While it fires, a captain moves the laser to another point near the spot (within `pointSpread` of
    -- the rock's radius) about every `pointS`.
    self.pointS = 2.5
    self.pointSpread = 0.15
    -- It aims this far out along the spot's direction, in rock radii: well inside the uneven hull, and near
    -- enough its surface that a ray from the side still meets the vein.
    self.spotDepth = 0.6
    -- What a captain's run takes of all its laser could (`sustainedRate`): it glides to the rock, waits for
    -- a spot, and a part of its shots end over a hollow, where the rock is lower than `spotDepth`. This before any
    -- run has ended, and what runs have shown since (`expectedRate`).
    self.expectedShare = 0.43
    self.observedShare = self.expectedShare
    -- A run's share counts this much in the share observed so far: one run's circle may meet its veins half
    -- as well as another's. Runs shorter than this don't count.
    self.observedWeight = 0.1
    self.minObservedS = 10
    -- The circle: this far off the rock's surface plus `shipRadii` of the ship's radius, with up to
    -- `radiusSpread` of the rock's radius more, `mostSpread` at most: near enough that the largest ship's laser
    -- and its close scan reach a rock of any size. Flown at `circleSpeed` (each run within `speedSpread` of it).
    self.clearance = ScaleConfig:toGameUnits(150, "starSystem")
    self.shipRadii = 1.5
    self.radiusSpread = 0.35
    self.mostSpread = ScaleConfig:toGameUnits(400, "starSystem")
    self.circleSpeed = ScaleConfig:toGameUnits(40, "starSystem")
    self.speedSpread = 0.3
    -- The glide from where the ship arrived onto the circle: at this speed, within these seconds.
    self.settleSpeed = ScaleConfig:toGameUnits(150, "starSystem")
    self.minSettleS, self.maxSettleS = 3, 20
    -- The laser reaches the spot while the spot faces the ship within this cosine.
    self.minSpotCosine = 0.15
    ---@type table<integer, table<integer, integer>> Rock id -> spot index -> ship id working it
    self.spotUsers = {}
    ---@type table<integer, integer> Item id -> units taken from rocks so far, by every ship
    self.mined = {}
end

function MiningSystem:registerEvents()
    EventBus:subscribe(Event.PreSim, self, self.onPreSim)
end

---@param e EventData
function MiningSystem:onPreSim(e)
    self:update(e:deltaTime())
end

---@param entity Entity
---@return RigidBody|nil
local function bodyOf(entity)
    local rbCmp = entity:get(PhysicsComponents.RigidBody)
    return rbCmp and rbCmp:getRigidBody() or nil
end

---The physics world of the navigation world: where the rocks' bodies are.
---@return Physics|nil
local function physicsWorld()
    for _, navWorld in Registry:view(Nav.Components.NavWorld) do return navWorld:getPhysics() end
    return nil
end

---@param a Vec3f
---@param b Vec3f
---@return Vec3f
local function cross(a, b)
    return Vec3f(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x)
end

---A direction in the body's axes, in world axes.
---@param body RigidBody
---@param local3 Vec3f
---@return Vec3f
function MiningSystem:worldDirection(body, local3)
    local rot = body:getRot()
    local right, up, forward = rot:getRight(), rot:getUp(), rot:getForward()
    return Vec3f(
        right.x * local3.x + up.x * local3.y + forward.x * local3.z,
        right.y * local3.x + up.y * local3.y + forward.y * local3.z,
        right.z * local3.x + up.z * local3.y + forward.z * local3.z)
end

---A world point in the rock body's own frame (from its centre, along its axes), and back: a laser's
---hit is kept on the rock this way, so it rides the rock's turning between rays.
---@param body RigidBody
---@param p Position
---@return Vec3d
function MiningSystem:toLocal(body, p)
    local c, rot = body:getPos(), body:getRot()
    local right, up, forward = rot:getRight(), rot:getUp(), rot:getForward()
    local dx, dy, dz = p.x - c.x, p.y - c.y, p.z - c.z
    return Vec3d(dx * right.x + dy * right.y + dz * right.z, dx * up.x + dy * up.y + dz * up.z,
        dx * forward.x + dy * forward.y + dz * forward.z)
end

---@param body RigidBody
---@param l Vec3d
---@return Position
function MiningSystem:toWorld(body, l)
    local c, rot = body:getPos(), body:getRot()
    local right, up, forward = rot:getRight(), rot:getUp(), rot:getForward()
    return Position(c.x + right.x * l.x + up.x * l.y + forward.x * l.z, c.y + right.y * l.x + up.y * l.y + forward.y * l.z,
        c.z + right.z * l.x + up.z * l.y + forward.z * l.z)
end

---The spot of the rock's deposit for a new run: one nobody works, nearest the ship; else any.
---@param rock Entity
---@param rockBody RigidBody
---@param from Position
---@return integer|nil index
function MiningSystem:pickSpot(rock, rockBody, from)
    local spots = rock:get(Economy.Yield) and rock:get(Economy.Yield):getSpots() or {}
    if #spots == 0 then return nil end
    local users = self.spotUsers[rock.id] or {}
    local centre = rockBody:getPos()
    local toShip = Vec3f(from.x - centre.x, from.y - centre.y, from.z - centre.z):normalize()
    local best, bestScore = nil, -math.huge
    for index, local3 in ipairs(spots) do
        local dir = self:worldDirection(rockBody, local3)
        local score = dir.x * toShip.x + dir.y * toShip.y + dir.z * toShip.z
        if users[index] and Registry:alive(users[index]) then score = score - 10 end
        if score > bestScore then best, bestScore = index, score end
    end
    return best
end

---Starts a mining run of the ship at the rock, from where the ship is now.
---@param ship Entity A ship that takes navigation orders, with an inventory (and the first laser, if it has none)
---@param rock Entity An asteroid with Yield, Item and Quantity
---@param quantity integer The most to take
---@param maxSeconds number The longest the run lasts
---@param now number Simulated seconds
---@return boolean begun False when the ship mines already or a body is missing
function MiningSystem:begin(ship, rock, quantity, maxSeconds, now)
    if ship:get(Economy.Mining) then return false end
    local shipBody, rockBody = bodyOf(ship), bodyOf(rock)
    if not shipBody or not rockBody then return false end
    if not ship:get(Economy.MiningLaser) then
        -- The lasers in its slots are broken, or taken out: there is nothing to mine with.
        if require("Modules.Fitting.ShipFit").minesFromSlots(ship) then return false end
        ship:add(Economy.MiningLaser())
    end

    local mining = ship:add(Economy.Mining(rock.id, rock:get(Economy.Item):getItem(), quantity, now + maxSeconds))
    mining.startedAt = now
    local pos, centre = shipBody:getPos(), rockBody:getPos()
    mining.from = pos
    mining.fromRot = shipBody:getRot()

    -- The spot, held for this ship.
    mining.spot = self:pickSpot(rock, rockBody, pos)
    if mining.spot then
        self.spotUsers[rock.id] = self.spotUsers[rock.id] or {}
        self.spotUsers[rock.id][mining.spot] = ship.id
    end

    -- The circle: in a plane through the spot (so the ship passes over it each lap), tilted about
    -- it at random, at a radius and speed of its own, one way round or the other.
    local spotDir = mining.spot and self:worldDirection(rockBody, rock:get(Economy.Yield):getSpots()[mining.spot])
        or Vec3f(pos.x - centre.x, pos.y - centre.y, pos.z - centre.z):normalize()
    local any = Vec3f(self.rng:getUniformRange(-1, 1), self.rng:getUniformRange(-1, 1), self.rng:getUniformRange(-1, 1))
    local normal = cross(spotDir, any)
    if normal:length() < 1e-4 then normal = cross(spotDir, Vec3f(0, 1, 0)) end
    normal = normal:normalize()
    mining.axisU = spotDir
    mining.axisV = cross(normal, spotDir):normalize()
    local rockRadius = rockBody:getBoundingRadius()
    mining.radius = rockRadius + self.rng:getUniformRange(0, math.min(rockRadius * self.radiusSpread, self.mostSpread))
        + self.clearance + shipBody:getBoundingRadius() * self.shipRadii
    mining.direction = self.rng:getUniformRange(0, 1) < 0.5 and -1 or 1
    mining.speed = self.circleSpeed * self.rng:getUniformRange(1 - self.speedSpread, 1 + self.speedSpread)
    -- Start where the ship's direction from the rock falls on the circle.
    local rel = Vec3f(pos.x - centre.x, pos.y - centre.y, pos.z - centre.z)
    mining.angle = math.atan2(rel.x * mining.axisV.x + rel.y * mining.axisV.y + rel.z * mining.axisV.z,
        rel.x * mining.axisU.x + rel.y * mining.axisU.y + rel.z * mining.axisU.z)
    local start = self:circlePoint(mining, centre)
    local d = Vec3f(start.x - pos.x, start.y - pos.y, start.z - pos.z):length()
    mining.settleS = math.max(self.minSettleS, math.min(self.maxSettleS, d / self.settleSpeed))
    mining.charge, mining.recharging = 1, false
    mining.pointTimer = 0

    Nav.claim(ship)
    -- Kinematic and out of collisions: a ship circling just off a rock would make contacts with it.
    shipBody:setKinematic(true)
    shipBody:setCollidable(false)
    return true
end

---Has the captain's run just begun read its rock before the laser fires, by the same close scan as the
---player's (`Prospecting.scan`): a rock known by its signal alone may hold another ore than the captain came
---for, and then the run ends with nothing taken.
---@param ship Entity
---@param knower RockKnower
---@param wantedId integer The ore it came for
function MiningSystem:scanFirst(ship, knower, wantedId)
    local mining = ship:get(Economy.Mining)
    mining.scan, mining.knower, mining.wantedId = Prospecting.newScan(), knower, wantedId
end

---Steps the scan a run waits for: from near by with its nose on the rock, or, out of the scene, for the
---time that takes.
---@param ship Entity
---@param mining MiningComponent
---@param rock Entity
---@param dt number
---@param virtual boolean
---@return boolean reading The laser still waits, or the run has ended
function MiningSystem:updateScan(ship, mining, rock, dt, virtual)
    if virtual then
        mining.scan.held = mining.scan.held + dt
        if mining.scan.held >= Config.game.mining.prospect.scan.holdS then Prospecting.look(mining.knower, rock) end
    else
        Prospecting.scan(mining.scan, ship, mining.knower, dt, rock)
    end
    if RockKnowledge:levelOf(mining.knower, RockKnowledge.keyOf(rock)) < RockKnowledge.Level.Scanned then return true end
    mining.scan = nil
    if mining.itemId == mining.wantedId then return false end
    mining.otherOre = true
    self:stop(ship, mining)
    return true
end

---Fires the ship's mining laser by hand: a run that flies nothing and claims nothing, the laser
---along the ship's nose, which takes ore from whatever mineable rock it meets (`updateManualRun`),
---by the stats of the ship's `MiningLaserComponent`. It ends when the hold is full, or when it is
---finished (`finish`).
---@param ship Entity A ship with an inventory and a mining laser
---@param now number Simulated seconds
---@return boolean begun False when the ship mines already, or has no body or laser
function MiningSystem:beginManual(ship, now)
    if ship:get(Economy.Mining) or not bodyOf(ship) or not ship:get(Economy.MiningLaser) then return false end
    local mining = ship:add(Economy.Mining(0, 0, math.huge, math.huge))
    mining.manual = true
    mining.startedAt = now
    mining.charge, mining.recharging = 1, false
    return true
end

---Moves the run to the free spot that faces the ship most, giving up the one it held.
---@param ship Entity
---@param rock Entity
---@param rockBody RigidBody
---@param mining MiningComponent
---@param at Position
function MiningSystem:changeSpot(ship, rock, rockBody, mining, at)
    local users = self.spotUsers[rock.id] or {}
    self.spotUsers[rock.id] = users
    if mining.spot and users[mining.spot] == ship.id then users[mining.spot] = nil end
    mining.spot = self:pickSpot(rock, rockBody, at)
    if mining.spot then users[mining.spot] = ship.id end
end

---@param mining MiningComponent
---@param centre Position
---@return Position
function MiningSystem:circlePoint(mining, centre)
    local c, s = math.cos(mining.angle) * mining.radius, math.sin(mining.angle) * mining.radius
    local u, v = mining.axisU, mining.axisV
    return Position(centre.x + u.x * c + v.x * s, centre.y + u.y * c + v.y * s, centre.z + u.z * c + v.z * s)
end

---@param ship Entity
---@return MiningComponent|nil
function MiningSystem:runOf(ship)
    return ship:get(Economy.Mining)
end

---Takes the ship's run off it, ending it first if it hasn't ended.
---@param ship Entity
---@return integer taken Units the run took
function MiningSystem:finish(ship)
    local mining = ship:get(Economy.Mining)
    if not mining then return 0 end
    if not mining.done then self:stop(ship, mining) end
    local taken = mining.taken
    ship:remove(Economy.Mining)
    return taken
end

---Ends the run: the laser off, the spot given up, the body and controls given back.
---@param ship Entity
---@param mining MiningComponent
function MiningSystem:stop(ship, mining)
    self:laserOff(mining)
    if mining.emitter and Registry:hasEntity(mining.emitter) then Registry:destroyEntity(mining.emitter) end
    mining.emitter = nil
    mining.lasing = false
    mining.done = true
    ShipPower.report(ship, "mining-laser", 0)
    -- A laser fired by hand took nothing from the ship: its body and controls stay the player's.
    if mining.manual then return end
    local users = self.spotUsers[mining.rock]
    if users and mining.spot and users[mining.spot] == ship.id then users[mining.spot] = nil end
    local body = bodyOf(ship)
    if body then
        body:setKinematic(false)
        body:setCollidable(true)
    end
    Nav.unclaim(ship)

    local elapsed = require("Modules.Economy.Systems.MarketplaceSystem"):now() - (mining.startedAt or 0)
    -- Only runs flown in the scene teach the share: a virtual run takes ore at it.
    local laser = ship:get(Economy.MiningLaser)
    if laser and mining.startedAt and elapsed >= self.minObservedS and not mining.virtual then
        local share = mining.taken / elapsed / self:sustainedRate(laser)
        self.observedShare = self.observedWeight * share + (1 - self.observedWeight) * self.observedShare
    end
end

---Units of ore a second a ship's lasers take at best, held on a vein without a break: their rate, less
---the time their capacitor refills.
---@param laser MiningLaserComponent
---@return number
function MiningSystem:sustainedRate(laser)
    local burnS = laser:getBurnS()
    return laser:getRate() * laser:getCount() * burnS / (burnS + laser:getRechargeS())
end

---Units of ore a second a captain's run takes with these lasers on average, gliding to the rock and
---waiting for a spot to face the ship included: the share of `sustainedRate` that runs take, from an
---estimate on as they end.
---@param laser MiningLaserComponent
---@return number
function MiningSystem:expectedRate(laser)
    return self:sustainedRate(laser) * self.observedShare
end

---@param mining MiningComponent
function MiningSystem:laserOff(mining)
    if mining.beam and Registry:hasEntity(mining.beam) then Registry:destroyEntity(mining.beam) end
    mining.beam = nil
end

---@param dt number
function MiningSystem:update(dt)
    self.profiler:start()
    local runs = {}
    for ship, mining in Registry:view(Economy.Mining) do runs[#runs + 1] = { ship, mining } end
    for _, run in ipairs(runs) do
        local mining = run[2]
        if not mining.done then
            mining.working = false
            if mining.manual then self:updateManualRun(run[1], mining, dt) else self:updateRun(run[1], mining, dt) end
            ShipPower.report(run[1], "mining-laser", mining.working and not mining.done and 1 or 0)
        end
    end
    self.profiler:stop()
end

---@param t number
---@return number
local function smoothstep(t)
    t = math.max(0, math.min(1, t))
    return t * t * (3 - 2 * t)
end

-- The laser ----------------------------------------------------------------------------------------
-- One rule for every ship. Whoever flies it, a captain or the player, only holds the trigger and says
-- where the laser points: `power`, then `cut` where it meets a rock.

---Runs the laser's capacitor for `dt`: holding the trigger empties it, and once empty it refills in full
---before the laser fires again, slower when it is short of power.
---@param mining MiningComponent
---@param laser MiningLaserComponent
---@param trigger boolean Whether the trigger is held
---@param dt number
---@return boolean firing
function MiningSystem:power(mining, laser, trigger, dt)
    mining.working = trigger or mining.recharging
    if mining.recharging then
        mining.charge = math.min(1, mining.charge + dt * laser:getSupply() / laser:getRechargeS())
        if mining.charge < 1 then return false end
        mining.recharging = false
    end
    if not trigger then return false end
    mining.charge = math.max(0, mining.charge - dt / laser:getBurnS())
    -- The frame it runs out the laser is already off.
    if mining.charge <= 0 then mining.recharging = true end
    return not mining.recharging
end

---Takes ore for `dt` with the firing laser on the rock at `hit`: its rate, times its count, by how near a
---vein it hits (`veinShare`).
---@param ship Entity
---@param mining MiningComponent
---@param laser MiningLaserComponent
---@param rock Entity
---@param rockBody RigidBody
---@param nose Position
---@param hit Position
---@param dt number
function MiningSystem:cut(ship, mining, laser, rock, rockBody, nose, hit, dt)
    self:laserOn(ship, mining, nose, hit)
    mining.share = self:veinShare(rock, rockBody, hit)
    self:extract(ship, mining, rock:get(Economy.Quantity), laser:getRate() * laser:getCount() * mining.share * dt)
end

---Works the trigger, held on the circle while the spot faces the ship, and moves the laser on: to the spot
---that faces the ship then when the capacitor has refilled or the run's spot has turned away, and every few
---seconds of firing to another point near the spot.
---@param ship Entity
---@param mining MiningComponent
---@param laser MiningLaserComponent
---@param rock Entity
---@param rockBody RigidBody
---@param at Position The ship's
---@param ready boolean It is on its circle
---@param dt number
---@return Position|nil spotPoint Where it fires at; nil while it doesn't
function MiningSystem:aimLaser(ship, mining, laser, rock, rockBody, at, ready, dt)
    local spotPoint = ready and self:visibleSpot(rock, rockBody, mining, at) or nil
    if ready and not spotPoint and not mining.recharging then
        self:changeSpot(ship, rock, rockBody, mining, at)
        mining.pointTimer = 0
        spotPoint = self:visibleSpot(rock, rockBody, mining, at)
    end
    local wasRecharging = mining.recharging
    local firing = self:power(mining, laser, spotPoint ~= nil, dt)
    if wasRecharging and not mining.recharging then
        self:changeSpot(ship, rock, rockBody, mining, at)
        mining.pointTimer = 0
    end
    if not firing then return nil end
    mining.pointTimer = (mining.pointTimer or 0) - dt
    if mining.pointTimer <= 0 then
        mining.pointTimer = self.pointS * self.rng:getUniformRange(0.7, 1.3)
        local spread = self.pointSpread
        mining.pointOffset = Vec3f(self.rng:getUniformRange(-spread, spread),
            self.rng:getUniformRange(-spread, spread), self.rng:getUniformRange(-spread, spread))
        -- A new point is found on the surface again.
        mining.hitLocal = nil
    end
    return self:visibleSpot(rock, rockBody, mining, at)
end

---A captain's run: it flies the circle and works the laser as a player would, the trigger held while a
---spot faces the ship.
---@param ship Entity
---@param mining MiningComponent
---@param dt number
function MiningSystem:updateRun(ship, mining, dt)
    local rock = Registry:alive(mining.rock)
    local rockBody = rock and bodyOf(rock)
    local deposit = rock and rock:get(Economy.Quantity)
    local shipBody = bodyOf(ship)
    local laser = ship:get(Economy.MiningLaser)
    if not rockBody or not deposit or not shipBody or not laser then return self:stop(ship, mining) end

    -- A virtual ship (`DormantShipSystem`, out of the scene) takes ore at the rate runs take it, with
    -- no circle or laser; it glides onto its circle from where it is when it comes back.
    if require("Modules.Presence").DormantShips:isDormant(ship) then
        mining.virtual = true
        self:laserOff(mining)
        mining.from, mining.settle = shipBody:getPos(), 0
        mining.lasing = false
        if not (mining.scan and self:updateScan(ship, mining, rock, dt, true)) then
            mining.working = true
            self:extract(ship, mining, deposit, self:expectedRate(laser) * dt)
        end
        return self:checkEnd(ship, mining, deposit)
    end

    -- Fly: glide onto the circle, then round it.
    local centre = rockBody:getPos()
    mining.angle = mining.angle + mining.direction * mining.speed / mining.radius * dt
    local onCircle = self:circlePoint(mining, centre)
    mining.settle = math.min(1, mining.settle + dt / mining.settleS)
    local s = smoothstep(mining.settle)
    local from = mining.from
    local at = Position(from.x + (onCircle.x - from.x) * s, from.y + (onCircle.y - from.y) * s,
        from.z + (onCircle.z - from.z) * s)

    -- A rock not yet read: the nose on it, the laser waits.
    if mining.scan then
        self:updateScan(ship, mining, rock, dt, false)
        if mining.done then return end
    end
    local ready = s >= 1 and not mining.scan
    local spotPoint = self:aimLaser(ship, mining, laser, rock, rockBody, at, ready, dt)

    -- Aim at the spot when it faces the ship, else at the rock's centre; the nose follows the aim.
    local aim = spotPoint or mining.lastAim or centre
    if spotPoint then mining.lastAim = spotPoint end
    local toAim = Vec3f(aim.x - at.x, aim.y - at.y, aim.z - at.z):normalize()
    local facing = Quat.FromLook(toAim, mining.axisV)
    mining.facing = mining.facing and mining.facing:slerp(facing, math.min(1, dt * 2)) or facing
    shipBody:setKinematicTarget(at, s < 1 and mining.fromRot:slerp(mining.facing, s) or mining.facing)

    -- The laser, from the nose to where a ray toward the spot meets the rock. The ray is cast once a
    -- point; its hit is kept in the rock's frame and stays there until the laser moves on (a ray a frame
    -- for every miner is what mining cost most).
    local nose = self:nosePoint(shipBody, at, mining.facing)
    local hit = nil
    if spotPoint then
        if mining.hitLocal == nil then
            local surface = self:surfaceHit(nose, spotPoint, rockBody, shipBody)
            local inReach = surface and nose:distance(surface) <= laser:getRange()
            mining.hitLocal = inReach and self:toLocal(rockBody, surface) or false
        end
        hit = mining.hitLocal and self:toWorld(rockBody, mining.hitLocal) or nil
    end
    mining.lasing = hit ~= nil
    if hit then
        self:cut(ship, mining, laser, rock, rockBody, nose, hit, dt)
    else
        self:laserOff(mining)
    end
    self:checkEnd(ship, mining, deposit)
end

---The mineable rock (one with ore left) the segment from `from` to `to` meets first, and where it
---meets its surface; nil when it meets something else first, or nothing.
---@param from Position
---@param to Position
---@param shipBody RigidBody
---@return Position|nil hit
---@return Entity|nil rock
function MiningSystem:oreHit(from, to, shipBody)
    local world = physicsWorld()
    local hit = world and RaycastHelper:castSegment(world, from, to, { ignoreBody = shipBody })
    if not hit or not hit.position then return nil, nil end
    local p = hit.position
    -- The body met is a mineable rock's when the hit lies on its hull (handles of one body may differ).
    for rock, quantity in Registry:view(Economy.Quantity) do
        local rockBody = quantity:getQuantity() > 0 and rock:get(Economy.Yield) and bodyOf(rock)
        if rockBody then
            local c = rockBody:getPos()
            local dx, dy, dz = p.x - c.x, p.y - c.y, p.z - c.z
            if dx * dx + dy * dy + dz * dz <= (rockBody:getBoundingRadius() * 1.05) ^ 2 then
                return Position(p.x, p.y, p.z), rock
            end
        end
    end
    return nil, nil
end

---The share of its rate a laser takes where it hits the rock: all of it within
---`Config.game.mining.veinCos` of one of the deposit's veins (`YieldComponent:getSpots`), falling to
---`veinFloor` away from them, so aiming at a vein pays.
---@param rock Entity
---@param rockBody RigidBody
---@param hit Position
---@return number share 0 to 1
function MiningSystem:veinShare(rock, rockBody, hit)
    local cfg = Config.game.mining
    local spots = rock:get(Economy.Yield):getSpots()
    if #spots == 0 then return 1 end
    local c = rockBody:getPos()
    local out = Vec3f(hit.x - c.x, hit.y - c.y, hit.z - c.z):normalize()
    local best = -1
    for _, local3 in ipairs(spots) do
        local d = self:worldDirection(rockBody, local3)
        best = math.max(best, d.x * out.x + d.y * out.y + d.z * out.z)
    end
    local t = smoothstep((best - (2 * cfg.veinCos - 1)) / (1 - cfg.veinCos))
    return cfg.veinFloor + (1 - cfg.veinFloor) * t
end

---A laser fired by hand (`beginManual`): while the capacitor has charge it fires along the ship's
---nose as far as its reach, and takes ore from the mineable rock it meets, by how near a vein it
---hits (`veinShare`); an empty capacitor refills in full before it fires again. The run follows the
---rock the laser is on (`rock`, `itemId`: nothing while it is on none), and ends when the hold is full.
---@param ship Entity
---@param mining MiningComponent
---@param dt number
function MiningSystem:updateManualRun(ship, mining, dt)
    local shipBody, laser = bodyOf(ship), ship:get(Economy.MiningLaser)
    if not shipBody or not laser then return self:stop(ship, mining) end
    local firing = self:power(mining, laser, true, dt)
    local hit, rock = nil, nil
    local rot = shipBody:getRot()
    local nose = self:nosePoint(shipBody, shipBody:getPos(), rot)
    if firing then
        -- Where the player aims it (`PlayerAim`), else along the nose.
        local fwd, range = mining.aimDirection or rot:getForward(), laser:getRange()
        hit, rock = self:oreHit(nose, Position(nose.x + fwd.x * range, nose.y + fwd.y * range, nose.z + fwd.z * range), shipBody)
    end
    if rock and rock.id ~= mining.rock then
        -- Another rock: the laser starts on it afresh.
        self:laserOff(mining)
        mining.rock, mining.itemId, mining.extracted = rock.id, rock:get(Economy.Item):getItem(), 0
    end
    mining.lasing = hit ~= nil
    if not hit then
        mining.share = 0
        return self:laserOff(mining)
    end
    self:cut(ship, mining, laser, rock, bodyOf(rock), nose, hit, dt)
    if InventoryManager:getRoomFor(ship:get(Economy.Inventory), mining.itemId) <= 0 then self:stop(ship, mining) end
end

---Takes `amount` more ore from the rock into the hold, whole units at a time, within the deposit,
---the room and what the run asks for.
---@param ship Entity
---@param mining MiningComponent
---@param deposit QuantityComponent
---@param amount number
function MiningSystem:extract(ship, mining, deposit, amount)
    local inventory = ship:get(Economy.Inventory)
    local room = InventoryManager:getRoomFor(inventory, mining.itemId)
    mining.extracted = mining.extracted + amount
    local whole = math.min(math.floor(mining.extracted), deposit:getQuantity(), room, mining.quantity - mining.taken)
    if whole > 0 then
        deposit:setQuantity(deposit:getQuantity() - whole)
        InventoryManager:add(inventory, mining.itemId, whole)
        mining.taken = mining.taken + whole
        self.mined[mining.itemId] = (self.mined[mining.itemId] or 0) + whole
        mining.extracted = mining.extracted - whole
    end
end

---Ends the run when the hold is full, the run has what it asked for, the rock is empty or its time
---is up.
---@param ship Entity
---@param mining MiningComponent
---@param deposit QuantityComponent
function MiningSystem:checkEnd(ship, mining, deposit)
    if mining.done then return end
    local inventory = ship:get(Economy.Inventory)
    local full = InventoryManager:getRoomFor(inventory, mining.itemId) <= 0
    local now = require("Modules.Economy.Systems.MarketplaceSystem"):now()
    if full or mining.taken >= mining.quantity or deposit:getQuantity() <= 0 or now >= mining.untilTime then
        self:stop(ship, mining)
    end
end

---The point a little inside the rock along the run's spot, when the spot faces `from` enough for
---the laser to reach it; nil when it is round the far side.
---@param rock Entity
---@param rockBody RigidBody
---@param mining MiningComponent
---@param from Position
---@return Position|nil
function MiningSystem:visibleSpot(rock, rockBody, mining, from)
    local spots = rock:get(Economy.Yield) and rock:get(Economy.Yield):getSpots() or {}
    local local3 = mining.spot and spots[mining.spot]
    if not local3 then return nil end
    local centre, radius = rockBody:getPos(), rockBody:getBoundingRadius()
    local dir = self:worldDirection(rockBody, local3)
    local toShip = Vec3f(from.x - centre.x, from.y - centre.y, from.z - centre.z):normalize()
    if dir.x * toShip.x + dir.y * toShip.y + dir.z * toShip.z < self.minSpotCosine then return nil end
    -- Inside the hull: the ray toward it meets the surface on the way; the laser's own point is off the
    -- spot's line by its offset.
    local depth, off = radius * self.spotDepth, mining.pointOffset or Vec3f(0, 0, 0)
    return Position(centre.x + (dir.x + off.x) * depth, centre.y + (dir.y + off.y) * depth, centre.z + (dir.z + off.z) * depth)
end

---The ship's nose: ahead of its centre along where it faces, by most of its radius.
---@param shipBody RigidBody
---@param at Position
---@param facing Quat
---@return Position
function MiningSystem:nosePoint(shipBody, at, facing)
    local forward = facing:getForward()
    local reach = shipBody:getBoundingRadius() * 0.8
    return Position(at.x + forward.x * reach, at.y + forward.y * reach, at.z + forward.z * reach)
end

---Where the segment from the nose to `target` meets the rock's surface, or nil when it meets
---something else first or nothing.
---@param nose Position
---@param target Position
---@param rockBody RigidBody
---@param shipBody RigidBody
---@return Position|nil
function MiningSystem:surfaceHit(nose, target, rockBody, shipBody)
    local world = physicsWorld()
    if not world then return target end
    local hit = RaycastHelper:castSegment(world, nose, target, { ignoreBody = shipBody })
    if not hit or not hit.position then return nil end
    if hit.body ~= nil and hit.body ~= rockBody then
        -- A ray through the rock's own body: compare by position, the handles may differ.
        local c, p = rockBody:getPos(), hit.position
        local dx, dy, dz = p.x - c.x, p.y - c.y, p.z - c.z
        if math.sqrt(dx * dx + dy * dy + dz * dz) > rockBody:getBoundingRadius() * 1.05 then return nil end
    end
    return Position(hit.position.x, hit.position.y, hit.position.z)
end

---Points the laser from the nose to the hit, making it and its emitter when they are missing.
---@param ship Entity
---@param mining MiningComponent
---@param nose Position
---@param hit Position
function MiningSystem:laserOn(ship, mining, nose, hit)
    if not mining.emitter or not Registry:hasEntity(mining.emitter) then
        mining.emitter = Entity.Create("MiningLaserEmitter", PhysicsComponents.Transform())
    end
    mining.emitter:get(PhysicsComponents.Transform):setPos(nose)
    if not mining.beam or not Registry:hasEntity(mining.beam) then
        mining.beam = ConstructEntities.Beam(mining.rock, {}, {
            source = mining.emitter,
            target = Registry:alive(mining.rock),
            effect = MiningLaser.effect,
            visual = MiningLaser.effect.visual,
            targetPoint = hit,
            gunScale = GunSize.emitterOf(ship:get(PhysicsComponents.RigidBody):getRigidBody():getBoundingRadius()),
        })
    end
    local beam = mining.beam:get(ConstructComponents.Beam)
    beam.targetPoint, beam.baseTargetPoint = hit, hit
    -- The laser's light sits where it hits.
    mining.beam:get(PhysicsComponents.Transform):setPos(hit)
end

return MiningSystem()

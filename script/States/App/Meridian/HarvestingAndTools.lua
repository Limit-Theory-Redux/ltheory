-- Meridian domain controller: HarvestingAndTools
-- Attached onto the Meridian state table by script/States/App/Meridian.lua.

---@param MeridianClass Meridian
---@param D MeridianDeps
return function(MeridianClass, D)
    -- Declared here so the methods below extend the class
    ---@class Meridian
    local Meridian = MeridianClass
    local ShipVoice = D.ShipVoice
    local PhysicsComponents = D.PhysicsComponents
    local ConstructComponents = D.ConstructComponents
    local AsteroidFieldSystem = D.AsteroidFieldSystem
    local ActionBar = D.ActionBar
    local MiningBeam = D.MiningBeam
    local SalvageSites = D.SalvageSites
    local ResourceZones = D.ResourceZones
    local WeaponSystem = D.WeaponSystem
    local PlayerCargo = D.PlayerCargo
    local PlayerFleet = D.PlayerFleet
    local AbilitySystem = D.AbilitySystem
    local CameraManager = D.CameraManager
    local Moons = require("Modules.CelestialObjects.Managers.Moons")

--- How far off the crosshair a point is, as the angle (radians) between the
--- camera's view and the way to it; nil without a camera.
---@param p Position
---@return number|nil
local function offAim(p)
    local camEntity = CameraManager:getActiveCameraEntity()
    local camTransform = camEntity and camEntity:get(PhysicsComponents.Transform)
    if not camTransform then return nil end
    local cam = camTransform:getPos()
    local fwd = CameraManager:getViewRot():getForward()
    local rx, ry, rz = p.x - cam.x, p.y - cam.y, p.z - cam.z
    local len = math.sqrt(rx * rx + ry * ry + rz * rz)
    if len < 1e-6 then return 0 end
    return math.acos(math.max(-1, math.min(1, (rx * fwd.x + ry * fwd.y + rz * fwd.z) / len)))
end

-- A rock this close to the crosshair is the one being pointed at
local AIM_CONE = math.rad(20)

--- The rocks within the laser's reach (spawned asteroid infos), nearest first.
---@param reachScale number|nil
---@return table[] { info, d }
function Meridian:rocksInReach(reachScale)
    local out = {}
    local rbCmp = self.playerShip and self.playerShip:get(PhysicsComponents.RigidBody)
    local body = rbCmp and rbCmp:getRigidBody()
    if not body then return out end
    local pos = body:getPos()
    local range = Config.game.mining.playerRange * self:fitStat("scanRange", 1) * (reachScale or 1)
    for _, info in ipairs(AsteroidFieldSystem:getSpawnedEntities()) do
        if info.field and info.asteroid then
            local d = pos:distance(info.pos)
            if d <= self:rockRadius(info) + range then out[#out + 1] = { info = info, d = d } end
        end
    end
    table.sort(out, function(a, b) return a.d < b.d end)
    return out
end

--- Target the next rock in the laser's reach (Ctrl+Tab), nearest first,
--- round again after the farthest.
function Meridian:targetNextRock()
    if self.docked or not self.npcs or not self.npcs.mining then return end
    local rocks = {}
    for _, r in ipairs(self:rocksInReach()) do
        local rock = self.npcs.mining:trackAsteroid(r.info.field, r.info.asteroid,
            { x = r.info.pos.x, y = r.info.pos.y, z = r.info.pos.z })
        if rock.yield >= 1 then rocks[#rocks + 1] = r.info end
    end
    if #rocks == 0 then
        self:notify("No rock with ore left within the laser's reach.", { 0.75, 0.8, 0.85 })
        return
    end
    local current = self.rockTarget and self.rockTarget.entity
    local nextIdx = 1
    for i, info in ipairs(rocks) do
        if current and current:isValid() and info.entity.id == current.id then
            nextIdx = i % #rocks + 1
            break
        end
    end
    -- One rock at a time: the last one picked this way goes
    if current and current:isValid() and current.id ~= rocks[nextIdx].entity.id then
        self:releaseTarget(current, true)
    end
    self:targetRock(rocks[nextIdx].entity)
end

--- A moon as mineableRock describes a rock: its deposit (Moons.deposit),
--- known from the start (a moon's make-up is plain to see), mined from its
--- surface.
---@param moon Entity
---@return table|nil
function Meridian:moonInfo(moon)
    local rb = moon and moon:isValid() and moon:get(PhysicsComponents.RigidBody)
    local body = rb and rb:getRigidBody()
    if not body then return nil end
    local info = { entity = moon, pos = body:getPos(), radius = body:getBoundingRadius(), moon = true,
        rock = Moons.deposit(moon) }
    self:markSurveyed(info)
    return info
end

--- The moon whose surface is within the laser's reach, nearest first; nil
--- when there is none.
---@param reachScale number|nil
---@return table|nil
function Meridian:moonInReach(reachScale)
    local here = self:shipPosition()
    if not here then return nil end
    local range = Config.game.mining.playerRange * self:fitStat("scanRange", 1) * (reachScale or 1)
    local best, bestD
    for _, b in ipairs(self.travelBodies or {}) do
        if b.kind == "moon" then
            local info = self:moonInfo(b.entity)
            if info then
                local d = here:distance(info.pos) - info.radius
                if d <= range and (not bestD or d < bestD) then best, bestD = info, d end
            end
        end
    end
    return best
end

function Meridian:mineableRock(ignoreLaser, reachScale)
    if self.docked or not self.playerShip or not self.npcs or not self.npcs.mining then return nil end
    -- A rock is just a rock without something to cut it with
    if not ignoreLaser and not self:miningMount() then return nil end
    local rbCmp = self.playerShip:get(PhysicsComponents.RigidBody)
    local body = rbCmp and rbCmp:getRigidBody()
    if not body then return nil end
    -- In reach (a better sensor reaches further: Lodestar Scanner, Ship
    -- Sensor): the one under the crosshair, else the nearest
    local rocks = self:rocksInReach(reachScale)
    local best, bestAim
    for _, r in ipairs(rocks) do
        local aim = offAim(r.info.pos)
        if aim and aim <= AIM_CONE and (not bestAim or aim < bestAim) then
            best, bestAim = r.info, aim
        end
    end
    best = best or (rocks[1] and rocks[1].info)
    -- No rock near: a moon's surface, when the ship is down by one
    if not best then
        local moon = self:moonInReach(reachScale)
        if moon and moon.rock.yield >= 1 then return moon end
        return nil
    end
    local rock = self.npcs.mining:trackAsteroid(best.field, best.asteroid,
        { x = best.pos.x, y = best.pos.y, z = best.pos.z })
    if rock.yield < 1 then return nil end
    return {
        entity = best.entity, field = best.field, asteroid = best.asteroid,
        pos = best.pos, scale = best.scale, rock = rock,
    }
end

--- Mining (E held): a unit of ore a second or so out of the nearest rock and
--- into the hold, while the key is down and the rock is in reach. The same
--- yield the NPC miners take from (`MiningField`), so a stripped rock is
--- stripped for everyone.
---@param dt number
function Meridian:updateMining(dt)
    if not self:isTravelGame() then return end
    if self.docked or self.mapMode ~= 0 or self.jump then
        if self.miningJob then self:stopMining() end
        self.miningTarget, self.miningScan, self.miningNoLaserHint = nil, nil, false
        return
    end
    -- What is in reach, for the HUD: looking walks the spawned asteroids, so
    -- a few times a second, not once a frame
    self.miningScan = (self.miningScan or 0) - dt
    if self.miningScan <= 0 then
        self.miningScan = Config.game.mining.playerScanInterval
        if self:miningMount() then
            self.miningTarget = self:mineableRock()
            self.miningNoLaserHint = false
        else
            self.miningTarget = nil
            self.miningNoLaserHint = self:mineableRock(true) ~= nil
        end
    end

    -- Cool mining laser heat whenever not actively cutting
    if not self.miningJob then
        if (self.miningVentLeft or 0) > 0 then
            self.miningVentLeft = math.max(0, self.miningVentLeft - dt)
        end
        if (self.miningBeamHeat or 0) > 0 then
            self.miningBeamHeat = math.max(0, self.miningBeamHeat - 0.22 * dt)
        end
        return
    end
    local job = self.miningJob
    MiningBeam:update(dt)
    -- The laser has to still be there, and the rock still in reach with
    -- something left in it
    local def, _ = self:miningMount(job.mountId)
    if not def then
        self:stopMining("The mining laser is gone.")
        return
    end
    local info = job.rock
    if not info or not info.entity or not info.entity:isValid() or info.rock.yield < 1 then
        self:stopMining("Mining stopped: nothing left in the rock.")
        ShipVoice.play("asteroid_depleted")
        return
    end
    if not self:rockInReach(info) then
        self:stopMining("Mining stopped: the rock is out of the laser's reach.")
        return
    end
    local hold = PlayerCargo:get()
    if hold:getRoomFor(info.rock.itemId) < 1 then
        self:stopMining("Mining stopped: the hold is full.", { 1.0, 0.4, 0.3 })
        ShipVoice.play("cargo_full")
        return
    end

    -- Thermal sweet spot: 55%..85% heat grants +50% cutting speed; hitting 100% vents for 3s
    if (self.miningVentLeft or 0) > 0 then
        self.miningVentLeft = math.max(0, self.miningVentLeft - dt)
        self.miningBeamHeat = math.max(0.25, (self.miningBeamHeat or 1.0) - 0.25 * dt)
        return
    end
    self.miningBeamHeat = math.min(1.0, (self.miningBeamHeat or 0) + 0.085 * dt)
    if self.miningBeamHeat >= 1.0 then
        self.miningVentLeft = 3.0
        self:notify("Mining laser overheating — venting thermal coils (3s)", { 1.0, 0.65, 0.25 })
        return
    end
    local heatMult = (self.miningBeamHeat >= 0.55 and self.miningBeamHeat <= 0.85) and 1.5 or 1.0

    -- A cycle at a time: at the end of each the cut ore goes into the hold,
    -- and the next cycle starts on its own
    local cycle = self:miningCycle(def)
    job.progress = job.progress + dt * heatMult
    if job.progress < cycle then return end
    job.progress = 0
    local want = math.min(def.tool.units, math.floor(info.rock.yield), hold:getRoomFor(info.rock.itemId))
    local got = 0
    for _ = 1, want do
        if not self.npcs.mining:take(info.rock) then break end
        if PlayerCargo:add(info.rock.itemId, 1) < 1 then
            info.rock.yield = info.rock.yield + 1
            break
        end
        got = got + 1
    end
    if got > 0 then
        -- A unit in the hold is the rock identified, whatever the scanner said
        if not self:knowsRock(info) then self:markSurveyed(info) end
        require("Modules.Exploration.Managers.SystemSurveyLog"):recordResource(
            self.currentSystemId or 1, info.rock.itemId, "ore", got, self)
        require("Modules.Progression.ProfessionTracks"):addXp("prospector", got * 2, self)
        local Academy = require("Modules.Progression.Academy")
        Academy:note("mine", got)
        if info.moon then Academy:note("moon", got) end
        self:logMessage(string.format("Mined %d %s. Hold: %s.", got, info.rock.item, PlayerCargo:describeLoad()),
            { 0.5, 1.0, 0.7 })
    end
end

--- The mining laser on a mount (the given one, or the first), or nil.
---@param mountId string|nil
---@return FittingDefinition|nil def, string|nil mountId
function Meridian:miningMount(mountId)
    local loadout = self.playerShip and self.playerShip:isValid()
        and self.playerShip:get(ConstructComponents.Loadout)
    if not loadout then return nil end
    local ids = {}
    for id in pairs(loadout.weapons or {}) do ids[#ids + 1] = id end
    table.sort(ids)
    for _, id in ipairs(ids) do
        if not mountId or id == mountId then
            local def = loadout:getWeapon(id)
            if def and def.tool and def.tool.kind == "mining" then return def, id end
        end
    end
    return nil
end

--- How long a mining cycle takes with this laser and this fit.
---@param def FittingDefinition
---@return number seconds
--- The rarer the ore, the longer a cycle (OreData.cutTime: ores.toml
--- [rarity], Config.game.mining.rarity); the ore is the job's rock's unless
--- given.
---@param itemId integer|nil
function Meridian:miningCycle(def, itemId)
    local job = self.miningJob
    itemId = itemId or (job and job.rock and job.rock.rock and job.rock.rock.itemId)
    return def.tool.cycle / math.max(0.1, self:fitStat("miningRate", 1))
        * require("Shared.Data.OreData").cutTime(itemId)
end

--- Whether a rock is within the laser's reach of the ship.
---@param info table
---@return boolean
function Meridian:rockInReach(info)
    local rbCmp = self.playerShip and self.playerShip:get(PhysicsComponents.RigidBody)
    local body = rbCmp and rbCmp:getRigidBody()
    if not body or not info.pos then return false end
    -- A moon moves on its orbit: where it is now
    if info.moon and info.entity:isValid() then
        local mrb = info.entity:get(PhysicsComponents.RigidBody)
        local mbody = mrb and mrb:getRigidBody()
        if mbody then info.pos = mbody:getPos() end
    end
    local range = Config.game.mining.playerRange * self:fitStat("scanRange", 1)
    return body:getPos():distance(info.pos) <= self:rockRadius(info) + range * 1.05
end

--- How far a rock's surface reaches from its centre: the reach is measured
--- from there, so a big rock is mined from as far off its face as a small one.
---@param info table
---@return number
function Meridian:rockRadius(info)
    if info.moon then return info.radius or 0 end
    return (info.scale or 0) * (Config.game.mining.rockRadiusScale or 1.4)
end

--- The rock an asteroid entity is, as mineableRock describes it (nil if it
--- is not one of the spawned rocks).
---@param entity Entity
---@return table|nil
function Meridian:rockInfoFor(entity)
    if Moons.isMoon(entity) then return self:moonInfo(entity) end
    if not entity or not self.npcs or not self.npcs.mining then return nil end
    for _, info in ipairs(AsteroidFieldSystem:getSpawnedEntities()) do
        if info.entity and info.entity.id == entity.id and info.field and info.asteroid then
            local rock = self.npcs.mining:trackAsteroid(info.field, info.asteroid,
                { x = info.pos.x, y = info.pos.y, z = info.pos.z })
            return { entity = info.entity, field = info.field, asteroid = info.asteroid,
                     pos = info.pos, scale = info.scale, rock = rock }
        end
    end
    return nil
end

--- Target a rock for the mining laser (the overview's Target on an asteroid).
---@param entity Entity
---@param name string|nil
function Meridian:targetRock(entity, name)
    local info = self:rockInfoFor(entity)
    if not info then return end
    if not self:addTarget({ entity = entity, kind = "rock", rock = info,
        name = self:knowsRock(info) and info.rock.item or (name or "Rock") }) then return end
    self.rockTarget = info
    self:notify(string.format("Rock targeted: %s%s", self:knowsRock(info) and info.rock.item or (name or "an unsurveyed rock"),
        self:rockInReach(info) and "" or "  ·  out of the laser's reach"), { 0.8, 0.68, 0.52 })
end

--- The mining laser, on or off (its action bar slot). It mines the targeted
--- rock, or the nearest in reach (which it then targets).
---@param mountId string|nil the laser's mount (nil: the first mining laser)
function Meridian:toggleMining(mountId)
    if self.miningJob then
        self:stopMining("Mining stopped.")
        return
    end
    if self.docked then
        self:notify("Undock first.", { 1.0, 0.7, 0.3 })
        return
    end
    local def, laserMount = self:miningMount(mountId)
    if not def or not laserMount then return end
    mountId = laserMount
    ---@type table|nil
    local info = self.rockTarget
    if info and (not info.entity:isValid() or info.rock.yield < 1) then
        self:releaseTarget(info.entity, true)
        info = nil
    end
    -- The rock targeted for mining, if there is one (targets are only ever
    -- the player's choice); else the nearest in reach, untargeted
    if info and not self:rockInReach(info) then
        self:notify("The targeted rock is out of the laser's reach: approach it, or clear it from the targets to mine the nearest.",
            { 1.0, 0.7, 0.3 })
        return
    end
    info = info or self:mineableRock()
    if not info then
        self:notify("No rock in the mining laser's reach.", { 1.0, 0.7, 0.3 })
        return
    end
    if PlayerCargo:get():getRoomFor(info.rock.itemId) < 1 then
        self:alert("HOLD FULL", "The hold is full.", { 1.0, 0.4, 0.3 })
        ShipVoice.play("cargo_full")
        return
    end
    if self.salvageJob then self:stopSalvage() end
    self.miningJob = { mountId = mountId, rock = info, progress = 0 }
    MiningBeam:start(self.playerShip, info.entity, function()
        return self:mountPosition(mountId)
    end, "mining", info.moon)
    self:notify(string.format("Mining %s: a cycle every %.1fs",
        self:knowsRock(info) and info.rock.item or "an unsurveyed rock", self:miningCycle(def)),
        { 0.5, 1.0, 0.7 })
end

--- Where a mount on the player's ship is in the world now, or nil.
---@param mountId string|nil
---@return Position|nil
function Meridian:mountPosition(mountId)
    local mount = mountId and self.playerMounts and self.playerMounts[mountId]
    local rbCmp = self.playerShip and self.playerShip:isValid()
        and self.playerShip:get(PhysicsComponents.RigidBody)
    if not mount or not rbCmp or not rbCmp:getRigidBody() then return nil end
    local localPos = mount.bodyLocalPosition or mount.localPosition
    if not localPos then return nil end
    return rbCmp:toWorldScaled(localPos)
end

--- Stop the mining laser, with a word why (nil: say nothing).
---@param why string|nil
---@param color table|nil
function Meridian:stopMining(why, color)
    self.miningJob = nil
    MiningBeam:stop()
    if why then self:notify(why, color or { 0.75, 0.8, 0.85 }) end
end

------------------------------------------------------------------------------
-- Salvaging (Modules/Exploration/Managers/SalvageSites.lua)
------------------------------------------------------------------------------

--- The Tractor Beam Mk I on a mount (the given one, or the first), or nil.
---@param mountId string|nil
---@return FittingDefinition|nil def, string|nil mountId
function Meridian:salvageMount(mountId)
    local loadout = self.playerShip and self.playerShip:isValid()
        and self.playerShip:get(ConstructComponents.Loadout)
    if not loadout then return nil end
    local ids = {}
    for id in pairs(loadout.weapons or {}) do ids[#ids + 1] = id end
    table.sort(ids)
    for _, id in ipairs(ids) do
        if not mountId or id == mountId then
            local def = loadout:getWeapon(id)
            if def and def.tool and def.tool.kind == "salvage" then return def, id end
        end
    end
    return nil
end

--- How long one salvage cycle takes with this Tractor Beam Mk I and fit.
---@param def FittingDefinition
---@return number seconds
function Meridian:salvageCycle(def)
    return def.tool.cycle / math.max(0.1, self:fitStat("miningRate", 1))
end

--- Target a salvageable wreck/hulk (from Overview or world).
---@param entity Entity
---@param name string|nil
function Meridian:targetSalvage(entity, name)
    local hulk = SalvageSites:hulkInfoFor(entity)
    if not hulk then return end
    if not self:addTarget({ entity = entity, kind = "salvage", hulk = hulk,
        name = name or (hulk.site and hulk.site.archetypeLabel .. " Wreck" or "Salvage Hulk") }) then return end
    self.salvageTarget = hulk
    local inReach = SalvageSites:hulkInReach(self:shipPosition(), hulk, self:fitStat("scanRange", 1))
    self:notify(string.format("Wreck targeted: %s (%d charges)%s",
        name or "Salvage Hulk", hulk.charges, inReach and "" or "  ·  out of salvager reach"),
        { 0.30, 0.92, 0.85 })
end

--- Start or stop the Tractor Beam Mk I on the given mount (action bar slot).
---@param mountId string|nil
function Meridian:toggleSalvage(mountId)
    if self.salvageJob then
        self:stopSalvage("Salvaging stopped.")
        return
    end
    if self.docked then
        self:notify("Undock first.", { 1.0, 0.7, 0.3 })
        return
    end
    local def, beamMount = self:salvageMount(mountId)
    if not def then return end
    mountId = beamMount
    local shipPos = self:shipPosition()
    local scan = self:fitStat("scanRange", 1)

    ---@type SalvageHulk|nil
    local hulk = self.salvageTarget
    if hulk and (not hulk.entity or not hulk.entity:isValid() or hulk.charges < 1) then
        if hulk.entity then self:releaseTarget(hulk.entity, true) end
        self.salvageTarget = nil
        hulk = nil
    end
    if hulk and not SalvageSites:hulkInReach(shipPos, hulk, scan) then
        self:notify("Targeted wreck is out of salvager reach: approach closer.", { 1.0, 0.7, 0.3 })
        return
    end
    hulk = hulk or SalvageSites:nearestHulk(shipPos, scan)
    if not hulk then
        self:notify("No salvageable wreck in reach.", { 1.0, 0.7, 0.3 })
        return
    end
    if self.miningJob then self:stopMining() end
    self.salvageJob = { mountId = mountId, hulk = hulk, progress = 0 }
    MiningBeam:start(self.playerShip, hulk.entity, function()
        return self:mountPosition(mountId)
    end, "salvage")
    self:notify(string.format("Salvaging %s (%d charges left): a cycle every %.1fs",
        hulk.site and hulk.site.archetypeLabel or "Wreck", hulk.charges, self:salvageCycle(def)),
        { 0.30, 0.94, 0.86 })
end

--- Stop the Tractor Beam Mk I.
---@param why string|nil
---@param color table|nil
function Meridian:stopSalvage(why, color)
    self.salvageJob = nil
    MiningBeam:stop()
    if why then self:notify(why, color or { 0.75, 0.8, 0.85 }) end
end

--- Each frame: advance active Tractor Beam Mk I cycle and update SalvageSites.
---@param dt number
function Meridian:updateSalvage(dt)
    if not self:isTravelGame() then return end
    SalvageSites:update(self, dt)
    if self.docked or self.mapMode ~= 0 or self.jump then
        if self.salvageJob then self:stopSalvage() end
        return
    end
    local job = self.salvageJob
    if not job then return end
    MiningBeam:update(dt)
    local def = self:salvageMount(job.mountId)
    if not def then
        self:stopSalvage("The salvager beam is gone.")
        return
    end
    local hulk = job.hulk
    if not hulk or not hulk.entity or not hulk.entity:isValid() or hulk.charges < 1 then
        self:stopSalvage("Salvaging complete: wreck stripped clean.")
        return
    end
    if not SalvageSites:hulkInReach(self:shipPosition(), hulk, self:fitStat("scanRange", 1)) then
        self:stopSalvage("Salvaging stopped: wreck out of reach.")
        return
    end
    local cycle = self:salvageCycle(def)
    job.progress = job.progress + dt
    if job.progress < cycle then return end
    job.progress = 0
    SalvageSites:salvageCycle(self, hulk, def.tool.units or 1)
    if hulk.charges < 1 then
        self:stopSalvage("Wreck stripped clean.", { 0.45, 0.95, 0.65 })
    end
end

------------------------------------------------------------------------------
-- Gas Scooping & Cosmic Radiation Collection (ResourceZones.lua)
------------------------------------------------------------------------------

function Meridian:toolMountOfKind(kind, mountId)
    local loadout = self.playerShip and self.playerShip:isValid()
        and self.playerShip:get(ConstructComponents.Loadout)
    if not loadout then return nil end
    local ids = {}
    for id in pairs(loadout.weapons or {}) do ids[#ids + 1] = id end
    table.sort(ids)
    for _, id in ipairs(ids) do
        if not mountId or id == mountId then
            local def = loadout:getWeapon(id)
            if def and def.tool and def.tool.kind == kind then return def, id end
        end
    end
    return nil
end

function Meridian:toggleScoop(mountId)
    local def, id = self:toolMountOfKind("scoop", mountId)
    local label = (def and def.displayName) or "Nebula Siphon"
    if self.scoopJob then
        self:stopScoop(label .. " disengaged.")
        return
    end
    if self.docked then
        self:notify("Undock first.", { 1.0, 0.7, 0.3 })
        return
    end
    if not def then return end
    local zone = ResourceZones:activeGasZone(self:shipPosition())
    if not zone then
        self:notify("Fly into a gas cloud to run the " .. label .. ".", { 1.0, 0.7, 0.3 })
        return
    end
    self.scoopJob = { mountId = id, zone = zone, progress = 0, label = label }
    self:notify(string.format("%s active in %s (%s) - drift/orbit for faster intake.",
        label, zone.name, zone.primaryItem), zone.color)
end

function Meridian:stopScoop(why, color)
    self.scoopJob = nil
    if why then self:notify(why, color or { 0.75, 0.8, 0.85 }) end
end

function Meridian:toggleCollector(mountId)
    local def, id = self:toolMountOfKind("collector", mountId)
    local label = (def and def.displayName) or "Sunwell Collector"
    if self.collectorJob then
        self:stopCollector(label .. " disengaged.")
        return
    end
    if self.docked then
        self:notify("Undock first.", { 1.0, 0.7, 0.3 })
        return
    end
    if not def then return end
    local zone = ResourceZones:activeRadiationZone(self:shipPosition())
    if not zone then
        self:notify("Fly into a pulsar or radiation zone to run the " .. label .. ".", { 1.0, 0.7, 0.3 })
        return
    end
    self.collectorJob = { mountId = id, zone = zone, progress = 0, label = label }
    self:notify(string.format("%s running in %s: it wears down your shields.", label, zone.name), zone.color)
end

function Meridian:stopCollector(why, color)
    self.collectorJob = nil
    if why then self:notify(why, color or { 0.75, 0.8, 0.85 }) end
end

function Meridian:updateResourceHarvesting(dt)
    if not self:isTravelGame() then return end
    ResourceZones:update(self, dt)
    require("Modules.Exploration.Managers.UnstableAnomalies"):update(self, dt)
    -- Too close to the star burns
    require("Modules.Exploration.Managers.StarHazard"):update(self, dt)
    if self.docked or self.mapMode ~= 0 or self.jump then
        if self.scoopJob then self:stopScoop() end
        if self.collectorJob then self:stopCollector() end
        return
    end
    local shipPos = self:shipPosition()
    local rate = math.max(0.1, self:fitStat("miningRate", 1))

    -- Nebula Siphon job
    if self.scoopJob then
        local job = self.scoopJob
        local def = self:toolMountOfKind("scoop", job.mountId)
        local label = (def and def.displayName) or job.label or "Nebula Siphon"
        local zone = ResourceZones:activeGasZone(shipPos)
        if not def then
            self:stopScoop(label .. " removed.")
        elseif not zone then
            self:stopScoop(label .. " stopped: left gas cloud.")
        else
            job.zone = zone
            -- Flying/orbiting inside the cloud boosts ram-scoop intake speed
            local rbCmp = self.playerShip and self.playerShip:get(PhysicsComponents.RigidBody)
            local body = rbCmp and rbCmp:getRigidBody()
            local vel = body and body:getVelocity()
            local speed = vel and math.sqrt(vel.x * vel.x + vel.y * vel.y + vel.z * vel.z) or 0
            local moveBonus = require("Shared.Data.ExplorationData").zones().gas.moveSpeedBonus or 0.45
            local moveMult = 1 + math.min(1, speed / 0.12) * moveBonus
            local cycle = def.tool.cycle / (rate * moveMult)
            job.progress = job.progress + dt
            if job.progress >= cycle then
                job.progress = 0
                if not ResourceZones:scoopCycle(self, zone, def.tool.units or 2) or zone.remaining < 1 then
                    self:stopScoop(zone.remaining < 1 and "Gas cloud depleted." or nil)
                end
            end
        end
    end

    -- Sunwell Collector job
    if self.collectorJob then
        local job = self.collectorJob
        local def = self:toolMountOfKind("collector", job.mountId)
        local label = (def and def.displayName) or job.label or "Sunwell Collector"
        local zone, intensity = ResourceZones:activeRadiationZone(shipPos)
        if not def then
            self:stopCollector(label .. " removed.")
        elseif not zone then
            self:stopCollector(label .. " stopped: left radiation zone.")
        else
            job.zone = zone
            local cycle = def.tool.cycle / (rate * (0.75 + 0.25 * intensity))
            job.progress = job.progress + dt
            if job.progress >= cycle then
                job.progress = 0
                if not ResourceZones:collectCycle(self, zone, def.tool.units or 2, intensity) or zone.remaining < 1 then
                    self:stopCollector(zone.remaining < 1 and "Radiation anomaly subsided." or nil)
                end
            end
        end
    end
end

------------------------------------------------------------------------------
-- The action bar (Modules/Constructs/Managers/ActionBar.lua)
------------------------------------------------------------------------------

--- What the ship can do on command, in bar order: tools on mounts, then
--- active modules by slot.
---@return string[] refs
function Meridian:actionRefs()
    local refs = {}
    local loadout = self.playerShip and self.playerShip:isValid()
        and self.playerShip:get(ConstructComponents.Loadout)
    if not loadout then return refs end
    local mounts = {}
    for id in pairs(loadout.weapons or {}) do mounts[#mounts + 1] = id end
    table.sort(mounts)
    for _, id in ipairs(mounts) do
        local def = loadout:getWeapon(id)
        if def and def.tool then refs[#refs + 1] = ActionBar.mountRef(id) end
    end
    for slot = 1, loadout:getModuleSlots() do
        local def = loadout:getModule(slot)
        if def and def:isActive() then refs[#refs + 1] = ActionBar.moduleRef(slot) end
    end
    return refs
end

--- Keep the flown ship's bar in step with its fit (cheap: called each frame).
function Meridian:syncActionBar()
    local ship = PlayerFleet:active()
    if ship then ActionBar.sync(ship, self:actionRefs()) end
end

--- What is in a bar slot and what it is doing, for the HUD:
--- { ref, name, kind ("module"|"tool"), ready, active, progress (0..1),
---   remaining (s) } or nil for an empty slot.
---@param index integer
---@return table|nil
function Meridian:actionSlot(index)
    local ship = PlayerFleet:active()
    local ref = ship and ActionBar.of(ship)[index]
    if not ref then return nil end
    local loadout = self.playerShip and self.playerShip:isValid()
        and self.playerShip:get(ConstructComponents.Loadout)
    if not loadout then return nil end
    local kind, where = ActionBar.parse(ref)
    if kind == "mount" and type(where) == "string" then
        local def = loadout:getWeapon(where)
        if not def then return nil end
        if def.tool and def.tool.kind == "salvage" then
            local job = self.salvageJob
            local running = job ~= nil and job.mountId == where
            local cyc = self:salvageCycle(def)
            return {
                ref = ref, name = def.displayName, kind = "tool", ready = true, active = running,
                progress = running and math.min(1, job.progress / cyc) or 0,
                remaining = running and math.max(0, cyc - job.progress) or 0,
            }
        elseif def.tool and def.tool.kind == "scoop" then
            local job = self.scoopJob
            local running = job ~= nil and job.mountId == where
            local cyc = def.tool.cycle / math.max(0.1, self:fitStat("miningRate", 1))
            return {
                ref = ref, name = def.displayName, kind = "tool", ready = true, active = running,
                progress = running and math.min(1, job.progress / cyc) or 0,
                remaining = running and math.max(0, cyc - job.progress) or 0,
            }
        elseif def.tool and def.tool.kind == "collector" then
            local job = self.collectorJob
            local running = job ~= nil and job.mountId == where
            local cyc = def.tool.cycle / math.max(0.1, self:fitStat("miningRate", 1))
            return {
                ref = ref, name = def.displayName, kind = "tool", ready = true, active = running,
                progress = running and math.min(1, job.progress / cyc) or 0,
                remaining = running and math.max(0, cyc - job.progress) or 0,
            }
        end
        local job = self.miningJob
        local running = job ~= nil and job.mountId == where
        return {
            ref = ref, name = def.displayName, kind = "tool", ready = true, active = running,
            progress = running and math.min(1, job.progress / self:miningCycle(def)) or 0,
            remaining = running and math.max(0, self:miningCycle(def) - job.progress) or 0,
        }
    elseif kind == "module" and type(where) == "number" then
        local def = loadout:getModule(where)
        if not def then return nil end
        for _, row in ipairs(AbilitySystem:status(self.playerShip)) do
            if row.slot == where then
                local cooling = not row.ready and row.cooldown > 0
                return {
                    ref = ref, name = def.displayName, kind = "module", ready = row.ready,
                    active = row.active > 0,
                    progress = cooling and (1 - row.remaining / row.cooldown) or 0,
                    remaining = row.active > 0 and row.active or row.remaining,
                }
            end
        end
        return { ref = ref, name = def.displayName, kind = "module", ready = true, active = false,
                 progress = 0, remaining = 0 }
    end
    return nil
end

--- What to call a ship or station in the HUD: an NPC's label, a station's,
--- "you" for the player's ship.
---@param entity Entity|nil
---@return string
function Meridian:contactName(entity)
    if not entity then return "?" end
    if self.playerShip and entity.id == self.playerShip.id then return "you" end
    local record = self.npcs and self.npcs:recordOf(entity)
    if record and record.label then return record.label end
    local places = self.npcs and self.npcs.places
    for _, dock in ipairs(places and places.docks or {}) do
        if dock.entity and dock.entity.id == entity.id then return dock.label or "station" end
    end
    for _, entry in ipairs(self.targets or {}) do
        if entry.entity and entry.entity.id == entity.id and entry.name then return entry.name end
    end
    return "target"
end

--- The weapons in the ship's mounts and what each is doing, for the HUD's
--- weapon bar: { mountId, name, size, state, firing, progress (reload,
--- 0..1), remaining (s), target (name) }, in mount order.
---
--- state is one of "firing", "reloading", "ready", "aiming", "no sight",
--- "out of range", "no target", "holding" (weapons off, the trigger free).
---@return table[]
function Meridian:weaponMounts()
    local battery = self.playerBattery
    if not battery or not battery.mountIds then return {} end
    local loadout = self.playerShip and self.playerShip:isValid()
        and self.playerShip:get(ConstructComponents.Loadout)
    local beaming = {}
    for _, beam in ipairs(battery.beams or {}) do
        if beam.mountId then beaming[beam.mountId] = true end
    end
    local aiOn = battery.control and battery.control:isActive()
    local triggerHeld = battery.control and battery.control.triggerHeld
    local list = {}
    for _, mountId in ipairs(battery.mountIds) do
        local mount = battery.turretsById[mountId]
        local turret = mount and mount.component
        if turret then
            local def = loadout and loadout:getWeapon(mountId)
            local ok, resolved = pcall(WeaponSystem.resolveWeapon, WeaponSystem, turret)
            local weapon = ok and resolved or nil
            local cooldownMax = weapon and weapon.cooldown or 0
            local cooldown = turret.cooldown or 0
            local targetEntity = battery:getMountTarget(mountId)
            local firing = (turret.shotGlow or 0) > 0 or beaming[mountId] == true
            local state
            if firing then
                state = "firing"
            elseif cooldown > 0.05 then
                state = "reloading"
            elseif not targetEntity then
                state = "no target"
            elseif not aiOn and not triggerHeld then
                state = "holding"
            elseif turret.inRange == false then
                state = "out of range"
            elseif turret.hasLineOfSight == false then
                state = "no sight"
            elseif turret.ready == false then
                state = "aiming"
            else
                state = "ready"
            end
            local WeaponClassData = require("Shared.Data.WeaponClassData")
            local TurretHitModel = require("Modules.Constructs.Systems.TurretHitModel")
            local profile = weapon and WeaponClassData.forWeapon(weapon) or nil
            local evalTarget = targetEntity or self.target
            local rangeBand, hitPct, targetDist
            if evalTarget and evalTarget:isValid() and self.playerShip and self.playerShip:isValid() then
                local shipPos = self:shipPosition()
                local tRb = evalTarget:get(PhysicsComponents.RigidBody)
                local tBody = tRb and tRb:getRigidBody()
                local tPos = tBody and tBody:getPos()
                if shipPos and tPos then
                    local dx, dy, dz = tPos.x - shipPos.x, tPos.y - shipPos.y, tPos.z - shipPos.z
                    local d = math.sqrt(dx * dx + dy * dy + dz * dz)
                    targetDist = d
                    rangeBand = TurretHitModel.rangeBand(d, profile, weapon and weapon.range)
                    local ch = TurretHitModel.hitChance(self.playerShip, evalTarget, weapon and weapon.range, nil, profile)
                    hitPct = math.floor(ch * 100 + 0.5)
                end
            end
            list[#list + 1] = {
                mountId = mountId,
                name = def and def.name or (weapon and weapon.name) or mountId,
                size = weapon and weapon.mountSizeClass,
                classLabel = profile and profile.label or nil,
                classKey = profile and profile.key or nil,
                rangeBand = rangeBand,
                hitPct = hitPct,
                distance = targetDist,
                optimal = profile and profile.optimal or (weapon and weapon.range) or nil,
                falloff = profile and profile.falloff or 0,
                maxRange = weapon and weapon.range or nil,
                state = state,
                firing = firing,
                glow = turret.shotGlow or 0,
                progress = cooldownMax > 0 and math.max(0, math.min(1, 1 - cooldown / cooldownMax)) or 1,
                remaining = cooldown,
                target = targetEntity and self:contactName(targetEntity) or nil,
                hostile = targetEntity ~= nil,
            }
        end
    end
    return list
end

--- A hit for the battle text: the player's weapons' hits on others, others'
--- on the player, and kills either way. Hits from one weapon on one target
--- in quick succession (a beam's ticks, a burst) are added up into one line.
---@param event table CombatLog's
function Meridian:battleText(event)
    local ship = self.playerShip
    if not ship or not event.target then return end
    local outgoing = event.attacker and event.attacker.id == ship.id
    local incoming = event.target.id == ship.id
    if not outgoing and not incoming then return end
    self.battleLog = self.battleLog or {}
    local now = self.simTime or 0
    local weaponName = event.weapon
    if outgoing and event.mountId then
        local loadout = ship:get(ConstructComponents.Loadout)
        local def = loadout and loadout:getWeapon(event.mountId)
        weaponName = def and def.name or weaponName
    end
    local who = outgoing and self:contactName(event.target) or self:contactName(event.attacker)
    local key = string.format("%s|%s|%s", outgoing and "out" or "in",
        tostring(event.mountId or weaponName), who)
    local entry
    for i = #self.battleLog, 1, -1 do
        local e = self.battleLog[i]
        if e.key == key and now - e.updated < 0.6 and not e.killed then entry = e break end
    end
    if not entry then
        entry = { key = key, born = now, damage = 0, hull = 0, hits = 0,
                  outgoing = outgoing, weapon = weaponName or "weapon", who = who }
        table.insert(self.battleLog, entry)
        if #self.battleLog > 24 then table.remove(self.battleLog, 1) end
    end
    entry.updated = now
    entry.damage = entry.damage + (event.damage or 0)
    entry.hull = entry.hull + (event.hullDamage or 0)
    entry.hits = entry.hits + 1
    if event.killed then
        entry.killed = true
        table.insert(self.battleLog, {
            key = key .. "|kill", born = now, updated = now, kill = true, outgoing = outgoing,
            weapon = weaponName or "weapon", who = who, damage = 0, hull = 0, hits = 0,
        })
    end
end

--- Use what is in a bar slot (its number key, or a click on it).
---@param index integer
function Meridian:useAction(index)
    local ship = PlayerFleet:active()
    local ref = ship and ActionBar.of(ship)[index]
    if not ref then
        self:notify(string.format("Slot %d of the action bar is empty.", index), { 0.7, 0.7, 0.7 })
        return
    end
    local kind, where = ActionBar.parse(ref)
    if kind == "mount" and type(where) == "string" then
        local loadout = self.playerShip and self.playerShip:isValid()
            and self.playerShip:get(ConstructComponents.Loadout)
        local def = loadout and loadout:getWeapon(where)
        if def and def.tool and def.tool.kind == "salvage" then
            self:toggleSalvage(where)
        elseif def and def.tool and def.tool.kind == "scoop" then
            self:toggleScoop(where)
        elseif def and def.tool and def.tool.kind == "collector" then
            self:toggleCollector(where)
        else
            self:toggleMining(where)
        end
    elseif kind == "module" and type(where) == "number" then
        self:fireModule(where)
    end
end

--- Drag one bar slot onto another (the HUD's action bar).
---@param from integer
---@param to integer
function Meridian:moveAction(from, to)
    local ship = PlayerFleet:active()
    if ship then ActionBar.move(ship, from, to) end
end

--- What the pilots can see of the player's ship: nothing while it is docked,
--- a fraction of their range while it is cloaked.
end

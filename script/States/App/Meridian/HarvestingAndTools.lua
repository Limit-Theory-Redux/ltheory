-- Meridian domain controller: HarvestingAndTools
-- Attached onto the Meridian state table by script/States/App/Meridian.lua.

---@param MeridianClass Meridian
---@param D MeridianDeps
return function(MeridianClass, D)
    -- Declared here so the methods below extend the class
    ---@class (exact) Meridian
    local Meridian = MeridianClass
    local Sfx = D.Sfx
    local FeedbackCue = D.FeedbackCue
    local ShipVoice = D.ShipVoice
    local PhysicsComponents = D.PhysicsComponents
    local ConstructComponents = D.ConstructComponents
    local AsteroidFieldSystem = D.AsteroidFieldSystem
    local ActionBar = D.ActionBar
    local MiningBeam = D.MiningBeam
    local SalvageSites = D.SalvageSites
    local ResourceZones = D.ResourceZones
    local Rifts = require("Modules.Exploration.Managers.Rifts")
    local WeaponSystem = D.WeaponSystem
    local PlayerCargo = D.PlayerCargo
    local PlayerFleet = D.PlayerFleet
    local AbilitySystem = D.AbilitySystem
    local CameraManager = D.CameraManager
    local ShipFlightSystem = D.ShipFlightSystem
    local Moons = require("Modules.CelestialObjects.Managers.Moons")
    local Planets = require("Modules.CelestialObjects.Managers.Planets")
    local MiningField = require("Modules.NPC.Managers.MiningField")
    local Hulls = require("Shared.Registries.Hulls")
    local Units = require("Shared.Units")
    local Copy = require("Shared.Copy")
    local StateMachine = require("Shared.Helpers.StateMachine")
    local ShipModels = require("Shared.Gen.Models.ShipModels")
    local WeaponClassData = require("Shared.Data.WeaponClassData")
    local TurretHitModel = require("Modules.Constructs.Systems.TurretHitModel")
    local LineIcon = require("UI.HmGui.Components.LineIcon")
    local LunarOps = D.LunarOps
    local NpcSystem = D.NpcSystem or require("Modules.NPC.NpcLifecycle")
    local EconomyComponents = D.EconomyComponents
    local StationTradeSystem = D.StationTradeSystem
    local PlayerStations = D.PlayerStations
    local SystemOverview = D.SystemOverview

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

---@class (exact) MineableRockInfo
---@field entity? Entity
---@field pos? Position
---@field scale? number
---@field radius? number
---@field field? unknown
---@field asteroid? BeltAsteroidRecord
---@field moon? boolean
---@field planet? boolean
---@field lance? "moon"|"planet"
---@field rock MiningRock

---@enum HarvestState
local HarvestState = {
    Idle            = "idle",
    Mining          = "mining",
    Carving         = "carving",
    LanceDeploy     = "lance_deploy",
    LanceFiring     = "lance_firing",
    LanceRelease    = "lance_release",
    SalvageWreck    = "salvage_wreck",
    SalvageCanister = "salvage_canister",
    Scoop           = "scoop",
    Collector       = "collector",
    Harrow          = "harrow",
}

local HARVEST_TRANSITIONS = {
    [HarvestState.Idle] = {
        [HarvestState.Mining]          = true,
        [HarvestState.Carving]         = true,
        [HarvestState.LanceDeploy]     = true,
        [HarvestState.SalvageWreck]    = true,
        [HarvestState.SalvageCanister] = true,
        [HarvestState.Scoop]           = true,
        [HarvestState.Collector]       = true,
        [HarvestState.Harrow]          = true,
    },
    [HarvestState.Mining]          = { [HarvestState.Idle] = true },
    [HarvestState.Carving]         = { [HarvestState.Idle] = true },
    [HarvestState.LanceDeploy]     = { [HarvestState.LanceFiring] = true, [HarvestState.LanceRelease] = true, [HarvestState.Idle] = true },
    [HarvestState.LanceFiring]     = { [HarvestState.LanceRelease] = true, [HarvestState.Idle] = true },
    [HarvestState.LanceRelease]    = { [HarvestState.Idle] = true, [HarvestState.LanceDeploy] = true },
    [HarvestState.SalvageWreck]    = { [HarvestState.Idle] = true },
    [HarvestState.SalvageCanister] = { [HarvestState.Idle] = true },
    [HarvestState.Scoop]           = { [HarvestState.Idle] = true },
    [HarvestState.Collector]       = { [HarvestState.Idle] = true },
    [HarvestState.Harrow]          = { [HarvestState.Idle] = true },
}

---@class (exact) HarvestJob
---@field mountId? string
---@field progress? number
---@field gained? number
---@field rock? MineableRockInfo
---@field deploy? number
---@field releaseLeft? number
---@field carveStage? integer
---@field kitItemId? integer
---@field carvePos? Position|NpcPoint
---@field hulk? SalvageHulk
---@field canister? LootCanister
---@field zone? ResourceZone
---@field reverse? boolean a harrow run in reverse, closing the rift
---@field label? string
---@field cycle? number

---@class (exact) StopHarvestingOpts
---@field force? boolean
---@field why? string|nil
---@field color? ColorLike|nil

---@param self Meridian
---@return StateMachine
local function harvestFsm(self)
    if not self._harvestFsm then
        self._harvestFsm = StateMachine.new("Harvesting", HarvestState.Idle, HARVEST_TRANSITIONS)
    end
    return self._harvestFsm
end

--- Current harvesting state machine state.
---@return HarvestState
function Meridian:harvestState()
    return harvestFsm(self):get()
end

--- Active harvesting job payload, or nil when idle.
---@return HarvestJob|nil
function Meridian:activeHarvestJob()
    return self._harvestJob
end

--- Whether a mining laser, cavern bore, or lunar/planetary lance is currently active.
---@return boolean
function Meridian:isMining()
    local state = self:harvestState()
    return state == HarvestState.Mining
        or state == HarvestState.Carving
        or state == HarvestState.LanceDeploy
        or state == HarvestState.LanceFiring
end

--- Whether a salvage tractor beam (wreck or canister) is currently active.
---@return boolean
function Meridian:isSalvaging()
    local state = self:harvestState()
    return state == HarvestState.SalvageWreck
        or state == HarvestState.SalvageCanister
end

--- Whether a Nebula Siphon is currently active.
---@return boolean
function Meridian:isScooping()
    return self:harvestState() == HarvestState.Scoop
end

--- Whether a Sunwell Collector is currently active.
---@return boolean
function Meridian:isCollecting()
    return self:harvestState() == HarvestState.Collector
end

--- Active Rift Harrow job payload, or nil when none runs.
---@return HarvestJob|nil
function Meridian:harrowJobInfo()
    return self:harvestState() == HarvestState.Harrow and self._harvestJob or nil
end

--- Active mining/carving/lance job payload, or nil when not mining.
---@return HarvestJob|nil
function Meridian:miningJobInfo()
    return self:isMining() and self._harvestJob or nil
end

--- Active salvage/tractor job payload, or nil when not salvaging.
---@return HarvestJob|nil
function Meridian:salvageJobInfo()
    return self:isSalvaging() and self._harvestJob or nil
end

--- Active Nebula Siphon job payload, or nil when not scooping.
---@return HarvestJob|nil
function Meridian:scoopJobInfo()
    return self:isScooping() and self._harvestJob or nil
end

--- Active Sunwell Collector job payload, or nil when not collecting.
---@return HarvestJob|nil
function Meridian:collectorJobInfo()
    return self:isCollecting() and self._harvestJob or nil
end

--- Whether harvesting must abort right now (docked, map open, jumping,
--- departing into a jump, or dead).
---@return boolean
function Meridian:shouldAbortHarvesting()
    return self.docked ~= nil
        or self:isMapOpen()
        or self.jump ~= nil
        or self.jumpDepart ~= nil
        or self.playerDead ~= nil
end

--- Stop any active harvesting tool and transition into `state` with `job`.
--- Returns false if the ship is still waiting for a lance anchor to release.
---@param state HarvestState
---@param job HarvestJob
---@param why string
---@return boolean
function Meridian:beginHarvestState(state, job, why)
    local fsm = harvestFsm(self)
    local current = fsm:get()
    if current ~= HarvestState.Idle
        and not (current == HarvestState.LanceRelease and state == HarvestState.LanceDeploy) then
        self:stopAllHarvesting()
        current = fsm:get()
    end
    if current == HarvestState.LanceRelease and state ~= HarvestState.LanceDeploy then
        self:blocked("Wait for the lance anchor to release.")
        return false
    end
    if not fsm:to(state, why) then
        return false
    end
    self._harvestJob = job
    return true
end

--- Unified teardown entry point for all harvesting tools.
--- Voluntary stops during an active lance enter `lance_release` for
--- `Config.game.moons.releaseSeconds`; forced stops (`force = true`) skip
--- `lance_release`, clear `player:setFacing(nil)` immediately, transition
--- straight to `idle`, and suppress stop notifications.
---@param opts StopHarvestingOpts|nil
function Meridian:stopAllHarvesting(opts)
    local force = opts ~= nil and opts.force == true
    local why = not force and opts and opts.why or nil
    local color = opts and opts.color or nil
    local fsm = harvestFsm(self)
    local state = fsm:get()

    MiningBeam:stop()

    if force then
        if self.player then self.player:setFacing(nil) end
        self._harvestJob = nil
        if state ~= HarvestState.Idle then
            fsm:to(HarvestState.Idle, "forced stop")
        end
        return
    end

    if state == HarvestState.LanceDeploy or state == HarvestState.LanceFiring then
        -- The anchor takes a moment to let go (updateLanceRelease)
        local secs = Config.game.moons.releaseSeconds
        self._harvestJob = { releaseLeft = secs }
        fsm:to(HarvestState.LanceRelease, why or "lance stopped")
        if why then
            why = string.format("%s Releasing the anchor (%ds).", why, math.floor(secs + 0.5))
            self:notify(why, color or { 0.75, 0.8, 0.85 })
        end
        return
    end

    if state == HarvestState.LanceRelease then
        return
    end

    self._harvestJob = nil
    if state ~= HarvestState.Idle then
        fsm:to(HarvestState.Idle, why or "stopped")
    end
    if why then self:notify(why, color or { 0.75, 0.8, 0.85 }) end
end

--- The rocks within the laser's reach (spawned asteroid infos), nearest first.
---@param reachScale number|nil
---@return { info: SpawnedAsteroidEntry, d: number }[]
function Meridian:rocksInReach(reachScale)
    ---@type { info: SpawnedAsteroidEntry, d: number }[]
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
    ---@type SpawnedAsteroidEntry[]
    local rocks = {}
    for _, r in ipairs(self:rocksInReach()) do
        local rock = self.npcs.mining:trackAsteroid(r.info.field, r.info.asteroid,
            { x = r.info.pos.x, y = r.info.pos.y, z = r.info.pos.z })
        if rock.yield >= 1 then rocks[#rocks + 1] = r.info end
    end
    if #rocks == 0 then
        self:blocked("No rock with ore left within the laser's reach.")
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
--- known from the start (a moon's make-up is plain to see), cut at its
--- surface by a Lunar Lance.
---@param moon Entity
---@return MineableRockInfo|nil
function Meridian:moonInfo(moon)
    local rb = moon and moon:isValid() and moon:get(PhysicsComponents.RigidBody)
    local body = rb and rb:getRigidBody()
    if not body then return nil end
    local info = { entity = moon, pos = body:getPos(), radius = body:getBoundingRadius(), moon = true,
        lance = "moon", rock = Moons.deposit(moon) }
    self:markSurveyed(info)
    return info
end

--- A planet as mineableRock describes a rock: its deposit (Planets.deposit),
--- known from the start, cut from orbit by a Planetary Lance. Nil for a
--- planet with no type.
---@param planet Entity
---@return MineableRockInfo|nil
function Meridian:planetInfo(planet)
    local rb = planet and planet:isValid() and planet:get(PhysicsComponents.RigidBody)
    local body = rb and rb:getRigidBody()
    local rock = body and Planets.deposit(planet)
    if not body or not rock then return nil end
    local info = { entity = planet, pos = body:getPos(), radius = body:getBoundingRadius(), planet = true,
        lance = "planet", rock = rock }
    self:markSurveyed(info)
    return info
end

--- The planet whose surface is within a Planetary Lance's reach, nearest
--- first; nil when there is none.
---@param reachScale number|nil
---@return MineableRockInfo|nil
function Meridian:planetInReach(reachScale)
    local here = self:shipPosition()
    if not here then return nil end
    local range = self:miningReach("planet") * (reachScale or 1)
    ---@type MineableRockInfo|nil
    local best
    ---@type number|nil
    local bestD
    for _, b in ipairs(self.travelBodies or {}) do
        if b.kind == "planet" then
            local info = self:planetInfo(b.entity)
            if info then
                local d = here:distance(info.pos) - info.radius
                if d <= range and (not bestD or d < bestD) then best, bestD = info, d end
            end
        end
    end
    return best
end

--- The moon whose surface is within a Lunar Lance's reach, nearest first;
--- nil when there is none.
---@param reachScale number|nil
---@return MineableRockInfo|nil
function Meridian:moonInReach(reachScale)
    local here = self:shipPosition()
    if not here then return nil end
    local range = self:miningReach("moon") * (reachScale or 1)
    ---@type MineableRockInfo|nil
    local best
    ---@type number|nil
    local bestD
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

---@param ignoreLaser boolean?
---@param reachScale number?
function Meridian:mineableRock(ignoreLaser, reachScale)
    if self.docked or not self.playerShip or not self.npcs or not self.npcs.mining then return nil end
    -- A rock is just a rock without something to cut it with
    if not ignoreLaser and not self:miningMount(nil, "mining") then return nil end
    local rbCmp = self.playerShip:get(PhysicsComponents.RigidBody)
    local body = rbCmp and rbCmp:getRigidBody()
    if not body then return nil end
    -- In reach (a better sensor reaches further: Lodestar Scanner, Ship
    -- Sensor): the one under the crosshair, else the nearest
    local rocks = self:rocksInReach(reachScale)
    ---@type SpawnedAsteroidEntry|nil
    local best
    ---@type number|nil
    local bestAim
    for _, r in ipairs(rocks) do
        local aim = offAim(r.info.pos)
        if aim and aim <= AIM_CONE and (not bestAim or aim < bestAim) then
            best, bestAim = r.info, aim
        end
    end
    best = best or (rocks[1] and rocks[1].info)
    -- No rock near: a moon's or a planet's surface, for a survey (a laser
    -- cannot cut one)
    if not best then
        local surface = ignoreLaser and (self:moonInReach(reachScale) or self:planetInReach(reachScale))
        if surface and surface.rock.yield >= 1 then return surface end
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
    if self:shouldAbortHarvesting() then
        local force = self.playerDead ~= nil or self.jump ~= nil or self.jumpDepart ~= nil or self.docked ~= nil
        self:stopAllHarvesting(force and { force = true } or nil)
        self:updateLanceRelease(dt)
        self.miningTarget, self.miningScan = nil, nil
        return
    end
    self:updateLanceRelease(dt)
    -- What is in reach, for the HUD: looking walks the spawned asteroids, so
    -- a few times a second, not once a frame
    self.miningScan = (self.miningScan or 0) - dt
    if self.miningScan <= 0 then
        self.miningScan = Config.game.mining.playerScanInterval
        self.miningTarget = self:miningMount(nil, "mining") and self:mineableRock()
            or self:miningMount(nil, "planet") and (self:planetInReach() or self:moonInReach())
            or self:miningMount(nil, "moon") and self:moonInReach() or nil
    end

    local state = self:harvestState()
    if state ~= HarvestState.Mining
        and state ~= HarvestState.Carving
        and state ~= HarvestState.LanceDeploy
        and state ~= HarvestState.LanceFiring then
        return
    end
    local job = self._harvestJob
    if not job then return end
    local isLance = state == HarvestState.LanceDeploy or state == HarvestState.LanceFiring
    local isCarve = state == HarvestState.Carving
    MiningBeam:update(dt)
    -- The lance holds the ship where it anchored: no drifting off the line
    if isLance then self:holdAnchor() end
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
        self:stopMining(info.lance and string.format("Lance stopped: the %s has moved out of reach.", info.lance)
            or "Mining stopped: the rock is out of the laser's reach.")
        return
    end
    local hold = PlayerCargo:get()
    if not isCarve and hold:getRoomFor(info.rock.itemId) < 1 then
        self:stopMining("Mining stopped: the hold is full.", { 1.0, 0.4, 0.3 })
        ShipVoice.play("cargo_full")
        return
    end

    -- Anchoring and charging: the beam comes on when that is done
    if state == HarvestState.LanceDeploy then
        local deploy = (job.deploy or 0) - dt
        job.deploy = deploy
        if deploy <= 0 then
            harvestFsm(self):to(HarvestState.LanceFiring, "lance deploy complete")
            MiningBeam:start(self.playerShip, info.entity, function()
                return self:bowMuzzle() or self:mountPosition(job.mountId)
            end, "lance", true)
        end
        return
    end

    -- Cavern Bore: structural plasma-arc excavation of a belt asteroid into a player Asteroid Hideout
    local cycle = self:miningCycle(def)
    local progress = (job.progress or 0) + dt
    job.progress = progress
    if isCarve then
        local frac = math.min(1, progress / math.max(cycle, 0.1))
        local stage = math.floor(frac * 4)
        if stage > (job.carveStage or 0) and stage < 4 then
            job.carveStage = stage
            if info.field and info.asteroid then
                -- Trigger visible rock-chip ejection and crevice crack glow while boring
                local origYield = info.rock.yield
                info.rock.yield = math.max(1, math.floor(origYield * (1 - stage * 0.2)))
                AsteroidFieldSystem:onAsteroidMined(info.field, info.asteroid, info.entity, self:shipPosition())
                info.rock.yield = origYield
            end
            self:notify(string.format("Cavern Bore: excavating interior tunnel — %d%%", stage * 25),
                { 1.0, 0.72, 0.32 })
        end
        if progress >= cycle then
            self:completeCarveHideout(job)
        end
        return
    end

    -- A cycle at a time: at the end of each the cut ore goes into the hold,
    -- and the next cycle starts on its own
    if progress < cycle then return end
    job.progress = 0
    ---@type integer
    local want = math.min(def.tool.units or 1, math.floor(info.rock.yield), hold:getRoomFor(info.rock.itemId))
    local got = 0
    for _ = 1, want do
        if not self.npcs.mining:take(info.rock) then break end
        if PlayerCargo:add(info.rock.itemId, 1) < 1 then
            info.rock.yield = info.rock.yield + 1
            MiningField.note(info.rock)
            break
        end
        got = got + 1
    end
    if got > 0 then
        FeedbackCue.emit("harvest_cycle")
        -- Immediate fracture / shrink check on the mined asteroid
        if not info.moon and info.field and info.asteroid then
            AsteroidFieldSystem:onAsteroidMined(info.field, info.asteroid, info.entity, self:shipPosition())
            info.scale = info.asteroid.scale * (info.asteroid.mineScale or 1.0)
        end
        -- A unit in the hold is the rock identified, whatever the scanner said
        if not self:knowsRock(info) then self:markSurveyed(info) end
        require("Modules.Exploration.Managers.SystemSurveyLog"):recordResource(
            self.currentSystemId or 1, info.rock.itemId, "ore", got, self)
        require("Modules.Progression.ProfessionTracks"):addXp("prospector", got * 2, self)
        local Academy = require("Modules.Progression.Academy")
        Academy:note("mine", got)
        if info.moon then Academy:note("moon", got) end
        -- What came up shows on the harvest readout (HarvestReadout), not the log
        job.gained = (job.gained or 0) + (got --[[@as number]])
        if not info.moon and info.rock.yield < 1 then
            self:stopMining("Asteroid shattered — ore deposit depleted.")
            ShipVoice.play("asteroid_depleted")
        end
    end
end

--- The mining tool on a mount (the given one, or the first), or nil: a
--- mining laser (kind "mining"), a Lunar Lance ("moon") or a Planetary Lance
--- ("planet"); any when no kind is given.
---@param mountId string|nil
---@param kind "mining"|"moon"|"planet"|"carve"|nil
---@return FittingDefinition|nil def, string|nil mountId
function Meridian:miningMount(mountId, kind)
    local loadout = self.playerShip and self.playerShip:isValid()
        and self.playerShip:get(ConstructComponents.Loadout)
    if not loadout then return nil end
    ---@type string[]
    local ids = {}
    for id in pairs(loadout.weapons or {}) do ids[#ids + 1] = id end
    table.sort(ids)
    for _, id in ipairs(ids) do
        if not mountId or id == mountId then
            local def = loadout:getWeapon(id)
            local k = def and def.tool and def.tool.kind
            if (k == "mining" or k == "moon" or k == "planet" or k == "carve")
                and (not kind or k == kind) then
                return def, id
            end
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
    local job = self:miningJobInfo()
    itemId = itemId or (job and job.rock and job.rock.rock and job.rock.rock.itemId)
    ---@type number
    local cycle = (def.tool.cycle or 1) / math.max(0.1, self:fitStat("miningRate", 1))
    -- A lance's or Cavern Bore's cycle is the same whatever the body holds
    if def.tool.kind == "moon" or def.tool.kind == "planet" or def.tool.kind == "carve" then return cycle end
    return cycle * require("Shared.Data.OreData").cutTime(itemId)
end

--- How far off a surface a mining tool reaches: a laser's `playerRange`, a
--- lance's `lanceRange` off a moon or a planet (all times the fit's
--- scanRange).
---@param lance "moon"|"planet"|nil the body a lance is cutting (nil: a laser on a rock)
---@return number
function Meridian:miningReach(lance)
    local base = lance == "planet" and Config.game.planets.lanceRange
        or lance == "moon" and Config.game.moons.lanceRange
        or Config.game.mining.playerRange
    return base * self:fitStat("scanRange", 1)
end

--- Whether the active hull can anchor and power a lance of a kind: a Lunar
--- Lance ("moon") on a Bakunawa or a Jormungandr, a Planetary Lance
--- ("planet") only on a Jormungandr.
---@param kind "moon"|"planet"
---@return boolean
function Meridian:hasLanceFrame(kind)
    local active = PlayerFleet:active()
    local hull = active and Hulls:get(active.hullId)
    if not hull then return false end
    if kind == "planet" then return hull.planetFrame == true end
    return hull.lanceFrame == true
end

--- Lock the helm onto a body for a lance: the ship turns to face it and
--- holds there (the pilot cannot steer) until the lance stops and the
--- anchor lets go (`releaseSeconds`, Meridian:updateLanceRelease).
---@param info MineableRockInfo the body (moonInfo, planetInfo)
function Meridian:lockLance(info)
    if not self.player then return end
    self.player:setFacing(function()
        local ship = self.playerShip
        local rbCmp = ship and ship:isValid() and ship:get(PhysicsComponents.RigidBody)
        local body = rbCmp and rbCmp:getRigidBody()
        if not body or not info.entity or not info.entity:isValid() then return nil end
        local mrb = info.entity:get(PhysicsComponents.RigidBody)
        local mbody = mrb and mrb:getRigidBody()
        local there = mbody and mbody:getPos() or info.pos
        if not there then return nil end
        local here = body:getPos()
        local dx, dy, dz = there.x - here.x, there.y - here.y, there.z - here.z
        local len = math.sqrt(dx * dx + dy * dy + dz * dz)
        if len < 1e-6 then return nil end
        return Vec3f(dx / len, dy / len, dz / len)
    end)
end

--- The anchor letting go after the lance stopped: the ship stays held,
--- nose on the body, for `releaseSeconds`, then the helm is the pilot's.
---@param dt number
function Meridian:updateLanceRelease(dt)
    local fsm = harvestFsm(self)
    if not fsm:is(HarvestState.LanceRelease) then return end
    local job = self._harvestJob
    local left = ((job and job.releaseLeft) or 0) - dt
    if job then job.releaseLeft = left end
    if left > 0 then
        self:holdAnchor()
        return
    end
    self._harvestJob = nil
    fsm:to(HarvestState.Idle, "anchor released")
    if self.player then self.player:setFacing(nil) end
    self:notify("Anchor released: the helm is yours.", { 0.78, 1.0, 0.86 })
end

--- Keep the ship still while the lance is anchored.
function Meridian:holdAnchor()
    local rbCmp = self.playerShip and self.playerShip:isValid() and self.playerShip:get(PhysicsComponents.RigidBody)
    local rb = rbCmp and rbCmp:getRigidBody()
    if rb then rb:setVelocity(Vec3f(0, 0, 0)) end
end

--- Whether a rock is within the laser's reach of the ship.
---@param info MineableRockInfo
---@return boolean
function Meridian:rockInReach(info)
    local rbCmp = self.playerShip and self.playerShip:get(PhysicsComponents.RigidBody)
    local body = rbCmp and rbCmp:getRigidBody()
    if not body or not info.pos then return false end
    -- A moon or a planet moves on its orbit: where it is now
    if info.lance and info.entity:isValid() then
        local mrb = info.entity:get(PhysicsComponents.RigidBody)
        local mbody = mrb and mrb:getRigidBody()
        if mbody then info.pos = mbody:getPos() end
    end
    return body:getPos():distance(info.pos) <= self:rockRadius(info) + self:miningReach(info.lance) * 1.05
end

--- How far a rock's surface reaches from its centre: the reach is measured
--- from there, so a big rock is mined from as far off its face as a small one.
---@param info MineableRockInfo|{ scale?: number, radius?: number, lance?: "moon"|"planet" }
---@return number
function Meridian:rockRadius(info)
    if info.lance then return info.radius or 0 end
    return (info.scale or 0) * (Config.game.mining.rockRadiusScale or 1.4)
end

--- The rock an asteroid entity is, as mineableRock describes it (nil if it
--- is not one of the spawned rocks).
---@param entity Entity
---@return MineableRockInfo|nil
function Meridian:rockInfoFor(entity)
    if Moons.isMoon(entity) then return self:moonInfo(entity) end
    if Planets.isPlanet(entity) then return self:planetInfo(entity) end
    if not entity or not self.npcs or not self.npcs.mining then return nil end
    for _, info in ipairs(AsteroidFieldSystem:getSpawnedEntities()) do
        if info.entity and info.entity.id == entity.id and info.field and info.asteroid then
            local rock = self.npcs.mining:trackAsteroid(info.field, info.asteroid --[[@as BeltAsteroidRecord]],
                { x = info.pos.x, y = info.pos.y, z = info.pos.z })
            return { entity = info.entity, field = info.field, asteroid = info.asteroid --[[@as BeltAsteroidRecord]],
                     pos = info.pos, scale = info.scale, rock = rock } --[[@as MineableRockInfo]]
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
    -- The target goes by what it is (Vega II a, Vega III, an asteroid), not
    -- by what can be mined from it: that is said beside it
    local CelestialNames = require("Modules.CelestialObjects.Managers.CelestialNames")
    local title = (info.moon or info.planet) and CelestialNames:of(entity, info.moon and "Moon" or "Planet")
        or "Asteroid"
    if not self:addTarget({ entity = entity, kind = "rock", rock = info, name = title }) then return end
    self.rockTarget = info
    if info.moon then
        self:notify(string.format("Moon targeted: %s (%s)%s", title, info.rock.item,
            self:rockInReach(info) and "" or "  ·  out of a lance's reach"), { 0.8, 0.68, 0.52 })
        return
    end
    if info.planet then
        self:notify(string.format("Planet targeted: %s (%s)%s", title, info.rock.item,
            self:rockInReach(info) and "" or "  ·  out of a Planetary Lance's reach"), { 0.8, 0.68, 0.52 })
        return
    end
    self:notify(string.format("Rock targeted: %s%s", self:knowsRock(info) and info.rock.item or (name or "an unsurveyed rock"),
        self:rockInReach(info) and "" or "  ·  out of the laser's reach"), { 0.8, 0.68, 0.52 })
end

--- The mining laser, on or off (its action bar slot). It mines the targeted
--- rock, or the nearest in reach (which it then targets).
---@param mountId string|nil the laser's mount (nil: the first mining laser)
function Meridian:toggleMining(mountId)
    if self:isMining() then
        self:stopMining("Mining stopped.")
        return
    end
    if self.docked then
        self:blocked("Undock first.")
        return
    end
    ---@type MineableRockInfo|nil
    local info = self.rockTarget
    if info and (not info.entity:isValid() or info.rock.yield < 1) then
        self:releaseTarget(info.entity, true)
        info = nil
    end
    -- The tool for the target: a Planetary Lance for a planet, either lance
    -- for a moon, a laser for a rock
    ---@type FittingDefinition|nil
    local def
    ---@type string|nil
    local laserMount
    if mountId then
        def, laserMount = self:miningMount(mountId)
    else
        if info and info.planet then
            def, laserMount = self:miningMount(nil, "planet")
        elseif info and info.moon then
            def, laserMount = self:miningMount(nil, "moon")
            if not def then def, laserMount = self:miningMount(nil, "planet") end
        else
            def, laserMount = self:miningMount(nil, "mining")
        end
        if not def then def, laserMount = self:miningMount() end
    end
    if not def or not laserMount then
        self:blocked("No mining laser fitted: a Mining Laser Mk I goes on a weapon mount.")
        return
    end
    if def.tool.kind == "moon" or def.tool.kind == "planet" then
        self:startLance(laserMount, def.tool.kind, info and info.lance and info or nil)
        return
    end
    if def.tool.kind == "carve" then
        self:startCarve(laserMount, info)
        return
    end
    mountId = laserMount
    if info and info.planet then
        self:blocked("A mining laser cannot cut a planet: that takes a Planetary Lance on a Jormungandr.")
        return
    end
    if info and info.moon then
        self:blocked("A mining laser cannot cut a moon: that takes a Lunar Lance on a Bakunawa.")
        return
    end
    -- The rock targeted for mining, if there is one (targets are only ever
    -- the player's choice); else the nearest in reach, untargeted
    if info and not self:rockInReach(info) then
        self:blocked("The targeted rock is out of the laser's reach: approach it, or clear it from the targets to mine the nearest.")
        return
    end
    info = info or self:mineableRock()
    if not info then
        self:blocked("No rock in the mining laser's reach.")
        return
    end
    if PlayerCargo:get():getRoomFor(info.rock.itemId) < 1 then
        self:alert("HOLD FULL", "The hold is full.", { 1.0, 0.4, 0.3 })
        ShipVoice.play("cargo_full")
        return
    end
    if not self:beginHarvestState(HarvestState.Mining, { mountId = mountId, rock = info, progress = 0 }, "mining started") then
        return
    end
    MiningBeam:start(self.playerShip, info.entity, function()
        return self:mountPosition(mountId)
    end, "mining", false)
    FeedbackCue.emit("harvest_engage")
end

--- Fire a Cavern Bore at a belt asteroid to structurally hollow it out into a
--- concealed player Asteroid Hideout (requires 1 Hideout Anchor Kit in cargo).
---@param mountId string
---@param target MineableRockInfo|nil
function Meridian:startCarve(mountId, target)
    if target and (target.moon or target.planet) then
        self:blocked("A Cavern Bore hollows belt asteroids — target an asteroid in a belt.")
        return
    end
    local info = target
    if info and not self:rockInReach(info) then
        self:blocked("Targeted asteroid is out of Cavern Bore reach: close in on it.")
        return
    end
    info = info or self:mineableRock()
    if not info or info.moon or info.planet then
        self:blocked("No belt asteroid within Cavern Bore reach.")
        return
    end

    local kitDef = PlayerStations.kitOf("hideout")
    local hold = PlayerCargo:get()
    if not kitDef or hold:count(kitDef.id) < 1 then
        self:blocked("Need a Hideout Anchor Kit in your cargo hold to seal and anchor the carved cavern.")
        return
    end

    -- Ensure spacing from existing stations and gates so the carved hideout sits clear
    local rockPos = info.pos
    if not rockPos and info.entity and info.entity:isValid() then
        local rbCmp = info.entity:get(PhysicsComponents.RigidBody)
        local rb = rbCmp and rbCmp:getRigidBody()
        rockPos = rb and rb:getPos() or nil
    end
    if not rockPos then
        self:blocked("Could not lock onto asteroid coordinates.")
        return
    end
    local minSpace = (Config.game.outposts and Config.game.outposts.minSpacing) or Units.km(12)
    local places = self.npcs and self.npcs.places
    if places and places.docks then
        for _, dock in ipairs(places.docks) do
            if dock.position and rockPos:distance(dock.position --[[@as Position]]) < minSpace then
                self:blocked("Too close to an existing station to carve a hidden hideout here.")
                return
            end
        end
    end

    if not self:beginHarvestState(HarvestState.Carving, {
        mountId = mountId,
        rock = info,
        progress = 0,
        carveStage = 0,
        kitItemId = kitDef.id,
        carvePos = rockPos,
    }, "carve started") then
        return
    end
    if self.rockTarget ~= info then self:targetRock(info.entity) end
    MiningBeam:start(self.playerShip, info.entity, function()
        return self:mountPosition(mountId)
    end, "lance", false)
    FeedbackCue.emit("harvest_engage")
    self:notify("Cavern Bore engaged — hollowing asteroid into a concealed Asteroid Hideout...",
        { 1.0, 0.72, 0.32 })
end

--- Finish structural carving: consume the Hideout Anchor Kit, clear the host rock,
--- deploy and spawn the player's permanent carved-cave Asteroid Hideout.
---@param job HarvestJob
function Meridian:completeCarveHideout(job)
    local info = job.rock
    local kitId = job.kitItemId
    local rockPos = job.carvePos or (info and info.pos)
    self:stopMining()
    if not rockPos or not kitId then return end

    local hold = PlayerCargo:get()
    if hold:remove(kitId, 1) < 1 then
        self:blocked("Hideout Anchor Kit missing from cargo hold — excavation aborted.")
        return
    end

    -- Clear the original belt rock so the carved-cave base replaces it cleanly
    if info and info.rock then
        info.rock.yield = 0
        if info.field and info.asteroid then
            AsteroidFieldSystem:onAsteroidMined(info.field, info.asteroid, info.entity, self:shipPosition())
        end
        if info.entity and info.entity:isValid() then
            self:releaseTarget(info.entity, true)
        end
    end

    local sysId = self.currentSystemId or 1
    local system = self.galaxy and self.galaxy.systems and self.galaxy.systems[sysId]
    local seedPart = (info and info.asteroid and tonumber(info.asteroid.rotSeed)) or math.floor((self.simTime or 0) * 100)
    local anchor = {
        id = string.format("c:%d:%d", sysId, math.floor(math.abs(seedPart))),
        position = { x = rockPos.x, y = rockPos.y, z = rockPos.z },
    }
    local record = PlayerStations:deploy("hideout", sysId, anchor, system and system.name)
    if not record then
        hold:add(kitId, 1)
        return
    end

    self:buildPlayerStation(record)
    local entry = self.playerStationEntities and self.playerStationEntities[#self.playerStationEntities]
    local places = self.npcs and self.npcs.places
    if entry and places then
        local dock = self:openPlayerStation(entry, places.docks)
        if dock then
            table.insert(places.stations, dock.position)
        end
    end
    require("Modules.Exploration.Managers.CapitalBerths"):enterSystem(self)
    SystemOverview:invalidate()
    if self.mapState then
        self.mapState._entityListBuilt = false
    end

    self:notify(string.format("%s hollowed and sealed — stealth transponder online, fence & 2 private lines active.",
        record.name), { 0.32, 0.96, 0.65 })
    ShipVoice.play("outpost_online")
    self:autosave()
end

--- Fire a lance at the given moon or planet, else the nearest in its reach:
--- a Lunar Lance ("moon") cuts moons, from a Bakunawa's or a Jormungandr's
--- frame; a Planetary Lance ("planet") cuts planets and moons, only from a
--- Jormungandr's. Only from a near stop: the ship anchors, the lance charges
--- for `deploySeconds`, then cuts a cycle at a time until stopped; the ship
--- is held still until then.
---@param mountId string the lance's mount
---@param kind "moon"|"planet" the lance's kind
---@param target MineableRockInfo|nil the targeted body (moonInfo, planetInfo)
function Meridian:startLance(mountId, kind, target)
    local cfg = Config.game.moons
    local lanceName = kind == "planet" and "Planetary Lance" or "Lunar Lance"
    if not self:hasLanceFrame(kind) then
        self:blocked(kind == "planet" and "A Planetary Lance needs a Jormungandr's frame to fire."
            or "A Lunar Lance needs a Bakunawa's anchoring frame to fire.")
        return
    end
    if target and target.planet and kind ~= "planet" then
        self:blocked("A Lunar Lance cannot cut a planet: that takes a Planetary Lance on a Jormungandr.")
        return
    end
    local info = target
    if not info then
        info = kind == "planet" and (self:planetInReach() or self:moonInReach()) or self:moonInReach()
    end
    if not info then
        self:blocked(kind == "planet"
            and string.format("No planet or moon within the Planetary Lance's reach (%d km off a planet).",
                math.floor(Units.toKm(self:miningReach("planet")) + 0.5))
            or string.format("No moon within the Lunar Lance's reach (%d km off the surface).",
                math.floor(Units.toKm(self:miningReach("moon")) + 0.5)))
        return
    end
    if not self:rockInReach(info) then
        self:blocked(string.format("The targeted %s is out of the %s's reach: close in on it.", info.lance, lanceName))
        return
    end
    if info.rock.yield < 1 then
        self:blocked(string.format("This %s's deposit is cut out for now: it grows back slowly.", info.lance))
        return
    end
    local ship = self.playerShip
    if not ship then return end
    ---@type { ProfileOf: fun(ship: Entity): { maxSpeed: number } }|nil
    local profile = ConstructComponents.FlightProfile
    local top = profile and profile.ProfileOf(ship).maxSpeed or Config.game.shipFlight.maxSpeedGame
    if ShipFlightSystem:getSpeed(ship) > cfg.anchorSpeed * top then
        self:blocked(string.format("Come to a stop to anchor the %s.", lanceName))
        return
    end
    if PlayerCargo:get():getRoomFor(info.rock.itemId) < 1 then
        self:alert("HOLD FULL", "The hold is full.", { 1.0, 0.4, 0.3 })
        ShipVoice.play("cargo_full")
        return
    end
    if not self:beginHarvestState(HarvestState.LanceDeploy, {
        mountId = mountId,
        rock = info,
        progress = 0,
        deploy = cfg.deploySeconds,
    }, "lance deploy started") then
        return
    end
    if self.rockTarget ~= info then self:targetRock(info.entity) end
    self:holdAnchor()
    self:lockLance(info)
    FeedbackCue.emit("harvest_engage")
    self:notify(string.format("Anchoring: the %s fires on %s in %ds.", lanceName, info.rock.item,
        math.floor(cfg.deploySeconds + 0.5)), { 0.78, 1.0, 0.86 })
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

--- Where the player's hull fires its bow weapon from (a lance's spinal
--- barrel), in the world; nil for a hull without one.
---@return Position|nil
function Meridian:bowMuzzle()
    local ship = self.playerShip
    if not (ship and ship:isValid()) then return nil end
    local rbCmp = ship:get(PhysicsComponents.RigidBody)
    local shipData = rbCmp and rbCmp:getRigidBody() and ship:get(ConstructComponents.ShipData)
    local meta = shipData and shipData:getGenerationMetadata()
    local reach = meta and ShipModels.BOW_MUZZLE[meta.archetype or ""]
    local length = meta and meta.dimensions and meta.dimensions.length
    if not (rbCmp and reach and length) then return nil end
    -- The hull's own space has its bow ahead (+z), as the engines' (ShipModels)
    return rbCmp:toWorldScaled(Vec3f(0, 0, length * 0.5 * reach))
end

--- Stop the mining laser, with a word why (nil: say nothing).
---@param why string|nil
---@param color number[]|nil
function Meridian:stopMining(why, color)
    if not self:isMining() then return end
    self:stopAllHarvesting({ why = why, color = color })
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
    ---@type string[]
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
    self:notify(string.format("Wreck targeted: %s (%s)%s",
        name or "Salvage Hulk", Copy.plural(hulk.charges, "charge"),
        inReach and "" or "  ·  out of salvager reach"),
        { 0.30, 0.92, 0.85 })
end

--- Find a tractorable loot/jettisoned cargo canister within reach (prefers the
--- currently selected Overview entry if it is a canister).
---@param shipPos Position|nil
---@param scan number
---@return LootCanister|nil canister
local function findTractorCanister(shipPos, scan)
    local LootSystem = require("Modules.Economy.Systems.LootSystem")
    local canisters = LootSystem.canisters or {}
    if #canisters == 0 or not shipPos then return nil end
    local reach = (require("Shared.Data.ExplorationData").salvage().salvageRange or 0.6) * math.max(1, scan or 1) * 2.5
    local reachSq = reach * reach
    local sel = require("Modules.Navigation.Systems.SystemOverview").selected
    local best, bestD2 = nil, reachSq
    for _, c in ipairs(canisters) do
        if not c.empty and c.entity and c.entity:isValid() and c.body then
            local p = c.body:getPos()
            local dx, dy, dz = p.x - shipPos.x, p.y - shipPos.y, p.z - shipPos.z
            local d2 = dx * dx + dy * dy + dz * dz
            if d2 <= reachSq then
                if sel and c.entity == sel then return c end
                if d2 < bestD2 then best, bestD2 = c, d2 end
            end
        end
    end
    return best
end

--- Start or stop the Tractor Beam Mk I on the given mount (action bar slot).
---@param mountId string|nil
function Meridian:toggleSalvage(mountId)
    if self:isSalvaging() then
        local isCanister = self:harvestState() == HarvestState.SalvageCanister
        self:stopSalvage(isCanister and "Tractor beam disengaged." or "Salvaging stopped.")
        return
    end
    if self.docked then
        self:blocked("Undock first.")
        return
    end
    local def, beamMount = self:salvageMount(mountId)
    if not def then
        self:blocked("No salvager fitted: a Tractor Beam Mk I goes on a mount.")
        return
    end
    mountId = beamMount
    local shipPos = self:shipPosition()
    local scan = self:fitStat("scanRange", 1)

    -- If a jettisoned cargo / loot canister is explicitly selected in Overview, tractor it first
    local sel = require("Modules.Navigation.Systems.SystemOverview").selected
    local selCanister = nil
    if sel and sel:isValid() then
        local c = findTractorCanister(shipPos, scan)
        if c and c.entity == sel then selCanister = c end
    end

    if selCanister then
        if not self:beginHarvestState(HarvestState.SalvageCanister, {
            mountId = mountId,
            canister = selCanister,
            progress = 0,
        }, "tractor canister started") then
            return
        end
        selCanister.pickupDelay = 0
        MiningBeam:start(self.playerShip, selCanister.entity, function()
            return self:mountPosition(mountId)
        end, "salvage")
        return
    end

    ---@type SalvageHulk|nil
    local hulk = self.salvageTarget
    if hulk and (not hulk.entity or not hulk.entity:isValid() or hulk.charges < 1) then
        if hulk.entity then self:releaseTarget(hulk.entity, true) end
        self.salvageTarget = nil
        hulk = nil
    end
    if hulk and not SalvageSites:hulkInReach(shipPos, hulk, scan) then
        self:blocked("Targeted wreck is out of salvager reach: approach closer.")
        return
    end
    hulk = hulk or SalvageSites:nearestHulk(shipPos, scan)
    if hulk then
        if not self:beginHarvestState(HarvestState.SalvageWreck, {
            mountId = mountId,
            hulk = hulk,
            progress = 0,
        }, "salvage wreck started") then
            return
        end
        MiningBeam:start(self.playerShip, hulk.entity, function()
            return self:mountPosition(mountId)
        end, "salvage")
        FeedbackCue.emit("salvage_engage")
        return
    end

    -- Fallback: tractor-pull the nearest jettisoned cargo / loot canister in reach
    local canister = findTractorCanister(shipPos, scan)
    if canister then
        if not self:beginHarvestState(HarvestState.SalvageCanister, {
            mountId = mountId,
            canister = canister,
            progress = 0,
        }, "tractor canister started") then
            return
        end
        canister.pickupDelay = 0
        MiningBeam:start(self.playerShip, canister.entity, function()
            return self:mountPosition(mountId)
        end, "salvage")
        FeedbackCue.emit("salvage_engage")
        return
    end

    self:blocked("No salvageable wreck or cargo canister in reach.")
end

--- Stop the Tractor Beam Mk I.
---@param why string|nil
---@param color number[]|nil
function Meridian:stopSalvage(why, color)
    if not self:isSalvaging() then return end
    self:stopAllHarvesting({ why = why, color = color })
end

--- Each frame: advance active Tractor Beam Mk I cycle and update SalvageSites.
---@param dt number
function Meridian:updateSalvage(dt)
    if not self:isTravelGame() then return end
    SalvageSites:update(self, dt)
    if self:shouldAbortHarvesting() then
        if self:isSalvaging() then self:stopAllHarvesting() end
        return
    end
    local state = self:harvestState()
    if state ~= HarvestState.SalvageWreck and state ~= HarvestState.SalvageCanister then return end
    local job = self._harvestJob
    if not job then return end
    MiningBeam:update(dt)
    local def = self:salvageMount(job.mountId)
    if not def then
        self:stopSalvage("The tractor beam is gone.")
        return
    end

    -- Cargo canister tractor-pull mode: reel the canister smoothly toward the ship
    if state == HarvestState.SalvageCanister then
        local c = job.canister
        if not c or c.empty or not c.entity or not c.entity:isValid() or not c.body then
            self:stopSalvage(nil)
            return
        end
        local shipPos = self:shipPosition()
        if not shipPos then self:stopSalvage() return end
        local p = c.body:getPos()
        local dx, dy, dz = shipPos.x - p.x, shipPos.y - p.y, shipPos.z - p.z
        local dist = math.sqrt(dx * dx + dy * dy + dz * dz)
        local maxReach = (require("Shared.Data.ExplorationData").salvage().salvageRange or 0.6)
            * math.max(1, self:fitStat("scanRange", 1)) * 2.75
        if dist > maxReach then
            self:stopSalvage("Tractor beam lost lock: canister out of reach.")
            return
        end
        if dist > 0.005 then
            local pullSpeed = 0.24
            local step = math.min(dist * 0.9, pullSpeed * dt)
            local f = step / dist
            local np = Position(p.x + dx * f, p.y + dy * f, p.z + dz * f)
            c.body:setPos(np)
            local tr = c.entity:get(PhysicsComponents.Transform)
            if tr then tr:setPos(np) end
        end
        job.progress = ((job.progress or 0) + dt) % 1.0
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
    local progress = (job.progress or 0) + dt
    job.progress = progress
    if progress < cycle then return end
    job.progress = 0
    local before = hulk.charges
    SalvageSites:salvageCycle(self, hulk, def.tool.units or 1)
    local extracted = math.max(0, before - hulk.charges)
    job.gained = (job.gained or 0) + extracted
    if extracted > 0 then
        FeedbackCue.emit("salvage_cycle")
        require("Modules.Constructs.Systems.ModuleTraits").onSalvage(self.playerShip, extracted)
    end
    if hulk.charges < 1 then
        self:stopSalvage("Wreck stripped clean.", { 0.45, 0.95, 0.65 })
    end
end

------------------------------------------------------------------------------
-- Gas scooping, radiation collection (ResourceZones.lua) & rifts (Rifts.lua)
------------------------------------------------------------------------------

---@param kind string
---@param mountId string?
function Meridian:toolMountOfKind(kind, mountId)
    local loadout = self.playerShip and self.playerShip:isValid()
        and self.playerShip:get(ConstructComponents.Loadout)
    if not loadout then return nil end
    ---@type string[]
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

---@param mountId string?
function Meridian:toggleScoop(mountId)
    local def, id = self:toolMountOfKind("scoop", mountId)
    local label = (def and def.displayName) or "Nebula Siphon"
    if self:isScooping() then
        self:stopScoop(label .. " disengaged.")
        return
    end
    if self.docked then
        self:blocked("Undock first.")
        return
    end
    if not def then
        self:blocked("No Nebula Siphon fitted.")
        return
    end
    local zone = ResourceZones:activeGasZone(self:shipPosition())
    if not zone then
        self:blocked("Fly into a gas cloud to run the " .. label .. ".")
        return
    end
    if not self:beginHarvestState(HarvestState.Scoop, {
        mountId = id,
        zone = zone,
        progress = 0,
        label = label,
    }, "scoop started") then
        return
    end
    FeedbackCue.emit("scoop_engage")
    self:notify(string.format("%s active in %s (%s) - drift/orbit for faster intake.",
        label, zone.name, zone.primaryItem), zone.color)
end

---@param why string?
---@param color ColorLike|nil
function Meridian:stopScoop(why, color)
    if not self:isScooping() then return end
    self:stopAllHarvesting({ why = why, color = color })
end

---@param mountId string?
function Meridian:toggleCollector(mountId)
    local def, id = self:toolMountOfKind("collector", mountId)
    local label = (def and def.displayName) or "Sunwell Collector"
    if self:isCollecting() then
        self:stopCollector(label .. " disengaged.")
        return
    end
    if self.docked then
        self:blocked("Undock first.")
        return
    end
    if not def then
        self:blocked("No Sunwell Collector fitted.")
        return
    end
    local zone = ResourceZones:activeRadiationZone(self:shipPosition())
    if not zone then
        self:blocked("Fly into a pulsar or radiation zone to run the " .. label .. ".")
        return
    end
    if not self:beginHarvestState(HarvestState.Collector, {
        mountId = id,
        zone = zone,
        progress = 0,
        label = label,
    }, "collector started") then
        return
    end
    FeedbackCue.emit("collector_engage")
    self:notify(string.format("%s running in %s: it wears down your shields.", label, zone.name), zone.color)
end

---@param why string?
---@param color ColorLike|nil
function Meridian:stopCollector(why, color)
    if not self:isCollecting() then return end
    self:stopAllHarvesting({ why = why, color = color })
end

--- Start or stop raking the rift the ship is at, or with `reverse` closing
--- it.
---@param mountId string?
---@param reverse boolean|nil
function Meridian:toggleHarrow(mountId, reverse)
    local def, id = self:toolMountOfKind("harrow", mountId)
    local label = (def and def.displayName) or "Rift Harrow"
    local job = self:harrowJobInfo()
    if job and (job.reverse == true) == (reverse == true) then
        self:stopAllHarvesting({ why = label .. " lifted clear." })
        return
    end
    if self.docked then
        self:blocked("Undock first.")
        return
    end
    if not def then
        self:blocked("No Rift Harrow fitted.")
        return
    end
    local zone = Rifts.at(self:shipPosition())
    if not zone then
        self:blocked("Fly up to a rift to use the " .. label .. ".")
        return
    end
    if not self:beginHarvestState(HarvestState.Harrow, {
        mountId = id,
        zone = zone,
        progress = 0,
        label = label,
        reverse = reverse == true,
    }, reverse and "harrow reversed" or "harrow started") then
        return
    end
    FeedbackCue.emit("harrow_engage")
    self:notify(reverse and string.format("%s in reverse: closing %s.", label, zone.name)
        or string.format("%s raking %s. The closer to the tear, the more it brings in, and the more it stirs.",
            label, zone.name), zone.color)
end

--- A step of the running harrow.
---@param job HarvestJob
---@param dt number
function Meridian:updateHarrow(job, dt)
    local def = self:toolMountOfKind("harrow", job.mountId)
    local label = (def and def.displayName) or job.label or "Rift Harrow"
    local zone, depth = Rifts.at(self:shipPosition())
    if not def then
        self:stopAllHarvesting({ why = label .. " removed." })
        return
    elseif not zone then
        self:stopAllHarvesting({ why = label .. " stopped: too far from the rift." })
        return
    end
    job.zone = zone
    ---@type number
    local cycle = job.reverse and Rifts.closeTime(zone)
        or (def.tool.cycle or 1) / math.max(0.1, self:fitStat("miningRate", 1))
    job.cycle = cycle
    job.progress = (job.progress or 0) + dt
    if job.progress < cycle then return end
    job.progress = 0
    if job.reverse then
        Rifts.close(self, zone)
        self:stopAllHarvesting()
        return
    end
    local ok, took = Rifts.rake(self, zone, def.tool, depth)
    job.gained = (job.gained or 0) + took
    if took > 0 then FeedbackCue.emit("harrow_cycle") end
    if not ok then self:stopAllHarvesting() end
end

---@param dt number
function Meridian:updateResourceHarvesting(dt)
    if not self:isTravelGame() then return end
    ResourceZones:update(self, dt)
    Rifts.update(self, dt)
    require("Modules.Exploration.Managers.UnstableAnomalies"):update(self, dt)
    -- Too close to the star burns
    require("Modules.Exploration.Managers.StarHazard"):update(self, dt)
    if self:shouldAbortHarvesting() then
        if self:isScooping() or self:isCollecting() or self:harrowJobInfo() then
            self:stopAllHarvesting()
        end
        return
    end
    local state = self:harvestState()
    local job = self._harvestJob
    if not job then return end
    local shipPos = self:shipPosition()
    local rate = math.max(0.1, self:fitStat("miningRate", 1))

    if state == HarvestState.Harrow then
        self:updateHarrow(job, dt)
    -- Nebula Siphon job
    elseif state == HarvestState.Scoop then
        local def = self:toolMountOfKind("scoop", job.mountId)
        local label = (def and def.displayName) or job.label or "Nebula Siphon"
        local zone = ResourceZones:activeGasZone(shipPos)
        if not def then
            self:stopScoop(label .. " removed.")
        elseif not zone then
            self:stopScoop(label .. " stopped: left gas cloud.")
        else
            job.zone = zone
            zone.harvestPulse = math.max(zone.harvestPulse or 0, 0.50)
            -- Flying/orbiting inside the cloud boosts ram-scoop intake speed
            local rbCmp = self.playerShip and self.playerShip:get(PhysicsComponents.RigidBody)
            local body = rbCmp and rbCmp:getRigidBody()
            local vel = body and body:getVelocity()
            local speed = vel and math.sqrt(vel.x * vel.x + vel.y * vel.y + vel.z * vel.z) or 0
            local moveBonus = require("Shared.Data.ExplorationData").zones().gas.moveSpeedBonus or 0.45
            local moveMult = 1 + math.min(1, speed / 0.12) * moveBonus
            ---@type number
            local cycle = (def.tool.cycle or 1) / (rate * moveMult)
            job.cycle = cycle
            local progress = (job.progress or 0) + dt
            job.progress = progress
            if progress >= cycle then
                job.progress = 0
                local ok, took = ResourceZones:scoopCycle(self, zone, def.tool.units or 2)
                job.gained = (job.gained or 0) + (took or 0)
                if (took or 0) > 0 then FeedbackCue.emit("scoop_cycle") end
                if not ok or zone.remaining < 1 then
                    self:stopScoop(nil)
                end
            end
        end
    elseif state == HarvestState.Collector then
        -- Sunwell Collector job
        local def = self:toolMountOfKind("collector", job.mountId)
        local label = (def and def.displayName) or job.label or "Sunwell Collector"
        local zone, intensity = ResourceZones:activeRadiationZone(shipPos)
        if not def then
            self:stopCollector(label .. " removed.")
        elseif not zone then
            self:stopCollector(label .. " stopped: left radiation zone.")
        else
            job.zone = zone
            ---@type number
            local cycle = (def.tool.cycle or 1) / (rate * (0.75 + 0.25 * intensity))
            job.cycle = cycle
            local progress = (job.progress or 0) + dt
            job.progress = progress
            if progress >= cycle then
                job.progress = 0
                local ok, took = ResourceZones:collectCycle(self, zone, def.tool.units or 2, intensity)
                job.gained = (job.gained or 0) + (took or 0)
                if (took or 0) > 0 then FeedbackCue.emit("collector_cycle") end
                if not ok or zone.remaining < 1 then
                    self:stopCollector(nil)
                end
            end
        end
    end
end

------------------------------------------------------------------------------
-- The harvest readout (UI/HmGui/Views/Gameplay/HarvestReadout.lua)
------------------------------------------------------------------------------

---@class (exact) HarvestStatus
---@field kind string what is being worked: "ROCK", "MOON", "WRECK", "CLOUD" or "ZONE"
---@field source string the rock's ore, the wreck's or the cloud's name
---@field item string what comes out of it
---@field left number units (or charges) left in the source
---@field sourceFrac number 0..1 of the source left
---@field cycle number 0..1 through the current cycle
---@field remaining number seconds to the end of the cycle
---@field gained integer units taken since the tool started
---@field charging number|nil 0..1 through a Lunar Lance's anchoring, while it anchors
---@field color number[] { r, g, b } the tool's colour

--- What the running harvesting tool is doing, for the HUD readout; nil when
--- no tool runs. Dispatches on the single harvesting StateMachine state.
---@return HarvestStatus|nil
function Meridian:harvestStatus()
    local state = self:harvestState()
    local job = self._harvestJob
    if not job or state == HarvestState.Idle or state == HarvestState.LanceRelease then
        return nil
    end

    if state == HarvestState.Mining
        or state == HarvestState.Carving
        or state == HarvestState.LanceDeploy
        or state == HarvestState.LanceFiring then
        local info = job.rock
        local rock = info and info.rock
        if info and rock then
            local def = self:miningMount(job.mountId)
            local cyc = def and self:miningCycle(def) or 1
            local progress = job.progress or 0
            local known = self:knowsRock(info)
            local deploy = job.deploy or 0
            return {
                kind = info.planet and "Planet" or info.moon and "Moon" or "Asteroid",
                source = known and rock.item or "Unsurveyed",
                item = known and rock.item or "Ore",
                left = math.floor(rock.yield),
                sourceFrac = rock.yield / math.max(1, rock.yieldMax or rock.yield),
                cycle = math.min(1, progress / cyc),
                remaining = math.max(0, cyc - progress),
                gained = math.floor(job.gained or 0),
                charging = (state == HarvestState.LanceDeploy and deploy > 0)
                    and math.min(1, 1 - deploy / Config.game.moons.deploySeconds) or nil,
                color = info.lance and { 0.78, 1.0, 0.86 } or { 1.0, 0.62, 0.30 },
            }
        end
        return nil
    elseif state == HarvestState.SalvageCanister then
        local c = job.canister
        if c then
            local desc = require("Modules.Economy.Systems.LootSystem").describe(c.contents or {})
            return {
                kind = "CARGO",
                source = desc ~= "" and desc or "Jettisoned Cargo",
                item = "Pulling",
                left = 1,
                sourceFrac = 1,
                cycle = job.progress or 0,
                remaining = 0,
                gained = 0,
                color = { 0.30, 0.94, 0.86 },
            }
        end
        return nil
    elseif state == HarvestState.SalvageWreck then
        local hulk = job.hulk
        if hulk then
            local def = self:salvageMount(job.mountId)
            local cyc = def and self:salvageCycle(def) or 1
            local progress = job.progress or 0
            return {
                kind = "WRECK",
                source = hulk.site and hulk.site.archetypeLabel or "Wreck",
                item = "Salvage",
                left = hulk.charges,
                sourceFrac = hulk.charges / math.max(1, hulk.maxCharges or hulk.charges),
                cycle = math.min(1, progress / cyc),
                remaining = math.max(0, cyc - progress),
                gained = math.floor(job.gained or 0),
                color = { 0.30, 0.94, 0.86 },
            }
        end
        return nil
    elseif state == HarvestState.Harrow then
        local zone = job.zone
        if zone then
            local cyc = job.cycle or 1
            local progress = job.progress or 0
            return {
                kind = "RIFT",
                source = job.reverse and "Closing" or Rifts.state(self, zone),
                item = zone.primaryItem or "Raw Remnant",
                left = math.floor(zone.remaining),
                sourceFrac = zone.remaining / math.max(1, zone.capacity),
                cycle = math.min(1, progress / cyc),
                remaining = math.max(0, cyc - progress),
                gained = math.floor(job.gained or 0),
                color = { 0.80, 0.66, 1.0 },
            }
        end
        return nil
    elseif state == HarvestState.Scoop or state == HarvestState.Collector then
        local zone = job.zone
        if zone then
            local cyc = job.cycle or 1
            local progress = job.progress or 0
            local isScoop = state == HarvestState.Scoop
            return {
                kind = isScoop and "CLOUD" or "ZONE",
                source = zone.name or "Cloud",
                item = zone.primaryItem or "Gas",
                left = math.floor(zone.remaining or 0),
                sourceFrac = (zone.remaining or 0) / math.max(1, zone.capacity or 1),
                cycle = math.min(1, progress / cyc),
                remaining = math.max(0, cyc - progress),
                gained = math.floor(job.gained or 0),
                color = isScoop and { 0.35, 0.85, 1.0 } or { 0.78, 0.38, 1.0 },
            }
        end
        return nil
    end
    return nil
end

------------------------------------------------------------------------------
-- The action bar (Modules/Constructs/Managers/ActionBar.lua)
------------------------------------------------------------------------------

--- Keep the flown ship's bar in step with its fit (revision-driven: zero work
--- on steady-state ticks when ship, entity, and loadout revision are unchanged).
function Meridian:syncActionBar()
    local ship = PlayerFleet:active()
    if not ship then return end
    local playerShip = self.playerShip
    local loadout = playerShip and playerShip:isValid()
        and playerShip:get(ConstructComponents.Loadout) or nil
    local revision = loadout and loadout.revision or 0
    if self._actionBarSyncShip == ship
        and self._actionBarSyncEntity == playerShip
        and self._actionBarSyncRevision == revision then
        return
    end
    self._actionBarSyncShip = ship
    self._actionBarSyncEntity = playerShip
    self._actionBarSyncRevision = revision
    ActionBar.sync(ship, loadout and ActionBar.refs(loadout) or {})
end

---@class (exact) ActionSlotState
---@field ref string
---@field name string
---@field kind "module"|"tool"
---@field icon string what it does, as a picture (LineIcon)
---@field ready boolean
---@field active boolean
---@field progress number
---@field remaining number

---@param self Meridian
---@param index integer
---@param ref string
---@param name string
---@param kind "module"|"tool"
---@param icon string
---@param ready boolean
---@param active boolean
---@param progress number
---@param remaining number
---@return ActionSlotState
local function fillActionSlot(self, index, ref, name, kind, icon, ready, active, progress, remaining)
    local pool = self._actionSlotPool
    if not pool then
        pool = {}
        self._actionSlotPool = pool
    end
    local slot = pool[index]
    if not slot then
        slot = {
            ref = ref,
            name = name,
            kind = kind,
            icon = icon,
            ready = ready,
            active = active,
            progress = progress,
            remaining = remaining,
        }
        pool[index] = slot
        return slot
    end
    slot.ref = ref
    slot.name = name
    slot.kind = kind
    slot.icon = icon
    slot.ready = ready
    slot.active = active
    slot.progress = progress
    slot.remaining = remaining
    return slot
end

--- What is in a bar slot and what it is doing, for the HUD:
--- { ref, name, kind ("module"|"tool"), icon, ready, active, progress (0..1),
---   remaining (s) } or nil for an empty slot.
---@param index integer
---@return ActionSlotState|nil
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
        local icon = "tool_" .. (def.tool and def.tool.kind or "")
        if not LineIcon.has(icon) then icon = "tool" end
        local state = self:harvestState()
        local job = self._harvestJob
        if def.tool and def.tool.kind == "salvage" then
            local running = (state == HarvestState.SalvageWreck or state == HarvestState.SalvageCanister)
                and job ~= nil and job.mountId == where
            local cyc = self:salvageCycle(def)
            local progress = (running and job) and (job.progress or 0) or 0
            return fillActionSlot(
                self, index, ref, def.displayName, "tool", icon, true, running,
                running and math.min(1, progress / cyc) or 0,
                running and math.max(0, cyc - progress) or 0
            )
        elseif def.tool and def.tool.kind == "scoop" then
            local running = state == HarvestState.Scoop and job ~= nil and job.mountId == where
            ---@type number
            local cyc = (def.tool.cycle or 1) / math.max(0.1, self:fitStat("miningRate", 1))
            local progress = (running and job) and (job.progress or 0) or 0
            return fillActionSlot(
                self, index, ref, def.displayName, "tool", icon, true, running,
                running and math.min(1, progress / cyc) or 0,
                running and math.max(0, cyc - progress) or 0
            )
        elseif def.tool and def.tool.kind == "harrow" then
            local running = state == HarvestState.Harrow and job ~= nil and job.mountId == where
            local cyc = running and job and job.cycle or def.tool.cycle
            local progress = (running and job) and (job.progress or 0) or 0
            return fillActionSlot(
                self, index, ref, def.displayName, "tool", icon, true, running,
                running and math.min(1, progress / cyc) or 0,
                running and math.max(0, cyc - progress) or 0
            )
        elseif def.tool and def.tool.kind == "collector" then
            local running = state == HarvestState.Collector and job ~= nil and job.mountId == where
            ---@type number
            local cyc = (def.tool.cycle or 1) / math.max(0.1, self:fitStat("miningRate", 1))
            local progress = (running and job) and (job.progress or 0) or 0
            return fillActionSlot(
                self, index, ref, def.displayName, "tool", icon, true, running,
                running and math.min(1, progress / cyc) or 0,
                running and math.max(0, cyc - progress) or 0
            )
        end
        local running = self:isMining() and job ~= nil and job.mountId == where
        -- A lance anchoring: the charge fills the slot
        if running and job and state == HarvestState.LanceDeploy and (job.deploy or 0) > 0 then
            local total = Config.game.moons.deploySeconds
            local deploy = job.deploy or 0
            return fillActionSlot(
                self, index, ref, def.displayName, "tool", icon, true, true,
                math.min(1, 1 - deploy / total),
                math.max(0, deploy)
            )
        end
        local miningCyc = running and self:miningCycle(def) or 1
        local progress = (running and job) and (job.progress or 0) or 0
        return fillActionSlot(
            self, index, ref, def.displayName, "tool", icon, true, running,
            running and math.min(1, progress / miningCyc) or 0,
            running and math.max(0, miningCyc - progress) or 0
        )
    else
        local def = ActionBar.fitting(loadout, ref)
        if not def then return nil end
        local icon = "ability_" .. (def.ability and def.ability.key or "")
        if not LineIcon.has(icon) then icon = "module" end
        local ready, cooldown, remaining, active = AbilitySystem:fittingStatus(self.playerShip, def)
        local cooling = not ready and cooldown > 0
        return fillActionSlot(
            self, index, ref, def.displayName, "module", icon, ready, active > 0,
            cooling and (1 - remaining / cooldown) or 0,
            active > 0 and active or remaining
        )
    end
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
--- Sync each player turret's `groupDisabled` flag from weapon group toggles.
function Meridian:syncWeaponGroups()
    self.weaponGroups = self.weaponGroups or {}
    self.weaponGroupEnabled = self.weaponGroupEnabled or { [1] = true, [2] = true, [3] = true }
    local battery = self.playerBattery
    if not battery or not battery.turretsById then return end
    for _, mountId in ipairs(battery.mountIds or {}) do
        local mount = battery.turretsById[mountId]
        local turret = mount and mount.component
        if turret then
            local gIdx = self.weaponGroups[mountId] or 1
            turret.groupDisabled = (self.weaponGroupEnabled[gIdx] == false)
        end
    end
end

--- Toggle a weapon group (1..3) on or off.
---@param gIdx integer
function Meridian:toggleWeaponGroup(gIdx)
    self.weaponGroupEnabled = self.weaponGroupEnabled or { [1] = true, [2] = true, [3] = true }
    local nextState = (self.weaponGroupEnabled[gIdx] == false)
    self.weaponGroupEnabled[gIdx] = nextState
    self._weaponMountsCachedFrame = nil
    self:syncWeaponGroups()
    if Sfx and Sfx.play then Sfx.play("ui_click", 0.55) end
    if self.notify then
        self:notify(string.format("Weapon Group %d: %s", gIdx, nextState and "ON" or "OFF"),
            nextState and { 0.45, 0.90, 0.85 } or { 0.72, 0.72, 0.78 })
    end
end

--- Cycle a weapon mount's assigned group (1 -> 2 -> 3 -> 1).
---@param mountId string
function Meridian:cycleMountGroup(mountId)
    self.weaponGroups = self.weaponGroups or {}
    local cur = self.weaponGroups[mountId] or 1
    local nxt = (cur % 3) + 1
    self.weaponGroups[mountId] = nxt
    self._weaponMountsCachedFrame = nil
    self:syncWeaponGroups()
    if Sfx and Sfx.play then Sfx.play("ui_click", 0.50) end
    if self.notify then
        self:notify(string.format("Assigned mount to Weapon Group %d", nxt), { 0.75, 0.88, 1.0 })
    end
end

---@class (exact) WeaponMountStatus
---@field mountId string
---@field name string
---@field size? string
---@field group integer
---@field enabled boolean
---@field classLabel? string
---@field classKey? string
---@field rangeBand? string
---@field lockTag? string
---@field hitPct? integer
---@field distance? number
---@field optimal? number
---@field falloff number
---@field maxRange? number
---@field state string
---@field firing boolean
---@field glow number
---@field progress number
---@field remaining number
---@field target? string
---@field hostile boolean

---@return WeaponMountStatus[]
function Meridian:weaponMounts()
    local battery = self.playerBattery
    local playerShip = self.playerShip
    local renderFrame = self._renderFrame
    local list = self._weaponMountsList
    if not list then
        list = {}
        self._weaponMountsList = list
    end
    if renderFrame ~= nil
        and self._weaponMountsCachedFrame == renderFrame
        and self._weaponMountsCachedBattery == battery
        and self._weaponMountsCachedShip == playerShip
        and self._weaponMountsCachedTarget == self.target then
        return list
    end
    if not battery or not battery.mountIds then
        for i = #list, 1, -1 do
            list[i] = nil
        end
        if renderFrame ~= nil then
            self._weaponMountsCachedFrame = renderFrame
            self._weaponMountsCachedBattery = battery
            self._weaponMountsCachedShip = playerShip
            self._weaponMountsCachedTarget = self.target
        end
        return list
    end
    self:syncWeaponGroups()
    local playerValid = playerShip ~= nil and playerShip:isValid()
    local loadout = playerShip and playerValid and playerShip:get(ConstructComponents.Loadout) or nil
    local beaming = self._weaponMountsBeaming
    local beamingKeys = self._weaponMountsBeamingKeys
    if not beaming or not beamingKeys then
        beaming = {}
        beamingKeys = {}
        self._weaponMountsBeaming = beaming
        self._weaponMountsBeamingKeys = beamingKeys
    else
        for i = #beamingKeys, 1, -1 do
            beaming[beamingKeys[i]] = nil
            beamingKeys[i] = nil
        end
    end
    local beams = battery.beams
    if beams then
        for i = 1, #beams do
            local beamMountId = beams[i].mountId
            if beamMountId and not beaming[beamMountId] then
                beaming[beamMountId] = true
                beamingKeys[#beamingKeys + 1] = beamMountId
            end
        end
    end
    local aiOn = battery.control and battery.control:isActive()
    local triggerHeld = battery.control and battery.control.triggerHeld
    local pool = self._weaponMountsPool
    if not pool then
        pool = {}
        self._weaponMountsPool = pool
    end
    ---@type Position|nil
    local shipPos
    local shipPosResolved = false
    local mountIds = battery.mountIds
    local count = 0
    for i = 1, #mountIds do
        local mountId = mountIds[i]
        local mount = battery.turretsById[mountId]
        local turret = mount and mount.component
        if turret then
            local def = loadout and loadout:getWeapon(mountId)
            local weapon = WeaponSystem:tryResolveWeapon(turret)
            local cooldownMax = weapon and weapon.cooldown or 0
            local cooldown = turret.cooldown or 0
            local targetEntity = battery:getMountTarget(mountId)
            local firing = (turret.shotGlow or 0) > 0 or beaming[mountId] == true
            local gIdx = self.weaponGroups[mountId] or 1
            local groupOn = self.weaponGroupEnabled[gIdx] ~= false
            ---@type string
            local state
            if not groupOn or turret.silenced then
                state = "disabled"
            elseif firing then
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
            local profile = weapon and WeaponClassData.forWeapon(weapon) or nil
            local evalTarget = targetEntity or self.target
            ---@type string|nil
            local rangeBand
            ---@type integer|nil
            local hitPct
            ---@type string|nil
            local lockTag
            ---@type number|nil
            local targetDist
            if evalTarget and evalTarget:isValid()
                and (targetEntity ~= nil or evalTarget:get(ConstructComponents.Defense) ~= nil)
                and playerValid then
                if not shipPosResolved then
                    shipPos = self:shipPosition()
                    shipPosResolved = true
                end
                local tRb = evalTarget:get(PhysicsComponents.RigidBody)
                local tBody = tRb and tRb:getRigidBody()
                local tPos = tBody and tBody:getPos()
                if shipPos and tPos then
                    local dx, dy, dz = tPos.x - shipPos.x, tPos.y - shipPos.y, tPos.z - shipPos.z
                    local d = math.sqrt(dx * dx + dy * dy + dz * dz)
                    targetDist = d
                    local ch, _, tag, band = TurretHitModel.hitChance(
                        playerShip, evalTarget, weapon and weapon.range, nil, profile)
                    rangeBand = band or TurretHitModel.rangeBand(d, profile, weapon and weapon.range)
                    lockTag = tag
                    hitPct = math.floor(ch * 100 + 0.5)
                end
            end
            count = count + 1
            local entry = pool[count]
            local name = def and def.name or (weapon and weapon.name) or mountId
            local size = weapon and weapon.mountSizeClass or nil
            local classLabel = profile and profile.label or nil
            local classKey = profile and profile.key or nil
            local optimal = profile and profile.optimal or (weapon and weapon.range) or nil
            local falloff = profile and profile.falloff or 0
            local maxRange = weapon and weapon.range or nil
            local glow = turret.shotGlow or 0
            local progress = cooldownMax > 0 and math.max(0, math.min(1, 1 - cooldown / cooldownMax)) or 1
            local targetName = targetEntity and self:contactName(targetEntity) or nil
            local hostile = targetEntity ~= nil
            if not entry then
                entry = {
                    mountId = mountId,
                    name = name,
                    size = size,
                    group = gIdx,
                    enabled = groupOn,
                    classLabel = classLabel,
                    classKey = classKey,
                    rangeBand = rangeBand,
                    lockTag = lockTag,
                    hitPct = hitPct,
                    distance = targetDist,
                    optimal = optimal,
                    falloff = falloff,
                    maxRange = maxRange,
                    state = state,
                    firing = firing,
                    glow = glow,
                    progress = progress,
                    remaining = cooldown,
                    target = targetName,
                    hostile = hostile,
                }
                pool[count] = entry
            else
                entry.mountId = mountId
                entry.name = name
                entry.size = size
                entry.group = gIdx
                entry.enabled = groupOn
                entry.classLabel = classLabel
                entry.classKey = classKey
                entry.rangeBand = rangeBand
                entry.lockTag = lockTag
                entry.hitPct = hitPct
                entry.distance = targetDist
                entry.optimal = optimal
                entry.falloff = falloff
                entry.maxRange = maxRange
                entry.state = state
                entry.firing = firing
                entry.glow = glow
                entry.progress = progress
                entry.remaining = cooldown
                entry.target = targetName
                entry.hostile = hostile
            end
            list[count] = entry
        end
    end
    for i = #list, count + 1, -1 do
        list[i] = nil
    end
    if renderFrame ~= nil then
        self._weaponMountsCachedFrame = renderFrame
        self._weaponMountsCachedBattery = battery
        self._weaponMountsCachedShip = playerShip
        self._weaponMountsCachedTarget = self.target
    end
    return list
end

--- A hit for the battle text: the player's weapons' hits on others, others'
--- on the player, and kills either way. Hits from one weapon on one target
--- in quick succession (a beam's ticks, a burst) are added up into one line.
---@param event CombatLogEvent CombatLog's
function Meridian:battleText(event)
    if event.hazard then return end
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
    ---@type BattleLogEntry|nil
    local entry
    for i = #self.battleLog, 1, -1 do
        local e = self.battleLog[i]
        if e.key == key and now - e.updated < 0.6 and not e.killed then entry = e break end
    end
    if not entry then
        entry = { key = key, born = now, updated = now, damage = 0, hull = 0, hits = 0,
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
        elseif def and def.tool and def.tool.kind == "harrow" then
            -- (closing it, the same button stops)
            local job = self:harrowJobInfo()
            self:toggleHarrow(where, job and job.reverse)
        else
            self:toggleMining(where)
        end
    else
        self:fireFitting(index, ref)
    end
end

--- Drag one bar slot onto another (the HUD's action bar).
---@param from integer
---@param to integer
function Meridian:moveAction(from, to)
    local ship = PlayerFleet:active()
    if ship then ActionBar.move(ship, from, to) end
end

------------------------------------------------------------------------------
-- Standing moon mining: the realms' operations and the player's crews
------------------------------------------------------------------------------

--- Where a standing moon mining ship anchors: off a moon of this system
--- (one holding `itemId`, if any does; else the `salt`-th), on its far side
--- from the planet, `Config.game.moons.ops` standoff off the surface.
---@param itemId integer|nil
---@param salt integer
---@return {x: number, y: number, z: number}|nil spot, Entity|nil moon
function Meridian:lunarPost(itemId, salt)
    ---@type Entity[]
    local moons = {}
    ---@type Entity[]
    local holding = {}
    for _, b in ipairs(self.travelBodies or {}) do
        if b.kind == "moon" and b.entity and b.entity:isValid() then
            moons[#moons + 1] = b.entity
            if itemId and Moons.deposit(b.entity).itemId == itemId then holding[#holding + 1] = b.entity end
        end
    end
    local pool = #holding > 0 and holding or moons
    if #pool == 0 then return nil end
    local moon = pool[(math.abs(salt) % #pool) + 1]
    local rb = moon:get(PhysicsComponents.RigidBody)
    local body = rb and rb:getRigidBody()
    if not body then return nil end
    local m = body:getPos()
    local planet = Moons.parentOf(moon)
    local prb = planet and planet:isValid() and planet:get(PhysicsComponents.RigidBody)
    local pbody = prb and prb:getRigidBody()
    local p = pbody and pbody:getPos()
    ---@type number
    local dx = 1
    ---@type number
    local dy = 0
    ---@type number
    local dz = 0
    if p then
        dx, dy, dz = m.x - p.x, m.y - p.y, m.z - p.z
        local len = math.sqrt(dx * dx + dy * dy + dz * dz)
        if len > 1e-6 then dx, dy, dz = dx / len, dy / len, dz / len else dx, dy, dz = 1, 0, 0 end
    end
    -- Spread several ships around the far side
    local a = salt * 0.9
    local c, sn = math.cos(a) * 0.35, math.sin(a) * 0.35
    dx, dz = dx + c, dz + sn
    local len = math.sqrt(dx * dx + dy * dy + dz * dz)
    local r = body:getBoundingRadius() + Config.game.moons.ops.standoff
    return { x = m.x + dx / len * r, y = m.y + dy / len * r, z = m.z + dz / len * r }, moon
end

--- Write down what this system's moons hold (LunarOps.record): the minerals
--- the lunar operations and crews choose from.
function Meridian:recordMoons()
    ---@type integer[]
    local ids = {}
    ---@type table<integer, boolean>
    local seen = {}
    for _, b in ipairs(self.travelBodies or {}) do
        if b.kind == "moon" and b.entity and b.entity:isValid() then
            local id = Moons.deposit(b.entity).itemId
            if not seen[id] then seen[id] = true; ids[#ids + 1] = id end
        end
    end
    table.sort(ids)
    LunarOps.record(self.currentSystemId or 1, ids)
end

--- The realm's moon mining operation in this system (LunarOps.at), if it
--- runs one: its Bakunawa anchored off a moon, the realm's own ship.
function Meridian:spawnLunarOperation()
    self:stopLunarBeams()
    self.lunarOp = nil
    if not self.npcs then return end
    local op = LunarOps.at(self.currentSystemId or 1)
    if not op then return end
    local spot, moon = self:lunarPost(op.itemId, 0)
    if not spot then return end
    local record = self.npcs:spawn(Config.game.moons.ops.role, spot, 7577 + (self.currentSystemId or 1),
        { faction = op.polity.id })
    if record then
        record.lunarMoon = moon
        record.label = string.format("%s Lunar Extraction", op.polity.short)
        record.labelEntry.label = record.label
    end
    self.lunarOp = { op = op, record = record, acc = 0 }
end

--- The operation stocks the capital's trade hub while the player is here.
---@param dt number
function Meridian:updateLunarOperation(dt)
    local lunar = self.lunarOp
    local hub = self.stations and self.stations[1]
    if not lunar or not hub or not hub:isValid() then return end
    local stock = hub:get(EconomyComponents.Stock)
    if not stock then return end
    local id = lunar.op.itemId
    -- (whole units onto the shelf: the part of one carries)
    lunar.acc = (lunar.acc or 0) + LunarOps.supply(stock:count(id), StationTradeSystem:targetStock(hub, id), dt)
    if lunar.acc >= 1 then lunar.acc = lunar.acc - stock:add(id, math.floor(lunar.acc)) end
    lunar.acc = math.min(lunar.acc, 1)
end

--- The lances of the anchored Bakunawas (the realm's operation, the
--- player's crews), drawn while the player is within `moons.ops.beamRange`
--- of the ship: each its own beam (MiningBeam.new), from its bow to the
--- moon's face.
---@param dt number
function Meridian:updateLunarBeams(dt)
    local beams = self.lunarBeams
    if not beams then
        beams = {}
        self.lunarBeams = beams
    end
    local here = self:shipPosition()
    local range = Config.game.moons.ops.beamRange
    ---@type table<NpcRecord, boolean>
    local live = {}
    ---@param record NpcRecord|nil
    local function consider(record)
        local moon = record and record.lunarMoon
        if not record or not NpcSystem:isTargetable(record) or not moon or not moon:isValid() then return end
        local near = here ~= nil and here:distance(record.body:getPos()) <= range
        if not near then return end
        live[record] = true
        local beam = beams[record]
        if not beam then
            beam = MiningBeam.new()
            beams[record] = beam
        end
        beam:start(record.entity, moon, function()
            -- (from the bow toward the moon: the ship need not face it)
            local from = record.body:getPos()
            local rb = moon:get(PhysicsComponents.RigidBody)
            local mbody = rb and rb:getRigidBody()
            if not mbody then return from end
            local to = mbody:getPos()
            local dx, dy, dz = to.x - from.x, to.y - from.y, to.z - from.z
            local len = math.sqrt(dx * dx + dy * dy + dz * dz)
            if len < 1e-6 then return from end
            local k = record.body:getBoundingRadius() * 0.6 / len
            return Position(from.x + dx * k, from.y + dy * k, from.z + dz * k)
        end, "lance", true)
        beam:update(dt)
    end
    consider(self.lunarOp and self.lunarOp.record)
    for _, record in pairs(self.forceRecords or {}) do consider(record) end
    for record, beam in pairs(beams) do
        if not live[record] then
            beam:stop()
            beams[record] = nil
        end
    end
end

--- Put out every Bakunawa's lance (the system is left).
function Meridian:stopLunarBeams()
    for _, beam in pairs(self.lunarBeams or {}) do beam:stop() end
    self.lunarBeams = {}
end

--- What the pilots can see of the player's ship: nothing while it is docked,
--- a fraction of their range while it is cloaked.
end

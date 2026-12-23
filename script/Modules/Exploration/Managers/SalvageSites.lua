local Registry = require("Core.ECS.Registry")
local StarHazard = require("Modules.Exploration.Managers.StarHazard")
local SignalTracker = require("Modules.Sensors.SignalTracker")
local PhysicalEntity = require("Modules.PhysicalEntity")
local PhysicsComponents = require("Modules.Physics.Components")
local RenderingComponents = require("Modules.Rendering.Components")
local Items = require("Shared.Registries.Items")
local ExplorationData = require("Shared.Data.ExplorationData")
local PlayerCargo = require("Modules.Economy.Managers.PlayerCargo")
local PlayerBlueprints = require("Modules.Economy.Managers.PlayerBlueprints")
local LootSystem = require("Modules.Economy.Systems.LootSystem")
local FeedbackCue = require("Shared.Audio.FeedbackCue")
local ShipVoice = require("Shared.Audio.ShipVoice")
local Comms = require("Modules.NPC.Comms")
local DebrisImpact = require("Shared.Helpers.DebrisImpact")
local Copy = require("Shared.Copy")
local Units = require("Shared.Units")
local ShipNames = require("Shared.Generation.ShipNames")

--- Salvage Sites: hidden points of interest (ship wrecks, derelict vessels,
--- abandoned stations) scattered across each star system.
---
--- Discovery:
---   * Passive sensors: within `detectRange * scanRange * signatureRange` a
---     site shows as a faint cyan-teal "Salvage Signal" signature on the HUD
---     and System Map. Flying within `identifyRange * scanRange` discovers it,
---     revealing its name and archetype in the Overview, Map, and world labels.
---   * Beacon / Contract leads: accepting a Salvage Lead contract at a station
---     immediately reveals the target site's coordinates.
---
--- Gameplay:
---   * Salvageable hulks are stripped with a Tractor Beam Mk I (`tool.kind == "salvage"`)
---     in cycles, yielding Hull Scrap, Salvaged Electronics, Data Cubes, intact
---     ship modules/weapons, and rare Blueprint Copies (BPCs).
---   * Cargo Caches float among the debris and unlock automatically when the
---     player holds position within `cacheScanRange` for `cacheScanTime` seconds.
---   * Higher-tier sites may be guarded by pirate scavengers.
--- One wreck at a salvage site: stripped a charge at a time with a
--- Tractor Beam Mk I.
---@class (exact) SalvageHulk
---@field index integer its place in the site's list
---@field seed GameSeed
---@field offset { x: number, y: number, z: number } from the site's centre
---@field pos { x: number, y: number, z: number } in the system
---@field scale number
---@field maxCharges integer
---@field charges integer what is left to strip
---@field tumbleAxis { x: number, y: number, z: number }
---@field tumbleSpeed number radians a second
---@field tumbleAngle number
---@field entity Entity|nil while streamed in
---@field body RigidBody|nil while streamed in
---@field inWorld boolean
---@field site SalvageSite|nil the site it belongs to (a ship wreck's own one-hulk site)
---@field playerDrops SalvageDrop[]|nil the player's own wreck: what it holds
---@field vx number|nil drift velocity x
---@field vy number|nil drift velocity y
---@field vz number|nil drift velocity z
---@field spinBoost number|nil extra angular speed from collisions
---@field hitCooldown number|nil seconds until next collision damage
---@field age number|nil seconds alive (transient combat wrecks)
---@field lifetime number|nil max seconds before vanishing (transient combat wrecks)

--- A cargo cache at a salvage site, opened by holding position near it.
---@class (exact) SalvageCache
---@field index integer
---@field seed GameSeed
---@field offset { x: number, y: number, z: number }
---@field pos { x: number, y: number, z: number }
---@field opened boolean
---@field scanProgress number seconds held near it
---@field entity Entity|nil while streamed in
---@field body RigidBody|nil
---@field site SalvageSite|nil set when streamed in

--- A salvage site: a seeded system site, or the one-hulk site of a ship
--- wreck (`transient`, with only the fields the loot rolls need).
---@class (exact) SalvageSite
---@field transient boolean|nil a ship wreck's: not saved, not on the map
---@field id integer|nil
---@field key string|nil "sysId:siteId"
---@field systemId integer|nil
---@field seed GameSeed|nil
---@field archetype string key in `ExplorationData.salvage().archetypes`
---@field archetypeLabel string
---@field tier integer
---@field name string
---@field position { x: number, y: number, z: number }|nil
---@field loudness number|nil
---@field discovered boolean|nil
---@field cleared boolean|nil
---@field guardsSpawned boolean|nil
---@field hasGuards boolean|nil
---@field gen integer|nil how many sites stood at its place before it
---@field clearedAt number|nil the game clock when it was cleared
---@field battle boolean|nil wreckage the border war left
---@field guardCount integer|nil
---@field contractDefenderRoles string[]|nil
---@field streamed boolean|nil hulks and caches spawned
---@field anchorEntity Entity|nil
---@field anchorBody RigidBody|nil
---@field hulks SalvageHulk[]
---@field caches SalvageCache[]

--- What is kept of a site between visits (and saved).
---@class (exact) SalvageSitePersisted
---@field discovered boolean|nil
---@field cleared boolean|nil
---@field guardsSpawned boolean|nil
---@field hulkCharges integer[]|nil
---@field openedCaches boolean[]|nil
---@field gen integer|nil how many sites stood at this place before this one
---@field clearedAt number|nil the game clock when it was cleared

--- Wreckage a strike in the border war left in a system the player was not
--- in: a site of its own until it is cleared or drifts off.
---@class (exact) SalvageBattle
---@field systemId integer
---@field id integer the site's id in its system (BATTLE_ID_BASE and up)
---@field seed integer
---@field at number the game clock when the fighting was
---@field archetype string "wreck" or "derelict"

---@class (exact) SalvageDrop
---@field id integer
---@field units integer
---@field name string|nil

---@class (exact) SalvageBlueprintDrop
---@field name string
---@field runs integer

---@class (exact) SalvageVanishing
---@field entity Entity
---@field body RigidBody|nil
---@field scale number
---@field t number
---@field light PointLightComponent|nil
---@field intensity number

---@class (exact) SalvageMapEntry
---@field entity Entity
---@field position { x: number, y: number, z: number }
---@field label string
---@field color number[]
---@field salvage boolean
---@field discovered boolean|nil
---@field cleared boolean|nil
---@field signature boolean|nil
---@field loudness number|nil
---@field offset { x: number, y: number, z: number }|nil
---@field uncertainty number|nil
---@field trackKey string|nil
---@field site SalvageSite

---@class (exact) SalvageSites
---@field sites SalvageSite[] sites in the current star system
---@field shipWrecks SalvageHulk[] transient combat ship wrecks in the current system
---@field vanishing SalvageVanishing[] stripped wrecks / opened caches shrinking away
---@field wreckSeq integer
---@field persisted table<string, SalvageSitePersisted> per-site state keyed by "sysId:siteId"
---@field battles SalvageBattle[] wreckage the border war has left, every system's
---@field battleSeq integer the last battle site's id
---@field currentSystemId integer|nil
---@field world Physics|nil
---@field scanTimer number
local SalvageSites = {
    sites = {},
    shipWrecks = {},
    vanishing = {},
    wreckSeq = 0,
    persisted = {},
    battles = {},
    battleSeq = 0,
    currentSystemId = nil,
    world = nil,
    scanTimer = 0,
}

local WRECK_PREFIXES = { "Shattered", "Broken", "Drifting", "Scorched", "Split", "Burned" }
local WRECK_NOUNS = { "Convoy", "Freighter", "Escort", "Skiff", "Barge", "Cutter", "Liner" }
local DERELICT_PREFIXES = { "Derelict", "Ghost", "Silent", "Adrift", "Cold", "Lost" }
local DERELICT_NOUNS = { "Corvette", "Frigate", "Hauler", "Cruiser", "Surveyor", "Tender" }
local STATION_PREFIXES = { "Abandoned", "Silent", "Decommissioned", "Dark", "Ruined", "Hollow" }
local STATION_NOUNS = { "Outpost", "Relay", "Depot", "Listening Post", "Hullworks", "Waystation" }
local CAPITAL_PREFIXES = { "Shattered", "Fallen", "Sundered", "Hulking", "Broken", "Dead" }
local CAPITAL_NOUNS = { "Dreadnought", "Carrier", "Battleship", "Titan", "Flagship", "Juggernaut" }

---@type table<SalvageNamePool, { prefixes: string[], nouns: string[], numbered: boolean }>
local NAME_POOLS = {
    wreck    = { prefixes = WRECK_PREFIXES,    nouns = WRECK_NOUNS,    numbered = false },
    derelict = { prefixes = DERELICT_PREFIXES, nouns = DERELICT_NOUNS, numbered = false },
    station  = { prefixes = STATION_PREFIXES,  nouns = STATION_NOUNS,  numbered = true },
    capital  = { prefixes = CAPITAL_PREFIXES,  nouns = CAPITAL_NOUNS,  numbered = false },
}

local cacheModelCache = nil

local function cfg()
    return ExplorationData.salvage()
end

---@param systemId integer|nil
---@param siteId integer|nil
---@return string
local function siteKey(systemId, siteId)
    return string.format("%d:%d", systemId or 1, siteId or 1)
end

--- Battle sites' ids start here, clear of a system's own places.
local BATTLE_ID_BASE = 1000

--- Proximity radius around an active salvage site that counts as debris clutter for sensors.
local DEBRIS_FIELD_RADIUS = Units.km(45)

--- The game clock (`simTime`).
---@return number
local function now()
    return Meridian and Meridian.simTime or 0
end

--- Whether a cleared place has been empty long enough for a new site: its
--- own draw from the config's range for the `gen`-th site there.
---@param key string
---@param gen integer
---@param clearedAt number|nil
---@return boolean
local function respawnDue(key, gen, clearedAt)
    if not clearedAt then return false end
    local range = cfg().respawnAfter
    local h = 0
    for i = 1, #key do h = (h * 31 + key:byte(i)) % 2147483647 end
    local delay = range[1] + RNG.Create(h + gen * 7919 + 1):getUniform() * (range[2] - range[1])
    return now() - clearedAt >= delay
end

---@param name string|nil
---@return ItemDefinition|nil
local function itemByName(name)
    if not name then return nil end
    local def = Items:getByName(name)
    if def then return def end
    return Items.byName and Items.byName[name:gsub("[^%w]", "")]
end

---@param a {x: number, y: number, z: number}
---@param b {x: number, y: number, z: number}
---@return number
local function distance3(a, b)
    local dx = a.x - b.x
    local dy = a.y - b.y
    local dz = a.z - b.z
    return math.sqrt(dx * dx + dy * dy + dz * dz)
end

local function getCacheModel()
    if cacheModelCache then return cacheModelCache end
    local PropModels = require("Shared.Gen.Models.PropModels")
    cacheModelCache = PropModels.getSalvageCacheModel()
    return cacheModelCache
end

---@param wreckStyle SalvageWreckStyle
---@param seed GameSeed
---@return MeshWithMaterial[] meshes { mesh, material } each
local function buildHulkMesh(wreckStyle, seed)
    local PropModels = require("Shared.Gen.Models.PropModels")
    local ok, meshes = pcall(PropModels.buildWreck, wreckStyle, seed)
    if ok and meshes and #meshes > 0 then
        return meshes
    end
    local Materials = require("Shared.Registries.Materials")
    local mesh = Mesh.Box(2)
    mesh:scale(2.2, 0.8, 1.2)
    local mat = Materials.Metal and Materials.Metal:instance() or Materials.DebugColor:instance()
    return { { mesh = mesh, material = mat } }
end

--- What a lost ship leaves: its own hull broken up, at the size it was.
---@param ship Entity|nil
---@param seed GameSeed
---@param scale number the wreck's scale if the ship has no body to take it from
---@return MeshWithMaterial[] meshes
---@return number scale
local function wreckOf(ship, seed, scale)
    local parts = ship and ship._baseRenderMeshes
    if not (ship and parts) then return buildHulkMesh("ship_wreck", seed), scale end
    local cmp = ship:get(PhysicsComponents.RigidBody)
    local body = cmp and cmp:getRigidBody()
    return require("Shared.Gen.Models.HullWreck").of(parts, seed), body and body:getScale() or scale
end

---@param name string
---@param seed GameSeed
---@param pos {x: number, y: number, z: number}
---@param scale number
---@param meshes MeshWithMaterial[]|nil
---@param lightColor Color|nil
---@param lightRadius number|nil
---@param lightIntensity number|nil
---@param collidable boolean
---@return Entity, RigidBody
local function createStaticEntity(name, seed, pos, scale, meshes, lightColor, lightRadius, lightIntensity, collidable)
    ---@type Component[]
    local comps = {
        PhysicsComponents.RigidBody(),
    }
    if lightColor then
        comps[#comps + 1] = RenderingComponents.PointLight(lightColor, lightRadius or 0.08, lightIntensity or 2.5)
    end
    if meshes then
        comps[#comps + 1] = RenderingComponents.Render(meshes)
    end
    local entity = PhysicalEntity(name, seed, unpack(comps))
    local rb = RigidBody.CreateSphere()
    rb:setKinematic(true)
    rb:setCollidable(collidable == true)
    rb:setPos(Position(pos.x, pos.y, pos.z))
    rb:setScale(scale)
    local rbCmp = entity:get(PhysicsComponents.RigidBody)
    if rbCmp then rbCmp:setRigidBody(rb) end
    local tr = entity:get(PhysicsComponents.Transform)
    if tr then
        tr:setPos(Position(pos.x, pos.y, pos.z))
        tr:setScale(scale)
    end
    return entity, rb
end

---@param self SalvageSites
---@param entity Entity|nil
---@param body RigidBody|nil
---@param inWorld boolean|nil
local function destroyEntity(self, entity, body, inWorld)
    if self.world and inWorld and body then
        pcall(function() self.world:removeRigidBody(body) end)
    end
    if entity and entity:isValid() then
        Registry:destroyEntity(entity, Enums.Registry.EntityDestroyMode.DestroyChildren)
    end
end

--- Seconds a stripped wreck or an opened cache takes to shrink away.
local VANISH_TIME = 1.4

---@param rng RNG
---@param hostility number|nil
---@return string key, SalvageArchetype archetype the config entry
local function pickArchetype(rng, hostility)
    local c = cfg()
    local archetypes = c.archetypes
    local h = tonumber(hostility) or 0
    ---@type { key: string, cfg: SalvageArchetype, w: number }[]
    local eligible = {}
    local total = 0
    for _, key in ipairs(c.archetypeOrder) do
        local a = archetypes[key]
        if a and h >= (a.minHostility or 0) and h <= (a.maxHostility or 99) then
            local w = a.weight * (1 + h * a.hostilityWeightScale)
            eligible[#eligible + 1] = { key = key, cfg = a, w = w }
            total = total + w
        end
    end
    if #eligible == 0 then
        local firstKey = c.archetypeOrder[1] or "wreck"
        return firstKey, archetypes[firstKey]
    end
    local roll = rng:getUniform() * total
    local acc = 0
    for _, e in ipairs(eligible) do
        acc = acc + e.w
        if roll <= acc then return e.key, e.cfg end
    end
    return eligible[1].key, eligible[1].cfg
end

--- The hull names already on a system's sites.
---@param sites SalvageSite[]
---@return table<string, boolean>
local function hullNamesIn(sites)
    ---@type table<string, boolean>
    local used = {}
    for _, site in ipairs(sites) do
        local quoted = site.name:match("'(.+)'$")
        if quoted then used[quoted:gsub("%-%d+$", "")] = true end
    end
    return used
end

---@param archCfg SalvageArchetype
---@param rng RNG
---@param index integer
---@param used table<string, boolean> hull names taken in this system
---@return string
local function generateSiteName(archCfg, rng, index, used)
    local callsign = ShipNames.hull(rng, used)
    local pool = NAME_POOLS[archCfg.namePool] or NAME_POOLS.wreck
    local pre = pool.prefixes[rng:getInt(1, #pool.prefixes)]
    local noun = pool.nouns[rng:getInt(1, #pool.nouns)]
    if pool.numbered then
        return string.format("%s %s '%s-%d'", pre, noun, callsign, index)
    end
    return string.format("%s %s '%s'", pre, noun, callsign)
end

--- Pick a safe position in the star system away from planets/stars.
---@param game Meridian
---@param rng RNG
---@param existing SalvageSite[]
---@return {x: number, y: number, z: number}
local function pickSitePosition(game, rng, existing)
    ---@type { pos: { x: number, y: number, z: number }, radius: number }[]
    local avoid = {}
    local docks = game.npcs and game.npcs.places and game.npcs.places.docks or {}
    for _, d in ipairs(docks) do
        if d.position then
            avoid[#avoid + 1] = { pos = d.position, radius = 4.0e4 }
        end
    end
    -- Also avoid origin (star)
    avoid[#avoid + 1] = { pos = { x = 0, y = 0, z = 0 }, radius = 4.0e6 }

    -- Pick an orbital radius between 0.6 AU and 5.5 AU (1 AU ~ 1.5e7 game units)
    local AU = 1.5e7
    for _ = 1, 24 do
        local r = AU * (0.6 + rng:getUniform() * 4.9)
        local angle = rng:getUniform() * math.pi * 2
        local y = (rng:getUniform() * 2 - 1) * AU * 0.12
        local pos = { x = math.cos(angle) * r, y = y, z = math.sin(angle) * r }
        local ok = true
        for _, a in ipairs(avoid) do
            if distance3(pos, a.pos) < a.radius then
                ok = false
                break
            end
        end
        if ok then
            for _, other in ipairs(existing) do
                if distance3(pos, other.position) < 4.0e6 then
                    ok = false
                    break
                end
            end
        end
        if ok then return StarHazard.keepOut(game, pos) end
    end
    local r = AU * (1.2 + rng:getUniform() * 2.5)
    local angle = rng:getUniform() * math.pi * 2
    return StarHazard.keepOut(game, { x = math.cos(angle) * r, y = 0, z = math.sin(angle) * r })
end

--- Reset all salvage state for a new galaxy.
function SalvageSites:reset()
    self:clear()
    self.persisted = {}
    self.battles = {}
    self.battleSeq = 0
    self.currentSystemId = nil
end

--- A stripped wreck or an opened cache: no longer the site's (its label is
--- gone, nothing can bump into it) and shrinking away over VANISH_TIME,
--- its light dimming with it, then destroyed (`updateVanishing`).
---@param entity Entity|nil
---@param body RigidBody|nil
---@param inWorld boolean whether the body is in the physics world
---@param scale number its size now
function SalvageSites:vanish(entity, body, inWorld, scale)
    if not (entity and entity:isValid()) then return end
    if self.world and inWorld and body then
        pcall(function() self.world:removeRigidBody(body) end)
    end
    local light = entity:get(RenderingComponents.PointLight)
    self.vanishing = self.vanishing or {}
    self.vanishing[#self.vanishing + 1] = {
        entity = entity, body = body, scale = scale, t = 0,
        light = light, intensity = light and light.intensity or 0,
    }
end

--- Each frame: the vanishing shrink (easing in and out), and go once gone.
---@param dt number
function SalvageSites:updateVanishing(dt)
    local list = self.vanishing
    if not list then return end
    for i = #list, 1, -1 do
        local v = list[i]
        v.t = v.t + dt
        local u = math.min(1, v.t / VANISH_TIME)
        if u >= 1 or not v.entity:isValid() then
            destroyEntity(self, v.entity, v.body, false)
            table.remove(list, i)
        else
            local k = 1 - u * u * (3 - 2 * u)
            local scale = v.scale * math.max(0.01, k)
            if v.body then v.body:setScale(scale) end
            local tr = v.entity:get(PhysicsComponents.Transform)
            if tr then tr:setScale(scale) end
            if v.light then v.light:setIntensity(v.intensity * k * k) end
        end
    end
end

--- Remove all live entities for the current system.
function SalvageSites:clear()
    -- Whatever was still vanishing goes at once
    for _, v in ipairs(self.vanishing or {}) do destroyEntity(self, v.entity, v.body, false) end
    self.vanishing = {}
    for _, site in ipairs(self.sites) do
        self:despawnSiteContents(site)
        if site.anchorEntity then
            destroyEntity(self, site.anchorEntity, site.anchorBody, false)
            site.anchorEntity = nil
            site.anchorBody = nil
        end
    end
    for _, h in ipairs(self.shipWrecks or {}) do
        destroyEntity(self, h.entity, h.body, h.inWorld)
        h.entity, h.body, h.inWorld = nil, nil, false
    end
    self.shipWrecks = {}
    self.sites = {}
    self.world = nil
end

--- Populate deterministic salvage sites for the current star system.
---@param game Meridian
function SalvageSites:enterSystem(game)
    self:clear()
    if not game or not game:isTravelGame() then return end
    self.world = game.world
    self.currentSystemId = game.currentSystemId or 1

    local sys = game.galaxy and game.galaxy.systems and game.galaxy.systems[self.currentSystemId]
    local baseSeed = (sys and sys.seed or game.seed or 42) + 918273 + self.currentSystemId * 7919
    local rng = RNG.Create(baseSeed)
    local c = cfg()
    local _, index = game:currentHostility()
    local hostility = index or 0
    local count = rng:getInt(c.sitesPerSystem[1], c.sitesPerSystem[2])
    local sysId = self.currentSystemId

    for i = 1, count do
        local key = siteKey(sysId, i)
        local saved = self.persisted[key]
        local gen = saved and saved.gen or 0
        -- Cleared long enough ago: something else has come to rest there
        if saved and saved.cleared and respawnDue(key, gen, saved.clearedAt) then
            gen = gen + 1
            ---@type SalvageSitePersisted
            local fresh = { gen = gen }
            saved = fresh
            self.persisted[key] = saved
        end
        -- Each place draws its site on its own, so one changing leaves the others be
        self:buildSite(game, RNG.Create(baseSeed + i * 6271 + gen * 104729), baseSeed + gen * 99991,
            i, key, saved, gen, hostility, nil)
    end

    -- What the fighting here left while the player was elsewhere
    self:pruneBattles()
    for _, b in ipairs(self.battles) do
        if b.systemId == sysId then
            local key = siteKey(sysId, b.id)
            self:buildSite(game, RNG.Create(b.seed), b.seed, b.id, key, self.persisted[key], 0, hostility, b)
        end
    end
end

--- Build one site and add it to the system's: the `gen`-th to stand at
--- place `i`, or the wreckage a battle left (`battle`).
---@param game Meridian
---@param rng RNG the site's own draw
---@param baseSeed GameSeed
---@param i integer the site's id
---@param key string
---@param saved SalvageSitePersisted|nil
---@param gen integer
---@param hostility integer
---@param battle SalvageBattle|nil
function SalvageSites:buildSite(game, rng, baseSeed, i, key, saved, gen, hostility, battle)
    local archetype, archCfg = pickArchetype(rng, hostility)
    if battle then
        local battleCfg = cfg().archetypes[battle.archetype]
        if battleCfg then
            archetype, archCfg = battle.archetype, battleCfg
        end
    end
    local pos = pickSitePosition(game, rng, self.sites)

    local hulkCount = rng:getInt(archCfg.hulks[1], archCfg.hulks[2])
    local cacheCount = rng:getInt(archCfg.caches[1], archCfg.caches[2])
    local centeredPrimary = archCfg.primaryScale > archCfg.secondaryScale
    local hulks = {} ---@type SalvageHulk[]
    for h = 1, hulkCount do
        local ang = (h / hulkCount) * math.pi * 2 + rng:getUniform() * 0.8
        local dist = (h == 1 and centeredPrimary) and 0
            or (0.6 + rng:getUniform() * 1.4)
        local offset = {
            x = math.cos(ang) * dist,
            y = (rng:getUniform() * 2 - 1) * 0.35,
            z = math.sin(ang) * dist,
        }
        local scale = (h == 1) and archCfg.primaryScale or archCfg.secondaryScale
        local maxCharges = rng:getInt(archCfg.charges[1], archCfg.charges[2])
        local savedCharges = saved and saved.hulkCharges and saved.hulkCharges[h]
        hulks[h] = {
            index = h,
            seed = baseSeed + i * 101 + h * 17,
            offset = offset,
            pos = { x = pos.x + offset.x, y = pos.y + offset.y, z = pos.z + offset.z },
            scale = scale,
            maxCharges = maxCharges,
            charges = savedCharges ~= nil and savedCharges or maxCharges,
            tumbleAxis = {
                x = rng:getUniform() * 2 - 1,
                y = rng:getUniform() * 2 - 1,
                z = rng:getUniform() * 2 - 1,
            },
            tumbleSpeed = 0.04 + rng:getUniform() * 0.08,
            tumbleAngle = rng:getUniform() * math.pi * 2,
            entity = nil,
            body = nil,
            inWorld = false,
        }
    end

    local caches = {} ---@type SalvageCache[]
    for k = 1, cacheCount do
        local ang = rng:getUniform() * math.pi * 2
        local dist = 0.45 + rng:getUniform() * 1.1
        local offset = {
            x = math.cos(ang) * dist,
            y = (rng:getUniform() * 2 - 1) * 0.3,
            z = math.sin(ang) * dist,
        }
        local opened = saved and saved.openedCaches and saved.openedCaches[k] == true or false
        caches[k] = {
            index = k,
            seed = baseSeed + i * 211 + k * 29,
            offset = offset,
            pos = { x = pos.x + offset.x, y = pos.y + offset.y, z = pos.z + offset.z },
            opened = opened,
            scanProgress = 0,
            entity = nil,
            body = nil,
        }
    end

    ---@type SalvageSite
    local site = {
        id = i,
        key = key,
        systemId = self.currentSystemId,
        seed = baseSeed + i * 37,
        archetype = archetype,
        archetypeLabel = battle and "Battle wreckage" or archCfg.label,
        tier = archCfg.tier,
        name = generateSiteName(archCfg, rng, i, hullNamesIn(self.sites)),
        gen = gen,
        clearedAt = saved and saved.clearedAt or nil,
        battle = battle ~= nil or nil,
        position = pos,
        loudness = archCfg.loudness,
        discovered = saved and saved.discovered == true or false,
        cleared = saved and saved.cleared == true or false,
        guardsSpawned = saved and saved.guardsSpawned == true or false,
        hasGuards = rng:getUniform() < archCfg.guardChance,
        guardCount = rng:getInt(archCfg.guardCount[1], archCfg.guardCount[2]),
        contractId = nil,
        streamed = false,
        anchorEntity = nil,
        anchorBody = nil,
        hulks = hulks,
        caches = caches,
    }

    -- Always create the lightweight anchor entity so SystemMap, SystemMap3D,
    -- and HUD signature markers can project both undiscovered signals and
    -- discovered sites; only discovered sites receive a world label.
    self:ensureAnchor(site)

    self.sites[#self.sites + 1] = site
end

---@param site SalvageSite|nil
function SalvageSites:syncPersisted(site)
    if not site or site.transient then return end
    ---@type integer[]
    local hulkCharges = {}
    for i, h in ipairs(site.hulks) do hulkCharges[i] = h.charges end
    ---@type boolean[]
    local openedCaches = {}
    for i, c in ipairs(site.caches) do openedCaches[i] = c.opened end
    self.persisted[site.key --[[@as string]]] = {
        discovered = site.discovered,
        cleared = site.cleared,
        guardsSpawned = site.guardsSpawned,
        hulkCharges = hulkCharges,
        openedCaches = openedCaches,
        gen = site.gen,
        clearedAt = site.clearedAt,
    }
end

--- A strike in the border war on a system the player is not in: now and
--- then it leaves wreckage there to find, the oldest drifting off when the
--- system has too much.
---@param systemId integer
---@param rng RNG
function SalvageSites:recordBattle(systemId, rng)
    local c = cfg()
    if systemId == self.currentSystemId or rng:getUniform() >= c.battleChance then return end
    self.battleSeq = self.battleSeq + 1
    self.battles[#self.battles + 1] = {
        systemId = systemId,
        id = BATTLE_ID_BASE + self.battleSeq,
        seed = rng:getInt(1, 2147483646),
        at = now(),
        archetype = rng:getUniform() < 0.3 and "derelict" or "wreck",
    }
    self:pruneBattles()
end

--- Drop battle wreckage that is cleared, has drifted off with age, or is
--- past the most a system keeps (the oldest first).
function SalvageSites:pruneBattles()
    local c = cfg()
    local t = now()
    ---@type table<integer, integer>
    local perSystem = {}
    for i = #self.battles, 1, -1 do
        local b = self.battles[i]
        local key = siteKey(b.systemId, b.id)
        local p = self.persisted[key]
        local n = perSystem[b.systemId] or 0
        local live = b.systemId == self.currentSystemId
        if not live and ((p and p.cleared) or t - b.at > c.battleLifetime or n >= c.battlesPerSystem) then
            table.remove(self.battles, i)
            self.persisted[key] = nil
        else
            perSystem[b.systemId] = n + 1
        end
    end
end

--- Create the lightweight site anchor entity so Overview, Map, and AutoPilot
--- can target/approach/warp to a salvage site (and signatures can project it).
---@param site SalvageSite
function SalvageSites:ensureAnchor(site)
    if not (site.anchorEntity and site.anchorEntity:isValid()) then
        local entity, body = createStaticEntity(
            "SalvageSite",
            site.seed,
            site.position,
            0.15,
            nil,
            nil,
            nil,
            nil,
            false
        )
        site.anchorEntity = entity
        site.anchorBody = body
    end
end

--- Mark a site as discovered (either via passive sensors or a station lead).
---@param site SalvageSite|nil
---@param game Meridian|nil
---@param silent boolean|nil
function SalvageSites:discoverSite(site, game, silent)
    if not site or site.discovered then return end
    site.discovered = true
    self:ensureAnchor(site)
    self:syncPersisted(site)
    if not site.transient then
        local sysId = site.systemId or (game and game.currentSystemId) or self.currentSystemId
        if sysId then
            require("Modules.Exploration.Managers.SystemSurveyLog"):recordSalvageSite(sysId, site, game)
        end
    end
    if not silent and game then
        FeedbackCue.emit("discovery_salvage")
        ShipVoice.play("salvage_detected", { skipCue = true })
        require("Modules.Progression.ProfessionTracks"):addXp("explorer", 15, game)
        game:notify(string.format("Salvage site discovered: %s (%s)", site.name, site.archetypeLabel),
            { 0.25, 0.92, 0.85 })
        Comms.emitSalvageLog(game, site, "discover")
    end
end

--- Reveal a site by id (used by Salvage Lead contracts).
---@param systemId integer
---@param siteId integer
---@param game Meridian|nil
---@param contract Contract|nil optional salvage contract specifying defender escalation
---@return SalvageSite|nil
function SalvageSites:revealSite(systemId, siteId, game, contract)
    local key = siteKey(systemId, siteId)
    local p = self.persisted[key] or {}
    p.discovered = true
    self.persisted[key] = p
    if self.currentSystemId == systemId then
        for _, site in ipairs(self.sites) do
            if site.id == siteId then
                if contract and (contract.defenders or 0) > 0 and not site.guardsSpawned then
                    site.hasGuards = true
                    site.guardCount = math.max(site.guardCount or 0, contract.defenders)
                    if type(contract.defenderRoles) == "table" and #contract.defenderRoles > 0 then
                        site.contractDefenderRoles = contract.defenderRoles
                    end
                end
                self:discoverSite(site, game, true)
                return site
            end
        end
    end
    return nil
end

--- Pick an uncleared salvage site in the current system for a Salvage Lead contract.
--- When `minSiteTier` is provided, prefers sites at or above that tier, falling back
--- to the highest-tier uncleared sites available.
---@param rng RNG|nil
---@param minSiteTier integer|nil
---@return SalvageSite|nil
function SalvageSites:pickContractSite(rng, minSiteTier)
    local wantTier = tonumber(minSiteTier) or 1
    ---@type SalvageSite[]
    local preferred = {}
    ---@type SalvageSite[]
    local all = {}
    local maxTier = 0
    for _, site in ipairs(self.sites) do
        if not site.cleared then
            all[#all + 1] = site
            local t = site.tier or 1
            if t > maxTier then maxTier = t end
            if t >= wantTier then
                preferred[#preferred + 1] = site
            end
        end
    end
    ---@type SalvageSite[]
    local candidates = preferred
    if #candidates == 0 then
        if #all == 0 then return nil end
        if wantTier > 1 then
            candidates = {}
            for _, site in ipairs(all) do
                if (site.tier or 1) >= maxTier then
                    candidates[#candidates + 1] = site
                end
            end
        else
            candidates = all
        end
    end
    if #candidates == 0 then return nil end
    local idx = rng and rng:getInt(1, #candidates) or math.random(1, #candidates)
    return candidates[idx]
end

--- Spawn physical hulks and cargo caches when the player enters streamRange.
---@param site SalvageSite
function SalvageSites:spawnSiteContents(site)
    if site.streamed then return end
    site.streamed = true
    local archCfg = cfg().archetypes[site.archetype]
    local wreckStyle = archCfg and archCfg.wreckStyle or "ship_wreck"
    for _, h in ipairs(site.hulks) do
        -- (A stripped hulk shrank away when its last charge was taken)
        if h.charges > 0 then
            local meshes = buildHulkMesh(wreckStyle, h.seed)
            local entity, body = createStaticEntity(
                "SalvageHulk",
                h.seed,
                h.pos,
                h.scale,
                meshes,
                nil, nil, nil,
                true
            )
            if self.world and body then
                pcall(function() self.world:addRigidBody(body) end)
                h.inWorld = true
            end
            h.entity = entity
            h.body = body
            h.site = site
        end
    end

    for _, cache in ipairs(site.caches) do
        if not cache.opened then
            local entity, body = createStaticEntity(
                "SalvageCache",
                cache.seed,
                cache.pos,
                0.015,
                getCacheModel(),
                Color(0.20, 0.95, 0.88, 1.0),
                0.15,
                3.0,
                false
            )
            cache.entity = entity
            cache.body = body
            cache.site = site
        end
    end
end

---@param site SalvageSite
function SalvageSites:despawnSiteContents(site)
    if not site.streamed then return end
    site.streamed = false
    for _, h in ipairs(site.hulks) do
        destroyEntity(self, h.entity, h.body, h.inWorld)
        h.entity, h.body, h.inWorld = nil, nil, false
    end
    for _, cache in ipairs(site.caches) do
        destroyEntity(self, cache.entity, cache.body, false)
        cache.entity, cache.body = nil, nil
    end
end

--- Spawn pirate scavengers guarding a salvage site once.
---@param site SalvageSite
---@param game Meridian|nil
function SalvageSites:spawnGuards(site, game)
    if site.guardsSpawned or not site.hasGuards or site.cleared then return end
    site.guardsSpawned = true
    self:syncPersisted(site)
    if not game or not game.npcs or not game.npcs.spawn then return end
    local archCfg = cfg().archetypes[site.archetype]
    local roles = site.contractDefenderRoles or (archCfg and archCfg.guardRoles)
    local rng = RNG.Create(site.seed + 555)
    local spawned = 0
    for i = 1, site.guardCount do
        local ang = (i / math.max(1, site.guardCount)) * math.pi * 2
        local dist = 1.8 + rng:getUniform() * 1.2
        local pos = Position(
            site.position.x + math.cos(ang) * dist,
            site.position.y + (rng:getUniform() * 2 - 1) * 0.4,
            site.position.z + math.sin(ang) * dist
        )
        local role = (roles and (roles[i] or roles[#roles])) or "pirateScout"
        local rec = game.npcs:spawn(role, pos, site.seed + 900 + i)
        if rec then spawned = spawned + 1 end
    end
    if spawned > 0 then
        game:notify(string.format("%d pirate scavenger%s at %s.",
            spawned, spawned == 1 and "" or "s", site.name), { 1.0, 0.42, 0.32 })
    end
end

--- Roll loot for a salvage cycle or a cracked cargo cache.
---@param site SalvageSite
---@param rng RNG
---@param mult integer
---@param isCache boolean
---@return SalvageDrop[] drops, SalvageBlueprintDrop|nil bpc
function SalvageSites:rollLoot(site, rng, mult, isCache)
    local c = cfg()
    local archCfg = c.archetypes[site.archetype] or c.archetypes.wreck
    ---@type SalvageDrop[]
    local drops = {}
    ---@param name string
    ---@param count integer
    local function addDrop(name, count)
        if count <= 0 then return end
        local def = itemByName(name)
        if def then drops[#drops + 1] = { id = def.id, name = def.displayName, units = count } end
    end

    local salvMult = require("Modules.Progression.ProfessionTracks"):multiplier("salvager")
    local tableDrops = isCache and c.cacheDrops or c.hulkDrops
    local tierMult = site.tier * (isCache and 1 or mult)
    for _, entry in ipairs(tableDrops or {}) do
        if site.tier >= (entry.minTier or 1) then
            local rollChance = (entry.chance or 1.0) + (entry.tierChance or 0) * site.tier
            if rollChance >= 1.0 or rng:getUniform() < rollChance then
                local lo = entry.min or 1
                local hi = math.max(lo, entry.max or lo)
                local count = (lo == hi) and lo or rng:getInt(lo, hi)
                if entry.scaleByTier then count = count * tierMult end
                if salvMult ~= 1.0 then
                    local scaled = count * salvMult
                    local whole = math.floor(scaled)
                    if rng:getUniform() < (scaled - whole) then whole = whole + 1 end
                    count = whole
                end
                addDrop(entry.item, count)
            end
        end
    end

    -- Intact module / weapon drop (boosted by Salvager profession rank)
    local modChance = math.min(1.0, archCfg.moduleChance * (isCache and 1.8 or 1.0) * salvMult)
    if rng:getUniform() < modChance then
        local rareChance = math.min(1.0, archCfg.rareModuleChance * salvMult)
        local pool = (rng:getUniform() < rareChance) and c.rareModulePool or c.modulePool
        if pool and #pool > 0 then
            addDrop(pool[rng:getInt(1, #pool)], 1)
        end
    end

    -- Blueprint Copy (BPC) drop
    local bpc = nil
    local bpcChance = archCfg.bpcChance * (isCache and 1.7 or 0.75)
    if rng:getUniform() < bpcChance then
        local recipe = PlayerBlueprints:randomDrop(rng)
        if recipe then
            local runs = rng:getInt(1, 2 + site.tier)
            PlayerBlueprints:grantCopy(recipe.id, runs)
            bpc = { name = recipe.displayName, runs = runs }
        end
    end

    return drops, bpc
end

--- Deliver rolled drops into the player's hold (overflow dropped as a canister).
---@param game Meridian|nil
---@param pos {x: number, y: number, z: number}|nil
---@param drops SalvageDrop[]
---@param bpc SalvageBlueprintDrop|nil
---@param prefix string
function SalvageSites:grantDrops(game, pos, drops, bpc, prefix)
    local hold = PlayerCargo:get()
    ---@type string[]
    local gotNames = {}
    ---@type SalvageDrop[]
    local gotItems = {}
    ---@type SalvageDrop[]
    local overflow = {}
    for _, d in ipairs(drops) do
        local room = hold:getRoomFor(d.id)
        local take = math.min(d.units, room)
        if take > 0 then
            PlayerCargo:add(d.id, take)
            if game then
                require("Modules.Exploration.Managers.SystemSurveyLog"):recordResource(
                    game.currentSystemId or 1, d.id, "salvage", take, game)
            end
            gotItems[#gotItems + 1] = { id = d.id, units = take, name = d.name }
            gotNames[#gotNames + 1] = take > 1 and string.format("%s ×%d", d.name, take) or d.name
        end
        if d.units > take then
            overflow[#overflow + 1] = { id = d.id, units = d.units - take }
        end
    end
    if #overflow > 0 and pos then
        LootSystem:drop(pos, overflow, false)
    end
    local bpcNote = nil
    if bpc then
        bpcNote = string.format("%s of %s", Copy.plural(bpc.runs, "run"), bpc.name)
        gotNames[#gotNames + 1] = bpcNote
    end
    if game and (#gotItems > 0 or bpcNote) then
        local col = { 0.30, 0.95, 0.85 }
        require("UI.HmGui.Views.Gameplay.AckAlertsPanel").pushItems(
            prefix or "SALVAGED", gotItems, bpcNote, col)
        local msg = string.format("%s: %s", prefix, table.concat(gotNames, ", "))
        if game.logMessage then game:logMessage(msg, col) else game:notify(msg, col) end
    elseif game and #overflow > 0 then
        game:notify(prefix .. ": hold full — salvage ejected in canister.", { 1.0, 0.7, 0.3 })
        ShipVoice.play("cargo_full")
    end
end

--- Check if all hulks and caches at a site are exhausted.
---@param site SalvageSite
---@param game Meridian|nil
---@return boolean
function SalvageSites:checkCleared(site, game)
    if site.cleared then return true end
    for _, h in ipairs(site.hulks) do
        if h.charges > 0 then return false end
    end
    for _, c in ipairs(site.caches) do
        if not c.opened then return false end
    end
    site.cleared = true
    if site.transient then return true end
    site.clearedAt = now()
    self:syncPersisted(site)
    local sysId = site.systemId or (game and game.currentSystemId) or self.currentSystemId
    if sysId then
        require("Modules.Exploration.Managers.SystemSurveyLog"):recordSalvageSite(sysId, site, game)
    end
    -- Gone from the HUD, the overview and the map
    if game then
        game:notify(string.format("Salvage site cleared: %s", site.name), { 0.45, 0.95, 0.65 })
        ShipVoice.play("salvage_cleared")
    end
    return true
end

--- Spawn a transient salvageable ship wreck where an NPC ship was destroyed.
--- Requires a salvage tool (Tractor Beam Mk I / Mk II) to strip.
---@param game Meridian
---@param pos {x: number, y: number, z: number}
---@param record NpcRecord|nil the ship destroyed
---@param rng RNG|nil
---@return SalvageHulk|nil
function SalvageSites:spawnShipWreck(game, pos, record, rng)
    if not game or not pos then return nil end
    self.world = self.world or game.world
    self.wreckSeq = (self.wreckSeq or 0) + 1

    -- Cap active transient wrecks per system so large skirmishes don't pile up
    local MAX_SHIP_WRECKS = 12
    while #(self.shipWrecks or {}) >= MAX_SHIP_WRECKS do
        ---@type SalvageHulk|nil
        local old = table.remove(self.shipWrecks, 1)
        if old then
            if game.releaseTarget and old.entity then game:releaseTarget(old.entity, true) end
            destroyEntity(self, old.entity, old.body, old.inWorld)
            old.entity, old.body, old.inWorld = nil, nil, false
        end
    end

    local sizeClass = "medium"
    if record and record.entity and record.entity.get then
        local targetable = record.entity:get(require("Modules.Constructs.Components").Targetable)
        if targetable and targetable.getSizeClass then
            sizeClass = targetable:getSizeClass() or sizeClass
        end
    end

    local function rand01()
        return rng and rng:getUniform() or math.random()
    end
    ---@param lo integer
    ---@param hi integer
    ---@return integer
    local function randInt(lo, hi)
        return rng and rng:getInt(lo, hi) or math.random(lo, hi)
    end

    local scale = 0.036
    ---@type integer
    local charges = randInt(2, 3)
    ---@type integer
    local tier = 2
    if sizeClass == "small" then
        scale = 0.028
        charges = randInt(1, 2)
        tier = 1
    elseif sizeClass == "large" then
        scale = 0.055
        charges = randInt(3, 4)
        tier = 3
    elseif sizeClass == "capital" then
        scale = 0.075
        charges = randInt(3, 5)
        tier = 3
    end
    if record and record.bountyTier then
        local minTier = math.min(3, record.bountyTier + 1)
        if minTier > tier then tier = minTier end
        local minCharges = 2 + math.min(2, record.bountyTier)
        if minCharges > charges then charges = minCharges end
    end

    local shipLabel = (record and (record.label or record.role)) or "Ship"
    local seed = (self.currentSystemId or 1) * 10007 + self.wreckSeq * 313 + math.floor((game.simTime or 0) * 10)
    ---@type MeshWithMaterial[]
    local meshes
    meshes, scale = wreckOf(record and record.entity, seed, scale)
    local wreckPos = { x = pos.x, y = pos.y, z = pos.z }
    local entity, body = createStaticEntity(
        "SalvageHulk",
        seed,
        wreckPos,
        scale,
        meshes,
        nil, nil, nil,
        true
    )
    local inWorld = false
    if self.world and body then
        pcall(function() self.world:addRigidBody(body) end)
        inWorld = true
    end

    ---@type SalvageSite
    local site = {
        transient = true,
        archetype = "wreck",
        archetypeLabel = shipLabel,
        tier = tier,
        name = shipLabel .. " Wreck",
        hulks = {},
        caches = {},
    }

    local driftSpeed = 0.012 + rand01() * 0.018
    local theta = rand01() * math.pi * 2
    local phi = (rand01() * 2 - 1) * 0.5
    ---@type SalvageHulk
    local hulk = {
        index = self.wreckSeq,
        seed = seed,
        offset = { x = 0, y = 0, z = 0 },
        pos = wreckPos,
        scale = scale,
        maxCharges = charges,
        charges = charges,
        tumbleAxis = {
            x = rand01() * 2 - 1,
            y = rand01() * 2 - 1,
            z = rand01() * 2 - 1,
        },
        tumbleSpeed = 0.08 + rand01() * 0.14,
        tumbleAngle = rand01() * math.pi * 2,
        vx = math.cos(theta) * math.cos(phi) * driftSpeed,
        vy = math.sin(phi) * driftSpeed,
        vz = math.sin(theta) * math.cos(phi) * driftSpeed,
        age = 0,
        lifetime = 600,
        entity = entity,
        body = body,
        inWorld = inWorld,
        site = site,
    }
    site.hulks[1] = hulk


    self.shipWrecks = self.shipWrecks or {}
    self.shipWrecks[#self.shipWrecks + 1] = hulk
    return hulk
end

--- Spawn a recoverable wreck of the player's own destroyed ship holding
--- surviving cargo and ~50% of fitted modules (stays in space for 30 min).
---@param game Meridian
---@param pos {x: number, y: number, z: number}
---@param shipName string
---@param drops SalvageDrop[]
---@return SalvageHulk|nil hulk
function SalvageSites:spawnPlayerWreck(game, pos, shipName, drops)
    if not game or not pos or not drops or #drops == 0 then return nil end
    self.world = self.world or game.world
    self.wreckSeq = (self.wreckSeq or 0) + 1

    local seed = (self.currentSystemId or 1) * 13337 + self.wreckSeq * 419 + math.floor((game.simTime or 0) * 10)
    local meshes, scale = wreckOf(game.playerShip, seed, 0.042)
    local wreckPos = { x = pos.x, y = pos.y, z = pos.z }
    local entity, body = createStaticEntity(
        "SalvageHulk", seed, wreckPos, scale, meshes, nil, nil, nil, true)
    local inWorld = false
    if self.world and body then
        pcall(function() self.world:addRigidBody(body) end)
        inWorld = true
    end

    -- (what lists it adds " Wreck" to the label: "Your Imp Wreck")
    local labelName = "Your " .. (shipName or "Ship")
    ---@type SalvageSite
    local site = {
        transient = true,
        archetype = "wreck",
        archetypeLabel = labelName,
        tier = 2,
        name = labelName .. " Wreck",
        hulks = {},
        caches = {},
    }

    ---@type SalvageHulk
    local hulk = {
        index = self.wreckSeq,
        seed = seed,
        offset = { x = 0, y = 0, z = 0 },
        pos = wreckPos,
        scale = scale,
        maxCharges = 1,
        charges = 1,
        playerDrops = drops,
        tumbleAxis = { x = 0.3, y = 0.8, z = 0.5 },
        tumbleSpeed = 0.06,
        tumbleAngle = 0,
        vx = 0, vy = 0, vz = 0,
        age = 0,
        lifetime = 1800,
        entity = entity,
        body = body,
        inWorld = inWorld,
        site = site,
    }
    site.hulks[1] = hulk


    self.shipWrecks = self.shipWrecks or {}
    self.shipWrecks[#self.shipWrecks + 1] = hulk
    return hulk
end

--- Execute one Tractor Beam Mk I cycle on a hulk.
---@param game Meridian
---@param hulk SalvageHulk|nil
---@param units integer|nil
---@return boolean ok
function SalvageSites:salvageCycle(game, hulk, units)
    if not hulk or hulk.charges < 1 then return false end
    local site = hulk.site
    if not site then return false end
    local take = math.min(hulk.charges, math.max(1, units or 1))
    hulk.charges = hulk.charges - take
    if hulk.playerDrops then
        self:grantDrops(game, hulk.pos, hulk.playerDrops, nil, "Recovered")
        hulk.playerDrops = nil
    else
        local rng = RNG.Create(hulk.seed + (hulk.maxCharges - hulk.charges) * 97 + math.floor((game.simTime or 0) * 10))
        local drops, bpc = self:rollLoot(site, rng, take, false)
        self:grantDrops(game, hulk.pos, drops, bpc, "Salvaged")
        require("Modules.Progression.ProfessionTracks"):addXp("salvager", take * 8, game)
    end

    if hulk.entity and hulk.charges <= 0 then
        -- Stripped: it's no longer a target, and it shrinks away
        if game and game.releaseTarget then game:releaseTarget(hulk.entity, true) end
        self:vanish(hulk.entity, hulk.body, hulk.inWorld, hulk.scale or 0.04)
        hulk.entity, hulk.body, hulk.inWorld = nil, nil, false
    end
    self:syncPersisted(site)
    self:checkCleared(site, game)

    -- Notify ContractBoard if a salvage contract targets this site
    if not site.transient then
        local ContractBoard = require("Modules.Economy.Managers.ContractBoard")
        if ContractBoard.onSalvageProgress then
            ContractBoard:onSalvageProgress(game, site, take)
        end
    end
    return true
end

--- Crack open a Cargo Cache once scanned.
---@param cache SalvageCache
---@param game Meridian
function SalvageSites:openCache(cache, game)
    if cache.opened then return end
    local site = cache.site
    if not site then return end
    cache.opened = true
    local rng = RNG.Create(cache.seed + 777)
    local drops, bpc = self:rollLoot(site, rng, 1, true)
    FeedbackCue.emit("salvage_cache_unlock")
    self:grantDrops(game, cache.pos, drops, bpc, "Cargo Cache unlocked")
    Comms.emitSalvageLog(game, site, "cache", cache.seed)
    require("Modules.Progression.ProfessionTracks"):addXp("salvager", 18, game)
    self:vanish(cache.entity, cache.body, false, 0.015)
    cache.entity, cache.body = nil, nil
    self:syncPersisted(site)
    self:checkCleared(site, game)

    local ContractBoard = require("Modules.Economy.Managers.ContractBoard")
    if ContractBoard.onSalvageProgress then
        ContractBoard:onSalvageProgress(game, site, 2)
    end
end

--- Find the hulk record for a targeted entity.
---@param entity Entity|nil
---@return SalvageHulk|nil
function SalvageSites:hulkInfoFor(entity)
    if not entity then return nil end
    for _, site in ipairs(self.sites) do
        if site.streamed then
            for _, h in ipairs(site.hulks) do
                if h.entity and h.entity.id == entity.id then
                    return h
                end
            end
        end
    end
    for _, h in ipairs(self.shipWrecks or {}) do
        if h.entity and h.entity.id == entity.id then
            return h
        end
    end
    return nil
end

--- Whether a hulk is within the Tractor Beam Mk I's reach of shipPos.
---@param shipPos {x: number, y: number, z: number}|nil
---@param hulk SalvageHulk|nil
---@param extraScale number|nil
---@return boolean
function SalvageSites:hulkInReach(shipPos, hulk, extraScale)
    if not shipPos or not hulk or not hulk.pos then return false end
    local reach = (hulk.scale or 0.04) * 2.0 + cfg().salvageRange * (extraScale or 1)
    return distance3(shipPos, hulk.pos) <= reach * 1.05
end

--- Nearest salvageable hulk within reach.
---@param shipPos {x: number, y: number, z: number}|nil
---@param extraScale number|nil
---@return SalvageHulk|nil
function SalvageSites:nearestHulk(shipPos, extraScale)
    if not shipPos then return nil end
    local best, bestD = nil, math.huge
    for _, site in ipairs(self.sites) do
        if site.streamed then
            for _, h in ipairs(site.hulks) do
                if h.charges > 0 and h.entity and h.entity:isValid() and self:hulkInReach(shipPos, h, extraScale) then
                    local d = distance3(shipPos, h.pos)
                    if d < bestD then
                        best, bestD = h, d
                    end
                end
            end
        end
    end
    for _, h in ipairs(self.shipWrecks or {}) do
        if h.charges > 0 and h.entity and h.entity:isValid() and self:hulkInReach(shipPos, h, extraScale) then
            local d = distance3(shipPos, h.pos)
            if d < bestD then
                best, bestD = h, d
            end
        end
    end
    return best
end

--- Per-frame update: passive sensor discovery, entity streaming, guard spawns,
--- cargo cache scanning, and slow derelict tumble.
---@param game Meridian
---@param dt number
function SalvageSites:update(game, dt)
    self:updateVanishing(dt or 0)
    if not game or not game:isTravelGame() or (#self.sites == 0 and #(self.shipWrecks or {}) == 0) then return end
    local shipPos = game:shipPosition()
    if not shipPos then return end

    local c = cfg()
    local scan = game:fitStat("scanRange", 1)

    -- Pushable wreck debris physics (upstream #694): ships physically bump and
    -- spin salvage hulks, with kinetic impact sparks and shield/hull damage at speed.
    local DEBRIS_IMPACT_CFG = { density = 4200, damagePerMJ = 0.015, maxDamage = 45 }
    local DEBRIS_SPARK = { color = Color(1.0, 0.72, 0.35, 1.0), intensity = 4.0, radius = 0.14, duration = 0.22 }
    local shipEntity = game.playerShip
    local shipRbCmp = shipEntity and shipEntity:isValid() and shipEntity:get(PhysicsComponents.RigidBody)
    local shipRb = shipRbCmp and shipRbCmp:getRigidBody()
    local shipRadius = shipRb and math.max(shipRb:getBoundingRadius() or 0.02, 0.015) or 0.02
    local shipVel = shipRb and shipRb.getVelocity and shipRb:getVelocity() or Vec3f()
    local drag = math.exp(-0.55 * math.max(dt, 0))
    local spinDrag = math.exp(-0.40 * math.max(dt, 0))

    ---@param h SalvageHulk
    local function updateHulkBody(h)
        if not (h.body and h.charges > 0) then return end
        -- Integrate pushed drift & spin decay
        local vx, vy, vz = h.vx or 0, h.vy or 0, h.vz or 0
        if vx * vx + vy * vy + vz * vz > 1e-10 then
            h.pos.x = h.pos.x + vx * dt
            h.pos.y = h.pos.y + vy * dt
            h.pos.z = h.pos.z + vz * dt
            h.vx, h.vy, h.vz = vx * drag, vy * drag, vz * drag
            h.body:setPos(Position(h.pos.x, h.pos.y, h.pos.z))
        end
        if h.hitCooldown and h.hitCooldown > 0 then
            h.hitCooldown = math.max(0, h.hitCooldown - dt)
        end
        local spinBoost = h.spinBoost or 0
        if spinBoost > 1e-4 then
            h.spinBoost = spinBoost * spinDrag
        else
            h.spinBoost = 0
        end

        -- Check ship-hulk contact (player ship)
        if shipRb and not game.docked and not game.jump then
            local hulkRadius = (h.scale or 0.04) * 1.15
            local dx = h.pos.x - shipPos.x
            local dy = h.pos.y - shipPos.y
            local dz = h.pos.z - shipPos.z
            local distSq = dx * dx + dy * dy + dz * dz
            local minDist = shipRadius + hulkRadius
            if distSq < minDist * minDist and distSq > 1e-10 then
                local dist = math.sqrt(distSq)
                local nx, ny, nz = dx / dist, dy / dist, dz / dist
                local overlap = minDist - dist
                -- Push hulk clear of ship hull
                h.pos.x = h.pos.x + nx * overlap
                h.pos.y = h.pos.y + ny * overlap
                h.pos.z = h.pos.z + nz * overlap
                h.body:setPos(Position(h.pos.x, h.pos.y, h.pos.z))

                -- Relative closing speed along impact normal
                local relVx = shipVel.x - (h.vx or 0)
                local relVy = shipVel.y - (h.vy or 0)
                local relVz = shipVel.z - (h.vz or 0)
                local closing = relVx * nx + relVy * ny + relVz * nz
                if closing > 0 then
                    local push = math.max(closing * 1.25, 0.025)
                    h.vx = (h.vx or 0) + nx * push
                    h.vy = (h.vy or 0) + ny * push
                    h.vz = (h.vz or 0) + nz * push
                    h.spinBoost = math.min(2.8, (h.spinBoost or 0) + closing * 4.0 + 0.35)
                    if (h.hitCooldown or 0) <= 0 and closing > 0.04 then
                        h.hitCooldown = 0.45
                        local speedMps = closing * 1000.0
                        local radiusM = hulkRadius * 1000.0
                        local dmg = DebrisImpact.damage(DEBRIS_IMPACT_CFG, radiusM, speedMps)
                        local contactPos = Position(
                            shipPos.x + nx * shipRadius,
                            shipPos.y + ny * shipRadius,
                            shipPos.z + nz * shipRadius)
                        if shipEntity then DebrisImpact.strike(shipEntity, dmg, contactPos, DEBRIS_SPARK) end
                    end
                end
            end
        end

        -- Tumble rotation
        h.tumbleAngle = h.tumbleAngle + (h.tumbleSpeed + (h.spinBoost or 0)) * dt
        local ax, ay, az = h.tumbleAxis.x, h.tumbleAxis.y, h.tumbleAxis.z
        local l = math.sqrt(ax * ax + ay * ay + az * az)
        if l > 1e-5 then
            local q = Quat.FromAxisAngle(Vec3f(ax / l, ay / l, az / l), h.tumbleAngle)
            h.body:setRot(q)
        end
    end

    for _, site in ipairs(self.sites) do
        if site.streamed then
            for _, h in ipairs(site.hulks) do
                updateHulkBody(h)
            end
        end
    end

    -- Transient combat ship wrecks: drift, tumble, and expire after lifetime
    local wrecks = self.shipWrecks or {}
    for i = #wrecks, 1, -1 do
        local h = wrecks[i]
        h.age = (h.age or 0) + dt
        if h.charges <= 0 or not (h.entity and h.entity:isValid()) then
            table.remove(wrecks, i)
        elseif h.age >= (h.lifetime or 600) then
            if game.releaseTarget then game:releaseTarget(h.entity, true) end
            self:vanish(h.entity, h.body, h.inWorld, h.scale or 0.04)
            h.entity, h.body, h.inWorld = nil, nil, false
            table.remove(wrecks, i)
        else
            updateHulkBody(h)
        end
    end

    -- Cargo cache close-range scanning (runs smoothly every frame when near)
    if not game.docked and not game.jump then
        for _, site in ipairs(self.sites) do
            if site.streamed then
                for _, cache in ipairs(site.caches) do
                    if not cache.opened and cache.entity and cache.entity:isValid() then
                        local d = distance3(shipPos, cache.pos)
                        if d <= c.cacheScanRange then
                            cache.scanProgress = cache.scanProgress + dt
                            if cache.scanProgress >= c.cacheScanTime then
                                self:openCache(cache, game)
                            end
                        elseif cache.scanProgress > 0 then
                            cache.scanProgress = math.max(0, cache.scanProgress - dt * 0.5)
                        end
                    end
                end
            end
        end
    end

    -- Periodic sensor discovery, streaming, and guard checks
    self.scanTimer = self.scanTimer - dt
    if self.scanTimer > 0 then return end
    self.scanTimer = c.scanInterval

    -- Listening alone charts only what is close; further out it takes a scan
    local identifyAt = c.identifyRange * scan * Config.game.sensors.scan.passiveShare
    for _, site in ipairs(self.sites) do
        local d = distance3(shipPos, site.position)
        if not site.discovered and d <= identifyAt then
            self:discoverSite(site, game, false)
        end
        if site.discovered and not site.streamed and d <= c.streamRange then
            self:spawnSiteContents(site)
        elseif site.streamed and d > c.streamRange * 1.4 then
            self:despawnSiteContents(site)
        end
        if site.discovered and not site.guardsSpawned and d <= c.guardSpawnRange then
            self:spawnGuards(site, game)
        end
    end
end

--- The base range it is charted from by a scan's strength 1 (Config:
--- the exploration data's identify_range), before the fit's scanRange.
---@return number
function SalvageSites:identifyRange()
    return cfg().identifyRange
end

--- Return the active (non-cleared) salvage site whose debris field contains `shipPos`.
---@param shipPos Position|{ x: number, y: number, z: number }|nil
---@return SalvageSite|nil
function SalvageSites:activeDebrisSite(shipPos)
    if not shipPos then return nil end
    for _, site in ipairs(self.sites) do
        if not site.cleared and site.position and distance3(shipPos, site.position) <= DEBRIS_FIELD_RADIUS then
            return site
        end
    end
    return nil
end

--- Where the sites not found yet roughly are, for the system map.
---@return MapArea[]
function SalvageSites:mapAreas()
    local MapAreas = require("Modules.Exploration.MapAreas")
    ---@type MapArea[]
    local out = {}
    for _, site in ipairs(self.sites) do
        if not site.discovered and not site.cleared then
            out[#out + 1] = MapAreas.around(site.position, site.seed, "Wreckage readings", { 0.25, 0.88, 0.84 })
        end
    end
    return out
end

--- Sensor signatures & discovered site entries for SystemMap and HUD markers.
---@param game Meridian
---@return SalvageMapEntry[]
function SalvageSites:mapEntries(game)
    ---@type SalvageMapEntry[]
    local out = {}
    if not game or #self.sites == 0 then return out end
    local here = game:shipPosition()
    if not here then return out end
    local c = cfg()
    local scan = game:fitStat("scanRange", 1)
    local reach = game:fitStat("signatureRange", 1)
    local accuracy = math.max(0.1, game:fitStat("signatureAccuracy", 1))
    local sCfg = Config.game.sensors

    for _, site in ipairs(self.sites) do
        local d = distance3(here, site.position)
        if site.discovered then
            if site.anchorEntity and site.anchorEntity:isValid() and not site.cleared then
                out[#out + 1] = {
                    entity = site.anchorEntity,
                    position = site.position,
                    label = site.cleared and (site.name .. " (Cleared)") or site.name,
                    color = site.cleared and { 0.45, 0.55, 0.58 } or { 0.25, 0.90, 0.84 },
                    salvage = true,
                    discovered = true,
                    cleared = site.cleared,
                    site = site,
                }
            end
        else
            local detectAt = c.detectRange * scan * reach * (0.4 + site.loudness)
            if d <= detectAt and site.anchorEntity and site.anchorEntity:isValid() then
                local noise = math.min(d * sCfg.noiseShare * 0.8, sCfg.maxNoise) / accuracy
                local trackKey = "salvage:" .. site.key
                local offset, track = SignalTracker:observe({
                    key = trackKey, kind = "salvage", entity = site.anchorEntity, subject = site, pos = site.position,
                    here = here, noise = noise, identifyAt = c.identifyRange * scan, seed = site.seed,
                    label = "Salvage Signal", loudness = site.loudness, now = game.simTime or 0,
                })
                if site.anchorEntity and site.anchorEntity:isValid() then
                    out[#out + 1] = {
                        entity = site.anchorEntity,
                        position = site.position,
                        signature = true,
                        salvage = true,
                        loudness = site.loudness,
                        label = "Salvage Signal",
                        color = { 0.25, 0.88, 0.84 },
                        offset = offset,
                        uncertainty = track.shownSigma or track.sigma,
                        trackKey = trackKey,
                        site = site,
                    }
                end
            end
        end
    end
    return out
end

--- Overview entries for discovered salvage sites and nearby streamed hulks/caches.
---@param shipPos Position
---@return OverviewEntry[]
function SalvageSites:overviewEntries(shipPos)
    ---@type OverviewEntry[]
    local out = {}
    if not shipPos then return out end
    for _, site in ipairs(self.sites) do
        if site.discovered and site.anchorEntity and site.anchorEntity:isValid() and not site.cleared then
            local d = distance3(shipPos, site.position)
            out[#out + 1] = {
                entity = site.anchorEntity,
                name = site.cleared and (site.name .. " (Cleared)") or site.name,
                kind = site.archetypeLabel,
                category = "salvage",
                distance = math.max(0, d - 0.15),
                radius = 0.15,
                color = site.cleared and { 0.45, 0.55, 0.58 } or { 0.25, 0.90, 0.84 },
                salvageSite = site,
            }
            -- When streamed and nearby, list individual salvageable hulks and caches
            if site.streamed then
                for _, h in ipairs(site.hulks) do
                    if h.charges > 0 and h.entity and h.entity:isValid() then
                        local hd = distance3(shipPos, h.pos)
                        out[#out + 1] = {
                            entity = h.entity,
                            name = string.format("%s Wreck #%d", site.archetypeLabel, h.index),
                            kind = "Salvage Hulk",
                            category = "salvage",
                            distance = math.max(0, hd - (h.scale or 0.04)),
                            radius = h.scale or 0.04,
                            color = { 0.30, 0.94, 0.86 },
                            salvageHulk = h,
                        }
                    end
                end
                for _, cache in ipairs(site.caches) do
                    if not cache.opened and cache.entity and cache.entity:isValid() then
                        local cd = distance3(shipPos, cache.pos)
                        out[#out + 1] = {
                            entity = cache.entity,
                            name = string.format("Cargo Cache #%d", cache.index),
                            kind = "Cargo Cache",
                            category = "salvage",
                            distance = math.max(0, cd - 0.015),
                            radius = 0.015,
                            color = { 0.40, 1.00, 0.92 },
                            salvageCache = cache,
                        }
                    end
                end
            end
        end
    end
    for _, h in ipairs(self.shipWrecks or {}) do
        if h.charges > 0 and h.entity and h.entity:isValid() then
            local hd = distance3(shipPos, h.pos)
            local label = (h.site and h.site.archetypeLabel) or "Ship"
            out[#out + 1] = {
                entity = h.entity,
                name = string.format("%s Wreck", label),
                kind = "Ship Wreck",
                category = "salvage",
                distance = math.max(0, hd - (h.scale or 0.04)),
                radius = h.scale or 0.04,
                color = { 0.30, 0.94, 0.86 },
                salvageHulk = h,
            }
        end
    end
    return out
end

---@return table<string, SalvageSitePersisted>
function SalvageSites:save()
    ---@type table<string, SalvageSitePersisted>
    local out = {}
    for k, v in pairs(self.persisted) do
        ---@type integer[]
        local hc = {}
        ---@type boolean[]
        local oc = {}
        for i, n in ipairs(v.hulkCharges or {}) do hc[i] = n end
        for i, b in ipairs(v.openedCaches or {}) do oc[i] = b end
        out[k] = {
            discovered = v.discovered == true,
            cleared = v.cleared == true,
            guardsSpawned = v.guardsSpawned == true,
            hulkCharges = hc,
            openedCaches = oc,
            gen = v.gen,
            clearedAt = v.clearedAt,
        }
    end
    return out
end

---@param data table<string, SalvageSitePersisted>
function SalvageSites:restore(data)
    self.persisted = {}
    for k, v in pairs(data) do
        self.persisted[k] = {
            discovered = v.discovered,
            cleared = v.cleared,
            guardsSpawned = v.guardsSpawned,
            hulkCharges = v.hulkCharges,
            openedCaches = v.openedCaches,
            gen = v.gen,
            clearedAt = v.clearedAt,
        }
    end
end

--- The border war's wreckage, for the save.
---@return { seq: integer, list: SalvageBattle[] }
function SalvageSites:saveBattles()
    ---@type SalvageBattle[]
    local list = {}
    for i, b in ipairs(self.battles) do
        list[i] = { systemId = b.systemId, id = b.id, seed = b.seed, at = b.at, archetype = b.archetype }
    end
    return { seq = self.battleSeq, list = list }
end

---@param data { seq: integer, list: SalvageBattle[] }
function SalvageSites:restoreBattles(data)
    self.battleSeq = data.seq
    self.battles = {}
    for i, b in ipairs(data.list) do
        self.battles[i] = { systemId = b.systemId, id = b.id, seed = b.seed, at = b.at, archetype = b.archetype }
    end
end

return SalvageSites

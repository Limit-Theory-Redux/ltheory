local CameraManager = require("Modules.Cameras.Managers.CameraManager")
local CombatLog = require("Modules.Constructs.Systems.CombatLog")
local ConstructComponents = require("Modules.Constructs.Components")
local CoreComponents = require("Modules.Core.Components")
local ExplorationData = require("Shared.Data.ExplorationData")
local FeedbackCue = require("Shared.Audio.FeedbackCue")
local GravityWellSystem = require("Modules.Physics.Systems.GravityWellSystem")
local Items = require("Shared.Registries.Items")
local PhysicsComponents = require("Modules.Physics.Components")
local PlayerCargo = require("Modules.Economy.Managers.PlayerCargo")
local PlayerWallet = require("Modules.Economy.Managers.PlayerWallet")
local Primitive = require("Shared.Gen.Primitive")
local ResourceZones = require("Modules.Exploration.Managers.ResourceZones")

--- What is particular to rifts, the third kind of resource zone
--- (ResourceZones places, charts, draws from and re-forms them like the rest).
---
--- A rift is raked with a Rift Harrow from close by: the nearer the tear, the
--- more each pass brings in, and the more it stirs. Left alone it calms. It
--- goes from calm to stirring (the sensors hear ships that aren't there), to
--- whispering (so do the comms), to waking; pushed all the way it opens,
--- takes the shields and part of the hull of a ship inside, and is gone with
--- whatever was left. The harrow run in reverse closes one: the Vesperate
--- pays for it, and it may leave something behind.
---
--- Raw remnant can't stand gravity: it crumbles aboard, faster deeper in a
--- well, unless a Shrouded Hold carries it.
---@class (exact) Rifts
---@field crumbled number raw remnant lost and not yet taken out of the hold
---@field crumbling boolean whether the pilot was told of it since the last calm
---@field ghostAt number when the false contacts were last drawn
---@field ghosts NpcPoint[] where the false contacts are, from the rift
---@field stage fun(restless: number): string, integer
---@field at fun(pos: Position|nil): ResourceZone|nil, number
---@field state fun(game: Meridian, zone: ResourceZone): string
---@field readings fun(game: Meridian, key: string|nil): string[]
---@field payFor fun(zone: ResourceZone): integer
---@field closeTime fun(zone: ResourceZone): number
---@field rake fun(game: Meridian, zone: ResourceZone, tool: ToolSpec, depth: number): boolean, integer
---@field rockOf fun(zone: ResourceZone): MiningRock|nil
---@field rocks fun(): MiningRock[]
---@field takeFrom fun(rock: MiningRock): boolean
---@field close fun(game: Meridian, zone: ResourceZone)
---@field distance fun(game: Meridian, zone: ResourceZone): number
---@field open fun(game: Meridian, zone: ResourceZone)
---@field update fun(game: Meridian, dt: number)
---@field falseContacts fun(game: Meridian): MeridianMapEntry[]
---@field reset fun()
---@field renderer fun(zone: ResourceZone): fun(_entity: Entity, blendMode: integer)
local Rifts = { crumbled = 0, crumbling = false, ghostAt = -math.huge, ghosts = {} }

local VIOLET = { 0.80, 0.66, 1.00 }
local WARN = { 1.0, 0.45, 0.35 }

--- Where each stage begins, and what it is called
local STAGES = { { 0, "Calm" }, { 0.3, "Stirring" }, { 0.6, "Whispering" }, { 0.85, "Waking" } }

--- Heard on the comms beside a whispering rift
local WHISPERS = {
    "Comms: someone is reading out your ship's name, slowly.",
    "Comms: a docking clearance, for a berth that isn't there.",
    "Comms: your own voice, a few seconds early.",
    "Comms: a crowd, a long way off, all breathing in.",
    "Comms: a child counting. It skips a number.",
    "Comms: \"Still light?\" Nobody is listed on this channel.",
}

--- How far beyond the rift the false contacts stand (game units)
local GHOST_REACH = { 60, 420 }
local GHOST_EVERY = 9 -- seconds between their moves

---@param p Position
---@param q { x: number, y: number, z: number }
---@return number
local function distance(p, q)
    local dx, dy, dz = p.x - q.x, p.y - q.y, p.z - q.z
    return math.sqrt(dx * dx + dy * dy + dz * dz)
end

---@return RiftZonesConfig
local function cfg() return ExplorationData.zones().rift end

---@return number
local function simTime() return Meridian and Meridian.simTime or 0 end

---@param restless number
---@return string word
---@return integer index
function Rifts.stage(restless)
    local index = 1
    for i, s in ipairs(STAGES) do
        if restless >= s[1] then index = i end
    end
    return STAGES[index][2], index
end

--- The rift a harrow reaches from `pos`, and how near the tear that is: 0 at
--- the limit of its reach, 1 on the lip.
---@param pos Position|nil
---@return ResourceZone|nil, number
function Rifts.at(pos)
    if not pos then return nil, 0 end
    for _, z in ipairs(ResourceZones.zones) do
        if z.kind == "rift" and z.remaining >= 1 then
            local d = distance(pos, z.position)
            if d <= z.radius then
                return z, math.max(0, math.min(1, (z.radius - d) / math.max(0.1, z.radius - z.coreRadius)))
            end
        end
    end
    return nil, 0
end

--- How a rift is taking it, for the readouts: a word, and with a Rift Flux
--- Spectrometer how far gone it is.
---@param game Meridian
---@param zone ResourceZone
---@return string
function Rifts.state(game, zone)
    local word = Rifts.stage(zone.restless)
    if game:fitStat("riftSight", 0) > 0 then
        return string.format("%s %d%%", word, math.floor(zone.restless * 100 + 0.5))
    end
    return word
end

--- What analysing a rift adds to its readings.
---@param game Meridian
---@param key string|nil the zone's
---@return string[]
function Rifts.readings(game, key)
    for _, z in ipairs(ResourceZones.zones) do
        if z.key == key and z.kind == "rift" then
            return {
                "state: " .. Rifts.state(game, z):lower(),
                "bounty if closed: " .. PlayerWallet.format(Rifts.payFor(z)),
                "hazard: opens if raked too hard",
            }
        end
    end
    return {}
end

--- What the Vesperate pays for closing it now.
---@param zone ResourceZone
---@return integer
function Rifts.payFor(zone)
    return math.floor(zone.bounty + cfg().closePay * zone.remaining + 0.5)
end

--- Seconds a harrow in reverse takes to close it.
---@param zone ResourceZone
---@return number
function Rifts.closeTime(zone)
    return cfg().closeTime * (1 + zone.restless)
end

--- One pass of the harrow: remnant into the hold, and the rift stirred.
---@param game Meridian
---@param zone ResourceZone
---@param tool ToolSpec
---@param depth number 0..1 (Rifts.at)
---@return boolean ok, integer taken
function Rifts.rake(game, zone, tool, depth)
    local c = cfg()
    local def = zone.primaryItem and Items:getByName(zone.primaryItem)
    if not def or zone.remaining < 1 then return false, 0 end
    local room = PlayerCargo:get():getRoomFor(def.id)
    if room < 1 then
        game:notify("Rift Harrow paused: cargo hold is full.", { 1.0, 0.4, 0.3 })
        require("Shared.Audio.ShipVoice").play("cargo_full")
        return false, 0
    end
    local want = math.floor((tool.units or 1) * (1 + c.depthYield * depth) + 0.5)
    local take = math.min(want, math.floor(zone.remaining), room)
    PlayerCargo:add(def.id, take)
    require("Modules.Exploration.Managers.SystemSurveyLog"):recordResource(game.currentSystemId or 1, def.id, "rift",
        take, game)
    require("Modules.Progression.ProfessionTracks"):addXp("prospector", math.max(8, take * 6), game)
    zone.remaining = math.max(0, zone.remaining - take)
    zone.harvestPulse = 1

    local before = select(2, Rifts.stage(zone.restless))
    zone.rakedAt = simTime()
    zone.restless = math.min(1, zone.restless
        + take / math.max(1, zone.capacity * c.wakeShare) * (1 + 1.2 * depth) * (tool.wake or 1))
    if zone.restless >= 1 then
        Rifts.open(game, zone)
        return false, take
    end
    local word, after = Rifts.stage(zone.restless)
    if after > before then
        FeedbackCue.emit("rift_stir")
        if after == 2 then
            game:notify("The rift is stirring. The sensors are hearing ships that aren't there.", VIOLET)
        elseif after == 3 then
            game:logMessage(WHISPERS[math.random(#WHISPERS)], VIOLET)
        else
            game:alert("RIFT", word .. ": stop raking and let it settle, close it, or get clear.", WARN)
        end
    elseif after >= 3 and math.random() < 0.35 then
        game:logMessage(WHISPERS[math.random(#WHISPERS)], VIOLET)
    end
    if zone.remaining < 1 then ResourceZones:beginFade(zone, game) end
    ResourceZones:syncPersisted(zone)
    return zone.remaining >= 1, take
end

--- A rift as a system's miners see it: a rock whose yield is what they may
--- take, all but `remnant.keepShare` of the crust, and none once it is
--- stirred past `leaveAt`.
---@param zone ResourceZone
---@return MiningRock|nil
function Rifts.rockOf(zone)
    if zone.kind ~= "rift" or not (zone.anchorEntity and zone.anchorEntity:isValid()) then return nil end
    local def = zone.primaryItem and Items:getByName(zone.primaryItem)
    if not def then return nil end
    local c = Config.game.remnant
    local rock = zone.rock
    if not rock or rock.field ~= zone.anchorEntity then
        rock = { position = zone.position, radius = zone.coreRadius + 1, item = def.displayName, itemId = def.id,
            field = zone.anchorEntity, yield = 0, yieldMax = zone.capacity, rift = zone }
        zone.rock = rock
    end
    rock.position = zone.position
    rock.yield = zone.restless < c.leaveAt and math.max(0, math.floor(zone.remaining - zone.capacity * c.keepShare)) or 0
    return rock
end

--- Every rift of the system, as its miners see it.
---@return MiningRock[]
function Rifts.rocks()
    ---@type MiningRock[]
    local out = {}
    for _, z in ipairs(ResourceZones.zones) do out[#out + 1] = Rifts.rockOf(z) end
    return out
end

--- A miner takes a unit out of a rift: slowly enough not to stir it.
---@param rock MiningRock
---@return boolean
function Rifts.takeFrom(rock)
    local zone = rock.rift
    if not zone or not Rifts.rockOf(zone) or rock.yield < 1 then return false end
    zone.remaining = zone.remaining - 1
    rock.yield = rock.yield - 1
    ResourceZones:syncPersisted(zone)
    return true
end

--- One thing a closed rift may leave: into the hold, if there is room.
---@param name string
---@return string|nil what was found, for the log
local function leftBehind(name)
    local def = Items:getByName(name)
    if not def then return nil end
    if PlayerCargo:get():getRoomFor(def.id) < 1 then return "1 " .. name .. ", lost: the hold is full" end
    PlayerCargo:add(def.id, 1)
    return "1 " .. name
end

--- Closed by the harrow: paid for, and it may leave something behind.
---@param game Meridian
---@param zone ResourceZone
function Rifts.close(game, zone)
    local pay = Rifts.payFor(zone)
    PlayerWallet:add(pay, "Rift closed")
    require("Modules.NPC.Reputation"):modify("vesperate", 0.03)
    ---@type string[]
    local found = {}
    for _, name in ipairs({ "Voidpearl", "Stilled Hour" }) do
        if math.random() < zone.relics then found[#found + 1] = leftBehind(name) end
    end
    zone.remaining = 0
    zone.restless = 0
    ResourceZones:beginFade(zone, nil)
    ResourceZones:syncPersisted(zone)
    FeedbackCue.emit("rift_close")
    require("Modules.Progression.ProfessionTracks"):addXp("explorer", 40, game)
    game:notify(string.format("%s is closed. The Vesperate pays %s.%s", zone.name, PlayerWallet.format(pay),
        #found > 0 and (" It left " .. table.concat(found, " and ") .. ".") or ""), VIOLET)
end

--- Pushed too far: it opens, and is gone with all that was left in it.
---@param game Meridian
---@param zone ResourceZone
function Rifts.open(game, zone)
    zone.remaining = 0
    zone.restless = 1
    zone.flash = 1
    ResourceZones:beginFade(zone, nil)
    ResourceZones:syncPersisted(zone)
    FeedbackCue.emit("rift_open")
    game:alert("RIFT", zone.name .. " has opened.", WARN)
    local ship = game.playerShip
    if not ship or game.debugGod or Rifts.distance(game, zone) > zone.radius then return end
    local defense, health = ship:get(ConstructComponents.Defense), ship:get(CoreComponents.Health)
    local shield = defense and defense:getCurrentShield() or 0
    if defense then defense:setCurrentShield(0) end
    if health then
        -- It never kills by itself: what comes after it might
        local hull = health:getCurrentHealth()
        local left = math.max(math.min(hull, 1), hull - health:getMaxHealth() * cfg().openHull)
        health:setCurrentHealth(left)
        CombatLog:reportHazard(ship, "Rift", shield + hull - left, hull - left, false, game.simTime)
    end
end

--- How far the player's ship is from a rift.
---@param game Meridian
---@param zone ResourceZone
---@return number
function Rifts.distance(game, zone)
    local p = game:shipPosition()
    return p and distance(p, zone.position) or math.huge
end

--- Raw remnant aboard crumbles in a gravity well.
---@param game Meridian
---@param dt number
local function crumble(game, dt)
    local def = Items:getByName("Raw Remnant")
    local pos = game:shipPosition()
    local held = def and PlayerCargo:count(def.id) or 0
    local depth = held > 0 and pos and not game.docked and GravityWellSystem:depthAt(pos) or 0
    if not def or depth <= 0 or game:fitStat("shroudedHold", 0) > 0 then
        Rifts.crumbling = false
        if held == 0 then Rifts.crumbled = 0 end
        return
    end
    Rifts.crumbled = Rifts.crumbled + held * cfg().crumble / 60 * depth * dt
    if not Rifts.crumbling then
        Rifts.crumbling = true
        game:notify("Raw Remnant is crumbling in the gravity here. A Shrouded Hold would keep it whole.", VIOLET)
    end
    local lost = math.floor(Rifts.crumbled)
    if lost >= 1 then
        Rifts.crumbled = Rifts.crumbled - lost
        PlayerCargo:remove(def.id, lost)
        game:logMessage(string.format("%d Raw Remnant crumbled to nothing.", lost), VIOLET)
    end
end

--- Each frame: rifts left alone calm, and in time close by themselves; what
--- the hold carries of them crumbles.
---@param game Meridian
---@param dt number
function Rifts.update(game, dt)
    local c, now = cfg(), simTime()
    for _, z in ipairs(ResourceZones.zones) do
        if z.kind == "rift" then
            if z.flash then
                z.flash = z.flash - dt / 1.6
                if z.flash <= 0 then z.flash = nil end
            end
            if z.remaining >= 1 then
                -- The crust grows back, for as long as the rift stands
                -- (kept a unit at a time)
                local before = z.remaining
                if before < z.capacity then
                    z.remaining = math.min(z.capacity, before + z.capacity * Config.game.remnant.regrowPerHour * dt / 3600)
                    if math.floor(z.remaining) > math.floor(before) then ResourceZones:syncPersisted(z) end
                end
                if z.restless > 0 and now - (z.rakedAt or -math.huge) > c.settleAfter then
                    z.restless = math.max(0, z.restless - dt / c.settleTime)
                end
                local job = game:harrowJobInfo()
                if z.fadesAt and now >= z.fadesAt and not (job and job.zone == z) then
                    z.remaining = 0
                    ResourceZones:beginFade(z, z.discovered and game or nil)
                    ResourceZones:syncPersisted(z)
                end
            end
        end
    end
    crumble(game, dt)
end

--- Ships that aren't there: what the sensors make of a stirring rift, for the
--- system map. They move every few seconds and can't be followed.
---@param game Meridian
---@return MeridianMapEntry[]
function Rifts.falseContacts(game)
    ---@type MeridianMapEntry[]
    local out = {}
    for _, z in ipairs(ResourceZones.zones) do
        local _, stage = Rifts.stage(z.restless)
        if z.kind == "rift" and z.remaining >= 1 and stage >= 2 and z.anchorEntity and z.anchorEntity:isValid()
            and Rifts.distance(game, z) < GHOST_REACH[2] then
            local now = simTime()
            if now - Rifts.ghostAt > GHOST_EVERY or #Rifts.ghosts == 0 then
                Rifts.ghostAt, Rifts.ghosts = now, {}
                for i = 1, 4 do
                    local a, r = math.random() * 2 * math.pi, GHOST_REACH[1]
                        + math.random() * (GHOST_REACH[2] - GHOST_REACH[1])
                    Rifts.ghosts[i] = { x = math.cos(a) * r, y = (math.random() - 0.5) * r * 0.5, z = math.sin(a) * r }
                end
            end
            for i = 1, stage do
                out[#out + 1] = {
                    entity = z.anchorEntity, signature = true, sizeClass = "medium", label = "Unknown signal",
                    color = { 0.91, 0.85, 0.66 }, offset = Rifts.ghosts[i], uncertainty = 20,
                }
            end
        end
    end
    return out
end

function Rifts.reset()
    Rifts.crumbled, Rifts.crumbling = 0, false
    Rifts.ghostAt, Rifts.ghosts = -math.huge, {}
end

---@type Mesh
local quadMesh
---@type Shader
local shader
---@type ShaderBlockType<DrawBlockData>
local DrawBlock
---@type PipelineState
local PIPELINE

--- Draws a rift (shader/fragment/effect/rift_draw.glsl): one quad in the
--- alpha pass, over the scene behind it.
---@param zone ResourceZone
---@return fun(_entity: Entity, blendMode: integer)
function Rifts.renderer(zone)
    local rng = RNG.Create(zone.seed + 31)
    local lean, around = rng:getUniform() * 0.5, rng:getUniform() * 2 * math.pi
    local ax, ay, az = math.sin(lean) * math.cos(around), math.cos(lean), math.sin(lean) * math.sin(around)
    local phase = tonumber(zone.seed % 997) or 0
    return function(_entity, blendMode)
        if blendMode ~= BlendMode.Alpha then return end
        if zone.remaining < 1 and not zone.fade then return end
        if not shader then
            quadMesh = Primitive.Billboard(-1, -1, 1, 1)
            shader = Cache.Shader("billboard/explosion_draw", "effect/rift_draw")
            DrawBlock = shader:blockType("DrawBlock")
            PIPELINE = { blend = BlendMode.Alpha, cull = CullFace.None, depthTest = false, depthWrite = false }
        end
        local eye = CameraManager:getEye()
        local up = Vec3f(0, 1, 0)
        local cam = CameraManager:getActiveCameraEntity()
        local ct = cam and cam:get(PhysicsComponents.Transform)
        if ct then up = ct:getRot():getUp() end
        local pass = Renderer:currentPass()
        pass:setPipeline(require("Render.Pipelines").get(shader, PIPELINE))
        require("Render.SceneDepth").bind(pass, 0)
        local d = pass:alloc(DrawBlock)
        local m = d.mWorld
        m[0], m[5], m[10], m[15] = 1, 1, 1, 1
        local u, p = d.drawUser, zone.position
        u[0], u[1], u[2], u[3] = ResourceZones.clock, phase, zone.restless, zone.remaining >= 1 and 1 or zone.fade or 0
        -- It stands well inside the harrow's reach, longer the richer it is
        u[4], u[5], u[6], u[7] = p.x - eye.x, p.y - eye.y, p.z - eye.z, zone.radius * 0.55
        u[8], u[9], u[10], u[11] = up.x, up.y, up.z, zone.remaining / math.max(1, zone.capacity)
        u[12], u[13], u[14], u[15] = ax, ay, az, zone.flash or 0
        pass:drawMesh(quadMesh)
    end
end

return Rifts

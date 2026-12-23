local Registry = require("Core.ECS.Registry")
local Entity = require("Core.ECS.Entity")
local QuickProfiler = require("Shared.Tools.QuickProfiler")
local CoreComponents = require("Modules.Core.Components")
local Physics = require("Modules.Physics.Components")
local Rendering = require("Modules.Rendering.Components")
local ConstructComponents = require("Modules.Constructs.Components")
local Salvage = require("Modules.Salvage.Components")
local CameraManager = require("Modules.Cameras.Managers.CameraManager")
local Pipelines = require("Render.Pipelines")
local Primitive = require("Shared.Generation.Meshes.Primitive")
local ExplosionEffectEntity = require("Modules.Constructs.Entities.ExplosionEffectEntity")
local PointLightEffectEntity = require("Modules.Constructs.Entities.PointLightEffectEntity")
local DebrisSystem = require("Modules.Constructs.Systems.DebrisSystem")
local DebrisFieldSystem = require("Modules.Salvage.Systems.DebrisFieldSystem")
local FireSystem = require("Modules.Salvage.Systems.FireSystem")
local HullDamageSystem = require("Modules.Salvage.Systems.HullDamageSystem")
local Items = require("Shared.Registries.Items")
local Economy = require("Modules.Economy.Components")
local InventoryManager = require("Modules.Economy.Managers.InventoryManager")
local SimClock = require("Shared.Helpers.SimClock")
local MeshIndexData = require("Shared.Helpers.MeshIndexData")

---How a hull dies, in stages. When its health runs out (`begin`, called by whoever sees it die) it
---does not just vanish in one fireball:
---  1. its last seconds (longer for a larger hull): secondary explosions go off at points round its
---     hull, each lighting it and flaring its breaches, fires break out, and the hull glows as wrecked;
---  2. the final blast: a flash that lights every hull nearby for a moment, a shell of the hull's gas
---     flung out (larger for a hold of gas) and gone within a second, the fireball, a spray of
---     shrapnel, and a kick to the camera if it is close;
---  3. how it ends: it breaks into pieces of its own hull that tumble apart and cool (a debris field,
---     `DebrisFieldSystem`, kept by its wreck), or its hull stays whole, burnt out (burning a while or
---     dark; its wreck's hulk). A station burns out; it does not break up.
---A station dies at its own scale (`STATION`): its last seconds last longer the larger it is, its
---explosions go off on its plates (points on its own hull, not its box: a station's box is mostly the
---space round its spire), growing as it goes, each setting a fire there and blowing plates and girders
---off it (`DebrisSystem:spray`); its final blast tears it at several places at once, and its hulk
---burns on for minutes.
---Whoever removes the hull waits while it is dying (`isDying`) and takes its field for its wreck
---(`takeField`). Runs at PreRender (stages and gas shells).
---@class DestructionSystem
---@overload fun(self: DestructionSystem): DestructionSystem class internal
---@overload fun(): DestructionSystem class external
local DestructionSystem = Class("DestructionSystem", function(self)
    self:registerVars()
    self:registerEvents()
end)

-- By size class: seconds before the final blast, secondary explosions in that time, the share of
-- hulls that break up, and the gas shell's reach (hull radii) and seconds. In vacuum there is no
-- shockwave: what flies out is the hull's air, fuel and vaporised metal, a shell that is thick and
-- hot for a moment and thins out of sight within a second.
local STAGES = {
    small   = { lastS = { 0.5, 0.9 }, secondaries = { 1, 2 }, breakShare = 0.6, shell = 3.0, shellS = 0.5 },
    medium  = { lastS = { 1.1, 1.7 }, secondaries = { 3, 4 }, breakShare = 0.55, shell = 3.3, shellS = 0.6 },
    large   = { lastS = { 1.8, 2.6 }, secondaries = { 5, 7 }, breakShare = 0.5, shell = 3.6, shellS = 0.7 },
    capital = { lastS = { 2.8, 4.0 }, secondaries = { 8, 12 }, breakShare = 0.45, shell = 4.0, shellS = 0.8 },
}
-- A station's death, by its radius in kilometres (`km`): its last seconds (`lastS` + `lastPerKm`
-- per km, at most `lastMax`), its secondary explosions (likewise), their size in its radius (from
-- `secondary` at the first to `secondaryEnd` at the last), its final blast's size and its sectional
-- blasts with it, its fires (at most `fires`, each `fireLength` of its radius long), the seconds its
-- hulk burns after (`burnS` + `burnPerKm` per km, at most `burnMax`), and the wreckage shed (shards a
-- secondary explosion, of `shardSize` of its radius; `blastShards` at each sectional blast).
local STATION = {
    lastS = 7, lastPerKm = 3.5, lastMax = 20,
    secondaries = 12, secondariesPerKm = 10, secondariesMax = 48,
    secondary = { 0.05, 0.09 }, secondaryEnd = { 0.09, 0.16 },
    blast = 1.6, sections = 4, sectionSize = 0.3,
    fires = 16, fireLength = 0.06, burnS = 90, burnPerKm = 60, burnMax = 300,
    sites = 32, shards = { 1, 3 }, shardSize = 0.012, blastShards = 5,
}

-- Size classes in order, and the hull radius (metres) from which a hull counts as each.
local RANK = { small = 1, medium = 2, large = 3, capital = 4 }
local CLASS_FROM_M = { { "capital", 450 }, { "large", 180 }, { "medium", 80 } }

---@param body RigidBody
---@return string
local function classBySize(body)
    local metres = body:getBoundingRadius() / require("Config.Gen.UniverseScaleConfig"):toGameUnits(1, "starSystem")
    for _, entry in ipairs(CLASS_FROM_M) do
        if metres >= entry[2] then return entry[1] end
    end
    return "small"
end

-- A death explosion's size, in bounding radii of the hull; a secondary's, in its hull's radius.
local BLAST_RADII = 3.5
local SECONDARY_MIN, SECONDARY_MAX = 0.35, 0.75
-- The flash: its reach in the fireball's light reach, its strength in the fireball's, its seconds.
local FLASH_REACH, FLASH_STRENGTH, FLASH_S = 3.0, 2.5, 0.35
-- The gas a hold carried makes the shell larger: one more hull radius per `GAS_PER_RADIUS` units of
-- gas aboard, at most `GAS_RADII_MAX` more.
local GAS_PER_RADIUS, GAS_RADII_MAX = 150, 1.5
-- The camera's kick from a blast this many of its sizes away or nearer (less farther out).
local SHAKE_SIZES, SHAKE_MAX = 6, 0.8
-- How long a final blast waits, at most, for the pieces its hull breaks into (`DebrisFieldSystem:prepare`).
local PIECES_WAIT_S = 3

local shellMesh, shellShader, DrawBlock

-- The gas items' ids (made on first use).
local gasIds

---@param hull Entity
---@return number Hull radii the gas in its hold adds to its blast's gas shell
local function gasRadii(hull)
    local inventory = hull:get(Economy.Inventory)
    if not inventory then return 0 end
    if not gasIds then
        gasIds = {}
        for _, item in pairs(Items.Gases) do
            if type(item) == "table" and item.id then gasIds[item.id] = true end
        end
    end
    local units = 0
    for itemId in pairs(inventory:getInventory()) do
        if gasIds[itemId] then units = units + InventoryManager:count(inventory, itemId) end
    end
    return math.min(GAS_RADII_MAX, units / GAS_PER_RADIUS)
end

---Draws a gas shell in the additive pass: a camera-facing billboard the shell's size.
local function renderShell(entity, blendMode)
    if blendMode ~= BlendMode.Additive then return end
    local gas = entity:get(Salvage.GasShell)
    local transform = entity:get(Physics.Transform)
    if not gas or not transform or gas.age >= gas.life then return end
    if not shellMesh then
        shellMesh = Primitive.Billboard(-1, -1, 1, 1)
        shellShader = Cache.Shader("billboard/quad_draw", "effect/gas_shell_draw")
        DrawBlock = shellShader:blockType("DrawBlock")
    end
    local pos, eye = transform:getPos(), CameraManager:getEye()
    local life = gas.age / gas.life
    -- Fast out, slowing: most of its reach in its first third.
    local reach = 1 - math.exp(-4 * life)
    local pass = Renderer:currentPass()
    pass:setPipeline(Pipelines.get(shellShader, Pipelines.Additive))
    local d = pass:alloc(DrawBlock)
    local m = d.mWorld
    m[0], m[5], m[10], m[15] = 1, 1, 1, 1
    m[12], m[13], m[14] = pos.x - eye.x, pos.y - eye.y, pos.z - eye.z
    local user = d.drawUser
    -- The billboard a little larger than the shell (its frayed rim); the shell's radius in it.
    user[0], user[1], user[2], user[3] = reach / 1.15, gas.brightness * (1 - life) ^ 2.5, gas.seed, life
    user[4] = gas.radius * 1.15
    pass:drawMesh(shellMesh)
end

function DestructionSystem:registerVars()
    self.profiler = QuickProfiler("DestructionSystem", false, false)
    self.rng = RNG.Create(3307)
    self.serial = 0
    ---@type table<integer, Entity> Entity id -> the dying hulls
    self.dying = {}
    ---@type table<integer, Entity> Entity id of a hull that broke up -> its debris field
    self.fields = {}
    ---@type Entity[]
    self.shells = {}
end

function DestructionSystem:registerEvents()
    EventBus:subscribe(Event.PreRender, self, self.onPreRender)
end

---@param hull Entity
---@return RigidBody|nil
local function bodyOf(hull)
    local rbc = Registry:hasEntity(hull) and hull:get(Physics.RigidBody)
    return rbc and rbc:getRigidBody()
end

---The hull's mesh (its first).
---@param hull Entity
---@return Mesh|nil mesh, Material|nil material
local function meshOf(hull)
    local render = hull:get(Rendering.Render)
    local meshes = render and render:getMeshes()
    local first = meshes and meshes[1]
    return first and first.mesh, first and first.material
end

---Points on a hull's plates where its explosions and fires break out (`DyingComponent.sites`): of a
---few hundred of its mesh's triangles drawn at random, the largest (its decks' and rings' plates, not
---its greebles), `count` of them in a random order, each at its triangle's middle facing out.
---@param hull Entity
---@param body RigidBody
---@param rng RNG
---@param count integer
---@return table[]|nil sites
local function sitesOf(hull, body, rng, count)
    local mesh = meshOf(hull)
    if not mesh then return nil end
    local triangles = math.floor(mesh:getIndexCount() / 3)
    if triangles == 0 then return nil end
    local scale = body:getScale()
    local drawn = {}
    MeshIndexData.read(mesh, function(indices)
        for _ = 1, math.min(triangles, count * 12) do
            local t = rng:getInt(0, triangles - 1) * 3
            local a = mesh:getVertex(tonumber(indices[t]))
            local b = mesh:getVertex(tonumber(indices[t + 1]))
            local c = mesh:getVertex(tonumber(indices[t + 2]))
            local ux, uy, uz = b.px - a.px, b.py - a.py, b.pz - a.pz
            local wx, wy, wz = c.px - a.px, c.py - a.py, c.pz - a.pz
            local nx, ny, nz = uy * wz - uz * wy, uz * wx - ux * wz, ux * wy - uy * wx
            local area = math.sqrt(nx * nx + ny * ny + nz * nz)
            if area > 0 then
                drawn[#drawn + 1] = {
                    area = area,
                    offset = Vec3f((a.px + b.px + c.px) / 3 * scale, (a.py + b.py + c.py) / 3 * scale,
                        (a.pz + b.pz + c.pz) / 3 * scale),
                    normal = Vec3f(nx / area, ny / area, nz / area),
                }
            end
        end
    end)
    table.sort(drawn, function(p, q) return p.area > q.area end)
    local sites = {}
    for i = 1, math.min(count, #drawn) do sites[i] = drawn[i] end
    -- In a random order: the largest plates are not all the first to go.
    for i = #sites, 2, -1 do
        local j = rng:getInt(1, i)
        sites[i], sites[j] = sites[j], sites[i]
    end
    return #sites > 0 and sites or nil
end

---A site's place and its normal in the world.
---@param body RigidBody
---@param site table
---@return Position at, Vec3f normal
local function siteInWorld(body, site)
    local rot, p = body:getRot(), body:getPos()
    local o, n = rot:mulV(site.offset), rot:mulV(site.normal)
    return Position(p.x + o.x, p.y + o.y, p.z + o.z), n
end

---Starts a hull's death: its last seconds, then its final blast.
---@param hull Entity
---@param sizeClass string|nil Its death explosion's class (`Config.weapons.deathExplosion`)
function DestructionSystem:begin(hull, sizeClass)
    if not Registry:hasEntity(hull) or hull:get(Salvage.Dying) then return end
    local station = hull:get(ConstructComponents.SpaceStation) ~= nil
    -- At least the class its size makes it (a hull given none, or too small a one, dies by its size);
    -- a station as the largest hulls do, whatever its targeting class says.
    local body = bodyOf(hull)
    local bySize = body and classBySize(body)
    if bySize and RANK[bySize] > (RANK[sizeClass] or 0) then sizeClass = bySize end
    if station then sizeClass = "capital" end
    if not STAGES[sizeClass] then sizeClass = "small" end
    local stage = STAGES[sizeClass]
    local rng = self.rng
    self.serial = self.serial + 1
    local now = SimClock:now()
    local lastS = rng:getUniformRange(stage.lastS[1], stage.lastS[2])
    local secondaries = rng:getInt(stage.secondaries[1], stage.secondaries[2])
    local sites, burnUntil
    if station and body then
        -- At its own scale: longer and more of them the larger it is, on its plates.
        local km = body:getBoundingRadius() / require("Config.Gen.UniverseScaleConfig"):toGameUnits(1000, "starSystem")
        lastS = math.min(STATION.lastMax, STATION.lastS + STATION.lastPerKm * km) * rng:getUniformRange(0.9, 1.1)
        secondaries = math.min(STATION.secondariesMax, math.floor(STATION.secondaries + STATION.secondariesPerKm * km))
        sites = sitesOf(hull, body, rng, STATION.sites)
        burnUntil = now + lastS + math.min(STATION.burnMax, STATION.burnS + STATION.burnPerKm * km)
    end
    local dying = Salvage.Dying({
        sizeClass = sizeClass,
        startedAt = now,
        blastAt = now + lastS,
        secondaries = secondaries,
        breaksUp = not station and rng:getUniform() < stage.breakShare,
        seed = self.serial * 7919 + rng:getInt(0, 7918),
        sites = sites,
        burnUntil = burnUntil,
    })
    Log.Debug("[Destruction] a hull dies: %s (%.0f m), %d secondaries over %.1f s, %s", dying.sizeClass,
        body and body:getBoundingRadius() / require("Config.Gen.UniverseScaleConfig"):toGameUnits(1, "starSystem") or 0,
        dying.secondaries, dying.blastAt - now, dying.breaksUp and "breaks up" or "stays whole")
    hull:add(dying)
    self.dying[hull.id] = hull
    local mesh = dying.breaksUp and body and meshOf(hull)
    if mesh then dying.pieces = DebrisFieldSystem:prepare(body, mesh, dying.seed) end
    -- It looks wrecked at once: the worst of its damage, flaring.
    local damage = hull:get(Salvage.HullDamage)
    if not damage then
        damage = Salvage.HullDamage(rng:getUniformRange(0, 100))
        hull:add(damage)
    end
    damage.damage, damage.lastHitAt = 1, now
end

---@param hull Entity
---@return boolean Whether it is in its last seconds (its final blast still to come)
function DestructionSystem:isDying(hull)
    local dying = Registry:hasEntity(hull) and hull:get(Salvage.Dying)
    return dying ~= nil and not dying.blasted
end

---The debris field a hull broke into, for its wreck (it is given once).
---@param hull Entity
---@return Entity|nil
function DestructionSystem:takeField(hull)
    local field = self.fields[hull.id]
    self.fields[hull.id] = nil
    return field
end

---A point on the hull, in the world: on its box, at a random place.
---@param body RigidBody
---@param rng RNG
---@return Position
local function pointOn(body, rng)
    local box = Box3f()
    body:getBoundingBoxLocal(box)
    local x = box.lowerx + (box.upperx - box.lowerx) * rng:getUniformRange(0.1, 0.9)
    local y = box.lowery + (box.uppery - box.lowery) * rng:getUniformRange(0.2, 0.8)
    local z = box.lowerz + (box.upperz - box.lowerz) * rng:getUniformRange(0.1, 0.9)
    local o = body:getRot():mulV(Vec3f(x, y, z))
    local p = body:getPos()
    return Position(p.x + o.x, p.y + o.y, p.z + o.z)
end

---@param hull Entity
---@param dying DyingComponent
---@param body RigidBody
---@param now number
function DestructionSystem:secondary(hull, dying, body, now)
    if dying.sites then return self:stationSecondary(hull, dying, body, now) end
    local rng = self.rng
    local preset = Config.weapons.deathExplosion[dying.sizeClass]
    local radius = body:getBoundingRadius()
    local size = math.min(preset.size * 0.5, radius * rng:getUniformRange(SECONDARY_MIN, SECONDARY_MAX))
    local v = body:getVelocity()
    self.serial = self.serial + 1
    ExplosionEffectEntity(self.serial * 7919, {
        position = pointOn(body, rng),
        size = size,
        duration = rng:getUniformRange(0.8, 1.3),
        lightIntensity = preset.lightIntensity * 0.25,
        lightRadius = math.min(preset.lightRadius * 0.5, radius * 3),
        velocity = { x = v.x, y = v.y, z = v.z },
    })
    local damage = hull:get(Salvage.HullDamage)
    if damage then damage.lastHitAt = now end
    -- Every other one sets something alight.
    if rng:getUniform() < 0.5 then FireSystem:ignite(hull, dying.blastAt + 0.5, { count = 1, size = 0.7 }) end
end

---How many fires burn on a hull.
---@param hull Entity
---@return integer
function DestructionSystem:firesOn(hull)
    local n = 0
    for _, fire in ipairs(FireSystem.fires) do
        local data = Registry:hasEntity(fire) and fire:get(Salvage.Fire)
        if data and data.anchorId == hull.id then n = n + 1 end
    end
    return n
end

---An explosion on a station's plates (one of its `sites`), larger the nearer its end: it lights the
---hull round it, may set a fire there (burning on after the final blast) and blows wreckage off.
---@param hull Entity
---@param dying DyingComponent
---@param body RigidBody
---@param now number
function DestructionSystem:stationSecondary(hull, dying, body, now)
    local rng = self.rng
    local preset = Config.weapons.deathExplosion[dying.sizeClass]
    local radius = body:getBoundingRadius()
    local along = 1 - dying.secondaries / math.max(1, dying.total)
    local lo = STATION.secondary[1] + (STATION.secondaryEnd[1] - STATION.secondary[1]) * along
    local hi = STATION.secondary[2] + (STATION.secondaryEnd[2] - STATION.secondary[2]) * along
    local size = radius * rng:getUniformRange(lo, hi)
    local site = dying.sites[rng:getInt(1, #dying.sites)]
    local at, normal = siteInWorld(body, site)
    local v = body:getVelocity()
    self.serial = self.serial + 1
    ExplosionEffectEntity(self.serial * 7919, {
        position = at,
        size = size,
        duration = rng:getUniformRange(1.0, 1.8),
        lightIntensity = preset.lightIntensity * 0.35,
        lightRadius = size * 3,
        velocity = { x = v.x, y = v.y, z = v.z },
    })
    local damage = hull:get(Salvage.HullDamage)
    if damage then damage.lastHitAt = now end
    if rng:getUniform() < 0.5 and self:firesOn(hull) < STATION.fires then
        FireSystem:ignite(hull, dying.burnUntil, { sites = { site }, length = radius * STATION.fireLength })
    end
    local _, material = meshOf(hull)
    DebrisSystem:spray(at, normal, v, radius * STATION.shardSize, rng:getInt(STATION.shards[1], STATION.shards[2]),
        material)
end

---A station's final blast: the fireball at its middle and sectional blasts across its plates at once,
---the flash, the camera's kick, wreckage from every blast; its hulk stays, burnt, its fires (all it
---can carry) burning for minutes.
---@param hull Entity
---@param dying DyingComponent
---@param body RigidBody
function DestructionSystem:stationBlast(hull, dying, body)
    local rng = RNG.Create(dying.seed)
    local preset = Config.weapons.deathExplosion[dying.sizeClass]
    local p, v = body:getPos(), body:getVelocity()
    local radius = body:getBoundingRadius()
    local size = radius * STATION.blast
    local velocity = { x = v.x, y = v.y, z = v.z }
    ExplosionEffectEntity(dying.seed, {
        position = Position(p.x, p.y, p.z),
        size = size,
        duration = preset.duration * 1.5,
        lightIntensity = preset.lightIntensity,
        lightRadius = size * 1.5,
        velocity = velocity,
    })
    PointLightEffectEntity(dying.seed + 1, {
        position = Position(p.x, p.y, p.z),
        color = Color(1.0, 0.85, 0.65, 1.0),
        radius = size * 1.5 * FLASH_REACH,
        intensity = preset.lightIntensity * FLASH_STRENGTH,
        duration = FLASH_S * 2,
        fadeOutDuration = FLASH_S * 2,
    })
    local _, material = meshOf(hull)
    for i = 1, STATION.sections do
        local site = dying.sites[rng:getInt(1, #dying.sites)]
        local at, normal = siteInWorld(body, site)
        local sectionSize = radius * STATION.sectionSize * rng:getUniformRange(0.7, 1.2)
        ExplosionEffectEntity(dying.seed + 1 + i, {
            position = at,
            size = sectionSize,
            duration = preset.duration * rng:getUniformRange(1.0, 1.4),
            lightIntensity = preset.lightIntensity * 0.5,
            lightRadius = sectionSize * 2,
            velocity = velocity,
        })
        DebrisSystem:spray(at, normal, v, radius * STATION.shardSize * 1.5, STATION.blastShards, material)
    end
    local eye = CameraManager:getEye()
    if eye then
        local dx, dy, dz = p.x - eye.x, p.y - eye.y, p.z - eye.z
        local near = 1 - math.sqrt(dx * dx + dy * dy + dz * dz) / (size * SHAKE_SIZES)
        if near > 0 then CameraManager:getShake():addTrauma(SHAKE_MAX * near) end
    end
    -- It burns on: as many fires as it carries, at places not yet burning (another site each). Its
    -- turrets are burnt with it (its moving parts too: `StationMotionSystem`).
    hull:add(Salvage.Burnt(SimClock:now()))
    local children = hull:get(CoreComponents.Children)
    if children then
        for child in children:iterChildren() do
            if Registry:hasEntity(child) and child:get(ConstructComponents.Turret) and not child:get(Salvage.Burnt) then
                child:add(Salvage.Burnt(SimClock:now()))
            end
        end
    end
    hull:add(Salvage.Burning(dying.burnUntil))
    local more = STATION.fires - self:firesOn(hull)
    if more > 0 then
        local sites = {}
        for i = 1, math.min(more, #dying.sites) do sites[i] = dying.sites[i] end
        FireSystem:ignite(hull, dying.burnUntil, { sites = sites, length = radius * STATION.fireLength })
    end
end

---The final blast: flash, gas shell, fireball, shrapnel, and how the hull ends.
---@param hull Entity
---@param dying DyingComponent
---@param body RigidBody
function DestructionSystem:blast(hull, dying, body)
    dying.blasted = true
    if dying.sites then
        self:stationBlast(hull, dying, body)
        hull:remove(Salvage.HullDamage)
        return
    end
    local rng = RNG.Create(dying.seed)
    local preset = Config.weapons.deathExplosion[dying.sizeClass]
    local stage = STAGES[dying.sizeClass]
    local p, v = body:getPos(), body:getVelocity()
    local radius = body:getBoundingRadius()
    local size = math.min(preset.size, radius * BLAST_RADII)
    local share = size / preset.size
    local lightRadius = math.min(preset.lightRadius, size * 1.5)
    local velocity = { x = v.x, y = v.y, z = v.z }

    ExplosionEffectEntity(dying.seed, {
        position = Position(p.x, p.y, p.z),
        size = size,
        duration = preset.duration * (0.6 + 0.4 * share),
        lightIntensity = preset.lightIntensity * math.max(0.1, share),
        lightRadius = lightRadius,
        velocity = velocity,
    })
    -- The flash: brief, far-reaching, white-hot: the hulls round it light up.
    PointLightEffectEntity(dying.seed + 1, {
        position = Position(p.x, p.y, p.z),
        color = Color(1.0, 0.85, 0.65, 1.0),
        radius = lightRadius * FLASH_REACH,
        intensity = preset.lightIntensity * math.max(0.15, share) * FLASH_STRENGTH,
        duration = FLASH_S,
        fadeOutDuration = FLASH_S,
    })
    local shell = Entity.Create("GasShell",
        Physics.Transform(),
        Salvage.GasShell({ radius = radius * (stage.shell + gasRadii(hull)), life = stage.shellS, brightness = 0.8,
            seed = rng:getUniformRange(0, 100), velocity = velocity }),
        Rendering.Render(renderShell))
    shell:get(Physics.Transform):setPos(Position(p.x, p.y, p.z))
    self.shells[#self.shells + 1] = shell

    -- The camera's kick, by how close the blast is for its size.
    local eye = CameraManager:getEye()
    if eye then
        local dx, dy, dz = p.x - eye.x, p.y - eye.y, p.z - eye.z
        local d = math.sqrt(dx * dx + dy * dy + dz * dz)
        local near = 1 - d / (size * SHAKE_SIZES)
        if near > 0 then CameraManager:getShake():addTrauma(SHAKE_MAX * near) end
    end

    local render = hull:get(Rendering.Render)
    local meshes = render and render:getMeshes()
    local mesh, material = meshes and meshes[1] and meshes[1].mesh, meshes and meshes[1] and meshes[1].material
    if dying.breaksUp and mesh and material then
        DebrisSystem:breakUp(body, material)
        self.fields[hull.id] = DebrisFieldSystem:breakUp(body, mesh, material, dying.seed)
        self:hide(hull)
    else
        -- Its hull stays: burnt out, burning a while (longer the larger) or gone dark.
        hull:add(Salvage.Burnt(SimClock:now()))
        if rng:getUniform() < 0.6 then
            local seconds = (dying.sizeClass == "small" and 20 or 35) + rng:getUniformRange(0, 25)
            hull:add(Salvage.Burning(SimClock:now() + seconds))
            FireSystem:ignite(hull, SimClock:now() + seconds)
        end
    end
    hull:remove(Salvage.HullDamage)
end

---Hides a hull that broke up, and what it carries (turrets): its pieces are drawn instead.
---@param hull Entity
function DestructionSystem:hide(hull)
    local function hideTree(entity, depth)
        if depth > 8 or not Registry:hasEntity(entity) then return end
        local render = entity:get(Rendering.Render)
        if render then render:setVisible(false) end
        local children = entity:get(CoreComponents.Children)
        if children then
            for child in children:iterChildren() do hideTree(child, depth + 1) end
        end
    end
    hideTree(hull, 0)
    local targetable = hull:get(ConstructComponents.Targetable)
    if targetable then targetable:setEnabled(false) end
end

function DestructionSystem:onPreRender(data)
    local dt = data:deltaTime()
    self.profiler:start()
    local now = SimClock:now()
    local done = {}
    for id, hull in pairs(self.dying) do
        local dying = Registry:hasEntity(hull) and hull:get(Salvage.Dying)
        local body = dying and bodyOf(hull)
        if not body then
            done[#done + 1] = id
        elseif not dying.blasted then
            if dying.secondaries > 0 and now >= dying.nextAt then
                dying.secondaries = dying.secondaries - 1
                self:secondary(hull, dying, body, now)
                -- The next one soon, spread over what is left of its last seconds.
                local left = math.max(0.05, dying.blastAt - now)
                dying.nextAt = now + left / (dying.secondaries + 1) * self.rng:getUniformRange(0.6, 1.2)
            end
            local ready = not dying.pieces or dying.pieces:isDone() or now >= dying.blastAt + PIECES_WAIT_S
            if now >= dying.blastAt and ready then
                self:blast(hull, dying, body)
                done[#done + 1] = id
            end
        end
    end
    for _, id in ipairs(done) do self.dying[id] = nil end

    if #self.shells > 0 and dt > 0 then
        local kept = {}
        for _, shell in ipairs(self.shells) do
            local gas = Registry:hasEntity(shell) and shell:get(Salvage.GasShell)
            if gas then
                gas.age = gas.age + dt
                if gas.age >= gas.life then
                    Registry:destroyEntity(shell)
                else
                    local transform = shell:get(Physics.Transform)
                    local p, v = transform:getPos(), gas.velocity
                    transform:setPos(Position(p.x + v.x * dt, p.y + v.y * dt, p.z + v.z * dt))
                    kept[#kept + 1] = shell
                end
            end
        end
        self.shells = kept
    end
    self.profiler:stop()
end

---Forgets the dying hulls and removes what deaths leave round the scene: the gas shells, the debris
---fields and the hulls' damage looks (a new scene). The one place they are cleared: the scene's wrecks
---clear it (`WreckSystem:clear`).
function DestructionSystem:clear()
    for _, shell in ipairs(self.shells) do
        if Registry:hasEntity(shell) then Registry:destroyEntity(shell) end
    end
    self.dying, self.fields, self.shells = {}, {}, {}
    DebrisFieldSystem:clear()
    HullDamageSystem:clear()
end

return DestructionSystem()

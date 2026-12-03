-- Destruction Showcase: a ship next to the player's, worn down hit by hit until it dies, to look at
-- and tune how hulls take damage and come apart. The camera orbits it. It is hit every `HIT_S`:
-- scorch spreads, breaches open with hot rims and vent; at the end it goes through its death
-- (`DestructionSystem`: secondary explosions, the flash, the gas shell and fireball) and breaks into a
-- debris field of its own hull that drifts apart and cools, or stays whole and burnt (Enter forces
-- which). Regenerate (B) brings the next kind of ship in its faction's style; numpad keys: Enter
-- toggles break-up / burn-out, + hits it now, 0 kills it now.
-- LTHEORY_DESTRUCTION_KIND picks the first kind (a `ShipKindDefs` name), LTHEORY_DESTRUCTION_STYLE
-- its builder's faction type (an `Enums.FactionType` name), LTHEORY_DESTRUCTION_HIT_S the seconds
-- between hits, LTHEORY_DESTRUCTION_BREAK=0 has it burn out instead of breaking up. Its wreck holds
-- a little cargo; LTHEORY_DESTRUCTION_SALVAGE=1 brings the player's ship up to it once it has broken
-- up and holds the salvage key (`PlayerSalvageSystem`).

local Registry = require("Core.ECS.Registry")
local CoreComponents = require("Modules.Core.Components")
local Salvage = require("Modules.Salvage.Components")
local DestructionSystem = require("Modules.Salvage.Systems.DestructionSystem")
local DebrisFieldSystem = require("Modules.Salvage.Systems.DebrisFieldSystem")
local DamageEvents = require("Shared.Helpers.DamageEvents")
local WreckSystem = require("Modules.Salvage.Systems.WreckSystem")
local PlayerSalvageSystem = require("Modules.Player.Systems.PlayerSalvageSystem")
local Items = require("Shared.Registries.Items")
local HullStyles = require("Shared.Definitions.HullStyleDefs")
local ShipKinds = require("Shared.Definitions.ShipKindDefs")
local Helpers = require("Config.Scenarios.Helpers")
local PhysicsComponents = require("Modules.Physics.Components")

local KINDS = { "Fighter", "Hauler", "Frigate", "Bomber", "Miner", "Station" }
-- The station: a foundry this many metres across (its radius), at this health.
local STATION_KIND, STATION_RADIUS_M, STATION_HEALTH = "Foundry", 1500, 20000
local DISTANCE = 0.06 -- from the player's ship (game units, 1 = 10 km)
local HIT_S = tonumber(os.getenv("LTHEORY_DESTRUCTION_HIT_S")) or 1.2
-- The share of its hull each hit takes.
local HIT_SHARE = 0.11
-- The camera: round from the star's side by this much (radians, LTHEORY_DESTRUCTION_YAW), this many
-- hull radii out (the final blast fits in view).
local YAW = tonumber(os.getenv("LTHEORY_DESTRUCTION_YAW")) or 0.5
local CAMERA_RADII = 6
local SALVAGE = os.getenv("LTHEORY_DESTRUCTION_SALVAGE") == "1"
-- Seconds after the break before the player's ship comes up to salvage (LTHEORY_DESTRUCTION_SALVAGE).
local SALVAGE_AFTER_S = 3

local function kindIndex(name)
    for i, kind in ipairs(KINDS) do
        if kind == name then return i end
    end
    return 1
end

---Takes the ship down, and the debris it left.
local function clear(game)
    local data = game.scenarioData
    if data.wreck then WreckSystem:remove(data.wreck) end
    if data.field then DebrisFieldSystem:remove(data.field) end
    if data.handle then game:removeSceneConstruct(data.handle) end
    data.wreck, data.field, data.handle = nil, nil, nil
    PlayerSalvageSystem.held = false
end

---The camera on `entity`, `CAMERA_RADII` times `radius` out, from the lit side: hulls are lit from
---the star itself (`CelestialLightingSystem`), not the skybox's star direction `setOrbitFocus` turns by.
local function focus(game, entity, radius)
    local distances = game:orbitDistances(radius)
    distances.distance = radius * CAMERA_RADII
    game:setOrbitFocus(entity, distances)
    if game.starEntity then
        local s = game.starEntity:get(PhysicsComponents.Transform):getPos()
        local a = game.scenarioData.anchor
        game.player:setOrbitAngles(math.atan2(s.x - a.x, s.z - a.z) + YAW, 0.3)
    end
end

---Its death over: the ship goes, and leaves its wreck (as the spawner leaves a lost ship's), with a
---little cargo; the debris field it broke into is the wreck's.
local function leaveWreck(game)
    local data = game.scenarioData
    local ship = data.handle.root
    local body = data.handle.rigidBody
    local radius = Helpers.radius(ship)
    local p, v = body:getPos(), body:getVelocity()
    local field = DestructionSystem:takeField(ship)
    -- Its own design, so a hull left whole is built again as it was (burnt).
    data.wreck = WreckSystem:wreck({ kind = KINDS[data.kind], seed = data.design.seed, hull = data.design.hull,
        generation = data.design.generation, name = KINDS[data.kind], position = Position(p.x, p.y, p.z), velocity = Vec3d(v.x, v.y, v.z),
        rotation = body:getRot(), field = field,
        cargo = { [Items.RefinedMaterials.Steel.id] = 12, [Items.Gases.Hydrogen.id] = 30 } })
    data.wreckAt = Engine:getTime()
    game:removeSceneConstruct(data.handle)
    -- The camera stays on what is left: the hulk, or the field's largest piece.
    local hulk = WreckSystem.hulks[data.wreck.id]
    if hulk and hulk.root then focus(game, hulk.root, radius) end
    data.handle = nil
end

---Brings the player's ship up to the wreck and holds the salvage key.
local function salvage(game)
    local data = game.scenarioData
    local keel = data.wreck and WreckSystem.hulks[data.wreck.id] and WreckSystem.hulks[data.wreck.id].rigidBody
    local ship = game.playerShip
    local rbc = ship and ship:get(PhysicsComponents.RigidBody)
    local body = rbc and rbc:getRigidBody()
    if not keel or not body then return end
    local k, r = keel:getPos(), keel:getBoundingRadius() + body:getBoundingRadius()
    local eye = data.anchor
    local dx, dy, dz = eye.x - k.x, eye.y - k.y, eye.z - k.z
    local d = math.max(math.sqrt(dx * dx + dy * dy + dz * dz), 1e-9)
    -- Just off the piece, on the camera's side of it, nose to it.
    body:setPos(Position(k.x + dx / d * r * 2, k.y + dy / d * r * 2 + r * 0.5, k.z + dz / d * r * 2))
    body:setRot(Quat.FromLookUp(Vec3f(-dx / d, -dy / d, -dz / d), Vec3f(0, 1, 0)))
    -- Room for all of it (the player's own hold is small), so the laser keeps cutting.
    local inventory = ship:get(require("Modules.Economy.Components").Inventory)
    if inventory then inventory:setCapacity(5000) end
    PlayerSalvageSystem.held = true
    data.salvaging = true
end

---A new ship of the current kind, whole, where the showcase looks.
local function spawn(game)
    local data = game.scenarioData
    clear(game)
    local kindName = KINDS[data.kind]
    local style = HullStyles.forFactionType(Enums.FactionType[data.style])
    data.serial = data.serial + 1
    data.untilHit = HIT_S
    data.dead = false
    data.wreckAt, data.salvaging = nil, false
    if kindName == "Station" then
        -- A station: it dies as the largest hulls do and burns out (no wreck: it stays).
        local radius = require("Config.Gen.UniverseScaleConfig"):toGameUnits(STATION_RADIUS_M, "starSystem")
        data.handle = game.constructManager:createStation({ seed = data.seed + data.serial * 101,
            config = { position = data.anchor, scale = radius, isKinematic = true,
                generation = HullStyles.stationGenerationOf(style, STATION_KIND) } })
        local body = data.handle.rigidBody
        body:setScale(body:getScale() * radius / body:getBoundingRadius())
        game:addSceneConstruct(data.handle, "Station")
        local health = data.handle.root:get(CoreComponents.Health)
        health:setMaxHealth(STATION_HEALTH)
        health:setCurrentHealth(STATION_HEALTH)
        data.sizeClass, data.station = "capital", true
        focus(game, data.handle.root, Helpers.radius(data.handle.root))
        return
    end
    data.station = false
    local kind = ShipKinds[kindName]
    local hull = kind.hull or Enums.ShipHulls.Solo
    data.design = { seed = data.seed + data.serial * 101, hull = hull, generation = HullStyles.generationOf(style, kindName) }
    data.handle = game.constructManager:createShip({
        seed = data.design.seed,
        shipType = Enums.ShipType.Fighter,
        config = {
            hull = hull,
            generation = data.design.generation,
            position = data.anchor,
            scale = Config.game.shipHulls.scale[hull],
            isKinematic = true,
            flightProfile = Enums.FlightProfile.Solo,
        },
    })
    game:addSceneConstruct(data.handle, kindName)
    local health = data.handle.root:get(CoreComponents.Health)
    health:setMaxHealth(kind.hullHealth or 600)
    health:setCurrentHealth(kind.hullHealth or 600)
    data.sizeClass = kind.sizeClass or "small"
    focus(game, data.handle.root, Helpers.radius(data.handle.root))
end

---Hits the ship for `share` of its hull (as weapons report hits); at nothing left, it dies.
local function hit(game, share)
    local data = game.scenarioData
    local ship = data.handle and data.handle.root
    local health = ship and Registry:hasEntity(ship) and ship:get(CoreComponents.Health)
    if not health or data.dead then return end
    local amount = health:getMaxHealth() * share
    health:setCurrentHealth(health:getCurrentHealth() - amount)
    DamageEvents:report(ship.id, nil, amount)
    if health:isDestroyed() then
        data.dead = true
        DestructionSystem:begin(ship, data.sizeClass)
        local dying = ship:get(Salvage.Dying)
        if dying and data.breaks ~= nil and not data.station then dying.breaksUp = data.breaks end
    end
end

return {
    name = "Destruction Showcase",
    description = "A ship worn down hit by hit until it dies and breaks up; B brings the next kind.",
    stations = false,

    -- In sunlight: off the planet's day side (the default spawn is on its night side, in its shadow),
    -- the planet off to one side behind.
    spawnShip = function(game)
        local planet = game.planets and game.planets[1]
        if not planet or not game.starEntity then return game:defaultShipSpawn() end
        local p = planet:get(PhysicsComponents.Transform):getPos()
        local r = planet:get(PhysicsComponents.Transform):getScale()
        local s = game.starEntity:get(PhysicsComponents.Transform):getPos()
        local nx, ny, nz = s.x - p.x, s.y - p.y, s.z - p.z
        local len = math.max(math.sqrt(nx * nx + ny * ny + nz * nz), 1e-9)
        nx, ny, nz = nx / len, ny / len, nz / len
        -- Sideways: across the star's direction, in the plane.
        local sx, sz = -nz, nx
        local sl = math.max(math.sqrt(sx * sx + sz * sz), 1e-9)
        sx, sz = sx / sl, sz / sl
        return Position(p.x + (nx * 2.2 + sx * 1.3) * r, p.y + (ny * 2.2 + 0.4) * r, p.z + (nz * 2.2 + sz * 1.3) * r)
    end,

    setup = function(game)
        local data = game.scenarioData
        data.seed = game.rng:get31()
        data.serial = 0
        data.kind = kindIndex(os.getenv("LTHEORY_DESTRUCTION_KIND") or "Hauler")
        data.style = os.getenv("LTHEORY_DESTRUCTION_STYLE") or "TradingGuild"
        local breaks = os.getenv("LTHEORY_DESTRUCTION_BREAK")
        if breaks then data.breaks = breaks ~= "0" end
        data.anchor = Helpers.outward(game, DISTANCE)
        spawn(game)
    end,

    regenerate = function(game)
        local data = game.scenarioData
        data.kind = data.kind % #KINDS + 1
        spawn(game)
    end,

    update = function(game, dt)
        local data = game.scenarioData
        if dt <= 0 then return end
        local ship = data.handle and data.handle.root
        if data.dead and ship and not data.station and not DestructionSystem:isDying(ship) then leaveWreck(game) end
        if SALVAGE and data.wreckAt and not data.salvaging and Engine:getTime() - data.wreckAt > SALVAGE_AFTER_S then
            salvage(game)
        end
        data.untilHit = data.untilHit - dt
        if data.untilHit <= 0 then
            data.untilHit = HIT_S
            hit(game, HIT_SHARE)
        end
    end,

    onInput = function(game)
        local data = game.scenarioData
        if Input:isPressed(Button.KeyboardNumpadEnter) then
            data.breaks = not (data.breaks ~= false)
        elseif Input:isPressed(Button.KeyboardNumpadAdd) then
            hit(game, HIT_SHARE)
        elseif Input:isPressed(Button.KeyboardNumpad0) then
            hit(game, 1)
        end
    end,

    teardown = function(game)
        clear(game)
    end,

    controls = {
        { keys = "B", action = "Next kind of ship" },
        { keys = "Num +", action = "Hit it now" },
        { keys = "Num 0", action = "Kill it now" },
        { keys = "Num Enter", action = "Break up / burn out" },
    },

    overlayLines = function(game)
        local data = game.scenarioData
        local ship = data.handle and data.handle.root
        local health = ship and Registry:hasEntity(ship) and ship:get(CoreComponents.Health)
        local built, pooled, fields = DebrisFieldSystem:stats()
        return {
            string.format("Destruction Showcase: %s (%s), hull %d%%, %s", KINDS[data.kind], data.style,
                health and math.floor(health:getCurrentHealth() / health:getMaxHealth() * 100 + 0.5) or 0,
                data.breaks == false and "burns out" or (data.breaks and "breaks up" or "fate by chance")),
            string.format("debris: %d fields, %d pieces built, %d pooled", fields, built, pooled),
            "B: next kind    Num +: hit    Num 0: kill    Num Enter: break up / burn out",
        }
    end,
}

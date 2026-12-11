-- Battle testbed: two hostile fleets of armed fighters meet over open space, to watch and to measure
-- heavy weapon fire. A trading guild's fighters and a marauder band's start a few kilometres apart;
-- each fighter is on a patrol round the middle (a fighting job, not one the economy gave it), so
-- every one engages the nearest enemy within its guard range and its weapons do the rest. Lost
-- fighters leave wrecks (data, made hulks near the camera) and are replaced at their side's start,
-- so the battle keeps its size for as long as it runs.
-- The log reports, every few seconds, the ships each side has, the hits, damage and kills since the
-- start, and the frame time; the orbit camera follows a ship, Left and Right pick another.
--
-- Launch: ./bin/ltr.exe Testbeds/Battle
--         (or: cargo run -- Testbeds/Battle)
-- Environment:
--   LTHEORY_BATTLE_SHIPS      fighters a side (default 20)
--   LTHEORY_BATTLE_FRIGATES   frigates a side, behind the fighters (default 2)
--   LTHEORY_BATTLE_BOMBERS    bombers a side, between the fighters and the frigates (default 2)
--   LTHEORY_BATTLE_SECONDS    simulated seconds to run, then quit with a summary (default: until closed)
--   LTHEORY_BATTLE_SHOT       save a screenshot to this path once the fleets are engaged (at
--                             LTHEORY_BATTLE_SHOT_AT simulated seconds, default 25)
--   LTHEORY_BATTLE_REINFORCE  0 to let the fleets wear down instead of replacing losses (default 1)
--   LTHEORY_BATTLE_HULL       the fighters' hull strength (default: their own), lower for quick kills
--   LTHEORY_BATTLE_CAMERA     how far the camera follows its ship, in metres (default 4000)
--   LTHEORY_BATTLE_WEAPON     arm every fighter with this weapon (an `Enums.Weapon.Type` name, say
--                             IonCannon), to watch one weapon (default: each style's own guns)
--   LTHEORY_BATTLE_FOLLOW     the kind the camera follows first ("Fighter", "Bomber", "Frigate", or "Drone":
--                             the first drone out, once one is; default the first ship)
--   LTHEORY_BATTLE_SIDES      the two sides' faction types (`Enums.FactionType` names; they build in
--                             their style), default TradingGuild,Marauders
--   LTHEORY_CINEMATIC         1 to film the battle with the cinematic camera from the start
-- Camera: right mouse turns, the wheel zooms; I films the battle with the cinematic camera (Tab:
-- the next shot).

local Application             = require("States.Application")
local Registry                = require("Core.ECS.Registry")
local DrawEx                  = require("UI.DrawEx")
local Nav                     = require("Modules.Navigation")
local PhysicsComponents       = require("Modules.Physics.Components")
local CelestialEntities       = require("Modules.CelestialObjects.Entities")
local SolarSystemVisualizer   = require("Modules.CelestialObjects.Managers.SolarSystemVisualizer")
local CelestialLightingSystem = require("Modules.Rendering.Systems.CelestialLightingSystem")
local RenderCoreSystem        = require("Modules.Rendering.Systems.RenderCoreSystem")
local ShipFlightSystem        = require("Modules.Constructs.Systems.ShipFlightSystem")
local TravelDriveSystem       = require("Modules.Constructs.Systems.TravelDriveSystem")
local WeaponCombatSystem      = require("Modules.Constructs.Systems.WeaponCombatSystem")
local ExplosionEffectSystem   = require("Modules.Constructs.Systems.ExplosionEffectSystem")
local ConstructManager        = require("Modules.Constructs.Managers.ConstructManager")
local CameraEntity            = require("Modules.Cameras.Entities").Camera
local CameraManager           = require("Modules.Cameras.Managers.CameraManager")
local OrbitCameraController   = require("Modules.Cameras.Managers.CameraControllers.OrbitCameraController")
local CinematicDirector       = require("Modules.Cameras.Systems.CinematicDirector")
local PhotoActions            = require("Input.ActionBindings.PhotoActions")
local CameraDataComponent     = require("Modules.Cameras.Components.CameraDataComponent")
-- Required for its event subscriptions: it moves the orbit camera and reads its input.
local _                       = require("Modules.Cameras.Systems.CameraSystem")
local Skybox                  = require("Shared.Generation.Skybox")
local ScaleConfig             = require("Config.Gen.UniverseScaleConfig")
local DamageEvents            = require("Shared.Helpers.DamageEvents")
local Factions                = require("Modules.Factions.Components")
local FactionManager          = require("Modules.Factions.Managers.FactionManager")
-- Required for its event subscriptions: it flies the fighting jobs.
local _                       = require("Modules.Factions.Systems.CombatAgentSystem")
local SpawnerSystem           = require("Modules.Spawning.Systems.SpawnerSystem")
local WreckSystem             = require("Modules.Salvage.Systems.WreckSystem")
local Presence                = require("Modules.Presence")
local SubscriberProfile       = require("Shared.Tools.SubscriberProfile")
local Drones                  = require("Modules.Drones")
local CoreComponents          = require("Modules.Core.Components")
local PeopleManager           = require("Modules.People.Managers.PeopleManager")
local PeopleComponents        = require("Modules.People.Components")
local Actions                 = require("Input.ActionBindings.EconomyDemoActions")

---@class BattleTestbed: Application
local BattleTestbed = Subclass("BattleTestbed", Application)

local SEED = 20261127
local CAMERA_NAME = "BattleTestbed"
local STAR_RADIUS_M, STAR_DISTANCE_M = 7e8, 1.5e11
local SHIPS = tonumber(os.getenv('LTHEORY_BATTLE_SHIPS')) or 20
local FRIGATES = tonumber(os.getenv('LTHEORY_BATTLE_FRIGATES')) or 2
local BOMBERS = tonumber(os.getenv('LTHEORY_BATTLE_BOMBERS')) or 2
local SECONDS = tonumber(os.getenv('LTHEORY_BATTLE_SECONDS'))
local SHOT = os.getenv('LTHEORY_BATTLE_SHOT')
local SHOT_AT = tonumber(os.getenv('LTHEORY_BATTLE_SHOT_AT')) or 25
local REINFORCE = os.getenv('LTHEORY_BATTLE_REINFORCE') ~= '0'
local HULL = tonumber(os.getenv('LTHEORY_BATTLE_HULL'))
local CAMERA_M = tonumber(os.getenv('LTHEORY_BATTLE_CAMERA'))
local SIDES = { Enums.FactionType.TradingGuild, Enums.FactionType.Marauders }
do
    local names = {}
    for name in (os.getenv('LTHEORY_BATTLE_SIDES') or ""):gmatch("[^,]+") do names[#names + 1] = name end
    for i = 1, 2 do
        if names[i] then SIDES[i] = assert(Enums.FactionType[names[i]], "no faction type " .. names[i]) end
    end
end
-- In game units (a unit is 10 km): where each side starts, and the patrol both fly round the middle.
local STARTS = { Position(-0.8, 0, 0), Position(0.8, 0, 0) }
local PATROL_RADIUS, PATROL_POINTS = 0.3, 6
local SIM_STEP_S = 0.05
-- A metre in game units, for the speeds the log reports.
local METRE = ScaleConfig:toGameUnits(1, "starSystem")
local LOG_EVERY_S = 5
local FOLLOW = os.getenv('LTHEORY_BATTLE_FOLLOW')
local WEAPON = os.getenv('LTHEORY_BATTLE_WEAPON')

local HUD_FONT, HUD_FONT_SIZE = 'Unageo-Medium', 11
local HUD_X, HUD_Y, HUD_LINE = 40, 40, 22

function BattleTestbed:onInit()
    if WEAPON then
        require("Shared.Definitions.ArmamentRecipeDefs").armFightersWith(
            assert(Enums.Weapon.Type[WEAPON], "no weapon type " .. WEAPON))
    end
    self:createScene()

    -- No credits: neither side buys ships of its own.
    local guild, guildLeader = SpawnerSystem:spawnFaction({ type = SIDES[1], seed = SEED, credits = 0 })
    local raiders, boss = SpawnerSystem:spawnFaction({ type = SIDES[2], seed = SEED + 1, credits = 0 })
    -- At war, whatever their types (two lawful factions would leave each other alone).
    FactionManager:setBaseline(guild, raiders, -1)
    FactionManager:setRelation(guild, raiders, -1)
    self.patrol = {}
    for i = 1, PATROL_POINTS do
        local angle = (i - 1) / PATROL_POINTS * 2 * math.pi
        self.patrol[i] = Position(math.cos(angle) * PATROL_RADIUS, 0, math.sin(angle) * PATROL_RADIUS)
    end
    ---@type { leader: Entity, start: Position, ships: Entity[], lost: integer }[]
    self.sides = {
        { name = "guild", leader = guildLeader, start = STARTS[1], ships = {}, lost = 0 },
        { name = "marauders", leader = boss, start = STARTS[2], ships = {}, lost = 0 },
    }
    for _, side in ipairs(self.sides) do
        side.kinds = {}
        for i = 1, SHIPS do self:spawnShip(side, "Fighter", i) end
        for i = 1, FRIGATES do self:spawnShip(side, "Frigate", i) end
        for i = 1, BOMBERS do self:spawnShip(side, "Bomber", i) end
    end

    self.hits, self.damage = 0, 0
    self.unsubscribeDamage = DamageEvents:subscribe(function(_, _, amount)
        self.hits = self.hits + 1
        self.damage = self.damage + amount
    end)
    self.simTime, self.logClock, self.frames = 0, 0, 0
    self.realClock = TimeStamp.Now()
    self.lastLogReal = 0

    self:createCamera()
    self.selected = 1
    self:select(1)
    if FOLLOW then
        for i, ship in ipairs(self:ships()) do
            if self.sides[1].kinds[ship.id] == FOLLOW or self.sides[2].kinds[ship.id] == FOLLOW then
                self:select(i)
                break
            end
        end
    end
    if os.getenv("LTHEORY_CINEMATIC") == "1" then CinematicDirector:start() end
end

---The scene without the fleets: physics, the skybox and its star, navigation, the constructs, weapon
---combat and the spawner (a testbed built on this one makes its own ships in it).
function BattleTestbed:createScene()
    local tuning = Config.game.physics
    self.world = Physics.Create()
    self.world:setLengthUnit(tuning.lengthUnit)
    self.world:setContactNaturalFrequency(tuning.contactNaturalFrequency)
    self.skybox = Skybox.Create(SEED, true) -- the star below lights the scene

    local star = CelestialEntities.Star(SEED)
    local transform = star:get(PhysicsComponents.Transform)
    transform:setScale(ScaleConfig:toGameUnits(STAR_RADIUS_M, "star"))
    local d = ScaleConfig:toGameUnits(STAR_DISTANCE_M, "starSystem")
    transform:setPos(Position(-d * 0.6, d * 0.3, d * 0.75))
    SolarSystemVisualizer:materializeEntity(star, self.world)
    self.star = star

    Nav.attach(self.world)
    self.constructs = ConstructManager(Registry, self.world)
    self.weaponCombat = WeaponCombatSystem(self.world)
    SpawnerSystem:attach(self.world, self.constructs, { weaponCombat = self.weaponCombat })
end

---A ship of `kind` for `side`, on a patrol round the middle: fighters in a block round its start,
---frigates in a line behind them.
---@param side table
---@param kind string "Fighter", "Bomber" or "Frigate"
---@param index integer
function BattleTestbed:spawnShip(side, kind, index)
    local outward = side.start.x < 0 and -1 or 1
    local position
    if kind == "Frigate" then
        position = Position(side.start.x + outward * 0.6, 0, (index - (FRIGATES + 1) / 2) * 0.3)
    elseif kind == "Bomber" then
        position = Position(side.start.x + outward * 0.35, 0.1, (index - (BOMBERS + 1) / 2) * 0.12)
    else
        local row, column = math.floor((index - 1) / 10), (index - 1) % 10
        position = Position(side.start.x + outward * row * 0.04, (column - 4.5) * 0.04, (row % 2) * 0.02)
    end
    local ship = SpawnerSystem:spawnAgent({ kind = kind, owner = side.leader, position = position, economy = false })
    side.kinds[ship.id] = kind
    ship:add(Factions.CombatAgent(Enums.CombatTask.Patrol, self.patrol))
    local health = HULL and kind == "Fighter" and ship:get(CoreComponents.Health)
    if health then
        health:setMaxHealth(HULL)
        health:setCurrentHealth(HULL)
    end
    side.ships[#side.ships + 1] = ship
end

---Drops the lost ships from each side and, when reinforcing, replaces them.
function BattleTestbed:upkeep()
    for _, side in ipairs(self.sides) do
        local alive, count = {}, { Fighter = 0, Frigate = 0, Bomber = 0 }
        for _, ship in ipairs(side.ships) do
            if Registry:hasEntity(ship) then
                alive[#alive + 1] = ship
                local kind = side.kinds[ship.id]
                count[kind] = count[kind] + 1
            else
                side.lost = side.lost + 1
                side.kinds[ship.id] = nil
            end
        end
        side.ships = alive
        if REINFORCE then
            for i = count.Fighter + 1, SHIPS do self:spawnShip(side, "Fighter", i) end
            for i = count.Frigate + 1, FRIGATES do self:spawnShip(side, "Frigate", i) end
            for i = count.Bomber + 1, BOMBERS do self:spawnShip(side, "Bomber", i) end
        end
    end
end

function BattleTestbed:createCamera()
    local camera = CameraEntity()
    CameraManager:registerCamera(CAMERA_NAME, camera)
    self.camera = OrbitCameraController(camera, {
        initialPitch = 0.35, distance = CAMERA_M and CAMERA_M * 1e-4 or 0.4, minDistance = 0.001, maxDistance = 50, zoomRatio = 0.15, mouseSensitivity = 0.01,
    })
    camera:get(CameraDataComponent):setController(self.camera)
    CameraManager:setActiveCamera(CAMERA_NAME)
    self.camera:enable()
end

---@return Entity[]
function BattleTestbed:ships()
    local list = {}
    for _, side in ipairs(self.sides) do
        for _, ship in ipairs(side.ships) do
            if Registry:hasEntity(ship) then list[#list + 1] = ship end
        end
    end
    return list
end

---@param index integer
function BattleTestbed:select(index)
    local ships = self:ships()
    if #ships == 0 then return end
    self.selected = (index - 1) % #ships + 1
    self.followed = ships[self.selected]
    self.camera:setTarget(self.followed)
end

---@param data EventData
function BattleTestbed:onSim(data)
    local dt = math.min(data:deltaTime(), SIM_STEP_S)
    if dt <= 0 then return end
    self.simTime = self.simTime + dt
    local t = Engine:getTime()
    TravelDriveSystem:update(dt)
    SubscriberProfile:mark("battle: travel drives", t) t = Engine:getTime()
    ShipFlightSystem:update()
    SubscriberProfile:mark("battle: flight", t) t = Engine:getTime()
    self.weaponCombat:preUpdate(dt)
    SubscriberProfile:mark("battle: weapons before physics", t) t = Engine:getTime()
    self.world:update(dt)
    SubscriberProfile:mark("battle: physics", t) t = Engine:getTime()
    self.weaponCombat:update(dt)
    SubscriberProfile:mark("battle: weapons", t) t = Engine:getTime()
    -- Maneuver switches, for the status (how often ships change their minds).
    for _, side in ipairs(self.sides) do
        side.switches, side.lastManeuver = side.switches or 0, side.lastManeuver or {}
        for _, ship in ipairs(side.ships) do
            local tactics = Registry:hasEntity(ship) and ship:get(Factions.CombatTactics)
            local maneuver = tactics and tactics:getManeuver()
            local before = side.lastManeuver[ship.id]
            if maneuver and before and maneuver ~= before then side.switches = side.switches + 1 end
            -- A ship back in the fight after breaking off (patched up by its damage control).
            local returnedAt = tactics and tactics.returnedAt
            if returnedAt and returnedAt ~= (side.seenReturn or {})[ship.id] then
                side.seenReturn = side.seenReturn or {}
                side.seenReturn[ship.id] = returnedAt
                side.returned = (side.returned or 0) + 1
            end
            side.lastManeuver[ship.id] = maneuver
        end
    end
    SubscriberProfile:mark("battle: status counts", t)
end

---What the battle is now, as lines of text.
---@return string[]
function BattleTestbed:statusLines()
    local real = self.realClock:getElapsed()
    local frameMs = self.frames > 0 and (real - self.lastLogReal) * 1000 / self.frames or 0
    local lines = {
        string.format("%.0f s simulated, %.1f ms a frame | hits %d, damage %.0f", self.simTime, frameMs, self.hits, self.damage),
    }
    for _, side in ipairs(self.sides) do
        local engaging, targets, distinct = 0, {}, 0
        for _, ship in ipairs(side.ships) do
            local agent = Registry:hasEntity(ship) and ship:get(Factions.CombatAgent)
            local target = agent and agent:getTarget()
            if target then
                engaging = engaging + 1
                if not targets[target] then targets[target], distinct = true, distinct + 1 end
            end
        end
        local maneuvers, names, wingmen, wings = {}, {}, 0, 0
        local moraleSum, moraleCount = 0, 0
        local speedSum, speedCount, slipSum, slipCount, turnSum, rollSum = 0, 0, 0, 0, 0, 0
        for _, ship in ipairs(side.ships) do
            local rb = side.kinds[ship.id] == "Fighter" and Registry:hasEntity(ship) and ship:get(PhysicsComponents.RigidBody)
            local body = rb and rb:getRigidBody()
            if body then
                speedSum, speedCount = speedSum + body:getSpeed() / METRE, speedCount + 1
                -- How hard it turns its nose (a jittery flight turns all the time), and how fast it
                -- rolls about it.
                local w, f = body:getVelocityA(), body:getRot():getForward()
                local roll = w.x * f.x + w.y * f.y + w.z * f.z
                turnSum = turnSum + math.deg(math.sqrt(math.max(w:length() ^ 2 - roll * roll, 0)))
                rollSum = rollSum + math.deg(math.abs(roll))
                -- Sideslip: the angle between the nose and the way the fighter moves.
                local v = body:getVelocity()
                local speed = v:length()
                if speed > 1e-9 then
                    local forward = body:getRot():getForward()
                    local cos = math.max(-1, math.min(1, (v.x * forward.x + v.y * forward.y + v.z * forward.z) / speed))
                    slipSum, slipCount = slipSum + math.deg(math.acos(cos)), slipCount + 1
                end
            end
            local tactics = Registry:hasEntity(ship) and ship:get(Factions.CombatTactics)
            if tactics and tactics.leadId then wingmen = wingmen + 1 end
            if tactics and #tactics.wingIds > 0 then wings = wings + 1 end
            local captain = Registry:hasEntity(ship) and PeopleManager:commanderOf(ship)
            local persona = captain and captain:get(PeopleComponents.Person)
            if persona then moraleSum, moraleCount = moraleSum + persona:getMorale(), moraleCount + 1 end
            local maneuver = tactics and tactics:getManeuver()
            if maneuver then
                if not maneuvers[maneuver] then names[#names + 1] = maneuver end
                maneuvers[maneuver] = (maneuvers[maneuver] or 0) + 1
            end
        end
        table.sort(names)
        for i, name in ipairs(names) do names[i] = name .. " " .. maneuvers[name] end
        lines[#lines + 1] = string.format(
            "%s: %d ships (%d wings, %d wingmen), %d engaging %d targets, %d lost, %d returned, fighters at %.0f m/s slipping %.0f° turning %.0f°/s rolling %.0f°/s, %.1f switches a minute, morale %.2f | %s",
            side.name, #side.ships, wings, wingmen, engaging, distinct, side.lost, side.returned or 0, speedCount > 0 and speedSum / speedCount or 0,
            slipCount > 0 and slipSum / slipCount or 0, speedCount > 0 and turnSum / speedCount or 0, speedCount > 0 and rollSum / speedCount or 0,
            side.switches and self.simTime > 0 and side.switches / math.max(#side.ships, 1) / (self.simTime / 60) or 0,
            moraleCount > 0 and moraleSum / moraleCount or 0, table.concat(names, ", "))
    end
    local wrecks, hulks = 0, 0
    for _, wreck in ipairs(WreckSystem:getWrecks()) do
        wrecks = wrecks + 1
        if Presence.System:bodyOf(wreck) then hulks = hulks + 1 end
    end
    local built, pooled, fields = require("Modules.Salvage.Systems.DebrisFieldSystem"):stats()
    lines[#lines + 1] = string.format("wrecks: %d, %d of them in the scene; debris: %d fields, %d pieces built, %d pooled",
        wrecks, hulks, fields, built, pooled)
    local drones, engaging = 0, 0
    for _, drone in Registry:view(Drones.Components.Drone) do
        drones = drones + 1
        if drone:getState() == "engage" then engaging = engaging + 1 end
    end
    lines[#lines + 1] = string.format("drones: %d out, %d engaging", drones, engaging)
    return lines
end

---@param data EventData
function BattleTestbed:onPostSim(data)
    local t = Engine:getTime()
    self.weaponCombat:postUpdate(data:deltaTime())
    SubscriberProfile:mark("battle: shots in flight", t) t = Engine:getTime()
    ExplosionEffectSystem:update(data:deltaTime())
    SubscriberProfile:mark("battle: explosions", t) t = Engine:getTime()
    self:upkeep()
    SubscriberProfile:mark("battle: upkeep", t)
    if self.followed and not Registry:hasEntity(self.followed) then self:select(self.selected) end
    if FOLLOW == "Drone" and not (self.followedDrone and Registry:hasEntity(self.followedDrone)) then
        for drone in Registry:view(Drones.Components.Drone) do
            self.followedDrone = drone
            self.followed = drone
            self.camera:setTarget(drone)
            break
        end
    end
    self.frames = self.frames + 1
    self.logClock = self.logClock + data:deltaTime()
    if self.logClock >= LOG_EVERY_S then
        self.logClock = 0
        for _, line in ipairs(self:statusLines()) do Log.Info("BattleTestbed: %s", line) end
        self.frames, self.lastLogReal = 0, self.realClock:getElapsed()
    end
    if SECONDS and self.simTime >= SECONDS then
        Log.Info("BattleTestbed: done after %.0f simulated seconds", self.simTime)
        self:quit()
    end
end

---@param data EventData
function BattleTestbed:onInput(data)
    if self:handleAppInput() then return end
    local dt = data:deltaTime()
    for _, action in pairs(Actions) do action:update(dt) end
    if Actions.Next:isPressed() then self:select(self.selected + 1) end
    if Actions.Prev:isPressed() then self:select(self.selected - 1) end
    PhotoActions.Cinematic:update(dt)
    PhotoActions.NextShot:update(dt)
    if PhotoActions.Cinematic:isPressed() then
        if CinematicDirector:isActive() then CinematicDirector:stop() else CinematicDirector:start() end
    end
    if PhotoActions.NextShot:isPressed() then CinematicDirector:nextShot() end
end

---@param data EventData
function BattleTestbed:onPostRender(data)
    Application.onPostRender(self, data)
    if SHOT and not self.shotTaken and self.simTime >= SHOT_AT then
        self.shotTaken = true
        self:captureSave(SHOT)
        Log.Info("BattleTestbed: saved %s", SHOT)
    end
end

---@param data EventData
function BattleTestbed:onRender(data)
    CinematicDirector:update(data:deltaTime())
    CelestialLightingSystem:update(self.star)
    RenderCoreSystem:render(data)
    if CinematicDirector:isActive() then return end
    local t = Engine:getTime()
    local lines = { "Battle testbed (Left/Right: another ship, I: cinematic camera)" }
    for _, line in ipairs(self:statusLines()) do lines[#lines + 1] = line end
    SubscriberProfile:mark("battle: status lines", t)
    self:immediateUI(function()
        for i, line in ipairs(lines) do
            DrawEx.TextAdditive(HUD_FONT, line, HUD_FONT_SIZE, HUD_X, HUD_Y + (i - 1) * HUD_LINE, 40, 20,
                0.9, 0.9, 0.9, 0.9, 0.0, 0.5)
        end
    end)
end

return BattleTestbed

-- Arsenal testbed: a still range to look at weapons, engine plumes and drones one at a time, in the
-- Battle testbed's scene (its star, physics, weapon combat and spawner). Its ships hold still
-- (kinematic, their hulls too strong to lose), so a capture frames the same thing every run.
--
-- Launch: ./bin/ltr.exe Testbeds/Arsenal   (or: cargo run -- Testbeds/Arsenal)
-- Environment:
--   LTHEORY_ARSENAL_SHOW    what it shows (default weapons):
--     weapons  a line of shooters of a trading guild, each with one weapon (`WEAPONS`: fighters
--              with the small and medium ones, frigates with the heavy ones), firing at two shielded
--              marauder frigates 5 km off
--     plumes   a row of ships under full thrust, one of each drive (`PLUMES`)
--     shields  a grid of hulls of every style and several kinds, each turned and rolled its own way,
--              their shield bubbles kept lit by hits at the ends of each hull's mesh (nose, tail,
--              sides, top, bottom) in turn, and broken now and then: the bubble must wrap the
--              hull and the flashes land where the hits are. Over each hull its collider's box (red) and its render
--              mesh's bounds (green) are drawn, and the log compares them once
--     turrets  every turret look (`TurretLooks`) in every hull style's form, a row a form (industrial,
--              crystalline, ancient, grown, top to bottom), a column a look, floating ahead of a
--              still frigate's nose (on its hull, unarmed, for their scale); LTHEORY_ARSENAL_FOCUS
--              picks a turret, row by row (the frigate is last)
--     mounts   the mounts' pads (`MountPads`): of an industrial and a crystalline style (top and bottom
--              rows), a fighter, a bomber, a frigate and a station, the ships each three times:
--              fully armed, empty and half fitted (every other turret taken off, its mount shown
--              empty), left to right;
--              after each fully armed and each empty ship, its mount facing most nearly up close up
--     types    every weapon type (`Enums.Weapon.Type`) on a fighter, a frigate and a station of an
--              industrial and a crystalline style (a row each): each hull's mounts fitted with the
--              types in turn (launchers on its launchers' mounts first), as many of it as it takes to
--              fit them all; after each ship, each of its turrets close up. LTHEORY_ARSENAL_KINDS
--              picks the hulls (a list of Fighter, Frigate and Station; default all)
--     drones   two carriers of different styles launching their drones at fighters (the carriers'
--              faction types LTHEORY_ARSENAL_CARRIERS, default Empire,TradingGuild; the fighters
--              marauders', or a trading guild's when a carrier is the marauders')
--   LTHEORY_ARSENAL_FOCUS   what the camera looks at: a shooter's or ship's number (1 first), or
--                           "target" (the first target); default 1. LTHEORY_BATTLE_FOLLOW=Drone
--                           follows a drone instead.
--   LTHEORY_ARSENAL_CYCLE   seconds the camera stays on each ship shown before it moves on to the
--                           next, from the first (default: it stays on the focus)
--   LTHEORY_ARSENAL_TARGET_HULL  the targets' hull strength (weapons and drones) (default: too strong to lose), lower
--                           to watch them die
--   LTHEORY_ARSENAL_CAMERA  the camera's distance, in metres (default 900)
--   LTHEORY_ARSENAL_PITCH   the camera's pitch, in radians (default 0.25)
--   LTHEORY_ARSENAL_YAW     the camera's yaw, in radians (default 0.6)
--   LTHEORY_ARSENAL_YAW_STEP  with a cycle, the yaw added at each step (default 0)
--   LTHEORY_ARSENAL_SHOTS   with a cycle, a folder: a screenshot of each ship shown (01.png on), late
--                           in its step, each framed at LTHEORY_ARSENAL_FRAME (default 2.5) times its
--                           radius; it quits after the last
--   LTHEORY_ARSENAL_SLOWMO  the simulation's speed against real time (default 1; 0.05 lets a shot be
--                           watched across the frame); the cycle keeps real time
--   LTHEORY_ARSENAL_WARMUP  seconds the range runs at full speed first (the weapons find their targets),
--                           before the slow motion and the cycle start (default 0)
-- Camera: right mouse turns, the wheel zooms; Left/Right look at another ship.

local Registry              = require("Core.ECS.Registry")
local BattleTestbed         = require("States.App.Tests.Testbeds.Battle")
local SpawnerSystem         = require("Modules.Spawning.Systems.SpawnerSystem")
local FactionManager        = require("Modules.Factions.Managers.FactionManager")
local PhysicsComponents     = require("Modules.Physics.Components")
local ConstructComponents   = require("Modules.Constructs.Components")
local CoreComponents        = require("Modules.Core.Components")
local Drones                = require("Modules.Drones")
local ArmamentRecipes       = require("Shared.Definitions.ArmamentRecipeDefs")
local TurretLooks           = require("Shared.Generation.Hulls.TurretLooks")
local HullStyleDefs         = require("Shared.Definitions.HullStyleDefs")
local TurretLoadoutGenerator = require("Modules.Constructs.Managers.Generators.TurretLoadoutGenerator")

---The way a mount out along `n` (world, unit) from its hull's middle is seen from: over it, tilted
---toward the world's up (else along x) by `VIEW_TILT`, unit.
local VIEW_TILT = 0.7
local function viewOver(n)
    local d = n.y
    local tx, ty, tz = -n.x * d, 1 - n.y * d, -n.z * d
    local l = math.sqrt(tx * tx + ty * ty + tz * tz)
    if l < 0.2 then
        d = n.x
        tx, ty, tz = 1 - n.x * d, -n.y * d, -n.z * d
        l = math.sqrt(tx * tx + ty * ty + tz * tz)
    end
    local x, y, z = n.x + tx / l * VIEW_TILT, n.y + ty / l * VIEW_TILT, n.z + tz / l * VIEW_TILT
    local m = math.sqrt(x * x + y * y + z * z)
    return Vec3f(x / m, y / m, z / m)
end

---@class ArsenalTestbed: BattleTestbed
local ArsenalTestbed = Subclass("ArsenalTestbed", BattleTestbed)

local SHOW = os.getenv('LTHEORY_ARSENAL_SHOW') or "weapons"
local FOCUS = os.getenv('LTHEORY_ARSENAL_FOCUS') or "1"
local CAMERA_M = tonumber(os.getenv('LTHEORY_ARSENAL_CAMERA')) or 900
local CYCLE_S = tonumber(os.getenv('LTHEORY_ARSENAL_CYCLE'))
local YAW_STEP = tonumber(os.getenv('LTHEORY_ARSENAL_YAW_STEP')) or 0
local SHOTS = os.getenv('LTHEORY_ARSENAL_SHOTS')
local FRAME = tonumber(os.getenv('LTHEORY_ARSENAL_FRAME')) or 2.5
local SLOWMO = tonumber(os.getenv('LTHEORY_ARSENAL_SLOWMO')) or 1
local TARGET_HULL = tonumber(os.getenv('LTHEORY_ARSENAL_TARGET_HULL'))
-- LTHEORY_ARSENAL_STATION=1: the drone show's first carrier is a station (3 km across) instead of a frigate.
local STATION = os.getenv('LTHEORY_ARSENAL_STATION') ~= nil
local CARRIERS = { Enums.FactionType.Empire, Enums.FactionType.TradingGuild }
do
    local i = 0
    for name in (os.getenv('LTHEORY_ARSENAL_CARRIERS') or ""):gmatch("[^,]+") do
        i = i + 1
        CARRIERS[i] = assert(Enums.FactionType[name], "no faction type " .. name)
    end
end
local WARMUP_S = tonumber(os.getenv('LTHEORY_ARSENAL_WARMUP')) or 0

---The simulation's speed now: full while warming up, then the slow motion's.
function ArsenalTestbed:speed()
    return (self.realTime or 0) < WARMUP_S and 1 or SLOWMO
end
local PITCH = tonumber(os.getenv('LTHEORY_ARSENAL_PITCH')) or 0.25
local YAW = tonumber(os.getenv('LTHEORY_ARSENAL_YAW')) or 0.6
local Type = Enums.Weapon.Type

-- The weapons on show, each on its own shooter: a fighter's mounts take the small and medium ones,
-- a frigate's heavy mounts the large ones.
local WEAPONS = {
    { kind = "Fighter", weapon = Type.Laser },
    { kind = "Fighter", weapon = Type.LaserBolt },
    { kind = "Fighter", weapon = Type.Railgun },
    { kind = "Fighter", weapon = Type.FlakCannon },
    { kind = "Fighter", weapon = Type.Autocannon },
    { kind = "Fighter", weapon = Type.IonCannon },
    { kind = "Fighter", weapon = Type.ArcProjector },
    { kind = "Fighter", weapon = Type.SwarmLauncher },
    { kind = "Bomber" },
    { kind = "Frigate", weapon = Type.Plasma },
    { kind = "Frigate", weapon = Type.ParticleBeam },
    { kind = "Frigate", weapon = Type.Disruptor },
}
-- The drives on show: a ship kind of a faction type whose hull style burns that drive (`HullStyleDefs`).
local PLUMES = {
    { faction = Enums.FactionType.TradingGuild, kind = "Hauler" },   -- chemical
    { faction = Enums.FactionType.TradingGuild, kind = "Fighter" },  -- afterburner
    { faction = Enums.FactionType.Empire, kind = "Fighter" },        -- ion
    { faction = Enums.FactionType.Empire, kind = "Frigate" },        -- fusion
    { faction = Enums.FactionType.TribalUnion, kind = "Fighter" },   -- bio
    { faction = Enums.FactionType.Marauders, kind = "Frigate" },     -- pulse
}
-- Game units (a unit is 10 km).
local SPACING = 0.04
local PLUME_SPACING = 0.025
local RANGE = 0.5

function ArsenalTestbed:onInit()
    self:createScene()
    self.sides = {}
    self.still = {}  -- ships held still (and, for the plumes, under full thrust)
    self.thrust = {}
    self.hits, self.damage = 0, 0
    self.unsubscribeDamage = require("Shared.Helpers.DamageEvents"):subscribe(function(_, _, amount)
        self.hits = self.hits + 1
        self.damage = self.damage + amount
    end)
    self.simTime, self.logClock, self.frames = 0, 0, 0
    self.realClock = TimeStamp.Now()
    self.lastLogReal = 0
    if SHOW == "plumes" then self:showPlumes()
    elseif SHOW == "shields" then self:showShields()
    elseif SHOW == "drones" then self:showDrones()
    elseif SHOW == "turrets" then self:showTurrets()
    elseif SHOW == "mounts" then self:showMounts()
    elseif SHOW == "types" then self:showTypes()
    else self:showWeapons() end
    self:createCamera()
    self.camera.yaw, self.camera.pitch = YAW, PITCH
    self.camera:setDistance(CAMERA_M * 1e-4)
    local focus = FOCUS == "target" and self.targets[1] or self.shown[tonumber(FOCUS) or 1] or self.shown[1]
    self.followed = focus
    self.selected = tonumber(FOCUS) or 1
    self.camera:setTarget(focus)
end

---A ship of a kind for a faction's leader at `position`, held still, its hull too strong to lose.
function ArsenalTestbed:spawnStill(leader, kind, position)
    local ship = SpawnerSystem:spawnAgent({ kind = kind, owner = leader, position = position, economy = false })
    local health = ship:get(CoreComponents.Health)
    if health then
        health:setMaxHealth(1e7)
        health:setCurrentHealth(1e7)
    end
    self.still[#self.still + 1] = ship
    return ship
end

---Two factions at war: the shooters' (a trading guild by default) and the marauders.
function ArsenalTestbed:enemies(ownType)
    local own, leader = SpawnerSystem:spawnFaction({ type = ownType, seed = 11, credits = 0 })
    local raiders, boss = SpawnerSystem:spawnFaction({ type = Enums.FactionType.Marauders, seed = 12, credits = 0 })
    FactionManager:setBaseline(own, raiders, -1)
    FactionManager:setRelation(own, raiders, -1)
    return leader, boss
end

function ArsenalTestbed:showWeapons()
    local leader, boss = self:enemies(Enums.FactionType.TradingGuild)
    self.shown, self.targets = {}, {}
    for i, entry in ipairs(WEAPONS) do
        if entry.kind == "Fighter" then ArmamentRecipes.armFightersWith(entry.weapon) end
        if entry.kind == "Frigate" then ArmamentRecipes.armHeaviesWith(entry.weapon) end
        local x = (i - (#WEAPONS + 1) / 2) * SPACING * (entry.kind == "Frigate" and 1.5 or 1)
        local ship = self:spawnStill(leader, entry.kind, Position(x, 0, -RANGE))
        if ship:get(Drones.Components.DroneBay) then ship:remove(Drones.Components.DroneBay) end
        self.shown[#self.shown + 1] = ship
    end
    ArmamentRecipes.armFightersWith(nil)
    ArmamentRecipes.armHeaviesWith(nil)
    for i = 1, 2 do
        local target = self:spawnStill(boss, "Frigate", Position((i - 1.5) * 0.08, 0, 0))
        if target:get(Drones.Components.DroneBay) then target:remove(Drones.Components.DroneBay) end
        local health = TARGET_HULL and target:get(CoreComponents.Health)
        if health then
            health:setMaxHealth(TARGET_HULL)
            health:setCurrentHealth(TARGET_HULL)
            local defense = target:get(ConstructComponents.Defense)
            if defense then defense:setCurrentShield(0) end
        end
        self.targets[#self.targets + 1] = target
    end
end

-- The turret show's rows: a hull style of each form, top to bottom.
local TURRET_STYLES = { "Industrial", "Crystalline", "Ancient", "Alien" }

function ArsenalTestbed:showTurrets()
    local leader = self:enemies(Enums.FactionType.TradingGuild)
    local ship = self:spawnStill(leader, "Frigate", Position(0, 0, 0))
    if ship:get(Drones.Components.DroneBay) then ship:remove(Drones.Components.DroneBay) end
    -- The camera's choices: each turret, row by row, then the ship.
    self.shown, self.targets = {}, {}
    -- A weapon of each look.
    local weaponOf = {}
    for _, type in pairs(Enums.Weapon.Type) do
        local look = TurretLooks:lookOf({ id = type })
        if not weaponOf[look] or type < weaponOf[look] then weaponOf[look] = type end
    end
    local looks = TurretLooks:looks()
    -- In the hull's own space (its radius about 1): a grid ahead of its nose, the turrets as large as its
    -- own heavy mounts may be.
    local spacing = 0.32
    for row, style in ipairs(TURRET_STYLES) do
        local mounts = {}
        for column, look in ipairs(looks) do
            mounts[#mounts + 1] = {
                mountId = string.format("show_%s_%s", style, look),
                weaponId = weaponOf[look],
                localPosition = Position((column - (#looks + 1) / 2) * spacing, (2.5 - row) * spacing, -1.6),
                surfaceNormal = Vec3f(0, 1, 0),
                localRotation = Quat.Identity(),
                mountSizeClass = Enums.Weapon.MountSizeClass.XL,
            }
        end
        for _, turret in ipairs(TurretLoadoutGenerator:create(ship, mounts, { style = style })) do
            self.shown[#self.shown + 1] = turret.entity
        end
    end
    self.shown[#self.shown + 1] = ship
end

-- The mount show: these faction types' styles, a row each; these kinds, each fully armed, empty and half
-- fitted; and a station of each style at the row's end.
local MOUNT_TYPES = { Enums.FactionType.TradingGuild, Enums.FactionType.Marauders }
local MOUNT_KINDS = { "Fighter", "Bomber", "Frigate" }
-- A mount's close up: the camera this many times its turret's radius off.
local MOUNT_FRAME = 7

function ArsenalTestbed:showMounts()
    local Rendering = require("Modules.Rendering.Components")
    self.shown, self.targets = {}, {}
    self.frameOf = {}
    local leaders = {}
    local column = 0
    for row, type in ipairs(MOUNT_TYPES) do
        local _, leader = SpawnerSystem:spawnFaction({ type = type, seed = 40 + row, credits = 0 })
        leaders[#leaders + 1] = leader
        column = 0
        for _, kind in ipairs(MOUNT_KINDS) do
            for fitted = 1, 3 do
                column = column + 1
                local ship = self:spawnStill(leader, kind, Position((column - 5) * 0.035, (1.5 - row) * 0.05, 0))
                if ship:get(Drones.Components.DroneBay) then ship:remove(Drones.Components.DroneBay) end
                -- Its turrets taken off: all (empty), or every other one (half fitted); their mounts show
                -- empty (`TurretLoadoutGenerator:showEmpty`).
                local battery
                for _, b in ipairs(self.weaponCombat.batteries) do
                    if b.ship == ship then battery = b end
                end
                -- The close up's mount: the one facing most nearly up, which the camera sees from above.
                local rbc = ship:get(PhysicsComponents.RigidBody)
                local rotation = rbc and rbc:getRigidBody() and rbc:getRigidBody():getRot() or Quat.Identity()
                local first, up, empty = nil, -2, {}
                for index, turret in ipairs(battery and battery.turrets or {}) do
                    local n = turret.surfaceNormal and rotation:mulV(turret.surfaceNormal)
                    if n and n.y > up then first, up = turret.entity, n.y end
                    if fitted == 2 or (fitted == 3 and index % 2 == 0) then
                        local render = turret.entity:get(Rendering.Render)
                        if render then render:setVisible(false) end
                        empty[#empty + 1] = turret
                    end
                end
                if #empty > 0 then
                    TurretLoadoutGenerator:showEmpty(ship, empty, { style = HullStyleDefs.forFactionType(type).name })
                end
                self.shown[#self.shown + 1] = ship
                -- That mount close up, armed and empty.
                if first and fitted < 3 then
                    self.shown[#self.shown + 1] = first
                    self.frameOf[first] = MOUNT_FRAME
                end
            end
        end
        self.shown[#self.shown + 1] = SpawnerSystem:spawnStation({ kind = "Outpost", owner = leader,
            position = Position(0.5, (1.5 - row) * 0.4, -0.3) })
    end
    -- Nobody fights.
    local a, b = FactionManager:factionOf(leaders[1]), FactionManager:factionOf(leaders[2])
    FactionManager:setBaseline(a, b, 1)
    FactionManager:setRelation(a, b, 1)
end

-- The types show: these hulls (a ship's kind, or "Station"), as `LTHEORY_ARSENAL_KINDS` picks them.
local TYPE_KINDS = {}
for kind in (os.getenv('LTHEORY_ARSENAL_KINDS') or "Fighter,Frigate,Station"):gmatch("[^,]+") do
    TYPE_KINDS[#TYPE_KINDS + 1] = kind
end
-- The weapon types fitted on launchers' mounts first.
local LAUNCHER_TYPES = {
    [Enums.Weapon.Type.MissileRocket] = true,
    [Enums.Weapon.Type.MissileTorpedo] = true,
    [Enums.Weapon.Type.SwarmLauncher] = true,
}
-- At most this many of each hull, should its mounts be few.
local TYPE_COPIES = 12

function ArsenalTestbed:showTypes()
    local Rendering = require("Modules.Rendering.Components")
    self.shown, self.targets = {}, {}
    self.frameOf, self.viewOf = {}, {}
    local leaders = {}
    for row, type in ipairs(MOUNT_TYPES) do
        local _, leader = SpawnerSystem:spawnFaction({ type = type, seed = 40 + row, credits = 0 })
        leaders[#leaders + 1] = leader
        local style = HullStyleDefs.forFactionType(type).name
        local column, stations = 0, 0
        for _, kind in ipairs(TYPE_KINDS) do
            -- The types left to fit on this hull, in their order: guns and launchers apart.
            local guns, launchers = {}, {}
            for _, weapon in pairs(Enums.Weapon.Type) do
                local list = LAUNCHER_TYPES[weapon] and launchers or guns
                list[#list + 1] = weapon
            end
            table.sort(guns)
            table.sort(launchers)
            local copies = 0
            while (#guns > 0 or #launchers > 0) and copies < TYPE_COPIES do
                copies = copies + 1
                local ship
                if kind == "Station" then
                    stations = stations + 1
                    ship = SpawnerSystem:spawnStation({ kind = "Outpost", owner = leader,
                        position = Position(0.1 + stations * 0.4, (1.5 - row) * 0.4, -0.3) })
                else
                    column = column + 1
                    ship = self:spawnStill(leader, kind, Position((column - 8) * 0.035, (1.5 - row) * 0.05, 0))
                    if ship:get(Drones.Components.DroneBay) then ship:remove(Drones.Components.DroneBay) end
                end
                local battery
                for _, b in ipairs(self.weaponCombat.batteries) do
                    if b.ship == ship then battery = b end
                end
                -- Each of its mounts with the next type, its own turret hidden.
                local mounts = {}
                for _, turret in ipairs(battery and battery.turrets or {}) do
                    local onLauncher = turret.mountRole == Enums.Weapon.MountRole.Missile
                    local from = (onLauncher and #launchers > 0 or #guns == 0) and launchers or guns
                    local weapon = table.remove(from, 1)
                    if weapon then
                        local render = turret.entity:get(Rendering.Render)
                        if render then render:setVisible(false) end
                        mounts[#mounts + 1] = {
                            mountId = turret.mountId .. "_shown",
                            weaponId = weapon,
                            localPosition = turret.localPosition,
                            surfaceNormal = turret.surfaceNormal,
                            localRotation = turret.localRotation,
                            footprintRadius = turret.footprintRadius,
                            mountSizeClass = turret.mountSizeClass,
                            mountRole = turret.mountRole,
                        }
                    end
                end
                Log.Info("Arsenal: %s %s %d fitted with %d types (%d mounts), %d guns and %d launchers left", style,
                    kind, copies, #mounts, battery and #battery.turrets or 0, #guns, #launchers)
                self.shown[#self.shown + 1] = ship
                for _, shown in ipairs(TurretLoadoutGenerator:create(ship, mounts, { style = style })) do
                    self.shown[#self.shown + 1] = shown.entity
                    self.frameOf[shown.entity] = MOUNT_FRAME
                    self.viewOf[shown.entity] = { ship = ship, at = shown.bodyLocalPosition, station = kind == "Station" }
                end
            end
        end
    end
    -- Nobody fights.
    local a, b = FactionManager:factionOf(leaders[1]), FactionManager:factionOf(leaders[2])
    FactionManager:setBaseline(a, b, 1)
    FactionManager:setRelation(a, b, 1)
end

-- The shield show: these kinds of each of these faction types' styles.
local SHIELD_TYPES = { Enums.FactionType.TradingGuild, Enums.FactionType.Empire, Enums.FactionType.TribalUnion,
    Enums.FactionType.Marauders }
local SHIELD_KINDS = { "Fighter", "Bomber", "Frigate", "Hauler" }
-- Seconds between two hits on each hull.
local SHIELD_HIT_S = 0.35
-- Every how many hits one breaks its shield.
local SHIELD_BREAK_HITS = 9

function ArsenalTestbed:showShields()
    self.shown, self.targets = {}, {}
    local leaders = {}
    for row, type in ipairs(SHIELD_TYPES) do
        local _, leader = SpawnerSystem:spawnFaction({ type = type, seed = 30 + row, credits = 0 })
        leaders[#leaders + 1] = leader
        for column, kind in ipairs(SHIELD_KINDS) do
            local ship = self:spawnStill(leader, kind, Position((column - 2.5) * 0.06, (row - 2.5) * 0.04, 0))
            -- Each turned and rolled its own way, so a bubble set in the wrong frame shows.
            local rbc = ship:get(PhysicsComponents.RigidBody)
            local body = rbc and rbc:getRigidBody()
            if body then body:setRot(Quat.FromEuler(0.7 * column + 0.3 * row, 0.45 * row - 0.6, 0.8 * column)) end
            self.shown[#self.shown + 1] = ship
        end
    end
    -- Nobody fights.
    for _, a in ipairs(leaders) do
        for _, b in ipairs(leaders) do
            if a ~= b then
                local fa, fb = FactionManager:factionOf(a), FactionManager:factionOf(b)
                FactionManager:setBaseline(fa, fb, 1)
                FactionManager:setRelation(fa, fb, 1)
            end
        end
    end
    self.shieldClock, self.shieldHit = 0, 0
end

---The shield show's hits: each hull struck at its next end, in the world; now and then one breaks its shield.
function ArsenalTestbed:hitShields(dt)
    self.shieldClock = self.shieldClock + dt
    if self.shieldClock < SHIELD_HIT_S then return end
    self.shieldClock = 0
    self.shieldHit = self.shieldHit + 1
    local ends = { { 0, 0, -1 }, { 0, 0, 1 }, { 1, 0, 0 }, { -1, 0, 0 }, { 0, 1, 0 }, { 0, -1, 0 } }
    local e = ends[(self.shieldHit - 1) % #ends + 1]
    local ShieldSystem = require("Modules.Constructs.Systems.ShieldSystem")
    local Rendering = require("Modules.Rendering.Components")
    for _, ship in ipairs(self.shown) do
        local rbc = Registry:hasEntity(ship) and ship:get(PhysicsComponents.RigidBody)
        local body = rbc and rbc:getRigidBody()
        local render = body and ship:get(Rendering.Render)
        local meshes = render and render:getMeshes()
        local mesh = meshes and meshes[1] and meshes[1].mesh
        if body then
            -- The mesh's bounds, or the collider's box where the mesh has none (all zero).
            local box, s = Box3f(), body:getScale()
            if mesh then mesh:getBound(box) end
            if box.upperz <= box.lowerz then
                body:getBoundingBoxLocal(box)
                s = 1
            end
            local cx, cy, cz = (box.lowerx + box.upperx) / 2, (box.lowery + box.uppery) / 2, (box.lowerz + box.upperz) / 2
            local p = Vec3f((cx + e[1] * (box.upperx - box.lowerx) / 2) * s, (cy + e[2] * (box.uppery - box.lowery) / 2) * s,
                (cz + e[3] * (box.upperz - box.lowerz) / 2) * s)
            local w = body:getRot():mulV(p)
            local pos = body:getPos()
            ShieldSystem:hit(ship.id, Position(pos.x + w.x, pos.y + w.y, pos.z + w.z))
            local hits = ShieldSystem.hits[ship.id]
            if hits and self.shieldHit % SHIELD_BREAK_HITS == 0 then hits.broken = hits[#hits] end
        end
    end
end

function ArsenalTestbed:showPlumes()
    self.shown, self.targets = {}, {}
    local leaders = {}
    for i, entry in ipairs(PLUMES) do
        local leader = leaders[entry.faction]
        if not leader then
            local _
            _, leader = SpawnerSystem:spawnFaction({ type = entry.faction, seed = 20 + i, credits = 0 })
            leaders[entry.faction] = leader
        end
        local ship = self:spawnStill(leader, entry.kind, Position((i - (#PLUMES + 1) / 2) * PLUME_SPACING, 0, 0))
        self.thrust[#self.thrust + 1] = ship
        self.shown[#self.shown + 1] = ship
    end
    -- Nobody fights: every faction at peace with every other.
    for a in pairs(leaders) do
        for b in pairs(leaders) do
            if a ~= b then
                local fa, fb = FactionManager:factionOf(leaders[a]), FactionManager:factionOf(leaders[b])
                FactionManager:setBaseline(fa, fb, 1)
                FactionManager:setRelation(fa, fb, 1)
            end
        end
    end
end

function ArsenalTestbed:showDrones()
    -- The targets: marauders, unless a carrier is; then a trading guild's.
    local targetType = Enums.FactionType.Marauders
    for _, type in ipairs(CARRIERS) do
        if type == Enums.FactionType.Marauders then targetType = Enums.FactionType.TradingGuild end
    end
    local _, boss = SpawnerSystem:spawnFaction({ type = targetType, seed = 12, credits = 0 })
    local enemy = FactionManager:factionOf(boss)
    self.shown, self.targets = {}, {}
    for i, type in ipairs(CARRIERS) do
        local _, leader = SpawnerSystem:spawnFaction({ type = type, seed = 12 + i, credits = 0 })
        local own = FactionManager:factionOf(leader)
        FactionManager:setBaseline(own, enemy, -1)
        FactionManager:setRelation(own, enemy, -1)
        if STATION and i == 1 then
            self.shown[i] = SpawnerSystem:spawnStation({ kind = "Outpost", owner = leader, position = Position(-0.9, 0, -0.3) })
        else
            self.shown[i] = self:spawnStill(leader, "Frigate", Position((i - 1.5) * 0.2, 0, -0.3))
        end
    end
    for i = 1, 4 do
        self.targets[i] = self:spawnStill(boss, "Fighter", Position((i - 2.5) * 0.05, 0.02 * (i % 2), 0))
        local health = TARGET_HULL and self.targets[i]:get(CoreComponents.Health)
        if health then
            health:setMaxHealth(TARGET_HULL)
            health:setCurrentHealth(TARGET_HULL)
        end
    end
end

---Holds the ships still (the plumes' ships at full thrust), then runs the battle's step.
function ArsenalTestbed:onSim(data)
    for _, ship in ipairs(self.still) do
        local rbc = Registry:hasEntity(ship) and ship:get(PhysicsComponents.RigidBody)
        local body = rbc and rbc:getRigidBody()
        if body and not self.stillSet then body:setKinematic(true) end
    end
    self.stillSet = true
    if SHOW == "shields" then self:hitShields(data:deltaTime()) end
    for _, ship in ipairs(self.thrust) do
        local input = Registry:hasEntity(ship) and ship:get(ConstructComponents.ControlInput)
        if input then input:setThrustForward(1) end
    end
    -- The drones on show live as long as the ships (they would be shot down in seconds).
    for drone in Registry:view(Drones.Components.Drone) do
        local health = drone:get(CoreComponents.Health)
        if health and health:getMaxHealth() < 1e6 then
            health:setMaxHealth(1e6)
            health:setCurrentHealth(1e6)
        end
    end
    -- The battle's step reads only the frame's time: slowed down, the whole simulation slows.
    local dt = data:deltaTime()
    self.realTime = (self.realTime or 0) + dt
    local speed = self:speed()
    BattleTestbed.onSim(self, speed == 1 and data or { deltaTime = function() return dt * speed end })
    if CYCLE_S and #self.shown > 0 and self.realTime >= WARMUP_S then
        local step = math.floor((self.realTime - WARMUP_S) / CYCLE_S)
        local index = step % #self.shown + 1
        if index ~= self.cycled then
            self.camera.yaw = YAW + step * YAW_STEP
            self.cycled, self.selected = index, index
            self.followed = self.shown[index]
            -- A turret seen from over its mount, should it be shown so: on a ship, along its own up (its
            -- deck's normal); on a station (its turrets turned on their rims), out along the line from
            -- its middle through it.
            local over = self.viewOf and self.viewOf[self.followed]
            local hull = over and Registry:hasEntity(over.ship) and over.ship:get(PhysicsComponents.RigidBody)
            local body = hull and hull:getRigidBody()
            local turret = over and self.followed:get(PhysicsComponents.RigidBody)
            local view
            if body and over.station then
                local at, middle = hull:toWorldScaled(over.at), body:getPos()
                local x, y, z = at.x - middle.x, at.y - middle.y, at.z - middle.z
                local l = math.sqrt(x * x + y * y + z * z)
                if l > 0 then view = viewOver(Vec3f(x / l, y / l, z / l)) end
            elseif turret and turret:getRigidBody() then
                view = viewOver(turret:getRigidBody():getRot():mulV(Vec3f(0, 1, 0)))
            end
            if view then
                self.camera:setAngles(math.atan2(view.x, view.z), math.asin(view.y))
            else
                self.camera.pitch = PITCH
            end
            if Registry:hasEntity(self.followed) then
                self.camera:setTarget(self.followed)
                -- Shot by shot, each framed by its size.
                local rbc = SHOTS and self.followed:get(PhysicsComponents.RigidBody)
                local body = rbc and rbc:getRigidBody()
                if body then
                    self.camera:setDistance(body:getBoundingRadius() * (self.frameOf and self.frameOf[self.followed] or FRAME))
                end
            end
        end
        -- A shot late in the step, once the camera has come round.
        if SHOTS and (self.realTime - WARMUP_S) % CYCLE_S >= CYCLE_S * 0.75 and self.shotOf ~= step then
            self.shotOf, self.shotDue = step, string.format("%s/%02d.png", SHOTS, step + 1)
        end
    end
end

function ArsenalTestbed:onPostRender(data)
    BattleTestbed.onPostRender(self, data)
    if not self.shotDue then return end
    self:captureSave(self.shotDue)
    Log.Info("ArsenalTestbed: saved %s", self.shotDue)
    self.shotDue = nil
    self.shotsTaken = (self.shotsTaken or 0) + 1
    if self.shotsTaken >= #self.shown then self:quit() end
end

---The shots in flight and the explosions step after the simulation: slowed down with it.
function ArsenalTestbed:onPostSim(data)
    local speed = self:speed()
    if speed == 1 then return BattleTestbed.onPostSim(self, data) end
    local dt = data:deltaTime()
    BattleTestbed.onPostSim(self, { deltaTime = function() return dt * speed end })
end

function ArsenalTestbed:upkeep() end

---The corners of a box in a body's frame, in the world relative to the eye: `scale` multiplies the
---box (a mesh's bounds are drawn scaled by the body's scale; a collider's are scaled already).
local function boxCorners(body, box, scale, eye)
    local rot, pos = body:getRot(), body:getPos()
    local corners = {}
    for i = 0, 7 do
        local x = (i % 2 == 0) and box.lowerx or box.upperx
        local y = (math.floor(i / 2) % 2 == 0) and box.lowery or box.uppery
        local z = (math.floor(i / 4) == 0) and box.lowerz or box.upperz
        local w = rot:mulV(Vec3f(x * scale, y * scale, z * scale))
        corners[i + 1] = Vec3f(pos.x + w.x - eye.x, pos.y + w.y - eye.y, pos.z + w.z - eye.z)
    end
    return corners
end

-- A box's twelve edges, by corner (bit 0 x, bit 1 y, bit 2 z).
local EDGES = { { 1, 2 }, { 3, 4 }, { 5, 6 }, { 7, 8 }, { 1, 3 }, { 2, 4 }, { 5, 7 }, { 6, 8 }, { 1, 5 }, { 2, 6 }, { 3, 7 }, { 4, 8 } }

---The shield show's overlay: over each hull, its collider's box (red) and its mesh's bounds (green).
function ArsenalTestbed:drawHullBoxes()
    local CameraManager = require("Modules.Cameras.Managers.CameraManager")
    local DrawEx = require("UI.DrawEx")
    local Rendering = require("Modules.Rendering.Components")
    local eye = CameraManager:getEye()
    local w, h = self.resX, self.resY
    local aspect = w / h
    local function draw(corners, color)
        for _, e in ipairs(EDGES) do
            local ax, ay, aa = CameraManager:projectDirection(corners[e[1]], aspect)
            local bx, by, ba = CameraManager:projectDirection(corners[e[2]], aspect)
            if aa > 0 and ba > 0 then
                DrawEx.SimpleLine((ax * 0.5 + 0.5) * w, (0.5 - ay * 0.5) * h, (bx * 0.5 + 0.5) * w, (0.5 - by * 0.5) * h,
                    color, 1.5)
            end
        end
    end
    local log = not self.boxesLogged and (self.realTime or 0) > 1
    for i, ship in ipairs(self.shown) do
        local rbc = Registry:hasEntity(ship) and ship:get(PhysicsComponents.RigidBody)
        local body = rbc and rbc:getRigidBody()
        local render = body and ship:get(Rendering.Render)
        local meshes = render and render:getMeshes()
        local mesh = meshes and meshes[1] and meshes[1].mesh
        if mesh then
            local collider, bounds = Box3f(), Box3f()
            body:getBoundingBoxLocal(collider)
            mesh:getBound(bounds)
            local s = body:getScale()
            draw(boxCorners(body, collider, 1, eye), Color(1.0, 0.25, 0.2, 0.9))
            draw(boxCorners(body, bounds, s, eye), Color(0.3, 1.0, 0.4, 0.9))
            if log then
                Log.Info("ArsenalTestbed: hull %d collider box (%.1f..%.1f, %.1f..%.1f, %.1f..%.1f) m, mesh bounds x scale "
                    .. "(%.1f..%.1f, %.1f..%.1f, %.1f..%.1f) m", i,
                    collider.lowerx * 1e4, collider.upperx * 1e4, collider.lowery * 1e4, collider.uppery * 1e4,
                    collider.lowerz * 1e4, collider.upperz * 1e4,
                    bounds.lowerx * s * 1e4, bounds.upperx * s * 1e4, bounds.lowery * s * 1e4, bounds.uppery * s * 1e4,
                    bounds.lowerz * s * 1e4, bounds.upperz * s * 1e4)
            end
        end
    end
    if log then self.boxesLogged = true end
end

function ArsenalTestbed:onRender(data)
    BattleTestbed.onRender(self, data)
    if SHOW == "shields" then self:immediateUI(function() self:drawHullBoxes() end) end
end

---@return Entity[]
function ArsenalTestbed:ships()
    local list = {}
    for _, ship in ipairs(self.shown) do
        if Registry:hasEntity(ship) then list[#list + 1] = ship end
    end
    for _, ship in ipairs(self.targets) do
        if Registry:hasEntity(ship) then list[#list + 1] = ship end
    end
    return list
end

function ArsenalTestbed:statusLines()
    local drones, returning, nearest, farthest = 0, 0, math.huge, 0
    for drone, component in Registry:view(Drones.Components.Drone) do
        drones = drones + 1
        local carrier = require("Core.ECS.Entity")(component.carrierId)
        local rbc = component.state == "return" and Registry:hasEntity(carrier) and carrier:get(PhysicsComponents.RigidBody)
        if rbc then
            local a, b = drone:get(PhysicsComponents.RigidBody):getRigidBody():getPos(), rbc:getRigidBody():getPos()
            local gap = (math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2 + (a.z - b.z) ^ 2) - rbc:getRadius()) * 1e4
            returning, nearest, farthest = returning + 1, math.min(nearest, gap), math.max(farthest, gap)
        end
    end
    local back = returning > 0 and string.format(" (%d returning, %.0f..%.0f m past the carrier's radius)", returning, nearest, farthest) or ""
    return {
        string.format("showing %s | %.0f s simulated | hits %d, damage %.0f | drones out %d%s", SHOW,
            self.simTime, self.hits, self.damage, drones, back),
    }
end

return ArsenalTestbed

-- A station in a fight, in a running game (the Galaxy scenario): its defences, its shield and its
-- death.
-- - Hardpoints: every style's station of every kind, over two seeds, has hardpoints its turrets
--   are found on (`HullMountDiscovery`, as `ArmamentRecipes.Station` asks).
-- - Armed: a faction's station carries turrets on its hull's hardpoints (`ArmamentRecipes.Station`),
--   larger than a ship's, and a shield sized to it (`SpawnerSystem:shieldStation`). A hit on its
--   shield shows where it struck (`ShieldSystem:hit`).
-- - Its fire outward: the player's ship turns hostile, out beyond its shield, holding its fire. The
--   station's shots leave through its own shield (fired from inside it) and strike the ship; its
--   shield takes none of them.
-- - The fight: the player's ship fires on it from close by. The station's turrets fire back, and the
--   player's shots break on its shield (`ShieldSystem`) and take it down.
-- - Its death (`DestructionSystem`, a station at its own scale): its last seconds last longer and
--   hold more explosions than a ship's, on points of its hull; its turrets fall silent; it sheds
--   wreckage (`DebrisSystem:spray`); after the final blast its hulk is burnt and burning, its fires
--   on its plates; its turrets and moving parts (habitat rings) are burnt with it, and the parts,
--   driven no more, slow down (`StationMotionSystem`).
--
--   LTHEORY_STATION_SHOTS   a folder: screenshots of the armed station, the fight and its death

local Scenarios = require('Config.Scenarios')
local Registry = require('Core.ECS.Registry')
local PhysicsComponents = require('Modules.Physics.Components')
local CoreComponents = require('Modules.Core.Components')
local ConstructComponents = require('Modules.Constructs.Components')
local Salvage = require('Modules.Salvage.Components')
local Rendering = require('Modules.Rendering.Components')
local SpawnerSystem = require('Modules.Spawning.Systems.SpawnerSystem')
local ShieldSystem = require('Modules.Constructs.Systems.ShieldSystem')
local FireSystem = require('Modules.Salvage.Systems.FireSystem')
local FactionManager = require('Modules.Factions.Managers.FactionManager')
local DebrisSystem = require('Modules.Constructs.Systems.DebrisSystem')
local PlayerArmament = require('Modules.Player.Managers.PlayerArmament')
local SimClock = require('Shared.Helpers.SimClock')
local StationMotionSystem = require('Modules.Constructs.Systems.StationMotionSystem')
local RaycastHelper = require('Shared.Helpers.RaycastHelper')
local ScaleConfig = require('Config.Gen.UniverseScaleConfig')
local Game = require('States.App.LTheoryRedux')
local HullGenerators = require('Modules.Constructs.Managers.Generators.HullGenerators')
local HullMountDiscovery = require('Modules.Constructs.Managers.Generators.HullMountDiscovery')
local HullStyles = require('Shared.Definitions.HullStyleDefs')
local StationEconomies = require('Shared.Definitions.StationEconomyDefs')
local ArmamentRecipes = require('Shared.Definitions.ArmamentRecipeDefs')
local TurretLoadoutGenerator = require('Modules.Constructs.Managers.Generators.TurretLoadoutGenerator')
local WeaponSystem = require('Modules.Constructs.Systems.WeaponSystem')
local HullRays = require('Shared.Helpers.HullRays')
local ShipFit = require('Modules.Fitting.ShipFit')

---@class StationCombatTest: LimitTheoryRedux
local StationCombatTest = Subclass("StationCombatTest", Game)

local SHOTS = os.getenv('LTHEORY_STATION_SHOTS')
local SETTLE_FRAMES = 120
-- The seeds each style's station of each kind is tried with.
local HARDPOINT_SEEDS = 2
-- How far off its deck a hardpoint's view is judged (`HullRays.openness`), in its hull's radius, as its
-- hull's builder judges it (`HullBuilder`); how much of it each must see, and most; and how far
-- straight off it nothing of its hull may stand (a few of its turret's size).
local OPEN_REACH, SEES_LEAST, SEES_MOSTLY, CLEAR_OVER = 0.4, 1 / 3, 0.75, 0.1
-- How far off its deck its view is judged from, at the least (a station's turret stands many times
-- its footprint), in its hull's radius, as its builder judges it.
local OPEN_LIFT = 0.04
local LOOK_S = 3
local FIGHT_S = 14
-- How long the station fires on the player's ship before it fires back.
local OUTWARD_S = 6
-- How far off its shield bubble the player's ship fights it, metres: within its guns' reach.
local FIGHT_M = 400

-- Its own files (settings, saves, learned pipelines), apart from the player's.
Config.paths.files = Directory.GetPrefPath(Config.org, 'StationCombatTest')

local scenario = {}
for key, value in pairs(Scenarios.find("Galaxy")) do scenario[key] = value end
scenario.historyYears = 100
scenario.economyDensity = 0.3
StationCombatTest.autostartScenario = scenario
StationCombatTest.autostartSeed = 7

function StationCombatTest:onInit()
    Game.onInit(self)
    if SHOTS then self.captureMode = true end
end

function StationCombatTest:check(ok, what, ...)
    if ok then
        self.passed = (self.passed or 0) + 1
        Log.Info("StationCombatTest: ok: " .. what, ...)
    else
        self.failed = (self.failed or 0) + 1
        Log.Warn("StationCombatTest: FAILED: " .. what, ...)
    end
    return ok
end

function StationCombatTest:finish()
    Log.Info("StationCombatTest: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

function StationCombatTest:captureTick()
    if not self.shot then return end
    local path = self.shot
    self.shot = nil
    self:captureSave(path)
    Log.Info("StationCombatTest: saved %s", path)
end

function StationCombatTest:snap(name)
    if SHOTS then self.shot = SHOTS .. "/station-" .. name .. ".png" end
end

---True the first time it is asked about `key`.
function StationCombatTest:firstTime(key)
    self.seen = self.seen or {}
    if self.seen[key] then return false end
    self.seen[key] = true
    return true
end

local function body(entity)
    return entity:get(PhysicsComponents.RigidBody):getRigidBody()
end

local function metres(units) return units / ScaleConfig:toGameUnits(1, "starSystem") end

---The armed station nearest the player (the smallest of the nearest few: the fight is close in).
function StationCombatTest:armedStation()
    local p = body(self.playerShip):getPos()
    local best, bestD
    for _, entry in ipairs(SpawnerSystem.stations) do
        if entry.battery and Registry:hasEntity(entry.entity) then
            local rb = body(entry.entity)
            local d = p:distance(rb:getPos()) + rb:getBoundingRadius() * 20
            if not bestD or d < bestD then best, bestD = entry, d end
        end
    end
    return best
end

---Puts the player's ship `distance` off the station's middle along `dir` (the station's axes), its nose
---on the station, still.
function StationCombatTest:placePlayer(dir, distance)
    local station = body(self.station.entity)
    local rot, c = station:getRot(), station:getPos()
    local d = rot:mulV(dir)
    local l = math.sqrt(d.x * d.x + d.y * d.y + d.z * d.z)
    d = Vec3f(d.x / l, d.y / l, d.z / l)
    local rb = body(self.playerShip)
    rb:setPos(Position(c.x + d.x * distance, c.y + d.y * distance, c.z + d.z * distance))
    self.heldRot = Quat.FromLookUp(Vec3f(-d.x, -d.y, -d.z), rot:getUp())
    rb:setRot(self.heldRot)
    rb:setVelocity(Vec3f(0, 0, 0), Vec3f(0, 0, 0))
    self.heldPos = rb:getPos()
end

---The team the weapons know the player's ship by: the weapons hold on to the component of a ship they know, so it
---is told its team, not given a new one.
---@param team string
function StationCombatTest:targetPlayer(team)
    self.playerShip:get(ConstructComponents.Targetable):setTeam(team)
end

---The way out from the station (its own axes) one of its turrets looks: out from its middle past
---the turret and up off its deck, where the turret has a clear line.
---@return Vec3f
function StationCombatTest:turretSide()
    local battery = self.station.battery
    local station = body(self.station.entity)
    local turret = battery.turrets[1]
    local c, m = station:getPos(), turret.body:getPos()
    local up = (station:getRot() * turret.localRotation):getUp()
    local out = Vec3f(m.x - c.x, m.y - c.y, m.z - c.z):normalize()
    return station:getRot():inverse():mulV(Vec3f(out.x + up.x * 2, out.y + up.y * 2, out.z + up.z * 2):normalize())
end

---Places the player's ship `metresOut` beyond the station's shield bubble along `dir` (station
---frame), facing it: close in, where its guns reach the bubble (the hull is much narrower than its
---box in places, the bubble round the box).
function StationCombatTest:placePlayerOffShield(dir, metresOut)
    local station = body(self.station.entity)
    local world = station:getRot():mulV(dir)
    local reach, centre = ShieldSystem:bubbleReach(self.station.entity, world)
    local c = station:getPos()
    -- From the station's middle: the bubble's centre is off it by its box's lopsidedness.
    local offset = Vec3f(centre.x - c.x, centre.y - c.y, centre.z - c.z)
    local l = math.sqrt(world.x * world.x + world.y * world.y + world.z * world.z)
    local along = (offset.x * world.x + offset.y * world.y + offset.z * world.z) / l
    self:placePlayer(dir, along + reach + ScaleConfig:toGameUnits(metresOut, "starSystem"))
end

---A hit on its shield shows where it struck: a point on the bubble's shell, from several ways round,
---is kept as the point of the unit sphere the shell is stretched from (length 1), on the side it struck,
---which the shield's shader stretches back onto the shell (`ShieldSystem:hit`).
function StationCombatTest:checkShieldHitPlace()
    local entity = self.station.entity
    local station = body(entity)
    local worst, wrongSide = 0, 0
    for _, d in ipairs({ Vec3f(1, 0, 0), Vec3f(0, 1, 0), Vec3f(0, 0, -1), Vec3f(0.8, 0.5, 0.33),
        Vec3f(-0.3, -0.6, 0.74) }) do
        local world = station:getRot():mulV(d)
        local reach, centre = ShieldSystem:bubbleReach(entity, world)
        if reach then
            local l = math.sqrt(world.x * world.x + world.y * world.y + world.z * world.z)
            local at = Position(centre.x + world.x / l * reach, centre.y + world.y / l * reach,
                centre.z + world.z / l * reach)
            ShieldSystem.hits[entity.id] = nil
            ShieldSystem:hit(entity.id, at)
            local q = ShieldSystem.hits[entity.id][1].dir
            worst = math.max(worst, math.abs(math.sqrt(q.x * q.x + q.y * q.y + q.z * q.z) - 1))
            -- The body's local axes are the mesh's (right, up, back: its forward is -z)
            if q.x * d.x + q.y * d.y + q.z * d.z <= 0 then wrongSide = wrongSide + 1 end
        end
    end
    ShieldSystem.hits[entity.id] = nil
    self:check(worst < 1e-3 and wrongSide == 0, "a hit on its shield shows where it struck (off the shell by %.4f, "
        .. "%d on the wrong side)", worst, wrongSide)
end

---A moving part's turn about its axis relative to its station (radians).
---@param part Entity
---@return number
function StationCombatTest:turnOf(part)
    local q = body(self.station.entity):getRot():inverse():mul(body(part):getRot())
    local a = part:get(ConstructComponents.StationPart).axis
    return 2 * math.atan2(q.x * a.x + q.y * a.y + q.z * a.z, q.w)
end

---Its guns hold fire across its own hull (`lineOfFireBlock`): a turret aimed through the station's middle.
---@param battery WeaponBattery
function StationCombatTest:checkLineOfFire(battery)
    local c = body(self.station.entity):getPos()
    local m = battery.turrets[1].body:getPos()
    -- Each turret stands square on its deck: its up its mount's normal.
    local leaning = 0
    for _, turret in ipairs(battery.turrets) do
        local u, n = turret.localRotation:getUp(), turret.surfaceNormal
        if n and u.x * n.x + u.y * n.y + u.z * n.z < 0.999 then leaning = leaning + 1 end
    end
    self:check(leaning == 0, "its turrets stand square on their decks (%d of %d leaning)", leaning,
        #battery.turrets)
    -- And straight up off each deck (its mount's normal) clear as far as mount discovery keeps it
    -- (the station recipe's `walledIn`: nothing of the hull within 0.1 of its radius, from 0.04 off
    -- the deck); beyond that the hull may stand over it, and the guns hold fire across it.
    local scale = battery.shipBody:getScale()
    local blocked = {}
    for i, turret in ipairs(battery.turrets) do
        local at = turret.body:getPos()
        local up = (battery.shipBody:getRot() * turret.localRotation):getUp()
        local lift, over = 0.04 * scale, (0.04 + 0.1) * scale
        local from = Position(at.x + up.x * lift, at.y + up.y * lift, at.z + up.z * lift)
        local to = Position(at.x + up.x * over, at.y + up.y * over, at.z + up.z * over)
        if WeaponSystem:lineOfFireBlock(battery, from, to) then blocked[#blocked + 1] = tostring(turret.mountId or i) end
    end
    self:check(#blocked == 0, "its turrets fire freely off their decks (%s)",
        #blocked == 0 and "all clear" or table.concat(blocked, ", "))
    local across = WeaponSystem:lineOfFireBlock(battery, m, Position(2 * c.x - m.x, 2 * c.y - m.y, 2 * c.z - m.z),
        nil, battery.turrets[1].body)
    self:check(across == "hull", "its turrets hold fire across its own hull (%s)", tostring(across))
end

---Its guns hold fire across its own side's ships: the player's, clear of the station, taken for one (its team
---the station's for the test). Lines from 2 km beyond it, away from the station, ending just past it, spread over
---its width and its height: its hull may be open in its middle.
---@param battery WeaponBattery
function StationCombatTest:checkFriendlyFire(battery)
    local c = body(self.station.entity):getPos()
    local ship = body(self.playerShip)
    local id = tonumber(ship:getUserId())
    local teams = battery.shipTeams
    if not self:check(teams ~= nil and id ~= nil and id > 0, "its battery knows the ships' sides") then return end
    local was = teams[id]
    teams[id] = battery.team or false
    local a, r = ship:getPos(), ship:getBoundingRadius()
    local out = Vec3f(a.x - c.x, a.y - c.y, a.z - c.z):normalize()
    local far, past = ScaleConfig:toGameUnits(2000, "starSystem"), r * 3
    local side = out:cross(math.abs(out.y) < 0.9 and Vec3f(0, 1, 0) or Vec3f(1, 0, 0)):normalize()
    local up = side:cross(out)
    local held, struck, others = 0, 0, {}
    for i = -4, 4 do
        for j = -4, 4 do
            local p, q = i * 0.15 * r, j * 0.15 * r
            local x, y, z = a.x + side.x * p + up.x * q, a.y + side.y * p + up.y * q, a.z + side.z * p + up.z * q
            local from = Position(x + out.x * far, y + out.y * far, z + out.z * far)
            local to = Position(x - out.x * past, y - out.y * past, z - out.z * past)
            local hit = RaycastHelper:castSegment(battery.world, from, to, { ignoreBody = battery.shipBody })
            if hit and tonumber(hit.body:getUserId()) == id then
                struck = struck + 1
                if WeaponSystem:lineOfFireBlock(battery, from, to) == "friendly" then held = held + 1 end
            elseif hit then
                others[#others + 1] = tostring(hit.body:getUserId())
            end
        end
    end
    teams[id] = was
    self:check(struck > 0 and held == struck, "its turrets hold fire across a ship of its side (%d: on %d of the %d "
        .. "lines that strike it; %d of 81 strike something else, %s)", id, held, struck, #others, others[1] or "none")
end

local PHASES = {}
local function phase(def) PHASES[#PHASES + 1] = def end

phase {
    name = "hardpoints",
    start = function(self)
        local kinds = {}
        for kind in pairs(StationEconomies) do kinds[#kinds + 1] = kind end
        table.sort(kinds)
        local styles = {}
        for name, style in pairs(HullStyles.styles) do
            if style.stations then styles[#styles + 1] = name end
        end
        table.sort(styles)
        local tried, failed, fewest, hidden = 0, 0, math.huge, 0
        local views = {}
        for _, styleName in ipairs(styles) do
            for _, kind in ipairs(kinds) do
                local generation = HullStyles.stationGenerationOf(HullStyles.styles[styleName], kind)
                for n = 1, HARDPOINT_SEEDS do
                    local seed = n * 7919 + #kind
                    -- Its bare hull (its sockets are all that is asked of it; no lighting baked).
                    -- Last hull's garbage first: the game collects between frames, this phase makes
                    -- all of them in one.
                    collectgarbage("collect")
                    local hull = HullGenerators:generate(generation.id, seed, generation.params)
                    local mesh = hull.mesh
                    local options = ArmamentRecipes.Station(seed, { scale = 1, generation = generation }).mountDiscovery.options
                    options.structuralSockets = hull and hull.sockets
                    local ok, mounts = pcall(HullMountDiscovery.discover, HullMountDiscovery, mesh, seed, nil, options)
                    tried = tried + 1
                    if ok then
                        fewest = math.min(fewest, #mounts)
                        -- Its view off its deck, past its turret's own footprint (the plating round
                        -- it, its fittings): nothing of its hull standing over it, and a share of its
                        -- view clear. (Discovery drops a pair that hasn't: `walledIn`.)
                        local rays = HullRays.of(mesh)
                        for _, mount in ipairs(mounts) do
                            local p, n = mount.localPosition, mount.surfaceNormal
                            local f = math.max(mount.footprintRadius or 0, OPEN_LIFT)
                            local open = HullRays.openness(mesh, p, n, f, OPEN_REACH)
                            local straight = rays:castLocalRay(Vec3f(p.x + n.x * f, p.y + n.y * f, p.z + n.z * f),
                                Vec3f(n.x * CLEAR_OVER, n.y * CLEAR_OVER, n.z * CLEAR_OVER), 1)
                            views[#views + 1] = open
                            if open < SEES_LEAST or straight >= 0 then
                                hidden = hidden + 1
                                if hidden <= 6 then
                                    Log.Warn("StationCombatTest: %s %s seed %d: %s sees %.0f%% of its view%s",
                                        styleName, kind, seed, tostring(mount.socketId), open * 100,
                                        straight >= 0 and string.format(", its hull %.0f%% of its radius off it", straight * CLEAR_OVER * 100) or "")
                                end
                            end
                        end
                    else
                        failed = failed + 1
                        if failed <= 6 then
                            Log.Warn("StationCombatTest: %s %s seed %d: %s", styleName, kind, seed,
                                tostring(mounts):match("[^\n]*"))
                        end
                    end
                end
            end
        end
        self:check(failed == 0, "every style's station of every kind has its hardpoints (%d of %d failed)", failed, tried)
        self:check(fewest >= 6, "each has at least six (%d at the fewest)", fewest == math.huge and 0 or fewest)
        table.sort(views)
        local median = #views > 0 and views[math.floor(#views / 2) + 1] or 0
        self:check(hidden == 0,
            "each looks out off its deck, nothing of its hull over it and %.0f%% of its view clear (%d of %d hidden)",
            SEES_LEAST * 100, hidden, #views)
        self:check(median >= SEES_MOSTLY, "and most see out round them (%.0f%% clear at the median)", median * 100)
    end,
    done = function() return true end,
}

phase {
    name = "armed",
    start = function(self)
        self.station = self:armedStation()
        if not self:check(self.station ~= nil, "a faction's station is armed (%d stations)", #SpawnerSystem.stations) then
            return self:finish()
        end
        local entity, battery = self.station.entity, self.station.battery
        local rb = body(entity)
        self.radius = rb:getBoundingRadius()
        Log.Info("StationCombatTest: %s, %s, %.0f m radius", self.station.name, self.station.kind, metres(self.radius))
        self:check(#battery.turrets >= 4, "its hull carries turrets (%d)", #battery.turrets)
        local larger = 0
        for _, mount in ipairs(battery.turrets) do
            if mount.body:getScale() > TurretLoadoutGenerator:classScale(mount.mountSizeClass) * 1.5 then
                larger = larger + 1
            end
        end
        self:check(larger == #battery.turrets, "its turrets are larger than a ship's of their class (%d of %d)",
            larger, #battery.turrets)
        local defense = entity:get(ConstructComponents.Defense)
        self.shieldMax = defense and defense:getMaxShield() or 0
        self:check(self.shieldMax > 0 and defense:getShieldRegen() > 0, "it has a shield (%.0f, %.0f a second)",
            self.shieldMax, defense and defense:getShieldRegen() or 0)
        self:check(battery.engagementRange > self.radius, "it engages beyond its hull (%.0f m, radius %.0f m)",
            metres(battery.engagementRange), metres(self.radius))
        self:checkShieldHitPlace()
        self:checkLineOfFire(battery)
        self:placePlayer(Vec3f(1, 0.35, 0.25), self.radius * 2.6)
    end,
    done = function(self, age)
        -- Its shot first, the phase on a frame after it (a frame can take seconds here: the hull's
        -- detail up close is made as it comes into view).
        if age > LOOK_S - 0.5 and self:firstTime("armed") then
            self:checkFriendlyFire(self.station.battery)
            self:snap("armed")
            return false
        end
        return age >= LOOK_S
    end,
}

phase {
    name = "turret",
    start = function(self)
        -- Up close to one of its turrets, the station behind it: the player's ship (hidden for the shot)
        -- looking straight at it from outside, at the turret facing the star (the system's middle) most.
        local c = body(self.station.entity):getPos()
        local cl = math.sqrt(c.x * c.x + c.y * c.y + c.z * c.z)
        local mount, best = nil, -math.huge
        for _, m in ipairs(self.station.battery.turrets) do
            local p = m.body:getPos()
            local lit = -((p.x - c.x) * c.x + (p.y - c.y) * c.y + (p.z - c.z) * c.z) / cl
            if lit > best then mount, best = m, lit end
        end
        local turretMesh = mount.entity:get(Rendering.Render):getMeshes()[1].mesh
        self:check(turretMesh:getIndexCount() > 0, "its turrets have a mesh to draw (%d indices)",
            turretMesh:getIndexCount())
        local at = mount.body:getPos()
        local out = Vec3f(at.x - c.x, at.y - c.y, at.z - c.z)
        local l = math.sqrt(out.x * out.x + out.y * out.y + out.z * out.z)
        local away = ScaleConfig:toGameUnits(600, "starSystem") / l
        local rb = body(self.playerShip)
        rb:setPos(Position(at.x + out.x * away, at.y + out.y * away, at.z + out.z * away))
        self.heldRot = Quat.FromLookUp(Vec3f(-out.x / l, -out.y / l, -out.z / l), body(self.station.entity):getRot():getUp())
        rb:setRot(self.heldRot)
        self.heldPos = rb:getPos()
        self.playerShip:get(Rendering.Render):setVisible(false)
        Log.Info("StationCombatTest: its turret up close: %.0f m across, %.0f m out from the station's middle",
            metres(mount.body:getBoundingRadius() * 2), metres(l))
    end,
    done = function(self, age)
        -- Its shot first, the phase on a frame after it (a frame can take seconds here: the hull's
        -- detail up close is made as it comes into view).
        if age > LOOK_S - 0.5 and self:firstTime("turret") then
            self:snap("turret")
            return false
        end
        if age < LOOK_S then return false end
        self.playerShip:get(Rendering.Render):setVisible(true)
        return true
    end,
}

phase {
    name = "outward",
    start = function(self)
        self:placePlayerOffShield(self:turretSide(), FIGHT_M)
        -- A target to the station (a player's ship is none of a battery's), hostile, its trigger free.
        self:targetPlayer("test:raider")
        self.player.fireHeld = function() return false end
        local defense = self.station.entity:get(ConstructComponents.Defense)
        self.outwardShield, self.outwardShieldLow = defense:getCurrentShield(), defense:getCurrentShield()
        ShieldSystem.hits[self.station.entity.id] = nil
        self.outwardShots, self.playerStruck = 0, 0
        -- The system's other ships hold their fire: what strikes its shield is its own shot.
        self.quieted = {}
        for _, battery in ipairs(self.weaponCombat:getBatteries()) do
            if battery ~= self.station.battery then self.quieted[#self.quieted + 1] = battery end
        end
        for _, battery in ipairs(self.quieted) do self.weaponCombat:suspendBattery(battery) end
    end,
    frame = function(self)
        local battery = self.station.battery
        self.outwardShots = math.max(self.outwardShots, #battery.projectiles + #battery.beams)
        local defense = self.station.entity:get(ConstructComponents.Defense)
        self.outwardShieldLow = math.min(self.outwardShieldLow, defense:getCurrentShield())
        -- What the station's fire took off the player's ship since last frame (made whole again).
        local health = self.playerShip:get(CoreComponents.Health)
        if health then
            self.playerStruck = self.playerStruck + (health:getMaxHealth() - health:getCurrentHealth())
            health:setCurrentHealth(health:getMaxHealth())
            ShipFit.repairModules(self.playerShip, 1)
        end
        local shield = self.playerShip:get(ConstructComponents.Defense)
        if shield then
            self.playerStruck = self.playerStruck + (shield:getMaxShield() - shield:getCurrentShield())
            shield:setCurrentShield(shield:getMaxShield())
        end
    end,
    done = function(self, age)
        if age < OUTWARD_S then return false end
        local id = self.station.entity.id
        self:check(self.outwardShots > 0, "it fires on a ship beyond its shield (%d shots in flight at most)",
            self.outwardShots)
        self:check(self.outwardShieldLow >= self.outwardShield and ShieldSystem.hits[id] == nil,
            "its shots leave through its own shield untouched (shield %.0f, lowest %.0f; %d hits shown)",
            self.outwardShield, self.outwardShieldLow, ShieldSystem.hits[id] and #ShieldSystem.hits[id] or 0)
        self:check(self.playerStruck > 0, "they strike the ship (%.0f damage)", self.playerStruck)
        for _, battery in ipairs(self.quieted) do self.weaponCombat:resumeBattery(battery) end
        return true
    end,
}

phase {
    name = "fight",
    start = function(self)
        local entity = self.station.entity
        -- Its guns on the station, its trigger held.
        local battery = PlayerArmament.battery
        self:check(battery ~= nil, "the player's ship is armed")
        if battery then battery.control:setFocusTarget(entity.id) end
        self.player.fireHeld = function() return true end
        self.stationShots, self.lowestShield = 0, self.shieldMax
    end,
    frame = function(self)
        local battery = self.station.battery
        self.stationShots = math.max(self.stationShots, #battery.projectiles + #battery.beams)
        local defense = self.station.entity:get(ConstructComponents.Defense)
        self.lowestShield = math.min(self.lowestShield, defense:getCurrentShield())
        local hits = ShieldSystem.hits[self.station.entity.id]
        if hits and #hits > 0 and Engine:getTime() - hits[#hits].at < 0.1 and self:firstTime("shield") then
            self:snap("shield")
            self.shieldShotAt = Engine:getTime()
        end
        -- And its hits playing out on the bubble after.
        local since = self.shieldShotAt and Engine:getTime() - self.shieldShotAt
        if since and since > 0.3 and self:firstTime("shield-2") then self:snap("shield-2") end
        if since and since > 0.7 and self:firstTime("shield-3") then self:snap("shield-3") end
        -- The player's ship lives through it, and its guns keep working.
        local health = self.playerShip:get(CoreComponents.Health)
        if health then health:setCurrentHealth(health:getMaxHealth()) end
        ShipFit.repairModules(self.playerShip, 1)
    end,
    done = function(self, age)
        if age < FIGHT_S then return false end
        self.player.fireHeld = function() return false end
        self:check(self.stationShots > 0, "the station's turrets fire back (%d shots in flight at most)", self.stationShots)
        self:check(self.lowestShield < self.shieldMax, "its shield takes the hits (down to %.0f of %.0f)",
            self.lowestShield, self.shieldMax)
        self:check(ShieldSystem.hits[self.station.entity.id] ~= nil, "its shield bubble shows them")
        return true
    end,
}

phase {
    name = "death",
    start = function(self)
        local entity = self.station.entity
        self:targetPlayer(FactionManager:teamOf(self.playerShip))
        self:placePlayer(Vec3f(1, 0.45, 0.3), self.radius * 3.2)
        self.piecesBefore = #DebrisSystem.pieces
        self.battery = self.station.battery
        entity:get(CoreComponents.Health):setCurrentHealth(0)
    end,
    frame = function(self, dt, age)
        local entity = self.station.entity
        local dying = entity:get(Salvage.Dying)
        if dying and not self.dying then
            self.dying = { total = dying.total, lastS = dying.blastAt - dying.startedAt, sites = dying.sites and #dying.sites or 0,
                blastAt = dying.blastAt }
            Log.Info("StationCombatTest: it dies: %d explosions over %.1f s, %d sites", self.dying.total,
                self.dying.lastS, self.dying.sites)
        end
        if not self.dying then return end
        local now = SimClock:now()
        local along = 1 - (self.dying.blastAt - now) / self.dying.lastS
        if along > 0.3 and self:firstTime("dying") then self:snap("dying") end
        if along > 0.85 and self:firstTime("dying-late") then self:snap("dying-late") end
        if now > self.dying.blastAt + 0.6 and self:firstTime("blast") then self:snap("blast") end
        if now > self.dying.blastAt + 8 and self:firstTime("burning") then self:snap("burning") end
        self.maxPieces = math.max(self.maxPieces or 0, #DebrisSystem.pieces - self.piecesBefore)
    end,
    done = function(self, age)
        if not self.dying then
            if age > 3 then self:check(false, "the station starts to die") return true end
            return false
        end
        if SimClock:now() < self.dying.blastAt + 9 then return false end
        local entity = self.station.entity
        local stillArmed = false
        for _, battery in ipairs(SpawnerSystem.hooks.weaponCombat.batteries) do
            if battery == self.battery then stillArmed = true end
        end
        self:check(not stillArmed, "its turrets fall silent")
        self:check(self.dying.lastS >= 6, "its last seconds are a station's (%.1f s)", self.dying.lastS)
        self:check(self.dying.total >= 12, "it explodes again and again (%d)", self.dying.total)
        self:check(self.dying.sites >= 8, "on its own hull (%d places)", self.dying.sites)
        self:check(entity:get(Salvage.Burnt) ~= nil and entity:get(Salvage.Burning) ~= nil, "its hulk is burnt and burning")
        local fires = 0
        for _, fire in ipairs(FireSystem.fires) do
            local data = Registry:hasEntity(fire) and fire:get(Salvage.Fire)
            if data and data.anchorId == entity.id then fires = fires + 1 end
        end
        self:check(fires >= 8, "fires burn on its plates (%d)", fires)
        self:check((self.maxPieces or 0) >= 10, "it sheds wreckage (%d pieces)", self.maxPieces or 0)
        local turrets, burntTurrets = 0, 0
        local children = entity:get(CoreComponents.Children)
        if children then
            for child in children:iterChildren() do
                if child:get(ConstructComponents.Turret) then
                    turrets = turrets + 1
                    if child:get(Salvage.Burnt) then burntTurrets = burntTurrets + 1 end
                end
            end
        end
        self:check(turrets > 0 and burntTurrets == turrets, "its turrets are burnt with it (%d of %d)", burntTurrets,
            turrets)
        self.parts = {}
        for part, data in Registry:view(ConstructComponents.StationPart) do
            if data.station == entity then self.parts[#self.parts + 1] = { entity = part, turn = self:turnOf(part) } end
        end
        local burntParts = 0
        for _, p in ipairs(self.parts) do if p.entity:get(Salvage.Burnt) then burntParts = burntParts + 1 end end
        self:check(burntParts == #self.parts, "its moving parts are burnt with it (%d of %d)", burntParts, #self.parts)
        self.partsAt = SimClock:now()
        return true
    end,
}

phase {
    name = "coasting",
    start = function(self) end,
    done = function(self, age)
        if #self.parts == 0 then
            Log.Info("StationCombatTest: its hull has no moving parts to coast")
            return true
        end
        local dt = SimClock:now() - self.partsAt
        if dt < 2 then return false end
        -- Driven no more, each turns slower than it did alive (it slows to a stop over a while)
        local slower, scale = 0, body(self.station.entity):getScale()
        for _, p in ipairs(self.parts) do
            local d = self:turnOf(p.entity) - p.turn
            d = (d + math.pi) % (2 * math.pi) - math.pi
            local alive = StationMotionSystem.rateOf(p.entity:get(ConstructComponents.StationPart), scale)
            if math.abs(d) / dt < alive * 0.95 then slower = slower + 1 end
        end
        self:check(slower == #self.parts, "its moving parts slow down, driven no more (%d of %d)", slower, #self.parts)
        return true
    end,
}

function StationCombatTest:beginPhase(def)
    Log.Info("StationCombatTest: phase %s", def.name)
    self.phaseAt = Engine:getTime()
    def.start(self)
end

function StationCombatTest:onInput(data)
    Game.onInput(self, data)
    if not self.playerShip or self.historyTimelapse or self.loadJob then return end
    self.frames = (self.frames or 0) + 1
    if self.frames < SETTLE_FRAMES or self.finished then return end
    if not self.phaseIndex then
        self.phaseIndex = 1
        self:beginPhase(PHASES[1])
    end
    local current = PHASES[self.phaseIndex]
    -- The player's ship holds where the phase put it: the flight's controls would fly it off.
    if self.heldRot then
        local rb = body(self.playerShip)
        rb:setPos(self.heldPos)
        rb:setRot(self.heldRot)
        rb:setVelocity(Vec3f(0, 0, 0), Vec3f(0, 0, 0))
    end
    local age = Engine:getTime() - self.phaseAt
    if current.frame then current.frame(self, data:deltaTime(), age) end
    if current.done(self, age) then
        self.phaseIndex = self.phaseIndex + 1
        local nextPhase = PHASES[self.phaseIndex]
        if not nextPhase then
            self.finished = true
            return self:finish()
        end
        self:beginPhase(nextPhase)
    end
end

return StationCombatTest

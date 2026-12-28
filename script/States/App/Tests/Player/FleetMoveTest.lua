-- Sending the player's ships to a point (doc/script/player.md, "The fleet"; doc/script/map.md, "Command"): starts the
-- game into the Galaxy scenario with its economy, buys a hauler and two fighters and works the Command tab with a
-- mouse of the test's own. A right click on a free spot sends the picked ships to the point of the active plane under
-- the cursor, at the plane's height; held, it opens the spot's menu with both Move here and Build here; with no ship
-- picked it opens the menu as well. Each ship gets its own spot, clear of the others and of planets, flies there,
-- says so on the way and holds there. A right click on a thing gives each ship what it can do with it: attack an
-- enemy, guard or dock at a station, guard, follow, or jump at a gate. Logs each failed check and ends with a failure
-- exit code.
--
--   LTHEORY_BACKGROUND=1 LTHEORY_MUTE=1 ./target/release/ltr Player/FleetMoveTest
--   LTHEORY_MOVE_SHOTS   a folder: a screenshot of the map while they fly

local Scenarios = require('Config.Scenarios')
local ScaleConfig = require('Config.Gen.UniverseScaleConfig')
local EntityPosition = require('Shared.Helpers.EntityPosition')
local PhysicsComponents = require('Modules.Physics.Components')
local CelestialComponents = require('Modules.CelestialObjects.Components')
local Economy = require('Modules.Economy.Components')
local Registry = require('Core.ECS.Registry')
local SpawnerSystem = require('Modules.Spawning.Systems.SpawnerSystem')
local MarketplaceSystem = require('Modules.Economy.Systems.MarketplaceSystem')
local PeopleManager = require('Modules.People.Managers.PeopleManager')
local PlayerManager = require('Modules.Player.Managers.PlayerManager')
local PlayerFleet = require('Modules.Player.Managers.PlayerFleet')
local FleetOrders = require('Modules.Economy.Managers.FleetOrders')
local AgentCommands = require('Modules.Economy.Managers.AgentCommands')
local MapActions = require('Input.ActionBindings.MapActions')
local Game = require('States.App.LTheoryRedux')

---@class FleetMoveTest: LimitTheoryRedux
local FleetMoveTest = Subclass("FleetMoveTest", Game)

local SHOTS = os.getenv('LTHEORY_MOVE_SHOTS')
-- Simulated seconds a step may take, how long the ships have to come to rest, and how long they then hold.
local STEP_S, SETTLE_S, HOLD_S = 900, 25, 25
-- How far the ships are sent, and how far a held one may stray (metres).
local AWAY_M, HOLD_M = 40000, 500

local scenario = {}
for key, value in pairs(Scenarios.find("Galaxy")) do scenario[key] = value end
scenario.economyDensity = 1
scenario.historyYears = 100
FleetMoveTest.autostartScenario = scenario
FleetMoveTest.autostartSeed = 1

function FleetMoveTest:onInit()
    Game.onInit(self)
    if SHOTS then self.captureMode = true end
end

function FleetMoveTest:captureTick()
    if not self.shot then return end
    local path = self.shot
    self.shot = nil
    self:captureSave(path)
    Log.Info("FleetMoveTest: saved %s", path)
end

function FleetMoveTest:check(ok, what, ...)
    if ok then
        self.passed = (self.passed or 0) + 1
        Log.Info("FleetMoveTest: ok - " .. what, ...)
    else
        self.failed = (self.failed or 0) + 1
        Log.Warn("FleetMoveTest: FAILED: " .. what, ...)
    end
    return ok
end

function FleetMoveTest:finish()
    Log.Info("FleetMoveTest: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
    self.done = true
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

local function agentOf(ship) return PeopleManager:commandOf(ship, Economy.EconomyAgent) end
local function units(m) return ScaleConfig:toGameUnits(m, "starSystem") end
local function metres(u) return u / units(1) end
local function bodyOf(entity) return entity:get(PhysicsComponents.RigidBody):getRigidBody() end

function FleetMoveTest:go(step)
    self.step, self.stepStart, self.frames = step, MarketplaceSystem:now(), 0
end

function FleetMoveTest:elapsed() return MarketplaceSystem:now() - self.stepStart end

---The right button at a point of the screen, held for `seconds`: the map reads the test's button and cursor.
---@param entry table|nil What is under the cursor
---@param surface boolean|nil Whether it is a body that fills the view
function FleetMoveTest:rightClick(x, y, seconds, entry, surface)
    local map, drag, real = self:map(), MapActions.Drag, Input
    local phase = "press"
    local mouse = setmetatable({ position = function() return { x = x, y = y } end },
        { __index = function(_, k)
            local v = real:mouse()[k]
            return function(_, ...) return v(real:mouse(), ...) end
        end })
    Input = setmetatable({ mouse = function() return mouse end }, { __index = function(_, k)
        local v = real[k]
        return function(_, ...) return v(real, ...) end
    end })
    drag.update = function() end
    drag.isPressed = function() return phase == "press" end
    drag.isDown = function() return phase ~= "release" end
    drag.isReleased = function() return phase == "release" end
    local ok, why = pcall(function()
        map.hovered = entry and { entry = entry, surface = surface }
        map:input(0)
        phase = "release"
        map:input(seconds)
    end)
    Input = real
    drag.update, drag.isPressed, drag.isDown, drag.isReleased = nil, nil, nil, nil
    if not ok then error(why) end
end

---The rows of the open menu, by their first words.
local function menuRows(map)
    local rows = {}
    for _, item in ipairs(map.menu and map.menu.items and map.menu.items() or {}) do rows[item[1]:match("^%a+")] = item end
    return rows
end

local function commandAt(ship)
    local agent = agentOf(ship)
    return agent.command == "hold" and AgentCommands.placeOf(agent) or nil
end

---Right clicks on a thing with all three picked, and checks what the hauler and the fighters then do, and what the
---cursor said.
function FleetMoveTest:checkOrder(what, entry, hauler, fighters, text)
    if not self:check(entry ~= nil, "%s is on the map", what) then return end
    local map = self:map()
    PlayerFleet:command(self.ships, "resume")
    PlayerFleet:select(self.ships)
    map.menu = nil
    local said = map:quickText(entry)
    self:check(said == text, "at %s the cursor says %s (%s)", what, tostring(text), tostring(said))
    self:rightClick(map.camera.w * 0.5, map.camera.h * 0.5, 0.1, entry)
    local got = {}
    for i, ship in ipairs(self.ships) do
        got[i] = PlayerFleet:commandOf(ship)
        local target = got[i] and got[i] ~= "jump" and PlayerFleet:orderTarget(ship)
        self:check(not target or target.id == entry.entity.id, "%s: the order is about it", what)
    end
    self:check(got[1] == hauler and got[2] == fighters and got[3] == fighters and map.menu == nil,
        "a right click on %s orders %s and %s (%s, %s, %s)", what, tostring(hauler), tostring(fighters), tostring(got[1]),
        tostring(got[2]), tostring(got[3]))
end

---The orders a right click on things gives.
function FleetMoveTest:checkThings()
    local map, gate = self:map(), nil
    for _, e in ipairs(map.entries) do if e.kind == "gate" and e.gateToward then gate = gate or e end end
    local enemy = map:entryOf(self.enemy)
    self:check(enemy and enemy.stance == "hostile", "the marauder is hostile (%s)", tostring(enemy and enemy.stance))
    self:checkOrder("an enemy", enemy, nil, "attack", "ATTACK: 2 OF 3 SHIPS")
    self:checkOrder("the shipyard", map:entryOf(self.yard), "dock", "guard", "GUARD: 2 SHIPS    DOCK: 1 SHIP")
    self:checkOrder("the player's ship", map:playerEntry(), "follow", "follow", "FOLLOW: 3 SHIPS")
    self:checkOrder("a gate", gate, "jump", "jump", "JUMP: 3 SHIPS")
    -- One of the player's own that is not picked.
    PlayerFleet:command(self.ships, "resume")
    PlayerFleet:select({ self.ships[1], self.ships[2] })
    self:rightClick(1, 1, 0.1, map:entryOf(self.ships[3]))
    self:check(PlayerFleet:commandOf(self.ships[1]) == "follow" and PlayerFleet:commandOf(self.ships[2]) == "guard",
        "a right click on another of theirs has the hauler follow and the fighter guard it")
    PlayerFleet:command(self.ships, "resume")
    PlayerFleet:select(self.ships)
    self:rightClick(1, 1, 1, enemy)
    self:check(map.menu ~= nil and PlayerFleet:commandOf(self.ships[2]) == nil, "held over an enemy, it opens the menu")
    map.menu = nil
    PlayerFleet:select({ self.ships[1] })
    self:rightClick(1, 1, 0.1, enemy)
    self:check(map.menu ~= nil and PlayerFleet:commandOf(self.ships[1]) == nil,
        "with only an unarmed ship picked a click on an enemy opens the menu")
    map.menu = nil
    self:check(#map:quickOrders({ kind = "planet" }) == 0, "a planet gets no order")
    PlayerFleet:select(self.ships)
    PlayerFleet:command(self.ships, "resume")
    self:rightClick(map.camera.w * 0.5, map.camera.h * 0.5, 0.1, { kind = "planet" }, true)
    self:check(map.menu == nil and commandAt(self.ships[1]) ~= nil,
        "but before a planet that fills the view they go to the point under the cursor")
    PlayerFleet:command(self.ships, "resume")
end

function FleetMoveTest:checkPlanetSpots()
    for planet in Registry:view(CelestialComponents.Planet) do
        local centre, radius, isOut = EntityPosition.Get(planet), bodyOf(planet):getBoundingRadius(), true
        for _, hold in pairs(FleetOrders.spots(self.ships, centre)) do
            isOut = isOut and hold.at:distance(centre) > radius
        end
        return self:check(isOut, "sent into a planet they get spots outside it")
    end
end

function FleetMoveTest:onPreSim(data)
    Game.onPreSim(self, data)
    if self.done or not self.playerShip then return end
    self.stepStart = self.stepStart or MarketplaceSystem:now()
    self.frames = (self.frames or 0) + 1
    if self:elapsed() > STEP_S then
        for _, ship in ipairs(self.ships or {}) do
            local place = commandAt(ship)
            Log.Info("FleetMoveTest: %s: %s, %.0f m off", tostring(ship), tostring(agentOf(ship).activity),
                place and metres(EntityPosition.Get(ship):distance(place)) or -1)
        end
        self:check(false, "step '%s' in time", tostring(self.step))
        return self:finish()
    end
    local step = self.step or "place"
    if step == "place" then
        for _, station in ipairs(SpawnerSystem:getStations()) do
            if station.kind == "Shipyard" then self.yard = station.entity end
        end
        local beside, faction = SpawnerSystem:getStations()[1], SpawnerSystem:getFactions()[1]
        if not self.yard then
            if not (beside and faction) then return end
            -- A seed's history may give the system none.
            self.yard = SpawnerSystem:spawnStation({ kind = "Shipyard", owner = faction.leader, seed = 4242,
                position = SpawnerSystem:besideStation(beside.entity, 90) })
        end
        PlayerManager:getPlayer():get(Economy.PlayerBankAccount):setAccountBalance(1000000)
        local body = bodyOf(self.yard)
        local p, r = body:getPos(), body:getBoundingRadius()
        bodyOf(self.playerShip):setPos(Position(p.x + r * 3, p.y + r * 0.5, p.z))
        local Items = require("Shared.Registries.Items")
        local InventoryManager = require("Modules.Economy.Managers.InventoryManager")
        self.ships = {}
        for _, kind in ipairs({ "Hauler", "Fighter", "Fighter" }) do
            InventoryManager:add(self.yard:get(Economy.Inventory), Items.Constructs["ShipHull,Solo"].id, 1)
            self.ships[#self.ships + 1] = PlayerFleet:buy(self.yard, kind)
        end
        if not self:check(#self.ships == 3, "a hauler and two fighters are bought") then return self:finish() end
        self:go("crewed")
    elseif step == "crewed" then
        for _, ship in ipairs(self.ships) do if not agentOf(ship) then return end end
        self:checkPlanetSpots()
        local _, boss = SpawnerSystem:spawnFaction({ type = Enums.FactionType.Marauders, seed = 12, credits = 0 })
        local at = bodyOf(self.yard):getPos()
        self.enemy = SpawnerSystem:spawnAgent({ kind = "Fighter", owner = boss, economy = false,
            position = Position(at.x - units(30000), at.y, at.z) })
        self:toggleAssets()
        self:go("map")
    elseif step == "map" then
        if self.frames < 60 then return end
        local map = self:map()
        map:setCameraMode("tactical")
        map.follow = nil
        map.camera.distTarget = map:systemDistance()
        self:go("click")
    elseif step == "click" then
        if self.frames < 90 then return end
        local map = self:map()
        local cam = map.camera
        local x, y = cam.w * 0.5, cam.h * 0.5
        PlayerFleet:select({})
        self:rightClick(x, y, 0.1)
        local rows = menuRows(map)
        self:check(rows.Build ~= nil and rows.Move == nil, "with no ship picked a free spot has Build here alone")
        map.menu = nil
        PlayerFleet:select(self.ships)
        self:rightClick(x, y, 1)
        rows = menuRows(map)
        self:check(rows.Build ~= nil and rows.Move ~= nil, "held, the button opens the menu: Move here and Build here")
        self:check(commandAt(self.ships[1]) == nil, "and orders nothing yet")
        self:rightClick(x, y, 0.1)
        self:check(map.menu == nil and commandAt(self.ships[1]) == nil, "a click with the menu open only closes it")
        map:stepPlane(1)
        local _, _, _, want = map:cursorOnPlane(x, y)
        self:rightClick(x, y, 0.1)
        self:check(map.menu == nil, "a right click on a free spot opens no menu")
        local mid, ordered = { x = 0, y = 0, z = 0 }, 0
        for _, ship in ipairs(self.ships) do
            local at = commandAt(ship)
            if at then
                ordered = ordered + 1
                mid.x, mid.y, mid.z = mid.x + at.x / 3, mid.y + at.y / 3, mid.z + at.z / 3
            end
        end
        self:check(ordered == 3, "but sends all three there (%d)", ordered)
        local off = metres(Position(mid.x, mid.y, mid.z):distance(want))
        self:check(off < 5, "round the point under the cursor (%.1f m)", off)
        self:check(map:planeHeight() > 0 and math.abs(metres(mid.y - map.originPos.y - map:planeHeight())) < 5,
            "at the active plane's height (%s)", map:planeText())
        self:check(not map:moveSpot(x, -1e6), "past the horizon there is no point to send them to")
        self:checkThings()
        if SHOTS and not self.isShown then
            -- The enemy with the cursor on it, before the ships fly off.
            self.isShown = true
            map.pick = function(m) m.hovered = { entry = m:entryOf(self.enemy) } end
            map:centerOn(map:entryOf(self.enemy))
            return self:go("order shot")
        end
        self:go("send")
    elseif step == "order shot" then
        if self.frames == 60 then self.shot = SHOTS .. "/fleet-order.png" end
        if self.frames < 70 then return end
        self:map().pick = nil
        self:go("send")
    elseif step == "send" then
        local map = self:map()
        Registry:destroyEntity(self.enemy)
        -- Near enough to see them arrive.
        local p = bodyOf(self.yard):getPos()
        self.point = Position(p.x + units(AWAY_M), p.y + units(AWAY_M * 0.25), p.z)
        local result = PlayerFleet:command(self.ships, "move", self.point)
        self:check(#result.ordered == 3 and result.ack ~= nil, "a second order replaces the first: %s", tostring(result.ack))
        local least = math.huge
        for i = 1, 3 do
            for j = i + 1, 3 do
                local room = units(2 * AgentCommands.holdRadiusM) + bodyOf(self.ships[i]):getBoundingRadius()
                    + bodyOf(self.ships[j]):getBoundingRadius()
                least = math.min(least, commandAt(self.ships[i]):distance(commandAt(self.ships[j])) / room)
            end
        end
        self:check(least >= 0.999, "each has a spot of its own (%.2f of the room they need)", least)
        self:check(PlayerFleet:doing(self.ships[1]) == "moving", "and says it is moving (%s)", PlayerFleet:doing(self.ships[1]))
        if SHOTS then
            map:centerOn(map:entryOf(self.ships[1]))
            self:go("shot")
        else
            self:go("flying")
            EventBus:setTimeScale(4)
        end
    elseif step == "shot" then
        if self.frames == 60 then self.shot = SHOTS .. "/fleet-move.png" end
        if self.frames < 70 then return end
        self:go("flying")
        EventBus:setTimeScale(4)
    elseif step == "flying" then
        for _, ship in ipairs(self.ships) do if PlayerFleet:headingFor(ship) then return end end
        self:check(true, "all three arrive (%.0f s)", self:elapsed())
        EventBus:setTimeScale(1)
        self.overshoot, self.farthest, self.isSteady = 0, 0, true
        self:go("holding")
    elseif step == "holding" then
        for _, ship in ipairs(self.ships) do
            local place = commandAt(ship)
            if not place then
                self:check(false, "%s keeps its order", tostring(ship))
                return self:finish()
            end
            local off = metres(EntityPosition.Get(ship):distance(place))
            if self:elapsed() < SETTLE_S then
                self.overshoot = math.max(self.overshoot, off)
            else
                self.farthest = math.max(self.farthest, off)
                self.isSteady = self.isSteady and PlayerFleet:doing(ship) == "holding"
            end
        end
        if self:elapsed() < SETTLE_S + HOLD_S then return end
        Log.Info("FleetMoveTest: at most %.0f m off while they came to rest", self.overshoot)
        self:check(self.farthest <= HOLD_M, "and hold there (at most %.0f m off)", self.farthest)
        self:check(self.isSteady, "never said to be moving again")
        self:check(PlayerFleet:doing(self.ships[1]) == "holding", "and say so (%s)", PlayerFleet:doing(self.ships[1]))
        self:finish()
    end
end

return FleetMoveTest

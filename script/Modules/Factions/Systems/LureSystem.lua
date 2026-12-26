local Registry = require("Core.ECS.Registry")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local LureNames = require("Config.Gen.Radio.LureNames")
local DamageEvents = require("Shared.Helpers.DamageEvents")
local EntityName = require("Shared.Helpers.EntityName")
local EntityPosition = require("Shared.Helpers.EntityPosition")
local SimRandom = require("Shared.Helpers.SimRandom")
local WorldEvents = require("Shared.Helpers.WorldEvents")
local ConstructComponents = require("Modules.Constructs.Components")
local DockingSystem = require("Modules.Docking.Systems.DockingSystem")
local Economy = require("Modules.Economy.Components")
local MarketplaceSystem = require("Modules.Economy.Systems.MarketplaceSystem")
local Factions = require("Modules.Factions.Components")
local FactionManager = require("Modules.Factions.Managers.FactionManager")
local RaidSystem = require("Modules.Factions.Systems.RaidSystem")
local SelfDefenceSystem = require("Modules.Factions.Systems.SelfDefenceSystem")
local ThreatSystem = require("Modules.Factions.Systems.ThreatSystem")
local PeopleManager = require("Modules.People.Managers.PeopleManager")

-- Design: doc/script/factions.md ("Lures"), doc/script/radio.md

local function AgentCommands() return require("Modules.Economy.Managers.AgentCommands") end
local function PirateRealm() return require("Modules.Factions.Systems.PirateRealmSystem") end
local function RaiderSystem() return require("Modules.Factions.Systems.RaiderSystem") end
local function PlayerManager() return require("Modules.Player.Managers.PlayerManager") end
local function Radio() return require("Modules.Comms.Systems.RadioSystem") end
local function Signals() return require("Modules.Discovery.Systems.SignalSystem") end

---Marauders that call falsely for help. Where space is dangerous and no patrol is near, one of their
---ships flies to a spot and waits there as bait; up to `maxWing` others wait `wingM` off. The bait calls
---for help over the radio as a ship that isn't there (`LureNames`), and its distress signal is offered to
---the player like any other. Once the player's ship is within `springM` of it, they all attack.
---
---The ships are the marauders' own captains, under orders anyone could give (`AgentCommands`): hold there,
---hold fire, attack. When it is over they go back to their work.
---
---Rules that keep it fair:
--- - never in the first `graceS` of a game, nor twice within `everyS` in the same star system;
--- - only at a danger spot (`minDanger`) with no patrol within `patrolM`;
--- - always with its tells: its own radio lines name a port that is on no map, and the player's sensors are
---   not fooled: a ship they have classed (T2) shows as the hostile it is, also on the radio.
---
---One lure at a time; it costs nothing but a look every `tickS`, and every `lookS` for a place for one.
---@class LureSystem
---@overload fun(self: LureSystem): LureSystem class internal
---@overload fun(): LureSystem class external
local LureSystem = Class("LureSystem", function(self)
    self:registerVars()
    self:forget()
    EventBus:subscribe(Event.PreSim, self, self.onPreSim)
    DamageEvents:subscribe(function(victim, attacker) self:onHit(victim, attacker) end)
    WorldEvents:subscribe("Surrendered", function(e)
        local flown = PlayerManager():getShip()
        if self.lure and flown and e.ship.id == flown.id then self:finish("the player gave up") end
    end)
end)

---@alias LureStage "gather"|"call"|"sprung"
---"gather" its ships fly there, "call" the bait calls, "sprung" they attack

---@class Lure
---@field stage LureStage
---@field since number When the stage began, economy seconds
---@field bait integer The calling ship's entity id
---@field wing { ship: integer }[] The others
---@field x number
---@field y number
---@field z number Where the bait waits
---@field name string What it calls itself
---@field port string Where it says it is from
---@field callAt number When it calls next
---@field signal integer|nil Its distress signal's entity id
---@field orderedAt number|nil When its ships got the orders they fly for it, economy seconds

function LureSystem:registerVars()
    self.tickS = 1
    self.lookS = 30
    self.graceS = 3600
    self.everyS = 1800
    self.minDanger = 3
    self.patrolM = 60e3
    -- How near and how far off the player is when the marauders start one: they have time to get there.
    self.nearestM = 100e3
    -- Marauder ships farther than this from the spot don't come.
    self.gatherM = 2000e3
    self.maxWing = 2
    self.wingM = 60e3
    self.springM = 8e3
    self.gatherS = 600
    self.callS = 600
    self.callEveryS = 60
    self.sprungS = 300
    -- The attack is over once the player is this far from all of them.
    self.giveUpM = 60e3
    self.rng = SimRandom.get("LureSystem")
    ---@type LimitTheoryRedux|nil
    self.game = nil
end

---Forgets the lure under way: a new world, or the player left the system.
function LureSystem:clear()
    ---@type Lure|nil
    self.lure = nil
    self.untilTick, self.untilLook = 0, self.lookS
end

---Forgets every lure there was (the game ended).
function LureSystem:forget()
    self:clear()
    ---@type table<integer, number> Star system id (0 without a galaxy) -> when a lure began there last
    self.lastAt = {}
end

---@param game LimitTheoryRedux
function LureSystem:setGame(game)
    self.game = game
end

---@return integer
function LureSystem:systemHere()
    return self.game and self.game.galaxySystem or 0
end

local function units(metres) return ScaleConfig:toGameUnits(metres, "starSystem") end

---@param lure Lure
---@return Position
local function spotOf(lure) return Position(lure.x, lure.y, lure.z) end

---The lure's ships that still fly, the bait first.
---@param lure Lure
---@return Entity[]
local function shipsOf(lure)
    local list = { Registry:alive(lure.bait) }
    for _, other in ipairs(lure.wing) do list[#list + 1] = Registry:alive(other.ship) end
    return list
end

---The captain of a ship that still flies the lure's own order: hold fire and wait, or attack once it is
---sprung. nil when someone has given it another since, or it took one itself: that one stands.
---@param lure Lure
---@param ship Entity
---@return EconomyAgentComponent|nil
local function underOrder(lure, ship)
    local agent = PeopleManager:commandOf(ship, Economy.EconomyAgent)
    if not agent or agent.commandIssuedAt ~= lure.orderedAt then return nil end
    if agent.command == (lure.stage == "sprung" and "attack" or "hold") then return agent end
    return nil
end

-- Starting one ---------------------------------------------------------------------------------------

---Whether a patrol, or another warship that isn't the marauders', is near a place.
---@param at Position
---@return boolean
function LureSystem:guarded(at)
    local near = units(self.patrolM)
    for ship, combat in Registry:view(Factions.CombatAgent) do
        if combat.task ~= Enums.CombatTask.Raid and not FactionManager:isMarauders(FactionManager:factionOf(ship))
            and at:distance(EntityPosition.Get(ship)) <= near then
            return true
        end
    end
    return false
end

---The danger spot for a lure: the most dangerous one with no patrol near that the player hears a call
---from, but isn't at.
---@param here Position The player's ship
---@return DangerHotspot|nil
function LureSystem:findSpot(here)
    local best
    local nearest, farthest = units(self.nearestM), Radio():range("distress")
    for _, spot in ipairs(ThreatSystem:getHotspots()) do
        if spot.danger >= self.minDanger and (not best or spot.danger > best.danger) then
            local at = Position(spot.x, spot.y, spot.z)
            local d = here:distance(at)
            if d >= nearest and d <= farthest and not self:guarded(at) then best = spot end
        end
    end
    return best
end

---The marauder captains free to come to a place, nearest first: armed, not in a port but their own, under no
---order and in no raid, with enough of a hull left. None of a realm the player has paid for protection.
---@param at Position
---@param playerFaction Entity|nil
---@return Entity[]
function LureSystem:crewFor(at, playerFaction)
    local found, reach = {}, units(self.gatherM)
    for commander, agent in Registry:view(Economy.EconomyAgent) do
        local ship = not agent.command and PeopleManager:postOf(commander)
        local faction = ship and FactionManager:factionOf(ship)
        if faction and FactionManager:isMarauders(faction) and FactionManager:isHostile(faction, playerFaction)
            and not PirateRealm():spares(faction, PlayerManager():getShip())
            and ship:get(ConstructComponents.WeaponControl) and not RaidSystem.raids[ship.id]
            and (not DockingSystem:phaseOf(ship) or RaiderSystem():inHomePort(ship)) then
            local d = at:distance(EntityPosition.Get(ship))
            if d <= reach then found[#found + 1] = { ship = ship, d = d, faction = faction.id } end
        end
    end
    table.sort(found, function(a, b)
        if a.d ~= b.d then return a.d < b.d end
        return a.ship.id < b.ship.id
    end)
    -- One band: the nearest ship's.
    local ships = {}
    for _, f in ipairs(found) do
        if f.faction == found[1].faction and #ships <= self.maxWing then ships[#ships + 1] = f.ship end
    end
    return ships
end

---One of `names` that nothing here, and no star system, is called; nil when all are taken.
---@param names string[]
---@return string|nil
function LureSystem:unknownName(names)
    local taken = {}
    for _, entry in ipairs(require("Modules.Spawning.Systems.SpawnerSystem"):getStations()) do
        taken[EntityName.of(entry.entity, "")] = true
    end
    local galaxy = self.game and self.game.galaxy
    for _, system in pairs(galaxy and galaxy.systems or {}) do taken[system.name or ""] = true end
    local free = {}
    for _, name in ipairs(names) do
        if not taken[name] then free[#free + 1] = name end
    end
    return #free > 0 and free[self.rng:getInt(1, #free)] or nil
end

---Whether the rules allow a lure in this system now.
---@param now number
---@return boolean
function LureSystem:allowed(now)
    if self.lure or now < self.graceS then return false end
    local last = self.lastAt[self:systemHere()]
    if last and now - last < self.everyS then return false end
    return require("Modules.Discovery.Managers.Knowledge"):enabled()
end

---Looks for a place and a crew for a lure, and sends them there.
---@param now number
---@return Lure|nil
function LureSystem:consider(now)
    local player = PlayerManager():getShip()
    if not player or not self:allowed(now) or DockingSystem:phaseOf(player) then return nil end
    local spot = self:findSpot(EntityPosition.Get(player))
    if not spot then return nil end
    local at = Position(spot.x, spot.y, spot.z)
    local ships = self:crewFor(at, FactionManager:factionOf(player))
    -- A bait alone is no trap.
    if #ships < 2 then return nil end
    return self:begin(at, ships, now)
end

---Sends the ships of a lure to their places: the first is the bait.
---@param at Position
---@param ships Entity[]
---@param now number
---@return Lure|nil
function LureSystem:begin(at, ships, now)
    local name, port = self:unknownName(LureNames.ships), self:unknownName(LureNames.ports)
    if not name or not port then return nil end
    local lure = { stage = "gather", since = now, bait = ships[1].id, wing = {}, x = at.x, y = at.y, z = at.z,
        name = name, port = port, callAt = now }
    for i = 2, #ships do lure.wing[#lure.wing + 1] = { ship = ships[i].id } end
    self.lure, self.lastAt[self:systemHere()] = lure, now
    lure.orderedAt = MarketplaceSystem:now()
    local turn, off = self.rng:getUniformRange(0, 2 * math.pi), units(self.wingM)
    for i, ship in ipairs(ships) do
        local place = at
        if i > 1 then
            -- The others together, off to one side.
            local angle = turn + (i - 2) * 0.01
            place = Position(at.x + math.cos(angle) * off, at.y, at.z + math.sin(angle) * off)
        end
        AgentCommands():issue(ship, PeopleManager:commandOf(ship, Economy.EconomyAgent), "hold", nil, nil,
            { at = place, holdFire = true })
    end
    Log.Info("[Lure] %s goes out as bait with %d others", tostring(ships[1]), #lure.wing)
    return lure
end

-- While it lasts -------------------------------------------------------------------------------------

---@param lure Lure
---@param stage LureStage
---@param now number
local function enter(lure, stage, now)
    lure.stage, lure.since = stage, now
end

---Whether the player's sensors have classed a ship (T2): they see what it is, whatever it says.
---@param player Entity
---@param ship Entity
---@return boolean
function LureSystem.seenThrough(player, ship)
    local Sensors = require("Modules.Sensors.Components")
    local sensor, signature = player:get(Sensors.Sensor), ship:get(Sensors.SensorSignature)
    local view = sensor and signature and sensor:getView(signature)
    local memory = view and sensor:getState().memory[view]
    return memory ~= nil and memory.tier >= 2
end

---The bait's call over the radio, as the ship it says it is.
---@param lure Lure
---@param bait Entity
---@param now number
function LureSystem:call(lure, bait, now)
    lure.callAt = now + self.callEveryS
    local player = PlayerManager():getShip()
    Radio():ask { kind = "lure", sender = bait, name = lure.name, names = { port = lure.port },
        stance = not self.seenThrough(player, bait) and "neutral" or nil }
end

---The bait is in place: it calls, and its signal can be found.
---@param lure Lure
---@param bait Entity
---@param now number
function LureSystem:startCalling(lure, bait, now)
    enter(lure, "call", now)
    -- The signal is surveyed from within the trap only, counted from its edge: whoever does is in it.
    local SURVEY = require("Shared.Definitions.DiscoveryDefs").Things.signal.survey
    lure.signal = Signals():make("Distress call: " .. lure.name, {
        kind = "distress", lure = true, x = lure.x, y = lure.y, z = lure.z, radius = units(self.springM) / (SURVEY + 1),
        strength = 1, endsAt = now + self.callS, sourceId = bait.id,
        holds = { log = "No ship of this name was ever here." },
    }).id
    self:call(lure, bait, now)
end

---The player came: the bait and its wing attack, and the false signal is gone.
---@param lure Lure
---@param player Entity
---@param now number
function LureSystem:spring(lure, player, now)
    self:endSignal(lure)
    for _, ship in ipairs(shipsOf(lure)) do
        local agent = underOrder(lure, ship)
        if agent and not AgentCommands():canTake(ship, "attack", player) then
            AgentCommands():issue(ship, agent, "attack", player)
        end
    end
    enter(lure, "sprung", now)
    lure.orderedAt = MarketplaceSystem:now()
    local bait = Registry:alive(lure.bait)
    if bait then Radio():ask { kind = "trap", sender = bait, other = player, names = { port = lure.port } } end
    require("Modules.Player.Managers.PlayerFaction"):notify("trap", "DISTRESS CALL", "A trap",
        string.format("There is no %s. Marauders sent the call.", lure.name))
    Log.Info("[Lure] sprung on %s", tostring(player))
end

---The false signal goes; a mission to answer it goes cold with it.
---@param lure Lure
function LureSystem:endSignal(lure)
    local signal = Registry:alive(lure.signal)
    lure.signal = nil
    if signal then Signals():remove({ signal }) end
end

---The lure is over: its ships go back to their work, but for one that has another order by now.
---@param why string For the log
function LureSystem:finish(why)
    local lure = self.lure
    if not lure then return end
    self.lure = nil
    self:endSignal(lure)
    for _, ship in ipairs(shipsOf(lure)) do
        local agent = underOrder(lure, ship)
        if agent then AgentCommands():lift(ship, agent) end
    end
    Log.Info("[Lure] over: %s", why)
end

---The attack goes on: each marauder near the player keeps up its fight, until the player got away.
---@param lure Lure
---@param player Entity
---@param ships Entity[]
---@param now number
function LureSystem:press(lure, player, ships, now)
    if now - lure.since > self.sprungS then return self:finish("the attack went on for long enough") end
    local here, reach, near = EntityPosition.Get(player), units(self.giveUpM), false
    for _, ship in ipairs(ships) do
        if underOrder(lure, ship) and here:distance(EntityPosition.Get(ship)) <= reach * 1.5 then
            near = true
            SelfDefenceSystem:assail(ship, player, now)
        end
    end
    if not near then self:finish("the player got away") end
end

---@param lure Lure
---@param now number
function LureSystem:update(lure, now)
    local player, bait, ships = PlayerManager():getShip(), Registry:alive(lure.bait), shipsOf(lure)
    for i = #lure.wing, 1, -1 do
        if not Registry:alive(lure.wing[i].ship) then table.remove(lure.wing, i) end
    end
    if #ships == 0 then return self:finish("its ships are gone") end
    if not player or not Registry:hasEntity(player) then return self:finish("nobody to catch") end
    if lure.stage == "sprung" then
        if DockingSystem:phaseOf(player) then return self:finish("the player is in port") end
        return self:press(lure, player, ships, now)
    end
    -- An order given or taken since by someone else ends it.
    if not bait or not underOrder(lure, bait) then return self:finish("the bait is gone") end
    local at, place = spotOf(lure), EntityPosition.Get(bait)
    local close = EntityPosition.Get(player):distance(place) <= units(self.springM)
    if lure.stage == "gather" then
        if place:distance(at) <= units(self.springM) / 2 then
            self:startCalling(lure, bait, now)
        elseif now - lure.since > self.gatherS then
            self:finish("the bait never got there")
        end
    elseif close and not DockingSystem:phaseOf(player) then
        self:spring(lure, player, now)
    elseif now - lure.since > self.callS then
        self:finish("nobody came")
    elseif now >= lure.callAt then
        self:call(lure, bait, now)
    end
end

---A hit on one of the lure's ships: from the player, the trap is sprung; from anyone else, it is over,
---and they fight or run as they would.
---@param victim Entity
---@param attacker Entity|nil
function LureSystem:onHit(victim, attacker)
    local lure = self.lure
    if not lure or not attacker or lure.stage == "sprung" then return end
    local ship = DamageEvents:rootOf(victim)
    if not ship then return end
    local own = ship.id == lure.bait
    for _, other in ipairs(lure.wing) do own = own or other.ship == ship.id end
    if not own then return end
    local player, by = PlayerManager():getShip(), SelfDefenceSystem.launcherOf(attacker)
    if player and by and by.id == player.id and lure.stage == "call" then
        self:spring(lure, player, MarketplaceSystem:now())
    else
        self:finish("someone found it")
    end
end

---@param e EventData
function LureSystem:onPreSim(e)
    local dt = e:deltaTime()
    if dt <= 0 then return end
    self.untilTick, self.untilLook = self.untilTick - dt, self.untilLook - dt
    if self.untilTick > 0 then return end
    self.untilTick = self.tickS
    local now = MarketplaceSystem:now()
    if self.lure then return self:update(self.lure, now) end
    if self.untilLook > 0 then return end
    self.untilLook = self.lookS
    self:consider(now)
end

return LureSystem()

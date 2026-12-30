local Registry = require("Core.ECS.Registry")
local Config = require("Config.Economy.ConvoyConfig")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local SaveTypes = require("Core.Save.SaveTypes")
local CivOrder = require("Shared.History.Civ.OrderProcess")
local PhysicsComponents = require("Modules.Physics.Components")
local Economy = require("Modules.Economy.Components")
local Convoys = require("Modules.Convoys.Components")
local ConvoyMarkets = require("Modules.Convoys.Managers.ConvoyMarkets")
local ConvoyShips = require("Modules.Convoys.Managers.ConvoyShips")
local ConvoyRaiders = require("Modules.Convoys.Managers.ConvoyRaiders")
local AgentCommands = require("Modules.Economy.Managers.AgentCommands")
local AccountManager = require("Modules.Economy.Managers.AccountManager")
local InventoryManager = require("Modules.Economy.Managers.InventoryManager")
local MarketplaceSystem = require("Modules.Economy.Systems.MarketplaceSystem")
local DockingSystem = require("Modules.Docking.Systems.DockingSystem")
local FactionManager = require("Modules.Factions.Managers.FactionManager")
local GateManager = require("Modules.Travel.Managers.GateManager")
local WorldEvents = require("Shared.Helpers.WorldEvents")
local CargoList = require("Shared.Helpers.CargoList")
local QuickProfiler = require("Shared.Tools.QuickProfiler")

-- Design: doc/script/convoys.md

local function liveHistory() return require("Modules.Strategy.Systems.LiveHistorySystem") end
local function spawner() return require("Modules.Spawning.Systems.SpawnerSystem") end

---Factions' trade convoys between the system the player is in and the ones its gates lead to. A convoy
---(`Convoy`) buys real goods at one end, flies them under guard to the gate, sells them at the other end
---and comes home with what it bought there. In the player's system it is ships on direct orders
---(`ConvoyMemberComponent`, `AgentCommands`); between systems, and at an end the history runs, it is a
---record of plain data that trades with the history's market. It goes through these stages:
---
--- - **load**: each cargo ship calls at a station and buys what the plan gives it;
--- - **gather**: they meet off the leading ship's station;
--- - **outbound**: they fly to the gate side by side, their guards with them, and close up there;
--- - **crossing**: the escorts are paid, and the ships go through one by one;
--- - **transit**: a record on its way;
--- - **trading**: a record at a system the history runs, until `at`;
--- - **inbound**: out of the gate, to the stations;
--- - **unload**: each cargo ship sells what it brought, at up to `maxStops` stations.
---
---Runs every `tickS` economy seconds at PreSim.
---@class ConvoySystem
---@overload fun(self: ConvoySystem): ConvoySystem class internal
---@overload fun(): ConvoySystem class external
local ConvoySystem = Class("ConvoySystem", function(self)
    self.profiler = QuickProfiler("ConvoySystem", false, false)
    ---@type LimitTheoryRedux|nil
    self.game = nil
    self:clear()
    EventBus:subscribe(Event.PreSim, self, self.onPreSim)
    WorldEvents:subscribe("Surrendered", function(e) self:onSurrendered(e.ship) end)
    WorldEvents:subscribe("ShipLost", function(e) self:onShipLost(e) end)
end)

---@class Convoy
---@field key string
---@field faction integer The history's faction it belongs to
---@field home integer The system it set off from, and comes home to
---@field away integer The system it trades with
---@field back boolean Whether it is on its way home
---@field stage string
---@field since number When the stage began (economy seconds)
---@field system integer The system it is in, or comes from (transit)
---@field to integer|nil The system it flies to
---@field at number|nil When it arrives (transit), or is done (trading)
---@field sold boolean|nil What it brought to the system it is in is sold
---@field purse number The credits it trades with; in its faction's account while it is in the scene
---@field value number What its cargo is worth where it goes
---@field danger number 0..1, of its route as it set off
---@field raid string|nil "gather", "strike" or "over"
---@field atGate number|nil When its leading ship got to the gate it leaves through
---@field point { x: number, y: number, z: number }|nil Where it gathers
---@field ships ConvoyShip[] Its ships that are not in the scene
---@field cargo { item: string, count: integer }[]|nil What it set off with last, by item name
---@field lost integer|nil Its ships destroyed so far
---@field killer integer|nil The history's faction that destroyed the last of them
---@field raiders boolean|nil Whether that was marauders

---Forgets every convoy: the game ends.
function ConvoySystem:clear()
    ---@type table<string, Convoy>
    self.convoys = {}
    self.made = 0
    ---@type number|nil When the next one may set off (`order`); nil for at once
    self.nextAt = nil
    self.lastTick = nil
end

---@param game LimitTheoryRedux
function ConvoySystem:setGame(game)
    self.game = game
end

-- The way there --------------------------------------------------------------------------------------

---@return integer|nil
function ConvoySystem:here()
    return self.game and self.game.galaxySystem
end

---The history's systems the player's system trades with: over links whose gates work.
---@return integer[]
function ConvoySystem:neighbours()
    local game, here, list = self.game, self:here(), {}
    local system = game and game.galaxy and here and game.galaxy.systems[here]
    if not system then return list end
    local gates = GateManager:gatesOf(game.galaxy, liveHistory():model())
    for _, there in ipairs(system.links or {}) do
        local gate = game.gates and game.gates[there]
        if gate and Registry:hasEntity(gate) and gates:crossable(here, there) then list[#list + 1] = there end
    end
    return list
end

---How dangerous the way between two systems is, 0 to 1: the lawlessness of the worse end
---(`CivOrderProcess.lawlessness`), and the danger the threat board sees between `from` and the gate.
---@param a integer
---@param b integer
---@param from Position|nil
---@param gate Position|nil
---@return number
function ConvoySystem:dangerOf(a, b, from, gate)
    local model = liveHistory():model()
    local danger = 0
    for _, id in ipairs({ a, b }) do
        local system = model and model.systems[id]
        if system then danger = math.max(danger, CivOrder.lawlessness(system)) end
    end
    if from and gate then
        danger = danger + require("Modules.Factions.Systems.ThreatSystem"):dangerAlong(from, gate) / Config.threatFull
    end
    return math.min(1, danger)
end

---A setting given as { calm, most dangerous } for a danger, rounded to a whole number.
---@param range number[]
---@param danger number
---@return integer
local function byDanger(range, danger)
    return math.floor(range[1] + (range[2] - range[1]) * danger + 0.5)
end

---@param metres number
---@return number
local function units(metres) return ScaleConfig:toGameUnits(metres, "starSystem") end

---The point ships fly to at the gate to a system, and how near it counts as there.
---@param toward integer
---@return Position|nil, number|nil
function ConvoySystem:gatePoint(toward)
    local gate = self.game.gates and self.game.gates[toward]
    if not gate or not Registry:hasEntity(gate) then return nil end
    local _, radius = GateManager:mouthOf(gate)
    return GateManager:pointOnAxis(gate, 2), math.max(3 * radius, units(1500))
end

---Where ships gather by a station, on the side toward a place.
---@param station Entity
---@param toward Position
---@return { x: number, y: number, z: number }
local function pointOff(station, toward)
    local body = station:get(PhysicsComponents.RigidBody):getRigidBody()
    local p = body:getPos()
    local dx, dy, dz = toward.x - p.x, toward.y - p.y, toward.z - p.z
    local distance = math.max(math.sqrt(dx * dx + dy * dy + dz * dz), 1e-9)
    local out = (body:getBoundingRadius() + units(Config.gatherM)) / distance
    return { x = p.x + dx * out, y = p.y + dy * out, z = p.z + dz * out }
end

---A ship's own place at the gathering point: a row, so none flies into the next.
---@param convoy Convoy
---@param slot integer
---@return Position
local function placeAt(convoy, slot)
    local point = convoy.point
    return Position(point.x, point.y + units(Config.placeM) * (slot - 1), point.z)
end

-- Its faction ----------------------------------------------------------------------------------------

---The live faction of a convoy here, made to visit when it holds nothing in the system. Nil when it is
---gone.
---@param convoy Convoy
---@return SpawnedFaction|nil
function ConvoySystem:entryOf(convoy)
    local entry
    for _, known in ipairs(spawner():getFactions()) do
        if known.history == convoy.faction then entry = known end
    end
    entry = entry or require("Modules.Factions.Systems.WarFrontSystem"):entryOf(convoy.faction)
    return entry and entry.leader and Registry:hasEntity(entry.leader) and entry or nil
end

---Whether a faction of the history sends convoys: it lives, is no pirate realm and is not the player's (the player
---sends their own ships, `Seeder`).
---@param model CivModel
---@param id integer|nil
---@return boolean
local function trades(model, id)
    local faction = id and model.factions[id]
    return faction ~= nil and faction.alive ~= false and not faction.player and not CivOrder.isFreehold(faction)
end

---@param convoy Convoy
---@param stage string
---@param now number
function ConvoySystem:go(convoy, stage, now)
    convoy.stage, convoy.since = stage, now
    Log.Debug("[Convoys] %s: %s", convoy.key, stage)
end

-- Setting off ----------------------------------------------------------------------------------------

---@param fields table What the convoy starts with
---@return Convoy
function ConvoySystem:add(fields)
    self.made = self.made + 1
    fields.key = "convoy-" .. self.made
    fields.back, fields.purse, fields.value = false, fields.purse or 0, fields.value or 0
    fields.ships = fields.ships or {}
    self.convoys[fields.key] = fields
    return fields
end

---The faction's own ships free for a convoy: `kinds` in order, none on an order, a project or a fight, or in its
---war fleet.
---@param entry SpawnedFaction
---@param kinds string[]
---@param laden boolean Whether one that carries something will do
---@return Entity[] free
---@return integer all How many of those kinds it has
local function freeShips(entry, kinds, laden)
    local Reputation = require("Modules.Factions.Managers.Reputation")
    local AdmiralSystem = require("Modules.Factions.Systems.AdmiralSystem")
    local free, all = {}, 0
    for _, kind in ipairs(kinds) do
        for _, spawned in ipairs(spawner():getAgents()) do
            local ship = spawned.entity
            if spawned.kind == kind and Registry:hasEntity(ship) and FactionManager:factionOf(ship) == entry.entity then
                all = all + 1
                local agent = ConvoyShips.agentOf(ship)
                local combat = ship:get(require("Modules.Factions.Components").CombatAgent)
                if agent and not agent.command and not agent.projectId and not ship:get(Convoys.Member)
                    and not (combat and combat.target) and not Reputation:isPlayers(ship)
                    and not AdmiralSystem:leads(ship)
                    and (laden or #ConvoyShips.cargoOf(ship) == 0) then
                    free[#free + 1] = ship
                end
            end
        end
    end
    return free, all
end

---Sends a convoy of a faction here to a neighbouring system: its own free cargo ships and fighters, when
---there is a cargo worth it. Nil when there is none.
---@param faction integer
---@param entry SpawnedFaction
---@param away integer
---@param now number
---@return Convoy|nil
function ConvoySystem:sendOut(faction, entry, away, now)
    local model, gate = liveHistory():model(), self:gatePoint(away)
    if not gate then return nil end
    local danger = self:dangerOf(self:here(), away)
    local free, all = freeShips(entry, Config.cargoKinds, false)
    local count = math.min(#free, all - Config.keepHome, byDanger(Config.cargoShips, danger))
    if count < Config.cargoShips[1] then return nil end
    local holds, room = {}, 0
    for i = 1, count do
        holds[i] = InventoryManager:getFreeMass(free[i]:get(Economy.Inventory))
        room = room + holds[i]
    end
    local purse = math.min(Config.purseMost, AccountManager:balanceOf(entry.leader) * Config.purseShare)
    local lines, value = ConvoyMarkets.plan(ConvoyMarkets.offersHere(entry.entity),
        ConvoyMarkets.wantsOf(model, away), room, purse)
    if value < Config.minValue then return nil end
    local shares, laden = ConvoyMarkets.share(lines, holds), 0
    for i, share in ipairs(shares) do
        -- A ship too large for its station's ports stays home.
        local station = share[1] and Registry:alive(share[1].station)
        if station and not DockingSystem:canTake(free[i], station) then shares[i] = {} end
        if #shares[i] > 0 then laden = laden + 1 end
    end
    if laden < Config.cargoShips[1] then return nil end

    local here = self:here()
    local convoy = self:add({ faction = faction, home = here, away = away, system = here, to = away, purse = purse,
        value = value, danger = danger })
    local first
    for i = 1, count do
        if #shares[i] > 0 then
            local member = free[i]:add(Convoys.Member(convoy.key, "cargo", i))
            member.lines, member.station, member.underWay = shares[i], shares[i][1].station, true
            first = first or Registry:alive(member.station)
        end
    end
    if first then
        convoy.danger = self:dangerOf(here, away, ConvoyShips.at(first), gate)
        convoy.point = pointOff(first, gate)
    end
    local fighters = freeShips(entry, { Config.guardKind }, true)
    local spare = math.floor(#fighters * (1 - Config.keepFighters) + 0.5)
    local guards = math.min(byDanger(Config.guards, convoy.danger), spare)
    for i = 1, guards do fighters[i]:add(Convoys.Member(convoy.key, "guard", i)) end
    self:go(convoy, "load", now)
    self:hire(convoy, entry, byDanger(Config.guards, convoy.danger) - guards)
    Log.Info("[Convoys] %s gathers for system %d: %d cargo ships, %d guards, worth %d, danger %.2f", convoy.key, away,
        #ConvoyShips.membersOf(convoy.key, "cargo"), guards, math.floor(value), convoy.danger)
    return convoy
end

---Has the owner of a neighbouring system send a convoy here: ships of its own, their cargo out of that
---system's stock. Nil when there is no cargo worth it.
---@param from integer
---@param now number
---@return Convoy|nil
function ConvoySystem:sendIn(from, now)
    local model, here = liveHistory():model(), self:here()
    local system = model.systems[from]
    local faction = system.owner
    if not trades(model, faction) then return nil end
    -- Its live faction here tells which stations trade with it.
    local entry = self:entryOf({ faction = faction })
    if not entry then return nil end
    local danger = self:dangerOf(from, here)
    local ships, holds, room = {}, {}, 0
    for i = 1, byDanger(Config.cargoShips, danger) do
        local kind = (i == 1 and (system.stations or 0) >= Config.freighterStations) and "Freighter" or "Hauler"
        ships[i] = { kind = kind, role = "cargo", cargo = {} }
        holds[i] = ConvoyShips.holdOf(kind)
        room = room + holds[i]
    end
    local purse = math.floor(math.min(Config.purseMost, (system.credits or 0) * Config.purseShare))
    local lines, value = ConvoyMarkets.plan(ConvoyMarkets.offersOf(model, from),
        ConvoyMarkets.wantsHere(entry.entity), room, purse * (1 - Config.purseKept))
    if value < Config.minValue then return nil end
    for i = 1, byDanger(Config.guards, danger) do
        ships[#ships + 1] = { kind = Config.guardKind, role = "guard", cargo = {} }
    end
    system.credits = system.credits - purse
    local convoy = self:add({ faction = faction, home = from, away = here, system = from, to = here, purse = purse,
        danger = danger, ships = ships })
    self:buyFar(convoy, lines)
    if convoy.value < Config.minValue / 2 then
        -- The stock had less than it seemed: what was bought goes back, and none sets off.
        self:sellFar(convoy)
        system.credits = system.credits + convoy.purse
        self.convoys[convoy.key] = nil
        return nil
    end
    self:depart(convoy, now + Config.jumpS, now)
    Log.Info("[Convoys] %s comes from system %d: %d ships, worth %d, danger %.2f", convoy.key, from, #ships,
        math.floor(value), danger)
    return convoy
end

---How many convoys are in the player's system, or on their way to it or from it.
---@return integer
function ConvoySystem:count()
    local n = 0
    for _ in pairs(self.convoys) do n = n + 1 end
    return n
end

---How many convoys trade with the system the player is in or out of it: in it, or on their way to or from it.
---@return integer
function ConvoySystem:countHere()
    local here, n = self:here(), 0
    for _, convoy in pairs(self.convoys) do
        if convoy.home == here or convoy.away == here then n = n + 1 end
    end
    return n
end

---The convoys, by key in the order they set off.
---@return Convoy[]
function ConvoySystem:all()
    local list = {}
    for _, convoy in pairs(self.convoys) do list[#list + 1] = convoy end
    table.sort(list, function(a, b)
        if a.since ~= b.since then return a.since < b.since end
        return a.key < b.key
    end)
    return list
end

---The ships out of the scene that belong to convoys of system `home`: through a gate, or trading at the
---other end. They are still their faction's there, as they come back.
---@param home integer|nil
---@return { faction: integer, kind: string }[]
function ConvoySystem:shipsAway(home)
    local out = {}
    for _, convoy in ipairs(self:all()) do
        if convoy.home == home then
            for _, ship in ipairs(convoy.ships) do out[#out + 1] = { faction = convoy.faction, kind = ship.kind } end
        end
    end
    return out
end

---A faction's order to send a trade convoy between the player's system and one next to it: how every convoy starts,
---whoever gives it. It takes a working gate, no war between the two ends, ships and a cargo worth it, and a while
---since the last one set off: sooner after one on a dangerous way.
---@param faction integer
---@param from integer The system it sets off from
---@param to integer
---@return "applied"|"skipped"|"failed" status, string why
function ConvoySystem:order(faction, from, to)
    local model, now = liveHistory():model(), MarketplaceSystem:now()
    if self:countHere() >= Config.maxHere then return "skipped", "enough of them under way" end
    if self.nextAt and now < self.nextAt then return "skipped", "one set off lately" end
    local out = from == self:here()
    local other, open = out and to or from, false
    for _, there in ipairs(self:neighbours()) do open = open or there == other end
    if not open then return "failed", "no gate there works" end
    local holder = model.systems[to].owner
    if not trades(model, faction) or not holder or (holder ~= faction and model:atWar(faction, holder)) then
        return "failed", "it doesn't trade there"
    end
    local convoy
    if out then
        local entry = liveHistory().liveOf[faction]
        if not entry or entry.visiting then return "skipped", "not here" end
        convoy = self:sendOut(faction, entry, to, now)
    elseif model.systems[from].owner == faction then
        convoy = self:sendIn(from, now)
    end
    if not convoy then return "failed", "no ships or no cargo for it" end
    self.nextAt = now + byDanger({ Config.calmEveryS, Config.lawlessEveryS }, convoy.danger)
    return "applied", convoy.key
end

-- Escorts --------------------------------------------------------------------------------------------

---Posts escort contracts for a convoy's cargo ships (Escort projects): `hireLeast` at least, `wanted` as far
---as it has ships to escort. Any captain, or the player, may take one; the player hears of them when they
---stand well enough with its faction to.
---@param convoy Convoy
---@param entry SpawnedFaction
---@param wanted integer
function ConvoySystem:hire(convoy, entry, wanted)
    local ProjectManager = require("Modules.Projects.Managers.ProjectManager")
    local ProjectDefs = require("Shared.Definitions.ProjectDefs")
    local cargo = ConvoyShips.membersOf(convoy.key, "cargo")
    local pay = convoy.value * Config.hireShare * (1 + convoy.danger)
    pay = math.floor(math.min(Config.hirePay[2], math.max(Config.hirePay[1], pay)))
    local open = false
    for i = 1, math.min(#cargo, math.max(Config.hireLeast, wanted)) do
        local ship = cargo[i].ship
        local project = ProjectManager:create({ kind = "Escort", ownerId = entry.leader.id, budget = pay,
            takers = ProjectDefs.Takers.Anyone, target = { ward = ship.id, duration = Config.hireS },
            failIf = { "Gone", entity = ship.id } })
        -- An owner with nothing to pay with hires no one.
        if project and ProjectManager:dataOf(project).escrow <= 0 then
            ProjectManager:finish(project, "cancelled")
        elseif project then
            local contract = ProjectManager:dataOf(project).contract or { kind = "escort" }
            open = open or require("Modules.Factions.Managers.Reputation"):mayOffer(contract, entry.leader)
        end
    end
    if open and not convoy.back then
        require("Modules.Player.Managers.PlayerFaction"):notify("convoy", "ESCORTS WANTED",
            entry.entity:get(require("Modules.Factions.Components").Faction):getName(),
            string.format("A trade convoy pays %d credits for an escort. The contract is on the job board.", pay))
    end
end

---Ends the escort's work on one of a convoy's ships. The contract of the player who escorts it ends with nothing
---paid when it didn't arrive.
---@param ship Entity
---@param member ConvoyMemberComponent
---@param arrived boolean
local function endEscort(ship, member, arrived)
    local PlayerContracts = require("Modules.Player.Managers.PlayerContracts")
    local taken = not arrived and PlayerContracts:current()
    if taken and taken.wardId == ship.id then PlayerContracts:abandon() end
    member.underWay, member.arrived = false, arrived
end

---Ends the escorts' work on a convoy: done, each is paid (the projects end as their ships are no longer on
---the way); not done, the contracts end with nothing paid.
---@param convoy Convoy
---@param arrived boolean
function ConvoySystem:endEscorts(convoy, arrived)
    for _, m in ipairs(ConvoyShips.membersOf(convoy.key, "cargo")) do endEscort(m.ship, m.member, arrived) end
end

---A ship that gave up is out of its convoy, whatever becomes of it: it keeps the order it surrendered with
---(`SurrenderSystem`), and the others go on without it.
---@param ship Entity
function ConvoySystem:onSurrendered(ship)
    local member = ship:get(Convoys.Member)
    if not member then return end
    if member.role == "cargo" then endEscort(ship, member, false) end
    ship:remove(Convoys.Member)
    Log.Info("[Convoys] %s: a %s gave up and is out of it", member.convoy, member.role)
end

---@param e table
function ConvoySystem:onShipLost(e)
    local member = e.ship:get(Convoys.Member)
    local convoy = member and member.role ~= "raider" and self.convoys[member.convoy]
    if not convoy then return end
    local by = e.record.killerFaction
    convoy.lost = (convoy.lost or 0) + 1
    convoy.killer = by and liveHistory().factionOf[by.id] or nil
    convoy.raiders = by and FactionManager:isMarauders(by) or nil
end

---Tells that a convoy is no more.
---@param convoy Convoy
---@param outcome "home"|"lost"|"broken"
function ConvoySystem:ended(convoy, outcome)
    local cargo = {}
    for _, line in ipairs(convoy.cargo or {}) do
        local item = SaveTypes.itemId(line.item)
        if item then cargo[#cargo + 1] = { item = item, count = line.count } end
    end
    WorldEvents:report("ConvoyEnded", { key = convoy.key, faction = convoy.faction, home = convoy.home, away = convoy.away,
        outcome = outcome, traded = convoy.back, lost = convoy.lost or 0, killer = convoy.killer,
        raiders = convoy.raiders or false, cargo = cargo })
end

-- In the scene ---------------------------------------------------------------------------------------

---Buys what a docked ship is to buy at its station, as far as the convoy's purse goes.
---@param convoy Convoy
---@param ship Entity
---@param member ConvoyMemberComponent
---@param station Entity
function ConvoySystem:load(convoy, ship, member, station)
    for _, line in ipairs(member.lines or {}) do
        local most = math.max(1, math.ceil(line.price * (1 + Config.priceSlack)))
        local count = math.min(line.count, math.floor(convoy.purse / most))
        local bought, spent = MarketplaceSystem:buyNow(station, ship, line.item, count, most)
        convoy.purse = convoy.purse - spent
        if bought > 0 then
            Log.Debug("[Convoys] %s: %s loads %d of item %d for %d", convoy.key, tostring(ship), bought, line.item,
                spent)
        end
    end
    member.lines, member.station, member.done = nil, nil, true
end

---Sells what a docked ship brought at its station, and picks the next to call at for the rest.
---@param convoy Convoy
---@param faction Entity
---@param ship Entity
---@param member ConvoyMemberComponent
---@param station Entity
function ConvoySystem:unload(convoy, faction, ship, member, station)
    for _, c in ipairs(ConvoyShips.cargoOf(ship)) do
        local quote = MarketplaceSystem:quote(station, c.item)
        if quote.bestBid then
            local least = math.max(1, math.floor(quote.bestBid * (1 - Config.priceSlack)))
            local sold, earned = MarketplaceSystem:sellNow(station, ship, c.item, c.count, least)
            convoy.purse = convoy.purse + earned
            if sold > 0 then
                Log.Debug("[Convoys] %s: %s sells %d of item %d for %d", convoy.key, tostring(ship), sold, c.item,
                    earned)
            end
        end
    end
    member.stops = member.stops + 1
    member.station = nil
    local left = ConvoyShips.cargoOf(ship)
    local buyer = #left > 0 and member.stops < Config.maxStops and ConvoyMarkets.buyerOf(faction, left, function(other)
        return other.id ~= station.id and DockingSystem:canTake(ship, other)
    end)
    if buyer then
        member.station = buyer.id
        AgentCommands:issue(ship, ConvoyShips.agentOf(ship), "dock", buyer)
    else
        member.done = true
    end
end

---Has each cargo ship call at its station and trade there (`trade`), then wait at the gathering point.
---@param convoy Convoy
---@param cargo { ship: Entity, member: ConvoyMemberComponent }[]
---@param trade fun(ship: Entity, member: ConvoyMemberComponent, station: Entity)
---@return boolean done
function ConvoySystem:callAtStations(convoy, cargo, trade)
    local done = true
    for i, m in ipairs(cargo) do
        local ship, member = m.ship, m.member
        local agent = ConvoyShips.agentOf(ship)
        local wanted = Registry:alive(member.station)
        if not member.done and not wanted then member.done = true end
        if member.done then
            ConvoyShips.send(ship, placeAt(convoy, i))
        elseif agent then
            done = false
            local docking = ship:get(require("Modules.Docking.Components").Docking)
            if agent.command ~= "dock" then
                AgentCommands:issue(ship, agent, "dock", wanted)
            elseif agent.commandApplied and docking and docking:getPhase() == Enums.DockingPhase.Docked then
                -- Where it is docked: the station it was to call at, or the one that had a port free.
                local station = Registry:alive(docking:getStation())
                if station and station.id == agent.commandTargetId then trade(ship, member, station) end
            end
        else
            done = false
        end
    end
    return done
end

---Its guards fly with its cargo ships, each with one that is still in the convoy.
---@param cargo { ship: Entity }[]
---@param guards { ship: Entity }[]
local function guard(cargo, guards)
    for i, g in ipairs(guards) do
        local agent = ConvoyShips.agentOf(g.ship)
        local ward = agent and agent.command == "guard" and Registry:alive(agent.commandTargetId)
        if not (ward and ward:get(Convoys.Member)) then
            ConvoyShips.order(g.ship, "guard", cargo[(i - 1) % #cargo + 1].ship)
        end
    end
end

---Sends each cargo ship to its own place where they meet.
---@param convoy Convoy
---@param cargo { ship: Entity }[]
local function meet(convoy, cargo)
    for i, m in ipairs(cargo) do ConvoyShips.send(m.ship, placeAt(convoy, i)) end
end

---Flies the convoy to a place as one: the first cargo ship flies there, and the others are its wing, so they leave
---and arrive with it on the travel drive too.
---@param cargo { ship: Entity }[]
---@param place Position
local function flyTo(cargo, place)
    ConvoyShips.send(cargo[1].ship, place)
    for i = 2, #cargo do ConvoyShips.order(cargo[i].ship, "follow", cargo[1].ship) end
end

---Whether every ship is within `metres` of a place.
---@param members { ship: Entity }[]
---@param place Position
---@param metres number
---@return boolean
local function allNear(members, place, metres)
    for _, m in ipairs(members) do
        if ConvoyShips.metres(ConvoyShips.at(m.ship), place) > metres then return false end
    end
    return true
end

---Whether a cargo ship is among a convoy's records.
---@param convoy Convoy
---@return boolean
local function carries(convoy)
    for _, ship in ipairs(convoy.ships) do
        if ship.role == "cargo" then return true end
    end
    return false
end

---@alias ConvoyStage fun(self: ConvoySystem, convoy: Convoy, cargo: table, guards: table, entry: SpawnedFaction, now: number)

---The convoy's stages in the scene. Each is run every tick with its cargo ships (one at least), its guards
---and its live faction.
---@type table<string, ConvoyStage>
local STAGES = {}

function STAGES.load(self, convoy, cargo, guards, entry, now)
    guard(cargo, guards)
    local done = self:callAtStations(convoy, cargo, function(ship, member, station)
        self:load(convoy, ship, member, station)
    end)
    if not done and now - convoy.since < Config.loadMostS then return end
    self:go(convoy, "gather", now)
end

function STAGES.gather(self, convoy, cargo, guards, entry, now)
    guard(cargo, guards)
    meet(convoy, cargo)
    local reach = Config.gatheredM + Config.placeM * #cargo
    if not allNear(cargo, placeAt(convoy, 1), reach) and now - convoy.since < Config.gatherMostS then return end
    -- What it carries now, at the start prices: what raiders see. With nothing aboard there is no convoy.
    local worth = 0
    convoy.cargo = {}
    for _, m in ipairs(cargo) do
        for _, c in ipairs(ConvoyShips.cargoOf(m.ship)) do
            worth = worth + c.count * MarketplaceSystem:getStartPrice(c.item)
            CargoList.add(convoy.cargo, SaveTypes.itemKey(c.item), c.count)
        end
    end
    if worth <= 0 and not convoy.back then return self:finish(convoy, "nothing to carry", "broken") end
    convoy.value = worth
    self:go(convoy, "outbound", now)
end

---The raiders' part, for a convoy on its way between its stations and a gate.
---@param convoy Convoy
---@param cargo table
---@param guards table
---@param entry SpawnedFaction
---@param toward integer The system the gate leads to
function ConvoySystem:raiders(convoy, cargo, guards, entry, toward)
    local gate = self.game.gates[toward]
    if not convoy.raid and not (gate and Registry:hasEntity(gate)) then convoy.raid = "over" end
    if not convoy.raid then
        local _, radius = GateManager:mouthOf(gate)
        local ambush = GateManager:pointOnAxis(gate, units(Config.ambushM) / math.max(radius, 1e-9))
        convoy.raid = ConvoyRaiders.gather(convoy, entry.entity, #guards, ambush) and "gather" or "over"
    end
    if convoy.raid ~= "over" then ConvoyRaiders.step(convoy, cargo[1].ship, guards) end
end

function STAGES.outbound(self, convoy, cargo, guards, entry, now)
    local place, reach = self:gatePoint(convoy.to)
    if not place then return self:finish(convoy, "its gate is gone", "broken") end
    guard(cargo, guards)
    flyTo(cargo, place)
    self:raiders(convoy, cargo, guards, entry, convoy.to)
    if not convoy.atGate and ConvoyShips.at(cargo[1].ship):distance(place) <= reach then convoy.atGate = now end
    if convoy.atGate then
        -- One that a hit knocked out of the drive is some way behind it, and its guards may be in a fight.
        local near = allNear(cargo, place, Config.atGateM) and allNear(guards, place, Config.atGateM)
        if not near and now - convoy.atGate < Config.closeUpMostS then return end
        self:endEscorts(convoy, true)
        return self:go(convoy, "crossing", now)
    end
    if now - convoy.since > Config.flyMostS then self:finish(convoy, "it never got to the gate", "broken") end
end

function STAGES.crossing(self, convoy, cargo, guards, entry, now)
    local place = self:gatePoint(convoy.to)
    if not place then
        if not self:goOnCrossed(convoy, entry, now) then self:finish(convoy, "its gate is gone", "broken") end
        return
    end
    guard(cargo, guards)
    self:raiders(convoy, cargo, guards, entry, convoy.to)
    if now - convoy.since < Config.payOffS then return end
    -- One a tick: the cargo ships behind the leading one, the guards, and the leading one last.
    local line = {}
    for i = 2, #cargo do line[#line + 1] = cargo[i] end
    for _, g in ipairs(guards) do line[#line + 1] = g end
    local late = now - convoy.since > Config.crossMostS
    for _, m in ipairs(line) do
        if ConvoyShips.metres(ConvoyShips.at(m.ship), place) <= Config.atGateM then
            convoy.ships[#convoy.ships + 1] = ConvoyShips.take(m.ship)
            return
        end
    end
    if #line > 0 and not late then return end
    -- The rest never got here: they stay, on standing orders.
    for _, m in ipairs(line) do ConvoyShips.release(m.ship) end
    ConvoyRaiders.stop(convoy)
    self:leadCrosses(convoy, cargo[1].ship, entry)
    self:depart(convoy, now + Config.jumpS, now)
end

function STAGES.inbound(self, convoy, cargo, guards, entry, now)
    guard(cargo, guards)
    flyTo(cargo, placeAt(convoy, 1))
    self:raiders(convoy, cargo, guards, entry, convoy.system)
    local there = ConvoyShips.metres(ConvoyShips.at(cargo[1].ship), placeAt(convoy, 1)) <= Config.gatheredM
    if not there and now - convoy.since < Config.flyMostS then return end
    ConvoyRaiders.stop(convoy)
    self:endEscorts(convoy, there)
    convoy.system = self:here()
    self:go(convoy, "unload", now)
end

function STAGES.unload(self, convoy, cargo, guards, entry, now)
    guard(cargo, guards)
    local done = self:callAtStations(convoy, cargo, function(ship, member, station)
        self:unload(convoy, entry.entity, ship, member, station)
    end)
    if not done and now - convoy.since < Config.loadMostS then return end
    if convoy.back then return self:finish(convoy, "home", "home") end
    self:turnHome(convoy, cargo, entry, now)
end

---Every ship of a convoy that is still here crosses; its purse goes with it, out of its faction's account.
---@param convoy Convoy
---@param lead Entity|nil
---@param entry SpawnedFaction
function ConvoySystem:leadCrosses(convoy, lead, entry)
    local record = lead and ConvoyShips.take(lead)
    if record then table.insert(convoy.ships, 1, record) end
    local carried = math.floor(math.max(0, math.min(convoy.purse, AccountManager:balanceOf(entry.leader))))
    AccountManager:withdraw(AccountManager:accountOf(entry.leader), carried, "convoys")
    convoy.purse = carried
end

---The ships that have crossed go on without the ones still here, which stay on standing orders: the gate is
---gone, or the last cargo ship here is lost.
---@param convoy Convoy
---@param entry SpawnedFaction
---@param now number
---@return boolean done Not when no cargo ship has crossed
function ConvoySystem:goOnCrossed(convoy, entry, now)
    if not carries(convoy) then return false end
    ConvoyRaiders.stop(convoy)
    self:releaseShips(convoy)
    self:leadCrosses(convoy, nil, entry)
    self:depart(convoy, now + Config.jumpS, now)
    return true
end

---Has the ships of a convoy that sold here load for the way home: what the stations offer that its home
---pays more for.
---@param convoy Convoy
---@param cargo { ship: Entity, member: ConvoyMemberComponent }[]
---@param entry SpawnedFaction
---@param now number
function ConvoySystem:turnHome(convoy, cargo, entry, now)
    local holds, room = {}, 0
    for i, m in ipairs(cargo) do
        holds[i] = InventoryManager:getFreeMass(m.ship:get(Economy.Inventory))
        room = room + holds[i]
    end
    local lines, value = ConvoyMarkets.plan(ConvoyMarkets.offersHere(entry.entity),
        ConvoyMarkets.wantsOf(liveHistory():model(), convoy.home), room, math.max(0, convoy.purse))
    local shares = ConvoyMarkets.share(lines, holds)
    for i, m in ipairs(cargo) do
        local member = m.member
        member.lines, member.station = shares[i], shares[i][1] and shares[i][1].station or nil
        member.done, member.stops, member.underWay, member.arrived = member.station == nil, 0, true, false
    end
    convoy.back, convoy.to, convoy.value, convoy.raid, convoy.cargo = true, convoy.home, value, nil, nil
    self:go(convoy, "load", now)
    self:hire(convoy, entry, 1)
end

---Its cargo ships and guards in the scene go back to their own work.
---@param convoy Convoy
function ConvoySystem:releaseShips(convoy)
    for _, role in ipairs({ "cargo", "guard" }) do
        for _, m in ipairs(ConvoyShips.membersOf(convoy.key, role)) do ConvoyShips.release(m.ship) end
    end
end

---A convoy in the scene ends: its ships are its faction's again. Its purse is in the faction's account. Ships that
---crossed already are lost with it, which the log says.
---@param convoy Convoy
---@param why string
---@param outcome "home"|"lost"|"broken"
function ConvoySystem:finish(convoy, why, outcome)
    ConvoyRaiders.stop(convoy)
    self:endEscorts(convoy, false)
    self:releaseShips(convoy)
    self.convoys[convoy.key] = nil
    Log.Info("[Convoys] %s ends: %s%s", convoy.key, why,
        #convoy.ships > 0 and string.format(" (%d ships that had crossed are lost)", #convoy.ships) or "")
    self:ended(convoy, outcome)
end

-- Between systems ------------------------------------------------------------------------------------

---Sends a convoy's record on its way to the system it flies to.
---@param convoy Convoy
---@param arrives number
---@param now number
function ConvoySystem:depart(convoy, arrives, now)
    convoy.at, convoy.sold, convoy.raid, convoy.point, convoy.atGate = arrives, nil, nil, nil, nil
    self:go(convoy, "transit", now)
end

---Buys a plan's lines out of the stock of the system a record is at, into its ships' holds.
---@param convoy Convoy
---@param lines ConvoyLine[]
function ConvoySystem:buyFar(convoy, lines)
    local model = liveHistory():model()
    local ships, holds = {}, {}
    for _, ship in ipairs(convoy.ships) do
        if ship.role == "cargo" then
            ships[#ships + 1] = ship
            holds[#holds + 1] = ConvoyShips.roomOf(ship)
        end
    end
    convoy.value = 0
    for i, share in ipairs(ConvoyMarkets.share(lines, holds)) do
        for _, line in ipairs(share) do
            local most = math.max(line.price * (1 + Config.drift), 1e-6)
            local count = math.min(line.count, math.floor(convoy.purse / most))
            local moved, credits = ConvoyMarkets.trade(model, convoy.system, line.item, -count)
            if moved < 0 then
                convoy.purse = convoy.purse - credits
                convoy.value = convoy.value - moved * MarketplaceSystem:getStartPrice(line.item)
                table.insert(ships[i].cargo, { item = SaveTypes.itemKey(line.item), count = -moved })
            end
        end
    end
    convoy.cargo = {}
    for _, ship in ipairs(ships) do
        for _, c in ipairs(ship.cargo) do CargoList.add(convoy.cargo, c.item, c.count) end
    end
end

---Sells what a record's ships carry into the stock of the system it is at. What it can't pay for stays
---aboard.
---@param convoy Convoy
function ConvoySystem:sellFar(convoy)
    local model = liveHistory():model()
    for _, ship in ipairs(convoy.ships) do
        local left = {}
        for _, c in ipairs(ship.cargo) do
            local item = SaveTypes.itemId(c.item)
            local moved, credits = 0, 0
            if item then moved, credits = ConvoyMarkets.trade(model, convoy.system, item, c.count) end
            convoy.purse = convoy.purse + credits
            if moved < c.count then left[#left + 1] = { item = c.item, count = c.count - moved } end
        end
        ship.cargo = left
    end
end

---A record ends: its credits are its home system's, and what it still carries is lost with it, which the log
---names.
---@param convoy Convoy
---@param why string
---@param outcome "home"|"broken"
function ConvoySystem:endFar(convoy, why, outcome)
    local home = liveHistory():model().systems[convoy.home]
    if home then home.credits = (home.credits or 0) + convoy.purse end
    local units = 0
    for _, ship in ipairs(convoy.ships) do
        for _, c in ipairs(ship.cargo) do units = units + c.count end
    end
    self.convoys[convoy.key] = nil
    Log.Info("[Convoys] %s ends, %s: %d credits to system %d, %d units unsold", convoy.key, why,
        math.floor(convoy.purse), convoy.home, units)
    self:ended(convoy, outcome)
end

---A record that has traded for its time at a system the history runs: at home it ends, its purse the
---system's; elsewhere it loads for the way home and leaves.
---@param convoy Convoy
---@param now number
function ConvoySystem:tradeFar(convoy, now)
    if not convoy.sold then self:sellFar(convoy) end
    local model = liveHistory():model()
    if convoy.system == convoy.home then
        if not convoy.back then
            -- It was still loading as the player left: the rest of its cargo is out of the stock here.
            self:buyFar(convoy, (ConvoyMarkets.plan(ConvoyMarkets.offersOf(model, convoy.home),
                ConvoyMarkets.wantsOf(model, convoy.away), self:roomOf(convoy), convoy.purse)))
            convoy.to = convoy.away
            return self:depart(convoy, now + Config.jumpS, now)
        end
        return self:endFar(convoy, "home", "home")
    end
    self:buyFar(convoy, (ConvoyMarkets.plan(ConvoyMarkets.offersOf(model, convoy.system),
        ConvoyMarkets.wantsOf(model, convoy.home), self:roomOf(convoy), convoy.purse)))
    convoy.back, convoy.to = true, convoy.home
    Log.Info("[Convoys] %s leaves system %d for home with cargo worth %d and %d credits", convoy.key, convoy.system,
        math.floor(convoy.value), math.floor(convoy.purse))
    self:depart(convoy, now + Config.jumpS, now)
end

---The mass a record's cargo ships can still take.
---@param convoy Convoy
---@return number
function ConvoySystem:roomOf(convoy)
    local mass = 0
    for _, ship in ipairs(convoy.ships) do
        if ship.role == "cargo" then mass = mass + ConvoyShips.roomOf(ship) end
    end
    return mass
end

---Puts a record's ships into the player's system: out of the gate it came through, or, for one that was
---trading here as the player came, by its station. One that had sold what it brought loads for the way home.
---@param convoy Convoy
---@param entry SpawnedFaction
---@param now number
function ConvoySystem:appear(convoy, entry, now)
    -- The cargo ships first, so the lowest slot leads.
    table.sort(convoy.ships, function(a, b)
        if a.role ~= b.role then return a.role == "cargo" end
        if a.kind ~= b.kind then return ConvoyShips.holdOf(a.kind) > ConvoyShips.holdOf(b.kind) end
        return (a.name or "") < (b.name or "")
    end)
    local gate = convoy.stage == "transit" and self.game.gates[convoy.system]
    local stations = ConvoyMarkets.stationsFor(entry.entity)
    local placeOf
    if gate and Registry:hasEntity(gate) then
        local mouth, radius, forward, right = GateManager:frameOf(gate)
        placeOf = function(slot)
            local along = Config.arriveRadii * radius + units(Config.placeM) * (#convoy.ships - slot)
            local side = (slot % 2 == 0 and 1 or -1) * units(Config.placeM) / 2
            return Position(mouth.x + forward.x * along + right.x * side, mouth.y + forward.y * along + right.y * side,
                mouth.z + forward.z * along + right.z * side)
        end
    else
        placeOf = function(slot) return spawner():besideStation(stations[1], slot) end
    end
    local ships = ConvoyShips.put(convoy.key, entry.leader, convoy.ships, placeOf)
    convoy.ships = {}
    AccountManager:deposit(AccountManager:accountOf(entry.leader), math.floor(convoy.purse), "convoys")

    local first
    for _, ship in ipairs(ships) do
        local member = ship:get(Convoys.Member)
        if member.role == "cargo" then
            local buyer = ConvoyMarkets.buyerOf(entry.entity, ConvoyShips.cargoOf(ship), function(station)
                return DockingSystem:canTake(ship, station)
            end)
            member.station, member.underWay = buyer and buyer.id or nil, true
            first = first or buyer
        end
    end
    local out = convoy.stage == "trading" and convoy.system == convoy.home and not convoy.back
    if out then convoy.to = convoy.away end
    local onward = convoy.stage == "trading" and convoy.system ~= convoy.home and convoy.sold
    local toward = out and convoy.away or onward and convoy.home
    convoy.point = pointOff(first or stations[1], toward and self:gatePoint(toward) or ConvoyShips.at(ships[1]))
    if convoy.stage == "transit" then
        self:go(convoy, "inbound", now)
    elseif onward then
        self:turnHome(convoy, ConvoyShips.membersOf(convoy.key, "cargo"), entry, now)
    else
        -- Its own system, with its cargo for the other one aboard already: off to the gate again.
        self:go(convoy, out and "gather" or "unload", now)
    end
    -- Turning home has hired already.
    if convoy.stage ~= "unload" and not onward then self:hire(convoy, entry, 1) end
    Log.Info("[Convoys] %s is in the system: %d ships", convoy.key, #ships)
    self:step(convoy, now)
end

---A record's step: on its way, or trading at a system the history runs.
---@param convoy Convoy
---@param now number
function ConvoySystem:stepRecord(convoy, now)
    local arrived = convoy.stage == "transit" and now >= convoy.at
    local place = convoy.stage == "transit" and convoy.to or convoy.system
    if place == self:here() and (arrived or convoy.stage == "trading") then
        local entry = self:entryOf(convoy)
        if not entry or #ConvoyMarkets.stationsFor(entry.entity) == 0 then
            -- No one here trades with it any more: it turns back.
            if convoy.back then return self:endFar(convoy, "no station here takes it in", "broken") end
            convoy.back, convoy.system, convoy.to = true, place, convoy.home
            return self:depart(convoy, now + Config.jumpS, now)
        end
        if ConvoyShips.ready(entry.leader, convoy.ships) then self:appear(convoy, entry, now) end
    elseif arrived then
        convoy.system, convoy.to, convoy.at = convoy.to, nil, now + Config.tradeS
        self:go(convoy, "trading", now)
    elseif convoy.stage == "trading" and now >= convoy.at then
        self:tradeFar(convoy, now)
    end
end

---The player leaves the system: the convoys in it go on as records. One that was about to jump the same way
---comes out just behind the player; so does one that had jumped just before.
---@param from integer
---@param to integer|nil
function ConvoySystem:leave(from, to)
    local now = MarketplaceSystem:now()
    self.nextAt, self.lastTick = nil, nil
    for _, convoy in ipairs(self:all()) do
        if STAGES[convoy.stage] then
            local cargo, guards = ConvoyShips.membersOf(convoy.key, "cargo"), ConvoyShips.membersOf(convoy.key, "guard")
            local entry, stage = self:entryOf(convoy), convoy.stage
            local place = convoy.to and self:gatePoint(convoy.to)
            local atGate = stage == "crossing" or (stage == "outbound" and place and #cargo > 0
                and ConvoyShips.metres(ConvoyShips.at(cargo[1].ship), place) <= 4 * Config.atGateM)
            ConvoyRaiders.stop(convoy)
            self:endEscorts(convoy, false)
            for _, list in ipairs({ cargo, guards }) do
                for _, m in ipairs(list) do convoy.ships[#convoy.ships + 1] = ConvoyShips.take(m.ship, true) end
            end
            if not entry or not carries(convoy) then
                -- Its purse is in its faction's account here, if that is still there.
                self.convoys[convoy.key] = nil
                Log.Info("[Convoys] %s ends as the player leaves: %s", convoy.key,
                    entry and "it has no cargo ships" or "its faction is gone")
                self:ended(convoy, entry and "lost" or "broken")
            else
                self:leadCrosses(convoy, nil, entry)
                if stage == "outbound" or stage == "crossing" then
                    local arrives = atGate and (convoy.to == to and Config.followS or Config.jumpS) or 2 * Config.jumpS
                    self:depart(convoy, now + arrives, now)
                else
                    -- Loading, or selling what it brought: it trades with the history's market now.
                    convoy.system, convoy.at = from, now + Config.tradeS
                    convoy.sold = (stage == "load" or stage == "gather") or nil
                    self:go(convoy, "trading", now)
                end
            end
        elseif convoy.stage == "transit" and convoy.system == from and convoy.to == to
            and now - convoy.since < Config.jumpS / 2 then
            convoy.at = math.min(convoy.at, now + Config.followS)
        end
    end
end

-- Running --------------------------------------------------------------------------------------------

---@param convoy Convoy
---@param now number
function ConvoySystem:step(convoy, now)
    local stage = STAGES[convoy.stage]
    if not stage then return self:stepRecord(convoy, now) end
    local cargo, guards = ConvoyShips.membersOf(convoy.key, "cargo"), ConvoyShips.membersOf(convoy.key, "guard")
    local entry = self:entryOf(convoy)
    if not entry then return self:finish(convoy, "its faction is gone", "broken") end
    if #cargo == 0 then
        -- The ones that crossed before the last here was lost go on.
        if convoy.stage == "crossing" and self:goOnCrossed(convoy, entry, now) then return end
        return self:finish(convoy, "its cargo ships are lost", "lost")
    end
    stage(self, convoy, cargo, guards, entry, now)
end

---@param now number
function ConvoySystem:tick(now)
    for _, convoy in ipairs(self:all()) do self:step(convoy, now) end
end

---@param e EventData
function ConvoySystem:onPreSim(e)
    local game = self.game
    if not game or not game.playerShip or (game.loadJob and not game.loadJob.done) then return end
    local now = MarketplaceSystem:now()
    if self.lastTick and now - self.lastTick < Config.tickS and now >= self.lastTick then return end
    -- The system's history and its factions are linked once its gates stand (`LiveHistorySystem:enter`).
    if not liveHistory():model() or liveHistory().system ~= self:here() then return end
    self.lastTick = now
    self.profiler:start()
    self:tick(now)
    self.profiler:stop()
end

return ConvoySystem()

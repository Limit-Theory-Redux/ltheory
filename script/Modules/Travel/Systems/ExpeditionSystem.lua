local Registry = require("Core.ECS.Registry")
local Economy = require("Modules.Economy.Components")
local Travel = require("Modules.Travel.Components")
local Formations = require("Modules.Formations.Components")
local FormationSystem = require("Modules.Formations.Systems.FormationSystem")
local PeopleManager = require("Modules.People.Managers.PeopleManager")
local GateManager = require("Modules.Travel.Managers.GateManager")
local GateMendSystem = require("Modules.Travel.Systems.GateMendSystem")
local WormholeDriveSystem = require("Modules.Travel.Systems.WormholeDriveSystem")
local MarketplaceSystem = require("Modules.Economy.Systems.MarketplaceSystem")
local PlayerCalls = require("Modules.Player.Managers.PlayerCalls")
local PlayerManager = require("Modules.Player.Managers.PlayerManager")
local EntityPosition = require("Shared.Helpers.EntityPosition")
local ExpeditionChoice = require("Shared.Strategy.ExpeditionChoice")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local Ways = require("Shared.History.Ways")
local WorldEvents = require("Shared.Helpers.WorldEvents")

-- Design: doc/script/travel-and-weather.md

---An expedition of a realm: to settle a system, to open a way, or both.
---@class Expedition
---@field id integer
---@field faction integer Of the history
---@field from integer The galaxy system it sets out from
---@field work SpreadWork What the history does once it is there (`CivSpreadProcess:carryOut`)
---@field was GateState What its way was before
---@field stage "charge"|"build"
---@field began number (`MarketplaceSystem:now()`)
---@field at number When its stage ends
---@field price number What it cost

---Realms that spread while the game runs, by the history's own work (`CivSpreadProcess:best`): each saves for its next
---one, and its leader looks every ten minutes whether there is the money, a need and a way (`ExpeditionChoice`). A
---ship charges at the edge of its system for as long as the way is hard, and jumps; at the far end an outpost is built
---and then the gates, which stand half built at both ends meanwhile. An expedition is a record, saved, that goes on
---wherever the player is; its ship is there to see, to guard or to shoot at, while it charges in the player's system.
---
---The player does the same with an expedition ship of their own (`ShipKindDefs`): `WormholeDriveSystem` opens the way,
---`arrived` is what the jump does to it, and `GateMendSystem` builds the gates. From a system with no way out a ship
---goes home by a slow jump to the nearest working gate (`homeward`), so nobody is stranded. Runs at PreSim, every few
---seconds.
---@class ExpeditionSystem
---@overload fun(self: ExpeditionSystem): ExpeditionSystem class internal
---@overload fun(): ExpeditionSystem class external
local ExpeditionSystem = Class("ExpeditionSystem", function(self)
    self.game = nil
    self:clear()
    EventBus:subscribe(Event.PreSim, self, self.onPreSim)
    WorldEvents:subscribe("Docked", function(e)
        local drive = WormholeDriveSystem:driveOf(e.ship)
        if drive then drive.isDamaged = nil end
    end)
end)

local TICK_S = 5

local function config() return Config.game.expeditions end
local function liveHistory() return require("Modules.Strategy.Systems.LiveHistorySystem") end
local function spawner() return require("Modules.Spawning.Systems.SpawnerSystem") end
local function farAssets() return require("Modules.Player.Managers.FarAssets") end
local function commands() return require("Modules.Economy.Managers.AgentCommands") end

---Forgets them all (the game ends).
function ExpeditionSystem:clear()
    ---@type Expedition[]
    self.list = {}
    self.made = 0
    ---@type table<integer, number> What each realm has saved for its next one, by the history's faction
    self.funds = {}
    ---@type table<integer, number> When each may try again
    self.nextAt = {}
    ---@type number|nil When the leaders look next
    self.lookAt = nil
    ---@type { to: integer, left: number }|nil The slow jump home the player's ship charges for
    self.home = nil
    ---@type table<integer, integer[]> The ships of the ones here, by their record's id
    self.ships = {}
    ---@type { gates: GalaxyGates, changes: integer, here: integer, to: integer|nil }|nil The way home last looked up
    self.wayHome = nil
    self.untilTick = 0
end

---@param game LimitTheoryRedux
function ExpeditionSystem:setGame(game)
    self.game = game
end

---Tells the player a line on the HUD.
local function tell(format, ...)
    require("UI.HmGui.Views.Gameplay.InGame"):noticef(format, ...)
end

---@param metres number
---@return number
local function units(metres) return ScaleConfig:toGameUnits(metres, "starSystem") end

---A generator of the next expedition's own.
---@return RNG
function ExpeditionSystem:rng()
    self.made = self.made + 1
    local galaxy = self.game and self.game.galaxy
    return RNG.Create((galaxy and galaxy.seed or 0) * 13 + self.made * 6007)
end

-- What realms do --------------------------------------------------------------------------------------

---The seconds a drive charges for a way as hard as `hard`.
---@param hard number
---@return number
function ExpeditionSystem.chargeFor(hard)
    return math.min(config().chargeMostS, math.max(config().chargeLeastS, config().chargeS * hard))
end

---The leaders look: each realm saves its income, and one that has enough, a need and a way sets out.
---@param model CivModel
---@param now number
function ExpeditionSystem:look(model, now)
    local spread = model.spread and model:process("spread")
    if not spread then return end
    local first, held = self.lookAt == nil, model:holdingsByFaction()
    self.lookAt = now + config().lookS
    for _, faction in ipairs(model:territory()) do
        local systems = held[faction.id] or {}
        local work = #systems > 0 and spread:best(model, faction, systems, config().stretch) or nil
        local price = work and ExpeditionChoice.price(work, model.rates.stationCost, config()) or 0
        if first and work then
            -- Somewhere on its way to what it had saved when the history ended: with nearly all of it, it is at it
            -- already.
            local share = self:rng():getUniform() * math.min(1, (faction.frontier or 0) / math.max(work.cost, 1))
            self.funds[faction.id] = share * price
            self.nextAt[faction.id] = now + self:rng():getUniform() * config().everyS
            if share >= config().underWay and self:mayWork(model, work) then
                self:begin(model, faction, work, price, now, true)
            end
        else
            local saved = (self.funds[faction.id] or 0) + ExpeditionChoice.income(#systems, config())
            self.funds[faction.id] = math.min(saved, config().fundMost * config().price)
            if work and self.funds[faction.id] >= price and now >= (self.nextAt[faction.id] or 0)
                and self:mayWork(model, work) then
                self:begin(model, faction, work, price, now, false)
            end
        end
    end
end

---Whether a way is free to be worked on: no one else is at it.
---@param model CivModel
---@param work SpreadWork
---@return boolean
function ExpeditionSystem:mayWork(model, work)
    local way = model.ways[work.way]
    if way.state == "building" or way.brought then return false end
    for _, expedition in ipairs(self.list) do
        if expedition.work.way == work.way or expedition.work.system == work.system then return false end
    end
    return true
end

---An expedition sets out, or is found half done as the game begins (`underWay`).
---@param model CivModel
---@param faction CivFaction
---@param work SpreadWork
---@param price number
---@param now number
---@param underWay boolean
---@return Expedition
function ExpeditionSystem:begin(model, faction, work, price, now, underWay)
    local way, rng = model.ways[work.way], self:rng()
    self.funds[faction.id] = math.max(0, (self.funds[faction.id] or 0) - price)
    self.nextAt[faction.id] = now + config().everyS
    local expedition = { id = self.made, faction = faction.id, from = way.a == work.system and way.b or way.a,
        work = work, was = way.state, stage = "charge", began = now, at = now, price = price }
    -- A way that works needs no drive: its builders go through the gate.
    if not Ways.works(way.state) then expedition.at = now + self.chargeFor(work.hard) end
    self.list[#self.list + 1] = expedition
    Log.Info("Expedition: %s sets out from system %d to %d, difficulty %.1f", faction.name, expedition.from,
        work.system, work.hard)
    if underWay then
        self:cross(model, expedition, now)
        expedition.at = now + (expedition.at - now) * rng:getUniform()
    elseif expedition.from == self.game.galaxySystem and expedition.at > now then
        tell("%s sends an expedition to %s", faction.name, farAssets():systemName(work.system))
        self:appear(expedition, now)
    end
    return expedition
end

---It is there, or its builders are: the work at the far end begins. The jump can scatter it, damage its drive or cost
---it cargo, which all take time to make good; it never costs everything.
---@param model CivModel
---@param expedition Expedition
---@param now number
function ExpeditionSystem:cross(model, expedition, now)
    local way, work, cfg = model.ways[expedition.work.way], expedition.work, config()
    local building = work.settles and cfg.outpostS or 0
    if not Ways.works(way.state) then
        local setback = ExpeditionChoice.setbacks(self:rng(), cfg)
        building = building + cfg.gateS * (way.state == "derelict" and Ways.rules(model).repair or 1)
            * (1 + setback.lost) + (setback.isScattered and cfg.gatherS or 0) + (setback.isDamaged and cfg.repairS or 0)
        way.size = way.size or 1
        way.by = way.by or { expedition.faction, expedition.faction }
        Ways.set(model, work.way, "building")
    end
    expedition.stage, expedition.at = "build", now + building
end

---The work is done: the history settles the system and opens the way.
---@param model CivModel
---@param expedition Expedition
function ExpeditionSystem:finish(model, expedition)
    local faction = model.factions[expedition.faction]
    model:process("spread"):carryOut(model, faction, expedition.work)
    Log.Info("Expedition: %s is done at system %d", faction.name, expedition.work.system)
end

---Whether an expedition still makes sense: its realm lives, and nobody else took the system.
---@param model CivModel
---@param expedition Expedition
---@return boolean
function ExpeditionSystem:goesOn(model, expedition)
    local faction, system = model.factions[expedition.faction], model.systems[expedition.work.system]
    return faction ~= nil and faction.alive and (not expedition.work.settles or not system.owner)
end

---It came to nothing: its way is as it was.
---@param model CivModel
---@param expedition Expedition
---@param why string
function ExpeditionSystem:fail(model, expedition, why)
    if model.ways[expedition.work.way].state == "building" then Ways.set(model, expedition.work.way, expedition.was) end
    Log.Info("Expedition: the one to system %d ends: %s", expedition.work.system, why)
end

---@param model CivModel
---@param expedition Expedition
---@param now number
---@return boolean over
function ExpeditionSystem:step(model, expedition, now)
    if not self:goesOn(model, expedition) then
        self:fail(model, expedition, "there is nothing left to do for it")
        self:takeOut(expedition)
        return true
    end
    if expedition.stage == "charge" then
        local opener = self:openerOf(expedition)
        if self.ships[expedition.id] and not opener then
            self.ships[expedition.id] = nil
            self:fail(model, expedition, "its ship was lost")
            if expedition.from == self.game.galaxySystem then
                tell("The expedition to %s is lost", farAssets():systemName(expedition.work.system))
            end
            return true
        end
        -- One that is there to see goes when its own drive is full (`departed`), or at last without that.
        if now >= expedition.at + (opener and config().lateS or 0) then
            self:takeOut(expedition)
            self:cross(model, expedition, now)
        end
        return false
    end
    if now < expedition.at then return false end
    self:finish(model, expedition)
    return true
end

-- Its ship in the scene -------------------------------------------------------------------------------

---@param expedition Expedition
---@return Entity|nil
function ExpeditionSystem:openerOf(expedition)
    local ids = self.ships[expedition.id]
    return ids and Registry:alive(ids[1]) or nil
end

---The ship and its guards wait at the edge of the player's system, its drive charging.
---@param expedition Expedition
---@param now number
function ExpeditionSystem:appear(expedition, now)
    local game, to = self.game, expedition.work.system
    local entry = require("Modules.Convoys.Systems.ConvoySystem"):entryOf(expedition)
    if not entry or not WormholeDriveSystem:isNextDoor(to) then return end
    local edge, inward = game:systemEdgeToward(to)
    local out = units(config().standM)
    local function place(i)
        local side = units(config().guardM) * math.ceil((i - 1) / 2) * (i % 2 == 0 and 1 or -1)
        return Position(edge.x + inward.x * out - inward.z * side, edge.y + inward.y * out,
            edge.z + inward.z * out + inward.x * side)
    end
    local ships = { spawner():spawnAgent({ kind = config().ship, position = place(1), owner = entry.leader }) }
    for i = 1, config().guards do
        ships[i + 1] = spawner():spawnAgent({ kind = config().guardKind, position = place(i + 1),
            owner = entry.leader })
    end
    spawner():startPending()
    local leader, ids = ships[1], {}
    local agent = PeopleManager:commandOf(leader, Economy.EconomyAgent)
    if agent and not commands():canTake(leader, "jump", to) then
        commands():issue(leader, agent, "jump", to)
        if WormholeDriveSystem:begin(leader, to) then
            leader:get(Travel.WormholeDrive).charge = math.max(0, now - expedition.began)
        end
    end
    -- An order takes a ship out of its wing: the guards join once it has it.
    local wing = commands():wingOf(leader)
    for i, ship in ipairs(ships) do
        ids[i] = ship.id
        if i > 1 then FormationSystem:join(wing, ship) end
    end
    self.ships[expedition.id] = ids
end

---Takes an expedition's ships out of the scene.
---@param expedition Expedition
function ExpeditionSystem:takeOut(expedition)
    local ids = self.ships[expedition.id]
    self.ships[expedition.id] = nil
    for _, id in ipairs(ids or {}) do
        for _, agent in ipairs(spawner():getAgents()) do
            if agent.entity.id == id and Registry:hasEntity(agent.entity) then
                local crew = PeopleManager:membersOf(agent.entity)
                require("Modules.Spawning.Managers.ShipRemoval").takeOut(spawner(), agent)
                for _, member in ipairs(crew) do
                    if Registry:hasEntity(member.person) then Registry:destroyEntity(member.person) end
                end
                break
            end
        end
    end
end

---A faction's ship is through its wormhole (`FarAssets:goOwn`): an expedition's goes on as its record.
---@param ship Entity
---@return boolean taken
function ExpeditionSystem:departed(ship)
    local model = liveHistory():model()
    for _, expedition in ipairs(self.list) do
        for i, id in ipairs(self.ships[expedition.id] or {}) do
            if id == ship.id and model then
                -- A guard waits for the ship it guards.
                if i == 1 then
                    self:takeOut(expedition)
                    self:cross(model, expedition, MarketplaceSystem:now())
                end
                return true
            end
        end
    end
    return false
end

---The player comes into a system, or a game is loaded: the expeditions that charge there are to be seen.
function ExpeditionSystem:enter()
    local now = MarketplaceSystem:now()
    self.ships, self.home = {}, nil
    for _, expedition in ipairs(self.list) do
        if expedition.stage == "charge" and expedition.from == self.game.galaxySystem and expedition.at > now then
            local found = self:findShips(expedition)
            if found then self.ships[expedition.id] = found else self:appear(expedition, now) end
        end
    end
end

---The ships of an expedition a saved game brought back: its realm's one that charges for the same system, and the
---guards in its wing.
---@param expedition Expedition
---@return integer[]|nil ids The expedition ship's first
function ExpeditionSystem:findShips(expedition)
    local entry = require("Modules.Convoys.Systems.ConvoySystem"):entryOf(expedition)
    for ship, drive in Registry:view(Travel.WormholeDrive) do
        local own = ship:get(Economy.Ownership)
        if entry and drive.to == expedition.work.system and own and own:getOwner() == entry.leader.id then
            local ids, wing = { ship.id }, FormationSystem:formationOf(ship)
            for _, id in ipairs(wing and wing:get(Formations.Formation):getMembers() or {}) do
                if id ~= ship.id and Registry:alive(id) then ids[#ids + 1] = id end
            end
            return ids
        end
    end
    return nil
end

-- What the player does --------------------------------------------------------------------------------

---Whether a ship that opened its own way from one system to another jumped into the dark: no gate stands there.
---@param ship Entity
---@param from integer
---@param to integer
---@return boolean
local function isBlind(ship, from, to)
    local drive, model = WormholeDriveSystem:driveOf(ship), liveHistory():model()
    return drive ~= nil and drive.isSlow == true and model ~= nil and model.spread ~= nil
        and not GateManager.gates:crossable(from, to)
end

---What the jump into the dark did to the player's ship, once it is out of it.
---@param ship Entity The one the player flies
---@param from integer
function ExpeditionSystem:arrived(ship, from)
    if isBlind(ship, from, self.game.galaxySystem) then self:suffer(ship, "you came out far off") end
end

---A ship the player sent goes on through its wormhole: what the jump does to it.
---@param ship Entity
---@param to integer
function ExpeditionSystem:sent(ship, to)
    if isBlind(ship, self.game.galaxySystem, to) then self:suffer(ship, nil) end
end

---@param ship Entity
---@param scattered string|nil The words for a ship that came out off its way; nil for one that isn't there to see
function ExpeditionSystem:suffer(ship, scattered)
    local setback, words = ExpeditionChoice.setbacks(self:rng(), config()), {}
    local drive = WormholeDriveSystem:driveOf(ship)
    ---@cast drive WormholeDriveComponent
    if setback.isScattered and scattered then
        words[#words + 1] = scattered
        self:scatter(ship)
    end
    if setback.isDamaged then
        drive.isDamaged = true
        words[#words + 1] = "the drive is damaged and charges slowly until the ship docks"
    end
    if setback.lost > 0 and self:loseCargo(ship, setback.lost) > 0 then
        words[#words + 1] = "part of the cargo is lost"
    end
    if #words > 0 then tell("A hard crossing: %s", table.concat(words, ", ")) end
end

---The ship came out off the way it meant to.
---@param ship Entity
function ExpeditionSystem:scatter(ship)
    local component = ship:get(require("Modules.Physics.Components").RigidBody)
    local body, rng = component:getRigidBody(), self:rng()
    local p, angle, d = body:getPos(), rng:getUniform() * 2 * math.pi, units(config().scatterM)
    local at = Position(p.x + math.cos(angle) * d, p.y + 0.2 * d * (rng:getUniform() - 0.5), p.z + math.sin(angle) * d)
    if not WormholeDriveSystem:tooNear(at) then body:setPos(at) end
end

---Takes a share of all a ship carries.
---@param ship Entity
---@param share number
---@return integer lost
function ExpeditionSystem:loseCargo(ship, share)
    local InventoryManager = require("Modules.Economy.Managers.InventoryManager")
    local hold, lost = ship:get(Economy.Inventory), 0
    local items = {}
    for item in pairs(hold and hold:getInventory() or {}) do items[#items + 1] = item end
    for _, item in ipairs(items) do
        local count = math.floor(InventoryManager:count(hold, item) * share)
        if count > 0 and InventoryManager:remove(hold, item, count) then lost = lost + count end
    end
    return lost
end

---Looks for the nearest system with a working gate from one without any way out.
---@param galaxy GalaxyGraph
---@param gates GalaxyGates
---@param here integer
---@return integer|nil
local function nearestGate(galaxy, gates, here)
    for _, gate in ipairs(gates.bySystem[here] or {}) do
        if gates.works(gate) then return nil end
    end
    local seen, queue, head = { [here] = true }, { here }, 1
    while queue[head] do
        for _, id in ipairs(galaxy.systems[queue[head]].links) do
            if not seen[id] then
                seen[id] = true
                for _, gate in ipairs(gates.bySystem[id] or {}) do
                    if gates.works(gate) and not gate.isNatural then return id end
                end
                queue[#queue + 1] = id
            end
        end
        head = head + 1
    end
    return nil
end

---The nearest system with a working gate, for a ship in one without any way out; nil where there is a way. Looked up
---again only when the galaxy's gates or the player's system changed.
---@return integer|nil
function ExpeditionSystem:beacon()
    local game, gates, last = self.game, GateManager.gates, self.wayHome
    local here = game and game.galaxySystem
    if not here or not gates then return nil end
    if not last or last.gates ~= gates or last.changes ~= gates.changes or last.here ~= here then
        last = { gates = gates, changes = gates.changes, here = here, to = nearestGate(game.galaxy, gates, here) }
        self.wayHome = last
    end
    return last.to
end

---The player's ships near them come along on the jump home.
---@param ship Entity
function ExpeditionSystem:gather(ship)
    local at, reach = EntityPosition.Get(ship), units(Config.game.wormholeDrive.fleetM)
    local player = PlayerManager:getPlayer()
    for _, agent in ipairs(spawner():getAgents()) do
        local other = agent.entity
        local own = Registry:hasEntity(other) and other.id ~= ship.id and other:get(Economy.Ownership)
        local captain = own and player and own:getOwner() == player.id
            and PeopleManager:commandOf(other, Economy.EconomyAgent)
        if captain and EntityPosition.Get(other):distance(at) <= reach
            and not (captain.command == "follow" and captain.commandTargetId == ship.id)
            and not commands():canTake(other, "follow", ship) then
            commands():issue(other, captain, "follow", ship)
        end
    end
end

---The slow jump home goes on.
---@param ship Entity
---@param dt number
function ExpeditionSystem:homeward(ship, dt)
    local home = self.home
    if not home then return end
    local why = WormholeDriveSystem:tooNear(EntityPosition.Get(ship))
        or require("Modules.Docking.Systems.DockingSystem"):phaseOf(ship) and "the ship is in a port"
    if why then
        self.home = nil
        return tell("The jump home breaks off: %s", why)
    end
    home.left = home.left - dt
    if home.left > 0 then return end
    self:gather(ship)
    self.home = nil
    local ok, no = self.game:switchSystem(home.to, "drive")
    if not ok then tell("The jump home fails: %s", no) end
end

---Offers the slow jump home where there is no way out, shows how long it charges, and breaks it off.
---@param ship Entity
---@return PlayerCall|nil
local function homeCall(ship)
    local self = ExpeditionSystem
    if self.home then
        local left = math.ceil(self.home.left)
        return { id = "stopHome", text = "Jump to " .. farAssets():systemName(self.home.to),
            value = string.format("%d:%02d", math.floor(left / 60), left % 60), verb = "break off",
            run = function() self.home = nil return true end }
    end
    if WormholeDriveSystem:isBusy(ship) then return nil end
    local to = self:beacon()
    if not to then return nil end
    return { id = "jumpHome", text = "No way out of here: jump to " .. farAssets():systemName(to),
        value = string.format("%d min", config().homeS / 60), verb = "charge the drive",
        run = function()
            local why = WormholeDriveSystem:tooNear(EntityPosition.Get(ship))
            if why then tell("Can't charge for the jump: %s", why) return true end
            self.home = { to = to, left = config().homeS }
            return true
        end }
end

-- Running ---------------------------------------------------------------------------------------------

---@param e EventData
function ExpeditionSystem:onPreSim(e)
    local game = self.game
    if not game or not game.galaxy or not game.playerShip or not Registry:hasEntity(game.playerShip)
        or (game.loadJob and not game.loadJob.done) then return end
    if self.home then self:homeward(game.playerShip, e:deltaTime()) end
    self.untilTick = self.untilTick - e:deltaTime()
    if self.untilTick > 0 then return end
    self.untilTick = TICK_S
    local model, now = liveHistory():model(), MarketplaceSystem:now()
    -- (The history's own year has the model while it runs.)
    if not model or not model.spread or liveHistory():yearUnderWay() then return end
    GateMendSystem:tick(model, now)
    for i = #self.list, 1, -1 do
        if self:step(model, self.list[i], now) then table.remove(self.list, i) end
    end
    if not self.lookAt or now >= self.lookAt then self:look(model, now) end
end

ExpeditionSystem = ExpeditionSystem()
PlayerCalls:addSource(30, homeCall)

return ExpeditionSystem

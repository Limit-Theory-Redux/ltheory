local Registry = require("Core.ECS.Registry")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local StrategyConfig = require("Config.Economy.StrategyConfig")
local Economy = require("Modules.Economy.Components")
local FactionManager = require("Modules.Factions.Managers.FactionManager")
local InventoryManager = require("Modules.Economy.Managers.InventoryManager")
local MarketplaceSystem = require("Modules.Economy.Systems.MarketplaceSystem")
local SpawnerSystem = require("Modules.Spawning.Systems.SpawnerSystem")
local EntityPosition = require("Shared.Helpers.EntityPosition")
local WorldEvents = require("Shared.Helpers.WorldEvents")
local DamageEvents = require("Shared.Helpers.DamageEvents")
local FrameScheduler = require("Shared.Tools.FrameScheduler")
local ConstructionSites = require("Modules.Construction.Managers.ConstructionSites")
local Seeder = require("Shared.History.Seeder")
local LiveLegends = require("Shared.History.LiveLegends")
local Signals = require("Shared.Strategy.Signals")
local Mind = require("Shared.Strategy.Mind")
local LiveMarket = require("Shared.Strategy.LiveMarket")
local StartPrices = require("Shared.Economy.StartPrices")
local StationEconomies = require("Shared.Definitions.StationEconomyDefs")

-- What a ship of a kind counts for in the history's fleet: its hull's worth in solo hulls (`HullClasses`).
local function hullsOf(kind)
    return require("Shared.Economy.HullClasses"):weightOf(kind)
end

local function playerRealm() return require("Modules.Diplomacy.Managers.PlayerRealm") end
local function homeFleets() return require("Modules.Factions.Systems.HomeFleetSystem") end

-- Design: doc/script/strategy.md

---The live history: the history (`Shared/History`, `CivModel`) keeps running while the game is
---played, as the one record of every system, and the system the player is in is linked to it both
---ways.
--- - **Into the history.** The live system's facts are emitted as they happen (ships and stations
---   destroyed, by whom; trade; crimes and raids; marauders cleared; the player's kills, from
---   `WorldEvents`) into counters (`Signals`), and
---   each tick (`StrategyConfig.tickS` of simulated time) they, with the live factions' stations and
---   ships, go into the model (`Mind`): the live game is the authority on what exists in its system.
--- - **The history runs.** Every process steps by the tick's part of a year (`StrategyConfig.yearS`),
---   spread over frames; every system the player is not in is the model's
---   alone, so thousands of them cost what its processes cost.
--- - **Back into the live game.** What a year decided for the live system becomes directives, applied
---   here (`apply`): a station founded, ships ordered, a war front's strike, a war or a peace between
---   the factions present.
--- - **Leaving and coming back.** Leaving writes the system's last facts in; coming back seeds it from
---   the history as it is now (`Genesis:seedSystem`).
---@class LiveHistorySystem
local LiveHistorySystem = Class("LiveHistorySystem", function(self)
    self.config = StrategyConfig
    -- Test and debug overrides of the clock.
    local tickS, yearS = tonumber(os.getenv("LTHEORY_STRATEGY_TICK_S")), tonumber(os.getenv("LTHEORY_STRATEGY_YEAR_S"))
    if tickS or yearS then
        local cfg = {}
        for k, v in pairs(StrategyConfig) do cfg[k] = v end
        cfg.tickS, cfg.yearS = tickS or cfg.tickS, yearS or cfg.yearS
        self.config = cfg
    end
    self:clear()
    EventBus:subscribe(Event.PreSim, self, self.onPreSim)
    WorldEvents:subscribe("ShipLost", function(e) self:onShipLost(e) end)
    WorldEvents:subscribe("StationLost", function(e) self:onStationLost(e) end)
    WorldEvents:subscribe("StationBuilt", function(e) self:onStationBuilt(e) end)
    WorldEvents:subscribe("Traded", function(e) self:onTraded(e) end)
    WorldEvents:subscribe("Offence", function(e) self:onOffence(e) end)
    DamageEvents:subscribe(function(victim, attacker) self:onHit(victim, attacker) end)
end)

---Forgets the game (it ended, or another starts): the link's clock and state, and the system.
function LiveHistorySystem:clear()
    self.game = nil
    self.system = nil
    self.signals = Signals()
    -- Saved (`Modules/Strategy/Save.lua`): the years carried to the next tick, the ticks run, and the
    -- simulated seconds since the last.
    self.state = { grown = {}, ticks = 0 }
    self.elapsed = 0
    -- Ships lost since the last tick, a station counting as enough for an early one (`onPreSim`).
    self.losses = 0
    self.task = nil
    ---@type table<integer, integer> Live faction entity id -> history faction id
    self.factionOf = {}
    ---@type table<integer, SpawnedFaction> History faction id -> its live faction here
    self.liveOf = {}
    ---@type table<integer, integer> A station's last attacker, by station id, since the last tick
    self.lastHit = {}
    ---@type table<integer, number[]> Where each history faction lost most of its ships since the last
    ---tick (`LiveLegends.mark`)
    self.lossAt = {}
    ---@type { kind: string, faction: integer, target: integer|nil, count: integer|nil, year: integer, status: string, why: string|nil, reason: string }[]
    self.directives = {}
    self.lastTickYears = 0
end

---The history's model, or nil without one.
---@return CivModel|nil
function LiveHistorySystem:model()
    local last = require("Modules.History.Managers.Genesis").last
    return last and last.model or nil
end

---Links the system the game is in (after its stations and ships are made): its live factions to the
---history's, by the factions the history seeded it with.
---@param game table The game state (`LimitTheoryRedux`)
function LiveHistorySystem:enter(game)
    self.game = game
    self.system = nil
    self.factionOf, self.liveOf, self.lastHit, self.lossAt = {}, {}, {}, {}
    local model = self:model()
    local last = require("Modules.History.Managers.Genesis").last
    local id = game.galaxySystem or (last and last.taken and last.taken.system and last.taken.system.id)
    if not model or not id or not model.systems[id] then return end
    self.system = id
    for _, entry in ipairs(SpawnerSystem:getFactions()) do
        if entry.history and model.factions[entry.history] then
            self.factionOf[entry.entity.id] = entry.history
            self.liveOf[entry.history] = entry
        end
    end
    -- What each faction was seeded with, to tell live counts in the history's terms.
    self.seeded = {}
    self.shipWorth = 1 / math.max(last.taken and last.taken.shipsPerShip or 1, 1e-6)
    for _, t in ipairs(last.taken and last.taken.factions or {}) do
        local ships = (t.haulers or 0) + (t.miners or 0) + (t.fighters or 0)
        for kind, count in pairs(t.bigShips or {}) do ships = ships + count * hullsOf(kind) end
        for _, w in ipairs(t.warships or {}) do ships = ships + w.count * hullsOf(w.kind) end
        self.seeded[t.faction.id] = {
            heldStations = t.heldStations or t.stations, heldFleet = t.heldFleet or 0,
            seededStations = t.stations, seededShips = ships,
        }
    end
    Log.Info("LiveHistory: linked %s (history system %d, year %d) with %d factions",
        model.systems[id].name or "?", id, math.floor(model.year), self:linkedCount())
    model:process("strategy").live = id
    playerRealm().link()
    require("Modules.Factions.Systems.OfficerSystem"):onLinked()
end

---@return integer
function LiveHistorySystem:linkedCount()
    local n = 0
    for _ in pairs(self.liveOf) do n = n + 1 end
    return n
end

---Writes the live system's last facts into the history and lets it go (a jump out): it is the model's
---alone from then on.
function LiveHistorySystem:leave()
    local model = self:model()
    if self.system and model then
        require("Modules.Factions.Systems.OfficerSystem"):onLeaving()
        if not self:yearUnderWay() then self:tick(0) end
        model:process("strategy").live = nil
        model:process("homefleet"):left(model, self.system)
    end
    self.system = nil
    self.state.market = nil
    self.factionOf, self.liveOf, self.lastHit, self.lossAt = {}, {}, {}, {}
end

-- Facts ------------------------------------------------------------------------------------------

---The history faction id of an entity's faction, 0 for none or one the history does not know.
---@param entity Entity|nil
---@return integer
function LiveHistorySystem:historyFaction(entity)
    if not entity then return 0 end
    local faction = FactionManager:factionOf(entity)
    return faction and self.factionOf[faction.id] or 0
end

---@param e table
function LiveHistorySystem:onShipLost(e)
    if not self.system then return end
    local r = e.record or {}
    local victim = r.faction and self.factionOf[r.faction.id] or 0
    local killer = r.killerFaction and self.factionOf[r.killerFaction.id] or 0
    self.signals:emit("combat.shipLost", victim, killer, self.system)
    if r.killer then self:cleared(r.faction, r.killerFaction, killer, 1) end
    if victim > 0 then
        self.losses = self.losses + 1
        if Registry:hasEntity(e.ship) then
            local p = EntityPosition.Get(e.ship)
            self.lossAt[victim] = LiveLegends.mark(self.lossAt[victim], p.x, p.y, p.z, 1, self:lossReach())
        end
    end
    local player = self.game and self.game.playerShip
    local byPlayer = player ~= nil and r.killer ~= nil and r.killer.id == player.id
    if victim > 0 and (byPlayer or (killer > 0 and self:model():atWar(victim, killer))) then
        self.signals:emit(homeFleets():has(e.ship) and "war.homeShipLost" or "war.shipLost", victim, self.system, nil,
            hullsOf(r.kind))
    end
    if player and r.killer and r.killer.id == player.id and victim > 0 then
        self.signals:emit("player.shipKill", victim, self.system)
    end
    if victim > 0 and r.killerFaction and FactionManager:isMarauders(r.killerFaction) then
        local worth = 0
        for itemId, count in pairs(r.cargo or {}) do worth = worth + count * StartPrices:of(itemId) end
        self.signals:emit("economy.raided", self.system, nil, nil, worth)
    end
end

---Whether a station is the player's own.
---@param station Entity
---@return boolean
local function isPlayersOwn(station)
    return require("Modules.Factions.Managers.Reputation"):isPlayers(station)
end

---A station the player built is an event of its system's history; what the history's factions build it knows itself.
---@param e table
function LiveHistorySystem:onStationBuilt(e)
    if not self.system or e.extension or not isPlayersOwn(e.station) then return end
    local realm = require("Modules.Factions.Managers.TerritoryManager"):governorOf(e.station)
    self.signals:emit("player.stationBuilt", realm and self.factionOf[realm.id] or 0, self.system)
end

---@param victim Entity
---@param attacker Entity|nil
function LiveHistorySystem:onHit(victim, attacker)
    if self.system and attacker and victim:get(Economy.Marketplace) then self.lastHit[victim.id] = attacker.id end
end

---@param e table
function LiveHistorySystem:onStationLost(e)
    if not self.system then return end
    local victim = e.faction and self.factionOf[e.faction.id] or 0
    local attackerId = self.lastHit[e.station.id]
    local attacker = attackerId and Registry:getEntityById(attackerId)
    local killer = attacker and Registry:hasEntity(attacker) and self:historyFaction(attacker) or 0
    self.signals:emit("combat.stationLost", victim, killer, self.system)
    if isPlayersOwn(e.station) then self.signals:emit("player.stationLost", killer, self.system) end
    if attacker then
        self:cleared(e.faction, Registry:hasEntity(attacker) and FactionManager:factionOf(attacker) or nil, killer,
            self.config.denWorth)
    end
    if victim > 0 then self.losses = self.losses + self.config.urgentLosses end
    local player = self.game and self.game.playerShip
    if player and attackerId == player.id and victim > 0 then self.signals:emit("player.stationKill", victim, self.system) end
end

---Marauders destroyed by anyone but marauders clear the system of raiders.
---@param victims Entity|nil The faction that lost a ship or a station
---@param killers Entity|nil The faction of who destroyed it (the player may have none)
---@param killer integer Its history id
---@param worth number In raiders
function LiveHistorySystem:cleared(victims, killers, killer, worth)
    if FactionManager:isMarauders(victims) and not FactionManager:isMarauders(killers) then
        self.signals:emit("law.cleared", killer, self.system, nil, worth)
    end
end

---A witnessed crime went into the books. A theft is a raid's, which counts as one (`onRaid`).
---@param e table
function LiveHistorySystem:onOffence(e)
    if not self.system or e.crime == "theft" then return end
    self.signals:emit("law.offence", e.realm and self.factionOf[e.realm.id] or 0, self.system)
end

---A raider took cargo from a ship (`LawSystem:onRaid`), seen or not.
---@param victim Entity
function LiveHistorySystem:onRaid(victim)
    if self.system then self.signals:emit("law.raid", self:historyFaction(victim), self.system) end
end

---@param e table
function LiveHistorySystem:onTraded(e)
    if not self.system then return end
    local value = (e.units or 0) * (e.price or 0)
    if value <= 0 then return end
    local seller = self:historyFaction(e.seller)
    if seller > 0 then self.signals:emit("economy.traded", seller, self.system, nil, value) end
    local buyer = self:historyFaction(e.buyer)
    if buyer > 0 then self.signals:emit("economy.traded", buyer, self.system, nil, value) end
    if seller > 0 and buyer > 0 and seller ~= buyer then
        self.signals:emit("economy.between", seller, buyer, nil, value)
    end
end

-- The tick -----------------------------------------------------------------------------------------

---@param e EventData
function LiveHistorySystem:onPreSim(e)
    if not self.game or not self:model() then return end
    self.elapsed = self.elapsed + e:deltaTime()
    local config = self.config
    local due = self.losses >= config.urgentLosses and math.min(config.urgentTickS, config.tickS) or config.tickS
    if self.elapsed >= due and not self:yearUnderWay() then
        local seconds = self.elapsed
        self.elapsed = 0
        self:tick(seconds)
    end
end

---What the live system's factions have there now, in history faction order.
---@return StrategyLiveFaction[]
function LiveHistorySystem:sample()
    local live = {}
    if not self.system then return live end
    local ships, home = {}, homeFleets():count()
    for _, ship in ipairs(SpawnerSystem:getAgents()) do
        local entity = ship.entity
        if Registry:hasEntity(entity) then
            local own = entity:get(Economy.Ownership)
            local owner = own and Registry:getEntityById(own:getOwner())
            local faction = owner and Registry:hasEntity(owner) and FactionManager:factionOf(owner)
            local id = faction and self.factionOf[faction.id]
            -- A ship counts for the hulls it took: a bulk freighter for ten haulers
            if id and not homeFleets():has(entity) then ships[id] = (ships[id] or 0) + hullsOf(ship.kind) end
        end
    end
    -- The ones away with a convoy from here are not lost: they come back.
    for _, away in ipairs(require("Modules.Convoys.Systems.ConvoySystem"):shipsAway(self.system)) do
        ships[away.faction] = (ships[away.faction] or 0) + hullsOf(away.kind)
    end
    local ids = {}
    for id in pairs(self.liveOf) do ids[#ids + 1] = id end
    table.sort(ids)
    for _, id in ipairs(ids) do
        local entry = self.liveOf[id]
        local stations = 0
        for _, station in ipairs(entry.stations) do
            if Registry:hasEntity(station) then stations = stations + 1 end
        end
        local seeded = self.seeded and self.seeded[id] or {}
        live[#live + 1] = { faction = id, stations = stations, ships = ships[id] or 0, home = home[id],
            heldStations = seeded.heldStations, heldFleet = seeded.heldFleet,
            seededStations = seeded.seededStations, seededShips = seeded.seededShips, shipWorth = self.shipWorth }
    end
    return live
end

---How well stocked the system's stations are with each good, or nil in a system with none that makes anything.
---@return table<integer, number>|nil
function LiveHistorySystem:sampleMarket()
    if not self.system then return nil end
    local stations, cycles, resupplyS = {}, nil, nil
    for _, station in ipairs(SpawnerSystem:getStations()) do
        local entity = station.entity
        local production = Registry:hasEntity(entity) and entity:get(Economy.Production)
        local maker = production and entity:get(Economy.MarketMaker)
        local inventory = production and entity:get(Economy.Inventory)
        if maker and inventory then
            cycles, resupplyS = cycles or maker:getStockCycles(), resupplyS or maker:getResupplyS()
            stations[#stations + 1] = { lines = production:getLines(),
                stock = function(itemId)
                    return InventoryManager:count(inventory, itemId)
                        + MarketplaceSystem:goodsHeldBy(entity, entity, itemId)
                end }
        end
    end
    return #stations > 0 and LiveMarket.fills(stations, cycles, resupplyS) or nil
end

---History ships a live hull of a faction here stands for.
---@param id integer The history's faction id
---@return number
function LiveHistorySystem:shipRatio(id)
    local seeded = self.seeded and self.seeded[id] or {}
    return Mind.shipRatio({ heldFleet = seeded.heldFleet, seededShips = seeded.seededShips,
        shipWorth = self.shipWorth })
end

---Whether a year of the history runs as a task now (one that is done is gone).
---@return boolean
function LiveHistorySystem:yearUnderWay()
    if self.task and self.task:isDone() then self.task = nil end
    return self.task ~= nil
end

---How far apart ships are lost in one place, in game units.
---@return number
function LiveHistorySystem:lossReach()
    return ScaleConfig:toGameUnits(self.config.battleReachM, "starSystem")
end

---What the history calls the player: the faction they founded; nil without one.
local function playerName()
    local PlayerFaction = require("Modules.Player.Managers.PlayerFaction")
    local faction = PlayerFaction:get()
    return faction and faction:get(require("Modules.Factions.Components").Faction):getName() or nil
end

---A tick over `seconds` of simulated time: the snapshot is taken now; the history's part runs as a
---task (a year spread over frames), and its decisions are applied when it ends.
---@param seconds number
function LiveHistorySystem:tick(seconds)
    local model = self:model()
    if not model then return end
    local snapshot = {
        system = self.system, live = self:sample(), market = self:sampleMarket(), signals = self.signals:fold(),
        years = seconds / self.config.yearS, who = playerName(), played = self.game and self.game.playTime, lossAt = self.lossAt,
        lossReach = self:lossReach(),
        routes = require("Modules.Convoys.Systems.ConvoySystem"):neighbours(), player = playerRealm().facts(),
    }
    self.lastHit, self.lossAt, self.losses = {}, {}, 0
    self.lastTickYears = snapshot.years
    -- What passed since the last tick is in the step now (`Accords.now`).
    if model.accords then model.accords.ahead = 0 end
    local run = function(pause)
        local clock = os.clock()
        local decisions = Mind.tick(model, self.state, snapshot, self.config, pause)
        self.lastTickMs = (os.clock() - clock) * 1000
        playerRealm().link()
        return decisions
    end
    -- Spread over frames (the market over every system, a year when one is due); a tick of no time
    -- (leaving a system) at once.
    if snapshot.years > 0 then
        local system = self.system
        local task
        task = FrameScheduler:spawn("history year", function()
            local decisions = run(function() FrameScheduler:checkpoint() end)
            -- Still the current year: a year from a game since ended (`clear`) leaves the next one's alone
            if self.task ~= task then return end
            self.task = nil
            -- Still the same system: else the decisions are the history's alone (it applied them).
            if self.system == system then self:apply(decisions) end
        end)
        self.task = task
    else
        self:apply(run(nil))
    end
end

-- Directives ---------------------------------------------------------------------------------------

---Applies a tick's decisions for the live system, at most `directivesPerTick`; the rest are dropped
---(the history decides again next year).
---@param decisions StrategyDecision[]
function LiveHistorySystem:apply(decisions)
    local applied, system = 0, self.system
    for _, d in ipairs(decisions) do
        -- (An effect may take several frames, and the player leave meanwhile: the rest is another system's.)
        if self.system ~= system then return end
        local status, why
        if applied >= self.config.directivesPerTick then
            status, why = "dropped", "too many this tick"
        else
            local effect = self["effect_" .. d.kind]
            if effect then
                status, why = effect(self, d)
            else
                status, why = "skipped", "no effector"
            end
            if status == "applied" then applied = applied + 1 end
        end
        local record = { kind = d.kind, faction = d.faction, target = d.target, count = d.count, year = d.year,
            status = status, why = why, reason = d.reason }
        self.directives[#self.directives + 1] = record
        if #self.directives > 64 then table.remove(self.directives, 1) end
        Log.Info("LiveHistory: %s for faction %d%s (%s): %s%s", d.kind, d.faction, d.target and (" against " .. d.target) or "",
            d.reason, status, why and (", " .. why) or "")
    end
end

---A station founded beside one of its faction's, of a kind the faction already runs (one that makes what it is
---short of when it has such a kind), or, for a faction that can't pay for a whole one or may not build there, one of those stations'
---modules a size larger: built out of goods it buys (doc/script/construction.md).
---@param d StrategyDecision
function LiveHistorySystem:effect_expand(d)
    local entry = self.liveOf[d.faction]
    if not entry then return "skipped", "not here" end
    local own = {}
    for _, s in ipairs(SpawnerSystem:getStations()) do
        local ownership = Registry:hasEntity(s.entity) and s.entity:get(Economy.Ownership)
        if ownership and ownership:getOwner() == entry.leader.id then own[#own + 1] = s end
    end
    if #own == 0 then return "skipped", "no station to build beside" end
    local homes, fit = own, {}
    for _, station in ipairs(d.good and own or {}) do
        if LiveMarket.makes(StationEconomies[station.kind].modules, d.good) then fit[#fit + 1] = station end
    end
    if #fit > 0 then own = fit end
    local model = own[(math.floor(d.year) % #own) + 1]
    -- Beside its first station with room for one.
    local home, position
    for _, station in ipairs(homes) do
        home, position = station.entity, ConstructionSites.placeBeside(station.entity, model.kind)
        if position then break end
    end
    local why = "no room"
    if position then
        local site
        site, why = ConstructionSites.found({ kind = model.kind, position = position, beside = home,
            owner = entry.leader })
        if site then return "applied", model.kind .. " founded" end
    end
    if why == "building already" or why == "gone" then return "skipped", why end
    for _, s in ipairs(own) do
        for _, line in ipairs(s.entity:get(Economy.Production):getLines()) do
            local site = ConstructionSites.expand({ station = s.entity, recipe = line.recipe, owner = entry.leader })
            if site then return "applied", s.name .. " grows" end
        end
    end
    return "failed", why
end

---Ships for the faction: one at war that holds no station here gets them through its front's gate (its
---fleet sent more); any other orders them at a shipyard (`BuildShip` projects), fighters at war, else haulers.
---@param d StrategyDecision
function LiveHistorySystem:effect_fleet(d)
    local entry = self.liveOf[d.faction]
    if not entry then return "skipped", "not here" end
    local model = self:model()
    if #entry.stations == 0 and (model.factions[d.faction].wars or 0) > 0 then
        local WarFrontSystem = require("Modules.Factions.Systems.WarFrontSystem")
        if not WarFrontSystem:reinforce(entry, d.count or 1) then return "skipped", "no way in" end
        return "applied", "through the gate"
    end
    local role = (model.factions[d.faction].wars or 0) > 0 and "Fighter" or "Hauler"
    local ProjectManager = require("Modules.Projects.Managers.ProjectManager")
    local made = 0
    local Methods = require("Modules.Projects.Managers.ProjectMethods")
    for _ = 1, math.min(d.count or 1, 3) do
        local budget = Methods.shipBudget(entry.leader.id, self.config.shipBudget)
        local project = budget and ProjectManager:create({ kind = "BuildShip", ownerId = entry.leader.id,
            fundFromOwner = true, budget = budget, target = { role = role },
            failIf = { "After", time = MarketplaceSystem:now() + 3600 } })
        if project then made = made + 1 end
    end
    if made == 0 then return "failed", "no project" end
    return "applied", string.format("%d %s", made, role)
end

---A war front's strike by the raider, through its gate, when it has a front here.
---@param d StrategyDecision
function LiveHistorySystem:effect_raid(d)
    local WarFrontSystem = require("Modules.Factions.Systems.WarFrontSystem")
    for _, front in ipairs(WarFrontSystem:getFronts()) do
        if front.enemy == d.faction then
            local came = WarFrontSystem:sendWave(front) or WarFrontSystem:callHelp(front.enemyEntry)
            if came then return "applied", "a strike through the gate" end
            return "skipped", "no ships next door"
        end
    end
    return "skipped", "no front"
end

---The two factions' relations here as the history has them now (`Seeder.disposition`).
---@param d StrategyDecision
function LiveHistorySystem:effect_war(d)
    local a, b = self.liveOf[d.faction], d.target and self.liveOf[d.target]
    if not a or not b then return "skipped", "not both here" end
    local disposition, baseline = Seeder.disposition(self:model(), d.faction, d.target)
    FactionManager:setBaseline(a.entity, b.entity, baseline)
    FactionManager:setRelation(a.entity, b.entity, disposition)
    return "applied", string.format("disposition %.2f", disposition)
end
LiveHistorySystem.effect_peace = LiveHistorySystem.effect_war

---A trade convoy between this system and the one next door, by its leader's order (`ConvoySystem:order`).
---@param d StrategyDecision
function LiveHistorySystem:effect_convoy(d)
    return require("Modules.Convoys.Systems.ConvoySystem"):order(d.faction, d.from, d.to)
end

return LiveHistorySystem()

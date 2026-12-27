local Registry = require("Core.ECS.Registry")
local Config = require("Config.Economy.LawlessnessConfig")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local Lawlessness = require("Shared.Law.Lawlessness")
local LawLedger = require("Shared.Law.LawLedger")
local Order = require("Shared.History.Civ.OrderProcess")
local EntityPosition = require("Shared.Helpers.EntityPosition")
local Economy = require("Modules.Economy.Components")
local Factions = require("Modules.Factions.Components")
local FactionManager = require("Modules.Factions.Managers.FactionManager")
local TerritoryManager = require("Modules.Factions.Managers.TerritoryManager")

-- Design: doc/script/law.md ("Live lawlessness")

---How lawless the live system is, at each of its stations, and how it starts from the history.
---
---- **Levels**: every `passS` one pass over the stations, a few a frame, reckons each one's level
---  (`Lawlessness.level`): the system's piracy times what its order leaves (the history's, as the live
---  game has moved it), raised by the threat at the station and the danger round it (`ThreatSystem`),
---  lowered by the patrols near it (one spatial query a station). Anything that weighs danger reads
---  `levelOf` a station, which is one table lookup.
---- **Entering a system** (`enter`): danger hotspots at its busiest gates and lanes, as its piracy
---  calls for (once a visit, not again after a load), and the books' first entries of the history's
---  pirate realms, wanted by the realms next to them.
---@class LawlessnessSystem
local LawlessnessSystem = Class("LawlessnessSystem", function(self)
    self.patrolRange = ScaleConfig:toGameUnits(Config.patrolM, "starSystem")
    self:clear()
    EventBus:subscribe(Event.PreSim, self, self.onPreSim)
end)

---Forgets the system (its scene goes).
function LawlessnessSystem:clear()
    ---@type table<integer, number> Station id -> its level at the last pass
    self.levels = {}
    -- The level the last pass came to, its stations' mean; nil before the first.
    ---@type number|nil
    self.mean = nil
    -- The pass under way: the stations it goes over, and what it has reckoned.
    ---@type Entity[]|nil
    self.passing = nil
    self.at, self.sum, self.counted = 0, 0, 0
    ---@type table<integer, number>
    self.next = {}
    ---@type number|nil When the last pass began
    self.lastPass = nil
    -- The history system whose hotspots were seeded on this visit (saved).
    ---@type integer|nil
    self.seeded = nil
end

local function liveHistory() return require("Modules.Strategy.Systems.LiveHistorySystem") end
local function threat() return require("Modules.Factions.Systems.ThreatSystem") end

---@return number Economy seconds
local function clock()
    return require("Modules.Economy.Systems.MarketplaceSystem"):now()
end

---The history's record of the live system, or nil.
---@return CivSystem|nil system, CivModel|nil model
function LawlessnessSystem:civ()
    local live = liveHistory()
    local model = live:model()
    return model and live.system and model.systems[live.system] or nil, model
end

---The live system's lawlessness by its order and piracy, before what happens near each station.
---@return number 0..1
function LawlessnessSystem:base()
    local system = self:civ()
    return system and Order.lawlessness(system) or Config.noHistory
end

---A station's lawlessness: as the last pass had it, or the system's before one has.
---@param station Entity
---@return number 0..1
function LawlessnessSystem:levelOf(station)
    return self.levels[station.id] or self:base()
end

---The live system's lawlessness: its stations' mean at the last pass.
---@return number 0..1
function LawlessnessSystem:systemLevel()
    return self.mean or self:base()
end

---The mean level of a list of stations (a faction's here), those gone left out; the system's for none.
---@param stations Entity[]
---@return number 0..1
function LawlessnessSystem:levelAmong(stations)
    local sum, count = 0, 0
    for _, station in ipairs(stations) do
        if Registry:hasEntity(station) then sum, count = sum + self:levelOf(station), count + 1 end
    end
    return count > 0 and sum / count or self:systemLevel()
end

-- The pass ---------------------------------------------------------------------------------------------

---Peaceful armed ships near a point that are no enemies of a faction, at most as many as count.
---@param at Position
---@param faction Entity|nil
---@return integer
function LawlessnessSystem:patrolsNear(at, faction)
    local count = 0
    local ContactIndex = require("Modules.Constructs.Systems.ContactIndex")
    ContactIndex:visit(at.x, at.y, at.z, self.patrolRange, function(row)
        if count >= Config.patrolsFull or row.destroyed then return end
        if not row.entity or not Registry:hasEntity(row.entity) then return end
        local combat = row.entity:get(Factions.CombatAgent)
        if not combat or combat:getTask() == Enums.CombatTask.Raid then return end
        local own = FactionManager:factionOf(row.entity)
        if own and not FactionManager:isMarauders(own) and not FactionManager:isHostile(own, faction) then
            count = count + 1
        end
    end)
    return count
end

---@param station Entity
---@param base number
---@return number
function LawlessnessSystem:reckon(station, base)
    local at = EntityPosition.Get(station)
    local Threat = threat()
    local danger = Threat:threatOf(station) + Threat:dangerAt(at)
    return Lawlessness.level(base, danger, self:patrolsNear(at, FactionManager:factionOf(station)))
end

---Takes the pass under way over its next `limit` stations, and ends it after the last.
---@param limit integer
function LawlessnessSystem:step(limit)
    local stations = self.passing
    if not stations then return end
    local base = self:base()
    for _ = 1, limit do
        self.at = self.at + 1
        local station = stations[self.at]
        if not station then
            self.levels, self.next, self.passing = self.next, {}, nil
            self.mean = self.counted > 0 and self.sum / self.counted or base
            return
        end
        if Registry:hasEntity(station) then
            local level = self:reckon(station, base)
            self.next[station.id] = level
            self.sum, self.counted = self.sum + level, self.counted + 1
        end
    end
end

---Starts a pass over the system's stations.
function LawlessnessSystem:begin()
    self.lastPass = clock()
    self.passing, self.at, self.sum, self.counted, self.next = {}, 0, 0, 0, {}
    for station in Registry:view(Economy.Marketplace) do self.passing[#self.passing + 1] = station end
end

---A whole pass at once.
function LawlessnessSystem:pass()
    self:begin()
    self:step(#self.passing + 1)
end

---@param e EventData
function LawlessnessSystem:onPreSim(e)
    if e:deltaTime() <= 0 then return end
    if self.passing then return self:step(Config.stationsPerFrame) end
    local now = clock()
    -- A loaded world's clock may be behind the last one's: that is due too.
    if self.lastPass and now >= self.lastPass and now - self.lastPass < Config.passS then return end
    self:begin()
end

-- From the history ---------------------------------------------------------------------------------------

---The game is in a system whose stations, ships and gates are made, linked to the history's.
---@param game table The game state (`LimitTheoryRedux`)
function LawlessnessSystem:enter(game)
    local system, model = self:civ()
    if not system or not model then return end
    self:outlaw(model)
    if self.seeded ~= system.id then
        self.seeded = system.id
        self:seedHotspots(game, system, model)
    end
end

---The places of the system most is carried through, the busiest first: its gates by the trade of the
---systems they lead to, and between them the lanes between its stations.
---@param game table
---@param model CivModel
---@return { at: Position, station: Entity }[]
function LawlessnessSystem:busyPlaces(game, model)
    local stations = {}
    for _, entry in ipairs(require("Modules.Spawning.Systems.SpawnerSystem"):getStations()) do
        local station = entry.entity
        if Registry:hasEntity(station) and not FactionManager:isMarauders(FactionManager:factionOf(station)) then
            stations[#stations + 1] = station
        end
    end
    if #stations == 0 then return {} end
    local GateManager = require("Modules.Travel.Managers.GateManager")
    local flow = model.market and model.market.flow or {}
    local gates = {}
    for toward, gate in pairs(game.gates or {}) do
        if GateManager:isGate(gate) then
            gates[#gates + 1] = { gate = gate, toward = toward, flow = flow[toward] or 0 }
        end
    end
    table.sort(gates, function(a, b)
        if a.flow ~= b.flow then return a.flow > b.flow end
        return a.toward < b.toward
    end)
    local places = {}
    for i = 1, math.max(#gates, #stations) do
        local station = stations[(i - 1) % #stations + 1]
        if gates[i] then
            places[#places + 1] = { at = GateManager:pointOnAxis(gates[i].gate, 6), station = station }
        end
        local other = stations[i + 1]
        if other then
            local a, b = EntityPosition.Get(station), EntityPosition.Get(other)
            local middle = Position((a.x + b.x) / 2, (a.y + b.y) / 2, (a.z + b.z) / 2)
            places[#places + 1] = { at = middle, station = station }
        end
    end
    return places
end

---Danger where the system's raiders have been at work before the player came, as its piracy calls for;
---none in a pirate realm's own space, whose raiders work elsewhere.
---@param game table
---@param system CivSystem
---@param model CivModel
function LawlessnessSystem:seedHotspots(game, system, model)
    if Order.isFreehold(system.owner and model.factions[system.owner]) then return end
    local count, danger = Lawlessness.hotspots(system.piracy or 0)
    if count == 0 then return end
    local places = self:busyPlaces(game, model)
    local governor = TerritoryManager:systemGovernor()
    for i = 1, math.min(count, #places) do
        local place = places[i]
        threat():addDanger(place.at, danger, FactionManager:factionOf(place.station) or governor, nil, place.station)
    end
    Log.Info("Lawlessness: %s has order %.2f, piracy %.2f: %d danger hotspots of %.1f", system.name or "the system",
        system.order or 0, system.piracy or 0, math.min(count, #places), danger)
end

---Writes each of the history's pirate realms into the books of the realms whose systems lie next to its
---own, wanted there for what it did before the game; once a pirate realm (`outlawed`, kept with it).
---@param model CivModel
function LawlessnessSystem:outlaw(model)
    local LawSystem = require("Modules.Factions.Systems.LawSystem")
    local ledger = LawSystem:historyLedger()
    if not ledger then return end
    local now = clock()
    for _, system in ipairs(model.systems) do
        local pirates = system.owner and model.factions[system.owner]
        if Order.isFreehold(pirates) and pirates.alive and not pirates.outlawed then
            pirates.outlawed = true
            local seen = {}
            for _, other in ipairs(model.systems) do
                if other.owner == pirates.id then
                    for _, id in ipairs(other.open or other.links) do
                        local realm = model.systems[id].owner
                        local faction = realm and model.factions[realm]
                        if faction and faction.alive and not seen[realm] and not Order.isFreehold(faction) then
                            seen[realm] = true
                            LawLedger.record(ledger, LawSystem:lawOfRealm(realm), { owner = "faction:" .. pirates.id,
                                realm = realm, crime = "murder", at = now, system = id })
                        end
                    end
                end
            end
        end
    end
end

return LawlessnessSystem()

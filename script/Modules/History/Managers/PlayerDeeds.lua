local Registry = require("Core.ECS.Registry")
local Items = require("Shared.Registries.Items")
local PlayerFights = require("Shared.History.PlayerFights")
local EntityName = require("Shared.Helpers.EntityName")
local EntityPosition = require("Shared.Helpers.EntityPosition")
local DamageEvents = require("Shared.Helpers.DamageEvents")
local SimClock = require("Shared.Helpers.SimClock")
local WorldEvents = require("Shared.Helpers.WorldEvents")

local function live() return require("Modules.Strategy.Systems.LiveHistorySystem") end
local function reputation() return require("Modules.Factions.Managers.Reputation") end
local function flown() return require("Modules.Player.Managers.PlayerManager"):getShip() end

-- Design: doc/script/history.md (The player's deeds)

---What the player does that the history keeps (`LiveDeeds`), gathered from what happens in the game and handed
---over with the next tick of the live history: how the fights they take part in stand, a station they saved,
---founded or brought what it had run out of, and a trail followed to its end. Only what the ship the player
---flies fights counts as their fight; what any ship of theirs brings or defends counts as theirs.
---@class PlayerDeeds
---@overload fun(self: PlayerDeeds): PlayerDeeds class internal
---@overload fun(): PlayerDeeds class external
local PlayerDeeds = Class("PlayerDeeds", function(self)
    self:clear()
    DamageEvents:subscribe(function(victim, attacker) self:onHit(victim, attacker) end)
    WorldEvents:subscribe("ShipLost", function(e) self:onShipLost(e) end)
    WorldEvents:subscribe("Offence", function(e) self:onOffence(e) end)
    WorldEvents:subscribe("StationRaidEnded", function(e) self:onStationRaidEnded(e) end)
    WorldEvents:subscribe("StationBuilt", function(e) self:onStationBuilt(e) end)
    WorldEvents:subscribe("ShortageBegan", function(e) self:onShortageBegan(e) end)
    WorldEvents:subscribe("Traded", function(e) self:onTraded(e) end)
    WorldEvents:subscribe("ShortageEnded", function(e) self:onShortageEnded(e) end)
    WorldEvents:subscribe("Examined", function(e) self:onExamined(e) end)
end)

-- Seconds without a loss or a hit of the player's after which a fight is over.
local GAP_S = 600
-- The crimes that make a fight one.
local VIOLENT = { murder = true, assault = true }

---Forgets the game: it ended, or another starts.
function PlayerDeeds:clear()
    ---@type PlayerDeed[] What the next tick is to write
    self.deeds = {}
    ---@type PlayerFightState
    self.fights = PlayerFights.state()
    ---@type table<string, { station: integer, item: integer, mine: number, all: number }> What was brought to
    ---stations while they ran short of it, in units
    self.short = {}
end

---@param deed PlayerDeed|nil
function PlayerDeeds:add(deed)
    if deed then self.deeds[#self.deeds + 1] = deed end
end

---A deed done at a place of the live system.
---@param kind string
---@param entity Entity Where
---@param fields { realm: integer|nil, site: string|nil, good: string|nil }
function PlayerDeeds:did(kind, entity, fields)
    local system = live().system
    if not system then return end
    local p = EntityPosition.Get(entity)
    self:add({ kind = kind, system = system, realm = fields.realm, site = fields.site, good = fields.good,
        at = p and { p.x, p.y, p.z } or nil })
end

---Hands over what is to be written, with how the fight under way stands. It is not handed over again.
---@return PlayerDeed[]
function PlayerDeeds:take()
    self:add(PlayerFights.telling(self.fights.fight))
    local deeds = self.deeds
    self.deeds = {}
    return deeds
end

-- Fights ----------------------------------------------------------------------------------------------

---@param victim Entity
---@param attacker Entity|nil
function PlayerDeeds:onHit(victim, attacker)
    local ship = flown()
    if not ship or not attacker or victim.id == attacker.id then return end
    if victim.id ~= ship.id and attacker.id ~= ship.id then return end
    local system = live().system
    if system then self:add(PlayerFights.telling(PlayerFights.struck(self.fights, system, SimClock:now(), GAP_S))) end
end

---Whose a lost ship was, for the count of a fight.
---@param record LossRecord
---@return integer|string
local function sideOf(record)
    if record.owner and reputation():isPlayers(record.owner) then return "own" end
    local faction = record.faction
    local id = faction and live().factionOf[faction.id]
    if id then return id end
    local marauders = require("Modules.Factions.Managers.FactionManager"):isMarauders(faction)
    return marauders and "raiders" or "others"
end

---@param e { ship: Entity, record: LossRecord }
function PlayerDeeds:onShipLost(e)
    local ship, system = flown(), live().system
    if not ship or not system or not Registry:hasEntity(ship) then return end
    local record = e.record or {}
    local byPlayer = record.killer ~= nil and record.killer.id == ship.id
    local reach = live():lossReach()
    local p = Registry:hasEntity(e.ship) and EntityPosition.Get(e.ship) or nil
    local own = EntityPosition.Get(ship)
    local near = p and own and (p.x - own.x) ^ 2 + (p.y - own.y) ^ 2 + (p.z - own.z) ^ 2 <= reach * reach
    if not byPlayer and not near then return end
    self:add(PlayerFights.telling(PlayerFights.lost(self.fights, system,
        { key = e.ship.id == ship.id and "own" or sideOf(record), byPlayer = byPlayer,
            x = p and p.x, y = p and p.y, z = p and p.z }, SimClock:now(), GAP_S, reach)))
end

---@param e { owner: string, crime: string }
function PlayerDeeds:onOffence(e)
    local fight = self.fights.fight
    if e.owner == "player" and VIOLENT[e.crime] and fight and fight.system == live().system
        and SimClock:now() - fight.on <= GAP_S then
        fight.crime = true
    end
end

-- Good deeds ------------------------------------------------------------------------------------------

---@param station Entity
---@return integer|nil realm The history's faction
local function realmOf(station)
    local id = live():historyFaction(station)
    return id > 0 and id or nil
end

---@param e { station: Entity, outcome: string, by: Entity|nil }
function PlayerDeeds:onStationRaidEnded(e)
    if e.outcome ~= "beatenOff" or not e.by or not reputation():isPlayers(e.by) then return end
    self:did("saved", e.station, { realm = realmOf(e.station), site = EntityName.kept(e.station) })
end

---@param e { station: Entity, extension: boolean }
function PlayerDeeds:onStationBuilt(e)
    if e.extension or not reputation():isPlayers(e.station) then return end
    local realm = require("Modules.Factions.Managers.TerritoryManager"):governorOf(e.station)
    self:did("built", e.station, { realm = realm and live().factionOf[realm.id], site = EntityName.kept(e.station) })
end

local function shortKey(station, item) return station.id .. ":" .. item end

---@param e { station: Entity, item: integer }
function PlayerDeeds:onShortageBegan(e)
    self.short[shortKey(e.station, e.item)] = { station = e.station.id, item = e.item, mine = 0, all = 0 }
end

---@param e { buyer: Entity, seller: Entity, item: integer, units: number }
function PlayerDeeds:onTraded(e)
    local short = next(self.short) and self.short[shortKey(e.buyer, e.item)]
    if not short then return end
    short.all = short.all + e.units
    if reputation():isPlayers(e.seller) then short.mine = short.mine + e.units end
end

---A shortage the player's ships brought at least half of what ended it is one they ended.
---@param e { station: Entity, item: integer }
function PlayerDeeds:onShortageEnded(e)
    local key = shortKey(e.station, e.item)
    local short = self.short[key]
    self.short[key] = nil
    if not short or short.mine == 0 or short.mine * 2 < short.all or reputation():isPlayers(e.station) then return end
    self:did("relief", e.station, { realm = realmOf(e.station), site = EntityName.kept(e.station),
        good = Items:displayName(e.item):lower() })
end

---@param e { by: Entity, entity: Entity }
function PlayerDeeds:onExamined(e)
    local ship = flown()
    local signal = ship and e.by.id == ship.id and e.entity:get(require("Modules.Discovery.Components").Signal)
    local legend = signal and require("Modules.Discovery.Managers.LegendTrail").followed(signal)
    if not legend then return end
    self:did("trail", e.entity, { realm = legend.sides[1] > 0 and legend.sides[1] or nil, site = legend.name })
end

-- Saving ----------------------------------------------------------------------------------------------

---@param entityId fun(id: integer): any How an entity is saved
---@param itemKey fun(id: integer): any How an item is
---@return table
function PlayerDeeds:data(entityId, itemKey)
    local short = {}
    for _, s in pairs(self.short) do
        short[#short + 1] = { station = entityId(s.station), item = itemKey(s.item), mine = s.mine, all = s.all }
    end
    table.sort(short, function(a, b)
        if a.station ~= b.station then return tostring(a.station) < tostring(b.station) end
        return tostring(a.item) < tostring(b.item)
    end)
    -- The clock starts again with the program: the fight's last loss is kept as seconds from now.
    local fight = nil
    if self.fights.fight then
        fight = {}
        for k, v in pairs(self.fights.fight) do fight[k] = v end
        fight.on = (fight.on or 0) - SimClock:now()
    end
    return { deeds = self.deeds, fight = fight, lastId = self.fights.lastId, short = short }
end

---@param data table
---@param entityId fun(saved: any): integer|nil
---@param itemId fun(saved: any): integer|nil
function PlayerDeeds:load(data, entityId, itemId)
    self:clear()
    self.deeds = data.deeds or {}
    self.fights = { fight = data.fight, lastId = data.lastId or 0 }
    -- (Older saves keep the clock beside it, `now`.)
    if data.fight then data.fight.on = SimClock:now() + (data.fight.on or 0) - (data.now or 0) end
    for _, s in ipairs(data.short or {}) do
        local id, item = entityId(s.station), itemId(s.item)
        if id and item then
            self.short[id .. ":" .. item] = { station = id, item = item, mine = s.mine, all = s.all }
        end
    end
end

return PlayerDeeds()

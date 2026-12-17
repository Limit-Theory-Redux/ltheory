local Registry = require("Core.ECS.Registry")
local DamageEvents = require("Shared.Helpers.DamageEvents")
local WorldEvents = require("Shared.Helpers.WorldEvents")
local EntityPosition = require("Shared.Helpers.EntityPosition")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local Economy = require("Modules.Economy.Components")
local Factions = require("Modules.Factions.Components")
local NameComponent = require("Modules.Core.Components.NameComponent")
local FactionManager = require("Modules.Factions.Managers.FactionManager")
local TerritoryManager = require("Modules.Factions.Managers.TerritoryManager")
local LawLedger = require("Shared.Law.LawLedger")

-- Each `Enums.FactionType` by its name: a law is drawn by its kind of state's name.
local KIND_NAME = {}
for name, value in pairs(Enums.FactionType) do
    if type(value) == "number" then KIND_NAME[value] = name end
end

-- Design: doc/script/law.md

---Turns what happens in the system into offences and writes the witnessed ones into the law's books
---(`LawLedger`).
---
---- **Offences**: hits past the realm's stray-shot tolerance (assault, or a station attack), a ship or a
---  station destroyed (murder, station destroyed) and a raid (theft). The offender is the attacking
---  ship's owner: the player (their own ship and their fleet's), a faction (by its history id), or a
---  captain of no lasting name (kept while the system is live only). Independents count. Hits on a
---  ship whose side is already the attacker's enemy are no crime, except by marauders, who are outlaws
---  everywhere.
---- **Jurisdiction**: the victim's realm (its faction's liege, or the faction), or for an independent
---  victim the faction that governs the space (`TerritoryManager`). Its law (`LawLedger.lawFor`, by its
---  kind of state) says what it enforces; marauders enforce nothing.
---- **Witnesses**: one spatial query at the offence (`ContactIndex`) finds the realm's ships and
---  stations within its `witnessM`, the victim among them if it lives. The report goes in after
---  `reportDelayS`; if every witness is dead by then, nothing is written.
---- **The books**: rows of an offender with a lasting key ("player", "faction:<id>") in a realm the
---  history knows go into the history's model (`model.player.ledger`, saved with it); the rest into a
---  ledger of this system's, forgotten when it goes. The player's standing with the realm falls by the
---  crime's cost, and half of that with the realm's liege.
---Its cost is per hit (a table lookup) and per offence (one query), never per ship per frame.
---@class LawSystem
local LawSystem = Class("LawSystem", function(self)
    self:clear()
    self.tickS = 10
    self.lastTick = nil
    -- Witnesses a report keeps at most.
    self.maxWitnesses = 8
    self:registerEvents()
end)

---Forgets the system's offences and its own ledger (a new world, or the player left the system).
function LawSystem:clear()
    self.watch = LawLedger.newWatch()
    self.localLedger = LawLedger.new()
    ---@type table<integer, integer> Station id -> the root attacker that hit it last
    self.lastHitBy = {}
end

function LawSystem:registerEvents()
    EventBus:subscribe(Event.PreSim, self, self.onPreSim)
    DamageEvents:subscribe(function(victim, attacker, amount) self:onHit(victim, attacker, amount) end)
    WorldEvents:subscribe("ShipLost", function(e) self:onShipLost(e) end)
    WorldEvents:subscribe("StationLost", function(e) self:onStationLost(e) end)
end

local function liveHistory() return require("Modules.Strategy.Systems.LiveHistorySystem") end

---@return number Economy seconds
function LawSystem:now()
    return require("Modules.Economy.Systems.MarketplaceSystem"):now()
end

---The ledger rows of offenders with a lasting key go into: the history's, made on first use, or nil
---without a history.
---@return table|nil
function LawSystem:historyLedger()
    local model = liveHistory():model()
    if not model then return nil end
    model.player = model.player or { standing = {} }
    model.player.ledger = model.player.ledger or LawLedger.new()
    return model.player.ledger
end

---@param entity Entity
---@return boolean
local function isStation(entity)
    return entity:get(Economy.Marketplace) ~= nil
end

---The offender's key for an attacking ship: "player" for the player's ships, "faction:<history id>"
---for one owned by a faction or its leader, "live:<owner id>" for a captain of no lasting name; nil for
---a ship no one owns.
---@param ship Entity
---@return string|nil key
---@return boolean lasting
function LawSystem:offenderOf(ship)
    local ownership = ship:get(Economy.Ownership)
    local owner = ownership and Registry:alive(ownership:getOwner())
    if not owner then return nil, false end
    local player = require("Modules.Player.Managers.PlayerManager"):getPlayer()
    if player and owner.id == player.id then return "player", true end
    local faction = FactionManager:factionOf(owner)
    local leads = owner:get(Factions.Faction) ~= nil
        or require("Modules.Spawning.Systems.SpawnerSystem"):factionEntryOf(owner) ~= nil
    local history = faction and liveHistory().factionOf[faction.id] or 0
    if leads and history > 0 then return "faction:" .. history, true end
    if leads and faction then return "live:" .. faction.id, false end
    return "live:" .. owner.id, false
end

---The realm with jurisdiction over a victim: its faction's liege, or the faction; for an independent
---victim, the faction governing the space it is in. Its law and its key in the books (a history id,
---or a live-only key).
---@param victim Entity
---@return Entity|nil realm
---@return Law law
---@return integer|string|nil key
function LawSystem:realmOf(victim)
    local faction = FactionManager:factionOf(victim)
    local realm = faction and (FactionManager:liegeOf(faction) or faction) or TerritoryManager:governorOf(victim)
    if not realm then return nil, LawLedger.lawFor(nil), nil end
    local component = realm:get(Factions.Faction)
    local kind = component and KIND_NAME[component:getType()]
    local history = liveHistory().factionOf[realm.id] or 0
    return realm, LawLedger.lawFor(kind), history > 0 and history or ("live:" .. realm.id)
end

---Whether attacking the victim is a crime for the attacker now: not when their sides are already
---enemies, unless the attacker is a marauder. Two walks up to the factions and a relation lookup; no
---strings are made.
---@param attacker Entity
---@param victim Entity
---@return boolean
function LawSystem:isCrime(attacker, victim)
    local faction = FactionManager:factionOf(attacker)
    if FactionManager:isMarauders(faction) then return true end
    return not FactionManager:isHostile(faction, FactionManager:factionOf(victim))
end

---Whether the realm's law reaches a victim: everywhere in the realm, or at its own stations only (a
---station of the realm, or a ship of the realm within its witness range of one: one spatial query, per
---offence).
---@param law Law
---@param realm Entity
---@param victim Entity
---@return boolean
local function reaches(law, realm, victim)
    if law.enforces == "none" then return false end
    if law.enforces ~= "stations" then return true end
    local own = FactionManager:factionOf(victim)
    if not own or not FactionManager:sameRealm(own, realm) then return false end
    if isStation(victim) then return true end
    local at = EntityPosition.Get(victim)
    if not at then return false end
    local near = false
    local ContactIndex = require("Modules.Constructs.Systems.ContactIndex")
    ContactIndex:visit(at.x, at.y, at.z, ScaleConfig:toGameUnits(law.witnessM, "starSystem"), function(row)
        local entity = row.entity
        if near or row.destroyed or not entity or not Registry:hasEntity(entity) or not isStation(entity) then return end
        if FactionManager:sameRealm(FactionManager:factionOf(entity), realm) then near = true end
    end)
    return near
end

---An offence happened: the realm's witnesses near the victim are found, and it waits for them.
---@param crime string
---@param attacker Entity The attacking ship
---@param victim Entity
function LawSystem:offence(crime, attacker, victim)
    local owner, lasting = self:offenderOf(attacker)
    if not owner then return end
    local realm, law, realmKey = self:realmOf(victim)
    if not realm or not reaches(law, realm, victim) then return end
    local now = self:now()
    local name = attacker:get(NameComponent)
    local offence = { owner = owner, lasting = lasting and type(realmKey) == "number", realm = realmKey,
        realmId = realm.id, crime = crime, at = now, system = liveHistory().system or 0,
        hull = name and name:getName() or nil, ship = attacker.id }
    local witnesses = self:witnessesOf(victim, realm, law, attacker)
    if #witnesses == 0 then
        Log.Debug("[Law] %s by %s went unseen", crime, owner)
        return
    end
    LawLedger.witnessed(self.watch, offence, witnesses, now + law.reportDelayS)
end

---The realm's ships and stations within its witness range of the victim (the victim too, while it
---lives), at most `maxWitnesses`: one spatial query.
---@param victim Entity
---@param realm Entity
---@param law Law
---@param attacker Entity
---@return integer[] ids
function LawSystem:witnessesOf(victim, realm, law, attacker)
    local ids = {}
    if Registry:alive(victim.id) and FactionManager:sameRealm(FactionManager:factionOf(victim) or realm, realm) then
        ids[1] = victim.id
    end
    local at = EntityPosition.Get(victim)
    if not at then return ids end
    local range = ScaleConfig:toGameUnits(law.witnessM, "starSystem")
    local ContactIndex = require("Modules.Constructs.Systems.ContactIndex")
    ContactIndex:visit(at.x, at.y, at.z, range, function(row)
        if #ids >= self.maxWitnesses or row.destroyed or row.source ~= "body" then return end
        local entity = row.entity
        if not entity or entity.id == victim.id or entity.id == attacker.id then return end
        if FactionManager:sameRealm(FactionManager:factionOf(entity), realm) then ids[#ids + 1] = entity.id end
    end)
    return ids
end

---@param victim Entity
---@param attacker Entity|nil
---@param amount number
function LawSystem:onHit(victim, attacker, amount)
    if not attacker or amount <= 0 then return end
    victim = DamageEvents:rootOf(victim)
    if not victim or victim.id == attacker.id or not victim:get(Economy.Ownership) then return end
    -- A hit on an enemy is no crime: most hits of a battle end here, with nothing made or kept. A fight
    -- that began as a crime goes on being watched.
    local now = self:now()
    if not LawLedger.watching(self.watch, attacker.id, victim.id, now) and not self:isCrime(attacker, victim) then
        return
    end
    local _, law = self:realmOf(victim)
    if law.enforces == "none" then return end
    local station = isStation(victim)
    if station then self.lastHitBy[victim.id] = attacker.id end
    if LawLedger.hit(self.watch, law, attacker.id, victim.id, now) then
        self:offence(station and "stationAttack" or "assault", attacker, victim)
    end
end

---@param e { ship: Entity, record: table }
function LawSystem:onShipLost(e)
    local killer = e.record and e.record.killer
    if not killer or not Registry:hasEntity(killer) or killer.id == e.ship.id then return end
    if LawLedger.watching(self.watch, killer.id, e.ship.id, self:now()) or self:isCrime(killer, e.ship) then
        self:offence("murder", killer, e.ship)
    end
end

---@param e { station: Entity }
function LawSystem:onStationLost(e)
    local killer = Registry:alive(self.lastHitBy[e.station.id])
    self.lastHitBy[e.station.id] = nil
    if not killer then return end
    if LawLedger.watching(self.watch, killer.id, e.station.id, self:now()) or self:isCrime(killer, e.station) then
        self:offence("stationDestroyed", killer, e.station)
    end
end

---A raider took cargo from a ship (`CombatAgentSystem:raid`): theft.
---@param victim Entity
---@param raider Entity
function LawSystem:onRaid(victim, raider)
    if self:isCrime(raider, victim) then self:offence("theft", raider, victim) end
end

---The law of a row's realm, from its kind of state: a live faction by its entity, a history one by
---the live faction it is seeded as.
---@param realm integer|string
---@return Law
function LawSystem:lawOfRealm(realm)
    local id = type(realm) == "string" and tonumber(realm:match("^live:(%d+)$"))
    if not id then
        local live = liveHistory().liveOf[realm]
        id = live and live.entity and live.entity.id
    end
    local entity = id and Registry:alive(id)
    if entity then
        local _, law = self:realmOf(entity)
        return law
    end
    -- A realm not in this system: its kind from the history.
    local model = liveHistory():model()
    local faction = model and type(realm) == "number" and model.factions[realm]
    if faction then return LawLedger.lawFor(KIND_NAME[require("Shared.History.Seeder").kindOf(faction)]) end
    return LawLedger.lawFor("DemocraticUnion")
end

---Writes a reported offence into its books, and the player's standing with the realm falls.
---@param offence table
function LawSystem:commit(offence)
    local ledger = offence.lasting and self:historyLedger() or self.localLedger
    local law = self:lawOfRealm(offence.realm)
    local row, standing = LawLedger.record(ledger, law, offence)
    if not row then return end
    local model = liveHistory():model()
    if offence.owner == "player" and model and type(offence.realm) == "number" and model.factions[offence.realm] then
        local player = model.player
        player.standing = player.standing or {}
        player.standing[offence.realm] = math.max(-1, (player.standing[offence.realm] or 0) - standing)
        local liege = model.factions[offence.realm].liege
        if liege and model.factions[liege] then
            player.standing[liege] = math.max(-1, (player.standing[liege] or 0) - standing * 0.5)
        end
    end
    Log.Info("[Law] %s: %s against %s (fine %d, bounty %d, %s)", offence.owner, offence.crime, tostring(offence.realm),
        row.fine, math.floor(row.bounty), LawLedger.status(row, law))
    if WorldEvents:heard("Offence") then
        WorldEvents:report("Offence", { offender = Registry:alive(offence.ship), owner = offence.owner,
            realm = Registry:alive(offence.realmId), crime = offence.crime, fine = row.fine, bounty = row.bounty })
    end
end

---An offender's row in a realm, from whichever books keep it.
---@param owner string
---@param realm integer|string
---@return LawRow|nil
function LawSystem:rowOf(owner, realm)
    local ledger = self:historyLedger()
    return ledger and LawLedger.row(ledger, owner, realm) or LawLedger.row(self.localLedger, owner, realm)
end

---@param e EventData
function LawSystem:onPreSim(e)
    local now = self:now()
    if #self.watch.pending > 0 then
        local reported, silenced = LawLedger.due(self.watch, now, function(id) return Registry:alive(id) ~= nil end)
        for _, offence in ipairs(reported) do self:commit(offence) end
        if silenced > 0 then Log.Debug("[Law] %d offences died with their witnesses", silenced) end
    end
    if self.lastTick and now - self.lastTick < self.tickS then return end
    self.lastTick = now
    local lawOf = function(realm) return self:lawOfRealm(realm) end
    LawLedger.tick(self.localLedger, lawOf, now)
    local ledger = self:historyLedger()
    if ledger then LawLedger.tick(ledger, lawOf, now) end
end

return LawSystem()

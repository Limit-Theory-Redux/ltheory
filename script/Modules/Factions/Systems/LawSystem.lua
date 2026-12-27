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
local Order = require("Shared.History.Civ.OrderProcess")

---@param n integer
---@return string
local function thousands(n)
    local text = tostring(n)
    while true do
        local done
        text, done = text:gsub("^(-?%d+)(%d%d%d)", "%1,%2")
        if done == 0 then return text end
    end
end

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
---- **The response** (step L3): an offender a realm wants (`LawLedger.status` "wanted" or "hunted") is
---  hunted by the realm's factions here (`FactionManager:setHunts`): their ships engage its ships
---  through the code they already run. A hunter's hits on the hunted are no crime; the hunted firing
---  back is. The player sees "Wanted by ..." (`notice`) and a card when a realm starts hunting them;
---  they pay a fine at the realm's stations and a bounty (at `payoffFactor`) at a station outside it
---  (`duesAt`, `settle`).
---Its cost is per hit (a table lookup) and per offence (one query), never per ship per frame; the hunts
---are made again from the books' rows when a row changes and every `tickS`.
---@class LawSystem
local LawSystem = Class("LawSystem", function(self)
    self:clear()
    self.tickS = 10
    -- Witnesses a report keeps at most.
    self.maxWitnesses = 8
    self:registerEvents()
end)

---Forgets the system's offences and its own ledger (a new world, or the player left the system). The
---next frame ticks.
function LawSystem:clear()
    self.lastTick = nil
    self.watch = LawLedger.newWatch()
    self.localLedger = LawLedger.new()
    ---@type table<integer, integer> Station id -> the root attacker that hit it last
    self.lastHitBy = {}
    ---@type table<string, integer> Ledger key (`LawLedger.key`) -> the ship of the offender's last reported offence here
    self.lastShipOf = {}
    -- The realms hunting the player, by key (to tell a new one), and what the HUD says of them.
    self.huntedBy = {}
    ---@type string|nil
    self.notice = nil
    FactionManager:setHunts({})
end

function LawSystem:registerEvents()
    EventBus:subscribe(Event.PreSim, self, self.onPreSim)
    DamageEvents:subscribe(function(victim, attacker, amount) self:onHit(victim, attacker, amount) end)
    WorldEvents:subscribe("ShipLost", function(e) self:onShipLost(e) end)
    WorldEvents:subscribe("Captured", function(e) self:onCaptured(e.ship) end)
    WorldEvents:subscribe("StationLost", function(e) self:onStationLost(e) end)
end

local function liveHistory() return require("Modules.Strategy.Systems.LiveHistorySystem") end
local function pirateRealm() return require("Modules.Factions.Systems.PirateRealmSystem") end

---The kind of state whose law a live realm keeps: its faction type's name; marauders the history knows
---are a pirate realm, which has laws ("Freehold").
---@param realm Entity
---@return string|nil
local function kindOf(realm)
    local component = realm:get(Factions.Faction)
    local kind = component and KIND_NAME[component:getType()]
    if kind == "Marauders" and (liveHistory().factionOf[realm.id] or 0) > 0 then return Order.FREEHOLD end
    return kind
end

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
    local history = liveHistory().factionOf[realm.id] or 0
    return realm, LawLedger.lawFor(kindOf(realm)), history > 0 and history or ("live:" .. realm.id)
end

---@param ship Entity
---@return integer|nil
local function ownerIdOf(ship)
    local ownership = ship:get(Economy.Ownership)
    return ownership and ownership:getOwner()
end

---Whether attacking the victim is a crime for the attacker now: not on their own side (the same owner's
---or faction's), nor when their sides are already enemies or the attacker's faction hunts the victim's
---owner, unless the attacker is a marauder or the victim is a pirate realm's in its own space, which is
---everyone's enemy and still keeps its peace (`PirateRealmSystem:keepsPeaceWith`); nor when the attacker
---defends itself against the victim
---(`FactionManager:defends`). Two walks up to the factions and a relation lookup, and
---while anyone is hunted a team lookup; no strings are made.
---@param attacker Entity
---@param victim Entity
---@return boolean
function LawSystem:isCrime(attacker, victim)
    local faction, victimFaction = FactionManager:factionOf(attacker), FactionManager:factionOf(victim)
    if faction and victimFaction and faction.id == victimFaction.id then return false end
    local owner = ownerIdOf(attacker)
    if owner and owner == ownerIdOf(victim) then return false end
    if FactionManager:isMarauders(faction) then return true end
    if FactionManager:defends(attacker, victim) then return false end
    if next(FactionManager.hunts) ~= nil and FactionManager:hunting(faction, FactionManager:teamOf(victim)) then
        return false
    end
    return not FactionManager:isHostile(FactionManager:sideOf(attacker), FactionManager:sideOf(victim))
        or pirateRealm():keepsPeaceWith(faction, victimFaction)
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
---@param silent boolean|nil Whether the victim itself can't report it
function LawSystem:offence(crime, attacker, victim, silent)
    local owner, lasting = self:offenderOf(attacker)
    if not owner then return end
    local realm, law, realmKey = self:realmOf(victim)
    if not realm or not reaches(law, realm, victim) then return end
    -- A realm keeps no books on its own ships (a pirate realm's, raiding an independent in its space).
    local own = FactionManager:factionOf(attacker)
    if own and own.id == realm.id then return end
    local now = self:now()
    local name = attacker:get(NameComponent)
    local offence = { owner = owner, lasting = lasting and type(realmKey) == "number", realm = realmKey,
        realmId = realm.id, crime = crime, at = now, system = liveHistory().system or 0,
        hull = name and name:getTrueName() or nil, ship = attacker.id }
    local witnesses = self:witnessesOf(victim, realm, law, attacker, silent)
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
---@param silent boolean|nil Leaves the victim out
---@return integer[] ids
function LawSystem:witnessesOf(victim, realm, law, attacker, silent)
    local ids = {}
    if not silent and Registry:alive(victim.id)
        and FactionManager:sameRealm(FactionManager:factionOf(victim) or realm, realm) then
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
    if require("Modules.Factions.Systems.SurrenderSystem"):underWay(attacker, victim) then return end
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
    if require("Modules.Factions.Systems.SurrenderSystem"):underWay(killer, e.ship) then return end
    if LawLedger.watching(self.watch, killer.id, e.ship.id, self:now()) or self:isCrime(killer, e.ship) then
        self:offence("murder", killer, e.ship)
    end
end

---A ship was taken over: it is no longer the one an offender flies.
---@param ship Entity
function LawSystem:onCaptured(ship)
    for key, id in pairs(self.lastShipOf) do
        if id == ship.id then self.lastShipOf[key] = nil end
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

---A raider took cargo from a ship (`CombatAgentSystem:raid`): theft, and a raid for the history.
---@param victim Entity
---@param raider Entity
function LawSystem:onRaid(victim, raider)
    liveHistory():onRaid(victim)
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
    if Order.isFreehold(faction or nil) then return LawLedger.lawFor(Order.FREEHOLD) end
    if faction then return LawLedger.lawFor(KIND_NAME[require("Shared.History.Seeder").kindOf(faction)]) end
    return LawLedger.lawFor("DemocraticUnion")
end

---Writes a reported offence into its books, and the player's standing with the realm falls.
---@param offence table
function LawSystem:commit(offence)
    local ledger = offence.lasting and self:historyLedger() or self.localLedger
    local law = self:lawOfRealm(offence.realm)
    local key = LawLedger.key(offence.owner, offence.realm)
    -- The ship a bounty is on stays its target while it lives, whichever of the offender's ships
    -- offends next.
    local before = LawLedger.row(ledger, offence.owner, offence.realm)
    local status = before and LawLedger.status(before, law)
    local bountied = (status == "wanted" or status == "hunted") and Registry:alive(self.lastShipOf[key]) ~= nil
    local row, standing = LawLedger.record(ledger, law, offence)
    if not row then return end
    if offence.ship and not bountied then self.lastShipOf[key] = offence.ship end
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
    self:refreshHunts()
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
    -- A loaded world's clock may be behind the last one's: that is due too.
    if self.lastTick and now >= self.lastTick and now - self.lastTick < self.tickS then return end
    self.lastTick = now
    local lawOf = function(realm) return self:lawOfRealm(realm) end
    LawLedger.tick(self.localLedger, lawOf, now)
    local ledger = self:historyLedger()
    if ledger then LawLedger.tick(ledger, lawOf, now) end
    self:refreshHunts()
end

-- The response ----------------------------------------------------------------------------------------

---Every row of an offender's, in both books (the history's first).
---@param owner string|nil Nil: every offender's
---@return LawRow[]
function LawSystem:rowsOf(owner)
    local rows, seen = {}, {}
    for _, ledger in ipairs({ self:historyLedger() or false, self.localLedger }) do
        if ledger then
            for key, row in pairs(ledger.rows) do
                if (owner == nil or row.owner == owner) and not seen[key] then
                    seen[key] = true
                    rows[#rows + 1] = row
                end
            end
        end
    end
    return rows
end

---Whether a realm wants whoever owns a ship.
---@param ship Entity
---@return boolean
function LawSystem:isWanted(ship)
    local owner = self:offenderOf(ship)
    if not owner then return false end
    for _, row in ipairs(self:rowsOf(owner)) do
        local status = LawLedger.status(row, self:lawOfRealm(row.realm))
        if status == "wanted" or status == "hunted" then return true end
    end
    return false
end

---The live faction entry (`SpawnerSystem`) of a realm's key here: its faction and its leader, who holds
---its credits; nil when it is not here.
---@param realm integer|string
---@return SpawnedFaction|nil
function LawSystem:realmEntry(realm)
    local entity = self:realmEntity(realm)
    if not entity then return nil end
    for _, entry in ipairs(require("Modules.Spawning.Systems.SpawnerSystem").factions or {}) do
        if entry.entity == entity or (Registry:hasEntity(entry.entity) and entry.entity.id == entity.id) then return entry end
    end
    return nil
end

---@class LawWanted
---@field owner string The offender's key
---@field realm integer|string The realm's key
---@field bounty number
---@field payer Entity The realm's leader, who funds the bounty
---@field ship Entity The ship the offender flies here
---@field name string|nil The ship's name

---The offenders the realms here want, each with the ship it flies here: the player's own, or the
---ship whose offence made it wanted here (once that is gone, its last offence's). For the bounties on them (`SecurityProjectSystem`). Sorted by key.
---@return LawWanted[]
function LawSystem:wantedHere()
    local list = {}
    local playerShip = require("Modules.Player.Managers.PlayerManager"):getShip()
    for _, row in ipairs(self:rowsOf(nil)) do
        local status = LawLedger.status(row, self:lawOfRealm(row.realm))
        if status == "wanted" or status == "hunted" then
            local entry = self:realmEntry(row.realm)
            local ship
            if row.owner == "player" then
                ship = playerShip and Registry:alive(playerShip.id)
            else
                ship = Registry:alive(self.lastShipOf[LawLedger.key(row.owner, row.realm)])
            end
            if entry and entry.leader and Registry:hasEntity(entry.leader) and ship then
                local name = ship:get(NameComponent)
                list[#list + 1] = { owner = row.owner, realm = row.realm, bounty = row.bounty, payer = entry.leader,
                    ship = ship, name = name and name:getTrueName() or nil }
            end
        end
    end
    table.sort(list, function(a, b) return LawLedger.key(a.owner, a.realm) < LawLedger.key(b.owner, b.realm) end)
    return list
end

---Ends an offender's bounty in a realm unpaid (`LawLedger.forgive`), in whichever books keep it, and
---hunts again: `why` "claimed" (its ship destroyed for it) or "given up" (by the realm, `HunterSystem`).
---The bounty it ended.
---@param owner string
---@param realm integer|string
---@param why string
---@return number
function LawSystem:forgive(owner, realm, why)
    local ledger = self:historyLedger()
    if not (ledger and LawLedger.row(ledger, owner, realm)) then ledger = self.localLedger end
    local bounty = LawLedger.forgive(ledger, owner, realm)
    if bounty > 0 then
        Log.Info("[Law] the bounty of %d on %s in %s was %s", math.floor(bounty), owner, tostring(realm), why)
        self:refreshHunts()
    end
    return bounty
end

---A realm gives an offender's bounty up, with the offences its witnesses have yet to report: they
---would make the offender wanted again moments later.
---@param owner string
---@param realm integer|string
---@return number bounty
function LawSystem:giveUp(owner, realm)
    LawLedger.drop(self.watch, owner, realm)
    return self:forgive(owner, realm, "given up")
end

---An offender's bounty was claimed: its ship was destroyed for it.
---@param owner string
---@param realm integer|string
---@return number bounty
function LawSystem:claim(owner, realm)
    return self:forgive(owner, realm, "claimed")
end

---The live faction of a realm's key, when it is here.
---@param realm integer|string
---@return Entity|nil
function LawSystem:realmEntity(realm)
    local id = type(realm) == "string" and tonumber(realm:match("^live:(%d+)$"))
    if id then return Registry:alive(id) end
    local live = liveHistory().liveOf[realm]
    if live and live.entity and Registry:alive(live.entity.id) then return Registry:alive(live.entity.id) end
    -- A realm here only as a visitor (its hunters, a war front's enemy).
    for _, entry in ipairs(require("Modules.Spawning.Systems.SpawnerSystem").factions or {}) do
        if entry.history == realm and Registry:hasEntity(entry.entity) then return entry.entity end
    end
    return nil
end

---A realm's name: its live faction's, else the history's.
---@param realm integer|string
---@return string
function LawSystem:realmName(realm)
    local entity = self:realmEntity(realm)
    local faction = entity and entity:get(Factions.Faction)
    if faction then return faction:getName() end
    local model = liveHistory():model()
    local known = model and type(realm) == "number" and model.factions[realm]
    return known and known.name or "an unknown realm"
end

---The weapons' teams of an offender's ships here, and its own faction (which does not hunt it).
---@param owner string
---@return string[] teams
---@return Entity|nil faction
function LawSystem:teamsOf(owner)
    if owner == "player" then
        local teams = { FactionManager.PLAYER_TEAM, FactionManager.PLAYER_FLEET_TEAM }
        local player = require("Modules.Player.Managers.PlayerManager"):getPlayer()
        local faction = player and FactionManager:factionOf(player)
        if faction then teams[3] = faction:get(Factions.Faction):getTeam() end
        return teams, faction
    end
    local history = tonumber(owner:match("^faction:(%d+)$"))
    local entity
    if history then
        local live = liveHistory().liveOf[history]
        entity = live and live.entity
    else
        entity = Registry:alive(tonumber(owner:match("^live:(%d+)$")))
    end
    local faction = entity and FactionManager:factionOf(entity)
    return faction and { faction:get(Factions.Faction):getTeam() } or {}, faction
end

---Makes the hunts again from the books: each wanted offender's teams, hunted by the factions here of
---the realm that wants it (but never by its own); and the player's notice. A realm newly hunting the
---player shows a card.
function LawSystem:refreshHunts()
    local hunts, huntedBy, lines = {}, {}, {}
    local all = FactionManager:all()
    local function walk(ledger)
        if not ledger then return end
        for _, row in pairs(ledger.rows) do
            local law = self:lawOfRealm(row.realm)
            local status = LawLedger.status(row, law)
            if status == "wanted" or status == "hunted" then
                local realm = self:realmEntity(row.realm)
                -- (Nobody hunts one they have a truce with.)
                if realm and not require("Modules.Diplomacy.Managers.Diplomacy").holdsTruce(row.owner, row.realm) then
                    local teams, own = self:teamsOf(row.owner)
                    local ownId = own and own.id
                    for _, team in ipairs(teams) do
                        local set = hunts[team] or {}
                        hunts[team] = set
                        for _, faction in ipairs(all) do
                            if faction.id ~= ownId and FactionManager:sameRealm(faction, realm) then
                                set[faction.id] = true
                            end
                        end
                    end
                end
                if row.owner == "player" then
                    huntedBy[row.realm] = true
                    lines[#lines + 1] = { bounty = row.bounty, text = string.format("Wanted by %s (%s)",
                        self:realmName(row.realm), thousands(math.floor(row.bounty))) }
                end
            end
        end
    end
    walk(self:historyLedger())
    walk(self.localLedger)
    FactionManager:setHunts(hunts)
    table.sort(lines, function(a, b) return a.bounty > b.bounty end)
    local texts = {}
    for i, line in ipairs(lines) do texts[i] = line.text end
    self.notice = #texts > 0 and table.concat(texts, "   ") or nil
    for realm in pairs(huntedBy) do
        if not self.huntedBy[realm] then
            require("Modules.Player.Managers.PlayerFaction"):notify("wanted", "WANTED", self:realmName(realm),
                "Its ships will engage yours. Pay off the bounty at a station outside its realm.")
        end
    end
    self.huntedBy = huntedBy
end

---@class LawDue
---@field realm integer|string The realm's key
---@field name string
---@field credits integer What settling costs here
---@field factor number The share of what is owed it costs (1 at the realm's stations)
---@field status string `LawLedger.status`

---What the player can settle at a station: everything owed a realm at its own stations, at its sum, while
---they are only fined there (a fine, a bounty short of wanted); a bounty outside the realm, at its
---`payoffFactor`. A fine alone is paid to the realm only. With no station: from outside every realm.
---@param station Entity|nil
---@return LawDue[]
function LawSystem:duesAt(station)
    local dues = {}
    local here
    if station then
        local _, _, key = require("Modules.Factions.Managers.Reputation"):realmOf(station)
        here = key
    end
    local seen = {}
    local function walk(ledger)
        if not ledger then return end
        for _, row in pairs(ledger.rows) do
            if row.owner == "player" and not seen[row.realm] and (row.fine > 0 or row.bounty > 0) then
                seen[row.realm] = true
                local law = self:lawOfRealm(row.realm)
                local status = LawLedger.status(row, law)
                local factor
                if row.realm == here then
                    factor = status == "fined" and 1 or nil
                elseif row.bounty > 0 then
                    factor = law.payoffFactor or 2
                end
                if factor then
                    dues[#dues + 1] = { realm = row.realm, name = self:realmName(row.realm), status = status,
                        factor = factor, credits = math.floor((row.fine + row.bounty) * factor + 0.5) }
                end
            end
        end
    end
    walk(self:historyLedger())
    walk(self.localLedger)
    table.sort(dues, function(a, b) return a.credits > b.credits end)
    return dues
end

---Settles what the player owes a realm at a station (`duesAt`): the credits go to the station's owner,
---all or nothing, and the row is cleared. The credits paid, or nil and why not.
---@param realm integer|string
---@param station Entity|nil Nil: from outside every realm (the credits go to no one)
---@return integer|nil paid, string|nil why
function LawSystem:settle(realm, station)
    local due
    for _, d in ipairs(self:duesAt(station)) do
        if d.realm == realm then due = d end
    end
    if not due then return nil, "nothing to settle here" end
    local AccountManager = require("Modules.Economy.Managers.AccountManager")
    local player = require("Modules.Player.Managers.PlayerManager"):getPlayer()
    local ownership = station and station:get(Economy.Ownership)
    local payee = ownership and Registry:alive(ownership:getOwner()) or station
    local from, to = AccountManager:accountOf(player), payee and AccountManager:accountOf(payee)
    if not to then to = from end
    if not from or not AccountManager:withdraw(from, due.credits, "fines") then return nil, "not enough credits" end
    if to ~= from then AccountManager:deposit(to, due.credits, "fines") end
    local ledger = self:historyLedger()
    local row = ledger and LawLedger.row(ledger, "player", realm)
    if not row then ledger = self.localLedger end
    LawLedger.pay(ledger, "player", realm, "bounty", 1)
    Log.Info("[Law] the player settled %d with %s", due.credits, tostring(realm))
    self:refreshHunts()
    return due.credits
end

return LawSystem()

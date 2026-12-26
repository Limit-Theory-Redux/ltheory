local Registry = require("Core.ECS.Registry")
local Config = require("Config.Economy.PirateRealmConfig")
local LawlessnessConfig = require("Config.Economy.LawlessnessConfig")
local LawLedger = require("Shared.Law.LawLedger")
local Economy = require("Modules.Economy.Components")
local Factions = require("Modules.Factions.Components")
local AccountManager = require("Modules.Economy.Managers.AccountManager")
local FactionManager = require("Modules.Factions.Managers.FactionManager")
local TerritoryManager = require("Modules.Factions.Managers.TerritoryManager")

-- Design: doc/script/law.md ("Pirate realms")

---The pirate realm that governs the live system, when one does: a haven of the history's that grew into a
---state (`CivOrderProcess.FREEHOLD`), marauders by type.
---
---- **Protection**: whoever pays its fee gets a pass, kept as `flags.protectedUntil` in their row of the
---  realm's books (`LawLedger`), so it is saved and goes on while they are away. In its own space the
---  realm's raiders spare a holder's ships (`spares`, one table lookup); anywhere else they raid everyone.
---  The player is hailed on coming here without a pass and can pay over the radio then (`hailing`,
---  `ProtectionCalls`), or later at any of its stations (`offerAt`, `buyPass`). The other
---  factions here buy theirs by the same rule, when raids would cost them more.
---- **Peace**: in its own space the realm punishes attacks on its ships by those not at war with it
---  (`keepsPeaceWith`), though every side is its enemy. Its law is the ruleset's "Freehold".
---- **Tolls** at its gates are the gate records' (`GalaxyGates`); `payToll` pays them.
---@class PirateRealmSystem
local PirateRealmSystem = Class("PirateRealmSystem", function(self)
    self:clear()
    EventBus:subscribe(Event.PreSim, self, self.onPreSim)
end)

---Forgets the system (its scene goes).
function PirateRealmSystem:clear()
    ---@type integer|nil The realm's live faction, and its history id
    self.realm, self.key = nil, nil
    ---@type table<integer, number> Who holds a pass (a faction's id, or an owner's without one) -> until when
    self.passes = {}
    ---@type number|nil When it hailed the player
    self.hailedAt = nil
    ---@type number|nil
    self.lastTick = nil
    FactionManager:setPeace({})
end

local function law() return require("Modules.Factions.Systems.LawSystem") end
local function liveHistory() return require("Modules.Strategy.Systems.LiveHistorySystem") end

---@return number Economy seconds
local function clock()
    return require("Modules.Economy.Systems.MarketplaceSystem"):now()
end

---@return Entity|nil
local function player()
    return require("Modules.Player.Managers.PlayerManager"):getPlayer()
end

---The game is in a system whose stations and gates are made: finds its pirate realm, and has it hail the
---player who comes without a pass (not one whose game was loaded here).
---@param game table The game state (`LimitTheoryRedux`)
function PirateRealmSystem:enter(game)
    self:refresh()
    if not self.realm or (game.loadJob and game.loadJob.kind ~= "jump") then return end
    if not self:playerPass() then
        self.hailedAt = clock()
        require("Modules.Player.Managers.PlayerFaction"):notify("hail", "HAIL", law():realmName(self.key),
            "Pay for protection, now or at one of our stations, and our raiders leave your ships alone.")
    end
end

---Finds the realm governing the system, and who holds its passes, again.
function PirateRealmSystem:refresh()
    local governor = TerritoryManager:systemGovernor()
    local key = governor and FactionManager:isMarauders(governor) and liveHistory().factionOf[governor.id] or 0
    if key == 0 then
        self.realm, self.key, self.passes = nil, nil, {}
        FactionManager:setPeace({})
        return
    end
    self.realm, self.key = governor.id, key
    local passes, now = {}, clock()
    local ledger = law():historyLedger()
    for _, row in pairs(ledger and ledger.rows or {}) do
        local till = row.realm == key and LawLedger.protectedUntil(row, now)
        if till then
            for _, id in ipairs(self:holdersOf(row.owner)) do passes[id] = till end
        end
    end
    self.passes = passes
    self:keepPeace()
end

---The realm and the sides that hold its pass hold their fire at each other, guns and all
---(`FactionManager:setPeace`): a faction's ships, or the player's own, flown and fleet.
function PirateRealmSystem:keepPeace()
    local peace, realm, now = {}, Registry:alive(self.realm), clock()
    local own = realm and realm:get(Factions.Faction):getTeam()
    local function between(team)
        peace[own], peace[team] = peace[own] or {}, peace[team] or {}
        peace[own][team], peace[team][own] = true, true
    end
    for id, till in pairs(own and self.passes or {}) do
        local holder = now < till and Registry:alive(id)
        local faction = holder and holder:get(Factions.Faction)
        if faction then
            between(faction:getTeam())
        elseif holder and holder == player() then
            between(FactionManager.PLAYER_TEAM)
            between(FactionManager.PLAYER_FLEET_TEAM)
        end
    end
    FactionManager:setPeace(peace)
end

---The ids a pass of an offender's key covers here: a faction's, and the player's own.
---@param owner string A `LawLedger` owner key
---@return integer[]
function PirateRealmSystem:holdersOf(owner)
    if owner == "player" then
        local person = player()
        local faction = person and FactionManager:factionOf(person)
        return { person and person.id, faction and faction.id }
    end
    local live = liveHistory().liveOf[tonumber(owner:match("^faction:(%d+)$"))]
    return { live and live.entity and live.entity.id }
end

---Whether a side holds a pass from faction `own`: it is the realm's, in its own space.
---@param own Entity|nil
---@param holder integer|nil A faction's id, or an owner's without one
---@return boolean
function PirateRealmSystem:passHeld(own, holder)
    if not self.realm or not own or own.id ~= self.realm then return false end
    local till = holder and self.passes[holder]
    return till ~= nil and clock() < till
end

---Whether a raider of faction `own` leaves a ship alone: it is the realm's, in its own space, and the
---ship's side holds a pass.
---@param own Entity|nil
---@param ship Entity
---@return boolean
function PirateRealmSystem:spares(own, ship)
    if not self.realm then return false end
    local faction, ownership = FactionManager:factionOf(ship), ship:get(Economy.Ownership)
    return self:passHeld(own, faction and faction.id or ownership and ownership:getOwner())
end

---Whether attacking a ship or a station of `victims` breaks the realm's peace: they are the realm's, in
---its own space, and the attacker is an independent or the player's faction. States at odds with it are
---at war, and no court of its own decides that.
---@param attackers Entity|nil The attacker's faction
---@param victims Entity|nil
---@return boolean
function PirateRealmSystem:keepsPeaceWith(attackers, victims)
    if not self.realm or not victims or victims.id ~= self.realm then return false end
    return attackers == nil or attackers:get(Factions.Faction):getType() == Enums.FactionType.Player
end

-- Protection -------------------------------------------------------------------------------------------

---The realm's name when an attack on `target` would end a pass of the player's side: the target is the
---realm's, and the player or their faction holds its pass. Nil otherwise.
---@param target Entity|nil
---@return string|nil
function PirateRealmSystem:passAgainst(target)
    local person = self.realm and player()
    local realm = person and target and FactionManager:factionOf(target)
    if not realm or realm.id ~= self.realm then return nil end
    local own = FactionManager:factionOf(person)
    if not self:passHeld(realm, person.id) and not (own and self:passHeld(realm, own.id)) then return nil end
    return law():realmName(self.key)
end

---Ends the pass of the player and of their faction here, without a refund, and the truce with it
---(`keepPeace`): the realm's guns and theirs take each other again.
function PirateRealmSystem:endPlayerPass()
    local person, ledger = player(), law():historyLedger()
    if not person or not ledger then return end
    local own = FactionManager:factionOf(person)
    for _, row in pairs(ledger.rows) do
        if row.realm == self.key then
            for _, id in ipairs(self:holdersOf(row.owner)) do
                if id == person.id or own and id == own.id then row.flags.protectedUntil = nil end
            end
        end
    end
    self:refresh()
end

---Buys a pass, or adds one's time to what is left of the last. When it ends, or nil and why not.
---@param owner string The holder's `LawLedger` key
---@param payer Entity
---@return number|nil till, string|nil why
function PirateRealmSystem:sell(owner, payer)
    local entry = self.key and law():realmEntry(self.key)
    local ledger = law():historyLedger()
    if not entry or not ledger or not Registry:hasEntity(entry.leader) then return nil, "no one here sells it" end
    if AccountManager:balanceOf(payer) < Config.passFee then return nil, "not enough credits" end
    if AccountManager:payUpTo(payer, entry.leader, Config.passFee, "protection") < Config.passFee then
        return nil, "the fee could not be paid"
    end
    local till = LawLedger.protect(ledger, owner, self.key, Config.passS, clock())
    Log.Info("[Law] %s pays %s for protection until %.0f", owner, law():realmName(self.key), till)
    self:refresh()
    return till
end

---The seconds left of the player's pass here, or nil without one.
---@return number|nil
function PirateRealmSystem:playerPass()
    local person = player()
    local till = person and self.passes[person.id]
    local left = till and till - clock() or 0
    return left > 0 and left or nil
end

---Whether the realm hailed the player in the last `seconds` and they have no pass yet.
---@param seconds number
---@return boolean
function PirateRealmSystem:hailing(seconds)
    if not self.realm or not self.hailedAt or self:playerPass() then return false end
    local since = clock() - self.hailedAt
    return since >= 0 and since <= seconds
end

---The player pays for protection, wherever they are in the realm's space.
---@return number|nil till, string|nil why
function PirateRealmSystem:payProtection()
    return self:sell("player", player())
end

---What the realm offers the player at a station: nil anywhere but at its own, in its own space.
---@param station Entity|nil
---@return { name: string, credits: number, seconds: number, left: number|nil }|nil
function PirateRealmSystem:offerAt(station)
    local faction = self.realm and station and FactionManager:factionOf(station)
    if not faction or faction.id ~= self.realm then return nil end
    return { name = law():realmName(self.key), credits = Config.passFee, seconds = Config.passS,
        left = self:playerPass() }
end

---The player pays for protection at a station of the realm.
---@param station Entity
---@return number|nil till, string|nil why
function PirateRealmSystem:buyPass(station)
    if not self:offerAt(station) then return nil, "no one here sells it" end
    return self:payProtection()
end

---Each faction of the history's here weighs a pass, once it has none: it pays when what it would lose to
---raiders over a pass's time, at the share lawless trade loses, is more than the fee.
function PirateRealmSystem:sellToFactions()
    for _, entry in ipairs(require("Modules.Spawning.Systems.SpawnerSystem").factions or {}) do
        local id = Registry:hasEntity(entry.entity) and entry.entity.id
        if id and id ~= self.realm and entry.history and not entry.visiting and not self.passes[id]
            and not FactionManager:isMarauders(entry.entity) and Registry:hasEntity(entry.leader) then
            local loss = AccountManager:earningRate(entry.leader) * Config.passS * LawlessnessConfig.lossShare
            local held = AccountManager:balanceOf(entry.leader)
            if loss > Config.passFee and held >= Config.passFee * Config.passReserve then
                self:sell("faction:" .. entry.history, entry.leader)
            end
        end
    end
end

-- Tolls ------------------------------------------------------------------------------------------------

---The player pays a gate's toll: all of it, or what they have (a gate strands no one). It goes to the
---owner's leader when the owner is in the live system, else into its treasury in the history.
---@param toll number
---@param owner integer|nil The gate's owner, a history id
---@return number paid
function PirateRealmSystem:payToll(toll, owner)
    local person = player()
    local account = person and AccountManager:accountOf(person)
    if not account or toll <= 0 then return 0 end
    local entry = owner and law():realmEntry(owner)
    if entry and Registry:hasEntity(entry.leader) then
        return AccountManager:payUpTo(person, entry.leader, toll, "toll")
    end
    local paid = math.floor(math.min(toll, AccountManager:balanceOf(person)))
    if paid <= 0 or not AccountManager:withdraw(account, paid, "toll") then return 0 end
    local model = liveHistory():model()
    local faction = model and owner and model.factions[owner]
    if faction then faction.treasury = faction.treasury + paid end
    return paid
end

---@param e EventData
function PirateRealmSystem:onPreSim(e)
    if e:deltaTime() <= 0 then return end
    local now = clock()
    -- A loaded world's clock may be behind the last one's: that is due too.
    if self.lastTick and now >= self.lastTick and now - self.lastTick < Config.tickS then return end
    self.lastTick = now
    self:refresh()
    if self.realm then self:sellToFactions() end
end

return PirateRealmSystem()

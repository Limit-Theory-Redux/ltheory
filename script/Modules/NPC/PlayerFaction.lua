local Polities = require("Modules.NPC.Polities")
local PlayerStations = require("Modules.Economy.Managers.PlayerStations")
local PlayerForces = require("Modules.Economy.Managers.PlayerForces")
local PlayerWallet = require("Modules.Economy.Managers.PlayerWallet")
local Reputation = require("Modules.NPC.Reputation")
local Copy = require("Shared.Copy")

--- Endgame player-founded faction & hybrid system sovereignty manager.
---
--- Once the player deploys at least one outpost and pays the Charter Fee, they
--- can found their own faction (custom name, tag, and Galaxy Map color) as a
--- real Polity in `Polities.lua`. Any system in the galaxy can then be claimed
--- via two complementary paths:
---   1. Influence: the player's share of a system's contest (Polities,
---      Influence.lua) grows with what they do there; once it leads, the
---      system can be claimed from anywhere for a fee (`claim`).
---   2. Military Siege: trigger a Sovereignty Siege in-system and defeat the
---      current owner's Capital Defence Fleet to flip the system for free.
---
--- Owned systems pay passive sovereignty tariffs every 60s, scaled by the
--- player's share and deployed outposts, and neighbouring NPC polities push back with border
--- raids when you encroach on their space.

--- The faction's research (its doctrine and the rest), required late: it
--- requires this.
---@return SovereignResearch
local function research() return require("Modules.NPC.SovereignResearch") end

---@class (exact) PlayerFactionSave
---@field founded boolean
---@field path "lawful"|"pirate"
---@field name string
---@field colorIndex number
---@field capitalSystemId integer|nil
---@field taxTimer number
---@field influenceTimer number
---@field totalTaxEarned number
---@field pendingSiegeSystemId integer|nil

---@class (exact) PlayerFaction
---@field founded boolean
---@field path "lawful"|"pirate"
---@field name string
---@field colorIndex number
---@field capitalSystemId integer|nil
---@field taxTimer number
---@field influenceTimer number
---@field totalTaxEarned number
---@field pendingSiegeSystemId integer|nil
---@field activeSiege { systemId: integer, ownerId: string, ownerName: string, records: NpcRecord[], total: integer }|nil
---@field POLITY_ID string
---@field CHARTER_COST number
---@field BLACK_FLAG_COST number
---@field FORTIFY_COST number
---@field FORTIFY_GAIN number
---@field TAX_INTERVAL number
---@field SIEGE_STANDING number
---@field TRUCE_COST number
---@field TRUCE_ROUNDS integer
---@field PACT_COST number
---@field PACT_MIN_STANDING number
---@field COLORS { name: string, rgb: number[] }[]
local PlayerFaction = {
    founded = false,
    --- "lawful" (a realm's charter) or "pirate" (the Black Flag: a clan)
    path = "lawful",
    name = "Vanguard Syndicate",
    colorIndex = 1,
    capitalSystemId = nil, ---@type integer|nil
    taxTimer = 0,
    influenceTimer = 0,
    totalTaxEarned = 0,
    pendingSiegeSystemId = nil, ---@type integer|nil
    ---@type { systemId: integer, ownerId: string, ownerName: string, records: NpcRecord[], total: integer }|nil
    activeSiege = nil,
}

PlayerFaction.POLITY_ID = "player_polity"
PlayerFaction.CHARTER_COST = 250000
--- Raising the Black Flag: cheaper, but it takes a name among the pirates
--- and a den in lawless or contested space
PlayerFaction.BLACK_FLAG_COST = 120000
PlayerFaction.FORTIFY_COST = 35000
PlayerFaction.FORTIFY_GAIN = 0.15
PlayerFaction.TAX_INTERVAL = 60
--- What winning a siege costs with the system's old owner
PlayerFaction.SIEGE_STANDING = 0.25
--- Diplomatic treaty costs and duration
PlayerFaction.TRUCE_COST = 45000
PlayerFaction.TRUCE_ROUNDS = 20
PlayerFaction.PACT_COST = 60000
PlayerFaction.PACT_MIN_STANDING = 0.0

--- High-contrast, colorblind-friendly territory palette.
PlayerFaction.COLORS = {
    { name = "Gold",   rgb = { 1.00, 0.80, 0.22 } },
    { name = "Teal",   rgb = { 0.20, 0.86, 0.78 } },
    { name = "Coral",  rgb = { 0.96, 0.42, 0.34 } },
    { name = "Sky",    rgb = { 0.36, 0.72, 1.00 } },
    { name = "Lime",   rgb = { 0.56, 0.92, 0.36 } },
    { name = "Orchid", rgb = { 0.90, 0.45, 0.88 } },
}

function PlayerFaction:reset()
    self.founded = false
    self.path = "lawful"
    self.name = "Vanguard Syndicate"
    self.colorIndex = 1
    self.capitalSystemId = nil
    self.taxTimer = 0
    self.influenceTimer = 0
    self.totalTaxEarned = 0
    self.pendingSiegeSystemId = nil
    self.activeSiege = nil
end

---@return number[]
function PlayerFaction:color()
    local entry = self.COLORS[self.colorIndex] or self.COLORS[1]
    return entry.rgb
end

---@return integer[]
function PlayerFaction:ownedSystems()
    if not self.founded then return {} end
    return Polities:systemsHeldBy(self.POLITY_ID)
end

---@param systemId integer
---@return boolean
function PlayerFaction:ownsSystem(systemId)
    if not self.founded then return false end
    local owner = Polities:ownerOf(systemId)
    return owner ~= nil and owner.id == self.POLITY_ID
end

--- Tariff rate (credits per minute) generated by one owned system.
---@param systemId integer
---@return number
function PlayerFaction:systemTariffPerMin(systemId)
    if not self:ownsSystem(systemId) then return 0 end
    local ctrl = Polities:shareOf(systemId, self.POLITY_ID)
    local outposts = #PlayerStations:inSystem(systemId)
        + require("Modules.Economy.Managers.StationEquity"):majoritiesIn(systemId)
        + require("Modules.NPC.PirateLord"):seizedIn(systemId)
    return math.floor((1200 * math.max(0.25, ctrl) + 400 * outposts) * research():scale("tariff") + 0.5)
end

--- Total tariff income per hour across all owned systems.
---@return number
function PlayerFaction:totalTariffPerHour()
    local perMin = 0
    for _, sysId in ipairs(self:ownedSystems()) do
        perMin = perMin + self:systemTariffPerMin(sysId)
    end
    return perMin * 60
end

--- Number of player combat/garrison units stationed in `systemId`.
---@param systemId integer
---@return integer
function PlayerFaction:garrisonCount(systemId)
    local n = 0
    for _, unit in pairs(PlayerForces.units) do
        if unit.systemId == systemId and PlayerForces.isCombat(unit.kind) then
            n = n + 1
        end
    end
    return n
end

--- Whether the player's faction flies the Black Flag (a clan).
---@return boolean
function PlayerFaction:isPirate()
    return self.founded and self.path == "pirate"
end

--- The player's pirate dens: hideouts they stormed and seized
--- (PirateLord), and outposts in a contested or lawless system that is no
--- realm's capital.
---@return {systemId: integer}[]
function PlayerFaction:dens()
    ---@type { systemId: integer }[]
    local out = {}
    for _, den in ipairs(require("Modules.NPC.PirateLord"):dens()) do out[#out + 1] = den end
    for _, st in ipairs(PlayerStations:all()) do
        local owner = Polities:ownerOf(st.systemId)
        if Polities:hostilityOf(st.systemId) >= 3 and not (owner and owner.capital == st.systemId) then
            out[#out + 1] = st
        end
    end
    return out
end

--- What founding takes on a path: { met, text, note } each.
---@param path string "lawful" or "pirate"
---@return {met: boolean, text: string, note: string}[]
function PlayerFaction:requirements(path)
    local Infamy = require("Modules.NPC.Infamy")
    if path == "pirate" then
        local want = Infamy:rankAt(Config.game.infamy.blackFlag)
        local dens = #self:dens()
        return {
            { met = Infamy:level() >= Config.game.infamy.blackFlag,
              text = string.format("Infamy: be known as a %s", want.name),
              note = Infamy:level() >= Config.game.infamy.blackFlag
                  and string.format("%s now", (Infamy:rank()).name)
                  or string.format("%s now, %d of %d", (Infamy:rank()).name, math.floor(Infamy.points), want.at) },
            { met = dens > 0, text = "A den: a seized hideout, or an outpost in contested or lawless space",
              note = string.format("%d qualify", dens) },
            { met = PlayerWallet.balance >= self.BLACK_FLAG_COST,
              text = "Arms and crews: " .. PlayerWallet.format(self.BLACK_FLAG_COST),
              note = "wallet " .. PlayerWallet.format(PlayerWallet.balance) },
        }
    end
    local outposts = #PlayerStations:all()
    local Renown = require("Modules.NPC.Renown")
    local cost = self:charterCost()
    return {
        { met = outposts >= 1, text = "Deploy at least one player outpost", note = string.format("%d deployed", outposts) },
        { met = PlayerWallet.balance >= cost,
          text = "Charter fee of " .. PlayerWallet.format(cost),
          note = "wallet " .. PlayerWallet.format(PlayerWallet.balance)
              .. (Renown:deputised() and "  ·  a realm vouches for you" or "") },
    }
end

--- The lawful charter's fee: less once a realm vouches for the player
--- (Renown:deputised).
---@return number
function PlayerFaction:charterCost()
    local Renown = require("Modules.NPC.Renown")
    if not Renown:deputised() then return self.CHARTER_COST end
    return math.floor(self.CHARTER_COST * (1 - Config.game.renown.deputyDiscount))
end

--- Found the player's own faction: a realm by charter (an outpost and
--- CHARTER_COST), or a pirate clan under the Black Flag (infamy, a den,
--- BLACK_FLAG_COST). A clan's founding turns every realm against the player.
---@param name string
---@param colorIndex integer
---@param preferredSystemId integer|nil
---@param path string|nil "lawful" (default) or "pirate"
---@return boolean ok, string|nil reason
function PlayerFaction:found(name, colorIndex, preferredSystemId, path)
    if self.founded then return false, "faction already founded" end
    path = path == "pirate" and "pirate" or "lawful"
    for _, r in ipairs(self:requirements(path)) do
        if not r.met then return false, r.text:lower() end
    end
    local cleanName = (name or ""):match("^%s*(.-)%s*$")
    if #cleanName < 3 then
        return false, "faction name must be at least 3 characters"
    end
    local seats = path == "pirate" and self:dens() or PlayerStations:all()
    local cost = path == "pirate" and self.BLACK_FLAG_COST or self:charterCost()
    if not PlayerWallet:remove(cost, (path == "pirate" and "Black Flag (" or "Faction Charter (") .. cleanName .. ")") then
        return false, "not enough credits"
    end

    -- The capital (a pirate's den): the preferred system if it has a seat there
    local capSys = seats[1].systemId
    if preferredSystemId then
        for _, st in ipairs(seats) do
            if st.systemId == preferredSystemId then
                capSys = preferredSystemId
                break
            end
        end
    end

    self.founded = true
    self.path = path
    self.name = cleanName
    self.colorIndex = math.max(1, math.min(#self.COLORS, colorIndex or 1))
    self.capitalSystemId = capSys

    local Factions = require("Modules.NPC.Factions")
    Polities:registerPlayerPolity(self.name, self.name, self:color(), capSys,
        path == "pirate" and Factions.Pirate or Factions.Security)
    Polities:claimForPlayer(capSys, 0.72)
    if path == "pirate" then
        -- The realms answer the Black Flag: hostile, every one (their
        -- ships follow the standing, and it no longer cools: see heldGrudge)
        local hostile = Config.game.dispoHostileThreshold - 0.05
        for _, polity in ipairs(Polities.list) do
            if polity.kind == Factions.Security and not polity.isPlayer then
                Reputation:set(polity.id, math.min(Reputation:get(polity.id), hostile))
                Polities:setStance(self.POLITY_ID, polity.id, "war")
            end
        end
    else
        for _, polity in ipairs(Polities.list) do
            if not polity.isPlayer then
                if polity.kind == Factions.Pirate or Reputation:isHostile(polity.id) then
                    Polities:setStance(self.POLITY_ID, polity.id, "war")
                else
                    Polities:setStance(self.POLITY_ID, polity.id, "pact")
                end
            end
        end
    end
    return true, nil
end

--- Whether a faction's grudge against the player holds (never cools, no
--- reparations taken): the realms, while the player flies the Black Flag
--- without an active truce.
---@param faction string
---@return boolean
function PlayerFaction:heldGrudge(faction)
    local Factions = require("Modules.NPC.Factions")
    if not self:isPirate() or Factions.kind(faction) ~= Factions.Security then
        return false
    end
    return not Polities:isTruce(self.POLITY_ID, faction)
end

---@class (exact) PlayerDiplomacyStatus
---@field stance DiplomacyStance
---@field truceRemaining integer
---@field exhaustion number
---@field canTruce boolean
---@field truceCost number
---@field truceReason string|nil
---@field canPact boolean
---@field pactCost number
---@field pactReason string|nil
---@field canDeclareWar boolean
---@field warReason string|nil

--- Bilateral diplomacy summary and action eligibility between the player's
--- founded faction and an NPC polity.
---@param polityId string
---@return PlayerDiplomacyStatus|nil
function PlayerFaction:diplomacyStatus(polityId)
    if not self.founded then return nil end
    local target = Polities.byId[polityId]
    if not target or target.isPlayer then return nil end
    local stance = Polities:stance(self.POLITY_ID, polityId)
    local truceRem = Polities:truceRemaining(self.POLITY_ID, polityId)
    local ex = Polities:exhaustionOf(polityId)

    local canTruce, truceReason = false, nil
    if stance == "war" or stance == "rivalry" then
        canTruce = true
    elseif stance == "truce" then
        truceReason = "truce already active"
    else
        truceReason = "already in a pact"
    end

    local canPact, pactReason = false, nil
    if stance == "pact" or stance == "alliance" then
        pactReason = "pact already active"
    elseif stance == "war" then
        pactReason = "sign a truce first"
    elseif self:isPirate() and target.kind == "security" then
        pactReason = "realms refuse pacts with the Black Flag"
    elseif Reputation:get(polityId) < self.PACT_MIN_STANDING then
        pactReason = "standing too low"
    else
        canPact = true
    end

    local canWar = stance ~= "war"
    local warReason = canWar and nil or "already at war"

    return {
        stance = stance,
        truceRemaining = truceRem,
        exhaustion = ex,
        canTruce = canTruce,
        truceCost = self.TRUCE_COST,
        truceReason = truceReason,
        canPact = canPact,
        pactCost = self.PACT_COST,
        pactReason = pactReason,
        canDeclareWar = canWar,
        warReason = warReason,
    }
end

--- Sign a timed ceasefire truce with an NPC polity.
---@param polityId string
---@return boolean ok, string|nil reason
function PlayerFaction:signTruce(polityId)
    local st = self:diplomacyStatus(polityId)
    if not st then return false, "found your faction first" end
    if not st.canTruce then return false, st.truceReason or "cannot sign truce" end
    local target = Polities.byId[polityId]
    if not PlayerWallet:remove(st.truceCost, "Truce (" .. target.name .. ")") then
        return false, "not enough credits"
    end
    local untilRound = Polities.rounds + self.TRUCE_ROUNDS
    Polities:setStance(self.POLITY_ID, polityId, "truce", untilRound)
    Reputation:applyTruce(polityId)
    Polities:say(string.format("%s signed a timed truce with %s (%s).",
        self.name, target.name, Copy.plural(self.TRUCE_ROUNDS, "round")), self:color(), nil)
    return true, nil
end

--- Sign a non-aggression / trade pact with an NPC polity.
---@param polityId string
---@return boolean ok, string|nil reason
function PlayerFaction:signPact(polityId)
    local st = self:diplomacyStatus(polityId)
    if not st then return false, "found your faction first" end
    if not st.canPact then return false, st.pactReason or "cannot sign pact" end
    local target = Polities.byId[polityId]
    if not PlayerWallet:remove(st.pactCost, "Trade Pact (" .. target.name .. ")") then
        return false, "not enough credits"
    end
    Polities:setStance(self.POLITY_ID, polityId, "pact")
    Reputation:applyPact(polityId)
    Polities:say(string.format("%s signed a non-aggression pact with %s.",
        self.name, target.name), self:color(), nil)
    return true, nil
end

--- Declare war on an NPC polity.
---@param polityId string
---@return boolean ok, string|nil reason
function PlayerFaction:declareWar(polityId)
    local st = self:diplomacyStatus(polityId)
    if not st then return false, "found your faction first" end
    if not st.canDeclareWar then return false, st.warReason or "already at war" end
    local target = Polities.byId[polityId]
    Polities:setStance(self.POLITY_ID, polityId, "war")
    Reputation:applyWar(polityId)
    Polities:say(string.format("%s declared war on %s!", self.name, target.name),
        { 1.0, 0.38, 0.30 }, nil, true)
    return true, nil
end

--- What claiming a system costs: a base plus its tariffs for
--- `claim.tariffHours` hours, less the wider the player's lead.
---@param systemId integer
---@return number
function PlayerFaction:claimCost(systemId)
    local cc = Config.game.influence.claim
    local mine = Polities:shareOf(systemId, Polities.PLAYER)
    local _, next = 0, 0
    for _, s in ipairs(Polities:sharesOf(systemId)) do
        if s.id ~= Polities.PLAYER then next = s.share break end
    end
    local lead = math.max(0, mine - next)
    local perHour = (1200 * math.max(0.25, mine) + 400 * #PlayerStations:inSystem(systemId)) * 60
    local cost = (cc.base + perHour * cc.tariffHours * (1 - math.min(1, lead))) * research():scale("claimCost")
    return math.floor(cost / 500 + 0.5) * 500
end

--- Whether the player may claim a system now, and if not why.
---@param systemId integer
---@return boolean, string|nil reason
function PlayerFaction:canClaim(systemId)
    if not self.founded then return false, "found your faction first" end
    if self:ownsSystem(systemId) then return false, "you already hold this system" end
    local owner = Polities:ownerOf(systemId)
    if owner and owner.capital == systemId then return false, "a capital is never given up" end
    local leads, rounds = Polities:playerLeads(systemId)
    if not leads then return false, "your share does not lead there" end
    if rounds < Config.game.influence.claimRounds then
        return false, "your lead is too new (a few more minutes)"
    end
    return true, nil
end

--- The systems the player may claim now, sorted.
---@return integer[]
function PlayerFaction:claimable()
    ---@type integer[]
    local out = {}
    if not self.founded then return out end
    for id in pairs(Polities.hold) do
        if self:canClaim(id) then out[#out + 1] = id end
    end
    table.sort(out)
    return out
end

--- What a claim costs in standing with the system's owner (none for a
--- system nobody else holds).
---@param systemId integer
---@return StandingChange[]
function PlayerFaction:claimStanding(systemId)
    local prev = Polities:ownerOf(systemId)
    if not prev or prev.isPlayer then return {} end
    return { { faction = prev.id,
        delta = -Config.game.influence.claim.standingPerShare * Polities:controlOf(systemId) } }
end

--- What a siege costs in standing with the system's owner.
---@param systemId integer
---@return StandingChange[]
function PlayerFaction:siegeStanding(systemId)
    local prev = Polities:ownerOf(systemId)
    if not prev or prev.isPlayer then return {} end
    return { { faction = prev.id, delta = -self.SIEGE_STANDING } }
end

--- What founding costs in standing: the Black Flag turns every realm.
---@param path string "lawful" or "pirate"
---@return StandingChange[]
function PlayerFaction:foundStanding(path)
    ---@type StandingChange[]
    local out = {}
    if path ~= "pirate" then return out end
    local Factions = require("Modules.NPC.Factions")
    for _, polity in ipairs(Polities.list) do
        if polity.kind == Factions.Security and not polity.isPlayer then
            out[#out + 1] = { faction = polity.id, hostile = true }
        end
    end
    return out
end

--- Claim a system the player's share leads: its council takes the charter
--- for the fee, and the old owner remembers it.
---@param systemId integer
---@return boolean ok, string|nil reason
function PlayerFaction:claim(systemId)
    local ok, why = self:canClaim(systemId)
    if not ok then return false, why end
    local cost = self:claimCost(systemId)
    local changes = self:claimStanding(systemId)
    if not PlayerWallet:remove(cost, "System claim") then return false, "not enough credits" end
    for _, c in ipairs(changes) do Reputation:modify(c.faction, c.delta) end
    Polities:claimForPlayer(systemId, Polities:shareOf(systemId, Polities.PLAYER))
    return true, nil
end

--- What fortifying a system costs (less under the Bastion Doctrine).
---@return number
function PlayerFaction:fortifyCost()
    return math.floor(self.FORTIFY_COST * research():scale("fortifyCost") + 0.5)
end

--- Control share gained from fortifying a system (more under the Bastion Doctrine).
---@return number
function PlayerFaction:fortifyGain()
    return self.FORTIFY_GAIN * research():scale("fortifyGain")
end

--- Fortify control in an owned system (+fortifyGain() control for fortifyCost()).
---@param systemId integer
---@return boolean ok, string|nil reason, number|nil gain
function PlayerFaction:fortify(systemId)
    if not self.founded or not self:ownsSystem(systemId) then
        return false, "system not owned by your faction", nil
    end
    if Polities:controlOf(systemId) >= 0.99 then
        return false, "control is already at 100%", nil
    end
    if not PlayerWallet:remove(self:fortifyCost(), "System Fortification") then
        return false, "not enough credits", nil
    end
    local gain = self:fortifyGain()
    Polities:fortify(systemId, gain)
    return true, nil, gain
end

--- Schedule a Military Siege in `systemId`. Spawns the defence fleet once in space.
---@param systemId integer
---@return boolean ok, string|nil reason
function PlayerFaction:scheduleSiege(systemId)
    if not self.founded then return false, "found your faction first" end
    if self:ownsSystem(systemId) then return false, "you already hold this system" end
    local owner = Polities:ownerOf(systemId)
    if owner and owner.capital == systemId then return false, "a capital is never given up" end
    if self.activeSiege and self.activeSiege.systemId == systemId then
        return false, "siege already underway in this system"
    end
    if owner and not owner.isPlayer then
        Polities:escalateHostility(self.POLITY_ID, owner.id, {
            action = "siege",
            systemId = systemId,
            exhaustion = 0.04,
        })
    end
    self.pendingSiegeSystemId = systemId
    require("Modules.NPC.SovereignCampaign"):syncTheaters()
    return true, nil
end

--- Spawn the current system owner's Sovereignty Defence Fleet near the player.
---@param game Meridian
---@param systemId integer
function PlayerFaction:launchSiegeFleet(game, systemId)
    if not game or not game.npcs then return end
    local shipPos = game:shipPosition()
    if not shipPos then return end
    local owner = Polities:ownerOf(systemId)
    local ownerName = owner and owner.name or "Local Defense"
    local ownerId = owner and owner.id or "pirate"

    if owner and not owner.isPlayer then
        Polities:escalateHostility(self.POLITY_ID, owner.id, {
            action = "siege",
            systemId = systemId,
            game = game,
            exhaustion = 0.04,
        })
    end

    -- (weaker against a Vanguard Doctrine)
    local weak = research():scale("siegeDefenders")
    local campaign = require("Modules.NPC.SovereignCampaign")
    local records = campaign:spawnDefenseWave(game, systemId, {
        isSiege = true,
        count = 3,
        flagship = true,
        weakScale = weak,
        anchor = shipPos,
    })

    if #records > 0 then
        self.activeSiege = {
            systemId = systemId,
            ownerId = ownerId,
            ownerName = ownerName,
            records = records,
            total = #records,
        }
        campaign:registerSiege(systemId, ownerId, ownerName, records)
        game:alert("SIEGE", string.format("Siege: %s sends %s to defend the system. Destroy them and it is yours.",
            ownerName, Copy.plural(#records, "ship")), { 1.0, 0.45, 0.25 })
    end
end

--- Called when an NPC ship is destroyed; advances active Military Siege.
---@param game Meridian
---@param record NpcRecord|nil
function PlayerFaction:onNpcKilled(game, record)
    local siege = self.activeSiege
    if not siege or not record or record.siegeSystemId ~= siege.systemId then return end
    local alive = 0
    for _, r in ipairs(siege.records) do
        if r ~= record and r.entity and r.entity:isValid() and not r.dead then
            alive = alive + 1
        end
    end
    if alive > 0 then
        game:notify(string.format("Siege: %d defender%s left.",
            alive, alive == 1 and "" or "s"), { 1.0, 0.78, 0.30 })
    else
        local sysId = siege.systemId
        local prevId = siege.ownerId
        self.activeSiege = nil
        if prevId and prevId ~= self.POLITY_ID then
            Reputation:modify(prevId, -self.SIEGE_STANDING)
            Polities:addExhaustion(prevId, 0.15)
            Polities:addExhaustion(self.POLITY_ID, 0.05)
        end
        Polities:claimForPlayer(sysId, 0.75)
        require("Modules.NPC.SovereignCampaign"):completeSiege(sysId)
        local sysName = game.galaxy and game.galaxy.systems[sysId] and game.galaxy.systems[sysId].name or "this system"
        game:alert("SYSTEM CLAIMED", string.format("%s now belongs to %s.", sysName, self.name), self:color())
        require("Shared.Audio.ShipVoice").play("system_claimed")
    end
end

--- Per-frame update: ticks passive sovereignty tariffs and launches pending sieges.
---@param game Meridian
---@param dt number
function PlayerFaction:update(game, dt)
    -- Outposts build influence (goodwill before founding) every minute
    self.influenceTimer = (self.influenceTimer or 0) + dt
    if self.influenceTimer >= self.TAX_INTERVAL then
        local minutes = self.influenceTimer / 60
        self.influenceTimer = 0
        ---@type integer[]
        local where = {}
        for _, st in ipairs(PlayerStations:all()) do where[#where + 1] = st.systemId end
        for _, den in ipairs(require("Modules.NPC.PirateLord"):dens()) do where[#where + 1] = den.systemId end
        require("Modules.NPC.Influence").outposts(where, minutes)
    end
    if not self.founded then return end

    -- Launch pending Military Siege once the player is in space in the target system
    local pendingSys = self.pendingSiegeSystemId
    if pendingSys and game.currentSystemId == pendingSys
        and not game.docked and not game.jump and not game.playerDead then
        self.pendingSiegeSystemId = nil
        self:launchSiegeFleet(game, pendingSys)
    end

    -- Clear active siege if player jumped out of the contested system
    if self.activeSiege and game.currentSystemId ~= self.activeSiege.systemId then
        local abandonedSys = self.activeSiege.systemId
        self.activeSiege = nil
        require("Modules.NPC.SovereignCampaign"):completeSiege(abandonedSys)
    end

    -- Passive system sovereignty tariffs every TAX_INTERVAL seconds
    self.taxTimer = (self.taxTimer or 0) + dt
    if self.taxTimer >= self.TAX_INTERVAL then
        local ticks = math.floor(self.taxTimer / self.TAX_INTERVAL)
        self.taxTimer = self.taxTimer - ticks * self.TAX_INTERVAL
        local owned = self:ownedSystems()
        local totalEarned = 0
        for _, sysId in ipairs(owned) do
            totalEarned = totalEarned + self:systemTariffPerMin(sysId) * ticks
            -- Stationed outposts + combat garrisons gently reinforce control
            local boost = ((#PlayerStations:inSystem(sysId) * 0.008) + (self:garrisonCount(sysId) * 0.006))
                * research():scale("garrison")
            if boost > 0 then Polities:fortify(sysId, boost * ticks) end
        end
        if totalEarned > 0 then
            PlayerWallet:add(totalEarned, self.name .. " system tariffs")
            self.totalTaxEarned = (self.totalTaxEarned or 0) + totalEarned
        end
    end
end

---@return PlayerFactionSave
function PlayerFaction:snapshot()
    return {
        influenceTimer = self.influenceTimer,
        pendingSiegeSystemId = self.pendingSiegeSystemId,
        founded = self.founded,
        path = self.path,
        name = self.name,
        colorIndex = self.colorIndex,
        capitalSystemId = self.capitalSystemId,
        taxTimer = self.taxTimer,
        totalTaxEarned = self.totalTaxEarned,
    }
end

---@param data PlayerFactionSave|nil
function PlayerFaction:restore(data)
    self:reset()
    if not data then return end
    self.founded = data.founded == true
    self.path = data.path == "pirate" and "pirate" or "lawful"
    if type(data.name) == "string" and #data.name > 0 then self.name = data.name end
    self.colorIndex = tonumber(data.colorIndex) or 1
    self.capitalSystemId = data.capitalSystemId
    self.taxTimer = tonumber(data.taxTimer) or 0
    self.influenceTimer = tonumber(data.influenceTimer) or 0
    self.pendingSiegeSystemId = data.pendingSiegeSystemId
    self.totalTaxEarned = tonumber(data.totalTaxEarned) or 0
    if self.founded then
        local Factions = require("Modules.NPC.Factions")
        Polities:registerPlayerPolity(self.name, self.name, self:color(), self.capitalSystemId,
            self.path == "pirate" and Factions.Pirate or Factions.Security)
    end
end

return PlayerFaction

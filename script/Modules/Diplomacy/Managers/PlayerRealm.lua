local Registry = require("Core.ECS.Registry")
local ConstructComponents = require("Modules.Constructs.Components")
local Economy = require("Modules.Economy.Components")
local Factions = require("Modules.Factions.Components")
local FactionManager = require("Modules.Factions.Managers.FactionManager")
local Character = require("Shared.History.Character")
local LawLedger = require("Shared.Law.LawLedger")
local LiveMarket = require("Shared.Strategy.LiveMarket")

-- Design: doc/script/diplomacy.md ("The player in the history")

local function live() return require("Modules.Strategy.Systems.LiveHistorySystem") end
local function playerFaction() return require("Modules.Player.Managers.PlayerFaction") end
local function playerManager() return require("Modules.Player.Managers.PlayerManager") end

---What the player and their faction are, read from the running game for the history (`PlayerParty`): who they are,
---their armed ships and stations here and in other systems, their money, whom they are sworn to, and which factions
---here fight them.
---@class PlayerRealm
local PlayerRealm = {}

local function weightOf(kind) return require("Shared.Economy.HullClasses"):weightOf(kind) end

---The goods a station makes, added to `made`.
local function goodsOf(station, made)
    local production = station:get(Economy.Production)
    for _, line in ipairs(production and production:getLines() or {}) do
        for _, stack in ipairs(line.recipe.outputs) do
            local good = LiveMarket.goodOf(stack.item.id)
            if good then made[good] = true end
        end
    end
end

---Which of the factions here fight the player, by history id.
---@return table<integer, boolean>
function PlayerRealm.hostile()
    local out, own = {}, playerFaction():get()
    local LawSystem = require("Modules.Factions.Systems.LawSystem")
    for id, entry in pairs(live().liveOf) do
        if Registry:hasEntity(entry.entity) then
            local team = own and own:get(Factions.Faction):getTeam() or FactionManager.PLAYER_TEAM
            out[id] = own ~= nil and FactionManager:relation(own, entry.entity) <= Config.game.dispoHostileThreshold
                or FactionManager:hunting(entry.entity, team)
                or LawLedger.status(LawSystem:rowOf("player", id), LawSystem:lawOfRealm(id)) == "hunted"
        end
    end
    return out
end

---@return PlayerFacts|nil facts Nil without a player
function PlayerRealm.facts()
    local PlayerManager, history = playerManager(), live()
    local model = history:model()
    if not PlayerManager:getPlayer() or not model then return nil end
    local PlayerFleet = require("Modules.Player.Managers.PlayerFleet")
    local PlayerStations = require("Modules.Player.Managers.PlayerStations")
    local FarAssets = require("Modules.Player.Managers.FarAssets")
    local person, faction = PlayerManager:person(), playerFaction():get()
    local fleet, stations, made = 0, {}, {}
    local flown = PlayerManager:getShip()
    if flown and Registry:hasEntity(flown) and flown:get(ConstructComponents.WeaponControl) then fleet = fleet + 1 end
    for _, row in ipairs(PlayerFleet:ships()) do
        if row.armed then fleet = fleet + weightOf(row.kind) end
    end
    for _, station in ipairs(PlayerStations.here()) do
        if history.system then stations[history.system] = (stations[history.system] or 0) + 1 end
        goodsOf(station, made)
    end
    -- What is in other systems is kept as records: a ship counts as one, whatever it is.
    for system, records in pairs(FarAssets.bySystem) do
        for _, record in ipairs(records) do
            fleet = fleet + math.max(0, record.ships - (record.lost or 0))
            if record.credits then stations[system] = (stations[system] or 0) + record.stations end
        end
    end
    local makes = {}
    for good in pairs(made) do makes[#makes + 1] = good end
    table.sort(makes)
    local facts = { fleet = fleet, treasury = PlayerManager:credits(), stations = stations, makes = makes,
        hostile = PlayerRealm.hostile(), home = history.system }
    if person then
        facts.given, facts.family = person.givenName, person.familyName ~= "" and person.familyName or nil
        facts.traits, facts.born = Character.words(person.traits or {}), person.born
    end
    if faction then
        facts.name = "the " .. (faction:get(Factions.Faction):getName():gsub("^the ", ""))
        local allegiance = faction:get(Factions.Allegiance)
        if allegiance then
            facts.loyalty = allegiance:getLoyalty()
            for id, f in ipairs(model.factions) do
                if f.alive and f.name:gsub("^the ", "") == allegiance:getLiegeName() then facts.liege = id end
            end
        end
    end
    return facts
end

---The history knows the player's live faction by the faction it keeps for it: what it does counts as that one's.
function PlayerRealm.link()
    local history, faction = live(), playerFaction():get()
    local model = history:model()
    local id = model and model.player and model.player.faction
    if faction and id and model.factions[id].alive then history.factionOf[faction.id] = id end
end

return PlayerRealm

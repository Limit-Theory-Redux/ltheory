local Polities = require("Modules.NPC.Polities")

--- The player's influence: what they do, turned into their share of a
--- system's contest (Polities `gain`, Config.game.influence). Every hook
--- here is a single call from where the thing happens, so the amounts live
--- in one place.
---
---   contracts   a station contract done (more when it filled a shortage)
---   bounties    vouchers cashed, by the tiers of the targets
---   trade       market fills, by value (more for goods a station is short
---               of); the guild takes a cut of trade's influence too
---   outposts    each outpost of the player's, every minute
---   charting    a signal named by a scan (an anomaly, a site, a zone)
---   intel       data decoded at a station (leads, coordinates)
---   relief      a relief appeal met (Modules/Economy/Managers/Relief.lua)
---   equity      stakes in the system's stations (StationEquity.lua)
---@class (exact) Influence
---@field contract fun(contract: Contract)
---@field bounties fun(tiers: integer)
---@field trade fun(gross: number, wanted: boolean)
---@field outposts fun(systemIds: integer[], minutes: number)
---@field terrorizes fun(): boolean
---@field terror fun(kind: string)
---@field plunder fun()
---@field chart fun()
---@field intel fun()
local Influence = {}

---@return table<string, number>
local function gains()
    return Config.game.influence.gains
end

--- A contract done in the system being played.
---@param contract Contract
function Influence.contract(contract)
    local g = gains()
    local systemId = contract.issuerSystem or Polities.currentId
    local amount = g.contract * (contract.shortage and g.shortage or 1)
    -- A system the player brought relief to counts their work for more
    if require("Modules.Economy.Managers.Relief"):isGrateful(systemId) then
        amount = amount * Config.game.relief.gratefulContracts
    end
    Polities:gain(systemId, amount, "contracts")
end

--- Bounty vouchers cashed here, of targets `tiers` tiers in all.
---@param tiers integer
function Influence.bounties(tiers)
    if tiers <= 0 then return end
    Polities:gain(Polities.currentId, gains().bountyPerTier * tiers, "bounties")
end

--- A market fill the player was party to, worth `gross` credits; `wanted`
--- when it brought the station something it is short of.
---@param gross number
---@param wanted boolean
function Influence.trade(gross, wanted)
    if gross <= 0 then return end
    local g = gains()
    local amount = g.tradePer10k * gross / 10000 * (wanted and g.tradeWanted or 1)
    local here = Polities.currentId
    local moved = Polities:gain(here, amount, "trade")
    if moved > 0 then
        Polities:influence(here, Polities.GUILD, moved * Config.game.influence.guildFromTrade, Polities.PLAYER)
    end
end

--- Each outpost of the player's, for `minutes` minutes.
---@param systemIds integer[] the system of each outpost
---@param minutes number
function Influence.outposts(systemIds, minutes)
    for _, id in ipairs(systemIds) do
        Polities:gain(id, gains().outpost * minutes, "outposts")
    end
end

--- Whether the player's piracy takes systems for them: once they fly the
--- Black Flag, or before founding (as goodwill) once their infamy reaches
--- `infamy.terrorFrom` and they have not chartered a realm.
---@return boolean
function Influence.terrorizes()
    local PlayerFaction = require("Modules.NPC.PlayerFaction")
    if PlayerFaction.founded then return PlayerFaction:isPirate() end
    return require("Modules.NPC.Infamy"):level() >= Config.game.infamy.terrorFrom
end

--- A ship of `kind` the player shot down here, as a pirate: fear.
---@param kind string Factions.Security, Trader, Pirate...
function Influence.terror(kind)
    local g = gains()
    local amount = kind == "security" and g.terrorSecurity or g.terror
    Polities:gain(Polities.currentId, amount, "terror")
end

--- A ship that gave up its cargo to the player's demand here.
function Influence.plunder()
    if not Influence.terrorizes() then return end
    Polities:gain(Polities.currentId, gains().plunder, "plunder")
end

--- A signal named by a scan in the system being played.
function Influence.chart()
    Polities:gain(Polities.currentId, gains().chart, "charting")
end

--- Intel (decoded data, leads) handed over at a station here.
function Influence.intel()
    Polities:gain(Polities.currentId, gains().intel, "intel")
end

return Influence

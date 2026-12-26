local Config = require("Config.Economy.PirateRealmConfig")
local AccountManager = require("Modules.Economy.Managers.AccountManager")
local LawSystem = require("Modules.Factions.Systems.LawSystem")
local PirateRealmSystem = require("Modules.Factions.Systems.PirateRealmSystem")
local PlayerCalls = require("Modules.Player.Managers.PlayerCalls")
local PlayerManager = require("Modules.Player.Managers.PlayerManager")

-- Design: doc/script/law.md ("Pirate realms")

---A pirate realm hailed the player, who can pay for its protection now (`PlayerCalls`), as long as a call is
---offered and they have the fee.
---@return PlayerCall|nil
local function payProtection()
    if not PirateRealmSystem:hailing(PlayerCalls.offerS) then return nil end
    local person = PlayerManager:getPlayer()
    if not person or AccountManager:balanceOf(person) < Config.passFee then return nil end
    return {
        id = "payProtection",
        text = string.format("%s: protection, %d min", LawSystem:realmName(PirateRealmSystem.key), Config.passS / 60),
        value = string.format("%d cr", Config.passFee), verb = "pay",
        run = function() return PirateRealmSystem:payProtection() ~= nil end,
    }
end

PlayerCalls:addSource(7, payProtection)

return PlayerCalls

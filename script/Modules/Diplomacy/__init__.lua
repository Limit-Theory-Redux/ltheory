-- Diplomacy: agreements between the player and the galaxy's realms in the running game. What leaders say and what
-- realms agree on among themselves is the history's (`Shared/Diplomacy`). Design: doc/script/diplomacy.md
return {
    Diplomacy = require("Modules.Diplomacy.Managers.Diplomacy"),
    OfferCalls = require("Modules.Diplomacy.Managers.OfferCalls"),
    PlayerRealm = require("Modules.Diplomacy.Managers.PlayerRealm"),
    System = require("Modules.Diplomacy.Systems.DiplomacySystem"),
}

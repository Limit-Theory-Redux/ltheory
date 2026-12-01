-- The human player in the economy: their account and ship, docking, trading at a docked station's
-- market, the contracts they may take and the projects they set. Design: doc/script/player.md
return {
    Components = require("Modules.Player.Components"),
    Managers = require("Modules.Player.Managers"),
    Systems = require("Modules.Player.Systems"),
}

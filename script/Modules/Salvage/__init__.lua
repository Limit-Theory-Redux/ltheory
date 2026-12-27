-- Salvage: what lost ships leave behind, and how they die. Design: doc/script/presence.md
return {
    Components = require("Modules.Salvage.Components"),
    WreckSystem = require("Modules.Salvage.Systems.WreckSystem"),
    DestructionSystem = require("Modules.Salvage.Systems.DestructionSystem"),
    DebrisFieldSystem = require("Modules.Salvage.Systems.DebrisFieldSystem"),
    HullDamageSystem = require("Modules.Salvage.Systems.HullDamageSystem"),
    FireSystem = require("Modules.Salvage.Systems.FireSystem"),
    LeftWrecks = require("Modules.Salvage.Managers.LeftWrecks"),
    CanisterSystem = require("Modules.Salvage.Systems.CanisterSystem"),
}

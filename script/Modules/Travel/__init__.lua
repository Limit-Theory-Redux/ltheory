-- Travel between star systems: the galaxy's gates in the live system. Design: ai/inter-system-travel.md
return {
    Components = require("Modules.Travel.Components"),
    GateManager = require("Modules.Travel.Managers.GateManager"),
    EntrySystem = require("Modules.Travel.Systems.GateEntrySystem"),
    PassageSystem = require("Modules.Travel.Systems.GatePassageSystem"),
    OwnWormholeSystem = require("Modules.Travel.Systems.OwnWormholeSystem"),
    WormholeDriveSystem = require("Modules.Travel.Systems.WormholeDriveSystem"),
    PassingWormholeSystem = require("Modules.Travel.Systems.PassingWormholeSystem"),
    GateMendSystem = require("Modules.Travel.Systems.GateMendSystem"),
    ExpeditionSystem = require("Modules.Travel.Systems.ExpeditionSystem"),
    GuideSystem = require("Modules.Travel.Systems.GateGuideSystem"),
}

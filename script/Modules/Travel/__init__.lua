-- Travel between star systems: the galaxy's gates in the live system. Design: ai/inter-system-travel.md
return {
    Components = require("Modules.Travel.Components"),
    GateManager = require("Modules.Travel.Managers.GateManager"),
    EntrySystem = require("Modules.Travel.Systems.GateEntrySystem"),
    PassageSystem = require("Modules.Travel.Systems.GatePassageSystem"),
    OwnWormholeSystem = require("Modules.Travel.Systems.OwnWormholeSystem"),
    WormholeDriveSystem = require("Modules.Travel.Systems.WormholeDriveSystem"),
    GuideSystem = require("Modules.Travel.Systems.GateGuideSystem"),
}

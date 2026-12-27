-- Travel between star systems: the galaxy's gates in the live system. Design: ai/inter-system-travel.md
return {
    Components = require("Modules.Travel.Components"),
    NaturalWormholeSystem = require("Modules.Travel.Systems.NaturalWormholeSystem"),
    GateManager = require("Modules.Travel.Managers.GateManager"),
    EntrySystem = require("Modules.Travel.Systems.GateEntrySystem"),
    PassageSystem = require("Modules.Travel.Systems.GatePassageSystem"),
    OwnWormholeSystem = require("Modules.Travel.Systems.OwnWormholeSystem"),
    GuideSystem = require("Modules.Travel.Systems.GateGuideSystem"),
}

local MissionDefs = require("Shared.Definitions.MissionDefs")
local MissionSources = require("Modules.Missions.Managers.MissionSources")

-- Design: doc/script/missions.md

---Tutorials (the `Tutorials` source): short missions handed the first time what they are about
---becomes relevant (the first dock, the first wreck reached, the first contract taken), each step an
---action to use or a screen to open (`PlayerUsed`). They pay nothing and can't fail; each is handed
---once a game, and none while Settings > Interface > Tutorials is off. The first dock's waits while the
---guided start leads the player (`GuideMissions`), which has a docking of its own, and so does a wreck's
---when what they examined is a signal: the guide leads to one.
---@class TutorialMissions
local TutorialMissions = {}

local SOURCE = "Tutorials"

MissionDefs.register({
    id = "TutorialDock", source = "tutorial", title = "Docked",
    text = "A station's screens: its market, its job board, your ship.",
    roles = {},
    steps = {
        { kind = "Use", action = "screen:Commodities", text = "Open Commodities: buy and sell here" },
        { kind = "Use", action = "screen:Contracts", text = "Open Contracts: paid work on the job board" },
        { kind = "Use", action = "undock", text = "Undock (J)" },
    },
})

MissionDefs.register({
    id = "TutorialWreck", source = "tutorial", title = "A wreck",
    text = "Wrecks keep what their ship carried, and some keep its log.",
    roles = {},
    steps = {
        { kind = "Use", action = "salvage", text = "Salvage it: hold V by the wreck" },
        { kind = "Use", action = "map", text = "Open the map (M) to see what is around" },
    },
})

MissionDefs.register({
    id = "TutorialContract", source = "tutorial", title = "Your first contract",
    text = "A contract you take or track is a mission: the tracker shows its step.",
    roles = {},
    steps = {
        { kind = "Use", action = "map", text = "Open the map (M): the violet mark is where to go" },
        { kind = "Use", action = "missions", text = "Open the Missions panel (Y) to pick what you track" },
    },
})

-- The tutorial each world event hands.
local FOR_EVENT = { Docked = "TutorialDock", Examined = "TutorialWreck", ContractTaken = "TutorialContract" }

MissionSources:register(SOURCE, {
    events = { "Docked", "Examined", "ContractTaken" },
    heard = function(sources, kind, e)
        if GameState.ui.tutorials == false then return end
        local ship = require("Modules.Player.Managers.PlayerManager"):getShip()
        if (e.ship or e.by) ~= ship then return end
        local waits = kind == "Docked"
            or kind == "Examined" and e.entity:get(require("Modules.Discovery.Components").Signal) ~= nil
        if waits and require("Modules.Missions.Sources.GuideMissions").isLeading() then return end
        local id = FOR_EVENT[kind]
        sources:offer(SOURCE, { kind = id, key = id })
    end,
})

return TutorialMissions

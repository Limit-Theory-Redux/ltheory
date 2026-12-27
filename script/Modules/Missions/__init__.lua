-- Missions: what the player follows, offered from what happens in the world and found in whatever
-- world the game generated. Design: doc/script/missions.md
return {
    Components = require("Modules.Missions.Components"),
    Manager = require("Modules.Missions.Managers.MissionManager"),
    Steps = require("Modules.Missions.Managers.MissionSteps"),
    Sources = require("Modules.Missions.Managers.MissionSources"),
    System = require("Modules.Missions.Systems.MissionSystem"),
    Hud = require("Modules.Missions.Managers.MissionHud"),
    Contracts = require("Modules.Missions.Sources.ContractMissions"),
    Commissions = require("Modules.Missions.Sources.CommissionMissions"),
    Wrecks = require("Modules.Missions.Sources.WreckMissions"),
    Tutorials = require("Modules.Missions.Sources.TutorialMissions"),
    Guide = require("Modules.Missions.Sources.FirstMissions"),
    Discoveries = require("Modules.Missions.Sources.DiscoveryMissions"),
    Photos = require("Modules.Missions.Sources.PhotoMissions"),
    Trails = require("Modules.Missions.Sources.TrailMissions"),
    Fronts = require("Modules.Missions.Sources.FrontMissions"),
    Ways = require("Modules.Missions.Sources.WayMissions"),
    NamedPlace = require("Modules.Missions.Sources.NamedPlaceMissions"),
}

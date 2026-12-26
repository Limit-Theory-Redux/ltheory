-- Projects: goals that players (human and AI) set themselves, broken into sub-projects until the
-- smallest are contracts on the job board or a ship's own job. Design: doc/script/projects.md
local ProjectSystem = require("Modules.Projects.Systems.ProjectSystem")
ProjectSystem:setPlanner(require("Modules.Projects.Managers.ProjectMethods"))
require("Modules.Projects.Systems.SecurityProjectSystem")
require("Modules.Projects.Systems.CaptainProjectSystem")
require("Modules.Projects.Systems.RecoverProjectSystem")
require("Modules.Projects.Systems.RescueProjectSystem")
require("Modules.Projects.Systems.PhotoProjectSystem")
return {
    Components = require("Modules.Projects.Components"),
    Manager = require("Modules.Projects.Managers.ProjectManager"),
    Conditions = require("Modules.Projects.Managers.ProjectConditions"),
    System = require("Modules.Projects.Systems.ProjectSystem"),
    SecuritySystem = require("Modules.Projects.Systems.SecurityProjectSystem"),
}

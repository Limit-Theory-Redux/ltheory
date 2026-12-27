local Registry = require("Core.ECS.Registry")
local QuickProfiler = require("Shared.Tools.QuickProfiler")
local MarketplaceSystem = require("Modules.Economy.Systems.MarketplaceSystem")
local ProjectComponent = require("Modules.Projects.Components.ProjectComponent")
local ProjectConditions = require("Modules.Projects.Managers.ProjectConditions")
local ProjectManager = require("Modules.Projects.Managers.ProjectManager")

-- Design: doc/script/projects.md

---The project manager's clock (doc/script/projects.md): every `checkS` it looks at each open
---project. One whose done-condition holds settles with its planner (`done`) and is finished done (its escrow refunded, its parent told,
---its `next` started); one whose `failIf` holds is finished failed. A project still `planning` asks
---its planner (`setPlanner`: the methods, `ProjectMethods`) for a way, and a parent whose child ended
---hears of it through the planner too. Ended projects are forgotten after `keepEndedS`. Runs at
---PreSim.
---@class ProjectSystem
local ProjectSystem = Class("ProjectSystem", function(self)
    self:registerVars()
    self:registerEvents()
end)

function ProjectSystem:registerVars()
    self.profiler = QuickProfiler("ProjectSystem", false, false)
    self.checkS = 2
    self.untilCheck = 0
    self.keepEndedS = 1800
    ---@type table|nil { plan, step, done (before a project done is finished), childEnded }
    self.planner = nil
end

function ProjectSystem:registerEvents()
    EventBus:subscribe(Event.PreSim, self, self.onPreSim)
end

---Gives the manager the methods that plan projects and follow their work.
---@param planner table
function ProjectSystem:setPlanner(planner)
    self.planner = planner
    ProjectManager.childEnded = function(parent, child, status)
        local data = parent:get(ProjectComponent)
        if planner.childEnded then planner.childEnded(parent, data, child, status) end
    end
end

---@param e EventData
function ProjectSystem:onPreSim(e)
    self.untilCheck = self.untilCheck - e:deltaTime()
    if self.untilCheck > 0 then return end
    self.untilCheck = self.checkS
    self.profiler:start()
    self:check()
    self.profiler:stop()
end

---Settles a project that reached its end with its planner, and finishes it done.
---@param project Entity
---@param data ProjectComponent
function ProjectSystem:complete(project, data)
    if self.planner and self.planner.done then self.planner.done(project, data) end
    ProjectManager:finish(project, "done")
end

---Looks at every open project once.
function ProjectSystem:check()
    local open = {}
    for project, data in Registry:view(ProjectComponent) do
        if data:isOpen() then open[#open + 1] = project end
    end
    local planner = self.planner
    for _, project in ipairs(open) do
        local data = project:get(ProjectComponent)
        if data and data:isOpen() then
            if ProjectConditions.holds(data.condition) then
                self:complete(project, data)
            elseif data.failIf and ProjectConditions.holds(data.failIf) then
                ProjectManager:finish(project, "failed")
            elseif planner then
                if data.status == "planning" then
                    planner.plan(project, data)
                elseif planner.step then
                    planner.step(project, data)
                end
            end
        end
    end
    ProjectManager:forget(self.keepEndedS)
end

---One line per project, for logs and the economy summary: kind, owner, status, method, money.
---@return string[]
function ProjectSystem:describe()
    local lines = {}
    for _, project in ipairs(ProjectManager:all()) do
        local data = project:get(ProjectComponent)
        local target = {}
        for k, v in pairs(data.target) do
            if k ~= "owner" and k ~= "since" then target[#target + 1] = k .. "=" .. tostring(v) end
        end
        table.sort(target)
        lines[#lines + 1] = string.format("project %d %s for %d: %s%s, escrow %d, spent %d, %s%s", project.id, data.kind,
            data.ownerId, data.status, data.method and (" via " .. data.method) or "", data.escrow, data.spent,
            table.concat(target, " "), data.note and (" (" .. data.note .. ")") or "")
    end
    return lines
end

---@return number
function ProjectSystem:now()
    return MarketplaceSystem:now()
end

return ProjectSystem()

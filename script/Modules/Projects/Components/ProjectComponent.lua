local Component = require("Core.ECS.Component")

---A project (doc/script/projects.md): a goal its owner set, the way chosen to reach it, its budget
---held in escrow, and what comes next. Data only: `ProjectSystem` runs it, `ProjectManager` makes and
---ends it.
---@class ProjectComponent: Component
---@field kind string A `ProjectDefs` id
---@field ownerId integer The entity that wants it and pays for it (a person, a faction's leader)
---@field target table The kind's target fields (station id, item id, quantity, role...)
---@field condition table When it is done (`ProjectConditions`)
---@field failIf table|nil When it has failed (a deadline...)
---@field method string|nil The method chosen, once planned
---@field tried table<string, boolean> The methods that failed it, not to be chosen again
---@field parentId integer|nil The project it serves
---@field children integer[] Its sub-projects
---@field contract table|nil Its job-board contract while its method posts one: { kind, station, item, fee }
---@field fundFromOwner boolean|nil Its budget came from its owner's account, not its parent's escrow (and goes back there)
---@field escrow number Credits held for it
---@field payerId integer|nil The entity whose account paid the escrow in (its owner, or the owner's owner); it gets back what is left
---@field spent number Credits paid out of the escrow
---@field takers string Who may take its contracts (`ProjectDefs.Takers`)
---@field nextSpec table|nil A project to start when it is done (a `ProjectManager:create` spec)
---@field status string "planning", "active", "waiting", "done", "failed" or "cancelled"
---@field createdAt number Simulated seconds
---@field endedAt number|nil
---@field note string|nil What it is doing now, for listings
---@overload fun(self: ProjectComponent, spec: table): ProjectComponent subclass internal
---@overload fun(spec: table): ProjectComponent subclass external
local ProjectComponent = Subclass("ProjectComponent", Component, function(self, spec)
    self:setComponentName("Project")
    self.kind = spec.kind
    self.ownerId = spec.ownerId
    self.target = spec.target or {}
    self.condition = spec.condition
    self.failIf = spec.failIf
    self.method = nil
    self.tried = {}
    self.parentId = spec.parentId
    self.children = {}
    self.contract = nil
    self.escrow = 0
    self.spent = 0
    self.takers = spec.takers or "anyone"
    self.nextSpec = spec.nextSpec
    self.status = "planning"
    self.createdAt = spec.now or 0
    self.endedAt = nil
    self.note = nil
end)

---@return boolean
function ProjectComponent:isOpen()
    return self.status == "planning" or self.status == "active" or self.status == "waiting"
end

return ProjectComponent

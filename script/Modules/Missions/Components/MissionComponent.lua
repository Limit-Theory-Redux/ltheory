local Component = require("Core.ECS.Component")

---A mission (doc/script/missions.md): what the player follows, made from a `MissionDefs` kind whose
---roles were bound in this world. Data only: `MissionManager` makes and ends it, `MissionSystem` runs
---its steps.
---@class MissionComponent: Component
---@field kind string A `MissionDefs` id
---@field source string "tutorial", "lead", "contract" or "discovery"
---@field keyId integer|nil The entity it came from (a wreck, a contract's project), so one thing makes one mission
---@field keyName string|nil Or what else it came from (a tutorial's id)
---@field seed integer What its roles were bound with
---@field bound table<string, { kind: string, id: integer|nil, key: integer|nil }> Its bound roles: an entity's id, or another thing's key
---@field steps table[] Its steps, in order: a `MissionStepSpec` with its arguments read, plus `done` and the step kind's state
---@field current integer The step being done
---@field status string "active", "complete", "closed", "cold", "skipped", "dropped", "failed" or "lapsed"
---@field causes table[] What made it (a lead's loss record...), shown with it
---@field startedAt number Simulated seconds
---@field endedAt number|nil
---@field title string|nil Its title as it read when it ended (its roles are let go then)
---@field farS number|nil Seconds its range role has been out of range while untaken (not saved)
---@overload fun(self: MissionComponent, spec: table): MissionComponent subclass internal
---@overload fun(spec: table): MissionComponent subclass external
local MissionComponent = Subclass("MissionComponent", Component, function(self, spec)
    self:setComponentName("Mission")
    self.kind = spec.kind
    self.source = spec.source
    self.keyId = spec.keyId
    self.keyName = spec.keyName
    self.seed = spec.seed or 0
    self.bound = spec.bound or {}
    self.steps = spec.steps or {}
    self.current = 1
    self.status = "active"
    self.causes = spec.causes or {}
    self.startedAt = spec.now or 0
    self.endedAt = nil
    self.title = nil
end)

---@return boolean
function MissionComponent:isActive()
    return self.status == "active"
end

---The step being done, or nil once it has ended.
---@return table|nil
function MissionComponent:currentStep()
    return self:isActive() and self.steps[self.current] or nil
end

return MissionComponent

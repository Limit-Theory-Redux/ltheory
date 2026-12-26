local Component = require("Core.ECS.Component")
local Careers = require("Shared.History.Careers")

---@class CareerEntry
---@field postId integer Where they served
---@field role string A `CrewRoleDefs` id
---@field employerId integer|nil Who paid them; nil while self-employed
---@field from number Simulated seconds
---@field to number|nil Simulated seconds; nil while it goes on

---A person's working life: who employs them (an entity with an account, such as a faction's leader;
---none for a self-employed owner), the posts they held, what they have done (experience, by activity:
---"trade", "mining", "patrol"...) and what they were paid.
---@class CareerComponent: Component
---@field employerId integer|nil
---@field history CareerEntry[]
---@field experience table<string, number>
---@field earned number
---@field hazard number|nil The lawlessness (0..1) their pay was agreed at; nil until the first pay of a job
---@field figureId integer|nil Who they are in the history (`CivFigure`), for its leaders and officers (`OfficerSystem`)
---@field trust number|nil Of those above them, 0..1 (`Careers`)
---@field told number|nil How much of their experience of war the history knows
---@field office string|nil "Leader" or "Governor": what they are at home, where they take no other post
---@overload fun(self: CareerComponent, employerId: integer|nil): CareerComponent subclass internal
---@overload fun(employerId: integer|nil): CareerComponent subclass external
local CareerComponent = Subclass("CareerComponent", Component, function(self, employerId)
    self:setComponentName("Career")

    self.employerId = employerId
    self.history = {}
    self.experience = {}
    self.earned = 0
end)

---@return integer|nil
function CareerComponent:getEmployer()
    return self.employerId
end

---A new employer, and pay to agree on anew.
---@param employerId integer|nil
function CareerComponent:setEmployer(employerId)
    self.employerId = employerId
    self.hazard = nil
end

---@return number|nil
function CareerComponent:getHazard()
    return self.hazard
end

---@param level number 0..1
function CareerComponent:setHazard(level)
    self.hazard = level
end

---@return CareerEntry[]
function CareerComponent:getHistory()
    return self.history
end

---@return CareerEntry|nil
function CareerComponent:getCurrent()
    local last = self.history[#self.history]
    return last and not last.to and last or nil
end

---@param activity string
---@return number
function CareerComponent:getExperience(activity)
    return self.experience[activity] or 0
end

---@param activity string
---@param amount number
function CareerComponent:addExperience(activity, amount)
    self.experience[activity] = (self.experience[activity] or 0) + amount
end

---Their record for a post, in the fields it is weighed by (`Careers`).
---@return CareerRecord
function CareerComponent:getRecord()
    local fields = {}
    for activity, amount in pairs(self.experience) do
        local field = Careers.FieldOf[activity]
        if field then fields[field] = (fields[field] or 0) + amount end
    end
    return { experience = fields, trust = self.trust }
end

---@return number
function CareerComponent:getEarned()
    return self.earned
end

---@param credits number
function CareerComponent:addEarned(credits)
    self.earned = self.earned + credits
end

return CareerComponent

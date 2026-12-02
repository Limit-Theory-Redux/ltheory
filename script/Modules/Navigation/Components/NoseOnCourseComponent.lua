local Component = require("Core.ECS.Component")

---A ship whose nose holds its course at all times, as an aircraft flies (`Nav.setNoseOnCourse`). It
---stays with the ship, so every navigation agent the ship gets flies that way, as `MaxSpeed` does.
---@class NoseOnCourseComponent: Component
---@overload fun(self: NoseOnCourseComponent): NoseOnCourseComponent subclass internal
---@overload fun(): NoseOnCourseComponent subclass external
local NoseOnCourseComponent = Subclass("NoseOnCourseComponent", Component, function(self)
    self:setComponentName("NoseOnCourse")
end)

return NoseOnCourseComponent

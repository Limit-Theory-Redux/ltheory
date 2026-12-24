local Component = require("Core.ECS.Component")

---An ion storm (`WeatherSystem`): a sphere of charged nebula gas on a zone entity, which also
---carries the storm's path cost. It lives `life` simulated seconds, growing in and dying down over
---the config's `rampS`; `strength` is how much of its `severity` it has now. Its last strike
---is `strike`: its middle, as an offset from the storm's centre, and its age; the flash fades over the
---config's `flashS`.
---@class StormComponent: Component
---@field radius number Game units
---@field severity number 0..1, at full strength
---@field seed integer What it looks like comes from it (`StormShape`)
---@field age number Simulated seconds since it formed
---@field life number Simulated seconds it lasts
---@field strength number 0..1, the share of its severity it has now (its ramps)
---@field strike { x: number, y: number, z: number, age: number } The last strike: offset, seconds since
---@field nextStrike number Simulated seconds to the next strike
---@overload fun(self: StormComponent, spec: table): StormComponent subclass internal
---@overload fun(spec: { radius: number, severity: number, seed: integer, life: number }): StormComponent subclass external
local StormComponent = Subclass("StormComponent", Component, function(self, spec)
    self:setComponentName("Storm")
    self.radius = spec.radius
    self.severity = spec.severity
    self.seed = spec.seed
    self.life = spec.life
    self.age = 0
    self.strength = 0
    self.strike = { x = 0, y = 0, z = 0, age = math.huge }
    self.nextStrike = 0
end)

---How strong the storm is at a distance from its centre (0..1): its strength times its severity,
---full in the middle and falling off smoothly to nothing at its edge.
---@param distance number
---@return number
function StormComponent:severityAt(distance)
    local k = 1 - distance / self.radius
    if k <= 0 then return 0 end
    return self.strength * self.severity * k * k * (3 - 2 * k)
end

return StormComponent

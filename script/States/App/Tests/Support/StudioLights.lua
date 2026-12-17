-- Studio lights for a gallery testbed: point lights round the gallery's centre (the origin) that fill
-- and rim what the star, the key light, leaves in shadow. Each is placed at an offset in units of the
-- gallery's span and set by the light it casts at the centre, as a share of a light of 1 (a star's
-- light is about 1.5), so a gallery lights alike whatever its size: a point light's light falls off
-- as 1 over its distance in game units (light/point.glsl), and a fixed intensity a span away would
-- light a close-up of one small hull far brighter than a whole gallery.
local Registry          = require("Core.ECS.Registry")
local PhysicsComponents = require("Modules.Physics.Components")
local Rendering         = require("Modules.Rendering.Components")

local StudioLights = {}

-- light/point.glsl `kPointLightMult`: what the shader scales every point light's intensity by.
local POINT_LIGHT_MULT = 16.0
-- How far each light reaches, in spans: past the gallery's far side.
local REACH = 3.0

---Adds a point light per entry of `lights`: `offset` (x, y, z in spans from the centre), `color`, and
---`level`, the light it casts at the centre (0 none).
---@param span number the gallery's size in game units
---@param lights { offset: number[], color: Color, level: number }[]
---@return Entity[]
function StudioLights.add(span, lights)
    local entities = {}
    local radius = REACH * span
    for _, light in ipairs(lights) do
        if light.level > 0 then
            local o = light.offset
            local d = span * math.sqrt(o[1] * o[1] + o[2] * o[2] + o[3] * o[3])
            -- The shader's light at distance d: intensity * mult / d, windowed by (1 - d / radius)^2
            local window = (1 - d / radius) ^ 2
            local intensity = light.level * d / (POINT_LIGHT_MULT * window)
            local entity = Registry:createEntity()
            Registry:add(entity, PhysicsComponents.Transform())
            entity:get(PhysicsComponents.Transform):setPos(Position(o[1] * span, o[2] * span, o[3] * span))
            Registry:add(entity, Rendering.PointLight(light.color, radius, intensity))
            entities[#entities + 1] = entity
        end
    end
    return entities
end

return StudioLights

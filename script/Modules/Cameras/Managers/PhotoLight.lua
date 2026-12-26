local Registry            = require("Core.ECS.Registry")
local PhysicsComponents   = require("Modules.Physics.Components")
local CelestialComponents = require("Modules.CelestialObjects.Components")
local LightManager        = require("Modules.Rendering.Managers.LightManager")
local Blackbody           = require("Shared.Rendering.Blackbody")

--- A picture's own light: the sun turned about the camera, and lamps placed in the scene. Neither exists outside the
--- drawing of a frame. `turnSun` moves the stars for it and `putBack` puts them where they were, so whatever runs
--- between two frames (the sensors, the heat, the planets' days, a commission's judge) has the real sun; the lamps are
--- the renderer's point lights alone (`LightManager:addLightSource`).
---@class PhotoLight
local PhotoLight = {}

---@class PhotoLamp
---@field on boolean
---@field pos Position|nil where it is, once placed
---@field reach number how far from it what it lights is, game units
---@field stops number its brightness: 0 lights what is `reach` away about as the sun would
---@field kelvin number its colour, a black body's

-- light/point.glsl `kPointLightMult`: what the shader scales every point light's intensity by
local POINT_LIGHT_MULT = 16
-- How far a lamp's light goes, in its `reach`
local FADES_AT = 5
local HIGHEST = math.rad(89) -- a sun straight up has no direction to turn from

PhotoLight.turn, PhotoLight.height = 0, 0 -- degrees: round the camera, and up
---@type PhotoLamp[]
PhotoLight.lamps = {}

---Puts lamp `i` at `pos`, its brightness set for what is `reach` away.
---@param i integer
---@param pos Position
---@param reach number
function PhotoLight.place(i, pos, reach)
    local lamp = PhotoLight.lamps[i]
    lamp.pos, lamp.reach = Position(pos.x, pos.y, pos.z), math.max(reach, 1e-6)
end

---The point `rel` from the camera, turned as the sun is: round the vertical axis, then up.
---@param x number
---@param y number
---@param z number
---@return number x
---@return number y
---@return number z
function PhotoLight.turned(x, y, z)
    local r = math.sqrt(x * x + y * y + z * z)
    if r <= 0 then return x, y, z end
    local round = math.atan2(x, z) + math.rad(PhotoLight.turn)
    local up = Math.Clamp(math.asin(Math.Clamp(y / r, -1, 1)) + math.rad(PhotoLight.height), -HIGHEST, HIGHEST)
    local flat = r * math.cos(up)
    return flat * math.sin(round), r * math.sin(up), flat * math.cos(round)
end

-- The stars moved for the frame being drawn: { transform, pos, dirty, body, bodyPos }
local moved = {}

---Turns the stars about `eye` for the frame about to be drawn.
---@param eye Position
function PhotoLight.turnSun(eye)
    PhotoLight.putBack() -- after a frame that ended early
    if PhotoLight.turn == 0 and PhotoLight.height == 0 then return end
    for star in Registry:view(CelestialComponents.Star) do
        local transform = star:get(PhysicsComponents.Transform)
        if transform then
            local now = transform:getPos()
            local pos = Position(now.x, now.y, now.z) -- a copy: `getPos` may give the transform's own
            local x, y, z = PhotoLight.turned(pos.x - eye.x, pos.y - eye.y, pos.z - eye.z)
            local at = Position(eye.x + x, eye.y + y, eye.z + z)
            local cmp = star:get(PhysicsComponents.RigidBody)
            local body = cmp and cmp:getRigidBody()
            moved[#moved + 1] = {
                transform = transform, pos = pos, dirty = transform:isDirty(), body = body,
                bodyPos = body and body:getPos(),
            }
            transform:setPos(at)
            if body then body:setPos(at) end
        end
    end
end

---The stars back where they were before `turnSun`.
function PhotoLight.putBack()
    for i = #moved, 1, -1 do
        local m = moved[i]
        m.transform:setPos(m.pos)
        m.transform:setDirty(m.dirty)
        if m.body then m.body:setPos(m.bodyPos) end
        moved[i] = nil
    end
end

---The sun where it is, and no lamps.
function PhotoLight.reset()
    local cfg = Config.render.photo.lamps
    PhotoLight.putBack()
    PhotoLight.turn, PhotoLight.height = 0, 0
    for i, start in ipairs(cfg.start) do
        PhotoLight.lamps[i] = { on = false, pos = nil, reach = 1, stops = 0, kelvin = start.kelvin }
    end
end

---The lamps' lights, for the renderer (`LightManager`).
---@param lights table[]
---@param append function
function PhotoLight:appendLights(lights, append)
    for i, lamp in ipairs(self.lamps) do
        if lamp.on and lamp.pos then
            -- The shader's light at a distance d: intensity x its factor / d, through a window (1 - d / radius)^2
            local window = (1 - 1 / FADES_AT) ^ 2
            local level = Config.render.photo.lamps.level * 2 ^ lamp.stops
            local c = Blackbody.color(lamp.kelvin)
            append(lights, -i, lamp.pos, Color(c.x, c.y, c.z), FADES_AT * lamp.reach,
                level * lamp.reach / (POINT_LIGHT_MULT * window))
        end
    end
end

PhotoLight.reset()
LightManager:addLightSource(PhotoLight)

return PhotoLight

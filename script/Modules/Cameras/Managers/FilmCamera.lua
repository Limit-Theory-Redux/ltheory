local Registry            = require("Core.ECS.Registry")
local CameraManager       = require("Modules.Cameras.Managers.CameraManager")
local CameraEntity        = require("Modules.Cameras.Entities").Camera
local RenderCoreSystem    = require("Modules.Rendering.Systems.RenderCoreSystem")

--- A camera that takes over the view for a while and gives it back: photo mode's
--- and the cinematic camera's. `take` makes it the active camera, remembering the
--- one before, with a steady view (no speed shake); `release` turns the photo look
--- (RenderCoreSystem's `photoFx`) and the field of view override off and makes the
--- camera before active again. The camera entity is made on the first `take` and
--- goes with `reset` (or with the scene).
---@class FilmCamera
---@field name string the name it is registered under
---@field entity Entity|nil
---@field previous string|nil the camera that was active before `take`
---@field held boolean
---@overload fun(name: string): FilmCamera
local FilmCamera = Class("FilmCamera", function(self, name)
    self.name = name
    self.entity = nil
    self.previous = nil
    self.held = false
end)

---The camera entity, made and registered when there is none.
---@return Entity
function FilmCamera:ensure()
    if not (self.entity and Registry:hasEntity(self.entity)) then
        self.entity = CameraEntity()
        CameraManager:registerCamera(self.name, self.entity)
    end
    return self.entity
end

---Makes this camera the active one, with a steady view.
function FilmCamera:take()
    if self.held then return end
    self.previous = CameraManager:getActiveCameraName()
    self:ensure()
    CameraManager:setActiveCamera(self.name)
    CameraManager:setSteady(true)
    self.held = true
end

---Gives the view back: the photo look and the field of view override off, the camera before active.
function FilmCamera:release()
    if not self.held then return end
    self.held = false
    local fx = RenderCoreSystem:getPhotoFx()
    fx.active, fx.dof = false, false
    CameraManager:setFovOverride(nil)
    CameraManager:setSteady(false)
    if self.previous and CameraManager:hasCamera(self.previous) then
        CameraManager:setActiveCamera(self.previous)
    end
end

---Releases the view and destroys the camera entity: the next `take` makes a new one.
function FilmCamera:reset()
    self:release()
    if self.entity then
        if CameraManager:hasCamera(self.name) then CameraManager:unregisterCamera(self.name) end
        if Registry:hasEntity(self.entity) then Registry:destroyEntity(self.entity) end
    end
    self.entity = nil
end

return FilmCamera

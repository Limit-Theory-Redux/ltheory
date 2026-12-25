local Registry = require("Core.ECS.Registry")
local Entity = require("Core.ECS.Entity")
local Rendering = require("Modules.Rendering.Components")
local Physics = require("Modules.Physics.Components")
local Docking = require("Modules.Docking.Components")
local Salvage = require("Modules.Salvage.Components")
local CameraManager = require("Modules.Cameras.Managers.CameraManager")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local HoloGuide = require("Shared.Helpers.HoloGuide")

-- Design: doc/script/docking.md

---The holograms of stations' large berths (`DockingPort.berth`), in the gates' guide light
---(`HoloGuide`, effect/gate_guide.glsl): a tube the berth's length by its beam, standing off the hull
---along its axis, ringed at both ends, and a funnel of rails and chevrons from its approach into it,
---bands of light running in toward the hull. A free berth is lit in the gates' cyan, one a ship is on
---its way to dimly, one a ship holds not at all; the player's ship's berth is green, and a free berth
---too short for the player's ship amber. One render entity draws them all in the additive pass, one
---mesh each (made once for each size of berth), fading out with distance, and in the station view.
---@class BerthGuideSystem
---@overload fun(self: BerthGuideSystem): BerthGuideSystem class internal
---@overload fun(): BerthGuideSystem class external
local BerthGuideSystem = Class("BerthGuideSystem", function(self)
    EventBus:subscribe(Event.PreRender, self, self.onPreRender)
end)

-- The look: colours by state and strengths, the funnel's radius at its far end (half-beams), the
-- ribbons' widths, and the distances (metres) over which a berth fades out, then is skipped.
local GUIDE = {
    free = { 0.35, 0.82, 1.0 },
    player = { 0.35, 1.0, 0.5 },
    tooShort = { 1.0, 0.68, 0.2 },
    strength = 1.4, coming = 0.4,
    farR = 1.6,
    ringW = 0.12, faintW = 0.05, railW = 0.05, chevronW = 0.07,
    fadeFromM = 15000, maxDistanceM = 25000,
}

local system -- the instance, for the render callback
-- Guide meshes by berth size and form: { mesh, zEnd, length }.
local meshes = {}

---The guide's mesh for a berth `lengthM` long and `beamM` wide, `approachM` of approach beyond it: in
---half-beams, the berth's inner end at the origin, +z out along it; framed as its station's `form` has it.
---@param form string|nil
---@return table { mesh: Mesh, zEnd: number }
function BerthGuideSystem.meshFor(lengthM, beamM, approachM, form)
    local key = lengthM .. "/" .. beamM .. "/" .. approachM .. "/" .. tostring(form)
    if meshes[key] then return meshes[key] end
    local mesh = Mesh.Create()
    local half = beamM / 2
    local L, A = lengthM / half, approachM / half
    local zEnd = L + A
    local function radiusAt(z)
        if z <= L then return 1 end
        return 1 + (GUIDE.farR - 1) * math.sqrt(math.min(1, (z - L) / A))
    end
    -- The berth's two ends, strong; fainter rings along it and the approach.
    HoloGuide.frame(mesh, form, 0.5, 1, GUIDE.ringW, 1)
    HoloGuide.frame(mesh, form, L, 1, GUIDE.ringW, 1)
    local z = 2
    while z < zEnd - 0.6 do
        if math.abs(z - L) > 0.6 then HoloGuide.frame(mesh, form, z, radiusAt(z), GUIDE.faintW, 0.4) end
        z = z + 2
    end
    -- Rails the whole way: the berth's sides, flaring into the approach.
    for i = 0, 5 do
        local a = (i + 0.5) / 6 * math.pi * 2
        local reach = HoloGuide.reach(form, a)
        HoloGuide.rail(mesh, a, 0.3, zEnd, function(at) return radiusAt(at) * reach end, GUIDE.railW, 0.6)
    end
    -- Chevrons on the approach, at the four quarters, pointing in.
    for i = 0, 3 do
        local zz = L + 0.6
        while zz < zEnd - 0.5 do
            HoloGuide.chevron(mesh, i / 4 * math.pi * 2, zz, radiusAt, GUIDE.chevronW, 0.9)
            zz = zz + 0.9
        end
    end
    meshes[key] = { mesh = mesh, zEnd = zEnd }
    return meshes[key]
end

---How a berth is shown: its colour and strength, or nil when it isn't.
---@param port DockingPort
---@param stationId integer
---@param player Entity|nil The player's ship
---@param playerM number|nil Its radius, metres
---@return number[]|nil color, number strength
function BerthGuideSystem.stateOf(port, stationId, player, playerM)
    local holder = Registry:alive(port.occupant)
    local docking = holder and holder:get(Docking.Docking)
    if docking and docking:getStation() ~= stationId then docking = nil end
    if docking then
        if holder == player then return GUIDE.player, GUIDE.strength end
        if docking:getPhase() == Enums.DockingPhase.Approaching then return GUIDE.free, GUIDE.coming end
        return nil, 0
    end
    if playerM and playerM > port.maxShipRadiusM then return GUIDE.tooShort, GUIDE.strength end
    return GUIDE.free, GUIDE.strength
end

local function bodyOf(entity)
    local rb = entity and entity:get(Physics.RigidBody)
    return rb and rb:getRigidBody()
end

local function render(_, blendMode)
    if blendMode ~= BlendMode.Additive or not system then return end
    if not CameraManager:getActiveCameraEntity() then return end
    local flown = 1 - require("Modules.Cameras.Systems.StationViewSystem"):getShare()
    if flown <= 0 then return end
    local DockingSystem = require("Modules.Docking.Systems.DockingSystem")
    local PlayerManager = require("Modules.Player.Managers.PlayerManager")
    local eye = CameraManager:getEye()
    local now = Engine:getTime() % 1000
    local m = ScaleConfig:toGameUnits(1, "starSystem")
    local player = PlayerManager:getShip()
    local playerBody = bodyOf(player)
    local playerM = playerBody and playerBody:getBoundingRadius() / m or nil
    local maxD, fadeFrom = GUIDE.maxDistanceM * m, GUIDE.fadeFromM * m
    local approachM = DockingSystem.berthApproachM
    local pass
    for station, ports in Registry:view(Docking.DockingPorts) do
        -- A station that dies or burnt out takes no ship.
        local dead = station:get(Salvage.Dying) or station:get(Salvage.Burnt)
        local body = not ports.traffic and not dead and bodyOf(station)
        if body then
            local pos = body:getPos()
            local radius = body:getBoundingRadius()
            local dx, dy, dz = pos.x - eye.x, pos.y - eye.y, pos.z - eye.z
            local far = math.sqrt(dx * dx + dy * dy + dz * dz) - radius
            if far < maxD then
                local rot = body:getRot()
                local right, up = rot:getRight(), rot:getUp()
                for _, port in ipairs(ports:getPorts()) do
                    local berth = port.berth
                    local color, strength
                    if berth then color, strength = BerthGuideSystem.stateOf(port, station.id, player, playerM) end
                    if color then
                        local sign = port.offsetRadii.up >= 0 and 1 or -1
                        local f = { up.x * sign, up.y * sign, up.z * sign }
                        local r = { right.x, right.y, right.z }
                        local u = { f[2] * r[3] - f[3] * r[2], f[3] * r[1] - f[1] * r[3], f[1] * r[2] - f[2] * r[1] }
                        local inner = math.abs(port.offsetRadii.up) * radius + DockingSystem.berthGapM * m
                        local guide = BerthGuideSystem.meshFor(berth.lengthM, berth.beamM, approachM,
                            ports.form)
                        local fade = 1 - math.max(0, math.min(1, (far - fadeFrom) / (maxD - fadeFrom)))
                        pass = pass or HoloGuide.begin()
                        HoloGuide.draw(pass, guide.mesh, { dx + f[1] * inner, dy + f[2] * inner, dz + f[3] * inner },
                            r, u, f, berth.beamM / 2 * m, color, strength * fade * flown, guide.zEnd, now)
                    end
                end
            end
        end
    end
end

---Forgets its render entity (the system or the game ended).
function BerthGuideSystem:clear()
    if self.drawer and Registry:hasEntity(self.drawer) then Registry:destroyEntity(self.drawer) end
    self.drawer = nil
end

---@return boolean
function BerthGuideSystem:anyPorts()
    for _ in Registry:view(Docking.DockingPorts) do return true end
    return false
end

---Keeps the render entity that draws the holograms.
function BerthGuideSystem:onPreRender()
    system = self
    if self.drawer and Registry:hasEntity(self.drawer) then return end
    if not self:anyPorts() then return end
    self.drawer = Entity.Create("BerthGuides", Rendering.Render(render))
end

return BerthGuideSystem()

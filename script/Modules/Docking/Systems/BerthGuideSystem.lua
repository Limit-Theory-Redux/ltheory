local Registry = require("Core.ECS.Registry")
local Entity = require("Core.ECS.Entity")
local Rendering = require("Modules.Rendering.Components")
local Physics = require("Modules.Physics.Components")
local Docking = require("Modules.Docking.Components")
local Salvage = require("Modules.Salvage.Components")
local CameraManager = require("Modules.Cameras.Managers.CameraManager")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local HoloLines = require("Shared.Helpers.HoloLines")

-- Design: doc/script/docking.md

---The holograms of stations' large berths (`DockingPort.berth`), drawn in thin lines (`HoloLines`) and framed as
---the station's builder frames things. What a berth shows depends on who looks:
---  * the berth the player's ship is on its way into: the whole guide, green and fitted to that ship: a frame at
---    its stern and one at its bow, the edges between them, marks each 100 m, and out along the approach the frame's
---    corners every 300 m, wider and fainter outward. It fades as the ship lines up and closes in, and leaves the
---    middle of the view clear. At any other time the berth is the player's (docked, or on the way out) its marker
---    is green;
---  * a free berth: a small marker where the hull ends, cyan, or amber when it's too short for the player's ship;
---  * a free berth, for a player whose ship docks at the small ports: faint lights there;
---  * a berth another ship is on its way to: as a free one, but dim;
---  * a berth another ship holds: nothing.
---One render entity draws them all in the additive pass. The guide's mesh is made for the player's ship, the
---marker's and the lights' once for each form. All fade out with distance, and in the station view.
---@class BerthGuideSystem
---@overload fun(self: BerthGuideSystem): BerthGuideSystem class internal
---@overload fun(): BerthGuideSystem class external
local BerthGuideSystem = Class("BerthGuideSystem", function(self)
    EventBus:subscribe(Event.PreRender, self, self.onPreRender)
end)

-- The look: colours by state and strengths; the room round a ship (a share of its size, and metres); the
-- approach's widening at its far end; lengths and the lines' half-widths in metres; how much of the view's middle
-- stays clear; and the distances (metres) over which a berth fades out, then is skipped.
local GUIDE = {
    free = { 0.35, 0.82, 1.0 },
    player = { 0.35, 1.0, 0.5 },
    tooShort = { 1.0, 0.68, 0.2 },
    guide = 1.5, marker = 1.0, light = 0.5, coming = 0.4,
    room = 1.25, roomM = 8, endM = 15, flattest = 0.5,
    widen = 1.35,
    markEveryM = 100, markM = 8, gateEveryM = 300,
    markerM = 45, stemM = 90,
    lineM = 0.45, faintM = 0.25, lightM = 0.8,
    clear = 0.05,
    fadeFromM = 15000, maxDistanceM = 25000,
}

local system -- the instance, for the render callback
-- Meshes by what they show: a form's marker and lights, and the guide of each size of ship the player flew here.
local meshes = {}

---@class BerthGuideFit
---@field halfWidthM number The lane's half-width, across the ship's beam
---@field halfHeightM number Its half-height
---@field lengthM number From the ship's stern to its bow, and a little past it

---The lane a ship is guided into: its beam and height with some room, never very flat, and its length.
---@param halfBeamM number Half the ship's width
---@param halfHeightM number Half its height
---@param radiusM number Its radius: it's docked by it (`DockingSystem.portPlace`)
---@param berth DockingBerth
---@return BerthGuideFit
function BerthGuideSystem.fit(halfBeamM, halfHeightM, radiusM, berth)
    local w, h = halfBeamM * GUIDE.room + GUIDE.roomM, halfHeightM * GUIDE.room + GUIDE.roomM
    local least = math.max(w, h) * GUIDE.flattest
    return {
        halfWidthM = math.ceil(math.max(w, least)),
        halfHeightM = math.ceil(math.max(h, least)),
        lengthM = math.ceil(math.min(radiusM * 2 + GUIDE.endM, berth.lengthM)),
    }
end

---The guide's mesh for a lane: metres, the ship's stern at the origin, +z out along the berth to `zEnd`, where
---the approach starts; framed as its station's `form` has it.
---@param fit BerthGuideFit
---@param zEnd number
---@param form string|nil
---@return Mesh
function BerthGuideSystem.guideMesh(fit, zEnd, form)
    local key = string.format("%d/%d/%d/%d/%s", fit.halfWidthM, fit.halfHeightM, fit.lengthM, zEnd, tostring(form))
    if meshes[key] then return meshes[key] end
    local mesh = Mesh.Create()
    local half, L = { fit.halfWidthM, fit.halfHeightM }, fit.lengthM
    local function scaleAt(z)
        return z <= L and 1 or 1 + (GUIDE.widen - 1) * math.sqrt((z - L) / math.max(zEnd - L, 1))
    end
    -- Where the ship lies: its two ends framed, their corners joined, the edges stronger at the ends.
    HoloLines.frame(mesh, form, half, 0, 1, GUIDE.lineM, 1)
    HoloLines.frame(mesh, form, half, L, 1, GUIDE.lineM, 1)
    for _, a in ipairs(HoloLines.corners(form)) do
        local function edge(z0, z1, w, k)
            HoloLines.line(mesh, { HoloLines.at(form, half, a, z0), HoloLines.at(form, half, a, z1) }, w, k)
        end
        edge(0, L * 0.15, GUIDE.lineM, 0.9)
        edge(L * 0.15, L * 0.85, GUIDE.faintM, 0.35)
        edge(L * 0.85, L, GUIDE.lineM, 0.9)
    end
    -- Distance marks on both sides, a longer one each fifth.
    for i = 1, math.floor((L - 1) / GUIDE.markEveryM) do
        local z = i * GUIDE.markEveryM
        local long = i % 5 == 0 and 2.2 or 1
        for side = 0, 1 do
            local p = HoloLines.at(form, half, side * math.pi, z)
            local out = side == 0 and 1 or -1
            HoloLines.line(mesh, { p, { p[1] + out * GUIDE.markM * long, p[2], z } }, GUIDE.lineM, 0.9)
        end
    end
    -- The approach: only the frame's corners, evenly from the bow to where it starts.
    local gates = math.max(1, math.floor((zEnd - L) / GUIDE.gateEveryM + 0.5))
    for i = 1, gates do
        local z = L + (zEnd - L) * i / gates
        HoloLines.cornerMarks(mesh, form, half, z, scaleAt(z), 0.18, GUIDE.lineM, 0.9 - 0.45 * i / gates)
    end
    meshes[key] = mesh
    return mesh
end

---The marker of a free berth: the corners of a small frame at the hull, and a short stem out along the berth.
---@param form string|nil
---@return Mesh
function BerthGuideSystem.markerMesh(form)
    local key = "marker/" .. tostring(form)
    if not meshes[key] then
        local mesh, half = Mesh.Create(), { GUIDE.markerM, GUIDE.markerM }
        HoloLines.cornerMarks(mesh, form, half, 0, 1, 0.3, GUIDE.lineM, 1)
        HoloLines.line(mesh, { { 0, 0, 0 }, { 0, 0, GUIDE.stemM } }, GUIDE.faintM, 0.8)
        meshes[key] = mesh
    end
    return meshes[key]
end

---A free berth's lights: a point at each corner of its marker.
---@param form string|nil
---@return Mesh
function BerthGuideSystem.lightMesh(form)
    local key = "light/" .. tostring(form)
    if not meshes[key] then
        local mesh, half = Mesh.Create(), { GUIDE.markerM, GUIDE.markerM }
        for _, a in ipairs(HoloLines.corners(form)) do
            local p, s = HoloLines.at(form, half, a, 0), GUIDE.lightM
            HoloLines.light(mesh, p, { p[1] - math.sin(a) * s, p[2] + math.cos(a) * s, s }, s, 1)
        end
        meshes[key] = mesh
    end
    return meshes[key]
end

---What a berth shows the player, and its colour and strength; nil for nothing.
---@param port DockingPort
---@param stationId integer
---@param player Entity|nil The player's ship
---@param playerM number|nil Its radius, metres
---@return "guide"|"marker"|"light"|nil shows
---@return number[]|nil color
---@return number strength
function BerthGuideSystem.stateOf(port, stationId, player, playerM)
    local holder = Registry:alive(port.occupant)
    local docking = holder and holder:get(Docking.Docking)
    local share = 1
    if docking and docking:getStation() == stationId then
        local phase = docking:getPhase()
        local approaching = phase == Enums.DockingPhase.Approaching
        if holder == player then
            if approaching or phase == Enums.DockingPhase.Entering then
                return "guide", GUIDE.player, GUIDE.guide
            end
            return "marker", GUIDE.player, GUIDE.marker
        end
        if not approaching then return nil, nil, 0 end
        share = GUIDE.coming
    end
    local DockingSystem = require("Modules.Docking.Systems.DockingSystem")
    if not playerM or playerM < DockingSystem.berthShipM then return "light", GUIDE.free, GUIDE.light * share end
    local tooShort = share == 1 and playerM > port.maxShipRadiusM
    return "marker", tooShort and GUIDE.tooShort or GUIDE.free, GUIDE.marker * share
end

---How much of the guide still shows to a ship `outM` metres from its place in the berth and `offM` off the
---berth's axis: all of it from afar, less once it's lined up, and nothing when it's in.
---@param outM number
---@param offM number
---@param wayM number From the start of the approach to the ship's place
---@param halfWidthM number The lane's
---@return number 0..1
function BerthGuideSystem.shareFor(outM, offM, wayM, halfWidthM)
    local near = 1 - Math.Clamp01(outM / math.max(wayM, 1))
    local linedUp = (1 - Math.Clamp01(offM / (halfWidthM * 2))) * (1 - Math.Clamp01((outM / wayM - 1) * 2))
    return (1 - 0.45 * linedUp) * (1 - Math.SmoothStep3(near))
end

local function bodyOf(entity)
    local rb = entity and entity:get(Physics.RigidBody)
    return rb and rb:getRigidBody()
end

-- The player's ship as the berths are drawn for it.
local pilot = { box = nil, ship = nil, body = nil, radiusM = nil }

local function lookAtPlayer(m)
    pilot.ship = require("Modules.Player.Managers.PlayerManager"):getShip()
    pilot.body = bodyOf(pilot.ship)
    pilot.radiusM = pilot.body and pilot.body:getBoundingRadius() / m or nil
end

---The lane of the player's ship in a berth.
---@param berth DockingBerth
---@param m number A metre, world units
---@return BerthGuideFit
local function fitPlayer(berth, m)
    pilot.box = pilot.box or Box3f()
    local box = pilot.box
    pilot.body:getBoundingBoxLocal(box)
    return BerthGuideSystem.fit(math.max(-box.lowerx, box.upperx) / m, math.max(-box.lowery, box.uppery) / m,
        pilot.radiusM, berth)
end

---Draws what one berth shows.
local function drawBerth(pass, shows, color, strength, port, form, at, r, u, f, m, now)
    if shows ~= "guide" then
        local mesh = shows == "marker" and BerthGuideSystem.markerMesh(form) or BerthGuideSystem.lightMesh(form)
        HoloLines.draw(pass, mesh, at, r, u, f, m, color, strength, 1e6, 0, now)
        return
    end
    local DockingSystem = require("Modules.Docking.Systems.DockingSystem")
    local berth, fit = port.berth, fitPlayer(port.berth, m)
    local zEnd = berth.lengthM + DockingSystem.berthApproachM
    -- The ship against the berth, metres: how far out along it, and how far off its axis.
    local eye, p = CameraManager:getEye(), pilot.body:getPos()
    local x, y, z = (p.x - eye.x - at[1]) / m, (p.y - eye.y - at[2]) / m, (p.z - eye.z - at[3]) / m
    local along = x * f[1] + y * f[2] + z * f[3]
    local off = math.sqrt(math.max(0, x * x + y * y + z * z - along * along))
    local share = BerthGuideSystem.shareFor(along - pilot.radiusM, off, zEnd - pilot.radiusM, fit.halfWidthM)
    if share <= 0.01 then return end
    -- The part of the view kept clear: less of it from afar, where the whole guide is small.
    local ex, ey, ez = -at[1] / m, -at[2] / m, -at[3] / m
    local eyeAlong = math.max(0, math.min(zEnd, ex * f[1] + ey * f[2] + ez * f[3]))
    local dx, dy, dz = ex - f[1] * eyeAlong, ey - f[2] * eyeAlong, ez - f[3] * eyeAlong
    local away = math.max(math.sqrt(dx * dx + dy * dy + dz * dz), 1)
    local clear = math.min(GUIDE.clear, 0.4 * fit.halfWidthM / away)
    HoloLines.draw(pass, BerthGuideSystem.guideMesh(fit, zEnd, form), at, r, u, f, m, color, strength * share, zEnd,
        clear, now)
end

local function render(_, blendMode)
    if blendMode ~= BlendMode.Additive or not system then return end
    if not CameraManager:getActiveCameraEntity() then return end
    local flown = 1 - require("Modules.Cameras.Systems.StationViewSystem"):getShare()
    if flown <= 0 then return end
    local DockingSystem = require("Modules.Docking.Systems.DockingSystem")
    local eye = CameraManager:getEye()
    local now = Engine:getTime() % 1000
    local m = ScaleConfig:toGameUnits(1, "starSystem")
    lookAtPlayer(m)
    local maxD, fadeFrom = GUIDE.maxDistanceM * m, GUIDE.fadeFromM * m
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
                    local shows, color, strength
                    if port.berth then
                        shows, color, strength = BerthGuideSystem.stateOf(port, station.id, pilot.ship, pilot.radiusM)
                    end
                    if shows then
                        local sign = port.offsetRadii.up >= 0 and 1 or -1
                        local f = { up.x * sign, up.y * sign, up.z * sign }
                        local r = { right.x, right.y, right.z }
                        local u = { f[2] * r[3] - f[3] * r[2], f[3] * r[1] - f[1] * r[3], f[1] * r[2] - f[2] * r[1] }
                        local inner = math.abs(port.offsetRadii.up) * radius + DockingSystem.berthGapM * m
                        local fade = 1 - Math.Clamp01((far - fadeFrom) / (maxD - fadeFrom))
                        pass = pass or HoloLines.begin()
                        drawBerth(pass, shows, color, strength * fade * flown, port, ports.form,
                            { dx + f[1] * inner, dy + f[2] * inner, dz + f[3] * inner }, r, u, f, m, now)
                    end
                end
            end
        end
    end
end

---Forgets its render entity and the player's ship (the system or the game ended).
function BerthGuideSystem:clear()
    pilot.ship, pilot.body = nil, nil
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
    self.drawer = Entity.Create("BerthGuides", Rendering.Render(render, { BlendMode.Additive }))
end

return BerthGuideSystem()

local Registry = require("Core.ECS.Registry")
local Entity = require("Core.ECS.Entity")
local Physics = require("Modules.Physics.Components")
local Rendering = require("Modules.Rendering.Components")
local Docking = require("Modules.Docking.Components")
local DockingSystem = require("Modules.Docking.Systems.DockingSystem")
local DockPath = require("Shared.Helpers.DockPath")
local SimClock = require("Shared.Helpers.SimClock")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")

-- Design: doc/script/docking.md

---What a station with traffic control shows of its docking: each berth's clamp swings to a ship that
---has come to rest and lets it go before it glides out (`DockingSystem.clampS`), and the cave's guide
---lights light up in a run ahead of a ship gliding through the tunnel (point lights, a few at a time).
---Only for ships near the camera (`DockingSystem:nearEye`); a clamp of a berth no ship holds stands open.
---@class DockingEffectsSystem
local DockingEffectsSystem = Class("DockingEffectsSystem", function(self)
    self:registerVars()
    EventBus:subscribe(Event.PreRender, self, self.onPreRender)
end)

function DockingEffectsSystem:registerVars()
    -- The guide lights lit at once, how far ahead of a ship they reach (metres), how fast their run
    -- goes out ahead of it (metres a second) and how long a light of it lasts (metres of the run).
    self.guideLights = 6
    self.guideAheadM = 700
    self.runSpeedM = 900
    self.runWidthM = 110
    -- A lit guide's light: its colour, its reach (metres) and strength at its brightest (a share of its
    -- reach: a point light's falls off with distance in game units).
    self.guideColor = Color(0.35, 1.0, 0.45, 1)
    self.guideReachM = 160
    self.guideStrength = 0.05
    ---@type table<integer, Entity[]> Station id -> its pool of guide lights
    self.pools = {}
end

---@param e EventData
function DockingEffectsSystem:onPreRender(e)
    self:update()
end

local function smoothstep(t)
    t = math.max(0, math.min(1, t))
    return t * t * (3 - 2 * t)
end

---A clamp's angle off its ship for the port's holder (open when none): it closes on a ship come to rest
---and opens before a launch glides out.
---@param clamp table { part, open }
---@param docking DockingComponent|nil
---@return number
local function clampAngle(clamp, docking)
    if not docking then return clamp.open end
    local phase, clampS = docking:getPhase(), DockingSystem.clampS
    if phase == Enums.DockingPhase.Docked then
        return clamp.open * (1 - smoothstep((SimClock:now() - (docking.dockedAt or -math.huge)) / clampS))
    elseif phase == Enums.DockingPhase.Leaving and (docking.elapsed or 0) < 0 then
        return clamp.open * smoothstep((docking.elapsed + clampS) / clampS)
    end
    return clamp.open
end

---The guide lights of `station`: its pool, made the first time (`count` lights, dark).
function DockingEffectsSystem:pool(station, count)
    local pool = self.pools[station.id]
    if pool then return pool end
    pool = {}
    for i = 1, count do
        local light = Entity.CreateKind("DockingGuideLight", Physics.Transform(),
            Rendering.PointLight(self.guideColor, ScaleConfig:toGameUnits(self.guideReachM, "starSystem"), 0, false))
        Registry:attachEntity(station, light)
        pool[i] = light
    end
    self.pools[station.id] = pool
    return pool
end

---Where along a glide's curve each guide light stands (the arc length of its nearest sample), worked
---out once a glide.
local function guidesAlong(cave, guides, radius)
    if cave.guideS then return cave.guideS end
    local out = {}
    for i, g in ipairs(guides) do
        local p = { g.at.right * radius, g.at.up * radius, -g.at.forward * radius }
        local best, bestD = 1, math.huge
        for k, q in ipairs(cave.pts) do
            local d = (q[1] - p[1]) ^ 2 + (q[2] - p[2]) ^ 2 + (q[3] - p[3]) ^ 2
            if d < bestD then best, bestD = k, d end
        end
        out[i] = { s = cave.s[best], at = p }
    end
    cave.guideS = out
    return out
end

function DockingEffectsSystem:update()
    local now = SimClock:now()
    local g = ScaleConfig:toGameUnits(1, "starSystem")
    for station, ports in Registry:view(Docking.DockingPorts) do
        local traffic = ports.traffic
        if traffic then
            local body = station:get(Physics.RigidBody)
            local rb = body and body:getRigidBody()
            local near = rb and DockingSystem:nearEye(rb)
            if near then
                for _, port in ipairs(ports:getPorts()) do
                    if port.clamp then
                        local holder = Registry:alive(port.occupant)
                        local docking = holder and holder:get(Docking.Docking)
                        if docking and docking:getStation() ~= station.id then docking = nil end
                        port.clamp.part.phase = clampAngle(port.clamp, docking)
                    end
                end
            end
            -- The run of guide lights ahead of the ship in the lane.
            local lit = 0
            local ship = near and Registry:alive(traffic.lane)
            local docking = ship and ship:get(Docking.Docking)
            local port = docking and docking:getPort() and ports:getPort(docking:getPort())
            local cave = docking and docking.cave
            if cave and port and port.guided and #traffic.guides > 0 and (docking.elapsed or 0) > 0 then
                local radius = rb:getBoundingRadius()
                local pool = self:pool(station, self.guideLights)
                local along = guidesAlong(cave, traffic.guides, radius)
                local i = math.max(1, math.min(docking.cursor or 1, #cave.s))
                local here = cave.s[i]
                local ahead, width = self.guideAheadM * g, self.runWidthM * g
                local front = (now * self.runSpeedM * g) % ahead
                local pos, rot = rb:getPos(), rb:getRot()
                local picks = {}
                for _, guide in ipairs(along) do
                    local d = guide.s - here
                    if d > 0 and d < ahead then
                        local b = math.exp(-((d - front) / width) ^ 2)
                        picks[#picks + 1] = { guide = guide, b = b }
                    end
                end
                table.sort(picks, function(a, b) return a.b > b.b end)
                for k = 1, math.min(#picks, #pool) do
                    local light = pool[k]
                    local w = rot:mulV(Vec3f(picks[k].guide.at[1], picks[k].guide.at[2], picks[k].guide.at[3]))
                    light:get(Physics.Transform):setPos(Position(pos.x + w.x, pos.y + w.y, pos.z + w.z))
                    local pl = light:get(Rendering.PointLight)
                    pl:setIntensity(self.guideStrength * ScaleConfig:toGameUnits(self.guideReachM, "starSystem") * picks[k].b)
                    pl:setEnabled(picks[k].b > 0.02)
                    lit = k
                end
            end
            local pool = self.pools[station.id]
            if pool then
                for k = lit + 1, #pool do pool[k]:get(Rendering.PointLight):setEnabled(false) end
            end
        end
    end
    -- Pools of stations that are gone.
    for id, pool in pairs(self.pools) do
        if not Registry:alive(id) then self.pools[id] = nil end
    end
end

return DockingEffectsSystem()

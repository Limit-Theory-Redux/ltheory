local Registry = require("Core.ECS.Registry")
local Physics = require("Modules.Physics.Components")
local Constructs = require("Modules.Constructs.Components")
local CameraManager = require("Modules.Cameras.Managers.CameraManager")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local SimClock = require("Shared.Helpers.SimClock")
local Salvage = require("Modules.Salvage.Components")
local Rendering = require("Modules.Rendering.Components")
local Docking = require("Modules.Docking.Components")
local Economy = require("Modules.Economy.Components")
local MarketplaceSystem = require("Modules.Economy.Systems.MarketplaceSystem")
local Construction = require("Modules.Construction.Components")
local Parts = require("Shared.Generation.Hulls.Bodies.BodyParts")

--- StationMotionSystem — a station's moving parts (`StationPart`: its habitat rings) turn about the
--- station's own axes, at the rate that pulls their gravity at the rim; its works (radars, dishes, cranes)
--- turn steadily, swing to and fro or run on rails. Closed form from the sim clock
--- (`SimClock`: still while paused, faster with the time scale), so
--- a part is where it should be however long it went unplaced. Near the camera each part is placed
--- every step; farther than `SEEN_M` (a few pixels at most) only when its station moved, and it keeps
--- the angle it had.
--- A station that dies (`Dying`) or is a burnt-out hulk (`Burnt`) drives its parts no more: from when
--- its death began (or it burnt) each slows evenly to a stop over `SPIN_DOWN_S`, and stays at the angle
--- it stopped at; a hulk's parts are burnt as its hull is. Both follow from the station's own state,
--- so a hulk loaded from a save has its parts still and burnt.
--- A big ship's parts (its cranes, boom and drill) move only while it works (`when`): a crane swings
--- while the ship is docked, from where it was built and back there when the ship leaves; a drill turns
--- while it mines and stays where it stopped. A part is drawn as its owner is: hidden with it, and
--- left out while its owner draws the coarsest level of its hull (`RenderComponent:setLods`), but for one
--- with levels of its own (a station's wheel), which its owner's levels don't hold.
--- A building depot's racks (`fold`) open and fold up with it, and stay where they are once it is lost; its crates
--- (`load`) are drawn as far as its racks are filled.
---@class StationMotionSystem
local StationMotionSystem = {}

local G = 9.81
local SEEN_M = 200e3
local TAU = 2 * math.pi
-- Seconds a part of a dead station takes to coast to a stop.
local SPIN_DOWN_S = 45

-- What each part was last placed from: its station's position and scale, whether it had stopped, and how far its
-- depot was unfolded ({x, y, z, s, still, open}).
local placedFrom = setmetatable({}, { __mode = "k" })
-- A working part's run: `since` it began (nil at rest), the angle it rests at (`rest`), and for a swing
-- the time it is back where it was built (`stopAt`) once its owner stopped.
local runs = setmetatable({}, { __mode = "k" })

---The rate a part turns at (radians a second): its steady one, else the one that pulls its gravity at
---its rim.
---@param part StationPartComponent
---@param scale number the station's (game units per mesh unit)
---@return number
function StationMotionSystem.rateOf(part, scale)
    if part.rate then return part.rate end
    local rimM = part.radius * scale / ScaleConfig:toGameUnits(1, "starSystem")
    if rimM <= 0 then return 0 end
    return (math.sqrt(part.gravity * G / rimM))
end

---A part's angle about its axis at `t`: turning at its rate, or, since `lostAt` (its station's death),
---slowing evenly to a stop over `SPIN_DOWN_S`.
---@param part StationPartComponent
---@param rate number
---@param t number
---@param lostAt number|nil
---@return number
local function angleOf(part, rate, t, lostAt)
    if not lostAt or t <= lostAt then return (part.sign * rate * t + part.phase) % TAU end
    local dt = math.min(t - lostAt, SPIN_DOWN_S)
    return (part.sign * rate * (lostAt + dt - dt * dt / (2 * SPIN_DOWN_S)) + part.phase) % TAU
end

---When a station stopped driving its parts (its death began, or it burnt), or nil while it lives.
---@param station Entity
---@return number|nil
local function lostAtOf(station)
    local dying = station:get(Salvage.Dying)
    if dying then return dying.startedAt end
    local burnt = station:get(Salvage.Burnt)
    return burnt and burnt:getSince() or nil
end

---Whether a part's owner does what moves it (`when`).
---@param owner Entity
---@param when string
---@return boolean
function StationMotionSystem.working(owner, when)
    if when == "docked" then
        local docking = owner:get(Docking.Docking)
        return docking ~= nil and docking:getPhase() == Enums.DockingPhase.Docked
    elseif when == "mining" then
        local mining = owner:get(Economy.Mining)
        return mining ~= nil and mining.startedAt ~= nil
    end
    return true
end

---A working part's angle at `t`: swinging or turning since its owner began, then back at rest (a swing
---ends its stroke where it was built; a turn stops where it is).
---@param entity Entity
---@param part StationPartComponent
---@param rate number
---@param t number
---@param owner Entity
---@return number
function StationMotionSystem.workingAngleOf(entity, part, rate, t, owner)
    local run = runs[entity]
    if not run then
        run = { rest = part.phase }
        runs[entity] = run
    end
    local on = StationMotionSystem.working(owner, part.when)
    if on and (not run.since or run.stopAt) then
        if not run.since then run.since = t end
        run.stopAt = nil
    elseif not on and run.since and not run.stopAt then
        if part.swing then
            -- To the end of the stroke it is on: a swing is where it was built every half period.
            local half = math.pi / math.max(rate, 1e-6)
            run.stopAt = run.since + math.ceil((t - run.since) / half) * half
        else
            run.rest = (run.rest + part.sign * rate * (t - run.since)) % TAU
            run.since = nil
        end
    end
    if run.stopAt and t >= run.stopAt then run.since, run.stopAt = nil, nil end
    if not run.since then return run.rest end
    if part.swing then return run.rest + part.swing * math.sin(part.sign * rate * (t - run.since)) end
    return (run.rest + part.sign * rate * (t - run.since)) % TAU
end

---A rack's angle with its depot unfolded by `open` (0..1): it starts and ends its way slowly.
---@param fold StationPartFold
---@param open number
---@return number
function StationMotionSystem.foldAngleOf(fold, open)
    return fold.angle * (1 - Parts.smooth((open - fold.from) / (fold.to - fold.from)))
end

---Places every moving part; drops those whose station is gone.
function StationMotionSystem:update()
    local t = SimClock:now()
    local eye = CameraManager:getEye()
    local seen = ScaleConfig:toGameUnits(SEEN_M, "starSystem")
    local orphans
    for entity in Registry:view(Constructs.StationPart) do
        local part = entity:get(Constructs.StationPart)
        local station = part.station
        if not (station and station:isValid()) then
            orphans = orphans or {}
            orphans[#orphans + 1] = entity
        end
        local stationRb = station and station:isValid() and station:get(Physics.RigidBody)
        local parent = stationRb and stationRb:getRigidBody()
        local own = entity:get(Physics.RigidBody)
        local rb = own and own:getRigidBody()
        -- Drawn as its owner is: hidden with it, left out while it draws its coarsest level
        local ownerRender = parent and station:get(Rendering.Render)
        local render = ownerRender and entity:get(Rendering.Render)
        local depot = parent and (part.fold or part.load) and station:get(Construction.Depot)
        if render then
            local levels = ownerRender.lods
            local shown = ownerRender:isVisible()
                and (render.lods ~= nil or not levels or (ownerRender.lodAt or 0) < #levels)
                and (not part.load or depot ~= nil and depot.filled > part.load)
            if render:isVisible() ~= shown then render:setVisible(shown) end
        end
        if parent and rb then
            local p, s = parent:getPos(), parent:getScale()
            local last = placedFrom[entity]
            local lostAt = lostAtOf(station)
            -- A hulk's parts are burnt with it
            local burnt = lostAt and station:get(Salvage.Burnt)
            if burnt and not entity:get(Salvage.Burnt) then entity:add(Salvage.Burnt(burnt:getSince())) end
            local near = not eye or (p.x - eye.x) ^ 2 + (p.y - eye.y) ^ 2 + (p.z - eye.z) ^ 2 < seen * seen
            -- Stopped: placed once more where it stopped, then only when its station moves
            local still = lostAt and t >= lostAt + SPIN_DOWN_S
            if last and still and last[5] then near = false end
            -- A depot's parts are placed while it unfolds or folds up
            local open
            if part.fold or part.load then
                open = depot and depot:getUnfolded(MarketplaceSystem:now()) or last and last[6] or 1
                near = near and last ~= nil and last[6] ~= open
            end
            -- A part its owner moves only while working is placed while it moves
            if part.when and not lostAt and near then
                local run = runs[entity]
                if last and not (run and run.since) and not StationMotionSystem.working(station, part.when) then
                    near = false
                end
            end
            if near or not last or last[1] ~= p.x or last[2] ~= p.y or last[3] ~= p.z or last[4] ~= s
                or (still and not last[5]) then
                local rot = parent:getRot()
                local at = rot:mulV(Vec3f(part.pivot.x * s, part.pivot.y * s, part.pivot.z * s))
                local rate = StationMotionSystem.rateOf(part, s)
                local angle
                if open then
                    angle = part.fold and StationMotionSystem.foldAngleOf(part.fold, open) or 0
                elseif part.when then
                    -- A dead ship's parts stay where they were
                    local run = runs[entity]
                    angle = lostAt and (run and run.rest or part.phase)
                        or StationMotionSystem.workingAngleOf(entity, part, rate, t, station)
                elseif part.swing then
                    angle = part.swing * math.sin(angleOf(part, rate, t, lostAt))
                elseif part.slide then
                    -- It lingers at the ends of its run
                    local along = math.sin(angleOf(part, rate, t, lostAt))
                    along = part.slide * s * along * (1.5 - 0.5 * along * along)
                    local run = rot:mulV(Vec3f(part.axis.x * along, part.axis.y * along, part.axis.z * along))
                    at = Vec3f(at.x + run.x, at.y + run.y, at.z + run.z)
                    angle = 0
                else
                    angle = angleOf(part, rate, t, lostAt)
                end
                rb:setPos(Position(p.x + at.x, p.y + at.y, p.z + at.z))
                rb:setScale(s)
                rb:setRot(rot:mul(Quat.FromAxisAngle(part.axis, angle)))
                if last then
                    last[1], last[2], last[3], last[4], last[5], last[6] = p.x, p.y, p.z, s, still or false, open
                else
                    placedFrom[entity] = { p.x, p.y, p.z, s, still or false, open }
                end
            end
        end
    end
    for _, entity in ipairs(orphans or {}) do Registry:destroyEntity(entity) end
end

---Destroys every station's moving parts: the game ends.
function StationMotionSystem:clear()
    local all = {}
    for entity in Registry:view(Constructs.StationPart) do all[#all + 1] = entity end
    for _, entity in ipairs(all) do Registry:destroyEntity(entity) end
    placedFrom = setmetatable({}, { __mode = "k" })
    runs = setmetatable({}, { __mode = "k" })
end

return StationMotionSystem

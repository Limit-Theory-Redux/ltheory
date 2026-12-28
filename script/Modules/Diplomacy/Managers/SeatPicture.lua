local Registry = require("Core.ECS.Registry")
local Constructs = require("Modules.Constructs.Components")
local Rendering = require("Modules.Rendering.Components")
local Physics = require("Modules.Physics.Components")
local HullStyles = require("Shared.Definitions.HullStyleDefs")
local PicturePreview = require("Render.PicturePreview")
local Seeder = require("Shared.History.Seeder")
local FrameScheduler = require("Shared.Tools.FrameScheduler")

-- Design: doc/script/diplomacy.md ("The talk")

---The picture a leader is talked to under: the station they live at. In the player's system it is the largest one of
---theirs there; elsewhere one is made in their realm's style from its seat's seed. A picture is made once, over some
---seconds, and those of the last few realms are kept.
---@class SeatPicture
local SeatPicture = {}

-- Where the station is in the picture, in its radii. The picture is wide and low: a station
-- laid flat (its axis the hull's z) is seen a little from above, one that stands upright (its axis y) leans over.
local AT, FLAT, UPRIGHT = { -0.1, 0, 4.1 }, { -0.05, 0.94, -0.34 }, { 0.74, 0.52, -0.43 }
-- The picture has this many pixels to one of the screen's along each side, so its edges are smooth.
local FINE = 2
-- How many realms' pictures are kept, the seconds a realm is looked at before its station is made, and those the
-- picture fades in over.
local KEPT, SETTLE_S, FADE_S = 5, 0.4, 0.5
-- What stands at a realm's seat, and at a pirate realm's (`StationEconomyDefs`).
local KIND, PIRATES = "Colony", "Den"

---@class SeatHull: PreviewHull
---@field flat boolean

---@class SeatJob
---@field key string
---@field realm integer
---@field at number When it was asked for
---@field hull SeatHull|nil Once it is made
---@field width integer|nil The picture's size, once somebody wants to see it
---@field height integer|nil
---@field texture Tex2D|nil
---@field shownAt number|nil

-- The realms looked at last, the latest first, each with its hull and picture.
---@type SeatJob[]
local jobs = {}

---The largest of a realm's stations here that is no carved rock: its hull.
---@param stations Entity[]|nil
---@return Mesh|nil
local function standing(stations)
    local best, size
    for _, station in ipairs(stations or {}) do
        if Registry:hasEntity(station) and not station:get(Constructs.AsteroidBase) then
            local render = station:get(Rendering.Render)
            local meshes = render and render:getMeshes()
            local entry = meshes and meshes[1]
            local body = station:get(Physics.RigidBody)
            local radius = body and body:getRigidBody() and body:getRigidBody():getBoundingRadius() or 0
            if entry and (not best or radius > size) then best, size = entry.mesh, radius end
        end
    end
    return best
end

---@param mesh Mesh
---@param style HullStyle
---@return SeatHull
local function hullOf(mesh, style)
    local StationGenerator = require("Modules.Constructs.Managers.Generators.StationGenerator")
    local material = style.material or HullStyles.styles.Industrial.material
    local made = StationGenerator:madeOf(mesh)
    return { mesh = mesh, paint = material.hullColor, accent = material.accentColor, radius = mesh:getRadius(),
        parts = made and made.parts, flat = made and made.flat or false }
end

---Has the station of a realm's seat made, so its picture is there when the talk begins.
---@param model CivModel
---@param realm integer
---@param seat integer|nil The system
---@param stations Entity[]|nil Theirs in the player's system, when the seat is there
---@return SeatJob|nil
function SeatPicture.prepare(model, realm, seat, stations)
    if not seat then return nil end
    local key = table.concat({ tostring(model.streamSeed), realm, seat, stations and 1 or 0 }, ":")
    for i, job in ipairs(jobs) do
        if job.key == key then
            if i > 1 then table.insert(jobs, 1, table.remove(jobs, i)) end
            return job
        end
    end
    local job = { key = key, realm = realm, at = Engine:getTime() }
    table.insert(jobs, 1, job)
    jobs[KEPT + 1] = nil
    local kind = Seeder.kindOf(model.factions[realm])
    local style = HullStyles.forFactionType(kind)
    local mesh = standing(stations)
    if mesh then
        job.hull = hullOf(mesh, style)
        return job
    end
    local seed = (seat * 7919 + realm * 104729) % 2147483647
    local station = kind == Enums.FactionType.Marauders and PIRATES or KIND
    FrameScheduler:spawn("seat picture", function()
        -- One only passed by in the list is not made.
        while jobs[1] == job and Engine:getTime() - job.at < SETTLE_S do FrameScheduler:nextFrame() end
        if jobs[1] ~= job then
            for i, other in ipairs(jobs) do if other == job then table.remove(jobs, i) break end end
            return
        end
        local StationGenerator = require("Modules.Constructs.Managers.Generators.StationGenerator")
        job.hull = hullOf(StationGenerator:hull(seed, HullStyles.stationGenerationOf(style, station)), style)
    end)
    return job
end

---The picture of a realm's seat and how far it has faded in, or nil while it is being made. Its parameters are those of
---`prepare`, and its size.
---@param width integer pixels
---@param height integer
---@return Tex2D|nil texture, number alpha 0..1
function SeatPicture.of(model, realm, seat, stations, width, height)
    local job = SeatPicture.prepare(model, realm, seat, stations)
    if not job or width < 1 or height < 1 then return nil, 0 end
    if job.width ~= width or job.height ~= height then
        job.width, job.height, job.texture = width, height, nil
    end
    if not job.texture then return nil, 0 end
    job.shownAt = job.shownAt or Engine:getTime()
    return job.texture, math.min(1, (Engine:getTime() - job.shownAt) / FADE_S)
end

---Draws the picture asked for last once its hull is there. Each frame before the interface, outside any render pass.
function SeatPicture.update()
    local job = jobs[1]
    if not job or job.texture or not job.hull or not job.width then return end
    local turn = job.realm * 2.399963
    local side = { math.cos(turn), 0, math.sin(turn) }
    local nose, up
    if job.hull.flat then
        nose, up = { -FLAT[1], -FLAT[2], -FLAT[3] }, side
    else
        -- Square to its axis, which so keeps its lean.
        up = UPRIGHT
        local along = (side[1] * up[1] + side[3] * up[3]) / (up[1] ^ 2 + up[2] ^ 2 + up[3] ^ 2)
        nose = { side[1] - up[1] * along, -up[2] * along, side[3] - up[3] * along }
    end
    job.texture = PicturePreview.portrait(job.hull, AT, nose, up, job.width * FINE, job.height * FINE)
end

return SeatPicture

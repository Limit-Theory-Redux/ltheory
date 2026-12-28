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
---frames, and kept while its realm is talked to.
---@class SeatPicture
local SeatPicture = {}

-- Where the station is in the picture, in its radii, near enough to be cut off. The picture is wide and low: a station
-- laid flat (its axis the hull's z) is seen a little from above, one that stands upright (its axis y) leans over.
local AT, FLAT, UPRIGHT = { -0.12, -0.05, 3.9 }, { -0.05, 0.94, -0.34 }, { 0.74, 0.52, -0.43 }
-- What stands at a realm's seat, and at a pirate realm's (`StationEconomyDefs`).
local KIND, PIRATES = "Colony", "Den"

---@class SeatHull: PreviewHull
---@field flat boolean

---@type { key: string, realm: integer, width: integer, height: integer, hull: SeatHull|nil, texture: Tex2D|nil }|nil
local wanted = nil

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

---The picture of a realm's seat, or nil while it is being made.
---@param model CivModel
---@param realm integer
---@param seat integer|nil The system
---@param stations Entity[]|nil Theirs in the player's system, when the seat is there
---@param width integer pixels
---@param height integer
---@return Tex2D|nil
function SeatPicture.of(model, realm, seat, stations, width, height)
    if not seat or width < 1 or height < 1 then return nil end
    local key = table.concat({ tostring(model.streamSeed), realm, seat, stations and 1 or 0 }, ":")
    if wanted and wanted.key == key then
        if wanted.width ~= width or wanted.height ~= height then
            wanted.width, wanted.height, wanted.texture = width, height, nil
        end
        return wanted.texture
    end
    local job = { key = key, realm = realm, width = width, height = height }
    wanted = job
    local kind = Seeder.kindOf(model.factions[realm])
    local style = HullStyles.forFactionType(kind)
    local mesh = standing(stations)
    if mesh then
        job.hull = hullOf(mesh, style)
        return nil
    end
    local seed = (seat * 7919 + realm * 104729) % 2147483647
    local station = kind == Enums.FactionType.Marauders and PIRATES or KIND
    FrameScheduler:spawn("seat picture", function()
        if wanted ~= job then return end
        local StationGenerator = require("Modules.Constructs.Managers.Generators.StationGenerator")
        job.hull = hullOf(StationGenerator:hull(seed, HullStyles.stationGenerationOf(style, station)), style)
    end)
    return nil
end

---Draws the picture asked for once its hull is there. Each frame before the interface, outside any render pass.
function SeatPicture.update()
    local job = wanted
    if not job or job.texture or not job.hull then return end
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
    job.texture = PicturePreview.portrait(job.hull, AT, nose, up, job.width, job.height)
end

---Lets the picture go.
function SeatPicture.clear() wanted = nil end

return SeatPicture

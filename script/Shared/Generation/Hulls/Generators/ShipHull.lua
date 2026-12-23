-- A ship as its faction builds them (`ShipBodies`): its hull, its engines' exhausts and its mount sockets, with its
-- shape alone as its far level and what it collides as.
-- Design: doc/script/ship-bodies.md

local HullBuilder = require("Shared.Generation.Hulls.HullBuilder")
local HullCommon = require("Shared.Generation.Hulls.HullCommon")
local ShipBodies = require("Shared.Generation.Hulls.ShipBodies")

-- The radius on screen, in pixels, below which a ship's shape alone is drawn: its seams are under a pixel there.
local LOD_PX = { 60 }
-- How far its occlusion reaches, in its radius: into its seams and trenches, not across the hull.
local AO_REACH = 0.08

---@class ShipHull
---@overload fun(self: ShipHull): ShipHull class internal
---@overload fun(): ShipHull class external
local ShipHull = Class("ShipHull", function(self)
    self.id = "ship"
    -- Plain data and meshes, nothing of the main thread's: a worker can make it (`HullJobs.generate`).
    self.onWorker = true
end)

---@param seed integer
---@param params table {kind (a key of its rules' `kinds`), form (a `HullLanguages` key), hardpoints, mountForm, family,
---radius, albedo}
---@return table {mesh, lods, lodPx, collision, sockets, exhausts, generator}
function ShipHull:generate(seed, params)
    local builder = HullBuilder()
    builder.mountForm, builder.weld = params.mountForm or params.form, true
    -- A test may build every ship in one family (`LTHEORY_SHIP_BODY=<name>`).
    local family = ShipBodies:build(builder, seed, params, os.getenv("LTHEORY_SHIP_BODY") or params.family)
    local mesh, sockets = builder:finish(params.radius, true, 32, { x = 0 })
    local shape = HullBuilder()
    shape.weld = true
    ShipBodies:build(shape, seed, params, family, true)
    local at = builder.finishedTransform
    local coarse = shape:finish(params.radius, true, 32, { x = at.cx, y = at.cy, z = at.cz, s = at.s })
    local generator = HullCommon:record(self.id, seed, { albedo = params.albedo, preset = family }, sockets)
    generator.aoReach = AO_REACH
    return { mesh = mesh, lods = { coarse }, lodPx = LOD_PX, collision = coarse, sockets = sockets,
        exhausts = builder:getExhausts(), generator = generator }
end

return ShipHull()

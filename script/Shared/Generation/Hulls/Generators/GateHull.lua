-- A jump gate as its faction builds them (`GateBodies`): a massive form round the mouth a ship flies through, with its
-- shape alone as its far level and what it collides as.
--
-- Its axis is z: the front (-z, the engine's forward) faces the system; a ship leaving flies through the mouth toward
-- +z, one arriving comes out of it toward -z. Nothing of it is nearer the axis than the mouth's radius but the
-- emitters' tips. `size` (1..3) sets how large its detail is against the mouth; `state` changes the same design:
-- "building" leaves part of it open in scaffolding, "damaged" breaks an arc or two, "derelict" more and dark, "closed"
-- shutters the mouth.
-- Design: doc/script/gate-bodies.md

local GateBodies = require("Shared.Generation.Hulls.GateBodies")
local HullBuilder = require("Shared.Generation.Hulls.HullBuilder")
local HullCommon = require("Shared.Generation.Hulls.HullCommon")

-- The radius on screen, in pixels, below which a gate's shape alone is drawn.
local LOD_PX = { 170 }
-- Inside the solid ring every gate has round its mouth (1.05 to 1.10 in the thinnest), in the mouth's radius: what a
-- wormhole's rim, opened in it, lies on. Further out it would show in the gaps of the gate's frame.
local RING = 1.09

---@class GateHull
---@overload fun(self: GateHull): GateHull class internal
---@overload fun(): GateHull class external
local GateHull = Class("GateHull", function(self)
    self.id = "gate"
    -- Plain data and meshes, nothing of the main thread's: a worker can make it (`HullJobs.generate`).
    self.onWorker = true
end)

---@param seed integer
---@param params table {form, size, state, family, radius, albedo}
---@return table {mesh, lods, lodPx, collision, sockets, ports, mouth, slots, generator}
function GateHull:generate(seed, params)
    params = params or {}
    local builder = HullBuilder()
    builder.mountForm, builder.weld = params.form, true
    -- A test may build every gate in one family (`LTHEORY_GATE_BODY=<name>`).
    local family, zs = GateBodies:build(builder, seed, params, os.getenv("LTHEORY_GATE_BODY") or params.family)
    local mesh, sockets = builder:finish(params.radius, true, 32)
    local shape = HullBuilder()
    shape.weld = true
    GateBodies:build(shape, seed, params, family, true)
    local at = builder.finishedTransform
    local coarse = shape:finish(params.radius, true, 32, { x = at.cx, y = at.cy, z = at.cz, s = at.s })
    -- The mouth: the way through, about the axis it was built round.
    local radius = GateBodies.MOUTH * at.s
    local mouth = { x = -at.cx * at.s, y = -at.cy * at.s, z = -at.cz * at.s, radius = radius, ring = radius * RING }
    local slots = {}
    for i, z in ipairs(zs) do slots[i] = { x = mouth.x, y = mouth.y, z = (z - at.cz) * at.s } end
    local generator = HullCommon:record(self.id, seed, { albedo = params.albedo or 0.15, preset = family }, sockets)
    generator.aoReach = 0.025
    return { mesh = mesh, lods = { coarse }, lodPx = LOD_PX, collision = coarse, sockets = sockets, ports = {},
        mouth = mouth, slots = slots, generator = generator }
end

return GateHull()

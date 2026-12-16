-- A berth's clamp (an asteroid base's: doc/script/asteroid-bases.md): an arm on a hinge block that
-- reaches out to a docked ship's hull, a pad at its end with amber lights either side. Built alone in
-- its own builder, in kit units, along +z from its hinge at the origin; whoever places it turns it.
local HullBuilder = require("Shared.Generation.Hulls.HullBuilder")
local StationKit = require("Shared.Generation.Hulls.StationKit")

---@class BerthClamp
local BerthClamp = {}

-- Its arm's thickness and its pad's half size, shares of its length (at least these, kit units).
local THICK, PAD = 0.07, 0.12
local LEAST_THICK = 0.08

---Builds a clamp `length` long (kit units) in the style's `form` into a builder of its own.
---@param form string
---@param rng RNG
---@param length number
---@return HullBuilder
function BerthClamp.build(form, rng, length)
    local builder = HullBuilder()
    builder.mountForm = form
    local ctx = StationKit:context(builder, rng, form, 10, 1)
    local thick = math.max(length * THICK, LEAST_THICK)
    local pad = math.max(length * PAD, thick * 1.8)
    builder:tagged(builder.Tag.Body, function()
        StationKit:footing(ctx, -thick, thick, thick * 1.6)
        StationKit:strut(ctx, { 0, 0, 0 }, { 0, 0, length - thick }, thick)
        StationKit:box(builder, 0, 0, length - thick * 0.5, pad, pad, thick * 0.5)
    end)
    builder:tagged(builder.Tag.Light + HullBuilder.Light.Amber, function()
        StationKit:cube(builder, 0, pad * 0.8, length - thick * 1.4, thick * 0.6)
        StationKit:cube(builder, 0, -pad * 0.8, length - thick * 1.4, thick * 0.6)
    end)
    return builder
end

return BerthClamp

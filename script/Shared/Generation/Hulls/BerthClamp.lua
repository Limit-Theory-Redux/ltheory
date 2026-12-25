-- A berth's clamp (an asteroid base's: doc/script/asteroid-bases.md): a braced arm on a hinge drum that
-- reaches out to a docked ship's hull, a pad at its end with amber lights either side. Built alone in
-- its own builder, in kit units, along +z from its hinge at the origin; whoever places it turns it.
local Languages = require("Config.Gen.Rulesets.Hulls.HullLanguages")
local HullBuilder = require("Shared.Generation.Hulls.HullBuilder")
local HullSkin = require("Shared.Generation.Hulls.HullSkin")
local Parts = require("Shared.Generation.Hulls.Bodies.BodyParts")

local Fitted, row = HullBuilder.Fitted, Parts.row

---@class BerthClamp
local BerthClamp = {}

-- Its arm's thickness and its pad's half size, shares of its length (at least these, kit units).
local THICK, PAD = 0.07, 0.12
local LEAST_THICK = 0.08

---Builds a clamp `length` long (kit units, `unitM` metres each) in the style's `form` into a builder of its own.
---@param form string
---@param rng RNG
---@param length number
---@param unitM number
---@return HullBuilder
function BerthClamp.build(form, rng, length, unitM)
    local builder = HullBuilder()
    builder.mountForm = form
    local language = Languages[form] or Languages.industrial
    local skin = HullSkin(builder, RNG.Create(rng:get31()), 0.5 / unitM, language, 1 - language.finish)
    local thick = math.max(length * THICK, LEAST_THICK)
    local pad = math.max(length * PAD, thick * 1.8)
    local plated = { row(1, "plate", { tone = Fitted.Light, length = 60 }) }
    -- The hinge, across the way it swings.
    skin:beam(function(t)
        return { o = { thick * 2.4 * (2 * t - 1), 0, 0 }, x = { 0, 1, 0 }, y = { 0, 0, 1 }, w = thick * 1.5,
            h = thick * 1.5 }
    end, 0, 1, Parts.HEX, { plated, { row(1, "ribs", { pitch = 9, depth = 3 }) } }, { k = 6, cap = true })
    -- The arm: thinner toward the ship, machinery down its sides, a ram under it.
    skin:beam(function(t)
        local w = thick * (1.15 - 0.5 * t)
        return { o = { 0, 0, (length - thick) * t }, x = { 1, 0, 0 }, y = { 0, 1, 0 }, w = w, h = w * 1.3 }
    end, 0, 1, Parts.SLAB, { { row(1, "trench", { depth = 4 }) }, plated }, { k = 10, cap = true })
    skin:bar({ 0, -thick * 2, 0 }, { 0, -thick * 0.7, length * 0.62 }, thick * 0.3)
    -- The pad, in the accent, its face in ribs that take the hull.
    skin:beam(function(t)
        local w = pad * (0.55 + 0.45 * t)
        return { o = { 0, 0, length - thick * (1.6 - 1.6 * t) }, x = { 1, 0, 0 }, y = { 0, 1, 0 }, w = w, h = w }
    end, 0, 1, Parts.SLAB, { { row(1, "plate", { tone = Fitted.Accent, length = 40 }) } }, { k = 4, cap = true })
    builder:tagged(builder.Tag.Light + HullBuilder.Light.Amber, function()
        local h, z = thick * 0.3, length - thick * 2
        for _, side in ipairs({ -1, 1 }) do
            builder:panel({ -h, side * pad * 0.7, z, h, h, h }, { h, side * pad * 0.7, z, h, h, h })
        end
    end)
    return builder
end

return BerthClamp

-- The hull size icons, which the HUD (`SensorHudStyle`, `HudPainter`) and the docked screens draw
-- alike: a cluster of small diamonds, one per size tier (`ShipTierDefs`, T1 to T7), so the bigger the
-- ship, the more of them. The icon is the hull, not its role: a scan tells what a ship does. `group` is
-- the hull's size group (1 small, 2 medium, 3 large), which sizes the radar's dot and icon and picks
-- the target panel's wireframe.

---@class HullIcon
---@field count integer How many diamonds
---@field group integer The hull's size group: 1 small, 2 medium, 3 large

local HullIconDefs = {
    ---@type HullIcon[] By size tier
    byTier = {
        { count = 1, group = 1 },
        { count = 2, group = 2 },
        { count = 3, group = 2 },
        { count = 4, group = 3 },
        { count = 5, group = 3 },
        { count = 6, group = 3 },
        { count = 7, group = 3 },
    },
    -- Where the diamonds sit, by count, packed edge to edge on a grid turned 45 degrees: one, a pair, a
    -- chevron, a diamond of four, a ring of six (a point at its top and bottom) without its bottom one,
    -- the whole ring, and the ring with one in its middle. In steps from the cluster's middle (y down), a
    -- step being half a diamond's height.
    clusters = {
        { { 0, 0 } },
        { { -1, 0 }, { 1, 0 } },
        { { 0, -0.5 }, { -1, 0.5 }, { 1, 0.5 } },
        { { 0, -1 }, { -1, 0 }, { 1, 0 }, { 0, 1 } },
        { { 0, -1.5 }, { -1, -0.5 }, { 1, -0.5 }, { -1, 1.5 }, { 1, 1.5 } },
        { { 0, -2 }, { -1, -1 }, { 1, -1 }, { -1, 1 }, { 1, 1 }, { 0, 2 } },
        { { 0, -2 }, { -1, -1 }, { 1, -1 }, { 0, 0 }, { -1, 1 }, { 1, 1 }, { 0, 2 } },
    },
    step = 1.1 / 6, -- a step, in icon sizes: the ring of six is 1.1 sizes tall
    gap = 0.09, -- the gap between neighbouring diamonds, in steps
}

---A cluster's step and its diamonds' height for an icon `size` tall: the diamonds edge to edge with
---`gap` steps between neighbours, but no less than `minGap`, and no smaller than `minDiamond` (both in
---the units of `size`). On the smallest icons `minDiamond` wins over `minGap`, which would eat the
---diamonds.
---@param size number
---@param minGap number|nil
---@param minDiamond number|nil
---@return number step
---@return number diamond
function HullIconDefs.measure(size, minGap, minDiamond)
    local step = HullIconDefs.step * size
    local gap = math.max(minGap or 0, HullIconDefs.gap * step)
    return step, math.max(minDiamond or 0, 2 * step - math.sqrt(2) * gap)
end

---The icon of a size tier; the smallest for none.
---@param tier integer|nil
---@return HullIcon
function HullIconDefs.of(tier)
    return HullIconDefs.byTier[tier] or HullIconDefs.byTier[1]
end

return HullIconDefs

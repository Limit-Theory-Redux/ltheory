-- Where a moved element snaps in the HUD layout (HudLayout): to the screen's
-- centre lines, its margin (`MARGIN`) and the edges and middles of the other
-- elements' boxes, once an edge or the middle of its own box comes within
-- `SNAP` window pixels of one. A turned element snaps by the upright box round
-- it as it shows (the layout's `bounds`).
--
--   local dx, dy, guides = HudLayoutSnap.move(layout, id, place, dx, dy)

local HudElement = require("UI.HmGui.Components.Hud.HudElement")

local HudLayoutSnap = {}

HudLayoutSnap.SNAP = 8    -- window pixels within which a move snaps
HudLayoutSnap.MARGIN = 24 -- the screen's margin, reference pixels from its edges

--- Where a move by dx, dy window pixels of element `id` at `place` lands in
--- `layout` (a HudLayout) with snapping: the move, and the guides that show
--- what it lines up with ({ axis, at, from, to, what, other }).
---@param layout table
---@param id string
---@param place HudPlace
---@param dx number
---@param dy number
---@return number dx, number dy, table[] guides
function HudLayoutSnap.move(layout, id, place, dx, dy)
    local s, W, H = layout.screen()
    local l, t, r, b = layout:bounds(id, place)
    l, t, r, b = l + dx, t + dy, r + dx, b + dy
    local m = HudLayoutSnap.MARGIN * s
    local targets = {
        x = { { W / 2, 0, H, "the centre" }, { m, 0, H, "the margin" }, { W - m, 0, H, "the margin" } },
        y = { { H / 2, 0, W, "the centre" }, { m, 0, W, "the margin" }, { H - m, 0, W, "the margin" } },
    }
    for _, other in ipairs(layout.ids) do
        local oLeft, oTop, oRight, oBottom = layout:bounds(other)
        if other ~= id and oLeft then
            local name = HudElement.declaration(other).name
            for _, x in ipairs({ oLeft, (oLeft + oRight) / 2, oRight }) do
                table.insert(targets.x, { x, math.min(t, oTop), math.max(b, oBottom), name, true })
            end
            for _, y in ipairs({ oTop, (oTop + oBottom) / 2, oBottom }) do
                table.insert(targets.y, { y, math.min(l, oLeft), math.max(r, oRight), name, true })
            end
        end
    end
    local function best(edges, list)
        local found, by = nil, HudLayoutSnap.SNAP + 1
        for _, edge in ipairs(edges) do
            for _, target in ipairs(list) do
                local d = target[1] - edge
                if math.abs(d) < math.abs(by) then found, by = target, d end
            end
        end
        return found, found and by or 0
    end
    local gx, sx = best({ l, (l + r) / 2, r }, targets.x)
    local gy, sy = best({ t, (t + b) / 2, b }, targets.y)
    local guides = {}
    if gx then
        guides[#guides + 1] = { axis = "x", at = gx[1], from = gx[2], to = gx[3], what = gx[4], other = gx[5] }
    end
    if gy then
        guides[#guides + 1] = { axis = "y", at = gy[1], from = gy[2], to = gy[3], what = gy[4], other = gy[5] }
    end
    -- an element's guide runs over both boxes, with the move
    for _, g in ipairs(guides) do
        if g.other then
            if g.axis == "x" then g.from, g.to = math.min(g.from, t + sy), math.max(g.to, b + sy) end
            if g.axis == "y" then g.from, g.to = math.min(g.from, l + sx), math.max(g.to, r + sx) end
        end
    end
    return dx + sx, dy + sy, guides
end

return HudLayoutSnap

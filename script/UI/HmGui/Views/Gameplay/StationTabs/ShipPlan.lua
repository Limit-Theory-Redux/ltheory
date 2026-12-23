local S = require("UI.HmGui.Views.Gameplay.StationTabs.Shared")
local StationFrame = S.StationFrame
local EdgeStyle = require("UI.HmGui.Styles.EdgeStyle")
local HullOutline = require("Shared.Gen.Models.HullOutline")
local ItemTiers = require("Shared.Definitions.ItemTiers")
local ItemTooltip = require("UI.HmGui.Components.Hud.ItemTooltip")
local ScrollBar = require("UI.HmGui.Components.ScrollBar")
local C, F, E = StationFrame.C, StationFrame.F, EdgeStyle.color
local px, txt = StationFrame.px, StationFrame.txt
local LEFT, CENTER = AlignHorizontal.Left, AlignHorizontal.Center
local MIDDLE = AlignVertical.Center

--- The ship from above with its slots around it, for the Refit tab.
---@class (exact) ShipPlan
---@field TILE_H number
---@field TILE_GAP number
---@field pressed fun(hover: boolean): boolean
---@field cutText fun(text: string, font: string, size: number, width: number, color: Color)
---@field mounts fun(ship: Entity, mounts: FittingSlotRow[], selected: FittingSlotRow|nil, W: number, H: number): string|nil
---@field moduleRows fun(n: integer): integer
---@field modules fun(slots: FittingSlotRow[], selected: FittingSlotRow|nil, W: number): string|nil
local ShipPlan = {}

local MOUNT_W, MOUNT_H, TAB_H = 300, 58, 18
local TILE_GAP, TILES_PER_ROW = 8, 6
local SLICES = 72 -- how finely the hull is outlined
-- (solid: the pieces of a line overlap where they meet, which shows through a clear color)
local HULL_EDGE, LEADER = E.hullEdge, E.leader
ShipPlan.TILE_H = 54 -- a module slot's tile
ShipPlan.TILE_GAP = TILE_GAP

---@class (exact) FittingSlotRow
---@field kind "mount"|"module"|"auxiliary"|"keystone"
---@field id string
---@field label string
---@field size string the largest part it takes: S, M, L or C
---@field mountId? string
---@field slot? integer
---@field fitted? FittingDefinition

--- Clicked with the mouse this frame.
---@param hover boolean
---@return boolean
function ShipPlan.pressed(hover)
    return hover and not ScrollBar.anyHovered() and Input:mouse():isPressed(MouseControl.Left)
end

--- A line of text cut to a width (design px).
---@param text string
---@param font string
---@param size number
---@param width number
---@param color Color
function ShipPlan.cutText(text, font, size, width, color)
    local f = StationFrame.font(font, size)
    Gui:text(EdgeStyle.truncate(text, f, px(width)), f, color)
end

---@class (exact) ShipOutline
---@field mesh Mesh
---@field plan HullPlan|nil

--- The outline of the ship being flown, worked out once a hull.
---@type ShipOutline|nil
local outline = nil

---@param mesh Mesh|nil
---@return HullPlan|nil
local function planOf(mesh)
    if not mesh then return nil end
    if not outline or outline.mesh ~= mesh then
        outline = { mesh = mesh, plan = HullOutline.ofMesh(mesh, SLICES) }
    end
    return outline.plan
end

--- A line between two points of the current container (screen px).
---@param x0 number
---@param y0 number
---@param x1 number
---@param y1 number
---@param width number
---@param color Color
local function line(x0, y0, x1, y1, width, color)
    local pad = width + 2
    local left, top = math.min(x0, x1) - pad, math.min(y0, y1) - pad
    local w, h = math.abs(x1 - x0) + 2 * pad, math.abs(y1 - y0) + 2 * pad
    Gui:strokeBetween(color, (x0 - left) / w, (y0 - top) / h, (x1 - left) / w, (y1 - top) / h, 0, width)
    Gui:setStrokeRoundCaps(true)
    Gui:setFixedSize(w, h)
    Gui:setPosition(left, top)
end

--- One slot's tile: the part's picture, its name in its tier's color and
--- where it is. Returns whether it was clicked.
---@param s FittingSlotRow
---@param on boolean it is the slot being changed
---@param w number
---@param h number
---@return boolean
local function slotTile(s, on, w, h)
    local pic, pad = h - 18, 8
    local textW = w - pic - 3 * pad
    Gui:beginStackContainer()
    Gui:setFixedSize(px(w), px(h))
    local hover = Gui:isMouseOver(FocusType.Mouse)
    Gui:setBackgroundColor(on and C.SELECT or (hover and C.HOVER or C.TILE))
    Gui:beginHorizontalContainer()
    Gui:setAlignment(LEFT, MIDDLE)
    Gui:setChildrenAlignment(LEFT, MIDDLE)
    Gui:setPadding(px(pad), 0)
    Gui:setSpacing(px(pad))
    if s.fitted then
        StationFrame.itemBadge(s.fitted, pic)
    else
        Gui:beginStackContainer()
        Gui:setFixedSize(px(pic), px(pic))
        Gui:setBorderWidth(1)
        Gui:setBorderColor(C.DASH)
        txt("+", F.BODY, 18, C.DIM)
        Gui:setAlignment(CENTER, MIDDLE)
        Gui:endContainer()
    end
    Gui:beginVerticalContainer()
    Gui:setSpacing(px(2))
    ShipPlan.cutText(s.fitted and s.fitted.displayName or "Empty", F.BODY_SEMI, 14, textW,
        s.fitted and StationFrame.itemColor(s.fitted) or C.DIM)
    ShipPlan.cutText(s.label .. " · " .. ItemTiers.classLabel(s.size), F.BODY, 12, textW, on and C.TEXT or C.SUB)
    Gui:endContainer()
    Gui:endContainer()
    -- (the border over the rest, so the tile stays the same size with it)
    Gui:beginStackContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setBorderWidth(on and math.max(2, px(2)) or 1)
    Gui:setBorderColor(on and C.ACCENT or (s.fitted and C.EDGE or C.DASH))
    Gui:endContainer()
    Gui:endContainer()
    if hover and s.fitted then ItemTooltip.hover(s.fitted) end
    return ShipPlan.pressed(hover)
end

---@param plan HullPlan
---@param cx number the center line (screen px)
---@param top number the bow
---@param k number screen px a mesh unit
local function drawHull(plan, cx, top, k)
    local step = plan.length * k / SLICES
    local widths = plan.halfWidths
    for i, half in ipairs(widths) do
        local y0, y1 = math.floor(top + (i - 1) * step + 0.5), math.floor(top + i * step + 0.5)
        if half > 0 and y1 > y0 then
            Gui:beginStackContainer()
            Gui:setFixedSize(2 * half * k, y1 - y0)
            Gui:setPosition(cx - half * k, y0)
            Gui:setBackgroundColor(EdgeStyle.alpha(E.teal, 0.07))
            Gui:endContainer()
        end
    end
    local edge = HULL_EDGE
    local wide = math.max(1.5, StationFrame.scale() * 1.5)
    for i = 1, SLICES - 1 do
        local y0, y1 = top + (i - 0.5) * step, top + (i + 0.5) * step
        line(cx - widths[i] * k, y0, cx - widths[i + 1] * k, y1, wide, edge)
        line(cx + widths[i] * k, y0, cx + widths[i + 1] * k, y1, wide, edge)
    end
    for _, i in ipairs({ 1, SLICES }) do
        local y = top + (i - 0.5) * step
        line(cx - widths[i] * k, y, cx + widths[i] * k, y, wide, edge)
    end
end

--- The hull from above, its mounts' tiles down either side and a line from
--- each to where it sits. Returns the slot clicked.
---@param ship Entity
---@param mounts FittingSlotRow[]
---@param selected FittingSlotRow|nil
---@param W number
---@param H number
---@return string|nil
function ShipPlan.mounts(ship, mounts, selected, W, H)
    local data = ship:get(require("Modules.Constructs.Components").ShipData)
    local plan = data and planOf(data:getGeneratedMesh())
    ---@type table<string, Position|Vec3f>
    local at = {}
    for _, socket in ipairs(data and data:getGeneratedMountSockets() or {}) do
        if socket.localPosition then at[socket.socketId] = socket.localPosition end
    end
    Gui:beginStackContainer()
    Gui:setFixedSize(px(W), px(H))

    -- As big as fits between the tiles, bow up
    local cx = px(W) / 2
    ---@type number, number
    local k, top = 1, 0
    if plan then
        k = math.min(px(H - 24) / plan.length, px(W - 2 * MOUNT_W - 110) / (2 * plan.halfBeam))
        top = (px(H) - plan.length * k) / 2
        drawHull(plan, cx, top, k)
    end

    -- Tiles from bow to stern, port on the left
    ---@type FittingSlotRow[], FittingSlotRow[]
    local port, starboard = {}, {}
    for _, s in ipairs(mounts) do
        local p = at[s.mountId]
        local left = #port <= #starboard
        if p then left = p.x < 0 end
        table.insert(left and port or starboard, s)
    end
    ---@type string|nil
    local clicked = nil
    for _, side in ipairs({ port, starboard }) do
        table.sort(side, function(a, b)
            local pa, pb = at[a.mountId], at[b.mountId]
            local za, zb = pa and pa.z or 0, pb and pb.z or 0
            if za ~= zb then return za < zb end
            return a.id < b.id
        end)
        local left = side == port
        local each = math.min(H / math.max(1, #side), MOUNT_H + TAB_H + 26)
        for i, s in ipairs(side) do
            local on = selected ~= nil and s.id == selected.id
            local y = H / 2 + (i - 1 - #side / 2) * each + (each - MOUNT_H + TAB_H) / 2
            local p = at[s.mountId]
            if p and plan then
                -- Level out of the tile, then to the mount
                local mx, my = cx + p.x * k, top + (p.z - plan.bow) * k
                local tx, ty = px(left and MOUNT_W + 4 or W - MOUNT_W - 4), px(y + MOUNT_H / 2)
                local bend = tx + (left and 1 or -1) * px(22)
                local color = on and C.ACCENT or LEADER
                local wide = on and math.max(2, px(2)) or 1
                line(tx, ty, bend, ty, wide, color)
                line(bend, ty, mx, my, wide, color)
                local d = px(on and 14 or 10)
                Gui:circle(on and C.ACCENT or (s.fitted and C.VALUE or C.DIM), false)
                Gui:setFixedSize(d, d)
                Gui:setPosition(mx - d / 2, my - d / 2)
            end
            Gui:beginVerticalContainer()
            Gui:setFixedSize(px(MOUNT_W), px(MOUNT_H + TAB_H))
            Gui:setPosition(px(left and 0 or W - MOUNT_W), px(y - TAB_H))
            Gui:beginStackContainer()
            Gui:setFixedHeight(px(TAB_H))
            if on then
                Gui:setPadding(px(8), 0)
                Gui:setBackgroundColor(C.ACCENT)
                txt("Changing this slot", F.BODY_SEMI, 12, E.ink)
                Gui:setAlignment(LEFT, MIDDLE)
            end
            Gui:endContainer()
            if slotTile(s, on, MOUNT_W, MOUNT_H) then clicked = s.id end
            Gui:endContainer()
        end
    end
    Gui:endContainer()
    return clicked
end

--- How many rows of tiles `n` module slots take.
---@param n integer
---@return integer
function ShipPlan.moduleRows(n) return math.ceil(n / TILES_PER_ROW) end

--- The module slots, in rows under the ship. Returns the slot clicked.
---@param slots FittingSlotRow[]
---@param selected FittingSlotRow|nil
---@param W number
---@return string|nil
function ShipPlan.modules(slots, selected, W)
    ---@type string|nil
    local clicked = nil
    local rows = ShipPlan.moduleRows(#slots)
    local perRow = math.ceil(#slots / math.max(1, rows))
    local w = math.min(240, math.floor((W - 4 - (perRow - 1) * TILE_GAP) / math.max(1, perRow)))
    for r = 1, rows do
        Gui:beginHorizontalContainer()
        Gui:setAlignment(CENTER, AlignVertical.Top)
        Gui:setSpacing(px(TILE_GAP))
        for i = (r - 1) * perRow + 1, math.min(#slots, r * perRow) do
            local s = slots[i]
            if slotTile(s, selected ~= nil and s.id == selected.id, w, ShipPlan.TILE_H) then clicked = s.id end
        end
        Gui:endContainer()
    end
    return clicked
end

return ShipPlan

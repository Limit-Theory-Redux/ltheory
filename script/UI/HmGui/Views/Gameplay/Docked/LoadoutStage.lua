-- The Loadout screen's stage: the ship as the HUD's hologram (`Render/Hologram.lua`), flat and fixed,
-- seen from above, nose up, on a faint grid, with a pin on each weapon mount and engine; and the slot
-- list over its left side, by section (hardpoints, engines, systems). Rows and pins share one
-- selection: hovering either lights both, clicking either selects its slot. `plan` draws the stage
-- without the list, with the HUD's side view of the ship small in a corner (the Ship overview's);
-- `design` draws a design's hull before any ship has it, without pins, through lenses of its own (the
-- Shipyard's).

local Hologram = require("Render.Hologram")
local HologramStyle = require("UI.HmGui.Styles.HologramStyle")
local RenderComp = require("Modules.Rendering.Components").Render
local Style = require("UI.HmGui.Views.Gameplay.Docked.Style")
local LoadoutLook = require("UI.HmGui.Views.Gameplay.Docked.LoadoutLook")

local C = Style.Color
local F = Style.Font
local Group = LoadoutLook.GroupColor

local LoadoutStage = {}

-- The stage's border, outside its size: a stage `width` x `height` takes that plus 2 * BORDER a side.
LoadoutStage.BORDER = 1

local GROUND = Style.rgb("0a1017")
local GRID = 24
local GRID_COLOR = Color(51 / 255, 230 / 255, 255 / 255, 0.045)
local LIST_W = 300
local LIST_INSET = 10
local ROW_H = 26
-- A row's name column: the list less its padding, the row's, the icon, the gaps and the pips.
local NAME_W = LIST_W - 16 - 12 - 20 - 16 - 30
local PIN = 34
local SECTIONS = { { "hardpoints", "Hardpoints" }, { "engines", "Engines" }, { "systems", "Systems" } }

-- From above, nose up: the hologram's side view (it looks along the hull's wider cross axis) with the
-- ship turned a quarter about its length, so the axis across its top faces the camera instead.
-- Row-major 3x3 (`HologramView.rotation`): for a hull wider in x, its +y to the camera's side (-x);
-- for one wider in y, its +x to the camera's side (-y).
local FROM_ABOVE = { x = { 0, -1, 0, 1, 0, 0, 0, 0, 1 }, y = { 0, 1, 0, -1, 0, 0, 0, 0, 1 } }
local VIEW = { view = "side", faceGain = 0.8, edgeGain = 1, edgeAngle = 24 }
-- The HUD's ship panel's view (`Components/Hud/ShipPanel.lua`), without its lean.
local SIDE_VIEW = { view = "side", faceGain = 1, edgeGain = 1, edgeAngle = 24 }
local SIDE = 110

local holo = Hologram.Create()
-- What draws the hologram, and how: from above (the stage, its pins projected through `holo`) or
-- from the side, small in the plan's corner.
local ABOVE = { hologram = holo, view = VIEW, above = true }
local SIDE_LENS = { hologram = Hologram.Create(), view = SIDE_VIEW }
-- A RenderComp's mesh list (or a lone hull's mesh) -> its meshes, and the axis the hull is wider
-- along (x or y).
local shapes = setmetatable({}, { __mode = "k" })

---The shape of `meshes`, kept under `key`: the meshes, and the cross axis the hull is wider along.
---@return { meshes: Mesh[], wide: string }
local function shapeFor(key, meshes)
    local shape = shapes[key]
    if not shape then
        local box = meshes[1]:getBound()
        local wide = (box.uppery - box.lowery) > (box.upperx - box.lowerx) and "y" or "x"
        shape = { meshes = meshes, wide = wide }
        shapes[key] = shape
    end
    return shape
end

---The ship's shape (`shapeFor`); nil without meshes.
---@param ship Entity
---@return { meshes: Mesh[], wide: string }|nil
local function shapeOf(ship)
    local rend = ship:get(RenderComp)
    local list = rend and rend:getMeshes()
    if not list or #list == 0 then return nil end
    if shapes[list] then return shapes[list] end
    local meshes = {}
    for i, entry in ipairs(list) do meshes[i] = entry.mesh end
    return shapeFor(list, meshes)
end

---Begins the stage, `width` x `height`: its ground, its border and the faint grid over it. End it with
---`Gui:endContainer()`.
local function beginStage(width, height)
    Gui:beginStackContainer()
    Gui:setFixedSize(width, height)
    Gui:setBackgroundColor(GROUND)
    Gui:setBorderWidth(LoadoutStage.BORDER)
    Gui:setBorderColor(C.Line)
    Gui:setClipping(true)
    for x = GRID, width - 1, GRID do
        Style.rect(1, height, GRID_COLOR)
        Gui:setPosition(x, 0)
    end
    for y = GRID, height - 1, GRID do
        Style.rect(width, 1, GRID_COLOR)
        Gui:setPosition(0, y)
    end
end

---Draws the hologram of a ship's `shape` `size` across with its top left at `x, y`, through `lens`
---(`ABOVE` by default: turned to show the ship's top; `SIDE_LENS`: as the HUD shows it). False
---without a shape or a drawing.
---@param shape { meshes: Mesh[], wide: string }|nil
---@param lens { hologram: Hologram, view: table, above: boolean|nil }|nil
local function drawShip(shape, hull, x, y, size, clock, lens)
    if not shape then return false end
    lens = lens or ABOVE
    local hologram, view = lens.hologram, lens.view
    local scale = math.min(Window:width() / 1920, Window:height() / 1080)
    local band = HologramStyle.band(hull)
    if lens.above then view.rotation = FROM_ABOVE[shape.wide] end
    view.rim, view.fill = band.rim, band.fill
    view.brightness, view.time, view.pixelScale = 0.82 + 0.18 * hull, clock, scale
    if not hologram:draw(shape.meshes, size * scale, view) then return false end
    Gui:image(hologram:texture())
    Gui:setFixedSize(size, size)
    Gui:setPosition(x, y)
    return true
end

---Adds a caption in small capitals, placed by `align` in the box `width` wide from `left`, its middle at
---`y`.
local function caption(text, left, width, y, align)
    Gui:beginStackContainer()
    Gui:setPosition(left, y - 10)
    Gui:setFixedSize(width, 20)
    Style.text(text:upper(), 10, C.Ink3, F.Semibold)
    Gui:setAlignment(align, AlignVertical.Center)
    Gui:endContainer()
end

---Notes a hover over (and a click on) the widget just begun as `row`'s.
local function track(row, state)
    if not Style.hover() then return end
    state.hotNext = row.id
    if Style.pressed() then state.selected = row.id end
end

---Adds a pin for each row with one (a mount's or an engine's), at its slot on the hologram drawn
---`size` across from `x, y`.
local function pins(rows, state, x, y, size)
    for _, row in ipairs(rows) do
        local p = row.pin and row.slot.position
        local u, v = nil, nil
        if p then u, v = holo:project(p.x, p.y, p.z) end
        if u and v then
            local hot = state.hot == row.id or state.selected == row.id
            Gui:beginVerticalContainer()
            Gui:setPosition(x + u * size - PIN / 2, y + v * size - PIN / 2)
            Gui:setChildrenHorizontalAlignment(AlignHorizontal.Center)
            Gui:setSpacing(3)
            LoadoutLook.beginDiamond(PIN, Group[row.group], row.icon, row.name == nil, hot)
            track(row, state)
            Gui:endContainer()
            local slotRank, moduleRank = LoadoutLook.sizeRank(row.size), LoadoutLook.sizeRank(row.moduleSize)
            LoadoutLook.pips(math.max(slotRank, moduleRank), moduleRank)
            Gui:endContainer()
        end
    end
end

---Adds a row of the slot list: its icon, its module's name (or the slot's, dim, while empty), and
---its size pips over its health bar.
local function slotRow(row, state)
    local color = Group[row.group]
    local selected, hot = state.selected == row.id, state.hot == row.id
    Gui:beginHorizontalContainer()
    Gui:setFixedHeight(ROW_H)
    Gui:setHorizontalAlignment(AlignHorizontal.Stretch)
    Gui:setPadding(6, 0)
    Gui:setSpacing(8)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    Gui:setBorderWidth(1)
    if selected then
        Gui:setBackgroundColor(Color(color.r, color.g, color.b, 0.14))
        Gui:setBorderColor(Color(color.r, color.g, color.b, 0.6))
    else
        Gui:setBackgroundColor(hot and Color(1, 1, 1, 0.04) or C.Clear)
        Gui:setBorderColor(hot and C.Line2 or C.Clear)
    end
    track(row, state)
    Style.cell(row.icon, 20, 13, row.name and color or C.Ink3, F.Icon, AlignHorizontal.Center)
    Gui:beginHorizontalContainer()
    Gui:setFixedWidth(NAME_W)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    Gui:setSpacing(4)
    Gui:setClipping(true)
    if row.name then
        Style.text(row.name, 13, C.Ink, F.Medium)
        if row.revision then Style.text(row.revision, 11, C.Ink2, F.Number) end
    else
        Style.text(row.label, 13, C.Ink3, F.Italic)
    end
    Gui:endContainer()
    Gui:beginVerticalContainer()
    Gui:setChildrenHorizontalAlignment(AlignHorizontal.Right)
    Gui:setSpacing(3)
    local slotRank, moduleRank = LoadoutLook.sizeRank(row.size), LoadoutLook.sizeRank(row.moduleSize)
    if slotRank > 0 then LoadoutLook.pips(math.max(slotRank, moduleRank), moduleRank) end
    if row.condition then LoadoutLook.healthBar(row.condition, 30, 3) end
    Gui:endContainer()
    Style.fill()
    Gui:endContainer()
end

---Adds the slot list, `height` high, over the stage's left side.
local function slotList(rows, state, height)
    Gui:beginVerticalContainer()
    Gui:setPosition(LIST_INSET, LIST_INSET)
    Gui:setFixedSize(LIST_W, height - 2 * LIST_INSET)
    Gui:setPadding(8, 8)
    Gui:setSpacing(3)
    Gui:setClipping(true)
    Gui:setBackgroundColor(Color(10 / 255, 15 / 255, 21 / 255, 0.78))
    Gui:setBorderWidth(1)
    Gui:setBorderColor(C.Line3)
    for i, section in ipairs(SECTIONS) do
        local filled, total = 0, 0
        for _, row in ipairs(rows) do
            if row.section == section[1] then
                total = total + 1
                if row.name then filled = filled + 1 end
            end
        end
        if total > 0 then
            if i > 1 then Style.gap(nil, 6) end
            Gui:beginHorizontalContainer()
            Gui:setHorizontalAlignment(AlignHorizontal.Stretch)
            Gui:setPadding(4, 2)
            Style.text(section[2]:upper(), 11, C.Ink3, F.Semibold)
            Style.fill()
            Style.text(string.format("%d/%d", filled, total), 11, C.Ink3, F.Number)
            Gui:endContainer()
            for _, row in ipairs(rows) do
                if row.section == section[1] then slotRow(row, state) end
            end
        end
    end
    Gui:endContainer()
end

---Draws the stage, `width` x `height`: the ship from above with its pins, and the slot list.
---`state` holds the selected row's id and the one under the mouse (`hot`, as last drawn; `hotNext`
---is filled in as this frame's).
---@param ship Entity
---@param hull number Its hull's share, 0 to 1 (the hologram's colour)
---@param rows LoadoutRow[]
---@param state { selected: string|nil, hot: string|nil, hotNext: string|nil }
---@param width number
---@param height number
---@param clock number Seconds, for the hologram's grain
function LoadoutStage.draw(ship, hull, rows, state, width, height, clock)
    beginStage(width, height)
    local left = LIST_W + 2 * LIST_INSET
    local size = math.max(64, math.min(width - left - 40, height - 40))
    local x, y = left + (width - left - size) / 2, (height - size) / 2
    if drawShip(shapeOf(ship), hull, x, y, size, clock) then pins(rows, state, x, y, size) end
    slotList(rows, state, height)
    Gui:beginStackContainer()
    Gui:setPosition(width - 420, height - 30)
    Gui:setFixedSize(404, 20)
    Style.text("Seen from above. Click a slot or a pin to see what is in it.", 11, C.Ink3, F.Regular)
    Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
    Gui:endContainer()
    Gui:endContainer()
end

---Draws a stage `width` x `height` without the slot list: the ship from above with its pins, and the
---HUD's side view of it small in the bottom right corner, each captioned. Hovering a pin notes its row
---in `state.hotNext`, as `draw` does.
---@param ship Entity
---@param hull number Its hull's share, 0 to 1 (the holograms' colour)
---@param rows LoadoutRow[]
---@param state { selected: string|nil, hot: string|nil, hotNext: string|nil }
---@param width number
---@param height number
---@param clock number Seconds, for the holograms' grain
function LoadoutStage.plan(ship, hull, rows, state, width, height, clock)
    beginStage(width, height)
    local shape = shapeOf(ship)
    local size = math.max(64, math.min(width - 2 * SIDE, height - 44))
    local x, y = (width - size) / 2, (height - 24 - size) / 2
    if drawShip(shape, hull, x, y, size, clock) then
        pins(rows, state, x, y, size)
        caption("Plan", x, size, height - 14, AlignHorizontal.Center)
    end
    if drawShip(shape, hull, width - SIDE - 12, height - SIDE - 24, SIDE, clock, SIDE_LENS) then
        caption("Side, as in the HUD", width - 312, 300, height - 14, AlignHorizontal.Right)
    end
    Gui:endContainer()
end

---A pair of lenses for `design`, one stage's: from above and from the side, each its own hologram.
---@return { above: table, side: table }
function LoadoutStage.lenses()
    local above, side = {}, {}
    for k, v in pairs(VIEW) do above[k] = v end
    for k, v in pairs(SIDE_VIEW) do side[k] = v end
    return {
        above = { hologram = Hologram.Create(), view = above, above = true },
        side = { hologram = Hologram.Create(), view = side },
    }
end

---Draws a stage `width` x `height` with a hull no ship has yet: from above, and the HUD's side view
---small in the bottom right corner, each captioned, through `lenses` (`lenses()`). Nothing but the
---stage without a mesh.
---@param mesh Mesh|nil
---@param lenses { above: table, side: table }
---@param width number
---@param height number
---@param clock number Seconds, for the holograms' grain
function LoadoutStage.design(mesh, lenses, width, height, clock)
    beginStage(width, height)
    local shape = mesh and shapeFor(mesh, { mesh })
    local side = math.floor(SIDE * 0.8)
    local size = math.max(64, math.min(width - 2 * side, height - 44))
    local x, y = (width - size) / 2, (height - 24 - size) / 2
    if drawShip(shape, 1, x, y, size, clock, lenses.above) then
        caption("Plan", x, size, height - 14, AlignHorizontal.Center)
    end
    if drawShip(shape, 1, width - side - 10, height - side - 24, side, clock, lenses.side) then
        caption("Side, as in the HUD", width - 212, 200, height - 14, AlignHorizontal.Right)
    end
    Gui:endContainer()
end

return LoadoutStage

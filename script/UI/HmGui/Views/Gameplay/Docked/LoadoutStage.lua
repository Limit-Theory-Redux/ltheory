-- The Loadout screen's stage: the ship as the HUD's hologram (`Render/Hologram.lua`), flat and fixed,
-- seen from above, nose up, on a faint grid, with a pin on each weapon mount and engine
-- (`LoadoutPins`), the HUD's side view of it small in the bottom right corner, and the slot list over
-- its left side, by section (hardpoints, engines, systems). Rows and pins share one selection: hovering
-- either lights both, clicking either picks its slot (`LoadoutPick`), and a line runs from the row to its pin.
-- The slots a module on offer fits are green, in the list and on the hull. `plan`
-- draws the stage without the list (the Ship overview's); `design` draws a design's hull before any
-- ship has it, without pins, through lenses of its own (the Shipyard's).

local Hologram = require("Render.Hologram")
local HologramStyle = require("UI.HmGui.Styles.HologramStyle")
local RenderComp = require("Modules.Rendering.Components").Render
local Style = require("UI.HmGui.Views.Gameplay.Docked.Style")
local LoadoutLook = require("UI.HmGui.Views.Gameplay.Docked.LoadoutLook")
local LoadoutPins = require("UI.HmGui.Views.Gameplay.Docked.LoadoutPins")

local C = Style.Color
local F = Style.Font
local Group = LoadoutLook.GroupColor

local LoadoutStage = {}

-- The stage's border, outside its size: a stage `width` x `height` takes that plus 2 * BORDER a side.
LoadoutStage.BORDER = 1

local GROUND = Style.rgb("0a1017")
local GRID = 24
local GRID_COLOR = Color(51 / 255, 230 / 255, 255 / 255, 0.045)
-- A row of a slot the module on offer fits.
local LIT, LIT_EDGE = Color(C.UpInk.r, C.UpInk.g, C.UpInk.b, 0.08), Color(C.UpInk.r, C.UpInk.g, C.UpInk.b, 0.6)
local LIST_W = 300
local LIST_INSET = 10
-- The list's name, under which its scroll is kept (`Style.beginList`); a row's height, without its border
-- and the gap under it.
local LIST = "loadout.slots"
local ROW_H, ROW_GAP = 26, 3
-- What a row's name and pips share: the list less its padding, the row's, the icon and the gaps.
local NAME_AND_PIPS_W = LIST_W - 16 - 12 - 20 - 16
local SECTIONS = { { "hardpoints", "Hardpoints" }, { "engines", "Engines" }, { "systems", "Systems" } }

-- From above, nose up: the hologram's side view (it looks along the hull's wider cross axis) with the
-- ship turned a quarter about its length, so the axis across its top faces the camera instead.
-- Row-major 3x3 (`HologramView.rotation`): for a hull wider in x, its +y to the camera's side (-x);
-- for one wider in y, its +x to the camera's side (-y).
local FROM_ABOVE = { x = { 0, -1, 0, 1, 0, 0, 0, 0, 1 }, y = { 0, 1, 0, -1, 0, 0, 0, 0, 1 } }
local VIEW = { view = "side", faceGain = 0.8, edgeGain = 1, edgeAngle = 24 }
-- The HUD's ship panel's view (`Components/Hud/ShipPanel.lua`), without its lean.
local SIDE_VIEW = { view = "side", faceGain = 1, edgeGain = 1, edgeAngle = 24 }
-- How large the side view is, on the Loadout screen and the Ship overview, and on a design's stage.
local SIDE, DESIGN_SIDE = 110, 88
-- The strip at the stage's foot the captions are in.
local FOOT_H = 24

---@class LoadoutLens What draws a hologram, and how
---@field hologram Hologram
---@field view table
---@field size number|nil How large a side view is drawn; the one from above takes the room there is
---@field above boolean|nil Whether it is turned to show the ship's top; else as the HUD shows it

---A pair of lenses, one stage's: from above and from the side, each its own hologram.
---@param size number The side view's
---@return { above: LoadoutLens, side: LoadoutLens }
local function newLenses(size)
    local above, side = {}, {}
    for k, v in pairs(VIEW) do above[k] = v end
    for k, v in pairs(SIDE_VIEW) do side[k] = v end
    return {
        above = { hologram = Hologram.Create(), view = above, above = true },
        side = { hologram = Hologram.Create(), view = side, size = size },
    }
end

---A pair of lenses for a design's stage (`design`).
---@return { above: LoadoutLens, side: LoadoutLens }
function LoadoutStage.lenses()
    return newLenses(DESIGN_SIDE)
end

-- The ship's own, on the Loadout screen and the Ship overview: one of them shows at a time.
local LENSES = newLenses(SIDE)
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

---Draws the hologram of a ship's `shape` `size` across with its top left at `x, y`, through `lens`. False
---without a shape or a drawing.
---@param shape { meshes: Mesh[], wide: string }|nil
---@param lens LoadoutLens
local function drawShip(shape, hull, x, y, size, clock, lens)
    if not shape then return false end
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

---Draws a ship's two views on a stage `width` x `height`: from above, as large as fits right of `left`
---with room for the side view beside it, and from the side in the bottom right corner; each captioned.
---@param shape { meshes: Mesh[], wide: string }|nil
---@param hull number Its hull's share, 0 to 1 (the holograms' colour)
---@param lenses { above: LoadoutLens, side: LoadoutLens }
---@param left number
---@param width number
---@param height number
---@param clock number Seconds, for the holograms' grain
---@return boolean drawn Whether the view from above is there, to put pins on
---@return number x Its top left
---@return number y
---@return number size
local function views(shape, hull, lenses, left, width, height, clock)
    local side = lenses.side.size
    local size = math.max(64, math.min(width - left - 2 * side, height - FOOT_H - 20))
    local x, y = left + (width - left - size) / 2, (height - FOOT_H - size) / 2
    local drawn = drawShip(shape, hull, x, y, size, clock, lenses.above)
    if drawn then caption("Plan", x, size, height - 14, AlignHorizontal.Center) end
    if drawShip(shape, hull, width - side - 12, height - side - FOOT_H, side, clock, lenses.side) then
        caption("Side, as in the HUD", width - 312, 300, height - 14, AlignHorizontal.Right)
    end
    return drawn, x, y, size
end

---Colours the row just begun: the one picked in its module's group's colour, the slots a module on offer fits
---green, any other only under the mouse.
---@param row LoadoutRow
---@param state LoadoutPick
local function rowGround(row, state)
    local color, hot = Group[row.group], state.hot == row.id
    local lit = state.lit ~= nil and state.lit[row.id] == true
    Gui:setBorderWidth(1)
    if state.selected == row.id then
        Gui:setBackgroundColor(Color(color.r, color.g, color.b, 0.14))
        Gui:setBorderColor(lit and C.UpInk or Color(color.r, color.g, color.b, 0.6))
    elseif lit then
        Gui:setBackgroundColor(hot and C.UpDim or LIT)
        Gui:setBorderColor(LIT_EDGE)
    else
        Gui:setBackgroundColor(hot and Color(1, 1, 1, 0.04) or C.Clear)
        Gui:setBorderColor(hot and C.Line2 or C.Clear)
    end
end

---Adds a row of the slot list: its icon, its module's name (or the slot's, dim, while empty), and
---its size pips over its health bar.
---@param row LoadoutRow
---@param state LoadoutPick
---@return number|nil y Its middle in last frame's layout, in screen pixels; nil on its first frame
local function slotRow(row, state)
    Gui:beginHorizontalContainer()
    Gui:setFixedHeight(ROW_H)
    Gui:setHorizontalAlignment(AlignHorizontal.Stretch)
    Gui:setPadding(6, 0)
    Gui:setSpacing(8)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    rowGround(row, state)
    LoadoutPins.track(row, state)
    local pos, size = Gui:containerPos(), Gui:containerSize()
    local y = size.y > 0 and pos.y + size.y / 2 or nil
    -- (The row's border is outside its size.)
    local pipsW = LoadoutLook.pipsWidth()
    Style.cell(row.icon, 20, 13, row.name and Group[row.group] or C.Ink3, F.Icon, AlignHorizontal.Center)
    Gui:beginHorizontalContainer()
    Gui:setFixedWidth(NAME_AND_PIPS_W - 2 * Style.borderSize(1) - pipsW)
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
    Gui:setFixedWidth(pipsW)
    Gui:setChildrenHorizontalAlignment(AlignHorizontal.Right)
    Gui:setSpacing(3)
    local slotRank, moduleRank = LoadoutLook.sizeRank(row.size), LoadoutLook.sizeRank(row.moduleSize)
    if slotRank > 0 then LoadoutLook.pips(math.max(slotRank, moduleRank), moduleRank) end
    if row.condition then LoadoutLook.healthBar(row.condition, 30, 3) end
    Gui:endContainer()
    Gui:endContainer()
    return y
end

---The head of a section of the slot list: its name, and how many of its slots are filled.
---@param section LoadoutSection
---@param height number
local function sectionHead(section, height)
    Gui:beginHorizontalContainer()
    Gui:setFixedHeight(height)
    Gui:setHorizontalAlignment(AlignHorizontal.Stretch)
    Gui:setPadding(4, 5)
    Gui:setChildrenVerticalAlignment(AlignVertical.Bottom)
    Style.text(section.title:upper(), 11, C.Ink3, F.Semibold)
    Style.fill()
    Style.text(string.format("%d/%d", section.filled, section.total), 11, C.Ink3, F.Number)
    Gui:endContainer()
end

---@class LoadoutSection
---@field title string
---@field filled integer
---@field total integer

---The lines of the slot list: each section with slots, its head first, then its rows.
---@param rows LoadoutRow[]
---@return (LoadoutRow|LoadoutSection)[]
local function linesOf(rows)
    local lines = {}
    for _, entry in ipairs(SECTIONS) do
        local section = { title = entry[2], filled = 0, total = 0 }
        lines[#lines + 1] = section
        for _, row in ipairs(rows) do
            if row.section == entry[1] then
                section.total = section.total + 1
                if row.name then section.filled = section.filled + 1 end
                lines[#lines + 1] = row
            end
        end
        if section.total == 0 then lines[#lines] = nil end
    end
    return lines
end

---Adds the slot list, `height` high, over the stage's left side. A ship with more slots than it has room
---for scrolls; a slot selected elsewhere scrolls into view.
---@param rows LoadoutRow[]
---@param state LoadoutPick
---@param height number
---@return table<string, number> middles Each row's in view, by its id, in screen pixels (`slotRow`)
local function slotList(rows, state, height)
    local lines, middles = linesOf(rows), {}
    -- A row's border is outside its height.
    local rowH = ROW_H + 2 * Style.borderSize(1)
    Gui:beginVerticalContainer()
    Gui:setPosition(LIST_INSET, LIST_INSET)
    Gui:setFixedSize(LIST_W, height - 2 * LIST_INSET)
    Gui:setPadding(8, 6)
    Gui:setClipping(true)
    Gui:setBackgroundColor(Color(10 / 255, 15 / 255, 21 / 255, 0.78))
    Gui:setBorderWidth(1)
    Gui:setBorderColor(C.Line3)
    if state.selected ~= state.seen then
        for i, line in ipairs(lines) do
            if line.id == state.selected then Style.showRow(LIST, i) end
        end
        state.seen = state.selected
    end
    local first, last = Style.beginList(LIST, #lines, rowH + ROW_GAP)
    Gui:setSpacing(ROW_GAP)
    for i = first, last do
        local line = lines[i]
        if line.id then middles[line.id] = slotRow(line, state) else sectionHead(line, rowH) end
    end
    Style.endList(LIST)
    Gui:endContainer()
    return middles
end

---The pin of the row under the mouse, else of the selected one; nil without one.
---@param pins LoadoutPin[]
---@param state LoadoutPick
---@return LoadoutPin|nil
local function pointedPin(pins, state)
    local id = state.hot or state.selected
    for _, pin in ipairs(pins) do
        if pin.row.id == id then return pin end
    end
    return nil
end

---Draws the stage, `width` x `height`: the ship from above with its pins and from the side, the slot
---list, and the line from the row under the mouse (or the selected one) to its pin.
---@param ship Entity
---@param hull number Its hull's share, 0 to 1 (the holograms' colour)
---@param rows LoadoutRow[]
---@param state LoadoutPick
---@param width number
---@param height number
---@param clock number Seconds, for the holograms' grain
function LoadoutStage.draw(ship, hull, rows, state, width, height, clock)
    beginStage(width, height)
    local top, scale = Gui:containerPos().y, Gui:containerScale()
    local left = LIST_W + 2 * LIST_INSET
    local drawn, x, y, size = views(shapeOf(ship), hull, LENSES, left, width, height, clock)
    local pins, many = {}, false
    if drawn then pins, many = LoadoutPins.place(rows, LENSES.above.hologram, x, y, size) end
    local pin = pointedPin(pins, state)
    local middle = pin and state.middles and state.middles[pin.row.id]
    LoadoutPins.leader(pin, left - LIST_INSET + 4, middle and (middle - top) / scale, width, height)
    LoadoutPins.draw(pins, many, state, width, height)
    state.middles = slotList(rows, state, height)
    Gui:beginStackContainer()
    Gui:setPosition(left + 6, height - FOOT_H)
    Gui:setFixedSize(300, 20)
    local lit = state.lit ~= nil and next(state.lit) ~= nil
    Style.text(lit and "The green slots take the module." or "Click a slot or a pin to see what is in it.", 11,
        lit and C.UpInk or C.Ink3, F.Regular)
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
    Gui:endContainer()
    Gui:endContainer()
end

---Draws a stage `width` x `height` without the slot list: the ship from above with its pins, and the
---HUD's side view of it small in the bottom right corner, each captioned. Hovering a pin notes its row
---in `state.hotNext`, as `draw` does.
---@param ship Entity
---@param hull number Its hull's share, 0 to 1 (the holograms' colour)
---@param rows LoadoutRow[]
---@param state LoadoutPick
---@param width number
---@param height number
---@param clock number Seconds, for the holograms' grain
function LoadoutStage.plan(ship, hull, rows, state, width, height, clock)
    beginStage(width, height)
    local drawn, x, y, size = views(shapeOf(ship), hull, LENSES, 0, width, height, clock)
    if drawn then
        local pins, many = LoadoutPins.place(rows, LENSES.above.hologram, x, y, size)
        LoadoutPins.draw(pins, many, state, width, height)
    end
    Gui:endContainer()
end

---Draws a stage `width` x `height` with a hull no ship has yet: from above, and the HUD's side view
---small in the bottom right corner, each captioned, through `lenses` (`lenses()`). Nothing but the
---stage without a mesh.
---@param mesh Mesh|nil
---@param lenses { above: LoadoutLens, side: LoadoutLens }
---@param width number
---@param height number
---@param clock number Seconds, for the holograms' grain
function LoadoutStage.design(mesh, lenses, width, height, clock)
    beginStage(width, height)
    views(mesh and shapeFor(mesh, { mesh }), 1, lenses, 0, width, height, clock)
    Gui:endContainer()
end

return LoadoutStage

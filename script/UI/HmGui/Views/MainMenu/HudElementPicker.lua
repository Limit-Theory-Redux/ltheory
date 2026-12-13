-- The HUD layout editor's lists to pick an element from (HudLayoutEditor).
-- Add shows every element type with a place, grouped by kind, each as a card
-- with a live preview drawn from made-up feeds; a click adds it to the mode
-- being edited. Replace lists the types of the picked element's kind; a click
-- puts it where the picked one draws (HudProfileItems.replace). Mods'
-- elements are marked with their mod's name. Those the mode already lists,
-- and mods' elements that are off or failed to load (HudMods), are dimmed and
-- can't be picked; their tool tips say why. A built-in the mode hides can be
-- picked in Replace, which shows it again in the picked one's place.

local MenuStyle = require("UI.HmGui.Styles.MenuStyle")
local Common = require("UI.HmGui.Components.MainMenu.MenuWidgets.Common")
local HudElement = require("UI.HmGui.Components.Hud.HudElement")
local HudMods = require("UI.HmGui.Components.Hud.HudMods")
local HudPresets = require("UI.HmGui.Components.Hud.HudPresets")
local HudProfile = require("UI.HmGui.Components.Hud.HudProfile")
local HudProfileItems = require("UI.HmGui.Components.Hud.HudProfileItems")
local HudPanelKit = require("UI.HmGui.Views.MainMenu.HudPanelKit")

local HudElementPicker = {}

local K = HudPanelKit
local PAD, BAND = K.PAD, K.BAND
local WHITE, SECTION, SHAPE, OFF = K.color.white, K.color.section, K.color.shape, K.color.off
local WARN = Color(1.00, 0.62, 0.25, 1.00)          -- a mod that failed to load
local CARD = Color(0.090, 0.098, 0.122, 1.00)
local CARD_HOVER = Color(0.129, 0.149, 0.188, 1.00)
local PREVIEW = Color(0.039, 0.043, 0.059, 1.00)    -- behind a preview
local CLEAR = Color(0, 0, 0, 0)
local DIMMED = 0.35                                 -- a preview that can't be picked

local COLS, CARD_W, CARD_H, GAP, HEAD = 4, 186, 104, 10, 22 -- Add's cards; HEAD: a kind's name over them
local PREVIEW_H = 62
local ROW_H = HEAD + CARD_H + GAP
HudElementPicker.ADD_W = 2 * PAD + COLS * CARD_W + (COLS - 1) * GAP
HudElementPicker.REPLACE_W = 375
local LIST_ROW, ICON_W = 46, 72 -- Replace's rows and their previews, wide

local previews = {}     -- an element of each type, drawn in the cards
local previewsSeen = nil -- HudMods.generation() they were made under
local scroll = 0        -- Add's rows scrolled past
local tipCache = {}

-- WHAT CAN BE PICKED

--- Where `kind` goes in the list: the built-ins' kinds in the order the
--- profile lists them, then the rest.
local function kindRank(kind)
    for i, id in ipairs(HudPresets.ELEMENTS) do
        local def = HudElement.declaration(id)
        if def and def.kind == kind then return i end
    end
    return #HudPresets.ELEMENTS + 1
end

--- What can be picked in mode `modeId` (of `kind` alone, if given): each
--- { id, name, kind, mod (its mod's name), problem, state }; `state` "ok"
--- (it can be picked), "in" (the mode lists it), "hidden" (a built-in the
--- mode hides: Replace can pick it), "off" or "failed" (a mod's that isn't
--- on). By kind, then the game's own before mods', then by name.
---@param modeId string
---@param kind string|nil
---@return table[]
function HudElementPicker.entries(modeId, kind)
    local list = {}
    for _, id in ipairs(HudElement.ids()) do
        local def = HudElement.declaration(id)
        if def.anchor ~= "world" and (not kind or def.kind == kind) then
            local entry, item = HudMods.entry(id), HudProfile.item(id, modeId)
            local state = "ok"
            if item then
                state = item.show == "hidden" and HudProfileItems.isBuiltIn(id) and "hidden" or "in"
            end
            list[#list + 1] = { id = id, name = def.name, kind = def.kind, mod = entry and entry.mod.name,
                state = state }
        end
    end
    for _, entry in ipairs(HudMods.list()) do
        local entryKind = entry.kind
        if not entry.on and (not kind or entryKind == kind) then
            list[#list + 1] = { id = entry.id, name = entry.name or entry.id, kind = entryKind, mod = entry.mod.name,
                problem = entry.problem, state = entry.problem and "failed" or "off" }
        end
    end
    local ranks = {}
    for _, e in ipairs(list) do ranks[e.kind] = ranks[e.kind] or kindRank(e.kind) end
    table.sort(list, function(a, b)
        if a.kind ~= b.kind then
            if ranks[a.kind] ~= ranks[b.kind] then return ranks[a.kind] < ranks[b.kind] end
            return a.kind < b.kind
        end
        if (a.mod == nil) ~= (b.mod == nil) then return a.mod == nil end
        return a.name < b.name
    end)
    return list
end

--- The line under an entry's name, and its colour.
local function subLine(e)
    if e.state == "in" then return "IN THIS MODE", OFF end
    if e.state == "hidden" then return "HIDDEN IN THIS MODE", OFF end
    if e.state == "failed" then return "MOD · FAILED TO LOAD", WARN end
    if e.state == "off" then return "MOD · OFF", OFF end
    if e.mod then return "MOD · " .. string.upper(e.mod), SHAPE end
    return "", OFF
end

--- What an entry's tool tip says: what it is, or why it can't be picked.
local function tipOf(e)
    local text
    if e.state == "in" then
        text = "Already in this mode."
    elseif e.state == "hidden" then
        text = "Hidden in this mode: Replace shows it again in another element's place."
    elseif e.state == "off" then
        text = "A mod's element that's off: turn it on in Settings › HUD › Elements to add it."
    elseif e.state == "failed" then
        text = "This mod's element failed to load:\n" .. tostring(e.problem)
    else
        local def = HudElement.declaration(e.id)
        text = def and def.about or e.name
    end
    local key = e.id .. "\0" .. text
    tipCache[key] = tipCache[key] or Common.makeToolTip(text)
    return tipCache[key]
end

-- PREVIEWS

--- An element of type `id` to preview, made the first time; all made again
--- when a mod's element was turned on or off.
local function previewOf(id)
    if previewsSeen ~= HudMods.generation() then previews, previewsSeen = {}, HudMods.generation() end
    if not previews[id] and HudElement.declaration(id) then
        previews[id] = HudElement.create(id)
        previews[id].shown = 1
    end
    return previews[id]
end

--- Element `id` drawn at its default place, shrunk to fit box `at` ({ x, y,
--- w, h }, design pixels): drawn as on this window, in a container scaled
--- down and moved so its box sits in the middle.
local function drawPreview(ctx, id, at, alpha, feeds, dt)
    local element = previewOf(id)
    if not element then return end
    element:update(feeds, dt)
    local def = HudElement.declaration(id)
    local s, W, H = HudElement.scale(), Window:width(), Window:height()
    local home = HudElement.defaultPlace(def)
    local l, t, r, b = HudElement.boxOf(def, home, s, W, H)
    if not l then return end
    local w, h = at.w, at.h
    local k = math.min((w - 8) / math.max(1, r - l), (h - 8) / math.max(1, b - t))
    MenuStyle.beginAt(ctx, at.x, at.y, w, h)
    Gui:setClipping(true)
    Gui:beginStackContainer()
    Gui:setScale(k)
    Gui:setPosition(w / 2 / k - (l + r) / 2, h / 2 / k - (t + b) / 2)
    Gui:setFixedSize(W, H)
    Gui:setClipping(false)
    element:draw(HudElement.view(def, home, s, alpha * K.fade()))
    Gui:endContainer()
    Gui:endContainer()
end

--- In place of a preview, for a mod's element that isn't on: a ring, with
--- a "!" when it failed to load.
local function placeholder(ctx, e, at)
    local d, color = 30, e.state == "failed" and WARN or OFF
    MenuStyle.beginAt(ctx, at.x + (at.w - d) / 2, at.y + (at.h - d) / 2, d, d)
    Gui:annulus(K.F(color), 1.5, false)
    Gui:setPercentSize(100, 100)
    if e.state == "failed" then
        Gui:text("!", MenuStyle.fontOf("medium", 18), K.F(color))
        Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
    end
    Gui:endContainer()
end

--- Entry `e`'s preview in box `at` (design pixels in `ctx`), on a dark
--- ground: the element drawn from `feeds` (moved on `dt` seconds), dimmed
--- when the mode lists it; a ring for a mod's element that isn't on.
---@param ctx MenuContext
---@param e { id: string, state: string } see `entries`
---@param at { x: number, y: number, w: number, h: number }
---@param feeds HudFeeds
---@param dt number
function HudElementPicker.preview(ctx, e, at, feeds, dt)
    K.fill(ctx, at.x, at.y, at.w, at.h, PREVIEW)
    if e.state == "off" or e.state == "failed" then
        placeholder(ctx, e, at)
    else
        drawPreview(ctx, e.id, at, (e.state == "in" or e.state == "hidden") and DIMMED or 1, feeds, dt)
    end
end
local preview = HudElementPicker.preview

-- ADD

--- Entry `e`'s card at x, y. Returns whether it was picked.
local function card(ctx, e, x, y, feeds, dt)
    local enabled = e.state == "ok"
    local picked = K.box(ctx, x, y, CARD_W, CARD_H, CARD, enabled and CARD_HOVER or CARD,
        K.color.border, enabled, function(hover)
            local inner = MenuStyle.inside(ctx)
            preview(inner, e, { x = 1, y = 1, w = CARD_W - 2, h = PREVIEW_H }, feeds, dt)
            if hover then K.fill(inner, 0, PREVIEW_H + 1, CARD_W, 1, SHAPE) end
            K.label(inner, 10, PREVIEW_H + 4, CARD_W - 16, 22, e.name, "regular", 17, enabled and WHITE or SECTION)
            local sub, color = subLine(e)
            K.label(inner, 10, PREVIEW_H + 24, CARD_W - 16, 16, sub, "regular", 11, color)
        end, nil)
    if K.fade() == 1 then tipOf(e):render() end
    return picked
end

--- The rows of cards that fit `maxH` high, and those scrolled past (the mouse wheel scrolls).
local function shownRows(rows, maxH)
    local fit = math.max(1, math.floor((maxH - BAND - 12 - PAD + GAP) / ROW_H))
    local wheel = Input:mouse():value(MouseControl.ScrollY)
    if wheel > 0 then scroll = scroll - 1 elseif wheel < 0 then scroll = scroll + 1 end
    scroll = math.max(0, math.min(scroll, rows - fit))
    return math.min(rows, fit)
end

local function addPanel(ctx, ed, x, maxH, feeds, dt)
    local list = HudElementPicker.entries(ed.layout.mode)
    local rows = shownRows(math.ceil(#list / COLS), maxH)
    local mode = HudProfile.mode(ed.layout.mode)
    local title = "ADD TO " .. string.upper(mode and mode.name or "")
    local w = HudElementPicker.ADD_W
    local frame = { x = x, y = K.TOP, w = w, h = BAND + 12 + rows * ROW_H - GAP + PAD, title = title,
        font = "medium", size = 18 }
    K.panel(ctx, frame, function(inner)
        if K.glyphButton(inner, w - PAD - 36, 8, 36, "close", true, false, nil) then ed.openPicker(nil) end
        for i, e in ipairs(list) do
            local row, col = math.floor((i - 1) / COLS) - scroll, (i - 1) % COLS
            if row >= 0 and row < rows then
                local cx, cy = PAD + col * (CARD_W + GAP), BAND + 12 + row * ROW_H
                if col == 0 or list[i - 1].kind ~= e.kind then
                    K.label(inner, cx, cy, CARD_W, HEAD - 4, string.upper(e.kind), "regular", 14, SECTION)
                end
                if card(inner, e, cx, cy + HEAD, feeds, dt) then ed.add(e.id) end
            end
        end
    end, w)
end

-- REPLACE

--- Entry `e`'s row at y, `w` wide. Returns whether it was picked.
local function listRow(ctx, e, y, w, feeds, dt)
    local enabled = e.state == "ok" or e.state == "hidden"
    local hover = enabled and CARD_HOVER or CLEAR
    local picked = K.box(ctx, 1, y, w - 2, LIST_ROW - 2, CLEAR, hover, nil, enabled, function()
            local inner = MenuStyle.inside(ctx)
            preview(inner, e, { x = PAD - 1, y = 3, w = ICON_W, h = LIST_ROW - 8 }, feeds, dt)
            K.label(inner, PAD + ICON_W + 11, 0, w - 2 * PAD - ICON_W - 110, LIST_ROW - 2, e.name, "regular", 18,
                enabled and WHITE or SECTION)
            local tag, color = subLine(e)
            if e.state == "ok" and e.mod then tag = "MOD" end
            if e.state == "off" or e.state == "failed" then tag = e.state == "failed" and "FAILED" or "OFF" end
            K.label(inner, w - PAD - 100, 0, 98, LIST_ROW - 2, tag, "regular", 12, color, AlignHorizontal.Right)
        end, nil)
    if K.fade() == 1 then tipOf(e):render() end
    return picked
end

local function replacePanel(ctx, ed, x, feeds, dt)
    local id = ed.picker.id
    local def = HudElement.declaration(id)
    if not (def and ed.layout:lists(id)) then
        ed.openPicker(nil)
        return
    end
    local list = {}
    for _, e in ipairs(HudElementPicker.entries(ed.layout.mode, def.kind)) do
        if e.id ~= id then list[#list + 1] = e end
    end
    local w = HudElementPicker.REPLACE_W
    local h = BAND + 44 + math.max(1, #list) * LIST_ROW + PAD
    local frame = { x = x, y = K.TOP, w = w, h = h, title = "REPLACE " .. string.upper(def.name) .. " WITH",
        font = "medium", size = 16 }
    K.panel(ctx, frame, function(inner)
        if K.glyphButton(inner, w - PAD - 36, 8, 36, "close", true, false, nil) then ed.openPicker(nil) end
        K.section(inner, BAND + 12, "SAME KIND · " .. string.upper(def.kind), w)
        if #list == 0 then
            K.paragraph(inner, PAD, BAND + 44, w - 2 * PAD, LIST_ROW,
                "No other element of this kind. Mods can add some: Settings › HUD › Elements.", 15, SECTION)
        end
        for i, e in ipairs(list) do
            if listRow(inner, e, BAND + 40 + (i - 1) * LIST_ROW, w, feeds, dt) then ed.replace(e.id) end
        end
    end, w)
end

---Draws the list open in the editor `ed` (HudLayoutEditor: its `layout`,
---`picker`, `add`, `replace` and `openPicker`): Add right of the editor's
---panel, Replace left of the inspector. `width`, `height`: the design area's.
---The previews draw from `feeds`, moved on `dt` seconds.
---@param ctx MenuContext
---@param ed table
---@param width number
---@param height number
---@param feeds HudFeeds
---@param dt number
function HudElementPicker.render(ctx, ed, width, height, feeds, dt)
    if not ed.picker then
        scroll = 0
        return
    end
    local edge, panelW = K.EDGE, K.WIDTH
    if ed.picker.what == "add" then
        addPanel(ctx, ed, edge + panelW + 16, height - K.TOP - 20, feeds, dt)
    else
        replacePanel(ctx, ed, width - edge - panelW - 10 - HudElementPicker.REPLACE_W, feeds, dt)
    end
end

return HudElementPicker

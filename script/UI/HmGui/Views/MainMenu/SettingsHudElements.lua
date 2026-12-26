-- Settings > HUD > Elements: every element the HUD can draw, each with a
-- preview drawn from made-up feeds (HudSample), its kind and the modes that
-- show it. The game's own come first (a few; a line lists and shows the
-- rest), then the mods' (HudMods), each with its mod and a switch. Mods are
-- off by default; turning one on asks first, as a mod can break the HUD or
-- the game (`HudMods.DISCLAIMER`). One that can't load, or failed while it
-- ran, says why (file and line) and stays off until Reload reads the mods
-- folder again. Players add elements to a mode, place and set them in Edit
-- HUD. The list scrolls with the mouse wheel when it's longer than its area.
-- Positions are design pixels inside the Settings panel.

local MenuStyle = require("UI.HmGui.Styles.MenuStyle")
local Common = require("UI.HmGui.Components.MainMenu.MenuWidgets.Common")
local HudElement = require("UI.HmGui.Components.Hud.HudElement")
local HudMods = require("UI.HmGui.Components.Hud.HudMods")
local HudProfile = require("UI.HmGui.Components.Hud.HudProfile")
local HudSample = require("UI.HmGui.Components.Hud.HudSample")
local HudElementPicker = require("UI.HmGui.Views.MainMenu.HudElementPicker")
local HudPanelKit = require("UI.HmGui.Views.MainMenu.HudPanelKit")
local C = MenuStyle.color

local SettingsHudElements = {}

local COLUMNS = { icon = 101, name = 175, kind = 720, modes = 870, on = 1130, right = 1254 }
local LIST_TOP, LIST_BOTTOM = 392, 884 -- the list's area
local PITCH, ICON_W, ICON_H = 54, 60, 44
local SECTION_H, MORE_H = 30, 30
local BUILT_IN_SHOWN = 4 -- the game's own elements listed before "N more"
local WARN = Color(1.00, 0.62, 0.25, 1.00)
local CLEAR = Color(0, 0, 0, 0)

local K = HudPanelKit
local expanded = false -- every one of the game's own elements listed
local asking = nil     -- the mod's element to turn on once the player takes the disclaimer
local scroll = 0       -- design pixels of the list scrolled past
local feeds, lastTime = nil, nil
local switches = {}    -- a checkbox for each mod's element, by id: { args, widget }

--- Back to the list's top, the game's own elements folded, nothing asked
--- (as when Settings opens).
function SettingsHudElements.reset()
    expanded, asking, scroll = false, nil, 0
end

local function capital(text) return (tostring(text):gsub("^%l", string.upper)) end

--- The modes that show element `id` (list it, not hidden), as its row says
--- it: "all 6" or "5 of 6" for the game's own; names for a mod's.
local function inModes(id, isMod)
    local ids, names = HudProfile.modeIds(), {}
    for _, modeId in ipairs(ids) do
        if HudProfile.item(id, modeId) and HudProfile.show(id, modeId) ~= "hidden" then
            names[#names + 1] = HudProfile.mode(modeId).name
        end
    end
    if #names == #ids then return "all " .. #ids end
    if not isMod then return #names .. " of " .. #ids end
    if #names == 0 then return "none yet" end
    if #names > 2 then return names[1] .. ", " .. names[2] .. " +" .. (#names - 2) end
    return table.concat(names, ", ")
end

--- A row at y: the preview of `e` (see HudElementPicker.entries), its name,
--- a line under it, its kind and its modes.
local function row(ctx, y, e, sub, subColor, subFont, dt)
    HudElementPicker.preview(ctx, e, { x = COLUMNS.icon, y = y + 4, w = ICON_W, h = ICON_H }, feeds, dt)
    K.label(ctx, COLUMNS.name, y, COLUMNS.kind - COLUMNS.name - 20, 30, e.name, "light", 23, C.text)
    K.label(ctx, COLUMNS.name, y + 29, COLUMNS.on - COLUMNS.name - 20, 20, sub, subFont, 15, subColor)
    K.label(ctx, COLUMNS.kind, y, COLUMNS.modes - COLUMNS.kind - 10, 30, capital(e.kind), "light", 21, C.text)
    K.label(ctx, COLUMNS.modes, y, COLUMNS.on - COLUMNS.modes - 10, 30, inModes(e.id, e.mod ~= nil), "regular",
        18, C.dim)
end

--- Mod element `id`'s switch: a click turns it off, or asks before turning it on.
local function switchOf(id)
    if switches[id] then return switches[id] end
    local args = {
        x = COLUMNS.on, y = 0,
        get = function()
            local entry = HudMods.entry(id)
            return entry ~= nil and entry.on
        end,
        set = function(on)
            if on then SettingsHudElements.ask(id) else HudMods.setOn(id, false) end
        end,
        enabled = function()
            local entry = HudMods.entry(id)
            return entry ~= nil and (entry.on or entry.problem == nil)
        end,
        toolTip = "On: its code runs, and Edit HUD can add it to a mode.\nOff: it isn't drawn; "
            .. "the modes keep where it sat.",
    }
    switches[id] = { args = args, widget = UIComponent.MenuCheckbox(args) }
    return switches[id]
end

local function modRow(ctx, y, entry, dt)
    local e = { id = entry.id, name = entry.name or entry.id, kind = entry.kind, mod = entry.mod.name,
        state = entry.on and "ok" or entry.problem and "failed" or "off" }
    local sub, color, font = entry.id, C.dim, "mono"
    if entry.mod.author then sub = sub .. " · " .. entry.mod.author end
    if entry.mod.version then sub = sub .. " · " .. entry.mod.version end
    if entry.problem then sub, color, font = "Can't load: " .. entry.problem, WARN, "regular" end
    row(ctx, y, e, sub, color, font, dt)
    local switch = switchOf(entry.id)
    switch.args.y = y + 5
    switch.widget:render(ctx)
    K.label(ctx, COLUMNS.on + 52, y + 5, 60, 40, entry.on and "On" or "Off", "light", 21,
        entry.on and C.text or C.dim)
end

--- The line under the game's first elements: what the rest are (a click lists them), or a click folds them.
local function moreLine(ctx, y, rest)
    local names = {}
    for _, id in ipairs(rest) do names[#names + 1] = string.lower(HudElement.declaration(id).name) end
    local text = expanded and "Show fewer" or ("Show " .. #rest .. " more: " .. table.concat(names, ", "))
    local w = COLUMNS.right - COLUMNS.icon
    if K.box(ctx, COLUMNS.icon, y, w, MORE_H, CLEAR, C.listHover, nil, true, nil, nil) then expanded = not expanded end
    K.label(ctx, COLUMNS.icon + 4, y, w - 8, MORE_H, text, "regular", 16, C.dim)
end

local function sectionLine(ctx, y, text)
    K.label(ctx, COLUMNS.icon, y, COLUMNS.right - COLUMNS.icon, SECTION_H, text, "regular", 15, K.color.section)
end

--- The list's items in order, each { h, draw(ctx, y, dt) }.
local function items()
    local list, builtIn, rest = {}, {}, {}
    for _, id in ipairs(HudProfile.ELEMENTS) do
        if HudElement.declaration(id) then
            if expanded or #builtIn < BUILT_IN_SHOWN then builtIn[#builtIn + 1] = id else rest[#rest + 1] = id end
        end
    end
    list[1] = { h = SECTION_H, draw = function(ctx, y)
        sectionLine(ctx, y, "BUILT IN · " .. (#builtIn + #rest))
    end }
    for _, id in ipairs(builtIn) do
        local def = HudElement.declaration(id)
        local e = { id = id, name = def.name, kind = def.kind, state = "ok" }
        list[#list + 1] = { h = PITCH, draw = function(ctx, y, dt) row(ctx, y, e, def.about, C.dim, "regular", dt) end }
    end
    if expanded or #rest > 0 then
        list[#list + 1] = { h = MORE_H, draw = function(ctx, y) moreLine(ctx, y, rest) end }
    end
    local mods, example = HudMods.list(), false
    for _, entry in ipairs(mods) do example = example or entry.mod.folder == "example" end
    list[#list + 1] = { h = SECTION_H + 6, draw = function(ctx, y)
        sectionLine(ctx, y + 6, "MODS · " .. #mods)
        if example then
            K.label(ctx, COLUMNS.icon, y + 6, COLUMNS.right - COLUMNS.icon, SECTION_H,
                "Make your own: start from example/README.md in the mods folder", "regular", 15, K.color.section,
                AlignHorizontal.Right)
        end
    end }
    for _, entry in ipairs(mods) do
        list[#list + 1] = { h = PITCH, draw = function(ctx, y, dt) modRow(ctx, y, entry, dt) end }
    end
    if #mods == 0 then
        list[#list + 1] = { h = PITCH, draw = function(ctx, y)
            K.label(ctx, COLUMNS.icon, y, COLUMNS.right - COLUMNS.icon, 30, "No mods yet. Put a mod's folder in the "
                .. "mods folder below, then press Reload.", "regular", 18, C.dim)
        end }
    end
    return list
end

--- The list, from `scroll` down, as much of it as fits its area.
local function drawList(ctx)
    local now = Engine:getTime()
    local dt = lastTime and math.min(0.1, math.max(0, now - lastTime)) or 0
    lastTime = now
    feeds = feeds or HudSample.feeds()
    K.setFade(1)
    local list, total = items(), 0
    for _, item in ipairs(list) do total = total + item.h end
    local wheel = Input:mouse():value(MouseControl.ScrollY)
    scroll = scroll - (wheel > 0 and PITCH or wheel < 0 and -PITCH or 0)
    scroll = math.max(0, math.min(scroll, total - (LIST_BOTTOM - LIST_TOP)))
    local y = LIST_TOP - scroll
    for _, item in ipairs(list) do
        if y >= LIST_TOP - 1 and y + item.h <= LIST_BOTTOM + 1 then item.draw(ctx, y, dt) end
        y = y + item.h
    end
end

---The page's widgets (after the tab's top rows): the list's headers, the
---list, and the mods folder with Reload.
---@param header fun(x: number, y: number, text: string): table a header widget
---@param ruleLine fun(y: number): table a line across the table
---@return table[]
function SettingsHudElements.rows(header, ruleLine)
    return {
        UIComponent.MenuLabel {
            x = COLUMNS.icon, y = 286, h = 30, size = 20, font = "regular", color = C.dim,
            text = "Every element the HUD can draw. Add them to a mode, place and set them in Edit HUD."
        },
        header(COLUMNS.icon, 330, "ELEMENT"),
        header(COLUMNS.kind, 330, "KIND"),
        header(COLUMNS.modes, 330, "IN MODES"),
        ruleLine(378),
        Common.widget(function(self, ctx) drawList(ctx) end),
        ruleLine(890),
        UIComponent.MenuLabel {
            x = COLUMNS.icon, y = 900, h = 40, size = 17, font = "regular", color = C.dim, text = "MODS FOLDER",
        },
        UIComponent.MenuLabel {
            x = COLUMNS.icon + 130, y = 900, w = 760, h = 40, size = 15, font = "regular", color = C.dim,
            text = HudMods.folder,
        },
        UIComponent.MenuButton {
            x = COLUMNS.right - 150, y = 899, w = 150, h = 40, size = 20, title = "Reload",
            toolTip = "Reads the mods folder again: new mods, and changed or fixed files.",
            callback = HudMods.load,
        },
    }
end

-- The disclaimer, before a mod's element is turned on
local ASK_X, ASK_Y, ASK_W, ASK_H = 660, 360, 600, 360

---Asks before turning mod element `id` on, as its switch does: the
---disclaimer over Settings, until `answer`.
---@param id string
function SettingsHudElements.ask(id)
    asking = id
end

---Answers the disclaimer: `yes` turns the element on (it says why on its
---row if it can't), no leaves it off.
---@param yes boolean
function SettingsHudElements.answer(yes)
    if yes and asking then HudMods.setOn(asking, true) end
    asking = nil
end

---@return boolean asks whether the disclaimer is open
function SettingsHudElements.isAsking()
    return asking ~= nil
end

local function askedName()
    local entry = asking and HudMods.entry(asking)
    if not entry then return "" end
    return (entry.name or entry.id) .. " · " .. entry.mod.name
end

--- The disclaimer, over Settings while a mod's element waits to be turned on;
--- to add to Settings' contents.
SettingsHudElements.widget = UIComponent.MenuOverlay {
    visible = function() return asking ~= nil end,
    contents = {
        UIComponent.MenuPanel {
            x = ASK_X, y = ASK_Y, w = ASK_W, h = ASK_H, band = 90,
            contents = {
                UIComponent.MenuClose {
                    x = ASK_W - 48, y = 6, callback = function() SettingsHudElements.answer(false) end,
                },
                UIComponent.MenuLabel { x = 0, y = 22, w = ASK_W, h = 48, size = 34, align = "center",
                    text = "TURN ON A MOD", color = C.text },
                UIComponent.MenuLabel { x = 0, y = 112, w = ASK_W, h = 34, size = 25, align = "center",
                    text = askedName },
                UIComponent.MenuRaw {
                    x = 50, y = 160, w = ASK_W - 100, h = 100,
                    fn = function(ctx)
                        K.setFade(1)
                        K.paragraph(ctx, 0, 0, ASK_W - 100, 100, HudMods.DISCLAIMER, 20, C.dim)
                    end,
                },
                UIComponent.MenuButton {
                    x = 70, y = 274, w = 210, h = 46, size = 24, title = "Turn on", style = "go",
                    callback = function() SettingsHudElements.answer(true) end,
                },
                UIComponent.MenuButton {
                    x = 320, y = 274, w = 210, h = 46, size = 24, title = "Cancel",
                    callback = function() SettingsHudElements.answer(false) end,
                },
            },
        },
    },
}

return SettingsHudElements

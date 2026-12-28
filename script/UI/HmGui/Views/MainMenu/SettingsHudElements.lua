-- Settings > HUD > Elements: every element the HUD can draw, each a row with a
-- preview drawn from made-up feeds (HudSample), its kind and the modes that
-- show it. The game's own come first (a few; a row lists and shows the
-- rest), then the mods' (HudMods), each with its mod and a switch. Mods are
-- off by default; turning one on asks first, as a mod can break the HUD or
-- the game (`HudMods.DISCLAIMER`). One that can't load, or failed while it
-- ran, says why (file and line) and stays off until Reload reads the mods
-- folder again. Players add elements to a mode, place and set them in Edit
-- HUD.

local MenuStyle = require("UI.HmGui.Styles.MenuStyle")
local Style = require("UI.HmGui.Views.Gameplay.Docked.Style")
local MenuRows = require("UI.HmGui.Components.MainMenu.Pages.MenuRows")
local HudElement = require("UI.HmGui.Components.Hud.HudElement")
local HudMods = require("UI.HmGui.Components.Hud.HudMods")
local HudProfile = require("UI.HmGui.Components.Hud.HudProfile")
local HudSample = require("UI.HmGui.Components.Hud.HudSample")
local HudElementPicker = require("UI.HmGui.Views.MainMenu.HudElementPicker")
local HudPanelKit = require("UI.HmGui.Views.MainMenu.HudPanelKit")

local C, F = Style.Color, Style.Font

local SettingsHudElements = {}

--- A row's height on this page: room for a preview.
SettingsHudElements.ROW_HEIGHT = 56

local PREVIEW_W, PREVIEW_H = 66, 46
-- An element's name and the line under it, its kind, its modes and its switch.
local NAME_W, KIND_W, MODES_W, SWITCH_W = 560, 130, 250, 128
local BUILT_IN_SHOWN = 4 -- the game's own elements listed before "N more"

local K = HudPanelKit
local expanded = false -- every one of the game's own elements listed
local asking = nil     -- the mod's element to turn on once the player takes the disclaimer
local feeds, lastTime, dt = nil, nil, 0

--- Back to the game's own elements folded and nothing asked (as when Settings opens).
function SettingsHudElements.reset()
    expanded, asking = false, nil
end

local function capital(text) return (tostring(text):gsub("^%l", string.upper)) end

--- The names of the modes that show element `id` (list it, not hidden), and how many modes there are.
local function modesShowing(id)
    local ids, names = HudProfile.modeIds(), {}
    for _, modeId in ipairs(ids) do
        if HudProfile.item(id, modeId) and HudProfile.show(id, modeId) ~= "hidden" then
            names[#names + 1] = HudProfile.mode(modeId).name
        end
    end
    return names, #ids
end

--- The modes that show element `id`, as its row says it: "all 6" or "5 of 6" for the game's own; names for
--- a mod's.
local function inModes(id, isMod)
    local names, count = modesShowing(id)
    if #names == count then return "all " .. count end
    if not isMod then return #names .. " of " .. count end
    if #names == 0 then return "none yet" end
    if #names > 2 then return names[1] .. ", " .. names[2] .. " +" .. (#names - 2) end
    return table.concat(names, ", ")
end

---What "In modes" says in full, for the help.
local function modesHelp(id)
    local names = modesShowing(id)
    return "In modes: " .. (#names > 0 and table.concat(names, ", ") or "none yet") .. "."
end

--- What stands at a row's left: the preview of `e` (see HudElementPicker.entries), its name and a line
--- under it.
local function lead(e, sub, subInk, subFace)
    Gui:beginStackContainer()
    Gui:setFixedSize(PREVIEW_W, PREVIEW_H)
    local ctx = { s = Gui:containerScale(), ox = 0, oy = 0 }
    K.setFade(1)
    HudElementPicker.preview(ctx, e, { x = 0, y = 0, w = PREVIEW_W, h = PREVIEW_H }, feeds, dt)
    Gui:endContainer()
    Gui:beginVerticalContainer()
    Gui:setFixedWidth(NAME_W)
    Gui:beginStackContainer()
    Gui:setFixedSize(NAME_W, 22)
    Style.text(e.name, 15, C.Ink, F.Medium)
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
    Gui:setMaxWidth(NAME_W)
    Gui:endContainer()
    Gui:beginStackContainer()
    Gui:setFixedSize(NAME_W, 18)
    Style.text(sub, 12, subInk, subFace)
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
    Gui:setMaxWidth(NAME_W)
    Gui:endContainer()
    Gui:endContainer()
end

------------------------------------------------------------------------------
-- The game's own

local builtInRows = {}

---@param id string
---@return MenuRow
local function builtInRow(id)
    if builtInRows[id] then return builtInRows[id] end
    local def = HudElement.declaration(id)
    local e = { id = id, name = def.name, kind = def.kind, state = "ok" }
    builtInRows[id] = {
        kind = "custom", label = def.name,
        lead = function() lead(e, def.about, C.Ink3, F.Regular) end,
        cells = {
            { text = capital(def.kind), width = KIND_W, ink = C.Ink },
            { text = function() return inModes(id, false) end, width = MODES_W },
        },
        draw = function() Style.gap(SWITCH_W, 1) end,
        help = function() return def.about .. "\n\n" .. modesHelp(id) end,
    }
    return builtInRows[id]
end

--- The built-in elements listed, and those left out while folded.
local function builtIns()
    local listed, rest = {}, {}
    for _, id in ipairs(HudProfile.ELEMENTS) do
        if HudElement.declaration(id) then
            if expanded or #listed < BUILT_IN_SHOWN then listed[#listed + 1] = id else rest[#rest + 1] = id end
        end
    end
    return listed, rest
end

local function restNames()
    local _, rest = builtIns()
    local names = {}
    for _, id in ipairs(rest) do names[#names + 1] = string.lower(HudElement.declaration(id).name) end
    return table.concat(names, ", ")
end

---@type MenuRow
local moreRow = {
    kind = "button", labelWidth = 880,
    label = function()
        if expanded then return "Every element of the game is listed" end
        return "More: " .. restNames()
    end,
    title = "",
    help = function()
        if expanded then return "Folds the list of the game's own elements again." end
        return "Lists the rest of the game's own elements: " .. restNames() .. "."
    end,
    run = function() expanded = not expanded end,
}

------------------------------------------------------------------------------
-- The mods'

local modRows = {}

---@param id string
---@return MenuRow
local function modRow(id)
    if modRows[id] then return modRows[id] end
    local function entry() return HudMods.entry(id) end
    local function origin(e)
        local text = e.id
        if e.mod.author then text = text .. " · " .. e.mod.author end
        if e.mod.version then text = text .. " · " .. e.mod.version end
        return text
    end
    modRows[id] = {
        kind = "toggle",
        label = function() return entry() and (entry().name or id) or id end,
        lead = function()
            local e = entry()
            if not e then return end
            local shown = { id = id, name = e.name or id, kind = e.kind, mod = e.mod.name,
                state = e.on and "ok" or e.problem and "failed" or "off" }
            if e.problem then
                lead(shown, "Can't load: " .. e.problem, C.Warn, F.Regular)
            else
                lead(shown, origin(e), C.Ink3, "FiraMono")
            end
        end,
        cells = {
            { text = function() return entry() and capital(entry().kind) or "" end, width = KIND_W, ink = C.Ink },
            { text = function() return inModes(id, true) end, width = MODES_W },
        },
        help = function()
            local e = entry()
            if not e then return nil end
            local text = "On: its code runs, and Edit HUD can add it to a mode.\nOff: it isn't drawn; the modes "
                .. "keep where it sat.\n\n" .. origin(e) .. "\n" .. modesHelp(id)
            local def = HudElement.declaration(id)
            if def and def.about then text = def.about .. "\n\n" .. text end
            if e.problem then text = text .. "\n\nCan't load: " .. e.problem end
            return text
        end,
        enabled = function()
            local e = entry()
            return e ~= nil and (e.on or e.problem == nil)
        end,
        get = function()
            local e = entry()
            return e ~= nil and e.on
        end,
        set = function(on)
            local e = entry()
            if not e or e.on == on then return end
            if on then SettingsHudElements.ask(id) else HudMods.setOn(id, false) end
        end,
    }
    return modRows[id]
end

------------------------------------------------------------------------------
-- The page

local COLUMNS = { { "KIND", KIND_W }, { "IN MODES", MODES_W }, { "", SWITCH_W } }

local intro = {
    kind = "note", label = "Every element the HUD can draw. Add them to a mode, place and set them in Edit HUD.",
}
local builtInSection = { kind = "section", columns = COLUMNS }
local modsSection = { kind = "section", columns = COLUMNS }
local exampleNote = { kind = "note", label = "Make your own: start from example/README.md in the mods folder." }
local noMods = {
    kind = "note", label = "No mods yet. Put a mod's folder in the mods folder above, then press Reload.",
}

---@type MenuRow
local folderRow = {
    kind = "button", label = "Mods folder", title = "Reload",
    cells = { { text = function() return HudMods.folder end, width = 720, face = "FiraMono", size = 12 } },
    help = function()
        return "Reload reads the mods folder again: new mods, and changed or fixed files.\n\n" .. HudMods.folder
    end,
    run = function() HudMods.load() end,
}

local rows = {}

---The page's rows, under the tab's own: once a frame, as the previews move on with it.
---@return MenuRow[]
function SettingsHudElements.rows()
    local now = Engine:getTime()
    dt = lastTime and math.min(0.1, math.max(0, now - lastTime)) or 0
    lastTime = now
    feeds = feeds or HudSample.feeds()
    for i = #rows, 1, -1 do rows[i] = nil end
    local function add(row) rows[#rows + 1] = row end

    local listed, rest = builtIns()
    add(intro)
    builtInSection.label = "Built in · " .. (#listed + #rest)
    add(builtInSection)
    for _, id in ipairs(listed) do add(builtInRow(id)) end
    if expanded or #rest > 0 then
        moreRow.title = expanded and "Show fewer" or ("Show " .. #rest .. " more")
        add(moreRow)
    end

    local mods, example = HudMods.list(), false
    for _, entry in ipairs(mods) do example = example or entry.mod.folder == "example" end
    modsSection.label = "Mods · " .. #mods
    add(modsSection)
    add(folderRow)
    if example then add(exampleNote) end
    for _, entry in ipairs(mods) do add(modRow(entry.id)) end
    if #mods == 0 then add(noMods) end
    return rows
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
                    text = "TURN ON A MOD", color = MenuStyle.color.text },
                UIComponent.MenuLabel { x = 0, y = 112, w = ASK_W, h = 34, size = 25, align = "center",
                    text = askedName },
                UIComponent.MenuRaw {
                    x = 50, y = 160, w = ASK_W - 100, h = 100,
                    fn = function(ctx)
                        K.setFade(1)
                        K.paragraph(ctx, 0, 0, ASK_W - 100, 100, HudMods.DISCLAIMER, 20, MenuStyle.color.dim)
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

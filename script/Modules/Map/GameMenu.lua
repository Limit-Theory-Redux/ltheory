local DrawEx = require("UI.DrawEx")
local MapStyle = require("Modules.Map.MapStyle")
local ControlsHelp = require("Input.ControlsHelp")
local GeneralActions = require("Input.ActionBindings.GeneralActions")

-- The game's menus (doc/script/map.md): a bar of tabs across the top of the map screen, in the map's
-- style, each its own screen: the ship the player flies (Ship), the galaxy and system map (Map), what
-- the player owns and commands with the factions and their wars (Strategy), the missions (Missions)
-- and what the player has found and learned (Codex). Every tab opens and closes with its key from
-- flight and from any other tab; Q and E step through the tabs. On every tab but the map the map dims
-- behind the tab's screen and its own controls rest. The screens are drawn immediately like the map's
-- panels; their buttons go into the overlay's list (`MapOverlay`), which the map's input reads.

local GameMenu = {}

local C, F = MapStyle.Color, MapStyle.Font

---@class GameMenuTab
---@field key string
---@field name string
---@field action string The `GeneralActions` binding that opens it
---@field screen string|nil The module that draws it (nil: the map itself)

---The tabs, left to right.
---@type GameMenuTab[]
GameMenu.TABS = {
    { key = "ship", name = "Ship", action = "ShipMenu", screen = "Modules.Map.Screens.ShipScreen" },
    { key = "map", name = "Map", action = "CycleMapMode" },
    { key = "strategy", name = "Strategy", action = "Assets", screen = "Modules.Map.Screens.StrategyScreen" },
    { key = "missions", name = "Missions", action = "Missions", screen = "Modules.Map.Screens.MissionsScreen" },
    { key = "codex", name = "Codex", action = "Codex", screen = "Modules.Map.Screens.CodexScreen" },
}

local byKey = {}
for i, tab in ipairs(GameMenu.TABS) do
    tab.index = i
    byKey[tab.key] = tab
end

-- The tab shown while the menu is open.
GameMenu.current = "map"

---The tab `key`.
---@param key string
---@return GameMenuTab|nil
function GameMenu.tab(key)
    return byKey[key]
end

---Whether the open menu shows the map (and not a screen over it).
---@return boolean
function GameMenu.onMap()
    return GameMenu.current == "map"
end

---Shows the tab `key`; leaving a tab for another is told to the screen left (its `leave`).
---@param key string
function GameMenu.show(key)
    if not byKey[key] or key == GameMenu.current then return end
    local left = byKey[GameMenu.current]
    if left and left.screen then
        local screen = require(left.screen)
        if screen.leave then screen.leave() end
    end
    GameMenu.current = key
    if key == "missions" then require("Shared.Helpers.WorldEvents"):report("PlayerUsed", { action = "missions" }) end
end

---The next tab (`step` 1) or the one before (-1), round the bar.
---@param step integer
function GameMenu.step(step)
    local i = byKey[GameMenu.current].index
    GameMenu.show(GameMenu.TABS[(i - 1 + step) % #GameMenu.TABS + 1].key)
end

---A tab's key as the player has it bound.
---@param tab GameMenuTab
---@return string
local function keyOf(tab)
    local binding = GeneralActions[tab.action]
    return binding and ControlsHelp.keysOf(binding) or ""
end

-- The bar's metrics, in design pixels.
local TAB_W, TAB_H, GAP, CAP_W = 150, 36, 6, 28

---The bar of tabs, centred across the top; its buttons go into the overlay's list.
---@param overlay MapOverlay
---@param w number The screen's width
function GameMenu.drawBar(overlay, w)
    local k = MapStyle.scale
    local tw, th, gap, capW = math.floor(TAB_W * k), math.floor(TAB_H * k), math.floor(GAP * k), math.floor(CAP_W * k)
    local total = #GameMenu.TABS * tw + (#GameMenu.TABS - 1) * gap
    local x0, y = math.floor((w - total) * 0.5), math.floor(18 * k)
    local mp = Input:mouse():position()
    local function over(x, bw) return mp.x >= x and mp.x <= x + bw and mp.y >= y and mp.y <= y + th end
    for i, tab in ipairs(GameMenu.TABS) do
        local x = x0 + (i - 1) * (tw + gap)
        local active = tab.key == GameMenu.current
        DrawEx.SimpleRect(x, y, tw, th, MapStyle.color(C.Void, 0.8))
        MapStyle.button(x, y, tw, th, tab.name:upper(), active and MapStyle.Button.Selected or MapStyle.Button.Plain,
            over(x, tw), 14)
        -- Its key, small in its corner; the shown tab underlined.
        MapStyle.text(keyOf(tab), 10, x + 8 * k, y, 30 * k, th, active and C.Cyan or C.Ink3, 1, F.Number)
        if active then DrawEx.SimpleRect(x + 1, y + th - 2 * k, tw - 2, 2 * k, MapStyle.color(C.Cyan)) end
        overlay.ui.buttons[#overlay.ui.buttons + 1] = { x = x, y = y, w = tw, h = th,
            action = function() GameMenu.show(tab.key) end }
    end
    -- Q and E step through the tabs: their key caps either side of the bar.
    for side, key in ipairs({ "Q", "E" }) do
        local x = side == 1 and (x0 - gap - capW) or (x0 + total + gap)
        DrawEx.SimpleRect(x, y, capW, th, MapStyle.color(C.Void, 0.8))
        MapStyle.button(x, y, capW, th, key, MapStyle.Button.Plain, over(x, capW), 12)
        local step = side == 1 and -1 or 1
        overlay.ui.buttons[#overlay.ui.buttons + 1] = { x = x, y = y, w = capW, h = th,
            action = function() GameMenu.step(step) end }
    end
    overlay:place(x0 - capW - gap - 4, y - 4, total + 2 * (capW + gap) + 8, th + 8)
end

---The shown tab's screen over the dimmed map, under the bar. Nothing on the map tab.
---@param overlay MapOverlay
---@param w number
---@param h number
function GameMenu.drawScreen(overlay, w, h)
    local tab = byKey[GameMenu.current]
    if not tab or not tab.screen then return end
    local k = MapStyle.scale
    DrawEx.SimpleRect(0, 0, w, h, MapStyle.color(C.Void, 0.82))
    local x, y = math.floor(64 * k), math.floor(80 * k)
    require(tab.screen).draw(overlay, x, y, w - 2 * x, h - y - math.floor(48 * k))
    local keys = string.format("Q / E  tabs    %s  close    Esc  menu", keyOf(tab))
    MapStyle.text(keys, 12, 0, h - 26 * k, w, 18 * k, C.Ink3, 0.9, F.Regular, 0.5)
end

return GameMenu

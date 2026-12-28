-- The station's menu: what shows beside the station in the station view (`StationViewSystem`). At the left
-- of the screen the station's name, whose it is and how they stand to the player, and what is known of it
-- (`StationInfo`); then the ways on: the docked screens as they were last left, a few of them directly
-- (`DockedScreen.quick`), at a station of the player's extending it and whether it hires guards, and out of
-- the port. The mouse, the up and down keys and Enter, or a gamepad's
-- D-pad and A, pick one. The docked screens' messages show under it. At the right, the ships in the
-- station's ports.
-- Design: doc/script/docked-screens.md

local Docking = require("Modules.Docking.Components")
local PlayerManager = require("Modules.Player.Managers.PlayerManager")
local PlayerOperations = require("Modules.Player.Managers.PlayerOperations")
local PlayerStations = require("Modules.Player.Managers.PlayerStations")
local StationInfo = require("Modules.Player.Managers.StationInfo")
local MissionHud = require("Modules.Missions.Managers.MissionHud")
local MissionSystem = require("Modules.Missions.Systems.MissionSystem")
local PlayerDockingSystem = require("Modules.Player.Systems.PlayerDockingSystem")
local DockedScreen = require("UI.HmGui.Views.Gameplay.Docked.DockedScreen")
local Projects = require("UI.HmGui.Views.Gameplay.Docked.Projects")
local Style = require("UI.HmGui.Views.Gameplay.Docked.Style")
local UndockWarning = require("UI.HmGui.Views.Gameplay.Docked.UndockWarning")
local Shade = require("UI.Shade")

local C, F = Style.Color, Style.Font

local StationMenu = {}

-- The layout's design size, scaled to the window; the menu's place in it and its rows.
local DESIGN_W, DESIGN_H = 1920, 1080
local LEFT, WIDTH = 116, 460
local ROW_W = 330
-- Where the warning beside Undock starts in its row.
local WARNING_X = 140
-- Seconds it takes to show and to go, and how long without a frame of it makes it show anew.
local SHOW_S, GO_S, GAP_S = 0.6, 0.4, 1.5
-- What it offers and says of the station is read again this often, and its ships, seconds.
local READ_S, SHIPS_S = 1, 0.5
-- The shade behind it: how wide, and how dark at the screen's edge.
local SHADE_W, SHADE = 900, 0.76
-- The column of the facts' labels.
local LABEL_W = 78
-- The ships' list: its width and place from the right, a row's height, the most rows before it scrolls,
-- and the shade behind it.
local SHIPS_W, SHIPS_RIGHT, SHIP_H, SHIPS_MOST = 300, 72, 46, 10
local SHIPS_SHADE_W, SHIPS_SHADE = 560, 0.62

local UP = { Button.KeyboardUp, Button.GamepadDPadUp }
local DOWN = { Button.KeyboardDown, Button.GamepadDPadDown }
local TAKE = { Button.KeyboardEnter, Button.KeyboardNumpadEnter, Button.GamepadSouth }

-- The second words over the picture: lighter than on the screens' panels, for the clouds behind them.
local SOFT = Color(0.78, 0.83, 0.88, 1)
local NO_OUTLINE = Color(0, 0, 0, 0)
local shown, readLeft, lastTime = 0, 0, nil
local clock
local over = false
local pick = 1
---@type { title: string, main: boolean|nil, go: fun(), hint: string|nil }[]
local entries = {}
-- The station it shows and its words; they stay while it goes.
local shownName, shownOwner = "", ""
local about, stance, stanceColor, facts = nil, nil, nil, {}
local ships, ports, shipsLeft = {}, 0, 0

-- The color of a stance (`PlayerFaction:stanceOf`).
local STANCE_COLORS = { own = C.Cyan, liege = C.Cyan, hostile = C.DownInk, friendly = C.UpInk, neutral = SOFT }
-- What a ship that isn't docked is doing in its port.
local MOVES = {
    [Enums.DockingPhase.Approaching] = "arriving", [Enums.DockingPhase.Entering] = "arriving",
    [Enums.DockingPhase.Leaving] = "leaving",
}

---What the menu offers, top to bottom.
---@return { title: string, main: boolean|nil, go: fun(), hint: string|nil }[]
function StationMenu.entries()
    return entries
end

local function undock() PlayerDockingSystem:undock() end

---The tracked mission's step, for the player to see while docked: the tracker is not drawn over the menu.
---Nil with the tracker off (Settings > Interface > Mission Tracker).
---@return string|nil
local function missionStep()
    local mission = GameState.ui.hudMissions ~= "off" and MissionSystem:tracked()
    local line = mission and MissionHud.lineOf(mission)
    return line and line.step
end

---Reads what the menu shows of the station, and the tracked mission's step.
---@param station Entity
---@param name string
local function read(station, name)
    about = StationInfo.describe(station, name)
    facts = StationInfo.facts(station)
    local step = missionStep()
    if step then facts[#facts + 1] = { label = "Mission", text = step } end
    local kind
    stance, kind = StationInfo.stance(station)
    stanceColor = kind and STANCE_COLORS[kind]
    entries = { { title = "Open station", main = true, go = function() DockedScreen.open() end } }
    for _, title in ipairs(DockedScreen.quick(station)) do
        entries[#entries + 1] = { title = title, go = function() DockedScreen.open(title) end }
    end
    if PlayerStations.isOwn(station) then
        entries[#entries + 1] = { title = "Extend station", go = function()
            local op, task = PlayerOperations:operationAt("ExpandStation", station)
            Projects.openBuilder(op.id, task.id)
            DockedScreen.open("Projects")
        end }
        local hires = PlayerStations.hiresGuards(station)
        local guards = hires and "Stop hiring guards" or "Hire guards from its takings"
        entries[#entries + 1] = { title = guards, go = function()
            PlayerStations.setHiresGuards(station, not hires)
            readLeft = 0
        end }
    end
    entries[#entries + 1] = { title = "Undock", main = true, go = undock, hint = "J" }
    pick = math.min(pick, #entries)
end

---@param color Color
---@param alpha number
local function fade(color, alpha) return Color(color.r, color.g, color.b, color.a * alpha) end

---A line that reads on any background: a dark halo round it.
local function text(line, size, color, face, alpha)
    Gui:textOutlined(line, Cache.Font(face, size), fade(color, alpha), NO_OUTLINE, Color(0, 0, 0, 0.55 * alpha))
end

local leftShade, rightShade ---@type Tex2D|nil, Tex2D|nil

---How dark the shade is `t` of the way from the screen's edge to where it ends, of how dark it is at the edge.
local function shadeAt(t) return (1 - (1 - SHADE) ^ (1 - t ^ 0.8)) / SHADE end

---The dark behind a side of the screen, fading out toward the middle.
---@param side AlignHorizontal
---@param width number
---@param dark number
local function drawShade(side, width, dark)
    leftShade = leftShade or Shade.make(shadeAt)
    rightShade = rightShade or Shade.make(function(t) return shadeAt(1 - t) end)
    local tex = side == AlignHorizontal.Left and leftShade or rightShade
    Shade.widget(tex, width, Color(C.Void.r, C.Void.g, C.Void.b, dark))
    Gui:setHorizontalAlignment(side)
end

---What is known of the station: a label and what there is to say, a line each.
local function drawFacts(alpha)
    for _, fact in ipairs(facts) do
        Gui:beginHorizontalContainer()
        Gui:setSpacing(0)
        Gui:setPaddingEx(0, 0, 0, 5)
        Gui:setChildrenVerticalAlignment(AlignVertical.Top)
        Gui:beginStackContainer()
        Gui:setFixedWidth(LABEL_W)
        Style.text(fact.label, 14, fade(C.Ink2, alpha), F.Regular)
        Gui:setHorizontalAlignment(AlignHorizontal.Left)
        Gui:endContainer()
        Style.wrapped(fact.text, 14, fade(SOFT, alpha), F.Regular, WIDTH - LABEL_W)
        Gui:endContainer()
    end
end

---A ship in the list: its name, and under it what it is and whose.
---@param entry StationShip
local function drawShip(entry, alpha)
    Gui:beginHorizontalContainer()
    Gui:setFixedHeight(SHIP_H)
    Gui:setHorizontalAlignment(AlignHorizontal.Stretch)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    Gui:setSpacing(10)
    Gui:beginVerticalContainer()
    Gui:setSpacing(2)
    Gui:setFixedWidth(0)
    Gui:setHorizontalAlignment(AlignHorizontal.Stretch)
    Gui:setChildrenHorizontalAlignment(AlignHorizontal.Stretch)
    Style.cutText(entry.name, 15, fade(entry.own and C.Cyan or C.Ink, alpha), F.Medium)
    if #entry.about > 0 then Style.cutText(entry.about, 12, fade(SOFT, alpha), F.Regular) end
    Gui:endContainer()
    if MOVES[entry.phase] then Style.text(MOVES[entry.phase], 12, fade(C.Ink2, alpha), F.Regular) end
    Gui:endContainer()
end

---The ships in the station's ports, at the right. Returns whether the mouse is over it.
---@return boolean over
local function drawShips(alpha)
    if ports == 0 then return false end
    Gui:beginVerticalContainer()
    Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
    Gui:setMarginRight(SHIPS_RIGHT)
    Gui:setFixedWidth(SHIPS_W)
    Gui:setSpacing(0)
    Gui:setChildrenHorizontalAlignment(AlignHorizontal.Stretch)
    Gui:setBackgroundColor(C.Clear)
    local mouse = Style.hover()
    Gui:beginHorizontalContainer()
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    Style.text("Ships here", 17, fade(C.Ink, alpha), F.Medium)
    Style.fill()
    Style.text(string.format("%d of %d ports", #ships, ports), 13, fade(SOFT, alpha), F.Regular)
    Gui:endContainer()
    Style.gap(0, 8)
    Style.rule(fade(C.Line, alpha))
    Style.gap(0, 4)
    local first, last = Style.beginList("station-ships", #ships, SHIP_H, SHIPS_MOST)
    for i = first, last do drawShip(ships[i], alpha) end
    Style.endList("station-ships")
    Gui:endContainer()
    return mouse
end

---The warning beside Undock, past the entry's hint.
---@param alpha number
local function drawWarning(alpha)
    local title, rest = UndockWarning.words()
    if not title then return end
    Gui:beginHorizontalContainer()
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
    Gui:setMarginLeft(WARNING_X)
    Gui:setSpacing(8)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    text(Style.Icon.Warning, 15, C.Warn, F.Icon, alpha)
    text(title, 14, C.Warn, F.Medium, alpha)
    text(rest, 14, SOFT, F.Regular, alpha)
    Gui:endContainer()
end

---What an entry shows: its title, or that the ship waits to leave, its key, and beside Undock the warning.
---@param entry table
---@param lit boolean Whether it is picked
---@param alpha number
---@param waits boolean
local function drawWords(entry, lit, alpha, waits)
    local title, color = entry.title, entry.main and C.Ink or SOFT
    if waits then title, color = "Waiting for a free way out", C.Ink2 elseif lit then color = C.Cyan end
    text(title, entry.main and 21 or 16, color, entry.main and F.Medium or F.Regular, alpha)
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
    Gui:setMarginLeft(18)
    if waits then return end
    if entry.hint then
        text(entry.hint, 13, C.Ink2, F.Medium, alpha)
        Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
        Gui:setMarginLeft(108)
    end
    if entry.go == undock then drawWarning(alpha) end
end

---One way on; true when it was clicked.
---@return boolean clicked
local function drawEntry(entry, index, alpha, waits)
    local height = entry.main and 46 or 36
    Gui:beginStackContainer()
    Gui:setFixedSize(ROW_W, height)
    Gui:setBackgroundColor(C.Clear)
    Gui:setClipping(false)
    local hover = Style.hover()
    -- (A mouse that rests on an entry leaves the pick to the keys.)
    local moved = Input:mouse():delta()
    if hover and (moved.x ~= 0 or moved.y ~= 0) then pick = index end
    local lit = pick == index and not waits
    if lit then
        Style.rect(2, height - 18, fade(C.Cyan, alpha))
        Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
    end
    drawWords(entry, lit, alpha, waits)
    Gui:endContainer()
    return hover and not waits and Style.clicked()
end

---Whether the ship was told to leave and waits for its way out (a base with one lane in and out).
---@return boolean
local function waitsToLeave()
    local ship = PlayerManager:getShip()
    local docking = ship and ship:get(Docking.Docking)
    return docking ~= nil and docking.wantsOut == true
end

---@param buttons Button[]
---@return boolean
local function anyPressed(buttons)
    for _, button in ipairs(buttons) do
        if Input:isPressed(button) then return true end
    end
    return false
end

---The up and down keys or the D-pad move through the entries, Enter or the pad's A takes the one lit.
---@return integer|nil taken
local function readKeys()
    if anyPressed(UP) then pick = (pick - 2) % #entries + 1 end
    if anyPressed(DOWN) then pick = pick % #entries + 1 end
    return anyPressed(TAKE) and pick or nil
end

---Whether the menu shows: docked, with the docked screens closed and the HUD on. The pad's A is its own then.
---@return boolean
function StationMenu.isShown()
    return shown > 0 and DockedScreen.place() ~= nil and not DockedScreen.isOpen()
end

---Whether the mouse was over the menu when it was last drawn (a press there is not the camera's).
---@return boolean
function StationMenu.isOver()
    return over
end

---Whether it shows, or did until a moment ago and is still going.
---@return boolean
function StationMenu.isGoing()
    return shown > 0 and not StationMenu.isShown()
end

---Puts it away at once: the docked screens are over it. It shows anew after them.
function StationMenu.hide()
    shown, over = 0, false
end

---Draws the menu over the station view. Call while docked with the docked screens closed, and after that
---until it is gone (`isGoing`).
function StationMenu.draw()
    clock = clock or TimeStamp.Now()
    local now = clock:getElapsed()
    local since = lastTime and now - lastTime or math.huge
    lastTime = now
    local dt = math.min(0.1, since)
    if since > GAP_S then shown, readLeft, shipsLeft, pick = 0, 0, 0, 1 end
    local station, name, owner = DockedScreen.place()
    if station then
        shownName, shownOwner = name, owner
        readLeft, shipsLeft = readLeft - dt, shipsLeft - dt
        if readLeft <= 0 then
            readLeft = READ_S
            read(station, name)
        end
        if shipsLeft <= 0 then
            shipsLeft = SHIPS_S
            ships, ports = StationInfo.ships(station)
        end
        shown = math.min(1, shown + dt / SHOW_S)
    else
        shown, readLeft, shipsLeft = shown - dt / GO_S, 0, 0
        if shown <= 0 then return StationMenu.hide() end
    end
    local alpha = shown * shown * (3 - 2 * shown)

    Gui:beginStackContainer()
    Gui:setScale(math.min(Window:width() / DESIGN_W, Window:height() / DESIGN_H) * GameState.ui.hudScale)
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    drawShade(AlignHorizontal.Left, SHADE_W, SHADE * alpha)
    if ports > 0 then drawShade(AlignHorizontal.Right, SHIPS_SHADE_W, SHIPS_SHADE * alpha) end

    Gui:beginVerticalContainer()
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
    Gui:setMarginLeft(LEFT)
    Gui:setMinWidth(WIDTH)
    Gui:setClipping(false)
    Gui:setSpacing(0)
    Gui:setBackgroundColor(C.Clear)
    over = Style.hover()
    text(shownName, 44, C.Ink, F.Regular, alpha)
    Style.gap(0, 8)
    Gui:beginHorizontalContainer()
    Gui:setSpacing(14)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    text(shownOwner, 17, C.Ink, F.Medium, alpha)
    if stance then text(stance, 15, stanceColor, F.Regular, alpha) end
    Gui:endContainer()
    if about then
        Style.gap(0, 5)
        text(about, 15, SOFT, F.Regular, alpha)
        Gui:setMaxWidth(WIDTH)
        Gui:setTextWrap(true)
        Gui:setTextAlign(AlignHorizontal.Left)
    end
    if #facts > 0 then Style.gap(0, 16) end
    drawFacts(alpha)
    Style.gap(0, 26)
    local waits = waitsToLeave()
    local taken = station and readKeys()
    for i, entry in ipairs(entries) do
        if entry.main and i > 1 then Style.gap(0, 10) end
        local leaves = entry.go == undock
        if drawEntry(entry, i, alpha, leaves and waits) then taken = i end
        if entry.main and i == 1 then Style.gap(0, 4) end
    end
    Gui:endContainer()
    if drawShips(alpha) then over = true end
    over = over and station ~= nil
    if station and taken and not (waits and entries[taken].go == undock) then entries[taken].go() end

    -- The docked screens' latest message, where it moves nothing.
    local message, left = DockedScreen.message(dt)
    if message then
        text(message, 15, C.Ink, F.Medium, alpha * left)
        Gui:setMaxWidth(WIDTH)
        Gui:setTextWrap(true)
        Gui:setTextAlign(AlignHorizontal.Left)
        Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Bottom)
        Gui:setMarginEx(LEFT, 0, 0, 72)
    end
    Gui:endContainer()
end

return StationMenu

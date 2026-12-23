---@class (exact) PausedView: UIView
---@field focus integer
local Paused = UICore.View {
    name = "Paused"
}

-- NOTE: Escape handling is owned by Meridian:onInput (single
-- toggle point); the Paused view only provides the buttons. Pausing and the
-- cursor are owned by Meridian too (open/closePauseMenu), so
-- switching to the Controls, Settings or save screens and back doesn't
-- unpause the game.
--
-- The menu answers the keyboard as well as the mouse: Up and Down move the
-- focus (lit like a hovered button), Enter chooses it.

local ENTRIES = {
    { title = "Return to Game", run = function() Meridian:closePauseMenu() end },
    { title = "Settings", run = function() Meridian:openSettings() end },
    { title = "Controls", run = function() Meridian:openControls() end },
    { title = "Back to Main Menu", run = function() Meridian:returnToMainMenu() end },
    -- Run the pre-exit operations, then exit
    { title = "Exit", run = function() Meridian:exit() end },
}

--- The entry the keyboard is on.
Paused.focus = 1

function Paused:onInput()
    if Input:isPressed(Button.KeyboardDown) then
        Paused.focus = Paused.focus % #ENTRIES + 1
    elseif Input:isPressed(Button.KeyboardUp) then
        Paused.focus = (Paused.focus - 2) % #ENTRIES + 1
    elseif (Input:isPressed(Button.KeyboardEnter) or Input:isPressed(Button.KeyboardNumpadEnter))
        and not (Input:isDown(Button.KeyboardAltLeft) or Input:isDown(Button.KeyboardAltRight)) then
        local entry = ENTRIES[Paused.focus]
        if entry then entry.run() end
    end
end

function Paused:onUpdate(_dt) end

--- The menu opens on its first entry.
function Paused:onViewOpen(_isPageOpen)
    Paused.focus = 1
end

-- The look: the frozen flight view dimmed, a dark fade from the left with
-- the menu in it, and on the right what this session has come to.
local E = require("UI.HmGui.Styles.EdgeStyle")
local C = E.color
local ControlsHelp = require("Input.ControlsHelp")
local AppActions = require("Input.ActionBindings.AppActions")
local PlayerWallet = require("Modules.Economy.Managers.PlayerWallet")
local PlayerCargo = require("Modules.Economy.Managers.PlayerCargo")
local PlayerFleet = require("Modules.Constructs.Managers.PlayerFleet")

local MENU_W = 400
local SEPARATOR_BEFORE = 4 -- a rule above "Back to Main Menu"

---@param n number
---@return string
local function thousands(n)
    local s = tostring(math.floor(n + 0.5))
    return (s:reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", ""))
end

---@param label string
---@param value string
---@param mono? boolean
---@param color? Color
local function row(label, value, mono, color)
    Gui:beginStackContainer()
    Gui:setFixedWidth(360)
    Gui:text(label, E.font(13), C.sub)
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
    Gui:text(value, mono and E.mono(12) or E.font(13), color or C.text)
    Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
    Gui:endContainer()
end

--- What this session has come to: where, the ship, credits, hold, time.
---@param game Meridian
local function session(game)
    Gui:beginVerticalContainer()
    Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Top)
    Gui:setMarginEx(0, 340, 120, 0)
    Gui:setFixedWidth(360)
    Gui:setSpacing(12)
    E.label("This session")
    local system = game.galaxy and game.galaxy.systems and game.galaxy.systems[game.currentSystemId]
    local level = game.currentHostility and game:currentHostility()
    Gui:text(system and system.name or "Deep space", E.font(20, "medium"), C.text)
    if level then Gui:text(level.name, E.font(13), C.dim) end
    E.hairline(360)
    local ship = PlayerFleet:active()
    row("Ship", ship and ship.name or "-")
    row("Credits", PlayerWallet.format(PlayerWallet:get()), true)
    local used, capacity = PlayerCargo:getLoad()
    row("Cargo", string.format("%s / %s m³", thousands(used), thousands(capacity)), true)
    local t = game.simTime or 0
    row("Played", string.format("%dh %02dm", math.floor(t / 3600), math.floor(t % 3600 / 60)), true)
    Gui:endContainer()
end

local function render()
    local game = Meridian
    Gui:beginStackContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setBackgroundColor(E.alpha(C.bgDeep, 0.45))
    E.frost()

    Gui:beginStackContainer()
    Gui:setScale(E.screenScale())
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    E.fade("left", 440, 200, 0.92)

    -- The heading and the menu
    Gui:beginVerticalContainer()
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Top)
    Gui:setMarginEx(100, 200, 0, 0)
    Gui:beginVerticalContainer()
    Gui:setPaddingLeft(20)
    Gui:setSpacing(10)
    E.label("Game paused", C.teal)
    Gui:text("PAUSED", E.font(44, "light"), C.text)
    Gui:endContainer()
    E.gap(1, 60)
    local chosen = nil
    for index, entry in ipairs(ENTRIES) do
        if index == SEPARATOR_BEFORE then
            Gui:beginStackContainer()
            Gui:setPaddingEx(20, 12, 0, 12)
            E.hairline(MENU_W - 20)
            Gui:endContainer()
        end
        local hover, clicked = E.menuItem(entry.title, MENU_W, Paused.focus == index, index == #ENTRIES)
        if hover then Paused.focus = index end
        if clicked then chosen = entry end
    end
    Gui:endContainer()

    -- How to go back
    Gui:beginHorizontalContainer()
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Bottom)
    Gui:setMarginEx(120, 0, 0, 48)
    Gui:setSpacing(8)
    Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
    E.keycap(ControlsHelp.keyOf(AppActions.Escape) or "Esc")
    Gui:text("return to game", E.font(12), C.dim)
    Gui:endContainer()

    if game then session(game) end

    Gui:endContainer()
    Gui:endContainer()

    if chosen then chosen.run() end
end

Paused:addContent({ render = render })

return Paused

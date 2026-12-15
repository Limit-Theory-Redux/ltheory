-- Over the flight view once the ship is lost (Meridian.playerDead):
-- the screen fades down, though not out, so the camera can still be swung
-- round the wreck (right mouse) to see what happened; then
--
--               SHIP DESTROYED
--          Destroyed by Pirate Raider
--     [ RESPAWN AT <STATION> ]   [ MAIN MENU ]
--
-- There is no loading an earlier save: the death is already settled and
-- saved (Meridian:settleDeath).
--
-- The buttons come in once the fade is most of the way down.

local UIMouse = require("Input.UIMouse")

local DeathPanel = {}

local FADE_TIME = 3.0  -- seconds to fade down
local FADE_TO = 0.72   -- how dark it gets
local BUTTONS_AT = 2.0 -- seconds before the buttons show

local E = require("UI.HmGui.Styles.EdgeStyle")
local C = E.color
local TITLE = Color(0.96, 0.70, 0.55, 1.0)

---@param c Color
---@param a number
---@return Color
local function faded(c, a)
    return Color(c.r, c.g, c.b, c.a * a)
end

local function button(label, primary)
    return E.button(label, 220, primary)
end

function DeathPanel.render()
    local game = Meridian
    local dead = game and game.playerDead
    if not dead or game.pauseMenuOpen or (game.mapMode or 0) ~= 0 then return end
    local t = dead.time or 0
    local fade = math.min(1, t / FADE_TIME)

    Gui:beginStackContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setBackgroundColor(Color(0.016, 0.024, 0.04, FADE_TO * fade))
    Gui:setChildrenAlignment(AlignHorizontal.Center, AlignVertical.Center)

    Gui:beginStackContainer()
    Gui:setScale(E.screenScale())
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)

    Gui:beginVerticalContainer()
    Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
    Gui:setChildrenAlignment(AlignHorizontal.Center, AlignVertical.Center)
    Gui:setSpacing(16)
    Gui:beginStackContainer()
    Gui:setFixedSize(48, 1)
    Gui:setBackgroundColor(faded(C.hostile, fade))
    Gui:endContainer()
    Gui:text("SHIP DESTROYED", E.font(60, "light"), faded(TITLE, fade))
    if dead.killer then
        Gui:beginHorizontalContainer()
        Gui:text("Destroyed by ", E.font(18), faded(C.text, fade))
        Gui:text(dead.killer, E.font(18, "medium"), faded(C.text, fade))
        Gui:endContainer()
    end
    if (dead.lostVouchers or 0) > 0 then
        Gui:text(string.format("%d uncashed bounty voucher%s lost with the ship", dead.lostVouchers,
            dead.lostVouchers == 1 and "" or "s"), E.font(14), faded(C.sub, fade))
    end
    if dead.nemesis then
        Gui:text(dead.nemesis, E.font(14), faded(C.hostile, fade))
    end
    local station = dead.dock and dead.dock.label or "the system's centre"
    Gui:text(string.format("%s waits at %s", dead.hullReplaced
        and string.format("Your insured %s", dead.newHull or "hull")
        or string.format("A basic %s", dead.newHull or "ship"), station),
        E.font(15, "medium"), faded(Color(0.30, 0.90, 0.72, 1.0), fade))
    if (dead.wreckItems or 0) > 0 then
        Gui:text(string.format("Your wreck holds your cargo and fittings (%d stack%s): find it before someone else does",
            dead.wreckItems, dead.wreckItems == 1 and "" or "s"),
            E.font(14), faded(Color(1.0, 0.84, 0.30, 1.0), fade))
    end
    local over = false
    if t >= BUTTONS_AT then
        E.gap(1, 40)
        Gui:beginHorizontalContainer()
        Gui:setSpacing(12)
        over = Gui:isMouseOver(FocusType.Mouse)
        if E.button("RESPAWN", 240, true) then game:respawnAfterDeath() end
        if button("MAIN MENU", false) then game:returnToMainMenu() end
        Gui:endContainer()
    end
    Gui:endContainer()

    -- How to look round
    Gui:beginHorizontalContainer()
    Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Bottom)
    Gui:setMarginEx(0, 0, 0, 48)
    Gui:setSpacing(8)
    Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
    E.keycap("Right mouse")
    Gui:text("hold to look around", E.font(13), faded(C.dim, fade))
    Gui:endContainer()

    Gui:endContainer()
    Gui:endContainer()

    -- The buttons have the mouse; anywhere else it turns the camera
    if over then UIMouse.claim() end
end

return DeathPanel

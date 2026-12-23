-- Over the flight view once the ship is lost (Meridian.playerDead):
-- the screen fades down, though not out, so the camera can still be swung
-- round the wreck (right mouse) to see what happened; then, in the
-- loading screen's layout,
--
--   SIGNAL LOST                          FLIGHT RECORDER · LAST 12 S
--   Ship destroyed                       -9.4  Shields down  pulse cannon
--   by Crooked Nettle · Susenace · Imp    0.0  Hull breach   pulse cannon
--   WAITING  A basic Imp at ...          DAMAGE TAKEN   DEALT   FIGHT
--   WRECK    2 stacks of cargo ...       ! Crooked Nettle has become ...
--   [ RESPAWN ]  [ MAIN MENU ]
--
-- The recorder only shows when a fight led up to it (FlightRecorder).
-- There is no loading an earlier save: the death is already settled and
-- saved (Meridian:settleDeath).
--
-- The buttons come in once the fade is most of the way down.

local UIMouse = require("Input.UIMouse")

local DeathPanel = {}

local FADE_TIME = 3.0  -- seconds to fade down
local FADE_TO = 0.72   -- how dark it gets
local BUTTONS_AT = 2.0 -- seconds before the buttons show
local CARD_W = 460
local RECORDER_W = 400
local TAG_W = 78

local E = require("UI.HmGui.Styles.EdgeStyle")
local C = E.color

---@param c Color
---@param a number
---@return Color
local function faded(c, a)
    return E.alpha(c, c.a * a)
end

---@param n number
---@return string
local function thousands(n)
    local s = tostring(math.floor(n + 0.5))
    return (s:reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", ""))
end

---@param seconds number
---@return string
local function clock(seconds)
    local s = math.floor(seconds + 0.5)
    return string.format("%d:%02d", math.floor(s / 60), s % 60)
end

--- A word tag (WAITING, WRECK, LOST) and its line: the word says it, not
--- only the colour.
---@param tag string
---@param tagColor Color
---@param text string
---@param fade number
local function ledger(tag, tagColor, text, fade)
    Gui:beginHorizontalContainer()
    Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Top)
    Gui:beginStackContainer()
    Gui:setFixedWidth(TAG_W)
    Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Top)
    Gui:text(tag, E.font(12, "medium"), faded(tagColor, fade))
    Gui:endContainer()
    E.para(text, E.font(15), faded(C.text, fade), CARD_W - TAG_W)
    Gui:endContainer()
end

--- The pilot's card, left open: the buttons go in it, then the caller
--- closes it.
---@param dead MeridianPlayerDeath
---@param fade number
local function beginCard(dead, fade)
    Gui:beginVerticalContainer()
    Gui:setFixedWidth(CARD_W)
    Gui:setClipping(true)
    Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Top)
    Gui:setSpacing(0)
    Gui:text("SIGNAL LOST", E.font(13, "medium"), faded(C.hostile, fade))
    E.gap(1, 6)
    Gui:text("Ship destroyed", E.font(56, "light"), faded(C.textBright, fade))
    E.gap(1, 8)
    -- by Crooked Nettle · Susenace · Imp
    ---@type string[]
    local subtitleParts = {}
    if dead.killer then
        -- Plain, as in the recorder and the nemesis line (the HUD quotes callsigns)
        subtitleParts[#subtitleParts + 1] = "by " .. (dead.killer:gsub("^'(.*)'$", "%1"))
    elseif dead.cause then
        subtitleParts[#subtitleParts + 1] = "by " .. dead.cause:lower()
    end
    if dead.system then
        subtitleParts[#subtitleParts + 1] = dead.system
    end
    if dead.hull then
        subtitleParts[#subtitleParts + 1] = dead.hull
    end
    if #subtitleParts > 0 then
        E.para(table.concat(subtitleParts, " · "), E.font(15), faded(C.sub, fade), CARD_W)
    end

    E.gap(1, 28)
    Gui:beginVerticalContainer()
    Gui:setSpacing(12)
    local station = dead.dock and dead.dock.label or "the system's center"
    ledger("WAITING", C.teal, string.format("%s at %s", dead.hullReplaced
        and string.format("Your insured %s", dead.newHull or "hull")
        or string.format("A basic %s", dead.newHull or "ship"), station), fade)
    if (dead.sentHome or 0) > 0 then
        ledger("SENT HOME", C.teal, string.format("%d unit%s of cargo, to your storage there", dead.sentHome,
            dead.sentHome == 1 and "" or "s"), fade)
    end
    if (dead.wreckItems or 0) > 0 then
        ledger("WRECK", C.hostile, string.format("%d stack%s of %s", dead.wreckItems,
            dead.wreckItems == 1 and "" or "s", dead.sentHome and "fittings" or "cargo and fittings"), fade)
    end
    if (dead.lostVouchers or 0) > 0 then
        ledger("LOST", C.hostile, string.format("%d bounty voucher%s", dead.lostVouchers,
            dead.lostVouchers == 1 and "" or "s"), fade)
    end
    Gui:endContainer()
    -- Without the recorder the nemesis line has nowhere else to go
    if dead.nemesis and not dead.recorder then
        E.gap(1, 12)
        E.para("! " .. dead.nemesis, E.font(14), faded(C.hostile, fade), CARD_W)
    end
end

---@param dead MeridianPlayerDeath
---@param rec FlightRecorderSummary
---@param fade number
local function recorder(dead, rec, fade)
    Gui:beginVerticalContainer()
    Gui:setFixedWidth(RECORDER_W)
    Gui:setClipping(true)
    Gui:setPadding(24, 22)
    Gui:setSpacing(14)
    Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Top)
    Gui:setBackgroundColor(faded(C.panel, fade))
    Gui:setBorderWidth(1)
    Gui:setBorderColor(faded(C.edge, fade))
    Gui:text("FLIGHT RECORDER · LAST 12 S", E.font(12, "medium"), faded(C.dim, fade))

    Gui:beginVerticalContainer()
    Gui:setSpacing(9)
    for _, l in ipairs(rec.lines) do
        Gui:beginHorizontalContainer()
        Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
        Gui:beginStackContainer()
        Gui:setFixedWidth(58)
        Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
        Gui:text(l.t > -0.05 and "0.0" or string.format("−%.1f", -l.t), E.mono(12),
            faded(l.final and C.hostile or C.dim, fade))
        Gui:endContainer()
        E.splitRow(RECORDER_W - 48 - 58, l.text, l.detail, {
            leftFont = E.font(14),
            leftColor = faded(l.final and C.hostile or C.text, fade),
            rightFont = E.font(14),
            rightColor = faded(C.dim, fade),
        })
        Gui:endContainer()
    end
    Gui:endContainer()

    E.hairline(RECORDER_W - 48, faded(C.hair, fade))

    Gui:beginHorizontalContainer()
    Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Top)
    ---@param label string
    ---@param value string
    local function stat(label, value)
        Gui:beginVerticalContainer()
        Gui:setFixedWidth((RECORDER_W - 48) / 3)
        Gui:setSpacing(2)
        Gui:text(label, E.font(12), faded(C.dim, fade))
        Gui:text(value, E.mono(15), faded(C.text, fade))
        Gui:endContainer()
    end
    stat("DAMAGE TAKEN", thousands(rec.taken))
    stat("DEALT", thousands(rec.dealt))
    stat("FIGHT", clock(rec.duration))
    Gui:endContainer()

    if dead.nemesis then
        E.para("! " .. dead.nemesis, E.font(13), faded(C.hostile, fade), RECORDER_W - 48)
    end
    Gui:endContainer()
end

function DeathPanel.render()
    local game = Meridian
    local dead = game and game.playerDead
    if not dead or game:isPaused() or game:isMapOpen() then return end
    local t = dead.time or 0
    local fade = math.min(1, t / FADE_TIME)

    Gui:beginStackContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setBackgroundColor(E.alpha(C.bgDeep, FADE_TO * fade))
    Gui:setChildrenAlignment(AlignHorizontal.Center, AlignVertical.Center)

    Gui:beginStackContainer()
    Gui:setScale(E.screenScale())
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)

    -- The pilot's card and, beside it, the flight recorder
    Gui:beginHorizontalContainer()
    Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
    Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Top)
    Gui:setSpacing(120)
    local over = false
    beginCard(dead, fade)
    if t >= BUTTONS_AT then
        E.gap(1, 36)
        Gui:beginHorizontalContainer()
        Gui:setSpacing(12)
        over = Gui:isMouseOver(FocusType.Mouse)
        if E.button("RESPAWN", 160, true) then game:respawnAfterDeath() end
        if E.button("MAIN MENU", 160, false) then game:returnToMainMenu() end
        Gui:endContainer()
    end
    Gui:endContainer() -- card
    if dead.recorder then recorder(dead, dead.recorder, fade) end
    Gui:endContainer()

    -- How to look round
    Gui:beginHorizontalContainer()
    Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Bottom)
    Gui:setMarginEx(0, 0, 0, 48)
    Gui:setSpacing(8)
    Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
    Gui:setAlpha(fade)
    E.keycap("Right mouse")
    Gui:text("hold to look around the wreck", E.font(13), C.dim)
    Gui:endContainer()

    Gui:endContainer()
    Gui:endContainer()

    -- The buttons have the mouse; anywhere else it turns the camera
    if over then UIMouse.claim() end
end

return DeathPanel

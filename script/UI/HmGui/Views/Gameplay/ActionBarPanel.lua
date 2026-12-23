local UIMouse = require("Input.UIMouse")

-- The action bar, bottom centre: the number keys 1..8 and what is on each
-- (Meridian:actionSlot), as many slots as the ship has abilities on it. A slot is a dial
-- with its key and a picture of what is in it (LineIcon), and round it what
-- it is doing: a module's cooldown and burn, the mining laser's cycle. Its
-- name is by the cursor.
--
-- A harvesting tool's readout (HarvestReadout) sits over the bar while it
-- runs, its own panel: it stays clear when the idle HUD dims (HudFocus).
--
-- The guns follow the slots in the same row, after a gap and a rule, in
-- the same look (WeaponsPanel.drawSlot): its class icon, what it is doing in colour and motion.
--
-- With the cursor free (the overview open, a window up), a slot can be
-- clicked to use it, or dragged onto another slot to swap the two (onto an
-- empty slot, it moves there). The arrangement is the ship's own.

local ActionBarPanel = {}

local E = require("UI.HmGui.Styles.EdgeStyle")
local C = E.color
local GHOST_BG = E.alpha(C.panel, 0.92)

local GUNS_GAP = 14  -- between the slots and the guns, a rule in the middle
local ActionBar = require("Modules.Constructs.Managers.ActionBar")
local WeaponsPanel = require("UI.HmGui.Views.Gameplay.WeaponsPanel")
local HarvestReadout = require("UI.HmGui.Views.Gameplay.HarvestReadout")
local LineIcon = require("UI.HmGui.Components.LineIcon")
local TooltipFrame = require("UI.HmGui.Components.Hud.TooltipFrame")
local W = WeaponsPanel.SIZE -- a slot, HUD pixels at 1080p
local H = W
local GAP = 6
local HudFocus = require("UI.HmGui.Components.Hud.HudFocus")
local HudLanes = require("UI.HmGui.Components.Hud.HudLanes")
local DRAG_START = 6 -- pixels the cursor moves before a press is a drag

---@type table<integer, ActionSlotState>
local scratchSlots = {}

--- Compute the bar's design-pixel width for `nSlots` action slots and `nGuns` weapon dials.
---@param nSlots integer
---@param nGuns integer
---@return number
function ActionBarPanel.estimateWidth(nSlots, nGuns)
    local w = 0
    if nSlots > 0 then
        w = w + nSlots * W + (nSlots - 1) * GAP
    end
    if nGuns > 0 then
        if nSlots > 0 then
            w = w + GAP + GUNS_GAP + GAP
        end
        w = w + nGuns * WeaponsPanel.SIZE + (nGuns - 1) * 6
    end
    return w
end

--- The press being followed: { slot, x, y, dragging }.
local press = nil

local DISC_BG = E.alpha(C.panel, 0.84)
local TRACK = E.alpha(C.white, 0.14)
local HOVER_WASH = E.alpha(C.white, 0.09)
local TIP_W = 212
-- The clock the dials animate by
local clock = TimeStamp.Now()

---@param color Color
---@param weight number
---@param d number its diameter
---@param from number degrees
---@param sweep number degrees
local function ring(color, weight, d, from, sweep)
    Gui:arc(color, weight, from, sweep)
    Gui:setFixedSize(d, d)
    Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
end

--- What a slot is doing, in words.
---@param info ActionSlotState
---@return string
local function stateOf(info)
    local left = info.remaining > 0.05 and string.format(" · %.0f s", math.ceil(info.remaining)) or ""
    if info.active then return "Running" .. left end
    return info.ready and "Ready" or "Recharging" .. left
end

--- The name of what is in a slot, and how to use it, by the cursor.
---@param index integer
---@param info ActionSlotState
local function drawTooltip(index, info)
    local s = TooltipFrame.scale()
    local w = TooltipFrame.fitWidth(TIP_W, s)
    local titleFont = TooltipFrame.font(E.type.caption, "medium", s)
    local metaFont = TooltipFrame.mono(E.type.mono, false, s)
    local hintFont = TooltipFrame.font(E.type.caption, "regular", s)
    local opened = TooltipFrame.begin({
        width = w,
        boosted = true,
        height = 29 + TooltipFrame.lineHeight(titleFont) + TooltipFrame.lineHeight(metaFont)
            + TooltipFrame.lineHeight(hintFont),
        scale = s,
        preferAbove = true,
        gapX = 12,
        gapY = 12,
        paddingX = 10,
        paddingY = 7,
        spacing = 3,
        bg = E.alpha(C.panel, 0.96),
        borderColor = E.alpha(C.teal, 0.45),
    })
    if not opened then return end
    local inner = w - 20
    Gui:text(E.truncate(info.name, titleFont, inner), titleFont, C.text)
    Gui:text(E.truncate(stateOf(info), metaFont, inner), metaFont, info.active and C.teal or C.sub)
    E.hairline(inner)
    Gui:text(E.truncate(string.format("Key %d: use · Drag: move", index), hintFont, inner), hintFont, C.sub)
    TooltipFrame.finish()
end

--- One slot, a dial like the guns' (WeaponsPanel.drawSlot): what is in it as
--- a picture, and round it the cycle or the cooldown filling clockwise. While
--- it runs the ring is thick and an arc goes round it; recharging, the
--- picture dims behind the seconds left. Its key is on its top left, as a
--- gun's is. Returns whether the cursor is over it.
---@param index integer
---@param info ActionSlotState|nil
---@param highlight boolean being dragged over
---@return boolean
local function drawSlot(index, info, highlight)
    local arcD = W - 10
    Gui:beginStackContainer()
    Gui:setClipping(false)
    Gui:setFixedSize(W, H)
    local hover = Gui:isMouseOver(FocusType.Mouse)

    -- (A stroke is centred on its line: as wide as the disc is across, it leaves no hole)
    ring(DISC_BG, arcD * 0.58, arcD * 0.58, 0, 360)
    if highlight or (hover and (press or info)) then
        ring(HOVER_WASH, arcD * 0.58, arcD * 0.58, 0, 360)
        ring(highlight and C.teal or C.sub, 1.6, arcD + 5, 0, 360)
    end
    ring(TRACK, 2.2, arcD, 0, 360)

    local color = C.dim
    if info then
        color = info.active and C.teal or (info.ready and C.text or C.dim)
        local cooling = not info.active and not info.ready
        local sweep = 360
        if (info.active or cooling) and info.progress > 0 then sweep = math.min(1, info.progress) * 360 end
        if cooling and info.progress <= 0 then sweep = 0 end
        if sweep > 1 then ring(color, info.active and 3.4 or 2, arcD, 0, sweep) end
        if info.active then ring(C.white, 2.2, arcD, (clock:getElapsed() * 200) % 360, 40) end

        local seconds = cooling and info.remaining > 0.05
        local d = math.floor(arcD * 0.64 + 0.5)
        Gui:beginStackContainer()
        Gui:setFixedSize(d, d)
        Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
        LineIcon.draw(info.icon, d, E.alpha(color, seconds and 0.3 or 1), 1.6)
        Gui:endContainer()
        if seconds then
            Gui:text(string.format("%.0f", math.ceil(info.remaining)), E.mono(E.type.mono, true), C.text)
            Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
        end
    end

    -- Its key
    Gui:beginStackContainer()
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Top)
    Gui:setPadding(3, 0)
    Gui:setBackgroundColor(E.alpha(C.panel, 0.90))
    Gui:setBorderWidth(1)
    Gui:setBorderColor(color)
    Gui:text(tostring(index), E.mono(E.type.mono), info and C.text or C.dim)
    Gui:endContainer()
    Gui:endContainer()

    if hover and info and not press then drawTooltip(index, info) end
    return hover
end

function ActionBarPanel.render()
    local game = Meridian
    if not (game and game.playerShip and game.isTravelGame and game:isTravelGame())
        or (game.isFlightHudVisible and not game:isFlightHudVisible()
            or (not game.isFlightHudVisible and (game.docked or game.hudHidden))) then
        press = nil
        return
    end
    local most = ActionBar.slots()
    local slots = scratchSlots
    for i = most + 1, #slots do
        slots[i] = nil
    end
    -- As many slots as there are abilities: up to the last one filled (the
    -- keys stay theirs), one more while dragging so it can move there; none
    -- with nothing to put on the bar, the guns alone in the middle
    local n = 0
    for i = 1, most do
        slots[i] = game:actionSlot(i)
        if slots[i] then n = i end
    end
    if press and press.dragging then n = math.min(most, n + 1) end

    local s = E.hudScale()
    local mouse = Input:mouse()
    local hovered = nil
    local gunHovered = false
    local over

    -- The harvest readout over the bar while a harvesting tool runs: a
    -- panel of its own, never dimmed with the idle HUD
    local harvestBottomMargin = 22 + math.max(H, WeaponsPanel.SIZE) + 10
    Gui:setGroupAlpha(1)
    Gui:beginStackContainer()
    Gui:setScale(s)
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setChildrenAlignment(AlignHorizontal.Center, AlignVertical.Bottom)
    Gui:setPadding(0, harvestBottomMargin)
    local harvestRendered, harvestTopY, harvestEstH = HarvestReadout.render(game)
    if harvestRendered then
        local topY = harvestTopY
            or HudLanes.fromBottomWindowY(harvestBottomMargin + (harvestEstH or 84), s)
        HudLanes.reserveBottomCenterTop(topY)
    end
    Gui:endContainer()
    Gui:setGroupAlpha(HudFocus.last or 1)

    Gui:beginStackContainer()
    Gui:setScale(s)
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setChildrenAlignment(AlignHorizontal.Center, AlignVertical.Bottom)
    Gui:setPadding(0, 22)

    Gui:beginHorizontalContainer()
    over = Gui:isMouseOver(FocusType.Scroll)
    Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
    Gui:setSpacing(GAP)
    for i = 1, n do
        -- The slot a drag would land on is lit (last frame's hover)
        local target = (press and press.dragging and press.over == i and press.slot ~= i) == true
        if drawSlot(i, slots[i], target) then hovered = i end
    end
    local guns = WeaponsPanel.mounts()
    if guns and n > 0 then
        Gui:beginStackContainer()
        Gui:setFixedSize(GUNS_GAP, WeaponsPanel.SIZE)
        Gui:beginStackContainer()
        Gui:setFixedSize(1, H - 12)
        Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
        Gui:setBackgroundColor(C.footLine)
        Gui:endContainer()
        Gui:endContainer()
    end
    if guns then
        Gui:beginHorizontalContainer()
        Gui:setSpacing(6)
        Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
        for _, info in ipairs(guns) do
            if WeaponsPanel.drawSlot(info, WeaponsPanel.SIZE) then gunHovered = true end
        end
        Gui:endContainer()
    end
    local barPos, barSize = Gui:containerPos(), Gui:containerSize()
    local fallbackW = HudLanes.toWindowPx(ActionBarPanel.estimateWidth(n, guns and #guns or 0), s)
    ---@type number
    local leftX
    ---@type number
    local rightX
    if barSize.x > 0 then
        leftX = barPos.x
        rightX = barPos.x + barSize.x
    else
        local winW = Window:width()
        leftX = (winW - fallbackW) * 0.5
        rightX = leftX + fallbackW
    end
    if rightX > leftX then
        HudLanes.reserveBottomCenter(leftX, rightX)
    end
    Gui:endContainer()
    Gui:endContainer()

    -- The slot being dragged, under the cursor
    if press and press.dragging and slots[press.slot] then
        local pos = mouse:position()
        Gui:beginLayerAtPos(Vec2f(pos.x + 10, pos.y + 10))
        Gui:beginStackContainer()
        Gui:setScale(s)
        Gui:setPadding(6, 4)
        Gui:setBackgroundColor(GHOST_BG)
        Gui:setBorderWidth(1)
        Gui:setBorderColor(C.tealSoft)
        Gui:text(slots[press.slot].name, E.font(12, "medium"), C.text)
        Gui:endContainer()
        Gui:endLayer()
    end

    -- Clicks and drags
    if hovered and mouse:isPressed(MouseControl.Left) then
        local pos = mouse:position()
        press = { slot = hovered, x = pos.x, y = pos.y, dragging = false }
    end
    if press then
        press.over = hovered
        local pos = mouse:position()
        if not press.dragging and slots[press.slot]
            and math.abs(pos.x - press.x) + math.abs(pos.y - press.y) > DRAG_START then
            press.dragging = true
        end
        if not mouse:isDown(MouseControl.Left) then
            if press.dragging then
                if hovered and hovered ~= press.slot then game:moveAction(press.slot, hovered) end
            elseif hovered == press.slot then
                game:useAction(press.slot)
            end
            press = nil
        end
    end

    -- The bar has the mouse while the cursor is on it, and through a drag
    if over or hovered or gunHovered or press then UIMouse.claim() end
end

return ActionBarPanel

local UIMouse = require("Input.UIMouse")

-- The action bar, bottom centre: the number keys 1..8 and what is on each
-- (Meridian:actionSlot), as many slots as the ship has abilities on it. A slot shows its key, what is in it, and
-- what it is doing: a module's cooldown and burn, the mining laser's cycle,
-- as a bar filling from the bottom and the seconds left.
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

local W = 84         -- a slot, HUD pixels at 1080p
local H = 46
local GAP = 2
local GUNS_GAP = 14  -- between the slots and the guns, a rule in the middle
local ActionBar = require("Modules.Constructs.Managers.ActionBar")
local WeaponsPanel = require("UI.HmGui.Views.Gameplay.WeaponsPanel")
local HarvestReadout = require("UI.HmGui.Views.Gameplay.HarvestReadout")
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

local SLOT_INNER_W = W - 8 -- 76px inside an 84px slot

--- One slot: its key, what is in it, and a line along its foot -- teal
--- while it runs, filling as it cycles or cools. Returns whether the
--- cursor is over it.
---@class ActionBarSlotInfo
---@field name string
---@field active? boolean
---@field ready? boolean
---@field remaining? number
---@field progress? number
---@field kind? string
---@field [string] unknown

---@param index integer
---@param info ActionSlotState|nil
---@param highlight boolean being dragged over
---@return boolean
local function drawSlot(index, info, highlight)
    Gui:beginStackContainer()
    Gui:setFixedSize(W, H)
    Gui:setClipping(true)
    local hover = Gui:isMouseOver(FocusType.Mouse)
    Gui:setBackgroundColor((highlight or (hover and (press or info))) and C.hover or C.none)

    Gui:beginVerticalContainer()
    Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Top)
    Gui:setChildrenAlignment(AlignHorizontal.Center, AlignVertical.Top)
    Gui:setPaddingTop(6)
    Gui:setSpacing(4)
    Gui:text(tostring(index), E.mono(E.type.mono, true), info and info.active and C.teal or C.sub)
    if info then
        local labelFont = E.font(12, "medium")
        local labelColor = info.active and C.teal or (info.ready and C.text or C.dim)
        if info.remaining and info.remaining > 0.05 then
            local cdText = string.format("%.0fs", math.ceil(info.remaining))
            local cdSuffix = " " .. cdText
            local cdW = math.ceil(labelFont:getSize(cdSuffix).z)
            local nameW = math.max(0, SLOT_INNER_W - cdW)
            local label = nameW >= math.ceil(labelFont:getSize("…").z)
                and (E.truncate(info.name, labelFont, nameW) .. cdSuffix)
                or cdText
            E.cell(label, SLOT_INNER_W, labelFont, labelColor, AlignHorizontal.Center)
        else
            E.cell(info.name, SLOT_INNER_W, labelFont, labelColor, AlignHorizontal.Center)
        end
    else
        Gui:text("—", E.font(12, "medium"), C.dim)
    end
    Gui:endContainer()

    -- The foot: a rule under every slot, teal while it runs, and what it
    -- is doing as a line filling from the left (not for a harvesting tool:
    -- its cycle is the ring on the harvest readout just above)
    Gui:beginStackContainer()
    Gui:setFixedSize(W - 8, info and info.active and 2 or 1)
    Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Bottom)
    Gui:setBackgroundColor((highlight or (info and info.active)) and C.teal or C.edge)
    if info and info.kind ~= "tool" and info.progress and info.progress > 0 then
        Gui:beginStackContainer()
        Gui:setFixedSize(math.max(1, math.floor((W - 8) * info.progress)), 2)
        Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
        Gui:setBackgroundColor(C.sub)
        Gui:endContainer()
    end
    Gui:endContainer()
    Gui:endContainer()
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
        Gui:setBackgroundColor(C.edge)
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

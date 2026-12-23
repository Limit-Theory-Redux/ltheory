-- Circular radial weapon HUD dials (ActionBarPanel draws them after its
-- slots): each fitted weapon mount is a crisp SDF circle with a clockwise
-- growing & filling cycle arc (`Gui:arc`), inner dark backdrop and the
-- weapon class's icon; status is colour and motion, not words.

local Cache = require("Render.Cache")

local WeaponsPanel = {}

local E = require("UI.HmGui.Styles.EdgeStyle")
local TooltipFrame = require("UI.HmGui.Components.Hud.TooltipFrame")
local ControlsHelp = require("Input.ControlsHelp")
local GeneralActions = require("Input.ActionBindings.GeneralActions")
local C = E.color

WeaponsPanel.SIZE = 48 -- slot size in 1080p HUD pixels (arc inset inside to prevent edge clipping)

-- What each state looks like: the colour of the arc and the icon, and how
-- the icon moves (no words: the dial says it by colour and motion)
local STATE = {
    ["firing"]       = { color = C.hostile },
    ["reloading"]    = { color = C.info, dim = 0.55 },
    ["ready"]        = { color = C.teal },
    ["aiming"]       = { color = C.gold, sweep = true },
    ["no sight"]     = { color = C.hostile, blink = true },
    ["out of range"] = { color = C.hostile, blink = true },
    ["no target"]    = { color = C.dim, dim = 0.7 },
    ["holding"]      = { color = C.sub, dim = 0.7 },
    ["disabled"]     = { color = C.dim, dim = 0.28 },
}

local TRACK_COL   = E.alpha(C.white, 0.14)
local DISC_BG     = E.alpha(C.panel, 0.84)
local HOVER_WASH  = E.alpha(C.white, 0.09)
local HOVER_RING  = E.alpha(C.white, 0.65)
local TIP_BG      = E.alpha(C.panel, 0.96)
local TIP_BORDER  = E.alpha(C.teal, 0.45)
local TIP_W       = 212

-- The clock the dials animate by
local clock = TimeStamp.Now()

--- The icon of a weapon's class (res/tex2d/ui/weapon_<class>.png), white,
--- for tinting; `gun` for one with no class.
---@param classKey string|nil
---@return Tex2D
local function icon(classKey)
    return Cache.Texture("ui/weapon_" .. (classKey or "gun"), true) --[[@as Tex2D]]
end

---@class WeaponMountHudInfo
---@field mountId? string
---@field name? string
---@field state? string
---@field glow? number
---@field progress? number
---@field enabled? boolean
---@field firing? boolean
---@field lockTag? string|nil
---@field rangeBand? string|nil
---@field classKey? string|nil
---@field group? integer
---@field hitPct? integer|nil
---@field [string] unknown

--- The guns to show now, or nil (none, or no flight HUD).
---@return WeaponMountHudInfo[]|nil
function WeaponsPanel.mounts()
    local game = Meridian
    if not (game and game.playerShip and game.weaponMounts) then return nil end
    local mounts = game:weaponMounts()
    return #mounts > 0 and mounts or nil
end

--- Floating tooltip for a hovered weapon dial, clamped to viewport bounds.
---@param info WeaponMountHudInfo
---@param gIdx integer
---@param disabled boolean
---@param arcCol Color
local function drawTooltip(info, gIdx, disabled, arcCol)
    local s = TooltipFrame.scale()
    local tipW = TooltipFrame.fitWidth(TIP_W, s)
    local innerW = tipW - 20

    local titleFont = TooltipFrame.font(E.type.caption, "medium", s)
    local metaFont = TooltipFrame.mono(E.type.mono, false, s)
    local hintFont = TooltipFrame.font(E.type.caption, "regular", s)
    -- padding (14) + 4 gaps (12) + border (2) + hairline (1) + 4 text lines
    local tipH = 29
        + TooltipFrame.lineHeight(titleFont)
        + TooltipFrame.lineHeight(metaFont)
        + 2 * TooltipFrame.lineHeight(hintFont)

    local opened = TooltipFrame.begin({
        width = tipW,
        boosted = true,
        height = tipH,
        scale = s,
        preferAbove = true,
        gapX = 12,
        gapY = 12,
        paddingX = 10,
        paddingY = 7,
        spacing = 3,
        bg = TIP_BG,
        borderColor = TIP_BORDER,
    })
    if not opened then return end

    local weaponName = tostring(info.name or info.mountId or "Weapon")
    local rawState = disabled and "Disabled" or tostring(info.state or "Ready")
    local stateLabel = rawState:sub(1, 1):upper() .. rawState:sub(2)
    local nextGroup = (gIdx % 3) + 1
    local groupLine = string.format("Group %d  ·  %s", gIdx, stateLabel)
    local lmbLine = string.format("LMB: %s Group %d", disabled and "Enable" or "Disable", gIdx)
    local rmbLine = string.format("RMB: Move to Group %d", nextGroup)

    Gui:text(E.truncate(weaponName, titleFont, innerW), titleFont, C.text)
    Gui:text(E.truncate(groupLine, metaFont, innerW), metaFont, disabled and C.dim or arcCol)
    E.hairline(innerW)
    Gui:text(E.truncate(lmbLine, hintFont, innerW), hintFont, C.sub)
    Gui:text(E.truncate(rmbLine, hintFont, innerW), hintFont, C.sub)

    TooltipFrame.finish()
end

--- One circular weapon dial (`size` x `size` HUD pixels) with a clockwise
--- filling radial cycle arc (`0 -> 360 deg`). Left-click toggles the dial's
--- weapon group on/off; right-click cycles its group assignment (1 -> 2 -> 3).
---@param info WeaponMountHudInfo a Meridian:weaponMounts entry
---@param size number|nil outer slot size (defaults to WeaponsPanel.SIZE)
---@return boolean over
function WeaponsPanel.drawSlot(info, size)
    local d = size or WeaponsPanel.SIZE
    local arcD = d - 10
    local st = STATE[info.state] or STATE["no target"]
    local glow = info.glow or 0
    local progress = math.max(0, math.min(1, info.progress or 1))
    local disabled = info.enabled == false

    -- Arc color: dimmed when group disabled, lockTag/range-band tinted when targeting
    local arcCol = st.color
    if disabled then
        arcCol = C.dim
    elseif info.firing then
        arcCol = C.hostile
    elseif info.lockTag then
        if info.lockTag == "LOCK" then
            arcCol = C.teal
        elseif info.lockTag == "FALLOFF" or info.lockTag == "TRACKING" then
            arcCol = C.gold
        else
            arcCol = C.hostile
        end
    elseif info.rangeBand then
        if info.rangeBand == "OPTIMAL" then
            arcCol = C.teal
        elseif info.rangeBand == "FALLOFF" then
            arcCol = C.gold
        else
            arcCol = C.hostile
        end
    end

    Gui:beginStackContainer()
    Gui:setClipping(false)
    Gui:setFixedSize(d, d)
    local over = Gui:isMouseOver(FocusType.Mouse)

    -- Subtle dark circular backing disc inset cleanly inside the arc
    -- (a stroke is centred on its line: as wide as the disc is across, it leaves no hole)
    Gui:arc(DISC_BG, arcD * 0.58, 0, 360)
    Gui:setFixedSize(arcD * 0.58, arcD * 0.58)
    Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)

    -- Hover highlight wash and outer ring
    if over then
        Gui:arc(HOVER_WASH, arcD * 0.58, 0, 360)
        Gui:setFixedSize(arcD * 0.58, arcD * 0.58)
        Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
        Gui:arc(HOVER_RING, 1.6, 0, 360)
        Gui:setFixedSize(arcD + 5, arcD + 5)
        Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
    end

    -- Firing flash halo inside the dial
    if not disabled and glow > 0.02 then
        Gui:arc(E.alpha(C.hostile, 0.28 * glow), arcD * 0.40, 0, 360)
        Gui:setFixedSize(arcD - 6, arcD - 6)
        Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
    end

    -- Outer circular trough track (360 deg), inset so stroke & AA never clip
    Gui:arc(TRACK_COL, 2.2, 0, 360)
    Gui:setFixedSize(arcD, arcD)
    Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)

    -- Clockwise growing & filling weapon cycle arc (0 -> 360 deg from 12 o'clock)
    local sweep = progress * 360
    if not disabled and sweep > 1.0 then
        local thick = (info.firing or glow > 0.1) and 3.4 or 2.8
        Gui:arc(arcCol, thick, 0, sweep)
        Gui:setFixedSize(arcD, arcD)
        Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
    end

    local t = clock:getElapsed()
    -- Aiming: a short arc runs round the dial while the turret swings on
    if not disabled and st.sweep and not info.firing then
        Gui:arc(E.alpha(arcCol, 0.8), 2.2, (t * 300) % 360, 60)
        Gui:setFixedSize(arcD, arcD)
        Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
    end

    -- The weapon's class icon, tinted by what it is doing (dimmed behind live hit % when locked)
    local showLivePct = not disabled and info.hitPct ~= nil
    local a = st.dim or 1
    if not disabled and st.blink then a = 0.45 + 0.55 * (0.5 + 0.5 * math.cos(t * 7)) end
    local iconAlpha = showLivePct and (a * 0.26) or a
    local iconD = math.floor(arcD * 0.64 + 0.5)
    if not disabled and (info.firing or glow > 0.1) then iconD = iconD + math.floor(3 * glow + 0.5) end
    local ic = (not disabled and info.firing) and C.hostile or arcCol
    Gui:image(icon(info.classKey))
    Gui:setImageColor(E.alpha(ic, iconAlpha))
    Gui:setFixedSize(iconD, iconD)
    Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)

    -- Live per-mount hit % readout synced with the target bracket lock tag (Concept C)
    if showLivePct then
        local pctStr = info.lockTag == "OUT" and "OUT" or string.format("%d%%", info.hitPct)
        local txtCol = info.firing and C.text or arcCol
        Gui:text(pctStr, E.mono(E.type.mono), txtCol)
        Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
    end

    -- The key that turns its weapon group on and off, top left like a tool's
    local gIdx = info.group or 1
    local key = ControlsHelp.keyOf(GeneralActions["ToggleWeaponGroup" .. gIdx]) or tostring(gIdx)
    Gui:beginStackContainer()
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Top)
    Gui:setPadding(3, 0)
    Gui:setBackgroundColor(E.alpha(C.panel, 0.90))
    Gui:setBorderWidth(1)
    Gui:setBorderColor(disabled and C.dim or arcCol)
    Gui:text(key, E.mono(E.type.mono), disabled and C.dim or C.text)
    Gui:endContainer()

    Gui:endContainer()

    if over then
        drawTooltip(info, gIdx, disabled, arcCol)
    end

    if over and Meridian then
        local mouse = Input:mouse()
        if mouse:isPressed(MouseControl.Left) and Meridian.toggleWeaponGroup then
            Meridian:toggleWeaponGroup(gIdx)
        elseif mouse:isPressed(MouseControl.Right) and Meridian.cycleMountGroup and info.mountId then
            Meridian:cycleMountGroup(info.mountId)
        end
    end

    return over
end

return WeaponsPanel

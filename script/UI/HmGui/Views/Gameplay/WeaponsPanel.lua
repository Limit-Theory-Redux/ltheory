-- Circular radial weapon HUD dials (ActionBarPanel draws them after its
-- slots): each fitted weapon mount is a crisp SDF circle with a clockwise
-- growing & filling cycle arc (`Gui:arc`), inner dark backdrop and the
-- weapon class's icon; status is colour and motion, not words.

local Cache = require("Render.Cache")

local WeaponsPanel = {}

local E = require("UI.HmGui.Styles.EdgeStyle")
local C = E.color

WeaponsPanel.SIZE = 48 -- slot size in 1080p HUD pixels (arc inset inside to prevent edge clipping)

-- What each state looks like: the colour of the arc and the icon, and how
-- the icon moves (no words: the dial says it by colour and motion)
local STATE = {
    ["firing"]       = { color = C.hostile },
    ["reloading"]    = { color = Color(0.55, 0.80, 0.96, 0.94), dim = 0.55 },
    ["ready"]        = { color = C.teal },
    ["aiming"]       = { color = C.gold, sweep = true },
    ["no sight"]     = { color = C.hostile, blink = true },
    ["out of range"] = { color = C.hostile, blink = true },
    ["no target"]    = { color = C.dim, dim = 0.7 },
    ["holding"]      = { color = C.sub, dim = 0.7 },
    ["disabled"]     = { color = C.dim, dim = 0.28 },
}

local TRACK_COL   = Color(1.0, 1.0, 1.0, 0.14)
local DISC_BG     = Color(0.025, 0.042, 0.072, 0.84)
local HOVER_WASH  = Color(1.0, 1.0, 1.0, 0.09)
local HOVER_RING  = Color(1.0, 1.0, 1.0, 0.65)
local TIP_BG      = Color(0.025, 0.045, 0.080, 0.96)
local TIP_BORDER  = Color(0.38, 0.56, 0.74, 0.45)
local TIP_W       = 212
local TIP_H       = 90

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
    local mouse = Input:mouse()
    if not mouse then return end
    local pos = mouse:position()
    local s = E.hudScale()
    local winW, winH = Window:width(), Window:height()
    local scaledW = TIP_W * s
    local scaledH = TIP_H * s

    local x = pos.x + 12
    if x + scaledW > winW - 8 then x = pos.x - scaledW - 12 end
    local y = pos.y - scaledH - 12
    if y < 8 then y = pos.y + 14 end
    x = math.max(8, math.min(winW - scaledW - 8, x))
    y = math.max(8, math.min(winH - scaledH - 8, y))

    local weaponName = tostring(info.name or info.mountId or "Weapon")
    local rawState = disabled and "Disabled" or tostring(info.state or "Ready")
    local stateLabel = rawState:sub(1, 1):upper() .. rawState:sub(2)
    local nextGroup = (gIdx % 3) + 1

    Gui:beginLayerAtPos(Vec2f(x, y))
    Gui:beginVerticalContainer()
    Gui:setScale(s)
    Gui:setFixedWidth(TIP_W)
    Gui:setPadding(10, 7)
    Gui:setSpacing(3)
    Gui:setBackgroundColor(TIP_BG)
    Gui:setBorderWidth(1)
    Gui:setBorderColor(TIP_BORDER)

    Gui:text(weaponName, E.font(E.type.caption, "medium"), C.text)
    Gui:text(string.format("Group %d  ·  %s", gIdx, stateLabel), E.mono(E.type.mono), disabled and C.dim or arcCol)
    E.hairline(TIP_W - 20)
    Gui:text(string.format("LMB: %s Group %d", disabled and "Enable" or "Disable", gIdx), E.font(E.type.caption), C.sub)
    Gui:text(string.format("RMB: Move to Group %d", nextGroup), E.font(E.type.caption), C.sub)

    Gui:endContainer()
    Gui:endLayer()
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
    Gui:arc(DISC_BG, arcD * 0.42, 0, 360)
    Gui:setFixedSize(arcD - 4, arcD - 4)
    Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)

    -- Hover highlight wash and outer ring
    if over then
        Gui:arc(HOVER_WASH, arcD * 0.42, 0, 360)
        Gui:setFixedSize(arcD - 4, arcD - 4)
        Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
        Gui:arc(HOVER_RING, 1.6, 0, 360)
        Gui:setFixedSize(arcD + 5, arcD + 5)
        Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
    end

    -- Firing flash halo inside the dial
    if not disabled and glow > 0.02 then
        Gui:arc(Color(0.94, 0.54, 0.29, 0.28 * glow), arcD * 0.40, 0, 360)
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
        Gui:arc(Color(arcCol.r, arcCol.g, arcCol.b, 0.8), 2.2, (t * 300) % 360, 60)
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
    Gui:setImageColor(Color(ic.r, ic.g, ic.b, iconAlpha))
    Gui:setFixedSize(iconD, iconD)
    Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)

    -- Live per-mount hit % readout synced with the target bracket lock tag (Concept C)
    if showLivePct then
        local pctStr = info.lockTag == "OUT" and "OUT" or string.format("%d%%", info.hitPct)
        local txtCol = info.firing and C.text or arcCol
        Gui:text(pctStr, E.mono(E.type.mono), txtCol)
        Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
    end

    -- Tiny weapon group badge (1 / 2 / 3) at bottom-right corner
    local gIdx = info.group or 1
    Gui:beginStackContainer()
    Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Bottom)
    Gui:setPadding(3, 0)
    Gui:setBackgroundColor(Color(0.03, 0.05, 0.09, 0.90))
    Gui:setBorderWidth(1)
    Gui:setBorderColor(disabled and C.dim or arcCol)
    Gui:text(tostring(gIdx), E.mono(E.type.mono), disabled and C.dim or C.text)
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

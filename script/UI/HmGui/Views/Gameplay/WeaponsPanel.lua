-- Circular radial weapon HUD dials (ActionBarPanel draws them after its
-- slots): each fitted weapon mount is a crisp SDF circle with a clockwise
-- growing & filling cycle arc (`Gui:arc`), inner dark backdrop, short weapon
-- tag, and live cooldown / range-band status.

local WeaponsPanel = {}

local E = require("UI.HmGui.Styles.EdgeStyle")
local C = E.color

WeaponsPanel.SIZE = 48 -- slot size in 1080p HUD pixels (arc inset inside to prevent edge clipping)

local STATE = {
    ["firing"]       = { label = "FIRE",  color = C.hostile },
    ["reloading"]    = { label = "LOAD",  color = Color(0.55, 0.80, 0.96, 0.94) },
    ["ready"]        = { label = "RDY",   color = C.teal },
    ["aiming"]       = { label = "AIM",   color = C.gold },
    ["no sight"]     = { label = "LOS",   color = C.hostile },
    ["out of range"] = { label = "OUT",   color = C.hostile },
    ["no target"]    = { label = "IDLE",  color = C.dim },
    ["holding"]      = { label = "HOLD",  color = C.sub },
}

local TRACK_COL = Color(1.0, 1.0, 1.0, 0.14)
local DISC_BG   = Color(0.025, 0.042, 0.072, 0.84)

--- Short 5-6 char weapon label that stays crisp inside the circular dial.
---@param name string|nil
---@return string
local function shortName(name)
    if not name or #name == 0 then return "GUN" end
    local low = name:lower()
    if low:find("rail") then return "RAIL" end
    if low:find("plasma") then return "PLSM" end
    if low:find("missile") or low:find("torp") then return "MISL" end
    if low:find("pulse") then return "PULS" end
    if low:find("beam") or low:find("laser") then return "LASR" end
    if low:find("cannon") or low:find("auto") then return "CANN" end
    if low:find("flak") then return "FLAK" end
    local first = name:match("^([%w]+)") or name
    return first:sub(1, 5):upper()
end

--- The guns to show now, or nil (none, or no flight HUD).
---@return table[]|nil
function WeaponsPanel.mounts()
    local game = Meridian
    if not (game and game.playerShip and game.weaponMounts) then return nil end
    local mounts = game:weaponMounts()
    return #mounts > 0 and mounts or nil
end

--- One circular weapon dial (`size` x `size` HUD pixels) with a clockwise
--- filling radial cycle arc (`0 -> 360 deg`).
---@param info table a Meridian:weaponMounts entry
---@param size number|nil outer slot size (defaults to WeaponsPanel.SIZE)
function WeaponsPanel.drawSlot(info, size)
    local d = size or WeaponsPanel.SIZE
    local arcD = d - 10
    local st = STATE[info.state] or STATE["no target"]
    local glow = info.glow or 0
    local progress = math.max(0, math.min(1, info.progress or 1))

    -- Arc color: range-band tinted when targeting, state-colored otherwise
    local arcCol = st.color
    if info.firing then
        arcCol = C.hostile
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

    -- Subtle dark circular backing disc inset cleanly inside the arc
    Gui:arc(DISC_BG, arcD * 0.42, 0, 360)
    Gui:setFixedSize(arcD - 4, arcD - 4)
    Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)

    -- Firing flash halo inside the dial
    if glow > 0.02 then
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
    if sweep > 1.0 then
        local thick = (info.firing or glow > 0.1) and 3.4 or 2.8
        Gui:arc(arcCol, thick, 0, sweep)
        Gui:setFixedSize(arcD, arcD)
        Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
    end

    -- Centered text inside the circle: short weapon tag + live cycle / band
    Gui:beginVerticalContainer()
    Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
    Gui:setChildrenAlignment(AlignHorizontal.Center, AlignVertical.Center)
    Gui:setSpacing(1)
    Gui:text(shortName(info.name), E.font(10, "medium"), C.text)

    local subTxt, subCol
    if info.state == "reloading" and (info.remaining or 0) > 0.08 then
        subTxt = string.format("%.1fs", info.remaining)
        subCol = arcCol
    elseif info.rangeBand then
        subTxt = info.rangeBand == "OPTIMAL" and "OPT"
            or (info.rangeBand == "FALLOFF" and "FALL" or "OUT")
        subCol = arcCol
    else
        subTxt = st.label
        subCol = st.color
    end
    Gui:text(subTxt, E.mono(9, true), subCol)
    Gui:endContainer()

    Gui:endContainer()
end

return WeaponsPanel

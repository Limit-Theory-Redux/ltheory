-- The harvest readout, above the action bar while a harvesting tool runs
-- (Meridian:harvestStatus): the source draining on the left, the cycle as a
-- ring in the middle with the take so far, and the hold filling on the
-- right. One look for every harvesting tool: the mining laser on a rock, the
-- Lunar Lance on a moon (its ring fills gold while it anchors), the tractor
-- beam on a wreck, the siphon in a cloud, the collector in a radiation zone.
-- When the tool stops, the last reading lingers a moment and fades.

local HarvestReadout = {}

local E = require("UI.HmGui.Styles.EdgeStyle")
local C = E.color
local PlayerCargo = require("Modules.Economy.Managers.PlayerCargo")

local SIDE_W = 168 -- each side column, HUD pixels at 1080p
local BAR_H = 4
local RING = 72
local LINGER = 2.5 -- seconds the last reading stays after the tool stops

local DISC_BG = E.alpha(C.panel, 0.84)
local TRACK = E.alpha(C.white, 0.14)

local clock = TimeStamp.Now()
---@type HarvestStatus|nil
local last = nil
local lastAt = -math.huge

---@param c Color
---@param a number
---@return Color
local function fade(c, a)
    return E.alpha(c, c.a * a)
end

---@param n number
---@return string
local function thousands(n)
    local s = tostring(math.floor(n))
    return (s:reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", ""))
end

--- A thin bar `frac` full, filling from the left or (`fromRight`) the right.
---@param frac number
---@param color Color
---@param fromRight boolean
---@param a number
---@param sideW number
local function bar(frac, color, fromRight, a, sideW)
    Gui:beginStackContainer()
    Gui:setFixedSize(sideW, BAR_H)
    Gui:setBackgroundColor(fade(C.track, a))
    local w = math.floor(sideW * math.max(0, math.min(1, frac)) + 0.5)
    if w > 0 then
        Gui:beginStackContainer()
        Gui:setFixedSize(w, BAR_H)
        Gui:setAlignment(fromRight and AlignHorizontal.Right or AlignHorizontal.Left, AlignVertical.Center)
        Gui:setBackgroundColor(fade(color, a))
        Gui:endContainer()
    end
    Gui:endContainer()
end

--- One side column: a label line, the bar, a figure line.
---@param align integer AlignHorizontal
---@param head string
---@param name string
---@param frac number
---@param color Color
---@param foot string
---@param a number
local function side(align, head, name, frac, color, foot, a)
    local sideW = E.fitWidth(SIDE_W)
    local headFont = E.mono(E.type.mono, true)
    local nameFont = E.font(E.type.caption, "medium")
    local footFont = E.mono(E.type.mono)
    local headW = head ~= "" and (headFont:getSize(head).z + 6) or 0
    local nameW = math.max(16, sideW - headW)
    Gui:beginVerticalContainer()
    Gui:setFixedWidth(sideW)
    Gui:setChildrenAlignment(align, AlignVertical.Center)
    Gui:setSpacing(5)
    Gui:beginHorizontalContainer()
    Gui:setSpacing(6)
    Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
    if head ~= "" then Gui:text(head, headFont, fade(C.sub, a)) end
    Gui:text(E.truncate(name, nameFont, nameW), nameFont, fade(C.text, a))
    Gui:endContainer()
    bar(frac, color, align == AlignHorizontal.Right, a, sideW)
    Gui:text(E.truncate(foot, footFont, sideW), footFont, fade(C.dim, a))
    Gui:endContainer()
end

--- The cycle ring with the take in the middle.
---@param st HarvestStatus
---@param tool Color
---@param a number
---@param done boolean the tool has stopped (the lingering reading)
local function ring(st, tool, a, done)
    local ringD = E.fitWidth(RING)
    local arcD = ringD - 8
    Gui:beginStackContainer()
    Gui:setClipping(false)
    Gui:setFixedSize(ringD, ringD)

    Gui:arc(fade(DISC_BG, a), arcD * 0.42, 0, 360)
    Gui:setFixedSize(arcD - 4, arcD - 4)
    Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)

    Gui:arc(fade(TRACK, a), 2.2, 0, 360)
    Gui:setFixedSize(arcD, arcD)
    Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)

    -- The cycle, or a lance anchoring (gold), or full when done
    local frac = done and 1 or (st.charging or st.cycle)
    local color = st.charging and C.gold or tool
    if frac * 360 > 1 then
        Gui:arc(fade(color, a), 3.0, 0, frac * 360)
        Gui:setFixedSize(arcD, arcD)
        Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
    end

    Gui:beginVerticalContainer()
    Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
    Gui:setChildrenAlignment(AlignHorizontal.Center, AlignVertical.Center)
    Gui:setSpacing(1)
    Gui:text("+" .. tostring(st.gained), E.mono(E.type.value, true), fade(C.text, a))
    ---@type string
    local note
    if done then
        note = "done"
    elseif st.charging then
        note = "anchor"
    else
        note = string.format("%ds", math.ceil(st.remaining))
    end
    Gui:text(note, E.mono(E.type.mono), fade(st.charging and C.gold or C.sub, a))
    Gui:endContainer()

    Gui:endContainer()
end

--- Draw the readout (inside the action bar's column), if a tool runs or
--- just stopped.
---@param game Meridian
---@return boolean rendered, number|nil topY, number|nil estH
function HarvestReadout.render(game)
    local now = clock:getElapsed()
    local st = game.harvestStatus and game:harvestStatus() or nil
    local a, done = 1, false
    if st then
        last, lastAt = st, now
    elseif last and now - lastAt < LINGER then
        st, done = last, true
        a = 1 - (now - lastAt) / LINGER
    else
        last = nil
        return false, nil, nil
    end

    local tool = Color.from(st.color, 1)
    local used, cap = PlayerCargo:getLoad()
    local full = used / math.max(1, cap)
    local holdColor = full >= 0.999 and C.hostile or (full >= 0.85 and C.gold or C.teal)

    Gui:beginHorizontalContainer()
    Gui:setChildrenAlignment(AlignHorizontal.Center, AlignVertical.Center)
    Gui:setSpacing(16)
    Gui:setPadding(14, 6)
    Gui:setBackgroundColor(fade(C.bg, a * 0.85))

    local title = (st.kind == "Asteroid" or st.kind == "Moon" or st.kind == "Planet")
        and (st.kind .. ": " .. st.source)
        or st.source
    local head = (st.kind == "Asteroid" or st.kind == "Moon" or st.kind == "Planet") and "" or st.kind
    side(AlignHorizontal.Right, head, title, st.sourceFrac, tool,
        string.format("%s %s left", thousands(st.left), st.kind == "WRECK" and "charges" or st.item), a)
    ring(st, tool, a, done)
    side(AlignHorizontal.Left, "HOLD", string.format("%d%%", math.floor(full * 100 + 0.5)), full, holdColor,
        string.format("%s / %s m³", thousands(used), thousands(cap)), a)

    ---@type number|nil
    local topY = nil
    if Gui.containerPos and Gui.containerSize then
        local pos, size = Gui:containerPos(), Gui:containerSize()
        if size and size.y > 0 then
            topY = pos.y
        end
    end
    local estH = E.fitWidth(RING) + 12

    Gui:endContainer()
    return true, topY, estH
end

return HarvestReadout

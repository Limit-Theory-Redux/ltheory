--- GPU-antialiased SDF radial Fleet Order Wheel (hold Middle Mouse in flight).
--- Issues instant tactical orders to all live player combat/escort units in
--- the current star system:
---   12 o'clock: Attack Target
---    2 o'clock: Escort Me
---    4 o'clock: Patrol System
---    6 o'clock: Guard Base
---    8 o'clock: Hold Position
---   10 o'clock: Resume Standing Orders
local Cache         = require("Render.Cache")
local Entity        = require("Core.ECS.Entity")
local PlayerForces  = require("Modules.Economy.Managers.PlayerForces")
local CameraManager = require("Modules.Cameras.Managers.CameraManager")
local Sfx           = require("Shared.Audio.Sfx")
local UIMouse       = require("Input.UIMouse")
local E             = require("UI.HmGui.Styles.EdgeStyle")
local C             = E.color

local FleetOrderWheel = {}

local DEG = math.pi / 180
local WHEEL_RADIUS   = 118
local INNER_DEADZONE = 36
local ARC_WIDTH      = 28
local RING_WIDTH     = 2.0

local SECTORS = {
    { id = "attack", label = "ATTACK", sub = "Target",   angle = 0,   color = C.hostile },
    { id = "escort", label = "ESCORT", sub = "Follow",   angle = 60,  color = C.teal },
    { id = "patrol", label = "PATROL", sub = "System",   angle = 120, color = C.info },
    { id = "guard",  label = "GUARD",  sub = "Base",     angle = 180, color = C.gold },
    { id = "hold",   label = "HOLD",   sub = "Position", angle = 240, color = C.sub },
    { id = "resume", label = "RESUME", sub = "Orders",   angle = 300, color = C.friendly },
}

local state = {
    open = false,
    cx = 0,
    cy = 0,
    hovered = nil,
    prevHovered = nil,
    wasDown = false,
    suppressedUntilRelease = false,
}

---@param rgb Color
---@param a? number
---@return Color
local function col(rgb, a)
    return E.alpha(rgb, math.max(0, math.min(1, a or 1)))
end

---@return boolean
local function isMiddleDown()
    local mouse = Input:mouse()
    return (mouse and mouse:isDown(MouseControl.Middle)) and true or false
end

local function closeWheel()
    state.open = false
    state.hovered = nil
    state.prevHovered = nil
end

---@param game Meridian|nil
---@return boolean
local function canOpen(game)
    if not game or game:getDrawerTab() ~= nil then return false end
    if not game:isFlightHudVisible() or game.playerDead then return false end
    if game.confirmationShowing and game:confirmationShowing() then return false end
    if GameState.paused then return false end
    local cam = CameraManager:getActiveCameraName()
    if cam == "rts" or cam == "photo" then return false end
    return game.playerShip ~= nil and game.playerShip:isValid()
end

---@param game Meridian
---@return boolean
local function hasValidTarget(game)
    local targetEntity = game.target
    return targetEntity ~= nil and Entity.is(targetEntity) and targetEntity:isValid()
end

---@param sectorId string
---@param hasUnits boolean
---@param hasTarget boolean
---@return boolean
local function isSectorAvailable(sectorId, hasUnits, hasTarget)
    if not hasUnits then return false end
    if sectorId == "attack" then return hasTarget end
    return true
end

---@param designPx number
---@param scale number
---@return integer
local function radialFontPx(designPx, scale)
    return math.max(E.MIN_EFFECTIVE_PX, math.floor(E.effectiveSize(designPx, scale) * scale + 0.5))
end

--- Collect live combat units belonging to the player in the current system.
---@param game Meridian
---@return { unit: PlayerUnit|nil, record: NpcRecord|nil }[] entries
local function combatUnitsInSystem(game)
    local sysId = game.currentSystemId or 1
    local units = PlayerForces:inSystem(sysId)
    ---@type { unit: PlayerUnit|nil, record: NpcRecord|nil }[]
    local out = {}
    for _, u in ipairs(units) do
        if PlayerForces.isCombat(u.kind) then
            local rec = game.forceRecords and game.forceRecords[u.id] --[[@as NpcRecord|nil]]
            if not rec or (not rec.dead and not rec.removed) then
                out[#out + 1] = { unit = u, record = rec }
            end
        end
    end
    for _, rec in pairs(game.armyRecords or {}) do
        if rec and not rec.dead and not rec.removed and rec.entity and rec.entity:isValid() then
            out[#out + 1] = { unit = nil, record = rec }
        end
    end
    return out
end

--- Execute the selected fleet order across all combat units in the current system.
---@param game Meridian
---@param orderId string
local function executeOrder(game, orderId)
    local list = combatUnitsInSystem(game)
    if #list == 0 then
        if game.notify then
            game:notify("No fleet combat ships in this system.", { 0.85, 0.72, 0.42 })
        end
        return
    end

    if orderId == "attack" then
        local targetEntity = game.target
        if not (targetEntity ~= nil and Entity.is(targetEntity) and targetEntity:isValid()) then
            if game.notify then
                game:notify("Fleet: lock a target first to order an attack.", { 0.96, 0.58, 0.36 })
            end
            return
        end
        local count = 0
        for _, entry in ipairs(list) do
            local rec = entry.record
            if rec then
                rec.holdPosition = nil
                rec.combatTarget = targetEntity
                if rec.pilot then
                    rec.pilot:clearActions(rec)
                    rec.pilot:clearGoal()
                end
                count = count + 1
            end
        end
        if Sfx and Sfx.play then Sfx.play("ui_confirm", 0.65) end
        if game.notify then
            local name = (game.contactName and game:contactName(targetEntity)) or "locked target"
            game:notify(string.format("Fleet (%d): engaging %s.", count, name), { 0.96, 0.50, 0.36 })
        end
        return
    end

    if orderId == "escort" or orderId == "patrol" or orderId == "guard" then
        local orderEnum = orderId == "escort" and PlayerForces.Order.Escort
            or (orderId == "patrol" and PlayerForces.Order.Patrol or PlayerForces.Order.Guard)
        for _, entry in ipairs(list) do
            local rec = entry.record
            if rec then
                rec.holdPosition = nil
                rec.combatTarget = nil
            end
            if entry.unit then
                if game.setUnitOrder then
                    game:setUnitOrder(entry.unit, orderEnum)
                else
                    PlayerForces:setOrder(entry.unit.id, orderEnum)
                end
            elseif rec then
                rec.tacticalOrder = orderId
                if rec.pilot then
                    rec.pilot:clearActions(rec)
                    rec.pilot:clearGoal()
                end
            end
        end
        if Sfx and Sfx.play then Sfx.play("ui_confirm", 0.65) end
        local verb = orderId == "escort" and "forming up to escort"
            or (orderId == "patrol" and "patrolling the system" or "returning to guard base")
        if game.notify then
            game:notify(string.format("Fleet (%d): %s.", #list, verb), { 0.35, 0.88, 0.80 })
        end
        return
    end

    if orderId == "hold" then
        local count = 0
        for _, entry in ipairs(list) do
            local rec = entry.record
            if rec then
                rec.holdPosition = true
                rec.combatTarget = nil
                if rec.pilot then
                    rec.pilot:clearActions(rec)
                    rec.pilot:clearGoal()
                end
                count = count + 1
            end
        end
        if Sfx and Sfx.play then Sfx.play("ui_confirm", 0.6) end
        if game.notify then
            game:notify(string.format("Fleet (%d): holding position.", count), { 0.78, 0.84, 0.92 })
        end
        return
    end

    if orderId == "resume" then
        for _, entry in ipairs(list) do
            local rec = entry.record
            if rec then
                rec.holdPosition = nil
                rec.combatTarget = nil
                rec.tacticalOrder = nil
                if rec.pilot then
                    rec.pilot:clearActions(rec)
                    rec.pilot:clearGoal()
                end
            end
        end
        if Sfx and Sfx.play then Sfx.play("ui_confirm", 0.6) end
        if game.notify then
            game:notify(string.format("Fleet (%d): resuming standing orders.", #list), { 0.45, 0.90, 0.58 })
        end
    end
end

---@param cx number
---@param cy number
---@param text string
---@param font string
---@param size number
---@param color Color
local function drawTextCentered(cx, cy, text, font, size, color)
    local fontObj = Cache.Font(font, size)
    local boxW = fontObj:getSize2(text).x + 12
    local boxH = size + 6
    local haloAlpha = C.halo.a * math.max(0, math.min(1, color.a))
    Gui:beginStackContainer()
    Gui:setClipping(false)
    Gui:setFixedSize(boxW, boxH)
    Gui:setPosition(cx - boxW * 0.5, cy - boxH * 0.5)
    Gui:textOutlined(text, fontObj, color, C.none, E.alpha(C.halo, haloAlpha))
    Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
    Gui:endContainer()
end

--- Reset open wheel state and keep middle-mouse press tracking in sync when gated out.
function FleetOrderWheel.reset()
    closeWheel()
    state.wasDown = isMiddleDown()
    state.suppressedUntilRelease = false
end

--- Cancel an open wheel without executing an order.
--- Keeps the wheel closed until Middle Mouse is released if currently held.
---@return boolean cancelled
function FleetOrderWheel.cancel()
    if not state.open then return false end
    closeWheel()
    local down = isMiddleDown()
    state.suppressedUntilRelease = down
    state.wasDown = down
    return true
end

--- Update input and draw the Fleet Order Wheel (called every frame from InGame HUD).
function FleetOrderWheel.render()
    local down = isMiddleDown()
    if not down then
        state.suppressedUntilRelease = false
    end
    local justPressed = down and not state.wasDown and not state.suppressedUntilRelease
    state.wasDown = down

    local game = Meridian
    if not game or not canOpen(game) then
        closeWheel()
        return
    end

    if justPressed and not state.open then
        state.open = true
        state.cx = Window:width() * 0.5
        state.cy = Window:height() * 0.5
        state.hovered = nil
        state.prevHovered = nil
        if Sfx and Sfx.play then Sfx.play("ui_hover", 0.45) end
    elseif not down and state.open then
        local chosen = state.hovered
        closeWheel()
        if chosen then
            local units = combatUnitsInSystem(game)
            if isSectorAvailable(chosen, #units > 0, hasValidTarget(game)) then
                executeOrder(game, chosen)
            end
        end
        return
    end

    if not state.open then return end
    UIMouse.claim()

    local mouse = Input:mouse()
    if mouse and mouse:isPressed(MouseControl.Right) then
        FleetOrderWheel.cancel()
        return
    end
    local pos = mouse and mouse:position() or nil
    local mx = pos and pos.x or (Window:width() * 0.5)
    local my = pos and pos.y or (Window:height() * 0.5)

    local units = combatUnitsInSystem(game)
    local hasUnits = #units > 0
    local hasTarget = hasValidTarget(game)
    ---@type table<string, boolean>
    local available = {}
    for _, sec in ipairs(SECTORS) do
        available[sec.id] = isSectorAvailable(sec.id, hasUnits, hasTarget)
    end

    local s = E.hudScale()
    local cx, cy = state.cx, state.cy
    local dx, dy = mx - cx, my - cy
    local dist = math.sqrt(dx * dx + dy * dy)
    ---@type string|nil
    local pointed = nil
    if dist >= INNER_DEADZONE * s then
        -- 0 deg = up (12 o'clock), clockwise positive
        local angDeg = (math.deg(math.atan2(dx, -dy)) + 360) % 360
        local idx = (math.floor(((angDeg + 30) % 360) / 60) % #SECTORS) + 1
        pointed = SECTORS[idx].id
    end
    local hovered = (pointed and available[pointed]) and pointed or nil
    state.hovered = hovered
    if hovered and hovered ~= state.prevHovered then
        if Sfx and Sfx.play then Sfx.play("ui_hover", 0.30) end
    end
    state.prevHovered = hovered

    local outerR = WHEEL_RADIUS * s
    local labelSize = radialFontPx(E.type.body, s)
    local subSize = radialFontPx(E.type.caption, s)
    local boost = E.textBoost(s)
    local sectorLabelOff = math.max(5 * s * boost, math.ceil(labelSize * 0.5) + 1)
    local sectorSubOff = math.max(9 * s * boost, math.ceil(subSize * 0.5) + 2)
    local hubTitleOff = math.max(7 * s * boost, math.ceil(labelSize * 0.5) + 2)
    local hubSubOff = math.max(9 * s * boost, math.ceil(subSize * 0.5) + 2)

    -- Dark translucent backing ring
    Gui:arc(E.alpha(C.bgSolid, 0.72), (ARC_WIDTH + 12) * s, 0, 360)
    Gui:setFixedSize(2 * outerR, 2 * outerR)
    Gui:setPosition(cx - outerR, cy - outerR)

    -- Dark translucent hub scrim & subtle inner boundary ring
    local innerR = (WHEEL_RADIUS - ARC_WIDTH * 0.5 - 6) * s
    Gui:circle(E.alpha(C.bgSolid, 0.72), false)
    Gui:setFixedSize(2 * innerR, 2 * innerR)
    Gui:setPosition(cx - innerR, cy - innerR)

    Gui:arc(E.alpha(C.sub, 0.28), RING_WIDTH * s, 0, 360)
    Gui:setFixedSize(2 * innerR, 2 * innerR)
    Gui:setPosition(cx - innerR, cy - innerR)

    -- 6 sector wedges
    for _, sec in ipairs(SECTORS) do
        local isAvail = available[sec.id]
        local isHot = isAvail and (hovered == sec.id)
        local startDeg = (sec.angle - 27 + 360) % 360
        local sweepDeg = 54
        local wedgeColor = isAvail and col(sec.color, isHot and 0.82 or 0.20) or col(C.disabled, 0.12)
        local width = (isHot and (ARC_WIDTH + 5) or ARC_WIDTH) * s
        Gui:arc(wedgeColor, width, startDeg, sweepDeg)
        Gui:setFixedSize(2 * outerR, 2 * outerR)
        Gui:setPosition(cx - outerR, cy - outerR)

        -- Sector label positioned along sector midpoint
        local rad = sec.angle * DEG
        local lx = cx + math.sin(rad) * outerR
        local ly = cy - math.cos(rad) * outerR
        local labelColor = isAvail and (isHot and C.white or col(sec.color, 0.78)) or C.disabled
        local subColor = isAvail and (isHot and C.sub or C.muted) or C.disabled
        drawTextCentered(lx, ly - sectorLabelOff, sec.label, "RobotoMedium", labelSize, labelColor)
        drawTextCentered(lx, ly + sectorSubOff, sec.sub, "RobotoMedium", subSize, subColor)
    end

    -- Center hub status
    local hubTitle = hasUnits and string.format("FLEET (%d)", #units) or "NO FLEET"
    ---@type string
    local hubSub
    if not hasUnits then
        hubSub = "No combat ships"
    elseif not pointed then
        hubSub = "Cancel"
    elseif pointed == "attack" and not hasTarget then
        hubSub = "Lock target first"
    else
        hubSub = "Release to order"
    end
    local hubSubColor = hovered and C.sub or ((hasUnits and not pointed) and C.muted or C.disabled)
    drawTextCentered(cx, cy - hubTitleOff, hubTitle, "RobotoMedium", labelSize,
        hasUnits and E.alpha(C.text, 0.92) or C.disabled)
    drawTextCentered(cx, cy + hubSubOff, hubSub, "RobotoMedium", subSize, hubSubColor)
end

--- Whether the Fleet Order Wheel is currently open (used to suppress conflicting actions).
---@return boolean
function FleetOrderWheel.isOpen()
    return state.open
end

return FleetOrderWheel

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
local PlayerForces  = require("Modules.Economy.Managers.PlayerForces")
local CameraManager = require("Modules.Cameras.Managers.CameraManager")
local Sfx           = require("Shared.Audio.Sfx")
local UIMouse       = require("Input.UIMouse")

local FleetOrderWheel = {}

local DEG = math.pi / 180
local WHEEL_RADIUS   = 118
local INNER_DEADZONE = 36
local ARC_WIDTH      = 28
local RING_WIDTH     = 2.0

local SECTORS = {
    { id = "attack", label = "ATTACK", sub = "Target",   angle = 0,   color = Color(0.96, 0.44, 0.32, 1.0) },
    { id = "escort", label = "ESCORT", sub = "Follow",   angle = 60,  color = Color(0.25, 0.86, 0.78, 1.0) },
    { id = "patrol", label = "PATROL", sub = "System",   angle = 120, color = Color(0.42, 0.72, 0.98, 1.0) },
    { id = "guard",  label = "GUARD",  sub = "Base",     angle = 180, color = Color(0.95, 0.78, 0.36, 1.0) },
    { id = "hold",   label = "HOLD",   sub = "Position", angle = 240, color = Color(0.76, 0.80, 0.86, 1.0) },
    { id = "resume", label = "RESUME", sub = "Orders",   angle = 300, color = Color(0.44, 0.88, 0.56, 1.0) },
}

local state = {
    open = false,
    cx = 0,
    cy = 0,
    hovered = nil,
    prevHovered = nil,
}

local function hudScale()
    return math.max(0.75, math.min(1.3, Window:height() / 1080)) * (GameState.ui.hudScale or 1.0)
end

local function col(rgb, a)
    return Color.from(rgb, math.max(0, math.min(1, a or 1)))
end

---@param game Meridian|nil
---@return boolean
local function canOpen(game)
    if not game or game.docked or game.drawerTab then return false end
    if GameState.paused then return false end
    local cam = CameraManager:getActiveCameraName()
    if cam == "rts" or cam == "photo" then return false end
    return game.playerShip ~= nil and game.playerShip:isValid()
end

--- Collect live combat units belonging to the player in the current system.
---@param game Meridian
---@return { unit: PlayerUnit, record: NpcRecord|nil }[] entries
local function combatUnitsInSystem(game)
    local sysId = game.currentSystemId or 1
    local units = PlayerForces:inSystem(sysId)
    ---@type { unit: PlayerUnit, record: NpcRecord|nil }[]
    local out = {}
    for _, u in ipairs(units) do
        if PlayerForces.isCombat(u.kind) then
            local rec = game.forceRecords and game.forceRecords[u.id] --[[@as NpcRecord|nil]]
            if not rec or (not rec.dead and not rec.removed) then
                out[#out + 1] = { unit = u, record = rec }
            end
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
        if not (targetEntity and targetEntity.isValid and targetEntity:isValid()) then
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
            if entry.record then
                entry.record.holdPosition = nil
                entry.record.combatTarget = nil
            end
            if game.setUnitOrder then
                game:setUnitOrder(entry.unit, orderEnum)
            else
                PlayerForces:setOrder(entry.unit.id, orderEnum)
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
    local estW = #text * size * 0.62 + 12
    local estH = size + 6
    Gui:beginHorizontalContainer()
    Gui:setFixedSize(estW, estH)
    Gui:setPosition(cx - estW * 0.5, cy - estH * 0.5)
    Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
    Gui:text(text, Cache.Font(font, size) --[[@as Font]], color)
    Gui:endContainer()
end

--- Update input and draw the Fleet Order Wheel (called every frame from InGame HUD).
function FleetOrderWheel.render()
    local game = Meridian
    if not game then
        state.open = false
        state.hovered = nil
        state.prevHovered = nil
        return
    end

    local mouse = Input:mouse()
    local down = mouse and mouse:isDown(MouseControl.Middle) or false
    local pos = mouse and mouse:position() or nil
    local mx = pos and pos.x or (Window:width() * 0.5)
    local my = pos and pos.y or (Window:height() * 0.5)

    if down and not state.open then
        if canOpen(game) then
            state.open = true
            state.cx = Window:width() * 0.5
            state.cy = Window:height() * 0.5
            state.hovered = nil
            state.prevHovered = nil
            if Sfx and Sfx.play then Sfx.play("ui_hover", 0.45) end
        end
    elseif not down and state.open then
        local chosen = state.hovered
        state.open = false
        state.hovered = nil
        state.prevHovered = nil
        if chosen then
            executeOrder(game, chosen)
        end
        return
    end

    if not state.open then return end
    if not canOpen(game) then
        state.open = false
        state.hovered = nil
        state.prevHovered = nil
        return
    end
    UIMouse.claim()

    local s = hudScale()
    local cx, cy = state.cx, state.cy
    local dx, dy = mx - cx, my - cy
    local dist = math.sqrt(dx * dx + dy * dy)
    local hovered = nil
    if dist >= INNER_DEADZONE * s then
        -- 0 deg = up (12 o'clock), clockwise positive
        local angDeg = (math.deg(math.atan2(dx, -dy)) + 360) % 360
        local idx = (math.floor(((angDeg + 30) % 360) / 60) % #SECTORS) + 1
        hovered = SECTORS[idx].id
    end
    state.hovered = hovered
    if hovered and hovered ~= state.prevHovered then
        if Sfx and Sfx.play then Sfx.play("ui_hover", 0.30) end
    end
    state.prevHovered = hovered

    local units = combatUnitsInSystem(game)
    local outerR = WHEEL_RADIUS * s

    -- Dark translucent backing ring
    Gui:arc(Color(0.03, 0.05, 0.08, 0.72), (ARC_WIDTH + 12) * s, 0, 360)
    Gui:setFixedSize(2 * outerR, 2 * outerR)
    Gui:setPosition(cx - outerR, cy - outerR)

    -- Subtle inner & outer boundary rings
    local innerR = (WHEEL_RADIUS - ARC_WIDTH * 0.5 - 6) * s
    Gui:arc(Color(0.65, 0.76, 0.85, 0.28), RING_WIDTH * s, 0, 360)
    Gui:setFixedSize(2 * innerR, 2 * innerR)
    Gui:setPosition(cx - innerR, cy - innerR)

    -- 6 sector wedges
    for _, sec in ipairs(SECTORS) do
        local isHot = (hovered == sec.id)
        local startDeg = (sec.angle - 27 + 360) % 360
        local sweepDeg = 54
        local alpha = isHot and 0.82 or 0.20
        local width = (isHot and (ARC_WIDTH + 5) or ARC_WIDTH) * s
        Gui:arc(col(sec.color, alpha), width, startDeg, sweepDeg)
        Gui:setFixedSize(2 * outerR, 2 * outerR)
        Gui:setPosition(cx - outerR, cy - outerR)

        -- Sector label positioned along sector midpoint
        local rad = sec.angle * DEG
        local lx = cx + math.sin(rad) * outerR
        local ly = cy - math.cos(rad) * outerR
        local txtAlpha = isHot and 1.0 or 0.78
        drawTextCentered(lx, ly - 5 * s, sec.label, "RobotoMedium", math.floor(13 * s),
            isHot and Color(1, 1, 1, 1) or col(sec.color, txtAlpha))
        drawTextCentered(lx, ly + 9 * s, sec.sub, "RobotoMedium", math.floor(11 * s),
            Color(0.75, 0.82, 0.88, isHot and 0.95 or 0.58))
    end

    -- Center hub status
    local hubTitle = #units > 0 and string.format("FLEET (%d)", #units) or "NO FLEET"
    local hubSub = hovered and "Release to order" or "Cancel"
    drawTextCentered(cx, cy - 7 * s, hubTitle, "RobotoMedium", math.floor(13 * s),
        Color(0.88, 0.93, 0.96, 0.92))
    drawTextCentered(cx, cy + 9 * s, hubSub, "RobotoMedium", math.floor(11 * s),
        Color(0.55, 0.65, 0.72, 0.82))
end

--- Whether the Fleet Order Wheel is currently open (used to suppress conflicting actions).
---@return boolean
function FleetOrderWheel.isOpen()
    return state.open
end

return FleetOrderWheel

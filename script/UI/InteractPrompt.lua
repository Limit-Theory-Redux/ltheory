--- The one thing the interact key (F) does now -- dock, undock, jump through
--- a gate, enter an unstable anomaly -- pinned in the view under the thing
--- it is done to: the key in a keycap box, then what it does, and a second
--- line where there is more to say (the destination's danger, a refusal).
---
--- What is held rather than tapped (a jump) has a ring round its key that
--- fills while F is down.
---
--- Off the screen or behind the camera, the prompt sits low in the middle of
--- the view instead, so it is never lost.
---
--- Drawn by Meridian's HUD (SensorsAndHud), in window pixels; what F does is
--- `Meridian:interaction()`.
local DrawEx = require("UI.DrawEx")
local CameraManager = require("Modules.Cameras.Managers.CameraManager")
local PhysicsComponents = require("Modules.Physics.Components")

---@class InteractPrompt
local InteractPrompt = {}

local FONT = "RobotoMedium"
local MONO = "FiraMonoMedium"
local TEXT = { 0.89, 0.91, 0.93 }
local DIM = { 0.58, 0.62, 0.67 }
local CAP_EDGE = { 0.89, 0.91, 0.93 }
local CAP_FILL = { 0.03, 0.04, 0.055 }
local RING = { 0.25, 0.82, 0.75 }

---@param size number
---@param s number
---@return integer
local function px(size, s) return math.max(9, math.floor(size * s + 0.5)) end

---@param font string
---@param text string
---@param size integer
---@return number
local function measure(font, text, size) return Cache.Font(font, size):getSize(text).z end

--- Where a world position is on the screen, or nil when behind the camera
--- or off it.
---@param p Position|NpcPoint
---@param w number
---@param h number
---@return number|nil, number|nil
local function project(p, w, h)
    local camEntity = CameraManager:getActiveCameraEntity()
    local camTransform = camEntity and camEntity:get(PhysicsComponents.Transform)
    if not camTransform then return nil, nil end
    local cam = camTransform:getPos()
    local rot = CameraManager:getViewRot()
    local fwd, rt, up = rot:getForward(), rot:getRight(), rot:getUp()
    local rx, ry, rz = p.x - cam.x, p.y - cam.y, p.z - cam.z
    local depth = rx * fwd.x + ry * fwd.y + rz * fwd.z
    if depth <= 0 then return nil, nil end
    local tanHalf = math.tan(math.rad(CameraManager:getFov()) / 2)
    local k = (h / 2) / (depth * tanHalf)
    local x = w / 2 + (rx * rt.x + ry * rt.y + rz * rt.z) * k
    local y = h / 2 - (rx * up.x + ry * up.y + rz * up.z) * k
    if x < 0 or x > w or y < 0 or y > h then return nil, nil end
    return x, y
end

--- A key in a box, its left edge at `x`, centred on `y`; its width back.
---@param key string
---@param x number
---@param y number
---@param s number
---@param alpha number
---@return number
function InteractPrompt.keycap(key, x, y, s, alpha)
    local size = px(12, s)
    local capH = math.floor(20 * s + 0.5)
    local capW = math.max(capH, math.floor(measure(MONO, key, size) + 12 * s + 0.5))
    local top = math.floor(y - capH / 2 + 0.5)
    DrawEx.SimpleRect(x, top, capW, capH, Color(CAP_FILL[1], CAP_FILL[2], CAP_FILL[3], 0.72 * alpha))
    DrawEx.SimpleBorder(1, x, top, capW, capH, Color(CAP_EDGE[1], CAP_EDGE[2], CAP_EDGE[3], 0.55 * alpha))
    -- The key's bottom edge a little heavier, as a cap has
    DrawEx.SimpleRect(x + 1, top + capH - 2, capW - 2, 1, Color(CAP_EDGE[1], CAP_EDGE[2], CAP_EDGE[3], 0.25 * alpha))
    DrawEx.TextAlpha(MONO, key, size, x, top, capW, capH, TEXT[1], TEXT[2], TEXT[3], 0.95 * alpha, 0.5, 0.5)
    return capW
end

--- Draw the prompt for what F does now, if anything.
---@param game Meridian
---@param w number window width, pixels
---@param h number window height
function InteractPrompt.draw(game, w, h)
    local it = game:interaction()
    if not it then return end
    local s = h / 1080
    local x, y = nil, nil
    if it.position then x, y = project(it.position, w, h) end
    local pinned = x ~= nil
    if not pinned then
        -- Not in view: low in the middle of the screen
        x, y = w / 2, h * 0.84
    else
        -- Under the thing's own marker (its icon, name and distance)
        y = y + 34 * s
    end

    local alpha = (it.enabled == false and it.kind ~= "spooling") and 0.6 or 1
    local labelSize, subSize = px(14, s), px(12, s)
    local gap = 8 * s
    local capW = math.max(math.floor(20 * s + 0.5), math.floor(measure(MONO, it.key, px(12, s)) + 12 * s + 0.5))
    local labelW = measure(FONT, it.label, labelSize)
    local subW = it.sub and measure(FONT, it.sub, subSize) or 0
    local sub2W = it.sub2 and measure(FONT, it.sub2, subSize) or 0
    local total = capW + gap + math.max(labelW, subW, sub2W)
    local left = math.floor(x - total / 2 + 0.5)
    local lineH = 20 * s

    -- A soft dark wash behind, so it reads over a bright planet
    local rows = 1 + (it.sub and 1 or 0) + (it.sub2 and 1 or 0)
    DrawEx.SimpleRect(left - 8 * s, y - lineH / 2 - 5 * s, total + 16 * s, rows * lineH + 10 * s,
        Color(0.02, 0.03, 0.04, 0.35 * alpha))

    InteractPrompt.keycap(it.key, left, y, s, alpha)
    if it.hold then
        -- the hold ring round the key: its track, and how far F is held,
        -- growing from the top both ways
        local r = math.max(capW, 20 * s) * 0.5 + 6 * s
        local mx = left + capW / 2
        DrawEx.Wedge(mx, y, r - 1.5 * s, r, 0.25, 1.0, Color(1, 1, 1, 1), 0.10 * alpha)
        local held = (game.interactHold or 0) / Config.ui.general.holdToConfirm
        if held > 0 then
            DrawEx.Wedge(mx, y, r - 2 * s, r, 0.25, math.min(1, held), Color(RING[1], RING[2], RING[3], 1), 0.9 * alpha)
        end
    end
    local tx = left + capW + gap
    local c = (it.enabled == false and it.kind ~= "spooling") and DIM or TEXT
    DrawEx.TextAlpha(FONT, it.label, labelSize, tx, y - lineH / 2, labelW + 4, lineH,
        c[1], c[2], c[3], 0.95 * alpha, 0, 0.5)
    if it.sub then
        local sc = it.subColor or DIM
        DrawEx.TextAlpha(FONT, it.sub, subSize, tx, y + lineH / 2 - 2 * s, subW + 4, lineH,
            sc[1], sc[2], sc[3], 0.9 * alpha, 0, 0.5)
    end
    if it.sub2 then
        local sc = it.sub2Color or DIM
        local row = it.sub and 2 or 1
        DrawEx.TextAlpha(FONT, it.sub2, subSize, tx, y + (row - 0.5) * lineH - 2 * s, sub2W + 4, lineH,
            sc[1], sc[2], sc[3], 0.9 * alpha, 0, 0.5)
    end
end

return InteractPrompt

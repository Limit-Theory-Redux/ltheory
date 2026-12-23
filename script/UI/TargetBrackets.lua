--- The targeting reticles: a square of corner brackets round every target
--- the player has locked (the target list: up to as many as the ship's
--- targeting allows, `Meridian:maxTargets`), at any range -- a lock is the
--- ship's own fix on it, so the reticle never waits for the sensors to hear
--- it. In the middle of a ship's square its icon, large and red; its name
--- over the square and its distance under it. The active target's square is
--- bright, the others' dimmer. A rock's square has no icon: its marker
--- (UI/InteractMarkers) is in it already.
---
--- A locked thing carries nothing else on it: the world's labels, the sensor
--- HUD's icons and the radial guides all leave it to its reticle
--- (`TargetBrackets.covers`).
---
--- A new lock closes in: its square starts wide and faint and tightens
--- onto the target over `LOCK_TIME`.
---
--- Drawn by Meridian under the UI, in window pixels.
local PoiIcons = require("UI.PoiIcons")
local DrawEx = require("UI.DrawEx")
local BountyBadge = require("UI.BountyBadge")
local CameraManager = require("Modules.Cameras.Managers.CameraManager")
local PhysicsComponents = require("Modules.Physics.Components")
local UniverseScaleConfig = require("Config.Gen.UniverseScaleConfig")
local EdgeStyle = require("UI.HmGui.Styles.EdgeStyle")

---@class (exact) TargetBrackets
---@field covers fun(entity: Entity|nil): boolean
---@field framed fun(entity: Entity|nil): boolean
---@field update fun(game: Meridian)
---@field draw fun(game: Meridian, w: number, h: number)
local TargetBrackets = {}

-- Sizes in 1080p pixels
local HALF = 30          -- the square's half side at least
local ARM = 11           -- each corner's arm
local ICON_R = 17        -- the ship icon, centre to edge
local MARGIN = 20        -- how far inside the window's edge a square still counts as on screen
local FONT = "RobotoMedium"
local DIST_FONT = "FiraMono"
local LOCK_TIME = 0.4    -- seconds a new lock's square takes to close in
local LOCK_SPREAD = 1.8  -- how much wider than its rest it starts
local RED = { 1.0, 0.27, 0.22 }
local PALE = { 0.75, 0.88, 1.0 }
local TAG_TEAL = { 0.34, 0.89, 0.78 }
local TAG_GOLD = { 0.96, 0.78, 0.33 }
local TAG_RED  = { 0.96, 0.36, 0.36 }

-- The entities locked this frame, by id (as text)
---@type table<string, boolean>
local locked = {}
-- Of those, the ones whose square is on screen this frame
---@type table<string, boolean>
local framed = {}
-- When each was locked (seconds on `clock`)
---@type table<string, number>
local lockedAt = {}
local clock = TimeStamp.Now()

---@param entity Entity
---@return string
local function key(entity) return tostring(entity.id) end

--- Whether `entity` is locked, so its reticle marks it.
---@param entity Entity|nil
---@return boolean
function TargetBrackets.covers(entity)
    return entity ~= nil and locked[key(entity)] == true
end

--- Whether `entity`'s reticle is on screen this frame.
---@param entity Entity|nil
---@return boolean
function TargetBrackets.framed(entity)
    return entity ~= nil and framed[key(entity)] == true
end

--- Note what is locked (call every frame, before anything asks `covers`).
---@param game Meridian
function TargetBrackets.update(game)
    locked = {}
    if game.docked or game.jump then
        lockedAt = {}
        return
    end
    local now = clock:getElapsed()
    ---@type table<string, number>
    local since = {}
    for _, t in ipairs(game:targetList()) do
        if t.entity:isValid() then
            local k = key(t.entity)
            locked[k] = true
            since[k] = lockedAt[k] or now
        end
    end
    lockedAt = since
end

---@param entity Entity
---@return Position|nil pos, number radius
local function place(entity)
    local rb = entity:get(PhysicsComponents.RigidBody)
    local body = rb and rb:getRigidBody()
    if body then return body:getPos(), body:getBoundingRadius() end
    local tf = entity:get(PhysicsComponents.Transform)
    return tf and tf:getPos() or nil, 0
end

---@param x0 number
---@param y0 number
---@param x1 number
---@param y1 number
---@param c number[]
---@param a number
---@param width number
local function line(x0, y0, x1, y1, c, a, width)
    DrawEx.SimpleLine(x0, y0, x1, y1, Color(c[1], c[2], c[3], a), width)
end

--- Best enabled weapon mount telemetry for the active combat target.
---@param game Meridian
---@return WeaponMountStatus|nil
local function bestMountTelemetry(game)
    if not game.weaponMounts then return nil end
    local mounts = game:weaponMounts()
    if not mounts or #mounts == 0 then return nil end
    local best = nil
    for _, m in ipairs(mounts) do
        if m.enabled ~= false and m.hitPct ~= nil and m.lockTag ~= nil then
            if not best or m.hitPct > best.hitPct then
                best = m
            end
        end
    end
    return best
end

---@param tag string
---@return UIRgbColor
local function tagColor(tag)
    if tag == "LOCK" then return TAG_TEAL end
    if tag == "FALLOFF" or tag == "TRACKING" then return TAG_GOLD end
    return TAG_RED
end

--- Draw the reticles.
---@param game Meridian
---@param w number window width
---@param h number window height
function TargetBrackets.draw(game, w, h)
    framed = {}
    if game.docked or game.jump or game.playerDead then return end
    local list = game:targetList()
    if #list == 0 then return end
    local here = game:shipPosition()
    local camEntity = CameraManager:getActiveCameraEntity()
    local camTransform = camEntity and camEntity:get(PhysicsComponents.Transform)
    if not here or not camTransform then return end
    local cam = camTransform:getPos()
    local rot = CameraManager:getViewRot()
    local fwd, rt, up = rot:getForward(), rot:getRight(), rot:getUp()
    local tanHalf = math.tan(math.rad(CameraManager:getFov()) / 2)
    local cx, cy = w / 2, h / 2
    local s = EdgeStyle.hudScale()
    local activeTelemetry = nil
    local telemetryChecked = false

    for _, t in ipairs(list) do
        local entity = t.entity
        local p, radius = nil, 0
        if entity:isValid() then p, radius = place(entity) end
        if p then
            local rx, ry, rz = p.x - cam.x, p.y - cam.y, p.z - cam.z
            local depth = rx * fwd.x + ry * fwd.y + rz * fwd.z
            if depth > 0 then
                local k = cy / (depth * tanHalf) -- pixels per game unit there
                local px = cx + (rx * rt.x + ry * rt.y + rz * rt.z) * k
                local py = cy - (rx * up.x + ry * up.y + rz * up.z) * k
                local edge = MARGIN * s
                if px > edge and px < w - edge and py > edge and py < h - edge then
                    framed[key(entity)] = true
                    local active = game:isActiveTarget(t)
                    -- closing in: eased out over LOCK_TIME from wide and faint
                    local u = math.min(1, (clock:getElapsed() - (lockedAt[key(entity)] or 0)) / LOCK_TIME)
                    local close = 1 - (1 - u) * (1 - u) * (1 - u)
                    local a = (active and 0.95 or 0.6) * (0.3 + 0.7 * close)
                    local width = (active and 1.8 or 1.3) * s
                    local half = math.max(HALF * s, radius * k + 8 * s) * (1 + LOCK_SPREAD * (1 - close))
                    local arm = ARM * s
                    for _, sgn in ipairs({ { -1, -1 }, { 1, -1 }, { 1, 1 }, { -1, 1 } }) do
                        local ex, ey = px + sgn[1] * half, py + sgn[2] * half
                        line(ex, ey, ex, ey - sgn[2] * arm, PALE, a, width)
                        line(ex, ey, ex - sgn[1] * arm, ey, PALE, a, width)
                    end
                    if t.kind ~= "rock" then
                        PoiIcons.draw(PoiIcons.shipKind(entity), px, py, ICON_R * s, RED, active and 1 or 0.8)
                    end
                    local nameSize = EdgeStyle.screenFontSize(EdgeStyle.type.label, s)
                    local distSize = EdgeStyle.screenFontSize(EdgeStyle.type.mono, s)
                    local tw = 400 * s
                    if t.kind ~= "rock" then
                        -- its name over the square, after the bounty badge when there is one on it
                        local name = t.name or "Target"
                        local nameH = math.max(nameSize + 4, 14 * s)
                        local ny = py - half - nameH * 0.5 - 4 * s
                        local badge = BountyBadge.of(entity)
                        local nx = px
                        if badge then
                            local r = 7 * s
                            local nameW = Cache.Font(FONT, nameSize):getSize(name).z
                            BountyBadge.draw(px - (nameW + 2 * r + 4 * s) / 2 + r, ny, r, badge, a)
                            nx = px + r + 2 * s
                        end
                        DrawEx.TextAlpha(FONT, name, nameSize, nx - tw / 2, ny - nameH * 0.5, tw, nameH,
                            PALE[1], PALE[2], PALE[3], a, 0.5, 0.5)
                    end
                    local dx, dy, dz = p.x - here.x, p.y - here.y, p.z - here.z
                    local d = math.max(0, math.sqrt(dx * dx + dy * dy + dz * dz) - radius)
                    local distStr = UniverseScaleConfig:formatDistance(d)
                    local rowY = py + half + 4 * s
                    local tagSize = EdgeStyle.screenFontSize(EdgeStyle.type.mono, s)
                    local rowH = math.max(math.max(distSize, tagSize) + 6, 16 * s)

                    if active and t.kind ~= "rock" then
                        if not telemetryChecked then
                            activeTelemetry = bestMountTelemetry(game)
                            telemetryChecked = true
                        end
                    end

                    local tag = activeTelemetry and activeTelemetry.lockTag
                    local hitPct = activeTelemetry and activeTelemetry.hitPct
                    if active and t.kind ~= "rock" and tag and hitPct then
                        local badgeStr = tag == "OUT" and "OUT"
                            or string.format("%d%% %s", hitPct, tag)
                        local tc = tagColor(tag)
                        local distW = Cache.Font(DIST_FONT, distSize):getSize(distStr).z
                        local badgeTextW = Cache.Font(DIST_FONT, tagSize):getSize(badgeStr).z
                        local padX = math.max(5, math.floor(5 * s + 0.5))
                        local pillW = badgeTextW + padX * 2
                        local pillH = rowH
                        local gap = 6 * s
                        local totalW = distW + gap + pillW
                        local leftX = px - totalW * 0.5

                        DrawEx.TextAlpha(DIST_FONT, distStr, distSize, leftX, rowY, distW, rowH,
                            PALE[1], PALE[2], PALE[3], a * 0.90, 0.0, 0.5)

                        local pillX = leftX + distW + gap
                        DrawEx.SimpleRect(pillX, rowY, pillW, pillH,
                            Color(0.03, 0.05, 0.09, 0.80 * a))
                        DrawEx.SimpleBorder(math.max(1, s), pillX, rowY, pillW, pillH,
                            Color(tc[1], tc[2], tc[3], 0.78 * a))
                        DrawEx.TextAlpha(DIST_FONT, badgeStr, tagSize, pillX, rowY, pillW, pillH,
                            tc[1], tc[2], tc[3], a, 0.5, 0.5)
                    else
                        DrawEx.TextAlpha(DIST_FONT, distStr, distSize, px - tw / 2, rowY,
                            tw, rowH, PALE[1], PALE[2], PALE[3], a * 0.85, 0.5, 0.5)
                    end
                end
            end
        end
    end
end

return TargetBrackets

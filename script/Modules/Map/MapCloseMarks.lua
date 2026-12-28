local DrawEx = require("UI.DrawEx")
local AssetsRenderSystem = require("Modules.UI.Systems.AssetsRenderSystem")
local ConstructComponents = require("Modules.Constructs.Components")
local CoreComponents = require("Modules.Core.Components")
local Registry = require("Core.ECS.Registry")
local PlayerFleet = require("Modules.Player.Managers.PlayerFleet")
local MapStyle = require("Modules.Map.MapStyle")
local HudFeeds = require("Modules.UI.HudFeeds")

-- What the close look of the tactical camera (`MapClose`) draws on the screen: over each ship in view a bar for its
-- shield, one for its hull under it, and its wing's number beside them, corners round the ships picked, red diamonds
-- on hostile ships still too small to see, radio waves on both sides of a ship that only another ship of the player's
-- tells of (as on the HUD), and the distances of the rings. Only the ships `MapView:closeMarks` found
-- in view are looked at.

local MapCloseMarks = {}

local C, F = MapStyle.Color, MapStyle.Font
-- A hull this large on the screen, pixels in radius, is seen for itself.
local SEEN_FROM, SEEN = 7, 14
-- How small the marks over a ship get in a crowd at least.
local LEAST = 0.45
-- Half the angle a radio wave spans, and the strokes of half a one.
local WAVE, WAVE_STEPS = math.rad(38), 3

---Corners round a square of half size `r`.
local function corners(x, y, r, ink, width)
    local len = math.min(r * 0.35, 16 * MapStyle.scale)
    for sx = -1, 1, 2 do
        for sy = -1, 1, 2 do
            local px, py = x + sx * r, y + sy * r
            DrawEx.SimpleLine(px, py, px - sx * len, py, ink, width)
            DrawEx.SimpleLine(px, py, px, py - sy * len, ink, width)
        end
    end
end

---@param x number
---@param y number
---@param r number
local function diamond(x, y, r, ink, width)
    DrawEx.SimpleLine(x, y - r, x + r, y, ink, width)
    DrawEx.SimpleLine(x + r, y, x, y + r, ink, width)
    DrawEx.SimpleLine(x, y + r, x - r, y, ink, width)
    DrawEx.SimpleLine(x - r, y, x, y - r, ink, width)
end

---Radio waves on both sides of a place, `r` out.
local function waves(x, y, r, ink, width)
    for side = -1, 1, 2 do
        local px, py
        for i = -WAVE_STEPS, WAVE_STEPS do
            local a = i / WAVE_STEPS * WAVE
            local qx, qy = x + side * r * math.cos(a), y + r * math.sin(a)
            if px then DrawEx.SimpleLine(px, py, qx, qy, ink, width) end
            px, py = qx, qy
        end
    end
end

---The things in the player's sensor picture that another ship of theirs tells of, by their entity's id.
---@return table<integer, boolean>
local function sharedNow()
    local shared, picture = {}, HudFeeds.sensor
    for _, c in ipairs(picture and picture.objects or {}) do
        if c.shared then shared[c.object.entity.id] = true end
    end
    return shared
end

---The share of a ship's hull that is left, or nil for one without.
---@param entity Entity
---@return number|nil
local function hullOf(entity)
    local health = Registry:hasEntity(entity) and entity:get(CoreComponents.Health)
    local most = health and health:getMaxHealth() or 0
    return most > 0 and Math.Clamp(health:getCurrentHealth() / most, 0, 1) or nil
end

---The share of a ship's shield that is left, or nil for one without.
---@param entity Entity
---@return number|nil
local function shieldOf(entity)
    local defense = Registry:hasEntity(entity) and entity:get(ConstructComponents.Defense)
    local most = defense and defense:getMaxShield() or 0
    return most > 0 and Math.Clamp(defense:getCurrentShield() / most, 0, 1) or nil
end

---A bar `w` by `h`, filled to `share`.
local function bar(x, y, w, h, share, color, alpha)
    DrawEx.SimpleRect(x - 1, y - 1, w + 2, h + 2, MapStyle.color(C.Void, 0.7 * alpha))
    DrawEx.SimpleRect(x, y, w * share, h, MapStyle.color(color, alpha))
end

---The shapes round a ship at x, y, `px` large on the screen: what tells it apart from the others.
---@param shared table<integer, boolean> as `sharedNow` gives it
---@return number r how far out the marks round it are
local function signs(e, x, y, px, tight, shared, color)
    local a, k = e.closeFade, MapStyle.scale
    local r = math.max(px, 9 * k * tight)
    if e.side == "hostile" then
        local far = a * (1 - Math.Clamp((px - SEEN_FROM) / (SEEN - SEEN_FROM), 0, 1))
        if far > 0.01 then diamond(x, y, 7 * k * tight, MapStyle.color(color, far), 1.6) end
    end
    if e.own then
        if PlayerFleet:isPicked(e.entity) then corners(x, y, r + 5 * k, MapStyle.color(color, a), 1.6) end
    elseif shared[e.entity.id] then
        waves(x, y, r + 4 * k, MapStyle.color(color, a), 1.6)
    end
    return r
end

---Draws the look's marks on the screen.
---@param view MapView
function MapCloseMarks.draw(view)
    local shown = view:closeShown()
    if view:closeAlpha() <= 0.01 then return end
    local cam, k = view.camera, MapStyle.scale
    -- Many ships in view: what stands over the small ones is smaller.
    local tight, shared = math.max(LEAST, shown.crowd or 1), sharedNow()
    for i = 1, shown.shipCount do
        local e = shown.ships[i]
        local x, y, depth = cam:project(e.mx or 0, e.my or 0, e.mz or 0)
        if e.mx and x and e.kind ~= "station" then
            local a, color = e.closeFade, view.SIDES[e.side]
            local px = cam:pixels(e.radius * view.sysScale, depth)
            local r = signs(e, x, y, px, tight, shared, color)
            -- The bars: those of every ship of the player and against them, others' once they are hit.
            local hull, shield = hullOf(e.entity), shieldOf(e.entity)
            local top = y - r - (4 + 8 * tight) * k
            local bw = Math.Clamp(px * 2, 26 * k * tight, 240 * k)
            if e.side ~= "other" or (hull or 1) < 1 or (shield or 1) < 1 then
                local bh = math.max(2, 3 * k * tight)
                if hull then bar(x - bw * 0.5, top, bw, bh, hull, AssetsRenderSystem.hullColor(hull), a) end
                if shield then bar(x - bw * 0.5, top - bh - 2, bw, bh, shield, C.Holo, a) end
            end
            if e.wingText then
                local s = 15 * k
                local bx, by = x - bw * 0.5 - s - 5 * k, top - s * 0.5
                DrawEx.SimpleRect(bx, by, s, s, MapStyle.color(C.Void, 0.7 * a))
                DrawEx.SimpleBorder(1, bx, by, s, s, MapStyle.color(color, 0.8 * a))
                MapStyle.text(e.wingText, 11, bx, by, s, s, color, a, F.Number, 0.5)
            end
        end
    end
    -- Each ring's distance, where it is farthest to the right.
    local p, spans = shown.centre, view.sysScale
    local cx, cy, cz = view:toMap(p)
    for i = 1, shown.ringCount do
        local ring = shown.rings[i]
        local r = ring.radius * spans
        local x, y = cam:project(cx + cam.rx * r, cy, cz + cam.rz * r)
        if x then
            MapStyle.text(ring.text, 11, x + 5 * k, y - 8 * k, 80 * k, 16 * k, view.SIDES.own, 0.85 * ring.fade, F.Number)
        end
    end
end

return MapCloseMarks

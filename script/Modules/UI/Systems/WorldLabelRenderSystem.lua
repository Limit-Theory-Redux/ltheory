local PhysicsComponents   = require("Modules.Physics.Components")
local CameraManager       = require("Modules.Cameras.Managers.CameraManager")
local UniverseScaleConfig = require("Config.Gen.UniverseScaleConfig")
local DrawEx              = require("UI.DrawEx")
local ScreenProjection    = require("Shared.Helpers.ScreenProjection")
local DiscoveryThings     = require("Modules.Discovery.Managers.DiscoveryThings")
local SubscriberProfile   = require("Shared.Tools.SubscriberProfile")

-- A label this far outside the window is still drawn, so one that straddles the edge doesn't pop.
local LABEL_MARGIN_PX = 100
-- Two labels closer than this on screen overlap: only the nearer one is drawn.
local OVERLAP_X_PX, OVERLAP_Y_PX = 110, 14

-- Reused each frame: the projector, and the labels on screen (`shownCount` of `shown` in use, each
-- entry kept for the next frame, so a frame with hundreds of ships in view makes no tables).
local labelProjector = {}
local shown = {}
-- The labels drawn this frame by screen cell (`OVERLAP_X_PX` by `OVERLAP_Y_PX`): a label can only
-- overlap one in its own cell or the eight round it. The cells used are listed to empty them after.
local cells, usedCells = {}, {}
local function cellKey(cx, cy) return cx * 65536 + cy end

local function byDistance(a, b) return a.dist < b.dist end
local NONE = {}

---What an entry's label says: what the player knows of it, which is nothing (nil: no label), its kind,
---or its name (`DiscoveryThings`).
---@param entry table
---@return string|nil
local function labelOf(entry)
    local name = entry.ownName and DiscoveryThings.ownName(entry.entity) or entry.label
    return DiscoveryThings.shownName(entry.entity, name)
end

--- WorldLabelRenderSystem — projects 3D entity labels onto the screen.
---@class WorldLabelRenderSystem
local WorldLabelRenderSystem = {}

--- Draw labels for a list of labeled entities
---@param labeledEntities table Array of { entity, label, isMoon, parentPos, visible, ownName }; `visible`, a
---function, hides the label while it returns false; with `ownName` the entity's own name, which may
---change, goes before `label`
---@param moonDistThreshold number|nil Max camera distance to parent for moon labels (default 100000)
---@param reserved table[]|nil Screen rectangles {x, y, w, h} other things show text in (the HUD's
---overlay): a label that would fall in one is left out
function WorldLabelRenderSystem:draw(labeledEntities, moonDistThreshold, reserved)
    if not labeledEntities then return end
    moonDistThreshold = moonDistThreshold or 100000

    local camEntity = CameraManager:getActiveCameraEntity()
    if not camEntity then return end
    local camTransform = camEntity:get(PhysicsComponents.Transform)
    if not camTransform then return end
    local camPos = camTransform:getPos()

    local projector = ScreenProjection.active(labelProjector)
    local n = 0
    local t0 = Engine:getTime()

    -- The cheap tests first (where it is on screen), then whether it is shown and what it is called.
    for _, entry in ipairs(labeledEntities) do
        -- Hide moon labels unless camera is near the parent planet
        if entry.isMoon and entry.parentPos then
            local dx = camPos.x - entry.parentPos.x
            local dy = camPos.y - entry.parentPos.y
            local dz = camPos.z - entry.parentPos.z
            local distToParent = math.sqrt(dx * dx + dy * dy + dz * dz)
            if distToParent > moonDistThreshold then goto next_label end
        end

        local entity = entry.entity
        local transform = entity:get(PhysicsComponents.Transform)
        if not transform then goto next_label end
        local pos = transform:getPos()

        local dx, dy, dz = pos.x - camPos.x, pos.y - camPos.y, pos.z - camPos.z

        -- nil when the point is behind the camera
        local px, py = ScreenProjection.relativeToScreen(projector, dx, dy, dz)
        if not px or not ScreenProjection.inViewport(projector, px, py, LABEL_MARGIN_PX) then goto next_label end

        if entry.visible and not entry.visible() then goto next_label end
        local label = labelOf(entry)
        if not label then goto next_label end

        n = n + 1
        local item = shown[n]
        if not item then
            item = {}
            shown[n] = item
        end
        item.label, item.x, item.y = label, px, py
        item.dist = math.sqrt(dx * dx + dy * dy + dz * dz)

        ::next_label::
    end
    for i = n + 1, #shown do shown[i] = nil end

    -- Nearest first; a label that would cover one already drawn is left out (ships at one station,
    -- miners in one field), so what is drawn stays readable. Only a drawn label's text is made.
    SubscriberProfile:mark("labels: project", t0)
    t0 = Engine:getTime()
    table.sort(shown, byDistance)
    local nUsed = 0
    for _, item in ipairs(shown) do
        local free = true
        -- The label's box (as drawn below), clear of the reserved rectangles.
        local lx, ly, lw, lh = item.x - 50, item.y - 8, 200, 16
        for _, r in ipairs(reserved or NONE) do
            if lx < r.x + r.w and lx + lw > r.x and ly < r.y + r.h and ly + lh > r.y then free = false break end
        end
        local cx, cy = math.floor(item.x / OVERLAP_X_PX), math.floor(item.y / OVERLAP_Y_PX)
        if free then
            for ix = cx - 1, cx + 1 do
                for iy = cy - 1, cy + 1 do
                    local cell = cells[cellKey(ix, iy)]
                    if cell then
                        for k = 1, cell.n do
                            local other = cell[k]
                            if math.abs(item.x - other.x) < OVERLAP_X_PX
                                and math.abs(item.y - other.y) < OVERLAP_Y_PX then
                                free = false
                                break
                            end
                        end
                    end
                    if not free then break end
                end
                if not free then break end
            end
        end
        if free then
            local key = cellKey(cx, cy)
            local cell = cells[key]
            if not cell then
                cell = { n = 0 }
                cells[key] = cell
            end
            if cell.n == 0 then
                nUsed = nUsed + 1
                usedCells[nUsed] = cell
            end
            cell.n = cell.n + 1
            cell[cell.n] = item
            local text = item.label .. " [" .. UniverseScaleConfig:formatDistance(item.dist) .. "]"
            DrawEx.TextAdditive('Unageo-Medium', text, 12, item.x - 50, item.y - 8, 200, 16,
                1.0, 1.0, 0.5, 0.9, 0.5, 0.5)
        end
    end
    for k = 1, nUsed do
        local cell = usedCells[k]
        for i = 1, cell.n do cell[i] = nil end
        cell.n = 0
        usedCells[k] = nil
    end
    SubscriberProfile:mark("labels: place and draw", t0)
end

--- Draw labels for nearby asteroids from belt components
---@param beltEntities table Array of entities with AsteroidBeltDataComponent
---@param maxDist number|nil Maximum distance to show labels (default 500000)
function WorldLabelRenderSystem:drawAsteroidMarkers(beltEntities, maxDist)
    if not beltEntities then return end
    maxDist = maxDist or 500000

    local camEntity = CameraManager:getActiveCameraEntity()
    if not camEntity then return end
    local camTransform = camEntity:get(PhysicsComponents.Transform)
    if not camTransform then return end
    local camPos = camTransform:getPos()
    local projector = ScreenProjection.active(labelProjector)

    local CelestialComponents = require("Modules.CelestialObjects.Components")

    for _, beltEntity in ipairs(beltEntities) do
        local beltCmp = beltEntity:get(CelestialComponents.AsteroidBeltData)
        if not beltCmp then goto next_belt end

        local asteroids = beltCmp:getAsteroidData()
        for idx, a in ipairs(asteroids) do
            if a.cleared then goto next_asteroid end
            local rx = a.px - camPos.x
            local ry = a.py - camPos.y
            local rz = a.pz - camPos.z
            local dist = math.sqrt(rx*rx + ry*ry + rz*rz)

            if dist > maxDist then goto next_asteroid end

            -- nil when the point is behind the camera
            local px, py = ScreenProjection.relativeToScreen(projector, rx, ry, rz)
            if not px then goto next_asteroid end

            if ScreenProjection.inViewport(projector, px, py, LABEL_MARGIN_PX) then
                local distStr = " [" .. UniverseScaleConfig:formatDistance(dist) .. "]"
                local text = "Asteroid " .. idx .. distStr
                DrawEx.TextAdditive('Unageo-Medium', text, 10, px - 40, py - 6, 200, 14,
                    0.7, 0.5, 0.3, 0.7, 0.5, 0.5)
            end

            ::next_asteroid::
        end
        ::next_belt::
    end
end

return WorldLabelRenderSystem

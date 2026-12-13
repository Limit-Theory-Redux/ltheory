--- Markers in the view on what the player can do something with: salvage
--- wrecks and sites, cargo caches, loot canisters, gas clouds and radiation
--- zones, wormholes, and the nearest few rocks while in a field.
---
--- Each is marked the one way everything in the view is (UI/WorldMarker):
--- its icon on it, its name and distance beside. What to do with it ("3:
--- salvage", "Fly within 8 km to open"...) shows on a line under the name
--- only for the one under the cursor or nearest the crosshair, or one being
--- worked ("Mining...", "Opening 40%"). With the cursor showing (Space held),
--- right-click a marker for the same menu the overview's rows have
--- (OverviewPanel.openMenu).
---
--- What is near comes from the overview's list (SystemOverview.entries,
--- refreshed a few times a second), so the markers and the list agree.
--- Text never overlaps: a marker whose line would land on text already
--- placed (the world's labels, then nearer markers) shows its icon alone.
---
--- Drawn by Meridian's HUD (SensorsAndHud), in window pixels.
local PoiIcons = require("UI.PoiIcons")
local WorldMarker = require("UI.WorldMarker")
local WorldLabelRenderSystem = require("Modules.UI.Systems.WorldLabelRenderSystem")
local UIMouse = require("Input.UIMouse")
local CursorManager = require("Input.CursorManager")
local CameraManager = require("Modules.Cameras.Managers.CameraManager")
local PhysicsComponents = require("Modules.Physics.Components")
local SensorComponents = require("Modules.Sensors.Components")
local SystemOverview = require("Modules.Navigation.Systems.SystemOverview")
local ActionBar = require("Modules.Constructs.Managers.ActionBar")
local PlayerFleet = require("Modules.Constructs.Managers.PlayerFleet")
local ExplorationData = require("Shared.Data.ExplorationData")
local UniverseScaleConfig = require("Config.Gen.UniverseScaleConfig")

---@class InteractMarkers
local InteractMarkers = {}

-- How far away each kind gets a marker (game units: 1 = 10 km)
local NEAR = 12     -- wrecks, caches, canisters
local FAR = 40      -- sites, clouds and zones, wormholes
local MAX_THINGS = 12
local MAX_ROCKS = 6
local ROCK_REACH = 2 -- rocks within this many times the laser's reach

-- How far from its centre the cursor is over a marker at most, 1080p pixels
-- (a big wreck close up: up to this)
local HOVER_MAX = 90

local TEAL = { 0.30, 0.94, 0.86 }
local ROCK = { 0.85, 0.72, 0.55 }
local VIOLET = { 0.68, 0.50, 1.00 }
local GREY = { 0.55, 0.60, 0.65 }

--- The action bar's key for a mount, or nil when it isn't on the bar.
---@param mountId string|nil
---@return integer|nil
local function slotOf(mountId)
    local ship = PlayerFleet:active()
    if not (mountId and ship) then return nil end
    return ActionBar.slotOf(ship, ActionBar.mountRef(mountId))
end

--- "3: salvage", or how to get the tool onto the bar.
---@param mountId string|nil
---@param verb string
---@param tool string
---@return string
local function keyHint(mountId, verb, tool)
    local slot = slotOf(mountId)
    if slot then return string.format("%d: %s", slot, verb) end
    return string.format("Put the %s on the action bar", tool)
end

---@param d number game units
---@return string
local function far(d)
    return UniverseScaleConfig:formatDistance(d)
end

--- What a marker shows under its brackets, and its colour; nil: no marker.
---@param game Meridian
---@param e OverviewEntry
---@return string|nil hint, table|nil color
local function describe(game, e)
    local d = e.distance
    local cache, zone = e.salvageCache, e.resourceZone
    if e.salvageHulk then
        if d > NEAR then return nil end
        local job = game.salvageJob
        if job and job.hulk == e.salvageHulk then return "Salvaging...", TEAL end
        local def, mount = game:salvageMount()
        if not def then return "Needs a Tractor Beam Mk I", TEAL end
        local SalvageSites = require("Modules.Exploration.Managers.SalvageSites")
        if not SalvageSites:hulkInReach(game:shipPosition(), e.salvageHulk, game:fitStat("scanRange", 1)) then
            return "Fly closer to salvage", TEAL
        end
        return keyHint(mount, "salvage", "Tractor Beam Mk I"), TEAL
    elseif cache then
        if d > NEAR then return nil end
        local c = ExplorationData.salvage()
        if (cache.scanProgress or 0) > 0 and d <= c.cacheScanRange then
            return string.format("Opening %d%%", math.min(100, math.floor(cache.scanProgress / c.cacheScanTime * 100))),
                TEAL
        end
        return "Fly within " .. far(c.cacheScanRange) .. " to open", TEAL
    elseif e.lootCanister then
        if d > NEAR then return nil end
        local reach = Config.game.loot.tractorRange
        if d <= reach then return "Drawing in...", TEAL end
        return "Fly within " .. far(reach) .. " to collect", TEAL
    elseif e.salvageSite then
        -- Close in, its wrecks and caches have markers of their own
        if d > FAR or e.salvageSite.streamed then return nil end
        return "Wrecks to salvage", TEAL
    elseif zone then
        if d > FAR then return nil end
        local gas = zone.kind == "gas"
        local color = zone.color or TEAL
        local kind = gas and "scoop" or "collector"
        local tool = gas and "Nebula Siphon" or "Sunwell Collector"
        local def, mount = game:toolMountOfKind(kind)
        if (gas and game.scoopJob and game.scoopJob.zone == zone)
            or (not gas and game.collectorJob and game.collectorJob.zone == zone) then
            return gas and "Scooping..." or "Collecting...", color
        end
        if not def then return "Needs a " .. tool, color end
        if d > 0 then return gas and "Fly inside to scoop" or "Fly inside to collect", color end
        return keyHint(mount, gas and "scoop" or "collect", tool), color
    elseif e.anomaly then
        if d > FAR then return nil end
        return "Fly in, then F to enter", VIOLET
    end
    return nil
end

--- A rock's hint (rocks are picked apart: the nearest few, in a field).
---@param game Meridian
---@param e OverviewEntry
---@param reach number the laser's reach off a rock's surface
---@return string, table
local function describeRock(game, e, reach)
    local job = game.miningJob
    if job and job.rock and SystemOverview.same(job.rock.entity, e.entity) then return "Mining...", ROCK end
    local def, mount = game:miningMount()
    if not def then return "Needs a Mining Laser Mk I", ROCK end
    if e.distance > reach then return "Fly closer to mine", ROCK end
    return keyHint(mount, "mine", "Mining Laser Mk I"), ROCK
end

---@param placed table[] rectangles already holding text { x0, y0, x1, y1 }
---@param x0 number
---@param y0 number
---@param x1 number
---@param y1 number
---@return boolean
local function clear(placed, x0, y0, x1, y1)
    for _, r in ipairs(placed) do
        if x0 < r[3] and x1 > r[1] and y0 < r[4] and y1 > r[2] then return false end
    end
    return true
end

--- Draw the markers, and open the menu on a right click on one.
---@param game Meridian
---@param w number window width, pixels
---@param h number window height
function InteractMarkers.draw(game, w, h)
    UIMouse.overMarker = false
    local here = game:shipPosition()
    if not here or game.docked or game.playerDead or game.jump then return end

    -- What gets a marker: the things near enough, nearest first, then the
    -- nearest few rocks with ore while the laser could reach them soon
    local reach = Config.game.mining.playerRange * game:fitStat("scanRange", 1)
    local list = {}
    local things, rocks = 0, 0
    for _, e in ipairs(SystemOverview.entries) do -- (nearest first)
        if e.entity:isValid() and not e.signature then
            if e.category == "asteroid" then
                if not e.asteroidField and not e.spent and rocks < MAX_ROCKS and e.distance <= reach * ROCK_REACH then
                    rocks = rocks + 1
                    local hint, color = describeRock(game, e, reach)
                    list[#list + 1] = { e = e, hint = hint, color = color }
                end
            elseif things < MAX_THINGS then
                local hint, color = describe(game, e)
                if hint then
                    things = things + 1
                    list[#list + 1] = { e = e, hint = hint, color = color or GREY }
                end
            end
        end
    end
    if #list == 0 then return end

    local camEntity = CameraManager:getActiveCameraEntity()
    local camTransform = camEntity and camEntity:get(PhysicsComponents.Transform)
    if not camTransform then return end
    local cam = camTransform:getPos()
    local rot = CameraManager:getViewRot()
    local fwd, rt, up = rot:getForward(), rot:getRight(), rot:getUp()
    local tanHalf = math.tan(math.rad(CameraManager:getFov()) / 2)
    local cx, cy = w / 2, h / 2
    local s = h / 1080

    local mouse = Input:mouse()
    local cursor = CursorManager:isVisible()
    local mx, my
    if cursor then
        local mp = mouse:position()
        mx, my = mp.x, mp.y
    end

    -- Project each, and find the one under the cursor
    local iconR = WorldMarker.iconR(s)
    local shown, hovered = {}, nil
    for _, item in ipairs(list) do
        local e = item.e
        local rb = e.entity:get(PhysicsComponents.RigidBody)
        local body = rb and rb:getRigidBody()
        local p = body and body:getPos()
        if p then
            local rx, ry, rz = p.x - cam.x, p.y - cam.y, p.z - cam.z
            local depth = rx * fwd.x + ry * fwd.y + rz * fwd.z
            if depth > 0 then
                local k = cy / (depth * tanHalf)
                local px = cx + (rx * rt.x + ry * rt.y + rz * rt.z) * k
                local py = cy - (rx * up.x + ry * up.y + rz * up.z) * k
                if px > 0 and px < w and py > 0 and py < h then
                    -- What the cursor can be over: the icon, or the thing
                    -- itself when it is bigger on the screen (a cloud: its heart)
                    local size = e.resourceZone and 0 or (e.radius or 0) * k
                    item.px, item.py = px, py
                    item.reach = math.max(iconR + 6 * s, math.min(HOVER_MAX * s, size))
                    shown[#shown + 1] = item
                    if mx and not hovered and math.abs(mx - px) <= item.reach and math.abs(my - py) <= item.reach then
                        hovered = item
                    end
                end
            end
        end
    end
    if #shown == 0 then return end

    -- The one nearest the crosshair teaches the right click (cursor hidden)
    local teach
    if not cursor then
        local best = (h * 0.18) ^ 2
        for _, item in ipairs(shown) do
            local d2 = (item.px - cx) ^ 2 + (item.py - cy) ^ 2
            if d2 < best then teach, best = item, d2 end
        end
    end

    -- Text goes on in order: the hovered marker's first, then nearest first.
    -- It keeps off the world's other labels (WorldLabelRenderSystem).
    local order = {}
    if hovered then order[1] = hovered end
    for _, item in ipairs(shown) do
        if item ~= hovered then order[#order + 1] = item end
    end

    local placed = {}
    for _, r in ipairs(WorldLabelRenderSystem:occupied() or {}) do placed[#placed + 1] = r end
    local lineH, clearance = WorldMarker.lineH(s), WorldMarker.clearance(s)
    for _, item in ipairs(order) do
        local e, px, py = item.e, item.px, item.py
        local hot = item == hovered
        local alpha = hot and 1 or 0.85
        -- The sensor HUD already brackets and names a target it carries (a
        -- site): only what to do, under its brackets
        local sensed = SystemOverview.same(game.target, e.entity) and e.entity:get(SensorComponents.SensorSignature)

        -- What to do with it: only for the one looked at, or one being worked
        local hint = item.hint
        local working = hint:find("%.%.%.$") ~= nil or hint:find("%%$") ~= nil
        if hot then
            hint = hint .. "  ·  right-click: options"
        elseif item == teach then
            hint = hint .. "  ·  Space, right-click: options"
        elseif not working then
            hint = nil
        end

        if sensed then
            if hint then
                local hw = WorldMarker.hintWidth(hint, s)
                WorldMarker.hint(px - hw / 2, py + 44 * s, hint, s, alpha)
            end
        else
            local kind = e.category == "asteroid" and "asteroid" or PoiIcons.kindOfEntry(e)
            local tint = WorldMarker.soften(item.color)
            WorldMarker.icon(kind, px, py, s, tint, 0.95 * alpha)
            local name = e.category == "asteroid" and (e.name:match("^Asteroid: (.+)$") or e.name) or e.name
            -- Compute live remaining harvest fraction (0..1) for wrecks, asteroids, and resource zones
            local harvestFrac = nil
            if e.salvageHulk then
                local hulk = e.salvageHulk
                harvestFrac = (hulk.charges or 0) / math.max(1, hulk.maxCharges or 1)
            elseif e.resourceZone then
                local z = e.resourceZone
                harvestFrac = (z.remaining or 0) / math.max(1, z.capacity or 1)
            elseif e.category == "asteroid" and not e.asteroidField then
                local AsteroidOre = require("Shared.Helpers.AsteroidOre")
                local _, units = AsteroidOre.ofEntity(e.entity)
                local cap = AsteroidOre.units({ scale = e.radius or 0 })
                if cap > 0 then
                    harvestFrac = math.max(0, math.min(1, units / cap))
                end
            end
            local dist = far(e.distance)
            local textW = WorldMarker.width(name, dist, s)
            local x = px + clearance
            if x + textW > w - 8 then x = px - clearance - textW end
            local barExtra = harvestFrac and (8 * s) or 0
            local rows = hint and 2 or 1
            local box = { x - 4, py - lineH / 2 - 2, x + math.max(textW, hint and WorldMarker.hintWidth(hint, s) or 0) + 4,
                py - lineH / 2 + rows * lineH + barExtra + 2 }
            if hot or clear(placed, box[1], box[2], box[3], box[4]) then
                placed[#placed + 1] = box
                WorldMarker.text(x, py, name, dist, s, nil, alpha)
                if harvestFrac then
                    local barW = math.max(76 * s, math.min(textW, 140 * s))
                    WorldMarker.bar(x, py + lineH * 0.45, barW, harvestFrac, item.color, alpha, s)
                end
                if hint then WorldMarker.hint(x, py + barExtra, hint, s, alpha) end
            end
        end
    end

    -- The cursor over one: its menu on a right click; the mouse is the
    -- marker's (no free look starts)
    if hovered then
        UIMouse.overMarker = true
        CursorManager:want("interact")
        if mouse:isPressed(MouseControl.Right) then
            require("UI.HmGui.Views.Gameplay.OverviewPanel").openMenu(hovered.e, mx, my)
        end
    end
end

return InteractMarkers

--- Markers in the view on what the player can do something with: salvage
--- wrecks and sites, cargo caches, loot canisters, gas clouds and radiation
--- zones, wormholes, the nearest few rocks while in a field, and the sensors'
--- signals (unidentified ships, salvage and zone signals, last sightings) at
--- where the sensors put them, with a faint ring as wide as how far off that
--- may be. Only what the overview's filters show is marked.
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
--- One out of view is held on the screen's edge, its icon with an arrow the
--- way to turn and its distance. Text never overlaps: a marker whose line
--- would land on text already placed (the world's labels, then nearer
--- markers) shows its icon alone -- except the one hovered, targeted or
--- being worked, which always keeps its name and bar.
---
--- Drawn by Meridian's HUD (SensorsAndHud), in window pixels.
local PoiIcons = require("UI.PoiIcons")
local LineIcon = require("UI.HmGui.Components.LineIcon")
local WorldMarker = require("UI.WorldMarker")
local WorldLabelRenderSystem = require("Modules.UI.Systems.WorldLabelRenderSystem")
local UIMouse = require("Input.UIMouse")
local CursorManager = require("Input.CursorManager")
local CameraManager = require("Modules.Cameras.Managers.CameraManager")
local PhysicsComponents = require("Modules.Physics.Components")
local SystemOverview = require("Modules.Navigation.Systems.SystemOverview")
local ActionBar = require("Modules.Constructs.Managers.ActionBar")
local PlayerFleet = require("Modules.Constructs.Managers.PlayerFleet")
local ExplorationData = require("Shared.Data.ExplorationData")
local UniverseScaleConfig = require("Config.Gen.UniverseScaleConfig")
local DrawEx = require("UI.DrawEx")
local ControlsHelp = require("Input.ControlsHelp")
local GeneralActions = require("Input.ActionBindings.GeneralActions")
local EdgeStyle = require("UI.HmGui.Styles.EdgeStyle")

---@class (exact) InteractMarkers
---@field draw fun(game: Meridian, w: number, h: number)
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

-- How far inside the window's edge a marker out of view is held, 1080p pixels
local margin = 40

local TEAL = { 0.30, 0.94, 0.86 }
local ROCK = { 0.85, 0.72, 0.55 }
local VIOLET = { 0.68, 0.50, 1.00 }
local GREY = { 0.55, 0.60, 0.65 }
local BLOCKED = { 1.0, 0.40, 0.34 } -- a hint saying what is missing ("Needs a ...")
local SIGNAL = { 0.90, 0.78, 0.45 }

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
---@return string|nil hint, UIRgbColor|nil color, boolean|nil blocked a tool is missing
local function describe(game, e)
    local d = e.distance
    local cache, zone = e.salvageCache, e.resourceZone
    if e.salvageHulk then
        if d > NEAR then return nil end
        local job = game:salvageJobInfo()
        if job and job.hulk == e.salvageHulk then return "Salvaging...", TEAL end
        local def, mount = game:salvageMount()
        if not def then return "Needs a Tractor Beam Mk I", TEAL, true end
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
        local zoneJob = gas and game:scoopJobInfo() or (not gas and game:collectorJobInfo()) or nil
        if zoneJob and zoneJob.zone == zone then
            return gas and "Scooping..." or "Collecting...", color
        end
        if not def then return "Needs a " .. tool, color, true end
        if d > 0 then return gas and "Fly inside to scoop" or "Fly inside to collect", color end
        return keyHint(mount, gas and "scoop" or "collect", tool), color
    elseif e.anomaly then
        if d > FAR then return nil end
        local interactKey = ControlsHelp.keyOf(GeneralActions.Interact) or "F"
        return string.format("Fly in, then %s to enter", interactKey), VIOLET
    end
    return nil
end

--- A rock's hint (rocks are picked apart: the nearest few, in a field).
---@param game Meridian
---@param e OverviewEntry
---@param reach number the laser's reach off a rock's surface
---@return string hint, UIRgbColor color, boolean|nil blocked a tool is missing
local function describeRock(game, e, reach)
    local job = game:miningJobInfo()
    if job and job.rock and SystemOverview.same(job.rock.entity, e.entity) then
        local laser = game:miningMount(job.mountId)
        local cycle = laser and game:miningCycle(laser) or 1
        local pct = math.floor(math.min(1, (job.progress or 0) / math.max(0.01, cycle)) * 100 + 0.5)
        return string.format("Mining... (%d%%)", pct), ROCK
    end
    local def, mount = game:miningMount(nil, "mining")
    if not def then return "Needs a Mining Laser Mk I", ROCK, true end
    if e.distance > reach then return "Fly closer to mine", ROCK end
    return keyHint(mount, "mine", "Mining Laser Mk I"), ROCK
end

---@param placed { [1]: number, [2]: number, [3]: number, [4]: number }[] rectangles already holding text { x0, y0, x1, y1 }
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

---@class (exact) InteractMarkerItem
---@field e OverviewEntry
---@field hint string
---@field color number[]
---@field signal? boolean
---@field pinnedSignal? boolean
---@field blocked? boolean
---@field px? number
---@field py? number
---@field edge? { dx: number, dy: number }
---@field reach? number
---@field ring? number
---@field pinned? boolean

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
    ---@type InteractMarkerItem[]
    local list = {}
    local things, rocks, signals = 0, 0, 0
    local SignalTracker = require("Modules.Sensors.SignalTracker")
    for _, e in ipairs(SystemOverview.entries) do -- (nearest first)
        -- (Filtered out of the overview: not marked either)
        local listed = e.entity:isValid() and SystemOverview:shows(e.category)
        if not listed then
            goto next_entry
        elseif e.signature then
            -- Every ship's signal (no ship goes unmarked); the nearest few
            -- of the rest, and always the selected one and a bounty's (in
            -- gold)
            local selected = e.trackKey ~= nil and e.trackKey == SignalTracker.selected
            local ship = e.category == "ship" and not e.lead
            if ship or selected or e.bounty or signals < Config.game.sensors.markers then
                if not ship then signals = signals + 1 end
                local hint = e.lead and "Last known place" or (e.trackKey and "Scan to identify") or "Fly closer to identify"
                list[#list + 1] = { e = e, hint = hint, color = e.color or SIGNAL, signal = true,
                    pinnedSignal = selected or e.bounty == true }
            end
        else
            if e.category == "asteroid" then
                if not e.asteroidField and not e.spent and rocks < MAX_ROCKS and e.distance <= reach * ROCK_REACH then
                    rocks = rocks + 1
                    local hint, color, blocked = describeRock(game, e, reach)
                    list[#list + 1] = { e = e, hint = hint, color = color, blocked = blocked }
                end
            elseif things < MAX_THINGS then
                local hint, color, blocked = describe(game, e)
                if hint then
                    things = things + 1
                    list[#list + 1] = { e = e, hint = hint, color = color or GREY, blocked = blocked }
                end
            end
        end
        ::next_entry::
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
    local s = EdgeStyle.hudScale()

    local mouse = Input:mouse()
    local cursor = CursorManager:isVisible()
    ---@type number|nil, number|nil
    local mx, my
    if cursor then
        local mp = mouse:position()
        mx, my = mp.x, mp.y
    end

    -- Project each, and find the one under the cursor
    local iconR = WorldMarker.iconR(s)
    ---@type InteractMarkerItem[]
    local shown = {}
    ---@type InteractMarkerItem|nil
    local hovered = nil
    for _, item in ipairs(list) do
        local e = item.e
        local rb = e.entity:get(PhysicsComponents.RigidBody)
        local body = rb and rb:getRigidBody()
        local p = body and body:getPos()
        -- A signal where the sensors put it, not where it is
        if item.signal then
            local o = e.offset
            p = (p and o) and Position(p.x + o.x, p.y + o.y, p.z + o.z) or e.estimate
        end
        if p then
            local rx, ry, rz = p.x - cam.x, p.y - cam.y, p.z - cam.z
            local depth = rx * fwd.x + ry * fwd.y + rz * fwd.z
            local sx = rx * rt.x + ry * rt.y + rz * rt.z
            local sy = rx * up.x + ry * up.y + rz * up.z
            ---@type number|nil, number|nil, number|nil
            local px, py, k
            if depth > 0 then
                k = cy / (depth * tanHalf)
                px, py = cx + sx * k, cy - sy * k
            end
            local edge = margin * s
            if px and px > edge and px < w - edge and py > edge and py < h - edge then
                -- What the cursor can be over: the icon, or the thing
                -- itself when it is bigger on the screen (a cloud: its heart)
                local size = e.resourceZone and 0 or (e.radius or 0) * k
                item.px, item.py = px, py
                item.reach = math.max(iconR + 6 * s, math.min(HOVER_MAX * s, size))
                -- How far off a signal's place may be, on the screen
                if item.signal and e.uncertainty then item.ring = e.uncertainty * k end
            elseif item.signal then
                -- (A signal out of view is not held on the edge: the radial
                -- guides point to the selected one and the bounties)
                goto next_item
            else
                -- Out of view (or behind): held on the screen's edge, in the
                -- direction to turn to it
                local dx, dy = sx, -sy
                if depth <= 0 then dx, dy = -dx, -dy end
                local len = math.sqrt(dx * dx + dy * dy)
                if len < 1e-6 then dx, dy, len = 0, 1, 1 end
                dx, dy = dx / len, dy / len
                local tx = dx ~= 0 and (cx - edge) / math.abs(dx) or math.huge
                local ty = dy ~= 0 and (cy - edge) / math.abs(dy) or math.huge
                local t = math.min(tx, ty)
                item.px, item.py = cx + dx * t, cy + dy * t
                item.edge = { dx = dx, dy = dy }
                item.reach = iconR + 6 * s
            end
            shown[#shown + 1] = item
            if mx and not hovered and math.abs(mx - item.px) <= item.reach and math.abs(my - item.py) <= item.reach then
                hovered = item
            end
        end
        ::next_item::
    end
    if #shown == 0 then return end

    -- Signals the sensors put in one place (on the screen) are one marker:
    -- the selected or a bounty's kept over the rest
    do
        ---@type InteractMarkerItem[]
        local kept = {}
        ---@type table<InteractMarkerItem, boolean>
        local merged = {}
        ---@param item InteractMarkerItem
        ---@return boolean
        local function keep(item)
            for _, k in ipairs(kept) do
                if math.abs(k.px - item.px) < iconR and math.abs(k.py - item.py) < iconR then return false end
            end
            kept[#kept + 1] = item
            return true
        end
        for pass = 1, 2 do
            for _, item in ipairs(shown) do
                if item.signal and not item.edge and (item.pinnedSignal == true) == (pass == 1) then
                    if not keep(item) then merged[item] = true end
                end
            end
        end
        if next(merged) then
            ---@type InteractMarkerItem[]
            local left = {}
            for _, item in ipairs(shown) do
                if not merged[item] then left[#left + 1] = item end
            end
            if merged[hovered] then hovered = nil end
            shown = left
        end
    end

    -- The one nearest the crosshair shows what to do with it (cursor hidden)
    ---@type InteractMarkerItem|nil
    local teach
    if not cursor then
        local best = (h * 0.18) ^ 2
        for _, item in ipairs(shown) do
            local d2 = (item.px - cx) ^ 2 + (item.py - cy) ^ 2
            if not item.edge and d2 < best then teach, best = item, d2 end
        end
    end

    -- Text goes on in order: the hovered marker's first, then nearest first.
    -- It keeps off the world's other labels (WorldLabelRenderSystem).
    -- What is targeted or being worked always keeps its name and bar, so it
    -- goes on next.
    local job = game:salvageJobInfo()
    for _, item in ipairs(shown) do
        local e = item.e
        item.pinned = item.pinnedSignal or (not item.signal and (SystemOverview.same(game.target, e.entity)
            or game:isTarget(e.entity))) or (job ~= nil and e.salvageHulk ~= nil and job.hulk == e.salvageHulk)
    end
    ---@type InteractMarkerItem[]
    local order = {}
    if hovered then order[1] = hovered end
    for _, item in ipairs(shown) do
        if item ~= hovered and item.pinned then order[#order + 1] = item end
    end
    for _, item in ipairs(shown) do
        if item ~= hovered and not item.pinned then order[#order + 1] = item end
    end

    ---@type number[][]
    local placed = {}
    for _, r in ipairs(WorldLabelRenderSystem:occupied() or {}) do placed[#placed + 1] = r end
    local lineH, clearance = WorldMarker.lineH(s), WorldMarker.clearance(s)
    for _, item in ipairs(order) do
        local e, px, py = item.e, item.px or 0, item.py or 0
        local hot = item == hovered
        local keep = hot or item.pinned
        local alpha = keep and 1 or 0.85
        local rawHint = item.hint
        local working = rawHint:find("%.%.%.$") ~= nil or rawHint:find("%%$") ~= nil
        ---@type string|nil
        local hint = (hot or item == teach or working or item.blocked) and rawHint or nil

        if item.edge then
            -- On the edge: its icon, an arrow the way to it, the distance
            local dx, dy = item.edge.dx, item.edge.dy
            local kind = e.category == "asteroid" and "asteroid" or PoiIcons.kindOfEntry(e)
            local tint = WorldMarker.soften(item.color)
            WorldMarker.icon(kind, px, py, s, tint, 0.9 * alpha)
            local ax, ay = px + dx * (iconR + 6 * s), py + dy * (iconR + 6 * s)
            local nx, ny = -dy, dx
            local c = item.color
            DrawEx.Tri(ax + dx * 7 * s, ay + dy * 7 * s, ax + nx * 5 * s, ay + ny * 5 * s, ax - nx * 5 * s,
                ay - ny * 5 * s, Color(c[1], c[2], c[3], 0.9 * alpha))
            local dist = far(e.distance)
            local dw = WorldMarker.width(dist, nil, s)
            -- (inward of the icon, away from the arrow)
            local off = iconR + 8 * s
            local rawTx = px - dx * (off + dw / 2) - dw / 2
            local rawTy = py - dy * (off + lineH / 2)
            local tx = math.max(4, math.min(w - dw - 4, rawTx))
            local ty = math.max(lineH / 2, math.min(h - lineH * 1.5, rawTy))
            if keep or clear(placed, tx - 2, ty - lineH / 2, tx + dw + 2, ty + lineH / 2) then
                placed[#placed + 1] = { tx - 2, ty - lineH / 2, tx + dw + 2, ty + lineH / 2 }
                WorldMarker.text(tx, ty, dist, nil, s, nil, alpha)
                if keep then
                    WorldMarker.text(tx, ty + lineH, e.name, nil, s, nil, alpha)
                end
            end
        else
            -- (A signal by its overview row's icon: what it may be)
            local kind = item.signal and (LineIcon.CATEGORY[e.category] or "signal")
                or e.category == "asteroid" and "asteroid" or PoiIcons.kindOfEntry(e)
            local tint = WorldMarker.soften(item.color)
            local ring = item.ring
            if ring and ring > 14 * s then
                local c = item.color
                DrawEx.Ring(px, py, math.min(ring, h * 0.6),
                    Color(c[1], c[2], c[3], e.lead and 0.18 or 0.3), false)
            end
            WorldMarker.icon(kind, px, py, s, tint, 0.95 * alpha)
            local name = e.category == "asteroid" and (e.name:match("^Asteroid: (.+)$") or e.name) or e.name
            -- Compute live remaining harvest fraction (0..1) for wrecks, asteroids, and resource zones
            local harvestFrac = nil
            if e.salvageHulk then
                local hulk = e.salvageHulk
                if hulk then
                    harvestFrac = (hulk.charges or 0) / math.max(1, hulk.maxCharges or 1)
                end
            elseif e.resourceZone then
                local z = e.resourceZone
                if z then
                    harvestFrac = (z.remaining or 0) / math.max(1, z.capacity or 1)
                end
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
            if keep or clear(placed, box[1], box[2], box[3], box[4]) then
                placed[#placed + 1] = box
                WorldMarker.text(x, py, name, dist, s, nil, alpha)
                if harvestFrac then
                    local barW = math.max(76 * s, math.min(textW, 140 * s))
                    WorldMarker.bar(x, py + lineH * 0.45, barW, harvestFrac, item.color, alpha, s)
                end
                if hint then WorldMarker.hint(x, py + barExtra, hint, s, alpha, item.blocked and BLOCKED or nil) end
            end
        end
    end

    -- The cursor over one: its menu on a right click; the mouse is the
    -- marker's (no free look starts)
    if hovered then
        UIMouse.overMarker = true
        CursorManager:want("interact")
        if mouse:isPressed(MouseControl.Right) and mx and my then
            require("UI.HmGui.Views.Gameplay.OverviewPanel").openMenu(hovered.e, mx, my)
        end
    end
end

return InteractMarkers

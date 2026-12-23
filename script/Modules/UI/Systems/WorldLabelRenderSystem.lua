local Factions = require("Modules.NPC.Factions")
local PhysicsComponents   = require("Modules.Physics.Components")
local CameraManager       = require("Modules.Cameras.Managers.CameraManager")
local UniverseScaleConfig = require("Config.Gen.UniverseScaleConfig")
local PoiIcons            = require("UI.PoiIcons")
local WorldMarker         = require("UI.WorldMarker")
local Moons               = require("Modules.CelestialObjects.Managers.Moons")
local BountyBadge         = require("UI.BountyBadge")
local Units               = require("Shared.Units")
local SystemOverview      = require("Modules.Navigation.Systems.SystemOverview")
local CelestialNames      = require("Modules.CelestialObjects.Managers.CelestialNames")
local EdgeStyle           = require("UI.HmGui.Styles.EdgeStyle")

--- WorldLabelRenderSystem — marks what is listed in `labeledEntities` in the
--- view: ships, stations, gates, the star, planets and moons, each the one
--- way everything is marked (UI/WorldMarker): its icon on it and its name and
--- distance beside. Priority orders who keeps its place when they crowd
--- (enemies > ships > stations/gates > celestials > moons); a label nudges up
--- or down to a free slot, or (anything but an enemy) shows its icon alone.
---
--- What the overview's filters switch off is not marked either: its
--- category (`overviewCategory`) the same as its row's.
---
--- The icon is always there; a ship's name and distance too, and anything
--- else's when they matter: under the mouse, close by, a threat, or just
--- revealed by a sensor pulse.
--- A pulse (`pulse`) sweeps out from the ship: markers appear as it reaches
--- them, near first, their names showing for a moment.
---@class (exact) WorldLabelRenderSystem
--- Something marked in the world with its name (`game.labeledEntities`).
---@class (exact) WorldLabel
---@field entity Entity
---@field label string
---@field color number[]|nil
---@field category string|nil "station", "gate" or "npc"
---@field isMoon boolean|nil shown only near its planet
---@field npcRecord NpcRecord|nil an NPC ship's
---@field hidden boolean|nil beyond sensor range
---@field shownLabel string|nil (the text last measured, and its sizes)
---@field shownDist number|nil
---@field shownScale number|nil
---@field shownDistText string|nil
---@field shownWidth number|nil
---@field _overviewCategory string|false|nil cached overviewCategory (false = none)

---@class (exact) WorldLabelCandidate
---@field entry WorldLabel|nil
---@field px number
---@field py number
---@field dist number
---@field priority number
---@field width number
---@field badge integer|nil
---@field icon string|nil
---@field ship boolean
---@field alpha number
---@field hovered boolean
---@field named boolean
---@field covered boolean

local WorldLabelRenderSystem = {}

local NUDGE_OFFSETS  = { 0, -18, 18, -36, 36 }
local PAD_X          = 5
local PAD_Y          = 3
local BADGE_R        = 7   -- the bounty badge's radius, and its gap to the name
local BADGE_GAP      = 4
local ICON_UNTIL     = 22  -- a celestial's icon only while it is under this many pixels (radius) on screen
local HOVER_R        = 10  -- the mouse this near an icon (pixels beyond its edge) shows its name
local CLOSE          = Units.km(150) -- nearer than this, a name always shows
local PULSE_TIME     = 1.2 -- seconds a pulse takes to sweep out to the farthest marker
local PULSE_NAMES    = 2.0 -- seconds after it the names it revealed stay

local PRIORITY = {
    enemy     = 50,
    npc       = 40,
    station   = 30,
    gate      = 30,
    poi       = 30,
    celestial = 20,
    moon      = 18,
    asteroid  = 10,
}

---@type number[][]|nil
local frameOccupied = nil

---@type WorldLabelCandidate[]
local candidates = {}
---@type WorldLabelCandidate[]
local candidatePool = {}
local prevCandidateCount = 0

---@type TimeStamp|nil when the last sensor pulse went out
local pulseAt = nil

--- A sensor pulse went out: the markers are revealed as it sweeps out.
function WorldLabelRenderSystem.pulse()
    pulseAt = TimeStamp.Now()
end

--- Reset shared per-frame label occupancy. Call once per frame before one or
--- more `draw()` calls so lower-priority passes (e.g. asteroids) respect
--- screen rects already claimed by higher-priority labels.
function WorldLabelRenderSystem:beginFrame()
    if not frameOccupied then
        frameOccupied = {}
    else
        for i = #frameOccupied, 1, -1 do
            frameOccupied[i] = nil
        end
    end
end

--- The screen rects the labels took this frame ({ x0, y0, x1, y1 }), for
--- other markers drawn after them to keep off; nil before the first draw.
---@return number[][]|nil
function WorldLabelRenderSystem:occupied()
    return frameOccupied
end

---@param entry WorldLabel
---@return number
local function entryPriority(entry)
    local rec = entry.npcRecord
    if rec then
        if Factions.isPirate(rec.faction) or rec.bountyTier then
            return PRIORITY.enemy
        end
        return PRIORITY.npc
    end
    if entry.category and PRIORITY[entry.category] then
        return PRIORITY[entry.category]
    end
    if entry.isMoon then
        return PRIORITY.moon
    end
    return PRIORITY.celestial
end

--- Higher priority first, then nearer first within a tier.
---@param a WorldLabelCandidate
---@param b WorldLabelCandidate
---@return boolean
local function compareCandidates(a, b)
    if a.priority ~= b.priority then return a.priority > b.priority end
    return a.dist < b.dist
end

--- The overview's category an entry is listed under, or nil for one it does
--- not list (a scenario's own labels): always marked.
---@param entry WorldLabel
---@return string|nil
local function overviewCategory(entry)
    local cached = entry._overviewCategory
    if cached ~= nil then
        if cached == false then return nil end
        return cached
    end
    ---@type string|nil
    local cat = nil
    if entry.npcRecord then
        cat = "ship"
    elseif entry.category == "station" or entry.category == "gate" then
        cat = entry.category
    elseif entry.isMoon then
        cat = "celestial"
    else
        local name = entry.entity and tostring(entry.entity) or ""
        if name:find("PlanetEntity", 1, true) or name:find("StarEntity", 1, true) then
            cat = "celestial"
        end
    end
    entry._overviewCategory = cat or false
    return cat
end

---@param occupied number[][]
---@param x1 number
---@param y1 number
---@param x2 number
---@param y2 number
---@return boolean
local function overlapsAny(occupied, x1, y1, x2, y2)
    for i = 1, #occupied do
        local r = occupied[i]
        if x1 < r[3] and x2 > r[1] and y1 < r[4] and y2 > r[2] then
            return true
        end
    end
    return false
end

--- Mark the entries in the view.
---@param labeledEntities WorldLabel[]|nil
---@param skip (fun(entity: Entity): boolean)|nil none for these (the locked targets: their reticles mark them)
function WorldLabelRenderSystem:draw(labeledEntities, skip)
    if not labeledEntities then return end

    local camEntity = CameraManager:getActiveCameraEntity()
    if not camEntity then return end
    local camTransform = camEntity:get(PhysicsComponents.Transform)
    if not camTransform then return end
    local camPos = camTransform:getPos()

    local resX = Window:width()
    local resY = Window:height()
    local s = EdgeStyle.hudScale()

    -- The camera is the same for every label: its axes and projection once
    -- per frame, not once per label
    local camRot = CameraManager:getViewRot()
    local camFwd = camRot:getForward()
    local camRight = camRot:getRight()
    local camUp = camRot:getUp()
    local fx, fy, fz = camFwd.x, camFwd.y, camFwd.z
    local rx, ry, rz = camRight.x, camRight.y, camRight.z
    local ux, uy, uz = camUp.x, camUp.y, camUp.z
    local tanHalfFov = math.tan(math.rad(CameraManager:getFov()) / 2)
    local aspect = resX / resY
    local cx, cy, cz = camPos.x, camPos.y, camPos.z

    local occupied = frameOccupied or {}
    local count = 0

    for _, entry in ipairs(labeledEntities) do
        -- A ship beyond sensor range carries no label (Meridian:updateSensors)
        if entry.hidden then goto next_label end
        if skip and entry.entity and skip(entry.entity) then goto next_label end
        -- Filtered out of the overview
        local listedAs = overviewCategory(entry)
        if listedAs and not SystemOverview:shows(listedAs) then goto next_label end
        -- A moon only near its planet
        if entry.isMoon and not Moons.shown(entry.entity, camPos) then goto next_label end

        local entity = entry.entity
        local transform = entity:get(PhysicsComponents.Transform)
        if not transform then goto next_label end
        local pos = transform:getPos()

        -- Relative position from the camera
        local relX, relY, relZ = pos.x - cx, pos.y - cy, pos.z - cz
        local dot = relX * fx + relY * fy + relZ * fz
        if dot < 0 then goto next_label end

        local screenX = (relX * rx + relY * ry + relZ * rz) / (dot * tanHalfFov * aspect)
        local screenY = (relX * ux + relY * uy + relZ * uz) / (dot * tanHalfFov)
        local px = (screenX + 1) * 0.5 * resX
        local py = (1 - screenY) * 0.5 * resY

        if px >= -100 and px <= resX + 100 and py >= -50 and py <= resY + 50 then
            -- The distance and the line's width are remade only when the label
            -- or the distance moved enough to show (half a percent)
            local dist = math.sqrt(relX * relX + relY * relY + relZ * relZ)
            -- A celestial goes by its chart name as soon as it has one
            if entry.npcRecord == nil then entry.label = CelestialNames:of(entity, entry.label) or entry.label end
            local shown = entry.shownDist
            if entry.shownLabel ~= entry.label or not shown or math.abs(dist - shown) > shown * 0.005
                or entry.shownScale ~= s then
                entry.shownLabel = entry.label
                entry.shownDist = dist
                entry.shownScale = s
                entry.shownDistText = UniverseScaleConfig:formatDistance(dist)
                entry.shownWidth = WorldMarker.width(entry.label, entry.shownDistText, s)
            end
            -- A ship with a bounty on it: the badge before its name
            local badge = entry.npcRecord ~= nil and BountyBadge.of(entity) or nil

            -- Its icon: a ship's always, a celestial's while it is too small
            -- on screen to read by itself
            local ship = entry.npcRecord ~= nil
            ---@type string|nil
            local kind = ship and PoiIcons.shipKind(entity) or PoiIcons.kindOf(entity)
            if kind and not ship and (kind == "star" or PoiIcons.isPlanet(kind) or kind == "moon") then
                local scale = transform:getScale()
                local size = (scale or 0) / (dot * tanHalfFov) * resY * 0.5
                if size > ICON_UNTIL * s then kind = nil end
            end

            local priority = entryPriority(entry)
            local width = entry.shownWidth + (badge and BADGE_R * 2 * s + BADGE_GAP * s or 0)
            count = count + 1
            local c = candidatePool[count]
            if not c then
                ---@type WorldLabelCandidate
                c = {
                    entry = entry,
                    px = px,
                    py = py,
                    dist = dist,
                    priority = priority,
                    width = width,
                    badge = badge,
                    icon = kind,
                    ship = ship,
                    alpha = 1,
                    hovered = false,
                    named = false,
                    covered = false,
                }
                candidatePool[count] = c
            else
                c.entry = entry
                c.px = px
                c.py = py
                c.dist = dist
                c.priority = priority
                c.width = width
                c.badge = badge
                c.icon = kind
                c.ship = ship
                c.covered = false
            end
            candidates[count] = c
        end

        ::next_label::
    end

    for i = count + 1, prevCandidateCount do
        candidates[i] = nil
        local stale = candidatePool[i]
        if stale then
            stale.entry = nil
            stale.badge = nil
        end
    end
    prevCandidateCount = count

    -- Higher priority first, then nearer first within a tier
    if count > 1 then
        table.sort(candidates, compareCandidates)
    end

    -- A pulse sweeping out: what it has not reached yet is not shown, what
    -- it just reached fades in; for a while after, the names it revealed show
    ---@type { radius: number, fade: number }|nil
    local sweep = nil
    local names = false
    if pulseAt then
        local t = pulseAt:getElapsed()
        if t < PULSE_TIME then
            ---@type number
            local far = 0
            for i = 1, #candidates do
                local d = candidates[i].dist
                if d > far then far = d end
            end
            local u = t / PULSE_TIME
            sweep = { radius = far * (1 - (1 - u) * (1 - u)), fade = far * 0.08 + 1e-6 }
        end
        names = t < PULSE_TIME + PULSE_NAMES
        if not names then pulseAt = nil end
    end

    local mouse = Input:mouse():position()
    for i = 1, #candidates do
        local c = candidates[i]
        c.alpha = 1
        if sweep then
            c.alpha = math.max(0, math.min(1, (sweep.radius - c.dist) / sweep.fade))
        end
        local reach = (c.icon and WorldMarker.iconR(s, c.icon) or 0) + HOVER_R * s
        local dx, dy = mouse.x - c.px, mouse.y - c.py
        c.hovered = dx * dx + dy * dy <= reach * reach
        -- (a ship always: who it is matters at any range)
        c.named = c.ship or c.hovered or c.dist <= CLOSE or c.priority >= PRIORITY.enemy or names
    end

    -- The icons first, under the text; each keeps text off itself. Far off,
    -- places crowd onto one spot (a planet and its moons): the one first in
    -- the order (station, then planet or star, then moon; nearer first)
    -- keeps its icon and name, and the places it covers show neither. Ships
    -- always show theirs.
    ---@type number[][]
    local places = {}
    for i = 1, #candidates do
        local c = candidates[i]
        if c.icon and c.alpha > 0 then
            local iconR = WorldMarker.iconR(s, c.icon)
            local gap = iconR * 0.6
            local box = { c.px - iconR, c.py - iconR, c.px + iconR, c.py + iconR }
            if not c.ship and overlapsAny(places, box[1] - gap, box[2] - gap, box[3] + gap, box[4] + gap) then
                c.covered = true
            else
                if not c.ship then places[#places + 1] = box end
                occupied[#occupied + 1] = box
                local col = c.entry and c.entry.color or nil
                local tint = c.ship and col or ((c.icon == "moon") and WorldMarker.soften(col) or nil)
                WorldMarker.icon(c.icon, c.px, c.py, s, tint, 0.98 * c.alpha)
            end
        end
    end

    local lineH = WorldMarker.lineH(s)
    for i = 1, #candidates do
        local item = candidates[i]
        if item.covered or not item.named or item.alpha <= 0 then goto next_text end
        local entry = item.entry
        if not entry then goto next_text end
        local textW = item.width
        local clearance = WorldMarker.clearance(s, item.icon)

        -- To the right of the icon; to the left near the right screen edge
        local baseX = item.px + clearance
        if baseX + textW > resX - 8 then baseX = item.px - clearance - textW end
        local baseY = item.py

        ---@type number|nil
        local placedY
        for _, dy in ipairs(NUDGE_OFFSETS) do
            local tryY = baseY + dy * s
            local y1, y2 = tryY - lineH / 2 - PAD_Y, tryY + lineH / 2 + PAD_Y
            if y1 >= 4 and y2 <= resY - 4 then
                local x1, x2 = baseX - PAD_X, baseX + textW + PAD_X
                if not overlapsAny(occupied, x1, y1, x2, y2) then
                    placedY = tryY
                    occupied[#occupied + 1] = { x1, y1, x2, y2 }
                    break
                end
            end
        end

        -- Threats (enemies, bounties) always show, even in a crowd
        if not placedY and item.priority >= PRIORITY.enemy then
            placedY = baseY
            occupied[#occupied + 1] = { baseX - PAD_X, baseY - lineH / 2 - PAD_Y, baseX + textW + PAD_X,
                baseY + lineH / 2 + PAD_Y }
        end

        if placedY then
            -- The name pale, but a threat's in its colour
            local nameColor = item.priority >= PRIORITY.enemy and WorldMarker.soften(entry.color) or nil
            local textX = baseX
            if item.badge then
                BountyBadge.draw(baseX + BADGE_R * s, placedY, BADGE_R * s, item.badge, 0.95 * item.alpha)
                textX = baseX + BADGE_R * 2 * s + BADGE_GAP * s
            end
            WorldMarker.text(textX, placedY, entry.label, entry.shownDistText, s, nameColor, item.alpha)
        end
        ::next_text::
    end
end

return WorldLabelRenderSystem

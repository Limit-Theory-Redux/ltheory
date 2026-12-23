local CoreComponents        = require("Modules.Core.Components")
local PhysicsComponents     = require("Modules.Physics.Components")
local SpatialComponents     = require("Modules.Spatial.Components")
local CelestialComponents   = require("Modules.CelestialObjects.Components")
local ConstructComponents   = require("Modules.Constructs.Components")
local UniverseScaleConfig   = require("Config.Gen.UniverseScaleConfig")
local DrawEx                = require("UI.DrawEx")
local MapLabels             = require("UI.MapLabels")
local MapFrame              = require("UI.MapFrame")
local PoiIcons              = require("UI.PoiIcons")
local EdgeStyle             = require("UI.HmGui.Styles.EdgeStyle")

--- Each icon's size on the map: centre to edge, pixels (a planet's by
--- `PoiIcons.isPlanet`, big enough for its type's glyph)
local ICON_R = {
    star = 15, moon = 6, station = 9, gate = 9,
    anomaly = 9, gas = 9, radiation = 9, salvage = 9, cache = 8, signal = 8,
}
local PLANET_ICON_R = 12

-- Scratch color for the shapes below (the batcher copies it at the call).
local shapeColor = Color(0, 0, 0, 0)

---@param gameUnits number
---@return string
local function formatDistance(gameUnits)
    return UniverseScaleConfig:formatDistance(gameUnits)
end

--- ECS System Map — top-down 2D view of the star system with mouse interaction.
---@class (exact) SystemMap
local SystemMap = {}

------------------------------------------------------------------------------
-- The schematic layout. At true scale a system is mostly empty: planets are
-- specks, and their moons, rings and stations sit on top of them until zoomed
-- in a very long way. The schematic layout is to be read at a glance instead,
-- and is not to scale:
--
--   * the star's orbits (planets, belts) are evenly spaced out to
--     LAYOUT_RADIUS map units, in their order from the star; anything between
--     two orbits is placed between them in proportion;
--   * each planet's neighbourhood (its moons, ring, stations) is magnified to a fixed size round the planet (`neighbourhood`),
--     easing into the compressed layout at its edge.
--
-- Everything is drawn as (map position + pan) x zoom, as at true scale; only
-- the map position of a world point (`SystemMap:project`) differs. Directions
-- are kept: a planet is drawn where it is in its orbit.
--
-- Only the main places are on it: the star, planets and their moons, belts,
-- stations, gates, the sites found by scanning, bounty targets and the
-- player's ship; not every ship and asteroid.
------------------------------------------------------------------------------

local LAYOUT_RADIUS = 1000
-- A planet's moons show (and their orbits) once the moon's orbit has this
-- radius in pixels: zoomed well in on the planet
local MOON_ORBIT_PX = 40

---@param e number
---@return number
local function smooth(e)
    e = math.max(0, math.min(1, e))
    return e * e * (3 - 2 * e)
end

---One thing on the system map: a celestial, station, gate, the ship, or a sensor contact.
---@class (exact) SystemMapEntry
---@field entity Entity
---@field label string|nil
---@field pos Position
---@field scale number
---@field color number[] {r, g, b}
---@field size number its marker's size in pixels
---@field orbitRadius number|nil
---@field beltWidth number|nil
---@field isStar boolean|nil
---@field isPlanet boolean|nil
---@field isMoon boolean|nil
---@field isBelt boolean|nil
---@field isRing boolean|nil
---@field isStation boolean|nil
---@field isGate boolean|nil
---@field isNpc boolean|nil a sensor contact (refreshed every collectEntities)
---@field poi string|nil its PoiIcons kind
---@field offset Vec3f|nil where the sensors put a signature, off where it is
---@field labelPriority number|nil
---@field alwaysLabel boolean|nil
---@field parentPos Position|nil its parent's position (rings, moons)
---@field _parentEntity Entity|nil
---@field _parentPlanet SystemMapEntry|nil the planet it belongs to
---@field clickPos Position|nil a point picked on a belt or ring, to fly to
---@field _clickLocalX number|nil that point off its parent, so it moves with it
---@field _clickLocalZ number|nil

---The schematic layout's fixed numbers (SystemMap:_buildLayout).
---@class (exact) SystemMapLayout
---@field star SystemMapEntry|nil
---@field planets SystemMapEntry[]
---@field zone table<SystemMapEntry, number> each planet's neighbourhood reach (world units)
---@field knots number[] the star's orbit radii, innermost first, from 0
---@field step number map units between neighbouring orbits
---@field neighbourhood number a planet neighbourhood's map radius
---@field planetMap table<SystemMapEntry, number[]>|nil where each planet is on the map this frame

---@alias SystemMapNpcEntry { entity: Entity, label: string, color?: ColorLike, bounty?: boolean, faction?: string, signature?: boolean, offset?: Vec3f }

---The system map's view and contents (SystemMap:create).
---@class (exact) SystemMapState
---@field enabled boolean
---@field schematic boolean the readable layout; false: true scale
---@field panX number
---@field panY number
---@field zoom number
---@field zoomTarget number
---@field minZoom number
---@field maxZoom number
---@field zoomSpeed number
---@field panSpeed number
---@field entities SystemMapEntry[]
---@field shipEntity Entity|nil
---@field selected SystemMapEntry|nil
---@field autopilotPos Position|nil the autopilot's destination (its intercept point)
---@field autopilotTargetPos Position|nil
---@field dragging boolean
---@field lastMouseX number
---@field lastMouseY number
---@field layout SystemMapLayout|nil
---@field hasAutoFit boolean|nil
---@field _entityListBuilt boolean|nil false: walk the system again on the next collectEntities
---@field _staticCount integer|nil entries before the sensor contacts
---@field _npcEntries table<Entity, SystemMapEntry>|nil
---@field _lastNpcEntries SystemMapNpcEntry[]|nil
---@field _planetIdx integer|nil
---@field _planetEntries table<Entity, SystemMapEntry>|nil
---@field overlayRects { x: number, y: number, w: number, h: number }[]|nil screen-space HmGui overlay bounds recorded each frame

--- Work out the layout's fixed numbers from the walked entries: where the
--- star is, the compression, which entries are planets and how far each
--- planet's neighbourhood reaches.
---@param state SystemMapState
function SystemMap:_buildLayout(state)
    ---@type SystemMapLayout
    local layout = { planets = {}, zone = {}, knots = {}, step = 1, neighbourhood = 32 }
    local star = nil
    for _, entry in ipairs(state.entities) do
        if entry.isStar then star = entry end
    end
    layout.star = star
    local sx, sz = 0, 0
    if star then sx, sz = star.pos.x, star.pos.z end

    -- How far each planet's things reach from it
    ---@type table<string, number>
    local reach = {}
    for _, entry in ipairs(state.entities) do
        local parent = entry._parentEntity
        if parent and not entry.isStar then
            local key = tostring(parent)
            local r = entry.orbitRadius and entry.orbitRadius > 0
                and entry.orbitRadius + (entry.beltWidth or 0) * 0.5
                or (entry.parentPos and math.sqrt((entry.pos.x - entry.parentPos.x) ^ 2
                    + (entry.pos.z - entry.parentPos.z) ^ 2)) or 0
            reach[key] = math.max(reach[key] or 0, r)
        end
    end

    -- The star's orbits, innermost first: each gets an even step out from
    -- the star (orbits within a few percent of each other share one)
    ---@type number[]
    local radii = {}
    for _, entry in ipairs(state.entities) do
        if entry.isPlanet or (entry.isBelt and not entry.isRing) then
            local r = entry.isBelt and entry.orbitRadius
                or math.sqrt((entry.pos.x - sx) ^ 2 + (entry.pos.z - sz) ^ 2)
            if r and r > 0 then radii[#radii + 1] = r end
        end
        if entry.isPlanet then
            layout.planets[#layout.planets + 1] = entry
            layout.zone[entry] = math.max((entry.scale or 0) * 8, (reach[tostring(entry.entity)] or 0) * 1.25)
        end
    end
    table.sort(radii)
    ---@type number[]
    local knots = { 0 }
    for _, r in ipairs(radii) do
        if r > knots[#knots] * 1.04 then knots[#knots + 1] = r end
    end
    if #knots == 1 then knots[2] = 1 end
    layout.knots = knots
    layout.step = LAYOUT_RADIUS / (#knots - 1)

    -- A neighbourhood is as big as the room between neighbouring orbits allows
    layout.neighbourhood = math.max(32, math.min(115, layout.step * 0.45))
    state.layout = layout
end

--- Map distance from the star for a world distance (schematic): the orbits
--- evenly spaced, in between in proportion, past the outermost slowly
--- (log) so a far gate stays near.
---@param layout SystemMapLayout
---@param r number
---@return number
function SystemMap:_radial(layout, r)
    local knots, step = layout.knots, layout.step
    r = math.max(0, r)
    local n = #knots
    for i = 2, n do
        if r <= knots[i] then
            return step * ((i - 2) + (r - knots[i - 1]) / (knots[i] - knots[i - 1]))
        end
    end
    local last = knots[n] - knots[n - 1]
    return step * ((n - 1) + math.log(1 + (r - knots[n]) / last))
end

--- Map units per world unit inside a planet's neighbourhood.
---@param state SystemMapState
---@param planet SystemMapEntry
---@return number
function SystemMap:localScale(state, planet)
    local layout = state.layout
    if not layout then return 1 end
    local zone = layout.zone[planet]
    return zone and zone > 0 and layout.neighbourhood / zone or 1
end

--- Each frame: where each planet is on the map (they orbit).
---@param state SystemMapState
function SystemMap:_updateLayout(state)
    local layout = state.layout
    if not layout then return end
    layout.planetMap = layout.planetMap or {}
    for _, planet in ipairs(layout.planets) do
        local mx, mz = self:_starProject(state, planet.pos.x, planet.pos.z)
        local m = layout.planetMap[planet] or {}
        m[1], m[2] = mx, mz
        layout.planetMap[planet] = m
    end
end

--- The compressed position about the star alone.
---@param state SystemMapState
---@param wx number
---@param wz number
---@return number mx, number mz
function SystemMap:_starProject(state, wx, wz)
    local layout = state.layout
    if not layout then return wx, wz end
    local star = layout.star
    local sx, sz = 0, 0
    if star then sx, sz = star.pos.x, star.pos.z end
    local dx, dz = wx - sx, wz - sz
    local r = math.sqrt(dx * dx + dz * dz)
    if r < 1e-9 then return sx, sz end
    local k = self:_radial(layout, r) / r
    return sx + dx * k, sz + dz * k
end

--- Where a world point (x, z) is on the map.
---@param state SystemMapState
---@param wx number
---@param wz number
---@return number mx, number mz
function SystemMap:project(state, wx, wz)
    local layout = state.layout
    if not state.schematic or not layout then return wx, wz end
    local mx, mz = self:_starProject(state, wx, wz)
    -- Inside (or near) a planet's neighbourhood: magnified about the planet
    local best, bestShare = nil, math.huge
    for _, planet in ipairs(layout.planets) do
        local zone = layout.zone[planet]
        local d = math.sqrt((wx - planet.pos.x) ^ 2 + (wz - planet.pos.z) ^ 2)
        local share = d / zone
        if share < 1.6 and share < bestShare then best, bestShare = planet, share end
    end
    if best and layout.planetMap and layout.planetMap[best] then
        local pm = layout.planetMap[best]
        local k = self:localScale(state, best)
        local lx = pm[1] + (wx - best.pos.x) * k
        local lz = pm[2] + (wz - best.pos.z) * k
        local w = smooth((bestShare - 1.0) / 0.6)
        return lx + (mx - lx) * w, lz + (mz - lz) * w
    end
    return mx, mz
end

--- A world point on screen.
---@param state SystemMapState
---@param cx number the map's centre on screen
---@param cy number
---@param p Position|{ x: number, z: number } {x, z}
---@return number, number
function SystemMap:toScreen(state, cx, cy, p)
    local mx, mz = self:project(state, p.x, p.z)
    return cx + (mx + state.panX) * state.zoom, cy + (mz + state.panY) * state.zoom
end

--- A belt or ring on screen: its centre, and its inner, outer and middle
--- radii.
---@return number ocx, number ocy, number inner, number outer, number mid
---@param state SystemMapState
---@param cx number the map's centre on screen
---@param cy number
---@param entry SystemMapEntry the belt's map entry
function SystemMap:beltOnScreen(state, cx, cy, entry)
    local half = (entry.beltWidth or entry.orbitRadius * 0.1) * 0.5
    local ocx, ocy, mid = self:orbitOnScreen(state, cx, cy, entry)
    local _, _, inner = self:orbitOnScreen(state, cx, cy, entry, math.max(0, entry.orbitRadius - half))
    local _, _, outer = self:orbitOnScreen(state, cx, cy, entry, entry.orbitRadius + half)
    -- Never thinner than a stroke, so a narrow belt still reads
    if outer - inner < 4 then inner, outer = mid - 2, mid + 2 end
    return ocx, ocy, math.max(1, inner), outer, mid
end

--- The centre on screen and the radius on screen of an entry's orbit (a
--- belt's or ring's middle line): about its planet, or the star.
---@param state SystemMapState
---@param cx number
---@param cy number
---@param entry SystemMapEntry
---@param radius number|nil world radius (default the entry's orbit)
---@return number ocx, number ocy, number screenRadius
function SystemMap:orbitOnScreen(state, cx, cy, entry, radius)
    radius = radius or entry.orbitRadius or 0
    local centre = entry.parentPos or (state.layout and state.layout.star and state.layout.star.pos)
        or { x = 0, z = 0 }
    local ocx, ocy = self:toScreen(state, cx, cy, centre)
    if not state.schematic or not state.layout then
        return ocx, ocy, radius * state.zoom
    end
    local parent = entry._parentPlanet
    if parent then
        return ocx, ocy, radius * self:localScale(state, parent) * state.zoom
    end
    return ocx, ocy, self:_radial(state.layout, radius) * state.zoom
end

---@param config {zoom: number|nil, minZoom: number|nil, maxZoom: number|nil, zoomSpeed: number|nil, panSpeed: number|nil}|nil
---@return SystemMapState state
function SystemMap:create(config)
    config = config or {}
    ---@type SystemMapState
    return {
        enabled    = false,
        schematic  = true, -- the readable layout (see above); false: true scale
        panX       = 0,
        panY       = 0,
        zoom       = config.zoom or 0.001,
        zoomTarget = config.zoom or 0.001,
        minZoom    = config.minZoom or 0.0000001,
        maxZoom    = config.maxZoom or 1.0,
        zoomSpeed  = config.zoomSpeed or 0.15,
        panSpeed   = config.panSpeed or 500,
        entities   = {},
        shipEntity = nil,
        selected   = nil,    -- currently selected entity entry
        autopilotPos = nil,  -- current autopilot destination (Position or nil)
        dragging   = false,
        lastMouseX = 0,
        lastMouseY = 0,
        overlayRects = nil,
    }
end

--- Collect all entities with positions from the star system hierarchy
---@param state SystemMapState
---@param rootEntity Entity
---@param shipEntity Entity|nil
---@param npcEntries SystemMapNpcEntry[]|nil the NPC ships ({entity, label, color}), refreshed when the snapshot changes
function SystemMap:collectEntities(state, rootEntity, shipEntity, npcEntries)
    local rebuiltStatic = false
    -- Full tree walk only on first call or explicit invalidation
    if not state._entityListBuilt then
        state.entities = {}
        state.shipEntity = shipEntity
        state._planetIdx = 0
        state._planetEntries = {}
        self:_walk(state, rootEntity, nil)
        self:_buildLayout(state)

        -- Add ship
        if shipEntity and shipEntity:isValid() then
            local rbCmp = shipEntity:get(PhysicsComponents.RigidBody)
            if rbCmp and rbCmp:getRigidBody() then
                local pos = rbCmp:getRigidBody():getPos()
                table.insert(state.entities, {
                    entity = shipEntity,
                    label  = "Player Ship",
                    pos    = pos,
                    scale  = rbCmp:getRigidBody():getBoundingRadius(),
                    color  = { 0.2, 1.0, 0.2 },
                    size   = 6,
                })
            end
        end
        state._entityListBuilt = true
        state._staticCount = #state.entities
        state._npcEntries = {}
        state._lastNpcEntries = nil
        rebuiltStatic = true
    end

    -- The sensor entries come and go: after the static entries, refreshed
    -- whenever the sensor snapshot changes (or static entries were rebuilt).
    -- Only the main ones: sites found by scanning and bounty targets, not
    -- every ship or signal. Each keeps its entry table, so a selection of it
    -- holds; a selected one that is gone is deselected.
    if rebuiltStatic or npcEntries ~= state._lastNpcEntries then
        for i = #state.entities, (state._staticCount or #state.entities) + 1, -1 do
            state.entities[i] = nil
        end
        ---@type table<Entity, SystemMapEntry>
        local live = {}
        for _, npc in ipairs(npcEntries or {}) do
            if not npc.entity or not npc.entity:isValid() then goto next_npc end
            local kind = PoiIcons.kindOfEntry(npc)
            local isShip = kind == nil or kind == "signal" or kind:find("^ship%-") ~= nil
            if isShip and not npc.bounty then goto next_npc end
            local entry = state._npcEntries[npc.entity]
            if not entry then
                entry = { entity = npc.entity, isNpc = true, size = 4, labelPriority = 30, pos = Position(), scale = 0, color = { 1, 1, 1 } }
                state._npcEntries[npc.entity] = entry
            end
            local rbCmp = npc.entity:get(PhysicsComponents.RigidBody)
            local body = rbCmp and rbCmp:getRigidBody()
            if body then
                entry.label = npc.label
                entry.color = npc.color or entry.color
                entry.poi = kind
                -- Testing (debug.revealShips): hostiles big, red, always named
                local game = Meridian
                local hostile = not npc.signature and game and game.isHostileFaction and game:isHostileFaction(npc.faction)
                if Config.game.debug and Config.game.debug.revealShips and hostile then
                    entry.color = { 1.0, 0.25, 0.2 }
                    entry.size = 10
                    entry.labelPriority = 90
                    entry.alwaysLabel = true
                else
                    entry.size = 4
                    entry.labelPriority = 30
                    entry.alwaysLabel = nil
                end
                entry.pos = body:getPos()
                -- A signature is drawn where the sensors put it, not where it is
                entry.offset = npc.offset
                if npc.offset then
                    local p = entry.pos
                    entry.pos = Position(p.x + npc.offset.x, p.y + npc.offset.y, p.z + npc.offset.z)
                end
                entry.scale = body:getBoundingRadius()
                live[npc.entity] = entry
                table.insert(state.entities, entry)
            end
            ::next_npc::
        end
        for entity in pairs(state._npcEntries) do
            if not live[entity] then state._npcEntries[entity] = nil end
        end
        if state.selected and state.selected.isNpc and not live[state.selected.entity] then
            state.selected = nil
        end
        state._lastNpcEntries = npcEntries
    end

    -- Cheap per-frame position update (no tree walk)
    for _, entry in ipairs(state.entities) do
        if entry.entity and entry.entity:isValid() then
            local rbCmp = entry.entity:get(PhysicsComponents.RigidBody)
            if rbCmp and rbCmp:getRigidBody() then
                entry.pos = rbCmp:getRigidBody():getPos()
                -- A signature stays where the sensors put it
                local o = entry.offset
                if o then entry.pos = Position(entry.pos.x + o.x, entry.pos.y + o.y, entry.pos.z + o.z) end
            elseif not entry.isBelt then
                local transform = entry.entity:get(PhysicsComponents.Transform)
                if transform then entry.pos = transform:getPos() end
            end
        end
        -- Update parent position too (for rings/moons)
        if entry.parentPos and entry._parentEntity and entry._parentEntity:isValid() then
            local pRb = entry._parentEntity:get(PhysicsComponents.RigidBody)
            if pRb and pRb:getRigidBody() then
                entry.parentPos = pRb:getRigidBody():getPos()
            end
        end
    end

    self:_updateLayout(state)

    -- Auto-fit on first open only (not every collectEntities call)
    if not state.hasAutoFit and #state.entities > 0 and state.schematic and state.layout then
        -- The whole layout, centred on the star
        state.hasAutoFit = true
        local star = state.layout.star
        state.panX = star and -star.pos.x or 0
        state.panY = star and -star.pos.z or 0
        local screenSize = math.min(Window:width(), Window:height()) * 0.85
        state.zoom = screenSize / (LAYOUT_RADIUS * 2.1)
        state.zoomTarget = state.zoom
    end
    if not state.hasAutoFit and #state.entities > 0 then
        state.hasAutoFit = true
        local minX, maxX, minZ, maxZ = math.huge, -math.huge, math.huge, -math.huge
        for _, entry in ipairs(state.entities) do
            local p = entry.pos
            if p.x < minX then minX = p.x end
            if p.x > maxX then maxX = p.x end
            if p.z < minZ then minZ = p.z end
            if p.z > maxZ then maxZ = p.z end
        end
        local cx = (minX + maxX) / 2
        local cz = (minZ + maxZ) / 2
        local spanX = maxX - minX
        local spanZ = maxZ - minZ
        local span = math.max(spanX, spanZ, 1)

        state.panX = -cx
        state.panY = -cz
        -- Fit with 20% padding
        local screenSize = math.min(Window:width(), Window:height()) * 0.8
        state.zoom = screenSize / span
        state.zoomTarget = state.zoom
    end
end

---@param state SystemMapState
---@param entity Entity
---@param parentPos Position|nil
---@param parentEntity Entity|nil
function SystemMap:_walk(state, entity, parentPos, parentEntity)
    local name = tostring(entity)
    local transform = entity:get(PhysicsComponents.Transform)

    if transform then
        local pos = transform:getPos()
        local scale = transform:getScale()
        local label, color, pointSize, isMoon, isBelt = nil, nil, nil, false, false

        local isStar, isPlanet, isRing, isStation, isGate = false, false, false, false, false
        if name:find("StarEntity") then
            isStar = true
            label = "Star"
            color = { 1.0, 0.9, 0.3 }
            pointSize = 24
        elseif name:find("PlanetEntity") then
            state._planetIdx = state._planetIdx + 1
            isPlanet = true
            label = "Planet " .. state._planetIdx
            color = { 0.35, 0.68, 1.0 }
            pointSize = 14
        elseif name:find("MoonEntity") then
            label = "Moon"
            color = { 0.72, 0.75, 0.80 }
            pointSize = 7
            isMoon = true
        elseif name:find("SpaceStationEntity") then
            label = "Station"
            color = { 1.0, 0.58, 0.16 }
            pointSize = 11
            isStation = true
        elseif name:find("JumpGateEntity") then
            local nameCmp = entity:get(CoreComponents.Name)
            label = nameCmp and nameCmp:getName() or "Jump Gate"
            color = { 0.35, 0.90, 1.0 }
            pointSize = 11
            isGate = true
        elseif name:find("AsteroidBeltEntity") then
            label = "Asteroid Belt"
            color = { 0.75, 0.55, 0.32 }
            pointSize = 4
            isBelt = true
        elseif name:find("AsteroidRingEntity") then
            label = "Asteroid Ring"
            isRing = true
            color = { 0.65, 0.55, 0.42 }
            pointSize = 4
            isBelt = true  -- drawn as a belt: a band about its planet
        end
        -- (A single asteroid is not on the map: its belt is)

        if label then
            -- Celestials by their names (Vega II, Vega II a)
            if not name:find("SpaceStationEntity") and not name:find("JumpGateEntity") then
                label = require("Modules.CelestialObjects.Managers.CelestialNames"):of(entity, label)
            end
            local rbCmp = entity:get(PhysicsComponents.RigidBody)
            if rbCmp and rbCmp:getRigidBody() then
                pos = rbCmp:getRigidBody():getPos()
                scale = rbCmp:getRigidBody():getBoundingRadius()
            end

            local orbitCmp = entity:get(SpatialComponents.Orbit)
            local orbitRadius = orbitCmp and orbitCmp:getOrbitRadius() or 0
            -- For rings without Orbit component, read from AsteroidBeltComponent
            if orbitRadius == 0 and isBelt then
                local beltCmp = entity:get(CelestialComponents.AsteroidBelt)
                if beltCmp then orbitRadius = beltCmp:getOrbitRadius() end
            end

            state._planetEntries = state._planetEntries or {}
            table.insert(state.entities, {
                entity      = entity,
                label       = label,
                pos         = pos,
                scale       = scale,
                orbitRadius = orbitRadius,
                color       = color,
                size        = pointSize,
                isMoon      = isMoon,
                isBelt      = isBelt,
                isStar      = isStar,
                isPlanet    = isPlanet,
                isRing      = isRing,
                isStation   = isStation,
                isGate      = isGate,
                -- Planets are walked before their children: the planet's entry
                _parentPlanet = parentEntity and state._planetEntries and state._planetEntries[parentEntity] or nil,
                beltWidth   = isBelt and (entity:get(SpatialComponents.Width) and entity:get(SpatialComponents.Width):getWidth() or 0) or nil,
                parentPos   = parentPos,
                _parentEntity = parentEntity,
            })
        end

        if label and isPlanet then
            state._planetEntries[entity] = state.entities[#state.entities]
        end

        local childrenCmp = entity:get(CoreComponents.Children)
        if childrenCmp then
            for child in childrenCmp:iterChildren() do
                self:_walk(state, child, pos, entity)
            end
        end
    else
        local childrenCmp = entity:get(CoreComponents.Children)
        if childrenCmp then
            for child in childrenCmp:iterChildren() do
                self:_walk(state, child, parentPos, parentEntity)
            end
        end
    end
end

---@param state SystemMapState
---@param mx number
---@param my number
---@return boolean
local function isOverOverlay(state, mx, my)
    local rects = state.overlayRects
    if not rects then return false end
    for i = 1, #rects do
        local r = rects[i]
        if mx >= r.x and mx <= r.x + r.w and my >= r.y and my <= r.y + r.h then
            return true
        end
    end
    return false
end

--- Handle input for the map (pan, zoom, click)
---@param state SystemMapState
---@param dt number
function SystemMap:updateInput(state, dt)
    if not state.enabled then return end

    local MapActions = require("Input.ActionBindings.MapActions")
    MapActions.Zoom:update(dt)
    MapActions.Pan:update(dt)
    MapActions.Drag:update(dt)
    MapActions.Select:update(dt)

    local mp = Input:mouse():position()
    local overOverlay = isOverOverlay(state, mp.x, mp.y)

    -- Zoom with mouse wheel (ignored when cursor is over an HmGui overlay panel)
    local scrollY = MapActions.Zoom:get()
    if not overOverlay and math.abs(scrollY) > 0.001 then
        state.zoomTarget = Math.Clamp(
            state.zoomTarget * math.exp(state.zoomSpeed * scrollY),
            state.schematic and 0.02 or state.minZoom, state.schematic and 400 or state.maxZoom)
    end

    -- Smooth interpolation in log space
    local logCurrent = math.log(state.zoom)
    local logTarget = math.log(state.zoomTarget)
    local diff = logTarget - logCurrent
    if math.abs(diff) > 0.0001 then
        state.zoom = math.exp(logCurrent + diff * math.min(1, 12 * dt))
    else
        state.zoom = state.zoomTarget
    end

    -- Pan with middle mouse or right mouse drag (don't start pan over overlays)
    if (MapActions.Pan:isDown() or MapActions.Drag:isDown()) and (state.dragging or not overOverlay) then
        if state.dragging then
            local dx = mp.x - state.lastMouseX
            local dy = mp.y - state.lastMouseY
            state.panX = state.panX + dx / state.zoom
            state.panY = state.panY + dy / state.zoom
            state.selected = nil
        end
        state.dragging = true
    else
        state.dragging = false
    end
    state.lastMouseX = mp.x
    state.lastMouseY = mp.y

    -- Follow selected: use clickPos (belt nav target) or entity position
    if state.selected and not state.dragging then
        -- A point picked on a ring moves with its planet
        if state.selected._clickLocalX and state.selected.parentPos then
            state.selected.clickPos = Position(
                state.selected.parentPos.x + state.selected._clickLocalX,
                0,
                state.selected.parentPos.z + state.selected._clickLocalZ)
        end

        ---@type number, number
        local targetPanX, targetPanY
        if state.selected.clickPos then
            local mx, mz = self:project(state, state.selected.clickPos.x, state.selected.clickPos.z)
            targetPanX, targetPanY = -mx, -mz
        else
            local pos = state.selected.pos
            local rbCmp = state.selected.entity:get(PhysicsComponents.RigidBody)
            if rbCmp and rbCmp:getRigidBody() then
                pos = rbCmp:getRigidBody():getPos()
                state.selected.pos = pos
            end
            local mx, mz = self:project(state, pos.x, pos.z)
            targetPanX, targetPanY = -mx, -mz
        end
        local f = math.min(1, 6 * dt)
        state.panX = state.panX + (targetPanX - state.panX) * f
        state.panY = state.panY + (targetPanY - state.panY) * f
    end

    -- Always schematic (non-to-scale) for clear readability
    state.schematic = true

    -- Click to select nearest entity (ignored inside HmGui overlay panels)
    if MapActions.Select:isPressed() and not overOverlay then
        local sx = Window:width()
        local sy = Window:height()
        local hx, hy = sx / 2, sy / 2
        local bestDist = 625
        local bestEntry = nil
        local bestClickPos = nil

        for _, entry in ipairs(state.entities) do
            -- Skip hidden moons
            if entry.isMoon and entry.orbitRadius then
                local _, _, moonScreenRadius = self:orbitOnScreen(state, hx, hy, entry)
                if moonScreenRadius < MOON_ORBIT_PX then goto next_click end
            end

            if entry.isBelt and entry.orbitRadius and entry.orbitRadius > 0 then
                -- A belt or ring: anywhere on its band, the point of its
                -- middle line under the cursor
                local ocx, ocy, innerR, outerR = self:beltOnScreen(state, hx, hy, entry)
                local mdx = mp.x - ocx
                local mdy = mp.y - ocy
                local mouseDistFromCenter = math.sqrt(mdx * mdx + mdy * mdy)
                local clickPad = 10
                if mouseDistFromCenter >= innerR - clickPad and mouseDistFromCenter <= outerR + clickPad then
                    local d = 400  -- after anything with an icon near the cursor
                    if d < bestDist then
                        bestDist = d
                        local angle = math.atan2(mdy, mdx)
                        local centerX = entry.parentPos and entry.parentPos.x or 0
                        local centerZ = entry.parentPos and entry.parentPos.z or 0
                        bestEntry = entry
                        bestClickPos = Position(
                            centerX + math.cos(angle) * entry.orbitRadius,
                            0,
                            centerZ + math.sin(angle) * entry.orbitRadius)
                    end
                end
            else
                local screenX, screenY = self:toScreen(state, hx, hy, entry.pos)
                local dx = mp.x - screenX
                local dy = mp.y - screenY
                local d = dx * dx + dy * dy
                if d < bestDist then
                    bestDist = d
                    bestEntry = entry
                    bestClickPos = nil  -- non-belt entity: clear belt click position
                end
            end
            ::next_click::
        end
        if bestEntry then
            bestEntry.clickPos = bestClickPos
            if bestClickPos and bestEntry.parentPos then
                bestEntry._clickLocalX = bestClickPos.x - bestEntry.parentPos.x
                bestEntry._clickLocalZ = bestClickPos.z - bestEntry.parentPos.z
            else
                bestEntry._clickLocalX = nil
                bestEntry._clickLocalZ = nil
            end
        end
        state.selected = bestEntry
    end
end

--- How big a world radius about an entry is on screen: the star's on the
--- compressed radial scale, a planet's or moon's on its neighbourhood's.
---@param state SystemMapState
---@param entry SystemMapEntry
---@param radius number world units
---@return number pixels
function SystemMap:radiusOnScreen(state, entry, radius)
    if not state.schematic or not state.layout then return radius * state.zoom end
    if entry.isStar then return self:_radial(state.layout, radius) * state.zoom end
    local planet = entry.isPlanet and entry or entry._parentPlanet
    return radius * (planet and self:localScale(state, planet) or 1) * state.zoom
end

-- The gravity wells: the edge (where the drive cap starts) faint blue, and
-- the depth past which hostile ships can interdict the drive faint red.
local WELL_EDGE = { 0.45, 0.70, 1.00, 0.10 }
local WELL_INTERDICT = { 1.00, 0.40, 0.30, 0.12 }

--- Draw the wells of the star, planets and moons on the map.
---@param state SystemMapState
---@param cx number the map's centre on screen
---@param cy number
---@param x number the map's rectangle
---@param y number
---@param sx number
---@param sy number
function SystemMap:drawWells(state, cx, cy, x, y, sx, sy)
    local GravityWellSystem = require("Modules.Physics.Systems.GravityWellSystem")
    ---@type table<Entity, { parentEntity: Entity, radius: number }>
    local byEntity = {}
    for _, zone in ipairs(GravityWellSystem.zones) do byEntity[zone.parentEntity] = zone end
    local minDepth = Config.game.gravityWells.interdiction.minDepth
    local maxQuad = math.max(sx, sy) * 4
    ---@param ocx number
    ---@param ocy number
    ---@param r number
    ---@param c number[]
    local function ring(ocx, ocy, r, c)
        if r < 6 or r * 2 > maxQuad then return end
        if ocx + r < x or ocx - r > x + sx or ocy + r < y or ocy - r > y + sy then return end
        local pad = 8
        shapeColor.r, shapeColor.g, shapeColor.b, shapeColor.a = c[1], c[2], c[3], c[4]
        Imm.Shape(Shape.Ring, ocx - r - pad, ocy - r - pad, 2 * r + 2 * pad, 2 * r + 2 * pad, shapeColor, r)
    end
    for _, entry in ipairs(state.entities) do
        local zone = (entry.isStar or entry.isPlanet or entry.isMoon) and byEntity[entry.entity]
        if zone and entry.pos then
            local ocx, ocy = self:toScreen(state, cx, cy, entry.pos)
            ring(ocx, ocy, self:radiusOnScreen(state, entry, zone.radius), WELL_EDGE)
            -- Depth (log scale, 0 at the edge, 1 at the surface): where it passes minDepth
            local body = entry.scale or 0
            if body > 0 and zone.radius > body then
                local d = zone.radius * (body / zone.radius) ^ minDepth
                ring(ocx, ocy, self:radiusOnScreen(state, entry, d), WELL_INTERDICT)
            end
        end
    end
end

local AREA_FILL_ALPHA = 0.05
local AREA_EDGE_ALPHA = 0.35
local AREA_TEXT = { 0.70, 0.78, 0.85 }

--- The rough places of what the sensors have not found yet (salvage, gas
--- and radiation zones, anomalies): a faint disc and its edge, named.
---@param state SystemMapState
---@param cx number the map's centre on screen
---@param cy number
---@param x number the map's rectangle
---@param y number
---@param sx number
---@param sy number
function SystemMap:drawAreas(state, cx, cy, x, y, sx, sy)
    local game = Meridian
    if not (game and game.mapAreas) then return end
    local maxQuad = math.max(sx, sy) * 4
    for _, area in ipairs(game:mapAreas()) do
        local amx, amz = self:project(state, area.x, area.z)
        local ax, ay = cx + (amx + state.panX) * state.zoom, cy + (amz + state.panY) * state.zoom
        -- The map is not to scale: the widest the circle's edge lands from its centre
        local r = 0
        for _, d in ipairs({ { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }) do
            local mx, mz = self:project(state, area.x + d[1] * area.radius, area.z + d[2] * area.radius)
            local ex, ey = cx + (mx + state.panX) * state.zoom, cy + (mz + state.panY) * state.zoom
            r = math.max(r, math.sqrt((ex - ax) ^ 2 + (ey - ay) ^ 2))
        end
        if r >= 6 and r * 2 <= maxQuad
            and ax + r > x and ax - r < x + sx and ay + r > y and ay - r < y + sy then
            local c = area.color
            DrawEx.Circle(ax, ay, r, Color(c[1], c[2], c[3], AREA_FILL_ALPHA))
            local pad = 8
            shapeColor.r, shapeColor.g, shapeColor.b, shapeColor.a = c[1], c[2], c[3], AREA_EDGE_ALPHA
            Imm.Shape(Shape.Ring, ax - r - pad, ay - r - pad, 2 * r + 2 * pad, 2 * r + 2 * pad, shapeColor, r)
            local areaFontSize = EdgeStyle.screenFontSize(EdgeStyle.type.mono)
            local areaTextH = math.max(14, areaFontSize + 2)
            DrawEx.TextAlpha('FiraMono', area.label, areaFontSize, ax - 100, ay - r - areaTextH - 2, 200, areaTextH,
                AREA_TEXT[1], AREA_TEXT[2], AREA_TEXT[3], 0.8, 0.5, 0.5)
        end
    end
end

--- Draw the system map overlay
---@param state SystemMapState
---@param x number
---@param y number
---@param sx number
---@param sy number
function SystemMap:draw(state, x, y, sx, sy)
    if not state.enabled then return end

    local hx, hy = sx / 2, sy / 2
    local cx, cy = x + hx, y + hy

    -- Background (use SimpleRect — DrawEx.Rect uses additive blend which can't darken)
    DrawEx.SimpleRect(x, y, sx, sy, Color(0.016, 0.024, 0.04, 1.0))

    -- (Title, controls: MapFrame, drawn over the map by the game state)
    local labels = MapLabels.begin()

    -- Draw orbit rings using the ring shader with correctly sized quad
    for _, entry in ipairs(state.entities) do
        if entry.orbitRadius and entry.orbitRadius > 0 and not entry.isBelt then
            -- Orbit center: parent position or star
            local ocx, ocy, ringScreenRadius = self:orbitOnScreen(state, cx, cy, entry)
            if ringScreenRadius > (entry.isMoon and MOON_ORBIT_PX or 2) then

                local c = entry.isMoon
                    and { r = 1.0, g = 1.0, b = 1.0, a = 0.06 }
                    or  { r = 1.0, g = 1.0, b = 1.0, a = 0.13 }

                local r = ringScreenRadius
                -- Skip if ring quad is off screen or too large
                local maxQuadSize = math.max(sx, sy) * 4
                if r * 2 < maxQuadSize
                   and ocx + r > x and ocx - r < x + sx
                   and ocy + r > y and ocy - r < y + sy then
                    local pad = 8
                    shapeColor.r, shapeColor.g, shapeColor.b, shapeColor.a = c.r, c.g, c.b, c.a
                    Imm.Shape(Shape.Ring, ocx - r - pad, ocy - r - pad, 2 * r + 2 * pad, 2 * r + 2 * pad,
                        shapeColor, r)
                end
            end
        end
    end

    self:drawWells(state, cx, cy, x, y, sx, sy)
    self:drawAreas(state, cx, cy, x, y, sx, sy)

    -- Draw asteroid belt/ring as solid filled annulus
    for _, entry in ipairs(state.entities) do
        if entry.isBelt and entry.orbitRadius and entry.orbitRadius > 0 then
            local ocx, ocy, innerR, outerR, beltScreenRadius = self:beltOnScreen(state, cx, cy, entry)
            if beltScreenRadius > 2 then

                -- Skip if annulus quad is entirely off screen
                if ocx + outerR > x and ocx - outerR < x + sx
                   and ocy + outerR > y and ocy - outerR < y + sy then
                    -- Cap quad size to avoid GPU fillrate issues on huge rings
                    local maxQuadSize = math.max(sx, sy) * 4
                    if outerR * 2 < maxQuadSize then
                        local pad = 4
                        local totalSize = 2 * outerR + 2 * pad
                        local ec = Color.from(entry.color, 0.25)
                        shapeColor.r, shapeColor.g, shapeColor.b, shapeColor.a =
                            ec.r, ec.g, ec.b, ec.a
                        Imm.Shape(Shape.Annulus, ocx - outerR - pad, ocy - outerR - pad, totalSize, totalSize,
                            shapeColor, innerR, outerR)
                    end
                end
            end
        end
    end

    -- Draw entities
    ---@type number|nil, number|nil
    local shipX, shipY
    for _, entry in ipairs(state.entities) do
        -- The player's ship: a marker over everything, after the loop
        if entry.entity == state.shipEntity then
            shipX, shipY = self:toScreen(state, cx, cy, entry.pos)
            goto next_map_entity
        end

        -- Moons only zoomed well in on their planet: their orbit
        -- MOON_ORBIT_PX pixels in radius on the screen
        if entry.isMoon and entry.parentPos then
            local _, _, parentScreenDist = self:orbitOnScreen(state, cx, cy, entry)
            if parentScreenDist < MOON_ORBIT_PX then goto next_map_entity end
        end

        -- Belt entities: draw label at top of ring, not as a point
        if entry.isBelt and entry.orbitRadius and entry.orbitRadius > 0 then
            local ocx, ocy, _, outerR = self:beltOnScreen(state, cx, cy, entry)
            local beltScreenR = outerR
            if beltScreenR > 10 then
                local c = entry.color
                MapLabels.add(labels, {
                    text = entry.label, x = ocx, y = ocy - beltScreenR, anchor = 2,
                    priority = MapLabels.priorityOf(entry.entity),
                    always = state.selected ~= nil and state.selected.entity == entry.entity,
                    color = { c[1], c[2], c[3], 0.7 },
                })
            end
            goto next_map_entity
        end

        local pos = entry.pos
        local screenX, screenY = self:toScreen(state, cx, cy, pos)

        if screenX >= x - 50 and screenX <= x + sx + 50 and
           screenY >= y - 50 and screenY <= y + sy + 50 then

            local c = entry.color

            -- Its icon (UI/PoiIcons), the same as over the game world
            local kind = entry.poi or PoiIcons.kindOf(entry.entity)
            local r = PoiIcons.isPlanet(kind) and PLANET_ICON_R or ICON_R[kind] or math.max(6, (entry.size or 7) * 0.6)
            local ps = r * 2
            -- A bounty target in its gold; the rest in their kind's colour (a
            -- planet in its family's)
            local tint = entry.isNpc and c or nil
            if not tint then c = PoiIcons.COLORS[kind] or c end
            PoiIcons.draw(kind, screenX, screenY, r, tint, 1)

            local isHome = Meridian and Meridian.isHomeEntity and Meridian:isHomeEntity(entry.entity)
            if isHome then
                local hc = Color(0.32, 0.92, 0.85, 0.95)
                DrawEx.Ring(screenX, screenY, r + 4, Color(0.32, 0.92, 0.85, 0.9), false)
                -- Small crisp house glyph above the home station icon
                local homeX, homeY = screenX, screenY - r - 10
                DrawEx.SimpleLine(homeX - 5, homeY + 1, homeX, homeY - 4, hc, 1.5)
                DrawEx.SimpleLine(homeX, homeY - 4, homeX + 5, homeY + 1, hc, 1.5)
                DrawEx.SimpleLine(homeX - 3.5, homeY + 0.5, homeX - 3.5, homeY + 5, hc, 1.4)
                DrawEx.SimpleLine(homeX + 3.5, homeY + 0.5, homeX + 3.5, homeY + 5, hc, 1.4)
                DrawEx.SimpleLine(homeX - 3.5, homeY + 5, homeX + 3.5, homeY + 5, hc, 1.4)
            end

            -- Draw selection ring
            if state.selected and state.selected.entity == entry.entity then
                DrawEx.Ring(screenX, screenY, r + 6,
                    Color(0.25, 0.82, 0.75, 1.0), true)
            end

            -- Label: placed with the others after the loop, clear of them
            local isSelected = state.selected ~= nil and state.selected.entity == entry.entity
            MapLabels.add(labels, {
                text = isHome and ((entry.label or "") .. "  [HOME]") or (entry.label or ""),
                x = screenX, y = screenY, anchor = ps / 2 + (isSelected and 6 or 0),
                priority = isHome and 90 or (entry.labelPriority or MapLabels.priorityOf(entry.entity)),
                always = isSelected or isHome or entry.alwaysLabel == true,
                color = isHome and { 0.32, 0.92, 0.85, 0.98 } or { c[1], c[2], c[3], 0.9 },
            })
        end
        ::next_map_entity::
    end
    -- Draw autopilot nav: target marker + intercept marker + flight lines,
    -- submitting callouts to MapLabels before MapLabels.draw for collision avoidance.
    local targetPos, interceptPos = state.autopilotTargetPos, state.autopilotPos
    local selected = state.selected
    if targetPos then
        local tp = targetPos
        local tpx, tpy = self:toScreen(state, cx, cy, tp)
        local ms = 6
        DrawEx.SimpleRect(tpx - ms, tpy - 0.5, ms * 2, 1, Color(0.25, 0.82, 0.75, 0.9))
        DrawEx.SimpleRect(tpx - 0.5, tpy - ms, 1, ms * 2, Color(0.25, 0.82, 0.75, 0.9))
        if tpx >= x - 50 and tpx <= x + sx + 50 and tpy >= y - 50 and tpy <= y + sy + 50 then
            MapLabels.add(labels, {
                text = "TARGET", x = tpx, y = tpy, anchor = ms,
                size = EdgeStyle.type.label, priority = 95, always = true,
                color = { 1.0, 0.8, 0.3, 0.9 },
            })
        end
    end
    -- Intercept marker (cyan, only if different from target)
    if interceptPos and targetPos then
        local ip = interceptPos
        local tp = targetPos
        local ipx, ipy = self:toScreen(state, cx, cy, ip)
        local tpx2, tpy2 = self:toScreen(state, cx, cy, tp)
        local sep = math.sqrt((ipx - tpx2) ^ 2 + (ipy - tpy2) ^ 2)
        if sep > 10 then
            local ms = 4
            DrawEx.SimpleRect(ipx - ms, ipy - 0.5, ms * 2, 1, Color(0.3, 0.8, 1.0, 0.7))
            DrawEx.SimpleRect(ipx - 0.5, ipy - ms, 1, ms * 2, Color(0.3, 0.8, 1.0, 0.7))
            if ipx >= x - 50 and ipx <= x + sx + 50 and ipy >= y - 50 and ipy <= y + sy + 50 then
                MapLabels.add(labels, {
                    text = "INTERCEPT", x = ipx, y = ipy, anchor = ms,
                    size = EdgeStyle.type.caption, priority = 85, always = false,
                    color = { 0.3, 0.8, 1.0, 0.7 },
                })
            end
        end
    end
    -- Selection marker (when no autopilot, just map selection)
    local selectedClick = selected and selected.clickPos
    if not targetPos and selectedClick then
        local cp = selectedClick
        local cpx, cpy = self:toScreen(state, cx, cy, cp)
        local ms = 6
        DrawEx.SimpleRect(cpx - ms, cpy - 0.5, ms * 2, 1, Color(0.25, 0.82, 0.75, 0.9))
        DrawEx.SimpleRect(cpx - 0.5, cpy - ms, 1, ms * 2, Color(0.25, 0.82, 0.75, 0.9))
        if cpx >= x - 50 and cpx <= x + sx + 50 and cpy >= y - 50 and cpy <= y + sy + 50 then
            MapLabels.add(labels, {
                text = "SELECTED", x = cpx, y = cpy, anchor = ms,
                size = EdgeStyle.type.label, priority = 95, always = true,
                color = { 0.25, 0.82, 0.75, 0.9 },
            })
        end
    end

    local shipEntity = state.shipEntity
    if interceptPos and shipEntity then
        local shipRb = shipEntity:get(PhysicsComponents.RigidBody)
        if shipRb and shipRb:getRigidBody() then
            local shipPos = shipRb:getRigidBody():getPos()
            local shipSX, shipSY = self:toScreen(state, cx, cy, shipPos)

            -- Yellow line: ship → actual target position
            if targetPos then
                local tp = targetPos
                local tSX, tSY = self:toScreen(state, cx, cy, tp)
                local tLen = math.sqrt((tSX-shipSX)^2 + (tSY-shipSY)^2)
                if tLen > 5 then
                    DrawEx.Line(shipSX, shipSY, tSX, tSY, Color(0.25, 0.82, 0.75, 0.2))
                end
            end

            -- White line: ship → predicted intercept position
            local ap = interceptPos
            local destSX, destSY = self:toScreen(state, cx, cy, ap)

            local ldx = destSX - shipSX
            local ldy = destSY - shipSY
            local len = math.sqrt(ldx * ldx + ldy * ldy)
            if len > 5 then
                -- White flight path line
                DrawEx.Line(shipSX, shipSY, destSX, destSY,
                    Color(1.0, 1.0, 1.0, 0.6))

                -- Distance + ETA label at midpoint
                local midX = (shipSX + destSX) * 0.5
                local midY = (shipSY + destSY) * 0.5
                local worldDist = math.sqrt(
                    (ap.x - shipPos.x)^2 + (ap.z - shipPos.z)^2)
                local distStr = formatDistance(worldDist)
                -- The autopilot's estimate, from its flight profile
                local apCmp = shipEntity:get(ConstructComponents.AutoPilot)
                local eta = apCmp and apCmp:isActive() and apCmp.eta or 0
                local etaStr = ""
                if eta > 0 then
                    if eta > 3600 then
                        etaStr = string.format(" | ETA %.0fh%02.0fm", math.floor(eta/3600), (eta%3600)/60)
                    elseif eta > 60 then
                        etaStr = string.format(" | ETA %.0fm%02.0fs", math.floor(eta/60), eta%60)
                    else
                        etaStr = string.format(" | ETA %.0fs", eta)
                    end
                end
                if midX >= x - 50 and midX <= x + sx + 50 and midY >= y - 50 and midY <= y + sy + 50 then
                    MapLabels.add(labels, {
                        text = distStr .. etaStr, x = midX, y = midY, anchor = 4,
                        size = EdgeStyle.type.mono, priority = 92, always = true,
                        color = { 1.0, 1.0, 1.0, 0.85 },
                    })
                end
            end
        end
    end

    local topH = MapFrame.topBarHeight()
    local bottomH = MapFrame.bottomBarHeight()
    local labelH = math.max(1, sy - topH - bottomH)
    if shipX and shipY then
        MapLabels.playerMarker(labels, shipX, shipY, x, y + topH, sx, labelH)
    end
    if state.overlayRects then
        for i = 1, #state.overlayRects do
            local r = state.overlayRects[i]
            MapLabels.reserve(labels, r.x, r.y, r.w, r.h)
        end
    end
    MapLabels.reserve(labels, x, y + sy - bottomH, sx, bottomH)
    MapLabels.draw(labels, x, y + topH, sx, labelH)

    -- Legend and selected info card are rendered in HmGui (MapOverlays)
end

local TEXT = { 0.89, 0.91, 0.93 }
local SUB = { 0.76, 0.79, 0.82 }
local DIM = { 0.55, 0.58, 0.62 }
local TEAL = { 0.25, 0.82, 0.75 }

---@param font string
---@param s string
---@param size number
---@param x number
---@param y number
---@param w number
---@param h number
---@param rgb number[]
---@param alignX number|nil
local function text(font, s, size, x, y, w, h, rgb, alignX)
    DrawEx.TextAlpha(font, s, EdgeStyle.screenFontSize(size), x, y, w, h, rgb[1], rgb[2], rgb[3], 1, alignX or 0, 0.5)
end

--- The counts of what is in the system, under a small label.
---@param state SystemMapState
---@param x number
---@param y number
function SystemMap:drawLegend(state, x, y)
    local planets, belts, stations, gates = 0, 0, 0, 0
    for _, e in ipairs(state.entities) do
        if e.isPlanet then planets = planets + 1
        elseif e.isBelt and not e.isRing then belts = belts + 1
        elseif e.isStation then stations = stations + 1
        elseif e.isGate then gates = gates + 1 end
    end
    text('RobotoMedium', "IN THIS SYSTEM", 12, x, y, 200, 14, DIM)
    local ty = y + 24
    for _, row in ipairs({ { "Planets", planets }, { "Belts", belts }, { "Stations", stations }, { "Gates", gates } }) do
        text('Roboto', row[1], 13, x, ty, 120, 20, SUB)
        text('FiraMono', tostring(row[2]), 13, x + 96, ty, 40, 20, TEXT, 1)
        ty = ty + 24
    end
    -- What a planet's frame says
    ty = ty + 12
    for _, row in ipairs({ { "rocky", "Rocky" }, { "giant", "Giant" }, { "exotic", "Exotic" } }) do
        PoiIcons.draw("planet-" .. row[1], x + 8, ty + 10, 8, nil, 1)
        text('Roboto', row[2], 12, x + 24, ty, 120, 20, SUB)
        ty = ty + 22
    end
    text('Roboto', "Schematic, not to scale", 12, x, ty + 8, 200, 16, DIM)
end

--- What the selection is, against the right edge: a dark band fading out to
--- the left, the name large, then its numbers.
---@param state SystemMapState
---@param right number the map's right edge
---@param y number
function SystemMap:drawSelectedInfo(state, right, y)
    local entry = state.selected
    if not entry then return end

    local x, cw = MapFrame.sidePanel(right, y - 24, 260)
    local ty = y
    text('RobotoMedium', "SELECTED", 12, x, ty, cw, 14, TEAL)
    ty = ty + 20
    text('RobotoMedium', entry.label, 24, x, ty, cw, 32, TEXT)
    ty = ty + 34
    local Planets = require("Modules.CelestialObjects.Managers.Planets")
    local planet = entry.isPlanet and entry.entity or nil
    local kind = entry.isStar and "Star" or entry.isMoon and "Moon"
        or entry.isPlanet and (Planets.className(planet) or "Planet")
        or entry.isRing and "Ring" or entry.isBelt and "Asteroid belt" or entry.isStation and "Station"
        or entry.isGate and "Jump gate" or "Object"
    text('Roboto', kind, 13, x, ty, cw, 18, planet and Planets.isExotic(planet) and TEAL or DIM)
    ty = ty + 28
    -- A planet: a line about its kind
    local about = planet and Planets.about(planet)
    if about then
        local line = ""
        for word in about:gmatch("%S+") do
            if #line + #word + 1 > 40 then
                text('Roboto', line, 12, x, ty, cw, 16, SUB)
                ty = ty + 17
                line = word
            else
                line = line == "" and word or (line .. " " .. word)
            end
        end
        if line ~= "" then
            text('Roboto', line, 12, x, ty, cw, 16, SUB)
            ty = ty + 17
        end
        ty = ty + 10
    end
    DrawEx.SimpleRect(x, ty, cw, 1, Color(1, 1, 1, 0.08))
    ty = ty + 12

    ---@type { [1]: string, [2]: string }[]
    local rows = {}
    if state.shipEntity then
        local shipRb = state.shipEntity:get(PhysicsComponents.RigidBody)
        if shipRb and shipRb:getRigidBody() then
            rows[#rows + 1] = { "Distance", formatDistance(shipRb:getRigidBody():getPos():distance(entry.pos)) }
        end
    end
    if entry.scale and entry.scale > 0 then rows[#rows + 1] = { "Radius", formatDistance(entry.scale) } end
    if entry.orbitRadius and entry.orbitRadius > 0 then rows[#rows + 1] = { "Orbit", formatDistance(entry.orbitRadius) } end
    -- What a lance would cut from it
    local deposit = planet and Planets.deposit(planet)
        or entry.isMoon and entry.entity and require("Modules.CelestialObjects.Managers.Moons").deposit(entry.entity)
        or nil
    if deposit then rows[#rows + 1] = { "Deposit", deposit.item } end
    for _, row in ipairs(rows) do
        text('Roboto', row[1], 13, x, ty, cw, 22, SUB)
        text('FiraMono', row[2], 13, x, ty, cw, 22, TEXT, 1)
        ty = ty + 26
    end

    ty = ty + 10
    local apKey = "N"
    if rawget(_G, "Button") ~= nil then
        local ControlsHelp = require("Input.ControlsHelp")
        local GeneralActions = require("Input.ActionBindings.GeneralActions")
        apKey = ControlsHelp.keyOf(GeneralActions.AutoPilotToggle) or "N"
    end
    local kw = math.max(20, #apKey * 7 + 10)
    DrawEx.SimpleBorder(1, x, ty, kw, 18, Color(1, 1, 1, 0.16))
    text('FiraMono', apKey, 12, x, ty, kw, 18, DIM, 0.5)
    text('Roboto', "autopilot", 12, x + kw + 8, ty, 120, 18, DIM)
end

return SystemMap

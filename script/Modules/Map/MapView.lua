local DrawEx = require("UI.DrawEx")
local Registry = require("Core.ECS.Registry")
local PhysicsComponents = require("Modules.Physics.Components")
local SpatialComponents = require("Modules.Spatial.Components")
local CoreComponents = require("Modules.Core.Components")
local NameComponent = require("Modules.Core.Components.NameComponent")
local CelestialComponents = require("Modules.CelestialObjects.Components")
local ConstructsComponents = require("Modules.Constructs.Components")
local Factions = require("Modules.Factions.Components")
local FactionManager = require("Modules.Factions.Managers.FactionManager")
local OrbitMath = require("Shared.Helpers.OrbitMath")
local UniverseScaleConfig = require("Config.Gen.UniverseScaleConfig")
local MapActions = require("Input.ActionBindings.MapActions")
local MapCamera = require("Modules.Map.MapCamera")
local MapData = require("Modules.Map.MapData")
local MapRenderer = require("Modules.Map.Render.MapRenderer")
local Modes = require("Modules.Map.Modes")
local RouteOverlayRenderSystem = require("Modules.UI.Systems.RouteOverlayRenderSystem")
local MapStyle = require("Modules.Map.MapStyle")
local CameraEntity = require("Modules.Cameras.Entities").Camera
local CameraManager = require("Modules.Cameras.Managers.CameraManager")

-- The in-game map (doc/script/map.md): the star system the player is in and the galaxy round it as
-- one instrument, one camera from a moon's orbit out to the whole galaxy, recoloured by map modes.
--
--   local map = MapView({ galaxy = graph, model = civModel, here = systemId, playerShip = ship })
--   map:open()                  -- when the player opens it
--   map:input(realDt)           -- in onInput, while open
--   map:prepare(realDt)         -- in onRender, before the UI pass: camera, bodies, uploads
--   map:draw(w, h)              -- inside the UI pass
--   map:selectedEntity()        -- a body or ship the player picked, for the autopilot
--
-- Without a galaxy (a scenario of one star system) it is the system alone.
--
-- Views (V or the buttons at the top right): the hologram alone; the rendered scene of the system
-- seen through the map's camera with the hologram over it; or the rendered scene with only the
-- orbits, labels and controls over it. The scene exists only for the player's system, so zoomed
-- out to the galaxy every view is the hologram. While the scene shows, the caller renders it
-- (`worldAlpha`, `useWorldCamera`) before `draw`.


-- Body kinds as the body shader draws them.
local KIND = { star = 0, planet = 1, moon = 2, station = 3, ship = 4, player = 5 }
-- Smallest size of each kind, pixels.
local MIN_PX = { star = 7, planet = 4.5, moon = 2.6, station = 3.6, ship = 3.2, player = 5 }
local NATURAL = {
    star = { 1.0, 0.86, 0.62 }, planet = { 0.42, 0.66, 1.0 }, moon = { 0.66, 0.7, 0.78 },
    station = { 1.0, 0.64, 0.28 }, ship = { 0.45, 0.82, 1.0 }, player = { 0.4, 1.0, 0.62 },
}
local ORBIT_COLOR = { planet = { 0.42, 0.6, 0.9, 0.5 }, moon = { 0.45, 0.55, 0.75, 0.38 }, belt = { 0.85, 0.7, 0.45, 0.4 } }

-- The views: how strong the hologram's backdrop, grid, bodies and orbits are over the rendered scene.
local VIEWS = {
    { name = "Hologram", world = false, backdrop = 1, grid = 1, bodies = 1, glyphs = 1, orbits = 1 },
    { name = "Overlay", world = true, backdrop = 0, grid = 0.45, bodies = 0.55, glyphs = 0.8, orbits = 0.8 },
    { name = "Rendered", world = true, backdrop = 0, grid = 0, bodies = 0, glyphs = 0.55, orbits = 0.45 },
}
-- The system's outermost orbit on the galaxy map, in median link lengths.
local SYSTEM_SCALE = 0.16
-- Seconds between scans for bodies and ships that came or went.
local RESCAN_SECONDS = 1.0
local DOUBLE_CLICK_SECONDS = 0.35
local PICK_PX = 16
local MAX_GALAXY_LABELS = 45
-- Territory names drawn at most: the largest territories'.
local MAX_REGION_NAMES = 40
-- Space kept round a label, pixels (design).
local LABEL_PAD = 4
-- The label grid's cell, pixels: placed labels are kept by the cells they cover.
local LABEL_CELL = 96


local function smoothstep(a, b, x)
    local t = Math.Clamp((x - a) / (b - a), 0, 1)
    return t * t * (3 - 2 * t)
end

---A star's colour from its surface temperature (a rough black body), or nil.
local function starColor(entity)
    local t = entity:get(CelestialComponents.Temperature)
    local k = t and t:getTemperature()
    if not k or k <= 0 then return nil end
    local x = Math.Clamp((k - 3000) / 9000, 0, 1)
    return { 1.0, 0.62 + 0.33 * x, 0.38 + 0.62 * x }
end

local function planetColor(entity)
    local gen = entity:get(CelestialComponents.Gen.Planet)
    local c1, c2 = gen and gen.color1, gen and gen.color2
    if not c1 or not c2 then return nil end
    local r, g, b = (c1.x + c2.x) * 0.5, (c1.y + c2.y) * 0.5, (c1.z + c2.z) * 0.5
    local m = math.max(r, g, b, 0.05)
    -- Bright enough to read as light.
    return { 0.35 + 0.65 * r / m, 0.35 + 0.65 * g / m, 0.35 + 0.65 * b / m }
end

---@class MapView
local MapView = Class("MapView", function(self, options)
    options = options or {}
    self.data = MapData(options.galaxy, options.model, options.here)
    self.here = options.here
    self.playerShip = options.playerShip
    self.camera = MapCamera()
    self.modes = Modes
    self.mode = (options.model and options.galaxy) and 2 or 1
    self.view = 1
    -- The legend's filter (a key of the mode's) and the search's text.
    self.filter = { key = nil, query = "", searching = false }
    -- 3D (1) or flat (0): heights above the plane, eased between.
    self.flat, self.heightScale = false, 1
    self.isOpen = false
    self.time = 0
    self.entries = {}
    self.orbits = {}
    self.selected, self.hovered = nil, nil
    self.follow = nil
    self.lastClick = { time = -1, target = nil }
    self.ui = { buttons = {} }
    self.out = {}
    self.labels = { placed = {}, count = 0, grid = {}, frame = 0 }
    self.screen = { x = {}, y = {}, d = {} }
    self.stats = { frames = 0, cpu = 0 }
    self.statsEvery = tonumber(os.getenv("LTHEORY_MAP_STATS") or "")
end)

---The renderer, made when the map first opens (its shaders compile then).
function MapView:renderer()
    if not self.mapRenderer then
        self.mapRenderer = MapRenderer()
        local data = self.data
        if data.count > 0 then
            self.galaxyBuffer, self.linkBase = self.mapRenderer:setGalaxy(data.count, #data.graph.links)
        end
    end
    return self.mapRenderer
end

-- Opening and closing ---------------------------------------------------------------------------

---Opens the map on the player's system, framing it.
function MapView:open()
    self.isOpen = true
    self.labelsDirty = true
    self:renderer()
    self:scanBodies()
    if self.data.count > 0 and not self.styled then
        self:writeStyles(false)
        self.styled = true
    end
    local d = self.data
    local cx, cy, cz = self:systemCenter()
    if d.count > 0 then
        self.camera:setRange(self.sysRadius * 1e-6, d.radius * 8)
    else
        self.camera:setRange(self.sysRadius * 1e-6, self.sysRadius * 40)
    end
    if not self.opened then
        self.camera:set(cx, cy, cz, self.sysRadius * 3.2)
        self.opened = true
    end
end

function MapView:close()
    self.isOpen = false
    self.hovered = nil
    self:useWorldCamera(false)
end

---Ends the map: its camera is given back and destroyed.
function MapView:destroy()
    -- The scene's cameras go with the scene: none is given back.
    self.prevCamera = nil
    self:close()
    local registered = self.cameraEntity and CameraManager:getCamera("Map")
    if registered and registered.id == self.cameraEntity.id then CameraManager:destroyCamera("Map") end
    self.cameraEntity = nil
end

---Sets the view (1 hologram, 2 overlay, 3 rendered).
function MapView:setView(index)
    self.view = Math.Clamp(index, 1, #VIEWS)
end

---How much of the rendered scene shows under the map now (0: none, the hologram alone).
---@return number
function MapView:worldAlpha()
    if not self.isOpen or not VIEWS[self.view].world then return 0 end
    return smoothstep(0.05, 0.5, self.sysAlpha or 0)
end

---Puts the scene's camera where the map's eye is (the scene's frame: the system's world), or with
---`on` false gives the camera back to whichever had it.
---@param on boolean
function MapView:useWorldCamera(on)
    if not on then
        if self.prevCamera then
            CameraManager:setActiveCamera(self.prevCamera)
            self.prevCamera = nil
        end
        return
    end
    if not self.cameraEntity then
        self.cameraEntity = CameraEntity()
        CameraManager:registerCamera("Map", self.cameraEntity)
    end
    if CameraManager:getActiveCameraName() ~= "Map" then
        self.prevCamera = CameraManager:getActiveCameraName()
        CameraManager:setActiveCamera("Map")
    end
    local cam = self.camera
    local cx, cy, cz = self:systemCenter()
    local o, k = self.originPos, self.sysScale
    local transform = self.cameraEntity:get(PhysicsComponents.Transform)
    transform:setPos(Position(o.x + (cam.eye[1] - cx) / k, o.y + (cam.eye[2] - cy) / k, o.z + (cam.eye[3] - cz) / k))
    transform:setRot(Quat.FromLook(Vec3f(-cam.bx, -cam.by, -cam.bz), Vec3f(0, 1, 0)))
end

-- The star system ---------------------------------------------------------------------------------

---Where the player's system sits in the map's frame (its galaxy position, or the origin).
function MapView:systemCenter()
    local d = self.data
    if self.here and d.count > 0 then return d.px[self.here], d.py[self.here], d.pz[self.here] end
    return 0, 0, 0
end

---Whether two entities are the same one (lookups may give different tables for one entity).
local function same(a, b)
    return a ~= nil and b ~= nil and a.id == b.id
end

---An entity's position (a `Position`, in doubles).
local function posOf(e)
    if e.rb then return e.rb:getPos() end
    return e.transform:getPos()
end

-- Names that say only what a thing is: such a thing is labelled by its kind and a number instead.
local GENERIC = { Entity = true, Planet = true, Moon = true, Star = true, Station = true, Ship = true }

---An entity's own name, or nil when it has only a generic one.
local function nameOf(entity)
    local c = entity:get(NameComponent)
    local name = c and c:getName()
    if not name or GENERIC[name] or name:find("Entity$") then return nil end
    return name
end

---A body entry for `entity` of `kind`, or nil without a place.
local function entryOf(entity, kind, label)
    local transform = entity:get(PhysicsComponents.Transform)
    if not transform then return nil end
    local rb = entity:get(PhysicsComponents.RigidBody)
    rb = rb and rb:getRigidBody()
    local radius = rb and rb:getBoundingRadius() or transform:getScale() or 0
    return { entity = entity, kind = kind, label = label, transform = transform, rb = rb, radius = radius }
end

---Finds the system's bodies, stations and ships, their orbits and their factions.
function MapView:scanBodies()
    local entries, orbits = {}, {}
    local stars, planets = 0, 0
    local playerFaction = self.playerShip and FactionManager:factionOf(self.playerShip)
    local historyColor, historyId = self:historyFactionColors()

    local function add(e)
        if not e then return end
        entries[#entries + 1] = e
        return e
    end
    for entity in Registry:view(CelestialComponents.Star) do
        stars = stars + 1
        local e = add(entryOf(entity, "star", nameOf(entity) or "Star"))
        if e then e.color = starColor(entity) or NATURAL.star end
    end
    for entity in Registry:view(CelestialComponents.Planet) do
        planets = planets + 1
        local e = add(entryOf(entity, "planet", nameOf(entity) or ("Planet " .. planets)))
        if e then e.color = planetColor(entity) or NATURAL.planet end
    end
    for entity in Registry:view(CelestialComponents.Moon) do
        local e = add(entryOf(entity, "moon", "Moon"))
        if e then e.color = NATURAL.moon end
    end
    for entity in Registry:view(ConstructsComponents.SpaceStation) do
        local e = add(entryOf(entity, "station", nameOf(entity) or "Station"))
        if e then e.color = NATURAL.station end
    end
    for entity in Registry:view(ConstructsComponents.ShipData) do
        local rb = entity:get(PhysicsComponents.RigidBody)
        if rb and rb:getRigidBody() then
            local kind = same(entity, self.playerShip) and "player" or "ship"
            local e = add(entryOf(entity, kind, kind == "player" and "You" or (nameOf(entity) or "Ship")))
            if e then e.color = NATURAL[kind] end
        end
    end

    -- Factions and stances of stations and ships.
    for _, e in ipairs(entries) do
        if e.kind == "station" or e.kind == "ship" or e.kind == "player" then
            local faction = FactionManager:factionOf(e.entity)
            if faction then
                local fc = faction:get(Factions.Faction)
                local name = fc and fc:getName()
                local hc = name and historyColor[name]
                e.factionId = name and historyId[name]
                if hc then
                    e.factionColor = hc
                elseif fc then
                    local c = fc:getColor()
                    e.factionColor = { c.r, c.g, c.b }
                end
                e.factionName = name
            end
            if e.kind == "player" or (playerFaction and faction and faction.id == playerFaction.id) then
                e.stance = "own"
            elseif FactionManager:isHostile(playerFaction, faction) then
                e.stance = "hostile"
            elseif playerFaction and faction and FactionManager:relation(playerFaction, faction) > 0.3 then
                e.stance = "friendly"
            else
                e.stance = "neutral"
            end
        end
    end

    -- Orbits round their parents: planets and moons by their orbit, belts and rings by their width.
    for _, e in ipairs(entries) do
        if e.kind == "planet" or e.kind == "moon" then
            local orbit = e.entity:get(SpatialComponents.Orbit)
            local parent = e.entity:get(CoreComponents.Parent)
            parent = parent and parent:getParent()
            local r = orbit and orbit:getOrbitRadius() or 0
            if parent and r > 0 then
                local inc = orbit:getInclination() or 0
                local ux, uy, uz = OrbitMath.offsetAt(1, 0, 0, inc, 0)
                local vx, vy, vz = OrbitMath.offsetAt(1, math.pi * 0.5, 0, inc, 0)
                orbits[#orbits + 1] = {
                    kind = e.kind, parent = parent, radius = r, u = { ux, uy, uz }, v = { vx, vy, vz }, body = e,
                }
                e.orbitRadius = r
                e.parentEntity = parent
            end
        end
    end
    for _, marker in ipairs({ CelestialComponents.AsteroidBelt, CelestialComponents.AsteroidRing }) do
        for entity in Registry:view(marker) do
            local beltData = entity:get(CelestialComponents.AsteroidBeltData)
            local parent = entity:get(CoreComponents.Parent)
            parent = parent and parent:getParent()
            local r = beltData and beltData:getOrbitRadius()
            if r and r > 0 then
                orbits[#orbits + 1] = {
                    kind = "belt", parent = parent, entity = entity, radius = r, width = beltData:getWidth() or 0,
                    u = { 1, 0, 0 }, v = { 0, 0, 1 },
                }
            end
        end
    end

    -- The system's scale on the map: its outermost orbit a fraction of a link.
    local origin = nil
    for _, e in ipairs(entries) do
        if e.kind == "star" then origin = e; break end
    end
    self.originEntry = origin
    -- How far the system reaches from its star: its farthest body (not ships, which roam) or belt.
    local o0 = origin and posOf(origin) or Position(0, 0, 0)
    local reach = 1
    for _, e in ipairs(entries) do
        if e.kind ~= "ship" and e.kind ~= "player" then
            local p = posOf(e)
            reach = math.max(reach, math.sqrt((p.x - o0.x) ^ 2 + (p.y - o0.y) ^ 2 + (p.z - o0.z) ^ 2) + e.radius)
        end
    end
    for _, o in ipairs(orbits) do
        local pp = o.parent and self:entityPos(o.parent) or o0
        local dc = math.sqrt((pp.x - o0.x) ^ 2 + (pp.y - o0.y) ^ 2 + (pp.z - o0.z) ^ 2)
        reach = math.max(reach, dc + o.radius + (o.width or 0) * 0.5)
    end
    self.systemReach = reach
    local d = self.data
    self.sysRadius = d.count > 0 and d.medianLink * SYSTEM_SCALE or 1
    self.sysScale = self.sysRadius / reach
    Log.Debug("MapView: %d bodies, %d orbits, reach %.4g, system radius %.4g ly", #entries, #orbits, reach, self.sysRadius)
    self.entries, self.orbits = entries, orbits
    self.labelsDirty = true
    self.originPos = origin and posOf(origin) or Position(0, 0, 0)
    self.rescanIn = RESCAN_SECONDS
    -- The selection and the follow move to the fresh entries of their entities.
    if self.selected and self.selected.entry then self:selectEntity(self.selected.entry.entity, true) end
    if self.follow then
        local entity = self.follow.entity
        self.follow = nil
        for _, e in ipairs(entries) do
            if same(e.entity, entity) then self.follow = e end
        end
    end
end

---The history's factions' colours and ids by name, for the system's factions (made from them).
function MapView:historyFactionColors()
    local colors, ids = {}, {}
    local model = self.data.model
    if not model then return colors, ids end
    for id, f in pairs(model.factions) do
        if f.name then
            local r, g, b = MapData.factionColor(id)
            colors[f.name] = { r, g, b }
            ids[f.name] = id
        end
    end
    return colors, ids
end

---An entity's position from its rigid body or transform.
function MapView:entityPos(entity)
    local rb = entity:get(PhysicsComponents.RigidBody)
    rb = rb and rb:getRigidBody()
    if rb then return rb:getPos() end
    local t = entity:get(PhysicsComponents.Transform)
    return t and t:getPos() or Position(0, 0, 0)
end

---Where a world position is in the map's frame.
function MapView:toMap(p)
    local cx, cy, cz = self:systemCenter()
    local o = self.originPos
    local k = self.sysScale
    -- Heights as the system layer draws them (flattened in 2D, unless over the rendered scene).
    local hs = math.max(self.heightScale, self:worldAlpha())
    return cx + (p.x - o.x) * k, cy + (p.y - o.y) * k * hs, cz + (p.z - o.z) * k
end

-- Styles --------------------------------------------------------------------------------------

local function resetSystemStyle(out)
    out.r, out.g, out.b, out.a = 0.6, 0.7, 0.85, 0.8
    out.size, out.haze, out.marker, out.pulse = 1, 0, 0, 0
    out.rr, out.rg, out.rb, out.ra = 0, 0, 0, 0
end

local function resetLinkStyle(out)
    out.r, out.g, out.b, out.a = 0.45, 0.58, 0.78, 0.35
    out.width, out.flow, out.dash, out.pulse, out.gradient = 1.2, 0, 0, 0, 0
end

---Writes the current mode's styles of the galaxy's systems and links (and the route to the selected
---system over them) and uploads them; with `fade`, from the old style over a moment.
function MapView:writeStyles(fade)
    local d = self.data
    if d.count == 0 then return end
    local mode = self.modes[self.mode]
    local buf, out = self.galaxyBuffer, self.out
    local base = 1.8 + 3.2 * math.sqrt(math.min(1, 150 / d.count))
    self.priority = self.priority or {}
    -- What the filter (a legend entry) and the search keep in front; the rest steps back.
    local match = self:matchSystems()
    self.match = match
    local claims = mode.territory and self:territoryBuffer()
    for i = 1, d.count do
        resetSystemStyle(out)
        if mode.system then mode.system(d, i, out) end
        local keep = not match or match[i]
        if not keep then
            out.a, out.haze, out.ra, out.size = out.a * 0.22, out.haze * 0.1, out.ra * 0.25, out.size * 0.85
            out.marker = out.marker == 1 and 0 or out.marker
        end
        if claims then
            out.claims, out.tr, out.tg, out.tb = false, 0, 0, 0
            mode.territory(d, i, out)
            local f = (i - 1) * 8
            local dim = keep and 1 or 0.3
            claims[f], claims[f + 1], claims[f + 2], claims[f + 3] = d.px[i], d.pz[i], self.claimRadius, out.claims and 1 or 0
            claims[f + 4], claims[f + 5], claims[f + 6], claims[f + 7] = out.tr * dim, out.tg * dim, out.tb * dim, 1
        end
        local f = (i - 1) * 16
        buf[f], buf[f + 1], buf[f + 2], buf[f + 3] = d.px[i], d.py[i], d.pz[i], base
        buf[f + 4], buf[f + 5], buf[f + 6], buf[f + 7] = out.r, out.g, out.b, out.a
        buf[f + 8], buf[f + 9], buf[f + 10], buf[f + 11] = out.rr, out.rg, out.rb, out.ra
        buf[f + 12], buf[f + 13], buf[f + 14], buf[f + 15] = out.size, out.haze, out.marker, out.pulse
        self.priority[i] = out.size * out.a + (out.marker == 1 and 1 or 0) + (out.ra > 0 and 0.4 or 0)
    end
    -- The route to the selected system, over the mode's links.
    local onRoute = {}
    local sel = self.selected and self.selected.system
    local path = sel and self.here and sel ~= self.here and d:path(self.here, sel) or nil
    if path then
        for k = 1, #path - 1 do onRoute[path[k] * 100003 + path[k + 1]] = 1 end
        for k = 1, #path - 1 do onRoute[path[k + 1] * 100003 + path[k]] = -1 end
    end
    self.route = path
    for j, l in ipairs(d.graph.links) do
        resetLinkStyle(out)
        if mode.link then mode.link(d, j, out) end
        if match and not match[l.a] and not match[l.b] then out.a = out.a * 0.2 end
        local dir = onRoute[l.a * 100003 + l.b]
        if dir then
            out.r, out.g, out.b, out.a = 0.75, 0.97, 1.0, 1.0
            out.width, out.dash, out.flow, out.pulse, out.gradient = 2.6, 18, 40 * dir, 0, 0
        end
        local f = (self.linkBase + (j - 1) * 4) * 4
        buf[f], buf[f + 1], buf[f + 2], buf[f + 3] = l.a - 1, l.b - 1, 0, out.gradient
        buf[f + 4], buf[f + 5], buf[f + 6], buf[f + 7] = out.r, out.g, out.b, out.a
        buf[f + 8], buf[f + 9], buf[f + 10], buf[f + 11] = out.width, out.flow, out.dash, out.pulse
        buf[f + 12], buf[f + 13], buf[f + 14], buf[f + 15] = 0, 0, 0, 0
    end
    -- Labels by priority, the most important first.
    local order = self.labelOrder or {}
    for i = 1, d.count do order[i] = i end
    local pri = self.priority
    table.sort(order, function(a, b)
        if pri[a] ~= pri[b] then return pri[a] > pri[b] end
        return a < b
    end)
    self.labelOrder = order
    self.mapRenderer:writeGalaxy(fade)
    self.mapRenderer:drawTerritory(claims ~= nil)
    self.labelsDirty = true
    self.legendCache = nil
    self.regions = mode.regions and mode.regions(d) or nil
    -- Each region's middle, once: its height above the plane scales with the 2D/3D blend when drawn.
    for _, r in ipairs(self.regions or {}) do
        local n, mx, my, mz = #r.ids, 0, 0, 0
        for _, i in ipairs(r.ids) do mx, my, mz = mx + d.px[i], my + d.py[i], mz + d.pz[i] end
        r.x, r.y, r.z = mx / math.max(n, 1), my / math.max(n, 1), mz / math.max(n, 1)
        r.text = r.label:upper():gsub(".", "%0 "):sub(1, -2)
    end
    self.stylesDirty = false
end

---The claim radius and the territory's buffer, made once (the territory's textures with it).
function MapView:territoryBuffer()
    if not self.claimBuffer then
        local d = self.data
        self.claimRadius = d.medianLink * 1.4
        self.territoryExtent = d.radius * 1.35
        self.claimBuffer = self.mapRenderer:setTerritory(d.count, self.territoryExtent)
    end
    return self.claimBuffer
end

---The territory volumes' half thickness: as far as the galaxy's systems reach from its plane, or a
---slab a little thicker than a link for a flat galaxy.
function MapView:slabThickness()
    if self.slab then return self.slab end
    local d = self.data
    local reach = 0
    for i = 1, d.count do reach = math.max(reach, math.abs(d.py[i] - (d.planeY or 0))) end
    self.slab = math.max(reach * 1.15, (d.medianLink or 1) * 1.2)
    return self.slab
end

---Flattens the map into 2D (seen from above) or raises it back into 3D.
---@param flat boolean
function MapView:setFlat(flat)
    if flat == self.flat then return end
    self.flat = flat
    local cam = self.camera
    if flat then
        self.pitch3d = cam.pitchTarget
        cam.pitchTarget = 1.45
    else
        cam.pitchTarget = self.pitch3d or 0.75
    end
end

---Which systems the filter and the search keep in front, by id, or nil when nothing is filtered.
---@return table<integer, boolean>|nil
function MapView:matchSystems()
    local d, mode = self.data, self.modes[self.mode]
    local key, query = self.filter.key, self.filter.query
    if key == nil and query == "" then return nil end
    local match = {}
    local q = query:lower()
    for i = 1, d.count do
        local ok = true
        if key ~= nil then ok = mode.matches ~= nil and mode.matches(d, i, key) end
        if ok and q ~= "" then
            ok = d.names[i]:lower():find(q, 1, true) ~= nil
            if not ok then
                -- Or its owner's name.
                local c = d:civ(i)
                local owner = c and c.owner and d:factionName(c.owner)
                ok = owner ~= nil and owner:lower():find(q, 1, true) ~= nil
            end
        end
        match[i] = ok
    end
    return match
end

---The panel of the filtered key (`MapMode.keyInfo`), made once a style write: it reads the whole galaxy.
function MapView:keyInfo()
    local key = self.filter.key
    local cache = self.keyInfoCache
    if not cache or cache.key ~= key or cache.mode ~= self.mode then
        cache = { key = key, mode = self.mode, info = self.modes[self.mode].keyInfo(self.data, key) }
        self.keyInfoCache = cache
    end
    return cache.info
end

---Filters by a legend entry's key (nil: none); the same key again clears it.
function MapView:setFilter(key)
    if self.filter.key == key then key = nil end
    self.filter.key = key
    self.stylesDirty = self.stylesDirty or "fade"
end

---Switches to mode `index`, fading from the last.
function MapView:setMode(index)
    if index < 1 or index > #self.modes or index == self.mode then return end
    self.mode = index
    -- A filter belongs to its mode's legend.
    self.filter.key = nil
    if self.data.count > 0 then self.stylesDirty = "fade" end
end

-- Selection -----------------------------------------------------------------------------------

---Selects the entry of `entity` (a body or ship of the system); nothing when it has none.
---@param entity Entity|nil
---@param keepView boolean|nil
function MapView:selectEntity(entity, keepView)
    for _, e in ipairs(self.entries) do
        if same(e.entity, entity) then
            self.selected = { entry = e }
            return
        end
    end
    if not keepView then self.selected = nil end
end

---The selected body or ship, or nil (a galaxy system or nothing selected).
---@return Entity|nil
function MapView:selectedEntity()
    local s = self.selected
    return s and s.entry and s.entry.entity or nil
end

---The selected entry as the old maps gave it (`{ entity = ... }`), or nil.
function MapView:selectedEntry()
    local s = self.selected
    return s and s.entry or nil
end

local function sameTarget(a, b)
    if not a or not b then return false end
    if a.system then return a.system == b.system end
    return a.entry ~= nil and b.entry ~= nil and same(a.entry.entity, b.entry.entity)
end

---Selects a target (`{ system = id }` or `{ entry = e }`), routing to a system when it is one.
function MapView:select(target)
    local wasSystem = self.selected and self.selected.system
    self.selected = target
    self.labelsDirty = true
    local nowSystem = target and target.system
    if (wasSystem or nowSystem) and wasSystem ~= nowSystem and self.data.count > 0 then
        self.stylesDirty = self.stylesDirty or "now"
    end
end

---Flies to a target: into the system for the player's system, near another, close to a body.
function MapView:flyTo(target)
    local cam, d = self.camera, self.data
    if not target then return end
    if target.system then
        self.follow = nil
        local id = target.system
        if id == self.here then
            local x, y, z = self:systemCenter()
            cam:flyTo(x, y, z, self.sysRadius * 3.2, 1.6)
        else
            cam:flyTo(d.px[id], d.py[id], d.pz[id], d.medianLink * 5, 1.3)
        end
    elseif target.entry then
        local e = target.entry
        local x, y, z = self:toMap(posOf(e))
        local around = 0
        for _, o in ipairs(self.orbits) do
            if same(o.parent, e.entity) then around = math.max(around, o.radius + (o.width or 0)) end
        end
        local radius = math.max(e.radius * 8, around * 1.6) * self.sysScale
        if e.kind == "star" then radius = self.sysRadius * 2.4 end
        cam:flyTo(x, y, z, math.max(radius, self.sysRadius * 1e-5), 1.3)
        self.follow = e.kind ~= "star" and e or nil
    end
end

---Flies between the system and the galaxy.
function MapView:toggleScale()
    if self.data.count == 0 then return end
    if self:systemAlpha() > 0.5 then
        self:overview()
    else
        self:flyTo({ system = self.here })
    end
end

---Flies out to the whole galaxy.
function MapView:overview()
    local d = self.data
    if d.count == 0 then return end
    self.follow = nil
    self.camera:flyTo(0, d.planeY, 0, d.radius * 1.7, 1.6)
end

-- Input ---------------------------------------------------------------------------------------

local MODE_KEYS = { "Mode1", "Mode2", "Mode3", "Mode4", "Mode5", "Mode6" }

-- Keys that type into the search, and what they type.
local TYPED = { [Button.KeyboardSpace] = " ", [Button.KeyboardMinus] = "-" }
for c in ("ABCDEFGHIJKLMNOPQRSTUVWXYZ"):gmatch(".") do TYPED[Button["Keyboard" .. c]] = c:lower() end
for n = 0, 9 do TYPED[Button["KeyboardKey" .. n]] = tostring(n) end

---Starts typing into the search.
function MapView:beginSearch()
    self.filter.searching = true
end

---Stops typing; with `clear`, the search is emptied too.
function MapView:endSearch(clear)
    self.filter.searching = false
    if clear and self.filter.query ~= "" then
        self.filter.query = ""
        self.stylesDirty = self.stylesDirty or "fade"
    end
end

---Whether the map has the keyboard (the search is being typed into): Escape then ends the search.
function MapView:capturesKeys()
    return self.isOpen and self.filter.searching
end

---Reads the keys typed into the search: letters, digits, space and hyphen; Backspace deletes; Enter
---picks the most prominent system that matches and flies to it.
function MapView:typeSearch()
    local f = self.filter
    local changed = false
    for button, ch in pairs(TYPED) do
        if Input:isPressed(button) and #f.query < 24 then
            f.query = f.query .. ch
            changed = true
        end
    end
    if Input:isPressed(Button.KeyboardBackspace) and #f.query > 0 then
        f.query = f.query:sub(1, -2)
        changed = true
    end
    if changed then self.stylesDirty = self.stylesDirty or "fade" end
    if Input:isPressed(Button.KeyboardEnter) then
        self:endSearch(false)
        local d, q = self.data, f.query:lower()
        if q ~= "" then
            for _, i in ipairs(self.labelOrder or {}) do
                if d.names[i]:lower():find(q, 1, true) then
                    self:select({ system = i })
                    self:flyTo({ system = i })
                    break
                end
            end
        end
    end
end

---A click on empty space in a mode with territories: the faction whose space it is (the nearest system,
---near enough to claim it) becomes the filter; on no one's space the filter clears. Whether it was
---such a click.
function MapView:clickTerritory(mx, my)
    local mode, d = self.modes[self.mode], self.data
    if not mode.territory or (self.sysAlpha or 1) > 0.5 or d.count == 0 then return false end
    local sc, best, bestD = self.screen, nil, math.huge
    for i = 1, d.count do
        local x = sc.x[i]
        if x then
            local dd = (x - mx) ^ 2 + (sc.y[i] - my) ^ 2
            if dd < bestD then best, bestD = i, dd end
        end
    end
    if not best then return false end
    local reach = self.camera:pixels(self.claimRadius or d.medianLink, sc.d[best])
    local c = bestD <= reach * reach and d:civ(best)
    if c and c.owner then
        if self.filter.key ~= c.owner then self:setFilter(c.owner) end
        self.selected = nil
        return true
    end
    if self.filter.key ~= nil then
        self:setFilter(self.filter.key)
        return true
    end
    return false
end

---Whether the cursor is over the map's own controls.
function MapView:overControls(mx, my)
    for _, b in ipairs(self.ui.buttons) do
        if mx >= b.x and mx <= b.x + b.w and my >= b.y and my <= b.y + b.h then return b end
    end
    return nil
end

---Reads the player's input while the map is open.
---@param dt number Real seconds
function MapView:input(dt)
    if not self.isOpen then return end
    for _, name in ipairs({ "Zoom", "MoveX", "MoveZ", "Drag", "Pan", "Select", "ToggleScale", "Overview", "Focus", "View", "PrevMode", "NextMode", "Flat" }) do
        MapActions[name]:update(dt)
    end
    for _, name in ipairs(MODE_KEYS) do MapActions[name]:update(dt) end
    -- While the search has the keys, they type; the mouse still works.
    local keys = not self.filter.searching
    if self.filter.searching then
        self:typeSearch()
    elseif Input:isPressed(Button.KeyboardSlash) then
        self:beginSearch()
        keys = false
    end
    if keys then
        for i, name in ipairs(MODE_KEYS) do
            if MapActions[name]:isPressed() then self:setMode(i) end
        end
    end
    local cam = self.camera
    local scroll = MapActions.Zoom:get()
    if math.abs(scroll) > 0.001 then
        cam:zoom(scroll, 0.25)
        -- Zooming out of a followed body lets it go once the view is wider than its neighbourhood.
    end
    local mx, my = MapActions.MoveX:get(), MapActions.MoveZ:get()
    if keys and (math.abs(mx) > 0.001 or math.abs(my) > 0.001) then
        self.follow = nil
        cam:pan(mx * 0.9 * dt, my * 0.9 * dt)
    end
    local mp = Input:mouse():position()
    local px, py = mp.x, mp.y
    if MapActions.Drag:isDown() then
        if self.dragging then cam:turn((px - self.lastX) * 0.006, self.flat and 0 or (py - self.lastY) * 0.006) end
        self.dragging = true
    elseif MapActions.Pan:isDown() then
        if self.dragging then
            self.follow = nil
            local h = math.max(cam.h, 1)
            cam:pan(-(px - self.lastX) / h * 1.1, (py - self.lastY) / h * 1.1)
        end
        self.dragging = true
    else
        self.dragging = false
    end
    self.lastX, self.lastY = px, py

    if keys then
        if MapActions.ToggleScale:isPressed() then self:toggleScale() end
        if MapActions.View:isPressed() then self:setView(self.view % #VIEWS + 1) end
        if MapActions.Flat:isPressed() then self:setFlat(not self.flat) end
        if MapActions.PrevMode:isPressed() then self:setMode((self.mode - 2) % #self.modes + 1) end
        if MapActions.NextMode:isPressed() then self:setMode(self.mode % #self.modes + 1) end
        if MapActions.Overview:isPressed() then self:overview() end
        if MapActions.Focus:isPressed() then self:flyTo(self.selected) end
    end

    if MapActions.Select:isPressed() then
        local button = self:overControls(px, py)
        if button then
            button.action()
        elseif not self.hovered and self:clickTerritory(px, py) then
            -- A click on a territory's space filters by its faction (or clears it).
            if self.filter.searching then self:endSearch(false) end
        else
            if self.filter.searching then self:endSearch(false) end
            local target = self.hovered
            local now = self.time
            if target and sameTarget(target, self.lastClick.target) and now - self.lastClick.time < DOUBLE_CLICK_SECONDS then
                self:flyTo(target)
            end
            self:select(target)
            self.lastClick.time, self.lastClick.target = now, target
        end
    end
end

-- Frame ---------------------------------------------------------------------------------------

---How much the system layer shows, from the camera's distance.
function MapView:systemAlpha()
    if self.data.count == 0 then return 1 end
    local r = self.sysRadius or 1
    return 1 - smoothstep(r * 7, r * 32, self.camera.dist)
end

---Writes the system's bodies, their footprints on the system's plane and its orbits (relative to the
---eye) into the renderer's system texture: the bodies first (with drop lines), then the footprints,
---then the orbits. Returns the counts.
function MapView:writeSystem(alpha)
    local entries, orbits = self.entries, self.orbits
    local r = self.mapRenderer
    local nBodies, nOrbits = #entries, #orbits
    local feet = 0
    -- Footprints for bodies, stations and the player's ship; other ships have drop lines only.
    for _, e in ipairs(entries) do
        if e.kind ~= "star" and e.kind ~= "ship" then feet = feet + 1 end
    end
    local orbitBase = (nBodies + feet) * 4
    local buf = r:systemBuffer(orbitBase + nOrbits * 4)
    local cam = self.camera
    local ex, ey, ez = cam.eye[1], cam.eye[2], cam.eye[3]
    local k = self.sysScale
    -- Over the rendered scene the bodies keep their real heights: the scene cannot flatten.
    local hs = math.max(self.heightScale, self:worldAlpha())
    local mode = self.modes[self.mode]
    local data, out = self.data, self.out
    local worldA = self:worldAlpha()
    local view = VIEWS[self.view]
    local orbitStrength = 1 + (view.orbits - 1) * worldA
    local key = self.filter.key
    local sel = self.selected and self.selected.entry
    local hov = self.hovered and self.hovered.entry
    local origin = self.originPos
    local cx, cy, cz = self:systemCenter()
    -- How flat the plane looks from the eye: footprints are squashed by it.
    local squash = math.abs(cam.by)
    -- The orbits first: a moon's point fades with its orbit.
    local cpx = cam.h * 0.5 * cam.focal
    for j, o in ipairs(orbits) do
        local pp = o.parent and self:entryPos(o.parent) or origin
        local ox, oy, oz = cx + (pp.x - origin.x) * k, cy + (pp.y - origin.y) * k * hs, cz + (pp.z - origin.z) * k
        local radius = o.radius * k
        local dx, dy, dz = ox - ex, oy - ey, oz - ez
        local depth = math.max(math.sqrt(dx * dx + dy * dy + dz * dz), 1e-12)
        local radiusPx = radius * cpx / depth
        local c = ORBIT_COLOR[o.kind] or ORBIT_COLOR.planet
        -- An orbit shows once it is a ring on screen, not a smudge round its parent.
        local a = c[4] * smoothstep(5, 18, radiusPx)
        local width, dash = o.kind == "planet" and 1.3 or 0.9, 0
        if o.kind == "belt" then
            -- A belt or a planet's ring: a soft band, as wide as it is (within reason).
            width = Math.Clamp((o.width or 0) * k * cpx / depth, 2.5, 28)
            dash, a = 0, a * 0.45
        end
        if o.body and sel and same(sel.entity, o.body.entity) then a, width = math.min(0.75, a * 1.5), width + 0.5 end
        if o.kind == "moon" and o.body then o.body.fade = smoothstep(5, 18, radiusPx) end
        local f = (orbitBase + (j - 1) * 4) * 4
        buf[f], buf[f + 1], buf[f + 2], buf[f + 3] = dx, dy, dz, radius
        buf[f + 4], buf[f + 5], buf[f + 6], buf[f + 7] = o.u[1], o.u[2] * hs, o.u[3], width
        buf[f + 8], buf[f + 9], buf[f + 10], buf[f + 11] = o.v[1], o.v[2] * hs, o.v[3], dash
        buf[f + 12], buf[f + 13], buf[f + 14], buf[f + 15] = c[1], c[2], c[3], a * orbitStrength
    end
    local foot = nBodies
    for i, e in ipairs(entries) do
        local p = posOf(e)
        -- Heights above the system's plane scale with the map's 2D/3D blend.
        e.mx, e.my, e.mz = cx + (p.x - origin.x) * k, cy + (p.y - origin.y) * k * hs, cz + (p.z - origin.z) * k
        e.wx, e.wy, e.wz = p.x, p.y, p.z
        local c = e.color
        out.r, out.g, out.b, out.a = c[1], c[2], c[3], 1
        if mode.body then mode.body(data, e, out) end
        if key ~= nil and mode.bodyMatches and not mode.bodyMatches(data, e, key) and e.kind ~= "star" then
            out.a = out.a * 0.25
        end
        if e.kind == "moon" and e.fade then out.a = out.a * e.fade end
        e.shown = out.a
        -- Over the rendered scene the bodies are the scene's; stations and ships keep a glyph.
        local glyph = e.kind == "station" or e.kind == "ship" or e.kind == "player"
        local strength = glyph and view.glyphs or view.bodies
        local a = out.a * (1 + (strength - 1) * worldA)
        local f = (i - 1) * 16
        buf[f], buf[f + 1], buf[f + 2], buf[f + 3] = e.mx - ex, e.my - ey, e.mz - ez, e.radius * k
        buf[f + 4], buf[f + 5], buf[f + 6], buf[f + 7] = out.r, out.g, out.b, a
        local highlight = (sel and same(sel.entity, e.entity)) and 1 or ((hov and same(hov.entity, e.entity)) and 0.6 or 0)
        buf[f + 8], buf[f + 9], buf[f + 10], buf[f + 11] = KIND[e.kind], MIN_PX[e.kind], (e.entity.id or i) % 97 / 97, highlight
        -- Light from the system's star.
        local lx, ly, lz = origin.x - p.x, origin.y - p.y, origin.z - p.z
        local ll = math.sqrt(lx * lx + ly * ly + lz * lz)
        if ll > 0 then lx, ly, lz = lx / ll, ly / ll, lz / ll else lx, ly, lz = 0, 1, 0 end
        buf[f + 12], buf[f + 13], buf[f + 14], buf[f + 15] = lx, ly, lz, 0
        -- Its footprint on the plane, where its drop line lands.
        if e.kind ~= "star" and e.kind ~= "ship" then
            local g = foot * 16
            buf[g], buf[g + 1], buf[g + 2], buf[g + 3] = e.mx - ex, cy - ey, e.mz - ez, 0
            buf[g + 4], buf[g + 5], buf[g + 6], buf[g + 7] = out.r, out.g, out.b, out.a * 0.7 * hs
            buf[g + 8], buf[g + 9], buf[g + 10], buf[g + 11] = 7, (MIN_PX[e.kind] or 3) * 1.1, 0, 0
            buf[g + 12], buf[g + 13], buf[g + 14], buf[g + 15] = 0, 1, 0, squash
            foot = foot + 1
        end
    end
    r:writeSystem(orbitBase + nOrbits * 4)
    return nBodies + feet, nOrbits, orbitBase, nBodies
end

---Where a world position (a `Position` of the player's system) is on the screen, or nil behind the eye.
---@param pos Position
---@return number|nil x
---@return number|nil y
function MapView:worldToScreen(pos)
    local x, y, z = self:toMap(pos)
    local sx, sy = self.camera:project(x, y, z)
    return sx, sy
end

---The position of an entity of the system (from its entry when it has one).
function MapView:entryPos(entity)
    for _, e in ipairs(self.entries) do
        if same(e.entity, entity) then return posOf(e) end
    end
    local t = entity:get(PhysicsComponents.Transform)
    return t and t:getPos() or self.originPos
end

---Camera, bodies and uploads for this frame; call before the UI pass while the map is open.
---@param dt number Real seconds
function MapView:prepare(dt)
    if not self.isOpen then return end
    local clock = self.statsEvery and TimeStamp.Now()
    self.time = self.time + dt
    local r = self:renderer()
    self.rescanIn = (self.rescanIn or 0) - dt
    if self.rescanIn <= 0 then self:scanBodies() end
    if self.stylesDirty then self:writeStyles(self.stylesDirty == "fade") end
    r:advance(dt)
    self.originPos = self.originEntry and posOf(self.originEntry) or Position(0, 0, 0)

    -- Follow a body: the focus keeps on it, through a flight as well.
    if self.follow then
        local x, y, z = self:toMap(posOf(self.follow))
        local fl = self.camera.flight
        if fl then
            fl.to[1], fl.to[2], fl.to[3] = x, y, z
        else
            local f = self.camera.focus
            f[1], f[2], f[3] = x, y, z
        end
    end
    -- A scripted turn (`spin`, radians a second), to measure the map while it moves.
    if self.spin then self.camera.yawTarget = self.camera.yawTarget + self.spin * dt end
    -- Into 2D or back into 3D, over half a second.
    local target = self.flat and 0 or 1
    self.heightScale = self.heightScale + (target - self.heightScale) * math.min(1, dt * 7)
    if math.abs(target - self.heightScale) < 0.002 then self.heightScale = target end
    local w, h = Window:width(), Window:height()
    -- The game's field of view, so the hologram lies on the rendered scene.
    self.camera.fovY = math.rad(CameraManager:getFov())
    self.camera:update(dt, w, h)
    self.sysAlpha = self:systemAlpha()
    self.frameBodies, self.frameOrbits, self.frameOrbitBase, self.frameRealBodies = 0, 0, 0, 0
    if self.sysAlpha > 0.001 then
        self.frameBodies, self.frameOrbits, self.frameOrbitBase, self.frameRealBodies = self:writeSystem(self.sysAlpha)
    end
    -- The labels' layout, the galaxy's projection and picking run only when they could change: the
    -- view moved (then at most every third frame: text placement need not keep up with every frame,
    -- the labels' anchors are projected live), the styles, selection or hover changed, or (with the
    -- system's bodies moving) now and then.
    local moved = self:viewChanged()
    self.framesSinceLayout = (self.framesSinceLayout or 99) + 1
    local layout = self.labelsDirty
        or (moved and self.framesSinceLayout >= 3)
        or (not moved and self.layoutStale)
        or (self.sysAlpha > 0.05 and self.framesSinceLayout >= 15)
    if moved then self.layoutStale = true end
    if layout then
        self:projectGalaxy()
        self.framesSinceLayout, self.labelsDirty, self.layoutStale = 0, false, moved
    end
    self.layoutNow = layout
    local mp = Input:mouse():position()
    if layout or mp.x ~= self.pickX or mp.y ~= self.pickY then
        self.pickX, self.pickY = mp.x, mp.y
        local before = self.hovered
        self:pick()
        if not sameTarget(before, self.hovered) and (before or self.hovered) then self.labelsDirty = true end
    end
    if clock then self.stats.cpu = self.stats.cpu + clock:getElapsed() end
end

---Whether the view differs from the last frame's: the eye, where it looks, the distance, the screen,
---the 2D/3D blend and how much of the system shows.
function MapView:viewChanged()
    local cam, v = self.camera, self.viewSig or {}
    self.viewSig = v
    local now = { cam.eye[1], cam.eye[2], cam.eye[3], cam.bx, cam.by, cam.bz, cam.dist, cam.w, cam.h,
        self.heightScale, self.sysAlpha }
    local changed = #v == 0
    local tol = cam.dist * 1e-6
    for i = 1, #now do
        local t = (i <= 3 or i == 7) and tol or 1e-6
        if not v[i] or math.abs(now[i] - v[i]) > t then changed = true end
        v[i] = now[i]
    end
    return changed
end

---Projects every galaxy system onto the screen (labels and picking read it).
function MapView:projectGalaxy()
    local d, cam, sc = self.data, self.camera, self.screen
    local plane, hs = d.planeY or 0, self.heightScale
    for i = 1, d.count do
        local x, y, depth = cam:project(d.px[i], plane + (d.py[i] - plane) * hs, d.pz[i])
        sc.x[i], sc.y[i], sc.d[i] = x, y, depth
    end
end

---What is under the cursor: a body when the system shows, else a galaxy system.
function MapView:pick()
    local mp = Input:mouse():position()
    local mx, my = mp.x, mp.y
    self.hovered = nil
    if self:overControls(mx, my) then return end
    local best, bestD = nil, PICK_PX * PICK_PX
    local cam = self.camera
    if self.sysAlpha > 0.4 then
        for _, e in ipairs(self.entries) do
            if (e.shown or 1) > 0.2 then
                local x, y = cam:project(e.mx, e.my, e.mz)
                if x then
                    local dd = (x - mx) ^ 2 + (y - my) ^ 2
                    -- Ships give way to bodies at the same spot.
                    if e.kind == "ship" then dd = dd + 20 end
                    if dd < bestD then best, bestD = { entry = e }, dd end
                end
            end
        end
    end
    if not best and self.sysAlpha < 0.6 then
        local sc = self.screen
        for i = 1, self.data.count do
            local x = sc.x[i]
            if x then
                local dd = (x - mx) ^ 2 + (sc.y[i] - my) ^ 2
                if dd < bestD then best, bestD = { system = i }, dd end
            end
        end
    end
    self.hovered = best
end

-- Drawing -------------------------------------------------------------------------------------

---The grid spacing for the camera's distance: a power of ten and how far towards the next.
local function gridSpacing(dist)
    local l = math.log10(math.max(dist * 0.12, 1e-15))
    local fl = math.floor(l)
    return 10 ^ fl, l - fl
end

---Draws the map into the open UI pass.
---@param w number
---@param h number
function MapView:draw(w, h)
    if not self.isOpen or not self.mapRenderer then return end
    local clock = self.statsEvery and TimeStamp.Now()
    local cam, d = self.camera, self.data
    local ex, ey, ez = cam.eye[1], cam.eye[2], cam.eye[3]
    local sysA = self.sysAlpha or 1
    local frame = self.frame or {}
    self.frame = frame
    frame.view, frame.proj, frame.w, frame.h, frame.time = cam.view, cam.proj, w, h, self.time
    frame.focusDist = cam.dist
    frame.planeY = d.planeY or 0
    frame.hazeRadius = (d.medianLink or 1) * 0.95
    frame.galaxyOrigin = frame.galaxyOrigin or {}
    frame.galaxyOrigin[1], frame.galaxyOrigin[2], frame.galaxyOrigin[3] = -ex, -ey, -ez
    -- Zoomed into the system, the galaxy round it steps back.
    frame.galaxyAlpha = d.count > 0 and (1 - 0.55 * sysA) or 0
    -- Many systems on screen add up: their glow and haze weaken with the galaxy's size.
    frame.glow = Math.Clamp(math.sqrt(150 / math.max(d.count, 1)), 0.3, 1)
    frame.hiddenSystem = self.here
    frame.hiddenAlpha = smoothstep(0.15, 0.7, sysA)
    frame.systemAlpha = sysA
    frame.bodies, frame.orbits, frame.orbitBase = self.frameBodies or 0, self.frameOrbits or 0, self.frameOrbitBase or 0
    frame.realBodies = self.frameRealBodies or 0
    frame.heightScale = self.heightScale
    local _, scy = self:systemCenter()
    frame.systemPlane = scy - ey
    frame.dropAlpha = 0.5 * self.heightScale * (1 + (VIEWS[self.view].grid - 1) * self:worldAlpha())
    frame.stalks = d.count > 0 and not d.flat
    frame.stalkAlpha = 0.22 * (1 - sysA) * Math.Clamp(math.sqrt(150 / math.max(d.count, 1)) * 1.5, 0.35, 1)
    local view, worldA = VIEWS[self.view], self:worldAlpha()
    frame.backdropAlpha = 1 + (view.backdrop - 1) * worldA
    frame.gridSpacing, frame.gridBlend = gridSpacing(cam.dist)
    frame.hazeAlpha = 1 - 0.75 * sysA
    -- The galaxy's grid, round its centre, gives way to the system's round its star.
    local cx, cy, cz = self:systemCenter()
    local grids = frame.grids or { {}, {} }
    frame.grids = grids
    local g1, g2 = grids[1], grids[2]
    g1[1], g1[2], g1[3], g1[4], g1[5] = -ex, (d.planeY or 0) - ey, -ez, (d.radius or 1) * 1.35, (1 - sysA) * (d.count > 0 and 1 or 0)
    g2[1], g2[2], g2[3], g2[4], g2[5] = cx - ex, cy - ey, cz - ez, (self.sysRadius or 1) * 1.8,
        sysA * (1 + (view.grid - 1) * worldA)
    -- The system's plane as a lit disc out to its outermost orbit.
    g2[6] = (self.sysRadius or 1) * 1.04
    g1[6] = 0
    -- The territory floor and its volumes: in the galaxy view, the volumes as the map rises into 3D.
    local territory = (1 - sysA) * (d.count > 0 and 1 or 0)
    frame.territoryAlpha = territory
    frame.volumeAlpha = territory * self.heightScale * 0.9
    frame.volumeThickness = self:slabThickness()
    self.mapRenderer:draw(frame)

    self:drawOverlay(w, h)
    if clock then
        self.stats.cpu = self.stats.cpu + clock:getElapsed()
        self.stats.frames = self.stats.frames + 1
        if self.stats.frames >= self.statsEvery then
            Log.Info("MAP_STATS systems=%d links=%d bodies=%d orbits=%d map_cpu_ms=%.3f render_thread_ms=%.2f gpu_ms=%.2f",
                d.count, d.graph and #d.graph.links or 0, frame.bodies, frame.orbits,
                self.stats.cpu * 1000 / self.stats.frames, tonumber(Renderer:statsFrameTimeUs()) / 1000,
                Renderer:statsGpuAvailable() and tonumber(Renderer:statsGpuTotalUs()) / 1000 or -1)
            self.stats.frames, self.stats.cpu = 0, 0
        end
    end
end

-- Overlay: labels, the reticles, the mode bar, the legend, the panel ---------------------------
-- In the docked screens' style (`MapStyle`): glass panels with a cut corner, capitals over a rule,
-- Unageo words and Share Tech Mono numbers, the blue hologram accent, cyan for the selection.

local C, F = MapStyle.Color, MapStyle.Font

---Corner brackets round a point, turning slowly.
local function brackets(x, y, size, c, a, t)
    local len = math.max(4, size * 0.45)
    local ink = MapStyle.color(c, a)
    for k = 0, 3 do
        local ang = t * 0.6 + k * math.pi * 0.5 + math.pi * 0.25
        local ca, sa = math.cos(ang), math.sin(ang)
        local px, py = x + ca * size, y + sa * size
        local tx, ty = -sa, ca
        DrawEx.SimpleLine(px, py, px - ca * len * 0.7 + tx * len * 0.7, py - sa * len * 0.7 + ty * len * 0.7, ink, 1.5)
        DrawEx.SimpleLine(px, py, px - ca * len * 0.7 - tx * len * 0.7, py - sa * len * 0.7 - ty * len * 0.7, ink, 1.5)
    end
end

-- Text widths by face, size and text: labels repeat every frame.
local widths = {}

---A text's width in pixels at a design size.
local function widthOf(s, size, face)
    local px = math.floor(size * MapStyle.scale + 0.5)
    local key = (face or F.Medium) .. px
    local byText = widths[key]
    if not byText then
        byText = {}
        widths[key] = byText
    end
    local wv = byText[s]
    if not wv then
        wv = Cache.Font(face or F.Medium, px):getSize(s).z
        byText[s] = wv
    end
    return wv
end

---Whether a label's box (grown by LABEL_PAD) overlaps one placed already; places it if not. Placed
---boxes are kept in a grid of cells, so a frame's labels cost about linear time.
function MapView:place(x, y, w, h)
    -- Between layouts the placed labels stand: nothing is placed again.
    if not self.layingOut then return true end
    local pad = LABEL_PAD * MapStyle.scale
    x, y, w, h = x - pad, y - pad, w + 2 * pad, h + 2 * pad
    local L = self.labels
    local grid = L.grid
    local c0, c1 = math.floor(x / LABEL_CELL), math.floor((x + w) / LABEL_CELL)
    local r0, r1 = math.floor(y / LABEL_CELL), math.floor((y + h) / LABEL_CELL)
    for cx = c0, c1 do
        for cy = r0, r1 do
            local cell = grid[cx * 4096 + cy]
            if cell and cell.frame == L.frame then
                for i = 1, cell.n do
                    local b = cell[i]
                    if x < b[1] + b[3] and x + w > b[1] and y < b[2] + b[4] and y + h > b[2] then return false end
                end
            end
        end
    end
    L.count = L.count + 1
    local b = L.placed[L.count] or {}
    b[1], b[2], b[3], b[4] = x, y, w, h
    L.placed[L.count] = b
    for cx = c0, c1 do
        for cy = r0, r1 do
            local key = cx * 4096 + cy
            local cell = grid[key]
            if not cell then
                cell = { n = 0 }
                grid[key] = cell
            end
            if cell.frame ~= L.frame then cell.frame, cell.n = L.frame, 0 end
            cell.n = cell.n + 1
            cell[cell.n] = b
        end
    end
    return true
end

---Keeps a label the layout placed: drawn every frame (`drawLabels`) at its anchor as projected then,
---with the same offset, so it moves with its point between layouts. `kind`: "system" (`ref` an id),
---"body" (an entry) or "region".
function MapView:addLabel(kind, ref, text, size, ax, ay, lx, ly, w, h, color, alpha, face)
    local list = self.labelList
    local n = #list + 1
    local l = list[n] or {}
    l.kind, l.ref, l.text, l.size, l.dx, l.dy, l.w, l.h = kind, ref, text, size, lx - ax, ly - ay, w, h
    l.color, l.alpha, l.face = color, alpha, face
    list[n] = l
end

---Where a galaxy system is on the screen now (projected this frame, not from the last layout).
function MapView:systemScreen(i)
    local d = self.data
    local plane = d.planeY or 0
    return self.camera:project(d.px[i], plane + (d.py[i] - plane) * self.heightScale, d.pz[i])
end

---Draws the labels of the last layout at their anchors' places this frame.
function MapView:drawLabels()
    local cam, plane, hs = self.camera, self.data.planeY or 0, self.heightScale
    for _, l in ipairs(self.labelList) do
        local x, y
        if l.kind == "system" then
            x, y = self:systemScreen(l.ref)
        elseif l.kind == "body" then
            local e = l.ref
            if e.mx then x, y = cam:project(e.mx, e.my, e.mz) end
        else
            local r = l.ref
            x, y = cam:project(r.x, plane + (r.y - plane) * hs, r.z)
        end
        if x then MapStyle.text(l.text, l.size, x + l.dx, y + l.dy, l.w, l.h, l.color, l.alpha, l.face) end
    end
end

function MapView:drawOverlay(w, h)
    MapStyle.setWindow(w, h)
    local k = MapStyle.scale
    -- Which labels show is laid out now and then (`prepare` decides); they are drawn every frame.
    local layout = self.layoutNow or not self.labelList
    self.layingOut = layout
    if layout then
        self.labels.count = 0
        self.labels.frame = (self.labels.frame or 0) + 1
        self.labelList = self.labelList or {}
        for i = #self.labelList, 1, -1 do self.labelList[i] = nil end
    end
    self.ui.buttons = {}
    local sysA = self.sysAlpha or 1
    -- The fixed pieces first, so the labels keep out of them.
    self:drawModeBar(w, h)
    self:drawTitle(w, h)
    local panelW = math.floor(320 * k)
    local px, py = w - panelW - math.floor(24 * k), math.floor(96 * k)
    local panelH = self:drawPanel(px, py, panelW, true)
    if panelH > 0 then self:place(px - 6 * k, py - 6 * k, panelW + 12 * k, panelH + 12 * k) end
    local lx, lb = math.floor(20 * k), h - math.floor(44 * k)
    local legendH = self:drawLegend(lx, lb, true)
    if legendH > 0 then self:place(lx - 6 * k, lb - legendH - 6 * k, 290 * k, legendH + 12 * k) end

    -- The player's system's chip keeps its space.
    if layout and self.here and self.data.count > 0 and sysA < 0.6 and self.screen.x[self.here] then
        self:place(self.screen.x[self.here] - 60 * k, self.screen.y[self.here] + 14 * k, 120 * k, 20 * k)
    end
    -- The territories' names under everything else.
    if layout then
        if sysA < 0.6 and self.regions then self:drawRegions(1 - sysA) end
        if sysA > 0.05 then self:drawBodyLabels(sysA) end
        if sysA < 0.8 and self.data.count > 0 then self:drawGalaxyLabels(1 - sysA) end
    end
    self.layingOut = false
    self:drawLabels()
    -- The autopilot's route, over the system.
    if self.routeOverlay and sysA > 0.3 then
        RouteOverlayRenderSystem:draw(self.routeOverlay, MapView.worldToScreen, self)
    end
    self:drawReticles()
    if panelH > 0 then self:drawPanel(px, py, panelW) end
    if legendH > 0 then self:drawLegend(lx, lb) end
    self:drawScale(w, h)
    MapStyle.text("Scroll zoom    Right drag turn    Middle drag / WASD pan    Click select    Double click fly    Tab system / galaxy    Home galaxy    1-6 or Q / E modes    / search    T 2D / 3D    V view",
        12, 0, h - 26 * k, w, 18 * k, C.Ink3, 0.9, F.Regular, 0.5)
end

function MapView:drawModeBar(w)
    local k = MapStyle.scale
    local modes = self.modes
    local bw, bh, gap = math.floor(124 * k), math.floor(32 * k), math.floor(6 * k)
    local total = #modes * bw + (#modes - 1) * gap
    local x0, y = math.floor((w - total) * 0.5), math.floor(20 * k)
    local mp = Input:mouse():position()
    for i, m in ipairs(modes) do
        local x = x0 + (i - 1) * (bw + gap)
        local active = i == self.mode
        local over = mp.x >= x and mp.x <= x + bw and mp.y >= y and mp.y <= y + bh
        local look = active and MapStyle.Button.Selected or MapStyle.Button.Plain
        DrawEx.SimpleRect(x, y, bw, bh, MapStyle.color(C.Void, 0.75))
        MapStyle.button(x, y, bw, bh, m.name:upper(), look, over)
        MapStyle.text(tostring(i), 11, x + 8 * k, y, 14 * k, bh, active and C.Cyan or C.Ink3, 1, F.Number)
        self.ui.buttons[#self.ui.buttons + 1] = { x = x, y = y, w = bw, h = bh, action = function() self:setMode(i) end }
    end
    -- Q and E step through the modes: their key caps either side of the bar.
    local capW = math.floor(26 * k)
    for side, key in ipairs({ "Q", "E" }) do
        local x = side == 1 and (x0 - gap - capW) or (x0 + total + gap)
        local over = mp.x >= x and mp.x <= x + capW and mp.y >= y and mp.y <= y + bh
        DrawEx.SimpleRect(x, y, capW, bh, MapStyle.color(C.Void, 0.75))
        MapStyle.button(x, y, capW, bh, key, MapStyle.Button.Plain, over, 12)
        local step = side == 1 and -1 or 1
        self.ui.buttons[#self.ui.buttons + 1] = { x = x, y = y, w = capW, h = bh,
            action = function() self:setMode((self.mode - 1 + step) % #self.modes + 1) end }
    end
    -- The views, at the right of the bar.
    local vw = math.floor(96 * k)
    local vx = w - math.floor(24 * k) - #VIEWS * vw
    for i, v in ipairs(VIEWS) do
        local x = vx + (i - 1) * vw
        local active = i == self.view
        local over = mp.x >= x and mp.x <= x + vw and mp.y >= y and mp.y <= y + bh
        DrawEx.SimpleRect(x, y, vw, bh, MapStyle.color(C.Void, 0.75))
        MapStyle.button(x, y, vw, bh, v.name:upper(), active and MapStyle.Button.Selected or MapStyle.Button.Plain, over, 12)
        self.ui.buttons[#self.ui.buttons + 1] = { x = x, y = y, w = vw, h = bh, action = function() self:setView(i) end }
    end
    MapStyle.text("V  VIEW", 10, vx, y + bh + 4 * k, #VIEWS * vw, 16 * k, C.Ink3, 1, F.Number, 1)
    -- 2D or 3D, left of the views.
    local dw = math.floor(44 * k)
    local dx0 = vx - math.floor(12 * k) - 2 * dw
    for i, label in ipairs({ "2D", "3D" }) do
        local x = dx0 + (i - 1) * dw
        local active = (i == 1) == self.flat
        local over = mp.x >= x and mp.x <= x + dw and mp.y >= y and mp.y <= y + bh
        DrawEx.SimpleRect(x, y, dw, bh, MapStyle.color(C.Void, 0.75))
        MapStyle.button(x, y, dw, bh, label, active and MapStyle.Button.Selected or MapStyle.Button.Plain, over, 12)
        self.ui.buttons[#self.ui.buttons + 1] = { x = x, y = y, w = dw, h = bh, action = function() self:setFlat(i == 1) end }
    end
    MapStyle.text("T", 10, dx0, y + bh + 4 * k, 2 * dw, 16 * k, C.Ink3, 1, F.Number, 1)
    self:place(dx0 - 4, 10, vx - dx0 + #VIEWS * vw + 8, bh + 30 * k)
    local mode = modes[self.mode]
    if mode.hint then MapStyle.text(mode.hint, 12, 0, y + bh + 6 * k, w, 18 * k, C.Ink3, 1, F.Regular, 0.5) end
    self:place(x0 - capW - gap - 4, 10, total + 2 * (capW + gap) + 8, bh + 36 * k)
end

function MapView:drawTitle(w, h)
    local d, k = self.data, MapStyle.scale
    local sysA = self.sysAlpha or 1
    local here = self.here and d.names[self.here]
    local title, note
    if sysA > 0.5 or d.count == 0 then
        title = here or "Star system"
        note = string.format("System · %d bodies", #self.entries)
    else
        title = "Galaxy"
        note = string.format("%s · %d systems · %d links", d.graph.shape or "", d.count, #d.graph.links)
    end
    local x, y = math.floor(20 * k), math.floor(20 * k)
    local tw = math.max(widthOf(title:upper(), 18, F.Semibold), widthOf(note, 12, F.Regular)) + 44 * k
    MapStyle.panel(x, y, tw, 56 * k, 0.85)
    DrawEx.SimpleRect(x + 1, y + 16 * k, 2, 28 * k, MapStyle.color(C.Holo))
    MapStyle.text(title:upper(), 18, x + 16 * k, y + 6 * k, tw, 26 * k, C.Ink, 1, F.Semibold)
    MapStyle.text(note, 12, x + 16 * k, y + 30 * k, tw, 18 * k, C.Ink3, 1, F.Regular)
    self:place(x - 4, y - 4, tw + 8, 64 * k)
end

function MapView:drawGalaxyLabels(alpha)
    local d, sc = self.data, self.screen
    local order = self.labelOrder
    if not order then return end
    local k = MapStyle.scale
    local w, h = self.camera.w, self.camera.h
    local shown = 0
    local hov = self.hovered and self.hovered.system
    local sel = self.selected and self.selected.system
    local function label(i, strong)
        local x, y = sc.x[i], sc.y[i]
        if not x or x < -50 or x > w + 50 or y < -20 or y > h + 20 then return false end
        local name = d.names[i]
        local size = strong and 14 or 12
        local face = strong and F.Semibold or F.Medium
        local lw, lh = widthOf(name, size, face) + 4, (size + 4) * k
        local lx, ly = x + 15 * k, y - lh * 0.5
        if not self:place(lx, ly, lw, lh) and not strong then return false end
        local depthA = Math.Clamp(1.25 - 0.3 * math.log(math.max(sc.d[i] / self.camera.dist, 1), 2), 0.35, 1)
        local p = (self.priority[i] or 1)
        local a = alpha * depthA * (strong and 1 or Math.Clamp(0.5 + p * 0.3, 0.5, 0.95))
        local c = (i == sel) and C.Cyan or (strong and C.Ink or C.Ink2)
        self:addLabel("system", i, name, size, x, y, lx, ly, lw + 40, lh, c, a, face)
        return true
    end
    -- The selection, the hovered, the player's system first, then by priority.
    if sel then label(sel, true) end
    if hov and hov ~= sel then label(hov, true) end
    if self.here and self.here ~= sel and self.here ~= hov then label(self.here, true) end
    -- Tried at most a few times the labels shown: past that the screen is full.
    local tries = 0
    for _, i in ipairs(order) do
        if shown >= MAX_GALAXY_LABELS or tries >= MAX_GALAXY_LABELS * 5 then break end
        tries = tries + 1
        if i ~= sel and i ~= hov and i ~= self.here then
            if label(i, false) then shown = shown + 1 end
        end
    end
end

local BODY_RANK = { star = 1, planet = 2, player = 2, station = 3, moon = 4, ship = 6 }

function MapView:drawBodyLabels(alpha)
    local cam, k = self.camera, MapStyle.scale
    local sel = self.selected and self.selected.entry
    local hov = self.hovered and self.hovered.entry
    -- Stars, planets and the selection first; moons and stations where there is room; a ship only
    -- when it is selected or under the cursor.
    local order = self.bodyOrder or {}
    local n = 0
    for _, e in ipairs(self.entries) do
        local rank = BODY_RANK[e.kind] or 5
        if (sel and same(e.entity, sel.entity)) or (hov and same(e.entity, hov.entity)) then rank = 0 end
        if e.kind ~= "ship" or rank == 0 then
            n = n + 1
            local item = order[n] or {}
            item[1], item[2] = e, rank
            order[n] = item
        end
    end
    for i = n + 1, #order do order[i] = nil end
    self.bodyOrder = order
    table.sort(order, function(a, b)
        if a[2] ~= b[2] then return a[2] < b[2] end
        return a[1].entity.id < b[1].entity.id
    end)
    for _, item in ipairs(order) do
        local e, rank = item[1], item[2]
        if (e.shown or 1) > 0.25 and e.mx then
            local x, y, depth = cam:project(e.mx, e.my, e.mz)
            if x then
                local px = math.max(cam:pixels(e.radius * self.sysScale, depth), MIN_PX[e.kind] or 3)
                local size = rank <= 2 and 14 or 12
                local face = rank <= 1 and F.Semibold or F.Medium
                local lw, lh = widthOf(e.label, size, face) + 4, (size + 4) * k
                local lx, ly = x + px + 6 * k, y - lh * 0.5
                if self:place(lx, ly, lw, lh) or rank == 0 then
                    local isSel = sel and same(e.entity, sel.entity)
                    local c = isSel and C.Cyan or (rank <= 2 and C.Ink or C.Ink2)
                    self:addLabel("body", e, e.label, size, x, y, lx, ly, lw + 40, lh, c, alpha * math.min(1, e.shown or 1), face)
                end
            end
        end
    end
end

function MapView:drawReticles()
    local cam, d, sc = self.camera, self.data, self.screen
    local t, k = self.time, MapStyle.scale
    local sysA = self.sysAlpha or 1
    -- The player's system on the galaxy map: a slow pulse.
    if self.here and d.count > 0 and sysA < 0.6 then
        local x, y = self:systemScreen(self.here)
        if x then
            local pulse = 0.5 + 0.5 * math.sin(t * 3)
            local a = (1 - sysA) * (0.55 + 0.35 * pulse)
            DrawEx.Ring(x, y, (13 + 3 * pulse) * k, MapStyle.color(C.UpInk, a), true)
            -- On a dark chip, so it reads over whatever lies under it.
            local label = "YOU ARE HERE"
            local tw = widthOf(label, 11, F.Semibold) + 12 * k
            local cx, cy = x - tw * 0.5, y + 16 * k
            DrawEx.SimpleRect(cx, cy, tw, 17 * k, MapStyle.color(C.Void, 0.85 * (1 - sysA)))
            DrawEx.SimpleBorder(1, cx, cy, tw, 17 * k, MapStyle.color(C.UpInk, 0.6 * (1 - sysA)))
            MapStyle.text(label, 11, cx, cy, tw, 17 * k, C.UpInk, (1 - sysA) * 0.95, F.Semibold, 0.5)
        end
    end
    local function at(target)
        if not target then return nil end
        if target.system then
            if sysA > 0.6 then return nil end
            local x, y = self:systemScreen(target.system)
            if not x then return nil end
            return x, y, 11 * k
        end
        local e = target.entry
        if not e.mx or sysA < 0.3 then return nil end
        local x, y, depth = cam:project(e.mx, e.my, e.mz)
        if not x then return nil end
        return x, y, math.max(cam:pixels(e.radius * self.sysScale, depth), MIN_PX[e.kind] or 3) + 7 * k
    end
    local hx, hy, hs = at(self.hovered)
    if hx and not sameTarget(self.hovered, self.selected) then
        DrawEx.Ring(hx, hy, hs, MapStyle.color(C.Line2), false)
    end
    local sx, sy, ss = at(self.selected)
    if sx then brackets(sx, sy, ss + 4 * k, C.Cyan, 0.95, t) end
end

---The selection's panel: drawn, or with `measure` only its height returned.
function MapView:drawPanel(x, y, w, measure)
    local d, k = self.data, MapStyle.scale
    local s = self.selected
    local lines, title, note = {}, "", ""
    local accent = C.Ink
    local mode = self.modes[self.mode]
    local keyed = (not s) and self.filter.key ~= nil and mode.keyInfo and self:keyInfo()
    if not s and not keyed then return 0 end
    if keyed then
        title, note, lines = keyed.title or "", keyed.note or "", keyed.lines or {}
        accent = C.Cyan
    elseif s.system then
        local id = s.system
        title = d.names[id]
        local g = d.graph.systems[id]
        local hops = d.hops[id]
        note = id == self.here and "You are here"
            or (hops and string.format("%d jump%s", hops, hops == 1 and "" or "s") or "Unreachable")
        local mode = self.modes[self.mode]
        if mode.info then lines = mode.info(d, id) or {} end
        local c = d:civ(id)
        if c and self.mode ~= 2 then
            table.insert(lines, 1, { "Owner", d:factionName(c.owner) or "none", color = c.owner and { d.factionColor(c.owner) } or nil })
        end
        if g.region then table.insert(lines, 1, { "Region", g.region }) end
        lines[#lines + 1] = { "Links", tostring(#g.links) }
        if self.route and #self.route > 1 then lines[#lines + 1] = { "Route", string.format("%d jumps", #self.route - 1), color = C.Cyan } end
        accent = C.Cyan
    elseif s.entry then
        local e = s.entry
        title = e.label
        note = e.kind == "player" and "Your ship" or (e.kind:gsub("^%l", string.upper))
        accent = C.Cyan
        if e.kind == "player" then
            -- Your ship: what it is, where it is, whose it is.
            local data = e.entity:get(ConstructsComponents.ShipData)
            local class = data and (data:getClass() or data:getShipType())
            if class then lines[#lines + 1] = { "Class", tostring(class) } end
            if self.here and d.names[self.here] then lines[#lines + 1] = { "System", d.names[self.here] } end
        else
            lines[#lines + 1] = { "Radius", UniverseScaleConfig:formatDistance(e.radius or 0) }
        end
        if self.playerShip and not same(e.entity, self.playerShip) and e.wx then
            local ship = self.playerShip:get(PhysicsComponents.RigidBody)
            ship = ship and ship:getRigidBody()
            if ship then
                local p = ship:getPos()
                local dist = math.sqrt((p.x - e.wx) ^ 2 + (p.y - e.wy) ^ 2 + (p.z - e.wz) ^ 2)
                lines[#lines + 1] = { "Distance", UniverseScaleConfig:formatDistance(dist) }
            end
        end
        if e.orbitRadius then lines[#lines + 1] = { "Orbit", UniverseScaleConfig:formatDistance(e.orbitRadius) } end
        if e.factionName then lines[#lines + 1] = { "Faction", (e.factionName:gsub("^the ", "")), color = e.factionColor } end
        if e.stance and e.kind ~= "player" then
            local stanceColor = ({ hostile = C.DownInk, friendly = C.UpInk, own = C.Cyan, neutral = C.Warn })[e.stance]
            lines[#lines + 1] = { "Stance", (e.stance:gsub("^%l", string.upper)), color = stanceColor }
        end
    end
    local rowH = math.floor(22 * k)
    local footer = (s and s.entry and s.entry.kind ~= "player") and 26 * k or 0
    local hgt = 34 * k + 6 * k + #lines * rowH + 10 * k + footer
    if measure then return hgt end
    MapStyle.panel(x, y, w, hgt)
    local ly = MapStyle.head(x, y, w - 14 * k, title, note, accent)
    for _, l in ipairs(lines) do
        local c = l.color
        if c and not c[4] then c = { c[1], c[2], c[3], 1 } end
        if l.color then
            DrawEx.SimpleRect(x + 14 * k, ly + rowH * 0.5 - 3 * k, 6 * k, 6 * k, MapStyle.color(c))
            MapStyle.row(x + 26 * k, ly, w - 40 * k, rowH, l[1], l[2], c)
        else
            MapStyle.row(x + 14 * k, ly, w - 28 * k, rowH, l[1], l[2])
        end
        ly = ly + rowH
    end
    if footer > 0 then
        DrawEx.SimpleRect(x + 1, ly + 4 * k, w - 2, 1, MapStyle.color(C.Line3))
        MapStyle.text("ENTER  autopilot to it", 11, x + 14 * k, ly + 6 * k, w, 20 * k, C.Holo, 1, F.Semibold)
    end
    return hgt
end

---The legend's entries the search leaves (all without a search).
function MapView:legendEntries()
    -- Made once a style write and search: a mode's legend can list hundreds of factions.
    local cache = self.legendCache
    local q = self.filter.query:lower()
    if cache and cache.mode == self.mode and cache.query == q then return cache.list end
    local mode = self.modes[self.mode]
    local list = (mode.legend and self.data.count > 0) and mode.legend(self.data) or {}
    if q ~= "" then
        local kept = {}
        for _, item in ipairs(list) do
            if item[4]:lower():find(q, 1, true) then kept[#kept + 1] = item end
        end
        list = kept
    end
    self.legendCache = { mode = self.mode, query = q, list = list }
    return list
end

local LEGEND_ROWS = 14

---The mode's legend, its bottom at `bottom`: a search field, and its entries as rows a click filters
---the map by (again: clears it). Drawn, or with `measure` only its height returned.
function MapView:drawLegend(x, bottom, measure)
    local mode, k = self.modes[self.mode], MapStyle.scale
    if self.data.count == 0 or not mode.legend then return 0 end
    local list = self:legendEntries()
    local shown = math.min(#list, LEGEND_ROWS)
    local rowH = math.floor(20 * k)
    local w = math.floor(280 * k)
    local searchH = math.floor(28 * k)
    local more = #list > shown and rowH or 0
    local hgt = 34 * k + 8 * k + searchH + 6 * k + math.max(shown, 1) * rowH + more + 8 * k
    if measure then return hgt end
    local y = bottom - hgt
    MapStyle.panel(x, y, w, hgt, 0.88)
    local ly = MapStyle.head(x, y, w - 14 * k, mode.name, self.filter.key ~= nil and "Filtered · click again to clear" or "Click to filter")
    -- The search field.
    local sx, sw = x + 12 * k, w - 24 * k
    local f = self.filter
    local mp = Input:mouse():position()
    local over = mp.x >= sx and mp.x <= sx + sw and mp.y >= ly and mp.y <= ly + searchH
    DrawEx.SimpleRect(sx, ly, sw, searchH, MapStyle.color(f.searching and C.HoloDim or C.Void, f.searching and 1 or 0.7))
    DrawEx.SimpleBorder(1, sx, ly, sw, searchH, MapStyle.color(f.searching and C.Holo or (over and C.Line2 or C.Line)))
    local caret = (f.searching and math.floor(self.time * 2) % 2 == 0) and "|" or ""
    if f.query == "" and not f.searching then
        MapStyle.text("Search systems and names    /", 12, sx + 10 * k, ly, sw, searchH, C.Ink3, 1, F.Regular)
    else
        MapStyle.text(f.query .. caret, 13, sx + 10 * k, ly, sw, searchH, C.Ink, 1, F.Medium)
    end
    self.ui.buttons[#self.ui.buttons + 1] = { x = sx, y = ly, w = sw, h = searchH, action = function() self:beginSearch() end }
    ly = ly + searchH + 6 * k
    for i = 1, shown do
        local item = list[i]
        local c = { item[1], item[2], item[3], 1 }
        local keyed = item.key ~= nil
        local active = keyed and f.key == item.key
        local rx, rw = x + 8 * k, w - 16 * k
        local rowOver = keyed and mp.x >= rx and mp.x <= rx + rw and mp.y >= ly and mp.y <= ly + rowH
        if active then
            DrawEx.SimpleRect(rx, ly, rw, rowH, MapStyle.color(C.HoloDim))
            DrawEx.SimpleBorder(1, rx, ly, rw, rowH, MapStyle.color(C.Holo, 0.8))
        elseif rowOver then
            DrawEx.SimpleRect(rx, ly, rw, rowH, MapStyle.color(C.Raise, 0.8))
        end
        local dim = (f.key ~= nil and not active) and 0.5 or 1
        DrawEx.SimpleRect(x + 16 * k, ly + rowH * 0.5 - 3 * k, 12 * k, 6 * k, MapStyle.color(c, dim))
        MapStyle.text(item[4], 12, x + 36 * k, ly, w - 90 * k, rowH, active and C.Cyan or C.Ink2, dim, F.Regular)
        if item.count then
            MapStyle.text(tostring(item.count), 12, x, ly, w - 16 * k, rowH, C.Ink3, dim, F.Number, 1)
        end
        if keyed then
            local key = item.key
            self.ui.buttons[#self.ui.buttons + 1] = { x = rx, y = ly, w = rw, h = rowH, action = function() self:setFilter(key) end }
        end
        ly = ly + rowH
    end
    if shown == 0 then MapStyle.text("Nothing matches", 12, x + 16 * k, ly, w, rowH, C.Ink3, 1, F.Regular) end
    if more > 0 then
        MapStyle.text(string.format("+%d more: search to narrow", #list - shown), 11, x + 16 * k, ly + (shown == 0 and rowH or 0), w, rowH, C.Ink3, 1, F.Regular)
    end
    return hgt
end

---The territories' names across their space: large, faint capitals at the middle of each, those of
---the filtered faction bright.
function MapView:drawRegions(alpha)
    local d, cam, k = self.data, self.camera, MapStyle.scale
    local plane, hs = d.planeY or 0, self.heightScale
    -- The largest territories name themselves first; a name that would cover another is made
    -- smaller once, else left out.
    local order = self.regionOrder
    if order ~= self.regions then
        table.sort(self.regions, function(a, b)
            if #a.ids ~= #b.ids then return #a.ids > #b.ids end
            return a.key < b.key
        end)
        self.regionOrder = self.regions
    end
    -- The largest ones only: past them a name has no room anyway, and each costs a placement.
    for idx, r in ipairs(self.regions) do
        if idx > MAX_REGION_NAMES and self.filter.key ~= r.key then goto continue end
        local n = #r.ids
        if n >= 3 then
            local x, y = cam:project(r.x, plane + (r.y - plane) * hs, r.z)
            if x then
                local active = self.filter.key == r.key
                local faded = self.filter.key ~= nil and not active
                local text = r.text
                local size = Math.Clamp(11 + math.sqrt(n) * 2.2, 13, 26)
                local placed = false
                for _ = 1, 2 do
                    local tw = widthOf(text, size, F.Semibold)
                    local th = (size + 6) * k
                    if active or self:place(x - tw * 0.5, y - th * 0.5, tw, th) then
                        local cr, cg, cb = d.factionColor(r.key)
                        local a = alpha * (active and 0.95 or (faded and 0.12 or 0.42))
                        local c = { 0.6 + 0.4 * cr, 0.6 + 0.4 * cg, 0.6 + 0.4 * cb, 1 }
                        self:addLabel("region", r, text, size, x, y, x - tw * 0.5, y - th * 0.5, tw + 4, th, c, a, F.Semibold)
                        placed = true
                        break
                    end
                    size = math.max(11, size * 0.72)
                end
            end
        end
        ::continue::
    end
end

---A scale bar at the bottom right: a round length near a ninth of the screen at the focus.
function MapView:drawScale(w, h)
    local cam, k = self.camera, MapStyle.scale
    local perPx = cam.dist / (cam.focal * cam.h * 0.5)
    local target = perPx * w * 0.11
    local sysA = self.sysAlpha or 1
    local label, length
    if sysA > 0.5 and self.sysScale then
        local gu = target / self.sysScale
        local p = 10 ^ math.floor(math.log10(gu))
        local m = gu / p >= 5 and 5 or (gu / p >= 2 and 2 or 1)
        length = m * p * self.sysScale / perPx
        label = UniverseScaleConfig:formatDistance(m * p)
    else
        local p = 10 ^ math.floor(math.log10(math.max(target, 1e-9)))
        local m = target / p >= 5 and 5 or (target / p >= 2 and 2 or 1)
        length = m * p / perPx
        label = string.format("%g ly", m * p)
    end
    local x1, y = w - 30 * k, h - 48 * k
    local x0 = x1 - length
    local c = MapStyle.color(C.Ink2, 0.85)
    DrawEx.SimpleLine(x0, y, x1, y, c, 1.5)
    DrawEx.SimpleLine(x0, y - 5 * k, x0, y + 5 * k, c, 1.5)
    DrawEx.SimpleLine(x1, y - 5 * k, x1, y + 5 * k, c, 1.5)
    MapStyle.text(label, 13, x0, y - 22 * k, length, 16 * k, C.Ink2, 1, F.Number, 0.5)
end

-- Scripted views, for captures --------------------------------------------------------------

---Runs a scripted view step (`LTHEORY_MAP`): `actions` separated by commas, each `open`, `close`,
---`mode=<n>`, `galaxy`, `system`, `fly=galaxy|system`, `yaw=<deg>`, `pitch=<deg>`, `dist=<ly>`,
---`zoom=<steps>`, `select=here|<id>|planet|station`, `focus` (fly to the selection).
---@param actions string
---@return string|nil What to do with the map's state: "open" or "close"
function MapView:script(actions)
    local result = nil
    for act in actions:gmatch("[^,]+") do
        local key, value = act:match("^%s*([%w_]+)=?(.-)%s*$")
        local cam = self.camera
        if key == "open" or key == "close" then
            result = key
        elseif key == "mode" then
            self:setMode(tonumber(value) or 1)
        elseif key == "galaxy" then
            local d = self.data
            cam:set(0, d.planeY or 0, 0, (d.radius or 1) * 1.7)
            self.follow = nil
        elseif key == "system" then
            local x, y, z = self:systemCenter()
            cam:set(x, y, z, (self.sysRadius or 1) * 3.2)
            self.follow = nil
        elseif key == "fly" then
            if value == "galaxy" then self:overview() else self:flyTo({ system = self.here }) end
        elseif key == "yaw" then
            cam.yaw, cam.yawTarget = math.rad(tonumber(value) or 0), math.rad(tonumber(value) or 0)
        elseif key == "pitch" then
            cam.pitch, cam.pitchTarget = math.rad(tonumber(value) or 45), math.rad(tonumber(value) or 45)
        elseif key == "dist" then
            local v = tonumber(value) or 1
            cam.dist, cam.distTarget = v, v
        elseif key == "zoom" then
            local v = tonumber(value) or 0
            cam.dist = cam.dist * math.exp(-0.25 * v)
            cam.distTarget = cam.dist
        elseif key == "select" then
            if value == "here" then
                self:select({ system = self.here })
            elseif value == "planet" or value == "station" then
                for _, e in ipairs(self.entries) do
                    if e.kind == value then self:select({ entry = e }); break end
                end
            else
                local id = tonumber(value)
                if id then
                    self:select({ system = id })
                elseif self.data.count > 0 then
                    -- The farthest reachable system, a long route.
                    local far, most = nil, -1
                    for sid, hops in pairs(self.data.hops) do
                        if hops > most or (hops == most and sid < far) then far, most = sid, hops end
                    end
                    self:select({ system = far })
                end
            end
        elseif key == "spin" then
            self.spin = tonumber(value)
        elseif key == "flat" then
            self:setFlat(value ~= "0")
        elseif key == "filter" then
            local mode = self.modes[self.mode]
            local list = mode.legend and mode.legend(self.data) or {}
            local n = tonumber(value) or 1
            if list[n] and list[n].key ~= nil then self:setFilter(list[n].key) end
        elseif key == "search" then
            self.filter.query = value
            self.stylesDirty = self.stylesDirty or "fade"
        elseif key == "view" then
            self:setView(tonumber(value) or 1)
        elseif key == "focus" then
            self:flyTo(self.selected)
        end
    end
    return result
end

return MapView

local Registry = require("Core.ECS.Registry")
local UniverseScaleConfig = require("Config.Gen.UniverseScaleConfig")
local PhysicsComponents = require("Modules.Physics.Components")
local SpatialComponents = require("Modules.Spatial.Components")
local CoreComponents = require("Modules.Core.Components")
local NameComponent = require("Modules.Core.Components.NameComponent")
local CelestialComponents = require("Modules.CelestialObjects.Components")
local PlanetTypes = require("Config.UI.PlanetTypes")
local StarTypes = require("Config.UI.StarTypes")
local ConstructsComponents = require("Modules.Constructs.Components")
local TravelComponents = require("Modules.Travel.Components")
local GateManager = require("Modules.Travel.Managers.GateManager")
local Factions = require("Modules.Factions.Components")
local FactionManager = require("Modules.Factions.Managers.FactionManager")
local OrbitMath = require("Shared.Helpers.OrbitMath")
local ScreenEvents = require("Shared.Helpers.ScreenEvents")
local MapCamera = require("Modules.Map.MapCamera")
local MapBattles = require("Modules.Map.MapBattles")
local MapData = require("Modules.Map.MapData")
local QueryKinds = require("Shared.Query.QueryKinds")
local PlayerFleet = require("Modules.Player.Managers.PlayerFleet")
local DiscoveryDefs = require("Shared.Definitions.DiscoveryDefs")
local Knowledge = require("Modules.Discovery.Managers.Knowledge")
local DiscoveryThings = require("Modules.Discovery.Managers.DiscoveryThings")
local DiscoveryRenderSystem = require("Modules.UI.Systems.DiscoveryRenderSystem")
local MapRenderer = require("Modules.Map.Render.MapRenderer")
local Modes = require("Modules.Map.Modes")
local CommandModes = require("Modules.Map.Command")
local GameMenu = require("Modules.Map.GameMenu")
local MapStyle = require("Modules.Map.MapStyle")
local MapOverlay = require("Modules.Map.MapOverlay")
local CameraEntity = require("Modules.Cameras.Entities").Camera
local CameraManager = require("Modules.Cameras.Managers.CameraManager")
local Economy = require("Modules.Economy.Components")
local Items = require("Shared.Registries.Items")
local PlayerAssets = require("Modules.Player.Managers.PlayerAssets")
local PlayerStance = require("Modules.Player.Managers.PlayerStance")
local SightsComponents = require("Modules.Sights.Components")
local Sight = require("Modules.Presence.Sight")
local RenderComponent = require("Modules.Rendering.Components").Render
local RenderCoreSystem = require("Modules.Rendering.Systems.RenderCoreSystem")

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
-- With `pilot` in the options (a `MapPilot`) the map flies the ship too: its panel and its flight
-- strip show the autopilot and the travel drive, with buttons that engage, cancel and toggle them.
--
-- Without a galaxy (a scenario of one star system) it is the system alone.
--
-- Views (V or the buttons at the top right): the hologram alone; the rendered scene of the system
-- seen through the map's camera with the hologram over it; or the rendered scene with only the
-- orbits, labels and controls over it. The scene exists only for the player's system, so zoomed
-- out to the galaxy every view is the hologram. While the scene shows, the caller renders it
-- (`worldAlpha`, `useWorldCamera`) before `draw`.


-- Smallest size of each kind, pixels.
local MIN_PX = { star = 7, planet = 4.5, moon = 2.6, station = 3.6, ship = 3.2, player = 5, gate = 4.2,
    field = 9, rocks = 9, asteroid = 4, wreck = 3.4, cargo = 2.8, battle = 11, sight = 9 }
local NATURAL = {
    star = { 1.0, 0.86, 0.62 }, planet = { 0.42, 0.66, 1.0 }, moon = { 0.66, 0.7, 0.78 },
    station = { 1.0, 0.64, 0.28 }, ship = { 0.45, 0.82, 1.0 }, player = { 0.4, 1.0, 0.62 },
    field = { 0.86, 0.72, 0.5 }, rocks = { 0.72, 0.7, 0.68 }, asteroid = { 1.0, 0.8, 0.56 },
    wreck = { 0.66, 0.69, 0.74 }, cargo = { 1.0, 0.8, 0.36 }, sight = { 0.62, 0.86, 0.94 },
}
-- The player's own ships and stations (`PlayerAssets`), whatever their faction's colour.
local OWN = { 0.31, 0.84, 0.72 }

-- What the layer toggles show or hide in the system: ore fields and belts, the player's own ships and
-- stations, and everyone else's ships.
local LAYERS = {
    { key = "asteroids", name = "Asteroids" },
    { key = "own", name = "Your assets" },
    { key = "traffic", name = "Other ships" },
}

-- The views: how strong the hologram's backdrop, grid, bodies and orbits are over the rendered scene.
local VIEWS = {
    { name = "Hologram", world = false, backdrop = 1, grid = 1, bodies = 1, glyphs = 1, orbits = 1 },
    { name = "Overlay", world = true, backdrop = 0, grid = 0.45, bodies = 0.55, glyphs = 0.8, orbits = 0.8 },
    { name = "Rendered", world = true, backdrop = 0, grid = 0, bodies = 0, glyphs = 0.55, orbits = 0.45 },
}
-- The system's outermost orbit on the galaxy map, in median link lengths.
local SYSTEM_SCALE = 0.16
-- The galaxy's view gives way to the system's by how large the system's disc is on the screen (its width
-- over the screen's height): into the system at `SYSTEM_INTO`, back out below `SYSTEM_OUT`. A flight to a
-- system leaves its disc `SYSTEM_FRAMED` wide; the lines and panels change over in `SYSTEM_FADE` seconds.
local SYSTEM_INTO, SYSTEM_OUT = 0.85, 0.65
local SYSTEM_FRAMED = 0.9
local SYSTEM_FADE = 0.2
-- Seconds between scans for bodies and ships that came or went.
local RESCAN_SECONDS = 1.0
-- The closest the view comes to a point it does not follow, game units (about a small ship's length).
local NEAREST_UNITS = 0.005
-- The nearest a rock's mesh is drawn to the eye, of the camera's distance to its focus.
local ROCKS_NEAREST = 0.005
-- How close the view comes to a followed body, in its radii (outside its hull).
local NEAREST_RADII = 1.4
-- Stations and ore fields within so many of a body's radii belong to the view of it (a hideout is 6 out).
local AROUND_RADII = 8
-- What has a hull or a surface to stay outside of: the radius of anything else (an ore field, a search
-- area) is its extent, which the view goes into.
local HULLED = { star = true, planet = true, moon = true, station = true, ship = true, player = true, gate = true,
    asteroid = true }


local function smoothstep(a, b, x)
    local t = Math.Clamp((x - a) / (b - a), 0, 1)
    return t * t * (3 - 2 * t)
end

---A star's colour: its type's (a black hole's), else its black body's at its surface temperature
---(`Config/UI/StarTypes`), or nil.
local function starColor(entity)
    local t = entity:get(CelestialComponents.Temperature)
    local typeCmp = entity:get(CoreComponents.Type)
    return StarTypes.colorOf(typeCmp and typeCmp:getSubtype(), t and t:getTemperature())
end

---A planet's or a moon's colour by its type (`Config/UI/PlanetTypes`), or nil.
local function planetColor(entity, moon)
    local t = entity:get(CoreComponents.Type)
    local kind = t and t:getSubtype()
    if not kind then return nil end
    local c = (moon and PlanetTypes.moonOf(kind) or PlanetTypes.of(kind)).color
    return { c[1], c[2], c[3] }
end

---What the map flies the player's ship with (the game's autopilot and travel drive).
---@class MapPilot
---@field active fun(): boolean whether the autopilot flies the ship
---@field target fun(): Entity|nil the entity the autopilot flies to (nil while it is off, or flying to a point)
---@field targetName fun(): string the autopilot's target as the HUD names it
---@field waiting fun(): boolean what the autopilot flies to is a course that waits for the undocking
---@field engage fun(entity: Entity) fly to an entity (through a gate, which jumps)
---@field engagePoint fun(pos: Position) fly to a point of the system (a discovery mark's)
---@field engagePlace fun(place: AutoPilotPlace) fly to a point beside a belt's rock or a wreck
---@field placeKey fun(): string|nil the key of the place the autopilot flies to (nil for anything else)
---@field cancel fun() hand the controls back
---@field drive fun(): string|nil, boolean the travel drive's state (nil: none), and whether the player can toggle it
---@field toggleDrive fun() engage or stop the travel drive

---@class MapView
local MapView = Class("MapView", function(self, options)
    options = options or {}
    self.data = MapData(options.galaxy, options.model, options.here)
    self.here = options.here
    self.playerShip = options.playerShip
    ---@type MapPilot|nil
    self.pilot = options.pilot
    -- Whether the player is in a port; with a screen's name it also closes the map and opens that screen there.
    ---@type (fun(name: string|nil): boolean)|nil
    self.openScreen = options.openScreen
    self.camera = MapCamera()
    self.modes = Modes
    self.mode = (options.model and options.galaxy) and 2 or 1
    -- The sets of modes the game menu's map tabs show (`GameMenu` tab `modes`): the Map's world
    -- knowledge and Command's own assets, each keeping the mode it showed last.
    self.modeSets = { map = { modes = Modes, mode = self.mode }, command = { modes = CommandModes, mode = 1 } }
    self.modeSet = "map"
    -- Its text and controls: labels, panels, the mode bar, the legend.
    self.overlay = MapOverlay(self)
    self.view = 1
    -- The legend's filter (a key of the mode's) and the search's text.
    self.filter = { key = nil, query = "", searching = false }
    -- The system's layers (`LAYERS`), each shown or hidden.
    self.layers = { asteroids = true, own = true, traffic = true }
    -- The camera ("2d", "3d" or "tactical", `MapTactical`); 3D (1) or flat (0): heights above the
    -- plane, eased between.
    self.cameraMode = "3d"
    self.flat, self.heightScale = false, 1
    -- Command's active plane: its height above the system's plane, game units.
    self.plane = 0
    self.isOpen = false
    self.time = 0
    self.entries = {}
    self.orbits = {}
    self.selected, self.hovered = nil, nil
    self.follow = nil
    self.lastClick = { time = -1, target = nil }
    self.out = {}
    self.screen = { x = {}, y = {}, d = {} }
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
    -- What the modes cached of the system's ships (their weapons' reach) is made again.
    require("Modules.Map.Modes.SystemMarks").reset()
    self.isOpen = true
    self.labelsDirty = true
    self:renderer()
    self:scanBodies()
    -- Who keeps the peace where has moved on since the map was last open.
    if self.data.count > 0 then
        self.data:deriveSecurity()
        self.styled = false
    end
    if self.data.count > 0 and not self.styled then
        self:writeStyles(false)
        self.styled = true
    end
    local d = self.data
    local cx, cy, cz = self:systemCenter()
    self.camera.fovY = math.rad(CameraManager:getFov())
    self.sysAlpha = nil
    self:limitZoom(d.count > 0 and d.radius * 8 or self.sysRadius * 40)
    if not self.opened then
        -- It opens centred on the player's ship.
        self.camera:set(cx, cy, cz, self:systemDistance())
        local ship = self:playerEntry()
        if ship then self:followEntry(ship) end
        self.opened = true
    end
end

function MapView:close()
    self.isOpen = false
    self.hovered = nil
    self.menu = nil
    self.rightClick = nil
    self:letGoList()
    self:useWorldCamera(false)
end

---The player flies another ship of the scene.
---@param ship Entity
function MapView:setPlayerShip(ship)
    self.playerShip = ship
    self:scanBodies()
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

-- How long the sweep takes between the Map and Command, and between Command's modes.
local SWEEP_SECONDS, MODE_SWEEP_SECONDS = 0.7, 0.25

-- The views each set of modes offers: Command is a hologram over the scene at most, never the scene.
local SET_VIEWS = { map = { 1, 2, 3 }, command = { 1, 2 } }

---The views (indices into `VIEWS`) the shown set of modes offers.
---@return integer[]
function MapView:views()
    return SET_VIEWS[self.modeSet] or SET_VIEWS.map
end

---Sets the view (1 hologram, 2 overlay, 3 rendered), when the shown set of modes offers it.
function MapView:setView(index)
    for _, i in ipairs(self:views()) do
        if i == index then self.view = index end
    end
end

---The next view the shown set of modes offers, round.
function MapView:nextView()
    local views = self:views()
    for k, i in ipairs(views) do
        if i == self.view then return self:setView(views[k % #views + 1]) end
    end
    self:setView(views[1])
end

---Shows the set of modes `name` ("map" or "command"), at the mode it showed last; a filter is its
---legend's and goes. Command opens on the hologram and its assets list; leaving it gives back the view
---and the list as they were.
---@param name string
function MapView:useModeSet(name)
    if name == self.modeSet or not self.modeSets[name] then return end
    self.modeSets[self.modeSet].mode = self.mode
    local set = self.modeSets[name]
    self.modeSet, self.modes, self.mode = name, set.modes, set.mode
    self.filter.key = nil
    self:startSweep(SWEEP_SECONDS, true)
    if name == "command" then
        self.viewOutside = self.view
        local allowed = false
        for _, i in ipairs(self:views()) do allowed = allowed or i == self.view end
        if not allowed then self.view = 1 end
    else
        if self.viewOutside then self.view = self.viewOutside end
        self.viewOutside = nil
        self:letGoList()
    end
    if self.data.count > 0 then self.stylesDirty = "fade" end
    -- Command's orders are for the player's system.
    if self.away and name == "command" then self:flyTo({ system = self.here }) end
end

---How much of the rendered scene shows under the map now (0: none, the hologram alone): the picked view's, or the
---close look's (`MapClose`).
---@return number
function MapView:worldAlpha()
    return math.max(self:viewAlpha(), self:closeAlpha())
end

---How much of the rendered scene the picked view shows. The scene is of the player's system: a remembered one is a
---hologram in every view.
---@return number
function MapView:viewAlpha()
    if not self.isOpen or self.away or not VIEWS[self.view].world then return 0 end
    return smoothstep(0.05, 0.5, self.sysAlpha or 0)
end

---Draws the hull of the player's ship while the map looks at the scene: flown in first person it isn't drawn.
---@param on boolean
function MapView:showFlownHull(on)
    local ship = self.playerShip
    local render = ship and Registry:hasEntity(ship) and ship:get(RenderComponent)
    if not render then return end
    if on and not render:isVisible() then
        render:setVisible(true)
        self.hullShown = true
    elseif not on and self.hullShown then
        self.hullShown = nil
        if CameraManager:getActiveCameraName() == "PlayerFirstPerson" then render:setVisible(false) end
    end
end

---Puts the scene's camera where the map's eye is (the scene's frame: the system's world), or with
---`on` false gives the camera back to whichever had it.
---@param on boolean
function MapView:useWorldCamera(on)
    -- Round the player's ship all goes on as if the camera were with it; the tactical camera shows no ship the
    -- player's sensors never found.
    if on then
        local tactical = self.cameraMode == "tactical"
        Sight.lookFrom(self.playerShip, tactical and self:sceneSight() or nil)
        local f = self.follow
        Sight.goAlong(f and f.entity, self.camera.dist / self.sysScale)
        RenderCoreSystem:setUnseen(tactical and self.unseen or nil)
    else
        Sight.reset()
        RenderCoreSystem:setUnseen(nil)
    end
    if not on then
        if self.prevCamera then
            CameraManager:setActiveCamera(self.prevCamera)
            self.prevCamera = nil
        end
        self:showFlownHull(false)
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
    self:showFlownHull(true)
    local cam = self.camera
    local cx, cy, cz = self:systemCenter()
    local o, k = self.originPos, self.sysScale
    local transform = self.cameraEntity:get(PhysicsComponents.Transform)
    transform:setPos(Position(o.x + (cam.eye[1] - cx) / k, o.y + (cam.eye[2] - cy) / k, o.z + (cam.eye[3] - cz) / k))
    transform:setRot(Quat.FromLook(Vec3f(-cam.bx, -cam.by, -cam.bz), Vec3f(0, 1, 0)))
end

-- The star system ---------------------------------------------------------------------------------

---Where the shown system sits in the map's frame (its galaxy position, or the origin).
function MapView:systemCenter()
    local d, id = self.data, self:localSystem()
    if id and d.count > 0 then return d.px[id], d.py[id], d.pz[id] end
    return 0, 0, 0
end

-- A place read at once and not kept (`posOf`).
local scratchPos = Position()

---Whether two entities are the same one (lookups may give different tables for one entity).
local function same(a, b)
    return a ~= nil and b ~= nil and a.id == b.id
end

---An entry's position (a `Position`, in doubles): its body's, or a discovery mark's own, or what its
---`where` gives (a rock's, a wreck's: where it was last, once it is gone).
---@param e table
---@param into Position|nil Written for a body, instead of a new one: for a place read at once and not kept
---@return Position
local function posOf(e, into)
    if e.where then
        e.last = e.where() or e.last or Position(0, 0, 0)
        return e.last
    end
    if e.pos then return e.pos end
    if e.rb then return e.rb:getPos(into) end
    return e.transform:getPos()
end

---An entity's own name, or nil while nothing has named it: it is labelled by its kind and a number.
local function nameOf(entity)
    local c = entity:get(NameComponent)
    return c and c:getOwnName()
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

---Finds the system's bodies, stations and ships, their orbits and their factions; of a system the
---player left, what they remember (`MapRemembered`).
function MapView:scanBodies()
    if self.away then return self:scanRemembered() end
    local entries, orbits = {}, {}
    local stars, planets = 0, 0
    local historyColor, historyId = self:historyFactionColors()
    local layers = self.layers
    local ownIds = PlayerAssets:ids()
    ---@type table<integer, boolean> The ships and wrecks the map keeps to itself, by entity id
    self.unseen = {}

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
        local e = add(entryOf(entity, "moon", nameOf(entity) or "Moon"))
        if e then e.color = planetColor(entity, true) or NATURAL.moon end
    end
    for entity in Registry:view(ConstructsComponents.SpaceStation) do
        local own = ownIds[entity.id] == true
        local e = (layers.own or not own) and add(entryOf(entity, "station", nameOf(entity) or "Station"))
        if e then
            e.color = own and OWN or NATURAL.station
            e.own = own or nil
        end
    end
    for entity in Registry:view(SightsComponents.Sight) do
        local e = add(entryOf(entity, "sight", nameOf(entity) or "Sight"))
        if e then
            e.color, e.sightKind = NATURAL.sight, DiscoveryThings.kindName("sight", entity)
        end
    end
    -- The gates, charted with the system: where each leads, and its state.
    local gateByToward = {}
    for entity in Registry:view(TravelComponents.Gate) do
        local gate = entity:get(TravelComponents.Gate)
        local record = GateManager.gates and GateManager.gates.list[gate.gateId]
        local d = self.data
        local there = d.count > 0 and d.names[gate.toward] or tostring(gate.toward)
        local name = (record and record.isNatural and "Wormhole to " or "Gate to ") .. there
        if record and record.passing then
            name = string.format("%s, closes in %d min", name, math.max(1, math.ceil(record.passing.left / 60)))
        end
        local e = add(entryOf(entity, "gate", name))
        if e then
            e.gateToward, e.gateState = gate.toward, record and record.state or "active"
            e.color = (MapStyle.GateStates[e.gateState] or MapStyle.GateStates.active).color
            gateByToward[gate.toward] = e
        end
    end
    for entity in Registry:view(ConstructsComponents.ShipData) do
        local rb = entity:get(PhysicsComponents.RigidBody)
        if rb and rb:getRigidBody() then
            local kind = same(entity, self.playerShip) and "player" or "ship"
            local own = kind == "ship" and ownIds[entity.id] == true
            local show = kind == "player" or (own and layers.own) or (not own and layers.traffic)
            if not show and not own then self.unseen[entity.id] = true end
            local e = show and add(entryOf(entity, kind, kind == "player" and "You" or (nameOf(entity) or "Ship")))
            if e then
                e.color = own and OWN or NATURAL[kind]
                e.own = own or nil
            end
        end
    end
    if layers.traffic then self:addWreckage(add) end
    MapBattles.addMarks(add)
    -- The ore fields (`SpawnerSystem.fields`): a mark at the middle of each, its extent a dashed ring,
    -- and what its rocks hold.
    if layers.asteroids then
        local spawner = require("Modules.Spawning.Systems.SpawnerSystem")
        for index, spec in ipairs(spawner.fields or {}) do
            local c = spec.centre
            local def = Items:getDefinition(spec.item)
            -- "IronOre" reads "Iron Ore".
            local name = def and def.name and def.name:gsub("(%l)(%u)", "%1 %2") or "Ore"
            local e = add({
                kind = "field", fieldIndex = index, pos = Position(c[1], c[2], c[3]), radius = spec.halfExtent or 1,
                label = spec.name or (name .. " field"), itemName = name, item = spec.item, color = NATURAL.field,
                entity = { id = -index }, rocks = 0, ore = 0, oreMax = 0,
            })
            e.reach2 = (e.radius * 1.6) ^ 2
        end
        -- The dense fields of rocks: the same, with the way in by the lane's mouth.
        for _, field in ipairs(spawner.denseFields or {}) do
            local e = field.spec.driveOff and add(entryOf(field.entity, "rocks", field.spec.name or "Dense rocks"))
            if e then
                local lane, c = field.spec.lane, field.spec.centre
                e.radius = UniverseScaleConfig:toGameUnits(field.spec.radiusM, "starSystem")
                e.color, e.lane, e.pos = NATURAL.rocks, lane, Position(c[1], c[2], c[3])
                -- Outside of it, where a drive still runs.
                local out = e.radius * 1.3
                e.flyTo = lane and Position(c[1] + lane.x * out, c[2] + lane.y * out, c[3] + lane.z * out)
                    or Position(c[1], c[2] + out, c[3])
            end
        end
    end

    -- A ship at a station (in a port, or holding just outside it, within 3 of its radii) lies under
    -- the station's mark: the station counts it, so its label and panel tell what is there.
    local stations, places = {}, {}
    for _, e in ipairs(entries) do
        if e.kind == "station" then
            local p = posOf(e, scratchPos)
            stations[#stations + 1] = e
            places[#stations] = { x = p.x, y = p.y, z = p.z, reach2 = (e.radius * 3) ^ 2 }
        end
    end
    for _, e in ipairs(entries) do
        if e.kind == "ship" then
            local p = posOf(e, scratchPos)
            local x, y, z = p.x, p.y, p.z
            for i, st in ipairs(stations) do
                local q = places[i]
                if (x - q.x) ^ 2 + (y - q.y) ^ 2 + (z - q.z) ^ 2 < q.reach2 then
                    st.shipsHere = st.shipsHere or {}
                    st.shipsHere[#st.shipsHere + 1] = e
                    break
                end
            end
        end
    end
    local bases = require("Modules.Factions.Systems.HomeFleetSystem"):bases()
    for _, st in ipairs(stations) do
        local count = st.shipsHere and #st.shipsHere or 0
        st.navalBase = bases[st.entity.id]
        local name = st.navalBase and st.label .. " · Naval base" or st.label
        st.markLabel = count > 0 and string.format("%s · %d ship%s", name, count, count == 1 and "" or "s")
            or st.navalBase and name or nil
    end

    -- What each ore field's rocks hold now: the rocks near its middle.
    local fields = {}
    for _, e in ipairs(entries) do
        if e.kind == "field" then fields[#fields + 1] = e end
    end
    if #fields > 0 then
        for _, rock in ipairs(require("Modules.Spawning.Systems.SpawnerSystem").rocks or {}) do
            local quantity = Registry:hasEntity(rock) and rock:get(Economy.Quantity)
            local transform = quantity and rock:get(PhysicsComponents.Transform)
            if transform then
                local p = transform:getPos()
                for _, f in ipairs(fields) do
                    local q = f.pos
                    if (p.x - q.x) ^ 2 + (p.y - q.y) ^ 2 + (p.z - q.z) ^ 2 <= f.reach2 then
                        local yield = rock:get(Economy.Yield)
                        f.rocks = f.rocks + 1
                        f.ore = f.ore + quantity:getQuantity()
                        f.oreMax = f.oreMax + (yield and yield:getMaxQuantity() or quantity:getQuantity())
                        break
                    end
                end
            end
        end
    end

    -- Factions and stances of stations and ships: worked out once for each faction, all its ships show the same.
    local banners = {}
    local function bannerOf(faction)
        local key = faction and faction.id or "none"
        local banner = banners[key]
        if banner then return banner end
        banner = { stance = self.playerShip and PlayerStance.ofFaction(faction, self.playerShip) or PlayerStance.between(nil, faction) }
        banners[key] = banner
        local fc = faction and faction:get(Factions.Faction)
        if fc then
            local name, c = fc:getName(), fc:getColor()
            banner.name, banner.id = name, name and historyId[name]
            banner.color = name and historyColor[name] or { c.r, c.g, c.b }
        end
        return banner
    end
    for _, e in ipairs(entries) do
        if e.kind == "station" or e.kind == "ship" or e.kind == "player" then
            local banner = bannerOf(FactionManager:factionOf(e.entity))
            e.factionId, e.factionName, e.factionColor = banner.id, banner.name, banner.color
            e.stance = (e.kind == "player" or e.own) and "own" or banner.stance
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
                -- The orbit's ellipse, as the body moves on it: centred off its parent, tilted and turned.
                local centre, u, v = OrbitMath.ellipse(r, orbit:getInclination() or 0, orbit:getNode(),
                    orbit:getPeriapsis(), orbit:getEccentricity())
                orbits[#orbits + 1] = {
                    kind = e.kind, parent = parent, radius = r, centre = centre, u = u, v = v, body = e,
                }
                e.orbitRadius = r
                e.parentEntity = parent
            end
        end
    end
    for _, marker in ipairs(layers.asteroids and { CelestialComponents.AsteroidBelt, CelestialComponents.AsteroidRing } or {}) do
        for entity in Registry:view(marker) do
            local beltData = entity:get(CelestialComponents.AsteroidBeltData)
            local parent = entity:get(CoreComponents.Parent)
            parent = parent and parent:getParent()
            local r = beltData and beltData:getOrbitRadius()
            if r and r > 0 then
                orbits[#orbits + 1] = {
                    kind = "belt", parent = parent, entity = entity, radius = r, width = beltData:getWidth() or 0,
                    -- Tilted as its rocks are laid (turned about +x by its inclination).
                    u = { 1, 0, 0 }, v = { 0, -math.sin(beltData:getInclination()), math.cos(beltData:getInclination()) },
                }
            end
        end
    end

    -- The system's scale on the map: its outermost orbit a fraction of a link.
    local origin = nil
    for _, e in ipairs(entries) do
        if e.kind == "star" then origin = e; break end
    end
    -- An ore field's and a dense field's extent: a dashed ring round its middle, on the system's plane.
    local star0 = origin and posOf(origin) or Position(0, 0, 0)
    for _, e in ipairs(entries) do
        if e.kind == "field" or e.kind == "rocks" then
            local p = e.pos
            orbits[#orbits + 1] = {
                kind = "field", parent = nil, radius = e.radius, body = e,
                centre = { p.x - star0.x, p.y - star0.y, p.z - star0.z }, u = { 1, 0, 0 }, v = { 0, 0, 1 },
            }
        end
    end
    self.originEntry = origin
    -- How far the system reaches from its star: its farthest body (not ships, which roam, nor the
    -- gates at its edge, nor a big sight between the worlds) or belt.
    local o0 = origin and posOf(origin) or Position(0, 0, 0)
    local reach = 1
    for _, e in ipairs(entries) do
        if e.kind ~= "ship" and e.kind ~= "player" and e.kind ~= "gate" and e.kind ~= "battle"
            and e.kind ~= "sight" then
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
    entries, orbits = self:knownOnly(entries, orbits, reach)
    local d = self.data
    self.sysRadius = d.count > 0 and d.medianLink * SYSTEM_SCALE or 1
    self.sysScale = self.sysRadius / reach
    local counts = {}
    for _, e in ipairs(entries) do counts[e.kind] = (counts[e.kind] or 0) + 1 end
    -- (Once a second: said only when it is another than the last.)
    local found = string.format(
        "%d bodies (%d stations, %d ships, player %s), %d orbits, reach %.4g, system radius %.4g ly",
        #entries, counts.station or 0, counts.ship or 0, counts.player and "yes" or "no", #orbits, reach,
        self.sysRadius)
    if found ~= self.lastFound then
        self.lastFound = found
        Log.Debug("MapView: %s", found)
    end
    self.entries, self.orbits = entries, orbits
    -- Counts the scans: what is made from the entries (the system's legend) is made again.
    self.scanStamp = (self.scanStamp or 0) + 1
    ---@type table<integer, table> The system's gates' entries, by the galaxy system each leads to
    self.gateByToward = gateByToward
    self.labelsDirty = true
    self.originPos = origin and posOf(origin) or Position(0, 0, 0)
    self.rescanIn = RESCAN_SECONDS
    -- The selection and the follow move to the fresh entries of their entities.
    self:refreshSelection()
    self:refreshRockFields(orbits)
    self:refreshFocus(entries)
end

---Of the system's entries and orbits, what the player knows (`Knowledge`; all with discovery off):
---bodies and stations once located, named once surveyed; other ships only as contacts within
---`DiscoveryDefs.ContactRange` of the system's reach from a ship of the player's or in a fight with one, and a
---station's ships only once it is surveyed; an orbit once its body (a belt's parent) is known. The scale is the whole
---system's: it does not change as the player finds more.
---@return table[] entries, table[] orbits
function MapView:knownOnly(entries, orbits, reach)
    if not Knowledge:enabled() then
        self.knowledgeVersion = Knowledge.version
        return entries, orbits
    end
    local here = self.playerShip and Registry:hasEntity(self.playerShip) and QueryKinds.positionOf(self.playerShip) or nil
    local contact = DiscoveryDefs.ContactRange * reach
    local fought, own = self:foughtByOwn(entries)
    -- The ships of the player's that see others: the one flown and the fleet, shown on the map or not.
    local eyes = { here }
    for _, ship in ipairs(PlayerFleet:ownShips()) do eyes[#eyes + 1] = QueryKinds.positionOf(ship) end
    local function sighted(p)
        for _, eye in ipairs(eyes) do
            if (p.x - eye.x) ^ 2 + (p.y - eye.y) ^ 2 + (p.z - eye.z) ^ 2 <= contact * contact then return true end
        end
        return false
    end
    local kept, keep = {}, {}
    for _, e in ipairs(entries) do
        local ok
        if e.kind == "ship" and e.own then
            -- The player's own ships report in wherever they are.
            ok = true
        elseif e.kind == "ship" then
            ok = sighted(posOf(e))
            if not ok then
                -- One that fights a ship of the player's: that one reports it.
                local combat = e.entity:get(Factions.CombatAgent)
                ok = fought[e.entity.id] or (combat ~= nil and own[combat.target or -1]) or false
            end
        elseif e.kind == "field" then
            local level = Knowledge:levelOf("field", e.fieldIndex)
            ok = level >= DiscoveryDefs.Level.Located
            e.knownLevel = level
            if ok and level < DiscoveryDefs.Level.Surveyed then
                e.label, e.itemName = DiscoveryThings.kindName("field"), nil
            end
        elseif e.kind == "rocks" then
            -- One a mine works, with its lane, is charted; any other is seen from as far as a ship is.
            local p = e.pos
            ok = e.lane ~= nil or here ~= nil
                and (p.x - here.x) ^ 2 + (p.y - here.y) ^ 2 + (p.z - here.z) ^ 2 <= contact * contact
        elseif e.kind == "player" or e.kind == "gate" or e.kind == "battle" or e.own then
            -- The gates are charted: every traveller knows where they are. A battle is one reported.
            ok = true
        elseif e.kind == "wreck" or e.kind == "cargo" then
            -- Contacts, like ships; a signal's site keeps its secret until the signal is located.
            local p = posOf(e)
            ok = here ~= nil and (p.x - here.x) ^ 2 + (p.y - here.y) ^ 2 + (p.z - here.z) ^ 2 <= contact * contact
                and (not e.signal or Knowledge:entityLevel(e.signal) >= DiscoveryDefs.Level.Located)
        else
            local level = Knowledge:entityLevel(e.entity)
            ok = level >= DiscoveryDefs.Level.Located
            e.knownLevel = level
            if ok and level < DiscoveryDefs.Level.Surveyed then
                -- Located: its kind, nothing of who it is.
                e.label = DiscoveryThings.kindName(e.kind, e.entity)
                e.factionName, e.factionColor, e.factionId, e.stance = nil, nil, nil, nil
                e.shipsHere, e.markLabel = nil, nil
            end
        end
        if ok then
            kept[#kept + 1] = e
            keep[e.entity.id] = true
        elseif e.kind == "ship" or e.kind == "wreck" then
            self.unseen[e.entity.id] = true
        end
    end
    local keptOrbits = {}
    for _, o in ipairs(orbits) do
        local of = o.body and o.body.entity or (o.kind == "belt" and MapView.bodyAbove(o.entity) or nil)
        if not of or keep[of.id] then keptOrbits[#keptOrbits + 1] = o end
    end
    self.knowledgeVersion = Knowledge.version
    return kept, keptOrbits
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
            -- The live faction's name is the short one (`NameCulture.shortName`); a living faction's first.
            local short = f.name:gsub("^the ", "")
            if short ~= f.name and (ids[short] == nil or f.alive) then
                colors[short], ids[short] = colors[f.name], id
            end
        end
    end
    return colors, ids
end

---Adds the wrecks and the drifting cargo of the system (`WreckSystem`, `CanisterSystem`): single things
---with no orbit and no faction.
---@param add fun(e: table)
function MapView:addWreckage(add)
    local Salvage = require("Modules.Salvage.Components")
    local SitePiece = require("Modules.Sites.Components").SitePiece
    local sites = require("Modules.Sites.Systems.SiteSystem").sites or {}
    local function entry(entity, kind, name)
        local piece = entity:get(SitePiece)
        local site = piece and sites[piece.site]
        add({
            entity = entity, kind = kind, label = nameOf(entity) or name, color = NATURAL[kind],
            radius = NEAREST_UNITS, signal = site and site.signal,
            where = function() return Registry:hasEntity(entity) and QueryKinds.positionOf(entity) or nil end,
        })
    end
    for entity in Registry:view(Salvage.Wreck) do entry(entity, "wreck", "Wreck") end
    for entity in Registry:view(Salvage.Canister) do entry(entity, "cargo", "Drifting cargo") end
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


---Flattens the map into 2D (seen from above) or raises it back into 3D.
---@param flat boolean
---Starts the sweep (`map_params.glsl`): a front out from the screen's centre that re-lays the
---hologram in the shown set's palette, the chrome sliding in and the labels typing on behind it.
---@param seconds number
---@param chrome boolean|nil The panels slide in and the labels type on too (a switch of the set)
function MapView:startSweep(seconds, chrome)
    self.sweep = { at = self.time or 0, seconds = seconds, chrome = chrome or false }
end

---How far the chrome has come in behind the sweep, 0 to 1 (1: in place, also at rest): it starts once
---the front is a quarter out.
---@return number
function MapView:chromeIn()
    local s = self.sweep
    if not (s and s.chrome) then return 1 end
    return smoothstep(0.2, 1, self:sweepProgress())
end

---How far the sweep has run, 0 to 1 (1: at rest).
---@return number
function MapView:sweepProgress()
    local s = self.sweep
    if not s then return 1 end
    local t = ((self.time or 0) - s.at) / s.seconds
    if t >= 1 then
        self.sweep = nil
        return 1
    end
    return math.max(0, t)
end

---Switches to mode `index`, fading from the last (in Command, with a short sweep).
function MapView:setMode(index)
    if index < 1 or index > #self.modes or index == self.mode then return end
    self.mode = index
    ScreenEvents:report("tab")
    if self.modeSet == "command" then self:startSweep(MODE_SWEEP_SECONDS) end
    -- A filter belongs to its mode's legend.
    self.filter.key = nil
    if self.data.count > 0 then self.stylesDirty = "fade" end
end

---Shows or hides a layer of the system (`LAYERS`), at once.
---@param key string
function MapView:toggleLayer(key)
    self.layers[key] = not self.layers[key]
    self:scanBodies()
end

-- Selection -----------------------------------------------------------------------------------

---Selects the entry of `entity` (a body or ship of the system); nothing when it has none.
---@param entity Entity|nil
---@param keepView boolean|nil
function MapView:selectEntity(entity, keepView)
    local e = self:entryOf(entity)
    if e then
        self.selected = { entry = e }
        return
    end
    if not keepView then self.selected = nil end
end

---The entry of `entity` in the shown system, or nil.
---@param entity Entity|nil
---@return table|nil
function MapView:entryOf(entity)
    if not entity then return nil end
    -- By entity id, made once for a scan's list; of two of one id the first.
    if self.indexed ~= self.entries then
        local byId = {}
        for _, e in ipairs(self.entries) do
            local id = e.entity and e.entity.id
            if id and not byId[id] then byId[id] = e end
        end
        self.indexed, self.entryById = self.entries, byId
    end
    return self.entryById[entity.id]
end

---Moves the selection to the fresh entry of its entity, a discovery mark to where it is now (a scan
---narrows it); what the system or the player's knowledge no longer has is deselected (call after a scan).
function MapView:refreshSelection()
    local old = self.selected and self.selected.entry
    -- A rock is none of the scan's (`dropLostRocks`).
    if not old or old.field then return end
    self:selectEntity(old.entity, true)
    if self.selected.entry ~= old then return end
    local mark = old.mark and DiscoveryRenderSystem.markOf(old.mark.thing)
    self.selected = mark and { entry = self:markEntry(mark) } or nil
end

---The selected body or ship, or nil (a galaxy system, a remembered thing or nothing selected).
---@return Entity|nil
function MapView:selectedEntity()
    if self.away then return nil end
    local s = self.selected
    local kind = s and s.entry and s.entry.kind
    if kind and (s.entry.mark or kind == "field" or kind == "rocks" or kind == "battle") then return nil end
    -- A rock: its entity while it is one (near the player's ship).
    if s and s.entry and s.entry.kind == "asteroid" then
        return require("Modules.CelestialObjects.Systems.AsteroidFieldSystem"):rockEntity(s.entry.field, s.entry.index)
    end
    return s and s.entry and s.entry.entity or nil
end

---Whether the discovery mark of `thing` is selected (`DiscoveryRenderSystem:drawMarks` rings it).
---@param thing DiscoveryThing
---@return boolean
function MapView:isMarkSelected(thing)
    local s = self.selected
    local mark = s and s.entry and s.entry.mark
    return mark ~= nil and DiscoveryThings.same(mark.thing, thing)
end

---Whether a body's name, as drawn this frame, stands in a box of the screen.
---@return boolean
function MapView:isNamedAt(x, y, w, h)
    return self.overlay:bodyNameIn(x, y, w, h)
end

---The selected entry as the old maps gave it (`{ entity = ... }`), or nil.
function MapView:selectedEntry()
    local s = self.selected
    return s and s.entry or nil
end

local function sameTarget(a, b)
    if not a or not b then return false end
    if a.system then return a.system == b.system end
    local ma, mb = a.entry and a.entry.mark, b.entry and b.entry.mark
    if ma or mb then return ma ~= nil and mb ~= nil and DiscoveryThings.same(ma.thing, mb.thing) end
    return a.entry ~= nil and b.entry ~= nil and same(a.entry.entity, b.entry.entity)
end

---Selects a target (`{ system = id }` or `{ entry = e }`), routing to a system when it is one. The view
---goes along with a selected body or ship from where it is, without a jump (`followEntry`).
function MapView:select(target)
    local wasSystem = self.selected and self.selected.system
    self.selected, self.zoomedAway, self.listPicked = target, nil, nil
    self:followSelected(target)
    self.labelsDirty = true
    local nowSystem = target and target.system
    if (wasSystem or nowSystem) and wasSystem ~= nowSystem and self.data.count > 0 then
        self.stylesDirty = self.stylesDirty or "now"
    end
end

---How far what is round a body reaches from it, game units: its moons' and rings' orbits, and the
---stations and ore fields that are nearer to it than to any other body.
---@param e table
---@return number
function MapView:reachAround(e)
    local around = 0
    for _, o in ipairs(self.orbits) do
        if same(o.parent, e.entity) then around = math.max(around, o.radius + (o.width or 0)) end
    end
    if e.kind ~= "planet" and e.kind ~= "moon" then return around end
    local function apart2(a, b)
        local p, q = posOf(a), posOf(b)
        return (p.x - q.x) ^ 2 + (p.y - q.y) ^ 2 + (p.z - q.z) ^ 2
    end
    for _, thing in ipairs(self.entries) do
        if thing.kind == "station" or thing.kind == "field" or thing.kind == "rocks" then
            local d2 = apart2(thing, e)
            local its = d2 < (e.radius * AROUND_RADII) ^ 2
            for _, other in ipairs(its and self.entries or {}) do
                if (other.kind == "planet" or other.kind == "moon") and apart2(thing, other) < d2 then its = false end
            end
            if its then around = math.max(around, math.sqrt(d2) + thing.radius) end
        end
    end
    return around
end

---Flies to a target: into the system for the player's system and one they left, near another, close to a
---body.
function MapView:flyTo(target)
    local cam, d = self.camera, self.data
    if not target then return end
    ScreenEvents:report("mapFly")
    self.zoomedAway = nil
    if target.system then
        self:letGo()
        self.toPlane = true
        local id = target.system
        if id == self.here or self:canOpen(id) then
            self:showSystem(id)
            self.flownToSystem = true
            local x, y, z = self:systemCenter()
            cam:flyTo(x, y, z, self:systemDistance(), 1.6)
        else
            cam:flyTo(d.px[id], d.py[id], d.pz[id], d.medianLink * 5, 1.3)
        end
    elseif target.entry then
        local e = target.entry
        local x, y, z = self:toMap(posOf(e))
        local around = self:reachAround(e)
        -- Ships and stations fill about half the view; bodies show what orbits them as well.
        local radii = (e.kind == "ship" or e.kind == "player" or e.kind == "station" or e.kind == "asteroid") and 5 or 8
        local radius = math.max(e.radius * radii, around * 1.6) * self.sysScale
        if e.kind == "star" then radius = self:systemDistance() end
        cam:flyTo(x, y, z, math.max(radius, NEAREST_UNITS * self.sysScale), 1.3)
        if e.kind ~= "star" then self:followEntry(e) else self:letGo() end
    end
end

---A selectable entry for a discovery mark: its kind "signal", its place its own (`pos`).
---@param mark DiscoveryMark
---@return table entry
function MapView:markEntry(mark)
    local p = mark.pos
    return { kind = "signal", mark = mark, entity = mark.thing.entity, label = DiscoveryRenderSystem.markText(mark), pos = p,
        radius = mark.fuzz and mark.fuzz.r or 0, knownLevel = mark.level, wx = p.x, wy = p.y, wz = p.z }
end

---The closest zoom now, in the map's frame: just outside the hull of what the view follows or zooms to,
---else (an ore field, a search area) a small ship's length from the focus.
function MapView:nearest()
    local anchor = self.camera.anchor
    local e = self.follow
    if not e or e.kind == "point" then e = anchor and anchor.entry or e end
    return self:closestTo(e, e and self:nearness(e))
end

---The closest zoom to an entry, in the map's frame.
---@param e table|nil
---@param nearness number|nil `MapView:nearness`; 1 with the entry in the middle
---@return number
function MapView:closestTo(e, nearness)
    local units = e and HULLED[e.kind] and math.max(e.radius * NEAREST_RADII * (nearness or 1), NEAREST_UNITS) or NEAREST_UNITS
    return units * (self.sysScale or 1)
end

---Sets the camera's limits: the closest zoom (`nearest`), which never pushes a view out that is closer
---already, and the farthest.
---@param farthest number
function MapView:limitZoom(farthest)
    local cam, closest = self.camera, self:nearest()
    if not cam:flying() then closest = math.min(closest, cam.dist) end
    cam:setRange(closest, farthest)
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
    ScreenEvents:report("mapFly")
    self:letGo()
    self.camera:flyTo(0, d.planeY, 0, d.radius * 1.7, 1.6)
end


-- Frame ---------------------------------------------------------------------------------------

---How much of the system's bodies and orbits shows, from the camera's distance: they come in well before
---the view changes over to the system.
function MapView:bodiesAlpha()
    if self.data.count == 0 then return 1 end
    local r = self.sysRadius or 1
    return 1 - smoothstep(r * 7, r * 32, self.camera.dist)
end

---The width of the system's disc on the screen, over the screen's height. A focus off the disc counts as
---that much farther away.
function MapView:systemSize()
    local cam = self.camera
    local cx, _, cz = self:systemCenter()
    local r = self.sysRadius or 1
    local off = math.max(0, math.sqrt((cam.focus[1] - cx) ^ 2 + (cam.focus[3] - cz) ^ 2) - r)
    return r / math.max(math.sqrt(cam.dist ^ 2 + off ^ 2) * math.tan(cam.fovY * 0.5), 1e-30)
end

---The camera's distance that frames the system.
function MapView:systemDistance()
    return (self.sysRadius or 1) / (SYSTEM_FRAMED * math.tan(self.camera.fovY * 0.5))
end

---1 while the map shows the system's view (its panels, names and marks), 0 while it shows the galaxy's.
function MapView:systemAlpha()
    if self.data.count == 0 then return 1 end
    return self:systemSize() >= (self.inSystem and SYSTEM_OUT or SYSTEM_INTO) and 1 or 0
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
    local e = self:entryOf(entity)
    if e then return posOf(e) end
    local t = entity:get(PhysicsComponents.Transform)
    return t and t:getPos() or self.originPos
end

---Camera, bodies and uploads for this frame; call before the UI pass while the map is open.
---@param dt number Real seconds
function MapView:prepare(dt)
    if not self.isOpen then return end
    self.time = self.time + dt
    -- The game menu's tab picks the set of modes: the Map's or Command's.
    self:useModeSet(GameMenu.modeSet())
    local r = self:renderer()
    self.rescanIn = (self.rescanIn or 0) - dt
    -- What the player knows changed: the system's bodies and the galaxy's styles again.
    if self.knowledgeVersion ~= Knowledge.version then
        self.rescanIn = 0
        self.stylesDirty = self.stylesDirty or "fade"
    end
    self:trackSystem()
    if self.rescanIn <= 0 then self:scanBodies() end
    if self.stylesDirty then self:writeStyles(self.stylesDirty == "fade") end
    r:advance(dt)
    self.originPos = self.originEntry and posOf(self.originEntry) or Position(0, 0, 0)

    self:dropLostRocks()
    self:trackFocus()
    local cam = self.camera
    self:limitZoom(cam.maxDist)
    -- Into 2D or back into 3D, over half a second.
    local target = self.flat and 0 or 1
    self.heightScale = self.heightScale + (target - self.heightScale) * math.min(1, dt * 7)
    if math.abs(target - self.heightScale) < 0.002 then self.heightScale = target end
    local w, h = Window:width(), Window:height()
    -- The game's field of view, so the hologram lies on the rendered scene.
    self.camera.fovY = math.rad(CameraManager:getFov())
    self:openCloseAsked()
    self:updateTactical(dt)
    self.camera:update(dt, w, h)
    self:updateFarGalaxy(dt, w, h)
    require("Modules.Diplomacy.Managers.SeatPicture").update()
    local shown = self:systemAlpha()
    self.inSystem = shown == 1
    local alpha, step = self.sysAlpha or shown, dt / SYSTEM_FADE
    self.sysAlpha = alpha + Math.Clamp(shown - alpha, -step, step)
    self:updateClose(dt)
    self.bodyAlpha = self:bodiesAlpha()
    self.frameBodies, self.frameOrbits, self.frameOrbitBase, self.frameRealBodies = 0, 0, 0, 0
    self:findRocks(self.bodyAlpha)
    r:beginRocks()
    -- The areas before the bodies: a mode colours a field's mark by what its area is thought to hold.
    self:areaDraws(self:strengthOf("orbits"))
    if self.bodyAlpha > 0.001 then
        self.frameBodies, self.frameOrbits, self.frameOrbitBase, self.frameRealBodies = self:writeSystem(self.bodyAlpha)
    end
    r:drawRocks(cam.view, cam.proj, w, h, cam.dist * ROCKS_NEAREST, self.time, self.rocks.count > 0)
    -- The labels' layout, the galaxy's projection and picking run only when they could change: the
    -- view moved (then at most every third frame: text placement need not keep up with every frame,
    -- the labels' anchors are projected live), the styles, selection or hover changed, or (with the
    -- system's bodies moving) now and then.
    local moved = self:viewChanged()
    self.framesSinceLayout = (self.framesSinceLayout or 99) + 1
    local layout = self.labelsDirty
        or (moved and self.framesSinceLayout >= 3)
        or (not moved and self.layoutStale)
        or (self.bodyAlpha > 0.05 and self.framesSinceLayout >= 15)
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

---Where a galaxy system is on the screen now (projected this frame, not from the last layout).
function MapView:systemScreen(i)
    return self.camera:project(self:systemPos(i))
end

---Where a galaxy system is in the map's frame, its height as it is drawn (flattened in 2D).
---@param i integer
---@return number x, number y, number z
function MapView:systemPos(i)
    local d = self.data
    local plane = d.planeY or 0
    return d.px[i], plane + (d.py[i] - plane) * self.heightScale, d.pz[i]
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

-- Drawing -------------------------------------------------------------------------------------

---The grid spacing for the camera's distance: a power of ten and how far towards the next.
local function gridSpacing(dist)
    local l = math.log10(math.max(dist * 0.12, 1e-15))
    local fl = math.floor(l)
    return 10 ^ fl, l - fl
end

-- How far round the view's focus a plane grid's quad reaches zoomed in, in view distances: past it the
-- grid has faded out.
local GRID_REACH = 40

---A plane grid for the renderer (`MapFrame.grids`): its centre (`cx`, `cy`, `cz`), its `extent` each way,
---its `alpha` and a lit disc out to `disc` (0: none). Zoomed in, its quad lies under the view's focus
---instead of round the centre, so the shader works from positions no larger than the view; the
---pattern's phase at the quad's middle is worked out here, in doubles.
local function placeGrid(g, cx, cy, cz, extent, alpha, disc, cam, spacing)
    local ex, ey, ez = cam.eye[1], cam.eye[2], cam.eye[3]
    local reach = GRID_REACH * math.max(cam.dist, math.abs(ey - cy))
    local qx, qz, half = cx, cz, extent
    if reach < extent then qx, qz, half = cam.focus[1], cam.focus[3], reach end
    local ax, az = qx - cx, qz - cz
    local a = math.sqrt(ax * ax + az * az)
    g[1], g[2], g[3], g[4], g[5], g[6] = qx - ex, cy - ey, qz - ez, half, alpha, disc
    g[7], g[8], g[9], g[10] = ax, az, a - disc, extent
    g[11], g[12], g[13] = (a / spacing) % 1, (a / (spacing * 10)) % 1, (a / (spacing * 50)) % 1
    g[14] = (math.atan2(az, ax) * 12 / math.pi) % 1
end

---Draws the map into the open UI pass.
---@param w number
---@param h number
function MapView:draw(w, h)
    if not self.isOpen or not self.mapRenderer then return end
    local cam, d = self.camera, self.data
    local ex, ey, ez = cam.eye[1], cam.eye[2], cam.eye[3]
    -- `sysA` is the view's change to the system, `bodyA` how much of its bodies shows.
    local sysA, bodyA = self.sysAlpha or 1, self.bodyAlpha or 1
    local frame = self.frame or {}
    self.frame = frame
    frame.view, frame.proj, frame.w, frame.h, frame.time = cam.view, cam.proj, w, h, self.time
    -- The sweep between the Map and Command: its front eases out past the screen's corners.
    local sweep = self:sweepProgress()
    frame.palette = self.modeSet == "command" and 1 or 0
    if sweep < 1 then
        local eased = 1 - (1 - sweep) ^ 3
        local reach = 0.5 * math.sqrt(w * w + h * h) * 1.08
        frame.sweepRadius = eased * reach
        frame.sweepWidth = h * 0.04
        frame.sweepStrength = 1 - smoothstep(0.75, 1, sweep)
    else
        frame.sweepRadius, frame.sweepWidth, frame.sweepStrength = nil, nil, 0
    end
    frame.focusDist = cam.dist
    frame.planeY = d.planeY or 0
    frame.hazeRadius = (d.medianLink or 1) * 0.95
    frame.galaxyOrigin = frame.galaxyOrigin or {}
    frame.galaxyOrigin[1], frame.galaxyOrigin[2], frame.galaxyOrigin[3] = -ex, -ey, -ez
    -- Zoomed into the system, the galaxy round it steps back, and its links go.
    frame.galaxyAlpha = d.count > 0 and (1 - 0.55 * sysA) or 0
    frame.linkFade = sysA
    -- Many systems on screen add up: their glow and haze weaken with the galaxy's size.
    frame.glow = Math.Clamp(math.sqrt(150 / math.max(d.count, 1)), 0.3, 1)
    frame.hiddenSystem = self:localSystem()
    frame.hiddenAlpha = smoothstep(0.15, 0.7, bodyA)
    frame.systemAlpha = bodyA
    frame.bodies, frame.orbits, frame.orbitBase = self.frameBodies or 0, self.frameOrbits or 0, self.frameOrbitBase or 0
    frame.realBodies = self.frameRealBodies or 0
    frame.areas, frame.areaCount, frame.areaKey = self.areaDrawList, self.areasDrawn or 0, self.areaKeyDrawn
    frame.areaHeights = math.max(self.heightScale, self:worldAlpha())
    frame.heightScale = self.heightScale
    local _, scy = self:systemCenter()
    frame.systemPlane = scy - ey
    frame.dropAlpha = 0.5 * self.heightScale * self:strengthOf("grid")
    frame.stalks = d.count > 0 and not d.flat
    frame.stalkAlpha = 0.22 * (1 - sysA) * Math.Clamp(math.sqrt(150 / math.max(d.count, 1)) * 1.5, 0.35, 1)
    frame.backdropAlpha = self:strengthOf("backdrop")
    frame.gridSpacing, frame.gridBlend = gridSpacing(cam.dist)
    frame.hazeAlpha = 1 - 0.75 * sysA
    -- The galaxy's grid, round its centre, gives way to the system's round its star.
    local cx, cy, cz = self:systemCenter()
    local grids = frame.grids or { {}, {} }
    frame.grids = grids
    placeGrid(grids[1], 0, d.planeY or 0, 0, (d.radius or 1) * 1.35, (1 - sysA) * (d.count > 0 and 1 or 0), 0,
        cam, frame.gridSpacing)
    -- The system's plane as a lit disc out to its outermost orbit.
    placeGrid(grids[2], cx, cy, cz, (self.sysRadius or 1) * 1.8, bodyA * self:strengthOf("grid"),
        (self.sysRadius or 1) * 1.04, cam, frame.gridSpacing)
    -- The territory floor and its volumes: in the galaxy view, the volumes as the map rises into 3D.
    local territory = (1 - sysA) * (d.count > 0 and 1 or 0)
    frame.territoryAlpha = territory
    frame.volumeAlpha = territory * self.heightScale * 0.9
    frame.volumeThickness = self:slabThickness()
    self:drawWithFarGalaxy(frame)

    self.overlay:draw(w, h)
end

-- What the overlay (`MapOverlay`) reads of the map's own.
MapView.VIEWS = VIEWS
MapView.LAYERS = LAYERS
MapView.MIN_PX = MIN_PX
MapView.NATURAL = NATURAL
MapView.OWN = OWN
MapView.NEAREST_UNITS = NEAREST_UNITS
MapView.same = same
MapView.sameTarget = sameTarget
MapView.posOf = posOf
MapView.smoothstep = smoothstep

require("Modules.Map.MapRocks")(MapView)
require("Modules.Map.MapAreas")(MapView)
require("Modules.Map.MapPick")(MapView)
require("Modules.Map.MapWings")(MapView)
require("Modules.Map.MapBuild")(MapView)
require("Modules.Map.MapFocus")(MapView)
require("Modules.Map.MapPilot")(MapView)
require("Modules.Map.MapFilter")(MapView)
require("Modules.Map.MapInput")(MapView)
require("Modules.Map.MapClose")(MapView)
require("Modules.Map.MapBuffer")(MapView)
require("Modules.Map.MapTactical")(MapView)
require("Modules.Map.MapRemembered")(MapView)
require("Modules.Map.MapFarGalaxy")(MapView)

return MapView

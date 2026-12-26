-- A system the player left, on the map (doc/script/map.md, "A system you left"): its bodies, stations,
-- gates, ore fields, signals and wrecks as last seen (`SystemMemory`, `LeftWrecks`), in the place of the
-- player's system, and the course to a thing there.
--
-- `MapView.away` is the galaxy's id of such a system while the map shows one, nil for the player's own.
-- Its entries stand for no entities (`remembered` is their system's id): the map's modes, the player's
-- pilot and all else that reads live entities leave them alone.

local Entity = require("Core.ECS.Entity")
local OrbitMath = require("Shared.Helpers.OrbitMath")
local DiscoveryDefs = require("Shared.Definitions.DiscoveryDefs")
local StarTypes = require("Config.UI.StarTypes")
local PlanetTypes = require("Config.UI.PlanetTypes")
local UniverseScaleConfig = require("Config.Gen.UniverseScaleConfig")
local Knowledge = require("Modules.Discovery.Managers.Knowledge")
local SystemMemory = require("Modules.Discovery.Managers.SystemMemory")
local LeftWrecks = require("Modules.Salvage.Managers.LeftWrecks")
local GalaxyRoute = require("Modules.Travel.Managers.GalaxyRoute")
local MapStyle = require("Modules.Map.MapStyle")

-- Entries' stand-in ids: whole numbers below every rock's (`MapRocks`), so many for a system.
local REMEMBERED_IDS, IDS_PER_SYSTEM = 2 ^ 40, 2 ^ 16
-- How strong what may have changed since shows, against the bodies, which have not.
local DIM = 0.6
-- The system shows this much before the view counts as in it.
local INSIDE = 0.95
local BODY = { star = true, planet = true, moon = true }

-- What the map's modes tell of a system's bodies they read off live entities: a remembered system shows in
-- a mode of its own, whatever mode the galaxy shows in.
---@type MapMode
local REMEMBERED = {
    name = "Last seen",
    body = function(_, e, out)
        if not BODY[e.kind] then out.a = DIM end
    end,
}

return function(MapView)
    -- A signal shows as drifting cargo does, as small.
    MapView.MIN_PX.signal = MapView.MIN_PX.cargo

    ---Whether the map can show system `id` as the player last saw it. Command gives orders in the player's
    ---system: it shows no other.
    ---@param id integer
    ---@return boolean
    function MapView:canOpen(id)
        return self.modeSet == "map" and id ~= self.here and SystemMemory:of(id) ~= nil
    end

    ---The galaxy's id of the system the map shows: the player's, or the one remembered.
    ---@return integer|nil
    function MapView:localSystem()
        return self.away or self.here
    end

    ---The mode the shown system's things are drawn in.
    ---@return MapMode
    function MapView:systemMode()
        return self.away and REMEMBERED or self.modes[self.mode]
    end

    ---Shows system `id` in the system's place: as last seen when the player left it, else the player's own.
    ---What was selected in the other goes.
    ---@param id integer|nil
    function MapView:showSystem(id)
        local away = id and self:canOpen(id) and id or nil
        if away == self.away then return end
        self.away = away
        if self.selected and self.selected.entry then self.selected = nil end
        self.hovered, self.menu = nil, nil
        local anchor = self.camera.anchor
        if anchor and anchor.entry then self.camera.anchor = nil end
        self:letGo()
        self:scanBodies()
    end

    ---Which system the view closes in on (call each frame): while the galaxy gives way to the system, the
    ---one nearest what the wheel closes on, or the middle of the view, when the player left it, else their
    ---own. A flight says itself where it goes; one that a click or a pan ends on its way shows the system it
    ---ended at.
    function MapView:trackSystem()
        local cam, d = self.camera, self.data
        local alpha = self:systemAlpha()
        if d.count == 0 or cam:flying() then return end
        local flown = self.flownToSystem
        self.flownToSystem = nil
        if alpha <= 0 or (alpha >= INSIDE and not flown) then return end
        local a, f = cam.anchor, cam.focus
        local x, z = a and a.x or f[1], a and a.z or f[3]
        local best, bestD = nil, math.huge
        for i = 1, d.count do
            local dd = (d.px[i] - x) ^ 2 + (d.pz[i] - z) ^ 2
            if dd < bestD then best, bestD = i, dd end
        end
        self:showSystem(best)
    end

    ---How long ago the shown system was last seen, or nil for the player's own.
    ---@return string|nil
    function MapView:lastSeenText()
        local seen = self.away and SystemMemory:of(self.away)
        if not seen then return nil end
        local now = require("Modules.Economy.Systems.MarketplaceSystem"):now()
        return string.format("Last seen %s ago", UniverseScaleConfig:formatDuration(now - seen.at))
    end

    ---The colour of a remembered thing.
    ---@param t SeenThing
    ---@return number[]
    local function colorOf(t)
        if t.own then return MapView.OWN end
        if t.what == "gate" then return (MapStyle.GateStates[t.state] or MapStyle.GateStates.active).color end
        if t.what == "star" then return StarTypes.colorOf(t.type, t.kelvin) or MapView.NATURAL.star end
        if t.type and (t.what == "planet" or t.what == "moon") then
            local c = (t.what == "moon" and PlanetTypes.moonOf(t.type) or PlanetTypes.of(t.type)).color
            return { c[1], c[2], c[3] }
        end
        return MapView.NATURAL[t.what] or MapView.NATURAL.cargo
    end

    ---The entry of a remembered thing.
    ---@param t SeenThing
    ---@param entity Entity
    ---@param factionColors table<string, number[]>
    ---@return table
    function MapView:rememberedEntry(t, entity, factionColors)
        local e = {
            kind = t.what, label = t.name, entity = entity, pos = Position(t.x, t.y, t.z), radius = t.radius,
            color = colorOf(t), own = t.own, knownLevel = t.level, remembered = self.away, key = t.key,
        }
        if t.what == "gate" then
            e.label = "Gate to " .. (self.data.names[t.toward] or tostring(t.toward))
            e.gateToward, e.gateState = t.toward, t.state
        elseif t.what == "star" then
            e.starKind = StarTypes.label(t.type, t.kelvin)
        elseif t.what == "signal" then
            e.look = "cargo"
        end
        e.factionName = t.faction
        e.factionColor = t.faction and factionColors[t.faction]
        return e
    end

    ---The orbit line of a remembered orbit or belt, round its parent's entry or, of one the player does not
    ---know, round the place it was.
    ---@param o SeenOrbit
    ---@param line table Its kind and whose it is
    ---@param byKey table<string, table> The entries by their things' keys
    ---@param seen SeenSystem
    ---@return table
    local function orbitLine(o, line, byKey, seen)
        local parent = o.parent and byKey[o.parent]
        local centre
        if o.width then
            -- Tilted as its rocks are laid (`MapView:scanBodies`).
            centre, line.u, line.v = { 0, 0, 0 }, { 1, 0, 0 }, { 0, -math.sin(o.tilt), math.cos(o.tilt) }
        else
            centre, line.u, line.v = OrbitMath.ellipse(o.r, o.tilt, o.node, o.periapsis, o.eccentricity)
        end
        if parent then
            line.parent = parent.entity
        else
            centre = { centre[1] + o.x - seen.x, centre[2] + o.y - seen.y, centre[3] + o.z - seen.z }
        end
        line.centre, line.radius, line.width = centre, o.r, o.width
        return line
    end

    ---Makes the shown system's entries and orbits from what the player remembers of it, as `scanBodies` does
    ---of the live one.
    function MapView:scanRemembered()
        local seen, layers = SystemMemory:of(self.away), self.layers
        local entries, orbits, byKey = {}, {}, {}
        local factionColors = self:historyFactionColors()
        local base = -(REMEMBERED_IDS + self.away * IDS_PER_SYSTEM)
        -- An id for each thing, shown or not: it is the same thing whatever layers show.
        for i, t in ipairs(seen.things) do
            local show = (t.what ~= "field" or layers.asteroids) and (not t.own or layers.own)
            if show then
                local e = self:rememberedEntry(t, Entity(base - i), factionColors)
                entries[#entries + 1] = e
                if t.key then byKey[t.key] = e end
                if t.orbit then e.orbitRadius = t.orbit.r end
            end
        end
        for i, t in ipairs(seen.things) do
            local e = t.orbit and byKey[t.key]
            if e then orbits[#orbits + 1] = orbitLine(t.orbit, { kind = t.what, body = e }, byKey, seen) end
            if t.what == "field" and layers.asteroids then
                orbits[#orbits + 1] = {
                    kind = "field", radius = t.radius, body = byKey[t.key], u = { 1, 0, 0 }, v = { 0, 0, 1 },
                    centre = { t.x - seen.x, t.y - seen.y, t.z - seen.z },
                }
            end
        end
        for i, belt in ipairs(layers.asteroids and seen.belts or {}) do
            local entity = Entity(base - #seen.things - i)
            orbits[#orbits + 1] = orbitLine(belt, { kind = "belt", entity = entity }, byKey, seen)
        end
        if layers.traffic then
            local first = base - #seen.things - #seen.belts
            for i, w in ipairs(LeftWrecks:of(self.away)) do
                -- With discovery off the player knows every wreck, as the live map does.
                if w.seen or not Knowledge:enabled() then
                    entries[#entries + 1] = {
                        kind = "wreck", label = w.name, entity = Entity(first - i), pos = Position(w.x, w.y, w.z),
                        radius = MapView.NEAREST_UNITS, color = MapView.NATURAL.wreck, remembered = self.away,
                    }
                end
            end
        end
        self.entries, self.orbits = entries, orbits
        self.systemReach = seen.reach
        self.sysScale = self.sysRadius / seen.reach
        self.originEntry = { pos = Position(seen.x, seen.y, seen.z) }
        self.originPos = self.originEntry.pos
        self.scanStamp = (self.scanStamp or 0) + 1
        self.labelsDirty = true
        -- It does not change while the player is away; what they know may (a chart, a system told of).
        self.rescanIn, self.knowledgeVersion = math.huge, Knowledge.version
        self:refreshSelection()
        self:refreshRockFields({})
        self:refreshFocus(entries)
    end

    ---What the panel tells of a remembered thing.
    ---@param e table
    ---@return table[]
    function MapView:rememberedLines(e)
        local lines = {}
        if e.kind == "gate" then
            local state = MapStyle.GateStates[e.gateState]
            lines[1] = { "Leads to", self.data:label(e.gateToward) }
            lines[2] = { "State", state and state.name or e.gateState, color = e.color }
        elseif e.kind == "field" then
            lines[1] = { "Extent", UniverseScaleConfig:formatDistance(e.radius * 2) }
        elseif e.kind ~= "wreck" and e.knownLevel >= DiscoveryDefs.Level.Surveyed then
            lines[1] = { "Radius", UniverseScaleConfig:formatDistance(e.radius) }
        elseif e.kind ~= "wreck" then
            lines[1] = { "Known", "Located, not surveyed" }
        end
        if e.kind ~= "gate" then
            local course = self:courseTo()
            local jumps = course and #course.path - 1
            lines[#lines + 1] = { "Route", jumps and string.format("%d jump%s", jumps, jumps == 1 and "" or "s")
                or "No way there through systems you know" }
        end
        return lines
    end

    ---The course to the selected remembered thing: the jumps to its system, then on to it; nil for anything
    ---else, for a gate (the system behind it is what to select), and with no way there through systems the
    ---player knows.
    ---@return GalaxyCourse|nil
    function MapView:courseTo()
        local e = self.selected and self.selected.entry
        if not (e and e.remembered) or e.kind == "gate" then return nil end
        -- Once an entry: a scan makes them again when what the player knows changes.
        if e.course == nil then
            local path = GalaxyRoute.journey(self.data.graph, self.here, e.remembered)
            e.course = path and { path = path, system = e.remembered, key = e.key, what = e.kind, name = e.label,
                x = e.pos.x, y = e.pos.y, z = e.pos.z } or false
        end
        return e.course or nil
    end
end

local PhysicsComponents = require("Modules.Physics.Components")
local CoreComponents = require("Modules.Core.Components")
local AsteroidFieldSystem = require("Modules.CelestialObjects.Systems.AsteroidFieldSystem")
local Factions = require("Modules.NPC.Factions")
local Gatefire = require("Modules.Navigation.Managers.Gatefire")
local Moons = require("Modules.CelestialObjects.Managers.Moons")
local Planets = require("Modules.CelestialObjects.Managers.Planets")
local PlanetTables = require("Config.Gen.Rulesets.PlanetTables")

-- What the overview calls a gate by how its fuel stands (see Gatefire)
local GATE_KIND = { guttering = "Gate, guttering", ember = "Gate, embers", dark = "Gate, out" }

--- What is in the star system, nearest first: the list the overview panel
--- shows (UI/HmGui/Views/Gameplay/OverviewPanel.lua).
---
--- Five categories, each with its own source:
---   celestial  the star, the planets, their moons and the star's belts
---              (not a planet's rings or belts, where nothing is done):
---              walked out of the system's entity tree once per system, as
---              the system map does, since they never come or go
---   station    the stations the player can dock at (`npcs.places.docks`),
---              which carry the dock record the Dock action needs
---   gate       the jump gates (`game.jumpGates`), which carry their
---              destination for the Jump action
---   ship       the NPC ships in flight (`npcs:mapEntries`)
---   asteroid   the asteroids streamed in around the player
---              (AsteroidFieldSystem), and only the nearest of those: a belt
---              holds thousands, so they are listed within
---              `Config.game.overview.asteroidRange` and at most
---              `maxAsteroids` of them
---
--- The list is rebuilt a few times a second (`refreshInterval`), not every
--- frame: positions change slowly next to how often it is drawn, and the
--- asteroid stream is the expensive part.
---
--- Distances are to the object's surface (its bounding radius), so a planet
--- reads as how far its ground is rather than its centre.
---@class (exact) SystemOverview
---@field filters table<string, boolean> which categories are listed
---@field filterOrder string[] the filter buttons' order, as the player dragged them (loadSettings)
---@field entries OverviewEntry[] everything found at the last refresh, nearest first
---@field counts table<string, integer> how many of each category the last refresh found
---@field selected Entity|nil the row the player last clicked
---@field sortKey string the column the list is sorted by ("distance", "name", "type")
---@field sortDescending boolean
---@field settingsLoaded boolean
---@field refreshTimer number
---@field _visibleCache OverviewEntry[]|nil
---@field _visibleEntriesRef OverviewEntry[]|nil
---@field _visibleSig string|nil
---@field _visibleAt number|nil
---@field statics { entity: Entity, name: string, kind: string }[]|nil the celestials, walked once per system
---@field staticsRoot Entity|nil the system root the statics were walked from
---@field CATEGORIES string[]
---@field CATEGORY_NAMES table<string, string>
---@field SORTS table<string, boolean>
---@field same fun(a: Entity|nil, b: Entity|nil): boolean
local SystemOverview = {
    filters = { celestial = true, station = true, gate = true, ship = true, asteroid = true, salvage = true, resource = true },
    filterOrder = {},
    entries = {},
    counts = {},
    selected = nil,
    sortKey = "distance",
    sortDescending = false,
    settingsLoaded = false,
    refreshTimer = 0,
    _visibleCache = nil,
    _visibleEntriesRef = nil,
    _visibleSig = nil,
    _visibleAt = nil,
    statics = nil,
    staticsRoot = nil,
}

---@class (exact) OverviewEntry
---@field entity Entity
---@field name string
---@field kind string what it is, for the Type column ("Planet", "Station"...)
---@field typeLabel string|nil what the Type column shows instead of `kind` (a planet's class)
---@field about string|nil a line about it (a planet's class)
---@field category string "celestial", "station", "gate", "ship" or "asteroid"
---@field distance number to its surface, in game units
---@field radius number
---@field color number[]|nil { r, g, b } for the name, where it has one (ships: faction)
---@field hostile boolean|nil a ship whose faction is hostile to the player
---@field faction string|nil a ship's faction
---@field dock StationDock|nil for a station: its dock record
---@field gate JumpGatePlacement|nil for a gate
---@field signature boolean|nil an unresolved sensor signal, not a known object
---@field trackKey string|nil a signal's track (Modules/Sensors/SignalTracker): it can be scanned
---@field uncertainty number|nil how far off a signal's place may be, game units
---@field estimate Position|nil where the sensors put a signal (not where it is)
---@field offset { x: number, y: number, z: number }|nil { x, y, z } from the thing to where the sensors put it: its estimate, live
---@field lead boolean|nil a last sighting or a suspected place: no live signal
---@field bounty boolean|nil a signal of a ship with a bounty on it
---@field salvageHulk SalvageHulk|nil for a wreck
---@field anomaly UnstableAnomaly|nil for a wormhole
---@field salvageSite SalvageSite|nil for a charted salvage site
---@field resourceZone ResourceZone|nil for a charted gas field or radiation zone
---@field salvageCache SalvageCache|nil for a cargo cache at a salvage site
---@field lootCanister LootCanister|nil for a canister of loot floating free (LootSystem)
---@field spent boolean|nil a rock with no ore left in it
---@field asteroidField AsteroidField|nil for a dense field of a belt (AsteroidFields)
---@field arrivalRange number|nil where Approach stops, when not the autopilot's default

--- The order the categories are offered in.
SystemOverview.CATEGORIES = { "celestial", "station", "gate", "ship", "asteroid", "salvage", "resource" }

--- What each category is called on its filter button.
SystemOverview.CATEGORY_NAMES = {
    celestial = "Celestials",
    station = "Stations",
    gate = "Gates",
    ship = "Ships",
    asteroid = "Asteroids",
    salvage = "Salvage",
    resource = "Zones",
}

--- The columns the list can be sorted by.
SystemOverview.SORTS = { name = true, type = true, distance = true }

--- Whether two handles are the same entity. Handles are not unique: the
--- registry hands out a fresh `Entity(id)` wrapper each time it is walked,
--- and Entity has no `__eq`, so `==` between handles from different places
--- is false for the same ship.
---@param a Entity|nil
---@param b Entity|nil
---@return boolean
function SystemOverview.same(a, b)
    return a ~= nil and b ~= nil and a.id == b.id
end

--- Forget the system: the next refresh walks the new one.
function SystemOverview:invalidate()
    self.statics = nil
    self.staticsRoot = nil
    self.entries = {}
    self.counts = {}
    self.selected = nil
    self.refreshTimer = 0
end

------------------------------------------------------------------------------
-- The player's choices, remembered in user.ini (GameState.ui.overview*)
------------------------------------------------------------------------------

--- Read the filters and the sort from the settings. Called on first use,
--- after user.ini has been read.
function SystemOverview:loadSettings()
    local ui = GameState.ui
    ---@type table<string, boolean>
    local shown = {}
    for name in string.gmatch(ui.overviewFilters or "", "[%a]+") do shown[name] = true end
    for _, category in ipairs(self.CATEGORIES) do
        self.filters[category] = shown[category] == true
    end
    self.sortKey = self.SORTS[ui.overviewSort] and ui.overviewSort or "distance"
    self.sortDescending = ui.overviewSortDescending == true
    -- The filter buttons' order (dragged into place): the saved order's known
    -- categories, then any it doesn't name, in their usual order
    ---@type string[]
    local order = {}
    ---@type table<string, boolean>
    local seen = {}
    for name in string.gmatch(ui.overviewFilterOrder or "", "[%a]+") do
        if self.CATEGORY_NAMES[name] and not seen[name] then
            order[#order + 1], seen[name] = name, true
        end
    end
    for _, category in ipairs(self.CATEGORIES) do
        if not seen[category] then order[#order + 1] = category end
    end
    self.filterOrder = order
    self.settingsLoaded = true
end

--- Write the filters and the sort back to the settings (user.ini has them
--- the next time it is saved: leaving the game, or the Settings screen).
function SystemOverview:saveSettings()
    ---@type string[]
    local shown = {}
    for _, category in ipairs(self.CATEGORIES) do
        if self.filters[category] then shown[#shown + 1] = category end
    end
    GameState.ui.overviewFilters = table.concat(shown, ",")
    GameState.ui.overviewSort = self.sortKey
    GameState.ui.overviewSortDescending = self.sortDescending
    GameState.ui.overviewFilterOrder = table.concat(self.filterOrder or self.CATEGORIES, ",")
end

--- The filter buttons' categories, in the order the player arranged them.
---@return string[]
function SystemOverview:getFilterOrder()
    self:ensureSettings()
    return self.filterOrder
end

--- Move a filter button into `target`'s place (dropped on it): the others
--- between them shift over one. nil `target` moves it to the end.
---@param category string
---@param target string|nil
function SystemOverview:moveFilter(category, target)
    self:ensureSettings()
    if category == target then return end
    ---@type integer|nil
    local at
    for i, c in ipairs(self.filterOrder) do
        if c == target then at = i end
    end
    ---@type string[]
    local order = {}
    for _, c in ipairs(self.filterOrder) do
        if c ~= category then order[#order + 1] = c end
    end
    table.insert(order, math.min(at or #order + 1, #order + 1), category)
    self.filterOrder = order
    self:saveSettings()
end

---@private
function SystemOverview:ensureSettings()
    if not self.settingsLoaded then self:loadSettings() end
end

--- Whether a category is switched on: what the overview lists is what the
--- view marks (WorldLabelRenderSystem, UI/InteractMarkers).
---@param category string|nil
---@return boolean
function SystemOverview:shows(category)
    self:ensureSettings()
    return category ~= nil and self.filters[category] == true
end

---@param category string
---@param on boolean|nil nil flips it
function SystemOverview:setFilter(category, on)
    self:ensureSettings()
    if on == nil then on = not self.filters[category] end
    self.filters[category] = on
    self:saveSettings()
end

--- Sort by a column: the same column again reverses it, a new one starts
--- ascending (nearest, A to Z, or the category order).
---@param key string "name", "type" or "distance"
function SystemOverview:setSort(key)
    if not self.SORTS[key] then return end
    self:ensureSettings()
    if self.sortKey == key then
        self.sortDescending = not self.sortDescending
    else
        self.sortKey, self.sortDescending = key, false
    end
    self:saveSettings()
end

--- The category order, for sorting by type, and within the celestials the
--- order a chart reads them in: the star, then planets, moons, rings, belts.
local CATEGORY_RANK = { celestial = 1, station = 2, gate = 3, ship = 4, asteroid = 5 }
local KIND_RANK = { Star = 1, Planet = 2, Moon = 3, Ring = 4, Belt = 5 }

--- The comparison for a sort: ties always fall back to distance, so the
--- order is stable as the ship moves.
---@param key string
---@param descending boolean
---@return fun(a: OverviewEntry, b: OverviewEntry): boolean
local function comparator(key, descending)
    ---@param a OverviewEntry
    ---@param b OverviewEntry
    ---@return boolean
    local function less(a, b)
        if key == "name" then
            local an, bn = a.name:lower(), b.name:lower()
            if an ~= bn then return an < bn end
        elseif key == "type" then
            local ar, br = CATEGORY_RANK[a.category] or 9, CATEGORY_RANK[b.category] or 9
            if ar ~= br then return ar < br end
            local ak, bk = KIND_RANK[a.kind] or 9, KIND_RANK[b.kind] or 9
            if ak ~= bk then return ak < bk end
            if a.kind ~= b.kind then return a.kind < b.kind end
        end
        return a.distance < b.distance
    end
    if not descending then return less end
    return function(a, b) return less(b, a) end
end

------------------------------------------------------------------------------
-- Where things are
------------------------------------------------------------------------------

--- An entity's centre and radius: its rigid body when it has one, its
--- transform otherwise.
---@param entity Entity
---@return Position|nil pos
---@return number radius
local function placeOf(entity)
    if not entity or not entity:isValid() then return nil, 0 end
    local rbCmp = entity:get(PhysicsComponents.RigidBody)
    local body = rbCmp and rbCmp:getRigidBody()
    if body then return body:getPos(), body:getBoundingRadius() end
    local transform = entity:get(PhysicsComponents.Transform)
    if transform then return transform:getPos(), transform:getScale() end
    return nil, 0
end

---@param a Position
---@param b Position
---@return number
local function distanceBetween(a, b)
    local dx, dy, dz = a.x - b.x, a.y - b.y, a.z - b.z
    return math.sqrt(dx * dx + dy * dy + dz * dz)
end

------------------------------------------------------------------------------
-- The celestials, once per system
------------------------------------------------------------------------------

--- The celestial kinds, by the entity's type name (the same test the
--- system map uses), in the order they are checked.
local CELESTIAL_KINDS = {
    { pattern = "StarEntity", kind = "Star" },
    { pattern = "PlanetEntity", kind = "Planet" },
    { pattern = "MoonEntity", kind = "Moon" },
    { pattern = "AsteroidBeltEntity", kind = "Belt" },
    { pattern = "AsteroidRingEntity", kind = "Ring" },
}

---@param entity Entity
---@return string|nil kind
local function celestialKind(entity)
    local typeName = tostring(entity)
    for _, rule in ipairs(CELESTIAL_KINDS) do
        if typeName:find(rule.pattern, 1, true) then return rule.kind end
    end
    return nil
end

local ROMAN = { "I", "II", "III", "IV", "V", "VI", "VII", "VIII", "IX", "X",
                "XI", "XII", "XIII", "XIV", "XV", "XVI", "XVII", "XVIII", "XIX", "XX" }

---@param n integer
---@return string
local function roman(n)
    return ROMAN[n] or tostring(n)
end

--- Walk the system's tree for its celestials, and name them.
---
--- A celestial's Name component is its entity type ("PlanetEntity": it is
--- what the system map classifies by), so it is no name to show. They are
--- named the way star charts do it instead: the star after its system, the
--- planets after the system with a numeral in the order they were made
--- (Vega I, Vega II), their moons after the planet with a letter (Vega II a),
--- rings after their planet, belts numbered.
---@param root Entity
---@param systemName string|nil the star system's name; nil outside a galaxy
---@return { entity: Entity, name: string, kind: string }[] { entity, name, kind }
local function walkCelestials(root, systemName)
    ---@type { entity: Entity, name: string, kind: string }[]
    local found = {}
    ---@type table<string, integer>
    local counters = {}
    ---@type table<string, integer>
    local moonCounters = {}
    ---@param entity Entity
    ---@param parentName string|nil
    local function walk(entity, parentName)
        if not entity or not entity:isValid() then return end
        local kind = celestialKind(entity)
        local name = nil
        if kind then
            counters[kind] = (counters[kind] or 0) + 1
            local n = counters[kind]
            if kind == "Star" then
                name = systemName or "Star"
            elseif kind == "Planet" then
                name = systemName and string.format("%s %s", systemName, roman(n))
                    or string.format("Planet %d", n)
            elseif kind == "Moon" then
                -- Lettered per planet, not across the system
                local key = parentName or "?"
                moonCounters[key] = (moonCounters[key] or 0) + 1
                local letter = string.char(string.byte("a") + moonCounters[key] - 1)
                name = parentName and string.format("%s %s", parentName, letter)
                    or string.format("Moon %d", n)
            elseif kind == "Ring" then
                name = parentName and (parentName .. " Ring") or string.format("Ring %d", n)
            else
                name = string.format("Belt %d", n)
            end
            -- The shared names (CelestialNames) when the system was named
            name = require("Modules.CelestialObjects.Managers.CelestialNames"):of(entity, name) or name
            -- A planet's ring or belt is not listed: nothing is done there,
            -- it is passed on the way to its planet
            local ofPlanet = kind == "Ring" or (kind == "Belt" and parentName ~= nil)
            if not ofPlanet then found[#found + 1] = { entity = entity, name = name, kind = kind } end
        end
        local children = entity:get(CoreComponents.Children)
        if children then
            -- A planet's children are named after it; anything else passes
            -- on the name it was given
            local passOn = (kind == "Planet" or kind == "Moon") and name or parentName
            for child in children:iterChildren() do walk(child, passOn) end
        end
    end
    walk(root, nil)
    return found
end

------------------------------------------------------------------------------
-- Refreshing
------------------------------------------------------------------------------

--- Rebuild the list if it is time.
---@param game Meridian
---@param dt number
---@param force boolean|nil rebuild now regardless of the timer
function SystemOverview:update(game, dt, force)
    self.refreshTimer = self.refreshTimer - (dt or 0)
    if not force and self.refreshTimer > 0 then return end
    local cfg = Config.game.overview
    self.refreshTimer = cfg.refreshInterval or 0.25
    self:refresh(game)
end

--- Rebuild the list from what the game holds now.
---@param game Meridian
function SystemOverview:refresh(game)
    local cfg = Config.game.overview
    ---@type OverviewEntry[]
    local entries = {}
    ---@type table<string, integer>
    local counts = {}
    for _, category in ipairs(self.CATEGORIES) do counts[category] = 0 end

    local ship = game.playerShip
    local here = ship and ship:isValid() and placeOf(ship)
    if not here then
        self.entries, self.counts = entries, counts
        return
    end

    ---@param entry { entity: Entity, name: string, kind: string, category: string, radius?: number, distance?: number }
    ---@param pos Position|nil
    local function add(entry, pos)
        if not pos then return end
        entry.distance = math.max(0, distanceBetween(here, pos) - (entry.radius or 0))
        ---@cast entry OverviewEntry
        entries[#entries + 1] = entry
        counts[entry.category] = counts[entry.category] + 1
    end

    -- Celestials: walked once, measured every refresh
    local root = game.universe
    if root and (not SystemOverview.same(self.staticsRoot, root) or not self.statics) then
        local system = game.galaxy and game.galaxy.systems and game.currentSystemId
            and game.galaxy.systems[game.currentSystemId]
        self.statics = walkCelestials(root, system and system.name or nil)
        self.staticsRoot = root
    end
    for _, body in ipairs(self.statics or {}) do
        local pos, radius = placeOf(body.entity)
        -- A moon only near its planet: from farther out they are noise
        if body.kind == "Moon" and not Moons.shown(body.entity, here) then pos = nil end
        local info = body.kind == "Planet" and PlanetTables.info[Planets.typeOf(body.entity) or ""] or nil
        add({ entity = body.entity, name = body.name, kind = body.kind,
            typeLabel = info and info.short or nil, about = info and info.about or nil,
            category = "celestial", radius = radius }, pos)
    end

    -- Pirate hideout leads: a rough area, not a place. Until the ship is
    -- in it, a row of its own to fly to; once inside, the stations in it
    -- are the suspects (marked so in their Type) and the row goes
    ---@type { pos: Position, radius: number }[]
    local areas = {}
    for _, c in ipairs(require("Modules.Sensors.PirateIntel"):contacts(game)) do
        local pos = placeOf(c.entity)
        if pos then
            pos = Position(pos.x + c.offset.x, pos.y + c.offset.y, pos.z + c.offset.z)
            areas[#areas + 1] = { pos = pos, radius = c.uncertainty }
            if distanceBetween(here, pos) > c.uncertainty then
                add({ entity = c.entity, name = c.label, kind = "Lead", category = "station", radius = 0,
                    color = c.color, signature = true, lead = true, uncertainty = c.uncertainty, estimate = pos,
                    offset = c.offset }, pos)
            end
        end
    end
    ---@param pos Position
    ---@return boolean
    local function inLeadArea(pos)
        for _, a in ipairs(areas) do
            if distanceBetween(pos, a.pos) <= a.radius then return true end
        end
        return false
    end

    -- Stations, as the docks they are
    local places = game.npcs and game.npcs.places
    for _, dock in ipairs(places and places.docks or {}) do
        local pos, radius = placeOf(dock.entity)
        local kind = dock.outpost and "Outpost" or (dock.revealed and "Hideout")
            or (dock.scannedClean and "Station (clean)")
            or (pos and #areas > 0 and inLeadArea(pos) and "Suspect") or "Station"
        add({ entity = dock.entity, name = dock.label, kind = kind,
            category = "station", radius = radius, dock = dock }, pos)
    end

    -- Gates, with where they go
    for _, gate in ipairs(game.jumpGates or {}) do
        local pos, radius = placeOf(gate.entity)
        local name = gate.destination and ("Gate to " .. gate.destination.name) or "Jump Gate"
        local fire = gate.destination and Gatefire.state(game.currentSystemId or 1, gate.destination.id)
        add({ entity = gate.entity, name = name, kind = GATE_KIND[fire or ""] or "Gate",
            category = "gate", radius = radius or gate.radius, gate = gate }, pos)
    end

    -- Ships in flight
    -- Ships, through the sensors: beyond their range, a signature at a rough
    -- place, unnamed (Meridian:mapNpcs)
    for _, npc in ipairs(game.mapNpcs and game:mapNpcs() or {}) do
        if npc.salvage then
            -- Undiscovered salvage signals show under Salvage as signatures;
            -- discovered salvage sites & hulks are added below via SalvageSites:overviewEntries
            if npc.signature and npc.entity then
                local pos = placeOf(npc.entity)
                if pos and npc.offset then
                    pos = Position(pos.x + npc.offset.x, pos.y + npc.offset.y, pos.z + npc.offset.z)
                end
                add({ entity = npc.entity, name = npc.label or "Salvage Signal", kind = "Signal",
                    category = "salvage", radius = 0, color = npc.color, signature = true,
                    trackKey = npc.trackKey, uncertainty = npc.uncertainty, estimate = pos, offset = npc.offset }, pos)
            end
        elseif npc.resourceZone then
            -- Undiscovered gas/radiation signals show under Zones; discovered zones added below
            if npc.signature and npc.entity then
                local pos = placeOf(npc.entity)
                if pos and npc.offset then
                    pos = Position(pos.x + npc.offset.x, pos.y + npc.offset.y, pos.z + npc.offset.z)
                end
                add({ entity = npc.entity, name = npc.label or "Resource Signal", kind = "Signal",
                    category = npc.anomaly and "gate" or "resource", radius = 0, color = npc.color, signature = true,
                    trackKey = npc.trackKey, uncertainty = npc.uncertainty, estimate = pos, offset = npc.offset }, pos)
            end
        elseif not npc.anomaly then
            -- (A charted wormhole is not a ship: it is listed below, under
            -- Gates, by UnstableAnomalies:overviewEntries. Uncharted, its
            -- signal is a resourceZone entry, above.)
            local pos, radius = placeOf(npc.entity)
            if npc.signature then
                if pos and npc.offset then
                    pos = Position(pos.x + npc.offset.x, pos.y + npc.offset.y, pos.z + npc.offset.z)
                end
                add({ entity = npc.entity, name = npc.label, kind = npc.lead and "Last seen" or "Signature",
                    category = "ship", radius = 0, color = npc.color, hostile = false,
                    signature = true, trackKey = npc.trackKey, uncertainty = npc.uncertainty, estimate = pos,
                    offset = npc.offset, lead = npc.lead, bounty = npc.bounty }, pos)
            else
                local hostile = npc.faction and Factions.isHostile(npc.faction, Factions.Player) or false
                local kind = hostile and "HOSTILE" or "Ship"
                local rec = npc.record
                if rec and (rec.playerUnit or npc.faction == Factions.Player) then
                    local role = rec.role or ""
                    local uKind = rec.playerUnit and rec.playerUnit.kind or ""
                    if role == "hiredMiner" or uKind == "miner" then
                        kind = "Your Miner"
                    elseif role == "hiredWorker" or uKind == "worker" then
                        kind = "Your Worker"
                    elseif role == "hiredTrader" or role == "hiredHauler" or uKind == "trader" or uKind == "hauler" then
                        kind = "Your Hauler"
                    else
                        kind = "Your Ship"
                    end
                end
                add({ entity = npc.entity, name = npc.label or "Ship", kind = kind,
                    category = "ship", radius = radius, color = npc.color, hostile = hostile,
                    faction = npc.faction }, pos)
            end
        end
    end

    -- Discovered salvage sites, nearby wrecks/hulks, and cargo caches
    local SalvageSites = require("Modules.Exploration.Managers.SalvageSites")
    for _, sEntry in ipairs(SalvageSites:overviewEntries(here)) do
        entries[#entries + 1] = sEntry
        counts[sEntry.category] = (counts[sEntry.category] or 0) + 1
    end

    -- Canisters of loot floating where ships died: the tractor draws them in
    local LootSystem = require("Modules.Economy.Systems.LootSystem")
    for _, can in ipairs(LootSystem.canisters) do
        if not can.empty and can.body and can.entity and can.entity:isValid() then
            add({ entity = can.entity, name = can.label and can.label.label or "Cargo", kind = "Cargo",
                category = "salvage", radius = 0, lootCanister = can }, can.body:getPos())
        end
    end

    -- Discovered gas fields and pulsar / cosmic radiation anomalies
    local ResourceZones = require("Modules.Exploration.Managers.ResourceZones")
    for _, rEntry in ipairs(ResourceZones:overviewEntries(here)) do
        entries[#entries + 1] = rEntry
        counts[rEntry.category] = (counts[rEntry.category] or 0) + 1
    end

    -- Discovered unstable anomalies (wormholes)
    local UnstableAnomalies = require("Modules.Exploration.Managers.UnstableAnomalies")
    for _, aEntry in ipairs(UnstableAnomalies:overviewEntries(here)) do
        entries[#entries + 1] = aEntry
        counts[aEntry.category] = (counts[aEntry.category] or 0) + 1
    end

    -- The belts' dense asteroid fields: where to go to mine, at any range
    local AsteroidFields = require("Modules.Exploration.Managers.AsteroidFields")
    for _, fEntry in ipairs(AsteroidFields:overviewEntries(here)) do
        entries[#entries + 1] = fEntry
        counts[fEntry.category] = (counts[fEntry.category] or 0) + 1
    end

    -- Asteroids: scaled by the ship's sensor `scanRange` and boosted further
    -- when a Lodestar Scanner module is fitted.
    local scan = game.fitStat and game:fitStat("scanRange", 1) or 1
    local hasSurvey = false
    local ConstructComponents = require("Modules.Constructs.Components")
    local loadout = ship and ship:isValid() and ship:get(ConstructComponents.Loadout)
    if loadout then
        for slot = 1, loadout:getModuleSlots() do
            local def = loadout:getModule(slot)
            if def and def.ability and def.ability.key == "surveyScan" then
                hasSurvey = true
                break
            end
        end
    end
    local range = (cfg.asteroidRange or 45.0) * scan * (hasSurvey and (cfg.surveyRangeBonus or 2.2) or 1)
    local maxRocks = math.floor((cfg.maxAsteroids or 60) * math.min(2.5, scan) * (hasSurvey and (cfg.surveyMaxBonus or 2.0) or 1))
    ---@type { info: { entity: Entity, pos: Position, scale?: number, field?: Entity, asteroid?: AsteroidDataRecord|BeltAsteroidRecord }, d: number }[]
    local near = {}
    for _, info in ipairs(AsteroidFieldSystem:getSpawnedEntities()) do
        if info.entity and info.entity:isValid() and info.pos then
            local d = distanceBetween(here, info.pos) - (info.scale or 0)
            if d <= range then near[#near + 1] = { info = info, d = d } end
        end
    end
    table.sort(near, function(a, b) return a.d < b.d end)
    local mining = game.npcs and game.npcs.mining
    for i = 1, math.min(#near, maxRocks) do
        local info = near[i].info
        -- A rock the player has surveyed (or cut into) is named by its ore.
        -- rockFor only looks: a rock nobody has touched is not tracked, and
        -- listing it must not start tracking it.
        local name = "Asteroid"
        local rock = mining and info.field and info.asteroid and mining:rockFor(info.field, info.asteroid)
        if rock and game.knowsRock and game:knowsRock({ rock = rock }) then
            name = rock.yield < 1 and "Asteroid (Spent)" or string.format("Asteroid: %s", rock.item)
        end
        local spentRock = rock ~= nil and rock.yield < 1
        add({ entity = info.entity, name = name, kind = "Asteroid",
            category = "asteroid", radius = info.scale or 0, spent = spentRock }, info.pos)
    end

    -- Nearest first here; the panel's own sort is applied in `visible`
    table.sort(entries, function(a, b) return a.distance < b.distance end)
    self.entries, self.counts = entries, counts

    -- A selection that has gone (a ship destroyed, an asteroid streamed out)
    if self.selected and not self.selected:isValid() then self.selected = nil end
end

---@return string
---@param filters table<string, boolean> by category
---@param sortKey string|nil
---@param sortDesc boolean
---@param reveal boolean|nil
local function filterSignature(filters, sortKey, sortDesc, reveal)
    return string.format("%s|%s|%s|%s|%s|%s|%s|%s|%s|%s",
        tostring(sortKey or "distance"),
        sortDesc and "1" or "0",
        reveal and "1" or "0",
        filters.celestial and "1" or "0",
        filters.station and "1" or "0",
        filters.gate and "1" or "0",
        filters.ship and "1" or "0",
        filters.asteroid and "1" or "0",
        filters.salvage and "1" or "0",
        filters.resource and "1" or "0")
end

--- What the panel lists: the entries whose category is switched on, in the
--- player's sort order. The panel scrolls through it.
---@return OverviewEntry[]
function SystemOverview:visible()
    self:ensureSettings()
    local now = Engine and Engine.getTime and Engine:getTime() or 0
    local reveal = Config.game.debug and Config.game.debug.revealShips
    local sig = filterSignature(self.filters, self.sortKey, self.sortDescending == true, reveal)
    if self._visibleCache
        and self._visibleEntriesRef == self.entries
        and self._visibleSig == sig
        and self._visibleAt
        and (now - self._visibleAt) < 0.15
    then
        return self._visibleCache
    end

    local shown = self._visibleCache or {}
    local n = 0
    for _, entry in ipairs(self.entries) do
        if self.filters[entry.category] and entry.entity:isValid() then
            n = n + 1
            shown[n] = entry
        end
    end
    for i = n + 1, #shown do shown[i] = nil end

    local compare = comparator(self.sortKey or "distance", self.sortDescending == true)
    -- Testing (debug.revealShips): hostiles at the top, whatever the sort
    if reveal then
        local base = compare
        ---@param a OverviewEntry
        ---@param b OverviewEntry
        ---@return boolean
        compare = function(a, b)
            if (a.hostile == true) ~= (b.hostile == true) then return a.hostile == true end
            return base(a, b)
        end
    end
    table.sort(shown, compare)
    self._visibleCache = shown
    self._visibleEntriesRef = self.entries
    self._visibleSig = sig
    self._visibleAt = now
    return shown
end

return SystemOverview

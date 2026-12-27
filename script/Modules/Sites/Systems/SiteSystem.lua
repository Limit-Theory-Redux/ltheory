local Registry = require("Core.ECS.Registry")
local Discovery = require("Modules.Discovery.Components")
local Salvage = require("Modules.Salvage.Components")
local Sites = require("Modules.Sites.Components")
local SiteGenerators = require("Modules.Sites.Managers.SiteGenerators")
local Atlas = require("Modules.Discovery.Managers.Atlas")
local LegendSignals = require("Modules.Discovery.Managers.LegendSignals")
local CameraManager = require("Modules.Cameras.Managers.CameraManager")
local NameComponent = require("Modules.Core.Components.NameComponent")
local HullStyleDefs = require("Shared.Definitions.HullStyleDefs")
local ShipKinds = require("Shared.Definitions.ShipKindDefs")
local HullClasses = require("Shared.Economy.HullClasses")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local SimClock = require("Shared.Helpers.SimClock")
local WorldEvents = require("Shared.Helpers.WorldEvents")
local HullMaterials = require("Shared.Helpers.HullMaterials")
local Materials = require("Shared.Registries.Materials")
local FrameScheduler = require("Shared.Tools.FrameScheduler")
local QuickProfiler = require("Shared.Tools.QuickProfiler")

-- Design: doc/script/sites.md

-- How far its sites spread, in metres, by kind, for a signal whose spec does not say.
local SIZE_M = { battlefield = 6000, wreckage = 3000, ruins = 2500, cradle = 2000, cache = 800,
    capital = 3000, fleet = 6000, haven = 2500 }
-- The ships a side lost, by kind of site, for a side whose spec does not say.
local SHIPS = { battlefield = { "Fighter", "Fighter", "Bomber", "Frigate" }, wreckage = { "Fighter", "Frigate" },
    ruins = { "Hauler" }, cradle = { "Hauler" }, cache = { "Hauler" }, capital = { "Hauler" },
    fleet = { "Frigate", "Fighter", "Bomber", "Fighter" }, haven = { "Fighter", "Frigate" } }
-- The kinds of site whose station was shot to pieces, not left.
local WRECKED = { wreckage = true, haven = true }
-- Seconds in a year of a site's age, for how long ago its pieces broke and burnt (they are cold long
-- before a year is out: a day will do).
local AGE_S = 86400

---Signals' sites (doc/script/sites.md): what is physically at a signal. A site is a record (its
---signal's site spec, and in the atlas what was salvaged or taken of it, `Atlas:siteOf`) until the
---camera comes within `enterM` of its spread: then its pieces are made from its spec
---(`SiteGenerators`), over frames in a task, as wrecks (`WreckSystem`: hulks and debris fields, salvaged
---with the salvage laser) and canisters (`CanisterSystem`, taken by flying to them). Past `leaveM` they
---are taken down again and what is left of them is kept in the record, so a revisit (or a save and
---load) shows the site as it was left. While a site is made its record is kept up to date every check.
---Nothing is done for a site while it is far but measuring how far.
---@class SiteSystem
---@overload fun(self: SiteSystem): SiteSystem class internal
---@overload fun(): SiteSystem class external
local SiteSystem = Class("SiteSystem", function(self)
    self.profiler = QuickProfiler("SiteSystem", false, false)
    self.checkS = 1
    self.untilCheck = 0
    -- Metres past a site's spread the camera must come within for it to be made, and go beyond for it
    -- to be taken down (farther: no making and taking down at the edge).
    self.enterM, self.leaveM = 40000, 60000
    ---@type table<string, table> The sites of the live system's signals, by key
    self.sites = {}
    ---@type fun()|nil Its listening to wrecks going, while it has a site made
    self.unsubscribe = nil
    EventBus:subscribe(Event.PreSim, self, self.onPreSim)
end)

---A site's key: its system and its signal's key (the atlas keeps it by these), or its signal's entity
---for one not placed (its record lasts while the signal does).
---@param entity Entity
---@param signal SignalComponent
---@return string key, boolean lasting
local function keyOf(entity, signal)
    local named = signal.key or signal.place
    if named then return string.format("%s:%s", tostring(Atlas.here or 0), tostring(named)), true end
    return "entity:" .. tostring(entity.id), false
end

---A signal's site spec: its own (`SignalComponent.site`), filled out from its kind where it says
---nothing.
---@param entity Entity
---@param signal SignalComponent
---@return SiteSpec
function SiteSystem:specOf(entity, signal)
    local given = signal.site or {}
    local key = keyOf(entity, signal)
    local seed = given.seed
    if not seed then
        seed = 0
        for i = 1, #key do seed = (seed * 31 + key:byte(i)) % 2147483647 end
    end
    local sides = {}
    if signal.kind == "haven" then
        -- A den's own side is no faction of the history, whose sides are those that broke it: pirates, in
        -- the style and the ships marauders have.
        sides[1] = { style = HullStyleDefs.forFactionType(Enums.FactionType.Marauders).name, name = "a pirate",
            ships = { "Fighter" } }
    end
    for _, side in ipairs(given.sides or {}) do
        sides[#sides + 1] = { style = side.style or "Industrial", name = side.name, amount = side.amount,
            ships = side.ships or SHIPS[signal.kind] or { "Hauler" } }
    end
    if #sides == 0 then
        sides[1] = { style = "Industrial", name = signal.faction, ships = SHIPS[signal.kind] or { "Hauler" } }
    end
    if signal.kind == "battlefield" and #sides < 2 then
        sides[2] = { style = sides[1].style == "Crystalline" and "Industrial" or "Crystalline", ships = SHIPS.battlefield }
    end
    return {
        kind = signal.kind, seed = seed, sizeM = given.sizeM or SIZE_M[signal.kind] or 2000,
        age = given.age or 0, sides = sides, amount = given.amount, legend = signal.legend, hull = given.hull,
    }
end

---@param e EventData
function SiteSystem:onPreSim(e)
    self.untilCheck = self.untilCheck - e:deltaTime()
    if self.untilCheck > 0 then return end
    self.untilCheck = self.checkS
    self:update()
end

---Makes the sites the camera came near, takes down the ones it left, keeps the records of the made ones
---up to date, and forgets the sites whose signals are gone (their system was left).
function SiteSystem:update()
    self.profiler:start()
    -- Nothing is made in a scene no camera looks at.
    local eye = CameraManager:getActiveCameraEntity() and CameraManager:getEye()
    local metre = ScaleConfig:toGameUnits(1, "starSystem")
    local seen = {}
    for entity, signal in Registry:view(Discovery.Signal) do
        if SiteGenerators.has(signal.kind) then
            local key, lasting = keyOf(entity, signal)
            seen[key] = true
            local site = self.sites[key]
            if not site then
                site = { key = key, lasting = lasting, place = signal.key or signal.place, system = Atlas.here,
                    built = {}, round = 0 }
                self.sites[key] = site
            end
            site.signal = entity
            if eye then
                site.spec = site.spec or self:specOf(entity, signal)
                local dx, dy, dz = signal.x - eye.x, signal.y - eye.y, signal.z - eye.z
                local d = math.sqrt(dx * dx + dy * dy + dz * dz) / metre - site.spec.sizeM
                if not site.live and d < self.enterM then
                    self:make(site, signal)
                elseif site.live and d > self.leaveM then
                    self:takeDown(site)
                end
            end
            if site.live then self:record(site) end
        end
    end
    local gone = {}
    for key in pairs(self.sites) do
        if not seen[key] then gone[#gone + 1] = key end
    end
    for _, key in ipairs(gone) do
        self:takeDown(self.sites[key])
        self.sites[key] = nil
    end
    self.profiler:stop()
end

---A site's record: what is left of each of its pieces (`Atlas:siteOf` for a lasting one; its own
---while its signal lasts for one not placed).
---@param site table
---@return { pieces: table<integer, table> }
function SiteSystem:recordOf(site)
    if not site.record then
        -- One of a scene without a live galaxy system keeps its own.
        site.record = site.lasting and Atlas:siteOf(site.system, site.place, true) or { pieces = {} }
    end
    return site.record
end

---Makes a site's pieces from its spec, over frames (a task), but those its record has as gone.
---@param site table
---@param signal SignalComponent
function SiteSystem:make(site, signal)
    if not self.unsubscribe then
        self.unsubscribe = WorldEvents:subscribe("WreckGone", function(e) self:onWreckGone(e) end)
    end
    site.live = true
    site.round = site.round + 1
    local round = site.round
    local pieces = SiteGenerators.generate(site.spec)
    local record = self:recordOf(site)
    local middle = { signal.x, signal.y, signal.z }
    Log.Debug("[Sites] making %s (%s, %d pieces)", site.key, site.spec.kind, #pieces)
    site.pieces = pieces
    site.task = FrameScheduler:spawn("site " .. site.key, function()
        for i, piece in ipairs(pieces) do
            local state = record.pieces[i]
            if site.round ~= round then return end
            if not (state and state.gone) then
                local ok, entity = pcall(self.makePiece, self, site, i, piece, state, middle)
                if not ok then
                    Log.Warn("[Sites] %s: piece %d (%s) not made: %s", site.key, i, piece.what, tostring(entity))
                elseif entity then
                    if site.round ~= round then
                        -- Taken down while it was made: it goes at once.
                        self:removePiece(entity)
                        return
                    end
                    site.built[i] = entity
                end
            end
            FrameScheduler:checkpoint()
        end
    end)
end

---What `piece` holds now: its cargo with what its record says is left.
local function cargoOf(piece, state)
    local cargo = {}
    for k, slot in ipairs(piece.cargo or {}) do
        local units = state and state.left and state.left[k] or slot.units
        if units > 0 then cargo[slot.item] = units end
    end
    return cargo
end

---A hull style by name, the independents' for an unknown one.
local function styleOf(name)
    return HullStyleDefs.styles[name] or HullStyleDefs.forFactionType(nil)
end

---A station generation dark and worn: its lights out, weathered as a derelict gate is.
local function derelict(generation)
    local copy = {}
    for k, v in pairs(generation) do copy[k] = v end
    local features = {}
    for k, v in pairs(generation.features or {}) do features[k] = v end
    features.litShare = { type = Enums.Gen.Rule.Fixed, value = 0 }
    features.weathering = { type = Enums.Gen.Rule.Fixed, value = 1 }
    copy.features = features
    return copy
end

---Breaks a hull (`mesh`, `material`) up at `position`, as long ago as the site is old, its pieces as far
---drifted apart as `spread` asks.
local function breakUp(piece, mesh, material, position, rotation, scale, age)
    local DebrisFieldSystem = require("Modules.Salvage.Systems.DebrisFieldSystem")
    -- Broken long ago: built cold (its pieces' embers and cut faces cool from when it broke).
    local brokeAt = SimClock:now() - math.max(age, 1) * AGE_S
    local field = DebrisFieldSystem:breakUp(DebrisFieldSystem.pose(position, rotation, scale,
        mesh:getRadius() * scale), mesh, material, piece.seed, brokeAt)
    local data = field:get(Salvage.DebrisField)
    -- Drifted as far apart as it asks; a piece that barely drifted barely turns. Of those still there (the
    -- largest: `setShown`) the smallest may have come loose.
    local still = math.ceil(#data.motions * (piece.share or 1))
    local held = still - math.floor(still * (piece.loose or 0) + 0.5)
    for i, m in ipairs(data.motions) do
        local spread = i > held and piece.looseSpread or piece.spread or 1
        local turning = math.min(1, spread)
        m.vx, m.vy, m.vz = m.vx * spread, m.vy * spread, m.vz * spread
        m.spin, m.kick = m.spin * turning, m.kick * turning
    end
    data.extent = nil
    return field
end

---Makes piece `i` of a site.
---@param site table
---@param i integer
---@param piece SitePieceSpec
---@param state table|nil Its record
---@param middle number[] The site's middle
---@return Entity|nil
function SiteSystem:makePiece(site, i, piece, state, middle)
    local metre = ScaleConfig:toGameUnits(1, "starSystem")
    local position = Position(middle[1] + piece.at[1] * metre, middle[2] + piece.at[2] * metre,
        middle[3] + piece.at[3] * metre)
    local rotation = Matrix.YawPitchRoll(piece.turn[1], piece.turn[2], piece.turn[3]):toQuat()
    local age = site.spec.age
    local entity
    if piece.what == "canister" then
        local CanisterSystem = require("Modules.Salvage.Systems.CanisterSystem")
        entity = CanisterSystem:place({ position = position, rotation = rotation, cargo = cargoOf(piece, state),
            name = piece.name, material = HullMaterials.of(piece.seed, HullStyleDefs.generationOf(styleOf(piece.style), "Hauler")) })
        if not entity then return nil end
    else
        local WreckSystem = require("Modules.Salvage.Systems.WreckSystem")
        local kindName = piece.ship or "Hauler"
        local kind = ShipKinds[kindName] or ShipKinds.Hauler
        local hull = piece.hull and Enums.ShipHulls[piece.hull] or HullClasses:sizeOf(kind.name)
        local generation = piece.ship and HullStyleDefs.generationOf(styleOf(piece.style), kind.style or kind.name) or nil
        local field
        if piece.what == "broken" then
            local mesh, material = require("Modules.Constructs.Managers.Generators.ShipGenerator"):hull(piece.seed,
                Enums.ShipType.Fighter, { hull = hull, generation = generation })
            local scale = require("Modules.Spawning.Systems.SpawnerSystem").scaleOf(
                { hull = hull, generation = generation }, piece.seed)
            field = breakUp(piece, mesh, material, position, rotation, scale, age)
        elseif piece.what == "station" then
            local StationGenerator = require("Modules.Constructs.Managers.Generators.StationGenerator")
            local stationGeneration = derelict(HullStyleDefs.stationGenerationOf(styleOf(piece.style), piece.station))
            local mesh = StationGenerator:hull(piece.seed, stationGeneration)
            local material = HullMaterials.of(piece.seed, stationGeneration) or Materials.Metal:instance()
            local radius = ScaleConfig:toGameUnits(piece.radiusM, "starSystem")
            field = breakUp(piece, mesh, material, position, rotation, radius / mesh:getRadius(), age)
        end
        -- Its hold as the site has it, its scrap as the record left it: a broken hull is missing the
        -- share of its pieces it lost (its field shows that share of its pieces).
        local full = piece.scrap or kind.scrap or 0
        entity = WreckSystem:wreck({ kind = kindName, seed = piece.seed, generation = generation, hull = hull,
            name = piece.name, position = position, velocity = Vec3d(0, 0, 0), rotation = rotation, field = field,
            found = true, cargo = cargoOf(piece, state), maxScrap = full,
            scrap = state and state.scrap or math.floor(full * (piece.share or 1) + 0.5),
            lostAt = SimClock:now() - math.max(age, 1) * AGE_S })
        local data = entity:get(Salvage.Wreck)
        -- A ship lost in a remembered battle: its captain's last entry.
        local history = LegendSignals.captainOf(site.spec.legend, piece.side, piece.nth)
        if history then
            entity:add(Salvage.WreckLog({ name = piece.name, kind = kindName, lostAt = data:getLostAt(),
                history = history }))
        end
        if field then require("Modules.Salvage.Systems.DebrisFieldSystem"):setShown(field, data:getShareLeft()) end
        if piece.what == "station" then
            local name = string.format("%s of %s", WRECKED[site.spec.kind] and "Wreckage" or "Ruins", piece.name)
            data.name = name
            entity:get(NameComponent):setName(name)
        end
    end
    entity:add(Sites.SitePiece(site.key, i))
    return entity
end

---Keeps what is left of a made site's pieces in its record.
---@param site table
function SiteSystem:record(site)
    local record = self:recordOf(site)
    for i, entity in pairs(site.built) do
        local state = record.pieces[i] or {}
        record.pieces[i] = state
        local piece = site.pieces and site.pieces[i]
        if not Registry:hasEntity(entity) then
            -- A canister is gone when it was emptied; a wreck's going is told (`onWreckGone`).
            if piece and piece.what == "canister" then state.gone = true end
            site.built[i] = nil
        elseif piece then
            local data = entity:get(Salvage.Wreck)
            local canister = entity:get(Salvage.Canister)
            local held = data and data.cargo or canister and canister.cargo or {}
            if data then state.scrap = data.scrap end
            local left = {}
            for k, slot in ipairs(piece.cargo or {}) do left[k] = held[slot.item] or 0 end
            state.left = left
        end
    end
end

---Takes a site's pieces down (its record keeps what is left of them).
---@param site table
function SiteSystem:takeDown(site)
    if not site then return end
    if site.live then self:record(site) end
    site.live = false
    site.round = site.round + 1
    for i, entity in pairs(site.built) do
        self:removePiece(entity)
        site.built[i] = nil
    end
end

---Removes a piece of a site from the world.
---@param entity Entity
function SiteSystem:removePiece(entity)
    if not Registry:hasEntity(entity) then return end
    if entity:get(Salvage.Wreck) then
        require("Modules.Salvage.Systems.WreckSystem"):remove(entity, "site")
    else
        Registry:destroyEntity(entity)
    end
end

---A wreck of a site salvaged empty or broken up is gone from it for good.
---@param e { wreck: Entity, why: string }
function SiteSystem:onWreckGone(e)
    if e.why ~= "emptied" and e.why ~= "broken" then return end
    local piece = e.wreck and Registry:hasEntity(e.wreck) and e.wreck:get(Sites.SitePiece)
    local site = piece and self.sites[piece.site]
    if not site then return end
    local record = self:recordOf(site)
    record.pieces[piece.index] = { gone = true }
    site.built[piece.index] = nil
end

---Takes every site down and forgets them (the game ended).
function SiteSystem:clear()
    for _, site in pairs(self.sites) do self:takeDown(site) end
    self.sites = {}
    if self.unsubscribe then
        self.unsubscribe()
        self.unsubscribe = nil
    end
end

---The made pieces of the site of a signal (for tests and testbeds), by their index.
---@param entity Entity The signal
---@return table<integer, Entity>|nil
function SiteSystem:piecesOf(entity)
    local signal = Registry:hasEntity(entity) and entity:get(Discovery.Signal)
    if not signal then return nil end
    local site = self.sites[keyOf(entity, signal)]
    return site and site.built
end

---Whether a signal's site is made and done making.
---@param entity Entity The signal
---@return boolean
function SiteSystem:isMade(entity)
    if not Registry:hasEntity(entity) then return false end
    local signal = entity:get(Discovery.Signal)
    local site = signal and self.sites[keyOf(entity, signal)]
    return site ~= nil and site.live == true and site.task ~= nil and site.task:isDone()
end

return SiteSystem()

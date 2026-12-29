local SaveSchema = require("Core.Save.SaveSchema")
local SaveGame = require("Core.Save.SaveGame")
local SaveArchetypes = require("Core.Save.SaveArchetypes")
local SaveTypes = require("Core.Save.SaveTypes")
local Spawning = require("Modules.Spawning.Components")
local PhysicsComponents = require("Modules.Physics.Components")
local ConstructComponents = require("Modules.Constructs.Components")
local CoreComponents = require("Modules.Core.Components")
local Travel = require("Modules.Travel.Components")
local Economy = require("Modules.Economy.Components")
local Factions = require("Modules.Factions.Components")
local FactionManager = require("Modules.Factions.Managers.FactionManager")
local NameComponent = require("Modules.Core.Components.NameComponent")
local HullStyles = require("Shared.Definitions.HullStyleDefs")
local ShipKinds = require("Shared.Definitions.ShipKindDefs")
local HullClasses = require("Shared.Economy.HullClasses")
local StationEconomies = require("Shared.Definitions.StationEconomyDefs")
local Items = require("Shared.Registries.Items")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local SavedBody = require("Shared.Helpers.SavedBody")
local SaveContent = require("Core.Save.SaveContent")
local SaveMigrations = require("Core.Save.SaveMigrations")
local Rulesets = require("Config.Gen.Rulesets")

-- What the spawner saves: its stations and ships as archetypes (their hulls rebuilt from seed and
-- design on load, their saved components laid over them), its ore fields as specs (their rocks
-- rebuilt and keyed, `SaveKeys`), and its own books (factions, crews, counters, designs).
-- Rules: doc/script/savegame.md

-- The planned economy a star system was populated from: used once, when the game starts. What it
-- became is saved with the stations and ships themselves.
SaveSchema.transient(Spawning.EconomyLayout, { reason = "the plan the system was populated from" })

local function spawner()
    return require("Modules.Spawning.Systems.SpawnerSystem")
end

---The faction type of an entity's owner (nil for an independent): the hull style it is built in.
local function factionTypeOf(entity)
    local ownership = entity:get(Economy.Ownership)
    local faction = ownership and FactionManager:factionOf(ownership:getOwner())
    return faction and faction:get(Factions.Faction):getType() or nil
end

---The spawner's entry (`stations` or `agents`) of an entity. With `ctx`, from an index built once
---for the whole save.
local function entryOf(list, entity, ctx)
    if ctx then
        local index = ctx.cache[list]
        if not index then
            index = {}
            for _, entry in ipairs(list) do index[entry.entity.id] = entry end
            ctx.cache[list] = index
        end
        return index[entity.id]
    end
    for _, entry in ipairs(list) do
        if entry.entity.id == entity.id then return entry end
    end
    return nil
end

local function nameOf(entity)
    local name = entity:get(NameComponent)
    return name and name:getTrueName() or nil
end

---What an asteroid base was built from, for its recipe: its type and its rock (the rest is its station's
---seed); nil for a station that is no base.
local function baseOf(entity)
    local base = entity:get(ConstructComponents.AsteroidBase)
    if not base then return nil end
    return { type = base.type, hostSeed = base.hostSeed, archetype = base.archetype, fingerprint = base.fingerprint }
end

---The spec an asteroid base is built again from (`SpawnerSystem:buildBase`), turned as it was saved; nil,
---and reported, when its type is gone (the station is then built as one that is no base).
local function baseSpecOf(recipe, ctx)
    local saved = recipe.base
    if not saved then return nil end
    local baseType = SaveContent.resolve("baseType", saved.type)
    if not Rulesets.Bases.Standard.types[baseType or ""] then
        ctx:missingContent("baseType", tostring(saved.type))
        return nil
    end
    local r = recipe.body and recipe.body.rot
    return { type = baseType, hostSeed = saved.hostSeed, archetype = saved.archetype,
        rotation = r and Quat.Create(r[1], r[2], r[3], r[4]) or nil }
end

-- A station: its hull from its seed, kind and owner's style; its economy from its saved components. An
-- asteroid base (`base`: its type and its rock) is built into its rock again; a station saved before
-- bases were (a recipe of version 1) is none.
SaveArchetypes.define("spawner.station", {
    version = 2,
    save = function(entity, ctx)
        local entry = entryOf(spawner().stations, entity, ctx)
        local handle = entry and entry.handle
        return {
            kind = entry and entry.kind, seed = handle and handle.seed, factionType = factionTypeOf(entity),
            name = entry and entry.name or nameOf(entity), body = SavedBody.capture(entity), base = baseOf(entity),
        }
    end,
    build = function(recipe, ctx)
        local s = spawner()
        local kind = SaveContent.resolve("stationKind", recipe.kind)
        if not StationEconomies[kind] then
            ctx:missingContent("stationKind", tostring(recipe.kind))
            return nil
        end
        local style = HullStyles.forFactionType(recipe.factionType)
        local baseSpec = baseSpecOf(recipe, ctx)
        local handle
        if baseSpec then
            local spec = { kind = kind, position = SavedBody.position(recipe.body), base = baseSpec }
            handle = s:buildBase(spec, recipe.seed, style)
            local built = handle.root:get(ConstructComponents.AsteroidBase)
            -- Ships docked in its cave load free in its berths: they are moved out once the world is in place.
            built.freeTrapped = true
            if recipe.base.fingerprint and built.fingerprint ~= recipe.base.fingerprint then
                Log.Info("Save: asteroid base %s's rock was built anew (%s, saved %s)", tostring(recipe.name),
                    tostring(built.fingerprint), tostring(recipe.base.fingerprint))
            end
        else
            handle = s.constructs:createStation({
                seed = recipe.seed,
                config = { position = SavedBody.position(recipe.body),
                    scale = ScaleConfig:toGameUnits(s:stationRadiusM(kind, recipe.seed), "starSystem"),
                    isKinematic = true, generation = HullStyles.stationGenerationOf(style, kind) },
            })
        end
        SavedBody.apply(handle.root, recipe.body, true)
        s.stations[#s.stations + 1] = { entity = handle.root, handle = handle, name = recipe.name, kind = kind }
        s:announce(handle.root, recipe.name, "station")
        return handle.root
    end,
    finish = function(station, recipe)
        -- Its drones and turrets, for its owner's team, known once its components are loaded.
        local entry = entryOf(spawner().stations, station)
        local ownership = entry and station:get(Economy.Ownership)
        local owner = ownership and ownership:getOwner()
        if not owner then return end
        entry.battery = spawner():defendStation(entry.handle, { seed = recipe.seed, kind = entry.kind,
            style = HullStyles.forFactionType(recipe.factionType), name = recipe.name, owner = owner,
            radius = entry.handle.rigidBody:getBoundingRadius() })
    end,
})
-- v1 -> v2: `base` added; a station saved before bases is none.
SaveMigrations.register("archetype.spawner.station", 1, function(recipe) return recipe end)

-- A new station being built: its hull, from its seed, kind and owner's style; what it is built into and how far it
-- is are its saved components (`Modules/Construction/Save.lua`).
SaveArchetypes.define("spawner.site", {
    version = 1,
    save = function(entity, ctx)
        local entry = entryOf(spawner().sites, entity, ctx)
        return {
            kind = entry and entry.kind, seed = entry and entry.handle.seed, factionType = factionTypeOf(entity),
            name = entry and entry.name or nameOf(entity), body = SavedBody.capture(entity),
        }
    end,
    build = function(recipe, ctx)
        local s = spawner()
        local kind = SaveContent.resolve("stationKind", recipe.kind)
        if not StationEconomies[kind] then
            ctx:missingContent("stationKind", tostring(recipe.kind))
            return nil
        end
        local handle = s:buildStationHull({ kind = kind, position = SavedBody.position(recipe.body) }, recipe.seed,
            HullStyles.forFactionType(recipe.factionType))
        SavedBody.apply(handle.root, recipe.body, true)
        s.sites[#s.sites + 1] = { entity = handle.root, handle = handle, name = recipe.name, kind = kind }
        s:announce(handle.root, recipe.name, "site")
        return handle.root
    end,
    finish = function(site) require("Modules.Construction").Managers.Depots.setDocks(site) end,
})

-- The depot beside a new station's site: its hull, from its seed and owner's style; which site it serves and whether
-- it is open are its saved component.
SaveArchetypes.define("spawner.depot", {
    version = 1,
    save = function(entity, ctx)
        local entry = entryOf(spawner().depots, entity, ctx)
        return {
            seed = entry and entry.handle.seed, factionType = factionTypeOf(entity),
            name = entry and entry.name or nameOf(entity), body = SavedBody.capture(entity),
        }
    end,
    build = function(recipe)
        -- One that was destroyed: its hulk isn't kept.
        if not recipe.seed then return nil end
        local s, r = spawner(), recipe.body and recipe.body.rot
        local handle = s:buildDepotHull({ position = SavedBody.position(recipe.body),
            rotation = r and Quat.Create(r[1], r[2], r[3], r[4]) or nil }, recipe.seed,
            HullStyles.forFactionType(recipe.factionType))
        SavedBody.apply(handle.root, recipe.body, true)
        s.depots[#s.depots + 1] = { entity = handle.root, handle = handle, name = recipe.name }
        s:announce(handle.root, recipe.name, "depot")
        return handle.root
    end,
    finish = function(depot)
        local Construction = require("Modules.Construction")
        if depot:get(Construction.Components.Depot) then Construction.Managers.Depots.tie(depot) end
    end,
})

---Gives a loaded ship the hull strength its kind has now, worn as much as it was saved: a ship of an older save is as
---strong as the next one built.
---@param ship Entity
---@param kind ShipKindDefinition|nil
local function followKind(ship, kind)
    local health = kind and kind.hullHealth and ship:get(CoreComponents.Health)
    if not health or health:getMaxHealth() == kind.hullHealth then return end
    local left = health:getCurrentHealth() / health:getMaxHealth()
    health:setMaxHealth(kind.hullHealth)
    health:setCurrentHealth(kind.hullHealth * left)
end

-- An AI ship: its hull from its kind, seed, owner's style and name (its loadout); its crew, hold,
-- agent and books from its saved components and the people it is crewed by. A ship that was
-- virtual (`DormantShipSystem`) goes back to sleep where it was.
SaveArchetypes.define("spawner.ship", {
    version = 1,
    save = function(entity, ctx)
        -- The ship the player flies is none of the spawner's: the player keeps its entry.
        local entry = entryOf(spawner().agents, entity, ctx)
            or require("Modules.Player.Managers.PlayerShipSwap"):flownEntry(entity)
        local body = SavedBody.capture(entity)
        local dormant = entity:get(require("Modules.Presence.Components").Dormant)
        if body and dormant and dormant.position then
            local p = dormant.position
            body.pos = { p.x, p.y, p.z }
        end
        -- A captured ship keeps the look it was built with (`SpawnerSystem:keepStyle`).
        local builtBy = entry and entry.builtBy
        if builtBy == nil then builtBy = factionTypeOf(entity) end
        return {
            kind = entry and entry.kind, name = entry and entry.name or nameOf(entity), seed = entry and entry.seed,
            factionType = builtBy or nil, captured = entry ~= nil and entry.builtBy ~= nil or nil,
            legacy = entry ~= nil and entry.generation == nil,
            body = body, dormant = dormant ~= nil,
        }
    end,
    build = function(recipe, ctx)
        local s = spawner()
        local kindName = SaveContent.resolve("shipKind", recipe.kind)
        local kind = ShipKinds[kindName]
        if not kind then
            ctx:missingContent("shipKind", tostring(recipe.kind))
            return nil
        end
        local hull = HullClasses:sizeOf(kindName)
        local generation = nil
        if not recipe.legacy then
            generation = HullStyles.generationOf(HullStyles.forFactionType(recipe.factionType), kind.style or kind.name)
        end
        local config = {
            hull = hull, position = SavedBody.position(recipe.body),
            isKinematic = false, flightProfile = Enums.FlightProfile[kind.flightProfile or "Solo"],
            sizeClass = kind.sizeClass, generation = generation, loadout = kind.name,
        }
        config.scale = s.scaleOf(config, recipe.seed)
        local handle, battery = s:constructHull(kind, config, recipe.seed, recipe.name, FactionManager.INDEPENDENT_TEAM)
        local ship = handle.root
        if not ship:get(ConstructComponents.TravelDrive) then ship:add(ConstructComponents.TravelDrive()) end
        if not ship:get(ConstructComponents.ControlInput) then ship:add(ConstructComponents.ControlInput()) end
        s:equip(ship, kind)
        if not ship:get(PhysicsComponents.GravityWell) then
            ship:add(PhysicsComponents.GravityWell(ConstructComponents.FlightProfile.ProfileOf(ship).linearDrag))
        end
        if kind.wormholeDrive then ship:add(Travel.WormholeDrive(kind.wormholeDrive == "slow")) end
        SavedBody.apply(ship, recipe.body)
        s.agents[#s.agents + 1] = { entity = ship, handle = handle, name = recipe.name, kind = kindName,
            battery = battery, seed = recipe.seed, generation = config.generation, hull = config.hull }
        if recipe.captured then s.agents[#s.agents].builtBy = recipe.factionType or false end
        s:announce(ship, recipe.name, "ship")
        return ship
    end,
    finish = function(ship, recipe)
        followKind(ship, ShipKinds[SaveContent.resolve("shipKind", recipe.kind)])
        local entry = entryOf(spawner().agents, ship)
        -- Its weapons fire for its owner's team, known once its components are loaded.
        if entry and entry.battery then
            local ownership = ship:get(Economy.Ownership)
            entry.battery.team = ownership and FactionManager:teamOf(ownership:getOwner())
                or FactionManager.INDEPENDENT_TEAM
        end
        if recipe.dormant then require("Modules.Presence").DormantShips:sleep(ship) end
    end,
})

local function refs(ctx, list)
    local out = {}
    for _, e in ipairs(list or {}) do
        local ref = ctx:refOf(e.id)
        if ref ~= nil then out[#out + 1] = ref end
    end
    return out
end

local function entities(ctx, list)
    local out = {}
    for _, ref in ipairs(list or {}) do
        local e = ctx:entityOf(ref)
        if e then out[#out + 1] = e end
    end
    return out
end

-- The ore fields, rebuilt before the entities load so the rocks' saved components overlay them.
SaveGame.section {
    id = "spawner.fields",
    version = 1,
    order = -50,
    save = function()
        local s = spawner()
        if not s:isAttached() then return nil end
        local fields = {}
        for i, f in ipairs(s.fields) do
            local copy = {}
            for k, v in pairs(f) do copy[k] = v end
            copy.item = SaveTypes.itemKey(f.item)
            fields[i] = copy
        end
        return { fields = fields }
    end,
    load = function(data)
        local s = spawner()
        for _, f in ipairs(data.fields or {}) do
            local itemId = SaveTypes.itemId(f.item)
            s:spawnOreField({
                centre = Position(f.centre[1], f.centre[2], f.centre[3]), halfExtent = f.halfExtent, count = f.count,
                minRadius = f.minRadius, maxRadius = f.maxRadius, gap = f.gap, quantity = f.quantity,
                regrowPerSecond = f.regrowPerSecond, seed = f.seed, name = f.name, legend = f.legend,
                item = itemId and Items:getDefinition(itemId) or nil, keepOut = f.keepOut, lane = f.lane,
            })
        end
    end,
}

-- The dense fields of rocks, laid out again from their specs. A save without the section has none.
SaveGame.section {
    id = "spawner.denseFields",
    version = 1,
    order = -50,
    optional = true,
    save = function()
        local s = spawner()
        if not s:isAttached() or #s.denseFields == 0 then return nil end
        local fields = {}
        for i, f in ipairs(s.denseFields) do fields[i] = f.spec end
        return { fields = fields }
    end,
    load = function(data)
        for _, spec in ipairs(data.fields or {}) do spawner():spawnDenseField(spec) end
    end,
}

-- The spawner's books: its factions, the people it crewed ships with, its counters and designs.
-- Its stations and ships are rebuilt by their archetypes.
SaveGame.section {
    id = "spawner",
    version = 1,
    save = function(ctx)
        local s = spawner()
        if not s:isAttached() then return nil end
        local factions = {}
        for i, f in ipairs(s.factions) do
            factions[i] = { entity = ctx:refOf(f.entity.id), leader = ctx:refOf(f.leader.id),
                stations = refs(ctx, f.stations), history = f.history, defenseShare = f.defenseShare,
                visiting = f.visiting, warFooting = f.warFooting, warChestPaid = f.warChestPaid == true }
        end
        local designs = {}
        for key, seeds in pairs(s.designs) do
            local id, kind = key:match("^(%d+):(.*)$")
            local ref = id and ctx:refOf(tonumber(id))
            if ref ~= nil then designs[#designs + 1] = { leader = ref, kind = kind, seeds = seeds } end
        end
        table.sort(designs, function(a, b) return tostring(a.leader) .. a.kind < tostring(b.leader) .. b.kind end)
        local pending = {}
        for _, p in ipairs(s.pending) do
            local ref = ctx:refOf(p.entity.id)
            if ref ~= nil then
                pending[#pending + 1] = { entity = ref, kind = p.kind, name = p.name,
                    owner = p.owner and ctx:refOf(p.owner.id), awaitsOrders = p.awaitsOrders }
            end
        end
        return {
            factions = factions, people = refs(ctx, s.people), designs = designs, pending = pending,
            counts = s.counts, nextFleetAt = s.nextFleetAt,
        }
    end,
    load = function(data, ctx)
        local s = spawner()
        s.factions = {}
        for _, f in ipairs(data.factions or {}) do
            local entity, leader = ctx:entityOf(f.entity), ctx:entityOf(f.leader)
            if entity and leader then
                -- A save from before the war chest was saved has no `warChestPaid`: its factions were paid already.
                local paid = f.warChestPaid
                if paid == nil then paid = true end
                s.factions[#s.factions + 1] = { entity = entity, leader = leader, stations = entities(ctx, f.stations),
                    history = f.history, defenseShare = f.defenseShare, visiting = f.visiting,
                    warFooting = f.warFooting, warChestPaid = paid }
            end
        end
        s.people, s.known = entities(ctx, data.people), {}
        for _, p in ipairs(s.people) do s.known[p.id] = true end
        s.designs = {}
        for _, d in ipairs(data.designs or {}) do
            local id = ctx:idOf(d.leader)
            if id then s.designs[id .. ":" .. d.kind] = d.seeds end
        end
        s.pending = {}
        for _, p in ipairs(data.pending or {}) do
            local entity = ctx:entityOf(p.entity)
            if entity then
                s.pending[#s.pending + 1] = { entity = entity, kind = p.kind, name = p.name,
                    owner = p.owner and ctx:entityOf(p.owner), awaitsOrders = p.awaitsOrders }
            end
        end
        s.counts = data.counts or {}
        s.nextFleetAt = data.nextFleetAt
    end,
}

SaveGame.rng("spawner", function() return spawner().rng end)

return true

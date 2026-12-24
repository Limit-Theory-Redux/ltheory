local Hulls = require("Shared.Registries.Hulls")
local Fittings = require("Shared.Registries.Fittings")
local WeaponMountSizing = require("Shared.Helpers.WeaponMountSizing")
local HullSizeClass = require("Shared.Helpers.HullSizeClass")
local ConstructComponents = require("Modules.Constructs.Components")
local ShipFittingSystem = require("Modules.Constructs.Systems.ShipFittingSystem")

--- The ships the player owns, and which one is being flown.
---
--- A fit belongs to a **ship**, not to the player: take a different ship out
--- and you get that ship's guns and modules, not the ones you had on the last
--- one. So a Compact fitted for mining and a Compact fitted to fight are two
--- ships, kept apart, and swapping between them costs nothing but the walk
--- across the hangar.
---
--- A hull is an item until it is **commissioned**: taking one out of a
--- station's hangar spends the item and makes a ship with an empty fit, which
--- is the player's from then on. The other way round, **decommissioning** an
--- empty ship puts the bare hull back as an item to sell; a ship with
--- anything still in it cannot be decommissioned, so nothing is ever sold out
--- from under its own modules.
---
--- A ship that is not being flown is **parked** at the station it was left
--- at, with its fittings in it, and can be flown, stripped or decommissioned
--- from that station's refit screen and nowhere else.
---
--- The ship entity is destroyed and rebuilt on undocking, on a jump and on a
--- respawn, so none of this can live on it: like the hold (`PlayerCargo`) and
--- the credits (`PlayerWallet`), the fleet outlives the entity. `record`
--- writes an entity's fit into the ship it is, and `restore` writes a ship's
--- fit onto a freshly built entity.
---
--- Ids are sequential and permanent: a saved game records which ship is being
--- flown and what is in each one.
---@class (exact) PlayerFleet
---@field ships table<integer, PlayerShip>
---@field presets table<integer, FittingPreset[]>
---@field nextId integer the id the next commissioned ship gets
---@field activeId integer|nil the ship being flown
---@field hullOf fun(ship: PlayerShip|nil): HullDefinition|nil
---@field traitOf fun(ship: PlayerShip|nil): FittingDefinition|nil
---@field fittingCount fun(ship: PlayerShip|LoadoutComponent|nil): integer
---@field fittingIds fun(ship: PlayerShip|LoadoutComponent|nil): integer[]
---@field recordMountSizes fun(ship: PlayerShip, entity: Entity)
---@field describe fun(ship: PlayerShip|nil): string
---@field classLine fun(ship: PlayerShip|nil): string
local PlayerFleet = {
    ---@type table<integer, PlayerShip>
    ships = {},
    ---@type integer the id the next commissioned ship gets
    nextId = 1,
    ---@type integer|nil the ship being flown
    activeId = nil,
}

---@class (exact) PlayerShip
---@field id integer
---@field hullId integer
---@field name string what the refit screen calls it: its hull's name
---@field mountSizes table<string, string>|nil mount id -> its size class, from the built ship
---@field stationKey string|nil where it is parked (nil while it is flown)
---@field weapons table<string, integer> mount id -> fitting id
---@field modules table<integer, integer> slot -> fitting id
---@field auxiliaries table<integer, integer>|nil auxiliary slot -> fitting id
---@field keystones table<integer, integer>|nil keystone slot -> fitting id
---@field pendingWeapons table<string, integer>|nil
---@field lastStandSpent boolean|nil its Deathless Bulkhead has gone since it last docked
---@field baysEmpty integer|nil fighters its bays have lost since it last docked
---@field role integer|nil which of its hull's traits it runs, when there is a choice
---@field actionBar table<integer, string>|nil the ability bar: key -> ref (ActionBar)

------------------------------------------------------------------------------
-- The fleet
------------------------------------------------------------------------------

--- A new game: one ship, in the starting hull, with nothing in it.
---@param hullName string|nil the hull to start in (default the Harpy)
---@return PlayerShip|nil
function PlayerFleet:reset(hullName)
    self.ships = {}
    self.presets = {}
    self.nextId = 1
    self.activeId = nil
    local hull = (hullName and Hulls:getByName(hullName)) or Hulls:getByName("Harpy")
    if not hull then return nil end
    local ship = self:commission(hull, nil)
    self.activeId = ship and ship.id or nil
    return ship
end

--- Make a ship of a hull. The caller spends the hull item.
---@param hull HullDefinition
---@param stationKey string|nil where it stands
---@return PlayerShip|nil
function PlayerFleet:commission(hull, stationKey)
    if not hull then return nil end
    local id = self.nextId
    self.nextId = id + 1
    local ship = {
        id = id,
        hullId = hull.id,
        name = hull.displayName,
        stationKey = stationKey,
        weapons = {},
        modules = {},
        auxiliaries = {},
        keystones = {},
    }
    self.ships[id] = ship
    return ship
end

--- The ship being flown.
---@return PlayerShip|nil
function PlayerFleet:active()
    return self.activeId and self.ships[self.activeId] or nil
end

---@param id integer
---@return PlayerShip|nil
function PlayerFleet:get(id)
    return self.ships[id]
end

--- The hull a ship is.
---@param ship PlayerShip|nil
---@return HullDefinition|nil
function PlayerFleet.hullOf(ship)
    return ship and Hulls:get(ship.hullId) or nil
end

--- What a ship's hull does by itself: the one it has, or the role it runs.
---@param ship PlayerShip|nil
---@return FittingDefinition|nil
function PlayerFleet.traitOf(ship)
    local hull = PlayerFleet.hullOf(ship)
    return ship and hull and hull.traits and (hull.traits[ship.role or 1] or hull.traits[1]) or nil
end

--- Every ship, by id.
---@return PlayerShip[]
function PlayerFleet:all()
    ---@type PlayerShip[]
    local list = {}
    for _, ship in pairs(self.ships) do list[#list + 1] = ship end
    table.sort(list, function(a, b) return a.id < b.id end)
    return list
end

--- The ships parked at a station, the one being flown aside.
---@param stationKey string|nil
---@return PlayerShip[]
function PlayerFleet:parkedAt(stationKey)
    ---@type PlayerShip[]
    local list = {}
    if not stationKey then return list end
    for _, ship in ipairs(self:all()) do
        if ship.id ~= self.activeId and ship.stationKey == stationKey then
            list[#list + 1] = ship
        end
    end
    return list
end

--- Leave the ship being flown at a station and take another of the player's.
--- The caller rebuilds the entity afterwards (`restore` puts the new ship's
--- fit on it).
---@param ship PlayerShip the ship to take
---@param stationKey string|nil the station both are at
---@return boolean switched, string|nil reason
function PlayerFleet:setActive(ship, stationKey)
    if not ship or not self.ships[ship.id] then return false, "no such ship" end
    if ship.id == self.activeId then return false, "you are flying it" end
    if stationKey and ship.stationKey ~= stationKey then
        return false, "that ship is not at this station"
    end
    local previous = self:active()
    if previous then previous.stationKey = stationKey end
    ship.stationKey = nil
    self.activeId = ship.id
    return true
end

--- Give the bare hull of an empty ship back as an item. A ship with anything
--- in its mounts or slots is refused: strip it first.
---@param ship PlayerShip
---@param store StockComponent|nil the station's hangar
---@return boolean done, string|nil reason
function PlayerFleet:decommission(ship, store)
    if not ship or not self.ships[ship.id] then return false, "no such ship" end
    if ship.id == self.activeId then return false, "you are flying it" end
    if self.fittingCount(ship) > 0 then
        return false, "it still has fittings in it: strip it first"
    end
    local hull = self.hullOf(ship)
    if not hull then return false, "unknown hull" end
    if not store then return false, "no hangar here" end
    if store:add(hull.itemId, 1) < 1 then return false, "no room in the hangar" end
    self.ships[ship.id] = nil
    return true
end

--- How many fittings a ship or loadout has in it.
---@param ship PlayerShip|LoadoutComponent|nil
---@return integer
function PlayerFleet.fittingCount(ship)
    if not ship then return 0 end
    local count = 0
    if ship.weapons then for _ in pairs(ship.weapons) do count = count + 1 end end
    if ship.modules then for _ in pairs(ship.modules) do count = count + 1 end end
    if ship.auxiliaries then for _ in pairs(ship.auxiliaries) do count = count + 1 end end
    if ship.keystones then for _ in pairs(ship.keystones) do count = count + 1 end end
    return count
end

--- Every fitting id currently installed across all four slot tables.
---@param ship PlayerShip|LoadoutComponent|nil
---@return integer[]
function PlayerFleet.fittingIds(ship)
    ---@type integer[]
    local ids = {}
    if not ship then return ids end
    if ship.weapons then for _, id in pairs(ship.weapons) do ids[#ids + 1] = id end end
    if ship.modules then for _, id in pairs(ship.modules) do ids[#ids + 1] = id end end
    if ship.auxiliaries then for _, id in pairs(ship.auxiliaries) do ids[#ids + 1] = id end end
    if ship.keystones then for _, id in pairs(ship.keystones) do ids[#ids + 1] = id end end
    return ids
end

--- Take everything out of a ship and put it in a store. For the ship being
--- flown the entity is stripped too, so the change shows at once.
---@param ship PlayerShip
---@param store StockComponent|nil where the parts go
---@param entity Entity|nil the flown ship's entity, when this is that ship
---@return integer taken how many fittings came out
---@return string|nil reason
function PlayerFleet:strip(ship, store, entity)
    if not ship or not self.ships[ship.id] then return 0, "no such ship" end
    if not store then return 0, "no hangar here" end
    local taken = 0
    ---@param id integer
    local function hand(id)
        local def = Fittings:get(id)
        if not def then return end
        if store:add(def.itemId, 1) < 1 then return end
        taken = taken + 1
    end
    -- The entity first, so a part that will not fit in the hangar stays on
    -- the ship rather than vanishing from both
    ---@type { weapons: table<string, integer>, modules: table<integer, integer>, auxiliaries: table<integer, integer>, keystones: table<integer, integer> }
    local kept = { weapons = {}, modules = {}, auxiliaries = {}, keystones = {} }
    for mountId, id in pairs(ship.weapons or {}) do
        local before = taken
        hand(id)
        if taken == before then kept.weapons[mountId] = id end
    end
    for slot, id in pairs(ship.modules or {}) do
        local before = taken
        hand(id)
        if taken == before then kept.modules[slot] = id end
    end
    for slot, id in pairs(ship.auxiliaries or {}) do
        local before = taken
        hand(id)
        if taken == before then kept.auxiliaries[slot] = id end
    end
    for slot, id in pairs(ship.keystones or {}) do
        local before = taken
        hand(id)
        if taken == before then kept.keystones[slot] = id end
    end
    ship.weapons, ship.modules = kept.weapons, kept.modules
    ship.auxiliaries, ship.keystones = kept.auxiliaries, kept.keystones
    if entity and entity:isValid() and ship.id == self.activeId then
        local loadout = entity:get(ConstructComponents.Loadout)
        if loadout then
            loadout.weapons, loadout.modules = {}, {}
            loadout.auxiliaries, loadout.keystones = {}, {}
            for mountId, id in pairs(ship.weapons) do loadout.weapons[mountId] = id end
            for slot, id in pairs(ship.modules) do loadout.modules[slot] = id end
            for slot, id in pairs(ship.auxiliaries) do loadout.auxiliaries[slot] = id end
            for slot, id in pairs(ship.keystones) do loadout.keystones[slot] = id end
            loadout:markDirty()
            ShipFittingSystem:apply(entity)
        end
    end
    if taken == 0 then return 0, "there was nothing in it, or no room in storage" end
    return taken
end

------------------------------------------------------------------------------
-- The ship being flown, and its entity
------------------------------------------------------------------------------

--- Give the active ship a fitting without buying it (what a new game's ship
--- comes with). Returns false when there is nowhere to put it.
---@param def FittingDefinition
---@param slot integer|nil for a module; the first free slot otherwise
---@return boolean
function PlayerFleet:grantModule(def, slot)
    local ship = self:active()
    local hull = self.hullOf(ship)
    if not ship or not hull or not def or def:isWeapon() then return false end
    if not slot then
        for candidate = 1, hull.moduleSlots do
            if not ship.modules[candidate] then
                slot = candidate
                break
            end
        end
    end
    if not slot or slot < 1 or slot > hull.moduleSlots then return false end
    ship.modules[slot] = def.id
    return true
end

--- Give the flown ship a weapon (a new game's starting gun). Its mounts are
--- only known once the ship is built, so the gun waits on the ship and goes
--- in the first free mount that takes it, smallest first (`restore`).
---@param def FittingDefinition a weapon
---@return boolean
function PlayerFleet:grantWeapon(def)
    local ship = self:active()
    if not ship or not def or not def:isWeapon() then return false end
    ship.pendingWeapons = ship.pendingWeapons or {}
    table.insert(ship.pendingWeapons, def.id)
    return true
end

--- Note what the flown entity is fitted with, so the ship keeps it.
---@param entity Entity|nil
function PlayerFleet:record(entity)
    local ship = self:active()
    local loadout = entity and entity:isValid() and entity:get(ConstructComponents.Loadout)
    if not ship or not loadout or not entity then return end
    ship.weapons = {}
    for mountId, id in pairs(loadout.weapons) do ship.weapons[mountId] = id end
    ship.modules = {}
    for slot, id in pairs(loadout.modules) do ship.modules[slot] = id end
    ship.auxiliaries = {}
    for slot, id in pairs(loadout.auxiliaries or {}) do ship.auxiliaries[slot] = id end
    ship.keystones = {}
    for slot, id in pairs(loadout.keystones or {}) do ship.keystones[slot] = id end
    PlayerFleet.recordMountSizes(ship, entity)
end

--- Keep each mount's size on the record, so a parked ship's fit can be
--- counted by mount size without its entity.
---@param ship PlayerShip
---@param entity Entity
function PlayerFleet.recordMountSizes(ship, entity)
    ship.mountSizes = {}
    for _, mount in ipairs(ShipFittingSystem:mounts(entity)) do
        if mount.mountId and mount.sizeClass then
            ship.mountSizes[mount.mountId] = tostring(mount.sizeClass):upper()
        end
    end
end

--- Put the active ship's fit onto an entity that has just been built, and
--- work the stats out. Anything the hull has no room for is handed back --
--- which should not happen, since a fit is made on the hull it is for, but a
--- changed hull definition should not swallow a module.
---@param entity Entity
---@param turrets WeaponMount[] the builder's turret records
---@param spare StockComponent|nil where fittings with nowhere to go are put
---@return integer returned how many were handed back
---@return integer lost how many of those `spare` had no room for
function PlayerFleet:restore(entity, turrets, spare)
    if not entity then return 0, 0 end
    local ship = self:active()
    local hull = self.hullOf(ship)
    local moduleSlots = hull and hull.moduleSlots or 0
    local auxiliarySlots = hull and hull.auxiliarySlots or 0
    local keystoneSlots = hull and hull.keystoneSlots or 0
    local loadout = entity:get(ConstructComponents.Loadout)
    if not loadout then
        loadout = entity:add(ConstructComponents.Loadout(moduleSlots, auxiliarySlots, keystoneSlots))
    end
    if not loadout then return 0, 0 end
    loadout.flownByPlayer = true
    loadout:setModuleSlots(moduleSlots)
    loadout:setAuxiliarySlots(auxiliarySlots)
    loadout:setKeystoneSlots(keystoneSlots)
    -- What size of module the hull takes (S, M, L, C)
    loadout.hullClass = hull and hull.class or nil
    loadout.trait = PlayerFleet.traitOf(ship)
    local targetable = entity:get(ConstructComponents.Targetable)
    if targetable then
        targetable:setSizeClass(HullSizeClass.forHull(hull))
    end
    ShipFittingSystem:setMounts(entity, turrets)
    if ship then PlayerFleet.recordMountSizes(ship, entity) end
    if not ship then
        ShipFittingSystem:apply(entity)
        return 0, 0
    end

    local returned, lost = 0, 0
    ---@param def FittingDefinition
    local function handBack(def)
        returned = returned + 1
        if not spare or spare:add(def.itemId, 1) < 1 then lost = lost + 1 end
    end

    ---@type table<string, { mountId: string, sizeClass: string|nil, turret: TurretComponent, entity: Entity|nil, body: RigidBody|nil, minimumTurretScale: number|nil }>
    local mounts = {}
    for _, mount in ipairs(ShipFittingSystem:mounts(entity)) do
        mounts[mount.mountId] = mount
    end
    for mountId, id in pairs(ship.weapons or {}) do
        local def = Fittings:get(id)
        local mount = mounts[mountId]
        local fitsSize = mount and def
            and (not mount.sizeClass or not def.sizeClass
                or (WeaponMountSizing:isValid(mount.sizeClass)
                    and WeaponMountSizing:isValid(def.sizeClass)
                    and WeaponMountSizing:fits(mount.sizeClass, def.sizeClass)))
        if def and mount and fitsSize and ShipFittingSystem:weaponFits(def, mount.sizeClass) then
            loadout:setWeapon(mountId, def)
        elseif def then
            handBack(def)
        end
    end
    -- A starting gun: in the smallest free mount that takes it
    if ship.pendingWeapons then
        local ordered = ShipFittingSystem:mounts(entity)
        local order = { s = 1, m = 2, l = 3, c = 4 }
        table.sort(ordered, function(a, b)
            local sa, sb = order[a.sizeClass] or 9, order[b.sizeClass] or 9
            if sa ~= sb then return sa < sb end
            return a.mountId < b.mountId
        end)
        for _, id in ipairs(ship.pendingWeapons) do
            local def = Fittings:get(id)
            local placed = false
            for _, mount in ipairs(ordered) do
                local fitsSize = def
                    and (not mount.sizeClass or not def.sizeClass
                        or (WeaponMountSizing:isValid(mount.sizeClass)
                            and WeaponMountSizing:isValid(def.sizeClass)
                            and WeaponMountSizing:fits(mount.sizeClass, def.sizeClass)))
                if def and not loadout:getWeapon(mount.mountId) and fitsSize
                    and ShipFittingSystem:weaponFits(def, mount.sizeClass) then
                    loadout:setWeapon(mount.mountId, def)
                    placed = true
                    break
                end
            end
            if def and not placed then handBack(def) end
        end
        ship.pendingWeapons = nil
    end
    for slot, id in pairs(ship.modules or {}) do
        local def = Fittings:get(id)
        if def and slot <= moduleSlots and ShipFittingSystem:moduleFits(def, loadout.hullClass) then
            loadout:setModule(slot, def)
        elseif def then
            handBack(def)
        end
    end
    for slot, id in pairs(ship.auxiliaries or {}) do
        local def = Fittings:get(id)
        if def and slot <= auxiliarySlots and ShipFittingSystem:auxiliaryFits(def, loadout.hullClass) then
            loadout:setAuxiliary(slot, def)
        elseif def then
            handBack(def)
        end
    end
    for slot, id in pairs(ship.keystones or {}) do
        local def = Fittings:get(id)
        if def and slot <= keystoneSlots and ShipFittingSystem:keystoneFits(def, loadout.hullClass) then
            loadout:setKeystone(slot, def)
        elseif def then
            handBack(def)
        end
    end

    ShipFittingSystem:apply(entity)
    self:record(entity)
    return returned, lost
end

------------------------------------------------------------------------------
-- What the screens show
------------------------------------------------------------------------------

--- The stats the active ship's hull starts from, for the ship builder.
---@return GunshipStats
function PlayerFleet:stats()
    local hull = self.hullOf(self:active())
    if not hull then return { maxHealth = 700, maxShield = 160, shieldRegen = 6 } end
    local stats = hull.stats
    return {
        maxHealth = stats.maxHealth,
        maxShield = stats.maxShield,
        shieldRegen = stats.shieldRegen,
        armor = stats.armor or 0,
    }
end

--- How big the active ship's hull is.
---@param fallback number
---@return number
function PlayerFleet:scale(fallback)
    local hull = self.hullOf(self:active())
    return hull and hull.scale or fallback
end

--- How many module slots the active ship has.
---@return integer
function PlayerFleet:moduleSlots()
    local hull = self.hullOf(self:active())
    return hull and hull.moduleSlots or 0
end

local MOUNT_SIZES = { "S", "M", "L", "C" }

--- A ship's fit, fitted (slots) by mount size and modules, from the record
--- (so a parked ship can be described without an entity):
--- "S Mounts: 1 (2)  ·  M Mounts: 2 (2)  ·  Modules: 0 (3)".
---@param ship PlayerShip|nil
---@return string
function PlayerFleet.describe(ship)
    if not ship then return "no ship" end
    local hull = PlayerFleet.hullOf(ship)
    ---@type table<string, integer>
    local slots = {}
    ---@type table<string, integer>
    local fitted = {}
    if hull and hull.sockets then
        for _, socket in ipairs(hull.sockets) do
            local size = tostring(socket.mountSizeClass):upper()
            slots[size] = (slots[size] or 0) + Hulls.mountsOf(socket)
        end
    end
    for mountId in pairs(ship.weapons or {}) do
        local size = ship.mountSizes and ship.mountSizes[mountId]
        if size then fitted[size] = (fitted[size] or 0) + 1 end
    end
    ---@type string[]
    local parts = {}
    for _, size in ipairs(MOUNT_SIZES) do
        if slots[size] then
            parts[#parts + 1] = string.format("%s Mounts: %d (%d)", size, fitted[size] or 0, slots[size])
        end
    end
    local modules, aux, key = 0, 0, 0
    for _ in pairs(ship.modules or {}) do modules = modules + 1 end
    for _ in pairs(ship.auxiliaries or {}) do aux = aux + 1 end
    for _ in pairs(ship.keystones or {}) do key = key + 1 end
    parts[#parts + 1] = string.format("Modules: %d (%d)", modules, hull and hull.moduleSlots or 0)
    if hull and (hull.auxiliarySlots or 0) > 0 then
        parts[#parts + 1] = string.format("A: %d (%d)", aux, hull.auxiliarySlots)
    end
    if hull and (hull.keystoneSlots or 0) > 0 then
        parts[#parts + 1] = string.format("K: %d (%d)", key, hull.keystoneSlots)
    end
    return table.concat(parts, "  ·  ")
end

--- A ship's size class, for the line under its name: "Class S".
---@param ship PlayerShip|nil
---@return string
function PlayerFleet.classLine(ship)
    local hull = PlayerFleet.hullOf(ship)
    return string.format("Class %s", hull and hull.class or "?")
end

------------------------------------------------------------------------------
-- Named per-hull fitting presets
------------------------------------------------------------------------------

---@class (exact) FittingPreset
---@field name string
---@field hullId integer
---@field weapons table<string, integer>
---@field modules table<integer, integer>
---@field auxiliaries table<integer, integer>
---@field keystones table<integer, integer>

--- Named fitting presets grouped by hullId.
---@type table<integer, FittingPreset[]>
PlayerFleet.presets = {}

---@param hullId integer|nil
---@return FittingPreset[]
function PlayerFleet:presetsFor(hullId)
    if not hullId then return {} end
    return self.presets[hullId] or {}
end

--- Save the active ship's current fit as a named preset for its hull.
---@param entity Entity|nil
---@param name string
---@return boolean ok, string|nil reason
function PlayerFleet:savePreset(entity, name)
    local matched = tostring(name or ""):match("^%s*(.-)%s*$")
    local trimmed = matched and tostring(matched) or ""
    if trimmed == "" then return false, "enter a fitting name first" end
    local ship = self:active()
    if not ship then return false, "no active ship" end
    if entity and entity:isValid() then self:record(entity) end

    ---@type FittingPreset
    local preset = {
        name = trimmed,
        hullId = ship.hullId,
        weapons = ship.weapons and table.copy(ship.weapons) or {},
        modules = ship.modules and table.copy(ship.modules) or {},
        auxiliaries = ship.auxiliaries and table.copy(ship.auxiliaries) or {},
        keystones = ship.keystones and table.copy(ship.keystones) or {},
    }
    local list = self.presets[ship.hullId]
    if not list then
        list = {}
        self.presets[ship.hullId] = list
    end
    local lower = trimmed:lower()
    for i, existing in ipairs(list) do
        if existing.name:lower() == lower then
            list[i] = preset
            return true
        end
    end
    list[#list + 1] = preset
    return true
end

--- Remove a named preset for a hull.
---@param hullId integer
---@param name string
---@return boolean
function PlayerFleet:deletePreset(hullId, name)
    local list = self.presets[hullId]
    if not list then return false end
    local lower = tostring(name or ""):lower()
    for i, p in ipairs(list) do
        if p.name:lower() == lower then
            table.remove(list, i)
            return true
        end
    end
    return false
end

--- Load a saved preset onto the active ship using parts from `hangar`.
--- Strips current fittings back into `hangar` first, then fits every part
--- available in storage and returns a list of any missing items.
---@param entity Entity|nil
---@param hangar StockComponent|nil
---@param preset FittingPreset
---@return boolean ok, integer fittedCount, string[] missingNames
function PlayerFleet:loadPreset(entity, hangar, preset)
    if not entity or not entity:isValid() or not hangar or not preset then
        return false, 0, {}
    end
    ShipFittingSystem:strip(entity, hangar)

    local fitted = 0
    local missing = {} ---@type string[]

    for mountId, id in pairs(preset.weapons or {}) do
        local def = Fittings:get(id)
        if def then
            local ok = ShipFittingSystem:fitWeapon(entity, hangar, mountId, def)
            if ok then fitted = fitted + 1 else missing[#missing + 1] = def.displayName end
        end
    end
    for slot, id in pairs(preset.modules or {}) do
        local def = Fittings:get(id)
        if def then
            local ok = ShipFittingSystem:fitModule(entity, hangar, math.floor(tonumber(slot) or slot), def)
            if ok then fitted = fitted + 1 else missing[#missing + 1] = def.displayName end
        end
    end
    for slot, id in pairs(preset.auxiliaries or {}) do
        local def = Fittings:get(id)
        if def then
            local ok = ShipFittingSystem:fitAuxiliary(entity, hangar, math.floor(tonumber(slot) or slot), def)
            if ok then fitted = fitted + 1 else missing[#missing + 1] = def.displayName end
        end
    end
    for slot, id in pairs(preset.keystones or {}) do
        local def = Fittings:get(id)
        if def then
            local ok = ShipFittingSystem:fitKeystone(entity, hangar, math.floor(tonumber(slot) or slot), def)
            if ok then fitted = fitted + 1 else missing[#missing + 1] = def.displayName end
        end
    end

    self:record(entity)
    return true, fitted, missing
end

return PlayerFleet

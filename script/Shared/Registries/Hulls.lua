local Copy = require("Shared.Copy")

--- The hulls the player can fly (`Shared/Definitions/HullDefs.lua`): by id,
--- by name, and by the `Constructs` item that is the hull, which is how a
--- shipyard turns a hull in the hangar into something to fly.
---
--- Ids are permanent: a saved game records which hull is being flown.
---@class (exact) Hulls
---@field private byId table<integer, HullDefinition>
---@field private byName table<string, HullDefinition>
---@field private byItem table<integer, HullDefinition>
---@field private all HullDefinition[]
---@field mountsOf fun(socket: HullSocketSpec): integer
---@field mountCount fun(def: HullDefinition): integer
---@field describe fun(def: HullDefinition): string
local Hulls = {}
---@private
---@type table<integer, HullDefinition>
Hulls.byId = {}
---@private
---@type table<string, HullDefinition>
Hulls.byName = {}
---@private
---@type table<integer, HullDefinition>
Hulls.byItem = {}
---@private
---@type HullDefinition[]
Hulls.all = {}

---@class (exact) HullSocketSpec
---@field pairId string
---@field zone string
---@field surfaceBand string
---@field mountSizeClass string
---@field mountRole string
---@field z? number
---@field xFactor? number
---@field centre? boolean one mount on the centreline in place of a pair
---@field arc? number degrees it turns to either side of dead ahead (all the way round if not given)

--- A hull as `HullDefs.lua` writes it.
---@class (exact) HullSpec
---@field id integer
---@field name string the lookup key, the plain letters of the name
---@field displayName? string the name shown (the spec's `name` if not given)
---@field description string
---@field item ItemDefinition the hull itself, as a good
---@field moduleSlots integer
---@field auxiliarySlots? integer dedicated Auxiliary (A) slots (default 1)
---@field keystoneSlots? integer dedicated Capital Keystone (K) slots (Capital-only, default 1 on C, 0 otherwise)
---@field class string size class: "S", "M", "L" or "C" (what modules it takes)
---@field scale number how big the generated hull is
---@field stats { maxHealth: number, maxShield: number, shieldRegen: number, armor?: number }
---@field capacitor { maxCharge: number, chargeRate: number }
---@field sockets HullSocketSpec[] the mirrored weapon socket pairs the hull carries
---@field role? string specialization role label ("Mining Barge", "Bulk Freighter", etc.)
---@field cargoCapacity? integer base cargo hold capacity in tonnes (overrides default)
---@field bonuses? table<string, number> built-in role multipliers (miningRate, scanRange, warpSpool, etc.)
---@field lanceFrame? boolean the hull can anchor and power a Lunar Lance (tool kind "moon")
---@field planetFrame? boolean the hull can anchor and power a Planetary Lance (tool kind "planet")
---@field traits? FittingDefinition[] what the hull itself does; with more than one, the ship runs one at a time, chosen at a station

--- A registered hull.
---@class (exact) HullDefinition: HullSpec
---@field displayName string
---@field itemId integer
---@field auxiliarySlots integer
---@field keystoneSlots integer

--- Register a hull.
---@param def HullSpec
---@return HullDefinition
function Hulls:add(def)
    assert(type(def.id) == "number" and def.id > 0,
        "hull '" .. tostring(def.name) .. "' has no id: give it the next free one in HullDefs.lua")
    assert(not self.byId[def.id], "hull id " .. def.id .. " is used twice")
    assert(def.item, "hull '" .. tostring(def.name) .. "' names no item")
    assert(def.sockets and #def.sockets > 0,
        "hull '" .. tostring(def.name) .. "' has no weapon sockets")
    assert(({ S = true, M = true, L = true, C = true })[def.class],
        "hull '" .. tostring(def.name) .. "' needs a class: S, M, L or C")
    ---@type HullDefinition
    local hull = {
        id = def.id,
        name = (def.name:gsub("[^%w]", "")),
        displayName = def.displayName or def.name,
        description = def.description,
        item = def.item,
        itemId = def.item.id,
        moduleSlots = def.moduleSlots,
        auxiliarySlots = def.auxiliarySlots or (def.class == "C" and 2 or def.class == "L" and 2 or 1),
        keystoneSlots = def.class == "C" and (def.keystoneSlots or 1) or 0,
        class = def.class,
        scale = def.scale,
        stats = def.stats,
        capacitor = def.capacitor,
        sockets = def.sockets,
        role = def.role,
        cargoCapacity = def.cargoCapacity,
        bonuses = def.bonuses,
        lanceFrame = def.lanceFrame,
        planetFrame = def.planetFrame,
        traits = def.traits,
    }
    self.byId[hull.id] = hull
    self.byName[hull.name] = hull
    self.byItem[hull.itemId] = hull
    table.insert(self.all, hull)
    return hull
end

---@param id integer
---@return HullDefinition|nil
function Hulls:get(id)
    return self.byId[id]
end

---@param name string
---@return HullDefinition|nil
function Hulls:getByName(name)
    if type(name) ~= "string" then return nil end
    return self.byName[name] or self.byName[(name:gsub("[^%w]", ""))]
end

--- The hull an item is, if it is one.
---@param itemId integer
---@return HullDefinition|nil
function Hulls:forItem(itemId)
    return self.byItem[itemId]
end

---@return HullDefinition[] every hull, smallest first
function Hulls:getAll()
    return self.all
end

--- How many mounts a socket makes: a mirrored pair, or one on the centreline.
---@param socket HullSocketSpec
---@return integer
function Hulls.mountsOf(socket)
    return socket.centre and 1 or 2
end

--- How many mounts a hull has.
---@param def HullDefinition
---@return integer
function Hulls.mountCount(def)
    local count = 0
    for _, socket in ipairs(def.sockets) do count = count + Hulls.mountsOf(socket) end
    return count
end

--- A hull in one line, for a shipyard's list.
---@param def HullDefinition
---@return string
function Hulls.describe(def)
    ---@type table<string, integer>
    local sizes = {}
    for _, socket in ipairs(def.sockets) do
        local size = tostring(socket.mountSizeClass):upper()
        sizes[size] = (sizes[size] or 0) + Hulls.mountsOf(socket)
    end
    ---@type string[]
    local parts = {}
    for _, size in ipairs({ "C", "L", "M", "S" }) do
        if sizes[size] then parts[#parts + 1] = string.format("%d×%s", sizes[size], size) end
    end
    local extra = string.format(", %d A", def.auxiliarySlots or 0)
    if (def.keystoneSlots or 0) > 0 then extra = extra .. string.format(", %d K", def.keystoneSlots) end
    return string.format("%s-class  ·  %s mounts, %s%s, %d hull, %d shield",
        def.class or "?", table.concat(parts, " "), Copy.plural(def.moduleSlots, "module"), extra, def.stats.maxHealth, def.stats.maxShield)
end

setmetatable(Hulls, {
    __index = function(_, key)
        return Hulls.byName[key]
    end,
})

return Hulls

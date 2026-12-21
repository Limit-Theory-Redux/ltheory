-- Types --
require("Shared.Definitions.ItemDefs")
local Items = require("Shared.Registries.Items")
local Hulls = require("Shared.Registries.Hulls")
local Toml = require("Shared.Data.Toml")
local Fields = require("Shared.Data.Fields")

-- The hulls the player can fly come from res/data/hulls.toml.
-- Ids are permanent: a saved game records which hull is being flown.

local Weapon = Enums.Weapon
local Size = Weapon.MountSizeClass
local Pair = Weapon.MountPairId
local Zone = Weapon.MountZone
local Band = Weapon.MountSurfaceBand
local Role = Weapon.MountRole

local FIELDS = {
    "id", "name", "class", "role", "description", "item",
    "moduleSlots", "auxiliarySlots", "keystoneSlots", "cargoCapacity",
    "bonuses", "lanceFrame", "planetFrame", "scale",
    "stats", "capacitor", "sockets",
}

local file = Toml.load("hulls.toml")
if type(file.hull) ~= "table" or #file.hull == 0 then
    error("res/data/hulls.toml has no [[hull]] entries", 0)
end

---@generic T
---@param tbl table<string, T>
---@param key string
---@param label string
---@param f Fields
---@return T
local function needEnum(tbl, key, label, f)
    local val = tbl[key]
    if val == nil then
        f:fail("unknown %s '%s'", label, tostring(key))
    end
    return val
end

---@type table<integer, string>
local ids = {}
for _, entry in ipairs(file.hull --[[@as { sockets?: { pairId: string, zone: string, surfaceBand: string, mountSizeClass: string, mountRole: string, z?: number, xFactor?: number }[], auxiliarySlots?: number, keystoneSlots?: number, cargoCapacity?: number, bonuses?: table<string, number>, lanceFrame?: boolean, planetFrame?: boolean, stats?: table<string, number>, capacitor?: table<string, number> }[] ]]) do
    local f = Fields.of(entry, "hull", FIELDS)
    local id = f:id()
    f:unique(ids, id)
    local name = f:str("name")
    local itemName = f:str("item")
    local itemDef = Items:getByName(itemName)
    if not itemDef then
        f:fail("names no item '%s' (names are as in items.toml)", itemName)
    end
    ---@type table<string, TableVal>[]
    local sockets = {}
    for _, s in ipairs(entry.sockets or {}) do
        sockets[#sockets + 1] = {
            pairId = needEnum(Pair, s.pairId, "socket pairId", f),
            zone = needEnum(Zone, s.zone, "socket zone", f),
            surfaceBand = needEnum(Band, s.surfaceBand, "socket surfaceBand", f),
            mountSizeClass = needEnum(Size, s.mountSizeClass, "socket mountSizeClass", f),
            mountRole = needEnum(Role, s.mountRole, "socket mountRole", f),
            z = tonumber(s.z) or 0,
            xFactor = tonumber(s.xFactor) or 0.5,
        }
    end
    Hulls:add({
        id = math.floor(id),
        name = name,
        class = f:str("class"),
        role = f:optStr("role"),
        description = f:optStr("description") or "",
        item = assert(itemDef),
        moduleSlots = math.floor(f:num("moduleSlots", 0)),
        auxiliarySlots = entry.auxiliarySlots and math.floor(entry.auxiliarySlots) or nil,
        keystoneSlots = entry.keystoneSlots and math.floor(entry.keystoneSlots) or nil,
        cargoCapacity = entry.cargoCapacity and math.floor(entry.cargoCapacity) or nil,
        bonuses = entry.bonuses,
        lanceFrame = entry.lanceFrame == true or nil,
        planetFrame = entry.planetFrame == true or nil,
        scale = f:num("scale", 0.001),
        stats = entry.stats,
        capacitor = entry.capacitor,
        sockets = sockets,
    })
end

return Hulls

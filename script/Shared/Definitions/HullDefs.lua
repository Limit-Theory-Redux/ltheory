-- Types --
require("Shared.Definitions.ItemDefs")
local Items = require("Shared.Registries.Items")
local Hulls = require("Shared.Registries.Hulls")
local Toml = require("Shared.Data.Toml")
local Fields = require("Shared.Data.Fields")
local EffectFields = require("Shared.Data.EffectFields")
local FittingDefinition = require("Shared.Types.FittingDefinition")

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
    "stats", "capacitor", "sockets", "traits",
}
local TRAIT_FIELDS = { "name", "description", "effects", "ability" }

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
for _, f in ipairs(Fields.of(file, "hulls.toml"):subList("hull", "hull", FIELDS)) do
    local id = f:id()
    f:unique(ids, id)
    local name = f:str("name")
    local itemName = f:str("item")
    local itemDef = Items:getByName(itemName)
    if not itemDef then
        f:fail("names no item '%s' (names are as in items.toml)", itemName)
    end
    ---@type HullSocketSpec[]
    local sockets = {}
    for _, sf in ipairs(f:optSubList("sockets", "socket") or {}) do
        sockets[#sockets + 1] = {
            pairId = needEnum(Pair, sf:str("pairId"), "socket pairId", f),
            zone = needEnum(Zone, sf:str("zone"), "socket zone", f),
            surfaceBand = needEnum(Band, sf:str("surfaceBand"), "socket surfaceBand", f),
            mountSizeClass = needEnum(Size, sf:str("mountSizeClass"), "socket mountSizeClass", f),
            mountRole = needEnum(Role, sf:str("mountRole"), "socket mountRole", f),
            z = sf:optNum("z") or 0,
            xFactor = sf:optNum("xFactor") or 0.5,
            centre = sf:optBool("centre") or nil,
            arc = sf:optNum("arc"),
        }
    end
    -- What the hull itself does: a fitting that is part of it, in no slot
    ---@type FittingDefinition[]
    local traits = {}
    for _, tf in ipairs(f:optSubList("traits", "trait", TRAIT_FIELDS) or {}) do
        traits[#traits + 1] = FittingDefinition({
            id = 0,
            name = tf:str("name"),
            description = tf:str("description"),
            slot = FittingDefinition.Slot.Hull,
            itemName = itemName,
            effects = EffectFields.effects(tf),
            ability = EffectFields.ability(tf),
        })
        traits[#traits].itemId = itemDef and itemDef.id
    end
    local statsSub = f:sub("stats")
    local capSub = f:sub("capacitor")
    Hulls:add({
        id = math.floor(id),
        name = name,
        class = f:str("class"),
        role = f:optStr("role"),
        description = f:optStr("description") or "",
        item = assert(itemDef),
        moduleSlots = f:int("moduleSlots", 0),
        auxiliarySlots = f:optInt("auxiliarySlots"),
        keystoneSlots = f:optInt("keystoneSlots"),
        cargoCapacity = f:optInt("cargoCapacity"),
        bonuses = f:optNumMap("bonuses"),
        lanceFrame = f:optBool("lanceFrame") or nil,
        planetFrame = f:optBool("planetFrame") or nil,
        scale = f:num("scale", 0.001),
        stats = {
            maxHealth = statsSub:num("maxHealth"),
            maxShield = statsSub:num("maxShield"),
            shieldRegen = statsSub:num("shieldRegen"),
            armor = statsSub:optNum("armor"),
        },
        capacitor = {
            maxCharge = capSub:num("maxCharge"),
            chargeRate = capSub:num("chargeRate"),
        },
        sockets = sockets,
        traits = #traits > 0 and traits or nil,
    })
end

return Hulls

-- Types --
local ItemGroup = require("Shared.Types.ItemGroup")
local ItemDefinition = require("Shared.Types.ItemDefinition")
local Toml = require("Shared.Data.Toml")
local Fields = require("Shared.Data.Fields")

-- The items come from res/data/items.toml (its header explains every field).
-- This reads the file, checks every entry, and files the items in their
-- groups, in the order the file has them.
--
-- An id is the only part of an item that may end up in saved data, so it must
-- never change or be reused. The registry refuses a missing or duplicate id,
-- and so does this, with the line it is on.

local FIELDS = { "id", "name", "group", "mass", "volume", "price", "description" }

local file = Toml.load("items.toml")
local itemEntries = file.item
if type(itemEntries) ~= "table" or #itemEntries == 0 then
    error("res/data/items.toml has no [[item]] entries", 0)
end
---@cast itemEntries -TomlTable

---@type table<string, ItemDefinition[]>
local groups = {}
---@type string[]
local order = {}
---@type table<integer, string>
local ids = {}
---@type table<string, string>
local names = {}
for _, entry in ipairs(itemEntries) do
    if type(entry) ~= "table" then
        error("res/data/items.toml [[item]] entry is not a table", 0)
    end
    ---@cast entry -TomlArray
    local f = Fields.of(entry, "item", FIELDS)
    local id = f:id()
    f:unique(ids, id)
    local name = f:str("name")
    local key = name:gsub("[^%w]", "")
    if key == "" then f:fail("`name` needs letters or digits") end
    if names[key] then f:fail("has the same name as '%s' (names are compared by their letters)", names[key]) end
    names[key] = name
    local group = f:str("group")
    if not groups[group] then
        groups[group] = {}
        order[#order + 1] = group
    end
    local items = groups[group]
    local mass = f:num("mass", 0)
    items[#items + 1] = ItemDefinition {
        id = math.floor(id),
        name = assert(name),
        mass = mass,
        volume = f:optNum("volume", 0) or mass,
        startEquilibriumPrice = f:optNum("price", 0),
        description = f:optStr("description"),
    }
end

for _, group in ipairs(order) do
    ItemGroup { name = group, items = groups[group] }
end

-- Annotations, for the editor: the groups and items as code reaches them.
-- Kept by hand beside res/data/items.toml; the game does not read them.
---@class (exact) Items
---@field private itemCount integer
---@field private __index Items
---@field byName table<string, ItemDefinition>
---@field isWaste fun(item: ItemDefinition|nil): boolean
---@field Currency ItemsCurrency
---@field Data ItemsData
---@field Ore ItemsOre
---@field RawMaterials ItemsRawMaterials
---@field RefinedMaterials ItemsRefinedMaterials
---@field Gases ItemsGases
---@field Consumable ItemsConsumable
---@field Module ItemsModule
---@field Weapon ItemsWeapon
---@field ShipHull ItemsShipHull
---@field Constructs ItemsConstructs
---@field Waste ItemsWaste
---@field Freight ItemsFreight

---@class (exact) ItemsCurrency
---@field Credit ItemDefinition

---@class (exact) ItemsData
---@field VolatileCircuit ItemDefinition
---@field EncryptedFieldArray ItemDefinition
---@field QuantumEntangler ItemDefinition

---@class (exact) ItemsOre
---@field Iridite ItemDefinition
---@field Desoxene ItemDefinition
---@field Siderite ItemDefinition
---@field Pyrite ItemDefinition
---@field Bauxite ItemDefinition
---@field Beronite ItemDefinition
---@field Moralite ItemDefinition
---@field Chondrite ItemDefinition

---@class (exact) ItemsRawMaterials
---@field ProtonCondensate ItemDefinition
---@field NeutronFlux ItemDefinition
---@field XenonGas ItemDefinition
---@field FullereneVapor ItemDefinition
---@field HiggsCondensate ItemDefinition

---@class (exact) ItemsRefinedMaterials
---@field Iridium ItemDefinition
---@field Iron ItemDefinition
---@field Copper ItemDefinition
---@field Aluminum ItemDefinition
---@field Silver ItemDefinition
---@field Gold ItemDefinition
---@field Platinum ItemDefinition
---@field Steel ItemDefinition
---@field Micronite ItemDefinition
---@field Glassiron ItemDefinition
---@field PolymerComposite ItemDefinition
---@field Thorium ItemDefinition
---@field Silicon ItemDefinition
---@field Carbon ItemDefinition
---@field Beryllium ItemDefinition
---@field Lithium ItemDefinition
---@field Boron ItemDefinition
---@field Hydrocarbons ItemDefinition

---@class (exact) ItemsGases
---@field Hydrogen ItemDefinition
---@field Helium ItemDefinition
---@field Nitrogen ItemDefinition
---@field Oxygen ItemDefinition

---@class (exact) ItemsConsumable
---@field Biomass ItemDefinition
---@field Water ItemDefinition
---@field EnergyCell ItemDefinition

---@class (exact) ItemsModule
---@field FamiliarCore ItemDefinition
---@field RunedCore ItemDefinition
---@field OraclesEye ItemDefinition
---@field PulseDrive ItemDefinition
---@field RiftwingImpeller ItemDefinition
---@field LastLight ItemDefinition
---@field GravewroughtPlating ItemDefinition
---@field AegisCell ItemDefinition
---@field VaultPod ItemDefinition
---@field EmberwakeBurner ItemDefinition
---@field WingbeatThruster ItemDefinition
---@field ShieldProjector ItemDefinition
---@field LodestarScanner ItemDefinition
---@field TradewindDatalink ItemDefinition

---@class (exact) ItemsWeapon
---@field EmberRepeater ItemDefinition
---@field StarboltTurret ItemDefinition
---@field HornetLauncher ItemDefinition
---@field EmberBattery ItemDefinition
---@field SunspearArray ItemDefinition
---@field ThundershockCannon ItemDefinition
---@field HornetBattery ItemDefinition
---@field MiningLaserMkI ItemDefinition

---@class (exact) ItemsShipHull
---@field ImpHull ItemDefinition
---@field HarpyHull ItemDefinition
---@field GriffinHull ItemDefinition
---@field ManticoreHull ItemDefinition
---@field HydraHull ItemDefinition
---@field LeviathanHull ItemDefinition
---@field ScarabHull ItemDefinition
---@field BehemothHull ItemDefinition
---@field SphinxHull ItemDefinition
---@field TitanHull ItemDefinition
---@field PhoenixHull ItemDefinition
---@field WraithHull ItemDefinition
---@field BasiliskHull ItemDefinition
---@field MinotaurHull ItemDefinition
---@field BakunawaHull ItemDefinition
---@field JormungandrHull ItemDefinition
---@field WispHull ItemDefinition
---@field BansheeHull ItemDefinition
---@field GargoyleHull ItemDefinition
---@field GorgonHull ItemDefinition
---@field SelkieHull ItemDefinition
---@field ChimeraHull ItemDefinition
---@field RocHull ItemDefinition
---@field CyclopsHull ItemDefinition
---@field NidhoggHull ItemDefinition
---@field StarbaseFabricator ItemDefinition

---@class (exact) ItemsConstructs
---@field AssaultDrone ItemDefinition
---@field RefineryOutpostKit ItemDefinition
---@field ManufacturingOutpostKit ItemDefinition
---@field HideoutAnchorKit ItemDefinition

---@class (exact) ItemsWaste
---@field IndustrialWaste ItemDefinition
---@field RadioactiveResidue ItemDefinition
---@field AnodizedSlag ItemDefinition

---@class (exact) ItemsFreight
---@field SealedCargo ItemDefinition

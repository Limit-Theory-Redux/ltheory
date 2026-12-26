local Items = require("Shared.Registries.Items")

---The live items each good of the history's market (`CivMarketProcess.Goods`) stands for, where goods
---pass between the two: a convoy that brings one of them to a system the history runs adds to that
---good's stock there, and what it takes out of the stock is one of them.
---@type table<string, ItemDefinition[]>
return {
    ore = { Items.RawMaterials.SilicateOre, Items.RawMaterials.IronOre, Items.RawMaterials.CopperOre,
        Items.RawMaterials.AluminumOre, Items.RawMaterials.BerylliumOre, Items.RawMaterials.ThoriumOre },
    metals = { Items.RefinedMaterials.Iron, Items.RefinedMaterials.Copper, Items.RefinedMaterials.Aluminum,
        Items.RefinedMaterials.Silver, Items.RefinedMaterials.Gold, Items.RefinedMaterials.Platinum,
        Items.RefinedMaterials.Steel, Items.RefinedMaterials.Silicon, Items.RefinedMaterials.Glassiron,
        Items.RefinedMaterials.TransparentAluminum, Items.Intermediates.StructuralAlloy },
    fuel = { Items.Miscellaneous.EnergyCell, Items.Gases.Hydrogen, Items.Gases.Helium, Items.RefinedMaterials.Thorium,
        Items.Miscellaneous.RadioactiveIsotopes },
    food = { Items.Consumables.Biomass, Items.Consumables.WaterIce, Items.Consumables.LiquidWater,
        Items.Consumables.Rations, Items.Gases.Oxygen, Items.Gases.Nitrogen },
    goods = { Items.RefinedMaterials.Plastic, Items.Intermediates.Circuitry, Items.Data.DataCube, Items.Data.InfoWafer,
        Items.Data.InfolyticChip, Items.Equipment.ShipComputer, Items.Equipment.ShipSensor },
    arms = { Items.Equipment["ShipWeapon,PulseTurret"], Items.Equipment["ShipWeapon,BeamTurret"],
        Items.Equipment["ShipWeapon,LauncherTurret"] },
}

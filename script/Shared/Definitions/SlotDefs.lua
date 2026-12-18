---The slots on a hull and what fits them: the slot types, the slot type of each weapon mount role, and
---the rules for a hull's size class, internal slot count and slot sizes (`FitRules`). `FittingData`
---checks them. Every figure here is a starting value, to tune.
---Design: doc/script/fitting.md

---@class SlotTypeDefinition
---@field name string
---@field takes string[] Module types (`ModuleTypeDefs`) and weapon families (`Enums.Weapon.Family`)

---@class SlotRulesDefinition
---@field slotTypes table<string, SlotTypeDefinition>
---@field mountTypes table<string, string> Mount role (`Enums.Weapon.MountRole`) or `default` -> slot type
---@field sizeClass { baseLengthM: number }
---@field internal { reserved: table<string, string[]>, perSizeClass: integer, least: integer }
---@field slotSizes { bySizeClass: string[] }

---@type SlotRulesDefinition
local Slots = {
    -- What each slot type takes. A module fits a slot whose type takes its module type and whose size
    -- is its own or larger; a weapon fits a mount whose type takes its family. Ids are stable: saves and
    -- mods name them.
    slotTypes = {
        reactor = { name = "Reactor", takes = { "reactor" } },
        maneuvering = { name = "Maneuvering thrusters", takes = { "maneuvering-thrusters" } },
        internal = { name = "Internal", takes = {
            "shield-generator", "armor-plating", "capacitor", "sensor-array", "computer", "comms-relay",
            "cloak", "repair-module", "heat-sink", "cargo-pod", "drone-bay",
        } },
        engine = { name = "Engine", takes = { "engine" } },
        energy = { name = "Energy mount", takes = { "laser", "plasma" } },
        ballistic = { name = "Ballistic mount", takes = {} },
        missile = { name = "Missile mount", takes = { "missile" } },
    },

    -- A weapon mount's slot type, by the mount's role (`Enums.Weapon.MountRole`); `default` for the rest.
    mountTypes = { default = "energy", missile = "missile" },

    -- A hull's size class: 0 for a hull about `baseLengthM` long, one more for each doubling of its
    -- length (`max(0, round(log2(length / baseLengthM)))`).
    sizeClass = { baseLengthM = 20 },

    -- A hull's internal slots: one for each slot type `reserved` on its kind of hull, then `perSizeClass`
    -- internal slots for each size class, and at least `least` slots in all. A station keeps a reactor
    -- slot for its power, but has no maneuvering thrusters.
    internal = {
        reserved = { ship = { "reactor", "maneuvering" }, station = { "reactor" } },
        perSizeClass = 2,
        least = 3,
    },

    -- The size of a hull's engine and internal slots, by its size class from 0; the last for any larger.
    slotSizes = { bySizeClass = { "sm", "sm", "m", "m", "l", "l", "xl" } },
}

return Slots

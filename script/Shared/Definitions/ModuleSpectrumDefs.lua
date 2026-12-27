---What modules give off on the sensors' axis (`Modules.Sensors.Spectrum`), as `ModuleSpectra` makes their
---shapes: a hand-made base for each type of equipment, and how strong the detail on top of it is. Every
---figure here is a starting value, to tune.
---Design: doc/script/sensors.md

---@class ModuleSpectrumLump
---@field decade number Its middle, a power of ten
---@field width number Its standard deviation, in powers of ten
---@field share number The part of what the module gives off that lies in it

---@class ModuleSpectrumType
---@field particle string What it runs on, a key of `particles`: its lines
---@field hum number The middle of its hum at the low end, a power of ten
---@field lumps ModuleSpectrumLump[] What it gives off elsewhere; the hum has the rest

---@class ModuleSpectrumDefinition
---@field hum { decade: number, width: number }
---@field lines { every: integer, factor: number }
---@field maker { ripple: number, bins: integer, perRevision: number }
---@field instance number
---@field particles table<string, string>
---@field types table<string, ModuleSpectrumType>

---@type ModuleSpectrumDefinition
return {
    -- All powered equipment hums at the low end, within one stretch round this power of ten, so that the
    -- modules of a hull are heard together. A type's own hum has its middle a little to one side. Of a
    -- whole hull's power, about `share` is in that stretch.
    hum = { decade = 9, width = 0.3, share = 0.85 },

    -- A particle's lines: one bin in every so many, that much stronger.
    lines = { every = 8, factor = 1.8 },
    -- A maker's ripple: a wave through its modules of a type, up to this much up and down, with a
    -- crest or a trough every so many bins; it moves by so many bins for a whole revision.
    maker = { ripple = 0.25, bins = 4, perRevision = 10 },
    -- A module's own ripple: each bin up to this much up or down.
    instance = 0.06,

    -- What equipment runs on. Each has its lines at places of its own, the same in every module that
    -- uses it.
    particles = {
        axion = "Axion", graviton = "Graviton", muon = "Muon", positron = "Positron", tachyon = "Tachyon",
    },

    -- By module type (`ModuleTypeDefs`), and `production` for a station's production modules. A type without
    -- an entry gives nothing off. The lumps stay below 10^14, where light begins: a ship is seen by the
    -- light it reflects.
    types = {
        engine = { particle = "positron", hum = 8.8, lumps = {
            { decade = 6.6, width = 0.35, share = 0.08 }, { decade = 11.4, width = 0.3, share = 0.07 },
        } },
        ["maneuvering-thrusters"] = { particle = "positron", hum = 8.9, lumps = {
            { decade = 7.3, width = 0.3, share = 0.09 }, { decade = 11.8, width = 0.25, share = 0.06 },
        } },
        ["shield-generator"] = { particle = "graviton", hum = 9.2, lumps = {
            { decade = 4.4, width = 0.4, share = 0.1 }, { decade = 5.9, width = 0.3, share = 0.05 },
        } },
        capacitor = { particle = "muon", hum = 8.7, lumps = {
            { decade = 3.1, width = 0.35, share = 0.15 },
        } },
        ["sensor-array"] = { particle = "tachyon", hum = 9.3, lumps = {
            { decade = 10.6, width = 0.25, share = 0.15 },
        } },
        computer = { particle = "muon", hum = 9.4, lumps = {
            { decade = 7.7, width = 0.2, share = 0.07 }, { decade = 10.3, width = 0.2, share = 0.08 },
        } },
        ["comms-relay"] = { particle = "tachyon", hum = 9.1, lumps = {
            { decade = 7.9, width = 0.15, share = 0.15 },
        } },
        cloak = { particle = "graviton", hum = 9, lumps = {
            { decade = 2.4, width = 0.4, share = 0.1 }, { decade = 5.2, width = 0.3, share = 0.05 },
        } },
        ["repair-module"] = { particle = "axion", hum = 8.9, lumps = {
            { decade = 4.9, width = 0.35, share = 0.15 },
        } },
        ["drone-bay"] = { particle = "axion", hum = 9.1, lumps = {
            { decade = 3.7, width = 0.3, share = 0.08 }, { decade = 7.1, width = 0.3, share = 0.07 },
        } },
        ["mining-laser"] = { particle = "muon", hum = 9.2, lumps = {
            { decade = 12.1, width = 0.2, share = 0.15 },
        } },
        production = { particle = "axion", hum = 8.8, lumps = {
            { decade = 2, width = 0.45, share = 0.1 }, { decade = 6.2, width = 0.35, share = 0.05 },
        } },
    },
}

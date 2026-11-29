---The kinds of project (doc/script/projects.md): what is wanted, what the target holds, when it is
---done, and the ways (methods) to reach it, cheapest usable first. Projects are data: a new kind is
---an entry here, and its methods are planned by `ProjectMethods` under the same names.

---@class ProjectKindDefinition
---@field id string
---@field target string[] The fields a project of the kind is given (station, item, quantity...)
---@field done fun(target: table): table The condition that ends it done (`ProjectConditions`)
---@field methods string[] The ways to reach it, by `ProjectMethods` name

---@type table<string, ProjectKindDefinition>
local Kinds = {
    -- A station (or the owner's hold) holds `quantity` of `item`.
    Supply = {
        id = "Supply",
        target = { "station", "item", "quantity" },
        done = function(t) return { "StockAtLeast", station = t.station, item = t.item, n = t.quantity } end,
        methods = { "Haul" },
    },
    -- A ship of `hull` for `role` exists for the owner.
    BuildShip = {
        id = "BuildShip",
        target = { "role", "hull" },
        done = function(t) return { "ShipBuilt", owner = t.owner, role = t.role, since = t.since } end,
        methods = { "OrderAtShipyard" },
    },
    -- The owner has `count` ships of `role`.
    Fleet = {
        id = "Fleet",
        target = { "role", "count" },
        done = function(t) return { "ShipCount", owner = t.owner, role = t.role, n = t.count } end,
        methods = { "BuildEach" },
    },
}

---@class ProjectDefs
local ProjectDefs = { kinds = Kinds }

---Who may take a project's contracts.
ProjectDefs.Takers = {
    Own = "own",       -- the owner's ships only
    Allied = "allied", -- the owner's faction and those not hostile that it is friendly with
    Anyone = "anyone", -- any captain not hostile to the owner (the default)
}

---@param id string
---@return ProjectKindDefinition|nil
function ProjectDefs.get(id)
    return Kinds[id]
end

return ProjectDefs

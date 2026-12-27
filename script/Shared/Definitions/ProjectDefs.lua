---The kinds of project (doc/script/projects.md): what is wanted, what the target holds, when it is
---done, and the ways (methods) to reach it, cheapest usable first. Projects are data: a new kind is
---an entry here, and its methods are planned by `ProjectMethods` under the same names.

---@class ProjectKindDefinition
---@field id string
---@field target string[] The fields a project of the kind is given (station, item, quantity...)
---@field done fun(target: table): table The condition that ends it done (`ProjectConditions`)
---@field methods string[] The ways to reach it, by `ProjectMethods` name
---@field ownMethods string[]|nil Those that risk the owner's own ships: a cautious owner tries them after the others
---@field standing boolean|nil Never done by itself: it keeps its target (a fleet's size) until cancelled

---@type table<string, ProjectKindDefinition>
local Kinds = {
    -- A station (or the owner's hold) holds `quantity` of `item`; or `store` does, an entity that buys at the
    -- station's market (the extension being built at it, doc/script/construction.md).
    Supply = {
        id = "Supply",
        target = { "station", "item", "quantity" },
        done = function(t)
            return { "StockAtLeast", station = t.station, store = t.store, item = t.item, n = t.quantity }
        end,
        methods = { "Produce", "Mine", "Haul" },
        ownMethods = { "Produce", "Mine" },
    },
    -- The owner's station (`station`) holds `quantity` of `item` it gets in: as Supply, and, for an
    -- owner whose character allows it, by stealing the item off others' haulers (Steal).
    Acquire = {
        id = "Acquire",
        target = { "station", "item", "quantity" },
        done = function(t) return { "StockAtLeast", station = t.station, item = t.item, n = t.quantity } end,
        methods = { "Produce", "Mine", "Steal", "Haul" },
        ownMethods = { "Produce", "Mine", "Steal" },
    },
    -- A region (a point `x`, `y`, `z` and a `radius`) seen: someone has been there for the owner.
    Explore = {
        id = "Explore",
        target = { "x", "y", "z", "radius" },
        done = function(t) return { "Seen", target = t } end,
        methods = { "Scout" },
    },
    -- A ship for `role`, bought for the owner (its method ends it done when the ship is built): a hull
    -- ordered at a shipyard, or, when none is to be had soon, the shipyard's parts for one supplied.
    BuildShip = {
        id = "BuildShip",
        -- `homeGroup`: the group of the owner's home fleet it is for (`HomeFleetSystem`), if it is for one.
        target = { "role", "homeGroup" },
        done = function() return nil end,
        methods = { "OrderAtShipyard", "SupplyParts" },
    },
    -- The owner keeps `count` ships of `role` (standing: it orders a ship whenever it is short).
    Fleet = {
        id = "Fleet",
        target = { "role", "count" },
        done = function() return nil end,
        methods = { "BuildEach" },
        standing = true,
    },
    -- An area (a station, or a danger hotspot by `spot`) calm: its danger below `level` for `calmS`.
    Secure = {
        id = "Secure",
        target = { "station", "spot", "level", "calmS" },
        done = function(t) return { "Calm", station = t.station, spot = t.spot, level = t.level, forS = t.calmS } end,
        methods = { "OwnFighters", "HireSecurity" },
        ownMethods = { "OwnFighters" },
    },
    -- A new station (`station`, its site) built: its goods bid for and brought, and built in by drones
    -- (doc/script/construction.md). `purchases` is what its goods cost, `capital` what it opens with.
    BuildStation = {
        id = "BuildStation",
        target = { "station", "purchases", "capital" },
        done = function(t) return { "Built", target = t } end,
        methods = { "BuildWithDrones" },
    },
    -- A working station (`station`) extended by a module size running `recipe`; its goods gather in `store`.
    ExpandStation = {
        id = "ExpandStation",
        target = { "station", "store", "recipe", "purchases" },
        done = function(t) return { "Built", target = t } end,
        methods = { "BuildWithDrones" },
    },
    -- A derelict gate made to work again, or a new pair built: the galaxy's way `way`, which leads `toward` a
    -- system; `share` of its goods is there.
    MendGate = {
        id = "MendGate",
        target = { "way", "toward", "share" },
        done = function(t) return { "Built", target = t } end,
        methods = { "BringToGate" },
    },
    -- A ship hired for `job` (`Contractors.Jobs`) at `station`, on it or on `store` (the extension being built at it):
    -- it comes, works and leaves. `pay` is what it gets for all of the work, as it does it.
    HireShip = {
        id = "HireShip",
        target = { "station", "store", "job", "pay" },
        done = function() return nil end,
        methods = { "SendShip" },
    },
    -- A battle group (`group`, a `BattleGroupDefs` id) kept at a station (standing): the owner's own
    -- ships of its kinds, recruited from those not working another project or built, assigned to it;
    -- the owner's admiral leads them as one wing, from that base.
    BattleGroup = {
        id = "BattleGroup",
        target = { "station", "group" },
        done = function() return nil end,
        methods = { "MusterGroup" },
        standing = true,
        -- A ship bought for it (a BuildShip under it) is assigned to it when it is built.
        keepsShips = true,
    },
    -- A station kept guarded (standing: guards are hired while no Secure project covers it).
    Guard = {
        id = "Guard",
        target = { "station" },
        done = function() return nil end,
        methods = { "HireGuards" },
        standing = true,
    },
    -- A ship (`ward`) brought to its buyer: done once it is no longer on the leg an escort covers; a
    -- ward with no captain's job (the player's ship) is escorted until `untilTime`. `duration` is how long
    -- its contract runs at most (`ProjectMethods.Security.escortS` when nil).
    Escort = {
        id = "Escort",
        target = { "ward", "untilTime", "duration" },
        done = function(t)
            if t.untilTime then return { "After", time = t.untilTime } end
            return { "All", { "Exists", entity = t.ward }, { "Not", { "Escortable", entity = t.ward } } }
        end,
        methods = { "HireEscort" },
    },
    -- A ship (`entity`) destroyed: a bounty for whoever destroys it.
    Destroy = {
        id = "Destroy",
        target = { "entity" },
        done = function(t) return { "Gone", entity = t.entity } end,
        methods = { "Bounty" },
    },
    -- A lost ship's cargo brought in: `quantity` of `item` sold at `station` by whoever recovered it
    -- from the wreck (`wreck`) lying in the region `x`, `y`, `z`, `radius`; `recovered` counts the
    -- units paid for.
    Recover = {
        id = "Recover",
        target = { "wreck", "item", "quantity", "station", "x", "y", "z", "radius" },
        done = function(t) return { "Recovered", target = t } end,
        methods = { "PostRecover" },
    },
    -- A ship under attack (`ward`) brought through it alive: its attacker (`attacker`) gone or broken off
    -- (`safe`, `RescueProjectSystem`). Whoever saved it (`savedBy`) is paid.
    Rescue = {
        id = "Rescue",
        target = { "ward", "attacker", "untilTime" },
        done = function(t) return { "Saved", target = t } end,
        methods = { "PostRescue" },
    },
    -- A station wants a picture of `subject` (`PhotoSubjectDefs`; `entity` when it is one thing): a
    -- commission, done when one is handed in (`ProjectMethods.payPhoto`).
    Photo = {
        id = "Photo",
        target = { "station", "subject", "entity" },
        done = function() return nil end,
        methods = { "PostPhoto" },
    },
    -- A captain (`person`) in the owner's service (standing: until they resign or are discharged, `Commissions`), by
    -- `rank`; `due` is the pay they are owed, paid as the owner has it.
    Commission = {
        id = "Commission",
        target = { "person", "rank", "due" },
        done = function() return nil end,
        methods = { "Serve" },
        standing = true,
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

local MissionDefs = require("Shared.Definitions.MissionDefs")
local InventoryManager = require("Modules.Economy.Managers.InventoryManager")
local Economy = require("Modules.Economy.Components")
local MissionManager = require("Modules.Missions.Managers.MissionManager")
local MissionSources = require("Modules.Missions.Managers.MissionSources")

-- Design: doc/script/missions.md

---The job board's contracts as missions (the `Contracts` source). A patrol, sweep or escort the
---player takes becomes a mission at once: go to the post and serve it. A haul, bounty, scouting,
---recovery, rescue or photo contract becomes one when the player tracks it from the Contracts screen
---(`track`) or answers its call (`PlayerCalls`): bring the item, hunt the ship, reach the region, find
---the wreck and bring its cargo in, save the ship, or take the picture and hand it in (`PhotoMissions`).
---The contract is the mission's role `contract`; its end is the contract's.
---@class ContractMissions
local ContractMissions = {}

local SOURCE = "Contracts"

local function contractRole(kinds)
    return { name = "contract", keep = true, select = { kind = "contract", where = { { "contractKind", oneOf = kinds } } } }
end

-- The role of the contract's station (a recovery's buyer), depot (a haul's: a station or a building
-- site) or ship (a bounty's).
local function targetRole(name, kind)
    return { name = name, keep = true,
        select = { kind = kind, where = { { "it", is = { role = "contract", prop = "target" } } } } }
end

-- What the player's hold takes of what is still wanted: at least one unit.
local function unitsForHold(ctx)
    local wanted = ctx.kinds.contract.props.units.get(ctx.roles.contract, ctx) or 1
    local item = ctx.kinds.contract.props.item.get(ctx.roles.contract, ctx)
    local inventory = ctx.player and ctx.player:get(Economy.Inventory)
    local room = inventory and item and InventoryManager:getRoomFor(inventory, item) or wanted
    return math.max(1, math.min(wanted, room))
end

local CONTRACT_ITEM = { role = "contract", prop = "item" }

MissionDefs.register({
    id = "ContractPost", source = "contract", title = "{contract}",
    text = "Paid once served: stay on post until it is.",
    roles = { contractRole({ "patrol", "sweep", "escort" }) },
    steps = {
        { kind = "Reach", role = "contract", within = 40e3, undocked = true, text = "Go to the post" },
        { kind = "Contract", role = "contract", text = "Serve the contract" },
    },
})

MissionDefs.register({
    id = "ContractHaul", source = "contract", title = "{contract}", lost = "closed",
    text = "The fee comes on top of {station}'s bid, a unit.",
    roles = { contractRole({ "haul" }), targetRole("station", "depot") },
    steps = {
        { kind = "Collect", item = CONTRACT_ITEM, units = unitsForHold },
        { kind = "Dock", role = "station" },
        { kind = "Deliver", role = "station", item = CONTRACT_ITEM, units = unitsForHold },
    },
})

MissionDefs.register({
    id = "ContractBounty", source = "contract", title = "{contract}", lost = "closed",
    text = "Split by the damage each ship did in its last minute.",
    roles = { contractRole({ "bounty" }), targetRole("target", "ship") },
    steps = {
        -- Taken over on the way, the bounty is paid and the mission ends with it (`endsOnCapture`).
        { kind = "Reach", role = "target", within = 20e3, endsOnCapture = true, text = "Find {target}" },
        { kind = "Destroy", role = "target" },
    },
})

MissionDefs.register({
    id = "ContractScout", source = "contract", title = "{contract}", lost = "closed",
    text = "Paid to the first to get there.",
    roles = { contractRole({ "scout" }) },
    steps = {
        { kind = "Reach", role = "contract", withinUnits = function(ctx)
            return ctx.kinds.contract.props.radius.get(ctx.roles.contract, ctx)
        end, text = "Reach the region" },
    },
})

MissionDefs.register({
    id = "ContractRecover", source = "contract", title = "{contract}", lost = "closed",
    text = "A wreck lies somewhere in the marked region: bring its cargo to {station}.",
    roles = {
        contractRole({ "recover" }),
        targetRole("station", "station"),
        { name = "wreck", keep = true,
            select = { kind = "wreck", where = { { "it", is = { role = "contract", prop = "wreck" } } } } },
    },
    steps = {
        { kind = "Search", role = "wreck", at = "contract", areaUnits = function(ctx)
            return ctx.kinds.contract.props.radius.get(ctx.roles.contract, ctx)
        end, text = "Search the region for the wreck" },
        { kind = "Collect", role = "wreck", item = CONTRACT_ITEM, units = { role = "contract", prop = "units" } },
        { kind = "Dock", role = "station" },
        { kind = "Deliver", role = "station", item = CONTRACT_ITEM, units = { role = "contract", prop = "units" } },
    },
})

MissionDefs.register({
    id = "ContractRescue", source = "contract", title = "{contract}", lost = "failed",
    text = "Paid to whoever drives the attacker off or destroys it.",
    roles = { contractRole({ "rescue" }) },
    steps = {
        { kind = "Rescue", role = "contract", within = 5e3, text = "Reach the ship under attack" },
        { kind = "Rescue", role = "contract", text = "Drive its attacker off" },
    },
})

-- The mission kind for each contract kind.
local KINDS = {
    patrol = "ContractPost", sweep = "ContractPost", escort = "ContractPost",
    haul = "ContractHaul", bounty = "ContractBounty", scout = "ContractScout", recover = "ContractRecover",
    rescue = "ContractRescue", photo = "PhotoCommission",
}

---Kinds the player tracks from the board, rather than taking.
ContractMissions.trackable = { haul = true, bounty = true, scout = true, recover = true, rescue = true, photo = true }

---The running mission for a contract's project, if any.
---@param project Entity
---@return Entity|nil
function ContractMissions.missionOf(project)
    return MissionManager:find(project, true)
end

---Offers the contract of `project` as a mission, or finds the one it is already; nil when it can't be
---followed in this world (its station or ship is gone).
---@param project Entity
---@param contractKind string
---@return Entity|nil
function ContractMissions.offer(project, contractKind)
    local existing = ContractMissions.missionOf(project)
    if existing then return existing end
    local kind = KINDS[contractKind]
    if not kind then return nil end
    return MissionSources:offer(SOURCE, { kind = kind, key = project, given = { contract = project }, again = true })
end

---Tracks a contract from the board: its mission (made now if there is none) becomes the tracked one.
---@param project Entity
---@param contractKind string
---@return Entity|nil
function ContractMissions.track(project, contractKind)
    local mission = ContractMissions.offer(project, contractKind)
    if mission then require("Modules.Missions.Systems.MissionSystem"):track(mission) end
    return mission
end

-- Work that needs no fight and holds no slot of the contract's.
local PEACEFUL = { haul = true, scout = true, recover = true, photo = true }

---The contracts on the job board the player can work on that ask for no fight (`PEACEFUL`), the best paid first: a
---bounty's target or a rescue's attacker may be any ship.
---@return table[] rows As `PlayerContracts:open` gives them
function ContractMissions.ranked()
    local rows = {}
    for _, row in ipairs(require("Modules.Player.Managers.PlayerContracts"):open()) do
        if row.playable and PEACEFUL[row.kind] then rows[#rows + 1] = row end
    end
    local function worth(row) return row.total or row.pay * (row.units or 1) end
    table.sort(rows, function(a, b)
        if worth(a) ~= worth(b) then return worth(a) > worth(b) end
        return a.project.id < b.project.id
    end)
    return rows
end

---Tracks the best paid contract on the job board that asks for no fight.
---@return Entity|nil mission
function ContractMissions.trackBest()
    for _, row in ipairs(ContractMissions.ranked()) do
        local mission = ContractMissions.track(row.project, row.kind)
        if mission then return mission end
    end
    return nil
end

MissionSources:register(SOURCE, {
    events = { "ContractTaken" },
    heard = function(_, _, e)
        if e.ship == require("Modules.Player.Managers.PlayerManager"):getShip() then
            ContractMissions.track(e.project, e.contractKind)
        end
    end,
})

return ContractMissions

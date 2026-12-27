local Items = require("Shared.Registries.Items")
local Registry = require("Core.ECS.Registry")
local EntityName = require("Shared.Helpers.EntityName")
local PeopleManager = require("Modules.People.Managers.PeopleManager")
local InventoryManager = require("Modules.Economy.Managers.InventoryManager")
local Economy = require("Modules.Economy.Components")

-- Design: doc/script/economy.md ("Why a ship does what it does")

---Says in words what a ship does and why, from what its captain decided by: the reason it noted as it waits
---(`EconomyAgentComponent.why`), its job with the prices it was chosen by, its owner's order, or what it fights.
---Where no reason is known there is none; none is made up. The words are made when they are asked for.
---@class AgentReasons
local AgentReasons = {}

local State = Enums.EconomyAgentState

---What a captain notes when it has to wait (`EconomyAgentComponent.why`; `whyAbout`: the station).
---@enum AgentWhy
AgentReasons.Why = {
    -- It thought, and no work it may take pays.
    NoWork = "noWork",
    -- Every port of the station is taken.
    NoPort = "noPort",
    -- No port of the station takes a ship this size.
    NoFit = "noFit",
    -- It didn't get to where it flew, or into a port there, in the time a leg may take.
    GaveUp = "gaveUp",
    -- Its docking at the station failed.
    DockingFailed = "dockingFailed",
    -- Ordered to dock, no station has a port for it.
    NoPortAnywhere = "noPortAnywhere",
}
local Why = AgentReasons.Why

-- The standing orders under which a captain sells what its ship carries (`JobPlanner.OrderKinds`).
local SELLS = { any = true, trade = true, mine = true }
local NO_WORK = { any = "no work here pays", trade = "no trade here pays", mine = "no mining it knows of pays",
    security = "no guard work here" }

---@param itemId integer
---@return string
local function itemName(itemId)
    return Items:displayName(itemId)
end

---@param id integer|nil
---@param fallback string|nil
---@return string|nil
local function nameOf(id, fallback)
    return EntityName.within(id, fallback)
end

---What fills most of the ship's hold; nil when nothing takes more than half of it.
---@param ship Entity
---@return integer|nil itemId
local function cargoOf(ship)
    local inventory = ship:get(Economy.Inventory)
    for itemId in pairs(inventory and inventory:getInventory() or {}) do
        if InventoryManager:count(inventory, itemId) > InventoryManager:getRoomFor(inventory, itemId) then return itemId end
    end
    return nil
end

---The open project the captain works for only, or nil.
---@param agent EconomyAgentComponent
---@return ProjectComponent|nil
local function projectOf(agent)
    local project = Registry:alive(agent.projectId)
    local data = project and project:get(require("Modules.Projects.Components.ProjectComponent"))
    return data and data:isOpen() and data or nil
end

---Why its captain found no work, from what bounds its choice: its cargo, its project or its standing orders.
---@param ship Entity
---@param agent EconomyAgentComponent
---@return string
---@return string|nil short
local function noWork(ship, agent)
    local board = require("Modules.Economy.Systems.JobBoardSystem")
    local project = projectOf(agent)
    local orders = agent.orders or "any"
    local cargo = (project or SELLS[orders]) and cargoOf(ship)
    if cargo then
        return string.format(#board:getBids(cargo) == 0 and "nobody here buys its %s" or "it finds no buyer for its %s",
            itemName(cargo)), "no buyer"
    end
    if project then
        local item = project.kind == "Supply" and project.target.item
        if item and not board:isSold(item) then
            return string.format("no %s for sale here", itemName(item)), "none for sale"
        end
        return "its project has no work for it", "no project work"
    end
    if orders == "escort" then
        if not Registry:alive(agent.escortWardId) then return "nobody to escort" end
        return "it has no weapons to escort with", "no weapons"
    end
    return NO_WORK[orders], orders == "mine" and "no mining pays" or nil
end

---Why a captain waits, by what it noted, and the same in a few words where it is long; nil when it noted nothing that
---still holds.
---@param ship Entity
---@param agent EconomyAgentComponent
---@return string|nil why
---@return string|nil short
local function whyWaits(ship, agent)
    local why, about = agent.why, nameOf(agent.whyAbout, "a station")
    if why == Why.NoWork then return noWork(ship, agent) end
    if why == Why.NoFit then return "too big for the ports of " .. about, "too big to dock" end
    if why == Why.GaveUp then
        return "it gave up its flight" .. (agent.whyAbout and " to " .. about or ""), "gave up its flight"
    end
    -- These two are about the job it goes on with.
    if not agent.resume or not agent.job then return nil end
    if why == Why.NoPort then return "no free port at " .. about, "no free port" end
    if why == Why.DockingFailed then return "it couldn't dock at " .. about, "couldn't dock" end
    return nil
end

---What the job's buyer pays, as planned.
---@param job EconomyJob
---@param who string
---@return string
local function pays(job, who)
    local fee = (job.fee or 0) > 0 and string.format(", and %d more by contract", job.fee) or ""
    return string.format("%s pays %d each%s", who, job.sellPrice, fee)
end

---Why it is at its job.
---@param job EconomyJob
---@return string|nil
local function whyWorks(job)
    if job.stage == "fight" then
        if job.follow then return "your standing order" end
        return (job.payout or 0) > 0 and string.format("paid %d", job.payout) or nil
    end
    if not job.sellPrice or not job.destination then return nil end
    if job.stage == "sell" then return job.full and "its hold is full" or pays(job, "it") end
    if job.stage == "buy" and job.buyPrice then
        return string.format("%s, it costs %d", pays(job, nameOf(job.destination, "a station")), job.buyPrice)
    end
    -- An industry ship is paid for what it makes of the ore.
    if (job.stage == "mine" or job.stage == "salvage") and not job.refine then
        return pays(job, nameOf(job.destination, "a station"))
    end
    return nil
end

---What the ship is in a fight with now, or nil.
---@param ship Entity
---@return string|nil
local function foeOf(ship)
    local combat = ship:get(require("Modules.Factions.Components").CombatAgent)
    return combat and combat.target and nameOf(combat.target) or nil
end

---What a ship does and why; both nil without a captain, `why` nil when no reason is known.
---@param ship Entity
---@return string|nil does
---@return string|nil why
---@return string|nil short Why a waiting ship waits, in a few words, where `why` is long
function AgentReasons.of(ship)
    local agent = PeopleManager:commandOf(ship, Economy.EconomyAgent)
    if not agent then return nil, nil end
    if agent.command then
        if agent.why == Why.NoPortAnywhere and not agent.commandApplied then return "waits", "no free port here" end
        local foe = agent.command ~= "attack" and foeOf(ship)
        return foe and "fights " .. foe or agent.activity, "your order"
    end
    if agent.state == State.Idle or agent.state == State.Waiting then
        return "waits", whyWaits(ship, agent)
    end
    local job = agent.job
    if not job then return agent.activity, nil end
    if job.stage == "park" then return agent.activity, whyWaits(ship, agent) end
    if agent.state == State.Fighting then
        local foe = foeOf(ship)
        if foe then return "fights " .. foe, agent.activity end
    end
    return agent.activity, whyWorks(job)
end

return AgentReasons

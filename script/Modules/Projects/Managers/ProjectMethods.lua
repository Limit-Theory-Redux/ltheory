local Registry = require("Core.ECS.Registry")
local Economy = require("Modules.Economy.Components")
local FieldRock = require("Modules.CelestialObjects.Components").FieldRock
local InventoryManager = require("Modules.Economy.Managers.InventoryManager")
local MarketplaceSystem = require("Modules.Economy.Systems.MarketplaceSystem")
local FactionManager = require("Modules.Factions.Managers.FactionManager")
local ProjectComponent = require("Modules.Projects.Components.ProjectComponent")
local ProjectManager = require("Modules.Projects.Managers.ProjectManager")
local ProjectDefs = require("Shared.Definitions.ProjectDefs")
local BattleGroups = require("Shared.Definitions.BattleGroupDefs")
local Lawlessness = require("Shared.Law.Lawlessness")

-- Design: doc/script/projects.md

---How projects are planned and followed: each kind's methods (`ProjectDefs`), and the contracts
---they post on the job board. The planner `ProjectSystem` uses (`plan`, `step`, `done`, `childEnded`).
---
---**Haul** (Supply): a contract on the job board for the station's input: every unit delivered to
---the station's bid earns a fee on top of the price, paid out of the project's escrow, at most
---`feeShare` of the item's start price, more where the station is lawless (`feeCap`), and what the
---escrow holds for the units still wanted.
---
---**HireSecurity** (Secure), **HireGuards** (Guard), **HireEscort** (Escort): a security contract on
---the job board (a patrol at a station, a sweep or a defense at a hotspot, an escort of a ship), its
---pay a job out of the escrow at most what the escrow holds for its slots (`Security`). **Bounty**
---(Destroy): once the target is destroyed, the escrow is split among the ships that hit it in its last
---minute, by the damage each did, as far as the captains `takers` allows. **PostRescue** (Rescue): the
---escrow goes to whoever saved the ship.
---@class ProjectMethods
local ProjectMethods = {}

-- The terms of security contracts: pay by threat (a station's) or danger (a hotspot's), its caps and
-- lengths, and the slots a threat calls for.
ProjectMethods.Security = {
    payPerThreat = 250, maxPayout = 3000, patrolS = 150, threatPerSlot = 3,
    -- A defense: an attacker was seen at the hotspot within `defenseWindowS`; else a sweep.
    defenseWindowS = 30, defenseS = 60, defensePerDanger = 500, defenseMax = 2500,
    sweepS = 150, sweepPerDanger = 250, sweepMax = 1500,
    guardSlots = 2, guardPayout = 50,
    escortS = 120,
}

ProjectMethods.feeShare = 0.2
-- An owner this cautious or less may steal (Acquire's Steal), as may a marauder.
ProjectMethods.stealCaution = 0.3
-- A method that works with the owner's own ships (Mine, Produce, OwnFighters) gives way to the next
-- (hiring) when it has got nowhere after this long.
ProjectMethods.ownGiveUpS = 600
-- A Fleet project orders one ship at a time, at most this often; a ship order gives up after this long.
ProjectMethods.orderEveryS = 30
ProjectMethods.orderGiveUpS = 1500
-- A ship order that finds no hull for this long supplies the shipyard's parts for one instead.
ProjectMethods.orderWaitS = 300

---What buys ships for projects (the spawner, which knows the shipyards): `estimate(role)` the price
---of one, `count(ownerId, role)` the owner's ships of the role (without its home fleet's),
---`order(project, data)` buys one out of the project's escrow and spawns it, returning true when it did,
---`ready(role, ownerId)` whether the hulls one takes are on hand at a shipyard that sells to the owner,
---`parts(role, ownerId)` such a shipyard and the parts `{ item, count }` those hulls take there.
---@type table|nil
local shipyard = nil

---@param hook table { estimate, count, order }
function ProjectMethods.setShipyard(hook)
    shipyard = hook
end

---The budget a Build ship order opens with: `budget` as far as its owner can spend it on a ship (the
---shipyard's `spendable`), so the order leaves the owner what its working ships need. Nil when the owner has
---nothing but that left: no order is opened until it has more.
---@param ownerId integer
---@param budget number
---@return number|nil
function ProjectMethods.shipBudget(ownerId, budget)
    if not (shipyard and shipyard.spendable) then return budget end
    local money, kept = shipyard.spendable(ownerId)
    if money <= 0 and kept > 0 then return nil end
    return math.min(budget, money)
end

---What a ship of a kind (or a light one) costs now, a shipyard's hull or the spawner's price, or nil with nobody
---selling.
---@param role string|nil
---@return number|nil
function ProjectMethods.shipEstimate(role)
    return shipyard and shipyard.estimate(role) or nil
end

-- Who may take a project's contracts, as the job planner reads it.
ProjectMethods.TakerCodes = { anyone = 0, allied = 1, own = 2 }

---The owner entity of a ship (its Ownership's owner), or the ship itself.
---@param ship Entity
---@return integer
function ProjectMethods.ownerIdOf(ship)
    local ownership = ship:get(Economy.Ownership)
    return ownership and ownership:getOwner() or ship.id
end

---Whether a ship may take a project's contracts (`ProjectDefs.Takers`): its owner's own ships, the
---owner's faction, or anyone not hostile to the owner. The player's ships also need the standing the
---contract calls for (`Reputation:mayServe`).
---@param data ProjectComponent
---@param ship Entity
---@param sold integer|nil Units just sold to its station: a haul is judged as it stood before them
---@return boolean
function ProjectMethods.mayTake(data, ship, sold)
    -- A method may keep its contract to the owner's own ships (Mine, Produce, OwnFighters).
    local takers = (data.contract and data.contract.takers) or data.takers or ProjectDefs.Takers.Anyone
    if takers == ProjectDefs.Takers.Own then return ProjectMethods.ownerIdOf(ship) == data.ownerId end
    local owner = Registry:alive(data.ownerId)
    local ownerFaction = owner and FactionManager:factionOf(owner)
    local shipFaction = FactionManager:factionOf(ship)
    local allowed
    if takers == ProjectDefs.Takers.Allied then
        allowed = ownerFaction ~= nil and shipFaction ~= nil and ownerFaction.id == shipFaction.id
    else
        allowed = not FactionManager:isHostile(ownerFaction, shipFaction)
    end
    if not allowed then return false end
    local Reputation = require("Modules.Factions.Managers.Reputation")
    return not Reputation:isPlayers(ship) or Reputation:mayServe(data, sold)
end

---What there is of a Supply or Acquire project's item where it gathers: at its station, or in its `store`.
---@param target table
---@return integer
local function stockOf(target)
    local holder = Registry:alive(target.store or target.station)
    local inventory = holder and holder:get(Economy.Inventory)
    return inventory and InventoryManager:count(inventory, target.item) or 0
end

---The units a Supply or Acquire project still wants at its station, or wanted before `sold` came in.
---@param data ProjectComponent
---@param sold integer|nil Units in the station's stock to leave out
---@return integer
function ProjectMethods.stillWanted(data, sold)
    local t = data.target
    local have = stockOf(t)
    return math.max(0, (t.quantity or 0) - (have - (sold or 0)))
end
local stillWanted = ProjectMethods.stillWanted

---What danger multiplies a haul's fee by where it goes, as it does what a station sets aside for it
---(`Lawlessness.premiums`): the station's, or the system's for a place that has none yet.
---@param station Entity|integer|nil
---@return number
function ProjectMethods.dangerFactor(station)
    local lawlessness = require("Modules.Factions.Systems.LawlessnessSystem")
    local at = station and Registry:alive(station)
    local _, _, freight = Lawlessness.premiums(at and lawlessness:levelOf(at) or lawlessness:base())
    return freight
end

---The most a unit of an item hauled to a station earns: `feeShare` of its start price, times the danger's
---factor there.
---@param item integer
---@param station Entity|integer|nil
---@return number
function ProjectMethods.feeCap(item, station)
    return MarketplaceSystem:getStartPrice(item) * ProjectMethods.feeShare * ProjectMethods.dangerFactor(station)
end

---The fee a unit of a Haul contract pays now.
---@param data ProjectComponent
---@return integer
function ProjectMethods.haulFee(data)
    local wanted = stillWanted(data)
    if wanted <= 0 then return 0 end
    local cap = ProjectMethods.feeCap(data.target.item, data.target.station)
    return math.floor(math.min(cap, data.escrow / wanted))
end

---The terms of a Secure project's contract now: a patrol at its station, or a sweep (a defense, when
---an attacker was seen there just now) at its hotspot; nil once there is nothing to secure.
---@param data ProjectComponent
---@return table|nil
local function securityTerms(data)
    local S, t = ProjectMethods.Security, data.target
    local threats = require("Modules.Factions.Systems.ThreatSystem")
    if t.spot then
        local spot = threats:getHotspot(t.spot)
        if not spot or spot.danger <= 0 then return nil end
        local last = threats:lastAttacker(spot)
        local defense = last ~= nil and MarketplaceSystem:now() - last.at <= S.defenseWindowS
        local perDanger, maxPay = S.sweepPerDanger, S.sweepMax
        if defense then perDanger, maxPay = S.defensePerDanger, S.defenseMax end
        local slots = math.max(1, math.ceil(spot.danger / S.threatPerSlot))
        return { kind = "sweep", spot = t.spot, defense = defense, slots = slots,
            duration = defense and S.defenseS or S.sweepS,
            payout = math.floor(math.min(maxPay, spot.danger * perDanger, data.escrow / slots)) }
    end
    local station = Registry:alive(t.station)
    local threat = station and threats:threatOf(station) or 0
    if threat <= 0 then return nil end
    local slots = math.max(1, math.ceil(threat / S.threatPerSlot))
    return { kind = "patrol", station = t.station, slots = slots, duration = S.patrolS,
        payout = math.floor(math.min(S.maxPayout, threat * S.payPerThreat, data.escrow / slots)) }
end

---Whether an open Secure project covers a station (its guards then give way to its patrols).
---@param stationId integer
---@return boolean
local function secured(stationId)
    for _, data in Registry:view(ProjectComponent) do
        if data.kind == "Secure" and data.target.station == stationId and data:isOpen() then return true end
    end
    return false
end

---The owner's ships (owned through `Ownership`, by the owner itself or what it owns), those that
---`accept` takes.
---@param ownerId integer
---@param accept fun(ship: Entity): boolean
---@return integer
local function ownShips(ownerId, accept)
    local n = 0
    for commander in Registry:view(Economy.EconomyAgent) do
        local ship = require("Modules.People.Managers.PeopleManager"):postOf(commander)
        if ship and Registry:hasEntity(ship) and ProjectMethods.ownerIdOf(ship) == ownerId and accept(ship) then n = n + 1 end
    end
    return n
end

---Whether the economy can mine the item: some rock of an ore field yields it, or one a faction has found in
---a belt or ring.
---@param itemId integer
---@return boolean
local function mined(itemId)
    for rock, _, item in Registry:iterEntities(Economy.Yield, Economy.Item) do
        if item:getItem() == itemId and not rock:get(FieldRock) then return true end
    end
    for _, found in ipairs(require("Modules.Economy.Managers.Prospecting").foundInBands()) do
        if found.itemId == itemId then return true end
    end
    return false
end

---A station of the owner's (the owner itself, or one it owns) other than `exceptId` whose production
---makes the item, or nil.
---@param ownerId integer
---@param itemId integer
---@param exceptId integer|nil
---@return Entity|nil
local function ownProducer(ownerId, itemId, exceptId)
    for station, production in Registry:view(Economy.Production) do
        local ownership = station:get(Economy.Ownership)
        local owner = ownership and ownership:getOwner()
        if station.id ~= exceptId and (station.id == ownerId or owner == ownerId) then
            for _, line in ipairs(production:getLines()) do
                for _, output in ipairs(line.recipe.outputs or {}) do
                    if output.item and output.item.id == itemId then return station end
                end
            end
        end
    end
    return nil
end

---Whether a method working with the owner's ships has got nowhere for `ownGiveUpS`: no more of the
---item at the station than when it began (Supply), or no calm yet (Secure).
---@param data ProjectComponent
---@return boolean
local function stalled(data)
    local now = MarketplaceSystem:now()
    if now - (data.methodSince or now) < ProjectMethods.ownGiveUpS then return false end
    if data.kind == "Supply" or data.kind == "Acquire" then
        return stockOf(data.target) <= (data.methodStock or 0)
    end
    return true
end

---Starts a haul contract for the project's station and item, with the method's own restrictions.
---@param data ProjectComponent
---@param extra table|nil Fields the contract carries: `takers`, `from` (a source station), `mine`
local function startHaul(data, extra)
    data.contract = { kind = "haul", station = data.target.station, item = data.target.item,
        fee = ProjectMethods.haulFee(data) }
    for k, v in pairs(extra or {}) do data.contract[k] = v end
    data.methodSince = MarketplaceSystem:now()
    data.methodStock = stockOf(data.target)
end

local Methods = {
    -- BuildShip: buy a hull at a shipyard (or from no shipyard, at the spawner's price) out of escrow.
    OrderAtShipyard = {
        usable = function() return shipyard ~= nil end,
        start = function(project, data)
            data.note, data.orderSince = "ordering at a shipyard", MarketplaceSystem:now()
        end,
        step = function(project, data)
            if shipyard.order(project, data) then
                data.note = "ship built"
                ProjectManager:finish(project, "done")
            elseif MarketplaceSystem:now() - data.orderSince > ProjectMethods.orderWaitS and shipyard.parts
                and shipyard.parts(data.target.role, data.ownerId) ~= nil then
                -- No hull to be had soon: its parts are supplied instead.
                ProjectMethods.giveUpMethod(data)
            else
                data.note = string.format("waiting for a hull (escrow %d)", data.escrow)
            end
        end,
    },
    -- BuildShip: a Supply sub-project for each part a hull takes at a shipyard (its stock and one
    -- hull's worth), funded out of the escrow; once the shipyard has a hull on hand the parts' projects
    -- end (their escrow back) and the hull is bought.
    SupplyParts = {
        usable = function(data)
            return shipyard ~= nil and shipyard.parts ~= nil and shipyard.parts(data.target.role, data.ownerId) ~= nil
        end,
        start = function(project, data)
            local yard, parts = shipyard.parts(data.target.role, data.ownerId)
            local inventory = yard:get(Economy.Inventory)
            for _, part in ipairs(parts) do
                local have = inventory and InventoryManager:count(inventory, part.item) or 0
                local budget = math.ceil(part.count * ProjectMethods.feeCap(part.item, yard))
                ProjectManager:create({ kind = "Supply", ownerId = data.ownerId, parentId = project.id, budget = budget,
                    takers = data.takers, target = { station = yard.id, item = part.item, quantity = have + part.count },
                    failIf = data.failIf })
            end
            data.note = string.format("supplying %d parts to %s", #parts, tostring(yard))
        end,
        step = function(project, data)
            if not shipyard.ready(data.target.role, data.ownerId) then return end
            for _, childId in ipairs(data.children) do
                local child = Registry:alive(childId)
                local childData = child and child:get(ProjectComponent)
                if childData and childData:isOpen() then ProjectManager:finish(child, "cancelled") end
            end
            if shipyard.order(project, data) then
                data.note = "ship built"
                ProjectManager:finish(project, "done")
            end
        end,
    },
    -- Fleet: one BuildShip at a time while the owner has fewer ships of the role than the target,
    -- each funded from the owner's account.
    BuildEach = {
        usable = function() return shipyard ~= nil end,
        start = function(project, data) data.nextOrderAt = 0 end,
        step = function(project, data)
            local t = data.target
            local have = shipyard.count(data.ownerId, t.role)
            local building = 0
            for _, childId in ipairs(data.children) do
                local child = Registry:alive(childId)
                local childData = child and child:get(ProjectComponent)
                if childData and childData:isOpen() then building = building + 1 end
            end
            data.note = string.format("%d of %d %s, %d on order", have, t.count, t.role, building)
            local now = MarketplaceSystem:now()
            if have + building < t.count and building == 0 and now >= (data.nextOrderAt or 0) then
                data.nextOrderAt = now + ProjectMethods.orderEveryS
                local budget = ProjectMethods.shipBudget(data.ownerId, math.ceil(shipyard.estimate(t.role) * 1.1))
                if not budget then
                    data.note = data.note .. ", waiting for credits"
                    return
                end
                ProjectManager:create({ kind = "BuildShip", ownerId = data.ownerId, parentId = project.id,
                    fundFromOwner = true, budget = budget,
                    target = { role = t.role }, failIf = { "After", time = now + ProjectMethods.orderGiveUpS } })
            end
        end,
    },
    -- BattleGroup: each step counts the ships assigned to the group by kind, assigns the owner's free
    -- ships of a kind it is short of (`muster`), and orders one ship at a time of the first kind still
    -- short, as Fleet does, funded from the owner. Its ships take no contracts: the owner's admiral
    -- leads them (`AdmiralSystem`).
    MusterGroup = {
        usable = function(data) return shipyard ~= nil and BattleGroups[data.target.group or ""] ~= nil end,
        start = function(project, data) data.nextOrderAt = 0 end,
        step = function(project, data)
            if not Registry:alive(data.target.station) then
                data.note = "its station is gone"
                return ProjectMethods.disband(project, "failed")
            end
            local def = BattleGroups[data.target.group]
            local have = ProjectMethods.muster(project, data, def)
            local building = 0
            for _, childId in ipairs(data.children) do
                local child = Registry:alive(childId)
                local childData = child and child:get(ProjectComponent)
                if childData and childData:isOpen() then building = building + 1 end
            end
            local parts, short = {}, nil
            for _, ships in ipairs(def.ships) do
                local n = have[ships.kind] or 0
                parts[#parts + 1] = string.format("%d/%d %s", n, ships.count, ships.kind)
                if n < ships.count and not short then short = ships.kind end
            end
            data.note = table.concat(parts, ", ") .. (building > 0 and ", 1 on order" or "")
            local now = MarketplaceSystem:now()
            if short and building == 0 and now >= (data.nextOrderAt or 0) then
                data.nextOrderAt = now + ProjectMethods.orderEveryS
                local budget = ProjectMethods.shipBudget(data.ownerId, math.ceil(shipyard.estimate(short) * 1.1))
                if not budget then
                    data.note = data.note .. ", waiting for credits"
                    return
                end
                ProjectManager:create({ kind = "BuildShip", ownerId = data.ownerId, parentId = project.id,
                    fundFromOwner = true, budget = budget,
                    target = { role = short }, failIf = { "After", time = now + ProjectMethods.orderGiveUpS } })
            end
        end,
    },
    -- Secure: the owner's own armed ships take its contract first (it is kept to them); hired
    -- security after `ownGiveUpS` without calm.
    OwnFighters = {
        usable = function(data)
            return data.escrow > 0
                and ownShips(data.ownerId, function(ship) return ship:get(require("Modules.Constructs.Components").WeaponControl) ~= nil end) > 0
        end,
        start = function(project, data)
            data.methodSince = MarketplaceSystem:now()
            data.contract = securityTerms(data)
            if data.contract then data.contract.takers = ProjectDefs.Takers.Own end
        end,
        step = function(project, data)
            if stalled(data) then return ProjectMethods.giveUpMethod(data) end
            local contract = securityTerms(data)
            if contract then contract.takers = ProjectDefs.Takers.Own end
            data.contract = contract and contract.payout > 0 and contract or nil
            data.note = contract and string.format("own fighters: %s, %d a ship", contract.kind, contract.payout) or "calm"
        end,
    },
    HireSecurity = {
        usable = function(data) return data.escrow > 0 end,
        start = function(project, data) data.contract = securityTerms(data) end,
        step = function(project, data)
            local contract = securityTerms(data)
            data.contract = contract and contract.payout > 0 and contract or nil
            data.note = contract and string.format("%s contract, %d a ship, %d slots", contract.kind, contract.payout,
                contract.slots) or "calm"
        end,
    },
    -- Standing guards at a station, paid out of the escrow, topped up from the owner as it runs low.
    HireGuards = {
        usable = function() return true end,
        start = function(project, data) data.contract = nil end,
        step = function(project, data)
            local S = ProjectMethods.Security
            local round = S.guardPayout * S.guardSlots
            if data.escrow < round then ProjectManager:fund(project, round * 10 - data.escrow) end
            if data.escrow < S.guardPayout or secured(data.target.station) then
                data.contract, data.note = nil, "no guards posted"
                return
            end
            data.contract = { kind = "patrol", station = data.target.station, standing = true, slots = S.guardSlots,
                duration = S.patrolS, payout = S.guardPayout }
            data.note = string.format("guard contract, %d a ship", S.guardPayout)
        end,
    },
    HireEscort = {
        usable = function(data) return data.escrow > 0 and Registry:alive(data.target.ward) ~= nil end,
        start = function(project, data)
            data.contract = { kind = "escort", ward = data.target.ward, slots = 1,
                duration = data.target.duration or ProjectMethods.Security.escortS, payout = data.escrow }
            data.note = string.format("escort contract, %d", data.escrow)
        end,
        step = function(project, data)
            if data.contract then data.contract.payout = data.escrow end
        end,
    },
    Bounty = {
        usable = function(data) return data.escrow > 0 end,
        start = function(project, data)
            data.contract = { kind = "bounty", entity = data.target.entity, payout = data.escrow }
            data.note = string.format("bounty, %d", data.escrow)
        end,
        -- A bounty may be topped up while it is open.
        step = function(project, data)
            if data.contract and data.contract.payout ~= data.escrow then
                data.contract.payout = data.escrow
                data.note = string.format("bounty, %d", data.escrow)
            end
        end,
        -- The target is gone: the bounty is split by the damage each ship that may take it did in the
        -- last `shareS` (`SecurityProjectSystem:sharesOf`); an offender's bounty is claimed in the books.
        done = function(project, data)
            local SecurityProjectSystem = require("Modules.Projects.Systems.SecurityProjectSystem")
            local hunters, total = {}, 0
            for _, share in ipairs(SecurityProjectSystem:sharesOf(data.target.entity)) do
                local ship = Registry:alive(share.id)
                if ship and ProjectMethods.mayTake(data, ship) then
                    hunters[#hunters + 1] = { ship = ship, damage = share.damage }
                    total = total + share.damage
                end
            end
            -- Taken over, not destroyed: it goes to who took it.
            local taker = Registry:alive(data.target.takenBy)
            if taker and ProjectMethods.mayTake(data, taker) then
                hunters, total = { { ship = taker, damage = 1, took = true } }, 1
            end
            if data.target.offender then
                require("Modules.Factions.Systems.LawSystem"):claim(data.target.offender, data.target.realm)
            end
            if total <= 0 then return end
            local Reputation = require("Modules.Factions.Managers.Reputation")
            local escrow, names = data.escrow, {}
            for i, hunter in ipairs(hunters) do
                -- The last takes what rounding left.
                local amount = i == #hunters and data.escrow or math.floor(escrow * hunter.damage / total)
                local players = Reputation:isPlayers(hunter.ship)
                local paid = ProjectManager:pay(project, hunter.ship, amount, "bounty", hunter.damage / total)
                if paid > 0 then
                    local PeopleManager = require("Modules.People.Managers.PeopleManager")
                    local agent = PeopleManager:commandOf(hunter.ship, Economy.EconomyAgent)
                    if agent then
                        agent:addEarnings("bounty", paid)
                        PeopleManager:reportEarnings(hunter.ship, "bounty", paid)
                    end
                    if players then
                        local name = tostring(data.target.name or "the target")
                        require("Modules.Player.Managers.PlayerFaction"):notify("bounty", "BOUNTY",
                            string.format("%d credits", paid), hunter.took
                            and string.format("The bounty on %s, for taking the ship over.", name)
                            or string.format("Your share of the bounty on %s: %d %% of the damage.", name,
                                math.floor(100 * hunter.damage / total + 0.5)))
                    end
                    names[#names + 1] = string.format("%s %d", tostring(hunter.ship), paid)
                end
            end
            data.note = "bounty paid: " .. table.concat(names, ", ")
            Log.Debug("[Projects] bounty of %d split: %s", escrow, table.concat(names, ", "))
        end,
    },
    -- Supply: the owner's station makes the item and the owner's own ships carry it, paid the fee a
    -- unit (a contract kept to own ships, on routes from that station only).
    Produce = {
        usable = function(data)
            local station = Registry:alive(data.target.station)
            return station ~= nil and station:get(Economy.Marketplace) ~= nil and data.escrow > 0
                and ownProducer(data.ownerId, data.target.item, data.target.station) ~= nil
                and ownShips(data.ownerId, function(ship) return ship:get(Economy.Inventory) ~= nil end) > 0
        end,
        start = function(project, data)
            local producer = ownProducer(data.ownerId, data.target.item, data.target.station)
            startHaul(data, { takers = ProjectDefs.Takers.Own, from = producer and producer.id })
            data.note = string.format("own station makes it, own ships carry it, %d a unit", data.contract.fee)
        end,
        step = function(project, data)
            if stalled(data) then return ProjectMethods.giveUpMethod(data) end
            data.contract.fee = ProjectMethods.haulFee(data)
        end,
    },
    -- Acquire: the owner's raiders hold up haulers carrying the item, for an owner whose character
    -- allows it (a marauder, or caution under `stealCaution`); the item they take goes to the project's
    -- station, and each unit earns the raider the fee (`ProjectMethods.payStolen`).
    Steal = {
        usable = function(data)
            local owner = Registry:alive(data.ownerId)
            local FactionManager = require("Modules.Factions.Managers.FactionManager")
            local lawless = (owner and FactionManager:isMarauders(FactionManager:factionOf(owner)))
                or ProjectMethods.cautionOf(data.ownerId) < ProjectMethods.stealCaution
            return lawless and data.escrow > 0 and Registry:alive(data.target.station) ~= nil
                and ownShips(data.ownerId, function(ship) return ship:get(require("Modules.Constructs.Components").WeaponControl) ~= nil end) > 0
        end,
        start = function(project, data)
            startHaul(data, { kind = "steal", takers = ProjectDefs.Takers.Own })
            data.note = string.format("own raiders steal it, %d a unit", data.contract.fee)
        end,
        step = function(project, data)
            if stalled(data) then return ProjectMethods.giveUpMethod(data) end
            data.contract.fee = ProjectMethods.haulFee(data)
        end,
    },
    -- Explore: whoever its `takers` allows that reaches the region first is paid what the escrow holds.
    Scout = {
        usable = function(data) return data.escrow > 0 end,
        start = function(project, data)
            local t = data.target
            data.contract = { kind = "scout", x = t.x, y = t.y, z = t.z, radius = t.radius, payout = data.escrow }
            data.note = string.format("scouting contract, %d", data.escrow)
        end,
        step = function(project, data)
            local t, contract = data.target, data.contract
            if not contract then return end
            contract.payout = data.escrow
            local scout = ProjectMethods.scoutIn(data)
            if scout then
                t.seenBy = scout.id
                local paid = ProjectManager:pay(project, scout, data.escrow, "contract", true)
                Log.Debug("[Projects] %s explored region for %d, paid %d", tostring(scout), data.ownerId, paid)
            end
        end,
    },
    -- Supply: the owner's own miners mine the item and sell it to the station, paid the fee a unit.
    Mine = {
        usable = function(data)
            local station = Registry:alive(data.target.station)
            return station ~= nil and station:get(Economy.Marketplace) ~= nil and data.escrow > 0
                and mined(data.target.item)
                and ownShips(data.ownerId, function(ship) return ship:get(Economy.MiningLaser) ~= nil end) > 0
        end,
        start = function(project, data)
            startHaul(data, { takers = ProjectDefs.Takers.Own, mine = true })
            data.note = string.format("own miners, %d a unit", data.contract.fee)
        end,
        step = function(project, data)
            if stalled(data) then return ProjectMethods.giveUpMethod(data) end
            data.contract.fee = ProjectMethods.haulFee(data)
        end,
    },
    -- Recover: a contract for the lost cargo, paid a fee a unit sold at the owner's station, the escrow
    -- shared over the units lost.
    PostRecover = {
        usable = function(data)
            local station = Registry:alive(data.target.station)
            return station ~= nil and station:get(Economy.Marketplace) ~= nil and data.escrow > 0
        end,
        start = function(project, data)
            local t = data.target
            data.contract = { kind = "recover", station = t.station, item = t.item, wreck = t.wreck,
                x = t.x, y = t.y, z = t.z, radius = t.radius,
                fee = math.max(1, math.floor(data.escrow / math.max(1, t.quantity - (t.recovered or 0)))) }
            data.note = string.format("recovery contract, %d a unit", data.contract.fee)
        end,
    },
    -- Rescue: a contract for the ship under attack; once it is out of danger, the escrow is paid to whoever
    -- saved it (`target.savedBy`), if it may take the contract.
    PostRescue = {
        usable = function(data) return data.escrow > 0 and Registry:alive(data.target.ward) ~= nil end,
        start = function(project, data)
            data.contract = { kind = "rescue", ward = data.target.ward, payout = data.escrow }
            data.note = string.format("rescue contract, %d", data.escrow)
        end,
        done = function(project, data)
            local ship = Registry:alive(data.target.savedBy)
            if not ship then
                data.note = "got away by itself"
                return
            end
            local paid = ProjectManager:pay(project, ship, data.escrow, "contract", true)
            if paid <= 0 then return end
            local PeopleManager = require("Modules.People.Managers.PeopleManager")
            local agent = PeopleManager:commandOf(ship, Economy.EconomyAgent)
            if agent then
                agent:addEarnings("patrol", paid)
                PeopleManager:reportEarnings(ship, "patrol", paid)
            end
            data.note = string.format("saved by %s, paid %d", tostring(ship), paid)
            if require("Modules.Factions.Managers.Reputation"):isPlayers(ship) then
                require("Modules.Player.Managers.PlayerFaction"):notify("contract", "RESCUE",
                    string.format("%d credits", paid), "The ship you saved has paid you.")
            end
        end,
    },
    -- A commission for a picture, the escrow its pay for a perfect one.
    PostPhoto = {
        usable = function(data)
            return Registry:alive(data.target.station) ~= nil and data.escrow > 0
        end,
        start = function(project, data)
            local t = data.target
            data.contract = { kind = "photo", station = t.station, subject = t.subject, entity = t.entity,
                payout = data.escrow }
            data.note = string.format("photo commission, up to %d", data.escrow)
        end,
    },
    Haul = {
        usable = function(data)
            local station = Registry:alive(data.target.station)
            return station ~= nil and station:get(Economy.Marketplace) ~= nil and data.escrow > 0
        end,
        start = function(project, data)
            startHaul(data)
            data.note = string.format("haul contract, %d a unit", data.contract.fee)
        end,
        step = function(project, data)
            local contract = data.contract
            if not contract then return end
            contract.fee = ProjectMethods.haulFee(data)
            data.note = string.format("haul contract, %d a unit, %d wanted", contract.fee, stillWanted(data))
        end,
    },
}

---A way to reach projects' targets, under the name kinds list it by (`ProjectDefs`).
---@class ProjectMethod
---@field usable fun(data: ProjectComponent): boolean
---@field start fun(project: Entity, data: ProjectComponent)
---@field step fun(project: Entity, data: ProjectComponent)|nil At every check while the project is open
---@field done fun(project: Entity, data: ProjectComponent)|nil Settles what it owes when the condition holds
---@field keepsOnFailedChild boolean|nil A failed sub-project doesn't end the method

---Adds a method: a module gives the projects it brings their ways.
---@param name string
---@param method ProjectMethod
function ProjectMethods.register(name, method)
    assert(not Methods[name], "ProjectMethods: a method " .. name .. " exists")
    Methods[name] = method
end

---The owner's caution (0..1; 0.5 when it has none): its person's trait, or the person who owns it. The
---player's own is 0.5 whoever they are: what they are careful with is theirs to say.
---@param ownerId integer
---@return number
function ProjectMethods.cautionOf(ownerId)
    local People = require("Modules.People.Components")
    local owner = Registry:alive(ownerId)
    local player = require("Modules.Player.Managers.PlayerManager"):getPlayer()
    local person = owner and owner ~= player and owner:get(People.Person)
    if not person and owner then
        local ownership = owner:get(Economy.Ownership)
        local holder = ownership and Registry:alive(ownership:getOwner())
        person = holder and holder ~= player and holder:get(People.Person)
    end
    return person and person:getTrait("caution") or 0.5
end

---A kind's methods in the order the owner tries them: as the kind lists them, but a cautious owner
---(caution over 0.5) hires before it risks its own ships (`ownMethods` last).
---@param def ProjectKindDefinition
---@param data ProjectComponent
---@return string[]
function ProjectMethods.ordered(def, data)
    if not def.ownMethods or ProjectMethods.cautionOf(data.ownerId) <= 0.5 then return def.methods end
    local own, hired = {}, {}
    for _, name in ipairs(def.methods) do
        local isOwn = false
        for _, o in ipairs(def.ownMethods) do isOwn = isOwn or o == name end
        if isOwn then own[#own + 1] = name else hired[#hired + 1] = name end
    end
    for _, name in ipairs(own) do hired[#hired + 1] = name end
    return hired
end

---Chooses the first usable method of the project's kind not tried yet and starts it; with none
---left, the project fails.
---@param project Entity
---@param data ProjectComponent
function ProjectMethods.plan(project, data)
    local def = ProjectDefs.get(data.kind)
    for _, name in ipairs(def and ProjectMethods.ordered(def, data) or {}) do
        local method = Methods[name]
        if method and not data.tried[name] and method.usable(data) then
            data.method, data.status = name, "active"
            method.start(project, data)
            return
        end
    end
    if def and #def.methods > 0 then
        local anyKnown = false
        for _, name in ipairs(def.methods) do anyKnown = anyKnown or Methods[name] ~= nil end
        -- A kind whose methods aren't built yet waits; one whose methods all failed fails.
        if anyKnown then ProjectManager:finish(project, "failed") end
    end
end

---@param project Entity
---@param data ProjectComponent
function ProjectMethods.step(project, data)
    local method = data.method and Methods[data.method]
    if method and method.step then method.step(project, data) end
end

---A project's done-condition holds: its method settles what it owes first (a bounty).
---@param project Entity
---@param data ProjectComponent
function ProjectMethods.done(project, data)
    local method = data.method and Methods[data.method]
    if method and method.done then method.done(project, data) end
end

---Gives up a project's method: it is not chosen again, and the project plans anew.
---@param data ProjectComponent
function ProjectMethods.giveUpMethod(data)
    if not data.method then return end
    data.tried[data.method] = true
    data.method, data.status, data.contract = nil, "planning", nil
end

---A sub-project ended: a failed one makes its parent try its next method.
---@param parent Entity
---@param data ProjectComponent
---@param child Entity
---@param status string
function ProjectMethods.childEnded(parent, data, child, status)
    -- A standing project (a fleet) just orders again later.
    local def = ProjectDefs.get(data.kind)
    if def and def.standing then return end
    -- A part not supplied in time: the shipyard may still build the hull from what it has.
    if data.method == "SupplyParts" then return end
    local method = data.method and Methods[data.method]
    if method and method.keepsOnFailedChild then return end
    if status == "failed" then ProjectMethods.giveUpMethod(data) end
end

---The ship of a captain's agent: its post (the ship it commands).
---@param commander Entity
---@return Entity|nil
local function shipOf(commander)
    local ship = require("Modules.People.Managers.PeopleManager"):postOf(commander)
    return ship and Registry:hasEntity(ship) and ship or nil
end

---Counts a battle group's ships by kind (the owner's ships whose captains are assigned to it) and
---assigns the owner's free ships (assigned to no open project, in no admiral's fleet) of the kinds it is
---short of. Its ships are in the fleet of the owner's admiral. One pass over the captains, at the project's
---own pace.
---@param project Entity
---@param data ProjectComponent
---@param def BattleGroupDefinition
---@return table<string, integer> have Its ships by kind, after mustering
function ProjectMethods.muster(project, data, def)
    local wanted = {}
    for _, ships in ipairs(def.ships) do wanted[ships.kind] = ships.count end
    local AdmiralSystem = require("Modules.Factions.Systems.AdmiralSystem")
    local have, free, new = {}, {}, {}
    for commander, agent in Registry:view(Economy.EconomyAgent) do
        local ship = shipOf(commander)
        local kind = ship and agent.kind
        if kind and wanted[kind] and ProjectMethods.ownerIdOf(ship) == data.ownerId then
            if agent.projectId == project.id then
                have[kind] = (have[kind] or 0) + 1
                if not AdmiralSystem:leads(ship) then new[#new + 1] = ship end
            elseif not AdmiralSystem:leads(ship) then
                local other = Registry:alive(agent.projectId)
                local otherData = other and other:get(ProjectComponent)
                if not (otherData and otherData:isOpen()) then
                    free[kind] = free[kind] or {}
                    free[kind][#free[kind] + 1] = { agent = agent, ship = ship }
                end
            end
        end
    end
    for kind, count in pairs(wanted) do
        local list = free[kind] or {}
        -- The same captains first each time (the order of the registry's view is not).
        table.sort(list, function(a, b) return a.ship.id < b.ship.id end)
        for i = 1, math.min(#list, count - (have[kind] or 0)) do
            list[i].agent.projectId = project.id
            have[kind], new[#new + 1] = (have[kind] or 0) + 1, list[i].ship
        end
    end
    local entry = require("Modules.Spawning.Systems.SpawnerSystem"):factionEntryOf(Registry:alive(data.ownerId))
    table.sort(new, function(a, b) return a.id < b.id end)
    if entry then AdmiralSystem:join(entry, new) end
    return have
end

---Ends a battle group: its ships leave the admiral's fleet and are free for other work.
---@param project Entity
---@param status string
function ProjectMethods.disband(project, status)
    local AdmiralSystem = require("Modules.Factions.Systems.AdmiralSystem")
    local ships = {}
    for commander, agent in Registry:view(Economy.EconomyAgent) do
        local ship = agent.projectId == project.id and shipOf(commander)
        if ship then ships[#ships + 1] = ship end
    end
    ProjectManager:finish(project, status)
    for _, ship in ipairs(ships) do AdmiralSystem:leave(ship) end
end

---The open security contracts (patrols, sweeps, escorts, rescues), keyed by what their jobs claim
---(`patrol:<station>`, `sweep:<spot or ward>`), each `{ project, data, contract }`: the best paying
---one of a key.
---@return table<string, table>
function ProjectMethods.securityContracts()
    local found = {}
    for project, data in Registry:view(ProjectComponent) do
        local c = data:isOpen() and data.contract
        local key = nil
        if c and c.kind == "patrol" then
            key = "patrol:" .. c.station
        elseif c and c.kind == "sweep" then
            key = "sweep:" .. c.spot
        elseif c and (c.kind == "escort" or c.kind == "rescue") then
            key = "sweep:" .. c.ward
        end
        if key and c.payout > 0 then
            local best = found[key]
            if not best or c.payout > best.contract.payout then found[key] = { project = project, data = data, contract = c } end
        end
    end
    return found
end

---Pays a ship the haul contract on units it just sold to a station's bid: the fee a unit of the best
---paying contract the ship may take, out of its project's escrow, on the units the project still
---wanted (a project with a quantity: Supply, Acquire). Returns what was paid and the fee a unit.
---@param ship Entity
---@param stationId integer
---@param itemId integer
---@param sold integer
---@return number paid, integer unitFee
function ProjectMethods.payHaul(ship, stationId, itemId, sold)
    if sold <= 0 then return 0, 0 end
    local contract = ProjectMethods.contracts("haul", ship, sold)[stationId .. ":" .. itemId]
    if not contract then return 0, 0 end
    -- The sale is in the station's stock already: the units it wanted before the sale are paid.
    local units = contract.data.target.quantity and math.min(sold, stillWanted(contract.data, sold)) or sold
    if units <= 0 then return 0, contract.fee end
    return ProjectManager:pay(contract.project, ship, contract.fee * units, "contract"), contract.fee
end

---Pays a recovery contract for units of its item sold at its station: as many as are still to be
---brought in, each its fee; the last of them finishes the contract. Returns what was paid and the fee a
---unit.
---@param ship Entity
---@param stationId integer
---@param itemId integer
---@param sold integer
---@return number paid, number fee
function ProjectMethods.payRecover(ship, stationId, itemId, sold)
    if sold <= 0 then return 0, 0 end
    local contract = ProjectMethods.contracts("recover", ship)[stationId .. ":" .. itemId]
    if not contract then return 0, 0 end
    local t = contract.data.target
    local units = math.max(0, math.min(sold, t.quantity - (t.recovered or 0)))
    if units <= 0 then return 0, contract.fee end
    t.recovered = (t.recovered or 0) + units
    return ProjectManager:pay(contract.project, ship, contract.fee * units, "contract", t.recovered >= t.quantity),
        contract.fee
end

---A ship in an Explore project's region that may take its contract (an economic ship or the
---player's), or nil.
---@param data ProjectComponent
---@return Entity|nil
function ProjectMethods.scoutIn(data)
    local t = data.target
    local PhysicsComponents = require("Modules.Physics.Components")
    local function inRegion(ship)
        local rbCmp = ship and Registry:hasEntity(ship) and ship:get(PhysicsComponents.RigidBody)
        local body = rbCmp and rbCmp:getRigidBody()
        if not body then return false end
        local p = body:getPos()
        local dx, dy, dz = p.x - t.x, p.y - t.y, p.z - t.z
        return dx * dx + dy * dy + dz * dz <= t.radius * t.radius and ProjectMethods.mayTake(data, ship)
    end
    -- Required here, not at the top: the player's managers require this module.
    local player = require("Modules.Player.Managers.PlayerManager"):getShip()
    if player and inRegion(player) then return player end
    for commander in Registry:view(Economy.EconomyAgent) do
        local ship = require("Modules.People.Managers.PeopleManager"):postOf(commander)
        if inRegion(ship) then return ship end
    end
    return nil
end

---A raider took `quantity` of an item: if an open Steal contract of its owner wants that item, the
---units its station has room for go there and the raider is paid the fee for each, out of the escrow.
---The rest stays in its hold. Returns the units handed over.
---@param raider Entity
---@param itemId integer
---@param quantity integer
---@return integer
function ProjectMethods.payStolen(raider, itemId, quantity)
    for project, data in Registry:view(ProjectComponent) do
        local c = data:isOpen() and data.contract
        if c and c.kind == "steal" and c.item == itemId and ProjectMethods.mayTake(data, raider) then
            local station = Registry:alive(c.station)
            local raiderHold = raider:get(Economy.Inventory)
            local inventory = station and station:get(Economy.Inventory)
            local units = inventory and math.min(quantity, InventoryManager:getRoomFor(inventory, itemId)) or 0
            if units > 0 and raiderHold and InventoryManager:remove(raiderHold, itemId, units) then
                InventoryManager:add(inventory, itemId, units)
                ProjectManager:pay(project, raider, c.fee * units, "contract")
                return units
            end
        end
    end
    return 0
end

---The item an open Steal contract of the raider's owner wants, or nil (its raiders hunt haulers
---carrying it first).
---@param raider Entity
---@return integer|nil
function ProjectMethods.stealWanted(raider)
    for _, data in Registry:view(ProjectComponent) do
        local c = data:isOpen() and data.contract
        if c and c.kind == "steal" and ProjectMethods.mayTake(data, raider) then return c.item end
    end
    return nil
end

---What a picture of this score (0 to 1) is paid: half the escrow for any that passes, all of it for a
---perfect one.
---@param data ProjectComponent
---@param score number
---@return integer
function ProjectMethods.photoPay(data, score)
    return math.floor(data.escrow * (0.5 + 0.5 * Math.Clamp(score, 0, 1)))
end

---Pays `ship` for its picture and ends the commission; what is left goes back to the client.
---@param project Entity
---@param ship Entity
---@param score number
---@return integer paid
function ProjectMethods.payPhoto(project, ship, score)
    local data = ProjectManager:dataOf(project)
    if not data or not data:isOpen() then return 0 end
    local paid = ProjectManager:pay(project, ship, ProjectMethods.photoPay(data, score), "contract", true)
    ProjectManager:finish(project, "done")
    return paid
end

---The open contracts of a kind, keyed `station:item`, each `{ project, data, fee }`: the best paying
---one of each key, of those `ship` may take (`mayTake`) when it is given.
---@param kind string
---@param ship Entity|nil
---@param sold integer|nil
---@return table<string, table>
function ProjectMethods.contracts(kind, ship, sold)
    local found = {}
    for project, data in Registry:view(ProjectComponent) do
        local c = data:isOpen() and data.contract
        if c and c.kind == kind and c.fee > 0 and (not ship or ProjectMethods.mayTake(data, ship, sold)) then
            local key = c.station .. ":" .. c.item
            local best = found[key]
            if not best or c.fee > best.fee then found[key] = { project = project, data = data, fee = c.fee } end
        end
    end
    return found
end

return ProjectMethods

local Registry = require("Core.ECS.Registry")
local Entity = require("Core.ECS.Entity")
local ProjectComponent = require("Modules.Projects.Components.ProjectComponent")
local ProjectManager = require("Modules.Projects.Managers.ProjectManager")
local ProjectMethods = require("Modules.Projects.Managers.ProjectMethods")
local ProjectDefs = require("Shared.Definitions.ProjectDefs")
local PlayerManager = require("Modules.Player.Managers.PlayerManager")
local EntityName = require("Shared.Helpers.EntityName")

-- Design: doc/script/player.md

---The player and projects: the contracts on the job board the player's ship may take (`open`), and
---the projects the player sets (`create`, `own`, `cancel`), owned by the player entity and funded
---from their account.
---
---Of the contracts, a haul or a recovery pays when the player sells the item to the station's bid
---(`PlayerTrade`), a bounty when the player's ship hit the target last before it went, a rescue when the
---player drove the attacker off (`RescueProjectSystem`), and a patrol, sweep or escort once the player
---has taken it (`accept`) and served it (`PlayerContractSystem`).
---@class PlayerContracts
local PlayerContracts = Class("PlayerContracts", function(self) end)

---@param id integer|nil
---@return string
local function nameOf(id)
    local entity = id and Entity(id)
    local own = EntityName.within(entity, tostring(id))
    if own == "you" then return own end
    -- A place as the player knows it: a station not yet found is "an unknown station".
    local DiscoveryThings = require("Modules.Discovery.Managers.DiscoveryThings")
    if not entity or not Registry:hasEntity(entity) then return own end
    return DiscoveryThings.shownName(entity, own) or ("an unknown " .. (DiscoveryThings.whatOf(entity) or "place"))
end

---@class PlayerContractRow
---@field kind string "haul", "bounty", "patrol", "sweep", "escort", "rescue", "scout" or "recover"
---@field project Entity
---@field owner string Who posted it
---@field text string One line: what, where, the pay
---@field pay number A unit for a haul, else the job's
---@field units integer|nil A haul's units the player's ship can deliver of what is still wanted
---@field total number|nil A haul's fee for those units
---@field playable boolean Whether the player can do it now (haul, bounty)

---The open contracts the player's ship may take (`ProjectMethods.mayTake`, which asks that the issuer's realm
---stands well enough with the player, `Reputation:mayServe`), best paying first.
---@return PlayerContractRow[]
function PlayerContracts:open()
    local ship = PlayerManager:getShip()
    if not ship then return {} end
    local rows = {}
    for project, data in Registry:view(ProjectComponent) do
        local c = data:isOpen() and data.contract
        if c and data.ownerId ~= (PlayerManager:getPlayer() or {}).id and ProjectMethods.mayTake(data, ship) then
            local row = { kind = c.kind, project = project, owner = nameOf(data.ownerId), playable = false, pay = 0 }
            if c.kind == "haul" and c.fee > 0 then
                row.pay, row.playable = c.fee, true
                -- What it pays in all: the fee for the units still wanted, as far as the ship's hold
                -- carries them (by mass).
                local definition = require("Shared.Registries.Items"):getDefinition(c.item)
                local wanted = ProjectMethods.stillWanted(data)
                local inventory = ship:get(require("Modules.Economy.Components").Inventory)
                local mass = definition and definition.mass or 1
                local room = inventory and math.floor(inventory:getCapacity() / math.max(mass, 1e-6)) or wanted
                row.units = math.min(wanted, room)
                row.total = row.units * c.fee
                row.text = string.format("Deliver %s to %s: +%d a unit over its bid",
                    require("Modules.Player.Managers.PlayerTrade"):itemName(c.item),
                    nameOf(c.station), c.fee)
            elseif c.kind == "bounty" and c.entity ~= ship.id and data.target.offender ~= "player" then
                row.pay, row.playable = c.payout, true
                row.text = string.format("Bounty on %s: %d", nameOf(c.entity), c.payout)
            elseif c.kind == "patrol" then
                row.pay, row.playable = c.payout, true
                row.text = string.format("Patrol at %s: %d a ship, %d slots", nameOf(c.station), c.payout, c.slots)
            elseif c.kind == "sweep" then
                row.pay, row.playable = c.payout, true
                local number = require("Modules.Factions.Systems.ThreatSystem").numberOf(c.spot)
                row.text = string.format("%s at hotspot %d: %d a ship", c.defense and "Defense" or "Sweep",
                    number, c.payout)
            elseif c.kind == "scout" then
                row.pay, row.playable = c.payout, true
                row.text = string.format("Explore the region at %.0f, %.0f, %.0f (within %.0f): %d", c.x, c.y, c.z, c.radius, c.payout)
            elseif c.kind == "recover" and c.fee > 0 then
                local left = data.target.quantity - (data.target.recovered or 0)
                row.pay, row.playable, row.units = c.fee, true, left
                row.text = string.format("Recover %d %s from a wreck in the marked region, to %s: +%d a unit",
                    left, require("Modules.Player.Managers.PlayerTrade"):itemName(c.item), nameOf(c.station), c.fee)
            elseif c.kind == "escort" then
                row.pay, row.playable = c.payout, true
                row.text = string.format("Escort %s: %d", nameOf(c.ward), c.payout)
            elseif c.kind == "rescue" and not data.target.safe
                and not require("Modules.Projects.Systems.RescueProjectSystem"):againstPlayer(data) then
                row.pay, row.playable = c.payout, true
                row.text = string.format("Save %s from its attacker: %d", nameOf(c.ward), c.payout)
            elseif c.kind == "photo" then
                row.pay, row.playable = c.payout, true
                row.text = string.format("Photograph %s for %s: up to %d",
                    require("Modules.Missions.Sources.PhotoMissions").describe(c), nameOf(c.station), c.payout)
            end
            if row.text then rows[#rows + 1] = row end
        end
    end
    table.sort(rows, function(a, b) return a.pay > b.pay end)
    return rows
end

-- A taken contract lapses unserved after this many times its duration (an escort's: `escortS`), at
-- least `minLapseS`.
PlayerContracts.lapseFactor = 4
PlayerContracts.minLapseS = 600

---Takes a patrol, sweep or escort contract (a row of `open`) for the player's ship: it holds the
---contract's slot and is paid once served (`PlayerContractSystem`). False for another kind, or while
---the ship has a contract already.
---@param row PlayerContractRow
---@return boolean
function PlayerContracts:accept(row)
    local ship = PlayerManager:getShip()
    local data = row and row.project and row.project:get(ProjectComponent)
    local c = data and data:isOpen() and data.contract
    if not ship or not c or self:current() then return false end
    if c.kind ~= "patrol" and c.kind ~= "sweep" and c.kind ~= "escort" then return false end
    local key = c.kind == "patrol" and ("patrol:" .. c.station) or ("sweep:" .. (c.spot or c.ward))
    local duration = c.duration or ProjectMethods.Security.escortS
    local now = require("Modules.Economy.Systems.MarketplaceSystem"):now()
    ship:add(require("Modules.Player.Components").Contract({
        kind = c.kind, projectId = row.project.id, ownerId = data.ownerId, key = key,
        stationId = c.station, spotId = c.spot, wardId = c.ward, payout = c.payout, duration = duration,
        expiresAt = now + math.max(self.minLapseS, duration * self.lapseFactor),
    }))
    require("Modules.Economy.Systems.EconomyAgentSystem"):setExternalClaim("player", key, 1)
    Log.Info("Player: took a %s contract for %d", c.kind, c.payout)
    require("Shared.Helpers.WorldEvents"):report("ContractTaken",
        { ship = ship, project = row.project, contractKind = c.kind })
    return true
end

---The contract the player has taken, or nil.
---@return PlayerContractComponent|nil
function PlayerContracts:current()
    local ship = PlayerManager:getShip()
    return ship and ship:get(require("Modules.Player.Components").Contract) or nil
end

---Gives up the taken contract, unpaid.
---@return boolean
function PlayerContracts:abandon()
    local ship, contract = PlayerManager:getShip(), self:current()
    if not contract then return false end
    require("Modules.Player.Systems.PlayerContractSystem"):drop(ship, contract, "given up")
    return true
end

---Sets a project for the player: a `ProjectDefs` kind with its target, a budget out of the player's
---account and who may take its contracts (`ProjectDefs.Takers`; anyone by default).
---@param spec { kind: string, target: table, budget: number|nil, takers: string|nil, failIf: table|nil, nextSpec: ProjectSpec|nil }
---@return Entity|nil project Nil for an unknown kind, or with no player
function PlayerContracts:create(spec)
    local player = PlayerManager:getPlayer()
    if not player or not ProjectDefs.get(spec.kind) then return nil end
    return ProjectManager:create({ kind = spec.kind, ownerId = player.id, target = spec.target, budget = spec.budget,
        takers = spec.takers or ProjectDefs.Takers.Anyone, failIf = spec.failIf, nextSpec = spec.nextSpec })
end

---Sets an Escort project for the ship the player flies: hired escorts (or the player's own, with
---`takers` own) fly with it until `seconds` from now, paid `budget` in all out of the player's account.
---@param seconds number
---@param budget number
---@param takers string|nil `ProjectDefs.Takers`; anyone by default
---@return Entity|nil project
function PlayerContracts:escortMe(seconds, budget, takers)
    local spec = self:escortSpec(seconds, budget, takers)
    return spec and self:create(spec)
end

---The spec of an Escort project for the ship the player flies, as `escortMe` sets it: it fails when
---the ship is gone, and (with `giveUpAt`) at that economy time.
---@param seconds number
---@param budget number
---@param takers string|nil `ProjectDefs.Takers`; anyone by default
---@param giveUpAt number|nil
---@return table|nil spec Nil with no ship
function PlayerContracts:escortSpec(seconds, budget, takers, giveUpAt)
    local ship = PlayerManager:getShip()
    if not ship then return nil end
    local now = require("Modules.Economy.Systems.MarketplaceSystem"):now()
    local failIf = { "Gone", entity = ship.id }
    if giveUpAt then failIf = { "Any", failIf, { "After", time = giveUpAt } } end
    return { kind = "Escort", budget = budget, takers = takers,
        target = { ward = ship.id, untilTime = now + seconds }, failIf = failIf }
end

---The player's projects, open or ended (until forgotten).
---@return Entity[]
function PlayerContracts:own()
    local player = PlayerManager:getPlayer()
    if not player then return {} end
    local list = {}
    for _, project in ipairs(ProjectManager:all()) do
        if ProjectManager:dataOf(project).ownerId == player.id then list[#list + 1] = project end
    end
    return list
end

---Calls off one of the player's projects: what its escrow holds comes back.
---@param project Entity
---@return boolean
function PlayerContracts:cancel(project)
    local player = PlayerManager:getPlayer()
    local data = ProjectManager:dataOf(project)
    if not player or not data or data.ownerId ~= player.id or not data:isOpen() then return false end
    ProjectManager:finish(project, "cancelled")
    return true
end

return PlayerContracts()

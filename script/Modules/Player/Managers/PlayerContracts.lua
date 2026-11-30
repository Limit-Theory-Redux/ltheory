local Registry = require("Core.ECS.Registry")
local Entity = require("Core.ECS.Entity")
local Items = require("Shared.Registries.Items")
local NameComponent = require("Modules.Core.Components.NameComponent")
local ProjectComponent = require("Modules.Projects.Components.ProjectComponent")
local ProjectManager = require("Modules.Projects.Managers.ProjectManager")
local ProjectMethods = require("Modules.Projects.Managers.ProjectMethods")
local ProjectDefs = require("Shared.Definitions.ProjectDefs")
local PlayerManager = require("Modules.Player.Managers.PlayerManager")

-- Design: doc/script/player.md

---The player and projects: the contracts on the job board the player's ship may take (`open`), and
---the projects the player sets (`create`, `own`, `cancel`), owned by the player entity and funded
---from their account. What the Projects screen reads and calls.
---
---Of the contracts, a haul pays when the player sells the item to the station's bid (`PlayerTrade`),
---and a bounty when the player's ship hit the target last before it went; patrols, sweeps and escorts
---are listed but only NPC captains take them for now.
---@class PlayerContracts
local PlayerContracts = Class("PlayerContracts", function(self) end)

---@param id integer|nil
---@return string
local function nameOf(id)
    local entity = id and Entity(id)
    local name = entity and Registry:hasEntity(entity) and entity:get(NameComponent)
    return name and name:getName() or tostring(id)
end

---@class PlayerContractRow
---@field kind string "haul", "bounty", "patrol", "sweep" or "escort"
---@field project Entity
---@field owner string Who posted it
---@field text string One line: what, where, the pay
---@field pay number A unit for a haul, else the job's
---@field units integer|nil A haul's units the player's ship can deliver of what is still wanted
---@field total number|nil A haul's fee for those units
---@field playable boolean Whether the player can do it now (haul, bounty)

---The open contracts the player's ship may take (`ProjectMethods.mayTake`), best paying first.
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
                local definition = Items:getDefinition(c.item)
                row.pay, row.playable = c.fee, true
                -- What it pays in all: the fee for the units still wanted, as far as the ship's hold
                -- carries them (by mass).
                local wanted = ProjectMethods.stillWanted(data)
                local inventory = ship:get(require("Modules.Economy.Components").Inventory)
                local mass = definition and definition.mass or 1
                local room = inventory and math.floor(inventory:getCapacity() / math.max(mass, 1e-6)) or wanted
                row.units = math.min(wanted, room)
                row.total = row.units * c.fee
                row.text = string.format("Deliver %s to %s: +%d a unit over its bid", definition and definition.name or c.item,
                    nameOf(c.station), c.fee)
            elseif c.kind == "bounty" then
                row.pay, row.playable = c.payout, true
                row.text = string.format("Bounty on %s: %d", nameOf(c.entity), c.payout)
            elseif c.kind == "patrol" then
                row.pay = c.payout
                row.text = string.format("Patrol at %s: %d a ship, %d slots", nameOf(c.station), c.payout, c.slots)
            elseif c.kind == "sweep" then
                row.pay = c.payout
                row.text = string.format("%s at hotspot %d: %d a ship", c.defense and "Defense" or "Sweep", c.spot, c.payout)
            elseif c.kind == "scout" then
                row.pay, row.playable = c.payout, true
                row.text = string.format("Explore the region at %.0f, %.0f, %.0f (within %.0f): %d", c.x, c.y, c.z, c.radius, c.payout)
            elseif c.kind == "escort" then
                row.pay = c.payout
                row.text = string.format("Escort %s: %d", nameOf(c.ward), c.payout)
            end
            if row.text then rows[#rows + 1] = row end
        end
    end
    table.sort(rows, function(a, b) return a.pay > b.pay end)
    return rows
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
    local ship = PlayerManager:getShip()
    if not ship then return nil end
    local now = require("Modules.Economy.Systems.MarketplaceSystem"):now()
    return self:create({ kind = "Escort", budget = budget, takers = takers,
        target = { ward = ship.id, untilTime = now + seconds }, failIf = { "Gone", entity = ship.id } })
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

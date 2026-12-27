local Registry = require("Core.ECS.Registry")
local Constructs = require("Modules.Constructs.Components")
local Drones = require("Modules.Drones.Components")
local Economy = require("Modules.Economy.Components")
local NameComponent = require("Modules.Core.Components.NameComponent")
local AccountManager = require("Modules.Economy.Managers.AccountManager")
local ProjectManager = require("Modules.Projects.Managers.ProjectManager")
local PlayerManager = require("Modules.Player.Managers.PlayerManager")

-- Design: doc/script/player.md

---The stations the player owns: their money, moved between a station's account and the player's; what guards them,
---and whether they hire guards. What they build and how they grow is `ConstructionSites`', through the player's
---operations (`PlayerOperations`).
---@class PlayerStations
local PlayerStations = {}

-- The ledger's category of money the player moves in or out of a station of theirs.
PlayerStations.category = "stations"

---Whether a station is the player's own, and working.
---@param station Entity|nil
---@return boolean
function PlayerStations.isOwn(station)
    local player = PlayerManager:getPlayer()
    local ownership = player and station and Registry:hasEntity(station) and station:get(Economy.Ownership)
    return ownership ~= nil and ownership ~= false and ownership:getOwner() == player.id
        and station:get(Economy.Production) ~= nil and station:get(Constructs.SpaceStation) ~= nil
end

---The player's working stations in the system, by name.
---@return Entity[]
function PlayerStations.here()
    local list = {}
    for station in Registry:view(Constructs.SpaceStation) do
        if PlayerStations.isOwn(station) then list[#list + 1] = station end
    end
    local function nameOf(station)
        local name = station:get(NameComponent)
        return name and name:getName() or ""
    end
    table.sort(list, function(a, b)
        local an, bn = nameOf(a), nameOf(b)
        if an ~= bn then return an < bn end
        return a.id < b.id
    end)
    return list
end

---@class PlayerStationRow
---@field station Entity|nil Nil for one in another system: its money can't be moved from here
---@field name string
---@field where string|nil The other system's name
---@field credits number What its account holds
---@field rate number|nil What it earns, credits an hour; nil for one away that an older save kept

---The player's stations and their money: those here, then those in other systems (`FarAssets`).
---@return PlayerStationRow[]
function PlayerStations.rows()
    local rows = {}
    for _, station in ipairs(PlayerStations.here()) do
        local name = station:get(NameComponent)
        rows[#rows + 1] = { station = station, name = name and name:getName() or "Station",
            credits = AccountManager:balanceOf(station), rate = AccountManager:earningRate(station) * 3600 }
    end
    for _, far in ipairs(require("Modules.Player.Managers.FarAssets"):stations()) do
        rows[#rows + 1] = { name = far.name, where = far.where, credits = far.credits, rate = far.rate }
    end
    return rows
end

---What the player's stations hold in their accounts, all together.
---@return number
function PlayerStations.worth()
    local sum = 0
    for _, row in ipairs(PlayerStations.rows()) do sum = sum + row.credits end
    return sum
end

---Moves money between the player and a station of theirs here: into it when `amount` is positive, out of it when
---negative. No more than the giver holds; the player's pools (`PlayerOperations`) stay whole.
---@param station Entity
---@param amount number
---@return number moved Signed as `amount`
function PlayerStations.move(station, amount)
    if not PlayerStations.isOwn(station) or amount == 0 then return 0 end
    local own, theirs = AccountManager:accountOf(PlayerManager:getPlayer()), AccountManager:accountOf(station)
    local from, to, held = own, theirs, 0
    if amount > 0 then
        held = require("Modules.Player.Managers.PlayerOperations"):freeCredits()
    else
        from, to, held = theirs, own, AccountManager:balanceOf(station)
    end
    local sum = math.floor(math.min(math.abs(amount), held))
    if sum <= 0 or not AccountManager:transfer(from, to, sum, PlayerStations.category) then return 0 end
    return amount > 0 and sum or -sum
end

---Whether a station hires guards out of its takings (`SecurityProjectSystem`).
---@param station Entity
---@return boolean
function PlayerStations.hiresGuards(station)
    local data = station:get(Constructs.SpaceStation)
    return data ~= nil and not data.noGuards
end

---Has a station of the player's hire guards out of its takings, or stop.
---@param station Entity
---@param hire boolean
function PlayerStations.setHiresGuards(station, hire)
    if not PlayerStations.isOwn(station) then return end
    require("Modules.Projects.Systems.SecurityProjectSystem"):setHiring(station, hire)
end

---@class StationDefence
---@field guns integer
---@field drones integer Aboard and out
---@field guards integer Ships on patrol at it
---@field setAside number What its own projects hold for guards

---What guards a station now.
---@param station Entity
---@return StationDefence
function PlayerStations.defence(station)
    local out = { guns = 0, drones = 0, guards = 0, setAside = 0 }
    for _, entry in ipairs(require("Modules.Spawning.Systems.SpawnerSystem"):getStations()) do
        if entry.entity == station then out.guns = entry.battery and entry.battery.mountCount or 0 end
    end
    local bay = station:get(Drones.DroneBay)
    if bay then out.drones = bay.aboard + #bay.out end
    for _, agent in Registry:iterEntities(Economy.EconomyAgent) do
        local job = agent.job
        if job and job.kind == "patrol" and job.destination == station.id then out.guards = out.guards + 1 end
    end
    for _, kind in ipairs({ "Secure", "Guard" }) do
        for _, project in ipairs(ProjectManager:openOf(station.id, kind)) do
            out.setAside = out.setAside + ProjectManager:dataOf(project).escrow
        end
    end
    return out
end

return PlayerStations

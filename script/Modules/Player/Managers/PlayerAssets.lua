local Registry = require("Core.ECS.Registry")
local Economy = require("Modules.Economy.Components")
local CoreComponents = require("Modules.Core.Components")
local Construction = require("Modules.Construction.Components")
local ConstructsComponents = require("Modules.Constructs.Components")
local NameComponent = require("Modules.Core.Components.NameComponent")
local QueryKinds = require("Shared.Query.QueryKinds")
local ShipKinds = require("Shared.Definitions.ShipKindDefs")
local PlayerManager = require("Modules.Player.Managers.PlayerManager")
local PlayerFleet = require("Modules.Player.Managers.PlayerFleet")

-- Design: doc/script/player.md

---Everything the player has in the live star system, as one list the flight HUD and the map read:
---the ship they fly, the ships of their fleet (`PlayerFleet`), those a realm lent them, and any station that is
---theirs. A row
---carries what the views show of it (what it is, what it does, its hull, how far it is) and the
---entity, so a view can select it, give it orders or fly to it.
---
---The list is made at most every `REFRESH_S` of wall-clock time and kept: the HUD and the map ask for
---it every frame, and building it walks the spawner's ships and the stations.
---@class PlayerAssets
local PlayerAssets = Class("PlayerAssets", function(self)
    self.rows = {}
    self.builtAt = -math.huge
    self.ownIds = {}
    ---@type table<integer, PlayerAssetRow>
    self.rowById = {}
end)

local REFRESH_S = 0.5

---@class PlayerAssetRow
---@field entity Entity
---@field kind "flagship"|"ship"|"station"
---@field name string
---@field class string What it is: a ship's kind, "Station"
---@field activity string What it does now
---@field orders string|nil A fleet ship's standing orders (`EconomyAgentComponent.Orders`)
---@field earned number What it has earned the player
---@field cargo integer Units held
---@field hull number Its hull's health, 0..1
---@field lent boolean|nil A realm's ship, lent to the player: it takes their direct orders, not standing ones
---@field distance number|nil From the ship the player flies, game units
---@field armed boolean
---@field miner boolean
---@field projectId integer|nil
---@field command string|nil A fleet ship's direct order (`AgentCommands`)
---@field state integer|nil Its captain's state (`Enums.EconomyAgentState`)
---@field does string|nil What it does, as its captain says it (`reasonOf`)
---@field why string|nil Why (`reasonOf`)
---@field whyShort string|nil The same in a few words, for a ship that waits
---@field said { w: number, lines: string[] }|nil Both as a card shows them, `w` wide
---@field item integer|nil The goods its captain's job is about
---@field hold number|nil How full a fleet ship's hold is, 0..1
---@field site { built: number, waits: boolean }|nil A station still being built: the share done, and whether goods are missing

---@param entity Entity
---@return number
local function hullOf(entity)
    local health = entity:get(CoreComponents.Health)
    if not health then return 1 end
    return Math.Clamp(health:getCurrentHealth() / math.max(1e-6, health:getMaxHealth()), 0, 1)
end

---An entity's own name, or nil while nothing has named it.
---@param entity Entity
---@return string|nil
local function nameOf(entity)
    local c = entity:get(NameComponent)
    return c and c:getOwnName()
end

---How far a station that is still being built is; nil for a finished one. It waits for goods when what lies there is
---built in and more is missing.
---@param station Entity
---@return { built: number, waits: boolean }|nil
local function siteOf(station)
    if not station:get(Construction.ConstructionSite) then return nil end
    local state = require("Modules.Construction.Managers.ConstructionSites").stateOf(station)
    return { built = state.total > 0 and math.min(1, state.built / state.total) or 1,
        waits = #state.missing > 0 and state.delivered - state.built < 1e-3 * math.max(1, state.total) }
end

---Rebuilds the list now.
function PlayerAssets:rebuild()
    local rows, ids = {}, {}
    local player, flagship = PlayerManager:getPlayer(), PlayerManager:getShip()
    self.rows, self.ownIds, self.rowById, self.builtAt = rows, ids, {}, Engine:getTime()
    if not player then return end
    local here = flagship and Registry:hasEntity(flagship) and QueryKinds.positionOf(flagship) or nil
    local function distanceTo(entity)
        local p = here and QueryKinds.positionOf(entity)
        return p and here:distance(p) or nil
    end
    if flagship and Registry:hasEntity(flagship) then
        ids[flagship.id] = true
        local data = flagship:get(ConstructsComponents.ShipData)
        local units = 0
        for _, count in pairs((PlayerManager:cargo())) do units = units + count end
        rows[#rows + 1] = {
            entity = flagship, kind = "flagship", name = nameOf(flagship) or "Your ship",
            class = data and data:getClass() and tostring(data:getClass()) or "Ship", activity = "Flown by you",
            earned = 0, cargo = units, hull = hullOf(flagship), distance = 0, armed = true, miner = true,
        }
    end
    local lent, fleet = PlayerFleet:lentShips(), PlayerFleet:ships()
    local owned = #fleet
    for _, row in ipairs(lent) do fleet[#fleet + 1] = row end
    for i, row in ipairs(fleet) do
        local kind = ShipKinds[row.kind] or {}
        ids[row.ship.id] = true
        rows[#rows + 1] = {
            entity = row.ship, kind = "ship", name = row.name,
            class = (kind.name or row.kind) .. (i > owned and ", lent" or ""), lent = i > owned,
            activity = row.activity, orders = row.orders, earned = row.earned, cargo = row.cargo,
            hull = hullOf(row.ship), distance = distanceTo(row.ship), armed = kind.armed == true,
            miner = kind.miningLaser == true, projectId = row.projectId, command = row.command, state = row.state,
            item = row.item,
            hold = row.cargoCapacity and row.cargoCapacity > 0 and Math.Clamp(row.cargoMass / row.cargoCapacity, 0, 1) or nil,
        }
    end
    for station in Registry:view(ConstructsComponents.SpaceStation) do
        local ownership = station:get(Economy.Ownership)
        if ownership and ownership:getOwner() == player.id and not station:get(Construction.Depot) then
            ids[station.id] = true
            local site = siteOf(station)
            rows[#rows + 1] = {
                entity = station, kind = "station", name = nameOf(station) or "Station", class = "Station",
                activity = not site and "Operating" or string.format("%d %% built%s", math.floor(site.built * 100 + 0.5),
                    site.waits and ", waits for goods" or ""), site = site, earned = 0, cargo = 0,
                hull = hullOf(station), distance = distanceTo(station), armed = false, miner = false,
            }
        end
    end
    for _, row in ipairs(rows) do self.rowById[row.entity.id] = self.rowById[row.entity.id] or row end
end

---The player's assets, the ship they fly first, then their fleet in the order it was bought, then
---their stations. Rebuilt when the last list is older than `REFRESH_S`, when one of its entities is
---gone (destroyed, or left with the system), or with `fresh`.
---@param fresh boolean|nil
---@return PlayerAssetRow[]
function PlayerAssets:list(fresh)
    local stale = fresh or Engine:getTime() - self.builtAt > REFRESH_S
    if not stale then
        for _, row in ipairs(self.rows) do
            if not Registry:hasEntity(row.entity) then stale = true break end
        end
    end
    if stale then self:rebuild() end
    return self.rows
end

---How many assets the player has beside the ship they fly.
---@return integer
function PlayerAssets:count()
    local n = 0
    for _, row in ipairs(self:list()) do
        if row.kind ~= "flagship" then n = n + 1 end
    end
    return n
end

---Whether `entity` is on the player's list (as of the last one): theirs, or lent to them.
---@param entity Entity|nil
---@return boolean
function PlayerAssets:owns(entity)
    self:list()
    return entity ~= nil and self.ownIds[entity.id] == true
end

---What `owns` tells, for many entities at once: the ids on the list.
---@return table<integer, boolean>
function PlayerAssets:ids()
    self:list()
    return self.ownIds
end

---The row of `entity`, or nil when it is not on the player's list.
---@param entity Entity|nil
---@return PlayerAssetRow|nil
function PlayerAssets:rowOf(entity)
    if not entity then return nil end
    self:list()
    return self.rowById[entity.id]
end

---What a fleet ship of the list does and why (`AgentReasons`), in words made once a rebuild; `why` nil when no
---reason is known.
---@param row PlayerAssetRow
---@return string does
---@return string|nil why
---@return string|nil short Why in a few words, for a ship that waits
function PlayerAssets.reasonOf(row)
    if not row.does then
        local does, why, short = require("Modules.Economy.Managers.AgentReasons").of(row.entity)
        row.does, row.why, row.whyShort = does or row.activity, why, short
    end
    return row.does, row.why, row.whyShort
end

---The standing orders a fleet ship can take, as `PlayerFleet:setOrders` names them, with a short
---label and whether this ship can carry them out (escort needs weapons, mining a laser). A lent one takes none.
---@param row PlayerAssetRow
---@return { [1]: string, [2]: string, [3]: boolean }[]
function PlayerAssets.ordersFor(row)
    if row.lent then return {} end
    return {
        { "any", "ANY", true }, { "trade", "TRADE", true }, { "mine", "MINE", row.miner },
        { "security", "PATROL", true }, { "escort", "ESCORT", row.armed },
    }
end

---Gives a fleet ship standing orders (`PlayerFleet:setOrders`); the list shows them at once.
---@param entity Entity
---@param orders string
---@return boolean
function PlayerAssets:setOrders(entity, orders)
    local ok = PlayerFleet:setOrders(entity, orders)
    if ok then self:rebuild() end
    return ok
end

---Forgets the list (another game, or another system).
function PlayerAssets:clear()
    self.rows, self.ownIds, self.rowById, self.builtAt = {}, {}, {}, -math.huge
end

return PlayerAssets()

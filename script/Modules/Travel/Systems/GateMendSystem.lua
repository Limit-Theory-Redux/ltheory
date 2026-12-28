local Registry = require("Core.ECS.Registry")
local Items = require("Shared.Registries.Items")
local EntityPosition = require("Shared.Helpers.EntityPosition")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local Economy = require("Modules.Economy.Components")
local InventoryManager = require("Modules.Economy.Managers.InventoryManager")
local GateManager = require("Modules.Travel.Managers.GateManager")
local PlayerCalls = require("Modules.Player.Managers.PlayerCalls")
local PlayerManager = require("Modules.Player.Managers.PlayerManager")
local ProjectManager = require("Modules.Projects.Managers.ProjectManager")
local ProjectMethods = require("Modules.Projects.Managers.ProjectMethods")
local Ways = require("Shared.History.Ways")

-- Design: doc/script/travel-and-weather.md

---Gates that the player builds: a derelict one mended, or a new pair where a way has none. Whoever brings the goods to
---one end opens the way, both ends of it, for everyone. They are given out of a ship's hold beside the gate, or at the
---place it will stand at the system's edge, in as many trips as it takes; once they are all there, both ends are built
---for a while. What was brought is kept with the way in the history (`CivWay.brought`), so it waits while its builder
---is away. A new pair takes an expedition ship of the owner's near, which has the drones to begin one. A `MendGate`
---project shows how far it is. The history's realms pay theirs out of their frontier fund (`CivSpreadProcess`), and in
---the running game out of what they save for expeditions (`ExpeditionSystem`).
---@class GateMendSystem
---@overload fun(self: GateMendSystem): GateMendSystem class internal
---@overload fun(): GateMendSystem class external
local GateMendSystem = Class("GateMendSystem", function(self)
    self.game = nil
end)

local function config() return Config.game.mendGate end

---@param game LimitTheoryRedux
function GateMendSystem:setGame(game)
    self.game = game
end

---@return CivModel|nil
local function history()
    local last = require("Modules.History").Genesis.last
    return last and last.model
end

---Whether a way has no gates that could be mended: it takes a new pair.
---@param way CivWay
---@return boolean
local function isNew(way) return way.state == "none" or way.isNew == true end

---The goods a way's gates take, in the order they are listed.
---@param way CivWay
---@return { item: ItemDefinition, count: integer }[]
function GateMendSystem.bill(way)
    local goods, times = {}, isNew(way) and config().newX or 1
    for _, part in ipairs(config().goods) do
        goods[#goods + 1] = { item = Items[part[1]][part[2]], count = math.ceil(part[3] * times) }
    end
    return goods
end

---What a way still misses, and the share of the goods' worth that is there.
---@param way CivWay
---@return { item: ItemDefinition, count: integer }[] missing, number share
function GateMendSystem.missing(way)
    local MarketplaceSystem = require("Modules.Economy.Systems.MarketplaceSystem")
    local missing, there, total = {}, 0, 0
    for _, g in ipairs(GateMendSystem.bill(way)) do
        local has = math.min(g.count, way.brought and way.brought[g.item.name] or 0)
        local price = MarketplaceSystem:getStartPrice(g.item.id)
        there, total = there + has * price, total + g.count * price
        if has < g.count then missing[#missing + 1] = { item = g.item, count = g.count - has } end
    end
    return missing, total > 0 and there / total or 1
end

---Whether an expedition ship of the owner's is near, or `ship` is one: it can begin a new pair of gates.
---@param ship Entity
---@param ownerId integer
---@return boolean
local function mayBegin(ship, ownerId)
    local at, reach = EntityPosition.Get(ship), ScaleConfig:toGameUnits(Config.game.wormholeDrive.fleetM, "starSystem")
    for other, drive in Registry:view(require("Modules.Travel.Components").WormholeDrive) do
        local own = other:get(Economy.Ownership)
        if drive.isSlow and (other.id == ship.id or own and own:getOwner() == ownerId
            and EntityPosition.Get(other):distance(at) <= reach) then return true end
    end
    return false
end

---The gate a ship is beside that takes goods, and its way: a derelict one, one begun, or the place of a new one at the
---system's edge.
---@param ship Entity
---@param ownerId integer
---@return GalaxyGate|nil record, integer|nil index The way's
function GateMendSystem:beside(ship, ownerId)
    local game, model = self.game, history()
    if not game or not game.gates or not model or not model.ways then return nil end
    local at, reach = EntityPosition.Get(ship), ScaleConfig:toGameUnits(config().reachM, "starSystem")
    for _, entity in pairs(game.gates) do
        local record = GateManager:recordOf(entity)
        local way = record and record.link and model.ways[record.link]
        if way and (record.state == "derelict" or record.state == "building" and way.isNew and not way.readyAt) then
            local mouth, radius = GateManager:mouthOf(entity)
            if at:distance(mouth) <= reach + radius then return record, record.link end
        end
    end
    -- (Under the open rule each link has the gates it should have.)
    if Ways.isOpen(model) then return nil end
    reach = ScaleConfig:toGameUnits(config().edgeM, "starSystem")
    for _, record in ipairs(GateManager.gates.bySystem[game.galaxySystem] or {}) do
        if record.state == "none" and at:distance((game:systemEdgeToward(record.toward))) <= reach then
            return mayBegin(ship, ownerId) and record or nil, record.link
        end
    end
    return nil
end

---The open project of an owner that mends a way.
---@param ownerId integer
---@param index integer
---@return Entity|nil
local function projectOf(ownerId, index)
    for _, project in ipairs(ProjectManager:openOf(ownerId, "MendGate")) do
        if ProjectManager:dataOf(project).target.way == index then return project end
    end
    return nil
end

---A way's goods as a few words: what it misses most of first.
---@param missing { item: ItemDefinition, count: integer }[]
---@return string
local function listed(missing)
    local words = {}
    for _, g in ipairs(missing) do words[#words + 1] = string.format("%d %s", g.count, g.item.name) end
    return table.concat(words, ", ")
end

---A ship beside a derelict gate gives what the gate misses out of its hold.
---@param ship Entity
---@param owner Entity Whose project it is
---@return integer given, { item: ItemDefinition, count: integer }[] missing What it misses then
function GateMendSystem:give(ship, owner)
    local record, index = self:beside(ship, owner.id)
    local model = history()
    local hold = ship:get(Economy.Inventory)
    if not record or not hold or not model then return 0, {} end
    local way, given = model.ways[index], 0
    for _, g in ipairs(self.missing(way)) do
        local units = math.min(g.count, InventoryManager:count(hold, g.item.id))
        if units > 0 and InventoryManager:remove(hold, g.item.id, units) then
            way.brought = way.brought or {}
            way.brought[g.item.name] = (way.brought[g.item.name] or 0) + units
            given = given + units
        end
    end
    local missing, share = self.missing(way)
    if given > 0 then
        if way.state == "none" then
            way.isNew, way.size = true, way.size or 1
            Ways.set(model, index, "building")
        end
        local project = projectOf(owner.id, index) or ProjectManager:create({ kind = "MendGate", ownerId = owner.id,
            target = { way = index, toward = record.toward } })
        local data = ProjectManager:dataOf(project)
        if data then data.target.share = share end
    end
    if #missing == 0 and not way.readyAt then
        local MarketplaceSystem = require("Modules.Economy.Systems.MarketplaceSystem")
        way.readyAt = MarketplaceSystem:now() + config().buildS / (way.isNew and 1 or config().newX)
        if way.state ~= "building" then Ways.set(model, index, "building") end
    end
    return given, missing
end

---The gates whose goods are all there open once they are built (`ExpeditionSystem` calls it, every few seconds).
---@param model CivModel
---@param now number
function GateMendSystem:tick(model, now)
    for index, way in ipairs(model.ways or {}) do
        if way.readyAt and (now >= way.readyAt or Ways.works(way.state)) then
            way.brought, way.readyAt, way.isNew, way.mended = nil, nil, nil, model.year
            if not Ways.works(way.state) then Ways.set(model, index, "active") end
            Log.Info("GateMend: the gates between systems %d and %d work", way.a, way.b)
        end
    end
end

---Shows the player's open work again after a jump or a load (projects end with the system they are in).
function GateMendSystem:enter()
    local game, model = self.game, history()
    local person = PlayerManager:getPlayer()
    if not game or not game.galaxySystem or not model or not model.ways or not person then return end
    for index, way in ipairs(model.ways) do
        if way.brought and not Ways.works(way.state) and (way.a == game.galaxySystem or way.b == game.galaxySystem)
            and not projectOf(person.id, index) then
            local _, share = self.missing(way)
            ProjectManager:create({ kind = "MendGate", ownerId = person.id,
                target = { way = index, toward = way.a == game.galaxySystem and way.b or way.a, share = share } })
        end
    end
end

-- MendGate: nothing to hire; its owner's ships bring the goods to the gate (`GateMendSystem:give`).
ProjectMethods.register("BringToGate", {
    usable = function(data) return data.target.way ~= nil end,
    start = function(_, data) data.note = "its goods are brought by ship" end,
    step = function(project, data)
        local model = history()
        local way = model and model.ways and model.ways[data.target.way]
        if not way then return ProjectManager:finish(project, "failed") end
        if way.readyAt then data.note = "both ends are being built" end
        -- A realm may have been faster.
        if Ways.works(way.state) then data.target.built = true end
    end,
})

---Beside a gate that takes goods the player gives what they carry for it, or asks what it needs.
---@param ship Entity
---@return PlayerCall|nil
local function mendCall(ship)
    local builder = PlayerManager:getPlayer()
    local record, index = GateMendSystem:beside(ship, builder and builder.id or ship.id)
    if not record then return nil end
    local missing, share = GateMendSystem.missing(history().ways[index])
    local hold, carries = ship:get(Economy.Inventory), false
    for _, g in ipairs(missing) do carries = carries or hold and InventoryManager:count(hold, g.item.id) > 0 end
    return {
        id = "mendGate",
        text = (record.state == "derelict" and "Derelict " or record.state == "none" and "Place for " or "Unfinished ")
            .. record.name,
        value = string.format("%d %%", math.floor(share * 100)),
        verb = carries and "give it goods" or "see what it needs",
        run = function()
            local InGame = require("UI.HmGui.Views.Gameplay.InGame")
            local person = PlayerManager:getPlayer()
            if not person or not Registry:hasEntity(ship) then return false end
            local given, left = GateMendSystem:give(ship, person)
            if given == 0 then
                InGame:noticef("The gate needs %s", listed(left))
            elseif #left > 0 then
                InGame:noticef("%d units given. It still needs %s", given, listed(left))
            else
                InGame:noticef("The gate has all it needs: both ends are being built")
            end
            return true
        end,
    }
end

GateMendSystem = GateMendSystem()
PlayerCalls:addSource(20, mendCall)

return GateMendSystem

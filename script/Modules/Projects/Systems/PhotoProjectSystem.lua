local Registry = require("Core.ECS.Registry")
local ProjectDefs = require("Shared.Definitions.ProjectDefs")
local PhotoSubjectDefs = require("Shared.Definitions.PhotoSubjectDefs")
local Query = require("Shared.Query.Query")
local AccountManager = require("Modules.Economy.Managers.AccountManager")
local MarketplaceSystem = require("Modules.Economy.Systems.MarketplaceSystem")
local PlayerManager = require("Modules.Player.Managers.PlayerManager")
local ProjectManager = require("Modules.Projects.Managers.ProjectManager")

-- Design: doc/script/projects.md, doc/script/missions.md

---Stations commission pictures: `firstS` after the player's ship appears and every `everyS` then, one
---station the player knows and that is not hostile opens a Photo project (at most `maxPerStation` open
---at one) for a subject of `PhotoSubjectDefs`: a body or station the player has located, or a storm or a
---battle whenever it comes. The fee is `fee` times the subject's rarity, at most `budgetShare` of the
---station's money; below `minFee` none is posted. A commission lapses after `lifeS`, or when its client
---or subject is gone.
---@class PhotoProjectSystem
local PhotoProjectSystem = Class("PhotoProjectSystem", function(self)
    self:registerVars()
    self:registerEvents()
end)

-- The candidates a subject's query gives at most.
local ALL = 100000

function PhotoProjectSystem:registerVars()
    self.firstS = 30
    self.everyS = 600
    self.maxPerStation = 2
    self.lifeS = 3600
    self.fee = 400
    self.budgetShare = 0.2
    self.minFee = 100
    self.untilPost = self.firstS
    ---@type Entity|nil The player's ship the timer runs for
    self.ship = nil
    -- Commissions posted: each draws its own numbers.
    self.posted = 0
end

function PhotoProjectSystem:registerEvents()
    EventBus:subscribe(Event.PreSim, self, self.onPreSim)
end

---@param e EventData
function PhotoProjectSystem:onPreSim(e)
    local ship = PlayerManager:getShip()
    if not ship then return end
    -- A new game starts its own count.
    if not self.ship or not Registry:hasEntity(self.ship) then self.untilPost = self.firstS end
    self.ship = ship
    self.untilPost = self.untilPost - e:deltaTime()
    if self.untilPost > 0 then return end
    self.untilPost = self.everyS
    self:post(ship)
end

---The open commissions: how many each client has, and which subjects are asked for.
local function openOnes()
    local perStation, asked = {}, {}
    for _, project in ipairs(ProjectManager:all()) do
        local data = ProjectManager:dataOf(project)
        if data.kind == "Photo" and data:isOpen() then
            perStation[data.ownerId] = (perStation[data.ownerId] or 0) + 1
            asked[data.target.subject .. ":" .. (data.target.entity or 0)] = true
        end
    end
    return perStation, asked
end

---The stations the player knows that would deal with them.
---@param ship Entity
---@return Entity[]
local function clients(ship)
    local ctx = Query.context({ player = ship })
    return Query.select({ kind = "station", known = "located",
        where = { { "hostileToPlayer", is = false } }, pick = ALL }, ctx)
end

---What a picture can be asked of now: each subject with the things it can be of (`false` for one not
---tied to a thing).
---@param ship Entity
---@param stations Entity[]
---@param asked table<string, boolean>
---@return { def: PhotoSubjectDef, things: (Entity|false)[] }[]
local function subjects(ship, stations, asked)
    local ctx = Query.context({ player = ship })
    local out = {}
    for _, def in ipairs(PhotoSubjectDefs.list) do
        local things
        if def.form == "body" then
            things = Query.select({ kind = "body", known = "located", where = def.where, pick = ALL }, ctx)
        elseif def.form == "station" then
            things = stations
        else
            things = { false }
        end
        local free = {}
        for _, thing in ipairs(things) do
            if not asked[def.id .. ":" .. (thing and thing.id or 0)] then free[#free + 1] = thing end
        end
        if #free > 0 then out[#out + 1] = { def = def, things = free } end
    end
    return out
end

---What `station` pays at most for a picture of this rarity; 0 when it can't.
---@param station Entity
---@param def PhotoSubjectDef
---@return integer
function PhotoProjectSystem:budgetOf(station, def)
    local budget = math.floor(math.min(self.fee * def.rarity,
        AccountManager:balanceOf(station) * self.budgetShare))
    return budget >= self.minFee and budget or 0
end

---Opens `station`'s commission for a picture of `def` (of `thing`, for a body or a station).
---@param station Entity
---@param def PhotoSubjectDef
---@param thing Entity|nil
---@return Entity|nil project
function PhotoProjectSystem:commission(station, def, thing)
    local budget = self:budgetOf(station, def)
    if budget <= 0 then return nil end
    local failIf = { "Any",
        { "After", time = MarketplaceSystem:now() + self.lifeS },
        { "Gone", entity = station.id } }
    if thing then failIf[#failIf + 1] = { "Gone", entity = thing.id } end
    return ProjectManager:create({
        kind = "Photo", ownerId = station.id, budget = budget, takers = ProjectDefs.Takers.Anyone,
        target = { station = station.id, subject = def.id, entity = thing and thing.id or nil },
        failIf = failIf,
    })
end

---Posts one commission, when a station can.
---@param ship Entity The player's
---@return Entity|nil project
function PhotoProjectSystem:post(ship)
    local perStation, asked = openOnes()
    local stations = clients(ship)
    local free = {}
    for _, station in ipairs(stations) do
        if (perStation[station.id] or 0) < self.maxPerStation then free[#free + 1] = station end
    end
    if #free == 0 then return nil end
    local options = subjects(ship, stations, asked)
    if #options == 0 then return nil end

    self.posted = self.posted + 1
    local rng = RNG.Create(ship.id * 7919 + self.posted * 104729)
    local option = options[rng:getInt(1, #options)]
    local thing = option.things[rng:getInt(1, #option.things)] or nil
    -- A station does not order its own picture.
    local others = {}
    for _, station in ipairs(free) do
        if not thing or station.id ~= thing.id then others[#others + 1] = station end
    end
    if #others == 0 then return nil end
    return self:commission(others[rng:getInt(1, #others)], option.def, thing)
end

return PhotoProjectSystem()

local Registry = require("Core.ECS.Registry")
local RadioLines = require("Config.Gen.Radio.RadioLines")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local QuickProfiler = require("Shared.Tools.QuickProfiler")
local EntityName = require("Shared.Helpers.EntityName")
local EntityPosition = require("Shared.Helpers.EntityPosition")
local WorldEvents = require("Shared.Helpers.WorldEvents")
local PhysicsComponents = require("Modules.Physics.Components")
local People = require("Modules.People.Components")
local PeopleManager = require("Modules.People.Managers.PeopleManager")
local PlayerManager = require("Modules.Player.Managers.PlayerManager")
local RadioSystem = require("Modules.Comms.Systems.RadioSystem")

for kind, line in pairs(require("Config.Gen.Radio.ReunionLines")) do RadioLines[kind] = line end

-- Design: doc/script/people.md ("Deeds")

---Captains who meet someone again. A captain who was saved from a raider, or gave up goods to one, keeps whom it
---was (`MemoryComponent.deeds`), whatever the Morale setting. When they are near each other again, no sooner than
---`laterS` after, the captain says so over the radio, once: thanks to one who saved them, a warning to the ships
---around about one who robbed them. It is the same for captains among themselves as with the player, who hears it
---if they are in range.
---
---One who meets the player again as a friend tells them of something: a signal nobody told them of, else work on
---the job board, which is offered as a mission.
---
---A deed is a person's: a player who goes on as someone else isn't known for it.
---
---Runs at PreSim: every `tickS` it looks at the captains who have a deed left to tell of, no other ship.
---@class ReunionSystem
---@overload fun(self: ReunionSystem): ReunionSystem class internal
---@overload fun(): ReunionSystem class external
local ReunionSystem = Class("ReunionSystem", function(self)
    self.profiler = QuickProfiler("ReunionSystem", false, false)
    self.tickS = 3
    self.laterS = 300
    self.nearM = 20e3
    self:clear()
    EventBus:subscribe(Event.PreSim, self, self.onPreSim)
    WorldEvents:subscribe("ShipSaved", function(e) self:keep(e.ship, "saved", e.by) end)
    WorldEvents:subscribe("RaidEnded", function(e)
        if e.outcome == "robbed" and e.raider then self:keep(e.ship, "robbed", e.raider) end
    end)
    WorldEvents:subscribe("Surrendered", function(e)
        if e.what ~= "ship" then self:keep(e.ship, "robbed", e.by) end
    end)
end)

---Economy seconds, by which deeds are kept.
---@return number
local function now() return require("Modules.Economy.Systems.MarketplaceSystem"):now() end

---Forgets whom it looks at, for a new world: they are found again by what they remember.
function ReunionSystem:clear()
    ---@type table<integer, boolean>|nil The people with a deed to tell of, by id; nil until they are looked for
    self.waiting = nil
    self.untilTick = 0
end

---Who flies a ship: the player, or its captain.
---@param ship Entity|nil
---@return Entity|nil person
function ReunionSystem.pilotOf(ship)
    if not ship then return nil end
    local flown = PlayerManager:getShip()
    if flown and flown.id == ship.id then return PlayerManager:getPlayer() end
    return PeopleManager:commanderOf(ship)
end

---The ship a person flies.
---@param person Entity
---@return Entity|nil
function ReunionSystem.shipOf(person)
    local player = PlayerManager:getPlayer()
    if player and player.id == person.id then return PlayerManager:getShip() end
    return PeopleManager:postOf(person)
end

---A ship's captain keeps what someone did to them.
---@param ship Entity
---@param deed DeedKind
---@param by Entity The ship that did it
function ReunionSystem:keep(ship, deed, by)
    local captain, person = ReunionSystem.pilotOf(ship), ReunionSystem.pilotOf(by)
    local memory = captain and captain:get(People.Memory)
    if not memory or not person or captain.id == person.id then return end
    memory:keepDeed({ deed = deed, byId = person.id, name = EntityName.kept(person, "Someone"), at = now() })
    if self.waiting then self.waiting[captain.id] = true end
end

---The people who have a deed to tell of, in the order of their ids.
---@return integer[]
function ReunionSystem:list()
    if not self.waiting then
        self.waiting = {}
        for person, memory in Registry:view(People.Memory) do
            if memory:untoldDeed() then self.waiting[person.id] = true end
        end
    end
    local ids = {}
    for id in pairs(self.waiting) do ids[#ids + 1] = id end
    table.sort(ids)
    return ids
end

---Something a friend tells the player: a signal they haven't heard of, else work. Nil when there is neither.
---@param ship Entity The player's
---@return { text: string, give: fun() }|nil
function ReunionSystem.tipFor(ship)
    local Discovery = require("Modules.Discovery.Components")
    local Knowledge = require("Modules.Discovery.Managers.Knowledge")
    local Level = require("Shared.Definitions.DiscoveryDefs").Level
    local here, best, least = EntityPosition.Get(ship), nil, math.huge
    if Knowledge:enabled() then
        for entity, signal in Registry:view(Discovery.Signal) do
            if signal.kind ~= "distress" and signal.kind ~= "storm" and not signal.examined
                and Knowledge:entityLevel(entity) < Level.Detected then
                local d = here:distance(EntityPosition.Get(entity))
                if d < least then best, least = entity, d end
            end
        end
    end
    if best then
        return { text = "We picked up a signal on our way. I'm sending you the area.", give = function()
            if Registry:hasEntity(best) then require("Modules.Discovery.Systems.SignalSystem"):tell(best) end
        end }
    end
    local ContractMissions = require("Modules.Missions.Sources.ContractMissions")
    local work, most
    for _, row in ipairs(require("Modules.Player.Managers.PlayerContracts"):open()) do
        local worth = row.total or row.pay * (row.units or 1)
        if row.playable and ContractMissions.trackable[row.kind] and not ContractMissions.missionOf(row.project)
            and (not most or worth > most or worth == most and row.project.id < work.project.id) then
            work, most = row, worth
        end
    end
    if not work then return nil end
    return { text = string.format("%s has work, if you want it.", work.owner), give = function()
        if Registry:hasEntity(work.project) then ContractMissions.offer(work.project, work.kind) end
    end }
end

---A captain tells of their latest deed if whoever did it is near.
---@param captain Entity
---@param at number
---@return boolean done Whether there is nothing left for them to tell
function ReunionSystem:look(captain, at)
    local memory = captain:get(People.Memory)
    local deed = memory and memory:untoldDeed()
    if not deed then return true end
    local person = Registry:alive(deed.byId)
    -- Someone else goes by that id now, or nobody.
    if not person or EntityName.kept(person, nil) ~= deed.name then
        deed.told = true
        return memory:untoldDeed() == nil
    end
    if at - deed.at < self.laterS then return false end
    local ship, other = PeopleManager:postOf(captain), ReunionSystem.shipOf(person)
    if not ship or not other or ship.id == other.id or not ship:get(PhysicsComponents.RigidBody)
        or not other:get(PhysicsComponents.RigidBody) or not RadioSystem:hears(ship, "open") then
        return false
    end
    local apart = EntityPosition.Get(ship):distance(EntityPosition.Get(other))
    if apart > ScaleConfig:toGameUnits(self.nearM, "starSystem") then return false end
    local flown = PlayerManager:getShip()
    local tip = deed.deed == "saved" and flown and other.id == flown.id and ReunionSystem.tipFor(flown) or nil
    RadioSystem:ask {
        kind = deed.deed == "saved" and "savedBefore" or "robbedBefore", sender = ship, other = other,
        names = { name = deed.name, tip = tip and tip.text or nil },
        onSpoken = function()
            deed.told = true
            if tip then tip.give() end
        end,
    }
    return false
end

---@param e EventData
function ReunionSystem:onPreSim(e)
    local dt = e:deltaTime()
    if dt <= 0 then return end
    self.untilTick = self.untilTick - dt
    if self.untilTick > 0 or not PlayerManager:getShip() then return end
    self.untilTick = self.tickS
    self.profiler:start()
    local at = now()
    for _, id in ipairs(self:list()) do
        local captain = Registry:alive(id)
        if not captain or self:look(captain, at) then self.waiting[id] = nil end
    end
    self.profiler:stop()
end

return ReunionSystem()

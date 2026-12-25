local Registry = require("Core.ECS.Registry")
local Entity = require("Core.ECS.Entity")
local QuickProfiler = require("Shared.Tools.QuickProfiler")
local Items = require("Shared.Registries.Items")
local People = require("Modules.People.Components")
local Economy = require("Modules.Economy.Components")
local Docking = require("Modules.Docking.Components")
local AccountManager = require("Modules.Economy.Managers.AccountManager")
local InventoryManager = require("Modules.Economy.Managers.InventoryManager")
local MarketplaceSystem = require("Modules.Economy.Systems.MarketplaceSystem")
local DockingSystem = require("Modules.Docking.Systems.DockingSystem")
local PeopleManager = require("Modules.People.Managers.PeopleManager")

-- Design: doc/script/people.md (Provisions)

---Feeds the crews: every crewed post carries stores of rations (`ProvisionsComponent`, filled when it
---first has a crew), and its crew eats `rationsPerHour` a member each simulated hour. A post docked at
---a station with its stores under half restocks to `storesHours` hours' worth: from the station's
---market first, else from the station's galley, which always has rations at `galleyPriceFactor` times
---their start price, so a broken food chain makes food dear but never leaves a crew without it. The
---post's owner pays (food is an operating cost; the crew's wages are their own).
---Hunger costs morale, never lives: under `rationingShare` of full stores the crew eats half rations
---(`Hungry` an hour: morale, and opinion of their employer, fall); with the stores empty it is short
---(`Starving` an hour, worse). At a station a crew member who is badly demoralized (morale under
---`walkOffMorale`) and dislikes their employer (opinion under `walkOffOpinion`) walks off the post;
---the commander stays, so a ship is short-handed, never abandoned. Runs every `intervalS` at PreSim,
---while `Config.game.people.provisions` is on.
---@class ProvisionsSystem
local ProvisionsSystem = Class("ProvisionsSystem", function(self)
    self:registerVars()
    self:registerEvents()
end)

function ProvisionsSystem:registerVars()
    self.profiler = QuickProfiler("ProvisionsSystem", false, false)
    self.intervalS = 2
    self.untilNext = 0
    self.rationsPerHour = 1
    self.storesHours = 6
    self.galleyPriceFactor = 3
    self.rationingShare = 0.25
    self.walkOffMorale, self.walkOffOpinion = 0.15, -0.3
end

function ProvisionsSystem:registerEvents()
    EventBus:subscribe(Event.PreSim, self, self.onPreSim)
end

---@param e EventData
function ProvisionsSystem:onPreSim(e)
    if not Config.game.people.provisions then return end
    self.untilNext = self.untilNext - e:deltaTime()
    if self.untilNext > 0 then return end
    local dt = self.intervalS - self.untilNext
    self.untilNext = self.intervalS
    self:update(dt)
end

---The rations a crew of `size` holds when its stores are full.
---@param size integer
---@return number
function ProvisionsSystem:capacityFor(size)
    return size * self.rationsPerHour * self.storesHours
end

---@param dt number Simulated seconds since the last update
function ProvisionsSystem:update(dt)
    self.profiler:start()
    for post, crew in Registry:view(People.Crew) do
        local size = crew:getSize()
        -- Those who live at a station eat there.
        if size > 0 and not post:get(Docking.DockingPorts) then
            local provisions = post:get(People.Provisions)
            if not provisions then provisions = post:add(People.Provisions(self:capacityFor(size))) end
            local capacity = self:capacityFor(size)
            local rationing = provisions:getStores() < capacity * self.rationingShare
            local eaten = size * self.rationsPerHour * dt / 3600 * (rationing and 0.5 or 1)
            provisions:setStores(provisions:getStores() - eaten)
            if provisions:getStores() <= 0 then provisions:setShort(true) end
            if rationing then self:hunger(post, provisions, dt) else provisions.hungerS = 0 end
            local docked = DockingSystem:isDocked(post)
            if docked and provisions:getStores() < capacity * 0.5 then self:restock(post, provisions, size) end
            if docked then self:walkOffs(post) end
        end
    end
    self.profiler:stop()
end

---An hour on half rations or empty stores tells the crew so: `Hungry` or `Starving`, toward their
---employer.
---@param post Entity
---@param provisions ProvisionsComponent
---@param dt number
function ProvisionsSystem:hunger(post, provisions, dt)
    provisions.hungerS = (provisions.hungerS or 0) + dt
    if provisions.hungerS < 3600 then return end
    provisions.hungerS = provisions.hungerS - 3600
    for _, entry in ipairs(PeopleManager:membersOf(post)) do
        local employer = PeopleManager:employerOf(entry.person)
        local hunger = provisions:isShort() and "Starving" or "Hungry"
        PeopleManager:experience(entry.person, hunger, employer and employer.id or nil)
    end
end

---At a station, the crew members who are badly demoralized and dislike their employer walk off (the
---commander stays with the ship).
---@param post Entity
function ProvisionsSystem:walkOffs(post)
    local commander = PeopleManager:commanderOf(post)
    for _, entry in ipairs(PeopleManager:membersOf(post)) do
        local person = entry.person
        local persona, memory = person:get(People.Person), person:get(People.Memory)
        local employer = PeopleManager:employerOf(person)
        if person ~= commander and persona and memory and employer and persona:getMorale() < self.walkOffMorale
            and memory:getOpinion(employer.id) < self.walkOffOpinion then
            PeopleManager:experience(person, "WalkedOff", employer.id)
            PeopleManager:unassign(person)
            Log.Debug("[Provisions] %s walked off %s", tostring(person), tostring(post))
        end
    end
end

---Restocks a docked post's stores: from its station's market, then from the station's galley.
---@param post Entity
---@param provisions ProvisionsComponent
---@param size integer
function ProvisionsSystem:restock(post, provisions, size)
    local docking = post:get(Docking.Docking)
    local station = docking and Entity(docking:getStation())
    if not station or not Registry:hasEntity(station) then return end
    local rations = Items.Consumables.Rations
    local galleyPrice = math.ceil(MarketplaceSystem:getStartPrice(rations.id) * self.galleyPriceFactor)
    local want = math.ceil(self:capacityFor(size) - provisions:getStores())
    local account = AccountManager:accountOf(post)
    -- The larder: the rations the station keeps (bought in like an input), at its asking price.
    local larder = station:get(Economy.Inventory)
    if larder then
        local held = InventoryManager:count(larder, rations.id)
        local price = math.min(galleyPrice, math.max(1, MarketplaceSystem:getSuggestedAskPrice(station, rations.id)))
        local take = math.min(want, held, math.floor(AccountManager:balanceOf(post) / price))
        if take > 0 and AccountManager:transfer(account, AccountManager:accountOf(station), take * price, "provisions",
                { actor = post.id }) then
            InventoryManager:remove(larder, rations.id, take)
            provisions:setStores(provisions:getStores() + take)
            want = want - take
        end
    end
    -- The market: what others ask for rations there, at no more than the galley's price.
    local inventory = post:get(Economy.Inventory)
    if inventory and station:get(Economy.Marketplace) then
        local bought = MarketplaceSystem:buyNow(station, post, rations.id, want, galleyPrice)
        if bought > 0 then
            InventoryManager:remove(inventory, rations.id, bought)
            provisions:setStores(provisions:getStores() + bought)
            want = want - bought
        end
    end
    -- The galley: the rest, at its price, as much as the owner can pay.
    if want > 0 then
        local affordable = math.min(want, math.floor(AccountManager:balanceOf(post) / galleyPrice))
        local cost = affordable * galleyPrice
        if affordable > 0 and AccountManager:transfer(account, AccountManager:accountOf(station), cost, "provisions",
                { actor = post.id }) then
            provisions:setStores(provisions:getStores() + affordable)
        end
    end
    if provisions:getStores() > 0 then provisions:setShort(false) end
end

return ProvisionsSystem()

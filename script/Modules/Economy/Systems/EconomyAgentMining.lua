local Registry = require("Core.ECS.Registry")
local EntityPosition = require("Shared.Helpers.EntityPosition")
local Nav = require("Modules.Navigation")
local AsteroidFieldSystem = require("Modules.CelestialObjects.Systems.AsteroidFieldSystem")
local MiningSystem = require("Modules.Economy.Systems.MiningSystem")
local JobBoardSystem = require("Modules.Economy.Systems.JobBoardSystem")
local Economy = require("Modules.Economy.Components")
local InventoryManager = require("Modules.Economy.Managers.InventoryManager")
local OnboardRefining = require("Modules.Economy.Managers.OnboardRefining")
local Prospecting = require("Modules.Economy.Managers.Prospecting")
local RockKnowledge = require("Modules.Economy.Managers.RockKnowledge")

-- Design: doc/script/economy.md (Finding rocks, Mining)

local State = Enums.EconomyAgentState

---@class EconomyAgentParts What of `EconomyAgentSystem` its other files work with
---@field enter fun(agent: EconomyAgentComponent, state: EconomyAgentState, activity: string)
---@field itemName fun(itemId: integer): string
---@field dropClaims fun(job: EconomyJob, prefix: string)

---A captain's search for ore and its mining run: the steps of `EconomyAgentSystem`'s mining and search jobs.
---@param EconomyAgentSystem EconomyAgentSystem
---@param parts EconomyAgentParts
return function(EconomyAgentSystem, parts)
    local enter, itemName, dropClaims = parts.enter, parts.itemName, parts.dropClaims

    ---Has the belt's or ring's rock a job goes to be an entity while the ship works it (`job.source`),
    ---wherever the player is.
    ---@param ship Entity
    ---@param job EconomyJob
    ---@return boolean there False when the rock is gone
    function EconomyAgentSystem:holdRock(ship, job)
        if not job.site then return true end
        local rock = AsteroidFieldSystem:hold(job.site.field, job.site.index, ship)
        job.source = rock and rock.id or nil
        return rock ~= nil
    end

    ---Lets go of the belt's or ring's rock of a job (`holdRock`): the ship is done with it.
    ---@param ship Entity
    ---@param job EconomyJob
    function EconomyAgentSystem:releaseRock(ship, job)
        if not job.site then return end
        AsteroidFieldSystem:release(job.site.field, job.site.index, ship)
        job.site = nil
    end

    ---@param ship Entity
    ---@param agent EconomyAgentComponent
    ---@param now number
    function EconomyAgentSystem:flyToMine(ship, agent, now)
        local rock = Registry:alive(agent.job.source)
        if not rock then return self:endJob(agent) end
        local status = agent.order and Nav.status(agent.order)
        if status == Enums.NavOrderStatus.Done then
            self:dropOrder(agent)
            -- What its side knows of the rock now: someone may have read it on its way here, and it may hold another
            -- ore than the captain came for. Then it thinks again, with that known.
            local knower, key = Prospecting.knowerOf(ship), RockKnowledge.keyOf(rock)
            local learns = knower ~= RockKnowledge.Player or require("Modules.Discovery.Managers.Knowledge"):enabled()
            local level, record = RockKnowledge:levelOf(knower, key), RockKnowledge:recordOf(knower, key)
            if learns and record and level >= RockKnowledge.Level.Scanned and record.itemId ~= agent.job.itemId then
                return self:endJob(agent)
            end
            local room = InventoryManager:getRoomFor(ship:get(Economy.Inventory), agent.job.itemId)
            if not MiningSystem:begin(ship, rock, math.min(agent.job.quantity, room), self.maxMiningS, now) then
                return self:endJob(agent)
            end
            -- A rock it has only heard of it reads first.
            if learns and level < RockKnowledge.Level.Scanned then
                MiningSystem:scanFirst(ship, knower, agent.job.itemId)
            end
            enter(agent, State.Mining, "mining " .. itemName(agent.job.itemId))
            -- An industry ship takes the ore from feeding miners while it mines.
            if agent.job.refine then OnboardRefining.openFeed(ship, agent.job.itemId, self:feedPriceOf(agent.job)) end
        elseif not status or status == Enums.NavOrderStatus.Failed or status == Enums.NavOrderStatus.Cancelled then
            self:endJob(agent)
        end
    end

    ---Flies to the place it looks for ore from, and there sends a prospect pulse, as the player does; the
    ---captain thinks again once it has listened to it, with what it told.
    ---@param ship Entity
    ---@param agent EconomyAgentComponent
    ---@param now number
    function EconomyAgentSystem:flyToSearch(ship, agent, now)
        local status = agent.order and Nav.status(agent.order)
        if status == Enums.NavOrderStatus.Done then
            self:dropOrder(agent)
            local knower = Prospecting.knowerOf(ship)
            Prospecting.markSearched(knower, agent.job.placeId)
            local finds = Prospecting.pulse(EntityPosition.Get(ship), knower)
            Log.Debug("[EconomyAgent] %s hears %d rocks with ore", tostring(ship), #finds)
            agent.waitUntil = now + Config.game.mining.prospect.sweepS
            enter(agent, State.Searching, "listening for ore")
        elseif not status or status == Enums.NavOrderStatus.Failed or status == Enums.NavOrderStatus.Cancelled then
            self:endJob(agent)
        end
    end

    ---Waits for the mining run to end, then sells what it took.
    ---@param ship Entity
    ---@param agent EconomyAgentComponent
    ---@param now number
    function EconomyAgentSystem:mine(ship, agent, now)
        local run = MiningSystem:runOf(ship)
        if run and not run:isDone() then return end
        local taken = MiningSystem:finish(ship)
        local job = agent.job
        -- Its scan read another ore: it thinks again, with that known.
        if run and run.otherOre then return self:endJob(agent) end
        local rock = Registry:alive(job.source)
        if rock then Prospecting.look(Prospecting.knowerOf(ship), rock) end
        if taken <= 0 then
            agent.badRocks = agent.badRocks or {}
            agent.badRocks[job.rockId] = now + self.badRockS
        end
        self:releaseRock(ship, job)
        dropClaims(job, "rock:")
        dropClaims(job, "miners:")
        -- An industry ship refines all the ore it holds (its own and what it was fed) as it flies to its
        -- buyer, and sells the material.
        if job.refine then
            local batch = OnboardRefining.start(ship, job.itemId, now)
            if not batch then return self:endJob(agent) end
            Log.Debug("[EconomyAgent] %s refines %d %s into %d %s, done in %.0f s", tostring(ship), batch.oreCount,
                itemName(batch.ore), batch.outCount, itemName(batch.output), batch.doneAt - now)
            job.itemId, job.quantity = batch.output, batch.outCount
            job.stage = "sell"
            return self:startStage(ship, agent, now)
        end
        local held = InventoryManager:count(ship:get(Economy.Inventory), job.itemId)
        if held <= 0 then return self:endJob(agent) end
        job.quantity = held
        job.full = InventoryManager:getRoomFor(ship:get(Economy.Inventory), job.itemId) <= 0
        job.stage = "sell"
        self:startStage(ship, agent, now)
    end

    ---What an industry ship pays feeding miners for a unit of its run's ore: `feedShare` of the ore's worth
    ---refined, at the price its material sells for on the run, and at least the best station bid for the ore.
    ---@param job EconomyJob
    ---@return number
    function EconomyAgentSystem:feedPriceOf(job)
        local recipe = job.refine
        if not recipe then return 0 end
        local floorPrice = 0
        for _, bid in ipairs(JobBoardSystem:getBids(job.itemId)) do
            if not bid.feed then floorPrice = math.max(floorPrice, bid.price) end
        end
        return math.max(floorPrice, math.floor(self.feedShare * job.sellPrice * recipe.ratio))
    end
end

local Registry = require("Core.ECS.Registry")
local ConstructComponents = require("Modules.Constructs.Components")
local PhysicsComponents = require("Modules.Physics.Components")
local ShipActions = require("Input.ActionBindings.ShipActions")
local EntityName = require("Shared.Helpers.EntityName")
local EntityPosition = require("Shared.Helpers.EntityPosition")
local SimClock = require("Shared.Helpers.SimClock")
local WorldEvents = require("Shared.Helpers.WorldEvents")
local MarketplaceSystem = require("Modules.Economy.Systems.MarketplaceSystem")
local PlayerManager = require("Modules.Player.Managers.PlayerManager")

-- Design: doc/script/player.md ("Calls")

---What the player can say over the radio now: one thing at a time, with one key (`ShipActions.Answer`).
---A **source** finds what there is to say; the first one that has something, by its order, is offered.
---`action` gives it to the HUD's line, and `press` says it. One that can be talked over (`held`) is said when the
---key is let go, and talked over when it is held.
---
---The sources are asked every `lookS`, so a source may look through the open projects or the ships near.
---@class PlayerCalls
---@overload fun(self: PlayerCalls): PlayerCalls class internal
---@overload fun(): PlayerCalls class external
local PlayerCallsClass = Class("PlayerCalls", function(self)
    self.lookS = 0.5
    -- Seconds a call for help is offered; after that it is on the Contracts screen only.
    self.offerS = 30
    ---@type { order: number, find: fun(ship: Entity): PlayerCall|nil }[]
    self.sources = {}
    self:clear()
end)

---@class PlayerCall
---@field id string What the player does, as `PlayerUsed` names it
---@field text string What it is about, in a few words
---@field value string|nil The one value of it that matters
---@field verb string What the key does
---@field warn boolean|nil It is a threat to the player
---@field run fun(): boolean Does it; false when it can't be done any more
---@field heldVerb string|nil What the key does when it is held
---@field held fun()|nil Does that

---Forgets what is offered, for a new world.
function PlayerCallsClass:clear()
    ---@type PlayerCall|nil
    self.offered = nil
    self.lookAt = 0
    self:letGo()
end

---Forgets a key that is down: its release says nothing.
function PlayerCallsClass:letGo()
    ---@type string|nil What the key went down on, when that can also be held
    self.downOn = nil
end

---Adds something to say. The lower `order` goes first.
---@param order number
---@param find fun(ship: Entity): PlayerCall|nil
function PlayerCallsClass:addSource(order, find)
    self.sources[#self.sources + 1] = { order = order, find = find }
    table.sort(self.sources, function(a, b) return a.order < b.order end)
end

---What the player can say now, or nil: nothing while docked, or on the way in or out of a port, where
---the key is the port's.
---@param ship Entity|nil
---@return PlayerCall|nil
function PlayerCallsClass:current(ship)
    if not ship or not Registry:hasEntity(ship)
        or require("Modules.Docking.Systems.DockingSystem"):phaseOf(ship) then
        self.offered = nil
        return nil
    end
    local now = SimClock:now()
    if now >= self.lookAt or now < self.lookAt - self.lookS then
        self.lookAt = now + self.lookS
        self.offered = nil
        for _, source in ipairs(self.sources) do
            self.offered = source.find(ship)
            if self.offered then break end
        end
    end
    return self.offered
end

---The player says it.
---@return boolean said
function PlayerCallsClass:press()
    local call = self:current(PlayerManager:getShip())
    if not call or not call.run() then return false end
    self.offered, self.lookAt = nil, 0
    WorldEvents:report("PlayerUsed", { action = call.id })
    return true
end

---Follows the answer key, once a frame. A key that went down on one call never answers another.
---@param key ActionBinding
---@return boolean taken The key was for a call
function PlayerCallsClass:answer(key)
    local call = self:current(PlayerManager:getShip())
    if not call or not call.held then
        self:letGo()
        return call ~= nil and key:isPressed() and self:press()
    end
    if key:isPressed() then
        self.downOn = call.text
        return true
    end
    if self.downOn ~= call.text then
        self:letGo()
        return false
    end
    if key:isHeld() then
        self:letGo()
        call.held()
        return true
    end
    if not key:isReleased() then return false end
    self:letGo()
    return self:press()
end

---What is offered, as the HUD's action line takes it.
---@param ship Entity
---@return table|nil
function PlayerCallsClass:action(ship)
    local call = self:current(ship)
    return call and { id = call.id, text = call.text, value = call.value, binding = ShipActions.Answer,
        verb = call.verb, heldVerb = call.heldVerb, keep = true, warn = call.warn } or nil
end

---What is offered, as one line; empty for nothing.
---@param key string The key's name
---@return string
function PlayerCallsClass:status(key)
    local call = self:current(PlayerManager:getShip())
    if not call then return "" end
    return string.format("%s%s  ·  %s to %s%s", call.text, call.value and ("  " .. call.value) or "", key, call.verb,
        call.heldVerb and (", hold to " .. call.heldVerb) or "")
end

local PlayerCalls = PlayerCallsClass()

---The nearest ship that calls for help and pays for it (`RescueProjectSystem`), as long as the call is
---fresh, the player hears it and may take its contract, and doesn't follow it yet.
---@param ship Entity
---@return PlayerCall|nil
local function rescueCall(ship)
    if not ship:get(ConstructComponents.WeaponControl) then return nil end
    local ContractMissions = require("Modules.Missions.Sources.ContractMissions")
    local ProjectMethods = require("Modules.Projects.Managers.ProjectMethods")
    local RadioSystem = require("Modules.Comms.Systems.RadioSystem")
    local now, here = MarketplaceSystem:now(), EntityPosition.Get(ship)
    local best, bestD, bestWard = nil, math.huge, nil
    local rescues = require("Modules.Projects.Systems.RescueProjectSystem")
    for _, rescue in ipairs(rescues:open()) do
        local data, ward = rescue.data, Registry:alive(rescue.data.target.ward)
        if ward and data.contract and not data.target.safe and now - data.createdAt <= PlayerCalls.offerS
            and not rescues:againstPlayer(data)
            and ward:get(PhysicsComponents.RigidBody) and RadioSystem:hears(ward, "distress")
            and not ContractMissions.missionOf(rescue.project) and ProjectMethods.mayTake(data, ship) then
            local d = here:distance(EntityPosition.Get(ward))
            if d < bestD then best, bestD, bestWard = rescue, d, ward end
        end
    end
    if not best then return nil end
    return {
        id = "answerCall", text = EntityName.of(bestWard, "A ship") .. " calls for help",
        value = string.format("+%d", best.data.contract.payout), verb = "answer",
        run = function() return ContractMissions.track(best.project, "rescue") ~= nil end,
    }
end

PlayerCalls:addSource(10, rescueCall)

return PlayerCalls

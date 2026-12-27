local Registry = require("Core.ECS.Registry")
local Factions = require("Modules.Factions.Components")
local Commissions = require("Modules.Factions.Managers.Commissions")
local FactionManager = require("Modules.Factions.Managers.FactionManager")
local Reputation = require("Modules.Factions.Managers.Reputation")
local AdmiralSystem = require("Modules.Factions.Systems.AdmiralSystem")
local PlayerFaction = require("Modules.Player.Managers.PlayerFaction")
local PlayerManager = require("Modules.Player.Managers.PlayerManager")
local StandingDefs = require("Shared.Definitions.StandingDefs")
local HullClasses = require("Shared.Economy.HullClasses")
local MarketplaceSystem = require("Modules.Economy.Systems.MarketplaceSystem")
local WorldEvents = require("Shared.Helpers.WorldEvents")
local Careers = require("Shared.History.Careers")

-- Design: doc/script/careers.md ("In a realm's service")

---The player in the service of a realm of the history (`Commissions`): they join at one of its stations with the
---standing for it, one realm at a time, and resign when they like. Its enemies are theirs meanwhile
---(`FactionManager:setService`), and they stay as free as ever: orders come as missions (`CommissionMissions`),
---each carried out, refused by dropping it, or failed.
---
---The realm is kept by its number in the history, so the service goes on in every system. Where the realm has no
---fleet there are no orders: they are on leave. What each realm thinks of them (`trusts`) is kept too: an enemy they
---destroy counts with every realm at war with its owner, whether they serve it or not.
---@class PlayerCommission
local PlayerCommission = Class("PlayerCommission", function(self)
    self.config = Config.game.commissions
    self:clear()
    WorldEvents:subscribe("ShipLost", function(e) self:onShipLost(e) end)
    WorldEvents:subscribe("MissionEnded", function(e) self:onMissionEnded(e) end)
    WorldEvents:subscribe("PlayerDied", function(e) self:onPlayerDied(e.by) end)
    WorldEvents:subscribe("PlayerWentOn", function() self:onPlayerWentOn() end)
end)

---@class CommissionOrderState The order the player has
---@field about string What it is: the admiral's plan and what it is about (`aboutOf`)
---@field battle boolean Whether it is about an enemy
---@field mission integer Its mission
---@field till number When the time for it is up, in economy seconds

---Forgets the service and what the realms think of the player (a new world).
function PlayerCommission:clear()
    ---@type integer|nil The realm they serve, by its number in the history
    self.realm = nil
    ---@type string|nil What it is called
    self.name = nil
    ---@type CommissionRank|nil Their rank when last looked at, and what they are owed, for the next system
    self.rank, self.due = nil, 0
    ---@type table<integer, number> The trust of each realm that has cause for any, by its number
    self.trusts = {}
    ---@type CommissionOrderState|nil
    self.order = nil
    ---@type number|nil No order comes before
    self.restTill = nil
    ---@type string|nil, string|nil What the order they had last was, and the one they refused, while it stands
    self.last, self.refused = nil, nil
    FactionManager:setService(nil)
end

local function liveHistory() return require("Modules.Strategy.Systems.LiveHistorySystem") end
local function missions() return require("Modules.Missions.Systems.MissionSystem") end

---@param faction Entity
---@return string
local function factionName(faction)
    return (faction:get(Factions.Faction):getName():gsub("^the ", ""))
end

---@param kind string
---@param eyebrow string
---@param title string
---@param text string|nil
local function tell(kind, eyebrow, title, text)
    PlayerFaction:notify(kind, eyebrow, title, text)
end

---A line in passing.
---@param text string
local function say(text)
    require("UI.HmGui.Views.Gameplay.InGame"):notice(text)
end

-- Whom they serve ------------------------------------------------------------------------------------

---The faction here a realm of the history is, or nil.
---@param history integer|nil
---@return SpawnedFaction|nil
local function entryOf(history)
    local entry = history and liveHistory().liveOf[history]
    return entry and Registry:hasEntity(entry.entity) and Registry:hasEntity(entry.leader) and entry or nil
end

---@return boolean
function PlayerCommission:serves()
    return self.realm ~= nil
end

---Whether they serve a faction.
---@param faction Entity|nil
---@return boolean
function PlayerCommission:servesUnder(faction)
    local entry = entryOf(self.realm)
    return entry ~= nil and faction ~= nil and entry.entity.id == faction.id
end

---@return CommissionRank|nil
function PlayerCommission:rankNow()
    if not self.realm then return nil end
    return Commissions:rankOf(PlayerManager:getPlayer()) or self.rank
end

---Whether the realm the player's own faction is sworn to is another than this.
---@param own Entity
---@param realm Entity
---@return string|nil liege
local function otherLiege(own, realm)
    local allegiance = own:get(Factions.Allegiance)
    local liege = allegiance and allegiance:getLiegeName()
    return liege and liege ~= realm:get(Factions.Faction):getName() and liege or nil
end

---The realm to serve at a station, and why it would not take the player now.
---@param station Entity|nil
---@return SpawnedFaction|nil entry nil where there is no realm to serve
---@return string|nil why nil when they can join
function PlayerCommission:offerAt(station)
    local realm, history = Reputation:realmOf(station)
    local entry = realm and entryOf(history)
    local player = PlayerManager:getPlayer()
    if not entry or not player or FactionManager:isMarauders(entry.entity) then return nil, nil end
    if self.realm then return entry, "you serve " .. (self.name or "another") end
    local why = Commissions:whyNot(entry, player, self.trusts[history])
    if why then return entry, why end
    if not StandingDefs.reaches(Reputation:standing(history), self.config.standing) then
        return entry, "your standing must be " .. self.config.standing
    end
    local status = Reputation:statusAt(station)
    if status == "wanted" or status == "hunted" then return entry, "you are wanted" end
    local own = PlayerFaction:get()
    local liege = own and otherLiege(own, entry.entity)
    if liege then return entry, "your faction is sworn to " .. liege end
    if own and FactionManager:isHostile(own, entry.entity) then return entry, "your faction is at war with them" end
    return entry, nil
end

---The player's own faction, when joining a realm has it swear to that realm: it is sworn to no one yet.
---@return Entity|nil
function PlayerCommission:toSwear()
    local own = PlayerFaction:get()
    return own and not own:get(Factions.Allegiance) and own or nil
end

---Joins the service of the realm that holds a station. The player's own faction swears to it, if to no one yet.
---@param station Entity
---@return string|nil realm Its name, or nil
---@return string|nil why Why not
function PlayerCommission:join(station)
    local entry, why = self:offerAt(station)
    if not entry then return nil, "no realm to serve here" end
    if why then return nil, why end
    if self:toSwear() then PlayerFaction:swear(entry.entity) end
    self.realm, self.name, self.rank, self.due = entry.history, factionName(entry.entity), "Pilot", 0
    self:serve(entry)
    tell("charter", "COMMISSIONED", self.name, "Its enemies are yours now")
    return self.name
end

---Takes up the service with the realm's faction in this system.
---@param entry SpawnedFaction
function PlayerCommission:serve(entry)
    PlayerManager:career().trust = self.trusts[self.realm]
    Commissions:join(entry, PlayerManager:getPlayer(), self.rank == "Admiral" and "WingLeader" or self.rank, self.due)
    self:bind(entry)
end

---Makes the realm's enemies the player's, and their own faction's.
---@param entry SpawnedFaction|nil
function PlayerCommission:bind(entry)
    entry = entry or entryOf(self.realm)
    FactionManager:setService(entry and entry.entity, PlayerFaction:get())
end

---Leaves the service, at any time, for nothing: the orders under way are lifted.
function PlayerCommission:resign()
    self:finish("cancelled")
end

---@param status "cancelled"|"failed"
function PlayerCommission:finish(status)
    if not self.realm then return end
    if not Commissions:leave(PlayerManager:getPlayer(), status) then self:onEnded(status) end
end

---The service is over (`Commissions:leave`). One who died is told nothing.
---@param status "cancelled"|"failed"|"died"
function PlayerCommission:onEnded(status)
    local career = PlayerManager:career()
    self:remember()
    self:liftOrder("lifted")
    self:leaveCommand()
    if status ~= "died" then
        tell("independence", status == "failed" and "DISCHARGED" or "RESIGNED", self.name or "",
            status == "failed" and "They have no more trust in you" or "You serve no one")
    end
    self.realm, self.name, self.rank, self.due = nil, nil, nil, 0
    self.restTill, self.last, self.refused = nil, nil, nil
    if career then career.trust = nil end
    FactionManager:setService(nil)
end

---The player breaks with the realm they serve (their faction declares its independence of it).
function PlayerCommission:breakAway()
    if not self.realm then return end
    local career = PlayerManager:career()
    career.trust = Careers.settle(career.trust, "failed")
    self:finish("cancelled")
end

---The player died: the commission ends with its rank, its orders and the lent ships, and whoever goes on as someone
---else starts without any realm's trust. The history is told of an admiral's death.
---@param by Entity|nil Whose attack it was
function PlayerCommission:onPlayerDied(by)
    if self.realm then
        local career = PlayerManager:career()
        if career and career.figureId then
            require("Modules.Factions.Systems.OfficerSystem"):onDied({ figureId = career.figureId, by = by })
        end
        self:liftOrder("lifted")
        local player = PlayerManager:getPlayer()
        if not player or not Commissions:leave(player, "died") then self:onEnded("died") end
    end
    self.trusts = {}
end

---The player is someone else now. A captain who served a realm leaves its service, and the post they had in it.
function PlayerCommission:onPlayerWentOn()
    if self.realm then return end
    require("Modules.Factions.Systems.OfficerSystem"):letGo(PlayerManager:getPlayer())
    PlayerManager:career().trust = nil
end

---Keeps what the realm thinks of the player, their rank and what they are owed.
function PlayerCommission:remember()
    local player, career = PlayerManager:getPlayer(), PlayerManager:career()
    if not self.realm or not player then return end
    self.trusts[self.realm] = career.trust
    local _, data = Commissions:of(player)
    if data then self.rank, self.due = Commissions:rankOf(player), data.target.due or 0 end
end

---The player gives up the command of the fleet here, to whoever is best for it then.
---@param back boolean|nil Whether it is theirs again when they come back
function PlayerCommission:leaveCommand(back)
    local player = PlayerManager:getPlayer()
    if not player then return end
    for _, command in ipairs(AdmiralSystem.commands) do
        if command.person and command.person.id == player.id then
            if back then command.person = nil else AdmiralSystem:standDown(command) end
        end
    end
    if player:get(Factions.Admiral) then player:remove(Factions.Admiral) end
    if not back then require("Modules.Factions.Systems.OfficerSystem"):letGo(player) end
end

---The player leaves the system: the lent ships stay with their fleet, an order against the enemy they fly off from
---counts as failed, and the service goes on where the realm is.
function PlayerCommission:onLeaving()
    if not self.realm then return end
    local player, order = PlayerManager:getPlayer(), self.order
    if order then
        self:liftOrder(order.battle and "failed" or "lifted")
        if not self.realm then return end
    end
    self:remember()
    if player then Commissions:release(player) end
    self:leaveCommand(true)
    self.restTill, self.last, self.refused = nil, nil, nil
    FactionManager:setService(nil)
end

-- Orders ---------------------------------------------------------------------------------------------

---The mission of the order the player has, if it still runs.
---@return Entity|nil
function PlayerCommission:orderMission()
    local mission = self.order and Registry:alive(self.order.mission)
    local data = mission and require("Modules.Missions.Managers.MissionManager"):dataOf(mission)
    return data and data:isActive() and mission or nil
end

---Ends the order the player has.
---@param outcome "lifted"|"failed"
function PlayerCommission:liftOrder(outcome)
    local mission = self:orderMission()
    if mission then missions():drop(mission, outcome) end
    self.order = nil
end

---An order ended with its mission: carried out, or failed or refused. One lifted, or overtaken by events, counts
---for nothing.
---@param e { mission: Entity, outcome: string }
function PlayerCommission:onMissionEnded(e)
    local order, player = self.order, PlayerManager:getPlayer()
    if not order or order.mission ~= e.mission.id then return end
    self.order, self.restTill = nil, MarketplaceSystem:now() + self.config.restS
    if not player then return end
    if e.outcome == "complete" then
        Commissions:carriedOut(player)
    elseif e.outcome == "dropped" or e.outcome == "failed" then
        self.refused = order.about
        if Commissions:failed(player) == "rank" then self:onRank() end
    end
    self:remember()
end

---@param due { order: string, target: Entity }
---@return string
local function aboutOf(due)
    return due.order .. " " .. due.target.id
end

---Passes the admiral's orders on. One against the enemy takes the place of any other, one of peace waits until the
---last is over; none comes while they lead the fleet themselves.
---@param now number
function PlayerCommission:passOrders(now)
    local entry = entryOf(self.realm)
    local due = entry and self:rankNow() ~= "Admiral" and AdmiralSystem:orderFor(entry.leader) or nil
    local mission = self:orderMission()
    if self.order and not mission then self.order = nil end
    if self.order then
        if now >= self.order.till then
            missions():drop(mission, "failed")
            return
        end
        local stands = due and (aboutOf(due) == self.order.about or not (due.battle or self.order.battle))
        if stands then return end
        self:liftOrder("lifted")
        self.restTill = nil
    end
    if not due then return end
    local about = aboutOf(due)
    if about == self.refused then return end
    self.refused = nil
    if (not due.battle or about == self.last) and now < (self.restTill or 0) then return end
    self.last = about
    local made = require("Modules.Missions.Sources.CommissionMissions").give(due, entry.entity,
        Commissions.nameOf(due.from))
    if not made then
        self.refused = about
        return
    end
    self.order = { about = about, battle = due.battle, mission = made.id, till = now + self.config.orderS }
    -- One already there may be done as soon as it is told.
    local data = require("Modules.Missions.Managers.MissionManager"):dataOf(made)
    if data and not data:isActive() then self:onMissionEnded({ mission = made, outcome = data.status }) end
end

-- The fleet they lead --------------------------------------------------------------------------------

---@param entity Entity
---@return string
local function called(entity)
    return require("Modules.Sensors.ContactNames").of(entity) or "the target"
end

---What the fleet the player leads can be told, by what they have targeted: slots of the order wheel
---(`FleetOrderWheel`), clockwise from the top. Nil while they lead none.
---@return string|nil name What the fleet is called
---@return integer count Its ships
---@return FleetOrderSlot[] slots
function PlayerCommission:fleetSlots()
    local player, entry = PlayerManager:getPlayer(), entryOf(self.realm)
    local command = entry and AdmiralSystem:commandOf(entry.leader.id)
    if not command or not command.person or command.person.id ~= player.id then return nil, 0, {} end
    local target = require("Modules.Player.Managers.PlayerAim"):getPicked()
    local whose = target and FactionManager:factionOf(target)
    local enemy = target ~= nil and FactionManager:engages(entry.entity, target)
    local station = target ~= nil and target:get(require("Modules.Constructs.Components").SpaceStation) ~= nil
    local ours = station and whose ~= nil and not FactionManager:isHostile(entry.entity, whose)
    local at = target and called(target)
    local patrols = AdmiralSystem:canPatrol(command)
    return (self.name or "The realm") .. "'s fleet", #command.order, {
        { kind = "attack", name = "Attack", enabled = enemy, hint = enemy and "Attacking " .. at or "Target an enemy" },
        { kind = "defend", name = "Defend", enabled = ours,
            hint = ours and "Defending " .. at or "Target a station of the realm" },
        { kind = "hold", name = "Hold", enabled = true, hint = ours and "Holding at " .. at or "Holding by you" },
        { kind = "patrol", name = "Patrol", enabled = patrols, hint = not patrols and "No base to patrol from" or nil },
    }
end

---Tells the fleet the player leads what to do: to attack or defend what they have targeted, to hold at a station of
---the realm they have targeted, else by their ship, or to patrol.
---@param kind string One of `fleetSlots`
---@return boolean taken
function PlayerCommission:directFleet(kind)
    local slots, ship = {}, PlayerManager:getShip()
    for _, slot in ipairs((select(3, self:fleetSlots()))) do slots[slot.kind] = slot end
    if not (slots[kind] and slots[kind].enabled) then return false end
    local target = kind ~= "patrol" and require("Modules.Player.Managers.PlayerAim"):getPicked() or nil
    if kind == "hold" and not slots.defend.enabled then target = ship end
    if not AdmiralSystem:direct(kind, target) then return false end
    local where = target and target ~= ship and called(target)
    say("The fleet " .. (kind == "attack" and "attacks " .. where or kind == "defend" and "defends " .. where
        or kind == "patrol" and "goes on patrol" or where and "holds at " .. where or "holds by you"))
    return true
end

-- What they are told ---------------------------------------------------------------------------------

---Their rank changed.
function PlayerCommission:onRank()
    local rank = self:rankNow()
    if not rank or rank == self.rank then return end
    local before = self.rank
    self.rank = rank
    local up = rank == "Admiral" or (rank == "WingLeader" and before == "Pilot")
    if rank == "Admiral" then self:liftOrder("lifted") end
    local text = rank == "Admiral" and "The fleet is yours: hold the digit of an empty group for its orders"
        or up and "The realm lends you a wing"
        or rank == "WingLeader" and "Another leads the fleet now" or "The wing goes back to the fleet"
    tell(up and "charter" or "independence", up and "PROMOTED" or "DEMOTED", Commissions.RANKS[rank], text)
end

---Ships were lent to them.
---@param ships Entity[]
function PlayerCommission:onLent(ships)
    local FleetOrders = require("Modules.Economy.Managers.FleetOrders")
    FleetOrders.give(PlayerManager:getPlayer(), ships, "follow", PlayerManager:getShip())
    say(string.format("%s lends you %d %s", self.name or "The realm", #ships, #ships == 1 and "ship" or "ships"))
end

---The ships lent to them go home with their fleet.
function PlayerCommission:onRecalled()
    say((self.name or "The realm") .. " takes its ships home")
end

---@param paid number
---@param due number What is still owed
function PlayerCommission:onPaid(paid, due)
    local Style = require("UI.HmGui.Views.Gameplay.Docked.Style")
    local text = string.format("%s pays you %s cr", self.name or "The realm", Style.thousands(paid))
    if due >= 1 then text = text .. string.format(", and owes you %s", Style.thousands(due)) end
    say(text)
end

---An enemy the player destroyed counts with every realm at war with its owner.
---@param e table
function PlayerCommission:onShipLost(e)
    local record, flown = e.record or {}, PlayerManager:getShip()
    local killer = record.killer
    local victim = killer and flown and killer.id == flown.id and Registry:alive(record.faction)
    if not victim or FactionManager:isMarauders(victim) then return end
    local worth, career = HullClasses:weightOf(record.kind), PlayerManager:career()
    for history, entry in pairs(liveHistory().liveOf) do
        if Registry:hasEntity(entry.entity) and FactionManager:isHostile(entry.entity, victim) then
            self.trusts[history] = Careers.earn(self.trusts[history], worth)
            if history == self.realm then career.trust = self.trusts[history] end
        end
    end
end

-- The service day by day ------------------------------------------------------------------------------

---Whether the realm still wants them: it is there, and they are no enemy of its own.
---@return boolean
function PlayerCommission:isWanted()
    local model = liveHistory():model()
    local faction = model and model.factions[self.realm]
    if model and not (faction and faction.alive) then return false end
    return StandingDefs.reaches(Reputation:standing(self.realm), "Neutral")
end

---Looks at the service: takes it up where the realm is, ends it with the realm, and passes the orders on.
function PlayerCommission:tick()
    local player = PlayerManager:getPlayer()
    if not self.realm or not player or not liveHistory().system then return end
    if not self:isWanted() then
        self:finish("failed")
        return
    end
    local entry = entryOf(self.realm)
    if entry and not Commissions:of(player) then self:serve(entry) end
    local service, own = FactionManager.service, PlayerFaction:get()
    if entry and (not service or service.realm ~= entry.entity.id or service.own ~= (own and own.id)) then
        self:bind(entry)
    end
    self:remember()
    self:passOrders(MarketplaceSystem:now())
end

return PlayerCommission()

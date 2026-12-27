-- The player's career in a realm (`PlayerCommission`, `Commissions`), in a Galaxy new game: a realm takes them on
-- once their standing is Friendly, and its enemies are theirs; an order of its admiral comes as a mission, is
-- carried out and paid, and another is refused; with experience and trust they lead a wing of lent ships, which
-- take their orders and are not theirs to sell; it all comes through a save and a load, and a jump to another
-- system and back; as admiral they tell the fleet what to do; orders that fail cost them one rank after the other,
-- then the commission, and so does the player's death. An independent captain takes service by the same rules.
--
--   LTHEORY_COMMISSION_SHOTS   a folder for pictures
--
--   ./target/release/ltr Factions/CommissionTest
--
-- Design: doc/script/careers.md ("In a realm's service")
local AccountManager      = require('Modules.Economy.Managers.AccountManager')
local Economy             = require('Modules.Economy.Components')
local Factions            = require('Modules.Factions.Components')
local Commissions         = require('Modules.Factions.Managers.Commissions')
local FactionManager      = require('Modules.Factions.Managers.FactionManager')
local AdmiralSystem       = require('Modules.Factions.Systems.AdmiralSystem')
local MissionManager      = require('Modules.Missions.Managers.MissionManager')
local MissionSystem       = require('Modules.Missions.Systems.MissionSystem')
local MissionRenderSystem = require('Modules.UI.Systems.MissionRenderSystem')
local PlayerCommission    = require('Modules.Player.Managers.PlayerCommission')
local PlayerFleet         = require('Modules.Player.Managers.PlayerFleet')
local PlayerManager       = require('Modules.Player.Managers.PlayerManager')
local PlayerDockingSystem = require('Modules.Player.Systems.PlayerDockingSystem')
local SpawnerSystem       = require('Modules.Spawning.Systems.SpawnerSystem')
local LiveHistorySystem   = require('Modules.Strategy.Systems.LiveHistorySystem')
local DockedScreen        = require('UI.HmGui.Views.Gameplay.Docked.DockedScreen')
local EntityPosition      = require('Shared.Helpers.EntityPosition')
local WorldEvents         = require('Shared.Helpers.WorldEvents')
local LegendGame          = require('States.App.Tests.Support.LegendGame')

---@class CommissionTest: LegendGame
local CommissionTest = LegendGame.define("CommissionTest", { shots = "LTHEORY_COMMISSION_SHOTS" })

-- The commissions are looked at every five seconds.
local LOOK_FRAMES = 60 * 20
local CARD_FRAMES = 60
local FLEET = { "Fighter", "Fighter", "Fighter", "Fighter", "Fighter", "Frigate", "Frigate" }

local function balance() return AccountManager:balanceOf(PlayerManager:getPlayer()) end

---The realm's faction here.
---@return SpawnedFaction|nil
function CommissionTest:entry()
    return LiveHistorySystem.liveOf[self.history]
end

---Its fleet, whose admiral decides nothing by themselves while the test does.
---@return FleetCommand|nil
function CommissionTest:fleet()
    local entry = self:entry()
    local command = entry and AdmiralSystem:commandOf(entry.leader.id)
    if command then command.awaits = true end
    return command
end

---The fleet's admiral has it do something else.
function CommissionTest:plan(plan, target)
    AdmiralSystem:adopt(self:fleet(), plan, target.id, 0)
end

---The realm to serve and one of its stations.
---@return boolean
function CommissionTest:pick()
    for _, entry in ipairs(SpawnerSystem:getFactions()) do
        if entry.history and not FactionManager:isMarauders(entry.entity) and LiveHistorySystem.liveOf[entry.history]
            and not FactionManager:liegeOf(entry.entity) and #entry.stations > 0 then
            self.history, self.stations = entry.history, entry.stations
            return true
        end
    end
    return self:check(false, "a realm with a station is here")
end

function CommissionTest:joining()
    local station, model = self.stations[1], self:model()
    model.player = model.player or {}
    model.player.standing = model.player.standing or {}
    model.player.standing[self.history] = 0
    local entry, why = PlayerCommission:offerAt(station)
    self:check(entry ~= nil and why ~= nil, "a stranger is not taken on (%s)", tostring(why))
    self:check(PlayerCommission:join(station) == nil and not PlayerCommission:serves(), "nor by asking anyway")
    model.player.standing[self.history] = 0.3
    local enemy = FactionManager:create({ name = "The Other Side", type = Enums.FactionType.Kingdom, seed = 5 })
    self.enemy = enemy
    -- A lasting war: a relation alone drifts back to its baseline.
    FactionManager:setBaseline(entry.entity, enemy, -1)
    FactionManager:setRelation(entry.entity, enemy, -1)
    local player, ship = PlayerManager:getPlayer(), PlayerManager:getShip()
    self:check(FactionManager:sideOf(player) == nil and not FactionManager:engages(enemy, ship),
        "the realm's enemy has nothing against the player before")
    self:check(PlayerCommission:join(station) ~= nil and PlayerCommission:serves(), "a friend of the realm joins it")
    self:check(PlayerCommission:rankNow() == "Pilot", "as a pilot (%s)", tostring(PlayerCommission:rankNow()))
    self:check(FactionManager:sideOf(player) == entry.entity and FactionManager:engages(enemy, ship),
        "its enemy fights them from now on")
    self:check(select(2, PlayerCommission:offerAt(station)) ~= nil, "one realm at a time")
end

---A fleet of the realm's, as large as the test needs it.
function CommissionTest:muster()
    local entry = self:entry()
    AccountManager:deposit(AccountManager:accountOf(entry.leader), 200000, "war")
    local ships = {}
    for i, kind in ipairs(FLEET) do
        ships[i] = SpawnerSystem:spawnAgent({ kind = kind, owner = entry.leader, awaitsOrders = true,
            position = SpawnerSystem:besideStation(self.stations[1], 20 + i) })
        self:wait(5)
    end
    AdmiralSystem:join(entry, ships)
    self:waitUntil("the fleet has an admiral", LOOK_FRAMES, function()
        local command = self:fleet()
        return command ~= nil and command.person ~= nil
    end)
end

---Waits for the order that follows from the fleet's plan.
---@return Entity|nil mission
function CommissionTest:order(plan)
    PlayerCommission.restTill = nil
    self:waitUntil("the order to " .. plan, LOOK_FRAMES, function()
        local mission = PlayerCommission:orderMission()
        return mission ~= nil and PlayerCommission.order.about:find("^" .. plan) ~= nil
    end)
    return PlayerCommission:orderMission()
end

function CommissionTest:orders()
    local station = self.stations[1]
    self:plan("defend", station)
    local mission = self:order("defend")
    if not mission then return end
    local data = MissionManager:dataOf(mission)
    local view = MissionManager:viewOf(mission)
    local text = MissionManager:stepText(view, data.steps[1])
    self:check(text:find("^Admiral .+: defend ") ~= nil, "it says who wants what (%s)", text)
    MissionSystem:track(mission)
    -- The tracker shows a new order for a few seconds only: told anew here, whenever it came.
    local news = MissionRenderSystem.news
    news:clear()
    self:waitUntil("the tracker shows the order", CARD_FRAMES * 8, function() return news.alpha >= 0.99 end)
    self:shoot("order")
    data.steps[#data.steps].seconds = 3
    local before, trust = balance(), PlayerManager:career().trust or 0.5
    local at = EntityPosition.Get(station)
    self:putShip(at.x, at.y, at.z, 6000)
    self:waitUntil("the order is carried out", LOOK_FRAMES, function() return not data:isActive() end)
    self:check(data.status == "complete", "it ends well (%s)", tostring(data.status))
    self:check(balance() - before == Config.game.commissions.pay.Pilot, "and is paid (%d)", balance() - before)
    self:check(PlayerManager:career().trust > trust, "they are trusted more (%.2f)", PlayerManager:career().trust)

    self:plan("hold", station)
    mission = self:order("hold")
    if not mission then return end
    trust, before = PlayerManager:career().trust, balance()
    MissionSystem:drop(mission)
    self:check(PlayerManager:career().trust < trust and balance() == before, "refusing one costs trust and no money")
    self:wait(LOOK_FRAMES)
    self:check(PlayerCommission:orderMission() == nil, "and it is not given again")

    -- An enemy's ship is worth something, one of nobody's nothing.
    local worth = { record = { killer = PlayerManager:getShip(), kind = "Frigate", faction = self.enemy } }
    before = balance()
    Commissions:onShipLost(worth)
    self:check(balance() - before == 2500, "a tenth of an enemy frigate's worth is theirs (%d)", balance() - before)
    Commissions:onShipLost({ record = { killer = PlayerManager:getShip(), kind = "Frigate" } })
    self:check(balance() - before == 2500, "nothing for a ship of nobody's")

    -- What the realm can't pay it owes.
    local account = AccountManager:accountOf(self:entry().leader)
    local held = account:getAccountBalance()
    account:setAccountBalance(0)
    Commissions:credit(PlayerManager:getPlayer(), 700)
    local _, service = Commissions:of(PlayerManager:getPlayer())
    self:check(service.target.due == 700, "a poor realm owes its pay (%d)", service.target.due)
    account:setAccountBalance(held)
end

---@param when string
function CommissionTest:checkWing(when)
    local wing = Commissions:wingOf(PlayerManager:getPlayer())
    self:check(PlayerCommission:rankNow() == "WingLeader", "%s: they lead a wing (%s)", when,
        tostring(PlayerCommission:rankNow()))
    self:check(#wing == 3, "%s: of three lent ships (%d)", when, #wing)
    local ship = wing[1]
    if not ship then return end
    self:check(PlayerFleet:commands(ship) and not PlayerFleet:owns(ship), "%s: theirs to order, not to own", when)
end

function CommissionTest:wing()
    local career = PlayerManager:career()
    career.trust = 0.7
    career:addExperience("war", Config.game.commissions.wingAt)
    self:waitUntil("they are lent a wing", LOOK_FRAMES, function()
        return #Commissions:wingOf(PlayerManager:getPlayer()) > 0
    end)
    self:checkWing("promoted")
    local wing = Commissions:wingOf(PlayerManager:getPlayer())
    if not wing[1] then return end
    local result = PlayerFleet:command(wing, "hold")
    self:check(#result.ordered == #wing, "they take the player's orders (%d of %d)", #result.ordered, #wing)
    self:wait(LOOK_FRAMES)
    self:check(PlayerFleet:commandOf(wing[1]) == "hold", "and nobody else's (%s)",
        tostring(PlayerFleet:commandOf(wing[1])))
    local sold = false
    for _, row in ipairs(PlayerFleet:ships()) do sold = sold or row.ship.id == wing[1].id end
    self:check(not sold, "they are on no list of ships to sell")
    self:check(wing[1]:get(Economy.Ownership):getOwner() == self:entry().leader.id, "they stay the realm's")
end

function CommissionTest:keeping()
    local trust = PlayerManager:career().trust
    if not self:saveAndLoad() then return end
    self.stations = self:entry().stations
    self:waitUntil("they serve again", LOOK_FRAMES, function() return FactionManager.service ~= nil end)
    self:checkWing("loaded")
    self:check(math.abs(PlayerManager:career().trust - trust) < 1e-6, "the trust in them is kept")
    self:check(#Commissions:all() == 1, "there is one commission (%d)", #Commissions:all())
end

---The Factions screen says whom they serve.
function CommissionTest:screen()
    if not self.shots then return end
    local station = self.stations[1]
    local at = EntityPosition.Get(station)
    self:putShip(at.x, at.y, at.z, 4000)
    self:waitUntil("a station is in reach", LOOK_FRAMES, function() return PlayerDockingSystem.inReach ~= nil end)
    PlayerDockingSystem:dock()
    self:waitUntil("the player docks", 60 * 120, function() return PlayerDockingSystem:isDocked() end)
    self:check(DockedScreen.show("Factions"), "the Factions screen opens")
    self:wait(CARD_FRAMES)
    self:shoot("factions")
    PlayerDockingSystem:undock()
    self:waitUntil("the player leaves", LOOK_FRAMES, function() return not PlayerDockingSystem:isDocked() end)
end

function CommissionTest:commanding()
    local player = PlayerManager:getPlayer()
    PlayerManager:career():addExperience("war", 60)
    self:fleet()
    self:waitUntil("they lead the fleet", LOOK_FRAMES, function()
        self:fleet()
        return PlayerCommission:rankNow() == "Admiral"
    end)
    local name, _, slots = PlayerCommission:fleetSlots()
    self:check(name ~= nil and #slots == 4, "the fleet has its order wheel (%s)", tostring(name))
    local number = self:fleet() and self:fleet().number
    self:check(PlayerCommission:directFleet("hold") and self:fleet().admiral.plan == "hold"
        and self:fleet().number ~= number, "and holds when it is told to")
    self:waitUntil("the history has them as its officer", LOOK_FRAMES, function()
        return PlayerManager:career().figureId ~= nil
    end)
    local figure = self:model().figures[PlayerManager:career().figureId]
    self:check(figure ~= nil and figure.player == true, "as the player")
    self:check(PlayerCommission:orderMission() == nil, "an admiral has no orders")

    PlayerManager:career().trust = 0.1
    Commissions:failed(player)
    self:check(PlayerCommission:rankNow() == "WingLeader", "one failure too many and another leads (%s)",
        tostring(PlayerCommission:rankNow()))
    self:check(PlayerManager:career().figureId == nil and figure ~= nil and figure.relieved ~= nil,
        "in the history too")
end

function CommissionTest:away()
    local home = self.galaxySystem
    PlayerManager:career().trust = 0.7
    local to = self:model().systems[home].links[1]
    if not to or not self:jumpTo(to) then return end
    self:check(PlayerCommission:serves(), "the service goes on in another system")
    if not self:jumpTo(home) then return end
    self:waitUntil("they serve in the realm again", LOOK_FRAMES, function()
        return Commissions:of(PlayerManager:getPlayer()) ~= nil
    end)
    self:check(PlayerCommission:rankNow() ~= "Pilot", "with their rank (%s)", tostring(PlayerCommission:rankNow()))
end

function CommissionTest:losing()
    local player = PlayerManager:getPlayer()
    for _ = 1, 3 do
        if not PlayerCommission:serves() then break end
        PlayerManager:career().trust = 0.1
        Commissions:failed(player)
        if PlayerCommission:serves() then
            self:check(#Commissions:wingOf(player) == 0, "without their rank the wing goes back")
        end
    end
    self:check(not PlayerCommission:serves() and Commissions:of(player) == nil, "then the commission is gone")
    self:check(FactionManager.service == nil and FactionManager:sideOf(player) == nil, "and its enemies with it")
    self:check(#PlayerFleet:lentShips() == 0, "no ship is lent any more")
    local _, why = PlayerCommission:offerAt(self:entry().stations[1])
    self:check(why ~= nil, "the realm won't have them back (%s)", tostring(why))
end

---The player's death ends the service. Only its report is made here: `SuccessionTest` plays the death itself.
function CommissionTest:dying()
    PlayerCommission.trusts = {}
    self:model().player.standing[self.history] = 0.3
    if not self:check(PlayerCommission:join(self:entry().stations[1]) ~= nil, "they serve once more") then return end
    WorldEvents:report("PlayerDied", { name = "The player", ship = PlayerManager:getShip() })
    self:check(not PlayerCommission:serves() and Commissions:of(PlayerManager:getPlayer()) == nil
        and FactionManager.service == nil, "the player's death ends the service")
    self:check(next(PlayerCommission.trusts) == nil and PlayerManager:career().trust == nil,
        "and no realm's trust is left")
end

---An independent captain of an armed ship serves by the same rules.
function CommissionTest:volunteer()
    local entry = self:entry()
    local ship = SpawnerSystem:spawnAgent({ kind = "Fighter",
        position = SpawnerSystem:besideStation(entry.stations[1], 40) })
    self:wait(30)
    local captain = require('Modules.People.Managers.PeopleManager'):commanderOf(ship)
    if not self:check(captain ~= nil, "an independent has a captain") then return end
    self:check(Commissions:whyNot(entry, captain) == nil, "the realm would take them")
    Commissions:join(entry, captain)
    self:check(FactionManager:factionOf(ship) == entry.entity and AdmiralSystem:leads(ship),
        "they fly in its fleet")
    self:check(Commissions:rankOf(captain) == "Pilot" and ship:get(Factions.Service) ~= nil, "as a pilot of its own")
    local held = AccountManager:balanceOf(captain)
    AccountManager:deposit(AccountManager:accountOf(entry.leader), 5000, "war")
    Commissions:carriedOut(captain)
    self:check(AccountManager:balanceOf(captain) - held == Config.game.commissions.pay.Pilot, "paid like the player")
    Commissions:leave(captain, "cancelled")
    self:check(FactionManager:factionOf(ship) == nil and not AdmiralSystem:leads(ship), "and are free to go")
end

function CommissionTest:playScript()
    if not self:pick() then return end
    self:joining()
    if not PlayerCommission:serves() then return end
    self:muster()
    self:orders()
    self:wing()
    self:keeping()
    self:screen()
    self:volunteer()
    self:commanding()
    self:away()
    self:losing()
    self:dying()
end

return CommissionTest

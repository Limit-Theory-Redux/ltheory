local Registry = require("Core.ECS.Registry")
local Discovery = require("Modules.Discovery.Components")
local Factions = require("Modules.Factions.Components")
local People = require("Modules.People.Components")
local FactionManager = require("Modules.Factions.Managers.FactionManager")
local PeopleManager = require("Modules.People.Managers.PeopleManager")
local PlayerManager = require("Modules.Player.Managers.PlayerManager")
local Reputation = require("Modules.Factions.Managers.Reputation")
local DiscoveryDefs = require("Shared.Definitions.DiscoveryDefs")
local MissionDefs = require("Shared.Definitions.MissionDefs")
local StoryDefs = require("Shared.Definitions.StoryDefs")
local EntityName = require("Shared.Helpers.EntityName")
local WorldEvents = require("Shared.Helpers.WorldEvents")
local PlayRecorder = require("Shared.Story.PlayRecorder")
local StoryFilm = require("Shared.Story.StoryFilm")
local StoryList = require("Shared.Story.StoryList")
local StoryWords = require("Shared.Story.StoryWords")

-- Design: doc/script/story.md

---The player's own story in the running game: what they did and what happened to them, as it is reported
---(`WorldEvents`), and what they own and serve, looked at now and then (`look`). With it goes the recording of the
---galaxy's map. A game without a history has no story.
---@class PlayerStory
---@overload fun(self: PlayerStory): PlayerStory class internal
---@overload fun(): PlayerStory class external
local PlayerStory = Class("PlayerStory", function(self)
    self:clear()
    for _, event in ipairs({ "ShipLost", "FarShipLost", "PersonDied", "StationBuilt", "StationLost", "BattleEnded",
        "Captured", "Discovered", "Examined", "MissionEnded", "PlayerDied", "PlayerWentOn" }) do
        WorldEvents:subscribe(event, function(e)
            if #self.list.lives > 0 then self["on" .. event](self, e) end
        end)
    end
end)

---Forgets the story (the game ended).
function PlayerStory:clear()
    self.list, self.recorder = StoryList(), PlayRecorder()
    ---@type { realm: integer|nil, rank: string|nil, faction: string|nil, liege: string|nil }|nil Whom the player
    ---serves and what they lead, at the last look
    self.standing = nil
    ---@type table<integer, StoryEntry> A lost ship's captain, by entity id, until it is known whether they lived
    self.captains = {}
end

local function live() return require("Modules.Strategy.Systems.LiveHistorySystem") end

---The system the player is in, in the history's terms; nil without a history or on the way between two.
---@return integer|nil system
---@return CivModel|nil model
function PlayerStory:here()
    local history = live()
    local model = history.system and history:model()
    if not model then return nil end
    return history.system, model
end

---Seconds of play.
---@return number
function PlayerStory:played()
    local game = live().game
    return game and game.playTime or 0
end

---Takes something in, in the system the player is in unless `facts` name another.
---@param kind string
---@param facts StoryFacts
---@return StoryEntry|nil
function PlayerStory:tell(kind, facts)
    facts.place = facts.place or self:here()
    return self.list:add(kind, facts, self:played())
end

---Whose something is: the history's faction and the name it goes by. Marauders of no realm are "raiders".
---@param faction Entity|nil
---@return integer|nil realm
---@return string|nil name
local function whose(faction)
    if not faction then return nil end
    local realm = live().factionOf[faction.id]
    if not realm and FactionManager:isMarauders(faction) then return nil, "raiders" end
    local component = faction:get(Factions.Faction)
    return realm, component and component:getName() or nil
end

-- What is looked at now and then ------------------------------------------------------------------------

---Begins the story with who the player is. A game played for a while already has no earlier part: none is made up.
---@param person PersonComponent
---@param now number
function PlayerStory:begin(person, now)
    self.list:begin(person:getFullName(), now)
    self:tell(now > 2 * StoryDefs.LookS and "since" or "start", {})
    local PlayerShipSwap = require("Modules.Player.Managers.PlayerShipSwap")
    local ship, game = PlayerManager:getShip(), live().game
    if ship and game then self.list:note("ship", PlayerShipSwap:entryOfFlown(game, ship).kind) end
    -- What they own by now is no news either.
    self:lookAtShips(true)
end

---The first ship of each kind.
---@param quiet boolean|nil Only remembers them
function PlayerStory:lookAtShips(quiet)
    local PlayerFleet = require("Modules.Player.Managers.PlayerFleet")
    for _, agent in ipairs(require("Modules.Spawning.Systems.SpawnerSystem"):getAgents()) do
        if not self.list:knows("ship", agent.kind) and PlayerFleet:owns(agent.entity) then
            if quiet then self.list:note("ship", agent.kind)
            else self:tell("ship", { what = agent.kind, name = agent.name }) end
        end
    end
end

---Whom the player serves, their rank there, their faction and its liege, against the last look.
function PlayerStory:lookAtStanding()
    local service = require("Modules.Player.Managers.PlayerCommission")
    local faction = require("Modules.Player.Managers.PlayerFaction"):get()
    local was = self.standing
    local _, name = whose(faction)
    -- (By name: in a system where the liege holds nothing the player is sworn to it all the same.)
    local allegiance = faction and faction:get(Factions.Allegiance)
    local now = { realm = service.realm, rank = service.rank, faction = name or was and was.faction,
        liege = allegiance and allegiance:getLiegeName() or not faction and was and was.liege or nil }
    self.standing = now
    if not was then return end
    if was.realm and was.realm ~= now.realm then self:tell("rank", { what = "left", realm = was.realm }) end
    if now.realm and now.rank and (now.realm ~= was.realm or now.rank ~= was.rank) then
        local order = { Pilot = 1, WingLeader = 2, Admiral = 3 }
        local down = now.realm == was.realm and (order[now.rank] or 0) < (order[was.rank] or 0) or nil
        self:tell("rank", { what = now.rank, realm = now.realm, down = down })
    end
    if now.faction and not was.faction then self:tell("faction", { what = "founded", name = now.faction }) end
    if now.liege and now.liege ~= was.liege then
        self:tell("faction", { what = "sworn", name = now.liege })
    end
    if now.faction and was.liege and not now.liege then self:tell("faction", { what = "free", name = was.liege }) end
end

---Looks at the galaxy's map, and at what the player owns and whom they serve.
function PlayerStory:look()
    local here, model = self:here()
    local person = PlayerManager:person()
    if not here or not model or not person then return end
    local now = self:played()
    -- (The history writes whole years: its map is looked at between them.)
    if not live():yearUnderWay() then self.recorder:look(model, here, now) end
    -- Between two lives nobody owns or serves anything.
    if require("Modules.Player.Managers.Succession"):isBetween() then return end
    if #self.list.lives == 0 then self:begin(person, now) end
    self:lookAtShips()
    self:lookAtStanding()
end

-- What is reported --------------------------------------------------------------------------------------

function PlayerStory:onShipLost(e)
    local record, flown = e.record or {}, PlayerManager:getShip()
    -- The ship the player flies ends their life: `onPlayerDied`.
    if e.ship == flown then return end
    if Reputation:isPlayers(e.ship) then
        local captain = PeopleManager:commanderOf(e.ship)
        local person = captain and captain:get(People.Person)
        local _, by = whose(record.killerFaction)
        local entry = self:tell("shipLost", { what = record.kind, name = record.name, by = by,
            who = person and person:getFullName() or nil })
        if captain and entry then self.captains[captain.id] = entry end
    elseif flown and record.killer == flown then
        local realm, name = whose(record.faction)
        self:tell("kills", { what = realm and "realm" or name == "raiders" and "raiders" or "free", realm = realm })
    end
end

-- (On its way between two systems it was lost nowhere.)
function PlayerStory:onFarShipLost(e)
    self.list:add("shipLost", { name = e.name, place = e.system }, self:played())
end

function PlayerStory:onPersonDied(e)
    local entry = self.captains[e.person.id]
    if entry then entry.died, self.captains[e.person.id] = true, nil end
end

function PlayerStory:onStationBuilt(e)
    if not Reputation:isPlayers(e.station) then return end
    self:tell(e.extension and "grown" or "built", { name = EntityName.kept(e.station, "a station") })
end

function PlayerStory:onStationLost(e)
    local name, attacker = EntityName.kept(e.station, "a station"), Registry:alive(live().lastHit[e.station.id])
    if Reputation:isPlayers(e.station) then
        local _, by = whose(attacker and FactionManager:factionOf(attacker))
        self:tell("stationLost", { name = name, by = by })
    elseif attacker and attacker == PlayerManager:getShip() then
        self:tell("stationKill", { name = name, realm = (whose(e.faction)) })
    end
end

---The side of a battle the player or a ship of theirs fought on.
---@param battle Battle
---@return integer|nil
local function sideOfPlayer(battle)
    for i, side in ipairs(battle.sides) do
        for _, id in ipairs(side.ids) do
            if Reputation:isPlayers(Registry:alive(id)) then return i end
        end
    end
end

function PlayerStory:onBattleEnded(e)
    local mine, lost = sideOfPlayer(e.battle), 0
    if not mine then return end
    for _, side in ipairs(e.battle.sides) do lost = lost + (side.lost or 0) end
    local foe = e.battle.sides[mine == 1 and 2 or 1]
    local _, by = whose(foe and foe.faction)
    local won
    if e.winner then won = e.winner == e.battle.sides[mine] end
    self:tell("fight", { by = by, lost = lost, won = won, big = lost >= StoryDefs.BigFight or nil })
end

function PlayerStory:onCaptured(e)
    if Reputation:isPlayers(e.by) then self:tell("captured", { name = EntityName.kept(e.ship, "ship") }) end
end

function PlayerStory:onDiscovered(e)
    local Level = DiscoveryDefs.Level
    if e.how == "start" or not e.first or not Registry:alive(e.entity) then return end
    if e.what == "signal" then
        if e.level ~= Level.Mapped then return end
        -- (A legend's place and one that holds a laser are told as that: `onExamined`.)
        local signal = e.entity:get(Discovery.Signal)
        if signal and (signal.legend or signal.holds and signal.holds.laser) then return end
        self:tell("find", { what = "signal", name = EntityName.kept(e.entity) })
    elseif e.level == Level.Surveyed then
        self:tell("mapped", { name = EntityName.kept(e.entity) })
    end
end

function PlayerStory:onExamined(e)
    if e.by ~= PlayerManager:getShip() then return end
    local signal = e.entity:get(Discovery.Signal)
    if not signal then return end
    local laser = signal.holds and signal.holds.laser
    if laser then self:tell("find", { what = "laser", name = laser.name }) end
    local legend = require("Modules.Discovery.Managers.LegendTrail").legendOf(signal.legend)
    if legend and legend.name then self:tell("find", { what = "legend", name = legend.name }) end
end

-- The jobs, by the kind of mission they are done as.
local JOBS = { ContractPost = "guard", ContractHaul = "haul", ContractBounty = "bounty", ContractScout = "scout",
    ContractRecover = "recover", ContractRescue = "rescue", PhotoCommission = "photo" }

function PlayerStory:onMissionEnded(e)
    if e.outcome ~= "complete" then return end
    local def = MissionDefs.get(e.missionKind)
    local job = JOBS[e.missionKind] or def and def.source == "orders" and "order"
    if job then self:tell("job", { what = job }) end
end

function PlayerStory:onPlayerDied(e)
    local former = require("Modules.Player.Managers.Succession").former
    local life = former[#former] or {}
    self:tell("died", { name = e.name, what = life.how, by = life.killerName })
    self.list:finish(self:played())
end

function PlayerStory:onPlayerWentOn(e)
    local lives = self.list.lives
    local before = lives[#lives].name
    self.list:begin(e.name, self:played())
    self:tell("wentOn", { what = e.as, name = e.name, who = (e.as == "captain" or e.as == "heir") and before or nil })
    -- What the new one owns and serves is how they begin.
    self.standing = nil
    self:lookAtShips(true)
end

-- What it is for ----------------------------------------------------------------------------------------

---The film of the player's time so far; nil when nothing happened yet.
---@return StoryFilm|nil
function PlayerStory:film()
    local here, model = self:here()
    if not here or not model then return nil end
    if not live():yearUnderWay() then self.recorder:look(model, here, self:played()) end
    local film = StoryFilm(model, self.recorder.changes, self.list.entries, here, self:played())
    return #film.steps > 1 and film or nil
end

---The latest entries as lines of text, the newest first: what a save shows while it loads.
---@param count integer
---@return string[]
function PlayerStory:lines(count)
    local _, model = self:here()
    local entries, lines = self.list.entries, {}
    for i = #entries, math.max(1, #entries - count + 1), -1 do
        lines[#lines + 1] = model and StoryWords.of(entries[i], model).head
    end
    return lines
end

---@return table|nil
function PlayerStory:data()
    if #self.list.lives == 0 then return nil end
    self:look()
    return { list = self.list:data(), map = self.recorder:data(), standing = self.standing }
end

---@param data table
function PlayerStory:load(data)
    self:clear()
    if type(data.list) == "table" then self.list:load(data.list) end
    if type(data.map) == "table" then self.recorder:load(data.map) end
    self.standing = type(data.standing) == "table" and data.standing or nil
end

return PlayerStory()

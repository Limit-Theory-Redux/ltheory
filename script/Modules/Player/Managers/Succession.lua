local Registry = require("Core.ECS.Registry")
local CoreComponents = require("Modules.Core.Components")
local PhysicsComponents = require("Modules.Physics.Components")
local NameComponent = require("Modules.Core.Components.NameComponent")
local Economy = require("Modules.Economy.Components")
local People = require("Modules.People.Components")
local AccountManager = require("Modules.Economy.Managers.AccountManager")
local FactionManager = require("Modules.Factions.Managers.FactionManager")
local PeopleManager = require("Modules.People.Managers.PeopleManager")
local PlayerManager = require("Modules.Player.Managers.PlayerManager")
local PlayerShipSwap = require("Modules.Player.Managers.PlayerShipSwap")
local ShipKinds = require("Shared.Definitions.ShipKindDefs")
local DamageEvents = require("Shared.Helpers.DamageEvents")
local WorldEvents = require("Shared.Helpers.WorldEvents")
local EntityPosition = require("Shared.Helpers.EntityPosition")
local SimRandom = require("Shared.Helpers.SimRandom")

-- Design: doc/script/player.md ("When your ship is lost")

---What becomes of the player when the ship they fly is destroyed: they die, for good, and go on as someone else in
---the same world. The player entity stays the owner of everything (`PlayerManager`); the person it is changes.
---
---- **Watching.** For `watchS` the ship breaks apart in view and the world runs on. Once its death is over the loss is
---  told as any ship's (`SpawnerSystem:tellLoss`), and the life is written down (`former`, and a line of the history).
---- **Choosing.** Then who died, where and how, and who they can go on as (`choices`): their own captains; without one
---  an heir, and when they owned nothing but credits a free captain of this system or a newcomer too. No time limit.
---- **Leaving.** The picture goes dark, and what they were given up or handed on (`settle`), the lost ship becomes a wreck
---  and the player sits in the next one (`LimitTheoryRedux:goOnAs`).
---
---The destroyed ship stays the player's until then, so all that reads the ship they fly has one. Nothing can be saved
---meanwhile (`LimitTheoryRedux:canSave`), so a save holds only the lives that ended.
---@class Succession
---@field life LostLife|nil The death under way
---@field former FormerLife[] The player's lives that ended, the oldest first
---@field helped boolean Whether the guided start's help was given
---@overload fun(self: Succession): Succession class internal
---@overload fun(): Succession class external
local Succession = Class("Succession", function(self)
    self:clear()
    DamageEvents:subscribe(function(victim, attacker, _, _, heat) self:onHit(victim, attacker, heat) end)
end)

---@class LostLife
---@field phase "watching"|"choosing"|"leaving"
---@field ship Entity The destroyed ship
---@field at number The economy's time it was destroyed
---@field t number Seconds since
---@field name string Who died
---@field entry PlayerShipEntry
---@field record table|nil Of the loss, once told
---@field line string|nil What happened, in words, once told
---@field choices LifeChoice[]
---@field heir table|nil Who the heir and the newcomer would be, drawn once
---@field newcomer table|nil
---@field chosen LifeChoice|nil
---@field dark number How far the picture has gone dark, 0 to 1

---@class LifeChoice
---@field kind "captain"|"heir"|"free"|"newcomer"
---@field name string
---@field about string
---@field ship Entity|nil The ship they fly, one that is here
---@field far FarCaptain|nil Or where it is

---@class FormerLife
---@field name string
---@field born number|nil
---@field home integer|nil
---@field ship string Its name
---@field kind string A key of `ShipKindDefs`
---@field system integer|nil
---@field place string|nil The system's name
---@field how "killed"|"star"|"debris"|"unknown"
---@field killer integer|nil The history's faction
---@field killerName string|nil
---@field year number|nil The history's
---@field at number The economy's time

---Forgets the player's lives (the game ended).
function Succession:clear()
    self.life = nil
    self.former = {}
    self.helped = false
    ---@type { ship: integer, attacker: integer|nil, heat: boolean, final: boolean, at: number }|nil The last hit on
    ---the ship they fly; `final` for the one that destroyed it
    self.lastHit = nil
end

---@return table
function Succession:saved()
    return { former = self.former, helped = self.helped }
end

---@param data table
function Succession:restore(data)
    self.former, self.helped = data.former or {}, data.helped == true
end

---Whether the player is between two lives: the ship they flew is lost, and they sit in no other yet.
---@return boolean
function Succession:isBetween()
    return self.life ~= nil
end

---Whether the picture is going dark on the way to the next life.
---@return boolean
function Succession:isLeaving()
    return self.life ~= nil and self.life.phase == "leaving"
end

local function config() return Config.game.succession end

---@param ship Entity|nil
---@return boolean
local function isLost(ship)
    local health = ship and Registry:hasEntity(ship) and ship:get(CoreComponents.Health)
    return health ~= nil and health ~= false and health:isDestroyed()
end

-- A hit on the ship this many seconds before it was destroyed counts as the cause.
local HIT_S = 3

---@return number The economy's time
local function now() return require("Modules.Economy.Systems.MarketplaceSystem"):now() end

---@param victim Entity
---@param attacker Entity|nil
---@param heat boolean
function Succession:onHit(victim, attacker, heat)
    local ship = PlayerManager:getShip()
    if not ship or victim ~= ship then return end
    local last = self.lastHit
    if last and last.ship == ship.id and last.final then return end
    -- The hit that destroyed it is told of after its damage was dealt; what hits the wreck later is no cause.
    self.lastHit = { ship = ship.id, attacker = attacker and attacker.id, heat = heat, final = isLost(ship), at = now() }
end

local function liveHistory() return require("Modules.Strategy.Systems.LiveHistorySystem") end

---What ended the life, from the last hit on its ship.
---@return "killed"|"star"|"debris"|"unknown" how, string words After "X died at Y"; "" when nothing is known
---@return Entity|nil killer, integer|nil history, string|nil killerName
function Succession:cause()
    local hit, life = self.lastHit, self.life
    -- A beam's hits are told of in portions: the last one before the end is as good as the one that ended it.
    if not hit or hit.ship ~= life.ship.id or not hit.final and life.at - hit.at > HIT_S then return "unknown", "" end
    if hit.heat then return "star", ", too close to the star" end
    local killer = Registry:alive(hit.attacker)
    if not hit.attacker then return "debris", ", struck by debris" end
    local player = PlayerManager:getPlayer()
    local ownership = killer and killer:get(Economy.Ownership)
    if not killer then return "killed", ", killed in a fight" end
    if killer == PlayerManager:getShip() then return "unknown", "" end
    if ownership and ownership:getOwner() == player.id then return "killed", ", killed by a ship of their own", killer end
    local faction = FactionManager:factionOf(killer)
    if not faction then return "killed", ", killed by a free ship", killer end
    local history = liveHistory():historyFaction(killer)
    local name = faction:get(require("Modules.Factions.Components").Faction):getName()
    -- Marauders of no realm go by what they are.
    if history == 0 and FactionManager:isMarauders(faction) then name = "raiders" end
    return "killed", ", killed by " .. name, killer, history > 0 and history or nil, name
end

---@param game LimitTheoryRedux
---@return integer|nil system, string|nil name
local function placeOf(game)
    local system = game.galaxy and game.galaxySystem and game.galaxy.systems[game.galaxySystem]
    return system and game.galaxySystem or nil, system and system.name or nil
end

---Writes the life that ended down: the loss of its ship, a line of the history, and the player's own book of them.
---@param game LimitTheoryRedux
---@param life LostLife
function Succession:tell(game, life)
    local how, words, killer, history, killerName = self:cause()
    life.record = require("Modules.Spawning.Systems.SpawnerSystem"):tellLoss(life.entry, killer and killer.id)
    local system, place = placeOf(game)
    life.line = life.name .. " died" .. (place and " at " .. place or "") .. words .. "."
    local person, model = PlayerManager:person(), liveHistory():model()
    if model and system and model.systems[system] then
        model:record(require("Shared.History.CivModel").Kind.Deed,
            { actors = { history }, place = system, outcome = "died", who = life.name })
    end
    self.former[#self.former + 1] = {
        name = life.name, born = person and person.born, home = person and person.home,
        ship = life.entry.name, kind = life.entry.kind, system = system, place = place, how = how, killer = history,
        killerName = killerName, year = model and model.year, at = life.at,
    }
    Log.Info("Player: %s", life.line)
    WorldEvents:report("PlayerDied", { name = life.name, ship = life.ship, by = killer })
end

---The player's ship was destroyed: the watching begins.
---@param game LimitTheoryRedux
---@param ship Entity
function Succession:begin(game, ship)
    local person = PlayerManager:person()
    local name = person and person:getFullName() or Config.game.player.name
    local entry = PlayerShipSwap:entryOfFlown(game, ship)
    -- A ship that never had a name of its own goes by whose it was.
    local own = ship:get(NameComponent)
    entry.name = own and own:getOwnName() or string.format("%s's %s", name, ShipKinds[entry.kind].name:lower())
    self.life = { phase = "watching", ship = ship, at = now(), t = 0, name = name, entry = entry, choices = {}, dark = 0 }
end

---Moves the death under way on by a step of the simulation, or begins one.
---@param game LimitTheoryRedux
---@param dt number
function Succession:update(game, dt)
    local ship, life = PlayerManager:getShip(), self.life
    if life and life.phase == "leaving" then return end
    if not isLost(ship) then
        -- Whole again (the developer's switches): nobody died, or a life goes on that was told as ended.
        self.life = nil
        return
    end
    ---@cast ship Entity
    if not life or life.ship ~= ship then
        self:begin(game, ship)
        life = self.life
        ---@cast life LostLife
        self:letGo(game)
    end
    life.t = life.t + dt
    if not life.record and life.t >= 1
        and not require("Modules.Salvage.Systems.DestructionSystem"):isDying(ship) then
        self:tell(game, life)
    end
    if life.phase == "watching" then
        if life.record and life.t >= config().watchS then self:ask(game, life) end
    else
        for _, choice in ipairs(life.choices) do
            if not self:isOpen(choice) then
                life.choices = self:choicesOf(game, life)
                break
            end
        end
    end
end

---The watching is over: who to go on as.
---@param game LimitTheoryRedux
---@param life LostLife
function Succession:ask(game, life)
    life.choices, life.phase = self:choicesOf(game, life), "choosing"
end

---What the player was doing with their ship ends with it: its rock, its shots, its journey.
---@param game LimitTheoryRedux
function Succession:letGo(game)
    require("Modules.Player.Managers.PlayerArmament"):setTrigger(false)
    require("Modules.Player.Managers.PlayerMining"):finish(self.life.ship)
    require("Modules.Travel.Managers.GalaxyRoute"):clear()
    require("Modules.Player.Systems.PlayerDockingSystem"):setCourse(nil)
    game:closeForDeath()
end

-- Who to go on as ------------------------------------------------------------------------------------

---@param captain { ship: string, kind: string }
---@return string "hauler Long Patience"
local function shipWords(captain)
    return ShipKinds[captain.kind].name:lower() .. " " .. captain.ship
end

---The player's own captains, those in this system first, then the most experienced.
---@param game LimitTheoryRedux
---@return LifeChoice[]
local function captains(game)
    local FarAssets = require("Modules.Player.Managers.FarAssets")
    local list = {}
    local PlayerFleet = require("Modules.Player.Managers.PlayerFleet")
    for _, row in ipairs(PlayerFleet:ships()) do
        local commander = PeopleManager:commanderOf(row.ship)
        local person = commander and commander:get(People.Person)
        if person and not isLost(row.ship) and PlayerFleet:owns(row.ship) then
            local total = 0
            for _, amount in pairs(commander:get(People.Career).experience) do total = total + amount end
            list[#list + 1] = { here = true, experience = total, choice = { kind = "captain", ship = row.ship,
                name = person:getFullName(), about = "Captain of your " .. shipWords({ ship = row.name, kind = row.kind }) } }
        end
    end
    for _, far in ipairs(FarAssets:captains()) do
        local where = FarAssets:systemName(far.system)
        local here = far.system == game.galaxySystem and far.from ~= nil
        list[#list + 1] = { here = false, experience = far.experience, choice = { kind = "captain", far = far,
            name = far.family ~= "" and far.given .. " " .. far.family or far.given,
            about = "Captain of your " .. shipWords(far) .. (here and ", on the way here"
                or far.from and ", on the way to " .. where or ", in " .. where) } }
    end
    table.sort(list, function(a, b)
        if a.here ~= b.here then return a.here end
        if a.experience ~= b.experience then return a.experience > b.experience end
        return a.choice.name < b.choice.name
    end)
    local out = {}
    for i = 1, math.min(#list, config().choices) do out[i] = list[i].choice end
    return out
end

---Whether the player owns more than credits: then only their own people go on for them.
---@return boolean
function Succession:ownsThings()
    local player = PlayerManager:getPlayer()
    if #require("Modules.Player.Managers.PlayerFleet"):ships() > 0 then return true end
    if #require("Modules.Player.Managers.PlayerStations").rows() > 0 then return true end
    if #require("Modules.Player.Managers.PlayerWarehouse"):all() > 0 then return true end
    if require("Modules.Player.Managers.PlayerFaction"):get() then return true end
    if #require("Modules.Construction.Managers.ConstructionSites").openOf(player) > 0 then return true end
    local FarAssets = require("Modules.Player.Managers.FarAssets")
    if #FarAssets.travelling > 0 then return true end
    for _, records in pairs(FarAssets.bySystem) do
        for _, record in ipairs(records) do
            if record.stations > 0 or record.ships - (record.lost or 0) > 0 then return true end
        end
    end
    return false
end

---The captain of a ship who owns it themself and may be gone on as; nil for any other ship.
---@param ship Entity
---@return Entity|nil
local function freeCaptainOf(ship)
    if not Registry:hasEntity(ship) or isLost(ship) then return nil end
    local commander, ownership = PeopleManager:commanderOf(ship), ship:get(Economy.Ownership)
    if not commander or not ownership or ownership:getOwner() ~= commander.id then return nil end
    return commander:get(People.Person) and commander or nil
end

---The free captain nearest to `from` in a ship of the kinds one is offered with.
---@param from Entity
---@return LifeChoice|nil
local function freeCaptain(from)
    local p = EntityPosition.Get(from)
    local kinds = {}
    for _, kind in ipairs(config().freeKinds) do kinds[kind] = true end
    local best, least = nil, math.huge
    for _, entry in ipairs(require("Modules.Spawning.Systems.SpawnerSystem"):getAgents()) do
        local captain = kinds[entry.kind] and freeCaptainOf(entry.entity)
        if captain then
            local q = EntityPosition.Get(entry.entity)
            local d = (q.x - p.x) ^ 2 + (q.y - p.y) ^ 2 + (q.z - p.z) ^ 2
            if d < least then
                best, least = { kind = "free", ship = entry.entity, name = captain:get(People.Person):getFullName(),
                    about = "A free captain here, of the " .. shipWords({ ship = entry.name, kind = entry.kind })
                        .. "; inherits nothing" }, d
            end
        end
    end
    return best
end

---@param who { given: string, family: string }
---@return string
local function nameOf(who)
    return who.family ~= "" and who.given .. " " .. who.family or who.given
end

---@param game LimitTheoryRedux
---@param life LostLife
---@return LifeChoice[]
function Succession:choicesOf(game, life)
    local list = captains(game)
    if #list > 0 then return list end
    local rng, person = SimRandom.get("PlayerLives"), PlayerManager:person()
    if not life.heir then
        local family = person and person.familyName ~= "" and person.familyName or nil
        local home = person and person.home or game.galaxySystem
        local given
        given, family = PeopleManager:nameIn(home, rng, family)
        life.heir = { given = given, family = family, home = home, born = PeopleManager:bornFor(rng) }
        given, family = PeopleManager:nameIn(game.galaxySystem, rng)
        life.newcomer = { given = given, family = family, home = game.galaxySystem, born = PeopleManager:bornFor(rng) }
    end
    list[1] = { kind = "heir", name = nameOf(life.heir),
        about = "Your heir, in a plain fighter paid from what you leave" }
    if self:ownsThings() then return list end
    list[#list + 1] = freeCaptain(life.ship)
    list[#list + 1] = { kind = "newcomer", name = nameOf(life.newcomer),
        about = "New here, in a plain fighter; inherits nothing" }
    return list
end

---Whether a choice still stands: its captain lives, and flies the ship it names.
---@param choice LifeChoice
---@return boolean
function Succession:isOpen(choice)
    if choice.far then return require("Modules.Player.Managers.FarAssets"):holds(choice.far.record) end
    if choice.kind == "free" then return freeCaptainOf(choice.ship) ~= nil end
    if choice.kind ~= "captain" then return true end
    return Registry:hasEntity(choice.ship) and not isLost(choice.ship)
        and require("Modules.Player.Managers.PlayerFleet"):owns(choice.ship)
        and PeopleManager:commanderOf(choice.ship) ~= nil
end

---The player goes on as `choice`: the picture goes dark, then the change is made (`darken`).
---@param choice LifeChoice
---@return boolean ok
function Succession:choose(choice)
    local life = self.life
    if not life or life.phase ~= "choosing" or not self:isOpen(choice) then return false end
    life.phase, life.chosen = "leaving", choice
    return true
end

---Goes on darkening the picture, `dt` of real time. Whether it is dark, and the change can be made unseen.
---@param dt number
---@return boolean
function Succession:darken(dt)
    local life = self.life
    if not life or life.phase ~= "leaving" then return false end
    life.dark = math.min(1, life.dark + dt / config().darkenS)
    return life.dark >= 1
end

-- What is handed on ----------------------------------------------------------------------------------

---Takes credits from the player but `kept`, to `to`'s account, or away without one.
---@param to Entity|nil
---@param kept number
local function leaveCredits(to, kept)
    local own = AccountManager:accountOf(PlayerManager:getPlayer())
    local rest = PlayerManager:credits() - kept
    if rest <= 0 then return end
    local account = to and AccountManager:accountOf(to)
    if account and account ~= own then
        AccountManager:transfer(own, account, rest, "estate")
    else
        AccountManager:withdraw(own, rest, "estate")
    end
end

---The law forgets who is dead: bounties end, and fines are paid as far as the credits go beyond what anyone starts
---over with.
local function settleLaw()
    local LawSystem = require("Modules.Factions.Systems.LawSystem")
    local own = AccountManager:accountOf(PlayerManager:getPlayer())
    for _, row in ipairs(LawSystem:rowsOf("player")) do
        local fine, realm = row.fine, row.realm
        LawSystem:giveUp("player", realm)
        row.fine, row.fineAt = 0, nil
        local pays = math.min(math.floor(fine), math.floor(PlayerManager:credits() - config().leastCredits))
        if pays > 0 then
            local payee = AccountManager:accountOf(LawSystem:realmEntity(realm))
            if payee and payee ~= own then
                AccountManager:transfer(own, payee, pays, "fines")
            else
                AccountManager:withdraw(own, pays, "fines")
            end
        end
    end
    LawSystem:refreshHunts()
end

---What the player had agreed to do ends unserved, at no cost to anyone's trust.
local function dropContracts()
    require("Modules.Player.Managers.PlayerContracts"):abandon()
    local Missions = require("Modules.Missions")
    local MissionDefs = require("Shared.Definitions.MissionDefs")
    for _, mission in ipairs(Missions.Manager:all(true)) do
        local def = MissionDefs.get(Missions.Manager:dataOf(mission).kind)
        if def and def.source == "contract" then Missions.System:drop(mission, "closed") end
    end
end

---What a stranger does not get: the player's projects are called off, their credits go to the realm that holds the
---system, the lasers they found and the people they paid go their own way, and no realm knows the next one.
local function leaveNothing()
    local player = PlayerManager:getPlayer()
    local PlayerOperations = require("Modules.Player.Managers.PlayerOperations")
    local running = {}
    for _, run in ipairs(PlayerOperations:runs()) do running[#running + 1] = run end
    for _, run in ipairs(running) do PlayerOperations:stop(run) end
    local ProjectManager = require("Modules.Projects.Managers.ProjectManager")
    for _, project in ipairs(ProjectManager:openOf(player.id)) do
        require("Modules.Player.Managers.PlayerContracts"):cancel(project)
    end
    leaveCredits(require("Modules.Factions.Managers.TerritoryManager"):systemGovernor(), 0)
    require("Modules.Economy.Managers.LaserDesigns").leaveStored()
    for _, person in ipairs(PeopleManager:unassigned(player)) do
        if person ~= player then Registry:destroyEntity(person) end
    end
    for _, row in ipairs(require("Modules.Factions.Systems.LawSystem"):rowsOf("player")) do row.flags = {} end
end

---What the realms think of the player: a share of it stays with their own people, none with a stranger.
---@param share number
local function keepStanding(share)
    local model = liveHistory():model()
    local standing = model and model.player and model.player.standing
    for realm, value in pairs(standing or {}) do standing[realm] = share > 0 and value * share or nil end
end

---Hands on or gives up what the player had, before they are someone else. The lost ship is still theirs.
---@param choice LifeChoice
function Succession:settle(choice)
    local stranger = choice.kind == "free" or choice.kind == "newcomer"
    dropContracts()
    settleLaw()
    if stranger then leaveNothing() end
    keepStanding(stranger and 0 or config().standingKept)
end

---The captain of a ship here becomes the player: their name, their working life and, of the credits on them, all, or
---`most`. As a person of their own they are no more.
---@param captain Entity
---@param most number|nil
function Succession:embodyCaptain(captain, most)
    local player, person, career = PlayerManager:getPlayer(), captain:get(People.Person), captain:get(People.Career)
    local own = PlayerManager:become({ given = person.givenName, family = person.familyName, born = person.born,
        home = person.home, traits = person.traits })
    own.morale = person.morale
    local kept = player:get(People.Career)
    kept.history, kept.experience, kept.earned = career.history, career.experience, career.earned
    kept.figureId, kept.trust, kept.told = career.figureId, career.trust, career.told
    local wallet = captain:get(Economy.PlayerBankAccount)
    local credits = math.floor(math.min(AccountManager:balanceOf(captain), most or math.huge))
    if wallet and credits > 0 then
        AccountManager:transfer(wallet, AccountManager:accountOf(player), credits, "estate")
    end
end

---What the player has at least, whoever they are now: enough to start with. The guided start gives as much as a new
---game does, once.
---@param least number|nil
function Succession:topUp(least)
    least = least or 0
    if not self.helped and require("Modules.Missions").Guide.isRunning() then
        self.helped = true
        least = math.max(least, Config.game.player.startCredits)
    end
    local short = least - PlayerManager:credits()
    if short > 0 then AccountManager:deposit(AccountManager:accountOf(PlayerManager:getPlayer()), short, "estate") end
end

---What a plain fighter costs: at `station` when it sells ships, else at the first here that does.
---@param station Entity|nil
---@return number
local function fighterPrice(station)
    local PlayerShipyard = require("Modules.Player.Managers.PlayerShipyard")
    local spawner = require("Modules.Spawning.Systems.SpawnerSystem")
    local hull = station and PlayerShipyard.hullAt(station, "Fighter")
    for _, entry in ipairs(hull and {} or spawner:getStations()) do
        if Registry:hasEntity(entry.entity) then
            station, hull = entry.entity, PlayerShipyard.hullAt(entry.entity, "Fighter")
            if hull then break end
        end
    end
    if not hull then return spawner.shipCost end
    return hull + (require("Modules.Spawning.Managers.ShipPrices").estimate(ShipKinds.Fighter, station) or 0)
end

---Pays for the heir's fighter from the inheritance (`fighterPrice`), as far as it goes beyond what anyone starts
---over with.
---@param station Entity|nil The one they start at
function Succession:payForShip(station)
    local pays = math.min(math.floor(fighterPrice(station)), math.floor(PlayerManager:credits() - config().leastCredits))
    local own = AccountManager:accountOf(PlayerManager:getPlayer())
    if pays > 0 then AccountManager:withdraw(own, pays, "ships") end
end

---The station nearest to `from` that lets the player dock; nil without one.
---@param from Entity
---@return Entity|nil
function Succession.stationNear(from)
    local Reputation = require("Modules.Factions.Managers.Reputation")
    local p = EntityPosition.Get(from)
    local best, least = nil, math.huge
    for _, entry in ipairs(require("Modules.Spawning.Systems.SpawnerSystem"):getStations()) do
        local station = entry.entity
        if Registry:hasEntity(station) and station:get(require("Modules.Docking.Components").DockingPorts)
            and not FactionManager:isHostile(FactionManager:factionOf(station), nil) and not Reputation:refusal(station) then
            local q = EntityPosition.Get(station)
            local d = (q.x - p.x) ^ 2 + (q.y - p.y) ^ 2 + (q.z - p.z) ^ 2
            if d < least then best, least = station, d end
        end
    end
    return best
end

---The lost ship becomes a wreck, with its cargo and its log, where it drifts.
function Succession:leaveWreck()
    local life = self.life
    if life.wrecked then return end
    life.wrecked = true
    require("Modules.Spawning.Systems.SpawnerSystem"):leaveWreck(life.entry, life.record)
end

---The player sits in `ship`, one that is here: its captain's life is theirs, and the lost ship is gone from under them.
---@param game LimitTheoryRedux
---@param ship Entity
function Succession:takeSeat(game, ship)
    local life, choice = self.life, self.life.chosen
    local captain = choice.kind ~= "heir" and choice.kind ~= "newcomer" and PeopleManager:commanderOf(ship) or nil
    if captain then
        local player = PlayerManager:getPlayer()
        if choice.kind == "free" then
            local ProjectManager = require("Modules.Projects.Managers.ProjectManager")
            for _, project in ipairs(ProjectManager:openOf(captain.id)) do ProjectManager:finish(project, "cancelled") end
            -- Their crew is the player's from here on; the hull keeps the look it has.
            require("Modules.Spawning.Systems.SpawnerSystem"):keepStyle(ship)
            local Membership = require("Modules.Factions.Components").FactionMembership
            for _, member in ipairs(PeopleManager:membersOf(ship)) do
                if member.person ~= captain then
                    member.person:get(People.Career):setEmployer(player.id)
                    if member.person:get(Membership) then member.person:remove(Membership) end
                end
            end
        end
        self:embodyCaptain(captain, choice.kind == "free" and config().leastCredits or nil)
    else
        PlayerManager:become(choice.kind == "heir" and life.heir or life.newcomer)
    end
    PlayerShipSwap:goOn(game, ship, life.ship)
    if captain and Registry:hasEntity(captain) then Registry:destroyEntity(captain) end
    require("Modules.Spawning.Managers.ShipRemoval").takeOut(require("Modules.Spawning.Systems.SpawnerSystem"), life.entry)
    self:topUp(choice.kind ~= "captain" and choice.kind ~= "free" and config().leastCredits or nil)
    -- News that waited for the one who died is none of the next one's.
    require("Modules.Player.Managers.PlayerFaction").notices = {}
    self.life, self.lastHit = nil, nil
    Log.Info("Player: %s goes on as %s (%s)", life.name, PlayerManager:person():getFullName(), choice.kind)
    WorldEvents:report("PlayerWentOn", { as = choice.kind, name = PlayerManager:person():getFullName(), ship = ship })
end

return Succession()

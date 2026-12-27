local Registry = require("Core.ECS.Registry")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local Factions = require("Modules.Factions.Components")
local MarketplaceSystem = require("Modules.Economy.Systems.MarketplaceSystem")
local WorldEvents = require("Shared.Helpers.WorldEvents")
local HunterWaveDefs = require("Shared.Definitions.HunterWaveDefs")
local LawLedger = require("Shared.Law.LawLedger")

-- Design: doc/script/law.md (bounties and hunters)

local function LawSystem() return require("Modules.Factions.Systems.LawSystem") end
local function liveHistory() return require("Modules.Strategy.Systems.LiveHistorySystem") end
local function PlayerManager() return require("Modules.Player.Managers.PlayerManager") end

---The hunters a realm sends after the player once their bounty there passes `huntedBounty`
---(`LawLedger.status` "hunted"). Each hunt is a record (`Hunt`), kept with the history's books
---(`model.player.hunts`, saved with it) or, for a realm the history doesn't know, with the system's:
---
--- - a wave (`HunterWaveDefs`, by how many the realm has sent) **musters** at the realm's home system
---   for `musterS`, then **travels** toward where the player was last seen (`LawRow.lastSeen`), `jumpS`
---   a jump, as a record that costs nothing;
--- - in the player's system it comes **here**, out of the gate it came through, as one wing of the
---   realm's own designs (its ships are its leader's, a visiting faction's when the realm is not
---   here), its weapons on the player's ship (`CombatAgent.forcedTarget`); the player is told;
--- - when the player jumps away from it, the wing's survivors **follow** through the same gate,
---   `followS` behind; in a system without the player it waits, **lost**, until the player is seen
---   again;
--- - a wing lost to the last ship, the next wave musters after `waveIntervalS`.
---
---It ends when the bounty is paid off (or decays below `huntedBounty`): the wing stands down. It also
---ends when the hunters the realm lost are worth more than the bounty it began for: the realm gives the
---bounty up (`LawSystem:giveUp`). Live wings are found again after a load by their `wingKey`
---("hunt:<hunt key>:<wave>"). Runs every `tickS` economy seconds at PreSim.
---@class HunterSystem
local HunterSystem = Class("HunterSystem", function(self)
    self.tickS = 5
    -- A wave gathers this long at home before it leaves.
    self.musterS = 120
    -- A jump between systems takes a travelling wave this long (as `FarAssets.jumpS`).
    self.jumpS = 180
    -- A wing that saw the player jump comes through the same gate this long after.
    self.followS = 30
    -- After a wing is lost, the next musters this long after.
    self.waveIntervalS = 600
    -- Its ships come out this many mouth radii in front of the gate, and this far apart.
    self.arriveAt = 3
    self.spacing = ScaleConfig:toGameUnits(300, "starSystem")
    self.patrolRadius = ScaleConfig:toGameUnits(3e3, "starSystem")
    ---@type LimitTheoryRedux|nil
    self.game = nil
    self:clear()
    EventBus:subscribe(Event.PreSim, self, self.onPreSim)
    WorldEvents:subscribe("ShipLost", function(e) self:onShipLost(e) end)
end)

---@class Hunt
---@field realm integer|string The realm's key
---@field owner string The offender's key ("player")
---@field wave integer Waves sent
---@field against number The bounty it began for: losses past it and the realm gives up
---@field losses number What the hunters lost were worth
---@field state string "muster", "travel", "here" or "lost"
---@field at integer|nil The system it is in (muster, here, lost), or left (travel)
---@field to integer|nil The system it travels to
---@field from integer|nil The system it comes in from: its gate in `to`
---@field arriveAt number|nil
---@field nextAt number|nil When a mustering wave leaves
---@field ships string[]|nil The kinds of the wing on its way (`ShipKindDefs` keys)

---Forgets the system's hunts and wings (a new world, or the player left the system: the history's
---hunts stay with it).
function HunterSystem:clear()
    ---@type table<string, Hunt>
    self.localHunts = {}
    ---@type table<string, integer[]>|nil Hunt key -> its wing's ship ids here; nil: to be found (a load)
    self.wings = nil
    self.lastTick = nil
end

---@param game LimitTheoryRedux
function HunterSystem:setGame(game)
    self.game = game
end

---@param realm integer|string
---@return string
local function keyOf(realm)
    return "h" .. tostring(realm)
end

---The books a realm's hunts are kept in: the history's, for a realm it knows (saved with it), else the
---system's.
---@param realm integer|string
---@return table<string, Hunt>
function HunterSystem:booksOf(realm)
    local model = type(realm) == "number" and liveHistory():model()
    if model then
        model.player = model.player or { standing = {} }
        model.player.hunts = model.player.hunts or {}
        return model.player.hunts
    end
    return self.localHunts
end

---The hunt of a key and its books, or nil.
---@param key string
---@return Hunt|nil, table|nil
function HunterSystem:huntOf(key)
    local model = liveHistory():model()
    local books = model and model.player and model.player.hunts
    if books and books[key] then return books[key], books end
    if self.localHunts[key] then return self.localHunts[key], self.localHunts end
    return nil, nil
end

---Every hunt, by key, sorted.
---@return { key: string, hunt: Hunt, books: table }[]
function HunterSystem:all()
    local list = {}
    local model = liveHistory():model()
    for _, books in ipairs({ model and model.player and model.player.hunts or false, self.localHunts }) do
        if books then
            for key, hunt in pairs(books) do list[#list + 1] = { key = key, hunt = hunt, books = books } end
        end
    end
    table.sort(list, function(a, b) return a.key < b.key end)
    return list
end

---@return integer|nil
function HunterSystem:systemHere()
    return self.game and self.game.galaxySystem
end

---@return boolean
function HunterSystem:jumping()
    local job = self.game and self.game.loadJob
    return job ~= nil and not job.done
end

---A realm's home: for one the history knows, its capital (else its first system, else the system it
---rose in); else the system the player is in.
---@param realm integer|string
---@return integer|nil
function HunterSystem:homeOf(realm)
    local here = self:systemHere()
    local model = type(realm) == "number" and liveHistory():model()
    local faction = model and model.factions[realm]
    if not faction then return here end
    local first
    for id, system in pairs(model.systems) do
        if system.owner == realm then
            if system.capital then return id end
            if not first or id < first then first = id end
        end
    end
    return first or faction.cradle or here
end

---The systems on the shortest route (fewest jumps) from `from` to `to`, both included, over every link
---of the galaxy: a realm knows its space, whatever the player knows (`GalaxyRoute.plan` keeps to that).
---Nil when none reaches it.
---@param from integer
---@param to integer
---@return integer[]|nil
function HunterSystem:route(from, to)
    local galaxy = self.game and self.game.galaxy
    if not galaxy or not galaxy.systems[from] or not galaxy.systems[to] then return nil end
    local prev, queue, head = { [from] = 0 }, { from }, 1
    while head <= #queue and not prev[to] do
        local s = queue[head]
        head = head + 1
        for _, o in ipairs(galaxy.systems[s].links or {}) do
            if not prev[o] then
                prev[o] = s
                queue[#queue + 1] = o
            end
        end
    end
    if not prev[to] then return nil end
    local path, s = {}, to
    while s ~= 0 do
        table.insert(path, 1, s)
        s = prev[s]
    end
    return path
end

---The kinds of a wave's ships, the leading kind first.
---@param wave HunterWaveDefinition
---@return string[]
local function kindsOf(wave)
    local kinds = {}
    for _, ships in ipairs(wave.ships) do
        for _ = 1, ships.count do kinds[#kinds + 1] = ships.kind end
    end
    return kinds
end

---The `ShipKindDefs` key of a ship the spawner made, or "Fighter".
---@param ship Entity
---@return string
local function kindOfShip(ship)
    for _, agent in ipairs(require("Modules.Spawning.Systems.SpawnerSystem").agents or {}) do
        if agent.entity == ship or (Registry:hasEntity(agent.entity) and agent.entity.id == ship.id) then return agent.kind end
    end
    return "Fighter"
end

---Sends a hunt on toward a system: there at once when it is there already, else `jumpS` a jump along
---the galaxy's route; lost when no route reaches it.
---@param hunt Hunt
---@param to integer
---@param now number
function HunterSystem:send(hunt, to, now)
    local from = hunt.at or to
    local path = from ~= to and self:route(from, to) or nil
    if from ~= to and not path then
        Log.Info("[Hunters] %s's wave %d finds no route from %s to %s", tostring(hunt.realm), hunt.wave, tostring(from), tostring(to))
        hunt.state = "lost"
        return
    end
    hunt.state, hunt.to = "travel", to
    hunt.from = path and path[#path - 1] or nil
    hunt.arriveAt = now + (path and self.jumpS * (#path - 1) or 0)
    Log.Info("[Hunters] %s's wave %d leaves %s for %s (%d jumps)", tostring(hunt.realm), hunt.wave, tostring(from),
        tostring(to), path and #path - 1 or 0)
end

---The live entry of a hunt's realm here (`SpawnerSystem`): its own faction, or one made to visit for
---a realm the history knows; nil when there is none.
---@param realm integer|string
---@return SpawnedFaction|nil
function HunterSystem:entryOf(realm)
    local entry = LawSystem():realmEntry(realm)
    if entry then return entry end
    if type(realm) == "number" then return require("Modules.Factions.Systems.WarFrontSystem"):entryOf(realm) end
    return nil
end

---The ship ids of a hunt's wing here that live. After a load, the wings are found by their `wingKey`.
---@param key string
---@return integer[]
function HunterSystem:wingOf(key)
    if not self.wings then
        self.wings = {}
        for ship in Registry:view(Factions.CombatAgent) do
            local agent = ship:get(Factions.CombatAgent)
            local found = agent.wingKey and agent.wingKey:match("^hunt:(.+):%d+$")
            if found then
                local ids = self.wings[found] or {}
                self.wings[found] = ids
                ids[#ids + 1] = ship.id
            end
        end
    end
    local ids, alive = self.wings[key] or {}, {}
    for _, id in ipairs(ids) do
        if Registry:alive(id) then alive[#alive + 1] = id end
    end
    self.wings[key] = alive
    return alive
end

---Whether the hulls of the hunt's wing are made (`SpawnerSystem:designsReady`); true for a realm that is gone, whose
---wing never comes.
---@param hunt Hunt
---@return boolean
function HunterSystem:wingReady(hunt)
    local entry = self:entryOf(hunt.realm)
    if not entry or not entry.leader or not Registry:hasEntity(entry.leader) then return true end
    local SpawnerSystem = require("Modules.Spawning.Systems.SpawnerSystem")
    local ready = true
    for _, kind in ipairs(hunt.ships or kindsOf(HunterWaveDefs.forWave(hunt.wave))) do
        ready = SpawnerSystem:designsReady(entry.leader, kind) and ready
    end
    return ready
end

---A round of places to patrol about a centre.
---@param centre Position
---@return Position[]
function HunterSystem:patrolRound(centre)
    local patrol = {}
    for i = 0, 3 do
        local angle = i * math.pi / 2
        patrol[#patrol + 1] = Position(centre.x + math.cos(angle) * self.patrolRadius, centre.y,
            centre.z + math.sin(angle) * self.patrolRadius)
    end
    return patrol
end

---A warship of a realm after one ship: a crew, no trade, and its weapons on its prey while that lives.
---@param spec { kind: string, position: Position, owner: Entity, seed: integer|nil }
---@param prey Entity|nil
---@param patrol Position[] Where it stays without its prey
---@return Entity ship
---@return CombatAgentComponent combat
function HunterSystem:spawnHunter(spec, prey, patrol)
    local ship = require("Modules.Spawning.Systems.SpawnerSystem"):spawnAgent({ kind = spec.kind,
        position = spec.position, owner = spec.owner, seed = spec.seed, economy = false })
    local combat = Factions.CombatAgent(Enums.CombatTask.Patrol, patrol)
    combat.forcedTarget = prey and prey.id or nil
    ship:add(combat)
    return ship, combat
end

---A hunt's wing comes into the player's system out of the gate it came through (any gate, from the
---realm's own system; the system's edge without gates), its weapons on the player's ship.
---@param key string
---@param hunt Hunt
function HunterSystem:arrive(key, hunt)
    local game = self.game
    local here = self:systemHere()
    local entry = self:entryOf(hunt.realm)
    if not game or not entry or not entry.leader or not Registry:hasEntity(entry.leader) then
        hunt.state, hunt.at = "lost", here
        return
    end
    local GateManager = require("Modules.Travel.Managers.GateManager")
    local gate = hunt.from and game.gates and game.gates[hunt.from]
    if not gate and game.gates then
        local first
        for toward, g in pairs(game.gates) do
            if Registry:hasEntity(g) and (not first or toward < first) then first, gate = toward, g end
        end
    end
    local mouth, radius, forward, right
    if gate and Registry:hasEntity(gate) then
        mouth, radius, forward, right = GateManager:frameOf(gate)
    else
        mouth, radius = game:systemEdgeToward(hunt.from), self.spacing
        forward, right = Vec3f(-1, 0, 0), Vec3f(0, 0, 1)
    end
    local centre = Position(mouth.x + forward.x * radius * self.arriveAt, mouth.y + forward.y * radius * self.arriveAt,
        mouth.z + forward.z * radius * self.arriveAt)
    local patrol = self:patrolRound(centre)
    local target = PlayerManager():getShip()
    local wingKey = string.format("hunt:%s:%d", key, hunt.wave)
    local kinds = hunt.ships or kindsOf(HunterWaveDefs.forWave(hunt.wave))
    local ids = {}
    for count, kind in ipairs(kinds) do
        local along = self.arriveAt * radius + math.floor((count - 1) / 3) * self.spacing
        local side = (((count - 1) % 3) - 1) * self.spacing
        local position = Position(mouth.x + forward.x * along + right.x * side, mouth.y + forward.y * along + right.y * side,
            mouth.z + forward.z * along + right.z * side)
        local ship, combat = self:spawnHunter({ kind = kind, position = position, owner = entry.leader }, target, patrol)
        combat.wingKey = wingKey
        require("Modules.Travel.Systems.GatePassageSystem"):come(ship, gate)
        ids[#ids + 1] = ship.id
    end
    self.wings = self.wings or {}
    self.wings[key] = ids
    hunt.state, hunt.at, hunt.ships, hunt.to, hunt.arriveAt = "here", here, nil, nil, nil
    -- The realm's ships here, the visitors too, take the player as hunted.
    LawSystem():refreshHunts()
    local name = LawSystem():realmName(hunt.realm)
    require("Modules.Player.Managers.PlayerFaction"):notify("hunters", "HUNTERS", name,
        string.format("%s hunters have entered the system after you. Pay off the bounty outside its realm to call them off.",
            name))
    Log.Info("[Hunters] %s's wave %d (%d ships) came into %s through %s", tostring(hunt.realm), hunt.wave, #ids,
        tostring(here), tostring(gate))
end

---Ends a hunt: its wing here lets the player go and stays a plain patrol of the realm's.
---@param key string
---@param books table
---@param why string
function HunterSystem:callOff(key, books, why)
    for _, id in ipairs(self:wingOf(key)) do
        local agent = Registry:alive(id):get(Factions.CombatAgent)
        if agent then
            agent.forcedTarget = nil
            agent.wingKey = "called-off:" .. key
        end
    end
    if self.wings then self.wings[key] = nil end
    local hunt = books[key]
    books[key] = nil
    Log.Info("[Hunters] %s's hunt ends: %s", hunt and tostring(hunt.realm) or key, why)
end

---The realm gives up its bounty: its hunters lost more than the bounty was worth.
---@param key string
---@param hunt Hunt
---@param books table
function HunterSystem:giveUp(key, hunt, books)
    LawSystem():giveUp(hunt.owner, hunt.realm)
    self:callOff(key, books, "given up")
    require("Modules.Player.Managers.PlayerFaction"):notify("hunters", "HUNT GIVEN UP", LawSystem():realmName(hunt.realm),
        "It lost more hunters than your bounty was worth, and gave the bounty up.")
end

---A hunt's wing is lost to the last ship: the next wave musters at home after `waveIntervalS`.
---@param hunt Hunt
---@param now number
function HunterSystem:musterNext(hunt, now)
    hunt.state, hunt.at, hunt.nextAt, hunt.ships = "muster", self:homeOf(hunt.realm), now + self.waveIntervalS, nil
    Log.Info("[Hunters] %s's wave %d is lost; the next musters", tostring(hunt.realm), hunt.wave)
end

---A hunter lost: its realm's losses grow. Past the bounty it gives up, at the next step's `tick`: by
---then the law has seen this kill too, so it is forgiven with the rest.
---@param e table The `ShipLost` event
function HunterSystem:onShipLost(e)
    local ship = e.ship
    local agent = ship and Registry:hasEntity(ship) and ship:get(Factions.CombatAgent)
    local key = agent and agent.wingKey and agent.wingKey:match("^hunt:(.+):%d+$")
    if not key then return end
    local hunt = self:huntOf(key)
    if not hunt then return end
    hunt.losses = hunt.losses + HunterWaveDefs.worthOf(e.record and e.record.kind)
    Log.Info("[Hunters] %s lost a hunter: %d of %d", tostring(hunt.realm), hunt.losses, math.floor(hunt.against))
    if hunt.losses > hunt.against then self.lastTick = nil end
end

---The player jumps from `from` to `to`: each hunt's wing here follows through the same gate,
---`followS` behind; one with no ship left musters its next wave. The system's wings go with it.
---@param from integer
---@param to integer|nil
function HunterSystem:leave(from, to)
    local now = MarketplaceSystem:now()
    for _, item in ipairs(self:all()) do
        local hunt = item.hunt
        if hunt.state == "here" and hunt.at == from then
            local kinds = {}
            for _, id in ipairs(self:wingOf(item.key)) do kinds[#kinds + 1] = kindOfShip(Registry:alive(id)) end
            if #kinds > 0 and to then
                hunt.state, hunt.ships, hunt.from, hunt.to, hunt.arriveAt = "travel", kinds, from, to, now + self.followS
                Log.Info("[Hunters] %s's wing (%d ships) follows the player from %s to %s", tostring(hunt.realm), #kinds,
                    tostring(from), tostring(to))
            elseif #kinds == 0 then
                self:musterNext(hunt, now)
            else
                hunt.state = "lost"
            end
        end
    end
    self.wings = {}
end

---Brings the hunts to `now`: new ones for the realms that hunt the player, and the rest on their way.
---@param now number
function HunterSystem:tick(now)
    local law = LawSystem()
    local hunted = {}
    for _, row in ipairs(law:rowsOf("player")) do
        if LawLedger.status(row, law:lawOfRealm(row.realm)) == "hunted" then hunted[keyOf(row.realm)] = row end
    end
    for key, row in pairs(hunted) do
        local books = self:booksOf(row.realm)
        if not books[key] then
            books[key] = { realm = row.realm, owner = "player", wave = 0, against = row.bounty, losses = 0, state = "muster",
                at = self:homeOf(row.realm), nextAt = now + self.musterS }
            Log.Info("[Hunters] %s hunts the player (bounty %d), from %s", tostring(row.realm), math.floor(row.bounty),
                tostring(books[key].at))
        end
    end
    local here, jumping = self:systemHere(), self:jumping()
    for _, item in ipairs(self:all()) do
        local key, hunt, row = item.key, item.hunt, hunted[item.key]
        if not row then
            self:callOff(key, item.books, "the bounty is no hunt's now")
        elseif hunt.losses > hunt.against then
            self:giveUp(key, hunt, item.books)
        elseif hunt.state == "muster" then
            if now >= (hunt.nextAt or now) then
                hunt.wave = hunt.wave + 1
                hunt.ships = kindsOf(HunterWaveDefs.forWave(hunt.wave))
                local seen = row.lastSeen and row.lastSeen.system
                self:send(hunt, (seen and seen ~= 0) and seen or here, now)
            end
        elseif hunt.state == "travel" then
            if now >= hunt.arriveAt and not jumping then
                if hunt.to == here then
                    if self:wingReady(hunt) then self:arrive(key, hunt) end
                else
                    hunt.state, hunt.at = "lost", hunt.to
                end
            end
        elseif hunt.state == "lost" then
            local seen = row.lastSeen and row.lastSeen.system
            if hunt.at == here and not jumping then
                if self:wingReady(hunt) then self:arrive(key, hunt) end
            elseif seen and seen ~= 0 and seen ~= hunt.at then
                self:send(hunt, seen, now)
            end
        elseif hunt.state == "here" then
            local wing = self:wingOf(key)
            if hunt.at ~= here then
                hunt.state = "lost"
            elseif #wing == 0 then
                self:musterNext(hunt, now)
            else
                -- Whatever ship the player flies now.
                local target = PlayerManager():getShip()
                for _, id in ipairs(wing) do
                    local agent = Registry:alive(id):get(Factions.CombatAgent)
                    if agent and target then agent.forcedTarget = target.id end
                end
            end
        end
    end
end

---@param e EventData
function HunterSystem:onPreSim(e)
    if not self.game or not self.game.playerShip then return end
    local now = MarketplaceSystem:now()
    if self.lastTick and now - self.lastTick < self.tickS then return end
    self.lastTick = now
    self:tick(now)
end

return HunterSystem()
